#!/usr/bin/env bash
# Watchtower patch prep: free /, upgrade gpgme/curl, pin GRUB, install backup timer.
# NO reboot. Aborts if kmod-nvidia for 7.3.7 appears (manual review before kernel).
# Usage (TTY for sudo): ./scripts/watchtower-patch-prep.sh [--dry-run]
set -euo pipefail
DRY_RUN=false
for arg in "$@"; do
  case "${arg}" in
    -n|--dry-run) DRY_RUN=true ;;
    -h|--help) echo "Usage: $0 [--dry-run]"; exit 0 ;;
    *) echo "Unknown argument: ${arg}" >&2; exit 1 ;;
  esac
done
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXPECTED_KERNEL="7.3.4-200.fc44.x86_64"
FALLBACK_KERNEL="7.3.6-200.fc44.x86_64"
REMOVE_VER="7.3.3-200.fc44"
run() { if [[ "${DRY_RUN}" == true ]]; then echo "DRY-RUN: $*"; else "$@"; fi; }

echo "=== PRECHECK ==="
RUNNING="$(uname -r)"
[[ "${RUNNING}" == "${EXPECTED_KERNEL}" ]] || {
  echo "ABORT: kernel ${RUNNING}, expected ${EXPECTED_KERNEL}" >&2; exit 1
}
[[ "$(hostname -s)" == "watchtower" ]] || {
  echo "ABORT: hostname must be watchtower" >&2; exit 1
}
df -h / | tee /tmp/watchtower-patch-df-before.txt
[[ "$(df -B1 --output=avail / | tail -1 | tr -d ' ')" -gt 2000000000 ]] || {
  echo "ABORT: <2G free on /" >&2; exit 1
}
grep -q Ready < <(kubectl get node watchtower) || {
  echo "ABORT: node not Ready" >&2; exit 1
}
[[ "${DRY_RUN}" == true ]] || sudo -v
echo "PRECHECK OK (kernel=${RUNNING})"

echo "=== 1) Journal vacuum ==="
# Purpose: shrink journal on / (~1.9G → ~200M)
run sudo journalctl --vacuum-size=200M
journalctl --disk-usage; df -h /

echo "=== 2) dnf clean ==="
# Purpose: drop package caches on /
run sudo dnf clean all
du -sh /var/cache/libdnf5 /var/cache/PackageKit 2>/dev/null || true
df -h /

echo "=== 3) Remove orphaned kernel ${REMOVE_VER} ==="
# Purpose: keep running + fallback; leave kernel-headers alone
PRESENT=()
for suffix in "" "-core" "-modules" "-modules-core" "-devel"; do
  p="kernel${suffix}-${REMOVE_VER}.x86_64"
  rpm -q "${p}" &>/dev/null && PRESENT+=("${p}")
done
p="kmod-nvidia-${REMOVE_VER}.x86_64-620.70.06-1.fc44.x86_64"
rpm -q "${p}" &>/dev/null && PRESENT+=("${p}")
if ((${#PRESENT[@]})); then
  printf 'Removing: %s\n' "${PRESENT[@]}"
  run sudo dnf remove -y "${PRESENT[@]}"
else
  echo "No ${REMOVE_VER} packages; skip"
fi
rpm -q "kernel-core-${EXPECTED_KERNEL}" "kernel-core-${FALLBACK_KERNEL}"
ls "/boot/vmlinuz-${EXPECTED_KERNEL}" "/boot/vmlinuz-${FALLBACK_KERNEL}"
if [[ "${DRY_RUN}" != true ]]; then
  [[ ! -e "/boot/vmlinuz-${REMOVE_VER}.x86_64" ]]
fi
df -h /

echo "=== 4) k3s unused image prune ==="
# Purpose: reclaim unused container image layers only
run sudo k3s crictl rmi --prune
kubectl get node
kubectl -n carnelian get deploy carnelian
kubectl -n circles get deploy circles
kubectl -n jarvis get deploy jarvis
df -h /

echo "=== 5) Security upgrades: gpgme + curl ==="
# Purpose: FEDORA-2026-8c43d2932a + FEDORA-2026-a275b9fb03 (no kernel)
run sudo dnf upgrade -y gpgme gpgmepp curl libcurl
rpm -q gpgme gpgmepp curl libcurl
run sudo dnf needs-restarting -r || true
kubectl get node; kubectl get --raw '/readyz?verbose' >/dev/null
df -h /

echo "=== 6) Kernel 7.3.7 gate ==="
# Purpose: block 7.3.7 until kmod-nvidia exists (2026-11-25 GPU failure mode)
if grep -q '7\.3\.7' < <(dnf -q repoquery 'kmod-nvidia*' 2>/dev/null || true); then
  echo "ABORT: kmod-nvidia for 7.3.7 available — review before installing kernel" >&2
  exit 1
fi
echo "OK: no kmod-nvidia for 7.3.7 — skip kernel"

echo "=== 7) Pin GRUB default to ${EXPECTED_KERNEL} ==="
# Purpose: reboot cannot land on an unusable GPU kernel
run sudo grubby --set-default="/boot/vmlinuz-${RUNNING}"
if [[ "${DRY_RUN}" != true ]]; then
  DEFAULT="$(sudo grubby --default-kernel)"
  echo "default-kernel=${DEFAULT}"
  [[ "${DEFAULT}" == "/boot/vmlinuz-${RUNNING}" ]]
fi

echo "=== 8) Install backup-appdata timer ==="
# Purpose: nightly dumps + rsync (needs archive sshd + real DEST_HOST)
ENV_FILE="${HOME}/.config/homelab/backup-appdata.env"
[[ -f "${ENV_FILE}" ]] || {
  echo "ABORT: create ${ENV_FILE} with real DEST_HOST (not 192.0.2.11)" >&2; exit 1
}
# shellcheck disable=SC1090
source "${ENV_FILE}"
[[ "${DEST_HOST:-192.0.2.11}" != "192.0.2.11" ]] || {
  echo "ABORT: DEST_HOST still placeholder in ${ENV_FILE}" >&2; exit 1
}
run "${REPO_ROOT}/scripts/install-backup-appdata-timer.sh"
systemctl --user list-timers backup-appdata.timer --no-pager || true

echo "=== 9) Free-space summary ==="
df -h / | tee /tmp/watchtower-patch-df-after.txt
echo "Avail GiB≈$(df -BG --output=avail / | tail -1 | tr -dc '0-9') (aim ≥10)"
echo "=== DONE (no reboot). Rollback: GRUB ${EXPECTED_KERNEL}|${FALLBACK_KERNEL}; dnf history undo ==="
