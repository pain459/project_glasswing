---
name: NInfer Model Onboarding
description: Onboard a new NInfer model into Glasswing — research the artifact, verify checksums, decide serving parameters, download, write every config file, and verify it serves. Use when the user asks to "add a model", "onboard a model", "serve X on NInfer", or names a Hugging Face model repo they want running locally.
---

# NInfer Model Onboarding

Take a model from "I want to run this" to "it serves through LiteLLM and is
benchmarked". Research and judgment live here; mechanical file edits live in
`scripts/ninfer-onboard.sh`.

## Division of labour

| Concern | Owner |
|---|---|
| Research the artifact, pick parameters, verify, benchmark | **this skill** |
| Write the 10 files, patch reconcile, update both plugin copies | `scripts/ninfer-onboard.sh` |

Do not hand-edit the files the script owns. Do not ask the script to make
decisions it cannot make.

## Hard constraints

These come from the user and are not negotiable without asking:

1. **Research and propose before downloading.** Never download an artifact
   until the user has approved the plan. Downloads are multi-gigabyte.
2. **Never start a service automatically.** Write configs, then report and
   wait. The user decides when a container starts.
3. **Nothing existing is modified in place.** Additive only. Rollback must be
   one command.
4. **LiteLLM is the only provider path.** Do not reintroduce a direct `ninfer`
   provider. See `config/opencode/README.md`.
5. **One container at a time.** The RTX 4090 fits exactly one resident model.

## Workflow

### Phase 1 — Research (no writes, no downloads)

1. Identify the artifact. Ask the user for the Hugging Face repo if not given.
   Check whether a pre-converted NInfer artifact exists (repos named
   `*-NInfer-v3`, `*-ninfer`), or whether only safetensors/GGUF exist and a
   conversion would be needed.

2. Fetch the upstream `SHA256SUMS` and record:
   - artifact filename, byte size, SHA-256
   - n-gram table filename, byte size, SHA-256 (if the artifact names a table
     rather than embedding it — check the model card)
   - the repo revision commit

3. Check model-family support in the NInfer docs before promising anything:
   - Is speculative decoding supported, and which arm (MTP vs DFlash2)?
   - Is `--ngram-draft-tokens` available for this family?
   - Is device expert residency supported at the target context length?
   - Is there a native context ceiling below what the user wants?

4. Pick the runtime image. Prefer a pinned GHCR release with a digest. Check
   the release notes for the model family — a model added after the pinned
   commit will not load.

5. Choose serving parameters. No silent Qwen4 defaults — every choice below is an
   explicit JSON input to the executor:
   - `kv_dtype` — model/format-specific (e.g. `rk4v4` for Qwen4, `mxfp8` for
     Inkling 2). Confirm against the model card/release notes; wrong dtype
     degrades quality or fails to load.
   - `no_thinking` / `default_reasoning_effort` — set from the model's actual
     reasoning contract. `no_thinking=true` + `none` for models with no control;
     `no_thinking=false` + the right effort level for models that expose it.
   - `spec` / `draft_tokens` — match the supported speculative arm (MTP vs
     DFlash2) and the validated draft count for this family/image.
   - `expert_residency` / `expert_cache_mib` — **MoE only, optional as a pair**.
     Omit both for dense models. When present, `expert_cache_mib` must be an
     explicit integer, never `auto`. `host` is the conservative baseline;
     `device` is faster but unproven at long context on 24 GB.
   - `gdn_state_fp16` — set only when the model family needs it (e.g. Qwen4
     GDN state); omit otherwise.
   - `max_context` — the native ceiling unless the user accepts `--rope-yarn`,
     which changes every answer

6. **Present the plan and stop.** Include: artifact, size, checksums, image,
   parameters, port, profile name, and pricing. Wait for approval.

### Phase 2 — Download (only after approval)

7. Create the target directory under `/mnt/storage/ninfer/models/<slug>/`.

8. Download through the wrapper so the token never reaches argv:

   ```bash
   ./scripts/with-infisical.sh /ninfer stacks/ninfer/secrets.list -- \
     hf download <repo> <file> --local-dir /mnt/storage/ninfer/models/<slug>/
   ```

   `HF_TOKEN` is injected from Infisical `/ninfer`. Report progress roughly
   every two minutes on large artifacts.

