# Glasswing Comprehensive Backup Strategy

**Date:** 2026-12-08  
**Status:** Proposed - Ready for Implementation  
**Priority:** Critical

---

## 🚨 Current Situation

### Critical Issue
- **Last backup:** October 25, 2026 (6 weeks old)
- **Previous incident:** Open Notebook data loss during SurrealDB upgrade
- **Root cause:** No automated backups, no verification, insufficient frequency

### Infrastructure Overview
- **70+ Docker containers** running
- **60+ Docker volumes** with data
- **Primary backup location:** /mnt/cold/glasswing-backups/restic
- **Backup tool:** Restic (encrypted, deduplicated)

---

## 🎯 Proposed Backup Strategy

### 1. Backup Schedule

#### Daily (2 AM) - Incremental
```bash
0 2 * * * cd /home/ravik/src_git/project_glasswing && sudo ./backup/scripts/backup.sh --incremental --tag daily
```
- **Scope:** Changed data only
- **Retention:** 7 days
- **Duration:** ~5-15 minutes

#### Weekly (Sunday 3 AM) - Full
```bash
0 3 * * 0 cd /home/ravik/src_git/project_glasswing && sudo ./backup/scripts/backup.sh --tag weekly-full
```
- **Scope:** All Docker volumes + repository + configs
- **Retention:** 4 weeks
- **Duration:** ~30-60 minutes
- **Note:** Stops all containers, creates snapshot, restarts them

#### Monthly (1st of month, 4 AM) - Offsite Archive
```bash
0 4 1 * * cd /home/ravik/src_git/project_glasswing && sudo ./scripts/backup-offsite.sh
```
- **Scope:** Monthly snapshot to cloud/offsite
- **Retention:** 12 months
- **Duration:** Varies by bandwidth

### 2. Service-Specific Backups

#### Tier 1: Critical (Must Have Pre-Upgrade Backup)
- **Open Notebook** (SurrealDB + notebook data)
- **PostgreSQL** (All instances)
- **Vaultwarden** (Password manager)
- **Baserow** (Database/spreadsheet)
- **Paperless** (Document management)

#### Tier 2: Important
- **Forgejo** (Git hosting)
- **Open WebUI** (Chat interface)
- **FreshRSS** (RSS reader)
- **Kavita** (Ebook library)
- **Uptime Kuma** (Monitoring)

#### Tier 3: Configuration Only
- **Infisical** (Secrets management)
- **LiteLLM** (LLM routing)
- **Serena** (Code intelligence)
- **OpenObserve** (Observability)

### 3. Pre-Upgrade Backup (MANDATORY)

**Rule:** Never upgrade without a verified backup.

```bash
# Before any upgrade
sudo ./scripts/pre-upgrade-backup.sh <service-name>

# Example
sudo ./scripts/pre-upgrade-backup.sh open-notebook
```

**What It Does:**
1. Creates service-specific backup
2. Creates full system backup
3. Verifies backup integrity
4. Fails if backup is invalid

---

## 📋 Quick Reference

### Create Backup
```bash
# Full system backup
sudo ./backup/scripts/backup.sh

# Service-specific backup
sudo ./scripts/pre-upgrade-backup.sh <service>

# Incremental backup
sudo restic -r /mnt/cold/glasswing-backups/restic \
  --password-file /etc/glasswing/backup/restic-password \
  backup /var/lib/docker/volumes --tag incremental
```

### Verify Backup
```bash
# Verify latest backup
./scripts/backup-verify.sh latest

# Verify specific backup
./scripts/backup-verify.sh <snapshot-id>

# Check repository integrity
sudo restic -r /mnt/cold/glasswing-backups/restic \
  --password-file /etc/glasswing/backup/restic-password \
  check
```

### List Backups
```bash
# List all snapshots
sudo restic -r /mnt/cold/glasswing-backups/restic \
  --password-file /etc/glasswing/backup/restic-password \
  snapshots

# List latest snapshot
sudo restic -r /mnt/cold/glasswing-backups/restic \
  --password-file /etc/glasswing/backup/restic-password \
  snapshots --latest 1
```

### Restore Backup
```bash
# Restore to temporary location
sudo restic -r /mnt/cold/glasswing-backups/restic \
  --password-file /etc/glasswing/backup/restic-password \
  restore <snapshot-id> --target /tmp/restore

# Restore specific paths
sudo restic -r /mnt/cold/glasswing-backups/restic \
  --password-file /etc/glasswing/backup/restic-password \
  restore <snapshot-id> --include /var/lib/docker/volumes/<volume> --target /tmp/restore
```

