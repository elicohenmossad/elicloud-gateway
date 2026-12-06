#!/bin/sh
# Equivalent of compose.yaml for a plain `docker run`.
# Usage: TS_AUTHKEY=tskey-... TS_HOSTNAME=elicloud-gateway-02 ./docker-run.sh
set -eu
TAG="${GATEWAY_TAG:-latest}"
STATE=/data/elicloud-gateway/state
mkdir -p "$STATE"
[ "$(stat -c %u "$STATE")" = 1000 ] || sudo chown 1000:1000 "$STATE"
docker rm -f elicloud-gateway 2>/dev/null || true
exec docker run -d --name elicloud-gateway --restart unless-stopped \
  -e TS_AUTHKEY="${TS_AUTHKEY:-}" \
  -e TS_HOSTNAME="${TS_HOSTNAME:-elicloud-gateway-02}" \
  -p 8080:8080 \
  -v "$STATE:/home/container" \
  --read-only --tmpfs /tmp:uid=1000,gid=1000,mode=1777 \
  --cap-drop ALL --security-opt no-new-privileges:true \
  --log-opt max-size=10m --log-opt max-file=3 \
  "ghcr.io/elicohenmossad/elicloud-gateway:$TAG"
