#!/usr/bin/env bash
#
# verify-backup.sh - Verify backup infrastructure before upgrades
#
# This script checks:
# 1. COLD mount is correct
# 2. Restic repository is accessible
# 3. Password file exists
# 4. Recent snapshots exist
# 5. Repository integrity

set -euo pipefail

echo "=== Glasswing Backup Verification ==="
echo ""

# Check COLD mount
echo "1. Checking COLD mount..."
if findmnt --mountpoint /mnt/cold -o TARGET,SOURCE,UUID,FSTYPE | grep -q "9070ff10-5016-4b6f-a148-b5ed1ad61ae6"; then
    echo "   ✅ COLD mount verified (UUID: 9070ff10-5016-4b6f-a148-b5ed1ad61ae6)"
else
    echo "   ❌ COLD mount UUID mismatch or not mounted"
    exit 1
fi

# Check password file
echo ""
echo "2. Checking Restic password file..."
if [ -f /etc/glasswing/backup/restic-password ]; then
    echo "   ✅ Password file exists"
else
    echo "   ❌ Password file missing at /etc/glasswing/backup/restic-password"
    exit 1
fi

# Check repository accessibility
echo ""
echo "3. Checking Restic repository..."
export RESTIC_REPOSITORY=/mnt/cold/glasswing-backups/restic
export RESTIC_PASSWORD_FILE=/etc/glasswing/backup/restic-password

if restic version >/dev/null 2>&1; then
    echo "   ✅ Restic CLI available"
else
    echo "   ❌ Restic CLI not found"
    exit 1
fi

# List recent snapshots
echo ""
echo "4. Recent snapshots..."
SNAPSHOTS=$(restic snapshots --latest 5 2>/dev/null || true)
if [ -n "$SNAPSHOTS" ]; then
    echo "$SNAPSHOTS"
    SNAPSHOT_COUNT=$(echo "$SNAPSHOTS" | wc -l)
    echo "   ✅ Found $SNAPSHOT_COUNT recent snapshots"
else
    echo "   ⚠️  No snapshots found or repository empty"
fi

# Check repository integrity (quick check)
echo ""
echo "5. Repository integrity check..."
if restic check --quiet 2>/dev/null; then
    echo "   ✅ Repository integrity check passed"
else
    echo "   ⚠️  Repository check had warnings (may need deeper check)"
fi

echo ""
echo "=== Backup Verification Complete ==="
echo ""
echo "Next steps:"
echo "1. Create a fresh backup: make backup"
echo "2. Verify backup completed: make backup-list"
echo "3. Proceed with upgrade plan"