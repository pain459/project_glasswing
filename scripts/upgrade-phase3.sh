#!/usr/bin/env bash
#
# upgrade-phase3.sh - Application stack upgrades
#
# Upgrades application stacks in batches with verification

set -euo pipefail

echo "========================================"
echo "Glasswing Phase 3: Application Stacks"
echo "========================================"
echo ""
echo "This will upgrade application stacks in batches."
echo "Each batch will be verified before proceeding."
echo ""

# Batch 1: Stateless/Low-risk applications
echo ""
echo "=== Batch 1: Stateless Applications ==="
echo "Stacks: calculators, cyberchef, it-tools, excalidraw, datetime"
echo ""

BATCH1_STACKS=("calculators" "cyberchef" "it-tools" "excalidraw" "datetime")

for stack in "${BATCH1_STACKS[@]}"; do
    echo ""
    echo "Checking $stack..."
    
    # Get current image
    CURRENT_IMAGE=$(grep "image:" "stacks/$stack/compose.yaml" | head -1 | awk '{print $2}')
    echo "Current: $CURRENT_IMAGE"
    
    # Check if it's a mutable tag
    if echo "$CURRENT_IMAGE" | grep -qE ":latest|:public|:lts|:[0-9]+$"; then
        echo "Mutable tag detected - will auto-update on restart"
        read -p "Restart $stack to pull latest? (y/n) " -n 1 -r
        echo
        if [[ $REPLY =~ ^[Yy]$ ]]; then
            make restart STACK=$stack
            sleep 3
            make check STACK=$stack
        fi
    else
        echo "Pinned tag - check for updates manually"
        # Could add logic here to check registry for newer versions
    fi
done

echo ""
echo "Batch 1 complete. Verifying all stacks..."
for stack in "${BATCH1_STACKS[@]}"; do
    echo -n "$stack: "
    docker ps --filter "name=glasswing-$stack" --format "{{.Status}}" | head -1
done

read -p "Batch 1 verified? Continue to Batch 2? (y/n) " -n 1 -r
echo
if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    echo "Stopping. Fix issues before continuing."
    exit 1
fi

# Batch 2: MCP Servers
echo ""
echo "=== Batch 2: MCP Servers ==="
echo "Stacks: open-notebook-mcp, steel-mcp, serena, rea-mcp, sequential-thinking-mcp, searxng"
echo ""

BATCH2_STACKS=("open-notebook-mcp" "steel-mcp" "serena" "rea-mcp" "sequential-thinking-mcp" "searxng")

for stack in "${BATCH2_STACKS[@]}"; do
    echo ""
    echo "Checking $stack..."
    
    CURRENT_IMAGE=$(grep "image:" "stacks/$stack/compose.yaml" | head -1 | awk '{print $2}')
    echo "Current: $CURRENT_IMAGE"
    
    # Check for glasswing-specific images
    if echo "$CURRENT_IMAGE" | grep -q "glasswing/"; then
        echo "Custom glasswing image - check for updates in registry"
        # These are built locally, check if source has updates
    else
        echo "External image - check registry for updates"
    fi
    
    read -p "Restart $stack? (y/n) " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        make restart STACK=$stack
        sleep 3
        make check STACK=$stack
    fi
done

echo ""
echo "Batch 2 complete. Verifying MCP connectivity..."
make mcp-preflight

read -p "MCP servers verified? Continue to Batch 3? (y/n) " -n 1 -r
echo
if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    echo "Stopping. Fix issues before continuing."
    exit 1
fi

# Batch 3: Stateful Applications
echo ""
echo "=== Batch 3: Stateful Applications ==="
echo "Stacks: paperless, kavita, vikunja, baserow, homebox"
echo ""
echo "⚠️  These applications have persistent data"
echo "   Review release notes for migration requirements"
echo ""

BATCH3_STACKS=("paperless" "kavita" "vikunja" "baserow" "homebox")

