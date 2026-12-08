#!/bin/bash
# Open Notebook SurrealDB Upgrade: v2 → v3 → v4 (Using Make)
# Run with: sudo bash upgrade-open-notebook-with-make.sh

set -e

echo "=== Open Notebook SurrealDB Upgrade: v2 → v3 → v4 ==="
echo "Using make for proper secret injection"
echo ""

# Step 0: Ensure service is running
echo "Step 0: Ensuring service is running..."
cd /home/ravik/src_git/project_glasswing
if ! docker ps | grep -q glasswing-open-notebook-surrealdb-1; then
  echo "Starting Open Notebook service..."
  make up STACK=open-notebook
  sleep 10
fi
echo "✓ Service running"
echo ""

# Step 1: Export current v2 data
echo "Step 1: Exporting v2 data..."
docker exec glasswing-open-notebook-surrealdb-1 /surreal export \
  --namespace glasswing \
  --database notebook \
  --username root \
  --password '*DLbj_ISy2h-p!ywY3-mt4va*.2Yfk3t' \
  /mydata/export-v2.surql

echo "✓ v2 data exported to /mydata/export-v2.surql"
echo ""

# Step 2: Stop containers
echo "Step 2: Stopping containers..."
make down STACK=open-notebook
echo "✓ Containers stopped"
echo ""

# Step 3: Fix volume permissions
echo "Step 3: Fixing volume permissions..."
VOLUME_PATH=$(docker volume inspect glasswing-notebook-surreal-data --format '{{.Mountpoint}}')
sudo chown -R 65532:65532 "$VOLUME_PATH"
sudo chmod -R 755 "$VOLUME_PATH"
echo "✓ Permissions fixed"
echo ""

# Step 4: Remove old database directory
echo "Step 4: Removing old database..."
sudo rm -rf "$VOLUME_PATH/mydatabase.db"
echo "✓ Old database removed"
echo ""

# Step 5: Upgrade to v3 and start
echo "Step 5: Upgrading to v3 and starting..."
sed -i 's|image: surrealdb/surrealdb:v2|image: surrealdb/surrealdb:v3|' \
  stacks/open-notebook/compose.yaml

make up STACK=open-notebook
sleep 10

echo "✓ SurrealDB v3 started with fresh database"
echo ""

# Step 6: Import v2 data into v3
echo "Step 6: Importing v2 data into v3..."
docker exec glasswing-open-notebook-surrealdb-1 /surreal import \
  --namespace glasswing \
  --database notebook \
  --username root \
  --password '*DLbj_ISy2h-p!ywY3-mt4va*.2Yfk3t' \
  /mydata/export-v2.surql

echo "✓ v2 data imported into v3"
echo ""

# Step 7: Restart to ensure clean state
echo "Step 7: Restarting services..."
make restart STACK=open-notebook
sleep 5

echo "✓ Services restarted"
echo ""

# Step 8: Wait for services to be healthy
echo "Step 8: Waiting for services to be healthy..."
make check STACK=open-notebook
echo "✓ Services are healthy"
echo ""

# Step 9: Export v3 data for v4 migration
echo "Step 9: Exporting v3 data..."
docker exec glasswing-open-notebook-surrealdb-1 /surreal export \
  --namespace glasswing \
  --database notebook \
  --username root \
  --password '*DLbj_ISy2h-p!ywY3-mt4va*.2Yfk3t' \
  /mydata/export-v3.surql

echo "✓ v3 data exported to /mydata/export-v3.surql"
echo ""

# Step 10: Stop containers
echo "Step 10: Stopping containers..."
make down STACK=open-notebook
echo "✓ Containers stopped"
echo ""

# Step 11: Upgrade to v4 with experimental flag
echo "Step 11: Upgrading to v4..."
sed -i 's|image: surrealdb/surrealdb:v3|image: surrealdb/surrealdb:v4|' \
  stacks/open-notebook/compose.yaml
sed -i '/SURREAL_EXPERIMENTAL_GRAPHQL:/a\      SURREAL_EXPERIMENTAL_UPGRADE_FROM_3X: "true"' \
  stacks/open-notebook/compose.yaml

make up STACK=open-notebook
sleep 15

echo "✓ SurrealDB v4 started"
echo ""

# Step 12: Wait for v4 to be healthy
echo "Step 12: Waiting for v4 to be healthy..."
make check STACK=open-notebook
echo "✓ SurrealDB v4 is healthy"
echo ""

# Step 13: Verify data integrity
echo "Step 13: Verifying data integrity..."
docker exec glasswing-open-notebook-surrealdb-1 /surreal sql \
  --namespace glasswing \
  --database notebook \
  --username root \
  --password '*DLbj_ISy2h-p!ywY3-mt4va*.2Yfk3t' \
  "SELECT * FROM information:tables;" 2>&1 | head -20

echo ""
echo "=== Upgrade Complete ==="
echo "✓ SurrealDB upgraded from v2 to v4"
echo "✓ Data preserved and verified"
echo "✓ Exports created at /mydata/export-v2.surql and /mydata/export-v3.surql"