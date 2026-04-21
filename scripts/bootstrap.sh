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
  openssl bcrypt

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
# Load .env to get WG_PORT
WG_PORT="$(grep '^WG_PORT=' "${WIREHOLE_DIR}/.env" 2>/dev/null | cut -d= -f2 || echo 51820)"

ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp    comment 'SSH'
ufw allow "${WG_PORT}/udp" comment 'WireGuard'
# UFW needs to allow forwarding for VPN traffic
sed -i 's/^DEFAULT_FORWARD_POLICY="DROP"/DEFAULT_FORWARD_POLICY="ACCEPT"/' /etc/default/ufw

# Add NAT masquerade rule for VPN traffic
PRIMARY_IF=$(ip route | grep '^default' | awk '{print $5}' | head -1)
UFW_BEFORE="/etc/ufw/before.rules"
if ! grep -q "WIREHOLE MASQUERADE" "$UFW_BEFORE"; then
  sed -i "1i\
# WIREHOLE MASQUERADE\n\
*nat\n\
:POSTROUTING ACCEPT [0:0]\n\
-A POSTROUTING -s 10.6.0.0/24 -o ${PRIMARY_IF} -j MASQUERADE\n\
COMMIT\n" "$UFW_BEFORE"
fi

ufw --force enable
echo "UFW status:"
ufw status verbose

# ── 5. Seed AdGuard config ───────────────────────────────────────────────────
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

# ── 6. Fix permissions ────────────────────────────────────────────────────────
echo "--- Setting permissions ---"
mkdir -p "${WIREHOLE_DIR}/wireguard"
chown -R 1000:1000 "${WIREHOLE_DIR}/wireguard" "${WIREHOLE_DIR}/adguard"

# ── 7. Start the stack ───────────────────────────────────────────────────────
echo "--- Starting wirehole stack ---"
cd "$WIREHOLE_DIR"
docker compose pull --quiet
docker compose up -d

echo ""
echo "=== [bootstrap] Done! Containers starting... ==="
echo ""
docker compose ps
