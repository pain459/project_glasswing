# Glasswing Upgrade Progress Report

**Date:** 2026-12-08  
**Status:** In Progress

## Completed Upgrades

### ✅ Homepage Dashboard
- **From:** v2.7.0
- **To:** v2.9.1
- **Status:** Successfully deployed and healthy
- **Commit:** dee4f30
- **Notes:** Latest stable release from Dec 2, 2026

### ✅ OpenObserve
- **From:** v1.1.2
- **To:** v1.2.0
- **Status:** Successfully deployed and healthy
- **Commit:** 2775101
- **Notes:** Major update with dashboards upgrade, metrics explorer, and Product Analytics

### ⚠️ Kavita
- **Attempted:** 0.9.1 → 0.9.1.4
- **Status:** Reverted - tag not available on ghcr.io
- **Notes:** The stable 0.9.1.4 release is only available on linuxserver.io and Docker Hub, not on ghcr.io/kareadita/kavita which only has nightly builds. Current version 0.9.1 remains stable and functional.

## Pending Upgrades

### Critical Infrastructure (Phase 1)
- Infisical: v0.167.4 (check for updates)
- PostgreSQL: 17-alpine (auto-updates with mutable tag)
- Redis: 7.2-alpine (part of Infisical stack)
- OTel Collector: 0.164.0 (check for updates)
- Vector: 0.60.0-debian (check for updates)
- Dagu: 2.24.0 (check for updates)
- Forgejo: 17.0.1 (check for updates)

### AI/ML Infrastructure (Phase 2)
- NInfer: cuda12.9-a7482e79f37b (requires careful review)
- TEI: cpu-1.5 (check for updates)

### Application Stacks (Phase 3)
- Multiple stacks with mutable tags will auto-update on restart
- Pinned tags require manual review and update

## Verification Status

### ✅ Completed
- Backup infrastructure verified
- Homepage: Healthy and accessible
- OpenObserve: Healthy and accessible
- All containers running
- No unhealthy containers detected

### ⏳ Pending
- Full system health check
- 24-hour monitoring period
- Telemetry verification in OpenObserve
- Manual testing of web interfaces

## Next Steps

1. **Continue with critical infrastructure upgrades** (Phase 1)
   - Check for updates on Infisical, OTel, Vector, Dagu, Forgejo
   - Review release notes before each upgrade

2. **Monitor upgraded services**
   - Verify Homepage dashboard is working correctly
   - Check OpenObserve for telemetry data
   - Monitor for any errors or warnings

3. **Complete remaining application upgrades** (Phase 3)
   - Review each stack for available updates
   - Update in batches with verification

4. **Final verification** (Phase 4)
   - Run comprehensive health checks
   - Test all services manually
   - Monitor for 24 hours

## Rollback Information

All upgrades are tracked in git and can be rolled back:

```bash
# Rollback Homepage
git revert dee4f30
make up STACK=homepage

# Rollback OpenObserve
git revert 2775101
make up STACK=openobserve
```

## Notes

- Kavita upgrade requires switching registries or staying on 0.9.1
- All upgrades follow the risk-mitigation strategy from the upgrade plan
- Each upgrade is committed separately for easy rollback
- Services are verified after each upgrade before proceeding