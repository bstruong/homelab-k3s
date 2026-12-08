# FRIDAY campaign runner (Watchtower)

Client-side **benchmark Job** for [FRIDAY](https://github.com/bstruong/friday).
JARVIS owns GPU inference (`../jarvis/`). This namespace does **not** run
llama-server. Chat/ops graded suites only (no Pi / Rails bake in the runner image).

## UX

1. From workstation: `scripts/friday_watchtower_kick.sh` (FRIDAY repo; submit-only).
2. Power down the laptop: the Job keeps running here (Lease + heartbeat + cleanup).
3. Phone **ntfy** on topic `friday-campaigns` (no email).
4. Later: review reports under `/mnt/appdata/friday/artifacts/` on Watchtower.
5. Optional: `friday_watchtower_pull.sh` only when promoting into friday-labs git.

## Layout

| Path on node | Purpose |
|---|---|
| `/mnt/appdata/friday/artifacts/` | results, qualifications, reports, logs |
| `/mnt/appdata/friday/src/` | git worktrees for friday / friday-labs / homelab-k3s |

Pod runs as **uid/gid 1000**. After creating appdata: `chcon -Rt container_file_t /mnt/appdata/friday`.
Optional bootstrap: place `.skip-git-sync` in a worktree to keep a host-seeded tree (skip GitHub fetch).

## Manifests

- `pvc.yaml`: hostPath PV+PVC
- `rbac.yaml`: SA `friday-runner` + Role in `jarvis` (get Deployment, scale, Lease)
- `networkpolicy.yaml`: egress to DNS, Service CIDR API, node `:6443` apiserver (no LAN IP in git), JARVIS, ntfy, registry, HTTPS
- `configmap-entrypoint.yaml`: Job entrypoint (`jarvis-session` around campaign)
- `cronjob-campaign.yaml`: suspended CronJob template (`activeDeadlineSeconds`, userns)

## Secrets (do not commit plaintext)

Campaign Jobs publish ntfy with Bearer token from secret `friday/friday-ntfy`
key `token` (mint on the ntfy pod for topic `friday-campaigns`; mirror alpha’s
`alpha/alpha-ntfy` pattern). Create in-cluster only, e.g.:

```bash
# After minting TOKEN on the ntfy pod — never commit the value
kubectl -n friday create secret generic friday-ntfy --from-literal=token="$TOKEN"
# or: ./scripts/secrets.sh seal-generic friday-ntfy friday token="$TOKEN"
```

Also copy `registry-pull` into namespace `friday` before the first image pull
(same Secret used by alpha / odysseus).

`friday-ntfy` is **not** in `deploy.sh` `SECRET_SPECS` (same as alpha): missing
token → Job pods `CreateContainerConfigError`; the rest of the stack still deploys.

## Apiserver reachability

k3s ClusterIP `kubernetes` (`10.43.0.1:443`) can intermittently refuse from
campaign pods. `./deploy.sh friday` discovers the current `endpoints kubernetes`
address/port and patches `KUBERNETES_SERVICE_HOST` / `KUBERNETES_SERVICE_PORT` /
`KUBERNETES_SERVICE_PORT_HTTPS` onto CronJob `friday-campaign` (live object only;
never committed). NetworkPolicy allows Service CIDR **and** TCP `6443` to
`0.0.0.0/0` so the node apiserver works without a hardcoded home-LAN IP.

Per-Job overrides (Friday kick script) still win when set:

```bash
FRIDAY_JOB_KUBERNETES_SERVICE_HOST=<apiserver-ip> \
FRIDAY_JOB_KUBERNETES_SERVICE_PORT=6443 \
  ./scripts/friday_watchtower_kick.sh
```

## Image

CronJob ships `registry.watchtower.local/friday-runner:bootstrap` (no digest yet)
so `./deploy.sh --dry-run` / apply of the template is safe before the first push.
**Live Jobs need a digest pin** — kick supplies `FRIDAY_RUNNER_IMAGE=...@sha256:...`.

Build/push from the FRIDAY repo, then update the pin:

```bash
cd <checkout>/friday
FRIDAY_RUNNER_IMAGE=registry.watchtower.local/friday-runner:bootstrap \
  ./docker/friday-runner/build-push.sh
# Record registry content digest into runner-image.pin + cronjob-campaign.yaml
# (image + FRIDAY_RUNNER_IMAGE + FRIDAY_RUNNER_IMAGE_DIGEST), then:
#   ./deploy.sh friday
```

Promotable graded Jobs:

```bash
FRIDAY_RUNNER_IMAGE=registry.watchtower.local/friday-runner@sha256:... \
FRIDAY_GIT_SHA=<40> FRIDAY_LAB_GIT_SHA=<40> HOMELAB_GIT_SHA=<40> \
FRIDAY_CAMPAIGN_FROM=ops \
  ./scripts/friday_watchtower_kick.sh
```

Durable runner pin: `runner-image.pin` (kept in sync with CronJob `image` +
`FRIDAY_RUNNER_IMAGE` / `FRIDAY_RUNNER_IMAGE_DIGEST` after first push). Kick may
override; never substitute a local podman/docker `RepoDigests` value.
`FRIDAY_ALLOW_MOVING_REFS=1` is diagnostics-only (not promotable).

Default `FRIDAY_CAMPAIGN_FROM=ops` → `scripts/run_ops_capability_map.sh`.
Lease holder: `friday-campaign`. Lifecycle: [docs/alpha-jarvis-session-contract.md](../../../docs/alpha-jarvis-session-contract.md).
