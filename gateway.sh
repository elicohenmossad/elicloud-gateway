#!/bin/sh
set -eu

# EliCloud Gateway
# Tailscale userspace networking for Falix

export TS_STATE_DIR="${TS_STATE_DIR:-/home/container/tailscale-state}"
export TS_HOSTNAME="${TS_HOSTNAME:-elicloud-gateway}"
export PORT="${PORT:-8080}"

TS_SOCKET="/tmp/tailscaled.sock"
TS_SOCKS5="127.0.0.1:1055"

umask 077
mkdir -p "$TS_STATE_DIR"

echo "[EliCloud] Starting gateway..."

# Start Tailscale directly without Kubernetes
tailscaled \
    --tun=userspace-networking \
    --state="$TS_STATE_DIR/tailscaled.state" \
    --socket="$TS_SOCKET" \
    --socks5-server="$TS_SOCKS5" &

TS_PID=$!
PROXY_PID=""

cleanup() {
    echo "[EliCloud] Stopping gateway..."
    if [ -n "$PROXY_PID" ]; then
        kill "$PROXY_PID" 2>/dev/null || true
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

# Authenticate using an environment variable
echo "[EliCloud] Connecting to tailnet..."

if [ -n "${TS_AUTHKEY:-}" ]; then
    tailscale --socket="$TS_SOCKET" up \
        --auth-key="$TS_AUTHKEY" \
        --hostname="$TS_HOSTNAME" \
        --accept-dns=false \
        --accept-routes=false \
        --timeout=60s
else
    tailscale --socket="$TS_SOCKET" up \
        --hostname="$TS_HOSTNAME" \
        --accept-dns=false \
        --accept-routes=false \
        --timeout=60s
fi

unset TS_AUTHKEY

echo "[EliCloud] Tailscale connected."

tailscale --socket="$TS_SOCKET" ip -4

# Reverse proxy configuration
export SOCKS5_PROXY="socks5://127.0.0.1:1055"

echo "[EliCloud] Starting reverse proxy on port $PORT..."

python3 /opt/gateway/proxy.py &

PROXY_PID=$!

# Monitor both services
while kill -0 "$TS_PID" 2>/dev/null &&
      kill -0 "$PROXY_PID" 2>/dev/null; do
    sleep 2
done

echo "[EliCloud] A gateway service stopped."
exit 1
