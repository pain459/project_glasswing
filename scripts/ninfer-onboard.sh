#!/usr/bin/env bash
# ninfer-onboard.sh — deterministic executor for onboarding a NInfer model.
#
# Reads a JSON description from stdin and writes every file a new NInfer model
# needs: compose service, router config, model preset, reconcile branch,
# LiteLLM route, OpenCode entry, .env.example block, models.lock.json entry,
# and BOTH copies of the autoswitch plugin.
#
# This script does NO judgment. It does not research artifacts, pick prices,
# choose speculative decoding, or download anything. Those decisions belong to
# the ninfer-model skill, which resolves them first and passes them in.
#
# Usage:
#   echo '<json>' | scripts/ninfer-onboard.sh [--dry-run]
#   scripts/ninfer-onboard.sh --help
#
# JSON schema:
#   model_id                 — OpenCode model id, e.g. "qwen4-35b-a3b-ud"   (required)
#   display_name             — human label, e.g. "Qwen4 35B MoE (UD-IQ4_XS)" (required)
#   profile                  — compose profile, e.g. "qwen4ud"              (required)
#   service                  — compose service, e.g. "ninfer-qwen4ud"       (required)
#   container                — container name, e.g. "glasswing-ninfer-qwen4ud" (required)
#   port                     — host port, e.g. 18082                        (required)
#   image                    — full image reference incl. digest            (required)
#   artifact_path            — path under /models, e.g. /models/qwen4-ud/x.ninfer (required)
#   ngram_table              — path under /models, or "" if none            (required)
#   max_context              — integer, e.g. 262144                         (required)
#   kv_dtype                 — KV cache dtype, e.g. "rk4v4" or "mxfp8"      (required)
#   gdn_state_fp16           — boolean; emit `gdn-state-fp16 = true` (optional, omit if false/missing)
#   spec                     — "mtp" or "dflash2"                           (required)
#   draft_tokens             — integer, e.g. 2                              (required)
#   no_thinking              — boolean; true emits `no-thinking = true`     (required)
#   default_reasoning_effort — none|minimal|low|medium|high|xhigh          (required)
#   expert_residency         — "host" or "device" (MoE only; omit for dense)
#   expert_cache_mib         — integer, e.g. 14336 (MoE only; omit for dense)
#   context_limit            — OpenCode context limit, e.g. 262144          (required)
#   cost_input               — per-token input cost, e.g. 0.0000000459      (required)
#   cost_output              — per-token output cost                        (required)
#   cost_cache_read          — per-token cached input cost                  (required)
#   lock                     — object with artifact provenance for models.lock.json (optional)
#
# No silent Qwen4 defaults: kv_dtype and thinking controls are explicit inputs.
# expert_residency/expert_cache_mib are optional as a pair for dense models;
# when present, expert_cache_mib must be an explicit integer (never auto).
#
# Idempotent: re-running with the same input overwrites the files it owns and
# leaves everything else alone. It never starts or stops a container.

set -Eeuo pipefail
umask 077

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DRY_RUN=false

fail() { echo "[FAIL] $*" >&2; exit 1; }
info() { echo "[INFO] $*"; }
ok()   { echo "[OK]   $*"; }

usage() {
  cat <<'EOF'
Usage: echo '<json>' | scripts/ninfer-onboard.sh [--dry-run]
       scripts/ninfer-onboard.sh --help

Write every file a new NInfer model needs. Does not research, download,
price, or start anything — those are the skill's job.

Options:
  --dry-run   Validate and preview without writing
  --help      Show this help

See the header of this file for the JSON schema.
EOF
}

# ── Arguments ──────────────────────────────────────────────────────────────

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=true ;;
    --help|-h) usage; exit 0 ;;
    *) fail "Unknown argument: $arg" ;;
  esac
done

command -v jq >/dev/null 2>&1 || fail "jq is required"
[[ ! -t 0 ]] || fail "JSON description must be provided on stdin"

JSON="$(cat)"
[[ -n "$JSON" ]] || fail "empty JSON on stdin"

# ── Required fields ────────────────────────────────────────────────────────

req() {
  local key="$1"
  local val
  val="$(jq -r --arg k "$key" '.[$k] // empty' <<<"$JSON")"
  [[ -n "$val" ]] || fail "missing required field: $key"
  printf '%s' "$val"
}