for stack in "${BATCH3_STACKS[@]}"; do
    echo ""
    echo "Checking $stack..."
    
    CURRENT_IMAGE=$(grep "image:" "stacks/$stack/compose.yaml" | head -1 | awk '{print $2}')
    echo "Current: $CURRENT_IMAGE"
    
    # For kavita, we know there's an update
    if [ "$stack" = "kavita" ]; then
        echo ""
        echo "Kavita update available: 0.9.1 → 0.9.1.27 (nightly)"
        echo "Note: 0.9.1.27 is a nightly build, check for stable release"
        echo ""
        read -p "Upgrade kavita? (y/n) " -n 1 -r
        echo
        if [[ $REPLY =~ ^[Yy]$ ]]; then
            read -p "Enter new version tag: " NEW_VERSION
            if [ -n "$NEW_VERSION" ]; then
                sed -i "s|0\.9\.1|$NEW_VERSION|g" "stacks/$stack/compose.yaml"
                
                echo ""
                echo "Changes:"
                git diff "stacks/$stack/compose.yaml"
                
                read -p "Commit changes? (y/n) " -n 1 -r
                echo
                if [[ $REPLY =~ ^[Yy]$ ]]; then
                    git add "stacks/$stack/compose.yaml"
                    git commit -m "bump: $stack to $NEW_VERSION"
                fi
                
                echo ""
                echo "Deploying $stack..."
                make up STACK=$stack
                
                echo ""
                echo "Verifying $stack..."
                sleep 5
                make check STACK=$stack
            fi
        fi
    else
        read -p "Restart $stack? (y/n) " -n 1 -r
        echo
        if [[ $REPLY =~ ^[Yy]$ ]]; then
            make restart STACK=$stack
            sleep 3
            make check STACK=$stack
        fi
    fi
done

echo ""
echo "Batch 3 complete."

read -p "Continue to Batch 4 (Media & Monitoring)? (y/n) " -n 1 -r
echo
if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    echo "Skipping Batch 4"
    exit 0
fi

# Batch 4: Media & Monitoring
echo ""
echo "=== Batch 4: Media & Monitoring ==="
echo "Stacks: plex, uptime-kuma, beszel, glances, openobserve"
echo ""

BATCH4_STACKS=("plex" "uptime-kuma" "beszel" "glances" "openobserve")

for stack in "${BATCH4_STACKS[@]}"; do
    echo ""
    echo "Checking $stack..."
    
    CURRENT_IMAGE=$(grep "image:" "stacks/$stack/compose.yaml" | head -1 | awk '{print $2}')
    echo "Current: $CURRENT_IMAGE"
    
    # Check for openobserve update
    if [ "$stack" = "openobserve" ]; then
        echo ""
        echo "OpenObserve update detected: v1.1.2"
        echo "Check for latest version at: https://gallery.ecr.aws/zinclabs/openobserve"
        echo ""
        read -p "Upgrade openobserve? (y/n) " -n 1 -r
        echo
        if [[ $REPLY =~ ^[Yy]$ ]]; then
            read -p "Enter new version tag: " NEW_VERSION
            if [ -n "$NEW_VERSION" ]; then
                sed -i "s|v1\.1\.2|$NEW_VERSION|g" "stacks/$stack/compose.yaml"
                
                echo ""
                echo "Changes:"
                git diff "stacks/$stack/compose.yaml"
                
                read -p "Commit changes? (y/n) " -n 1 -r
                echo
                if [[ $REPLY =~ ^[Yy]$ ]]; then
                    git add "stacks/$stack/compose.yaml"
                    git commit -m "bump: $stack to $NEW_VERSION"
                fi
                
                echo ""
                echo "Deploying $stack..."
                make up STACK=$stack
                
                echo ""
                echo "Verifying $stack..."
                sleep 5
                make check STACK=$stack
            fi
        fi
    else
        read -p "Restart $stack? (y/n) " -n 1 -r
        echo
        if [[ $REPLY =~ ^[Yy]$ ]]; then
            make restart STACK=$stack
            sleep 3
            make check STACK=$stack
        fi
    fi
done

echo ""
echo "========================================"
echo "Phase 3 Complete!"
echo "========================================"
echo ""
echo "All application stacks processed."
echo ""
echo "Next: Run upgrade-phase4.sh for final verification"
echo ""