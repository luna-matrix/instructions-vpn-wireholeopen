#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# wirehole/deploy.sh
#
# One-shot deployment of a WireGuard + AdGuard Home + Unbound VPN server
# on a Linode (Akamai Cloud) Nanode.
#
# Usage:
#   bash deploy.sh [--token <LINODE_TOKEN>] [--label <server-name>]
#
# Requirements (local machine):
#   • Python 3 + pip  (for linode-cli)
#   • ssh + ssh-keygen
#   • curl, jq, openssl
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

# ── Colours ───────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'

info()    { echo -e "${CYAN}[INFO]${RESET}  $*"; }
success() { echo -e "${GREEN}[OK]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${RESET}  $*"; }
error()   { echo -e "${RED}[ERROR]${RESET} $*" >&2; exit 1; }
banner()  { echo -e "\n${BOLD}${CYAN}═══ $* ═══${RESET}\n"; }

# ── Defaults ──────────────────────────────────────────────────────────────────
LINODE_REGION="${LINODE_REGION:-id-cgk}"
LINODE_PLAN="${LINODE_PLAN:-g6-nanode-1}"
LINODE_IMAGE="${LINODE_IMAGE:-linode/debian12}"
LINODE_LABEL="${LINODE_LABEL:-wirehole}"
WG_PORT="${WG_PORT:-51820}"
TZ="${TZ:-Asia/Jakarta}"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# All 52 peers (13 users × 4 profiles)
DEFAULT_PEERS="ton-laptop1,ton-laptop2,ton-phone1,ton-phone2,\
ton-backup-laptop1,ton-backup-laptop2,ton-backup-phone1,ton-backup-phone2,\
jenny-laptop1,jenny-laptop2,jenny-phone1,jenny-phone2,\
tsany-laptop1,tsany-laptop2,tsany-phone1,tsany-phone2,\
ale-laptop1,ale-laptop2,ale-phone1,ale-phone2,\
akmal-laptop1,akmal-laptop2,akmal-phone1,akmal-phone2,\
sharon-laptop1,sharon-laptop2,sharon-phone1,sharon-phone2,\
eric-laptop1,eric-laptop2,eric-phone1,eric-phone2,\
tari-laptop1,tari-laptop2,tari-phone1,tari-phone2,\
tt1-laptop1,tt1-laptop2,tt1-phone1,tt1-phone2,\
tt2-laptop1,tt2-laptop2,tt2-phone1,tt2-phone2,\
supatcha-laptop1,supatcha-laptop2,supatcha-phone1,supatcha-phone2,\
palm-laptop1,palm-laptop2,palm-phone1,palm-phone2,\
spare-laptop1,spare-laptop2,spare-phone1,spare-phone2"

PEERS="${PEERS:-$DEFAULT_PEERS}"
# LSIO Wireguard only accepts alphanumeric for peer names
PEERS="${PEERS//-/}"

# ── Argument parsing ──────────────────────────────────────────────────────────
LINODE_TOKEN=""
while [[ $# -gt 0 ]]; do
  case $1 in
    --token)   LINODE_TOKEN="$2"; shift 2 ;;
    --label)   LINODE_LABEL="$2"; shift 2 ;;
    --region)  LINODE_REGION="$2"; shift 2 ;;
    --peers)   PEERS="$2"; shift 2 ;;
    *)         error "Unknown argument: $1" ;;
  esac
done

# ─────────────────────────────────────────────────────────────────────────────
banner "wirehole — VPN Deployment Script"
echo "  Stack:   WireGuard + OpenVPN + AdGuard Home + Unbound"
echo "  Target:  Linode ${LINODE_PLAN} in ${LINODE_REGION}"
echo "  Peers:   $(echo "$PEERS" | tr ',' '\n' | wc -l | tr -d ' ') configured"
echo ""

# ── Step 1: Check / install prerequisites ─────────────────────────────────────
banner "Step 1: Checking prerequisites"

check_cmd() {
  if ! command -v "$1" &>/dev/null; then
    echo "$1 not found"; return 1
  fi
  success "$1 found"
}

check_cmd ssh   || error "ssh is required. Install OpenSSH."
check_cmd ssh-keygen || error "ssh-keygen is required."
check_cmd curl  || error "curl is required."
check_cmd jq    || error "jq is required. Install with: brew install jq / apt install jq"
check_cmd openssl || error "openssl is required."

