# NInfer migration inventory

**Date:** 2026-12-02  
**Branch:** `feat/ninfer-migration`  
**Base commit:** `9e4d9ca`  
**Host:** `pathfinder`

This inventory contains no secret values. Runtime inspection was performed before any migration changes.

## 1. Current inference architecture

- **Engine:** vLLM `vllm/vllm-openai:latest`.
- **One container per model**, with only one GPU-resident model intended at a time.
- **OpenCode:** `litellm/qwen3.8-opencode` and `litellm/qwen3.6`, among legacy model entries, through `litellm` at `http://192.168.68.62:3035/v1`.
- **Gateway:** existing Glasswing LiteLLM `glasswing-litellm`.
- **One vLLM provider in OpenCode:** `litellm`.
- **Project-local plugin:** `.opencode/plugins/vllm-autoswitch.ts`, which selects a vLLM backend through `make vllm-model`.
- **ComfyUI:** `glasswing-comfyui` plus `glasswing-comfyui-gate`; vLLM must release GPU before ComfyUI.
- **GPU arbitration:** `scripts/gpu-mode.sh`, `stacks/vllm/pre-up.sh`, `stacks/vllm/post-up.sh`, `stacks/vllm/reconcile-model.sh`, and `stacks/vllm/switch-model.sh`.
- **Model lifecycle:** vLLM sleep/wake endpoints, per-container startup, custom stop/start logic, `/is_sleeping`, and custom reconciliation.
- **Model registry:** `stacks/vllm/model-registry.yaml`.
- **Startup:** `make restart-all` starts Infisical, then vLLM, then TEI; stack hooks `stacks/vllm/pre-up.sh` and `stacks/vllm/post-up.sh`; no Glasswing-specific systemd unit; Docker `docker.service` is enabled. vLLM currently uses `restart: "no"`.
- **Infisical:** `scripts/with-infisical.sh`, stack `secrets.list`, `/<stack>` defaults, `/global`, existing `.local/infisical/credentials.env`, and `scripts/infisical-register.sh`. No secret values are recorded here.
- **Networks:** shared `glasswing`; service-specific networks preserved; no vLLM-only network has been identified yet.
- **Persistent model storage:** `/mnt/storage/models`; large storage `/mnt/storage`; cold storage `/mnt/cold`.
- **Deployment conventions:** `/home/ravik/src_git/project_glasswing`; `/opt/glasswing` is absent; `/srv/glasswing` is present; Docker Compose `stacks/<name>/compose.yaml`; `make up/check/logs/ps/restart-all`.
- **Monitoring:** Homepage `glasswing-homepage-homepage-1`, Uptime Kuma `glasswing-uptime-kuma`, Beszel `glasswing-beszel`, Portainer `glasswing-portainer`, WUD `glasswing-wud`, Vector `glasswing-vector`, OTel Collector `glasswing-otel-collector`, OpenObserve `glasswing-openobserve`.
- **Independent local inference:** not modified; no Mac-local deployment is assumed to be in scope.

## 2. Hardware and software versions

| Item | Current verified value |
|---|---|
| OS | Ubuntu 26.04.1 LTS (`VERSION_CODENAME=resolute`) |
| Kernel | Linux `7.0.0-44-generic`, x86-64 |
| CPU | AMD Ryzen 9 7950X, 16 cores / 32 threads |
| GPU | NVIDIA GeForce RTX 4090, 24,564 MiB |
| GPU architecture | Ada Lovelace, SM89 |
| NVIDIA driver | `595.99.02` |
| CUDA compatibility shown by driver | `13.2` |
| System RAM | 123 GiB |
| Swap | 8 GiB |
| Docker Engine | `29.10.0` |
| Docker Compose | `v5.8.0` |
| containerd | `v2.4.2` |
| OpenCode | `v2.2.2` |
| Last known vLLM image | `vllm/vllm-openai:latest` |
| `/mnt/storage` | 1.8 TB total, 1.6 TB available |
| `/mnt/storage/models` | 71 GB used |
| `/mnt/cold` | 3.6 TB total, 2.4 TB available |
| `/srv/glasswing` | present; `/opt/glasswing` absent |

No host upgrade, driver upgrade, CUDA upgrade, or Docker upgrade is required by the NInfer CUDA 12.9 container.

## 3. Current vLLM containers

| Container | Image | Current state | Notes |
|---|---|---|---|
| `glasswing-vllm-qwen38` | `vllm/vllm-openai:latest` | running, healthy | `qwen3.8-opencode`, port `3043`, ~22,904 MiB VRAM at inspection, `restart: "no"`, sleep/wake enabled |
| `glasswing-vllm-qwen38-4bit` | `vllm/vllm-openai:latest` | stopped | alternative 4-bit KV profile |
| `glasswing-vllm-qwen36` | `vllm/vllm-openai:latest` | stopped | `qwen3.6`, port `3044`, sleep/wake enabled |
| `glasswing-vllm-qwen36-4bit` | `vllm/vllm-openai:latest` | stopped | alternative 4-bit KV profile |
| `glasswing-vllm-nemotron` | `vllm/vllm-openai:latest` | stopped | additional Nemotron profile, port `3045` |
| `glasswing-vllm-devstral` | `vllm/vllm-openai:latest` | stopped | additional Devstral profile, port `3047` |

