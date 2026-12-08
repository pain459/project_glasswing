# Glasswing Backup Quick Reference

## 🚀 Quick Start

### Create Your First Backup
```bash
# Full system backup (recommended for first time)
make backup

# This will:
# 1. Stop all running containers
# 2. Backup everything (volumes, repo, configs)
# 3. Restart containers
# 4. Verify the backup
```

### Check Backup Status
```bash
# See latest backups
make backup-latest

# See all backups
make backup-list

# See backup statistics
make backup-status
```

## 📋 Common Commands

### Backup Operations

#### Full System Backup
```bash
make backup
```
- Stops all containers
- Backs up everything
- Restarts containers
- Verifies backup
- **Duration:** 30-60 minutes
- **Use when:** First backup, weekly full backup, before major changes

#### Incremental Backup
```bash
make backup-incremental
```
- Only backs up changed data
- Doesn't stop containers
- **Duration:** 5-15 minutes
- **Use when:** Daily backups, quick backup before changes

#### Service-Specific Backup
```bash
make backup-service SERVICE=open-notebook
make backup-service SERVICE=postgres
make backup-service SERVICE=vaultwarden
```
- Backs up specific service
- Creates service-specific export
- **Duration:** 5-10 minutes
- **Use when:** Before upgrading a specific service

### Verification

#### Verify Backup
```bash
make backup-verify
```
- Checks backup integrity
- **Duration:** 1-5 minutes

#### Check Repository
```bash
make backup-check
```
- Deep check of repository
- **Duration:** 5-15 minutes

### Listing

#### List All Backups
```bash
make backup-list
```

#### List Latest Backup
```bash
make backup-latest
```

#### Show Status
```bash
make backup-status
```

### Restoration

#### Restore Backup
```bash
# First, list available snapshots
make backup-list

# Restore specific snapshot
make backup-restore SNAPSHOT=<id>

# Restore to /tmp/glasswing-restore
# Then manually copy files back:
sudo cp -r /tmp/glasswing-restore/var/lib/docker/volumes/* /var/lib/docker/volumes/
sudo cp -r /tmp/glasswing-restore/home/ravik/src_git/project_glasswing/* ~/src_git/project_glasswing/
```

### Maintenance

#### Apply Retention Policy
```bash
make backup-retention
```
- Keeps last 7 daily, 4 weekly, 6 monthly backups
- Removes older backups
- **Run:** Weekly or monthly

#### Remove Specific Backup
```bash
make backup-forget SNAPSHOT=<id>
```

## 🎯 Recommended Schedule

### Daily (2 AM)
```bash
# Add to crontab: sudo crontab -e
0 2 * * * cd /home/ravik/src_git/project_glasswing && make backup-incremental >> /var/log/glasswing-backup.log 2>&1
```

### Weekly (Sunday 3 AM)
```bash
# Add to crontab: sudo crontab -e
0 3 * * 0 cd /home/ravik/src_git/project_glasswing && make backup >> /var/log/glasswing-backup.log 2>&1
```

### Before Upgrades
```bash
# Always backup before upgrading
make backup-service SERVICE=<service-name>
# OR
make backup
```

## 🚨 Emergency Procedures

### Data Loss
```bash
# 1. Stop all services
docker ps --format "{{.Names}}" | grep glasswing | xargs docker stop

# 2. List backups
make backup-list

# 3. Restore
make backup-restore SNAPSHOT=<id>

# 4. Copy files back
sudo cp -r /tmp/glasswing-restore/var/lib/docker/volumes/* /var/lib/docker/volumes/

# 5. Restart services
cd ~/src_git/project_glasswing && docker compose up -d
```

### Backup Failed
```bash
# Check logs
sudo journalctl -u glasswing-backup -n 50

# Try incremental backup
make backup-incremental

# Check repository
make backup-check
```

## 📊 Backup Locations

- **Repository:** /mnt/cold/glasswing-backups/restic
- **Password:** /etc/glasswing/backup/restic-password
- **Mount:** /mnt/cold (UUID: 9070ff10-5016-4b6f-a148-b5ed1ad61ae6)

## 🔑 Key Information

### What Gets Backed Up
- All Docker volumes (/var/lib/docker/volumes)
- Repository (/home/ravik/src_git/project_glasswing)
- System configs (/etc/glasswing, /etc/docker, etc.)

### What Doesn't Get Backed Up
- Docker images (can be re-pulled)
- Temporary data
- Cache files

### Backup Encryption
- All backups are encrypted by restic
- Password stored in /etc/glasswing/backup/restic-password
- Keep this password safe!

## ✅ Best Practices

1. **Always verify backups** - Use `make backup-verify`
2. **Test restores regularly** - Don't assume backups work
3. **Backup before upgrades** - Use `make backup-service`
4. **Monitor backup success** - Check logs regularly
5. **Keep backups multiple locations** - Consider offsite
6. **Document recovery procedures** - Know how to restore

## 🎓 Learning Resources

- **Full Strategy:** `docs/backup-strategy-complete.md`
- **Open Notebook Notes:** Search for "backup" in Open Notebook
- **Scripts:** `backup/scripts/` and `scripts/backup-*.sh`

## 🆘 Getting Help

```bash
# Show backup help
make help | grep -A 20 "Backup"

# Check backup status
make backup-status

# Verify backup
make backup-verify
```

---

**Remember:** The most important thing is to have a recent backup! If your last backup is more than a week old, run `make backup` now.
