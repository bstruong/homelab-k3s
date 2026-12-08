#!/usr/bin/env bash
# ==============================================================================
# backup-appdata.sh
# Production off-host backup script for Watchtower.
#
# Addresses the "Single-Disk Storage SPOF" by performing:
#   1. Clean database dumps (PostgreSQL logical dumps & SQLite live backups).
#   2. Cluster secret & master key extraction.
#   3. Atomic rsync mirror to <workstation-hostname> (/mnt/archive) with preserved UIDs.
#
# Overrides: DEST_HOST / DEST_PATH / DEST_USER (see docs/SITE_LOCAL.md).
# Timer env: ~/.config/homelab/backup-appdata.env
# ==============================================================================

set -euo pipefail

DEST_HOST="${DEST_HOST:-192.0.2.11}"
DEST_PATH="${DEST_PATH:-/mnt/archive/watchtower-backup}"
DEST_USER="${DEST_USER:-brian}"
BACKUP_TEMP="/mnt/appdata/backups/dumps"
KUBECONFIG="${KUBECONFIG:-${HOME}/.kube/config}"
export KUBECONFIG

if [[ "${DEST_HOST}" == "192.0.2.11" ]]; then
  echo "ERROR: DEST_HOST is still the documentation placeholder (192.0.2.11)." >&2
  echo "Set DEST_HOST to the archive host (see docs/SITE_LOCAL.md) before running." >&2
  exit 1
fi

mkdir -p "$BACKUP_TEMP"

echo "=== Starting Watchtower Off-Host Backup ==="
echo "Timestamp: $(date -Iseconds)"
echo "Destination: ${DEST_USER}@${DEST_HOST}:${DEST_PATH}"

# --- 1. Database Logical Dumps ---
echo "[1/4] Performing database backups..."

# Caster PostgreSQL (Superuser renamed to 'caster')
if kubectl -n caster get pod caster-postgres-0 &>/dev/null; then
  echo "  Dumping Caster PostgreSQL..."
  kubectl -n caster exec caster-postgres-0 -- pg_dumpall -U caster | gzip > "$BACKUP_TEMP/caster-postgres.sql.gz"
fi

# Immich PostgreSQL (Superuser renamed to 'immich')
if kubectl -n immich get pod immich-postgres-0 &>/dev/null; then
  echo "  Dumping Immich PostgreSQL..."
  kubectl -n immich exec immich-postgres-0 -- pg_dumpall -U immich | gzip > "$BACKUP_TEMP/immich-postgres.sql.gz"
fi

# Circles PostgreSQL (app + queue DBs; user 'circles')
if kubectl -n circles get pod circles-pg-0 &>/dev/null; then
  echo "  Dumping Circles PostgreSQL..."
  kubectl -n circles exec circles-pg-0 -- pg_dumpall -U circles | gzip > "$BACKUP_TEMP/circles-postgres.sql.gz"
fi

# Vaultwarden SQLite backup (hot-safe via Python stdlib)
if [[ -f "/mnt/appdata/vaultwarden/db.sqlite3" ]]; then
  echo "  Backing up Vaultwarden SQLite..."
  python3 -c "import sqlite3; conn = sqlite3.connect('/mnt/appdata/vaultwarden/db.sqlite3'); bck = sqlite3.connect('$BACKUP_TEMP/vaultwarden-backup.sqlite3'); conn.backup(bck); bck.close(); conn.close()"
fi

# Uptime Kuma SQLite backup (hot-safe via Python stdlib)
if [[ -f "/mnt/appdata/uptime-kuma/kuma.db" ]]; then
  echo "  Backing up Uptime Kuma SQLite..."
  python3 -c "import sqlite3; conn = sqlite3.connect('/mnt/appdata/uptime-kuma/kuma.db'); bck = sqlite3.connect('$BACKUP_TEMP/uptime-kuma-backup.sqlite3'); conn.backup(bck); bck.close(); conn.close()"
fi

# --- 2. Master Decryption Keys & Kubeconfig ---
echo "[2/4] Backing up cluster decryption keys..."
kubectl -n kube-system get secret -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml > "$BACKUP_TEMP/sealed-secrets-master-keys.yaml"
chmod 600 "$BACKUP_TEMP/sealed-secrets-master-keys.yaml"
cp "$KUBECONFIG" "$BACKUP_TEMP/kubeconfig.yaml"
chmod 600 "$BACKUP_TEMP/kubeconfig.yaml"

if [[ ! -s "$BACKUP_TEMP/sealed-secrets-master-keys.yaml" ]]; then
  echo "ERROR: sealed-secrets-master-keys.yaml missing or empty" >&2
  exit 1
fi

# --- 3. Rsync to <workstation-hostname> Archive ---
echo "[3/4] Mirroring /mnt/appdata to ${DEST_USER}@${DEST_HOST}:${DEST_PATH}..."
# Appdata tree may include root-owned DB dirs; tolerate permission skips but
# require the recovery dumps/secrets mirror below to succeed.
rsync -aHAX --numeric-ids --delete \
  --exclude="k3s-data" \
  --exclude="lost+found" \
  --exclude="staging" \
  --exclude="appflowy" \
  --exclude="crowdsec" \
  --exclude="home-assistant" \
  --exclude="jellyfin" \
  --exclude="odysseus" \
  --exclude="pairdrop" \
  --exclude="syncthing" \
  --exclude="*/postgres/pgdata" \
  --exclude="*/postgres" \
  /mnt/appdata/ \
  "${DEST_USER}@${DEST_HOST}:${DEST_PATH}/appdata/" || true

# Mirror cluster recovery secrets (must succeed)
rsync -av "$BACKUP_TEMP/" "${DEST_USER}@${DEST_HOST}:${DEST_PATH}/"

# --- 4. Host Code & Dotfiles ---
echo "[4/4] Mirroring host code and dotfiles..."
rsync -aHAX --numeric-ids --delete \
  "${HOME}/dojos" \
  "${HOME}/python-express-dojo" \
  "${HOME}/ruby-express-dojo" \
  "${HOME}/rider" \
  "${HOME}/.config" \
  "${HOME}/.ssh" \
  "${DEST_USER}@${DEST_HOST}:${DEST_PATH}/host-home/"

echo "=== Backup completed successfully ==="
