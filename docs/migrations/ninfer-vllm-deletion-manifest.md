# Phase 12 vLLM deletion manifest

**Status:** PENDING OWNER ACCEPTANCE — no resource listed here has been deleted.

**Date:** 2026-12-02  
**Branch:** `feat/ninfer-migration`

## Cutover prerequisite review

The requested deletion cannot yet be executed safely because not every Phase 12 prerequisite is verified:

- NInfer basic operation, authentication, streaming, tool calling, and structured output: verified.
- Both selected models: verified non-streaming; backup streaming/tool calling not fully re-run.
- 100K/128K recall: **not verified**.
- Performance targets: **not verified**.
- Native 20-cycle model switching: **not verified**.
- Native idle suspension and recovery: **not fully measured**.
- ComfyUI coexistence and ten cycles: **not verified**.
- Host restart and 24-hour endurance: **not verified**.
- Observability: Homepage and `/health` verified; full Uptime Kuma/Beszel/Portainer/WUD validation pending.
- Unmet performance objectives: **not explicitly accepted by owner**.

No destructive cleanup is authorized by this document. After all gates pass, review the exact items below and explicitly approve scoped removal.

## 1. vLLM containers

No container below has been removed.

| Resource | Type | Current size | Reason for deletion | Dependency verification | Rollback requires resource |
|---|---|---:|---|---|---|
| `glasswing-vllm-qwen38` | Docker container | N/A | No active NInfer dependency; stopped vLLM | Verify no `glasswing-vllm-*` process, no vLLM Compose restart, no LiteLLM route, no OpenCode reference, no monitor | No, after accepted cutover; previous commit and artifact can recreate |
| `glasswing-vllm-qwen38-4bit` | Docker container | N/A | No active NInfer dependency; stopped vLLM | Same verification | No, after accepted cutover |
| `glasswing-vllm-qwen36` | Docker container | N/A | No active NInfer dependency; stopped vLLM | Same verification | No, after accepted cutover |
| `glasswing-vllm-qwen36-4bit` | Docker container | N/A | No active NInfer dependency; stopped vLLM | Same verification | No, after accepted cutover |
| `glasswing-vllm-nemotron` | Docker container | N/A | Additional stopped vLLM profile not required by NInfer | Same verification; no user-facing NInfer model | No, after accepted cutover |
| `glasswing-vllm-devstral` | Docker container | N/A | Additional stopped vLLM profile not required by NInfer | Same verification; no user-facing NInfer model | No, after accepted cutover |

## 2. vLLM image

| Resource | Type | Current size | Reason | Dependency verification | Rollback requires resource |
|---|---|---:|---|---|---|
| `vllm/vllm-openai:latest` | Docker image | 36.3 GB | Exclusively used by six vLLM containers; NInfer uses separate pinned image | `docker ps -a --filter ancestor=vllm/vllm-openai:latest`; verify no other container references image; no custom local build | No, after accepted cutover; can pull `vllm/vllm-openai:latest`, but rollback should pin previous known digest `sha256:20fdb089454afbb324efa4110a2c025ff7b27cc1a086e07aa580b18df8ad1ce1` if exact recovery is required |
| image digest `sha256:20fdb089454afbb324efa4110a2c025ff7b27cc1a086e07aa580b18df8ad1ce1` | image reference | N/A | Record for rollback; not a separate deletion target | Same as image | N/A |

No custom vLLM build, TurboQuant patch, runtime venv, or build artifact has been separately identified. No shared image is listed for deletion.

## 3. Repository resources

