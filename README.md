# Homelab K3s Infrastructure

Kubernetes manifests for a single-node k3s homelab, applied with plain
`kubectl` — no Helm charts of my own, no kustomize overlays. Each app is a
directory of small, readable YAML files.

**This repository is public and contains no credentials.** Secrets are
encrypted with [sealed-secrets](https://github.com/bitnami-labs/sealed-secrets)
before they are committed, and a pre-commit hook blocks plaintext ones. See
[docs/SECRETS.md](docs/SECRETS.md).

Site-specific LAN addresses use documentation placeholders — see [docs/SITE_LOCAL.md](docs/SITE_LOCAL.md).

## Layout

```
manifests/
  common/                 namespaces, storage class
  watchtower/<app>/       one directory per app
  metrotower/             (empty — second node, not yet in use)
docs/SECRETS.md           every credential, how it is created, how to rotate it
docs/jarvis.md            shared LLM inference (sleepy-warm router)
docs/off-lan-tailscale.md host Tailscale + firewall/sshd for coffee-shop access
docs/ci-runner-migration-plan.md  self-hosted GitHub Actions runners plan (Ryzen 7 9700X)
scripts/secrets.sh        generate + seal / seal-generic (or apply) credentials
scripts/jarvis-*.sh       wake / sleep / status / session / lease for JARVIS
docs/jarvis.md            sleepy-warm inference + native Lease
docs/alpha-jarvis-session-contract.md  Alpha cutover interface (Phase 4)
scripts/install-tailscale.sh / firewall-tailscale.sh / harden-sshd.sh
scripts/reconcile-host-security.sh  LLMNR + LAN/CNI firewalld baseline (no tailscale0 trust)
scripts/bootstrap-sealed-secrets.sh
scripts/install-hooks.sh  pre-commit guard against committing secrets
deploy.sh                 apply + validate
```

Each app directory follows the same shape:

| File | Contents |
| --- | --- |
| `deployment.yaml` / `statefulset.yaml` / `daemonset.yaml` | the workload |
| `service.yaml` | ClusterIP, or LoadBalancer where the LAN must reach it |
| `ingress.yaml` | Traefik `IngressRoute`, HTTP + HTTPS |
| `configmap.yaml` | non-secret configuration |
| `pvc.yaml` | the `PersistentVolume` **and** its `PersistentVolumeClaim` |
| `sealedsecret.yaml` | encrypted credentials (generated, then committed) |
| `rbac.yaml` | ServiceAccount and roles, where the app needs API access |

## First deploy

```sh
./scripts/install-hooks.sh                 # once per clone
./scripts/bootstrap-sealed-secrets.sh      # install the controller
./scripts/secrets.sh seal --show           # generate and seal credentials
./scripts/bootstrap-sealed-secrets.sh --backup-key
git add manifests/watchtower/*/sealedsecret.yaml && git commit

./deploy.sh --dry-run                      # server-side validation, no changes
./deploy.sh                                # apply, wait, validate
```

Then:

```sh
./deploy.sh immich                       # one app
./deploy.sh --validate                     # report current state
./scripts/secrets.sh check                 # what exists, in repo and cluster
```

`deploy.sh` verifies the cluster is reachable, the node exists, and the Traefik
and sealed-secrets CRDs are installed — *before* applying anything. Then it
waits on each rollout and reports pod, PVC, IngressRoute and warning-event
state.

No credential blocks a deploy any more: every remaining one is optional, so a
missing one warns and the rest of the stack still goes out. (Tailscale's auth
key used to be the sole exception, and it left with Tailscale.) That is a
convenience, not self-healing — those pods stay in
`CreateContainerConfigError` until the Secret exists, and the warning says so
per app. See [docs/SECRETS.md](docs/SECRETS.md#required-vs-optional).

Read [docs/SECRETS.md](docs/SECRETS.md) first. Several apps (AdGuard Home,
Pocket ID, Uptime Kuma, Beszel) have first-run wizard steps that no manifest
can perform, and Beszel in particular has to be deployed before its agent's
credential can exist.

## Apps

| App | Namespace | Host | Notes |
| --- | --- | --- | --- |
| Traefik | `kube-system` | `traefik.watchtower.local` | k3s's bundled install, tuned via `HelmChartConfig`; dashboard behind BasicAuth |
| AdGuard Home | `adguard` | `dns.watchtower.local` | DNS on :53 via a LoadBalancer Service |
| Pocket ID | `identity` | `id.watchtower.local` | Passkey-only OIDC provider; HTTPS-only |
| Vaultwarden | `identity` | `vault.watchtower.local` | Signups closed; HTTP redirects to HTTPS |
| Beszel | `monitoring` | `beszel.watchtower.local` | Hub Deployment + Agent DaemonSet |
| Uptime Kuma | `monitoring` | `status.watchtower.local` | `NET_RAW` for ICMP monitors |
| Paperless-ngx | `docs` | `paperless.watchtower.local` | Worker concurrency pinned to 1; SQLite + Redis |
| Immich | `immich` | `immich.watchtower.local` | Photo and video backup; PostgreSQL 14 + VectorChord |
| Registry | `infra` | `registry.watchtower.local` | Private container registry with htpasswd auth |
| GitHub runner | `infra` | — (outbound to GitHub only) | Option-1 self-hosted Actions runner for Sapphire; see `manifests/watchtower/github-runner/README.md` |
| Caster | `caster` | `caster.watchtower.local` | Single-tenant Rails application + PostgreSQL 16 |
| Homer | `home` | `start.watchtower.local` | Static landing page; one ConfigMap, no database, no widgets |
| **Nextcloud** | `docs` | `drive.watchtower.local` | Self-hosted Google Drive alternative; PostgreSQL 16 + Redis; Collabora Online at `office.watchtower.local` |
| **JARVIS** | `jarvis` | `ai.watchtower.local` / `jarvis.watchtower.local` | Shared sleepy-warm llama.cpp router (`--models-max 1`); sole GPU owner; see [docs/jarvis.md](docs/jarvis.md) |

Cockpit runs on the host, not in k3s, and is deliberately absent here. Former
`alpha-llama` inference manifests are retired; Alpha is a JARVIS client.

## Conventions

**Storage.** Application state lives under `/mnt/appdata/<app>` on the
Watchtower node. Each app gets a statically defined `PersistentVolume`
(`hostPath`, `storageClassName: appdata`) bound one-to-one to its PVC through
`claimRef`, so a PVC can never bind to another app's data. Reclaim policy is
`Retain` — deleting a PVC never deletes data on disk. `deploy.sh` prints the
`mkdir` commands the node needs if any directories are missing.

**Backups.** Full node and appdata backups are taken to `/mnt/Archive` or
off-host storage prior to node maintenance and migrations.

**Node pinning.** The volumes are host paths, so every workload carries
`nodeSelector: kubernetes.io/hostname: watchtower` and every PV a matching
`nodeAffinity`. If your node is named something else, change it in both places
and set `WATCHTOWER_NODE` for `deploy.sh`.

**Ingress.** One Traefik `IngressRoute` per app on `*.watchtower.local`, with
an HTTP route and an HTTPS route. HTTPS uses Traefik's default self-signed
certificate, which browsers warn about on a `.local` domain. Apps that require
a secure context — Pocket ID (passkeys), Vaultwarden — get a
redirect middleware instead of a plain HTTP route. Point the hostnames at the
Traefik LoadBalancer IP in AdGuard Home; `./deploy.sh --validate` prints the
exact entries.

Traefik is configured with `allowCrossNamespace: false`, so every route,
middleware and service reference in this repo is namespace-local.

**Security.** Everything runs unprivileged unless the app genuinely cannot:
`runAsNonRoot`, all capabilities dropped, `allowPrivilegeEscalation: false`,
`seccompProfile: RuntimeDefault`, a read-only root filesystem wherever the app
tolerates one, and `automountServiceAccountToken: false` on every pod that does
not call the API.

The exceptions, each documented at the top of its manifest:

| Workload | Deviation | Why |
| --- | --- | --- |
| AdGuard Home | root + `NET_BIND_SERVICE` | its first-launch check is a bare `os.Getuid() == 0` test, which no capability can satisfy |
| Uptime Kuma | starts as root, adds `CHOWN`, `SETUID`, `SETGID`, `NET_RAW` | its entrypoint chowns the data volume and then drops to uid 1000 via `setpriv`; the app process itself is unprivileged |
| Beszel agent | host `/proc`, `/sys`, `/etc` mounts | node metrics — still non-root and read-only, via gopsutil's `HOST_*` vars |
| JARVIS | root + `IPC_LOCK`; PSA `privileged`; no read-only rootfs; `hostPort` 8080 on `127.0.0.1` | `load-mode=mlock` needs `IPC_LOCK` (baseline PSA forbids it); upstream `llama.cpp:server-cuda` defaults to uid 0 (optional non-root CUDA not validated for this digest); CUDA scratch needs a writable root; loopback `hostPort` serves node-local `OPENAI_BASE_URL` clients without LAN bind |
| GitHub runner | root + `privileged`; `infra` PSA `privileged`; `START_DOCKER_SERVICE` | Actions Postgres service containers need dockerd; Watchtower has no host `docker.sock` (k3s/containerd), so DinD runs in-process |
| Alpha campaign | PSA `privileged` ceiling; pod `seccomp`/`AppArmor` `Unconfined` | Phase 2 bubblewrap needs unprivileged user namespaces; RuntimeDefault/baseline PSA block `clone(CLONE_NEWUSER)`. Pods remain non-root with capabilities dropped |
| Tailscale Kubernetes Operator | Pods in `tailscale` ns (operator + userspace/L3 proxies); PSA privileged on that namespace | Brian waived 2026-12-03 for MagicDNS Service expose only (no Funnel, no host-TUN subnet-router sidecar). See AGENTS.md invariant 4 exception. |

**Host volume ownership.** `fsGroup` does not automatically recurse through in-tree `hostPath`
volumes. To eliminate brittle manual host `chown` steps, workloads feature self-healing
`initContainers` (`busybox:1.37` running as root with minimal capabilities `CHOWN`, `FOWNER`, `DAC_OVERRIDE`)
that automatically prepare directories, establish subpaths, and enforce exact UID/GID
and mode permissions (`700` for databases) on pod initialization. Application runtimes remain
unprivileged (`runAsNonRoot: true`, capabilities dropped).

Uptime Kuma is the inverse case: it starts as root and drops to uid 1000 in its
own entrypoint, so its directory stays `1000:1000` and it needs `CHOWN`,
`SETUID` and `SETGID` to make the transition.

**Resources.** Every container sets both requests and limits.

## Notes on specific apps

**Traefik** is k3s's bundled install. `helmchartconfig.yaml` layers values onto
it — do not apply a second Traefik deployment alongside it.

**Paperless-ngx** runs on SQLite with Redis as the Celery broker, the lightest
configuration that works at homelab document volumes.
`PAPERLESS_TASK_WORKERS`, `PAPERLESS_THREADS_PER_WORKER` and
`PAPERLESS_WEBSERVER_WORKERS` are all `1`, so OCR processes documents serially
and cannot saturate the node. Move to Postgres past a few thousand documents.

**Tailscale subnet-router / host-TUN pods stay out of this stack.** A pod that
wants exclusive use of the host `tailscale0` TUN will crash-loop against the
host `tailscaled` systemd service:

```
wgengine.NewUserspaceEngine(tun "tailscale0") error: tstun.New("tailscale0"): device or resource busy
```

**Exception (Brian waived 2026-12-03):** the official **Tailscale Kubernetes
Operator** may be installed (Helm `tailscale/tailscale-operator` in namespace
`tailscale`, operator tagged `tag:k8s-operator`) for **MagicDNS Service expose
only** — no Funnel, ClusterIP Services only. Operator proxy pods use userspace
networking and do not claim `tailscale0`. Do not reintroduce a host-TUN
subnet-router sidecar.

If you need the cluster service CIDR on the tailnet as a subnet route, advertise
it from the **host** daemon instead of a pod:

```sh
sudo tailscale up --advertise-routes=192.0.2.0/24,10.43.0.0/16
```
