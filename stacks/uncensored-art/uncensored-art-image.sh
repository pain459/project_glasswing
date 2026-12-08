#!/usr/bin/env bash
# uncensored-art-image.sh — call the local uncensored_art image engine.
#
# The agent (orchestrator) invokes this via shell to produce or edit an image
# with the local Qwen-Image-2.1-Turbo engine (stable-diffusion.cpp sd-server).
# Fully local: no external API calls.
#
# Usage:
#   uncensored-art-image.sh generate <prompt> [size] [out-name]
#   uncensored-art-image.sh edit <image-path> <prompt> [size] [out-name]
#
#   generate: text-to-image. size defaults to 1024x1024.
#   edit:     edit a reference image (multipart upload). size defaults to the
#             reference image's dimensions.
#
# Output: writes the image to $UNCENSORED_ART_OUTPUT_DIR (default
# /srv/glasswing/uncensored-art/output) and prints the absolute path.
#
# Env:
#   UNCENSORED_ART_IMG_URL   image engine base URL (default http://192.168.68.62:18087)
#   UNCENSORED_ART_OUTPUT_DIR output directory

set -Eeuo pipefail
umask 077

IMG_URL="${UNCENSORED_ART_IMG_URL:-http://192.168.68.62:18087}"
OUT_DIR="${UNCENSORED_ART_OUTPUT_DIR:-/srv/glasswing/uncensored-art/output}"
mkdir -p "$OUT_DIR"

MODE="${1:-}"
case "$MODE" in
  generate)
    PROMPT="${2:?usage: $0 generate <prompt> [size] [out-name]}"
    SIZE="${3:-1024x1024}"
    OUT_NAME="${4:-}"
    ;;
  edit)
    IMAGE="${2:?usage: $0 edit <image-path> <prompt> [size] [out-name]}"
    PROMPT="${3:?usage: $0 edit <image-path> <prompt> [size] [out-name]}"
    SIZE="${4:-}"
    OUT_NAME="${5:-}"
    [[ -f "$IMAGE" ]] || { echo "[FAIL] image not found: $IMAGE" >&2; exit 2; }
    ;;
  *)
    echo "Usage: $0 generate <prompt> [size] [out-name]" >&2
    echo "       $0 edit <image-path> <prompt> [size] [out-name]" >&2
    exit 2
    ;;
esac

# Default output name: timestamped.
if [[ -z "$OUT_NAME" ]]; then
  OUT_NAME="uncensored-art-$(date +%Y%m%d-%H%M%S).png"
fi
OUT_PATH="$OUT_DIR/$OUT_NAME"

# Decode data[].b64_json from the OpenAI-compatible response and write the file.
decode_and_save() {
  python3 -c '
import sys, json, base64
resp = json.load(sys.stdin)
data = resp.get("data") or []
if not data:
    sys.stderr.write("no image data in response: " + json.dumps(resp)[:500] + "\n")
    sys.exit(1)
with open(sys.argv[1], "wb") as f:
    f.write(base64.b64decode(data[0]["b64_json"]))
' "$OUT_PATH"
}

if [[ "$MODE" == "generate" ]]; then
  echo "[INFO] generating: $PROMPT (size $SIZE)" >&2
  curl -fsS --max-time 300 "$IMG_URL/v1/images/generations" \
    -H 'Content-Type: application/json' \
    -d "$(python3 -c 'import json,sys; print(json.dumps({"prompt": sys.argv[1], "size": sys.argv[2], "n": 1, "output_format": "png"}))' "$PROMPT" "$SIZE")" \
    | decode_and_save
else
  echo "[INFO] editing: $IMAGE -> $PROMPT" >&2
  # multipart/form-data: image[] + prompt (+ optional size)
  if [[ -n "$SIZE" ]]; then
    curl -fsS --max-time 300 "$IMG_URL/v1/images/edits" \
      -F "image[]=@$IMAGE" \
      -F "prompt=$PROMPT" \
      -F "size=$SIZE" \
      -F "n=1" \
      -F "output_format=png" \
      | decode_and_save
  else
    curl -fsS --max-time 300 "$IMG_URL/v1/images/edits" \
      -F "image[]=@$IMAGE" \
      -F "prompt=$PROMPT" \
      -F "n=1" \
      -F "output_format=png" \
      | decode_and_save
  fi
fi

echo "$OUT_PATH"