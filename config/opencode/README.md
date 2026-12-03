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

The config defines two providers, both backed by the same NInfer instance:

| Provider | Base URL | Key | Purpose |
|----------|----------|-----|---------|
| `ninfer` | `http://192.168.68.62:18080/v1` | `NINFER_API_KEY` | Direct access, no cost tracking |
| `litellm` | `http://192.168.68.62:3035/v1` | `LITELLM_MASTER_KEY` | Routed through LiteLLM proxy for spend/cost tracking |

The default model is `litellm/qwen3.8-27b` (tracked). Switch to
`ninfer/qwen3.8-27b` for direct access without the LiteLLM hop.

Both providers expose the same two models:

- `qwen3.8-27b` — primary (DFlash2 K7, ~140 TPS decode)
- `qwen3.6-27b` — backup (MTP, native failback via NInfer's model switch)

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

## Switching providers

In OpenCode, use `/models` to switch between:

- `litellm/qwen3.8-27b` — default, spend tracked in LiteLLM Admin UI
- `ninfer/qwen3.8-27b` — direct, no tracking
- `litellm/qwen3.6-27b` / `ninfer/qwen3.6-27b` — backup model