9. Verify every SHA-256 against the upstream `SHA256SUMS`. **Do not proceed on
   a mismatch.**

### Phase 3 — Write configs

10. Create the cache mount: `mkdir -p /srv/glasswing/ninfer/cache-<profile>`.

11. Run the executor with the resolved values:

    ```bash
    echo '<json>' | scripts/ninfer-onboard.sh
    ```

    The JSON schema is in the script header. It writes the compose service,
    both `.ini` files, the reconcile branch, the LiteLLM route, the OpenCode
    entry, the `.env.example` block, the `models.lock.json` entry, and updates
    **both** copies of the autoswitch plugin.

12. Fill in the provenance fields the script left as a placeholder in
    `models.lock.json`: artifact repository, revision, filename, bytes,
    SHA-256, quantization, license.

### Phase 4 — Verify

13. Restart LiteLLM so the route loads. The config is bind-mounted but read at
    container start:

    ```bash
    docker restart glasswing-litellm
    ```

14. **Ask the user before starting the model.** Then:

    ```bash
    make ninfer-model MODEL=<model-id>
    ```

15. Confirm from the logs that it actually loaded, not just that `/health`
    answers:

    ```
    weights ready | <size> | <time>
    engine ready | <model> | total <time>
    capacity | KV <n> tokens, ...
    ```

    `/health` reports router health, not model load state.

16. Smoke test through LiteLLM, then benchmark:

    ```bash
    scripts/ninfer-bench.py <model-id> 150000 3
    ```

17. Commit. Include the benchmark numbers in the message.

## The three startup traps

Each of these cost a start cycle during the UD-IQ4_XS bring-up. The script
writes correct values, but if a service fails to start, check these first.

1. **`NINFER_IMAGE_ARCH` must not be set.** The GHCR release image ships
   `multi`; its entrypoint refuses an explicit `sm89` and exits with
   `This image has no sm89 build.` Only the old local `dev/qwen4-dense` build
   needed the override.

2. **`load-on-startup = true` is required per model** in a `--models-preset`
   catalog. Without it the router registers the model and leaves it
   `"unloaded"`. `models-autoload` in `ninfer.ini` does not cover a preset.
   The symptom is a clean exit 0 with no error — it looks like a config parse
   failure and is not.

3. **`expert-cache-mib` must be an explicit integer (MoE only).** With `auto`
   the cache sizes itself from free VRAM before weights finish loading, and
   startup dies with `cudaMalloc failed: out of memory`. For dense models omit
   `expert_residency`/`expert_cache_mib` from the JSON entirely.

## Diagnosing an OOM at weight load

Check GPU contention **before** touching config:

```bash
nvidia-smi --query-compute-apps=pid,used_memory --format=csv
docker ps --format '{{.Names}}' | grep -i ninfer
```

A second container holding ~21 GB produces the identical error and looks
exactly like an artifact-level VRAM problem.

## Drift checks — run these every time

Host config and repo config diverge silently. Nothing detects it automatically.

```bash
# The two plugin copies must be identical.
diff config/opencode/plugins/ninfer-autoswitch.ts \
     ~/.config/opencode/plugins/ninfer-autoswitch.ts

# The host config must define every model it can select.
python3 -c "
import json
h = json.load(open('$HOME/.config/opencode/opencode.json'))
print('default:', h['model'])
print('defined:', list(h['providers']['litellm']['models']))
"
```

A model missing from `NINFER_MODELS` makes autoswitch a silent no-op. The
symptom is LiteLLM's `Invalid model name passed in model=...` with a perfectly
configured backend.

A default model that is not defined under the provider still *works*, because
OpenCode passes the unknown ID through to LiteLLM — but the picker and context
limits will be wrong.

## Reference

- Executor: `scripts/ninfer-onboard.sh`
- Benchmark: `scripts/ninfer-bench.py`
- Reconcile: `stacks/ninfer/reconcile-model.sh` (`make ninfer-model MODEL=<id>`)
- Config snapshot: `config/opencode/README.md`
- Existing profiles to copy from: `stacks/ninfer/config-qwen4ud/`
