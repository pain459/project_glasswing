#!/usr/bin/env bash
# GPU status: NInfer owns the RTX 4090.
#
# ComfyUI (the former GPU co-tenant) was removed, so there is no arbitration
# left to perform. This script now only reports who owns the GPU and how much
# VRAM is free.
#
# Usage:
#   scripts/gpu-mode.sh status   # show GPU + NInfer status
#
# Called by:
#   make gpu-status  →  scripts/gpu-mode.sh status
#   make gpu-ninfer  →  scripts/gpu-mode.sh status (NInfer is the only GPU user)

set -euo pipefail

NINFER_CONTAINER="glasswing-ninfer-qwen4gsq3xxsunc"

log()  { echo "[gpu-mode] $*"; }
err()  { echo "[gpu-mode] ERROR: $*" >&2; }
die()  { err "$@"; exit 1; }

container_state() {
  local state
  state=$(docker inspect "$1" --format='{{.State.Status}}' 2>/dev/null || true)
  echo "${state:-missing}"
}

gpu_free_mb() {
  nvidia-smi --query-gpu=memory.free --format=csv,noheader,nounits 2>/dev/null | head -1
}

mode_status() {
  echo "=== GPU Status ==="
  nvidia-smi --query-gpu=name,memory.total,memory.used,memory.free --format=csv,noheader 2>/dev/null || \
    echo "  (nvidia-smi not available)"
  echo ""

  echo "=== NInfer Status ==="
  local state
  state=$(container_state "$NINFER_CONTAINER")
  if [[ "$state" == "running" ]]; then
    local health
    health=$(docker inspect "$NINFER_CONTAINER" --format='{{.State.Health.Status}}' 2>/dev/null || echo "unknown")
    echo "  $NINFER_CONTAINER: running (health: $health)"
  else
    echo "  $NINFER_CONTAINER: $state"
  fi

  echo ""
  local free_mb
  free_mb=$(gpu_free_mb)
  if [ -n "${free_mb}" ]; then
    echo "  GPU free:  ${free_mb} MiB"
  fi
}

case "${1:-status}" in
    status)
        mode_status
        ;;
    *)
        echo "Usage: $0 {status}" >&2
        exit 1
        ;;
esac
