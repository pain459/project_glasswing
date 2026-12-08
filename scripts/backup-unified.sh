#!/usr/bin/env bash
set -Eeuo pipefail

# Glasswing unified backup script
# Supports full, incremental, and service-specific backups

REPO_ROOT="/home/ravik/src_git/project_glasswing"
BACKUP_MOUNT="/mnt/cold"
EXPECTED_UUID="9070ff10-5016-4b6f-a148-b5ed1ad61ae6"

export RESTIC_REPOSITORY="/mnt/cold/glasswing-backups/restic"
export RESTIC_PASSWORD_FILE="/etc/glasswing/backup/restic-password"

# Parse arguments
BACKUP_TYPE="${1:-full}"
SERVICE="${2:-}"

# Validate backup type
case "$BACKUP_TYPE" in
  full|incremental|service)
    ;;
  *)
    echo "[FAIL] Invalid backup type: $BACKUP_TYPE"
    echo "Usage: $0 [full|incremental|service] [service-name]"
    exit 1
  ;;
esac

# Validate service name for service backups
if [ "$BACKUP_TYPE" = "service" ] && [ -z "$SERVICE" ]; then
  echo "[FAIL] Service name required for service backup"
  echo "Usage: $0 service <service-name>"
  exit 1
fi

# Check prerequisites
[[ $EUID -eq 0 ]] || {
  echo "[FAIL] Run backup as root"
  exit 1
}

# Prevent simultaneous backup jobs
exec 9>/run/glasswing-backup.lock
flock -n 9 || {
  echo "[FAIL] Another Glasswing backup is running"
  exit 1
}

# Fail closed when the destination is not mounted
ACTUAL_UUID="$(
  findmnt -rn --mountpoint "$BACKUP_MOUNT" -o UUID
)"

[[ "$ACTUAL_UUID" == "$EXPECTED_UUID" ]] || {
  echo "[FAIL] Wrong or missing COLD filesystem"
  exit 1
}

[[ -f "$RESTIC_PASSWORD_FILE" ]] || {
  echo "[FAIL] Restic password file missing"
  exit 1
}

[[ -d "$RESTIC_REPOSITORY" ]] || {
  echo "[FAIL] Restic repository missing"
  exit 1
}

[[ -d "$REPO_ROOT" ]] || {
  echo "[FAIL] Glasswing repository missing"
  exit 1
}

command -v docker >/dev/null
command -v restic >/dev/null

restic cat config >/dev/null

# Service-specific backup function
backup_service() {
  local service="$1"
  
  echo "[INFO] Creating service-specific backup for: $service"
  
  # Check if service exists
  if ! docker ps --format '{{.Names}}' | grep -q "glasswing-$service"; then
    echo "[FAIL] Service not running: glasswing-$service"
    exit 1
  fi
  
  case "$service" in
    open-notebook)
      echo "[INFO] Exporting SurrealDB data..."
      docker exec "glasswing-open-notebook-surrealdb-1" /surreal export \
        --namespace open_notebook \
        --database open_notebook \
        --username root \
        --password "$(docker exec glasswing-open-notebook-surrealdb-1 printenv SURREAL_PASSWORD)" \
        /mydata/pre-upgrade-backup.surql
      
      BACKUP_SIZE=$(docker exec "glasswing-open-notebook-surrealdb-1" stat -c%s /mydata/pre-upgrade-backup.surql 2>/dev/null || echo "0")
      if [ "$BACKUP_SIZE" -lt 1000 ]; then
        echo "[WARN] Backup is very small (${BACKUP_SIZE} bytes)"
      else
        echo "[PASS] SurrealDB backup created (${BACKUP_SIZE} bytes)"
      fi
      
      # Copy backup out
      docker cp "glasswing-open-notebook-surrealdb-1:/mydata/pre-upgrade-backup.surql" "/tmp/open-notebook-backup-$(date +%Y%m%d-%H%M%S).surql"
      ;;
    
    postgres)
      echo "[INFO] Dumping PostgreSQL..."
      docker exec "glasswing-postgres" pg_dumpall -U postgres > "/tmp/postgres-backup-$(date +%Y%m%d-%H%M%S).sql"
      BACKUP_SIZE=$(stat -c%s "/tmp/postgres-backup-$(date +%Y%m%d-%H%M%S).sql" 2>/dev/null || echo "0")
      echo "[PASS] PostgreSQL backup created (${BACKUP_SIZE} bytes)"
      ;;
    
    redis)
      echo "[INFO] Triggering Redis save..."
      docker exec "glasswing-redis" redis-cli BGSAVE
      sleep 2
      docker cp "glasswing-redis:/data/dump.rdb" "/tmp/redis-backup-$(date +%Y%m%d-%H%M%S).rdb"
      BACKUP_SIZE=$(stat -c%s "/tmp/redis-backup-$(date +%Y%m%d-%H%M%S).rdb" 2>/dev/null || echo "0")
      echo "[PASS] Redis backup created (${BACKUP_SIZE} bytes)"
      ;;
    
    *)
      echo "[WARN] No specific backup procedure for $service"
      echo "[INFO] Using generic volume backup..."
      ;;
  esac
  
  # Backup service volumes
  echo "[INFO] Backing up service volumes..."
  restic backup \
    --host pathfinder \
    --tag "service-$service" \
    --tag "$(date +%Y%m%d-%H%M%S)" \
    /var/lib/docker/volumes
}