The four containers named in the migration request are present. Two additional vLLM containers are also present and must be inventoried before cleanup.

## 4. vLLM model storage and disk utilization

`/mnt/storage/models` currently contains:

| Path | Size | Role |
|---|---:|---|
| `/mnt/storage/models/qwen3.8-27b-int4` | 19 GB | vLLM primary Qwen 3.8 weights |
| `/mnt/storage/models/qwen3.6-27b-awq-int4` | 17 GB | vLLM backup Qwen 3.6 weights |
| `/mnt/storage/models/devstral-small-2-24b-awq` | 30 GB | additional vLLM Devstral weights |
| `/mnt/storage/models/nemotron-3-nano-4b-fp8` | 5 GB | additional vLLM Nemotron weights |
| `/mnt/storage/models/tei` | 1.1 GB | TEI embeddings; shared and preserved |
| **Total `/mnt/storage/models`** | **71 GB** | includes all entries |

No deletion has been performed. No vLLM-exclusive cache has been identified as safe to remove.

## 5. vLLM Compose and lifecycle inventory

`stacks/vllm/` contains:

- `compose.yaml`
- `model-registry.yaml`
- `pre-up.sh`
- `post-up.sh`
- `switch-model.sh`
- `reconcile-model.sh`
- `README.md`

Key vLLM-specific Compose choices:

- `vllm-qwen38`, `vllm-qwen38-4bit`, `vllm-qwen36`, `vllm-qwen36-4bit`, `vllm-nemotron`, `vllm-devstral`
- `restart: "no"`
- `VLLM_SERVER_DEV_MODE=1`
- `--enable-sleep-mode`
- `--enable-auto-tool-choice`
- `--tool-call-parser qwen3_xml`
- `--kv-cache-dtype turboquant_k8v4` / `turboquant_4bit_nc`
- `--kv-cache-memory-bytes`
- `--max-model-len 131072`
- `--max-num-seqs 1`
- `--max-num-batched-tokens 1024`
- `/mnt/storage/models:/models:ro`
- `gpus: all`

Makefile vLLM-specific targets currently include `vllm-model`, `vllm-sync`, `vllm-status`, `gpu-vllm`, `gpu-comfyui`, `gpu-status`, `list`, `current`, and `ai-preflight`, plus `restart-all` references to vLLM.

vLLM lifecycle scripts must not be retained as a permanent NInfer fallback. They remain until Phase 12 owner-approved decommissioning.

## 6. Existing OpenCode configuration

- Installed OpenCode `v2.2.2`.
- **`providers`** is the provider key, not `provider`.
- `@opencode/ai/providers/openai-compatible` is used.
- Existing provider `litellm`, base `http://192.168.68.62:3035/v1`.
- Current default `litellm/qwen3.8-opencode`.
- Existing provider model IDs include `qwen3.8-opencode`, `qwen3.6`, `qwen3.8-4bit`, `qwen3.6-4bit`, `nemotron-nano`, `devstral`.
- Existing `.opencode/plugins/vllm-autoswitch.ts`.
- Unrelated MCP servers, agents, commands, permissions, compaction, shell, update, and provider settings must be preserved.
- `.opencode` configuration inside project_glasswing and host-level configuration are separate sources.
- **Toothless:** not inspected in this environment; validation is pending, no success is claimed.
- **Glasswing-hosted OpenCode:** `/srv/glasswing/opencode`, repository `.opencode`, and existing service configuration inspected without printing secrets.
- No API keys or provider secret values are recorded.

## 7. Shared resources that must be preserved

- ComfyUI `glasswing-comfyui`, `glasswing-comfyui-gate`, `/mnt/storage/comfyui`, and `/mnt/storage/models` shared model data.
- TEI `glasswing-tei`, `nomic-embed-text`, and `/mnt/storage/models/tei`.
- LiteLLM `glasswing-litellm`, its service, unrelated routes, configuration, and secrets.
- Infisical `glasswing-infisical-*`, TLS, shared global secrets, and unrelated keys.
- Docker `glasswing` network and other service networks.
- Docker shared images, volumes, caches, and registries; no indiscriminate pruning.
- Homepage, Uptime Kuma, Beszel, Portainer, WUD, Vector, OTel Collector, OpenObserve.
- All unrelated Glasswing services.
- Independent local inference assets outside this repository.
- `/mnt/cold`.
- Historical benchmark records and migration documentation.

## 8. NInfer target