# Install linode-cli if missing
if ! command -v linode-cli &>/dev/null; then
  warn "linode-cli not found. Attempting to install via pip..."
  if ! command -v pip3 &>/dev/null; then
    error "pip3 is required to install linode-cli. Install Python 3 first."
  fi
  pip3 install linode-cli --quiet
  success "linode-cli installed"
else
  success "linode-cli found"
fi

# ── Step 2: Linode API token ───────────────────────────────────────────────────
banner "Step 2: Linode API token"

if [[ -z "$LINODE_TOKEN" ]]; then
  if [[ -f "$REPO_DIR/.env" ]]; then
    # shellcheck disable=SC1090
    LINODE_TOKEN="$(grep '^LINODE_TOKEN=' "$REPO_DIR/.env" | cut -d= -f2- | tr -d '"')"
  fi
fi

if [[ -z "$LINODE_TOKEN" ]]; then
  echo ""
  echo "  You need a Linode Personal Access Token with 'Read/Write' Linodes scope."
  echo "  Create one at: https://cloud.linode.com/profile/tokens"
  echo ""
  read -rsp "  Enter your Linode token: " LINODE_TOKEN
  echo ""
fi

[[ -z "$LINODE_TOKEN" ]] && error "Linode token is required."

# Validate token
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
  -H "Authorization: Bearer $LINODE_TOKEN" \
  "https://api.linode.com/v4/profile")
[[ "$HTTP_CODE" == "200" ]] || error "Invalid Linode token (HTTP $HTTP_CODE)"
success "Token validated"

# ── Step 3: SSH key ───────────────────────────────────────────────────────────
banner "Step 3: SSH key"

SSH_KEY_PATH="$HOME/.ssh/wirehole_ed25519"
if [[ ! -f "$SSH_KEY_PATH" ]]; then
  info "Generating new SSH key for wirehole at $SSH_KEY_PATH"
  ssh-keygen -t ed25519 -f "$SSH_KEY_PATH" -N "" -C "wirehole-deploy"
  success "SSH key generated"
else
  success "Using existing SSH key: $SSH_KEY_PATH"
fi

PUB_KEY="$(cat "${SSH_KEY_PATH}.pub")"

# ── Step 4: AdGuard admin password ────────────────────────────────────────────
banner "Step 4: AdGuard admin password"

ADGUARD_USER="${ADGUARD_USER:-admin}"
AG_PASS_HASH=""

if [[ -f "$REPO_DIR/.env" ]]; then
  AG_PASS_HASH="$(grep '^ADGUARD_PASSWORD_HASH=' "$REPO_DIR/.env" 2>/dev/null | cut -d= -f2- | tr -d '"')"
fi

if [[ -z "$AG_PASS_HASH" ]]; then
  echo ""
  echo "  AdGuard Home admin credentials:"
  echo "  Username: ${ADGUARD_USER}"
  read -rsp "  Choose a password: " AG_PASS
  echo ""

  # Generate bcrypt hash using htpasswd if available, else python
  if command -v htpasswd &>/dev/null; then
    AG_PASS_HASH="$(htpasswd -bnBC 10 "" "$AG_PASS" | tr -d ':\n')"
  elif command -v python3 &>/dev/null; then
    AG_PASS_HASH="$(python3 -c "import bcrypt; print(bcrypt.hashpw(b'${AG_PASS}', bcrypt.gensalt(rounds=10)).decode())" 2>/dev/null || true)"
  fi

  if [[ -z "$AG_PASS_HASH" ]]; then
    warn "Could not generate bcrypt hash locally. You will need to set the password via the web UI on first boot."
    AG_PASS_HASH='$2y$10$PLACEHOLDER_CHANGE_ME_VIA_ADGUARD_UI'
  fi
  success "Password hash generated"
fi

# ── Step 5: Create .env ───────────────────────────────────────────────────────
banner "Step 5: Generating .env"

cat > "$REPO_DIR/.env" <<EOF
# Auto-generated by deploy.sh — $(date -u '+%Y-%m-%dT%H:%M:%SZ')
# DO NOT commit this file to git.

SERVERURL=auto
WG_PORT=${WG_PORT}
TZ=${TZ}
PUID=1000
PGID=1000

PEERS=${PEERS}

ADGUARD_USER=${ADGUARD_USER}
ADGUARD_PASSWORD_HASH=${AG_PASS_HASH}

