# Secrets

**This repository is public.** No credential is committed to it in a form
anyone can read, and the tooling is built so that committing one by accident
takes deliberate effort.

## How it works

Credentials reach the cluster one of two ways.

**Sealed Secrets (the supported path).** The
[sealed-secrets](https://github.com/bitnami-labs/sealed-secrets) controller
generates a keypair inside the cluster. `kubeseal` encrypts a Secret to the
public half, producing a `SealedSecret` that only that controller can decrypt.
Those encrypted manifests live in this repo at
`manifests/watchtower/<app>/sealedsecret.yaml` and are safe to publish: an
attacker with the whole repository gets ciphertext and nothing else.

**Direct Secrets (the fallback).** `scripts/secrets.sh apply` creates ordinary
Secrets in the cluster and writes nothing to disk. Use this if you would rather
not run the controller; the tradeoff is that your credentials then exist only
in the cluster, so their backup is on you.

Either way, plaintext never touches the filesystem: values are generated in
memory and piped straight into `kubeseal` or `kubectl`.

## Setup

```sh
./scripts/install-hooks.sh                  # pre-commit guard, once per clone
./scripts/bootstrap-sealed-secrets.sh       # install the controller
./scripts/secrets.sh seal --show            # generate, seal, print once
./scripts/bootstrap-sealed-secrets.sh --backup-key
git add manifests/watchtower/*/sealedsecret.yaml && git commit
./deploy.sh
```

`--show` is the only time the generated values are ever printed. Put them in a
password manager at that moment; they are stored as ciphertext and hashes and
cannot be recovered afterwards.

**Back up the controller's private key.** Without it, a rebuilt cluster cannot
decrypt anything in this repo and every credential has to be regenerated. The
backup file is gitignored, but move it offline rather than relying on that.

## What the guards actually block

`scripts/install-hooks.sh` points `core.hooksPath` at `scripts/git-hooks`. The
pre-commit hook rejects:

* any file containing `kind: Secret`: seal it instead
* `stringData:` blocks
* `.env` files, `*.pem`, `*.key`, and SSH private keys
* Tailscale auth keys (`tskey-…`) and Postgres URLs with inline passwords
* anything `gitleaks` flags, if it is installed (`brew install gitleaks`)

`.gitignore` covers the plaintext intermediates and key backups. `.gitleaks.toml`
drives full-history scanning: `gitleaks detect`.

The hook is a safety net, not a boundary: `--no-verify` bypasses it. The real
protection is that no workflow here ever writes a plaintext credential to disk.

## The secrets

`./scripts/secrets.sh list` prints this table; `check` reports what exists.

| App | Namespace | Secret | Keys | Blocks deploy? |
| --- | --- | --- | --- | --- |
| Traefik | `kube-system` | `traefik-dashboard-auth` | `users` | no |
| Vaultwarden | `identity` | `vaultwarden` | `admin-token` | no |
| Beszel | `monitoring` | `beszel-agent` | `hub-public-key` | no |
| Uptime Kuma | `monitoring` | `uptime-kuma-admin` | `username`, `password` | no |
| Paperless-ngx | `docs` | `paperless-ngx` | `secret-key`, `admin-user`, `admin-password` | no |
| Registry | `infra` | `registry-htpasswd` | `htpasswd` | no |
| GitHub runner | `github-runners` | `github-runner-token` | `access-token` (durable PAT; use `seal-generic`) | no |
| Dojos MCP | `dojo` | `dojos-mcp-secret` | `DOJO_MCP_TOKEN` (use `seal-generic`; see app README) | no |
| Caster | `caster` | `caster` | `postgres-password`, `secret-key-base` | yes |
| Interview Tutor | `interview-tutor` | `interview-tutor` | `postgres-password`, `secret-key-base`, `sentry-dsn` (optional GlitchTip DSN) | yes (DSN optional) |
| Immich | `immich` | `immich` | `postgres-password` | yes |
| Nextcloud | `docs` | `nextcloud` | `postgres-password`, `admin-user`, `admin-password` | yes |

Campaign ntfy tokens are **not** in `SECRET_SPECS` / `secrets.sh list` (minted on
the ntfy pod; create in-cluster only — never commit plaintext):

| App | Namespace | Secret | Keys |
| --- | --- | --- | --- |
| Alpha campaigns | `alpha` | `alpha-ntfy` | `token` |
| Friday campaigns | `friday` | `friday-ntfy` | `token` |

See `manifests/watchtower/alpha/README.md` and `manifests/watchtower/friday/README.md`.

### Required vs optional

Nothing aborts `deploy.sh` any more. Every key is marked optional (a `?` suffix
in `SECRET_SPECS`), so one missing credential never stops the other apps from
deploying: the affected pod sits in `CreateContainerConfigError` and the deploy
reports it per app.

Tailscale's `authkey` was the one required key, on the grounds that a subnet
router with no auth key has nothing to do and cannot obtain one later. Tailscale
was removed from the stack (see the README), and the requirement left with it.

**Optional does not mean the app copes without it.** Every reference in these
manifests is a plain `secretKeyRef` with no `optional: true`, so a pod whose
Secret is missing sits in `CreateContainerConfigError` until you create it.
What optional buys you is a warning and a working deploy for everything else,
instead of an abort. `deploy.sh` names the exact consequence per app.

The one genuinely graceful case is Traefik: without `traefik-dashboard-auth`
the dashboard route returns 500 and Traefik itself is unaffected.

Beszel is optional for a different reason: its key *cannot* exist before the
first deploy. See the ordering section below.

Notes on the ones with sharp edges:

* **`traefik-dashboard-auth/users`** is an htpasswd line, not a password. Only
  the bcrypt hash is stored; the password is shown once by `--show`.
* **`beszel-agent/hub-public-key`** cannot be generated ahead of time: see
  below.
* **`github-runner-token/access-token`** is a durable **fine-grained** GitHub PAT
  with Administration on **live** private CI repos only (`bstruong/sapphire`,
  `hyperbolic-time-chamber`, `circles`, `carnelian`, … — never
  `*-private-archive`). The Deployment maps it
  to `ACCESS_TOKEN` so `EPHEMERAL=1` can re-register after each job. It is
  **never** generated by this repo and must **not** be staged in Cursor secrets
  (`GITHUB_RUNNER_PAT`). Prefer sealing from the operator workstation (retire any
  plaintext copy at `~/.config/github-runner/pat` after apply). Seal:

  ```sh
  ./scripts/secrets.sh seal-generic github-runner-token github-runners \
    access-token="<VALUE_FROM_PASSWORD_MANAGER_NOT_CHAT>" \
    > manifests/watchtower/github-runner/sealedsecret.yaml
  ```

  Namespace change requires reseal (SealedSecrets bind name+ns). See
  `manifests/watchtower/github-runner/README.md`. Do not invent tokens.

## Ordering: Beszel

The hub creates its SSH keypair on first start, so the agent's Secret cannot
exist until the hub has run once.

1. `./deploy.sh beszel`: the agent CrashLoops until step 4. That is expected.
2. Open <https://beszel.watchtower.local> and create the admin account.
3. **Add System** → copy the public key it displays.
4. `./scripts/secrets.sh seal beszel --force` (or `apply beszel --force`) and
   paste the key when prompted.
5. `kubectl -n monitoring rollout restart daemonset/beszel-agent`

Register the system in the hub with host `watchtower` and port `45876`.

## Credentials that are not Kubernetes Secrets

These apps own their own credential store and set it up through a first-run
wizard. Nothing in a manifest can provision them.

**AdGuard Home**: <https://dns.watchtower.local> runs a setup wizard. Set the
admin interface to port **3000** and DNS to **53**; the Service and probes
assume 3000. The password is bcrypt-hashed into
`/mnt/appdata/adguard-home/conf/AdGuardHome.yaml`. To reset it, edit the
`users:` block on the node and restart the deployment.


**Pocket ID**: passkey-only, so there is no admin password. The first-run
setup link is printed in the pod log:
`kubectl -n identity logs deploy/pocket-id | grep -i setup`. Note that passkeys
are bound to `APP_URL`: changing the hostname later invalidates every
registered credential.

**Uptime Kuma**: the first page load still creates the admin account in the app
SQLite PVC (not git). After that, agents use the Kubernetes Secret
`monitoring/uptime-kuma-admin` (`username` / `password`) — sealed at
`manifests/watchtower/uptime-kuma/sealed-secret-admin.yaml`. Never print or
commit the plaintext. Load it for the ensure script:

```sh
export UPTIME_KUMA_USERNAME="$(kubectl -n monitoring get secret uptime-kuma-admin \
  -o jsonpath='{.data.username}' | base64 -d)"
export UPTIME_KUMA_PASSWORD="$(kubectl -n monitoring get secret uptime-kuma-admin \
  -o jsonpath='{.data.password}' | base64 -d)"
```

To rotate: generate a new password, bcrypt-update the `user` row in the PVC
SQLite (or Kuma’s `extra/reset-password.js`), rewrite the Secret / SealedSecret,
and do not log the value. Circles / Carnelian monitors:
[uptime-kuma-monitors.md](uptime-kuma-monitors.md).

**Vaultwarden master passwords**: chosen per user in the web vault and never
sent to the server. They cannot be provisioned, and there is no recovery.
`SIGNUPS_ALLOWED` is `false`; invite users from the `/admin` panel.

## Rotation

```sh
./scripts/secrets.sh seal <app> --force --show
git add manifests/watchtower/<app>/sealedsecret.yaml && git commit
./deploy.sh <app>
kubectl -n <namespace> rollout restart deployment/<name>
```

The restart is required, not optional: Secrets consumed through `env` are read
once at container start.

## If something leaks

1. Rotate at the source first: change the Postgres password, regenerate the
   Vaultwarden admin token, revoke the key at whichever service issued it. A
   credential removed from git but still valid is still leaked.
2. Rotate with `--force` as above and redeploy.
3. Only then worry about the history. Rewriting it with `git filter-repo` is
   worth doing, but treat anything ever pushed to a public remote as
   permanently disclosed: clones, forks and caches keep it.
4. If the sealed-secrets private key itself is exposed, rotate the controller's
   keypair and re-seal everything; the committed ciphertext must be considered
   readable.

## Site inventory

LAN IPs, MACs, and tailnet FQDNs are out of scope for this public repo: see [SITE_LOCAL.md](./SITE_LOCAL.md).
