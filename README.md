# elicloud-gateway

Caddy reverse proxy that forwards public traffic to the EliCloud Nextcloud
origin over Tailscale (userspace networking + SOCKS5). One container per region.

```
client -> platform edge -> Caddy :8080 -> SOCKS5 127.0.0.1:1055 (tailscaled) -> origin :443
```

## Files
| File | Purpose |
|---|---|
| `Caddyfile` | Host allow-list, proxying, retries |
| `gateway.sh` | Starts tailscaled, joins the tailnet, starts Caddy, exits if either dies |
| `Dockerfile` | Pinned Tailscale/Caddy/Alpine; non-root; `HEALTHCHECK` on `/_gateway/health` |
| `tests/smoke.sh` | Shell syntax, shellcheck, `caddy validate` |

## Environment
| Variable | Default | Notes |
|---|---|---|
| `TS_AUTHKEY` | – | Needed on first run only; state persists in `TS_STATE_DIR`. Use a one-off, tagged, expiring key. |
| `TS_HOSTNAME` | `elicloud-gateway` | Tailnet name |
| `TS_STATE_DIR` | `/home/container/tailscale-state` | Must be a persistent volume writable by uid 1000 |
| `PORT` | `8080` | Listen port |
| `ORIGIN_IP` | `100.113.65.104` | Origin tailnet IP |
| `ORIGIN_HOST` | `elicohen.dynv6.net` | TLS name / Host used for origin checks |

## Endpoints
- `/_gateway/health` – gateway liveness (no origin check).
- Everything else for the two allowed hosts is proxied; other hosts get 400.

## Real client IPs (required Nextcloud setting)
Caddy forwards the client address in `X-Forwarded-For`. In Nextcloud `config.php`
add this gateway's tailnet IP (`tailscale ip -4` inside the container) to
`trusted_proxies`, and set `forwarded_for_headers` to `["HTTP_X_FORWARDED_FOR"]`.
Until then Nextcloud logs and brute-force throttling see the gateway, not users.

## Run / test
```sh
docker build -t elicloud-gateway .
docker run --rm -e TS_AUTHKEY=tskey-... -v gw-state:/home/container -p 8080:8080 elicloud-gateway
```
Verify: `curl localhost:8080/_gateway/health`, then
`curl -H 'Host: cloud.elicohen.dynv6.net' localhost:8080/status.php`.

## Operations
- Updates: Dependabot opens PRs for the base images and Actions; CI builds and
  validates before publishing `latest` and `:<sha>`. Roll back by deploying a prior `:<sha>`.
- Origin down: requests retry for 5 s, then return 502/503. There is no active
  health check (it flapped over the Tailscale SOCKS hop); monitor `/status.php` externally.
- Tailscale won't start: check `TS_AUTHKEY` validity/expiry and volume permissions.
- Known limits: single origin per gateway; HTTP/1.1 only to the origin (h2 over
  the SOCKS hop is untested); `proxy.py` (older Python proxy) was removed – see git history.
