#!/usr/bin/env bash
# One-time setup of the Learn Chess account server on an Ubuntu machine
# (ARM64 or x86-64), published on the internet through a Cloudflare Tunnel.
# No ports are opened on the machine.
#
#   sudo bash setup.sh --host chess-api.karansuthar.me
#
# Options:
#   --host NAME        public address of the server (required)
#   --web-origin URL   the web app's address, allowed to call the server
#                      (default https://learn-chess.karansuthar.me)
#   --binary PATH      use this server binary instead of downloading the one
#                      attached to the latest GitHub release
#   --version vX.Y.Z   download this release instead of the latest
#   --no-tunnel        set up the server only, skip Cloudflare
#
# Running it again updates the server binary and keeps all data.
set -euo pipefail

REPO=karan-suthar03/learn-chess
HOST=""
WEB_ORIGIN=https://learn-chess.karansuthar.me
BINARY=""
VERSION=latest
TUNNEL=1
PORT=8090
TUNNEL_NAME=learn-chess
INSTALL_DIR=/opt/learn-chess-server
DATA_DIR=/var/lib/learn-chess-server
SERVICE_USER=learn-chess

while [ $# -gt 0 ]; do
  case "$1" in
    --host) HOST="$2"; shift 2 ;;
    --web-origin) WEB_ORIGIN="$2"; shift 2 ;;
    --binary) BINARY="$2"; shift 2 ;;
    --version) VERSION="$2"; shift 2 ;;
    --no-tunnel) TUNNEL=0; shift ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done
[ -n "$HOST" ] || { echo "Pass --host, for example --host chess-api.karansuthar.me" >&2; exit 2; }
[ "$(id -u)" = 0 ] || { echo "Run with sudo." >&2; exit 2; }

say() { printf '\n==> %s\n' "$*"; }

case "$(uname -m)" in
  aarch64|arm64) ARCH=arm64 ;;
  x86_64|amd64) ARCH=amd64 ;;
  *) echo "Unsupported machine: $(uname -m)" >&2; exit 1 ;;
esac

# 1. The server binary -------------------------------------------------------
say "Installing the server binary"
install -d -m 755 "$INSTALL_DIR"
if [ -n "$BINARY" ]; then
  install -m 755 "$BINARY" "$INSTALL_DIR/learn-chess-server.new"
else
  if [ "$VERSION" = latest ]; then
    URL="https://github.com/$REPO/releases/latest/download/learn-chess-server-linux-$ARCH"
  else
    URL="https://github.com/$REPO/releases/download/$VERSION/learn-chess-server-linux-$ARCH"
  fi
  echo "Downloading $URL"
  curl -fL --retry 3 -o "$INSTALL_DIR/learn-chess-server.new" "$URL"
  chmod 755 "$INSTALL_DIR/learn-chess-server.new"
fi
mv "$INSTALL_DIR/learn-chess-server.new" "$INSTALL_DIR/learn-chess-server"

id "$SERVICE_USER" >/dev/null 2>&1 || useradd --system --home "$DATA_DIR" --shell /usr/sbin/nologin "$SERVICE_USER"
install -d -m 700 -o "$SERVICE_USER" -g "$SERVICE_USER" "$DATA_DIR"

# 2. A systemd service, listening on this machine only ----------------------
say "Setting up the learn-chess-server service on 127.0.0.1:$PORT"
cat > /etc/systemd/system/learn-chess-server.service <<UNIT
[Unit]
Description=Learn Chess account server
After=network-online.target
Wants=network-online.target

[Service]
User=$SERVICE_USER
Group=$SERVICE_USER
Environment=PUBLIC_URL=https://$HOST
ExecStart=$INSTALL_DIR/learn-chess-server serve --http 127.0.0.1:$PORT --dir $DATA_DIR --origins $WEB_ORIGIN
Restart=on-failure
RestartSec=3
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
ReadWritePaths=$DATA_DIR
LimitNOFILE=4096

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable learn-chess-server >/dev/null
systemctl restart learn-chess-server
for _ in $(seq 1 30); do
  curl -fs "http://127.0.0.1:$PORT/api/health" >/dev/null && break
  sleep 1
