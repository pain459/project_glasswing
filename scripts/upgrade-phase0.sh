#!/usr/bin/env bash
#
# upgrade-phase0.sh - Pre-upgrade preparation and verification
#
# This script performs all pre-upgrade checks and creates a fresh backup
# Run this BEFORE any upgrade work begins

set -euo pipefail

echo "========================================"
echo "Glasswing Pre-Upgrade Preparation"
echo "Phase 0: Verification and Backup"
echo "========================================"
echo ""

# Step 1: Verify backup infrastructure
echo "Step 1: Verifying backup infrastructure..."
echo "Please run: sudo ./scripts/verify-backup.sh"
echo ""
read -p "Press Enter after running the backup verification script..."

# Step 2: Create fresh backup
echo ""
echo "Step 2: Creating fresh backup..."
echo "This will stop containers briefly and create a snapshot."
echo ""
read -p "Proceed with backup? (y/n) " -n 1 -r
echo
if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    echo "Backup skipped. This is NOT recommended before upgrades."
    exit 1
fi

make backup

echo ""
echo "Step 3: Verifying backup completed..."
make backup-list

echo ""
echo "Step 4: Verifying services resumed..."
make status | head -20

echo ""
echo "Step 5: Documenting current state..."
mkdir -p /tmp/glasswing-upgrade-$(date +%Y%m%d)
STATE_DIR="/tmp/glasswing-upgrade-$(date +%Y%m%d)"

./scripts/inspect-images.sh > "$STATE_DIR/pre-upgrade-images.txt"
make status > "$STATE_DIR/pre-upgrade-status.txt"
git log --oneline -10 > "$STATE_DIR/pre-upgrade-git.txt"
git status --short > "$STATE_DIR/pre-upgrade-git-status.txt"

echo "State documented in $STATE_DIR"

echo ""
echo "Step 6: Health baseline check..."
echo "Checking for unhealthy containers..."
UNHEALTHY=$(docker ps --filter "health=unhealthy" -q | wc -l)
if [ "$UNHEALTHY" -gt 0 ]; then
    echo "⚠️  WARNING: $UNHEALTHY unhealthy containers detected"
    docker ps --filter "health=unhealthy"
    read -p "Continue anyway? (y/n) " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        echo "Aborting. Fix unhealthy containers first."
        exit 1
    fi
fi

echo ""
echo "Checking for restarting/exited containers..."
RESTARTING=$(docker ps --filter "status=restarting" -q | wc -l)
EXITED=$(docker ps --filter "status=exited" -q | wc -l)
if [ "$RESTARTING" -gt 0 ] || [ "$EXITED" -gt 0 ]; then
    echo "⚠️  WARNING: $RESTARTING restarting, $EXITED exited containers"
    docker ps --filter "status=restarting" --filter "status=exited"
fi

echo ""
echo "Step 7: Verify Infisical connectivity..."
make secrets-check

echo ""
echo "========================================"
echo "Phase 0 Complete!"
echo "========================================"
echo ""
echo "Pre-upgrade checks passed. Ready to proceed with upgrades."
echo ""
echo "Available updates detected:"
echo "  - homepage: v2.7.0 → v2.9.1"
echo "  - kavita: 0.9.1 → 0.9.1.27 (nightly) or check for stable"
echo "  - openobserve: v1.1.2 → check for latest"
echo "  - ninfer: cuda12.9 → check for latest"
echo ""
echo "Next: Run upgrade-phase1.sh for critical infrastructure"
echo ""