- **Release:** `2026-12-02.2`, commit `6a5a4feb122c05b9b5a110ab67bb88d744c48240`.
- **Image:** `ghcr.io/iamwavecut/ninfer-all:cuda12.9`.
- **Image digest:** `sha256:ddbe182473de92199fed00f43f4e806e9fae84bad569e00b979ef8511eb12f54`.
- **RTX 4090 SM89:** supported.
- **No driver upgrade.**
- **No automatic update.**
- **One NInfer service/container:** `ninfer` / `glasswing-ninfer`.
- **One API endpoint:** OpenAI-compatible NInfer HTTP API on `${NINFER_BIND_IP}:${NINFER_PORT}`.
- **Exactly two user-facing models:** Qwen3.8-27B primary and Qwen3.6-27B backup.
- **Native router:** `--models-dir /models`, `--models-max 1`, `--model-suspend`, `models-autoload`, `sleep-idle-seconds`.
- **Native suspension/resume:** `/models/sleep`, `/models/load`, `/models/unload`, `/v1/models/{id}/suspend`, `/v1/models/{id}/resume`, `/v1/models/{id}/residency`.
- **Health:** `/health`; read-only health does not wake models.
- **Metrics:** `/metrics`.
- **Authentication:** `--api-key`, secret in Infisical, no committed key.
- **Model storage:** `/mnt/storage/ninfer/models`, read-only container mount.
- **NInfer cache:** `/srv/glasswing/ninfer/cache`.
- **NInfer config:** `/srv/glasswing/ninfer/config`, read-only mount.

## 9. Owner-selected NInfer artifacts

No large download has occurred yet. Exactly these two artifacts are approved by selection; no additional model will be downloaded.

| Role | Repository | Revision | Filename | Bytes | SHA-256 | Model ID | License |
|---|---|---|---|---:|---|---|---|
| Primary | `neroued/Qwen3.8-27B-NInfer` | `337b691c109e60d67dc6213902d19d27d10acff9` | `qwen3_8_27b.ninfer` | 20,437,521,664 | `81f924d440c27261d820c19a9f8d45794c5aee410f8a68bd358133fa8c0375da` | `qwen3.8-27b` | Apache-2.0 |
| Backup | `neroued/Qwen3.6-27B-NInfer` | `faf4e6290e0c9d5fb5d896b186d063e26f7a79b0` | `qwen3_6_27b.ninfer` | 17,495,538,688 | `9b610a7d051e7c4dbf89adb604bd269d248b643c8f6c7ef75bdb871af92c6f6b` | `qwen3.6-27b` | Apache-2.0 |

Base model revisions recorded from artifact manifests:

- Qwen3.8 base `Qwen/Qwen3.8-27B` @ `1d4bf0f2ff6012fd82039f2fa52739d0dd7c60c0`.
- Qwen3.6 base `Qwen/Qwen3.6-27B` @ `6a9e13bd6fc8f0983b9b99948120bc37f49c13e9`.

Artifact components:

- Qwen3.8: text, vision, MTP, DFlash2; NInfer `groupwise-int`; MTP and DFlash2 not extra user-facing models.
- Qwen3.6: text, vision, MTP; NInfer `groupwise-int`; no DFlash2 in selected artifact.

## 10. Historical vLLM baseline preserved

| Metric | Existing vLLM result |
|---|---:|
| Generation throughput | approximately 54 TPS |
| Maximum validated context | 131,072 tokens |
| Needle recall at 80K | PASS |
| Needle recall at 100K | PASS |
| Model wake time | approximately 2 seconds |
| GPU memory available during sleep | approximately 22,380 MiB |
| Model restart time | approximately 55 seconds |
| Tool calling | previously validated |

These are historical results, not NInfer measurements. No performance improvement is claimed before measurement.

## 11. Planned decommissioning inventory

Not executed. Phase 12 requires a generated exact deletion manifest and explicit owner acceptance.

Candidates to verify later:

- `glasswing-vllm-qwen38`
- `glasswing-vllm-qwen38-4bit`
- `glasswing-vllm-qwen36`
- `glasswing-vllm-qwen36-4bit`
- `glasswing-vllm-nemotron`
- `glasswing-vllm-devstral`
- exclusively used `vllm/vllm-openai` image(s) and custom vLLM builds
- `stacks/vllm/`
- `.opencode/plugins/vllm-autoswitch.ts`
- vLLM-only Makefile targets and restart wiring
- `stacks/litellm` vLLM routes, not LiteLLM itself
- vLLM-only OpenCode provider and model entries
- vLLM sleep/wake/switch/reconcile scripts
- vLLM-only environment keys and Infisical secrets
- vLLM-only Homepage/Uptime Kuma/WUD references
- vLLM-exclusive model artifacts and unused duplicates
- vLLM-exclusive caches

Never remove shared TEI, ComfyUI, LiteLLM, Infisical, monitoring, model storage, or independent local inference assets.

## 12. Rollback information

Before destructive cleanup, rollback is:

1. Keep previous commit `9e4d9ca` and current `stacks/vllm`.
2. Keep vLLM containers stopped, not removed.
3. Keep existing vLLM model artifacts unchanged.
4. Keep OpenCode backup without secrets.
5. Redeploy previous `stacks/vllm`, restore OpenCode `litellm` provider, restart LiteLLM, restore GPU arbitration.
6. Do not rewrite Git history.
7. No shared image/volume/cache removal before cutover.

After owner-approved Phase 12 cleanup, rollback requires the documented previous commit, exact preserved artifact list, and any scoped backup manifest. No destructive cleanup has occurred.
