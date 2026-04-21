# 🔐 wirehole — Self-hosted VPN on Linode

> **WireGuard** · **AdGuard Home** · **Unbound DNS**  
> One command. Your own private VPN. Jakarta-optimised.

---

## Architecture

```
Your Device
    │  WireGuard (51820/udp)
    ▼
┌─────────────────────────────────────────────────────┐
│  Linode Nanode  (id-cgk · Jakarta)                  │
│                                                      │
│  ┌──────────────┐    DNS      ┌──────────────────┐  │
│  │  WireGuard   │ ──────────► │   AdGuard Home   │  │
│  │  10.2.0.3    │             │   10.2.0.100     │  │
│  └──────────────┘             └────────┬─────────┘  │
│                                        │  DNS        │
│                                        ▼             │
│                               ┌──────────────────┐  │
│                               │  Unbound         │  │
│                               │  10.2.0.200      │  │
│                               └────────┬─────────┘  │
│                                        │  DoT        │
└────────────────────────────────────────┼─────────────┘
                                         ▼
                              Cloudflare 1.1.1.1@853
```

| Container | Image | IP | Role |
|---|---|---|---|
| `wireguard` | linuxserver/wireguard | 10.2.0.3 | VPN tunnel |
| `adguard` | adguard/adguardhome | 10.2.0.100 | Ad blocking + DNS UI |
| `unbound` | mvance/unbound | 10.2.0.200 | Recursive DNS + caching |

---

## Prerequisites

### Local machine
- macOS or Linux with `bash` 4+
- `ssh` + `ssh-keygen`
- `curl`, `jq`, `openssl`
- `rsync`
- Python 3 + `pip3` (for `linode-cli` — installed automatically if missing)

