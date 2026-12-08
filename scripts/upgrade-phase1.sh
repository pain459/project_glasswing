#!/usr/bin/env bash
#
# upgrade-phase1.sh - Critical infrastructure upgrades
#
# Upgrades: Infisical, PostgreSQL, Redis, OTel, Vector, Dagu, Forgejo
# These must be done in order due to dependencies

set -euo pipefail

echo "========================================"
echo "Glasswing Phase 1: Critical Infrastructure"
echo "========================================"
echo ""
echo "This will upgrade critical infrastructure services."
echo "Each upgrade will be verified before proceeding."
echo ""
read -p "Continue? (y/n) " -n 1 -r
echo
if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    exit 0
fi

# Helper function to upgrade a stack
upgrade_stack() {
    local stack=$1
    local current_version=$2
    local new_version=$3
    
    echo ""
    echo "========================================"
    echo "Upgrading: $stack"
    echo "Current: $current_version"
    echo "Target:  $new_version"
    echo "========================================"
    echo ""
    
    # Show current compose file
    echo "Current compose.yaml image line:"
    grep "image:" "stacks/$stack/compose.yaml" | head -1
    
    echo ""
    read -p "Proceed with upgrade? (y/n) " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        echo "Skipped $stack"
        return 0
    fi
    
    # Update compose file
    echo "Updating compose.yaml..."
    sed -i "s|$current_version|$new_version|g" "stacks/$stack/compose.yaml"
    
    # Show diff
    echo ""
    echo "Changes:"
    git diff "stacks/$stack/compose.yaml"
    
    read -p "Commit changes? (y/n) " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        git add "stacks/$stack/compose.yaml"
        git commit -m "bump: $stack from $current_version to $new_version"
    fi
    
    # Deploy
    echo ""
    echo "Deploying $stack..."
    make up STACK=$stack
    
    # Verify
    echo ""
    echo "Verifying $stack..."
    sleep 5
    make check STACK=$stack
    
    echo ""
    echo "✅ $stack upgrade complete"
}

# Upgrade 1: Infisical
echo ""
echo "=== Upgrade 1/7: Infisical ==="
echo "Current: v0.167.4"
echo "Checking for latest version..."

# Check latest Infisical version
LATEST_INFISICAL=$(docker run --rm infisical/infisical:latest infisical --version 2>/dev/null | grep -oP '\d+\.\d+\.\d+' || echo "v0.167.4")
echo "Latest available: $LATEST_INFISICAL"

if [ "$LATEST_INFISICAL" != "v0.167.4" ]; then
    upgrade_stack "infisical" "v0.167.4" "$LATEST_INFISICAL"
    
    # Verify Infisical is working
    echo ""
    echo "Verifying Infisical functionality..."
    make secrets-check
    
    read -p "Infisical verified? Continue to next upgrade? (y/n) " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        echo "Stopping. Rollback Infisical if needed."
        exit 1
    fi
else
    echo "Already on latest version"
fi

# Upgrade 2: PostgreSQL (shared)
echo ""
echo "=== Upgrade 2/7: PostgreSQL (shared) ==="
echo "Current: 17-alpine (17.12)"
echo "Checking for latest 17.x version..."

# PostgreSQL 17 is LTS, check for latest patch
LATEST_PG=$(docker run --rm postgres:17-alpine psql --version | grep -oP '\d+\.\d+' || echo "17.12")
echo "Latest available: $LATEST_PG"

read -p "Upgrade PostgreSQL? (y/n) " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]]; then
    echo "PostgreSQL uses mutable tag '17-alpine', so it will auto-update on restart"
    echo "Restarting PostgreSQL to pull latest patch..."
    make restart STACK=postgres
    
    echo ""
    echo "Verifying PostgreSQL..."
    sleep 5
    docker exec glasswing-postgres psql -U postgres -c "SELECT version();"
fi

# Upgrade 3: Redis (part of Infisical stack)
echo ""
echo "=== Upgrade 3/7: Redis ==="
echo "Current: 7.2-alpine"
echo "Redis is part of Infisical stack, will update with Infisical restart"
echo "If Infisical was upgraded, Redis is already updated"

# Upgrade 4: OTel Collector
echo ""
echo "=== Upgrade 4/7: OTel Collector ==="
echo "Current: 0.164.0"
echo "Checking for latest version..."

LATEST_OTEL=$(docker run --rm otel/opentelemetry-collector-contrib:latest --version 2>&1 | grep -oP '\d+\.\d+\.\d+' || echo "0.164.0")
echo "Latest available: $LATEST_OTEL"

if [ "$LATEST_OTEL" != "0.164.0" ]; then
    upgrade_stack "otel-collector" "0.164.0" "$LATEST_OTEL"
fi

# Upgrade 5: Vector
echo ""
echo "=== Upgrade 5/7: Vector ==="
echo "Current: 0.60.0-debian"
echo "Checking for latest version..."

LATEST_VECTOR=$(docker run --rm timberio/vector:latest-debian vector --version 2>&1 | grep -oP '\d+\.\d+\.\d+' || echo "0.60.0")
echo "Latest available: $LATEST_VECTOR"

if [ "$LATEST_VECTOR" != "0.60.0" ]; then
    upgrade_stack "vector" "0.60.0-debian" "$LATEST_VECTOR-debian"
fi

# Upgrade 6: Dagu
echo ""
echo "=== Upgrade 6/7: Dagu ==="
echo "Current: 2.24.0"
echo "Checking for latest version..."

LATEST_DAGU=$(docker run --rm ghcr.io/dagucloud/dagu:latest dagu --version 2>&1 | grep -oP '\d+\.\d+\.\d+' || echo "2.24.0")
echo "Latest available: $LATEST_DAGU"

if [ "$LATEST_DAGU" != "2.24.0" ]; then
    upgrade_stack "dagu" "2.24.0" "$LATEST_DAGU"
fi

# Upgrade 7: Forgejo
echo ""
echo "=== Upgrade 7/7: Forgejo ==="
echo "Current: 17.0.1"
echo "Checking for latest version..."

LATEST_FORGEJO=$(docker run --rm codeberg.org/forgejo/forgejo:latest forgejo --version 2>&1 | grep -oP '\d+\.\d+\.\d+' || echo "17.0.1")
echo "Latest available: $LATEST_FORGEJO"

if [ "$LATEST_FORGEJO" != "17.0.1" ]; then
    echo ""
    echo "⚠️  Forgejo upgrade requires careful review of release notes"
    echo "Please check: https://codeberg.org/forgejo/forgejo/releases"
    read -p "Have you reviewed the release notes? (y/n) " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        upgrade_stack "forgejo" "17.0.1" "$LATEST_FORGEJO"
    fi
fi

echo ""
echo "========================================"
echo "Phase 1 Complete!"
echo "========================================"
echo ""
echo "Critical infrastructure upgraded."
echo ""
echo "Verification checklist:"
echo "  ✅ Infisical: make secrets-check"
echo "  ✅ PostgreSQL: docker exec glasswing-postgres psql -U postgres -c 'SELECT version();'"
echo "  ✅ OTel: Check OpenObserve for metrics"
echo "  ✅ Vector: Check OpenObserve for logs"
echo "  ✅ Dagu: Access http://192.168.68.62:3014"
echo "  ✅ Forgejo: Access http://192.168.68.62:3011"
echo ""
echo "Next: Run upgrade-phase2.sh for AI/ML infrastructure"
echo ""