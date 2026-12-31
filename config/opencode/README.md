# OpenCode configuration — tracked snapshot

`opencode.example.json` is a **sanitized copy** of the active host config at
`~/.config/opencode/opencode.json`. It is checked into git so the model IDs,
context limits, MCP endpoints, and provider wiring are reviewable and
restorable.

It is deliberately not a symlink. The config is **key-free**: agentgateway
accepts any bearer (the gateway injects the real NINFER_API_KEY upstream), so
the snapshot carries a single placeholder (`REPLACE_WITH_API_KEY`) and no keys
are ever stored in the repo.

## Providers

`glasswing` is the only provider — agentgateway fronting NInfer
(`http://192.168.68.62:30105/v1`, OpenAI-compatible):

| Provider | Base URL | Key | Purpose |
|----------|----------|-----|---------|
| `glasswing` | `http://192.168.68.62:30105/v1` | any bearer (gateway injects the real key) | Canonical LLM path (MCP + LLM in one gateway) |

The default model is `glasswing/qwen4-35b-a3b-gsq-iq3xxs-uncensored`.

Registered gateway models (`llm.models`):

- `qwen4-35b-a3b-gsq-iq3xxs-uncensored` — uncensored GSQ-RCO IQ3_XXS + BF16 n-gram table
- `muse-glimmer-1.5-30b-iq3xxs` — dense 30B, 1M context

Only the **resident** model is loaded (single RTX 4090); a non-resident name
returns `model ... not found` at the backend until switched.

History: the `litellm` provider (`:3035`, spend tracking) and the direct
`ninfer` provider (port 18080/18086, no tracking) are retired — agentgateway
is the single canonical path (user direction 2026-12-31).

## Plugins

`plugins/ninfer-autoswitch.ts` is a tracked copy of the global OpenCode plugin
at `~/.config/opencode/plugins/ninfer-autoswitch.ts`. It manages VRAM
exclusivity for the uncensored-art stack: selecting the `uncensored-art` model
boots the stack; selecting any other model stops it.

NInfer model residency is NOT plugin-managed. Switching is GitOps-native
(`make ninfer-switch` in glasswing-k8s), and `switch-model.sh` syncs this
host config's default model to the resident model afterwards, so OpenCode
works from any directory.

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
- writes the result with mode `0600` and verifies it parses as JSON
- no key prompts: the config is key-free (any bearer works)

Optionally supply a real bearer via environment:

```bash
OPENCODE_API_KEY='...' ./scripts/restore-opencode-config.sh
```

## Switching models

Switch the resident model GitOps-native (single GPU — one resident model):

```bash
cd /home/ravik/src_git/glasswing-k8s
make ninfer-list
make ninfer-switch MODEL=qwen4-35b-a3b-gsq-iq3xxs-uncensored
```

`switch-model.sh` regenerates the ninfer ConfigMap, commits + pushes, Flux
reconciles, waits for the rollout, verifies a real completion through the
gateway — and **syncs this host config's default model** to the resident model,
so OpenCode picks it up from any directory (running sessions reload live via
the config watcher). Full guide: glasswing-k8s `docs/ninfer-model-switch.md`.