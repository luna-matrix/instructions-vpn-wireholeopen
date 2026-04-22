#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# wirehole/scripts/bootstrap.sh
#
# Runs on the remote Linode server after files are uploaded.
# Installs Docker, configures UFW, seeds AdGuard config, starts the stack.
#
# Called by deploy.sh — not meant to be run manually.
# Args: $1 = AdGuard password bcrypt hash
#       $2 = AdGuard username
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

AG_PASS_HASH="${1:-}"
ADGUARD_USER="${2:-admin}"
WIREHOLE_DIR="/opt/wirehole"

echo "=== [bootstrap] Starting wirehole server setup ==="

# ── 1. System update ──────────────────────────────────────────────────────────
echo "--- Updating system packages ---"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get upgrade -y -qq
apt-get install -y -qq \
  curl wget git jq ufw \
  ca-certificates gnupg lsb-release \
  openssl \
  fail2ban unattended-upgrades apt-listchanges

# ── 2. Install Docker (official repo) ────────────────────────────────────────
echo "--- Installing Docker ---"
if ! command -v docker &>/dev/null; then
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/debian/gpg \
    | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
  chmod a+r /etc/apt/keyrings/docker.gpg

  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
    https://download.docker.com/linux/debian $(lsb_release -cs) stable" \
    > /etc/apt/sources.list.d/docker.list

  apt-get update -qq
  apt-get install -y -qq docker-ce docker-ce-cli containerd.io docker-compose-plugin
  systemctl enable --now docker
  echo "Docker installed: $(docker --version)"
else
  echo "Docker already installed: $(docker --version)"
fi

# ── 3. Kernel modules for WireGuard ──────────────────────────────────────────
echo "--- Loading kernel modules ---"
modprobe wireguard 2>/dev/null || true
modprobe iptable_raw 2>/dev/null || true
modprobe ip6table_raw 2>/dev/null || true
# Persist modules across reboots
echo -e "wireguard\niptable_raw\nip6table_raw" > /etc/modules-load.d/wirehole.conf

# Enable IP forwarding
sysctl -w net.ipv4.ip_forward=1
sysctl -w net.ipv6.conf.all.forwarding=1
grep -qxF 'net.ipv4.ip_forward=1' /etc/sysctl.conf || echo 'net.ipv4.ip_forward=1' >> /etc/sysctl.conf
grep -qxF 'net.ipv6.conf.all.forwarding=1' /etc/sysctl.conf || echo 'net.ipv6.conf.all.forwarding=1' >> /etc/sysctl.conf

# ── 4. UFW firewall ───────────────────────────────────────────────────────────
echo "--- Configuring UFW firewall ---"
# Load .env to get WG_PORT and OVPN_PORT
WG_PORT="$(grep '^WG_PORT=' "${WIREHOLE_DIR}/.env" 2>/dev/null | cut -d= -f2 || echo 51820)"
OVPN_PORT="$(grep '^OVPN_PORT=' "${WIREHOLE_DIR}/.env" 2>/dev/null | cut -d= -f2 || echo 1194)"

ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp    comment 'SSH'
ufw allow "${WG_PORT}/udp"   comment 'WireGuard'
ufw allow "${OVPN_PORT}/udp" comment 'OpenVPN UDP'
ufw allow 443/tcp              comment 'OpenVPN TCP (hotel/airport)'
# UFW needs to allow forwarding for VPN traffic
sed -i 's/^DEFAULT_FORWARD_POLICY="DROP"/DEFAULT_FORWARD_POLICY="ACCEPT"/' /etc/default/ufw

# Add NAT masquerade rule for WireGuard (10.6.0.0) and OpenVPN (10.7.0.0) traffic
PRIMARY_IF=$(ip route | grep '^default' | awk '{print $5}' | head -1)
UFW_BEFORE="/etc/ufw/before.rules"
if ! grep -q "WIREHOLE MASQUERADE" "$UFW_BEFORE"; then
  sed -i "1i\
# WIREHOLE MASQUERADE\n\
*nat\n\
:POSTROUTING ACCEPT [0:0]\n\
-A POSTROUTING -s 10.6.0.0/24 -o ${PRIMARY_IF} -j MASQUERADE\n\
-A POSTROUTING -s 10.7.0.0/24 -o ${PRIMARY_IF} -j MASQUERADE\n\
-A POSTROUTING -s 10.8.0.0/24 -o ${PRIMARY_IF} -j MASQUERADE\n\
COMMIT\n" "$UFW_BEFORE"
fi

