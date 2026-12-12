# GitHub Actions runner (Watchtower / Option 1)

k3s `Deployment` of [`myoung34/github-runner:ubuntu-noble`](https://github.com/myoung34/docker-github-actions-runner)
in namespace **`github-runners`** (PSA privileged for hostPath; no DinD). `bstruong/sapphire` canary
`github-runner-sapphire-ci`, labels `self-hosted,watchtower,watchtower-ci,x64,zen5`.
**No privileged DinD** / no docker.sock. `infra` PSA → baseline.

No `ServiceAccount` / RBAC: outbound HTTPS to GitHub only; `automountServiceAccountToken: false`.

## Blockers (owner action required)

This PR ships manifests + runbook only. Live apply needs secrets and cluster
access the agent does not have:

1. **Real registration token or PAT**: never invent or commit plaintext.
2. **SealedSecret**: `manifests/watchtower/github-runner/sealedsecret.yaml` is
   intentionally absent until the owner seals.
3. **Cluster apply**: `./deploy.sh github-runner` on Watchtower after seal.
4. **GitHub spending limit $0**: verify in Billing settings (plan Phase 1).

Until the Secret exists, the pod stays in `CreateContainerConfigError`.

## Seal the runner credential (owner)

`EPHEMERAL=1` deregisters after each job and the Deployment recreates the pod.
A short-lived **registration token** (~1h, Settings → Actions → Runners →
New self-hosted runner, or `gh api -X POST repos/OWNER/REPO/actions/runners/registration-token`)
cannot survive that loop. The Deployment therefore expects a durable
**PAT** as `ACCESS_TOKEN` / Secret key `access-token`.

### Preferred: durable PAT → `access-token`

Create a **classic** PAT with `repo` scope (private repos), or a
**fine-grained** PAT on `bstruong/sapphire` with permission to manage
self-hosted runners (Administration: Read and write). `gh` cannot mint
classic/fine-grained PATs via API: create one in GitHub → Settings →
Developer settings. An interim restore may temporarily use a `gh auth`
OAuth token: replace it ASAP with a dedicated classic (`repo`) or
fine-grained runner PAT, reseal `access-token`, and re-apply. Do **not**
leave interactive OAuth sealed long-term.

```bash
# From the homelab-k3s repo root, with kubectl context = Watchtower and
# sealed-secrets controller running (or SEALED_SECRETS_CERT pointing at the
# public cert).

./scripts/secrets.sh seal-generic github-runner-token github-runners \
  access-token="<FINE_GRAINED_PAT_ALL_PRIVATE_CI_REPOS>" \
  > manifests/watchtower/github-runner/sealedsecret.yaml

git add manifests/watchtower/github-runner/sealedsecret.yaml
git commit -m "chore(github-runner): reseal PAT for github-runners ns"
./deploy.sh --dry-run github-runner && ./deploy.sh github-runner
kubectl -n github-runners get pods -l app.kubernetes.io/part-of=github-runner
kubectl -n infra delete deploy github-runner-sapphire --ignore-not-found
```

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
ssh <node-hostname> 'sudo mkdir -p /mnt/appdata/ci-cache /mnt/appdata/ci-runner-work/sapphire-ci'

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
