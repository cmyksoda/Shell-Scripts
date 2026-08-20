#!/bin/bash
# photo-backup.sh - offsite copy of the immich photo library to filen

set -u

rclone_conf="${PHOTO_RCLONE_CONF:-[PATH/TO/RCLONE/CONF]}"
src="${PHOTO_SRC:-[PATH/TO/IMMICH/PHOTOS]}"
dst="${PHOTO_DST:-filen:immich-photos}"
log_dir="/home/[YOU]/bin/logs"

echo "=== photo backup started $(date '+%Y-%m-%d %H:%M') ==="
echo "    $src  ->  $dst"

mkdir -p "$log_dir"

attempts="${PHOTO_ATTEMPTS:-5}"
status=1
for attempt in $(seq 1 "$attempts"); do
  if [ "$attempt" -gt 1 ]; then
    echo "--- attempt $attempt of $attempts (resuming - already-uploaded files are skipped)"
  fi

  rclone --config="$rclone_conf" copy "$src" "$dst" \
    --exclude "/thumbs/**" \
    --exclude "/encoded-video/**" \
    --exclude "/backups/**" \
    --exclude "/.tailscale_state/**" \
    --transfers 4 \
    --checkers 8 \
    --sftp-disable-hashcheck \
    --retries 3 \
    --low-level-retries 20 \
    --stats 5m \
    --stats-one-line \
    --stats-log-level NOTICE
  status=$?

  [ "$status" -eq 0 ] && break
  echo "!! attempt $attempt failed (rclone exit $status)"
  if [ "$attempt" -lt "$attempts" ]; then
    echo "    waiting 60s before resuming (the nas needs a moment after refusing)"
    sleep 60
  fi
done

if [ "$status" -eq 0 ]; then
  echo "=== photo backup complete $(date '+%Y-%m-%d %H:%M') ==="
else
  echo "!! PHOTO BACKUP FAILED (rclone exit $status) at $(date '+%Y-%m-%d %H:%M')"
fi

exit "$status"
