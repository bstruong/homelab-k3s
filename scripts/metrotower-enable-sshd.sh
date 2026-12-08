#!/usr/bin/env bash
# Enable sshd on the archive host so Watchtower can push backups.
# Run on metrotower (TTY for sudo): ./scripts/metrotower-enable-sshd.sh [--dry-run]
set -euo pipefail
DRY_RUN=false
for arg in "$@"; do
  case "${arg}" in
    -n|--dry-run) DRY_RUN=true ;;
    -h|--help) echo "Usage: $0 [--dry-run]"; exit 0 ;;
    *) echo "Unknown argument: ${arg}" >&2; exit 1 ;;
  esac
done
[[ "$(hostname -s 2>/dev/null || hostname)" != "watchtower" ]] || {
  echo "ERROR: refuse to run on watchtower" >&2; exit 1
}
run() { if [[ "${DRY_RUN}" == true ]]; then echo "DRY-RUN: $*"; else "$@"; fi; }
[[ "${DRY_RUN}" == true ]] || sudo -v
echo "=== Enable sshd ==="
# Purpose: accept Watchtower rsync/SSH into /mnt/archive
if systemctl is-active --quiet sshd 2>/dev/null; then
  echo "sshd already active"
else
  run sudo systemctl enable --now sshd
fi
if [[ "${DRY_RUN}" == true ]]; then
  systemctl is-active sshd || echo "sshd inactive (expected before enable)"
else
  systemctl is-active sshd
  systemctl is-enabled sshd
fi
echo "=== Done ==="
