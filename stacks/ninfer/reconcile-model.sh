#!/usr/bin/env bash
# reconcile-model.sh — single arbitration point for NInfer model switching.
#
# Usage:
#   reconcile-model.sh <model-id>     Switch to the given model.
#   reconcile-model.sh --status       Show which NInfer container is up + health.
#
# Model IDs:
#   qwen3.8-27b        -> glasswing-ninfer         (27B service,     port 18080)
#   qwen3.6-27b        -> glasswing-ninfer         (27B service,     port 18080)
#   qwen4-35b-a3b      -> glasswing-ninfer-qwen4   (qwen4 service,   port 18081)
#   qwen4-35b-a3b-ud   -> glasswing-ninfer-qwen4ud (qwen4ud service, port 18082)
#
# Behavior (switch):
#   1. Resolve the NInfer API key (Infisical /ninfer, or the LiteLLM container
#      env as a fallback). Used only for the /v1/models availability probe.
#   2. If the target is healthy, the requested model is listed by /v1/models,
#      AND no other NInfer container is running -> no-op (already in desired
#      state). This is the critical guard: /health reports router health, not
#      model load state, so a cross-service switch (qwen4 up, request 27B)
#      must NOT no-op just because the 27B router answers /health.
#   3. Otherwise: stop every other NInfer container (exclusivity), (re)start
#      the target (profile-gated services need --profile), wait for /health,
#      then verify the requested model is actually served (poll /v1/models).
#   4. Verify exactly one NInfer container is running.
#
# The script is idempotent and safe to call repeatedly. It is invoked by:
#   - make ninfer-model MODEL=<id>
#   - the global OpenCode plugin (~/.config/opencode/plugins/ninfer-autoswitch.ts)
#
# Never run more than one glasswing-ninfer* container at the same time: the
# RTX 4090 has room for one resident model.

set -Eeuo pipefail
umask 077

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COMPOSE_FILE="$ROOT/stacks/ninfer/compose.yaml"
SECRETS_FILE="$ROOT/stacks/ninfer/secrets.list"
INFISICAL_PATH="/ninfer"

# LAN IP resolution: make CLI > shell env > bootstrap file (same order as Makefile).
HOST_IP="${GLASSWING_HOST_IP:-}"
if [[ -z "$HOST_IP" ]]; then
  HOST_IP="$(sed -n 's/^GLASSWING_HOST_IP=//p;s/^HOST_IP=//p' "$ROOT/stacks/infisical/.env" 2>/dev/null | head -n1 | tr -d '"')"
fi
[[ -n "$HOST_IP" ]] || { echo "[FAIL] GLASSWING_HOST_IP not resolvable" >&2; exit 1; }

# Ports (match .env.example defaults).
PORT_27B="${NINFER_PORT:-18080}"
PORT_QWEN4="${NINFER_QWEN4_PORT:-18081}"
PORT_QWEN4UD="${NINFER_QWEN4UD_PORT:-18082}"
PORT_INKLING2="${NINFER_INKLING2_PORT:-18083}"
PORT_QWEN4GSQ="${NINFER_QWEN4GSQ_PORT:-18084}"
PORT_QWEN38UNCENSORED="${NINFER_QWEN38UNCENSORED_PORT:-18085}"

# Every NInfer container, in a fixed order. Exclusivity means exactly one of
# these is running at any time.
ALL_CONTAINERS=(glasswing-ninfer glasswing-ninfer-qwen4 glasswing-ninfer-qwen4ud glasswing-ninfer-inkling2 glasswing-ninfer-qwen4gsq glasswing-ninfer-qwen38uncensored)

# Probe timeouts (seconds). Unreachable = treat as down.
PROBE_TIMEOUT=3
# Max seconds to wait for the target to become healthy after start.
# qwen4 cold start is ~100s; 27B is faster. 180s covers both with headroom.
HEALTH_WAIT=180
# Max seconds to wait for the requested model to appear in /v1/models after
# the router is healthy (model load / resume from suspend).
MODEL_WAIT=120

MODEL_ID="${1:-}"

container_state() {
  # Returns the docker state of a container: running, exited, or missing.
  #
  # `docker inspect --format` prints a bare newline to stdout when the object
  # does not exist (even with stderr silenced), so the old
  # `... || echo "missing"` produced "\nmissing". That never matched the
  # `missing)` case in the reconcile switch below, so `make ninfer-model`
  # silently skipped container creation for any brand-new service. Normalise
  # whitespace and treat empty output as missing.
  local raw state
  if ! raw="$(docker inspect --format '{{.State.Status}}' "$1" 2>/dev/null)"; then
    echo "missing"
    return
  fi
  state="$(printf '%s' "$raw" | tr -d '[:space:]')"
  if [[ -z "$state" ]]; then
    echo "missing"
  else
    echo "$state"
  fi
}