LINODE_TOKEN=${LINODE_TOKEN}
LINODE_REGION=${LINODE_REGION}
LINODE_PLAN=${LINODE_PLAN}
LINODE_IMAGE=${LINODE_IMAGE}
LINODE_LABEL=${LINODE_LABEL}
EOF
success ".env written"

# ── Step 6: Create Linode ──────────────────────────────────────────────────────
banner "Step 6: Provisioning Linode in ${LINODE_REGION}"

# Check if a Linode with this label already exists
EXISTING_ID=$(curl -s \
  -H "Authorization: Bearer $LINODE_TOKEN" \
  "https://api.linode.com/v4/linode/instances?filter=%7B%22label%22%3A%22${LINODE_LABEL}%22%7D" \
  | jq -r '.data[0].id // empty')

if [[ -n "$EXISTING_ID" ]]; then
  LINODE_IP=$(curl -s \
    -H "Authorization: Bearer $LINODE_TOKEN" \
    "https://api.linode.com/v4/linode/instances/${EXISTING_ID}" \
    | jq -r '.ipv4[0]')
  warn "Linode '${LINODE_LABEL}' already exists (ID: ${EXISTING_ID}, IP: ${LINODE_IP}). Skipping creation."
else
  info "Creating Linode '${LINODE_LABEL}' (${LINODE_PLAN})..."

  ROOT_PASS="$(openssl rand -base64 32)"

  RESPONSE=$(curl -s -X POST "https://api.linode.com/v4/linode/instances" \
    -H "Authorization: Bearer $LINODE_TOKEN" \
    -H "Content-Type: application/json" \
    -d "{
      \"label\": \"${LINODE_LABEL}\",
      \"region\": \"${LINODE_REGION}\",
      \"type\": \"${LINODE_PLAN}\",
      \"image\": \"${LINODE_IMAGE}\",
      \"root_pass\": \"${ROOT_PASS}\",
      \"authorized_keys\": [\"${PUB_KEY}\"],
      \"booted\": true,
      \"tags\": [\"wirehole\"]
    }")

  LINODE_ID=$(echo "$RESPONSE" | jq -r '.id // empty')
  [[ -z "$LINODE_ID" ]] && error "Linode creation failed: $(echo "$RESPONSE" | jq -r '.errors[0].reason // .')"

  success "Linode created (ID: ${LINODE_ID})"
  info "Waiting for Linode to boot..."

  # Poll until status = running
  for i in $(seq 1 30); do
    STATUS=$(curl -s \
      -H "Authorization: Bearer $LINODE_TOKEN" \
      "https://api.linode.com/v4/linode/instances/${LINODE_ID}" \
      | jq -r '.status')
    if [[ "$STATUS" == "running" ]]; then
      break
    fi
    echo -n "  [${i}/30] Status: ${STATUS} — waiting 10s..."
    sleep 10
    echo ""
  done

  LINODE_IP=$(curl -s \
    -H "Authorization: Bearer $LINODE_TOKEN" \
    "https://api.linode.com/v4/linode/instances/${LINODE_ID}" \
    | jq -r '.ipv4[0]')

  success "Linode is running at ${LINODE_IP}"

  # Update .env with actual IP
  sed -i.bak "s|^SERVERURL=auto|SERVERURL=${LINODE_IP}|" "$REPO_DIR/.env" && rm -f "$REPO_DIR/.env.bak"
fi

# ── Step 7: Configure Linode firewall ─────────────────────────────────────────
banner "Step 7: Configuring Linode Cloud Firewall"

FIREWALL_RULES='{
  "inbound": [
    {"action":"ACCEPT","protocol":"TCP","ports":"22","addresses":{"ipv4":["0.0.0.0/0"],"ipv6":["::/0"]},"label":"ssh"},
    {"action":"ACCEPT","protocol":"UDP","ports":"'${WG_PORT}'","addresses":{"ipv4":["0.0.0.0/0"],"ipv6":["::/0"]},"label":"wireguard"},
    {"action":"ACCEPT","protocol":"UDP","ports":"'${OVPN_PORT:-1194}'","addresses":{"ipv4":["0.0.0.0/0"],"ipv6":["::/0"]},"label":"openvpn-udp"},
    {"action":"ACCEPT","protocol":"TCP","ports":"443","addresses":{"ipv4":["0.0.0.0/0"],"ipv6":["::/0"]},"label":"openvpn-tcp-hotel"}
  ],
  "inbound_policy": "DROP",
  "outbound": [],
  "outbound_policy": "ACCEPT"
}'

