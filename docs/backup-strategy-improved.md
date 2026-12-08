# Glasswing Backup Strategy - Improved

**Date:** 2026-12-08  
**Status:** Proposed  
**Priority:** High

---

## 🚨 Incident Summary

**What Happened:**
- Open Notebook data was lost during SurrealDB v2 → v4 upgrade attempts
- Backup files were essentially empty (95 bytes, just headers)
- No recent backups existed (last backup was October 25, 2026 - 6 weeks old)
- Data loss was irreversible

**Root Causes:**
1. **No automated pre-upgrade backups** - Backups were manual and infrequent
2. **Backup verification not automated** - Empty backups weren't detected
3. **No rollback testing** - Upgrade paths weren't tested before production
4. **Insufficient backup frequency** - 6 weeks between backups is too long for active data

---

## 🎯 Improved Backup Strategy

### 1. Automated Pre-Upgrade Backups

**Requirement:** Every service upgrade MUST have a verified backup before proceeding.

**Implementation:**
```bash
# Before any upgrade
make backup STACK=<service>
make backup-verify STACK=<service>
# Only proceed if backup verification passes
```

**Automated Check:**
- Add backup verification to upgrade scripts
- Fail upgrade if backup is missing or empty
- Require explicit confirmation before proceeding

### 2. Increased Backup Frequency

**Current:** Manual, infrequent (6+ weeks between backups)  
**Proposed:** Automated, frequent

**Schedule:**
- **Daily:** Incremental backups of critical data (SurrealDB, PostgreSQL, Redis)
- **Weekly:** Full backups of all volumes
- **Monthly:** Archive backups to offsite storage

**Implementation:**
```bash
# Add to crontab or systemd timer
0 2 * * * cd /home/ravik/src_git/project_glasswing && make backup-incremental
0 3 * * 0 cd /home/ravik/src_git/project_glasswing && make backup-full
```

### 3. Backup Verification

**Requirement:** All backups must be verified before being considered valid.

**Verification Steps:**
1. **Size Check:** Backup must be > 1KB (not empty)
2. **Content Check:** Verify key files exist in backup
3. **Restore Test:** Periodically test restore to temporary location
4. **Checksum Verification:** Verify backup integrity

**Implementation:**
```bash
# Verify backup
make backup-verify

# Test restore
make backup-test-restore
```

### 4. Service-Specific Backup Requirements

**Critical Services (Must Have Pre-Upgrade Backup):**
- Open Notebook (SurrealDB)
- PostgreSQL databases
- Redis (if persistent)
- Baserow
- Vaultwarden
- Paperless

**Backup Commands:**
```bash
# SurrealDB
docker exec glasswing-open-notebook-surrealdb-1 /surreal export \
  --namespace glasswing --database notebook \
  --username root --password '<password>' \
  /mydata/pre-upgrade-backup.surql

# PostgreSQL
docker exec glasswing-postgres pg_dumpall -U postgres > /backup/postgres-pre-upgrade.sql

# Redis
docker exec glasswing-redis redis-cli BGSAVE
docker cp glasswing-redis:/data/dump.rdb /backup/redis-pre-upgrade.rdb
```

### 5. Upgrade Rollback Plan

**Requirement:** Every upgrade must have a tested rollback path.

**Rollback Plan Template:**
```markdown
## Service: <name>
## Upgrade: <old_version> → <new_version>

### Pre-Upgrade Steps
1. Create backup: `make backup STACK=<service>`
2. Verify backup: `make backup-verify STACK=<service>`
3. Document current state: `make status STACK=<service>`

### Upgrade Steps
1. Commit changes: `git commit -m "bump: <service> from X to Y"`
2. Deploy: `make up STACK=<service>`
3. Verify: `make check STACK=<service>`

### Rollback Steps
1. Revert commit: `git revert <commit-sha>`
2. Restore backup: `make backup-restore STACK=<service>`
3. Deploy: `make up STACK=<service>`
4. Verify: `make check STACK=<service>`
```

