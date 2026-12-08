#!/usr/bin/env bash
set -euo pipefail

# Remove stale restic locks
# Usage: ./scripts/fix-restic-lock.sh

RESTIC_REPO="/mnt/cold/glasswing-backups/restic"
RESTIC_PASSWORD="/etc/glasswing/backup/restic-password"

echo "[INFO] Checking for stale restic locks..."

# Try to unlock the repository
if sudo env RESTIC_REPOSITORY="$RESTIC_REPO" RESTIC_PASSWORD_FILE="$RESTIC_PASSWORD" restic unlock 2>/dev/null; then
    echo "[PASS] Restic repository unlocked successfully"
else
    echo "[WARN] Could not unlock via restic unlock command"
    echo "[INFO] This is usually fine if no backup is currently running"
fi

# Check if any restic processes are running
if pgrep -f "restic.*backup" >/dev/null; then
    echo "[WARN] Restic backup process is still running"
    echo "[INFO] Wait for it to complete or kill it if necessary"
else
    echo "[PASS] No restic backup processes running"
fi

echo ""
echo "[INFO] You can now run: make backup-verify"
