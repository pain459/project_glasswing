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
- **Opt-in model:** `qwen4-35b-a3b`, served by the profile-gated `ninfer-qwen4` service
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

The opt-in Qwen4 service uses a separate artifact in the same tree:

```text
/mnt/storage/ninfer/models/qwen4-35b-a3b/qwen4_35b_a3b_mtp.ninfer
```

Artifacts are downloaded only as a maintenance operation, pinned by revision, verified by SHA-256, and never stored in the container writable layer.

## Model selection

Use OpenCode model `litellm/qwen3.8-27b`, `litellm/qwen3.6-27b`, or
`litellm/qwen4-35b-a3b`. No OpenCode restart, container restart, manual GPU
release, or lifecycle script is required.

### Automatic model switching (on-demand)

A global OpenCode plugin (`~/.config/opencode/plugins/ninfer-autoswitch.ts`)
hooks model selection on the `litellm` provider. When you select a model, the
plugin runs `make ninfer-model MODEL=<id>` in the repo root, which invokes
`stacks/ninfer/reconcile-model.sh`. The script:

1. Probes the target's `/health` on the LAN IP.
2. If healthy, no-ops (<1 s).
3. If not, stops the other NInfer container (exclusivity), starts the target
   (qwen4 via `--profile qwen4`), waits for `/health`, and verifies exactly
   one NInfer container is running.

27B ↔ 27B switching is handled natively by NInfer's `model-suspend`; only
cross-service switches (27B ↔ qwen4) trigger a container handoff. The plugin
awaits the reconcile before OpenCode dispatches the request. LiteLLM's retry
window (`num_retries=16` × `retry_after=8 s` ≈ 128 s) spans the qwen4 cold
start (~100 s) as a safety net.

**No resident process.** The reconcile runs only when you select a model.

### Manual fallback

```bash
make ninfer-model MODEL=qwen3.8-27b   # switch to 27B service
make ninfer-model MODEL=qwen4-35b-a3b # switch to qwen4 service
make ninfer-status                     # show which container is up + health
```

The direct `ninfer/` provider (qwen3.8-27b / qwen3.6-27b via `:18080`) is
available as a fallback but is not covered by the autoswitch plugin; use
`litellm/` for automatic switching.

## Opt-in Qwen4 service

`ninfer-qwen4` is a separate, profile-gated service so the pinned 27B deployment
and its image stay exactly as they were. It uses `config-qwen4/`, port
`${NINFER_QWEN4_PORT:-18081}`, and a locally built Qwen4-capable image (see
`models.lock.json` → `qwen4_profile_runtime`).

```bash
./scripts/with-infisical.sh /ninfer stacks/ninfer/secrets.list -- \
  docker compose -f stacks/ninfer/compose.yaml --profile qwen4 up -d ninfer-qwen4
./scripts/with-infisical.sh /ninfer stacks/ninfer/secrets.list -- \
  docker compose -f stacks/ninfer/compose.yaml --profile qwen4 logs -f ninfer-qwen4
./scripts/with-infisical.sh /ninfer stacks/ninfer/secrets.list -- \
  docker compose -f stacks/ninfer/compose.yaml --profile qwen4 stop ninfer-qwen4
```

**Never run `ninfer` and `ninfer-qwen4` at the same time.** Both claim the single
RTX 4090; stop one before starting the other.

`litellm_config.yaml` registers `litellm/qwen4-35b-a3b` against
`http://glasswing-ninfer-qwen4:8080/v1`. The config is bind-mounted read-only, so
restart LiteLLM after the first pull to register the new route:

```bash
make restart STACK=litellm
```

The model is unavailable through LiteLLM while the qwen4 profile is stopped.

Validated settings (`config-qwen4/`): 262144 context, `expert-residency = host`,
`expert-cache-mib = 14336`, `spec = mtp`, `draft-tokens = 2`. Measured on this
host at 256K: plain 71.0/71.6 tok/s (short/code) → MTP 90.2/107.9 tok/s
(+27%/+51%) at 21440 MiB (87.3% VRAM). The short-prompt output was
word-for-word identical to plain decode (speculative verification is lossless).

DFlash2 is unavailable: the only published Qwen4-35B-A3B drafter uses 16 Q/2 KV
heads and Q8_0 selector codebooks, while the engine's attention kernels implement
32 Q/8 KV heads and Q4_0 codebooks. The converted DFlash2 artifact is retained on
disk but is not wired into either service.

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

## GPU ownership

NInfer is the sole GPU workload on the RTX 4090. Its native router suspends idle
models in place (no container restarts) and resumes them on the next request.
`scripts/gpu-mode.sh status` reports GPU and NInfer state.

Runtime validation is pending until executed; no performance claim is made here.
