# NInfer

Native NInfer inference service for Glasswing.

- **Service:** `ninfer`
- **Container:** `glasswing-ninfer`
- **Image:** `ghcr.io/iamwavecut/ninfer-all:cuda12.9@sha256:ddbe182473de92199fed00f43f4e806e9fae84bad569e00b979ef8511eb12f54`
- **Runtime:** NInfer-all `2026-12-02.2`
- **Restart:** `unless-stopped`
- **GPU:** NVIDIA RTX 4090, `gpus: all`
- **API:** one LAN-only OpenAI-compatible endpoint at `http://${NINFER_BIND_IP}:${NINFER_PORT:-18080}/v1`
- **Health:** `GET /health`
- **Metrics:** `GET /metrics`
- **Router:** native NInfer `--models-dir /models --models-max 1 --model-suspend --models-autoload`
- **Maximum resident user-facing models:** 1
- **Models:** `qwen3.8-27b`, `qwen3.6-27b`
- **Model storage:** `${NINFER_MODEL_DIR:-/mnt/storage/ninfer/models}`, read-only
- **Cache:** `/srv/glasswing/ninfer/cache`
- **Config:** `stacks/ninfer/config/ninfer.ini`, read-only
- **Secrets:** `NINFER_API_KEY` in Infisical `/ninfer`, injected by `scripts/with-infisical.sh`; no key is committed

## Startup

```bash
make up STACK=ninfer
make check STACK=ninfer
make logs STACK=ninfer
make ps STACK=ninfer
```

`make restart-all` starts Infisical first, then NInfer. No model is loaded at container startup; no VRAM is reserved until inference.

The secret `NINFER_API_KEY` must exist in Infisical `/ninfer`. `.env.example` lists names only.

## Model layout

Exactly two `.ninfer` artifacts are placed as:

```text
/mnt/storage/ninfer/models/qwen3.8-27b/qwen3_8_27b.ninfer
/mnt/storage/ninfer/models/qwen3.6-27b/qwen3_6_27b.ninfer
```

Artifacts are downloaded only as a maintenance operation, pinned by revision, verified by SHA-256, and never stored in the container writable layer.

## Model selection

Use OpenCode model `ninfer/qwen3.8-27b` or `ninfer/qwen3.6-27b`. No OpenCode restart, container restart, manual GPU release, or lifecycle script is required.

## Native lifecycle

- `POST /models/load` `{"model":"<id>"}`
- `POST /models/sleep` `{"model":"<id>"}`
- `POST /models/unload` `{"model":"<id>"}`
- `POST /v1/models/<id>/suspend`
- `POST /v1/models/<id>/resume`
- `GET /v1/models/<id>/residency`
- `GET /models`
- `GET /models/sse`

API requests require bearer or `x-api-key` authentication with `NINFER_API_KEY`. `/health` remains lightweight and does not wake a suspended model.

## ComfyUI coexistence

Keep NInfer running. Before ComfyUI, suspend idle NInfer models and verify GPU memory release. While ComfyUI owns the GPU, queue or reject NInfer requests safely. After ComfyUI releases GPU, allow native NInfer recovery. Do not restart NInfer or ComfyUI for normal transitions.

Runtime validation is pending until executed; no performance claim is made here.
