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
#
# The tunnel is its own: tunnel "learn-chess", config
# /etc/cloudflared/learn-chess.yml, service cloudflared-learn-chess. Any other
# tunnel on the machine (such as /etc/cloudflared/config.yml and the
# "cloudflared" service) is never changed. If some other cloudflared config on
# the machine already publishes the host, the script leaves the tunnel alone.
# DNS records are never overwritten.
set -euo pipefail

REPO=karan-suthar03/learn-chess
HOST=""
WEB_ORIGIN=https://learn-chess.karansuthar.me
BINARY=""
VERSION=latest
TUNNEL=1
PORT=8090
TUNNEL_NAME=learn-chess
SERVICE_USER=learn-chess
# Paths can be moved for the tests in setup_test.sh (sudo resets them).
INSTALL_DIR=${INSTALL_DIR:-/opt/learn-chess-server}
DATA_DIR=${DATA_DIR:-/var/lib/learn-chess-server}
SYSTEMD_DIR=${SYSTEMD_DIR:-/etc/systemd/system}
CF_ETC=${CF_ETC:-/etc/cloudflared}
CF_HOME=${CF_HOME:-/root/.cloudflared}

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
cat > "$SYSTEMD_DIR/learn-chess-server.service" <<UNIT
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
# A tunnel of its own, so a tunnel this machine already runs for other sites
# is never touched.
CONFIG="$CF_ETC/$TUNNEL_NAME.yml"
UNIT_NAME="cloudflared-$TUNNEL_NAME"

