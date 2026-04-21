# 🔐 wirehole — Self-Hosted VPN Server

**WireGuard · OpenVPN · AdGuard Home · Unbound DNS**  
One command deploys a hardened, ad-blocking VPN on a Linode server in Jakarta.

---

## Table of Contents

1. [Architecture](#1-architecture)
2. [What you get](#2-what-you-get)
3. [Prerequisites](#3-prerequisites)
4. [Deployment](#4-deployment)
5. [After deployment — distribute configs](#5-after-deployment--distribute-configs)
6. [Connecting — WireGuard](#6-connecting--wireguard)
7. [Connecting — OpenVPN](#7-connecting--openvpn)
8. [Which profile to use when](#8-which-profile-to-use-when)
9. [AdGuard Home — admin panel](#9-adguard-home--admin-panel)
10. [Managing peers](#10-managing-peers)
11. [Maintenance & updates](#11-maintenance--updates)
12. [Troubleshooting](#12-troubleshooting)
13. [Cost](#13-cost)

---

## 1. Architecture

```
Your device
    │
    │  WireGuard UDP 51820  ──── fast, great for phones & laptops
    │  OpenVPN  UDP 1194    ──── compatibility with older clients
    │  OpenVPN  TCP 443     ──── hotels, airports, coffee shops
    ▼
┌────────────────────────────────────────────────────────────────┐
│  Linode Nanode — Jakarta (id-cgk)          ~$6 USD/month       │
│                                                                │
│  ┌─────────────┐  DNS query   ┌────────────────────────────┐  │
│  │  WireGuard  │ ──────────►  │   AdGuard Home             │  │
│  │  10.2.0.3   │              │   10.2.0.100:3000 (web UI) │  │
│  ├─────────────┤              └────────────┬───────────────┘  │
│  │  OpenVPN    │                           │ upstream DNS      │
│  │  UDP 1194   │                           ▼                  │
│  │  10.2.0.4   │              ┌────────────────────────────┐  │
│  ├─────────────┤              │   Unbound                  │  │
│  │  OpenVPN    │              │   10.2.0.200               │  │
│  │  TCP 443    │              └────────────┬───────────────┘  │
│  │  10.2.0.5   │                           │ DNS-over-TLS      │
└──┴─────────────┴───────────────────────────┼───────────────────┘
                                             ▼
                                  Cloudflare 1.1.1.1@853
```

### Docker subnets

| Network | Purpose |
|---|---|
| `10.2.0.0/24` | Internal Docker network (containers talk to each other) |
| `10.6.0.0/24` | WireGuard client IPs |
| `10.7.0.0/24` | OpenVPN UDP client IPs |
| `10.8.0.0/24` | OpenVPN TCP client IPs |

---

## 2. What you get

- **56 pre-configured VPN profiles** — 14 users × 4 devices each (laptop1, laptop2, phone1, phone2)
| User | Devices |
|---|---|
| Ton | laptop1, laptop2, phone1, phone2 |
| Jenny | laptop1, laptop2, phone1, phone2 |
| Tsany | laptop1, laptop2, phone1, phone2 |
| Ale | laptop1, laptop2, phone1, phone2 |
| Akmal | laptop1, laptop2, phone1, phone2 |
| Sharon | laptop1, laptop2, phone1, phone2 |
| Eric | laptop1, laptop2, phone1, phone2 |
| Tari | laptop1, laptop2, phone1, phone2 |
| Tt1 | laptop1, laptop2, phone1, phone2 |
| Tt2 | laptop1, laptop2, phone1, phone2 |
| Supatcha | laptop1, laptop2, phone1, phone2 |
| Palm | laptop1, laptop2, phone1, phone2 |
| Spare *(rename as needed)* | laptop1, laptop2, phone1, phone2 |
- **3 VPN modes** per user per device:
  - WireGuard (fastest, best for phones switching networks)
  - OpenVPN UDP (good compatibility, slightly slower)
  - OpenVPN TCP 443 (hotel/airport fallback — looks like HTTPS)
- **Ad blocking** via AdGuard Home — blocks ads, trackers, malware domains at the DNS level
- **Encrypted DNS** via Unbound → Cloudflare DoT (no DNS leaks)
- **DNSSEC** validation enabled
- **Hardened server** — key-only SSH, fail2ban, unattended security updates, sysctl hardening

---

## 3. Prerequisites

### On your local machine (Mac)

Install the required tools before running `deploy.sh`:

```bash
# Install Homebrew if you don't have it
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

# Install required tools
brew install curl jq openssl rsync

# Verify Python 3 is available (needed for linode-cli)
python3 --version
# If not: brew install python3
```

### Linode account

1. **Sign up** at [cloud.linode.com](https://cloud.linode.com) if you don't have an account.

2. **Create a Personal Access Token:**
   - Go to: Profile (top right) → API Tokens → Create A Personal Access Token
   - Label: `wirehole-deploy`
   - Expiry: No expiration (or 1 year)
   - Permissions: Set **Linodes** and **Firewalls** to **Read/Write**
   - Click **Create Token** — copy the token immediately, you won't see it again

3. **Upload your SSH public key** (optional — deploy.sh generates one for you, but if you have an existing key):
   - Go to: Profile → SSH Keys → Add SSH Key
   - Paste the contents of `~/.ssh/id_ed25519.pub` (or `~/.ssh/id_rsa.pub`)

### Clone this repository

```bash
git clone https://github.com/yourname/wirehole.git
cd wirehole
```

---

## 4. Deployment

### Option A — One command (recommended)

```bash
bash deploy.sh
```

The script walks you through everything interactively:

```
══════════════════════════════════════════
Step 1: Checking prerequisites
Step 2: Linode API token           ← paste your token here
Step 3: SSH key                    ← auto-generated if you don't have one
Step 4: AdGuard admin password     ← choose a password for the web UI
Step 5: Generating .env
Step 6: Provisioning Linode (~2 min to boot)
Step 7: Configuring Linode Cloud Firewall
Step 8: Waiting for SSH
Step 9: Bootstrapping remote server (~3 min)
         ├── System update + Docker install
         ├── WireGuard kernel modules
         ├── UFW firewall (SSH + WireGuard + OpenVPN)
         ├── SSH hardening (key-only, fail2ban)
         ├── Unattended security upgrades
         ├── AdGuard Home config seeded
         ├── OpenVPN PKI initialised
         └── All 52 VPN profiles generated
Step 10: Fetching WireGuard QR codes
══════════════════════════════════════════
Deployment Complete — ~5 minutes total
```

**Flags you can pass:**

```bash
bash deploy.sh --token  TOKEN        # skip the prompt
bash deploy.sh --label  my-vpn       # custom Linode label
bash deploy.sh --region ap-south     # different region
bash deploy.sh --peers  ton-laptop1  # override peer list
```

### Option B — Manual (any VPS provider)

If you're using DigitalOcean, Vultr, Hetzner, etc.:

```bash
# 1. Spin up a Debian 12 server (minimum 1GB RAM)
#    Open ports: 22/tcp, 51820/udp, 1194/udp, 443/tcp

# 2. SSH into the server
ssh root@<your-server-ip>

# 3. On your LOCAL machine — upload wirehole files
rsync -az --exclude='.git' \
  ./wirehole/ root@<your-server-ip>:/opt/wirehole/

# 4. Create .env on the server
cp /opt/wirehole/.env.example /opt/wirehole/.env
nano /opt/wirehole/.env
# Set SERVERURL=<your-server-ip>

# 5. Run bootstrap
bash /opt/wirehole/scripts/bootstrap.sh '' 'admin'
# (You'll need to set the AdGuard password via the web UI)
```

---

## 5. After Deployment — Distribute Configs

After deploy completes, config files are on the server at:
- **WireGuard:** `/opt/wirehole/wireguard/peer_<name>/`
- **OpenVPN:** `/opt/wirehole/openvpn/clients/`

### Download everything to your Mac

```bash
# Replace with your server IP (shown at end of deploy.sh)
SERVER_IP=123.45.67.89
SSH_KEY=~/.ssh/wirehole_ed25519

# Download WireGuard configs
rsync -az -e "ssh -i $SSH_KEY" \
  root@$SERVER_IP:/opt/wirehole/wireguard/ \
  ./wireguard-configs/

# Download OpenVPN configs (includes per-user .zip bundles)
rsync -az -e "ssh -i $SSH_KEY" \
  root@$SERVER_IP:/opt/wirehole/openvpn/clients/ \
  ./ovpn-configs/
```

### Send configs to users

Each user gets a zip bundle with **8 OpenVPN profiles** (4 devices × UDP + TCP):

```
ovpn-configs/bundles/
  ├── ton-openvpn.zip         ← send this to Ton
  ├── jenny-openvpn.zip       ← send this to Jenny
  ├── tsany-openvpn.zip
  ├── ale-openvpn.zip
  ├── akmal-openvpn.zip
  ├── sharon-openvpn.zip
  ├── eric-openvpn.zip
  ├── tari-openvpn.zip
  ├── tt1-openvpn.zip
  ├── tt2-openvpn.zip
  ├── supatcha-openvpn.zip
  ├── palm-openvpn.zip
  └── ton-backup-openvpn.zip
```

For **WireGuard**, send the relevant `.conf` or QR code from `wireguard-configs/peer_<name>/`.

> **Security note:** These files contain private keys. Send via Signal, AirDrop, or a password-protected zip — not plain email or WhatsApp.

---

## 6. Connecting — WireGuard

WireGuard is the **recommended protocol** for most situations. It is the fastest and handles phone network switching (4G ↔ WiFi) the best.

### iOS (iPhone/iPad)

1. Install **WireGuard** from the [App Store](https://apps.apple.com/app/wireguard/id1441195209)
2. Open the app → tap **+** (top right) → **Create from QR code**
3. Point the camera at the QR code for your profile (e.g., `jenny-phone1`)
   - QR codes are printed at the end of `deploy.sh`
   - Or get one later: `./peer.sh qr jenny-phone1`
4. Give it a name (e.g., "Wirehole Phone 1") → tap **Save**
5. Toggle the switch to connect

**iOS roaming tip:** In WireGuard settings for the tunnel, ensure **On Demand** is disabled unless you want it to connect automatically on all networks.

### Android

1. Install **WireGuard** from [Google Play](https://play.google.com/store/apps/details?id=com.wireguard.android) or [F-Droid](https://f-droid.org/en/packages/com.wireguard.android/)
2. Tap **+** → **Scan from QR code**
3. Scan your QR code
4. Tap **Create tunnel**
5. Toggle to connect

### macOS

1. Install **WireGuard** from the [Mac App Store](https://apps.apple.com/app/wireguard/id1451685025)
2. Click the WireGuard icon in the menu bar → **Manage Tunnels**
3. Click **+** → **Import Tunnel(s) from File**
4. Select your `.conf` file (e.g., `ton-laptop1.conf`)
5. Click **Allow** when macOS asks to add a VPN configuration
6. Click **Activate** to connect

To connect from the menu bar: click WireGuard icon → select your tunnel.

### Windows

1. Download [WireGuard for Windows](https://download.wireguard.com/windows-client/wireguard-installer.exe) and install it
2. Open WireGuard → click **Add Tunnel** → **Import tunnel(s) from file**
3. Select your `.conf` file (e.g., `ton-laptop1.conf`)
4. Click **Activate** to connect

### Linux (Ubuntu/Debian)

```bash
# Install WireGuard
sudo apt update && sudo apt install wireguard

# Copy your config
sudo cp ton-laptop1.conf /etc/wireguard/wg0.conf
sudo chmod 600 /etc/wireguard/wg0.conf

# Connect
sudo wg-quick up wg0

# Check status
sudo wg show

# Disconnect
sudo wg-quick down wg0

# Auto-connect on boot
sudo systemctl enable wg-quick@wg0
```

### WireGuard — Staying Connected When Switching Networks

WireGuard handles network switching well by design. The `PersistentKeepalive=25` setting in all profiles means:
- The tunnel sends a keepalive packet every 25 seconds
- When your phone switches from WiFi to 4G (or vice versa), the new IP is detected within ~25 seconds and the tunnel reconnects automatically
- You may notice a brief (5–30 second) interruption — this is normal

**If the tunnel doesn't reconnect automatically:**
- Toggle WireGuard off and back on
- On iOS: this often happens faster if you open the WireGuard app and toggle manually

---

## 7. Connecting — OpenVPN

OpenVPN is the **compatibility fallback** — use it when WireGuard isn't available (older devices, managed corporate networks), or when a network blocks UDP (hotels, airports).

Each user has **8 OpenVPN profiles** (4 devices × 2 protocols):
```
ton-laptop1-udp.ovpn   ← Use this normally (port 1194, fast)
ton-laptop1-tcp.ovpn   ← Use this at hotels/airports (port 443)
ton-laptop2-udp.ovpn
ton-laptop2-tcp.ovpn
ton-phone1-udp.ovpn
ton-phone1-tcp.ovpn
ton-phone2-udp.ovpn
ton-phone2-tcp.ovpn
```

### iOS (iPhone/iPad)

1. Install **OpenVPN Connect** from the [App Store](https://apps.apple.com/app/openvpn-connect/id590379981)
2. AirDrop the `.ovpn` files to your iPhone, or open them from Files/Mail
3. When prompted "Open with OpenVPN?" → tap **Open**
4. In OpenVPN Connect → tap the profile → tap **Add**
5. Toggle the switch to connect

**Import multiple profiles at once:** AirDrop all 8 `.ovpn` files together.

### Android

1. Install **OpenVPN Connect** from [Google Play](https://play.google.com/store/apps/details?id=net.openvpn.openvpn)
2. Open the app → tap **+** → **Upload File**
3. Navigate to your `.ovpn` file and select it
4. Tap **Import**
5. Tap **Connect**

Alternative: Use **OpenVPN for Android** (open source, from F-Droid) — supports importing from file manager.

### macOS

1. Install **Tunnelblick** (free): [tunnelblick.net](https://tunnelblick.net/downloads.html)
2. Double-click a `.ovpn` file → Tunnelblick will ask to install it
3. Click **Only Me** (single-user install) → enter your Mac password
4. Click the Tunnelblick icon in the menu bar → select your profile → **Connect**

Or use **OpenVPN Connect for Mac**: [openvpn.net/client/](https://openvpn.net/client/)
1. Open OpenVPN Connect → **+** → **From File** → select `.ovpn`
2. Click **Add** → toggle to connect

### Windows

1. Install **OpenVPN Connect for Windows**: [openvpn.net/client/](https://openvpn.net/client/)
2. Click **+** → **From File** → select your `.ovpn` file
3. Click **Add** → click **Connect**

Alternative: Install **OpenVPN Community** client — right-click the system tray icon → Import → select `.ovpn`.

### Linux

```bash
# Install OpenVPN
sudo apt update && sudo apt install openvpn

# Connect using a profile
sudo openvpn --config ton-laptop1-udp.ovpn --daemon

# Or connect interactively (shows output)
sudo openvpn --config ton-laptop1-udp.ovpn

# Check if connected
ip addr show tun0
curl ifconfig.me   # should show your Linode server IP

# Disconnect
sudo killall openvpn
```

---

## 8. Which Profile to Use When

| Situation | Recommended protocol |
|---|---|
| Home WiFi | **WireGuard** |
| Mobile data (4G/5G) | **WireGuard** (keeps working when switching networks) |
| Switching between WiFi and 4G | **WireGuard** (reconnects automatically) |
| Coffee shop / public WiFi | **WireGuard** first; if blocked → **OpenVPN UDP** |
| Hotel WiFi | **OpenVPN TCP 443** (hotels often block everything except HTTPS) |
| Airport WiFi | **OpenVPN TCP 443** |
| Corporate/school network | **OpenVPN TCP 443** (if UDP is blocked by IT policy) |
| Older device (no WireGuard app) | **OpenVPN UDP** |

**Quick decision:**
1. Try WireGuard first — it's fastest
2. If WireGuard won't connect → try OpenVPN UDP (`-udp.ovpn`)
3. If OpenVPN UDP won't connect → try OpenVPN TCP (`-tcp.ovpn`)
4. TCP 443 almost always works because it's indistinguishable from HTTPS traffic

---

## 9. AdGuard Home — Admin Panel

AdGuard Home blocks ads, trackers, and malware at the DNS level. All devices connected to the VPN automatically benefit.

### Accessing the panel

You must be **connected to the VPN** first.

Then open in a browser: **http://10.2.0.100:3000**

Or using the local DNS alias: **http://adguard.home**

Login with:
- Username: `admin` (or what you set during deploy)
- Password: the password you entered during `bash deploy.sh`

### Dashboard overview

- **Query Log** — shows every DNS lookup from all connected devices, who made it, and whether it was blocked
- **Statistics** — top blocked domains, top clients, query count over time
- **Filters** — manage blocklists (4 are enabled by default)
- **DNS rewrites** — add custom local domains

### Default blocklists (enabled)

| List | What it blocks |
|---|---|
| AdGuard DNS filter | Ads, trackers, analytics |
| AdAway Default Blocklist | Mobile ads |
| Steven Black Hosts (ads + malware) | Comprehensive ads + known malware domains |
| OISD Big | Very comprehensive (700k+ domains) |

To add more blocklists: **Filters** → **DNS blocklists** → **Add blocklist** → paste URL.

### Useful blocklists to add

```
# Gaming — blocks in-game ads (useful for phones)
https://raw.githubusercontent.com/nicehash/blocklist/main/list.txt

# YouTube ads (partial)
https://raw.githubusercontent.com/nicholaswilde/zerotwo/main/youtube.txt

# Social media trackers
https://raw.githubusercontent.com/nicholaswilde/zerotwo/main/social.txt
```

### Whitelisting a blocked domain

If a legitimate site is accidentally blocked:
1. Go to **Filters** → **Custom filtering rules**
2. Add: `@@||example.com^` (the `@@` means "allow")
3. Click **Save**

### Checking if ad blocking is working

Visit [https://d3ward.github.io/toolz/adblock.html](https://d3ward.github.io/toolz/adblock.html) while connected to the VPN. You should see a high block rate (90%+).

### DNS leak test

While connected to the VPN, visit [https://dnsleaktest.com](https://dnsleaktest.com) and run **Extended test**. All results should show Cloudflare/Jakarta — not your ISP's DNS servers.

---

## 10. Managing Peers

Use `peer.sh` from your local machine (it SSHs to the server automatically).

### WireGuard peers

```bash
# List all active WireGuard peers
./peer.sh list

# Add a new WireGuard peer (e.g., a third laptop for Ton)
./peer.sh add ton-laptop3

# Show QR code for an existing peer (for phone setup)
./peer.sh qr jenny-phone1

# Download a peer's .conf file to current directory
./peer.sh get sharon-laptop2

# Remove a peer (disconnects that device)
./peer.sh remove ton-laptop3
```

### OpenVPN clients

```bash
# List all OpenVPN profiles on the server
./peer.sh ovpn-list

# Add a new OpenVPN client
./peer.sh ovpn-add ton-laptop3

# Download a specific .ovpn profile
./peer.sh ovpn-get jenny-phone1-udp    # or jenny-phone1-tcp

# Revoke a client's certificate (permanently disconnects them)
./peer.sh ovpn-remove eric-phone2
```

### Bulk download all configs after adding new peers

```bash
SERVER_IP=$(grep '^SERVERURL=' .env | cut -d= -f2)
SSH_KEY=~/.ssh/wirehole_ed25519

rsync -az -e "ssh -i $SSH_KEY" \
  root@$SERVER_IP:/opt/wirehole/wireguard/ ./wireguard-configs/

rsync -az -e "ssh -i $SSH_KEY" \
  root@$SERVER_IP:/opt/wirehole/openvpn/clients/ ./ovpn-configs/
```

---

## 11. Maintenance & Updates

### SSH into the server

```bash
ssh -i ~/.ssh/wirehole_ed25519 root@<SERVER_IP>
cd /opt/wirehole
```

### Check container status

```bash
docker compose ps

# Example output:
# NAME          STATUS          PORTS
# unbound       Up (healthy)
# adguard       Up (healthy)    0.0.0.0:3000->3000/tcp
# wireguard     Up (healthy)    0.0.0.0:51820->51820/udp
# openvpn       Up (healthy)    0.0.0.0:1194->1194/udp
# openvpn-tcp   Up (healthy)    0.0.0.0:443->443/tcp
```

### View real-time logs

```bash
# All containers
docker compose logs -f

# Specific container
docker compose logs -f wireguard
docker compose logs -f adguard
docker compose logs -f openvpn
```

### Update Docker images manually

```bash
cd /opt/wirehole
docker compose pull      # pull latest images
docker compose up -d     # restart with new images (brief downtime ~10s)
```

### Enable automatic updates (Watchtower)

Watchtower will pull and restart containers automatically at 4 AM daily:

```bash
# On the server:
cd /opt/wirehole
docker compose --profile autoupdate up -d watchtower
```

To disable:
```bash
docker compose stop watchtower
docker compose rm watchtower
```

### Restart a single container

```bash
docker compose restart wireguard     # useful if tunnel is stuck
docker compose restart adguard
docker compose restart openvpn
docker compose restart openvpn-tcp
```

### Restart everything

```bash
docker compose down && docker compose up -d
```

### Backup your configs

The following directories should be backed up periodically:

```bash
# From your local machine:
SERVER_IP=123.45.67.89
SSH_KEY=~/.ssh/wirehole_ed25519

rsync -az -e "ssh -i $SSH_KEY" root@$SERVER_IP:/opt/wirehole/wireguard/    ./backup/wireguard/
rsync -az -e "ssh -i $SSH_KEY" root@$SERVER_IP:/opt/wirehole/adguard/       ./backup/adguard/
rsync -az -e "ssh -i $SSH_KEY" root@$SERVER_IP:/opt/wirehole/openvpn/pki/   ./backup/openvpn-pki/
```

> **Important:** The `openvpn/pki/` directory contains the CA private key — keep backups secure and never share them.

---

## 12. Troubleshooting

### WireGuard won't connect

**Check 1 — Can you reach the server?**
```bash
# Test UDP connectivity (from your local machine)
nc -zu <SERVER_IP> 51820 && echo "UDP 51820 open" || echo "blocked"
```

**Check 2 — Is the container running?**
```bash
# SSH into server
ssh -i ~/.ssh/wirehole_ed25519 root@<SERVER_IP>
docker compose ps wireguard
# Should show "Up (healthy)"
```

**Check 3 — View WireGuard logs**
```bash
docker logs wireguard 2>&1 | tail -50
```

**Check 4 — Verify WireGuard is listening**
```bash
docker exec wireguard wg show
# Should list peers and their handshake times
```

**Check 5 — Last handshake time**
If the handshake is >3 minutes ago, the client is not reaching the server:
```bash
docker exec wireguard wg show | grep -A2 "latest handshake"
```

**Fix — Toggle the client off and on.** WireGuard tunnels occasionally need a manual reconnect if the phone was off for a long time.

---

### OpenVPN won't connect (UDP)

**Check 1 — Is UDP 1194 open?**
```bash
nc -zu <SERVER_IP> 1194 && echo "open" || echo "blocked"
```

If blocked → switch to **OpenVPN TCP 443** (`-tcp.ovpn` profile).

**Check 2 — Container logs**
```bash
docker logs openvpn 2>&1 | tail -30
```

**Check 3 — Try this from a different network first.** Hotel/airport WiFi often blocks UDP 1194.

---

### OpenVPN TCP 443 won't connect

This is unusual since TCP 443 is almost never blocked. Check:

```bash
# Test TCP 443 connectivity
nc -zv <SERVER_IP> 443 && echo "open" || echo "blocked"

# Check TCP OpenVPN container
docker logs openvpn-tcp 2>&1 | tail -30

# Verify server-tcp.conf exists
ls -la /opt/wirehole/openvpn/server-tcp.conf
```

If `server-tcp.conf` is missing, regenerate it:
```bash
cd /opt/wirehole
bash scripts/bootstrap.sh '' 'admin'
```

---

### DNS not working / ads not blocked

**Symptom:** Sites load but you can see ads; DNS test shows your ISP.

**Check 1 — Is AdGuard up?**
```bash
docker compose ps adguard       # should be healthy
docker logs adguard | tail -20
```

**Check 2 — Test DNS resolution from WireGuard container**
```bash
docker exec wireguard nslookup google.com 10.2.0.100
# Should return Google's IPs
```

**Check 3 — Test Unbound**
```bash
docker exec unbound drill @127.0.0.1 -p 5335 google.com
# Should return a DNS response
```

**Fix:** Restart the DNS stack:
```bash
docker compose restart unbound adguard
```

---

### AdGuard web UI not loading

- **Ensure you are connected to the VPN first.** The UI is only accessible from inside the tunnel.
- Navigate to `http://10.2.0.100:3000` (HTTP, not HTTPS)
- Or try `http://adguard.home`
- If still not loading: `docker compose restart adguard`

---

### Phone doesn't reconnect after switching networks

This mainly affects OpenVPN (WireGuard handles it automatically).

For **OpenVPN on iOS/Android:**
- Toggle the VPN off and back on manually after switching networks
- This is a known limitation of OpenVPN vs WireGuard

For **WireGuard** if reconnection is slow:
- Open the WireGuard app and toggle off/on
- The `PersistentKeepalive=25` setting means it should reconnect within 30 seconds on its own

---

### "TLS handshake failed" error in OpenVPN

This means the client certificate has been revoked or the CA doesn't match. Check:
```bash
# On server
docker exec openvpn ls /etc/openvpn/pki/issued/
# Your peer's name should be listed
```

If it's missing, re-generate:
```bash
./peer.sh ovpn-add <peername>
```

---

### A peer is lost/stolen — revoke immediately

**WireGuard** — remove the peer (key is invalidated):
```bash
./peer.sh remove ton-laptop1
```

**OpenVPN** — revoke the certificate:
```bash
./peer.sh ovpn-remove ton-laptop1
```

Then generate a new profile:
```bash
./peer.sh add ton-laptop1          # new WireGuard key
./peer.sh ovpn-add ton-laptop1     # new OpenVPN cert
```

---

### Re-deploy from scratch

If the server has been wiped or you want to start fresh:

```bash
# deploy.sh detects the existing Linode by label and skips creation
# but re-runs all bootstrap steps
bash deploy.sh
```

Or to force a fresh Linode:
```bash
# Delete the old one first via Linode Cloud Manager (or linode-cli)
linode-cli linodes delete <LINODE_ID>

# Then re-deploy
bash deploy.sh
```

---

## 13. Cost

| Resource | Cost |
|---|---|
| Linode Nanode 1GB (`g6-nanode-1`) in Jakarta | **$6 USD/month** |
| Linode Cloud Firewall | Free |
| Outbound bandwidth (1 TB/month included) | Free |
| **Total** | **~$6 USD/month** (~90,000 IDR / ~210 THB) |

The Nanode comfortably handles 13 simultaneous users since VPN routing is not CPU-intensive. WireGuard especially has very low overhead.

If bandwidth exceeds 1 TB/month (unlikely for 13 users): $0.005/GB additional.

---

## Security Summary

| Layer | What it does |
|---|---|
| Linode Cloud Firewall | Blocks all traffic except 22/tcp, 51820/udp, 1194/udp, 443/tcp at the hypervisor |
| UFW (OS firewall) | Same rules at the OS level — second layer |
| SSH: key-only auth | Password login disabled; only the deploy key works |
| fail2ban | Bans any IP with 3 failed SSH attempts for 24 hours |
| Unattended upgrades | Security patches applied automatically daily |
| WireGuard encryption | ChaCha20-Poly1305 (modern, fast) |
| OpenVPN encryption | AES-256-CBC with TLS 1.2+ |
| DNS-over-TLS | DNS queries encrypted to Cloudflare (no DNS snooping) |
| DNSSEC | Validates DNS responses are authentic |
| Zero DNS logging | Unbound doesn't log queries; AdGuard logs are local-only |

---

*Based on [fnazz/docker-adguard-unbound-wireguard](https://github.com/fnazz/docker-adguard-unbound-wireguard), significantly extended.*
