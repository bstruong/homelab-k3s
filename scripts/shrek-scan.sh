#!/usr/bin/env bash
# Deterministic no-LLM Shrek scan (shellcheck/yamllint/kubeconform + greps). Exit 0 = clean.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
FINDINGS=()
note() { FINDINGS+=("$1"); echo "FLAG: $1" >&2; }

echo "== shellcheck =="
shellcheck -S error deploy.sh scripts/*.sh || note "shellcheck errors"

echo "== yamllint =="
yamllint -c .yamllint.yaml manifests/ apps/ .github/ || note "yamllint errors"

echo "== kubeconform =="
if command -v kubeconform >/dev/null 2>&1; then
  kubeconform -kubernetes-version "${KUBECONFORM_K8S_VERSION:-1.30.0}" -strict \
    -ignore-missing-schemas -skip SealedSecret,IngressRoute,Middleware,ServersTransport \
    -summary manifests/ apps/ || note "kubeconform errors"
else
  note "kubeconform not installed"
fi

echo "== plaintext Secret / stringData =="
grep -rnE '^kind:[[:space:]]*Secret[[:space:]]*$' manifests/ apps/ 2>/dev/null \
  && note "plaintext kind: Secret (use SealedSecret)" || true
grep -rnE '^[[:space:]]*stringData:' manifests/ apps/ 2>/dev/null \
  && note "plaintext stringData (use SealedSecret)" || true

echo "== unpinned :latest (non-local registry) =="
while IFS= read -r line; do
  [[ -n "$line" && "$line" != *registry.watchtower.local* ]] && note "unpinned :latest: $line"
done < <(grep -rnE 'image:[[:space:]]*[^#[:space:]].*:latest([[:space:]]|$)' manifests/ apps/ 2>/dev/null || true)

echo "== missing resources.limits =="
while IFS= read -r f; do
  grep -qE '^kind:[[:space:]]*(Deployment|StatefulSet|DaemonSet|Job|CronJob)[[:space:]]*$' "$f" \
    && grep -qE '[[:space:]]image:' "$f" && ! grep -qE '[[:space:]]limits:' "$f" \
    && note "missing resources.limits: $f" || true
done < <(find manifests apps -type f \( -name '*.yaml' -o -name '*.yml' \) 2>/dev/null | sort)

if ((${#FINDINGS[@]} > 0)); then
  echo "❌ Shrek scan FLAGGED (${#FINDINGS[@]})" >&2
  printf '%s\n' "${FINDINGS[@]}"; exit 1
fi
echo "✅ Shrek scan clean"; exit 0