| Resource | Type | Current size | Reason | Dependency verification | Rollback requires resource |
|---|---|---:|---|---|---|
| `stacks/vllm/` | directory | 69,105 bytes | Complete vLLM service and lifecycle | `make restart-all` excludes it; no NInfer reference; no `docker compose` use; no `gpu-mode` rewrite dependency after replacement; no LiteLLM reference after rewiring | Git can restore; no external data |
| `stacks/vllm/compose.yaml` | Compose file | included in directory | vLLM service definitions | Verify no `-f stacks/vllm/compose.yaml`; no `STACK=vllm`; no `make up STACK=vllm` | Git restore |
| `stacks/vllm/model-registry.yaml` | registry | included | vLLM-only model/container mapping | Verify no reader after removing vLLM plugin and scripts | Git restore |
| `stacks/vllm/switch-model.sh` | lifecycle script | included | vLLM stop/start/switch | Verify no Makefile/plugin caller | Git restore |
| `stacks/vllm/reconcile-model.sh` | lifecycle script | included | vLLM exclusivity reconciliation | Verify no caller | Git restore |
| `stacks/vllm/pre-up.sh` | hook | included | vLLM GPU pre-hook | Verify `make up STACK=vllm` removed | Git restore |
| `stacks/vllm/post-up.sh` | hook | included | vLLM validation hook | Verify `make up STACK=vllm` removed | Git restore |
| `stacks/vllm/README.md` | documentation | included | vLLM operational docs | Historical records elsewhere retained; no runtime dependency | Git restore |
| `.opencode/plugins/vllm-autoswitch.ts` | OpenCode plugin | 5,094 bytes | vLLM auto model switching | Verify no provider `litellm`, no `make vllm-model`, no vLLM registry read; NInfer native router used | Git restore |
| `make vllm-model`, `vllm-sync`, `vllm-status`, `list`, `current`, `gpu-vllm`, `ai-preflight` vLLM behavior | Makefile targets/wiring | N/A | vLLM-only operations | Replace `gpu-vllm` with NInfer-native arbitration; no NInfer caller; no docs references after cleanup | Git restore |
| vLLM `restart-all` startup and `vllm` filter | Makefile wiring | N/A | No vLLM startup | Already no vLLM start; remove `vllm` from `STACKS` after `stacks/vllm` removal | Git restore |
| `scripts/gpu-mode.sh` vLLM registry, `/sleep`, `/wake_up`, `/is_sleeping`, `stop_all_vllm_except`, `prepare-vllm`, `mode_vllm` | shared script content | N/A | vLLM-specific GPU arbitration | Script is shared with ComfyUI; rewrite NInfer-native rather than delete script | Git restore; shared ComfyUI must remain working |
| vLLM-only LiteLLM routes and `litellm` OpenCode provider | config references | N/A | No NInfer inference dependency | Rewire all remaining Pathfinder consumers to NInfer; verify no `VLLM_URL`, `VLLM_MODEL`, vLLM base URL, `qwen3.8-opencode`, `qwen3.6`, `qwen3.8-4bit`, `qwen3.6-4bit`, `nemotron-nano`, `devstral` references except history | Git restore; LiteLLM service itself not listed for deletion |
| `VLLM_*`, `PYTORCH_CUDA_ALLOC_CONF`, `VLLM_SERVER_DEV_MODE`, `turboquant_*` references | environment/config | N/A | vLLM-only | Scoped search in `stacks`, `scripts`, `Makefile`, `.opencode`, `config`, deployment files; no unrelated key removal | Git restore; no shared secret removal without separate key-name check |
| vLLM-only Homepage/Uptime Kuma/WUD/Infisical references | integrations | N/A | obsolete vLLM monitoring/secrets | Verify no endpoint `3043/3044/3045/3047`, no `glasswing-vllm-*`, no `/sleep`, no `/wake_up`, no `/is_sleeping`, no `VLLM_*` key | Git restore; no shared monitoring or secret values recorded |

## 4. vLLM-exclusive model artifacts

Candidates require `readlink`, checksum, and cross-reference checks before any `rm`. No shared `/mnt/storage/models`, `/mnt/storage`, `/mnt/cold`, TEI, ComfyUI, or NInfer directory is proposed for recursive deletion.

| Resource | Type | Current size | Reason | Dependency verification | Rollback requires resource |
|---|---|---:|---|---|---|
| `/mnt/storage/models/qwen3.8-27b-int4` | directory | 19,472,993,722 bytes | vLLM-only Qwen3.8 INT4 weights; NInfer uses separate `/mnt/storage/ninfer/models/qwen3.8-27b/qwen3_8_27b.ninfer` | `readlink -f`; verify no vLLM container after removal; no other service reference; no symlink; no NInfer path; verify `qwen3.8-27b-int4` string search; no shared cache inside; backup manifest/checksum | No after accepted cutover; can restore from source with exact revision/checksum, but rollback convenience requires keeping or backing up |
| `/mnt/storage/models/qwen3.6-27b-awq-int4` | directory | 17,666,912,515 bytes | vLLM-only Qwen3.6 AWQ-INT4 weights; NInfer uses separate Qwen3.6 NInfer artifact | Same; verify no `qwen3.6-27b-awq-int4` reference; no symlink; no shared cache | No after accepted cutover; source restoration possible |
| `/mnt/storage/models/devstral-small-2-24b-awq` | directory | 32,169,096,152 bytes | additional vLLM-only Devstral model not needed by NInfer | Verify no vLLM `vllm-devstral`, no `VLLM_MODEL=devstral`, no OpenCode provider, no other service; no symlink | No after accepted cutover; source restoration possible but not required for NInfer rollback |
| `/mnt/storage/models/nemotron-3-nano-4b-fp8` | directory | 5,284,574,941 bytes | additional vLLM-only Nemotron model not needed by NInfer | Verify no `glasswing-vllm-nemotron`, no `nemotron-nano`, no other service; no symlink | No after accepted cutover; source restoration possible |
| `/mnt/storage/models/tei` | directory | 1,095,276,244 bytes | **PRESERVE — TEI embeddings, not vLLM** | Not a deletion candidate | N/A |

