# Contributing

Thanks for taking an interest in Homelab K3s. This repo holds declarative manifests and operator scripts for a single-node k3s homelab. Outside contributions are welcome when they improve clarity, safety, or reuse for similar setups.

## Before you open a PR

1. Read [AGENTS.md](AGENTS.md) for layout and safety invariants (especially the JARVIS self-preservation rule and the ban on Tailscale pods).
2. Keep credentials out of git. Seal secrets with `./scripts/secrets.sh`; never commit plaintext `Secret` manifests, `.env` files, or tokens. See [docs/SECRETS.md](docs/SECRETS.md).
3. Prefer placeholders (`<node-hostname>`, `<node-ip>`) over site-specific hostnames or LAN addresses in docs and examples. See [docs/SITE_LOCAL.md](docs/SITE_LOCAL.md).

## Checks to run locally

```sh
yamllint .
gitleaks detect --source . -v
./scripts/secrets.sh check
./deploy.sh --dry-run
```

If you touch a live cluster you control, `./deploy.sh --validate` inspects state without mutating it.

## Scope tips

- Put each app under `manifests/watchtower/<app>/` in small files (`deployment.yaml` / `statefulset.yaml`, `service.yaml`, `ingress.yaml`, and so on).
- Declare explicit `resources.requests` and `resources.limits` on every container.
- Prefer unprivileged pods unless the app header or README documents an exception.
- Traefik is namespace-local (`allowCrossNamespace: false`): keep routes, middlewares, and service refs in the same namespace as the app.

## Pull requests

- Keep PRs focused on one concern (prefer ≤150 LOC vs `main`; see `.cursor/RULES_USAGE.md`).
- Summarize what changed and how you validated it.
- Do not invent credentials, tokens, or private network details for fixtures or examples.
- Coding agents: free Shrek review (`.github/workflows/review.yml` + `@code-review.mdc`). Merge when sticky + Composer say `APPROVED` and CI is green; escalate on `FLAGGED`/error. Cluster-wide, networking, and secrets-infra still need Brian (`AGENTS.md`). Never reseal or apply SealedSecrets from an agent.
