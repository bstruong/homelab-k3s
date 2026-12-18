# Dojos MCP (Watchtower)

MCP server for Dojos on Watchtower k3s. Lives in the existing `dojo`
namespace (no `namespaces.yaml` change). MagicDNS HTTPS via Tailscale
Operator Ingress (`ingressClassName: tailscale`) — ClusterIP only, no
Funnel, no `tailscale.com/expose` on the Service.

Do **not** commit `*.ts.net` hostnames or private homelab details.

## Secrets (Brian)

Required key in Secret `dojos-mcp-secret` / namespace `dojo`:

- `DOJO_MCP_TOKEN` — bearer token for MCP clients

Agents never reseal or `kubectl apply` SealedSecrets. Seal from a machine
the owner controls (Watchtower kube context or `SEALED_SECRETS_CERT`):

```bash
# Never paste the value into chat, digests, or Cloud Agent sessions.
./scripts/secrets.sh seal-generic dojos-mcp-secret dojo \
  DOJO_MCP_TOKEN="<VALUE_FROM_PASSWORD_MANAGER_NOT_CHAT>" \
  > manifests/watchtower/dojos-mcp/sealedsecret.yaml

git add manifests/watchtower/dojos-mcp/sealedsecret.yaml
git commit -m "chore(dojos-mcp): seal DOJO_MCP_TOKEN"
./deploy.sh --dry-run dojos-mcp && ./deploy.sh dojos-mcp
```

Also ensure `registry-secret` (dockerconfig) exists in `dojo` so the
pod can pull `registry.watchtower.local/dojos-mcp:<tag>`.

## Apply (after manifests + seal)

```bash
# Host dir (uid/gid 1000 for SQLite); deploy.sh also lists this under appdata
ssh <node-hostname> 'sudo mkdir -p /mnt/appdata/dojos-mcp && sudo chown 1000:1000 /mnt/appdata/dojos-mcp'

./deploy.sh dojos-mcp --dry-run
./deploy.sh dojos-mcp
```

Pin the image tag after registry push (never float `:latest` outside
`registry.watchtower.local`). Do **not** restart JARVIS from an agent
session that depends on it.
