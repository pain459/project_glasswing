# vLLM — LLM Inference (replaces Ollama)

vLLM serves Qwen 3.8 27B (primary) and Qwen 3.6 27B (failback) on the RTX 4090.
Replaces Ollama for all chat completions. Embeddings are handled by TEI (see `stacks/tei/`).

## Architecture

**Option C: one container per model, exactly one running at a time.**

| Model | Container | Compose profile | Port | Role |
|-------|-----------|-----------------|------|------|
| Qwen 3.8 27B | `glasswing-vllm-qwen38` | default | 3043 | Primary |
| Qwen 3.8 27B (4-bit KV) | `glasswing-vllm-qwen38-4bit` | `alt-4bit` | 3043 | Primary, alt profile |
| Qwen 3.6 27B | `glasswing-vllm-qwen36` | `failback` | 3044 | Failback |
| Qwen 3.6 27B (4-bit KV) | `glasswing-vllm-qwen36-4bit` | `failback-4bit` | 3044 | Failback, alt profile |
| Nemotron 3 Nano 4B FP8 | `glasswing-vllm-nemotron` | `lightweight` | 3045 | Lightweight / 256K |
| Devstral Small 2 24B AWQ 4-bit | `glasswing-vllm-devstral` | `devstral` | 3047 | Coding agent / 96K k8v4 |

Profiles are **alternative backend configs of the same served model ID**, not
separate models. Both 3.8 services serve `qwen3.8-opencode`; both 3.6 services
serve `qwen3.6`. OpenCode's model selector therefore shows one entry per model,
not one per profile.

Only the OpenCode-preferred model runs; every other registered container is
**stopped**, not slept. A slept container still holds weights in VRAM, which is
how a small Nemotron starved the 27B into `torch.OutOfMemoryError`. A switch is
a process restart (~40 s with warm page cache, ~100-105 s cold) rather than a
~2 s sleep/wake; LiteLLM retries cover that window so in-flight requests survive
it (see *Session continuity across a switch*).

## Commands

```bash
# Start vLLM (primary model)
make up STACK=vllm

# Validation runs automatically after `make up`; to rerun it alone:
./stacks/vllm/post-up.sh

# Enforce the invariant against OpenCode's configured .model
make vllm-sync
make vllm-status                 # read-only view of running vs awake

# List available models
make vllm-model list

# Show current model
make vllm-model current

# Switch to failback (both are 131K)
make vllm-model MODEL=qwen3.6

# Switch back to primary
make vllm-model MODEL=qwen3.8-opencode

# Opt-in 4-bit KV profiles (same model ID, more KV/VRAM headroom)
make vllm-model MODEL=qwen3.6-4bit
make vllm-model MODEL=qwen3.8-4bit

# GPU mode switching
make gpu-comfyui    # stop vLLM, start ComfyUI
make gpu-vllm       # stop ComfyUI, start the default vLLM model
make gpu-status     # show who owns the GPU
```

### Exclusivity

Exactly one vLLM container may run: the one OpenCode is configured to use
(`.model` in `~/.config/opencode/opencode.json`, provider prefix stripped).
Every other registered model is **stopped, not slept** — a slept container still
holds weights in VRAM, which is how a small Nemotron starved the 27B into
`torch.OutOfMemoryError` and dropped live sessions.

- `reconcile-model.sh` is the enforcement point. It resolves the preference,
  stops every other registered container, starts the target if needed, and
  verifies that exactly one container is running and awake on the model's port.
  - When the preference came from OpenCode (a served model ID such as
    `qwen3.8-opencode`, not a KV variant), any running, awake container serving
    that model's port is accepted.
  - Passing a variant explicitly (`reconcile-model.sh qwen3.8-4bit`) enforces
    that exact container.
  - It evicts ComfyUI before enforcing: an idle ComfyUI CUDA context still holds
    ~390 MiB and was enough to starve a cold vLLM start.
  - It pins `docker update --restart=no` on every registry container.
    Containers created before the `restart: "no"` change kept the old
    `unless-stopped` policy and would restart-loop into an OOM.
