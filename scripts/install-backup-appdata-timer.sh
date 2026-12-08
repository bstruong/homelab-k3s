#!/usr/bin/env bash
# Install the backup-appdata user systemd timer on Watchtower (no root required).
# Requires: lingering enabled for the installing user; DEST_HOST set in env file.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UNIT_SRC="${REPO_ROOT}/scripts/systemd/user"
UNIT_DST="${HOME}/.config/systemd/user"
ENV_DIR="${HOME}/.config/homelab"
ENV_FILE="${ENV_DIR}/backup-appdata.env"
SCRIPT="${REPO_ROOT}/scripts/backup-appdata.sh"

if [[ ! -x "$SCRIPT" ]]; then
  echo "ERROR: backup script missing or not executable: $SCRIPT" >&2
  exit 1
fi

mkdir -p "$UNIT_DST" "$ENV_DIR"

if [[ ! -f "$ENV_FILE" ]]; then
  cat >"$ENV_FILE" <<'EOF'
# Site-local only — do not commit. Replace DEST_HOST with the archive host
# (LAN IP or resolvable hostname). Archive host must accept SSH from Watchtower
# (sshd enabled) as DEST_USER into DEST_PATH.
DEST_HOST=192.0.2.11
DEST_PATH=/mnt/archive/watchtower-backup
DEST_USER=brian
EOF
  chmod 600 "$ENV_FILE"
  echo "Wrote template $ENV_FILE — edit DEST_HOST before enabling the timer."
fi

install -m 0644 "${UNIT_SRC}/backup-appdata.service" "${UNIT_DST}/backup-appdata.service"
install -m 0644 "${UNIT_SRC}/backup-appdata.timer" "${UNIT_DST}/backup-appdata.timer"

# Point ExecStart at this checkout if the default ~/homelab-k3s path differs
if [[ "$REPO_ROOT" != "${HOME}/homelab-k3s" ]]; then
  sed -i "s|^ExecStart=.*|ExecStart=${SCRIPT}|" "${UNIT_DST}/backup-appdata.service"
fi

systemctl --user daemon-reload
systemctl --user enable --now backup-appdata.timer
systemctl --user list-timers backup-appdata.timer --no-pager

# shellcheck disable=SC1090
source "$ENV_FILE"
if [[ "${DEST_HOST}" == "192.0.2.11" ]]; then
  echo "WARNING: DEST_HOST still placeholder; edit $ENV_FILE before relying on the timer." >&2
  exit 0
fi
if ! ssh -o BatchMode=yes -o ConnectTimeout=5 "${DEST_USER}@${DEST_HOST}" "mkdir -p '${DEST_PATH}'"; then
  echo "WARNING: SSH to ${DEST_USER}@${DEST_HOST} failed — enable sshd on the archive host." >&2
fi
echo "Installed backup-appdata.timer. Test: systemctl --user start backup-appdata.service"
