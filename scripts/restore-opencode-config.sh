#!/usr/bin/env bash
# Restore the tracked OpenCode config onto a host, with guidance.
#
# This script COPIES the sanitized repository config into place. It never
# creates a symlink. Any existing config is backed up first. The config is
# key-free (agentgateway accepts any bearer), so no keys are prompted for;
# the installed file gets mode 0600.
#
# Usage:
#   ./scripts/restore-opencode-config.sh
#   FORCE=1 ./scripts/restore-opencode-config.sh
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
say "  3. No keys needed (agentgateway accepts any bearer; the gateway injects the real key)"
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

python3 - "$TRACKED" "$TARGET" <<'PY'
import json
import os
import sys
import tempfile
from pathlib import Path

tracked = Path(sys.argv[1])
target = Path(sys.argv[2])

# Map each placeholder to its env-var key. The tracked snapshot is key-free
# (agentgateway accepts any bearer), so the placeholder passes through as-is
# unless OPENCODE_API_KEY is supplied.
KEY_MAP = {
    "REPLACE_WITH_API_KEY": os.environ.get("OPENCODE_API_KEY", ""),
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
    print(f"[restore] installed {target} ({replaced} placeholder(s) replaced)")
elif any(KEY_MAP.values()):
    print(f"[restore] installed {target} (key supplied via env; no placeholder found)")
else:
    print(f"[restore] installed {target} (key-free config; placeholder passes through - any bearer works)")
print("[restore] mode 0600, JSON valid, no symlink created.")
PY

say ""
say "=== Next steps in the new environment ==="
say "  1. The LLM path is the k8s stack: agentgateway (:30105/v1) fronting the"
say "     ninfer Deployment (glasswing namespace). Confirm in glasswing-k8s:"
say "       make ninfer-status"
say "  2. Restart OpenCode (or run /reload in the TUI). The host config points"
say "     at the agentgateway provider (glasswing), the canonical path."
say "     Model switching is GitOps-native: make ninfer-switch MODEL=<id> in"
say "     glasswing-k8s; switch-model.sh syncs this config's default model to"
say "     the resident model afterwards."
say "  3. Verify with:  make ai-preflight"
say ""
say "Related tracked files (no symlinks):"
say "  config/opencode/opencode.example.json   sanitized host config snapshot"
say "  stacks/ninfer/config/models.ini         model -> optimization profile"
say "  scripts/gpu-mode.sh                     GPU status (NInfer owns the RTX 4090)"
