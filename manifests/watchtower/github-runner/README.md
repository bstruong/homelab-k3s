# GitHub Actions runner (Watchtower / Option 1)

k3s `Deployment` of [`myoung34/github-runner:ubuntu-noble`](https://github.com/myoung34/docker-github-actions-runner)
in namespace **`github-runners`** (PSA privileged for hostPath; no DinD). Active:
`bstruong/sapphire` (`github-runner-sapphire-ci` / `-review`) and
`bstruong/hyperbolic-time-chamber` (`github-runner-htc-ci` /
`github-runner-htc-review`). Labels
`self-hosted,watchtower,watchtower-ci|watchtower-review,x64,zen5`.
**No privileged DinD** / no docker.sock. `infra` PSA → baseline.
Plan: [`docs/ci-runner-migration-plan.md`](../../../docs/ci-runner-migration-plan.md).

No `ServiceAccount` / RBAC: outbound HTTPS to GitHub only; `automountServiceAccountToken: false`.

## Credential trust boundary (locked 2026-12-11)

| Rule | Detail |
| --- | --- |
| Store | SealedSecret `github-runners` / `github-runner-token` / key `access-token` only |
| GitOps | Ciphertext at `manifests/watchtower/github-runner/sealedsecret.yaml` → owner applies |
| No Cursor staging | Do **not** put the runner PAT in Cursor secrets (`GITHUB_RUNNER_PAT` forbidden as staging) |
| No jump-box file | Retire plaintext `~/.config/github-runner/pat` on the operator workstation after reseal + apply |
| Who seals | Owner on a machine they control — Cloud Agents never mint/print/seal |

Ciphertext may already be committed from an earlier seal. Live pods still need the
owner to **confirm** the sealed value matches a current FG runner PAT on **live**
private CI repos (not `*-private-archive`), then `./deploy.sh github-runner`.

Until the in-cluster Secret decrypts, pods stay in `CreateContainerConfigError`.

## Seal / relocate the runner credential (owner)

`EPHEMERAL=1` deregisters after each job and the Deployment recreates the pod.
A short-lived **registration token** (~1h) cannot survive that loop. Use a durable
**fine-grained PAT** as `ACCESS_TOKEN` / Secret key `access-token`.

### Preferred: FG PAT → `access-token` (GitOps now)

1. GitHub UI → Fine-grained token named `runner-watchtower-reg-<YYYYMMDD>`.
2. Repos: live private CI only (`bstruong/sapphire`, `hyperbolic-time-chamber`,
   `circles`, `carnelian`, plus any other warm private runners). **Exclude**
   `*-private-archive`.
3. Perms: **Administration** Read/Write + **Metadata** Read (optional Contents/Actions Read).
   Expiry ≤ 90 days. No delete-repo / billing / Secrets write.
4. Seal from a machine the owner controls (Watchtower kube context or `SEALED_SECRETS_CERT`):

```bash
# Never paste the value into chat, digests, or Cloud Agent sessions.
./scripts/secrets.sh seal-generic github-runner-token github-runners \
  access-token="<VALUE_FROM_PASSWORD_MANAGER_NOT_CHAT>" \
  > manifests/watchtower/github-runner/sealedsecret.yaml

git add manifests/watchtower/github-runner/sealedsecret.yaml
git commit -m "chore(github-runner): reseal runner registration PAT"
./deploy.sh --dry-run github-runner && ./deploy.sh github-runner
```

5. Delete `~/.config/github-runner/pat` on the operator workstation; revoke the **old** GitHub token.
6. Audit line (no token value): `store=SealedSecret:github-runners/github-runner-token`.

Do **not** leave interactive `gh auth` OAuth sealed long-term. Classic `repo` PATs
are legacy fallback only — prefer the FG shape above.

### Emergency only: registration token

If you must bring the runner back before a PAT exists, mint a registration
token and temporarily point the Deployment at `RUNNER_TOKEN` / key `token`
(or set `EPHEMERAL=0` so one registration sticks). Revert to the PAT shape
above as soon as possible: a registration token expires in ~1h and will
CrashLoop under `EPHEMERAL=1` after the next job.

```bash
REG=$(gh api -X POST repos/bstruong/sapphire/actions/runners/registration-token --jq .token)
# Only if deployment.yaml still uses RUNNER_TOKEN / key token:
./scripts/secrets.sh seal-generic github-runner-token github-runners \
  token="$REG" \
  > manifests/watchtower/github-runner/sealedsecret.yaml
```

Rotate the PAT with the same `seal-generic` command (overwrite the
SealedSecret) and re-apply.

## Apply

```bash
# Host dirs (deploy.sh usually prints these if missing)
ssh <node-hostname> 'sudo mkdir -p /mnt/appdata/ci-cache \
  /mnt/appdata/ci-runner-work/{sapphire-ci,sapphire-review,htc-ci,htc-review}'

# Dry-run first
./deploy.sh --dry-run github-runner

# Apply just this app (after sealedsecret.yaml is committed or applied)
./deploy.sh github-runner

# Confirm the runner appears Idle under
# https://github.com/bstruong/sapphire/settings/actions/runners
kubectl -n github-runners get pods -l app.kubernetes.io/name=github-runner-sapphire-ci -o wide
kubectl -n github-runners logs -l app.kubernetes.io/name=github-runner-sapphire-ci --tail=100
```

## Postgres Actions service containers (DinD spike)

### Conclusion

**Sapphire `mutation-nightly.yml` uses a Postgres *service container*.** That
requires a Docker engine on the runner. Upstream
[`myoung34/github-runner`](https://github.com/myoung34/docker-github-actions-runner)
documents that Job Services fail without Docker.

Watchtower runs **k3s + containerd**, not a host Docker daemon, so mounting
`/var/run/docker.sock` is not available. This Deployment therefore sets:

| Setting | Value | Why |
| --- | --- | --- |
| `START_DOCKER_SERVICE` | `true` | Start dockerd inside the runner container |
| `securityContext.privileged` | `true` | Required for in-container dockerd |
| `infra` PSA | `enforce: privileged` | baseline PSA rejects privileged pods |

With that, Actions can start `services: postgres:` and the job reaches it on
`localhost:5432` (job on host network path) or via the service label when the
job itself runs in a container: matching GitHub's service-container docs.

### Circuit breaker (if DinD misbehaves on Watchtower)

**Applied (2026-11):** DinD on this runner fails extracting `postgres:15`
(`failed to convert whiteout … operation not permitted`). Sapphire
`mutation-nightly.yml` therefore has **no** `jobs.*.services` Postgres.

Host Postgres for mutation (create once on the Watchtower node):

```bash
mkdir -p /mnt/appdata/sapphire-mutation-pg
podman run -d --name sapphire-mutation-pg --restart=always \
  -e POSTGRES_USER=postgres \
  -e POSTGRES_PASSWORD=sapphire \
  -e POSTGRES_DB=sapphire_test \
  -v /mnt/appdata/sapphire-mutation-pg:/var/lib/postgresql/data:Z \
  -p 54329:5432 \
  docker.io/library/postgres:15
```

The runner pod reaches it via the **node IP** (`status.hostIP` /
DNS `watchtower`), not pod `localhost`. Optional: inject
`WATCHTOWER_HOST_IP` from `fieldRef: status.hostIP` on the Deployment.

If privileged dockerd is blocked or unstable more broadly:

1. Keep this runner for CPU-bound steps that do **not** need service containers.
2. Point mutation at this **host Postgres** (or an in-cluster Postgres Service) via
   workflow env (`TEST_DATABASE_URL=…`) instead of `jobs.*.services`.
3. Leave ARC / scale-to-zero / “all CI on Watchtower” on the raw backlog.

### What was *not* live-validated in this PR

No registration token was sealed and no pod was scheduled on Watchtower.
Treat the DinD path as **designed + documented**; confirm with a
`workflow_dispatch` mutation after the owner seals and applies.

## Posture / rollback / billing (2026-12-11)

No DinD. Prefer host `sapphire-mutation-pg` or upcoming `ci-postgres`.
Follow-ups: review runner, NetworkPolicy, stubs, `ci-postgres`.
Rollback: `CI_RUNS_ON=["ubuntu-latest"]` when Watchtower is down
(`runs-on: ${{ fromJSON(vars.CI_RUNS_ON || '["self-hosted","watchtower"]') }}`).
Self-hosted free today; Dec 2025 `$0.002/min` charge postponed — watch changelog.
Spending limit `$0`. Woodpecker shelved.

## Circles fresh-repo cutover (2026-12-11)

`bstruong/circles` was replaced with a **new empty private repo** + single-commit
squash (public-ready tip). The prior history lives only in private
`bstruong/circles-private-archive` — do not register runners there.

`deployment-stubs.yaml` already uses `REPO_URL=https://github.com/bstruong/circles`
(same name, new repo id). When scaling circles stubs above `replicas: 0`:

1. Ensure the sealed runner PAT can administer runners on the **new** circles repo
   (fine-grained PATs are per-repo — re-grant after recreate).
2. Scale the stub Deployment; `EPHEMERAL=1` will register against the new repo.
3. Confirm Idle under https://github.com/bstruong/circles/settings/actions/runners

No URL string change is required in manifests.

## Sapphire fresh-repo cutover (2026-12-11)

`bstruong/sapphire` was replaced with a **new empty private repo** + single-commit
orphan squash. Dirty history (including address-bearing fixture PDFs on old PR refs)
lives only in private `bstruong/sapphire-private-archive` — **never** register
`watchtower-sapphire-ci` / `watchtower-sapphire-review` there.

`deployment.yaml` already uses `REPO_URL=https://github.com/bstruong/sapphire`
(same name, **new** repo id). After the fresh repo exists and has `main`:

1. Re-grant the sealed runner PAT **Administration** on the **new** `bstruong/sapphire`
   only (exclude `sapphire-private-archive`); reseal + apply if the repo list changed.
2. Restart / recreate the sapphire CI + review Deployments so `EPHEMERAL=1` registers
   against the new repo id (pods that registered before rename stay on the archive).
3. Confirm Idle under https://github.com/bstruong/sapphire/settings/actions/runners
   (not under the archive).

No URL string change is required in manifests. Keep sapphire private until Brian
flips visibility; never point warm runners at the archive — sapphire is the
Watchtower mutation canary on the **live** repo.

Pod templates carry `kubectl.kubernetes.io/restartedAt` so a later
`./deploy.sh github-runner` (after PAT re-grant) rolls sapphire pods and
re-registers on the live repo. Circles/carnelian stubs stay `replicas: 0`.

## Carnelian fresh-repo cutover (2026-12-11)

`bstruong/carnelian` was replaced with a **new empty private repo** + single-commit
squash. Dirty history lives only in `bstruong/carnelian-private-archive` —
**never** register runners there (PR #83 briefly aimed stubs at the archive;
stubs now target live `bstruong/carnelian` again).

`deployment-stubs.yaml` uses `REPO_URL=https://github.com/bstruong/carnelian`.
Before any scale-up above `replicas: 0`: re-grant the runner PAT on the **live**
repo only, then apply; confirm Idle under
https://github.com/bstruong/carnelian/settings/actions/runners.

## Security

- Private live repos only (`bstruong/sapphire`, `circles`, `carnelian`) — never `*-private-archive`.
- Outbound HTTPS (443) only; no inbound ports.
- Root runner image under baseline PSA; **not** privileged (DinD section below is historical).
- JARVIS keeps the GPU; this runner is CPU/RAM only (limits leave headroom).
