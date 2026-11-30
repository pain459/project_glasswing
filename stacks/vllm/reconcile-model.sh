#!/usr/bin/env bash
# reconcile-model.sh — enforce "exactly one vLLM model running".
#
# The model that runs is the one OpenCode is configured to use
# (`.model` in ~/.config/opencode/opencode.json, provider prefix stripped).
# Every other registered model container is STOPPED, not slept: a slept model
# can still hold weights in VRAM, which is what starved the 27B into a
# torch.OutOfMemoryError and killed live OpenCode sessions.
#
# Two registry entries may serve the SAME model ID on the same port (a KV
# "variant": k8v4 vs 4-bit). OpenCode selects a served ID, not a variant, so a
# running variant satisfies the preference and is NOT swapped out. Naming a
# variant explicitly (`reconcile-model.sh qwen3.8-4bit`) still enforces that
# exact container.
#
# Invariants restored on every run:
#   - exactly one vLLM container is running, awake, and serving the target port
#   - ComfyUI is not resident (its idle CUDA context steals ~390 MiB and was
#     enough to starve the 27B into allocator OOMs)
#   - every registry container has `restart: "no"`, including profile-gated
#     containers that `compose up` never recreates after base.yaml changes
#
# Usage:
#   ./reconcile-model.sh                 # enforce the OpenCode preference
#   ./reconcile-model.sh <model>         # enforce an explicit model/variant
#   ./reconcile-model.sh --dry-run       # report, change nothing
#   ./reconcile-model.sh --status        # show running vs awake, change nothing
#
# Exit codes: 0 = invariant holds, 1 = could not establish it, 2 = usage.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REGISTRY="$SCRIPT_DIR/model-registry.yaml"
SWITCH="$SCRIPT_DIR/switch-model.sh"
GPU_MODE="$SCRIPT_DIR/../../scripts/gpu-mode.sh"
OPENCODE_CONFIG="${OPENCODE_CONFIG:-$HOME/.config/opencode/opencode.json}"
COMFYUI_CONTAINER="${COMFYUI_CONTAINER:-glasswing-comfyui}"

HOST_IP="${GLASSWING_HOST_IP:-$(sed -n 's/^GLASSWING_HOST_IP=//p;s/^HOST_IP=//p' "$SCRIPT_DIR/../infisical/.env" 2>/dev/null | head -n1 | tr -d '"')}"
HOST_IP="${HOST_IP:-192.168.68.62}"
BASE="http://${HOST_IP}"

DRY_RUN=0
STATUS_ONLY=0
FROM_OPENCODE=0
TARGET=""

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --status)  STATUS_ONLY=1 ;;
    -h|--help) sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "ERROR: unknown option $arg" >&2; exit 2 ;;
    *)  TARGET="$arg" ;;
  esac
done

[[ -f "$REGISTRY" ]] || { echo "ERROR: registry not found: $REGISTRY" >&2; exit 1; }
[[ -x "$SWITCH" ]]   || { echo "ERROR: switcher not found: $SWITCH" >&2; exit 1; }