ufw --force enable
echo "UFW status:"
ufw status verbose

# ── 5. Server hardening ───────────────────────────────────────────────────────
echo "--- Hardening SSH ---"
SSH_CONF="/etc/ssh/sshd_config"

# Disable password authentication (key-only)
sed -i 's/^#*PasswordAuthentication.*/PasswordAuthentication no/' "$SSH_CONF"
sed -i 's/^#*ChallengeResponseAuthentication.*/ChallengeResponseAuthentication no/' "$SSH_CONF"
sed -i 's/^#*PermitRootLogin.*/PermitRootLogin prohibit-password/' "$SSH_CONF"

# Reduce MaxAuthTries and session limits
grep -qxF 'MaxAuthTries 3' "$SSH_CONF" || echo 'MaxAuthTries 3' >> "$SSH_CONF"
grep -qxF 'LoginGraceTime 30' "$SSH_CONF" || echo 'LoginGraceTime 30' >> "$SSH_CONF"
grep -qxF 'ClientAliveInterval 300' "$SSH_CONF" || echo 'ClientAliveInterval 300' >> "$SSH_CONF"
grep -qxF 'ClientAliveCountMax 2' "$SSH_CONF" || echo 'ClientAliveCountMax 2' >> "$SSH_CONF"

systemctl restart sshd
echo "SSH hardened (key-only auth, MaxAuthTries=3)"

echo "--- Configuring fail2ban ---"
cat > /etc/fail2ban/jail.local <<'FAIL2BAN'
[DEFAULT]
bantime  = 1h
findtime = 10m
maxretry = 5

[sshd]
enabled  = true
port     = ssh
backend  = systemd
maxretry = 3
bantime  = 24h
FAIL2BAN

systemctl enable --now fail2ban
echo "fail2ban enabled (SSH: 3 retries → 24h ban)"

echo "--- Enabling unattended security upgrades ---"
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'AUTOUPGRADE'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
AUTOUPGRADE

cat > /etc/apt/apt.conf.d/50unattended-upgrades <<'SECUPGRADE'
Unattended-Upgrade::Allowed-Origins {
    "${distro_id}:${distro_codename}-security";
};
Unattended-Upgrade::AutoFixInterruptedDpkg "true";
Unattended-Upgrade::Remove-Unused-Dependencies "true";
Unattended-Upgrade::Automatic-Reboot "false";
SECUPGRADE
echo "Unattended security upgrades configured"

echo "--- Applying sysctl network hardening ---"
cat > /etc/sysctl.d/99-wirehole-harden.conf <<'SYSCTL'
# ── Network hardening ─────────────────────────────────────────────────────────
# SYN flood protection
net.ipv4.tcp_syncookies = 1

# Ignore ICMP redirects (prevent MITM)
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0

# Disable IP source routing
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0

# Log suspicious packets (martians)
net.ipv4.conf.all.log_martians = 1
net.ipv4.conf.default.log_martians = 1

# Ignore broadcast pings (Smurf attack)
net.ipv4.icmp_echo_ignore_broadcasts = 1

# Ignore bogus ICMP error responses
net.ipv4.icmp_ignore_bogus_error_responses = 1

# Reverse path filtering
net.ipv4.conf.default.rp_filter = 1
SYSCTL

sysctl --system > /dev/null
echo "sysctl hardening applied"

echo "--- Seeding AdGuard Home config ---"
mkdir -p "${WIREHOLE_DIR}/adguard/opt-adguard-conf"

# Only write config if it doesn't exist (preserve existing AdGuard data)
AG_CONF="${WIREHOLE_DIR}/adguard/opt-adguard-conf/AdGuardHome.yaml"
if [[ ! -f "$AG_CONF" ]]; then
  # Replace placeholder hash in template
  sed "s|ADGUARD_PASSWORD_HASH_PLACEHOLDER|${AG_PASS_HASH}|g; \
       s|ADGUARD_USER_PLACEHOLDER|${ADGUARD_USER}|g" \
    "${WIREHOLE_DIR}/adguard/AdGuardHome.yaml.template" \
    > "$AG_CONF"
  echo "AdGuard config seeded"
else
  echo "AdGuard config already exists — skipping seed"
