# Homelab K3s: Agent and Infrastructure Conventions

Declarative Kubernetes manifests for the single-node k3s homelab (`manifests/watchtower/<app>/`). Plain `kubectl` + `deploy.sh`: no custom Helm charts or kustomize overlays for routine deploys.

## Verification Commands
- **YAML Lint:** `yamllint .`
- **Secret Scan (Required before commit):** `gitleaks detect --source . -v` and `./scripts/secrets.sh check`
- **Cluster Dry-Run Validation:** `./deploy.sh --dry-run` (or `./deploy.sh --validate` to inspect live state without mutating)
- **PR review:** Free Shrek gates (`.github/workflows/review.yml`: ≤150 LOC + `scripts/shrek-scan.sh` + sticky) plus Composer five-checks via `.cursor/rules/code-review.mdc` (see `.cursor/RULES_USAGE.md`). No paid LLM APIs. **Merge when CI is green and Shrek says `APPROVED`; do not send PRs to Brian.** Escalate only on sticky/Composer `FLAGGED` or an error. Autonomy exceptions below still require Brian even when APPROVED.

## Merge gate & GitOps autonomy
- **Merge:** Sticky `<!-- homelab-shrek-review -->` + Composer `@code-review.mdc` both `APPROVED`, and `CI` workflow green → merge without asking Brian. `FLAGGED` or review/CI error → escalate; do not merge.
- **Auto (Shrek + CI only):** app namespaces under `manifests/watchtower/<app>/` (except secrets-infra paths) and `manifests/watchtower/github-runners/` (GitOps docs/manifests that do not reseal or rotate credentials).
- **Brian review required (even if APPROVED):** cluster-wide changes (`manifests/common/`, Traefik/`HelmChartConfig`, node/host harden scripts that affect the whole cluster), networking (NetworkPolicy, IngressRoute/middleware shared patterns, Tailscale operator/ACL, firewall/sshd), and secrets-infra (any `sealedsecret.yaml`, `scripts/secrets.sh` / seal bootstrap, credential rotation).
- **Never** reseal or `kubectl apply` SealedSecrets from an agent session. Draft plaintext locally only when Brian asked; Brian seals and applies.
- Watchtower apply remains operator/Brian (`./deploy.sh`); agents PR GitOps and stop at merge unless a bet explicitly includes apply.

## Core Invariants
1. **Zero Plaintext Secrets in Git:**
   - This repository is public. All credentials must be sealed via `sealed-secrets` (`sealedsecret.yaml`).
   - Never commit plaintext `Secret` manifests, `.env` files, tokens, or private IPs/MagicDNS hostnames where prohibited.
2. **Self-Contained App Layout (`manifests/watchtower/<app>/`):**
   - Keep each app to small, readable files (`deployment.yaml` / `statefulset.yaml`, `service.yaml`, `ingress.yaml`, `configmap.yaml`, `pvc.yaml`, `sealedsecret.yaml`, `rbac.yaml`).
   - Traefik has `allowCrossNamespace: false`: all routes, middlewares, and service references must be namespace-local.
   - Every container must declare explicit `resources.requests` and `resources.limits`.
   - Prefer unprivileged pods (`runAsNonRoot: true`, dropped capabilities, `allowPrivilegeEscalation: false`, `seccompProfile: RuntimeDefault`) unless documented in the README exception notes or the app manifest header.
3. **JARVIS Self-Preservation Guardrail (CRITICAL for Local Agents):**
   - If you are running via an inference client pointed at JARVIS (`jarvis` namespace), **NEVER** execute `./deploy.sh jarvis`, `kubectl rollout restart -n jarvis`, or `./scripts/jarvis-down.sh` during your turn: restarting or sleeping JARVIS will terminate your own active LLM inference connection mid-execution. Only edit manifests and validate with `./deploy.sh --dry-run`.
4. **No Tailscale Pod (subnet-router / host-TUN sidecars):** The node runs `tailscaled` as a host systemd service. Never add a Tailscale container/pod that wants the host `tailscale0` TUN (it will crash-loop fighting the host). **Exception (Brian waived 2026-12-03):** the official **Tailscale Kubernetes Operator** (`tailscale` namespace, Helm chart `tailscale/tailscale-operator`, operator tagged `tag:k8s-operator`) is allowed for MagicDNS Service expose only — **no Funnel**, ClusterIP Services only. Operator proxy pods use userspace networking and do not claim `tailscale0`.

## Docs vs agents
Human-facing overview lives in `README.md`. Keep long operator runbooks under `docs/`. Prefer placeholders (`<node-hostname>`, `<node-ip>`) over site-specific machine names or LAN addresses in new prose.
