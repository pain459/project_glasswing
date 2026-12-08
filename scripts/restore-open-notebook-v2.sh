#!/bin/bash
# Restore Open Notebook to working state with SurrealDB v2
# Run with: sudo bash restore-open-notebook-v2.sh

set -e

echo "=== Restoring Open Notebook to SurrealDB v2 ==="
echo ""

# Step 1: Stop containers
echo "Step 1: Stopping containers..."
cd /home/ravik/src_git/project_glasswing
make down STACK=open-notebook
echo "✓ Containers stopped"
echo ""

# Step 2: Remove corrupted database
echo "Step 2: Removing corrupted database..."
VOLUME_PATH=$(docker volume inspect glasswing-notebook-surreal-data --format '{{.Mountpoint}}')
sudo rm -rf "$VOLUME_PATH/mydatabase.db"
echo "✓ Database removed"
echo ""

# Step 3: Fix permissions
echo "Step 3: Fixing volume permissions..."
sudo chown -R 65532:65532 "$VOLUME_PATH"
sudo chmod -R 755 "$VOLUME_PATH"
echo "✓ Permissions fixed"
echo ""

# Step 4: Ensure compose file is set to v2
echo "Step 4: Ensuring compose file is set to v2..."
cd /home/ravik/src_git/project_glasswing
sed -i 's|image: surrealdb/surrealdb:v[0-9]*|image: surrealdb/surrealdb:v2|' stacks/open-notebook/compose.yaml
echo "✓ Compose file set to v2"
echo ""

# Step 5: Start services
echo "Step 5: Starting services with fresh v2 database..."
make up STACK=open-notebook
sleep 10
echo "✓ Services started"
echo ""

# Step 6: Verify health
echo "Step 6: Verifying services are healthy..."
make check STACK=open-notebook
echo "✓ Services are healthy"
echo ""

# Step 7: Check Open Notebook API
echo "Step 7: Checking Open Notebook API..."
sleep 5
if curl -s http://192.168.68.62:5055/api/health >/dev/null 2>&1 || curl -s http://192.168.68.62:8502/ >/dev/null 2>&1; then
  echo "✓ Open Notebook API is responding"
else
  echo "⚠ Open Notebook API may still be starting"
fi
echo ""

echo "=== Restore Complete ==="
echo "✓ Open Notebook restored to SurrealDB v2"
echo "✓ Fresh database created"
echo "✓ Services healthy"
echo ""
echo "Note: The database is now empty. If you had data, it was lost during the upgrade attempts."
echo "The backup files in /mydata/ are only 95 bytes (essentially empty)."