#!/usr/bin/env bash
# reconcile-uncensored-art.sh — boot/stop the uncensored_art stack as a unit.
#
# Usage:
#   reconcile-uncensored-art.sh up      Start the whole stack (orchestrator + images).
#   reconcile-uncensored-art.sh down    Stop the whole stack (free VRAM).
#   reconcile-uncensored-art.sh status  Show container states + health.
#
# This stack is NOT a NInfer model and is not routed through the LLM gateway. It is
# triggered from OpenCode when the `uncensored-art` model is selected (via the
# ninfer-autoswitch plugin) and torn down when any other model is selected.
#
# Exclusivity: the RTX 4090 fits one resident workload. When this stack is up,
# the NInfer containers must be stopped (and vice versa). This script does NOT
# stop NInfer containers itself — the caller (the autoswitch plugin / Makefile)
# is responsible for that ordering. It only manages the uncensored-art stack.

set -Eeuo pipefail
umask 077

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COMPOSE_FILE="$ROOT/stacks/uncensored-art/compose.yaml"

# LAN IP resolution: make CLI > shell env > bootstrap file (same order as Makefile).
HOST_IP="${GLASSWING_HOST_IP:-}"
if [[ -z "$HOST_IP" ]]; then
  HOST_IP="$(sed -n 's/^GLASSWING_HOST_IP=//p;s/^HOST_IP=//p' "$ROOT/stacks/infisical/.env" 2>/dev/null | head -n1 | tr -d '"')"
fi
[[ -n "$HOST_IP" ]] || { echo "[FAIL] GLASSWING_HOST_IP not resolvable" >&2; exit 1; }

ORCH_PORT="${UNCENSORED_ART_ORCH_PORT:-18086}"
IMG_PORT="${UNCENSORED_ART_IMG_PORT:-18087}"

ACTION="${1:-status}"

container_state() {
  local raw state
  if ! raw="$(docker inspect --format '{{.State.Status}}' "$1" 2>/dev/null)"; then
    echo "missing"
    return
  fi
  state="$(printf '%s' "$raw" | tr -d '[:space:]')"
  [[ -z "$state" ]] && echo "missing" || echo "$state"
}

probe_health() {
  curl -fsS --max-time 3 "$1" >/dev/null 2>&1
}

wait_for_health() {
  local url="$1" container="$2" elapsed=0 max="${3:-240}"
  echo "[INFO] Waiting for $container to become healthy at $url ..."
  while ! probe_health "$url"; do
    if (( elapsed >= max )); then
      echo "[FAIL] $container did not become healthy within ${max}s" >&2
      docker logs --tail 30 "$container" 2>&1 | tail -30 >&2 || true
      return 1
    fi
    sleep 3
    (( elapsed += 3 )) || true
  done
  echo "[PASS] $container healthy at $url"
}

compose() {
  # This stack needs no secrets (both services are unauthenticated local
  # endpoints), so run docker compose directly.
  docker compose -f "$COMPOSE_FILE" "$@"
}

case "$ACTION" in
  up)
    echo "[INFO] Starting uncensored-art stack (orchestrator + images)..."
    compose up -d
    # Orchestrator (llama.cpp) exposes /health. The image engine (sd-server) has
    # no /health endpoint; /v1/models returns 200 once the HTTP server is
    # listening (empty data array until a model is loaded), so it is the
    # readiness probe for the images service.
    wait_for_health "http://${HOST_IP}:${ORCH_PORT}/health" glasswing-uncensored-art-orchestrator 300
    wait_for_health "http://${HOST_IP}:${IMG_PORT}/v1/models" glasswing-uncensored-art-images 180
    echo "[PASS] uncensored-art stack up (orchestrator :${ORCH_PORT}, images :${IMG_PORT})"
    ;;
  down)
    echo "[INFO] Stopping uncensored-art stack..."
    compose down
    echo "[PASS] uncensored-art stack stopped (VRAM freed)"
    ;;
  status)
    for c in glasswing-uncensored-art-orchestrator glasswing-uncensored-art-images; do
      printf "%-40s %s\n" "$c" "$(container_state "$c")"
    done
    for pair in "orchestrator:$ORCH_PORT:/health" "images:$IMG_PORT:/v1/models"; do
      c="${pair%%:*}"; rest="${pair#*:}"; p="${rest%%:*}"; path="${rest#*:}"
      if probe_health "http://${HOST_IP}:${p}${path}"; then
        printf "  %-12s :%s  UP\n" "$c" "$p"
      else
        printf "  %-12s :%s  down\n" "$c" "$p"
      fi
    done
    ;;
  *)
    echo "Usage: $0 up|down|status" >&2
    exit 2
    ;;
esac
