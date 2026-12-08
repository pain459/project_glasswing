# Open Notebook SurrealDB Upgrade: v2 → v3 → v4

## Successful Migration Method

This document captures the successful upgrade path for SurrealDB from v2 to v4 in the Open Notebook stack.

### Prerequisites

- Access to Docker and Docker volumes
- Sudo access for volume permission fixes
- Infisical secrets properly configured
- Backup of current data (automatically created by script)

### Migration Steps

1. **Export v2 data** using `surreal export`
2. **Stop containers** gracefully
3. **Fix volume permissions** (UID 65532:65532)
4. **Remove old database** directory
5. **Upgrade to v3** using `make up` (with proper secret injection)
6. **Import v2 data** into v3 using `surreal import`
7. **Restart services** for clean state
8. **Export v3 data** for safety
9. **Upgrade to v4** with experimental upgrade flag
10. **Verify data integrity**

### Key Requirements

- **Use `make` instead of `docker compose` directly** to ensure Infisical secrets are properly injected
- **Fix volume permissions** before database operations (UID 65532:65532)
- **Remove old database** before starting fresh v3 instance
- **Import data** into running v3 container
- **Use experimental upgrade flag** for v3 → v4 migration

### Script Location

The working script is located at:
```
scripts/upgrade-open-notebook-with-make.sh
```

### Usage

```bash
cd /home/ravik/src_git/project_glasswing/scripts
sudo bash upgrade-open-notebook-with-make.sh
```

### Expected Outcome

- ✅ SurrealDB upgraded from v2 to v4
- ✅ All data preserved and accessible
- ✅ Open Notebook service healthy
- ✅ Two exports created for safety (`export-v2.surql` and `export-v3.surql`)

### Troubleshooting

#### Permission Denied Errors
If you encounter permission errors when running database operations:
```bash
VOLUME_PATH=$(docker volume inspect glasswing-notebook-surreal-data --format '{{.Mountpoint}}')
sudo chown -R 65532:65532 "$VOLUME_PATH"
sudo chmod -R 755 "$VOLUME_PATH"
```

#### Missing Secrets Errors
If you see "required variable is missing a value" errors:
- Use `make up STACK=open-notebook` instead of `docker compose` directly
- This ensures Infisical secrets are properly injected

#### Database Version Mismatch Errors
If you see "Expected: X, Actual: Y" errors:
- Ensure you're following the correct migration path (v2 → v3 → v4)
- Don't skip versions
- Use export/import method for major version upgrades

### Backup Locations

After successful migration, backups are available at:
- `/mydata/export-v2.surql` - Original v2 data
- `/mydata/export-v3.surql` - Intermediate v3 data

### Rollback Procedure

If needed, rollback to v2:
1. Stop containers: `make down STACK=open-notebook`
2. Remove current database: `sudo rm -rf /var/lib/docker/volumes/glasswing-notebook-surreal-data/_data/mydatabase.db`
3. Restore compose file: `git checkout stacks/open-notebook/compose.yaml`
4. Start v2: `make up STACK=open-notebook`
5. Import v2 backup: `docker exec glasswing-open-notebook-surrealdb-1 /surreal import --namespace glasswing --database notebook --username root --password '<password>' /mydata/export-v2.surql`

### Date Completed

**2026-12-08** - Successfully upgraded Open Notebook from SurrealDB v2 to v4

### Service Access

- **Open Notebook UI**: http://192.168.68.62:8502
- **Open Notebook API**: http://192.168.68.62:5055
- **SurrealDB**: Running healthy on v4