- `switch-model.sh` stops the outgoing model before starting the target.
  Containers that are `restarting`, unresponsive, or share the target port are
  stopped as well. A container that is merely still starting is not restarted.
  After a successful switch it warms the model (short decode, tool call, and a
  long prefill) so Triton JIT compilation happens before the first client
  request instead of inside it.
- `gpu-mode.sh vllm` stops every vLLM model before handing the GPU to the
  default; `gpu-mode.sh comfyui` stops all vLLM before starting ComfyUI.
- `stacks/vllm/pre-up.sh` runs before every `make up`, `update`, `rebuild` and
  `restart` of this stack. It evicts ComfyUI and calls
  `gpu-mode.sh prepare-vllm` with the services Compose resolved.
- `stacks/vllm/post-up.sh` reconciles first, then validates the model that is
  actually running, so `make up STACK=vllm` restores the invariant on every
  deploy.

Calling `docker compose up` directly bypasses these hooks: use
`make up STACK=vllm` or `make vllm-model MODEL=...`. Enforcement runs on deploy
and on model switches; continuous enforcement between deploys needs a scheduled
`make vllm-sync`.

All vLLM services set `restart: "no"`, overriding the `unless-stopped` default
from `../base.yaml`. A start that cannot allocate VRAM now fails once instead of
restart-looping; recover with `make vllm-model MODEL=<name>`. Consequence: vLLM
does not come back by itself after a host reboot — run `make vllm-sync` (or
`make gpu-vllm`) after boot. Because the policy lives on the container, not in
the file, `reconcile-model.sh` re-applies `restart=no` to any older container it
finds.

### Session continuity across a switch

A switch is a graceful stop plus a cold start, so requests issued during the
window see connection refused until the new container listens. Measured on this
host: ~40 s with the weights in the page cache, ~100-105 s on a true cold start.

LiteLLM (`stacks/litellm/litellm_config.yaml`) rides that out instead of
returning 500 and ending the OpenCode session:

- `litellm_settings.num_retries: 16`
- `router_settings.retry_after: 8` (seconds)

LiteLLM 1.108.1 caps exponential backoff at `MAX_RETRY_DELAY = 8 s`, so the
window is roughly `num_retries × 8 s` ≈ 128-140 s. This was verified end to end
by stopping the running vLLM container, issuing a LiteLLM request, and starting
the container again: the request returned HTTP 200 after ~50 s instead of 500.

Note that `retry_after` is read from `router_settings`; the per-deployment
`RetryPolicy` in this LiteLLM version has no `BackoffFactor` field.

## OpenCode model selector

All six registry models are first-class in LiteLLM and OpenCode:

```
litellm/qwen3.8-opencode   # k8v4, 131K, default
litellm/qwen3.8-4bit       # 4-bit KV, same served ID, larger KV/context
litellm/qwen3.6            # failback, k8v4, 131K
litellm/qwen3.6-4bit       # failback, 4-bit KV
litellm/nemotron-nano      # NVIDIA Nemotron 3 Nano 4B FP8, 256K
litellm/devstral           # Devstral Small 2 24B AWQ 4-bit, 96K k8v4, Mistral coding agent
```

The two KV variants share a port and a served model ID with their k8v4
sibling; only `--kv-cache-dtype` differs. They are exposed as separate
LiteLLM `model_name`s (`qwen3.8-4bit` forwards to upstream
`openai/qwen3.8-opencode`) so the selector can distinguish them. Selecting a
variant in OpenCode makes the autoswitch plugin compare the selected
**container** (`docker inspect`), not just the port, so the right profile is
loaded — the port alone cannot tell k8v4 from 4-bit.

Caveat: a direct API call to a variant alias does **not** switch the profile.
LiteLLM just forwards to the model ID, and the request still succeeds on
whichever profile is loaded. Only OpenCode selection (via the plugin) or
`make vllm-model MODEL=<variant>` changes the backend.

