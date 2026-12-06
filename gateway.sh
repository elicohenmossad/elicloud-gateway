#!/bin/sh
set -eu

export TS_STATE_DIR="${TS_STATE_DIR:-/home/container/tailscale-state}"
export TS_HOSTNAME="${TS_HOSTNAME:-elicloud-gateway}"
export PORT="${PORT:-8080}"

export XDG_CONFIG_HOME="/tmp/caddy-config"
export XDG_DATA_HOME="/tmp/caddy-data"

TS_SOCKET="/tmp/tailscaled.sock"
TS_SOCKS5="127.0.0.1:1055"

umask 077

mkdir -p "$TS_STATE_DIR"
mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME"

echo "[EliCloud] Starting Caddy Gateway..."

tailscaled \
    --tun=userspace-networking \
    --state="$TS_STATE_DIR/tailscaled.state" \
    --socket="$TS_SOCKET" \
    --socks5-server="$TS_SOCKS5" &

TS_PID=$!
CADDY_PID=""

# shellcheck disable=SC2329 # invoked via trap
cleanup() {
    echo "[EliCloud] Stopping gateway..."

    if [ -n "$CADDY_PID" ]; then
        kill "$CADDY_PID" 2>/dev/null || true
    fi

    kill "$TS_PID" 2>/dev/null || true
}

trap cleanup EXIT
trap 'exit 0' INT TERM

echo "[EliCloud] Waiting for Tailscale..."

COUNT=0

until [ -S "$TS_SOCKET" ]; do

    kill -0 "$TS_PID" 2>/dev/null || exit 1

    sleep 1
    COUNT=$((COUNT + 1))

    if [ "$COUNT" -ge 30 ]; then
        echo "[EliCloud] Tailscale startup timed out."
        exit 1
    fi
done

echo "[EliCloud] Connecting to tailnet..."

if [ -n "${TS_AUTHKEY:-}" ]; then

    # Pass the key via a private file so it never appears in process arguments.
    KEY_FILE="$(mktemp)"
    printf '%s' "$TS_AUTHKEY" > "$KEY_FILE"
    unset TS_AUTHKEY

    tailscale --socket="$TS_SOCKET" up \
        --auth-key="file:$KEY_FILE" \
        --hostname="$TS_HOSTNAME" \
        --accept-dns=false \
        --accept-routes=false \
        --timeout=60s || { rm -f "$KEY_FILE"; exit 1; }

    rm -f "$KEY_FILE"

else

    tailscale --socket="$TS_SOCKET" up \
        --hostname="$TS_HOSTNAME" \
        --accept-dns=false \
        --accept-routes=false \
        --timeout=60s
fi

echo "[EliCloud] Tailscale connected."

tailscale --socket="$TS_SOCKET" ip -4

echo "[EliCloud] Validating Caddy configuration..."

caddy validate \
    --config /opt/gateway/Caddyfile \
    --adapter caddyfile

echo "[EliCloud] Starting Caddy on port $PORT..."

caddy run \
    --config /opt/gateway/Caddyfile \
    --adapter caddyfile &

CADDY_PID=$!

while kill -0 "$TS_PID" 2>/dev/null &&
      kill -0 "$CADDY_PID" 2>/dev/null; do

    sleep 2

done

echo "[EliCloud] A gateway service stopped."
exit 1
