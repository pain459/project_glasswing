#!/bin/bash
# Check and restore Open Notebook data from backup
# Run with: sudo bash check-restore-notebook-backup.sh

set -e

echo "=== Checking Open Notebook Backup ==="
echo ""

# Step 1: List backup contents
echo "Step 1: Checking backup contents..."
sudo restic -r /mnt/cold/glasswing-backups/restic \
  --password-file /etc/glasswing/backup/restic-password \
  snapshots 98780531 2>&1 | head -20

echo ""
echo "Step 2: Checking for Open Notebook volumes in backup..."
sudo restic -r /mnt/cold/glasswing-backups/restic \
  --password-file /etc/glasswing/backup/restic-password \
  ls 98780531 /var/lib/docker/volumes/ 2>&1 | grep -i notebook | head -20

echo ""
echo "Step 3: Checking for SurrealDB data in backup..."
sudo restic -r /mnt/cold/glasswing-backups/restic \
  --password-file /etc/glasswing/backup/restic-password \
  ls 98780531 /var/lib/docker/volumes/glasswing-notebook-surreal-data/_data/ 2>&1 | head -20

echo ""
echo "=== Backup Check Complete ==="
echo ""
echo "If you see data in the backup, you can restore it using:"
echo "  sudo restic -r /mnt/cold/glasswing-backups/restic \\"
echo "    --password-file /etc/glasswing/backup/restic-password \\"
echo "    restore 98780531 \\"
echo "    --target /tmp/notebook-restore \\"
echo "    /var/lib/docker/volumes/glasswing-notebook-surreal-data/_data/"
echo ""
echo "Then copy the restored data to the volume."