#!/bin/bash
# photo-seed.sh - one-time seed of the immich library to filen.
# RUN THIS ONCE! this uploads your entire photo library, use photo-backup.sh to maintain that backup

set -u

rclone_conf="${SEED_RCLONE_CONF:-[PATH/TO/RCLONE/CONF]}"
src="${SEED_SRC:-[PATH/TO/IMMICH/PHOTOS]}"
dst="${SEED_DST:-filen:immich-photos}"
stage="${SEED_STAGE:-/home/[YOU]/temp-backups/photo-stage}"
state="${SEED_STATE:-/home/[YOU]/[WHEREVER]/logs/photo-seed.state}"
up_transfers="${SEED_UP_TRANSFERS:-8}"
min_free_mb="${SEED_MIN_FREE_MB:-5000}"
attempts="${SEED_ATTEMPTS:-5}"
backoff="${SEED_BACKOFF:-45}"

rc="--config=$rclone_conf"

# run an rclone command, retrying on failure. the nas declining a connection is a normal
# event here, not a crisis - it just needs a moment before being asked again.
retry_rclone() {
  local what="$1"; shift
  local att
  for att in $(seq 1 "$attempts"); do
    if [ "$att" -gt 1 ]; then
      echo "        retry $att/$attempts for $what"
    fi
    if rclone "$@"; then
      return 0
    fi
    [ "$att" -lt "$attempts" ] && sleep "$backoff"
  done
  return 1
}

echo "=== photo seed started $(date '+%Y-%m-%d %H:%M') ==="
echo "    $src"
echo "      -> stage: $stage"
echo "      -> $dst   (parallel uploads: $up_transfers)"

mkdir -p "$stage" "$(dirname "$state")"
touch "$state"

# ---------------------------------------------------------------- group list
echo
echo "--- listing shard directories on the nas"
shards=""
for att in $(seq 1 "$attempts"); do
  shards=$(rclone $rc lsf -R --dirs-only --max-depth 2 "$src/upload" \
    --transfers 1 --checkers 1 2>/dev/null | sed 's:/$::' | awk -F/ 'NF==2' | sort)
  [ -n "$shards" ] && break
  echo "    listing attempt $att failed, waiting ${backoff}s"
  sleep "$backoff"
done

if [ -z "$shards" ]; then
  echo "!! could not list $src/upload after $attempts attempts - is the nas remote working?"
  exit 1
fi

# collapse 00,01..0f into the single group "0" so the nas sees ~32 long runs, not 512 short ones
groups=$(printf '%s\n' "$shards" | awk -F/ '{print $1 "/" substr($2,1,1)}' | sort -u)
total=$(printf '%s\n' "$groups" | wc -l)
echo "    $(printf '%s\n' "$shards" | wc -l) shard dirs -> $total groups, $(wc -l < "$state") already done"

# ---------------------------------------------------------------- main loop
i=0
failed=0
started=$(date +%s)

while IFS= read -r group; do
  i=$((i + 1))
  grep -Fxq "$group" "$state" 2>/dev/null && continue

  library="${group%/*}"
  prefix="${group#*/}"

  free_mb=$(df -Pm "$stage" | awk 'NR==2 {print $4}')
  if [ "$free_mb" -lt "$min_free_mb" ]; then
    echo "!! only ${free_mb}MB free on the staging disk (need ${min_free_mb}MB) - stopping"
    echo "   finished groups are recorded, so re-running picks up here."
    exit 1
  fi

  elapsed=$(( $(date +%s) - started ))
  printf '\n[%d/%d] %s   (elapsed %dh%02dm)\n' "$i" "$total" "$group" $((elapsed/3600)) $(((elapsed%3600)/60))

  # 1. nas -> local. serial, always. never raise these two numbers.
  echo "    staging from nas..."
  if ! retry_rclone "staging $group" $rc copy "$src/upload/$library" "$stage/$library" \
        --include "$prefix*/**" \
        --transfers 1 --checkers 1 --sftp-disable-hashcheck --low-level-retries 20 --stats 0; then
    echo "    !! staging failed after $attempts attempts - leaving it unrecorded so a re-run retries it"
    failed=$((failed + 1))
    rm -rf "${stage:?}/$library"
    continue
  fi

  staged_mb=$(du -sm "$stage/$library" 2>/dev/null | cut -f1)
  echo "    staged ${staged_mb:-0}MB, uploading to filen..."

  # 2. local -> filen. parallel is safe here: the nas is not in the loop.
  if ! retry_rclone "uploading $group" $rc copy "$stage/$library" "$dst/upload/$library" \
        --transfers "$up_transfers" --checkers "$up_transfers" --low-level-retries 20 \
        --stats 2m --stats-one-line --stats-log-level NOTICE; then
    echo "    !! upload failed after $attempts attempts - leaving it unrecorded so a re-run retries it"
    failed=$((failed + 1))
    rm -rf "${stage:?}/$library"
    continue
  fi

  rm -rf "${stage:?}/$library"
  echo "$group" >> "$state"
done <<< "$groups"

# ---------------------------------------------------------------- leftovers
echo
echo "--- copying the non-upload leftovers (profile/ etc)"
retry_rclone "leftovers" $rc copy "$src" "$dst" \
  --exclude "/thumbs/**" \
  --exclude "/encoded-video/**" \
  --exclude "/backups/**" \
  --exclude "/.tailscale_state/**" \
  --exclude "/upload/**" \
  --transfers 1 --checkers 1 --sftp-disable-hashcheck --stats 0 || echo "    !! leftovers failed - photo-backup.sh will pick them up"

# ---------------------------------------------------------------- wrap up
# groups stage into $stage/<library>/..., so clear up any empty scaffolding left behind.
# -empty means this can only ever remove directories that hold nothing.
find "${stage:?}" -depth -type d -empty -delete 2>/dev/null

echo
if [ "$failed" -gt 0 ]; then
  echo "=== seed finished with $failed group(s) still to do ==="
  echo "    run it again - it skips everything already done."
  exit 1
fi

echo "=== seed complete $(date '+%Y-%m-%d %H:%M') ==="
echo "    now run photo-backup.sh once to catch anything missed, then add it to cron."
