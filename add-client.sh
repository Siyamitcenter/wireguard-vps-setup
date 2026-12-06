#!/usr/bin/env bash
# wireguard-vps-setup — add-client.sh
#
# Add one client (phone, laptop, ...) to an existing WireGuard server
# created by setup.sh. Generates fresh client keys, appends the peer to
# /etc/wireguard/wg0.conf, reloads the server WITHOUT restarting it
# (existing clients stay connected), and prints the client config + QR
# code for the official WireGuard app.
#
# Usage:
#   sudo ./add-client.sh <name> [client-ip] [--endpoint <host>]
#
#   <name>       short name, e.g. phone, laptop (used in file names)
#   [client-ip]  VPN address for this client, default: next free 10.6.0.x
#   --endpoint   public host/IP of the server; auto-detected when possible
#
# After a server port change (setup.sh --port 443), just re-run this
# script for the client — it reads the live ListenPort and writes a fresh
# config/QR with the new port. The client's keys are NOT regenerated on a
# re-run; the existing keys are reused.
#
# The printed config/QR gives full VPN access. Never share it, never
# commit it, never post a screenshot of it.

set -euo pipefail

if [ $# -lt 1 ]; then
  echo "Usage: sudo $0 <name> [client-ip] [--endpoint <host>]" >&2
  exit 1
fi

NAME="$1"
shift
CLIENT_IP=""
ENDPOINT=""

while [ $# -gt 0 ]; do
  case "$1" in
    --endpoint) ENDPOINT="$2"; shift 2 ;;
    *) CLIENT_IP="$1"; shift ;;
  esac
done

if [ "$(id -u)" -ne 0 ]; then
  echo "Please run as root (sudo ./add-client.sh $NAME)." >&2
  exit 1
fi

if [ ! -f /etc/wireguard/wg0.conf ]; then
  echo "No /etc/wireguard/wg0.conf found. Run setup.sh first." >&2
  exit 1
fi

cd /etc/wireguard
umask 077

# Pick the next free client IP (10.6.0.2, .3, ...) when none is given.
if [ -z "$CLIENT_IP" ]; then
  for n in $(seq 2 254); do
    CANDIDATE="10.6.0.$n"
    if ! grep -q "AllowedIPs = $CANDIDATE/32" /etc/wireguard/wg0.conf; then
      CLIENT_IP="$CANDIDATE"
      break
    fi
  done
fi
if [ -z "$CLIENT_IP" ]; then
  echo "No free client IP left in 10.6.0.0/24." >&2
  exit 1
fi
echo "Client: $NAME  ($CLIENT_IP)"

# Server details come from the live config — never hard-code them.
PORT="$(grep '^ListenPort' /etc/wireguard/wg0.conf | awk '{print $3}')"
SERVER_PUB="$(cat /etc/wireguard/publickey)"
if [ -z "$ENDPOINT" ]; then
  ENDPOINT="$(curl -fsS --max-time 10 https://ifconfig.me || true)"
fi
if [ -z "$ENDPOINT" ]; then
  echo "Could not detect this server's public IP." >&2
  echo "Re-run with: sudo $0 $NAME $CLIENT_IP --endpoint <your-vps-ip>" >&2
  exit 1
fi
echo "Endpoint: $ENDPOINT:$PORT"

# Reuse existing client keys on re-run (e.g. after a port change);
# otherwise generate fresh ones.
if [ -f "/etc/wireguard/client-$NAME-privatekey" ]; then
  echo "Reusing existing keys for $NAME."
else
  wg genkey | tee "client-$NAME-privatekey" | wg pubkey | tee "client-$NAME-publickey" >/dev/null
fi
CLIENT_PUB="$(cat "/etc/wireguard/client-$NAME-publickey")"
CLIENT_PRIV="$(cat "/etc/wireguard/client-$NAME-privatekey")"

# Add the peer once (skip if this public key is already a peer).
if ! grep -q "PublicKey = $CLIENT_PUB" /etc/wireguard/wg0.conf; then
  printf '\n[Peer]\nPublicKey = %s\nAllowedIPs = %s/32\n' "$CLIENT_PUB" "$CLIENT_IP" | tee -a /etc/wireguard/wg0.conf >/dev/null
  # Reload without dropping connected clients; restart only if that fails.
  if ! wg syncconf wg0 <(wg-quick strip wg0) 2>/dev/null; then
    echo "syncconf failed — restarting wg-quick@wg0 (clients reconnect in seconds)."
    systemctl restart wg-quick@wg0
  fi
fi
wg show

# Write the client config and show its QR code.
printf '[Interface]\nPrivateKey = %s\nAddress = %s/24\nDNS = 1.1.1.1\n\n[Peer]\nPublicKey = %s\nEndpoint = %s:%s\nAllowedIPs = 0.0.0.0/0\nPersistentKeepalive = 25\n' \
  "$CLIENT_PRIV" "$CLIENT_IP" "$SERVER_PUB" "$ENDPOINT" "$PORT" | tee "/etc/wireguard/client-$NAME.conf" >/dev/null
cat "/etc/wireguard/client-$NAME.conf"
wc -l "/etc/wireguard/client-$NAME.conf"

echo
echo "Scan this QR code with the official WireGuard app:"
qrencode -t ansiutf8 < "/etc/wireguard/client-$NAME.conf"

echo
echo "Verify on the server with: sudo wg show"
echo "You should see 'latest handshake' under this peer within a minute."
