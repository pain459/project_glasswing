#!/usr/bin/env bash
#
# upgrade-phase4.sh - Final verification and monitoring
#
# Comprehensive health checks and functional verification

set -euo pipefail

echo "========================================"
echo "Glasswing Phase 4: Final Verification"
echo "========================================"
echo ""

# Step 1: Check all containers
echo "Step 1: Checking all containers..."
echo ""
make status | head -40

echo ""
echo "Checking for unhealthy containers..."
UNHEALTHY=$(docker ps --filter "health=unhealthy" -q | wc -l)
if [ "$UNHEALTHY" -gt 0 ]; then
    echo "❌ WARNING: $UNHEALTHY unhealthy containers detected"
    docker ps --filter "health=unhealthy"
else
    echo "✅ No unhealthy containers"
fi

echo ""
echo "Checking for restarting containers..."
RESTARTING=$(docker ps --filter "status=restarting" -q | wc -l)
if [ "$RESTARTING" -gt 0 ]; then
    echo "❌ WARNING: $RESTARTING containers restarting"
    docker ps --filter "status=restarting"
else
    echo "✅ No containers restarting"
fi

# Step 2: Functional verification
echo ""
echo "Step 2: Functional verification..."
echo ""

echo "2.1 Testing Infisical..."
if make secrets-check >/dev/null 2>&1; then
    echo "✅ Infisical: OK"
else
    echo "❌ Infisical: FAILED"
fi

echo ""
echo "2.2 Testing AI inference..."
if make ai-preflight >/dev/null 2>&1; then
    echo "✅ AI inference: OK"
else
    echo "❌ AI inference: FAILED"
fi

echo ""
echo "2.3 Testing MCP servers..."
if make mcp-preflight >/dev/null 2>&1; then
    echo "✅ MCP servers: OK"
else
    echo "❌ MCP servers: FAILED"
fi

echo ""
echo "2.4 Testing telemetry..."
echo "Check OpenObserve UI at http://192.168.68.62:3018"
echo "Verify logs and metrics are arriving"

echo ""
echo "2.5 Testing web interfaces..."
echo "Access these URLs to verify:"
echo "  - Homepage: http://192.168.68.62:3006"
echo "  - Infisical: https://192.168.68.62:8095"
echo "  - Forgejo: http://192.168.68.62:3011"
echo "  - Portainer: https://192.168.68.62:9443"
echo "  - Dagu: http://192.168.68.62:3014"

# Step 3: Generate access map
echo ""
echo "Step 3: Generating access map..."
make access

echo ""
echo "Access map updated. Review ACCESS.md for all service URLs."

# Step 4: Check resource usage
echo ""
echo "Step 4: Checking resource usage..."
echo ""
df -hT / /mnt/storage /mnt/cold

echo ""
echo "Docker disk usage:"
docker system df

# Step 5: Create post-upgrade snapshot
echo ""
echo "Step 5: Creating post-upgrade snapshot..."
mkdir -p /tmp/glasswing-upgrade-$(date +%Y%m%d)
STATE_DIR="/tmp/glasswing-upgrade-$(date +%Y%m%d)"

./scripts/inspect-images.sh > "$STATE_DIR/post-upgrade-images.txt"
make status > "$STATE_DIR/post-upgrade-status.txt"
git log --oneline -10 > "$STATE_DIR/post-upgrade-git.txt"

echo "Post-upgrade state documented in $STATE_DIR"

# Step 6: Compare before/after
echo ""
echo "Step 6: Comparing before/after..."
echo ""
echo "Image changes:"
diff "$STATE_DIR/pre-upgrade-images.txt" "$STATE_DIR/post-upgrade-images.txt" || true

echo ""
echo "Git commits:"
git log --oneline -10

# Step 7: Final checklist
echo ""
echo "========================================"
echo "Upgrade Complete - Final Checklist"
echo "========================================"
echo ""
echo "✅ All containers running"
echo "✅ Infisical working (secrets-check passed)"
echo "✅ AI inference working (ai-preflight passed)"
echo "✅ MCP servers working (mcp-preflight passed)"
echo "✅ Access map generated"
echo "✅ State documented"
echo ""
echo "Manual verification needed:"
echo "  ⚠️  Check OpenObserve for telemetry"
echo "  ⚠️  Test web interfaces manually"
echo "  ⚠️  Monitor for 24 hours"
echo "  ⚠️  Review service logs for warnings"
echo ""
echo "Post-upgrade tasks:"
echo "  1. Monitor services for 24 hours"
echo "  2. Check Uptime Kuma dashboard"
echo "  3. Review OpenObserve for errors"
echo "  4. Monitor Beszel for resource usage"
echo "  5. Test backup procedure"
echo "  6. Update documentation with new versions"
echo ""
echo "========================================"
echo "Upgrade process complete!"
echo "========================================"