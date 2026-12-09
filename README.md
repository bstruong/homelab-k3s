# Homelab K3s

Single-node k3s manifests and operator scripts for a self-hosted homelab: apps, Sealed Secrets, network policies, and the GPU runner used by the [Alpha](https://github.com/bstruong/alpha) LLM eval harness. Aimed at operators who want plain `kubectl` YAML rather than custom Helm charts or kustomize overlays for day-to-day deploys.

**Status:** Active.

**This repository is public and contains no readable credentials.** Secrets are encrypted with [sealed-secrets](https://github.com/bitnami-labs/sealed-secrets) before commit. A pre-commit hook and gitleaks block plaintext leaks. See [docs/SECRETS.md](docs/SECRETS.md). Site-local LAN values use documentation placeholders; see [docs/SITE_LOCAL.md](docs/SITE_LOCAL.md).

## What's running

| Service | Purpose |
| --- | --- |
| Traefik | Ingress controller (k3s bundled install, tuned via `HelmChartConfig`) |
| AdGuard Home | LAN DNS and blocking |
| Pocket ID | Passkey-only OIDC provider |
| Vaultwarden | Bitwarden-compatible password manager |
| Beszel | Node metrics hub and agent |
| Uptime Kuma | Uptime monitoring and status page ([Circles/Carnelian monitors](docs/uptime-kuma-monitors.md)) |
| ntfy | Push notification sink for monitors and Alpha campaigns |
| Paperless-ngx | Document archive (OCR) |
| Immich | Photo and video library |
| Nextcloud | Files and Collabora Online |
| Homer | Static start page (ConfigMap only) |
| Registry | Private container registry |
| GitHub runner | Self-hosted Actions runner for private repos |
| Caster | Single-tenant Rails app + Postgres |
| Odysseus | Personal AI workspace (SearXNG + Chroma) |
| Dojos | Host-backed coding practice apps fronted by Traefik |
| cert-manager | Homelab CA leaf certificates |
| Cockpit (cert only) | TLS cert for host Cockpit; Cockpit itself is not in k3s |
| JARVIS | Shared sleepy-warm llama.cpp GPU router for LLM clients |
| Alpha runner | Graded Alpha campaign Jobs that talk to JARVIS |

## How it's built

- **k3s** on one node, with app manifests under `manifests/watchtower/<app>/`.
- **Traefik** for HTTP/HTTPS IngressRoutes; `allowCrossNamespace: false`.
- **NetworkPolicies** on selected apps (egress/ingress least privilege).
- **Sealed Secrets** for credentials, plus **gitleaks** and a **pre-commit hook** (`scripts/install-hooks.sh`).
- **Tailscale** on the host (`tailscaled`); official **Kubernetes Operator** allowed for MagicDNS Service expose only (no Funnel, no host-TUN sidecars). See [docs/off-lan-tailscale.md](docs/off-lan-tailscale.md) and [AGENTS.md](AGENTS.md).
- **Script-based** reconcile and hardening (`deploy.sh`, `scripts/reconcile-host-security.sh`, firewall/sshd helpers).

## Repo layout

| Path | Contents |
| --- | --- |
| `manifests/` | Live k3s YAML: `common/` plus `watchtower/<app>/` |
| `apps/` | Older kustomize-shaped copies of a subset of apps (CI still scans them) |
| `infrastructure/` | Traefik and sealed-secrets install helpers |
| `docs/` | Secrets, JARVIS, Tailscale, Alpha contracts, runbooks |
| `scripts/` | Deploy helpers, secrets sealing, JARVIS session/lease, host harden |
| `deploy.sh` | Apply, dry-run, and validate the stack |
| `AGENTS.md` | Conventions for automated agents working in this repo |
| `CONTRIBUTING.md` | Short contributor guide (secrets, checks, PR scope) |

## Quick start

```sh
./scripts/install-hooks.sh
./scripts/bootstrap-sealed-secrets.sh
./scripts/secrets.sh seal --show
./deploy.sh --dry-run
./deploy.sh
```

Per-app apply: `./deploy.sh <app>`. Validation only: `./deploy.sh --validate`. Full credential and first-run notes: [docs/SECRETS.md](docs/SECRETS.md). Agent-specific guardrails (including JARVIS self-preservation): [AGENTS.md](AGENTS.md). Contribution norms: [CONTRIBUTING.md](CONTRIBUTING.md).

## Conventions (short)

**Storage.** App state under `/mnt/appdata/<app>` via static hostPath PVs (`storageClassName: appdata`, reclaim `Retain`).

**Node pinning.** Workloads use `nodeSelector: kubernetes.io/hostname: <node-hostname>` (override with `WATCHTOWER_NODE` for `deploy.sh` if your node name differs).

**Ingress.** Traefik `IngressRoute`s on `*.<site>.local`, with HTTPS via cert-manager / homelab CA where configured.

**Security.** Prefer unprivileged pods (`runAsNonRoot`, dropped capabilities, `RuntimeDefault` seccomp). Documented exceptions live in the app manifests (AdGuard, Uptime Kuma, Beszel agent, JARVIS, GitHub runner, Alpha, Tailscale Kubernetes Operator).

**No Tailscale host-TUN pod.** Host `tailscaled` already owns `tailscale0`; a subnet-router / host-TUN sidecar will crash-loop. **Exception (Brian waived 2026-12-03):** the official Tailscale Kubernetes Operator (`tailscale` namespace, `tag:k8s-operator`) may expose ClusterIP Services via MagicDNS only — no Funnel; proxies use userspace networking. Advertise subnet routes from the host daemon if needed. Documented with other exceptions in app manifests / AGENTS.md.

## License

Apache License 2.0. See [LICENSE](LICENSE).