FW_RESPONSE=$(curl -s -X POST "https://api.linode.com/v4/networking/firewalls" \
  -H "Authorization: Bearer $LINODE_TOKEN" \
  -H "Content-Type: application/json" \
  -d "{
    \"label\": \"${LINODE_LABEL}-fw\",
    \"rules\": ${FIREWALL_RULES},
    \"devices\": {\"linodes\": [${LINODE_ID:-0}]}
  }")

FW_ID=$(echo "$FW_RESPONSE" | jq -r '.id // empty')
if [[ -n "$FW_ID" ]]; then
  success "Linode Cloud Firewall created (ID: ${FW_ID})"
else
  warn "Could not create Cloud Firewall automatically. Configure manually in Linode Cloud Manager."
fi

# ── Step 8: Wait for SSH ──────────────────────────────────────────────────────
banner "Step 8: Waiting for SSH on ${LINODE_IP}"

SSH_OPTS="-i ${SSH_KEY_PATH} -o StrictHostKeyChecking=no -o ConnectTimeout=5 -o BatchMode=yes"

for i in $(seq 1 24); do
  if ssh $SSH_OPTS root@"${LINODE_IP}" "true" 2>/dev/null; then
    success "SSH is ready"
    break
  fi
  echo "  [${i}/24] Not ready yet — waiting 10s..."
  sleep 10
done

# ── Step 9: Remote bootstrap ──────────────────────────────────────────────────
banner "Step 9: Bootstrapping remote server"

# Build AdGuard YAML config substituting the hash and peers count
PEER_COUNT="$(echo "$PEERS" | tr ',' '\n' | wc -l | tr -d ' ')"

# Upload project files
info "Uploading wirehole files to ${LINODE_IP}..."
rsync -az --exclude='.git' --exclude='wireguard/' --exclude='adguard/' \
  -e "ssh $SSH_OPTS" \
  "$REPO_DIR/" "root@${LINODE_IP}:/opt/wirehole/"
success "Files uploaded"

# Run bootstrap on remote
ssh $SSH_OPTS root@"${LINODE_IP}" "bash /opt/wirehole/scripts/bootstrap.sh '${AG_PASS_HASH:-}' '${ADGUARD_USER}'"

# ── Step 10: Show QR codes ────────────────────────────────────────────────────
banner "Step 10: Fetching WireGuard QR codes"

info "Waiting 30 seconds for containers to start..."
sleep 30

ssh $SSH_OPTS root@"${LINODE_IP}" \
  "docker logs wireguard 2>&1 | grep -A 50 'QR code'" || \
  warn "Could not fetch QR codes yet. Run: ssh -i ${SSH_KEY_PATH} root@${LINODE_IP} 'docker logs wireguard 2>&1 | grep -A 50 QR'"

# ── Done ──────────────────────────────────────────────────────────────────────
banner "Deployment Complete"
echo ""
echo "  Server IP     : ${LINODE_IP}"
echo "  SSH            : ssh -i ${SSH_KEY_PATH} root@${LINODE_IP}"
echo "  AdGuard UI     : http://10.2.0.100:3000  (connect via WireGuard/OpenVPN first)"
echo "  WireGuard port : ${WG_PORT}/udp"
echo "  OpenVPN port   : ${OVPN_PORT:-1194}/udp"
echo ""
echo "  Client management:"
echo "    WireGuard — ./peer.sh add <name>       # new WireGuard peer"
echo "    OpenVPN   — ./peer.sh ovpn-add <name>  # new OpenVPN client"
echo "    OpenVPN   — ./peer.sh ovpn-get <name>  # download .ovpn file"
echo ""
echo "  Config files on server:"
echo "    WireGuard : /opt/wirehole/wireguard/peer_<name>/"
echo "    OpenVPN   : /opt/wirehole/openvpn/clients/<name>.ovpn"
echo ""
echo "  Bulk download all configs:"
echo "    rsync -az -e 'ssh -i ${SSH_KEY_PATH}' root@${LINODE_IP}:/opt/wirehole/wireguard/ ./wireguard-configs/"
echo "    rsync -az -e 'ssh -i ${SSH_KEY_PATH}' root@${LINODE_IP}:/opt/wirehole/openvpn/clients/ ./ovpn-configs/"
echo ""
success "Enjoy your private VPN! 🔐"