MODEL_ID="$(req model_id)"
DISPLAY_NAME="$(req display_name)"
PROFILE="$(req profile)"
SERVICE="$(req service)"
CONTAINER="$(req container)"
PORT="$(req port)"
IMAGE="$(req image)"
ARTIFACT_PATH="$(req artifact_path)"
NGRAM_TABLE="$(jq -r '.ngram_table // ""' <<<"$JSON")"
MAX_CONTEXT="$(req max_context)"
KV_DTYPE="$(req kv_dtype)"
# Optional boolean: omit line when missing/false.
GDN_STATE_FP16="$(jq -r 'if .gdn_state_fp16 == true then "true" else "false" end' <<<"$JSON")"
SPEC="$(req spec)"
DRAFT_TOKENS="$(req draft_tokens)"
# Boolean: distinguish missing from false (jq's `//` treats false as falsy).
if ! jq -e 'has("no_thinking")' <<<"$JSON" >/dev/null; then
  fail "missing required field: no_thinking"
fi
NO_THINKING="$(jq -r 'if .no_thinking == true then "true" elif .no_thinking == false then "false" else "invalid" end' <<<"$JSON")"
DEFAULT_REASONING_EFFORT="$(req default_reasoning_effort)"
# Expert fields are optional as a pair (dense models have no routed experts).
EXPERT_RESIDENCY="$(jq -r '.expert_residency // ""' <<<"$JSON")"
EXPERT_CACHE_MIB="$(jq -r '.expert_cache_mib // ""' <<<"$JSON")"
CONTEXT_LIMIT="$(req context_limit)"
COST_INPUT="$(req cost_input)"
COST_OUTPUT="$(req cost_output)"
COST_CACHE_READ="$(req cost_cache_read)"

# ── Validation ─────────────────────────────────────────────────────────────

[[ "$MODEL_ID" =~ ^[a-z0-9][a-z0-9._-]*$ ]] || fail "model_id must be lowercase slug-ish, got: $MODEL_ID"
[[ "$PROFILE" =~ ^[a-z0-9][a-z0-9-]*$ ]]    || fail "profile must be lowercase, got: $PROFILE"
[[ "$SERVICE" =~ ^[a-z0-9][a-z0-9-]*$ ]]    || fail "service must be lowercase, got: $SERVICE"
[[ "$CONTAINER" =~ ^glasswing-ninfer[a-z0-9-]*$ ]] || fail "container must start with glasswing-ninfer, got: $CONTAINER"
[[ "$PORT" =~ ^[0-9]+$ ]] && (( PORT >= 1024 && PORT <= 65535 )) || fail "port out of range: $PORT"
[[ "$MAX_CONTEXT" =~ ^[0-9]+$ ]] || fail "max_context must be an integer: $MAX_CONTEXT"
[[ "$DRAFT_TOKENS" =~ ^[0-9]+$ ]] || fail "draft_tokens must be an integer: $DRAFT_TOKENS"
[[ "$SPEC" == "mtp" || "$SPEC" == "dflash2" ]] || fail "spec must be mtp or dflash2, got: $SPEC"
[[ "$KV_DTYPE" =~ ^[a-z0-9][a-z0-9._-]*$ ]] || fail "kv_dtype must be a non-empty slug, got: $KV_DTYPE"
[[ "$GDN_STATE_FP16" == "true" || "$GDN_STATE_FP16" == "false" ]] || fail "gdn_state_fp16 must be boolean when present, got: $GDN_STATE_FP16"
[[ "$NO_THINKING" == "true" || "$NO_THINKING" == "false" ]] || fail "no_thinking must be boolean, got: $NO_THINKING"
[[ "$DEFAULT_REASONING_EFFORT" =~ ^(none|minimal|low|medium|high|xhigh)$ ]] \
  || fail "default_reasoning_effort must be one of none|minimal|low|medium|high|xhigh, got: $DEFAULT_REASONING_EFFORT"