# Full backup function
backup_full() {
  echo "[INFO] Creating full system backup..."
  
  # Capture the exact containers that were running
  mapfile -t RUNNING < <(
    docker ps --format '{{.Names}}' |
      grep '^glasswing-' || true
  )
  
  echo "[INFO] Running Glasswing containers: ${#RUNNING[@]}"
  
  RESTORE_REQUIRED=0
  
  restore_containers() {
    [[ "$RESTORE_REQUIRED" == 1 ]] || return 0
    
    echo "[INFO] Restoring previously running containers"
    
    # Start backing services first
    for name in "${RUNNING[@]}"; do
      if [[ "$name" =~ (postgres|redis|clickhouse|minio|surrealdb) ]]; then
        docker start "$name" || true
      fi
    done
    
    # Give databases a chance to initialize
    sleep 15
    
    # Start remaining application services
    for name in "${RUNNING[@]}"; do
      if [[ ! "$name" =~ (postgres|redis|clickhouse|minio|surrealdb) ]]; then
        docker start "$name" || true
      fi
    done
    
    RESTORE_REQUIRED=0
    echo "[INFO] Container restart attempted"
  }
  
  trap restore_containers EXIT
  
  # Stop applications before their databases
  RESTORE_REQUIRED=1
  
  for name in "${RUNNING[@]}"; do
    if [[ ! "$name" =~ (postgres|redis|clickhouse|minio|surrealdb) ]]; then
      echo "[STOP] $name"
      docker stop --timeout 90 "$name"
    fi
  done
  
  for name in "${RUNNING[@]}"; do
    if [[ "$name" =~ (postgres|redis|clickhouse|minio|surrealdb) ]]; then
      echo "[STOP] $name"
      docker stop --timeout 90 "$name"
    fi
  done
  
  echo "[INFO] Creating unified Restic snapshot"
  
  SOURCES=(
    "$REPO_ROOT"
    /var/lib/docker/volumes
  )
  
  for optional in \
    /etc/glasswing \
    /etc/docker \
    /etc/systemd/system \
    /etc/ssh/sshd_config \
    /etc/fstab; do
    [[ ! -e "$optional" ]] || SOURCES+=("$optional")
  done
  
  restic backup \
    --host pathfinder \
    --tag glasswing-full \
    --tag "$(date +%Y%m%d-%H%M%S)" \
    "${SOURCES[@]}"
  
  echo "[PASS] Restic snapshot completed"
  
  # EXIT trap restarts only the original running containers
}

# Incremental backup function
backup_incremental() {
  echo "[INFO] Creating incremental backup..."
  
  restic backup \
    --host pathfinder \
    --tag glasswing-incremental \
    --tag "$(date +%Y%m%d)" \
    /var/lib/docker/volumes \
    "$REPO_ROOT" \
    /etc/glasswing
  
  echo "[PASS] Incremental backup completed"
}

# Execute backup based on type
case "$BACKUP_TYPE" in
  full)
    backup_full
    ;;
  incremental)
    backup_incremental
    ;;
  service)
    backup_service "$SERVICE"
    ;;
esac

# Verify backup
echo "[INFO] Verifying backup..."
restic check

echo "[PASS] Backup completed and verified"