Pick with `/models` in the TUI, or `opencode run --model litellm/qwen3.6 "..."`
for a one-off run. Restart the TUI (or `/reload`) after editing
`~/.config/opencode/opencode.json` so the new model entries appear. Both
clients cap input at 122,880 tokens (131,072 − 8,192 output reserve);
auto-compaction at 80% is unchanged. `nemotron-nano` is the exception: its
served context is 256K, and the OpenCode entry caps input at 253,952.

### Automatic backend switching

Model selection is wired to the backend through the project-local plugin
`.opencode/plugins/vllm-autoswitch.ts`. It hooks OpenCode's `context`,
`compaction`, `generate`, and `title` stages for the `litellm` provider, so a
sleeping model is woken **before** the request is dispatched (including
sub-agents, compaction, and title generation). Behavior:

- Reads `stacks/vllm/model-registry.yaml` to map a model ID to its port and
  container.
- Checks `http://<host>:<port>/is_sleeping` (LAN IP, not `127.0.0.1` — see the
  note below). If the container is stopped or unreachable, it is treated as
  asleep and started.
- When several registry entries share a port (the KV variants), it inspects the
  selected entry's **container** with `docker inspect` first, because
  `/is_sleeping` cannot say which profile is loaded. A stopped container means
  the selected profile must be switched to.
- If asleep or the wrong profile, runs `make -C <repo> vllm-model MODEL=<model>`.
  That stops the currently running model, starts the requested one, and warms
  it (~40 s with warm page cache, ~100-105 s cold; nemotron-nano ~27 s).
  Concurrent prompts for the same model are serialized, and LiteLLM's retry
  window covers the swap for requests already in flight.

The plugin is **project-local**: OpenCode discovers it only when launched from
the repository directory (e.g. the TUI started in `/home/ravik/src_git/project_glasswing`).
A session that was already open before the plugin was added must be restarted
(or `/reload`) to pick it up. One-off `opencode run` from the repo loads it
automatically. Sessions started elsewhere (e.g. the background `opencode serve
--service` rooted at `/home/ravik`) do **not** load it.

Host IP resolution for the sleep check: `GLASSWING_HOST_IP` env var →
`stacks/infisical/.env` (`GLASSWING_HOST_IP` / `HOST_IP`) → `192.168.68.62`.
`127.0.0.1:3043/is_sleeping` does not work because the probe runs on the host
while vLLM is inside the container.

Manual fallback (if the plugin is not loaded or a wake fails):

```bash
make vllm-model MODEL=qwen3.6
make vllm-model MODEL=qwen3.8-opencode
```

## Adding a New Model

1. **Download weights:**
   ```bash
   HF_TOKEN=hf_... huggingface-cli download org/model-name \
     --local-dir /mnt/storage/models/<name>
   ```

2. **Add a service block** to `compose.yaml` (copy an existing one, change
   the model path, container name, port, and served-model-name).

3. **Add a registry entry** to `model-registry.yaml`.

4. **Expose it in LiteLLM** (`stacks/litellm/litellm_config.yaml`): add a
   `model_name` + `litellm_params` block pointing at the new container's
   `api_base`. For a KV variant of an existing model, keep the upstream
   `model: openai/<served-id>` and use a distinct `model_name`.

5. **Add it to OpenCode** (`~/.config/opencode/opencode.json`,
   `providers.litellm.models`): the provider uses an explicit model map, so a
   new LiteLLM entry is not discovered automatically. Give it `limit`, `body`,
   and `cost` like its siblings.

6. **Start and switch:**
   ```bash
   make up STACK=vllm
   make vllm-model MODEL=<name>
   ```

7. **Restart OpenCode** (or `/reload`) so the new model entry and the
   autoswitch plugin's registry view are current. Until then, switch it
   manually with `make vllm-model MODEL=<name>`.

## Context Window (KV cache)

Ollama's 131K context is fully recoverable — the earlier 40K ceiling was a
*default KV sizing* artifact, not a hardware limit. With INT4 weights (~17.6 GiB)
and 1.78 GiB of peak activation, vLLM 0.34.0 leaves ~3.8 GiB for KV. A 4-bit KV
dtype fits 131,072 tokens in ~2.4–3.4 GiB.

