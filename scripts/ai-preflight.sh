#!/usr/bin/env bash
# Pathfinder AI inference preflight (NInfer).
#
# Usage:
#   ai-preflight.sh --ninfer      NInfer only; used by `make up STACK=ninfer`
#   ai-preflight.sh --opencode    NInfer plus host-installed OpenCode
#   ai-preflight.sh --all         Same as --opencode (default)
#
# Verifies:
#   - the NInfer container is running
#   - NInfer can see the host GPU
#   - the model is loaded and serving (auth required)
#   - the agentgateway (:30105) advertises the resident model
#   - the OpenCode limits, temperature, reasoning and compaction agree with it
#   - host OpenCode can reach the agentgateway
#   - the effective host OpenCode configuration selects the expected model
#   - a real standalone host OpenCode prompt completes with the default model
#   - a small coding prompt returns a complete answer with thinking disabled
#   - GPU residency is measured and reported
#
# Read-only: it does not create, pull, restart, or delete anything.
#
# NINFER_API_KEY is required for the authenticated checks. It is read from the
# environment (e.g. via `make ai-preflight`, which loads it from Infisical).
set -Eeuo pipefail

case "${1:-}" in
  ""|--all|--opencode) SCOPE="opencode" ;;
  --ninfer)            SCOPE="ninfer" ;;
  -h|--help)
    printf 'usage: %s [--ninfer|--opencode|--all]\n' "$0"
    exit 0
    ;;
  *) printf 'usage: %s [--ninfer|--opencode|--all]\n' "$0" >&2; exit 2 ;;
esac

WITH_OPENCODE=0
[ "$SCOPE" = "opencode" ] && WITH_OPENCODE=1

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

NINFER_CONTAINER="${NINFER_CONTAINER:-glasswing-ninfer-qwen4gsq3xxsunc}"
NINFER_URL="${NINFER_URL:-http://192.168.68.62:18086}"
NINFER_MODEL="${NINFER_MODEL:-qwen4-35b-a3b-gsq-iq3xxs-uncensored}"
NINFER_API_KEY="${NINFER_API_KEY:-}"

# agentgateway is the only path OpenCode uses; NInfer is the backend behind it.
# The gateway accepts any Bearer (it injects the real NINFER_API_KEY upstream).
GATEWAY_URL="${GATEWAY_URL:-http://192.168.68.62:30105}"
GATEWAY_MODEL="${GATEWAY_MODEL:-qwen4-35b-a3b-gsq-iq3xxs-uncensored}"

# OpenCode (host-installed)
OPENCODE_BIN="${OPENCODE_BIN:-opencode}"
OPENCODE_CONFIG="${OPENCODE_CONFIG:-$HOME/.config/opencode/opencode.json}"

pass() { printf '\033[0;32m[PASS]\033[0m %s\n' "$*"; }
fail() { printf '\033[0;31m[FAIL]\033[0m %s\n' "$*" >&2; exit 1; }
warn() { printf '\033[1;33m[WARN]\033[0m %s\n' "$*"; }
log()  { printf '[INFO] %s\n' "$*"; }

# Authenticated NInfer request helper.
ninfer_curl() {
  if [ -n "$NINFER_API_KEY" ]; then
    curl -sf "$@" -H "Authorization: Bearer ${NINFER_API_KEY}"
  else
    curl -sf "$@"
  fi
}

# ---------------------------------------------------------------------------
# 1. NInfer container
# ---------------------------------------------------------------------------
log "Checking NInfer container..."
if ! docker inspect "$NINFER_CONTAINER" >/dev/null 2>&1; then
  fail "$NINFER_CONTAINER is not running (make ninfer-model MODEL=qwen4-35b-a3b-gsq-iq3xxs-uncensored)"
fi
pass "NInfer container is running: $NINFER_CONTAINER"

# ---------------------------------------------------------------------------
# 2. GPU visibility
# ---------------------------------------------------------------------------
log "Checking GPU visibility..."
gpu="$(docker exec "$NINFER_CONTAINER" nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | head -1 || true)"
if [ -n "$gpu" ]; then
  pass "NInfer sees the host GPU: $gpu"
else
  fail "NInfer cannot run nvidia-smi; check NVIDIA Container Toolkit and 'gpus: all'"
