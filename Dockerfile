FROM tailscale/tailscale:latest AS tailscale

FROM alpine:3.23

RUN apk add --no-cache \
    ca-certificates \
    curl \
    python3 \
    py3-aiohttp \
    py3-aiohttp-socks \
    tini

COPY --from=tailscale /usr/local/bin/tailscale /usr/local/bin/tailscale
COPY --from=tailscale /usr/local/bin/tailscaled /usr/local/bin/tailscaled

WORKDIR /opt/gateway

COPY gateway.sh /opt/gateway/gateway.sh
COPY proxy.py /opt/gateway/proxy.py

RUN chmod 755 /opt/gateway/gateway.sh

ENV TS_STATE_DIR=/home/container/tailscale-state
ENV TS_HOSTNAME=elicloud-gateway
ENV PORT=8080
ENV PYTHONUNBUFFERED=1

EXPOSE 8080

ENTRYPOINT ["/sbin/tini", "--", "/bin/sh", "/opt/gateway/gateway.sh"]
