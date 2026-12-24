# OpenCode configuration — tracked snapshot

`opencode.example.json` is a **sanitized copy** of the active host config at
`~/.config/opencode/opencode.json`. It is checked into git so the model IDs,
context limits, MCP endpoints, and provider wiring are reviewable and
restorable.

It is deliberately not a symlink, and it must never contain a real API key.
Two API keys are stored as placeholders:

```
REPLACE_WITH_NINFER_API_KEY       # direct NInfer provider
REPLACE_WITH_LITELLM_MASTER_KEY   # LiteLLM proxy provider
```

## Providers

`litellm` is the only provider. Every NInfer model is reached through it:

| Provider | Base URL | Key | Purpose |
|----------|----------|-----|---------|
| `litellm` | `http://192.168.68.62:3035/v1` | `LITELLM_MASTER_KEY` | Spend/cost tracking, retry window across model switches |

The default model is `litellm/qwen4-35b-a3b-ud`.

The `litellm` provider exposes four models:

- `qwen4-35b-a3b-ud` — UD-IQ4_XS, MTP width 2 (~210-225 TPS decode)
- `qwen4-35b-a3b-gsq` — GSQ-RCO IQ3_S, MTP width 2 (~243-257 TPS warm decode)
- `qwen4-35b-a3b-gsq-iq3xxs-uncensored` — uncensored GSQ-RCO IQ3_XXS + BF16 n-gram table
- `muse-glimmer-1.5-30b-iq3xxs` — dense 30B, 1M context (`kv-dtype=int8`)

A direct `ninfer` provider (formerly port 18080, no tracking) was removed on
2026-12-05. It bypassed spend tracking and duplicated the litellm route. Do not
reintroduce it: two paths to the same model means two things to keep in sync,
and the untracked one silently loses cost data.

## Plugins

`plugins/ninfer-autoswitch.ts` is a tracked copy of the global OpenCode plugin
at `~/.config/opencode/plugins/ninfer-autoswitch.ts`. It maps a selected model
ID to its NInfer backend container and runs `make ninfer-model MODEL=<id>` so
exactly one NInfer container holds the GPU.

The host copy is what actually executes; this one is the reviewable source of
truth. When you add a model, update `NINFER_MODELS` in BOTH places — a model
missing from the host copy makes autoswitch a silent no-op, and the symptom is
LiteLLM's `Invalid model name passed in model=...` even though the backend is
correctly configured.

Install on a new host:

```bash
cp config/opencode/plugins/ninfer-autoswitch.ts ~/.config/opencode/plugins/
```

## Refresh the snapshot

From the repository root:

```bash
./scripts/sync-opencode-config.sh              # host -> repo, redacted
DRY_RUN=1 ./scripts/sync-opencode-config.sh    # preview only
```

The sync script:

- reads `OPENCODE_SOURCE` (default `~/.config/opencode/opencode.json`)
- redacts keys that look like secrets and any `sk-`/`hf-`/`ghp-`/`github_pat_`/`Bearer` values
- writes `config/opencode/opencode.example.json` with mode `0644`
- refuses to write if a secret pattern survives redaction

Override the destination with `OPENCODE_TRACKED` if needed.

## Restore on a new host

```bash
./scripts/restore-opencode-config.sh
```

The restore script:

- copies the tracked snapshot to `OPENCODE_TARGET` (default `~/.config/opencode/opencode.json`)
- backs up an existing config first
- prompts for the NInfer API key and LiteLLM master key (not echoed, never written to the repo)
- substitutes the matching placeholders in the copied file
- writes the result with mode `0600` and verifies it parses as JSON

Both keys can also be supplied via environment variables:

```bash
NINFER_API_KEY='...' LITELLM_MASTER_KEY='...' ./scripts/restore-opencode-config.sh
```

## Keys

| Key | Where to find it | Used by |
|-----|-----------------|---------|
| `NINFER_API_KEY` | Infisical `/ninfer` (hex, 64 chars) | `ninfer` provider (direct) |
| `LITELLM_MASTER_KEY` | Infisical `/litellm` (`sk-litellm-glasswing-...`) | `litellm` provider (tracked) |

The LiteLLM proxy itself uses `NINFER_API_KEY` (injected into its container
environment) to authenticate to NInfer. The `LITELLM_MASTER_KEY` is only used
by clients talking to the LiteLLM proxy.

## Switching models

In OpenCode, use `/models` to switch between:

- `litellm/qwen4-35b-a3b-ud` — spend tracked in LiteLLM Admin UI
- `litellm/qwen4-35b-a3b-gsq` — GSQ-RCO IQ3_S
- `litellm/qwen4-35b-a3b-gsq-iq3xxs-uncensored` — uncensored Qwen4 IQ3_XXS
- `litellm/muse-glimmer-1.5-30b-iq3xxs` — 1M-context Muse Glimmer 1.5 30B

Switching a model triggers the autoswitch plugin, which reconciles the NInfer
containers. Note that OpenCode reuses the previous agent's model selection when
you switch agents, so the backend may briefly reflect the prior agent's model.