| Setting | Value | Why |
|---|---|---|
| `--kv-cache-memory-bytes` | `3700000000` | Bypasses the conservative "extensible KV cache" reservation, which otherwise caps a 27B model at ~80K tokens even with 4-bit KV. Ignores `--gpu-memory-utilization`. |
| `--max-model-len` | `131072` | Matches Ollama's `num_ctx`. |
| `--kv-cache-dtype` | `turboquant_k8v4` | FP8 keys + 4-bit values, +1.17% PPL. |
| `--max-num-batched-tokens` | `1024` | Keeps single-request prefill bounded. |
| `--max-num-seqs` | `1` | Single concurrent request (personal stack). |

Do **not** use `--cpu-offload-gb 6`: KV grows to 223K tokens but generation
collapses to ~4.5 tok/s. Do **not** use `--kv-offloading-backend native`: it
shrinks GPU KV to ~1.6 GiB and startup fails with
`ValueError: To serve at least one request with the model's max seq len (131072)`.

All four Qwen services also set
`PYTORCH_CUDA_ALLOC_CONF=expandable_segments:True`. It reduces allocator
fragmentation when ComfyUI or another process holds a slice of VRAM, which
removes the repeated `CUDACachingAllocator ... memory allocation failed with OOM
on device 0` warnings seen at startup. `/sleep` and `/wake_up` still work with
it enabled.

### KV profiles

Both models have identical KV geometry (64 layers = 48 linear + 16 full
attention, 4 KV heads, `head_dim 256`), so the same byte budgets apply.

| Model | Profile | Service | `--kv-cache-dtype` | KV bytes | Context | PPL cost | KV tokens |
|---|---|---|---|---|---|---|---|
| 3.8 | default | `vllm-qwen38` | `turboquant_k8v4` | 3.7e9 | 131072 | +1.17% | 132,971 (1.01×) |
| 3.8 | `alt-4bit` | `vllm-qwen38-4bit` | `turboquant_4bit_nc` | 3.5e9 | 131072 | +2.71% | 179,220 (1.37×) |
| 3.6 | `failback` | `vllm-qwen36` | `turboquant_k8v4` | 3.7e9 | 131072 | +1.17% | 132,971 (1.01×) |
| 3.6 | `failback-4bit` | `vllm-qwen36-4bit` | `turboquant_4bit_nc` | 3.5e9 | 131072 | +2.71% | 179,220 (1.37×) |

Each model's two profiles bind the same port (3043 / 3044) and serve the same
model ID. The alt services carry a network alias matching the primary container
name, so LiteLLM container DNS keeps working. Never run two profiles of the same
model together — they share a port and the GPU. Use `make vllm-model` (it stops
the active model and starts the target with the right profile):

```bash
make vllm-model MODEL=qwen3.6          # 3.6, k8v4
make vllm-model MODEL=qwen3.6-4bit     # 3.6, 4-bit KV
```

LiteLLM also exposes each profile under its own `model_name`
(`qwen3.8-4bit`, `qwen3.6-4bit`), and the plugin switches containers when one is
selected in OpenCode. A direct API call to the alias does not switch profiles —
it forwards to the shared model ID and succeeds on whatever profile is loaded.

Or directly:

```bash
# Compose cannot stop a resident model on its own, so go through the pre-up guard:
make up STACK=vllm
```

### Measured (2026-11-22, RTX 4090, 200 output tokens, temperature 0)

| Model | Config | Context | Speed | 80K recall | 100K recall |
|---|---|---|---|---|---|
| 3.8 | old (`fp8`, 40960) | 40,960 | 53.9 tok/s | — | — |
| 3.8 | `turboquant_k8v4` | 131,072 | 54.0 tok/s | PASS | PASS |
| 3.8 | `turboquant_4bit_nc` | 131,072 | 52.9 tok/s | PASS | — |
| 3.6 | `turboquant_k8v4` | 131,072 | 51.0 tok/s | PASS | — |
| 3.6 | `turboquant_4bit_nc` | 131,072 | 50.0 tok/s | PASS | — |

