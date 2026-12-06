# Pinned for reproducible builds; Dependabot proposes updates.
FROM tailscale/tailscale:v1.104.7 AS tailscale

FROM caddy:2.11.9-alpine AS caddy

FROM alpine:3.23

RUN apk add --no-cache \
    ca-certificates \
    curl \
    tini \
 && adduser -D -u 1000 -h /home/container container \
 && mkdir -p /home/container /tmp/caddy-config /tmp/caddy-data \
 && chown -R container:container /home/container /tmp/caddy-config /tmp/caddy-data

COPY --from=tailscale \
    /usr/local/bin/tailscale \
    /usr/local/bin/tailscale

COPY --from=tailscale \
    /usr/local/bin/tailscaled \
    /usr/local/bin/tailscaled

COPY --from=caddy \
    /usr/bin/caddy \
    /usr/bin/caddy

WORKDIR /opt/gateway

COPY gateway.sh /opt/gateway/gateway.sh
COPY Caddyfile /opt/gateway/Caddyfile

RUN chmod 755 /opt/gateway/gateway.sh

ENV TS_STATE_DIR=/home/container/tailscale-state
ENV TS_HOSTNAME=elicloud-gateway
ENV PORT=8080

ENV XDG_CONFIG_HOME=/tmp/caddy-config
ENV XDG_DATA_HOME=/tmp/caddy-data

RUN caddy version && \
    caddy validate \
    --config /opt/gateway/Caddyfile \
    --adapter caddyfile

# Userspace networking needs no privileges; never run as root.
USER container

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=5s --start-period=90s --retries=3 \
    CMD curl -fsS "http://127.0.0.1:${PORT}/_gateway/health" >/dev/null || exit 1

ENTRYPOINT ["/sbin/tini", "--", "/bin/sh", "/opt/gateway/gateway.sh"]
