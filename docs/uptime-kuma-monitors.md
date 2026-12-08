# Uptime Kuma monitors (Circles / Carnelian)

Monitors live in Uptime Kuma’s SQLite PVC (`/mnt/appdata/uptime-kuma`), not in
git. Alerts use ntfy topic `watchtower-alerts`.

## Desired monitors

| Name | In-cluster URL |
| --- | --- |
| `circles /up` | `http://circles.circles.svc.cluster.local/up` |
| `carnelian /up` | `http://carnelian-mcp.carnelian.svc.cluster.local/up` |
| `carnelian /mcp/health` | `http://carnelian-mcp.carnelian.svc.cluster.local/mcp/health` |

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

Socket.IO (`login` / `add`) via `kubectl exec` into the Kuma pod. Skips existing
names; attaches default / ntfy (`watchtower-alerts`) channels when present.
Never print or commit credentials.

## Manual UI fallback

1. Open `https://status.watchtower.local`.
2. Confirm Notifications → ntfy → topic `watchtower-alerts` (prefer Default).
   Server: `http://ntfy.monitoring.svc.cluster.local:8080` or
   `https://ntfy.watchtower.local`.
3. Add New Monitor → HTTP(s) for each table row (`GET`, `200-299`, enable ntfy).
4. Do not add Circles `/mcp/health` with a stored bearer token.

## Homer

Workspace links use MagicDNS **short** names `http://circles-mcp` and
`http://carnelian-mcp` (no `*.ts.net` in this public tree —
[SITE_LOCAL.md](SITE_LOCAL.md)). HTTPS later. If a short name hits a stale
device, fix Tailscale naming or substitute the full FQDN locally (do not commit).
