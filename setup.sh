#!/usr/bin/env bash
# wireguard-vps-setup — setup.sh
#
# Turn a plain Ubuntu 22.04 VPS into a WireGuard VPN server.
# Installs WireGuard, enables IP forwarding, generates fresh server keys,
# writes /etc/wireguard/wg0.conf, opens ONLY the chosen UDP port in UFW,
# and starts the service. No reboot, no changes to ports 80/443, and no
# existing UFW rule is touched.
#
# Usage:
#   sudo ./setup.sh [--port 51820] [--subnet 10.6.0.0/24] [--interface eth0]
#
# Re-running with a different --port only changes the listening port:
# it updates ListenPort in wg0.conf, opens the new UDP port in UFW and
# restarts the service. Re-issue client configs afterwards with
# ./add-client.sh (the endpoint port comes from the live config).
#
# Tested on: Ubuntu 22.04.5 LTS, interface eth0, UFW enabled.
# Run as root (or with sudo). Do NOT paste this whole file into a web
# terminal at once — run it from a checked-out copy, or paste in ~20-line
# chunks if you must use a web terminal.

set -euo pipefail

PORT="51820"
SUBNET="10.6.0.0/24"
SERVER_IP="10.6.0.1"
IFACE=""

while [ $# -gt 0 ]; do
  case "$1" in
    --port)      PORT="$2"; shift 2 ;;
    --subnet)    SUBNET="$2"; shift 2 ;;
    --interface) IFACE="$2"; shift 2 ;;
    -h|--help)
      echo "Usage: sudo $0 [--port 51820] [--subnet 10.6.0.0/24] [--interface eth0]"
      exit 0
      ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

# Derive the server VPN address from the subnet (10.6.0.0/24 -> 10.6.0.1).
SERVER_IP="${SUBNET%.*}.1"

if [ "$(id -u)" -ne 0 ]; then
  echo "Please run as root (sudo ./setup.sh)." >&2
  exit 1
fi

# 1. Detect the main network interface from the default route.
if [ -z "$IFACE" ]; then
  IFACE="$(ip route | grep '^default' | awk '{print $5}' | head -n1)"
fi
if [ -z "$IFACE" ]; then
  echo "Could not detect the main interface. Pass --interface <name>." >&2
  exit 1
fi
echo "Interface: $IFACE"
echo "Listen port (UDP): $PORT"
echo "VPN subnet: $SUBNET (server $SERVER_IP)"

# 2. Install WireGuard + qrencode (needed by add-client.sh).
export DEBIAN_FRONTEND=noninteractive
apt update
apt install -y wireguard qrencode
wg --version

# 3. Enable IPv4 forwarding, persistently.
if ! grep -q '^net.ipv4.ip_forward=1' /etc/sysctl.conf 2>/dev/null; then
  echo 'net.ipv4.ip_forward=1' | tee -a /etc/sysctl.conf >/dev/null
fi
sysctl -p >/dev/null
sysctl net.ipv4.ip_forward

# 4. If a server config already exists, only the port changes.
mkdir -p /etc/wireguard
cd /etc/wireguard
if [ -f /etc/wireguard/wg0.conf ]; then
  echo "Existing wg0.conf found — updating ListenPort to $PORT only."
  sed -i "s/^ListenPort = .*/ListenPort = $PORT/" /etc/wireguard/wg0.conf
  ufw allow "$PORT/udp" || true
  systemctl restart wg-quick@wg0
  wg show
  echo "Port changed to UDP $PORT. Re-issue client configs with ./add-client.sh."
  exit 0
fi

# 5. Generate fresh server keys (never leave the server).
umask 077
wg genkey | tee privatekey | wg pubkey | tee publickey >/dev/null
echo "Server public key:"
cat publickey

# 6. Write the server config.
PRIVKEY="$(cat privatekey)"
printf '[Interface]\nPrivateKey = %s\nAddress = %s/24\nListenPort = %s\nPostUp = iptables -A FORWARD -i wg0 -j ACCEPT; iptables -t nat -A POSTROUTING -o %s -j MASQUERADE\nPostDown = iptables -D FORWARD -i wg0 -j ACCEPT; iptables -t nat -D POSTROUTING -o %s -j MASQUERADE\n' \
  "$PRIVKEY" "$SERVER_IP" "$PORT" "$IFACE" "$IFACE" | tee /etc/wireguard/wg0.conf >/dev/null
cat /etc/wireguard/wg0.conf
wc -l /etc/wireguard/wg0.conf

# 7. Open ONLY the VPN port in UFW (additive — nothing else changes).
ufw allow "$PORT/udp"
ufw route allow in on wg0 out on "$IFACE"
ufw status numbered

# 8. Start the service and verify.
systemctl enable wg-quick@wg0
systemctl start wg-quick@wg0
wg show
ip a show wg0
systemctl status wg-quick@wg0 --no-pager || true

echo
echo "Server is up. Next: sudo ./add-client.sh phone"
echo "Private key stays on this server — never share it, never commit it."