# Expert fields: optional as a pair. When present, cache mib must be an
# explicit integer (never "auto" — that OOMs at weight load).
if [[ -n "$EXPERT_RESIDENCY" || -n "$EXPERT_CACHE_MIB" ]]; then
  [[ -n "$EXPERT_RESIDENCY" && -n "$EXPERT_CACHE_MIB" ]] \
    || fail "expert_residency and expert_cache_mib must be provided together (or both omitted for dense models)"
  [[ "$EXPERT_RESIDENCY" == "host" || "$EXPERT_RESIDENCY" == "device" ]] \
    || fail "expert_residency must be host or device, got: $EXPERT_RESIDENCY"
  [[ "$EXPERT_CACHE_MIB" =~ ^[0-9]+$ ]] \
    || fail "expert_cache_mib must be an explicit integer (never auto), got: $EXPERT_CACHE_MIB"
fi
[[ "$ARTIFACT_PATH" == /models/* ]] || fail "artifact_path must live under /models: $ARTIFACT_PATH"
[[ -z "$NGRAM_TABLE" || "$NGRAM_TABLE" == /models/* ]] || fail "ngram_table must be under /models or empty: $NGRAM_TABLE"

CONFIG_DIR="$ROOT/stacks/ninfer/config-$PROFILE"
COMPOSE_FILE="$ROOT/stacks/ninfer/compose.yaml"
RECONCILE="$ROOT/stacks/ninfer/reconcile-model.sh"
ENV_EXAMPLE="$ROOT/stacks/ninfer/.env.example"
LOCK="$ROOT/stacks/ninfer/models.lock.json"
LITELLM_CONFIG="$ROOT/stacks/litellm/litellm_config.yaml"
OPENCODE_JSONC="$ROOT/opencode.jsonc"
PLUGIN_REPO="$ROOT/config/opencode/plugins/ninfer-autoswitch.ts"
PLUGIN_HOST="$HOME/.config/opencode/plugins/ninfer-autoswitch.ts"

# ── Conflict checks ────────────────────────────────────────────────────────

info "Checking for conflicts..."

# Port must not already be published by another ninfer service.
if grep -qE ":\$\{[A-Z_]*PORT:-$PORT\}:" "$COMPOSE_FILE" 2>/dev/null; then
  fail "port $PORT is already published in compose.yaml"
fi

# Model id must not already exist.
if grep -q "\"$MODEL_ID\"" "$OPENCODE_JSONC" 2>/dev/null; then
  fail "model_id $MODEL_ID already exists in opencode.jsonc"
fi
if grep -q "^\[$MODEL_ID\]" "$CONFIG_DIR/models.ini" 2>/dev/null; then
  fail "model section [$MODEL_ID] already exists in $CONFIG_DIR/models.ini"
fi

# Profile must be new.
if grep -qE "^\s+- $PROFILE\$" "$COMPOSE_FILE" 2>/dev/null; then
  fail "profile $PROFILE already exists in compose.yaml"
fi

ok "no conflicts"

# ── Preview ────────────────────────────────────────────────────────────────

info "Will write:"
echo "  $CONFIG_DIR/ninfer.ini"
echo "  $CONFIG_DIR/models.ini"
echo "  $COMPOSE_FILE                (append $SERVICE service)"
echo "  $RECONCILE                   (add $MODEL_ID branch)"
echo "  $ENV_EXAMPLE                 (append NINFER_${PROFILE^^}_* vars)"
echo "  $LOCK                        (append model + runtime entry)"
echo "  $LITELLM_CONFIG              (append route)"
echo "  $OPENCODE_JSONC              (append model entry)"
echo "  $PLUGIN_REPO                 (add to NINFER_MODELS)"
echo "  $PLUGIN_HOST                 (add to NINFER_MODELS)"

if [[ "$DRY_RUN" == true ]]; then
  ok "dry run — nothing written"
  exit 0
fi

# ── Write: router config ───────────────────────────────────────────────────

mkdir -p "$CONFIG_DIR"

{
  cat <<EOF
# NInfer router configuration for the $DISPLAY_NAME service.
#
# Profile-gated ($PROFILE). Do NOT run alongside the other NInfer services:
# all of them need the single RTX 4090.

host = 0.0.0.0
port = 8080

models-max = 1
models-autoload = true

sleep-idle-seconds = 300
models-switch-seconds = 30
models-hold-seconds = 60

max-concurrency = 1
structured-output = true
EOF
  if [[ "$NO_THINKING" == "true" ]]; then
    echo "no-thinking = true"
  fi
  echo "default-reasoning-effort = $DEFAULT_REASONING_EFFORT"
  if [[ -n "$EXPERT_RESIDENCY" ]]; then
    cat <<EOF

# Explicit, never \`auto\`. With \`auto\` the cache sizes itself from free VRAM
# before the weights finish loading, and startup fails with a cudaMalloc OOM.
expert-residency = $EXPERT_RESIDENCY
expert-cache-mib = $EXPERT_CACHE_MIB
EOF
  fi
} > "$CONFIG_DIR/ninfer.ini"

ok "wrote $CONFIG_DIR/ninfer.ini"

# ── Write: model preset ────────────────────────────────────────────────────

{
  cat <<EOF
# NInfer model preset for $DISPLAY_NAME.
#
# Keys that are load-bearing and easy to lose:
#   load-on-startup = true   — without it the router registers the model but
#                              leaves it "unloaded"; models-autoload in
#                              ninfer.ini does not cover a --models-preset catalog.
#   expert-cache-mib         — when used (MoE), pin an explicit integer in
#                              ninfer.ini, never \`auto\` (auto OOMs at weight load).
#   ngram-table              — hard requirement when the artifact names the
#                              table instead of embedding it.

[*]
max-context = $MAX_CONTEXT

kv-capacity = auto
kv-headroom-mib = 4096
kv-dtype = $KV_DTYPE
EOF
  if [[ "$GDN_STATE_FP16" == "true" ]]; then
    echo "gdn-state-fp16 = true"
  fi
  cat <<EOF

max-concurrency = 1
host-cache-mib = 16384
prefill-chunk = 4096
device-profile = auto
recover-invariant-failures = true

spec = $SPEC
draft-tokens = $DRAFT_TOKENS
draft-min-p = 0
ngram-draft-tokens = 0
EOF
  if [[ -n "$NGRAM_TABLE" ]]; then
    echo "ngram-table = $NGRAM_TABLE"
  fi
  cat <<EOF

[$MODEL_ID]
model = $ARTIFACT_PATH
load-on-startup = true
EOF
} > "$CONFIG_DIR/models.ini"

ok "wrote $CONFIG_DIR/models.ini"

# ── Write: compose service ─────────────────────────────────────────────────

# Env-var suffix. The service is already named "ninfer-<profile>", so strip a
# leading "ninfer-" before uppercasing, otherwise the vars come out as
# NINFER_NINFER_TEST99B_IMAGE.
SUFFIX="$(tr '[:lower:]' '[:upper:]' <<<"${SERVICE#ninfer-}" | tr '-' '_')"
[[ -n "$SUFFIX" ]] || fail "could not derive an env-var suffix from service: $SERVICE"

python3 - "$COMPOSE_FILE" "$SERVICE" "$CONTAINER" "$PROFILE" "$IMAGE" "$SUFFIX" "$PORT" <<'PY'
import sys, re
path, service, container, profile, image, svc_upper, port = sys.argv[1:8]
text = open(path).read()

block = f"""
  # ── {service} ─────────────────────────────────────────────────────
  # Started only with `--profile {profile}`. Same exclusivity rule as the
  # other NInfer services: the RTX 4090 has room for one resident model.
  {service}:
    extends:
      file: ../base.yaml
      service: hardened
    image: ${{NINFER_{svc_upper}_IMAGE:-{image}}}
    container_name: {container}
    restart: "no"
    profiles:
      - {profile}
    gpus: all
    stop_grace_period: 30s
    ports:
      - "${{NINFER_{svc_upper}_BIND_IP:-${{GLASSWING_HOST_IP}}}}:${{NINFER_{svc_upper}_PORT:-{port}}}:8080"
    volumes:
      - ${{NINFER_MODEL_DIR:-/mnt/storage/ninfer/models}}:/models:ro
      - ./config-{profile}:/config:ro
      - /srv/glasswing/ninfer/cache-{profile}:/cache
    ulimits:
      memlock: -1
    environment:
      NVIDIA_VISIBLE_DEVICES: all
      NVIDIA_DRIVER_CAPABILITIES: compute,utility
      HF_HOME: /cache/huggingface
      NINFER_API_KEY: ${{NINFER_API_KEY:?NINFER_API_KEY is required}}
      # Do NOT set NINFER_IMAGE_ARCH: the GHCR release image ships `multi`
      # and its entrypoint refuses an explicit sm89.
    command:
      - serve
      - --config
      - /config/ninfer.ini
      - --models-preset
      - /config/models.ini
      - --api-key
      - ${{NINFER_API_KEY}}
    healthcheck:
      test:
        - CMD
        - curl
        - -fsS
        - http://127.0.0.1:8080/health
      interval: 30s
      timeout: 10s
      retries: 5
      start_period: 180s
    labels:
      com.glasswing.service: {service}
      com.glasswing.inference-engine: ninfer
      com.glasswing.user-facing-models: "1"
    networks:
      - glasswing
"""

# Insert before the trailing networks: block.
m = re.search(r"^networks:\n", text, flags=re.M)
if not m:
    sys.exit("compose.yaml has no top-level networks: block")
text = text[:m.start()] + block.lstrip("\n") + "\n" + text[m.start():]
open(path, "w").write(text)
PY

ok "appended $SERVICE to compose.yaml"

# ── Write: reconcile branch ────────────────────────────────────────────────

python3 - "$RECONCILE" "$MODEL_ID" "$CONTAINER" "$SERVICE" "$PROFILE" "$SUFFIX" "$PORT" <<'PY'
import sys, re
path, model_id, container, service, profile, svc_upper, port = sys.argv[1:8]
text = open(path).read()

# 1. ALL_CONTAINERS
m = re.search(r"^ALL_CONTAINERS=\(([^)]*)\)", text, flags=re.M)
if not m:
    sys.exit("reconcile-model.sh has no ALL_CONTAINERS array")
names = m.group(1).split()
if container not in names:
    names.append(container)
    text = text[:m.start(1)] + " ".join(names) + text[m.end(1):]

# 2. Port variable. Two traps, both hit by the first run:
#    a) Anchor AFTER the last existing PORT_* assignment. Anchoring on the
#       first match splices the new line into the middle of a PORT_* assignment
#       assignment and leaves it empty.
#    b) Carry the real default. An empty `${VAR:-}` fallback resolves to an
#       empty string when no .env sets it, and the health probe then builds
#       "http://host:/health" — the container starts but is never found.
port_var = f'PORT_{svc_upper}="${{NINFER_{svc_upper}_PORT:-{port}}}"'
if port_var not in text:
    anchors = list(re.finditer(r"^PORT_[A-Z0-9_]+=[^\n]*\n", text, flags=re.M))
    if not anchors:
        sys.exit("reconcile-model.sh has no PORT_ variables")
    last = anchors[-1]
    text = text[:last.end()] + port_var + "\n" + text[last.end():]

# 3. case branch
branch = f"""  {model_id})
    TARGET_CONTAINER="{container}"
    TARGET_PORT="$PORT_{svc_upper}"
    TARGET_SERVICE="{service}"
    PROFILE="{profile}"
    ;;
"""
m = re.search(r"^  \*\)\n    echo \"\[FAIL\] Unknown model ID", text, flags=re.M)
if not m:
    sys.exit("reconcile-model.sh has no default case branch")
text = text[:m.start()] + branch + text[m.start():]

# 3b. --status probe list. It is a hardcoded "container:port" pair list, so a
#     new container is silently absent from --status until it is added here.
#     The list is quoted pairs separated by '" "', so match the whole line
#     rather than a single [^"]* run, which cannot span the separators.
pair = f'"{container}:$PORT_{svc_upper}"'
pm = re.search(r'^(\s*for pair in )(.+?)(; do)$', text, flags=re.M)
if pm:
    existing = re.findall(r'"([^"]*)"', pm.group(2))
    if f"{container}:$PORT_{svc_upper}" not in existing:
        existing.append(f"{container}:$PORT_{svc_upper}")
        joined = '" "'.join(existing)
        text = text[:pm.start(2)] + f'"{joined}"' + text[pm.end(2):]

# 4. Usage error message: list the real model ids from the case branches only.
#    Scope to the model-dispatch case block so state strings (running, exited,
#    missing) from other case statements are not picked up.
cm = re.search(r"^case \"\$MODEL_ID\" in$(.*?)^esac", text, flags=re.M | re.S)
if cm:
    ids = []
    for m2 in re.finditer(r"^  ([a-z0-9][a-z0-9._|-]*)\)\s*$", cm.group(1), flags=re.M):
        for part in m2.group(1).split("|"):
            if part not in ids:
                ids.append(part)
    if ids:
        text = re.sub(
            r"\(expected [^)]*\)",
            "(expected " + ", ".join(ids) + ")",
            text,
            count=1,
        )

open(path, "w").write(text)
PY

ok "patched reconcile-model.sh"

# ── Write: .env.example ────────────────────────────────────────────────────

cat >> "$ENV_EXAMPLE" <<EOF

# $DISPLAY_NAME service (profile: $PROFILE).
NINFER_${SUFFIX}_IMAGE=$IMAGE
NINFER_${SUFFIX}_BIND_IP=\${GLASSWING_HOST_IP}
NINFER_${SUFFIX}_PORT=$PORT
NINFER_${SUFFIX}_MODEL=$MODEL_ID
EOF

ok "appended to .env.example"

# ── Write: models.lock.json ────────────────────────────────────────────────

python3 - "$LOCK" "$MODEL_ID" "$DISPLAY_NAME" "$SERVICE" "$PROFILE" "$IMAGE" <<'PY'
import json, sys, os
path, model_id, name, service, profile, image = sys.argv[1:7]
data = json.load(open(path)) if os.path.exists(path) else {}
models = data.setdefault("models", [])
if not any(m.get("model_id") == model_id for m in models):
    models.append({
        "role": "experimental",
        "model_id": model_id,
        "name": name,
        "service": service,
        "compose_profile": profile,
        "note": "Added by scripts/ninfer-onboard.sh; provenance fields to be filled in.",
    })
json.dump(data, open(path, "w"), indent=2)
open(path, "a").write("\n")
PY

ok "appended to models.lock.json"

# ── Write: LiteLLM route ───────────────────────────────────────────────────

python3 - "$LITELLM_CONFIG" "$MODEL_ID" "$SERVICE" "$COST_INPUT" "$COST_OUTPUT" "$COST_CACHE_READ" <<'PY'
import sys, re
path, model_id, service, ci, co, cc = sys.argv[1:7]
text = open(path).read()

block = f"""  - model_name: {model_id}
    litellm_params:
      model: openai/{model_id}
      api_base: http://{service}:8080/v1
      api_key: os.environ/NINFER_API_KEY
      input_cost_per_token: {ci}
      output_cost_per_token: {co}
      cache_read_input_token_cost: {cc}
"""

m = re.search(r"^litellm_settings:", text, flags=re.M)
if not m:
    sys.exit("litellm_config.yaml has no litellm_settings block")
text = text[:m.start()] + block + "\n" + text[m.start():]
open(path, "w").write(text)
PY

ok "appended route to litellm_config.yaml"

# ── Write: OpenCode model entry ────────────────────────────────────────────

python3 - "$OPENCODE_JSONC" "$MODEL_ID" "$DISPLAY_NAME" "$CONTEXT_LIMIT" <<'PY'
import sys, re
path, model_id, name, limit = sys.argv[1:5]
text = open(path).read()

# opencode.jsonc is JSONC. Strip line comments to parse, then re-insert into
# the ORIGINAL text so comments survive.
stripped = re.sub(r"^(\s*)//.*$", r"\1", text, flags=re.M)

import json
data = json.loads(stripped)
models = data.get("providers", {}).get("litellm", {}).get("models")
if models is None:
    sys.exit("opencode.jsonc has no litellm provider models block")
if model_id in models:
    sys.exit(0)  # already present

# Locate the litellm provider's "models": { ... } object in the original text
# by tracking brace depth from its opening brace, respecting strings.
m = re.search(r'"litellm"\s*:\s*{', text)
if not m:
    sys.exit("no litellm provider in opencode.jsonc")
mm = re.search(r'"models"\s*:\s*{', text[m.end():])
if not mm:
    sys.exit("litellm provider has no models block")
open_brace = m.end() + mm.end() - 1  # index of the '{'

depth = 0
in_str = False
esc = False
close = None
for i in range(open_brace, len(text)):
    ch = text[i]
    if in_str:
        if esc:
            esc = False
        elif ch == "\\":
            esc = True
        elif ch == '"':
            in_str = False
        continue
    if ch == '"':
        in_str = True
    elif ch == "{":
        depth += 1
    elif ch == "}":
        depth -= 1
        if depth == 0:
            close = i
            break
if close is None:
    sys.exit("could not find the end of the litellm models block")

entry = f'''        "{model_id}": {{
          "name": "{name}",
          "limit": {{
            "context": {limit},
            "output": 8192
          }}
        }}'''

# Insert after the last existing entry: walk back over whitespace before '}'.
head = text[:close].rstrip()
# The last entry may not end with a comma.
needs_comma = not head.endswith(",")
sep = ",\n" if needs_comma else "\n"
text = head + sep + entry + "\n      " + text[close:]
open(path, "w").write(text)
PY

ok "appended model to opencode.jsonc"

# ── Write: plugin (BOTH copies) ────────────────────────────────────────────

add_to_plugin() {
  local file="$1"
  [[ -f "$file" ]] || { info "skip (missing): $file"; return; }
  python3 - "$file" "$MODEL_ID" <<'PY'
import sys, re
path, model_id = sys.argv[1:3]
text = open(path).read()
m = re.search(r"const NINFER_MODELS = new Set\(\[(.*?)\]\);", text, flags=re.S)
if not m:
    sys.exit("no NINFER_MODELS set found")
body = m.group(1)
if f'"{model_id}"' in body:
    sys.exit(0)  # already present
new_body = body.rstrip()
if not new_body.endswith(","):
    new_body += ","
new_body += f'\n  "{model_id}",\n'
text = text[:m.start(1)] + new_body + text[m.end(1):]
open(path, "w").write(text)
PY
  ok "updated NINFER_MODELS in $file"
}

add_to_plugin "$PLUGIN_REPO"
add_to_plugin "$PLUGIN_HOST"

# ── Final verification ─────────────────────────────────────────────────────

info "Verifying..."

bash -n "$RECONCILE" || fail "reconcile-model.sh is not valid bash after patching"
python3 -c "import json;json.load(open('$LOCK'))" || fail "models.lock.json is not valid JSON"
python3 -c "
import json,re,sys
s=re.sub(r'^\s*//.*$','',open('$OPENCODE_JSONC').read(),flags=re.M)
d=json.loads(s)
assert '$MODEL_ID' in d['providers']['litellm']['models'], 'model missing from opencode.jsonc'
" || fail "opencode.jsonc is invalid or the model is missing"
python3 -c "import yaml;yaml.safe_load(open('$COMPOSE_FILE'))" 2>/dev/null \
  || info "warn: could not validate compose.yaml (pyyaml unavailable)"
python3 -c "import yaml;yaml.safe_load(open('$LITELLM_CONFIG'))" 2>/dev/null \
  || info "warn: could not validate litellm_config.yaml (pyyaml unavailable)"

# Both plugin copies must agree.
if [[ -f "$PLUGIN_HOST" && -f "$PLUGIN_REPO" ]]; then
  if ! diff -q "$PLUGIN_REPO" "$PLUGIN_HOST" >/dev/null; then
    fail "plugin copies diverged — copy $PLUGIN_REPO to $PLUGIN_HOST"
  fi
  ok "plugin copies identical"
fi

echo
ok "onboarding complete for $MODEL_ID"
cat <<EOF

Next steps (the skill performs these, this script does not):
  1. Download the artifact, if not already present:
       ./scripts/with-infisical.sh /ninfer stacks/ninfer/secrets.list -- \\
         hf download <repo> <file> --local-dir /mnt/storage/ninfer/models/...
  2. Verify the SHA-256 against upstream SHA25SUMS.
  3. Create the cache mount:  mkdir -p /srv/glasswing/ninfer/cache-$PROFILE
  4. Restart LiteLLM to load the route:
       docker restart glasswing-litellm
  5. Start the service and verify:
       make ninfer-model MODEL=$MODEL_ID
  6. Benchmark:
       scripts/ninfer-bench.py $MODEL_ID 150000 3
EOF
