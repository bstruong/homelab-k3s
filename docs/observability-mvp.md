# Observability MVP (Circles / Carnelian)

Brian: errors → ntfy; metrics = Beszel + Uptime Kuma; logs = `kubectl`/stern.

Push (2700s): `carnelian gmail sync` → `UPTIME_KUMA_PUSH_URL_SYNC`;
`circles jobs` → `UPTIME_KUMA_PUSH_URL_JOBS`. Seal/wire per
[uptime-kuma-monitors.md](uptime-kuma-monitors.md). Circles ntfy mirrors
Carnelian (`NTFY_URL` + `NTFY_TOKEN` on `circles-mcp`). Backup dumps Circles
Postgres; prune Kuma `.bak*` only after integrity check (keep live + newest bak).

Debug: Homer `/jobs` → Kuma/ntfy → `kubectl logs` → Beszel.
