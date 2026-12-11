# Uptime Kuma monitors (Circles / Carnelian)

Monitors live in Uptime Kuma’s SQLite PVC (`/mnt/appdata/uptime-kuma`), not in
git. Alerts use ntfy topic `watchtower-alerts`. See also
[observability-mvp.md](observability-mvp.md).

## Desired monitors

| Name | Type | Target |
| --- | --- | --- |
| `circles /up` | HTTP | `http://circles.circles.svc.cluster.local/up` |
| `carnelian /up` | HTTP | `http://carnelian-mcp.carnelian.svc.cluster.local/up` |
| `carnelian /mcp/health` | HTTP | `http://carnelian-mcp.carnelian.svc.cluster.local/mcp/health` |
| `carnelian gmail sync` | Push | interval 2700s → env `UPTIME_KUMA_PUSH_URL_SYNC` |
| `circles jobs` | Push | interval 2700s → env `UPTIME_KUMA_PUSH_URL_JOBS` |

Services: Circles `circles` (ns `circles`, :80); Carnelian `carnelian-mcp`
(ns `carnelian`, :80) — see each app’s `deploy/k8s/`. **Skip** Circles
`/mcp/health` (Bearer required; no token-free option).

## Script

Admin credentials live in Secret `monitoring/uptime-kuma-admin` (see
[SECRETS.md](SECRETS.md)) — not Vaultwarden.

```sh
export UPTIME_KUMA_USERNAME="$(kubectl -n monitoring get secret uptime-kuma-admin \
  -o jsonpath='{.data.username}' | base64 -d)"
export UPTIME_KUMA_PASSWORD="$(kubectl -n monitoring get secret uptime-kuma-admin \
  -o jsonpath='{.data.password}' | base64 -d)"
# export UPTIME_KUMA_TOTP='......'  # if 2FA

DRY_RUN=1 ./scripts/uptime-kuma-ensure-monitors.sh
./scripts/uptime-kuma-ensure-monitors.sh
unset UPTIME_KUMA_PASSWORD UPTIME_KUMA_USERNAME
```

Socket.IO (`login` / `add` / `getMonitor`) via `kubectl exec`. Skips existing
names; attaches ntfy (`watchtower-alerts`). JSON `push[]` has in-cluster URLs —
seal with `./scripts/secrets.sh seal-generic` into
`sealed-secret-push-{carnelian,circles}.yaml` (keys above); wire via
`secretKeyRef`. Never print/commit plaintext tokens.

## Manual UI fallback

1. Open `https://status.watchtower.local`.
2. Confirm Notifications → ntfy → topic `watchtower-alerts` (prefer Default).
   Server: `http://ntfy.monitoring.svc.cluster.local:8080` or
   `https://ntfy.watchtower.local`.
3. Add New Monitor → HTTP(s) for each table row (`GET`, `200-299`, enable ntfy).
4. Do not add Circles `/mcp/health` with a stored bearer token.

## Homer

Workspace links use MagicDNS **short** names `https://circles-mcp`,
`https://carnelian-mcp`, plus `/jobs` for Mission Control (no `*.ts.net` in this
public tree — [SITE_LOCAL.md](SITE_LOCAL.md)). Requires Tailnet HTTPS Certificates
+ Operator Ingress (`ingressClassName: tailscale`). In-cluster Kuma targets above
stay plain HTTP on ClusterIP. If a short name hits a stale device, fix Tailscale
naming or substitute the full FQDN locally (do not commit).

## Kuma `.bak*` prune (host)

List `/mnt/appdata/uptime-kuma/kuma.db.bak*`, `sqlite3 … 'PRAGMA integrity_check;'`,
keep live `kuma.db` and the newest verified `.bak*`, delete only identified junk.