fi

# ── 8. OpenVPN PKI initialisation ────────────────────────────────────────────
echo "--- Initialising OpenVPN PKI ---"
mkdir -p "${WIREHOLE_DIR}/openvpn"

SERVER_URL="$(grep '^SERVERURL=' "${WIREHOLE_DIR}/.env" | cut -d= -f2)"

if [[ ! -f "${WIREHOLE_DIR}/openvpn/openvpn.conf" ]]; then
  # Detect public IP if SERVERURL is still 'auto'
  if [[ "$SERVER_URL" == "auto" ]] || [[ -z "$SERVER_URL" ]]; then
    SERVER_URL="$(curl -s https://api.ipify.org || curl -s https://ifconfig.me)"
    echo "Auto-detected public IP: ${SERVER_URL}"
  fi

  echo "Generating PKI (this takes ~30 seconds)..."

  # 1. Generate server config
  docker run --rm \
    -v "${WIREHOLE_DIR}/openvpn:/etc/openvpn" \
    kylemanna/openvpn \
    ovpn_genconfig \
      -u "udp://${SERVER_URL}:${OVPN_PORT}" \
      -n 10.2.0.100 \
      -s 10.7.0.0/24 \
      -d

  # 2. Initialise PKI (non-interactive)
  docker run --rm \
    -v "${WIREHOLE_DIR}/openvpn:/etc/openvpn" \
    -e EASYRSA_BATCH=1 \
    -e EASYRSA_REQ_CN="wirehole-ca" \
    kylemanna/openvpn \
    ovpn_initpki nopass

  echo "OpenVPN PKI initialised"
else
  echo "OpenVPN openvpn.conf already exists — skipping PKI init"
fi

# Generate TCP server config (hotel/airport fallback on TCP 443)
# Derived from openvpn.conf — changes proto, port, and subnet only.
TCP_CONF="${WIREHOLE_DIR}/openvpn/openvpn-tcp.conf"
if [[ ! -f "$TCP_CONF" ]]; then
  echo "Generating TCP server config (port 443)..."
  sed \
    -e 's/^proto udp.*/proto tcp/' \
    -e 's/^port [0-9]*/port 443/' \
    -e 's/10\.7\.0\.0 255\.255\.255\.0/10.8.0.0 255.255.255.0/' \
    "${WIREHOLE_DIR}/openvpn/openvpn.conf" > "$TCP_CONF"
  # TCP-specific tuning
  echo 'tcp-nodelay' >> "$TCP_CONF"
  echo 'sndbuf 0'    >> "$TCP_CONF"
  echo 'rcvbuf 0'    >> "$TCP_CONF"
  echo "TCP config generated: ${TCP_CONF}"
else
  echo "openvpn-tcp.conf already exists — skipping"
fi

# Generate all 52 client profiles
echo "--- Generating OpenVPN client profiles ---"
bash "${WIREHOLE_DIR}/scripts/gen-openvpn-clients.sh"

# ── 9. Fix permissions ────────────────────────────────────────────────────────
echo "--- Setting permissions ---"
mkdir -p "${WIREHOLE_DIR}/wireguard"
chown -R 1000:1000 "${WIREHOLE_DIR}/wireguard" "${WIREHOLE_DIR}/adguard"

# Setup Unbound root.hints to avoid startup crashes if they don't exist
UNBOUND_DIR="${WIREHOLE_DIR}/unbound"
if [[ ! -f "${UNBOUND_DIR}/root.hints" ]]; then
  echo "Downloading root.hints for Unbound..."
  curl -sS -o "${UNBOUND_DIR}/root.hints" https://www.internic.net/domain/named.cache || true
fi
if [[ ! -f "${UNBOUND_DIR}/root.key" ]]; then
  echo "Generating Unbound root.key..."
  docker run --rm -v "${UNBOUND_DIR}:/opt/unbound/etc/unbound" mvance/unbound:latest unbound-anchor -a /opt/unbound/etc/unbound/root.key || true
fi
chown -R 1000:1000 "$UNBOUND_DIR"

# ── 10. Start the stack ───────────────────────────────────────────────────────
echo "--- Starting wirehole stack ---"
cd "$WIREHOLE_DIR"
docker compose pull --quiet
docker compose up -d

echo ""
echo "=== [bootstrap] Done! Containers starting... ==="
echo ""
docker compose ps
