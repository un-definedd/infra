#!/usr/bin/env bash

set -Eeuo pipefail

MOUNT_ROOT="/mnt/storage_300"
REMOTE="gdrive"

DEST_ROOT="${REMOTE}:Sync"
ARCHIVE_ROOT="${REMOTE}:Sync-Archive"

RUN_ID="$(date '+%Y-%m-%d_%H-%M-%S')"

# Prevent an unmounted storage disk from looking like an empty source.
if ! mountpoint -q "$MOUNT_ROOT"; then
    echo "ERROR: $MOUNT_ROOT is not mounted. Aborting." >&2
    exit 1
fi

SOURCES=(
    "/mnt/storage_300/files/personal-files|personal-files"
    "/mnt/storage_300/photos/screenshots|screenshots"
    "/mnt/storage_300/photos/wallpapers|wallpapers"
    "/mnt/storage_300/media/music|music"
)

# Validate every source before changing anything remotely.
for entry in "${SOURCES[@]}"; do
    IFS='|' read -r source name <<< "$entry"

    if [[ ! -d "$source" ]]; then
        echo "ERROR: Source directory does not exist: $source" >&2
        exit 1
    fi
done

# Ensure Google Drive is reachable.
if ! rclone lsd "${REMOTE}:" >/dev/null; then
    echo "ERROR: Unable to access ${REMOTE}:" >&2
    exit 1
fi

RCLONE_OPTIONS=(
    --exclude "/.stfolder/**"
    --exclude "/.stversions/**"
    --exclude "/.ssh/**"
    --log-level INFO
    --stats 30s
    --stats-one-line
)

# Run manually with:
#
# DRY_RUN=1 ./rclone-sync.sh
#
# to test without modifying Drive.
if [[ "${DRY_RUN:-0}" == "1" ]]; then
    RCLONE_OPTIONS+=(--dry-run)
    echo "Running in DRY-RUN mode."
fi

for entry in "${SOURCES[@]}"; do
    IFS='|' read -r source name <<< "$entry"

    destination="${DEST_ROOT}/${name}"
    archive="${ARCHIVE_ROOT}/${RUN_ID}/${name}"

    echo
    echo "============================================================"
    echo "Syncing: $source"
    echo "     to: $destination"
    echo "Archive: $archive"
    echo "============================================================"

    rclone sync \
        "$source" \
        "$destination" \
        --backup-dir "$archive" \
        "${RCLONE_OPTIONS[@]}"
done

echo
echo "All sync jobs completed successfully."
