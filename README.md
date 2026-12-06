# wireguard-vps-setup

Turn a plain Ubuntu 22.04 VPS into your own WireGuard VPN server — two
small scripts, no dashboard, no subscription, no reboot.

This is the generic version of a setup first done live on a Hostinger VPS
(Ubuntu 22.04.5, `eth0`, UFW enabled). It only adds what the VPN needs:
one UDP port in UFW, IP forwarding, and the WireGuard service. Your
websites keep running on ports 80/443 untouched.

## What you get

- `setup.sh` — install WireGuard, enable IP forwarding, generate fresh
  server keys, write `/etc/wireguard/wg0.conf`, open one UDP port in UFW,
  start the service.
- `add-client.sh` — add a phone/laptop client, reload the server without
  dropping connected clients, print the client config + QR code for the
  official WireGuard app.

## Prerequisites

- Ubuntu 22.04 VPS with root/sudo access.
- UFW enabled (the scripts only *add* rules — they never delete or
  change your existing rules).
- The official **WireGuard** app on your phone (free, Play Store / App
  Store, developer: WireGuard Development Team).

## Install

```bash
git clone https://github.com/Siyamitcenter/wireguard-vps-setup.git
cd wireguard-vps-setup
sudo ./setup.sh
```

Default port is **51820/udp**. To use another port from the start:

```bash
sudo ./setup.sh --port 443
```

Then add your first client:

```bash
sudo ./add-client.sh phone
```

Scan the printed QR code with the WireGuard app, turn the tunnel on,
and check the server:

```bash
sudo wg show
```

You should see `latest handshake` under the `phone` peer within a
minute. Your phone's public IP is now your VPS's IP — check at
https://ip.me.

Add a second client the same way (it gets the next free address,
`10.6.0.3`, `10.6.0.4`, …):

```bash
sudo ./add-client.sh laptop
```

> **Web-terminal paste limit:** if you run these commands through a
> hosting provider's web terminal, paste in small chunks (~20 lines at a
> time) and check each chunk's output before continuing. Large pastes can
> get mangled. Never paste a heredoc (`<<EOF`) into a web terminal — if
> the closing marker gets mangled, the shell hangs.

## If UDP 51820 is blocked on your network

Some ISPs / mobile networks never deliver packets to UDP 51820 — the
server looks fine (`wg show` says listening) but no handshake ever
arrives. That happened on the first live install of this setup: 60
seconds of packet capture showed zero packets reaching port 51820.

Fix: move the server to UDP 443, which is almost never blocked.

```bash
sudo ./setup.sh --port 443
sudo ./add-client.sh phone   # re-issues the config + QR with port 443
```

Delete the old tunnel in the WireGuard app first, scan the new QR, and
turn it on. The client's keys are reused — only the port changes. You
can also keep both ports open in UFW; the server listens on the one in
`wg0.conf`.

## Verify

```bash
sudo wg show                 # interface, listening port, peers, handshakes
sudo wg show wg0 transfer    # bytes per peer — should grow while in use
sudo ufw status numbered     # your old rules + the one new UDP rule
```

On the phone, open https://dnsleaktest.com → Extended test. DNS should
show Cloudflare (1.1.1.1), not your mobile carrier.

## Stop / start

```bash
sudo systemctl stop wg-quick@wg0    # stop the VPN server
sudo systemctl start wg-quick@wg0   # start it again
sudo systemctl status wg-quick@wg0 --no-pager
```

On the phone, just toggle the tunnel off/on in the WireGuard app.

## Uninstall (rollback)

```bash
sudo systemctl stop wg-quick@wg0
sudo systemctl disable wg-quick@wg0
sudo ufw delete allow 51820/udp   # or 443/udp, whichever port you used
sudo ufw route delete allow in on wg0 out on eth0   # use your real interface name
sudo rm -rf /etc/wireguard
sudo sed -i '/^net.ipv4.ip_forward=1$/d' /etc/sysctl.conf
sudo sysctl -p
```

Your sites and other UFW rules are unaffected.

## Security notes

- Keys are generated **on your server** by `wg genkey`. Nothing in this
  repo contains a key, a server IP, or a client config.
- A client config / QR code gives full VPN access to whoever holds it.
  Never share it, never commit it, never post a screenshot of it.
- `AllowedIPs = 0.0.0.0/0` routes all of the client's traffic through
  the VPS. If you only want some traffic through the VPN, edit the
  client config's `AllowedIPs` (e.g. `10.6.0.0/24`).

## License

MIT — see [LICENSE](LICENSE).
