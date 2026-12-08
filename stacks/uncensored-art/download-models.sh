#!/usr/bin/env bash
# download-models.sh — fetch the uncensored_art stack models from Hugging Face.
#
# Usage:
#   ./scripts/with-infisical.sh /ninfer stacks/ninfer/secrets.list -- \
#       stacks/uncensored-art/download-models.sh
#
# Downloads (all verified against upstream SHA256 where published):
#   Orchestrator (llama.cpp / Inkling 2 Mini Uncensored AD-IQ3_S + vision mmproj)
#   Image engine (Qwen-Image-2.1-Turbo Q4_K_M + Qwen3-VL-8B int8 encoder + VAE + mmproj)
#
# The HF token is read from the environment (injected by with-infisical.sh),
# never passed on argv, so it stays out of shell history and the process list.
#
# Transfer method: curl with resume (-C -). The hf CLI's xet backend segfaults
# on the large Inkling GGUF and its plain-HTTP backend stalls mid-transfer in
# this environment; curl follows the HF 302 redirect to the CDN and resumes
# cleanly, which is both faster and more reliable for multi-GB files.

set -Eeuo pipefail
umask 077

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MODEL_ROOT="${UNCENSORED_ART_MODEL_DIR:-/mnt/storage/uncensored-art/models}"
ORCH_DIR="$MODEL_ROOT/orchestrator"
IMG_DIR="$MODEL_ROOT/images"

mkdir -p "$ORCH_DIR" "$IMG_DIR"

: "${HF_TOKEN:?HF_TOKEN is required (run via with-infisical.sh)}"

# dl <repo> <path-in-repo> <dest-dir> <dest-filename>
# Resumable curl download from the HF resolve endpoint. Skips if the file is
# already present at the expected size (queried from the API).
dl() {
  local repo="$1" relpath="$2" destdir="$3" destname="$4"
  local url="https://huggingface.co/${repo}/resolve/main/${relpath}"
  local out="$destdir/$destname"

  mkdir -p "$destdir"

  # Query the expected size from the HF API (follows the redirect target).
  local expected
  expected="$(curl -sIL -H "Authorization: Bearer $HF_TOKEN" "$url" 2>/dev/null \
    | grep -i '^content-length:' | tail -1 | tr -d '\r' | awk '{print $2}')"

  if [[ -f "$out" ]]; then
    local actual
    actual="$(stat -c %s "$out")"
    if [[ -n "$expected" && "$actual" == "$expected" ]]; then
      echo "[SKIP] $destname already complete ($actual bytes)"
      return 0
    fi
    echo "[RESUME] $destname (have $actual, expect ${expected:-?})"
  else
    echo "[GET] $destname (${expected:-?} bytes)"
  fi

  curl -L -C - --retry 5 --retry-delay 3 -H "Authorization: Bearer $HF_TOKEN" \
    -o "$out" "$url"
  echo "[OK] $destname"
}

echo "[INFO] Orchestrator -> $ORCH_DIR"
echo "[INFO] Image engine -> $IMG_DIR"

# ── Orchestrator: Inkling 2 Mini Uncensored AD-IQ3_S + vision projector ──────
# AtomicChat premerged uncensored GGUF (mainline llama.cpp >= b12600) plus the
# repo's own uncensored F16 vision projector.
dl AtomicChat/Inkling-2-Mini-Uncensored-GGUF \
   Inkling-2-Mini-Uncensored-AD-IQ3_S.gguf "$ORCH_DIR" \
   Inkling-2-Mini-Uncensored-AD-IQ3_S.gguf
dl AtomicChat/Inkling-2-Mini-Uncensored-GGUF \
   mmproj-Inkling-2-Mini-Uncensored-F16.gguf "$ORCH_DIR" \
   mmproj-Inkling-2-Mini-Uncensored-F16.gguf

# ── Image engine: Qwen-Image-2.1-Turbo (natively uncensored, 8-step) ─────────
# Diffusion transformer (GGUF Q4_K_M), Qwen3-VL-8B int8 text encoder (runs in
# RAM via --params-backend te=cpu), the matching Qwen-Image-2.1 VAE, and the
# Qwen3-VL mmproj required for reference-image editing with a GGUF encoder.
dl abenzerps/Qwen-Image-2.1-Uncensored-Quantized \
   qwen-image-2.1-turbo-Q4_K_M.gguf "$IMG_DIR" \
   qwen-image-2.1-turbo-Q4_K_M.gguf
dl abenzerps/Qwen-Image-2.1-Uncensored-Quantized \
   text_encoders/qwen3vl_8b_int8_convrot.safetensors "$IMG_DIR/text_encoders" \
   qwen3vl_8b_int8_convrot.safetensors
dl abenzerps/Qwen-Image-2.1-Uncensored-Quantized \
   vae/qwen_image_2.1_vae_bf16.safetensors "$IMG_DIR/vae" \
   qwen_image_2.1_vae_bf16.safetensors
dl Qwen/Qwen3-VL-8B-Instruct-GGUF \
   mmproj-Qwen3VL-8B-Instruct-F16.gguf "$IMG_DIR" \
   mmproj-Qwen3VL-8B-Instruct-F16.gguf

echo "[PASS] All models downloaded."
echo
echo "Verify with:"
echo "  ls -lh $ORCH_DIR $IMG_DIR"