### Apply Retention
```bash
# Keep last 7 daily, 4 weekly, 12 monthly, 5 yearly
sudo restic -r /mnt/cold/glasswing-backups/restic \
  --password-file /etc/glasswing/backup/restic-password \
  forget --keep-daily 7 --keep-weekly 4 --keep-monthly 12 --keep-yearly 5 --prune
```

---

## 🚀 Implementation Plan

### Phase 1: Immediate (This Week)
- [x] Create backup verification script
- [x] Create pre-upgrade backup script
- [x] Document procedures
- [ ] **Test restore process** ← CRITICAL
- [ ] **Implement daily backup cron job** ← CRITICAL
- [ ] **Create immediate backup** ← CRITICAL (last backup is 6 weeks old)

### Phase 2: Short Term (This Month)
- [ ] Implement automated daily backups
- [ ] Add backup monitoring to Uptime Kuma
- [ ] Test rollback procedures
- [ ] Create backup dashboard
- [ ] Implement backup size monitoring

### Phase 3: Long Term (Next Quarter)
- [ ] Implement backup mirroring
- [ ] Add offsite backup (cloud storage)
- [ ] Implement retention policy automation
- [ ] Create disaster recovery plan
- [ ] Implement automated restore testing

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

### If Data Loss Occurs
1. **Stop all writes immediately**
2. **Check backup availability**
3. **Identify last known good backup**
4. **Restore from backup**
5. **Verify data integrity**
6. **Document incident**

### If Backup Fails
1. **Check backup logs**
2. **Verify storage space**
3. **Check permissions**
4. **Test connectivity**
5. **Retry backup**
6. **Alert if persistent failure**

---

## 📊 Backup Metrics

### Track
- Backup success rate
- Backup duration
- Backup size
- Restore time
- Data loss incidents
- Backup verification failures

### Dashboard
- Integrate with Uptime Kuma
- Create backup status dashboard
- Alert on anomalies

---

## 🎊 Expected Outcomes

### After Implementation
- ✅ Zero data loss during upgrades
- ✅ Automated backup verification
- ✅ Faster recovery times
- ✅ Better backup visibility
- ✅ Confidence in upgrade process
- ✅ Reduced manual intervention

---

## 📚 Documentation

### Open Notebook Notes
- **Ref - project_glasswing - Comprehensive Backup Strategy** (note:scfzojooc3myx4wib30l)
- **Runbook - project_glasswing - Backup and Recovery Operations** (note:e3cy5g025vspj9ss77f6)

### Existing Documentation
- `/home/ravik/src_git/project_glasswing/docs/backup-strategy-summary.md`
- `/home/ravik/src_git/project_glasswing/docs/backup-strategy-improved.md`

### Scripts
- `/home/ravik/src_git/project_glasswing/backup/scripts/backup.sh`
- `/home/ravik/src_git/project_glasswing/scripts/pre-upgrade-backup.sh`
- `/home/ravik/src_git/project_glasswing/scripts/backup-verify.sh`

---

## 🔑 Key Information

### Backup Locations
- **Primary:** /mnt/cold/glasswing-backups/restic
- **Password:** /etc/glasswing/backup/restic-password
- **Mount UUID:** 9070ff10-5016-4b6f-a148-b5ed1ad61ae6

### Critical Volumes
- glasswing-notebook-surreal-data (Open Notebook)
- glasswing-notebook-data (Open Notebook)
- glasswing-postgres (PostgreSQL)
- glasswing-vaultwarden_data (Vaultwarden)
- glasswing-baserow_data (Baserow)
- glasswing-paperless-data (Paperless)
- glasswing-paperless-media (Paperless)
- glasswing-paperless-pgdata (Paperless)

### Service Dependencies (Startup Order)
1. **Databases first:** postgres, redis, surrealdb
2. **Then:** application services
3. **Finally:** UI/monitoring services

---

## ✅ Next Steps

1. **Review this strategy** with stakeholders
2. **Create immediate backup** (last backup is 6 weeks old!)
3. **Test restore process** in development environment
4. **Implement daily backup cron job**
5. **Add backup monitoring** to Uptime Kuma
6. **Document rollback procedures** for each service
7. **Train team members** on backup/recovery procedures

---

**Status:** Ready for Implementation  
**Risk Level:** High (no recent backups)  
**Recommended Action:** Implement Phase 1 immediately