# --- Resolve the NInfer API key (for /v1/models auth) ----------------------
# Primary: Infisical /ninfer via with-infisical.sh (prints KEY=VALUE lines).
# Fallback: the LiteLLM container env (it carries NINFER_API_KEY).
resolve_api_key() {
  # with-infisical.sh prints its [INFO]/[PASS] log lines to stdout, so we
  # capture all output and extract the NINFER_API_KEY= line (the last line).
  local out keyline
  if out="$("$ROOT/scripts/with-infisical.sh" "$INFISICAL_PATH" "$SECRETS_FILE" -- \
      sh -c 'printf "NINFER_API_KEY=%s\n" "${NINFER_API_KEY:-}"' 2>/dev/null)"; then
    keyline="$(printf '%s\n' "$out" | grep '^NINFER_API_KEY=' | tail -n1 || true)"
    local key="${keyline#NINFER_API_KEY=}"
    if [[ -n "$key" ]]; then
      printf '%s' "$key"
      return 0
    fi
  fi
  # Fallback: read from the LiteLLM container environment.
  docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' glasswing-litellm 2>/dev/null \
    | grep '^NINFER_API_KEY=' | head -n1 | cut -d= -f2- || true
}

API_KEY="$(resolve_api_key || true)"

probe_health() {
  # Returns 0 if the router at $1 (full URL) answers /health.
  curl -fsS --max-time "$PROBE_TIMEOUT" "$1" >/dev/null 2>&1
}

model_is_served() {
  # $1 = base URL (http://IP:PORT), $2 = model id.
  # Returns 0 if the model appears in /v1/models. Requires API_KEY.
  [[ -n "$API_KEY" ]] || return 1
  curl -fsS --max-time "$PROBE_TIMEOUT" \
    -H "Authorization: Bearer $API_KEY" \
    "$1/v1/models" 2>/dev/null \
    | grep -q "\"id\":\"$2\"" 2>/dev/null
}

wait_for_health() {
  # $1 = full /health URL, $2 = container name (for logs on failure).
  local url="$1" container="$2" elapsed=0
  echo "[INFO] Waiting for $container to become healthy at $url ..."
  while ! probe_health "$url"; do
    if (( elapsed >= HEALTH_WAIT )); then
      echo "[FAIL] $container did not become healthy within ${HEALTH_WAIT}s" >&2
      docker logs --tail 30 "$container" 2>&1 | tail -30 >&2 || true
      return 1
    fi
    sleep 3
    (( elapsed += 3 )) || true
  done
  echo "[PASS] $container healthy at $url"
}

wait_for_model() {
  # $1 = base URL, $2 = model id, $3 = container name.
  # Polls /v1/models until the model is listed (covers load / resume-from-suspend).
  local base="$1" model="$2" container="$3" elapsed=0
  if model_is_served "$base" "$model"; then
    echo "[PASS] Model $model is served by $container"
    return 0
  fi
  echo "[INFO] Waiting for model $model to be served by $container ..."
  while ! model_is_served "$base" "$model"; do
    if (( elapsed >= MODEL_WAIT )); then
      echo "[FAIL] Model $model not served by $container within ${MODEL_WAIT}s" >&2
      docker logs --tail 30 "$container" 2>&1 | tail -30 >&2 || true
      return 1
    fi
    sleep 3
    (( elapsed += 3 )) || true
  done
  echo "[PASS] Model $model is served by $container"
}

# --- --status mode ----------------------------------------------------------
if [[ "$MODEL_ID" == "--status" ]]; then
  for c in "${ALL_CONTAINERS[@]}"; do
    printf "%-28s %s\n" "$c" "$(container_state "$c")"
  done
  for pair in "glasswing-ninfer:$PORT_27B" "glasswing-ninfer-qwen4:$PORT_QWEN4" "glasswing-ninfer-qwen4ud:$PORT_QWEN4UD" "glasswing-ninfer-inkling2:$PORT_INKLING2" "glasswing-ninfer-qwen4gsq:$PORT_QWEN4GSQ" "glasswing-ninfer-qwen38uncensored:$PORT_QWEN38UNCENSORED"; do
    c="${pair%%:*}"; p="${pair##*:}"
    if probe_health "http://${HOST_IP}:${p}/health"; then
      printf "  health :%s  UP\n" "$p"
    else
      printf "  health :%s  down\n" "$p"
    fi
  done
  exit 0
