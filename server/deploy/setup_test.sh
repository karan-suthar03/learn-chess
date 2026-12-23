#!/usr/bin/env bash
# Tests for setup.sh, with cloudflared, systemctl, curl and friends replaced
# by stubs and every path inside a temporary folder. Nothing on the machine
# is touched. Run: bash server/deploy/setup_test.sh
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
SETUP="$HERE/setup.sh"
HOST=chess-api.example.test
FAILS=0
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Stubs -----------------------------------------------------------------------
STUBS="$TMP/stubs"
mkdir -p "$STUBS"
cat > "$STUBS/cloudflared" <<'SH'
#!/usr/bin/env bash
echo "cloudflared $*" >> "$LOG"
[ "$1" = tunnel ] || exit 0
case "$2" in
  login) touch "$CF_HOME/cert.pem" ;;
  info) [ -f "$STATE/tunnel-$3" ] ;;
  create)
    id=11111111-2222-3333-4444-555555555555
    echo "$id" > "$STATE/tunnel-$3"
    mkdir -p "$CF_HOME" && echo '{}' > "$CF_HOME/$id.json" ;;
  list)
    echo "ID NAME CREATED CONNECTIONS"
    for f in "$STATE"/tunnel-*; do
      [ -f "$f" ] && echo "$(cat "$f") ${f##*/tunnel-} 2026-12-23 -"
    done ;;
  route) exit "${ROUTE_FAIL:-0}" ;;
esac
SH
cat > "$STUBS/systemctl" <<'SH'
#!/usr/bin/env bash
echo "systemctl $*" >> "$LOG"
SH
cat > "$STUBS/curl" <<'SH'
#!/usr/bin/env bash
echo "curl $*" >> "$LOG"
case "$*" in *https://*) exit "${HTTPS_UP_EXIT:-7}" ;; esac
exit 0
SH
cat > "$STUBS/id" <<'SH'
#!/usr/bin/env bash
[ "${1:-}" = -u ] && { echo 0; exit 0; }
exit 0
SH
printf '#!/usr/bin/env bash\nexit 0\n' > "$STUBS/useradd"
printf '#!/usr/bin/env bash\nexit 0\n' > "$STUBS/sleep"
cat > "$STUBS/install" <<'SH'
#!/usr/bin/env bash
# The real install, without changing owners (the tests don't run as root).
args=()
while [ $# -gt 0 ]; do
  case "$1" in -o|-g) shift 2 ;; *) args+=("$1"); shift ;; esac