# Another cloudflared config already publishing this host (set up by hand,
# or by an older version of this script)? Then that tunnel serves it: leave
# it as it is, rather than pointing the name somewhere else.
# Configs passed to cloudflared by any service count too.
UNIT_CONFIGS=$(grep -ho -- '--config[= ][^ ]*' "$SYSTEMD_DIR"/*.service 2>/dev/null \
  | sed 's/^--config[= ]//' | sort -u || true)
OTHER=""
for f in "$CF_ETC"/*.yml "$CF_ETC"/*.yaml "$CF_HOME"/*.yml "$CF_HOME"/*.yaml $UNIT_CONFIGS; do
  [ -f "$f" ] || continue
  [ "$f" = "$CONFIG" ] && continue
  if grep -Eq "^[[:space:]]*-?[[:space:]]*hostname:[[:space:]]*[\"']?$HOST[\"']?[[:space:]]*$" "$f"; then
    OTHER="$f"
    break
  fi
done
if [ -n "$OTHER" ]; then
  say "$HOST is already published by $OTHER, so I'm leaving the tunnel alone."
  echo "The server binary is updated. Nothing in Cloudflare or in $OTHER was changed."
  exit 0
fi
# Already live through a tunnel this script didn't set up (for example one
# configured in the Cloudflare dashboard)? Leave that one alone too.
if [ ! -f "$CF_ETC/$TUNNEL_NAME.yml" ] && curl -fs --max-time 10 "https://$HOST/api/health" >/dev/null 2>&1; then
  say "https://$HOST already works through another tunnel, so I'm leaving the tunnel alone."
  echo "The server binary is updated. Nothing in Cloudflare was changed."
  exit 0
fi

if ! command -v cloudflared >/dev/null; then
  say "Installing cloudflared from Cloudflare's package repository"
  install -d -m 755 /usr/share/keyrings
  curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg -o /usr/share/keyrings/cloudflare-main.gpg
  echo "deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main" \
    > /etc/apt/sources.list.d/cloudflared.list
  apt-get update -q
  apt-get install -y -q cloudflared
fi

if [ ! -f "$CF_HOME/cert.pem" ]; then
  say "Log in to Cloudflare: open the link below, pick karansuthar.me and authorize"
  cloudflared tunnel login
fi

FIRST_TIME=0
if [ -f "$CONFIG" ]; then
  TUNNEL_ID=$(sed -n 's/^tunnel:[[:space:]]*\([0-9a-f-]\{36\}\).*/\1/p' "$CONFIG" | head -1)
  [ -n "$TUNNEL_ID" ] || { echo "$CONFIG has no tunnel id. Fix or remove it and run this again." >&2; exit 1; }
else
  FIRST_TIME=1
  if ! cloudflared tunnel info "$TUNNEL_NAME" >/dev/null 2>&1; then
    say "Creating the tunnel $TUNNEL_NAME"
    cloudflared tunnel create "$TUNNEL_NAME"
  fi
  TUNNEL_ID=$(cloudflared tunnel list 2>/dev/null | awk -v n="$TUNNEL_NAME" '$2==n {print $1}' | head -1)
  [ -n "$TUNNEL_ID" ] || { echo "Couldn't find the id of the tunnel $TUNNEL_NAME" >&2; exit 1; }
fi

# Every other config on the machine must belong to another tunnel.
for f in "$CF_ETC"/*.yml "$CF_ETC"/*.yaml; do
  [ -f "$f" ] || continue
  [ "$f" = "$CONFIG" ] && continue
  if grep -q "$TUNNEL_ID" "$f"; then
    echo "$f also uses the tunnel $TUNNEL_NAME ($TUNNEL_ID). Leaving everything as it is." >&2
    exit 1
  fi
done

CREDS="$CF_ETC/$TUNNEL_ID.json"
if [ ! -f "$CREDS" ]; then
  [ -f "$CF_HOME/$TUNNEL_ID.json" ] || {
    echo "The tunnel $TUNNEL_NAME exists, but its credentials file $TUNNEL_ID.json isn't on this machine." >&2
    echo "Copy it to $CF_ETC from the machine that created the tunnel and run this again." >&2
    exit 1
  }
  install -d -m 755 "$CF_ETC"
  install -m 600 "$CF_HOME/$TUNNEL_ID.json" "$CREDS"
fi

if [ "$FIRST_TIME" = 1 ]; then
  say "Pointing $HOST at the tunnel $TUNNEL_NAME"
  # Never with --overwrite-dns: an existing record may belong to another site.
  if ! cloudflared tunnel route dns "$TUNNEL_NAME" "$HOST"; then
    echo "Couldn't add the DNS record for $HOST. If it already exists, check in" >&2
    echo "Cloudflare which tunnel it points to; this script won't overwrite it." >&2
    exit 1
  fi
fi

# The admin dashboard and admin logins stay off the internet; open them from
# the machine itself or over Tailscale (see docs/ACCOUNTS.md).
install -d -m 755 "$CF_ETC"
cat > "$CONFIG" <<YAML
# Managed by learn-chess server/deploy/setup.sh. Only the account server.
tunnel: $TUNNEL_ID
credentials-file: $CREDS
ingress:
  - hostname: $HOST
    path: ^/(_/|api/collections/_superusers)
    service: http_status:404
  - hostname: $HOST
    service: http://127.0.0.1:$PORT
  - service: http_status:404
YAML

say "Running the tunnel as the $UNIT_NAME service"
cat > "$SYSTEMD_DIR/$UNIT_NAME.service" <<UNIT
[Unit]
Description=Cloudflare Tunnel for the Learn Chess account server
After=network-online.target learn-chess-server.service
Wants=network-online.target

[Service]
ExecStart=$(command -v cloudflared) --no-autoupdate --config $CONFIG tunnel run $TUNNEL_ID
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable "$UNIT_NAME" >/dev/null
systemctl restart "$UNIT_NAME"

say "Checking https://$HOST (DNS can take a minute)"
for _ in $(seq 1 20); do
  if curl -fs "https://$HOST/api/health" >/dev/null; then
    echo "Live: https://$HOST"
    exit 0
  fi
  sleep 3
done
echo "Not reachable yet. Check: systemctl status $UNIT_NAME; journalctl -u $UNIT_NAME -n 50"
