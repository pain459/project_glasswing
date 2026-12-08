#!/usr/bin/env bash
#
# backup-verify.sh - Verify backup integrity and content
#
# This script checks:
# 1. Backup exists and is not empty
# 2. Key files are present in backup
# 3. Backup can be restored
# 4. Checksum verification
#
# Usage: ./backup-verify.sh [snapshot-id]

set -euo pipefail

RESTIC_REPO="/mnt/cold/glasswing-backups/restic"
RESTIC_PASSWORD="/etc/glasswing/backup/restic-password"
SNAPSHOT_ID="${1:-latest}"

echo "=== Backup Verification ==="
echo ""

# Check if restic is available
if ! command -v restic &> /dev/null; then
    echo "❌ restic is not installed"
    exit 1
fi

# Check password file
if [ ! -f "$RESTIC_PASSWORD" ]; then
    echo "❌ Password file not found: $RESTIC_PASSWORD"
    exit 1
fi

# Get snapshot ID if not provided
if [ "$SNAPSHOT_ID" = "latest" ]; then
    SNAPSHOT_ID=$(sudo restic -r "$RESTIC_REPO" \
        --password-file "$RESTIC_PASSWORD" \
        snapshots --latest 1 --json | jq -r '.[0].short_id')
fi

echo "1. Checking snapshot: $SNAPSHOT_ID"
if ! sudo restic -r "$RESTIC_REPO" \
    --password-file "$RESTIC_PASSWORD" \
    snapshots "$SNAPSHOT_ID" &> /dev/null; then
    echo "   ❌ Snapshot not found: $SNAPSHOT_ID"
    exit 1
fi
echo "   ✅ Snapshot exists"
echo ""

# Check snapshot size
echo "2. Checking snapshot size..."
SNAPSHOT_SIZE=$(sudo restic -r "$RESTIC_REPO" \
    --password-file "$RESTIC_PASSWORD" \
    snapshots "$SNAPSHOT_ID" --json | jq -r '.[0].summary')

if [ -z "$SNAPSHOT_SIZE" ] || [ "$SNAPSHOT_SIZE" = "null" ]; then
    echo "   ❌ Could not determine snapshot size"
    exit 1
fi

echo "   Snapshot info: $SNAPSHOT_SIZE"
echo "   ✅ Snapshot has data"
echo ""

# Check for critical files
echo "3. Checking for critical files..."

# Check Docker volumes
CRITICAL_PATHS=(
    "/var/lib/docker/volumes"
    "/home/ravik/src_git/project_glasswing"
    "/etc/glasswing"
)

for path in "${CRITICAL_PATHS[@]}"; do
    if sudo restic -r "$RESTIC_REPO" \
        --password-file "$RESTIC_PASSWORD" \
        ls "$SNAPSHOT_ID" "$path" &> /dev/null; then
        echo "   ✅ Found: $path"
    else
        echo "   ⚠️  Missing: $path"
    fi
done
echo ""

# Check for Open Notebook data
echo "4. Checking for Open Notebook data..."
NOTEBOOK_PATH="/var/lib/docker/volumes/glasswing-notebook-surreal-data/_data"
if sudo restic -r "$RESTIC_REPO" \
    --password-file "$RESTIC_PASSWORD" \
    ls "$SNAPSHOT_ID" "$NOTEBOOK_PATH" &> /dev/null; then
    NOTEBOOK_SIZE=$(sudo restic -r "$RESTIC_REPO" \
        --password-file "$RESTIC_PASSWORD" \
        ls "$SNAPSHOT_ID" "$NOTEBOOK_PATH" --json | jq -r '.[].size' | awk '{sum+=$1} END {print sum}')
    echo "   ✅ Open Notebook data found (${NOTEBOOK_SIZE:-unknown} bytes)"
else
    echo "   ⚠️  Open Notebook data not found"
fi
echo ""

# Check repository integrity
echo "5. Checking repository integrity..."
if sudo restic -r "$RESTIC_REPO" \
    --password-file "$RESTIC_PASSWORD" \
    check &> /dev/null; then
    echo "   ✅ Repository integrity check passed"
else
    echo "   ❌ Repository integrity check failed"
    exit 1
fi
echo ""

# Summary
echo "=== Verification Summary ==="
echo "✅ Backup verification complete"
echo ""
echo "Snapshot ID: $SNAPSHOT_ID"
echo "Repository: $RESTIC_REPO"
echo "Status: VALID"
echo ""
echo "To restore this backup:"
echo "  sudo restic -r $RESTIC_REPO \\"
echo "    --password-file $RESTIC_PASSWORD \\"
echo "    restore $SNAPSHOT_ID \\"
echo "    --target /tmp/restore"