# ── Parse the registry (same shape switch-model.sh uses) ────────────────
parse_registry() {
  local current_model="" container="" service="" profile="" port="" desc=""
  flush() {
    if [[ -n "$current_model" ]]; then
      printf '%s|%s|%s|%s|%s|%s\n' \
        "$current_model" "$container" "$service" "$profile" "$port" "$desc"
    fi
    return 0
  }
  while IFS= read -r line; do
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    [[ -z "${line// /}" ]] && continue
    if [[ "$line" =~ ^[[:space:]]{2}([a-zA-Z0-9._-]+):[[:space:]]*$ ]]; then
      flush
      current_model="${BASH_REMATCH[1]}"
      container=""; service=""; profile=""; port=""; desc=""
      continue
    fi
    [[ -z "$current_model" ]] && continue
    if [[ "$line" =~ ^[[:space:]]{4}container:[[:space:]]*(.+)$ ]]; then
      container="${BASH_REMATCH[1]}"
    elif [[ "$line" =~ ^[[:space:]]{4}service:[[:space:]]*(.+)$ ]]; then
      service="${BASH_REMATCH[1]}"
    elif [[ "$line" =~ ^[[:space:]]{4}profile:[[:space:]]*(.+)$ ]]; then
      profile="${BASH_REMATCH[1]//\"/}"
    elif [[ "$line" =~ ^[[:space:]]{4}port:[[:space:]]*(.+)$ ]]; then
      port="${BASH_REMATCH[1]}"
    elif [[ "$line" =~ ^[[:space:]]{4}description:[[:space:]]*\"(.*)\"[[:space:]]*$ ]]; then
      desc="${BASH_REMATCH[1]}"
    fi
  done < <(awk '/^models:/{found=1;next} found' "$REGISTRY")
  flush
}

container_running() {
  [[ "$(docker inspect "$1" --format='{{.State.Status}}' 2>/dev/null || true)" == "running" ]]
}

model_awake() {
  local port="$1"
  curl -sf --max-time 5 "$BASE:$port/is_sleeping" 2>/dev/null | grep -q '"is_sleeping":false'
}

# The registry container that owns a port. Entry names are unique per port for
# the served ID, but several variants may share it; callers use this to decide
# whether a running container is serving the model they care about.
container_port() {
  local want_container="$1" model container service profile port desc
  while IFS='|' read -r model container service profile port desc; do
    if [[ "$container" == "$want_container" ]]; then
      printf '%s\n' "$port"
      return 0
    fi
  done < <(parse_registry)
  return 1
}

# A variant on the same port serves the same model ID. Prefer one that is
# awake; fall back to one that is merely running (it may still be loading).
serving_container() {
  local want_port="$1" running="" awake=""
  local model container service profile port desc
  while IFS='|' read -r model container service profile port desc; do
    [[ "$port" == "$want_port" ]] || continue
    container_running "$container" || continue
    running="$container"
    if model_awake "$port"; then awake="$container"; fi
  done < <(parse_registry)
  printf '%s\n' "${awake:-$running}"
}

comfyui_running() {
  docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$COMFYUI_CONTAINER"
}

# Profile-gated services are never touched by a plain `compose up`, so a
# container created before `restart: "no"` was added keeps `unless-stopped`
# forever. That policy is what turns a starved start into a 139-restart loop
# (and brings every model back after a docker daemon restart). Pin it here.
enforce_restart_policy() {
  local model container service profile port desc policy
  while IFS='|' read -r model container service profile port desc; do
    [[ -z "$container" ]] && continue
    docker inspect "$container" >/dev/null 2>&1 || continue
    policy=$(docker inspect "$container" --format '{{.HostConfig.RestartPolicy.Name}}' 2>/dev/null || true)
    [[ "$policy" == "no" ]] && continue
    if (( DRY_RUN )); then
      echo "  would pin restart=no on $container (currently ${policy:-unknown})"
    elif docker update --restart=no "$container" >/dev/null 2>&1; then
      echo "  restart policy on $container: ${policy:-unknown} -> no"
    else
      echo "  WARNING: could not pin restart=no on $container" >&2
    fi
  done < <(parse_registry)
}

# ComfyUI's idle CUDA context costs ~390 MiB, which is exactly the slack this
# 27B/131K configuration needs. Evict it (queue guard included) before a
# start/wake, never after: the reverse direction belongs to comfyui-gate.
evict_comfyui() {
  [[ -x "$GPU_MODE" ]] || return 0
  comfyui_running || return 0
  if (( DRY_RUN )); then
    echo "  would evict $COMFYUI_CONTAINER to free its ~390 MiB CUDA context"
    return 0
  fi
  echo "  Evicting $COMFYUI_CONTAINER (it holds VRAM that vLLM needs)..."
  "$GPU_MODE" evict-comfyui
}

# ── Resolve the preferred model ─────────────────────────────────────────
if [[ -z "$TARGET" ]]; then
  [[ -r "$OPENCODE_CONFIG" ]] || {
    echo "ERROR: cannot read $OPENCODE_CONFIG (set OPENCODE_CONFIG or pass a model)." >&2
    exit 1
  }
  pref="$(jq -r '.model // empty' "$OPENCODE_CONFIG" 2>/dev/null)"
  [[ -n "$pref" ]] || { echo "ERROR: no .model in $OPENCODE_CONFIG" >&2; exit 1; }
  TARGET="${pref#*/}"          # litellm/qwen3.8-opencode -> qwen3.8-opencode
  FROM_OPENCODE=1
  echo "OpenCode preference: $pref  ->  $TARGET"
fi

# ── Validate against the registry ───────────────────────────────────────
t_container="" t_service="" t_profile="" t_port=""
while IFS='|' read -r model container service profile port desc; do
  if [[ "$model" == "$TARGET" ]]; then
    t_container="$container"; t_service="$service"; t_profile="$profile"; t_port="$port"
    break
  fi
done < <(parse_registry)

if [[ -z "$t_container" ]]; then
  echo "ERROR: '$TARGET' is not in $REGISTRY. Known models:" >&2
  while IFS='|' read -r model _; do echo "  - $model" >&2; done < <(parse_registry)
  exit 1
fi

# ── What is actually serving the target's model ID right now? ────────────
# When OpenCode names the model, any running container on the target port is
# already serving that ID; do not burn a 40 s stop+start to change KV flavour.
eff_container="$t_container"
if (( FROM_OPENCODE )); then
  running_variant="$(serving_container "$t_port")"
  if [[ -n "$running_variant" ]]; then
    eff_container="$running_variant"
  fi
fi

# ── Status-only mode ────────────────────────────────────────────────────
if (( STATUS_ONLY )); then
  running=0
  while IFS='|' read -r model container service profile port desc; do
    awake=""
    if container_running "$container"; then
      state="running"
      if model_awake "$port"; then awake=" [awake]"; else awake=" [not awake]"; fi
      running=$((running + 1))
    else
      state="stopped"
    fi
    printf '  %-18s %-28s %-8s%s\n' "$model" "$container" "$state" "$awake"
  done < <(parse_registry)
  echo "Running vLLM containers: $running (want 1 serving port $t_port)"
  if [[ "$eff_container" != "$t_container" ]]; then
    echo "Serving variant: $eff_container (same model ID as $TARGET; accepted)"
  fi
  if comfyui_running; then
    echo "WARNING: $COMFYUI_CONTAINER is running; it holds ~390 MiB that vLLM needs."
  fi
  policy=$(docker inspect "$eff_container" --format '{{.HostConfig.RestartPolicy.Name}}' 2>/dev/null || true)
  if [[ -n "$policy" && "$policy" != "no" ]]; then
    echo "WARNING: $eff_container restart policy is '${policy}' (want 'no'; run without --status to fix)."
  fi
  if (( running == 1 )) && container_running "$eff_container" && model_awake "$t_port"; then
    exit 0
  fi
  exit 1
fi

# ── Enforce: stop every container that is not serving the target ─────────
echo "Enforcing single model: $TARGET (port $t_port, container $eff_container)"

enforce_restart_policy

# vLLM owns the GPU whenever it is the enforced model. If ComfyUI reappeared
# (manual `make up STACK=comfyui`, or a race with the gate), take the VRAM
# back. The queue guard aborts this run rather than killing an active render.
evict_comfyui

while IFS='|' read -r model container service profile port desc; do
  [[ "$container" == "$eff_container" ]] && continue
  if container_running "$container"; then
    if (( DRY_RUN )); then
      echo "  would stop $model ($container)"
    else
      echo "  stopping $model ($container)"
      docker stop "$container" >/dev/null 2>&1 || echo "  WARNING: could not stop $container" >&2
    fi
  fi
done < <(parse_registry)

if (( DRY_RUN )); then
  echo "Dry run: no changes made."
  exit 0
fi

# ── Ensure the preferred model is awake ─────────────────────────────────
if container_running "$eff_container" && model_awake "$t_port"; then
  echo "  $TARGET already awake ($eff_container)."
else
  if container_running "$eff_container"; then
    # Right container, wrong power state (still loading, asleep, or wedged).
    echo "  Waking $eff_container on port $t_port..."
    if ! curl -sf -X POST --max-time 60 "$BASE:$t_port/wake_up" >/dev/null 2>&1; then
      echo "  WARNING: /wake_up failed for $eff_container; switching to $TARGET."
      "$SWITCH" "$TARGET"
    fi
  else
    "$SWITCH" "$TARGET"
  fi
fi

# ── Verify the invariant ────────────────────────────────────────────────
echo "Verifying..."
running=()
while IFS='|' read -r model container service profile port desc; do
  container_running "$container" && running+=("$container")
done < <(parse_registry)

if (( ${#running[@]} != 1 )); then
  echo "ERROR: expected exactly 1 running vLLM container, found ${#running[@]}: ${running[*]:-none}" >&2
  exit 1
fi
if [[ "$(container_port "${running[0]}" || true)" != "$t_port" ]]; then
  echo "ERROR: wrong model running: ${running[0]} (wanted a container serving port $t_port)" >&2
  exit 1
fi
if ! model_awake "$t_port"; then
  echo "ERROR: ${running[0]} is running but not awake on port $t_port." >&2
  exit 1
fi
if comfyui_running; then
  echo "WARNING: $COMFYUI_CONTAINER is still running; it competes for VRAM." >&2
fi

echo "OK: only ${running[0]} is running (port $t_port) and it is awake."
