# Interview Tutor (Watchtower)

Rails Interview Tutor on Watchtower k3s. Metrotower is a **browser client** only
(`https://interview-tutor.watchtower.local`); do not treat Metrotower localhost
as production.

Library handoff (placeholders, operator checklist, Metrotower access):

`docs/interview-tutor-watchtower-deploy.md` in the Interview Tutor Project store.

## This PR (wiring)

Namespace, `deploy.sh` / `SECRET_SPECS`, `scripts/secrets.sh`, and `docs/SECRETS.md`.
Manifest YAML (Postgres, Deployment, Ingress, …) lands in stacked follow-up PRs.

## Secrets (Brian)

Required keys in Secret `interview-tutor` / namespace `interview-tutor`:

- `postgres-password` — Postgres + `INTERVIEW_TUTOR_DATABASE_PASSWORD`
- `secret-key-base` — `SECRET_KEY_BASE`
- `sentry-dsn` (optional) — GlitchTip DSN for `SENTRY_DSN`

```bash
./scripts/secrets.sh seal interview-tutor
# optional: INTERVIEW_TUTOR_SENTRY_DSN=... ./scripts/secrets.sh seal interview-tutor --force
```

Agents never reseal or `kubectl apply` SealedSecrets.

## Apply (after manifests + seal)

```bash
./deploy.sh interview-tutor --dry-run
./deploy.sh interview-tutor
```

Do **not** restart JARVIS from an agent session that depends on it.
