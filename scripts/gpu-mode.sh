#!/usr/bin/env bash
# GPU arbitration: ComfyUI and NInfer share the RTX 4090.
#
# Usage:
#   scripts/gpu-mode.sh comfyui        # suspend NInfer models, free the GPU for ComfyUI
#   scripts/gpu-mode.sh ninfer          # evict ComfyUI, ensure NInfer is serving
#   scripts/gpu-mode.sh evict-comfyui  # stop ComfyUI only
#   scripts/gpu-mode.sh status         # show who owns the GPU
#
# Called by:
#   make gpu-comfyui  →  scripts/gpu-mode.sh comfyui
#   make gpu-ninfer   →  scripts/gpu-mode.sh ninfer
#   make gpu-status   →  scripts/gpu-mode.sh status
#   comfyui pre-up.sh →  scripts/gpu-mode.sh evict-comfyui
#
# Design:
#   - NInfer owns the GPU natively: models are suspended/resumed in place
#     (sleep-idle-seconds=300, model-suspend=true). No container restarts.
#   - For ComfyUI, the NInfer container is stopped so the driver can
#     reclaim the full VRAM. NInfer restarts cleanly (models reload from
#     the host cache; see stacks/ninfer/).
#   - ComfyUI has no /free endpoint that works mid-prompt. We stop the
#     container to guarantee GPU release.
#   - The queue guard on the ninfer path prevents evicting ComfyUI while
#     a prompt is in flight (unless FORCE=1).

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Docker publishes these ports on the LAN IP, not on loopback.
HOST_IP="${GLASSWING_HOST_IP:-$(sed -n 's/^GLASSWING_HOST_IP=//p;s/^HOST_IP=//p' "$(dirname "${BASH_SOURCE[0]}")/../stacks/infisical/.env" 2>/dev/null | head -n1 | tr -d '"')}"
HOST_IP="${HOST_IP:-192.168.68.62}"
NINFER_CONTAINER="glasswing-ninfer"
NINFER_HOST="${HOST_IP}:18080"
COMFYUI_CONTAINER="glasswing-comfyui"
COMFYUI_HOST="${HOST_IP}:3042"

log()  { echo "[gpu-mode] $*"; }
err()  { echo "[gpu-mode] ERROR: $*" >&2; }
die()  { err "$@"; exit 1; }

# --- Helpers -----------------------------------------------------------------

container_state() {
  local state
  state=$(docker inspect "$1" --format='{{.State.Status}}' 2>/dev/null || true)
  echo "${state:-missing}"
}

stop_container() {
  local container="$1" reason="$2" state
  state=$(container_state "$container")
  case "$state" in
    missing|exited|stopped|dead)
      ;;
    *)
      log "  Stopping $container ($state, $reason)..."
      docker stop "$container" >/dev/null 2>&1 || true
      ;;
  esac
}

gpu_free_mb() {
  nvidia-smi --query-gpu=memory.free --format=csv,noheader,nounits 2>/dev/null | head -1
}

comfyui_running() {
  docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "${COMFYUI_CONTAINER}"
}

comfyui_healthy() {
  curl -sf "http://${COMFYUI_HOST}/system_stats" >/dev/null 2>&1
}

# --- comfyui mode: stop NInfer ------------------------------------------------

mode_comfyui() {
  log "Stopping NInfer before handing the GPU to ComfyUI..."

  # NInfer suspends models natively, but a suspended model still holds
  # weights in VRAM. Stop the container so ComfyUI gets the full card.
  stop_container "$NINFER_CONTAINER" "handing GPU to ComfyUI"

  # Give the driver a moment to reclaim the freed VRAM.
  local free_mb="" waited=0
  while (( waited < 30 )); do
    free_mb=$(gpu_free_mb)
    if [[ -z "$free_mb" ]] || (( free_mb >= 20000 )); then
      break
    fi
    sleep 2
    waited=$(( waited + 2 ))
  done

  if [ -n "${free_mb}" ] && [ "${free_mb}" -lt 20000 ]; then
    log "WARNING: GPU still has ${free_mb} MiB free (expected >20000 MiB)."
    log "  The GPU may still be releasing memory. ComfyUI may OOM on first load."
  else
    log "GPU is free (${free_mb:-unknown} MiB available)."
  fi

  log "Done. GPU is ready for ComfyUI."
}

# --- ninfer mode: evict ComfyUI ----------------------------------------------

# Stop ComfyUI only. NInfer resumes its models natively on the next request
# (sleep-idle-seconds=300); if the container was stopped for ComfyUI,
# `make up STACK=ninfer` restarts it.
evict_comfyui() {
  if ! comfyui_running; then
    log "ComfyUI is not running. GPU is free for NInfer."
    return 0
  fi

  # Queue guard: refuse to evict ComfyUI if a prompt is in flight.
  if comfyui_healthy; then
    local queue_len
    queue_len=$(curl -sf "http://${COMFYUI_HOST}/queue" 2>/dev/null | \
                python3 -c "import sys,json; d=json.load(sys.stdin); print(len(d.get('queue_running',[])) + len(d.get('queue_pending',[])))" 2>/dev/null || echo "0")
    if [ "${queue_len}" -gt 0 ] && [ "${FORCE:-0}" != "1" ]; then
      die "ComfyUI has ${queue_len} prompt(s) in the queue. Refusing to evict. Use FORCE=1 to override."
    fi
    if [ "${queue_len}" -gt 0 ]; then
      log "WARNING: ComfyUI has ${queue_len} prompt(s) in the queue. Forcing eviction (FORCE=1)."
    fi
  fi

  log "Stopping ${COMFYUI_CONTAINER}..."
  docker stop "${COMFYUI_CONTAINER}" >/dev/null 2>&1 || true

  local free_mb
  free_mb=$(gpu_free_mb)
  log "GPU is free (${free_mb:-unknown} MiB available). Ready for NInfer."
}

mode_ninfer() {
  evict_comfyui

  # Ensure NInfer is serving. It resumes suspended models natively on the
  # first request; if the container is stopped (e.g. after a ComfyUI
  # session), restart it.
  case "$(container_state "$NINFER_CONTAINER")" in
    running)
      log "NInfer container is running (models resume natively on demand)."
      ;;
    *)
      log "Starting NInfer container..."
      docker start "$NINFER_CONTAINER" >/dev/null 2>&1 || \
        die "Could not start $NINFER_CONTAINER. Run: make up STACK=ninfer"
      ;;
  esac
}

# --- status ------------------------------------------------------------------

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
  echo "=== ComfyUI Status ==="
  if comfyui_running; then
    if comfyui_healthy; then
      echo "  ComfyUI:   RUNNING (healthy)"
    else
      echo "  ComfyUI:   RUNNING (not healthy)"
    fi
  else
    echo "  ComfyUI:   stopped"
  fi

  echo ""
  local free_mb
  free_mb=$(gpu_free_mb)
  if [ -n "${free_mb}" ]; then
    echo "  GPU free:  ${free_mb} MiB"
  fi
}

# --- Main --------------------------------------------------------------------

case "${1:-}" in
    comfyui)
        mode_comfyui
        ;;
    ninfer)
        mode_ninfer
        ;;
    evict-comfyui)
        evict_comfyui
        ;;
    status)
        mode_status
        ;;
    *)
        echo "Usage: $0 {comfyui|ninfer|evict-comfyui|status}" >&2
        exit 1
        ;;
esac
