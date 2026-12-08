#!/usr/bin/env bash
#
# pre-upgrade-backup.sh - Create and verify backup before upgrade
#
# This script:
# 1. Creates a backup of the specified service
# 2. Verifies the backup is valid
# 3. Exits with error if backup fails
#
# Usage: ./pre-upgrade-backup.sh <service-name>

set -euo pipefail

SERVICE="${1:-}"
RESTIC_REPO="/mnt/cold/glasswing-backups/restic"
RESTIC_PASSWORD="/etc/glasswing/backup/restic-password"

if [ -z "$SERVICE" ]; then
    echo "Usage: $0 <service-name>"
    echo ""
    echo "Example: $0 open-notebook"
    exit 1
fi

echo "=== Pre-Upgrade Backup: $SERVICE ==="
echo ""

# Check if service exists
if ! docker ps --format '{{.Names}}' | grep -q "glasswing-$SERVICE"; then
    echo "❌ Service not running: glasswing-$SERVICE"
    exit 1
fi

echo "1. Service is running: glasswing-$SERVICE"
echo ""

# Create service-specific backup
echo "2. Creating service-specific backup..."

case "$SERVICE" in
    open-notebook)
        # Export SurrealDB data
        echo "   Exporting SurrealDB data..."
        docker exec "glasswing-open-notebook-surrealdb-1" /surreal export \
            --namespace glasswing \
            --database notebook \
            --username root \
            --password "$(docker exec glasswing-open-notebook-surrealdb-1 printenv SURREAL_PASSWORD)" \
            /mydata/pre-upgrade-backup.surql
        
        # Check backup size
        BACKUP_SIZE=$(docker exec "glasswing-open-notebook-surrealdb-1" stat -c%s /mydata/pre-upgrade-backup.surql 2>/dev/null || echo "0")
        if [ "$BACKUP_SIZE" -lt 1000 ]; then
            echo "   ⚠️  Warning: Backup is very small (${BACKUP_SIZE} bytes)"
            echo "   This might indicate an empty database"
        else
            echo "   ✅ SurrealDB backup created (${BACKUP_SIZE} bytes)"
        fi
        ;;
    
    postgres)
        # Dump PostgreSQL
        echo "   Dumping PostgreSQL..."
        docker exec "glasswing-postgres" pg_dumpall -U postgres > "/tmp/postgres-pre-upgrade.sql"
        BACKUP_SIZE=$(stat -c%s "/tmp/postgres-pre-upgrade.sql" 2>/dev/null || echo "0")
        echo "   ✅ PostgreSQL backup created (${BACKUP_SIZE} bytes)"
        ;;
    
    redis)
        # Trigger Redis save
        echo "   Triggering Redis save..."
        docker exec "glasswing-redis" redis-cli BGSAVE
        sleep 2
        docker cp "glasswing-redis:/data/dump.rdb" "/tmp/redis-pre-upgrade.rdb"
        BACKUP_SIZE=$(stat -c%s "/tmp/redis-pre-upgrade.rdb" 2>/dev/null || echo "0")
        echo "   ✅ Redis backup created (${BACKUP_SIZE} bytes)"
        ;;
    
    *)
        echo "   ⚠️  No specific backup procedure for $SERVICE"
        echo "   Using generic volume backup..."
        ;;
esac

echo ""

# Create full system backup
echo "3. Creating full system backup..."
echo "   This may take a few minutes..."

if sudo restic -r "$RESTIC_REPO" \
    --password-file "$RESTIC_PASSWORD" \
    backup /var/lib/docker/volumes /home/ravik/src_git/project_glasswing /etc/glasswing \
    --tag "pre-upgrade-$SERVICE" \
    --tag "$(date +%Y%m%d-%H%M%S)"; then
    echo "   ✅ Full system backup created"
else
    echo "   ❌ Full system backup failed"
    exit 1
fi

echo ""

# Verify backup
echo "4. Verifying backup..."
if sudo restic -r "$RESTIC_REPO" --password-file "$RESTIC_PASSWORD" check; then
    echo "   ✅ Backup verification passed"
else
    echo "   ❌ Backup verification failed"
    exit 1
fi

echo ""

# Summary
echo "=== Pre-Upgrade Backup Complete ==="
echo ""
echo "✅ Backup created and verified for: $SERVICE"
echo "✅ You can now proceed with the upgrade"
echo ""
echo "To rollback if needed:"
echo "  1. List snapshots: sudo restic -r $RESTIC_REPO --password-file $RESTIC_PASSWORD snapshots"
echo "  2. Restore: sudo restic -r $RESTIC_REPO --password-file $RESTIC_PASSWORD restore <snapshot-id> --target /tmp/restore"
echo ""
echo "Service-specific backup location:"
case "$SERVICE" in
    open-notebook)
        echo "  /mydata/pre-upgrade-backup.surql (inside container)"
        ;;
    postgres)
        echo "  /tmp/postgres-pre-upgrade.sql"
        ;;
    redis)
        echo "  /tmp/redis-pre-upgrade.rdb"
        ;;
    *)
        echo "  Check /tmp/ for backup files"
        ;;
esac