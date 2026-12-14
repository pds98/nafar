#!/bin/sh
# Nightly database backup (cron: 0 3 * * * /opt/nafar/deploy/staging/backup.sh).
# Keeps 14 days on the server; copy the folder off-site (e.g. the R2 bucket) as well.
set -eu
umask 077  # dumps hold phone numbers
cd "$(dirname "$0")"
dest=${BACKUP_DIR:-/var/backups/nafar}
mkdir -p "$dest"
stamp=$(date -u +%Y%m%dT%H%M%SZ)
docker compose exec -T db pg_dump -U nafar -Fc nafar > "$dest/nafar-$stamp.dump"
find "$dest" -name 'nafar-*.dump' -mtime +14 -delete
echo "backup written: $dest/nafar-$stamp.dump"
