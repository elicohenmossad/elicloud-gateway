# Deploying a gateway (Debian/Ubuntu host with Docker)

Tested: the published image starts non-root, read-only rootfs, all capabilities
dropped. Not tested: a full tailnet join and live proxying. Check the steps below.

## 0. Role: fallback gateway
The Instabox "standard" machine pauses after 30 min idle and has a 2-8 h runtime
cap, so it is suitable only as a **fallback**, never the primary path.
- Smart Connect probes all gateways in parallel and never waits on a dead one
  beyond its 4 s probe timeout, so a paused machine costs nothing while a primary
  is healthy.
- Mark its link `data-limited="Fallback host; may be paused"` in Smart Connect's
  `index.html`. Limited gateways are chosen only when no unrestricted one is verified.
- A paused machine must be woken (open the dashboard or SSH in) before it can
  serve. Waking it takes time and the tailnet node reconnects on start, so expect
  a cold start of up to a minute. Keep a keepalive (e.g. an external monitor hitting
  `/_gateway/health` every 20 min) only if you accept the idle/runtime cap still applies.
- Use `restart: unless-stopped` (already set) and a persistent state dir so it
  rejoins the tailnet by itself after each resume. Use a non-ephemeral key for this.

## 1. Tailscale prerequisites (admin console)
1. The ACL already allows `tag:elicloud-gateway` -> `100.113.65.104:443`. Make sure
   `tagOwners` lists `tag:elicloud-gateway` (e.g. `["autogroup:admin"]`), or the
   key page will not offer the tag.
2. Note the broad `autogroup:member -> *` rule: it covers users and devices, not
   tagged nodes, so the gateway is limited to the origin by the tag rule above.
3. Settings > Keys > Generate auth key: **Reusable off, Ephemeral off (so the node survives pauses), Pre-approved, Tags = tag:elicloud-gateway, expiry 1 day.**

## 2. Install
```sh
sudo mkdir -p /data/elicloud-gateway/state && sudo chown 1000:1000 /data/elicloud-gateway/state
cd ~ && git clone https://github.com/elicohenmossad/elicloud-gateway && cd elicloud-gateway/deploy
cp .env.example .env && chmod 600 .env && nano .env     # paste TS_AUTHKEY
docker compose up -d        # or: TS_AUTHKEY=... ./docker-run.sh
```
After the first successful start, remove `TS_AUTHKEY` from `.env`; the identity
lives in `/data/elicloud-gateway/state`.

## 3. Verify
```sh
docker logs elicloud-gateway | tail -20       # "Tailscale connected", then caddy running
docker ps --format '{{.Status}}'              # eventually "(healthy)"
curl -s localhost:8080/_gateway/health        # {"service":...,"status":"running"}
curl -s -H 'Host: cloud.elicohen.dynv6.net' localhost:8080/status.php   # Nextcloud JSON
curl -s -o /dev/null -w '%{http_code}\n' -H 'Host: x.example' localhost:8080/   # 400
```
If `status.php` fails: `docker exec elicloud-gateway tailscale --socket=/tmp/tailscaled.sock status`
and confirm the origin is listed and the ACL allows port 443.

## 4. Expose and wire up
- Publish port 8080 (Instabox: Ports tab; elsewhere a DNS record or proxy to host:8080).
- Point the gateway hostname at it. Add its card to Smart Connect only after
  `/status.php` works cross-origin from `https://connect.elicohen.dynv6.net`.
- Nextcloud `config.php`: add this node's tailnet IP (`docker exec elicloud-gateway tailscale --socket=/tmp/tailscaled.sock ip -4`) to `trusted_proxies`; set `forwarded_for_headers` to `['HTTP_X_FORWARDED_FOR']`.
- Test an upload of 3 MiB or more through it before trusting it (the Europe ingress returns 413 above 2 MiB).

## 5. Update / rollback
```sh
docker compose pull && docker compose up -d                 # latest
GATEWAY_TAG=<previous-sha> docker compose up -d             # rollback
```
Known-good earlier sha: `63e84e294946a0608f8ac60e8872488cde31b0ad` (pre Dependabot bumps).

## 6. Troubleshooting
| Symptom | Check |
|---|---|
| Exits at "Tailscale startup timed out" | state dir ownership (uid 1000), disk space |
| Exits during `tailscale up` | key expired/used; generate a new one |
| 503 from gateway | origin unreachable through the tunnel; check `tailscale status`/`ping` and `docker logs` |
| 502/timeouts on large uploads | provider limit upstream (not Caddy); see step 4 |
