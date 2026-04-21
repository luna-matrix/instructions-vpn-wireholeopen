#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# wirehole/peer.sh — WireGuard peer (client) management
#
# Usage:
#   ./peer.sh add <peername>         Add a new peer, print QR + .conf
#   ./peer.sh remove <peername>      Remove a peer
#   ./peer.sh list                   List all configured peers
#   ./peer.sh qr <peername>          Print QR code for an existing peer
#   ./peer.sh get <peername>         Download peer .conf to current directory
#
# Run this from your LOCAL machine (it SSHs into the server automatically).
# Alternatively, run directly on the server: skip --remote flag.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'

info()    { echo -e "${CYAN}[INFO]${RESET}  $*"; }
success() { echo -e "${GREEN}[OK]${RESET}    $*"; }
error()   { echo -e "${RED}[ERROR]${RESET} $*" >&2; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${SCRIPT_DIR}/.env"

# Load .env
if [[ -f "$ENV_FILE" ]]; then
  # shellcheck disable=SC1090
  source <(grep -E '^(SERVERURL|WG_PORT|PEERS)=' "$ENV_FILE")
fi

SERVER_IP="${SERVERURL:-}"
SSH_KEY="${SSH_KEY_PATH:-$HOME/.ssh/wirehole_ed25519}"
SSH_OPTS="-i ${SSH_KEY} -o StrictHostKeyChecking=no -o BatchMode=yes"
WIREHOLE_DIR="/opt/wirehole"

# If no SERVERURL in .env, check if we're already on the server
if [[ -z "$SERVER_IP" ]] || [[ "$SERVER_IP" == "auto" ]]; then
  # Running on the server itself
  ON_SERVER=true
else
  ON_SERVER=false
fi

usage() {
  echo ""
  echo -e "${BOLD}wirehole peer manager${RESET}"
  echo ""
  echo "Usage: ./peer.sh <command> [peername]"
  echo ""
  echo "WireGuard commands:"
  echo "  add <name>         Generate a new WireGuard peer"
  echo "  remove <name>      Remove a peer (requires container restart)"
  echo "  list               List all active WireGuard peers"
  echo "  qr <name>          Print QR code for a WireGuard peer"
  echo "  get <name>         Download WireGuard peer .conf file"
  echo ""
  echo "OpenVPN commands:"
  echo "  ovpn-add <name>    Generate a new OpenVPN client certificate + .ovpn"
  echo "  ovpn-remove <name> Revoke an OpenVPN client certificate"
  echo "  ovpn-get <name>    Download OpenVPN .ovpn profile"
  echo "  ovpn-list          List all OpenVPN client profiles"
  echo ""
  echo "Naming convention: <username>-<device>"
  echo "  Examples: ton-laptop1, jenny-phone1, palm-laptop2"
  echo ""
}

remote_exec() {
  if [[ "$ON_SERVER" == true ]]; then
    bash -c "$1"
  else
    ssh $SSH_OPTS root@"${SERVER_IP}" "$1"
  fi
}

cmd_list() {
  info "Active WireGuard peers:"
  remote_exec "
    cd ${WIREHOLE_DIR}
    docker exec wireguard wg show 2>/dev/null | grep '^peer:' | awk '{print \"  \" \$2}' \
    || echo '  (WireGuard not running or no peers yet)'

    echo ''
    echo 'Peer config directories:'
    ls -1 ${WIREHOLE_DIR}/wireguard/ | grep '^peer_' | sed 's/^peer_/  /' | sort
  "
}

cmd_add() {
  local PEER_NAME="$1"
  [[ -z "$PEER_NAME" ]] && error "Peer name required. Usage: ./peer.sh add <name>"
  [[ "$PEER_NAME" =~ [^a-zA-Z0-9_-] ]] && error "Peer name must only contain letters, numbers, hyphens, underscores"

  info "Adding peer: ${PEER_NAME}"

  remote_exec "
    set -e
    cd ${WIREHOLE_DIR}

    # Read current PEERS from .env
    CURRENT_PEERS=\$(grep '^PEERS=' .env | cut -d= -f2-)

    # Check if peer already exists
    if echo \"\$CURRENT_PEERS\" | tr ',' '\n' | grep -qx '${PEER_NAME}'; then
      echo 'Peer ${PEER_NAME} already exists.'
      exit 0
    fi

    # Append new peer
    NEW_PEERS=\"\${CURRENT_PEERS},${PEER_NAME}\"
    sed -i \"s|^PEERS=.*|PEERS=\${NEW_PEERS}|\" .env

    # Restart wireguard container to pick up new peer
    docker compose up -d wireguard

    # Wait for container to generate config
    sleep 5

    echo ''
    echo '=== QR Code for ${PEER_NAME} ==='
    docker exec wireguard /app/show-peer ${PEER_NAME} 2>/dev/null \
      || docker logs wireguard 2>&1 | grep -A 50 'PEER ${PEER_NAME}' | head -60

    echo ''
    echo 'Config file location on server:'
    ls ${WIREHOLE_DIR}/wireguard/peer_${PEER_NAME}/ 2>/dev/null || echo '  (Not generated yet — try: ./peer.sh qr ${PEER_NAME})'
  "

  success "Peer '${PEER_NAME}' added."
  echo ""
  echo "  To download the config file:"
  echo "    ./peer.sh get ${PEER_NAME}"
}

cmd_remove() {
  local PEER_NAME="$1"
  [[ -z "$PEER_NAME" ]] && error "Peer name required. Usage: ./peer.sh remove <name>"

  echo -e "${YELLOW}WARNING: Removing peer '${PEER_NAME}'. This disconnects that client.${RESET}"
  read -rp "Continue? [y/N] " confirm
  [[ "$confirm" != "y" && "$confirm" != "Y" ]] && { echo "Cancelled."; exit 0; }

  info "Removing peer: ${PEER_NAME}"

  remote_exec "
    set -e
    cd ${WIREHOLE_DIR}

    # Remove from PEERS list
    CURRENT_PEERS=\$(grep '^PEERS=' .env | cut -d= -f2-)
    NEW_PEERS=\$(echo \"\$CURRENT_PEERS\" | tr ',' '\n' | grep -vx '${PEER_NAME}' | tr '\n' ',' | sed 's/,$//')
    sed -i \"s|^PEERS=.*|PEERS=\${NEW_PEERS}|\" .env

    # Remove peer config directory
    rm -rf ${WIREHOLE_DIR}/wireguard/peer_${PEER_NAME}

    # Restart to apply
    docker compose up -d wireguard

    echo 'Peer ${PEER_NAME} removed.'
  "

  success "Peer '${PEER_NAME}' removed."
}

cmd_qr() {
  local PEER_NAME="$1"
  [[ -z "$PEER_NAME" ]] && error "Peer name required. Usage: ./peer.sh qr <name>"

  info "QR code for peer: ${PEER_NAME}"
  remote_exec "docker exec wireguard /app/show-peer ${PEER_NAME} 2>/dev/null || \
    docker logs wireguard 2>&1 | grep -A 50 'PEER ${PEER_NAME} QR'" || \
    error "Could not fetch QR. Try: ssh -i ${SSH_KEY} root@${SERVER_IP} 'docker logs wireguard'"
}

cmd_get() {
  local PEER_NAME="$1"
  [[ -z "$PEER_NAME" ]] && error "Peer name required. Usage: ./peer.sh get <name>"

  if [[ "$ON_SERVER" == true ]]; then
    CONF="${WIREHOLE_DIR}/wireguard/peer_${PEER_NAME}/peer_${PEER_NAME}.conf"
    [[ -f "$CONF" ]] || error "Config not found: $CONF"
    cat "$CONF"
  else
    info "Downloading config for: ${PEER_NAME}"
    SRC="root@${SERVER_IP}:${WIREHOLE_DIR}/wireguard/peer_${PEER_NAME}/peer_${PEER_NAME}.conf"
    scp $SSH_OPTS "$SRC" "./${PEER_NAME}.conf"
    success "Saved to ./${PEER_NAME}.conf"
  fi
}

# ── OpenVPN commands ───────────────────────────────────────────────────────────────────
OVPN_DIR="${WIREHOLE_DIR:-/opt/wirehole}/openvpn"
OVPN_CLIENTS_DIR="${OVPN_DIR}/clients"

cmd_ovpn_add() {
  local PEER_NAME="$1"
  [[ -z "$PEER_NAME" ]] && error "Peer name required. Usage: ./peer.sh ovpn-add <name>"
  [[ "$PEER_NAME" =~ [^a-zA-Z0-9_-] ]] && error "Peer name must only contain letters, numbers, hyphens, underscores"

  info "Generating OpenVPN client: ${PEER_NAME}"

  remote_exec "
    set -e
    mkdir -p ${OVPN_DIR}/clients

    if [[ -f ${OVPN_DIR}/clients/${PEER_NAME}.ovpn ]]; then
      echo 'Client ${PEER_NAME} already exists.'
      exit 0
    fi

    # Build cert
    docker run --rm \
      -v ${OVPN_DIR}:/etc/openvpn \
      -e EASYRSA_BATCH=1 \
      kylemanna/openvpn \
      easyrsa build-client-full '${PEER_NAME}' nopass

    # Export .ovpn
    docker run --rm \
      -v ${OVPN_DIR}:/etc/openvpn \
      kylemanna/openvpn \
      ovpn_getclient '${PEER_NAME}' > ${OVPN_DIR}/clients/${PEER_NAME}.ovpn

    echo ''
    echo 'Profile saved: ${OVPN_DIR}/clients/${PEER_NAME}.ovpn'
  "

  success "OpenVPN client '${PEER_NAME}' created."
  echo "  Download with: ./peer.sh ovpn-get ${PEER_NAME}"
}

cmd_ovpn_remove() {
  local PEER_NAME="$1"
  [[ -z "$PEER_NAME" ]] && error "Peer name required. Usage: ./peer.sh ovpn-remove <name>"

  echo -e "${YELLOW}WARNING: Revoking OpenVPN cert for '${PEER_NAME}'.${RESET}"
  read -rp "Continue? [y/N] " confirm
  [[ "$confirm" != "y" && "$confirm" != "Y" ]] && { echo "Cancelled."; exit 0; }

  info "Revoking OpenVPN client: ${PEER_NAME}"

  remote_exec "
    set -e
    # Revoke cert and update CRL
    docker run --rm \
      -v ${OVPN_DIR}:/etc/openvpn \
      -e EASYRSA_BATCH=1 \
      kylemanna/openvpn \
      easyrsa revoke '${PEER_NAME}'

    docker run --rm \
      -v ${OVPN_DIR}:/etc/openvpn \
      -e EASYRSA_BATCH=1 \
      kylemanna/openvpn \
      easyrsa gen-crl

    # Remove .ovpn file
    rm -f ${OVPN_DIR}/clients/${PEER_NAME}.ovpn

    # Restart OpenVPN to pick up updated CRL
    docker restart openvpn

    echo 'Client ${PEER_NAME} revoked.'
  "

  success "OpenVPN client '${PEER_NAME}' revoked and disconnected."
}

cmd_ovpn_list() {
  info "OpenVPN client profiles on server:"
  remote_exec "
    ls ${OVPN_DIR}/clients/*.ovpn 2>/dev/null \
      | xargs -I{} basename {} .ovpn \
      | sed 's/^/  /' \
      | sort \
    || echo '  (no profiles found)'
  "
}

cmd_ovpn_get() {
  local PEER_NAME="$1"
  [[ -z "$PEER_NAME" ]] && error "Peer name required. Usage: ./peer.sh ovpn-get <name>"

  if [[ "$ON_SERVER" == true ]]; then
    OVPN_FILE="${OVPN_DIR}/clients/${PEER_NAME}.ovpn"
    [[ -f "$OVPN_FILE" ]] || error "Profile not found: $OVPN_FILE"
    cat "$OVPN_FILE"
  else
    info "Downloading OpenVPN profile: ${PEER_NAME}"
    SRC="root@${SERVER_IP}:${OVPN_DIR}/clients/${PEER_NAME}.ovpn"
    scp $SSH_OPTS "$SRC" "./${PEER_NAME}.ovpn"
    success "Saved to ./${PEER_NAME}.ovpn"
  fi
}

# ── Main ──────────────────────────────────────────────────────────────────────
COMMAND="${1:-}"
PEER_NAME="${2:-}"

case "$COMMAND" in
  add)         cmd_add         "$PEER_NAME" ;;
  remove)      cmd_remove      "$PEER_NAME" ;;
  list)        cmd_list ;;
  qr)          cmd_qr          "$PEER_NAME" ;;
  get)         cmd_get         "$PEER_NAME" ;;
  ovpn-add)    cmd_ovpn_add    "$PEER_NAME" ;;
  ovpn-remove) cmd_ovpn_remove "$PEER_NAME" ;;
  ovpn-get)    cmd_ovpn_get    "$PEER_NAME" ;;
  ovpn-list)   cmd_ovpn_list ;;
  *)           usage ;;
esac