No `turboquant_k8v4`, `turboquant_4bit_nc`, or other unused quantization artifact has been separately identified as a separate file. No vLLM-exclusive cache has been verified for deletion.

## 5. Secrets and infrastructure

No secret values are recorded.

| Resource | Type | Current size | Reason | Dependency verification | Rollback requires resource |
|---|---|---:|---|---|---|
| vLLM-only Infisical keys | secret references | N/A | obsolete after no `VLLM_*` consumer | Search key names only; verify no consumer; do not remove shared `/global`, `NINFER_API_KEY`, TEI, LiteLLM, ComfyUI, or unrelated keys | Secret value needed for exact rollback; do not record value here |
| `glasswing-vllm-*` Docker network aliases | network references | N/A | no active vLLM container | Verify no `docker network inspect` references; shared `glasswing` network **not** deleted | No; shared `glasswing` preserved |
| vLLM-only systemd units/scheduled jobs | system integration | N/A | none identified | `systemctl list-unit-files`; `systemctl list-timers`; `docker system info`; `docker events` snapshot; no match found in current inspection | Git/system backup if any appears later |
| vLLM-only WUD registration | monitoring | N/A | no `vllm/vllm-openai` target | Inspect WUD read-only; remove only vLLM target | No; restore config if rollback |

## 6. Explicitly preserved resources

- NInfer image and `/mnt/storage/ninfer/models`.
- `/mnt/storage/ninfer/models/qwen3.8-27b/qwen3_8_27b.ninfer`.
- `/mnt/storage/ninfer/models/qwen3.6-27b/qwen3_6_27b.ninfer`.
- `/srv/glasswing/ninfer/cache`.
- `stacks/ninfer/`.
- ComfyUI `glasswing-comfyui`, `glasswing-comfyui-gate`, `/mnt/storage/comfyui`.
- TEI `glasswing-tei`, `/mnt/storage/models/tei`.
- LiteLLM `glasswing-litellm`, unless separately proven entirely unused; only vLLM-only routes are candidates.
- Infisical and `NINFER_API_KEY`.
- shared `glasswing` network.
- shared Docker images, volumes, registries, caches, `/mnt/storage`, `/mnt/cold`.
- Homepage, Uptime Kuma, Beszel, Portainer, WUD, Vector, OTel Collector, OpenObserve.
- all unrelated Glasswing services.
- independent Mac-local inference.
- historical vLLM benchmarks and migration documentation.
- `/mnt/storage/models/tei`.

## 7. Scoped removal procedure after explicit acceptance

1. Re-run read-only `docker ps -a`, `docker images`, `docker network inspect glasswing`, scoped reference searches, `readlink`, `du`, and checksums.
2. Confirm no running vLLM container, no NInfer failure, and no ComfyUI in-flight job.
3. Stop nothing else; no `docker system prune`, no broad `docker volume rm`, no recursive deletion of `/mnt/storage/models`.
4. `docker rm` only six verified `glasswing-vllm-*` containers.
5. `docker image rm vllm/vllm-openai:latest` only after no container references it.
6. Remove `stacks/vllm` and `.opencode/plugins/vllm-autoswitch.ts` only after references are removed.
7. Remove only vLLM-only config/keys/monitors after key-name and endpoint verification.
8. Remove only the four listed model directories after no symlink/no reference checks and rollback decision.
9. Record pre/post `df`, `docker images`, `docker ps -a`, and actual reclaimed bytes.
10. Run `make check STACK=ninfer`, NInfer inference smoke test, ComfyUI smoke test, `make doctor`, and `make access-check`.

## 8. Owner acceptance

This manifest is **not** acceptance. Explicit approval must state that all Phase 12 prerequisites are met and approve this exact scoped list. No item has been deleted.