fi

[[ -n "$MODEL_ID" ]] || { echo "Usage: $0 <model-id> | --status" >&2; exit 2; }

# Map model ID -> target container, service, port, profile.
case "$MODEL_ID" in
  qwen3.8-27b|qwen3.6-27b)
    TARGET_CONTAINER="glasswing-ninfer"
    TARGET_PORT="$PORT_27B"
    TARGET_SERVICE="ninfer"
    PROFILE=""
    ;;
  qwen4-35b-a3b)
    TARGET_CONTAINER="glasswing-ninfer-qwen4"
    TARGET_PORT="$PORT_QWEN4"
    TARGET_SERVICE="ninfer-qwen4"
    PROFILE="qwen4"
    ;;
  qwen4-35b-a3b-ud)
    TARGET_CONTAINER="glasswing-ninfer-qwen4ud"
    TARGET_PORT="$PORT_QWEN4UD"
    TARGET_SERVICE="ninfer-qwen4ud"
    PROFILE="qwen4ud"
    ;;
  inkling-2-mini)
    TARGET_CONTAINER="glasswing-ninfer-inkling2"
    TARGET_PORT="$PORT_INKLING2"
    TARGET_SERVICE="ninfer-inkling2"
    PROFILE="inkling2"
    ;;
  qwen4-35b-a3b-gsq)
    TARGET_CONTAINER="glasswing-ninfer-qwen4gsq"
    TARGET_PORT="$PORT_QWEN4GSQ"
    TARGET_SERVICE="ninfer-qwen4gsq"
    PROFILE="qwen4gsq"
    ;;
  qwen3.8-27b-uncensored)
    TARGET_CONTAINER="glasswing-ninfer-qwen38uncensored"
    TARGET_PORT="$PORT_QWEN38UNCENSORED"
    TARGET_SERVICE="ninfer-qwen38uncensored"
    PROFILE="qwen38uncensored"
    ;;
  *)
    echo "[FAIL] Unknown model ID: $MODEL_ID (expected qwen3.8-27b, qwen3.6-27b, qwen4-35b-a3b, qwen4-35b-a3b-ud, inkling-2-mini, qwen4-35b-a3b-gsq, qwen3.8-27b-uncensored)" >&2
    exit 2
    ;;
esac

# Every container other than the target.
OTHER_CONTAINERS=()
for c in "${ALL_CONTAINERS[@]}"; do
  [[ "$c" == "$TARGET_CONTAINER" ]] || OTHER_CONTAINERS+=("$c")
done

# stop_others — stop every non-target NInfer container (exclusivity).
stop_others() {
  local c
  for c in "${OTHER_CONTAINERS[@]}"; do
    if [[ "$(container_state "$c")" == "running" ]]; then
      echo "[INFO] Stopping $c (state: running)..."
      docker stop -t 30 "$c" >/dev/null
      for _ in $(seq 1 15); do
        [[ "$(container_state "$c")" == "running" ]] || break
        sleep 2
      done
      echo "[OK] $c stopped"
    else
      echo "[OK] $c not running (state: $(container_state "$c"))"
    fi
  done
}

# running_others — count of non-target containers currently running.
running_others() {
  local c n=0
  for c in "${OTHER_CONTAINERS[@]}"; do
    [[ "$(container_state "$c")" == "running" ]] && (( n += 1 )) || true
  done
  echo "$n"
}

HEALTH_URL="http://${HOST_IP}:${TARGET_PORT}/health"
BASE_URL="http://${HOST_IP}:${TARGET_PORT}"

# --- Step 1: no-op check ----------------------------------------------------
# Desired state: target healthy + requested model served + no other NInfer
# container running. All three must hold; otherwise we reconcile.
TARGET_STATE="$(container_state "$TARGET_CONTAINER")"
OTHERS_RUNNING="$(running_others)"
TARGET_HEALTHY=0
probe_health "$HEALTH_URL" && TARGET_HEALTHY=1 || true

if (( TARGET_HEALTHY )) && (( OTHERS_RUNNING == 0 )) && model_is_served "$BASE_URL" "$MODEL_ID"; then
  echo "[OK] $TARGET_CONTAINER healthy and serving $MODEL_ID (no-op)"
  exit 0
fi