### 6. Backup Storage Strategy

**Current:** Single restic repository on COLD mount  
**Proposed:** Multiple locations for redundancy

**Storage Locations:**
1. **Primary:** `/mnt/cold/glasswing-backups/restic` (current)
2. **Secondary:** `/mnt/cold/glasswing-backups/restic-mirror` (mirror)
3. **Offsite:** Cloud storage (S3, Backblaze, etc.) - optional

**Implementation:**
```bash
# Mirror backups
make backup-mirror

# Offsite sync (optional)
make backup-offsite
```

### 7. Backup Retention Policy

**Current:** Unknown  
**Proposed:** Structured retention

**Retention:**
- **Daily backups:** Keep 7 days
- **Weekly backups:** Keep 4 weeks
- **Monthly backups:** Keep 12 months
- **Yearly backups:** Keep 5 years

**Implementation:**
```bash
# Apply retention policy
make backup-retention
```

### 8. Backup Monitoring and Alerts

**Requirement:** Monitor backup success and alert on failures.

**Monitoring:**
- Check backup success daily
- Alert on backup failures
- Alert on backup size anomalies
- Alert on missing backups

**Implementation:**
```bash
# Check backup status
make backup-status

# Alert on failures
# Integrate with Uptime Kuma, OpenObserve, or email
```

---

## 🚀 Implementation Plan

### Phase 1: Immediate (This Week)
1. ✅ Create backup verification script
2. ✅ Add pre-upgrade backup requirement to upgrade scripts
3. ✅ Document backup procedures
4. ✅ Test backup restore process

### Phase 2: Short Term (This Month)
1. ✅ Implement automated daily backups
2. ✅ Add backup verification to CI/CD
3. ✅ Create backup monitoring
4. ✅ Test rollback procedures

### Phase 3: Long Term (Next Quarter)
1. ✅ Implement backup mirroring
2. ✅ Add offsite backup option
3. ✅ Implement backup retention policy
4. ✅ Create backup disaster recovery plan

---

## 📋 Backup Commands Reference

### Create Backup
```bash
# Full backup
make backup

# Incremental backup
make backup-incremental

# Service-specific backup
make backup STACK=<service>
```

### Verify Backup
```bash
# Verify backup integrity
make backup-verify

# Test restore
make backup-test-restore

# Check backup status
make backup-status
```

### Restore Backup
```bash
# List snapshots
make backup-list

# Restore specific snapshot
make backup-restore SNAPSHOT=<id>

# Restore service data
make backup-restore STACK=<service>
```

### Backup Monitoring
```bash
# Check backup status
make backup-status

# View backup logs
make backup-logs

# Check backup size
make backup-size
```

---

## 🎯 Critical Success Factors

1. **Never upgrade without verified backup**
2. **Test rollback before production**
3. **Automate backups and verification**
4. **Monitor backup success**
5. **Document all backup procedures**
6. **Regular backup restore testing**
7. **Multiple backup locations**
8. **Structured retention policy**

---

## 🚨 Emergency Procedures

### If Data Loss Occurs:
1. **Stop all writes immediately**
2. **Check backup availability**
3. **Identify last known good backup**
4. **Restore from backup**
5. **Verify data integrity**
6. **Document incident**

### If Backup Fails:
1. **Check backup logs**
2. **Verify storage space**
3. **Check permissions**
4. **Test connectivity**
5. **Retry backup**
6. **Alert if persistent failure**

---

## 📊 Backup Metrics

**Track:**
- Backup success rate
- Backup duration
- Backup size
- Restore time
- Data loss incidents
- Backup verification failures

**Dashboard:**
- Integrate with OpenObserve
- Create backup status dashboard
- Alert on anomalies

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

**Status:** Proposed  
**Next Steps:** Review and approve, then implement Phase 1