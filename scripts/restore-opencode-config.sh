#!/usr/bin/env bash
# Restore the tracked OpenCode config onto a host, with guidance.
#
# This script COPIES the sanitized repository config into place. It never
# creates a symlink. Any existing config is backed up first. API keys
# (NINFER_API_KEY, LITELLM_MASTER_KEY) are prompted for without echo and
# are written only to the host config (0600); they are never stored in the
# repository.
#
# Usage:
#   ./scripts/restore-opencode-config.sh
#   NINFER_API_KEY='...' LITELLM_MASTER_KEY='...' FORCE=1 ./scripts/restore-opencode-config.sh
#   OPENCODE_TARGET=/path/to/opencode.json ./scripts/restore-opencode-config.sh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TRACKED="${OPENCODE_TRACKED:-${REPO_ROOT}/config/opencode/opencode.example.json}"
TARGET="${OPENCODE_TARGET:-${HOME}/.config/opencode/opencode.json}"
FORCE="${FORCE:-0}"

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

say "=== Restore host OpenCode config ==="
say ""
say "This will:"
say "  1. Copy $TRACKED"
say "     to   $TARGET"
say "  2. Back up any existing file first"
say "  3. Ask for the NInfer API key and LiteLLM master key (not echoed, never in the repo)"
say "  4. Set mode 0600 and validate the JSON"
say ""

[[ -f "$TRACKED" ]] || die "tracked config not found: $TRACKED. Run scripts/sync-opencode-config.sh first."
command -v python3 >/dev/null 2>&1 || die "python3 is required."

mkdir -p "$(dirname "$TARGET")"

if [[ -e "$TARGET" ]]; then
  if [[ "$FORCE" != "1" ]]; then
    read -r -p "Overwrite existing $TARGET? [y/N] " answer
    [[ "$answer" =~ ^[Yy]$ ]] || die "aborted; nothing was changed."
  fi
  backup="${TARGET}.bak.$(date +%Y%m%d%H%M%S)"
  cp -p "$TARGET" "$backup"
  chmod 600 "$backup"
  say "[restore] existing config backed up to: $backup"
fi

KEY_SOURCE=""
if [[ -n "${NINFER_API_KEY:-}" ]]; then
  KEY_SOURCE="environment"
else
  read -r -s -p "NInfer API key (Enter to keep the placeholder): " NINFER_API_KEY
  echo
  KEY_SOURCE="prompt"
fi

LITELLM_KEY_SOURCE=""
if [[ -n "${LITELLM_MASTER_KEY:-}" ]]; then
  LITELLM_KEY_SOURCE="environment"
else
  read -r -s -p "LiteLLM master key (Enter to keep the placeholder): " LITELLM_MASTER_KEY
  echo
  LITELLM_KEY_SOURCE="prompt"
fi

export NINFER_API_KEY="${NINFER_API_KEY:-}"
export LITELLM_MASTER_KEY="${LITELLM_MASTER_KEY:-}"

python3 - "$TRACKED" "$TARGET" "$KEY_SOURCE" <<'PY'
import json
import os
import sys
import tempfile
from pathlib import Path

tracked = Path(sys.argv[1])
target = Path(sys.argv[2])
key_source = sys.argv[3]

# Map each placeholder to its env-var key.
KEY_MAP = {
    "REPLACE_WITH_NINFER_API_KEY": os.environ.get("NINFER_API_KEY", ""),
    "REPLACE_WITH_LITELLM_MASTER_KEY": os.environ.get("LITELLM_MASTER_KEY", ""),
}

with tracked.open(encoding="utf-8") as fh:
    data = json.load(fh)

replaced = 0


def walk(value):
    global replaced
    if isinstance(value, dict):
        return {k: walk(v) for k, v in value.items()}
    if isinstance(value, list):
        return [walk(v) for v in value]
    if isinstance(value, str):
        for placeholder, key in KEY_MAP.items():
            if placeholder in value:
                if not key:
                    return value
                replaced += 1
                value = value.replace(placeholder, key)
    return value


data = walk(data)
text = json.dumps(data, indent=2, ensure_ascii=False) + "\n"

fd, tmp = tempfile.mkstemp(dir=str(target.parent), prefix=".opencode-restore-")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        fh.write(text)
    os.chmod(tmp, 0o600)
    os.replace(tmp, target)
finally:
    if os.path.exists(tmp):
        os.unlink(tmp)

# Re-read to prove the installed file is valid JSON.
with target.open(encoding="utf-8") as fh:
    json.load(fh)

if replaced:
    print(f"[restore] installed {target} (keys supplied via {key_source}, {replaced} placeholder(s) replaced)")
elif any(KEY_MAP.values()):
    print(f"[restore] installed {target} (keys supplied via {key_source}; no placeholder found)")
else:
    print(f"[restore] installed {target} with PLACEHOLDER - replace keys before use")
print("[restore] mode 0600, JSON valid, no symlink created.")
PY

say ""
say "=== Next steps in the new environment ==="
say "  1. Start the inference stacks:"
say "       make up STACK=ninfer"
say "       make up STACK=tei"
say "       make up STACK=litellm"
say "  2. Confirm the backend:  make gpu-status"
say "  3. Restart OpenCode (or run /reload in the TUI). The host config points"
say "     at the LiteLLM provider, the only supported path to a NInfer model."
say "     Model switching is handled by the autoswitch plugin, which reconciles"
say "     the NInfer containers so exactly one holds the GPU."
say "  4. Verify with:  make ai-preflight"
say ""
say "Related tracked files (no symlinks):"
say "  config/opencode/opencode.example.json   sanitized host config snapshot"
say "  stacks/ninfer/config/models.ini         model -> optimization profile"
say "  scripts/gpu-mode.sh                     GPU status (NInfer owns the RTX 4090)"