if (( TARGET_HEALTHY )) && (( OTHERS_RUNNING > 0 )); then
  # Cross-service switch: target router is up (or warming) but another
  # container is also running. Stop the others first (exclusivity), then
  # ensure the target is serving the requested model.
  echo "[INFO] Cross-service switch: $OTHERS_RUNNING other container(s) up..."
  stop_others
  # Target is already running; just verify it serves the model (it may need to
  # resume from suspend or finish loading). If it does not, restart it below.
  if model_is_served "$BASE_URL" "$MODEL_ID"; then
    wait_for_model "$BASE_URL" "$MODEL_ID" "$TARGET_CONTAINER" || true
    echo "[PASS] Reconciled to $MODEL_ID ($TARGET_CONTAINER on :$TARGET_PORT); exactly one NInfer container running"
    exit 0
  fi
  echo "[INFO] Target not serving $MODEL_ID; restarting to load it..."
  PROFILE_ARGS=()
  [[ -n "$PROFILE" ]] && PROFILE_ARGS=(--profile "$PROFILE")
  "$ROOT/scripts/with-infisical.sh" "$INFISICAL_PATH" "$SECRETS_FILE" -- \
    docker compose -f "$COMPOSE_FILE" ${PROFILE_ARGS[@]+"${PROFILE_ARGS[@]}"} restart "$TARGET_SERVICE"
  wait_for_health "$HEALTH_URL" "$TARGET_CONTAINER"
  wait_for_model "$BASE_URL" "$MODEL_ID" "$TARGET_CONTAINER"
  echo "[PASS] Reconciled to $MODEL_ID ($TARGET_CONTAINER on :$TARGET_PORT); exactly one NInfer container running"
  exit 0
fi

echo "[INFO] Target $TARGET_CONTAINER not ready (state: $TARGET_STATE, healthy: $TARGET_HEALTHY); reconciling..."

# --- Step 2: stop every other container (exclusivity) -----------------------
stop_others

# --- Step 3: (re)start the target container ---------------------------------
TARGET_STATE="$(container_state "$TARGET_CONTAINER")"
PROFILE_ARGS=()
[[ -n "$PROFILE" ]] && PROFILE_ARGS=(--profile "$PROFILE")

case "$TARGET_STATE" in
  running)
    # Up but not serving the model (wedged, or post-restart race). Restart.
    echo "[INFO] $TARGET_CONTAINER is running but not serving $MODEL_ID; restarting..."
    "$ROOT/scripts/with-infisical.sh" "$INFISICAL_PATH" "$SECRETS_FILE" -- \
      docker compose -f "$COMPOSE_FILE" ${PROFILE_ARGS[@]+"${PROFILE_ARGS[@]}"} restart "$TARGET_SERVICE"
    ;;
  exited)
    echo "[INFO] Starting $TARGET_CONTAINER (state: exited)..."
    "$ROOT/scripts/with-infisical.sh" "$INFISICAL_PATH" "$SECRETS_FILE" -- \
      docker compose -f "$COMPOSE_FILE" ${PROFILE_ARGS[@]+"${PROFILE_ARGS[@]}"} start "$TARGET_SERVICE"
    ;;
  missing)
    echo "[INFO] Creating and starting $TARGET_CONTAINER (state: missing)..."
    "$ROOT/scripts/with-infisical.sh" "$INFISICAL_PATH" "$SECRETS_FILE" -- \
      docker compose -f "$COMPOSE_FILE" ${PROFILE_ARGS[@]+"${PROFILE_ARGS[@]}"} up -d "$TARGET_SERVICE"
    ;;
esac

# --- Step 4: wait for health, then for the model ----------------------------
wait_for_health "$HEALTH_URL" "$TARGET_CONTAINER"
wait_for_model "$BASE_URL" "$MODEL_ID" "$TARGET_CONTAINER"

# --- Step 5: verify exclusivity ---------------------------------------------
RUNNING_COUNT=0
for c in "${ALL_CONTAINERS[@]}"; do
  if [[ "$(container_state "$c")" == "running" ]]; then
    (( RUNNING_COUNT += 1 )) || true
  fi
done

if (( RUNNING_COUNT != 1 )); then
  echo "[FAIL] Exclusivity violation: $RUNNING_COUNT NInfer containers running (expected 1)" >&2
  docker ps --filter "name=glasswing-ninfer" --format 'table {{.Names}}\t{{.Status}}' >&2
  exit 1
fi

echo "[PASS] Reconciled to $MODEL_ID ($TARGET_CONTAINER on :$TARGET_PORT); exactly one NInfer container running"