done
curl -fs "http://127.0.0.1:$PORT/api/health" >/dev/null || {
  echo "The server didn't start. See: journalctl -u learn-chess-server -n 50" >&2; exit 1; }
echo "Server is running."

if [ "$TUNNEL" = 0 ]; then
  say "Done (no tunnel). Server: http://127.0.0.1:$PORT"
  exit 0
fi

# 3. Cloudflare Tunnel --------------------------------------------------------
if ! command -v cloudflared >/dev/null; then
  say "Installing cloudflared from Cloudflare's package repository"
  install -d -m 755 /usr/share/keyrings
  curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg -o /usr/share/keyrings/cloudflare-main.gpg
  echo "deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main" \
    > /etc/apt/sources.list.d/cloudflared.list
  apt-get update -q
  apt-get install -y -q cloudflared
fi

if [ ! -f /root/.cloudflared/cert.pem ]; then
  say "Log in to Cloudflare: open the link below, pick karansuthar.me and authorize"
  cloudflared tunnel login
fi

if ! cloudflared tunnel info "$TUNNEL_NAME" >/dev/null 2>&1; then
  say "Creating the tunnel $TUNNEL_NAME"
  cloudflared tunnel create "$TUNNEL_NAME"
fi
TUNNEL_ID=$(cloudflared tunnel info --output json "$TUNNEL_NAME" 2>/dev/null \
  | sed -n 's/.*"id": *"\([0-9a-f-]\{36\}\)".*/\1/p' | head -1)
[ -n "$TUNNEL_ID" ] || TUNNEL_ID=$(cloudflared tunnel list 2>/dev/null | awk -v n="$TUNNEL_NAME" '$2==n {print $1}')
[ -n "$TUNNEL_ID" ] || { echo "Couldn't find the tunnel id" >&2; exit 1; }

say "Pointing $HOST at the tunnel"
cloudflared tunnel route dns "$TUNNEL_NAME" "$HOST" || \
  echo "(If $HOST already exists in Cloudflare DNS, delete that record and run this again.)"

# The admin dashboard and admin logins stay off the internet; open them from
# the machine itself or over Tailscale (see docs/ACCOUNTS.md).
INGRESS="  - hostname: $HOST
    path: ^/(_/|api/collections/_superusers)
    service: http_status:404
  - hostname: $HOST
    service: http://127.0.0.1:$PORT"

CONFIG=/etc/cloudflared/config.yml
if [ -f "$CONFIG" ] && ! grep -q "$TUNNEL_ID" "$CONFIG"; then
  say "You already run another tunnel from $CONFIG, so I'm not changing it."
  echo "Add these lines under its 'ingress:' list, above the last catch-all rule:"
  echo "$INGRESS"
  echo "and route the name to that tunnel instead:"
  echo "  cloudflared tunnel route dns <that tunnel> $HOST"
  echo "then: sudo systemctl restart cloudflared"
  exit 0
fi

install -d -m 755 /etc/cloudflared
cp "/root/.cloudflared/$TUNNEL_ID.json" /etc/cloudflared/
cat > "$CONFIG" <<YAML
tunnel: $TUNNEL_ID
credentials-file: /etc/cloudflared/$TUNNEL_ID.json
ingress:
$INGRESS
  - service: http_status:404
YAML

if ! systemctl cat cloudflared >/dev/null 2>&1; then
  cloudflared service install
fi
systemctl enable cloudflared >/dev/null
systemctl restart cloudflared

say "Checking https://$HOST (DNS can take a minute)"
for _ in $(seq 1 20); do
  if curl -fs "https://$HOST/api/health" >/dev/null; then
    echo "Live: https://$HOST"
    exit 0
  fi
  sleep 3
done
echo "Not reachable yet. Check: systemctl status cloudflared; journalctl -u cloudflared -n 50"
