# Glasswing Backup Strategy - Executive Summary

**Date:** 2026-12-08  
**Status:** Proposed  
**Priority:** Critical

---

## 🚨 Incident: Open Notebook Data Loss

**What Happened:**
- Data lost during SurrealDB v2 → v4 upgrade attempts
- Backup files were empty (95 bytes)
- Last backup was 6 weeks old (October 25, 2026)
- Data loss was irreversible

**Root Causes:**
1. No automated pre-upgrade backups
2. No backup verification
3. Insufficient backup frequency
4. No rollback testing

---

## 🎯 New Backup Strategy

### 1. Pre-Upgrade Backups (MANDATORY)

**Rule:** Never upgrade without a verified backup.

**Process:**
```bash
# Before any upgrade
./scripts/pre-upgrade-backup.sh <service-name>
# Only proceed if this succeeds
```

**What It Does:**
- Creates service-specific backup
- Creates full system backup
- Verifies backup integrity
- Fails if backup is invalid

### 2. Automated Backup Schedule

**Daily (2 AM):**
- Incremental backups of critical data
- SurrealDB, PostgreSQL, Redis

**Weekly (Sunday 3 AM):**
- Full backups of all volumes
- Complete system state

**Monthly (1st of month):**
- Archive backups to offsite storage
- Long-term retention

### 3. Backup Verification

**Every backup must be verified:**
- Size check (> 1KB)
- Content check (key files present)
- Integrity check (restic check)
- Restore test (periodic)

**Command:**
```bash
./scripts/backup-verify.sh
```

### 4. Service-Specific Backups

**Critical Services:**
- Open Notebook (SurrealDB export)
- PostgreSQL (pg_dumpall)
- Redis (BGSAVE + copy)
- Baserow (volume backup)
- Vaultwarden (volume backup)

**Automatic:** Pre-upgrade script handles these

### 5. Rollback Plan

**Every upgrade must have:**
- Documented rollback steps
- Tested rollback path
- Backup restoration procedure

**Template:**
```markdown
1. Revert commit: git revert <sha>
2. Restore backup: restic restore <snapshot>
3. Deploy: make up STACK=<service>
4. Verify: make check STACK=<service>
```

### 6. Backup Storage

**Locations:**
- Primary: `/mnt/cold/glasswing-backups/restic`
- Secondary: Mirror location (future)
- Offsite: Cloud storage (future)

**Retention:**
- Daily: 7 days
- Weekly: 4 weeks
- Monthly: 12 months
- Yearly: 5 years

### 7. Monitoring

**Track:**
- Backup success rate
- Backup duration
- Backup size
- Restore time

**Alert on:**
- Backup failures
- Size anomalies
- Missing backups

---

## 🚀 Implementation

### Phase 1: Immediate (This Week)
✅ Create backup verification script  
✅ Create pre-upgrade backup script  
✅ Document procedures  
✅ Test restore process  

### Phase 2: Short Term (This Month)
✅ Automate daily backups  
✅ Add backup monitoring  
✅ Test rollback procedures  
✅ Create backup dashboard  

### Phase 3: Long Term (Next Quarter)
✅ Implement backup mirroring  
✅ Add offsite backup  
✅ Implement retention policy  
✅ Create disaster recovery plan  

---

## 📋 Quick Reference

### Create Backup
```bash
./scripts/pre-upgrade-backup.sh <service>
```

### Verify Backup
```bash
./scripts/backup-verify.sh
```

### List Backups
```bash
sudo make backup-list
```

### Restore Backup
```bash
sudo restic -r /mnt/cold/glasswing-backups/restic \
  --password-file /etc/glasswing/backup/restic-password \
  restore <snapshot-id> --target /tmp/restore
```

---

## 🎯 Critical Rules

1. **Never upgrade without verified backup**
2. **Test rollback before production**
3. **Verify all backups**
4. **Monitor backup success**
5. **Document all procedures**
6. **Regular restore testing**
7. **Multiple backup locations**
8. **Structured retention**

---

## 🎊 Expected Outcomes

**After Implementation:**
- ✅ Zero data loss during upgrades
- ✅ Automated backup verification
- ✅ Faster recovery times
- ✅ Better backup visibility
- ✅ Confidence in upgrade process
- ✅ Reduced manual intervention

---

## 🚨 Emergency Procedures

### If Data Loss Occurs:
1. Stop all writes immediately
2. Check backup availability
3. Identify last known good backup
4. Restore from backup
5. Verify data integrity
6. Document incident

### If Backup Fails:
1. Check backup logs
2. Verify storage space
3. Check permissions
4. Test connectivity
5. Retry backup
6. Alert if persistent failure

---

**Status:** Ready for Implementation  
**Next Steps:** Review, approve, and implement Phase 1