Tool calls and thinking-off verified on both profiles. Long-context prefill is
slow (100K-token prompt ≈ 60s first response) — inherent to a 27B model on a
4090, also true of Ollama. The client uses a 122,880-token context limit
(131,072 − 8,192 output reserve) so a full request never exceeds the server.

## Thinking Mode

Qwen 3.5/3.8 chat templates default to **thinking ON**. OpenCode sends
`reasoning_effort: none`, but LiteLLM's `drop_params: true` drops it, so vLLM
never sees it and the model emits visible `<think>...</think>` reasoning on
every turn (a trivial `2+2` returned 25 tokens of reasoning instead of `4`).
This wastes output tokens and, more importantly, inflates the conversation
history that gets fed back on every subsequent request — the main driver of
premature context exhaustion.

Both Qwen services start with:

```
--default-chat-template-kwargs '{"enable_thinking": false}'
```

This is a server-side default; request-level `chat_template_kwargs` still take
precedence. Verified after restart: plain answer is `'4'` in 2 completion
tokens, and XML tool calls still work.

## Tool Calling

OpenCode (and any OpenAI-compatible client that sends `tool_choice: "auto"`)
requires vLLM to be started with **both**:

- `--enable-auto-tool-choice`
- `--tool-call-parser qwen3_xml`

The Qwen 3.8/3.6 chat templates emit XML-style `<tool_call>` blocks, so
`qwen3_xml` is the matching parser (aliased to `Qwen3EngineToolParser` in vLLM
0.34.0). Without these flags vLLM returns:

```
"auto" tool choice requires --enable-auto-tool-choice and --tool-call-parser to be set
```

All four Qwen services carry the same flags. When Nemotron is added, give it a
parser appropriate to its own tool-call format — do not copy the Qwen parser.

## Sleep Mode

vLLM sleep mode is enabled via `--enable-sleep-mode` + `VLLM_SERVER_DEV_MODE=1`.
The `/sleep` and `/wake_up` endpoints are **dev-only** and should only be
exposed on trusted networks.

- **Level 1** (default): weights offloaded to CPU RAM, KV cache discarded.
  Wake time ~2s for 27B models.
- **Level 2**: weights discarded. Wake time ~15s (reload from disk).

Measured Level 1 on this host (nemotron-nano, 2026-11-30):

| State | GPU used | Engine RSS (host RAM) |
|---|---|---|
| Awake | 12,386 MiB | 2.4 GiB |
| Asleep | 786 MiB | 7.7 GiB |

`/wake_up` returned in 0.35 s and inference worked immediately. Sleep therefore
does what it advertises: weights stay in RAM and VRAM is released.

**Switching does not use sleep, by design.** A sleeping container still reserves
~0.8 GB of CUDA context. The awake 27B uses ~22.9 GB of 24.5 GB, leaving only
~1.1 GB, so one sleeping neighbour fits but two would reintroduce the OOM that
dropped sessions. KV profiles also share a port and can never be resident
together. Every switch is therefore a stop + start (~40 s warm page cache,
~100-105 s cold), and LiteLLM's retry window covers the gap. `/sleep` is kept
enabled only for validation and manual use.

## Storage

Model weights: `/mnt/storage/models/`
- `qwen3.8-27b-int4/` — Qwen 3.8 27B INT4
- `qwen3.6-27b-awq-int4/` — Qwen 3.6 27B AWQ INT4

## Consumers

All consumers go through LiteLLM (`:3035`), which points to vLLM:
- OpenCode → LiteLLM → vLLM
- Open WebUI → LiteLLM → vLLM
- AnythingLLM → LiteLLM → vLLM
- Situation → LiteLLM → vLLM
- Dagu → LiteLLM → vLLM

Open Notebook talks **directly** to vLLM (chat) and TEI (embeddings),
not through LiteLLM.