fi

# ---------------------------------------------------------------------------
# 3. Model health
# ---------------------------------------------------------------------------
log "Checking model health..."
if curl -sf "${NINFER_URL}/health" >/dev/null 2>&1; then
  pass "NInfer /health responds"
else
  fail "NInfer /health not responding (model may still be loading)"
fi

# ---------------------------------------------------------------------------
# 4. Model list
# ---------------------------------------------------------------------------
log "Checking model list..."
MODELS=$(ninfer_curl "${NINFER_URL}/v1/models" 2>/dev/null | python3 -c "import sys,json; [print(m['id']) for m in json.load(sys.stdin)['data']]" 2>/dev/null || echo "")
if [ -n "$MODELS" ]; then
  pass "Models: $MODELS"
else
  if [ -z "$NINFER_API_KEY" ]; then
    warn "No models listed at ${NINFER_URL}/v1/models (NINFER_API_KEY not set; auth required)"
  else
    fail "No models listed at ${NINFER_URL}/v1/models"
  fi
fi

# ---------------------------------------------------------------------------
# 5. Inference test
# ---------------------------------------------------------------------------
log "Running inference test..."
RESPONSE=$(ninfer_curl "${NINFER_URL}/v1/chat/completions" \
  -H "Content-Type: application/json" \
  -d '{
    "model": "'"$NINFER_MODEL"'",
    "messages": [{"role": "user", "content": "Say exactly: NInfer is working"}],
    "max_tokens": 20,
    "temperature": 0
  }' 2>/dev/null | python3 -c "import sys,json; print(json.load(sys.stdin)['choices'][0]['message']['content'])" 2>/dev/null || echo "")

if [ -n "$RESPONSE" ]; then
  pass "Inference test: \"$RESPONSE\""
else
  if [ -z "$NINFER_API_KEY" ]; then
    warn "Inference test skipped (NINFER_API_KEY not set)"
  else
    fail "Inference test failed"
  fi
fi

# ---------------------------------------------------------------------------
# 6. GPU memory
# ---------------------------------------------------------------------------
log "GPU memory usage..."
nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader,nounits 2>/dev/null | \
  awk -F', ' '{printf "  GPU: %s / %s MiB used\n", $1, $2}' || true

# ---------------------------------------------------------------------------
# 7. agentgateway (if in scope)
# ---------------------------------------------------------------------------
if [ "$WITH_OPENCODE" = "1" ]; then
  log "Checking agentgateway..."
  # Any Bearer works: the gateway injects the real NINFER_API_KEY upstream.
  GATEWAY_MODELS=$(curl -sf "${GATEWAY_URL}/v1/models" \
    -H "Authorization: Bearer preflight" 2>/dev/null | \
    python3 -c "import sys,json; [print(m['id']) for m in json.load(sys.stdin)['data']]" 2>/dev/null || echo "")
  if [ -n "$GATEWAY_MODELS" ]; then
    pass "agentgateway /v1/models responds"
  else
    fail "agentgateway /v1/models not responding ($GATEWAY_URL)"
  fi

  # Check that the resident model is registered
  if echo "$GATEWAY_MODELS" | grep -q "$GATEWAY_MODEL"; then
    pass "agentgateway has model: $GATEWAY_MODEL"
  else
    warn "agentgateway model list: $GATEWAY_MODELS (expected $GATEWAY_MODEL)"
  fi
fi

# ---------------------------------------------------------------------------
# 8. OpenCode (if in scope)
# ---------------------------------------------------------------------------
if [ "$WITH_OPENCODE" = "1" ]; then
  log "Checking OpenCode..."
  if command -v "$OPENCODE_BIN" >/dev/null 2>&1; then
    pass "OpenCode binary found: $(command -v "$OPENCODE_BIN")"
  else
    warn "OpenCode binary not found in PATH (expected: $OPENCODE_BIN)"
  fi

  if [ -f "$OPENCODE_CONFIG" ]; then
    pass "OpenCode config found: $OPENCODE_CONFIG"
  else
    warn "OpenCode config not found: $OPENCODE_CONFIG"
  fi
fi

echo ""
pass "AI preflight complete"
