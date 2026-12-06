#!/bin/sh
# Offline checks: shell syntax, Caddyfile validity. Run in CI and before release.
set -eu
cd "$(dirname "$0")/.."
sh -n gateway.sh
if command -v shellcheck >/dev/null 2>&1; then shellcheck gateway.sh tests/smoke.sh; fi
caddy validate --config Caddyfile --adapter caddyfile
echo "smoke: ok"
