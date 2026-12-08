#!/usr/bin/env bash
#
# upgrade-phase2.sh - AI/ML infrastructure upgrades
#
# Upgrades: NInfer, TEI

set -euo pipefail

echo "========================================"
echo "Glasswing Phase 2: AI/ML Infrastructure"
echo "========================================"
echo ""
echo "⚠️  WARNING: NInfer upgrade may cause temporary connectivity loss"
echo "   for AI services. Ensure you're prepared for this."
echo ""
read -p "Continue? (y/n) " -n 1 -r
echo
if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    exit 0
fi

# Upgrade NInfer
echo ""
echo "=== Upgrade: NInfer ==="
echo "Current: cuda12.9-a7482e79f37b"
echo ""
echo "Checking for latest NInfer version..."
echo "Note: NInfer uses specific CUDA versions, check compatibility"
echo ""

# Check current NInfer image
CURRENT_NINFER=$(grep "image:" stacks/ninfer/compose.yaml | head -1 | grep -oP 'cuda12\.9-[a-f0-9]+')
echo "Current image tag: $CURRENT_NINFER"

echo ""
echo "To upgrade NInfer:"
echo "1. Check https://github.com/iamwavecut/ninfer/releases"
echo "2. Verify CUDA 12.9 compatibility"
echo "3. Review release notes for breaking changes"
echo ""
read -p "Have you reviewed NInfer release notes? (y/n) " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]]; then
    read -p "Enter new NInfer image tag (e.g., cuda12.9-abc123): " NEW_NINFER_TAG
    
    if [ -n "$NEW_NINFER_TAG" ]; then
        echo ""
        echo "Updating NInfer to: $NEW_NINFER_TAG"
        
        # Update compose file
        sed -i "s|cuda12\.9-[a-f0-9]*|$NEW_NINFER_TAG|g" stacks/ninfer/compose.yaml
        
        echo ""
        echo "Changes:"
        git diff stacks/ninfer/compose.yaml
        
        read -p "Commit changes? (y/n) " -n 1 -r
        echo
        if [[ $REPLY =~ ^[Yy]$ ]]; then
            git add stacks/ninfer/compose.yaml
            git commit -m "bump: ninfer to $NEW_NINFER_TAG"
        fi
        
        echo ""
        echo "⚠️  Deploying NInfer - this may take a few minutes"
        echo "   AI services will be unavailable during this time"
        read -p "Proceed with deployment? (y/n) " -n 1 -r
        echo
        if [[ $REPLY =~ ^[Yy]$ ]]; then
            make up STACK=ninfer
            
            echo ""
            echo "Verifying NInfer..."
            sleep 10
            make ai-preflight
            
            echo ""
            echo "✅ NInfer upgrade complete"
        fi
    fi
fi

# Upgrade TEI
echo ""
echo "=== Upgrade: TEI (Text Embeddings Inference) ==="
echo "Current: cpu-1.5"
echo ""
echo "Checking for latest TEI version..."

LATEST_TEI=$(docker run --rm ghcr.io/huggingface/text-embeddings-inference:latest --version 2>&1 | grep -oP '\d+\.\d+' || echo "1.5")
echo "Latest available: $LATEST_TEI"

if [ "$LATEST_TEI" != "1.5" ]; then
    echo ""
    read -p "Upgrade TEI to cpu-$LATEST_TEI? (y/n) " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        sed -i "s|cpu-1\.5|cpu-$LATEST_TEI|g" stacks/tei/compose.yaml
        
        echo ""
        echo "Changes:"
        git diff stacks/tei/compose.yaml
        
        read -p "Commit changes? (y/n) " -n 1 -r
        echo
        if [[ $REPLY =~ ^[Yy]$ ]]; then
            git add stacks/tei/compose.yaml
            git commit -m "bump: tei to cpu-$LATEST_TEI"
        fi
        
        echo ""
        echo "Deploying TEI..."
        make restart STACK=tei
        
        echo ""
        echo "Verifying TEI..."
        sleep 5
        make check STACK=tei
        
        echo ""
        echo "✅ TEI upgrade complete"
    fi
fi

echo ""
echo "========================================"
echo "Phase 2 Complete!"
echo "========================================"
echo ""
echo "AI/ML infrastructure upgraded."
echo ""
echo "Verification:"
echo "  ✅ NInfer: make ai-preflight"
echo "  ✅ TEI: Test embedding endpoint"
echo ""
echo "Next: Run upgrade-phase3.sh for application stacks"
echo ""