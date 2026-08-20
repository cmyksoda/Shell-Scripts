#!/bin/bash
# to point this at another remote for a one-off test, use BACKUP_REMOTE=some:path filen-backup.sh

# configuration
date_stamp=$(date +"%Y-%m-%d_%H-%M")
temp_dir="/home/[YOU]/temp-backups/$date_stamp"
remote="${BACKUP_REMOTE:-filen:server-backups}"
rclone_conf="/home/[YOU]/.config/rclone/rclone.conf"

echo "starting backup process for $date_stamp -> $remote..."

mkdir -p "$temp_dir/immich"
mkdir -p "$temp_dir/audiomuse"
mkdir -p "$temp_dir/mailcow"

# 1. immich
echo "dumping immich database..."

# if immich lives on a different machine, wrap the command below in
# ssh -o BatchMode=yes [you@thatmachine] "..."
docker exec Immich_PostgreSQL pg_dump -U postgres immich \
  > "$temp_dir/immich/immich-db.sql"
immich_status=$?
if [ "$immich_status" -ne 0 ] || [ ! -s "$temp_dir/immich/immich-db.sql" ]; then
  echo "!! immich dump FAILED (exit $immich_status, $(stat -c%s "$temp_dir/immich/immich-db.sql" 2>/dev/null || echo 0) bytes)"
fi

# 2. audiomuse
echo "backing up audiomuse..."
docker exec audiomuse-postgres pg_dump -U [YOU] audiomusedb > "$temp_dir/audiomuse/audiomuse-db.sql"

echo "tarring audiomuse directory..."
# the exclude flags must come before the -C flag
tar -czf "$temp_dir/audiomuse/audiomuse-app.tar.gz" \
  --exclude="node_modules" \
  --exclude="venv" \
  --exclude=".git" \
  --exclude="__pycache__" \
  -C [PATH/TO/AUDIOMUSE] AudioMuse-AI

# 3. mailcow
echo "running mailcow backup..."
# mkdir -p ensures the folder exists before the backup script runs.
# if mailcow lives on a vps, wrap the command below in ssh -o BatchMode=yes [you@mailbox] "..."
mkdir -p /var/backups/mailcow && MAILCOW_BACKUP_LOCATION=/var/backups/mailcow /opt/mailcow-dockerized/helper-scripts/backup_and_restore.sh backup all

echo "pulling mailcow backup files locally..."
cp -a /var/backups/mailcow/. "$temp_dir/mailcow/"
# vps version: rsync -av -e "ssh -o BatchMode=yes" [you@mailbox]:/var/backups/mailcow/ "$temp_dir/mailcow/"

# 4. upload via rclone
echo "uploading to $remote..."
# explicit --config so the script still finds your remotes when run as root/cron
rclone --config="$rclone_conf" copy "$temp_dir" "$remote/$date_stamp" --progress
upload_status=$?

# 5. retention: keep only the 2 newest backups on the remote
# only prunes if the upload above succeeded, so a failed run never deletes good backups
keep=2
if [ "$upload_status" -eq 0 ]; then
  echo "pruning old backups (keeping newest $keep)..."
  # the date_stamp format sorts chronologically as plain text, so `sort -r` = newest first.
  # the grep guards against deleting anything that isn't a dated backup folder.
  old_backups=$(rclone --config="$rclone_conf" lsf --dirs-only "$remote" \
    | sed 's:/$::' \
    | grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}$' \
    | sort -r \
    | tail -n +$((keep + 1)))
  if [ -z "$old_backups" ]; then
    echo "nothing to prune."
  else
    while IFS= read -r old; do
      echo "  deleting $old"
      rclone --config="$rclone_conf" purge "$remote/$old" || echo "  !! failed to delete $old"
    done <<< "$old_backups"
  fi
else
  echo "!! upload failed (exit $upload_status) - skipping prune so old backups are kept"
fi

# 6. cleanup
echo "cleaning up temporary local files..."
rm -rf "$temp_dir"

if [ "$upload_status" -eq 0 ]; then
  echo "backup complete and uploaded to $remote."
else
  echo "!! BACKUP FAILED during upload - local temp files removed, $remote copy incomplete."
  exit 1
fi
