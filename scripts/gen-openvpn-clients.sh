#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# wirehole/scripts/gen-openvpn-clients.sh
#
# Generates .ovpn client profiles for all 52 peers using the existing PKI.
# Safe to re-run — skips peers whose cert already exists.
#
# Requires: kylemanna/openvpn image + initialised PKI at $WIREHOLE_DIR/openvpn
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

WIREHOLE_DIR="${WIREHOLE_DIR:-/opt/wirehole}"
CLIENTS_DIR="${WIREHOLE_DIR}/openvpn/clients"
mkdir -p "$CLIENTS_DIR"

# All 52 peers — must match the PEERS list in .env
ALL_PEERS=(
  ton-laptop1 ton-laptop2 ton-phone1 ton-phone2
  ton-backup-laptop1 ton-backup-laptop2 ton-backup-phone1 ton-backup-phone2
  jenny-laptop1 jenny-laptop2 jenny-phone1 jenny-phone2
  tsany-laptop1 tsany-laptop2 tsany-phone1 tsany-phone2
  ale-laptop1 ale-laptop2 ale-phone1 ale-phone2
  akmal-laptop1 akmal-laptop2 akmal-phone1 akmal-phone2
  sharon-laptop1 sharon-laptop2 sharon-phone1 sharon-phone2
  eric-laptop1 eric-laptop2 eric-phone1 eric-phone2
  tari-laptop1 tari-laptop2 tari-phone1 tari-phone2
  tt1-laptop1 tt1-laptop2 tt1-phone1 tt1-phone2
  tt2-laptop1 tt2-laptop2 tt2-phone1 tt2-phone2
  supatcha-laptop1 supatcha-laptop2 supatcha-phone1 supatcha-phone2
  palm-laptop1 palm-laptop2 palm-phone1 palm-phone2
  spare-laptop1 spare-laptop2 spare-phone1 spare-phone2
)

TOTAL=${#ALL_PEERS[@]}
GENERATED=0
SKIPPED=0

echo "Generating OpenVPN profiles for ${TOTAL} clients..."
echo ""

for PEER in "${ALL_PEERS[@]}"; do
  UDP_FILE="${CLIENTS_DIR}/${PEER}-udp.ovpn"
  TCP_FILE="${CLIENTS_DIR}/${PEER}-tcp.ovpn"

  # ── UDP profile (standard, fast) ─────────────────────────────────────────
  if [[ -f "$UDP_FILE" ]]; then
    echo "  [skip]  ${PEER}-udp.ovpn already exists"
    ((SKIPPED++)) || true
  else
    echo -n "  [gen]   ${PEER}-udp.ovpn ... "

    # Build cert (shared between UDP and TCP — only needed once per peer)
    docker run --rm \
      -v "${WIREHOLE_DIR}/openvpn:/etc/openvpn" \
      -e EASYRSA_BATCH=1 \
      kylemanna/openvpn \
      easyrsa build-client-full "${PEER}" nopass 2>/dev/null

    # Export inline profile
    docker run --rm \
      -v "${WIREHOLE_DIR}/openvpn:/etc/openvpn" \
      kylemanna/openvpn \
      ovpn_getclient "${PEER}" > "${UDP_FILE}"

    echo "done"
    ((GENERATED++)) || true
  fi

  # ── TCP profile (hotel/airport fallback, port 443) ────────────────────────
  if [[ -f "$TCP_FILE" ]]; then
    echo "  [skip]  ${PEER}-tcp.ovpn already exists"
  elif [[ -f "$UDP_FILE" ]]; then
    echo -n "  [gen]   ${PEER}-tcp.ovpn (TCP 443) ... "
    # Derive TCP profile from UDP: swap proto + port
    sed \
      -e 's/^proto udp$/proto tcp/' \
      -e 's/^\(remote [^ ]*\) [0-9]*$/\1 443/' \
      "$UDP_FILE" > "$TCP_FILE"
    # Add TCP keepalive hint (prevents hotel captive portal timeouts)
    echo 'keepalive 10 60' >> "$TCP_FILE"
    echo "done"
  fi
done

echo ""
echo "OpenVPN profiles: ${GENERATED} certs generated, ${SKIPPED} already existed."
echo "Files saved to: ${CLIENTS_DIR}/"
echo ""

# Create per-user zip bundles (4 UDP + 4 TCP = 8 files per user)
if command -v zip &>/dev/null; then
  echo "Creating per-user zip bundles (UDP + TCP profiles)..."
  cd "$CLIENTS_DIR"

  declare -A USERS=(
    [ton]="ton"
    [ton-backup]="ton-backup"
    [jenny]="jenny"
    [tsany]="tsany"
    [ale]="ale"
    [akmal]="akmal"
    [sharon]="sharon"
    [eric]="eric"
    [tari]="tari"
    [tt1]="tt1"
    [tt2]="tt2"
    [supatcha]="supatcha"
    [palm]="palm"
    [spare]="spare"
  )

  mkdir -p bundles
  for USER in "${!USERS[@]}"; do
    PREFIX="${USERS[$USER]}"
    FILES=()
    for DEVICE in laptop1 laptop2 phone1 phone2; do
      for PROTO in udp tcp; do
        F="${PREFIX}-${DEVICE}-${PROTO}.ovpn"
        [[ -f "$F" ]] && FILES+=("$F")
      done
    done
    if [[ ${#FILES[@]} -gt 0 ]]; then
      zip -q "bundles/${USER}-openvpn.zip" "${FILES[@]}"
      echo "  bundled: bundles/${USER}-openvpn.zip (${#FILES[@]} profiles)"
    fi
  done
  echo "Bundles ready: ${CLIENTS_DIR}/bundles/"
else
  echo "(zip not available — skipping bundle creation)"
fi