done
exec /usr/bin/install "${args[@]}"
SH
chmod +x "$STUBS"/*

# Helpers ---------------------------------------------------------------------
new_machine() {
  ROOT="$TMP/$1"
  mkdir -p "$ROOT"/{opt,data,systemd,etc-cf,home-cf,state}
  : > "$ROOT/log"
  echo binary > "$ROOT/server-binary"
  export INSTALL_DIR="$ROOT/opt" DATA_DIR="$ROOT/data" SYSTEMD_DIR="$ROOT/systemd" \
    CF_ETC="$ROOT/etc-cf" CF_HOME="$ROOT/home-cf" STATE="$ROOT/state" LOG="$ROOT/log"
  touch "$CF_HOME/cert.pem"
  unset ROUTE_FAIL HTTPS_UP_EXIT
}

# A machine that already runs a tunnel for another site, the usual way.
other_tunnel() {
  cat > "$CF_ETC/config.yml" <<YAML
tunnel: 99999999-8888-7777-6666-555555555555
credentials-file: $CF_ETC/99999999-8888-7777-6666-555555555555.json
ingress:
  - hostname: learning.example.test
    service: http://127.0.0.1:3000
  - service: http_status:404
YAML
  cat > "$SYSTEMD_DIR/cloudflared.service" <<UNIT
[Service]
ExecStart=/usr/bin/cloudflared --no-autoupdate --config $CF_ETC/config.yml tunnel run
UNIT
}

run_setup() {
  set +e
  PATH="$STUBS:$PATH" bash "$SETUP" --host "$HOST" --binary "$ROOT/server-binary" > "$ROOT/out" 2>&1
  STATUS=$?
  set -e
}

check() {
  local what=$1; shift
  if "$@"; then echo "  ok: $what"; else echo "  FAIL: $what"; FAILS=$((FAILS + 1)); fi
}
logged() { grep -q -- "$1" "$LOG"; }
not_logged() { ! grep -q -- "$1" "$LOG"; }
same_file() { cmp -s "$1" "$2"; }

# Scenarios -------------------------------------------------------------------
echo "A machine that already runs another tunnel gets a separate one"
new_machine a
other_tunnel
cp "$CF_ETC/config.yml" "$ROOT/config.before"
cp "$SYSTEMD_DIR/cloudflared.service" "$ROOT/unit.before"
run_setup
check "finishes" [ "$STATUS" = 0 ]
check "the other tunnel's config is unchanged" same_file "$CF_ETC/config.yml" "$ROOT/config.before"
check "the other tunnel's service is unchanged" same_file "$SYSTEMD_DIR/cloudflared.service" "$ROOT/unit.before"
check "creates the learn-chess tunnel" logged "cloudflared tunnel create learn-chess"
check "points the host at the learn-chess tunnel" logged "cloudflared tunnel route dns learn-chess $HOST"
check "never overwrites DNS" not_logged "overwrite-dns"
check "writes its own config" grep -q "hostname: $HOST" "$CF_ETC/learn-chess.yml"
check "its config uses the new tunnel" grep -q "^tunnel: 11111111-2222-3333-4444-555555555555" "$CF_ETC/learn-chess.yml"
check "its own service runs its own config" grep -q -- "--config $CF_ETC/learn-chess.yml" "$SYSTEMD_DIR/cloudflared-learn-chess.service"
check "restarts only its own tunnel service" logged "systemctl restart cloudflared-learn-chess"
check "never restarts the other tunnel" not_logged "systemctl restart cloudflared$"
check "never installs the default cloudflared service" not_logged "cloudflared service install"

echo "Running it again changes nothing in Cloudflare"
cp "$CF_ETC/learn-chess.yml" "$ROOT/ours.before"
: > "$LOG"
export HTTPS_UP_EXIT=0
run_setup
check "finishes" [ "$STATUS" = 0 ]
check "no new tunnel" not_logged "tunnel create"
check "no DNS change" not_logged "tunnel route"
check "same config" same_file "$CF_ETC/learn-chess.yml" "$ROOT/ours.before"
check "the other tunnel's config is still unchanged" same_file "$CF_ETC/config.yml" "$ROOT/config.before"
check "says it's live" grep -q "Live: https://$HOST" "$ROOT/out"

echo "A host that another config already publishes is left alone"
new_machine c
other_tunnel
cat >> "$CF_ETC/config.yml" <<YAML
  - hostname: $HOST
    service: http://127.0.0.1:8090
YAML
cp "$CF_ETC/config.yml" "$ROOT/config.before"
run_setup
check "finishes" [ "$STATUS" = 0 ]
check "no cloudflared commands" not_logged "cloudflared tunnel"
check "no learn-chess config" [ ! -e "$CF_ETC/learn-chess.yml" ]
check "no new tunnel service" [ ! -e "$SYSTEMD_DIR/cloudflared-learn-chess.service" ]
check "the other config is unchanged" same_file "$CF_ETC/config.yml" "$ROOT/config.before"
check "still updates the server" logged "systemctl restart learn-chess-server"

echo "A host published by a service's config outside /etc/cloudflared is left alone"
new_machine g
mkdir -p "$ROOT/elsewhere"
cat > "$ROOT/elsewhere/chess.yml" <<YAML
tunnel: 77777777-7777-7777-7777-777777777777
ingress:
  - hostname: $HOST
    service: http://127.0.0.1:8090
  - service: http_status:404
YAML
cat > "$SYSTEMD_DIR/chess-tunnel.service" <<UNIT
[Service]
ExecStart=/usr/bin/cloudflared --no-autoupdate --config $ROOT/elsewhere/chess.yml tunnel run
UNIT
run_setup
check "finishes" [ "$STATUS" = 0 ]
check "no cloudflared commands" not_logged "cloudflared tunnel"
check "no learn-chess config" [ ! -e "$CF_ETC/learn-chess.yml" ]

echo "A host that already works through a dashboard tunnel is left alone"
new_machine d
export HTTPS_UP_EXIT=0
run_setup
check "finishes" [ "$STATUS" = 0 ]
check "no cloudflared commands" not_logged "cloudflared tunnel"
check "no learn-chess config" [ ! -e "$CF_ETC/learn-chess.yml" ]
check "says why" grep -q "already works through another tunnel" "$ROOT/out"

echo "An existing DNS record stops the setup instead of being replaced"
new_machine e
other_tunnel
export ROUTE_FAIL=1
run_setup
check "stops with an error" [ "$STATUS" != 0 ]
check "no learn-chess config" [ ! -e "$CF_ETC/learn-chess.yml" ]
check "no tunnel service" [ ! -e "$SYSTEMD_DIR/cloudflared-learn-chess.service" ]
check "never overwrites DNS" not_logged "overwrite-dns"
check "explains" grep -q "won't overwrite it" "$ROOT/out"

echo "A second config using the learn-chess tunnel stops the setup"
new_machine f
echo 11111111-2222-3333-4444-555555555555 > "$STATE/tunnel-learn-chess"
echo '{}' > "$CF_HOME/11111111-2222-3333-4444-555555555555.json"
cat > "$CF_ETC/config.yml" <<YAML
tunnel: 11111111-2222-3333-4444-555555555555
ingress:
  - service: http_status:404
YAML
run_setup
check "stops with an error" [ "$STATUS" != 0 ]
check "no DNS change" not_logged "tunnel route"
check "no learn-chess config" [ ! -e "$CF_ETC/learn-chess.yml" ]

echo
if [ "$FAILS" = 0 ]; then echo "All setup.sh tests passed."; else echo "$FAILS setup.sh checks failed."; exit 1; fi