### Linode account
1. Sign up at [cloud.linode.com](https://cloud.linode.com)
2. Create a **Personal Access Token** with _Read/Write_ for Linodes and Firewalls  
   → Profile → API Tokens → Create Token
3. Note your **SSH key label** (or upload your public key in the web UI)

---

## Quick Start

```bash
# 1. Clone this repo
git clone https://github.com/yourname/wirehole.git
cd wirehole

# 2. Run the deploy script
bash deploy.sh
```

The script will:
1. Install `linode-cli` if missing
2. Prompt for your Linode API token + AdGuard password
3. Provision a **$6/mo Nanode** in Jakarta
4. Create a **Cloud Firewall** (SSH + WireGuard only)
5. SSH in, install Docker, configure UFW
6. Start all containers
7. Print **QR codes** for all 52 client profiles

**Total deployment time: ~5 minutes**

---

## Peer List (52 clients)

13 users × 4 profiles each:

| User | Profiles |
|---|---|
| Ton | laptop1, laptop2, phone1, phone2 |
| Ton Backup | laptop1, laptop2, phone1, phone2 |
| Jenny | laptop1, laptop2, phone1, phone2 |
| Tsany | laptop1, laptop2, phone1, phone2 |
| Ale | laptop1, laptop2, phone1, phone2 |
| Akmal | laptop1, laptop2, phone1, phone2 |
| Sharon | laptop1, laptop2, phone1, phone2 |
| Eric | laptop1, laptop2, phone1, phone2 |
| Tari | laptop1, laptop2, phone1, phone2 |
| TT1 | laptop1, laptop2, phone1, phone2 |
| TT2 | laptop1, laptop2, phone1, phone2 |
| Supatcha | laptop1, laptop2, phone1, phone2 |
| Palm | laptop1, laptop2, phone1, phone2 |

---

## After Deployment

### Get configuration files
```bash
# Download ALL peer configs at once
rsync -az -e "ssh -i ~/.ssh/wirehole_ed25519" \
  root@<SERVER_IP>:/opt/wirehole/wireguard/ \
  ./wireguard-configs/

# Get a single peer's QR code
./peer.sh qr ton-laptop1

# Download a single .conf file
./peer.sh get jenny-phone1
```

### Access AdGuard Home
1. Connect your device to WireGuard first
2. Navigate to **http://10.2.0.100:3000** in a browser
3. Log in with the credentials you set during deploy

Or use the memorable alias: **http://adguard.home**

### Check server status
```bash
ssh -i ~/.ssh/wirehole_ed25519 root@<SERVER_IP>

# On server:
cd /opt/wirehole
docker compose ps
docker compose logs -f
```

---

## Peer Management

```bash
# Add a new peer
./peer.sh add ton-laptop3

# Remove a peer
./peer.sh remove ton-laptop3

# List all configured peers
./peer.sh list

# Show QR code for a peer
./peer.sh qr palm-phone1

# Download a peer's .conf file locally
./peer.sh get sharon-laptop1
```

---

## Client Setup

### iOS / Android
1. Install **WireGuard** app from App Store / Play Store
2. Tap `+` → **Scan QR Code**
3. Point camera at your peer's QR code
4. Tap **Connect**

### macOS
1. Install [WireGuard for macOS](https://apps.apple.com/app/wireguard/id1451685025)
2. File → Import Tunnel(s) → select the `.conf` file

### Windows
1. Download [WireGuard for Windows](https://download.wireguard.com/windows-client/wireguard-installer.exe)
2. Add Tunnel → select the `.conf` file

### Linux
```bash
sudo apt install wireguard
sudo cp ton-laptop1.conf /etc/wireguard/wg0.conf
sudo wg-quick up wg0
# Auto-start:
sudo systemctl enable wg-quick@wg0
```

---

## Manual Deployment (non-Linode)

If you want to deploy on any other VPS (DigitalOcean, Vultr, etc.):

```bash
# 1. Spin up a Debian 12 server and SSH in
ssh root@<your-server-ip>

# 2. Upload wirehole files
rsync -az ./wirehole/ root@<your-server-ip>:/opt/wirehole/

# 3. Run bootstrap manually
bash /opt/wirehole/scripts/bootstrap.sh '<bcrypt-hash>' 'admin'

# 4. Open firewall ports manually: 22/tcp, 51820/udp
```

---

## DNS Configuration

### Current: Cloudflare DoT (default)
```
1.1.1.1@853#cloudflare-dns.com   (primary)
1.0.0.1@853#cloudflare-dns.com   (secondary)
```
Fast, privacy-respecting, encrypted. Zero-logging policy.

### Switch to Quad9 (malware blocking)
Edit `unbound/unbound.conf` → `forward-zone`, replace addresses with:
```
forward-addr: 9.9.9.9@853#dns.quad9.net
forward-addr: 149.112.112.112@853#dns.quad9.net
```

### Switch to fully recursive (maximum privacy)
Comment out the entire `forward-zone:` block in `unbound/unbound.conf`.  
Unbound will use IANA root hints and resolve everything directly.

After editing, apply on server:
```bash
docker compose restart unbound
```

---

## Troubleshooting

### WireGuard not connecting
```bash
# Check WireGuard logs
docker logs wireguard

# Verify UDP port is open
nc -zu <SERVER_IP> 51820 && echo "open" || echo "blocked"

# Verify firewall
ufw status verbose
```

### DNS not working / ads not blocked
```bash
# Check AdGuard is up
docker logs adguard

# Check Unbound is up
docker logs unbound

# Test DNS from inside the wireguard container
docker exec wireguard nslookup google.com 10.2.0.100
```

### AdGuard UI not loading
- Ensure your WireGuard client is connected first
- Navigate to `http://10.2.0.100:3000` (not https)
- Check AdGuard is running: `docker compose ps adguard`

### Containers keep restarting
```bash
docker compose logs
docker compose down
docker compose up -d
```

### Re-run bootstrap after server wipe
```bash
bash deploy.sh
# The script detects existing Linode by label and skips creation
```

---

## Cost

| Resource | Cost |
|---|---|
| Linode Nanode 1GB (id-cgk) | ~$6 USD/month |
| Linode Cloud Firewall | Free |
| Outbound bandwidth (1 TB/mo included) | Free |
| **Total** | **~$6/month** |

---

## Security Notes

- All WireGuard traffic is encrypted (ChaCha20-Poly1305)
- DNS queries encrypted via Cloudflare DoT (port 853)
- DNSSEC validation enabled in Unbound
- UFW blocks all ports except 22/tcp and 51820/udp
- Linode Cloud Firewall adds a second layer at the hypervisor
- `.env` contains secrets — **never commit it to git** (it's in `.gitignore`)
- SSH uses key authentication only

---

## Updates

### Update Docker images
```bash
ssh -i ~/.ssh/wirehole_ed25519 root@<SERVER_IP>
cd /opt/wirehole
docker compose pull
docker compose up -d
```

### Enable auto-updates (Watchtower)
```bash
# On server:
cd /opt/wirehole
docker compose --profile autoupdate up -d watchtower
```

---

*Based on [fnazz/docker-adguard-unbound-wireguard](https://github.com/fnazz/docker-adguard-unbound-wireguard), significantly extended.*
