# Glasswing Dreaming — Agent Dreaming / Offline Memory Consolidation

The dreaming cycle is the third leg of the Glasswing memory trifecta:

1. **Open Notebook** — the ledger (long-term memory, searched by agents)
2. **Serena** — repository symbols (code intelligence)
3. **Dreaming** — this stack: nightly offline consolidation that keeps the
   ledger worth reading

Each cycle reads the ledger, consolidates `Session`/`Checkpoint` notes
into `Digest` notes with provenance (every claim cites source note IDs), marks
the absorbed sources `Status: superseded` (**never deletes**), refreshes the
notebook's `Index` note, and records state in the dedicated `dreaming`
control notebook (`Dream State - <notebook>`, `Dream Log - <date>`).

Design references: `Ref - project_glasswing - Agent Dreaming Research` and
`Decision - project_glasswing - Agent Dreaming Integration` in Open Notebook.

## How it runs

- **Schedule:** `stacks/dagu/dags/dreaming.yaml` — nightly `30 3 * * *`.
- **Manual:** `make dream` (see below). The same DAG is also runnable on
  demand from the Dagu UI at `:3014`.
- **Model:** uses whichever model is **actively loaded on the GPU**. The
  dreamer probes running NInfer containers
  (`glasswing-ninfer-{qwen4ud,qwen4gsq,qwen4gsq3xxsunc,museglimmer}` on
  `:8080`); if one has a loaded model, that model is used. If nothing is
  loaded, it loads `DREAM_LOAD_MODEL` (default `qwen4-35b-a3b-gsq` —
  Qwen4 35B MoE GSQ-RCO IQ3_S) via NInfer's resume/load endpoint and waits
  for residency to confirm. `DREAM_MODEL=<id>` always forces a model.
- **Inference path:** agentgateway (OpenAI-compatible, :30105/v1) under the model name, falling
  back to direct NInfer when the gateway route is down.
- **Container discipline:** the dreamer never starts/stops containers — it
  only uses an already-running NInfer container. If none is running, the
  cycle skips with a log line. If a model load cannot be confirmed, the
  first inference may cold-start via NInfer's `auto_resume`.

## Modes

| Mode | Inference | Writes | Use for |
|---|---|---|---|
| `full` (default) | yes | yes | nightly cycle |
| `dry-run` | yes | no | preview a cycle end-to-end |
| `plan-only` | no | no | check detection/enumeration safely |

Notes must be **at least `DREAM_MIN_AGE_DAYS` old** to be consolidated (default **0** — user-set 2026-12-20, so every active Session/Checkpoint note is a candidate). Canonical notes (Decision/Ref/Code Map/Gotcha/Runbook/Index) are never absorbed — only episodic Session/Checkpoint memory. Caveat: a note absorbed while still in flight won't have later updates re-digested; the 03:30 schedule and the AGENTS.md §14 "update digests in place" rule cover this.

## Manual triggers

```bash
make dream                          # full cycle (uses loaded GPU model, or loads DREAM_LOAD_MODEL)
make dream DREAM_MODE=plan-only     # safest first run (no inference, no writes)
make dream DREAM_MODE=dry-run       # full pipeline, zero writes
make dream DREAM_MODEL=qwen4-35b-a3b-gsq-iq3xxs-uncensored  # force a specific model
make dream DREAM_NOTEBOOKS=langserv # ad-hoc subset
make dream DREAM_EXCLUDE=esp32_worldclock
```

## Configuration (env vars, defaults)

| Var | Default | Meaning |
|---|---|---|
| `OPEN_NOTEBOOK_URL` | `http://open_notebook:5055` | ledger REST API |
| `OPEN_NOTEBOOK_PASSWORD` | — (required) | Bearer token |
| `GATEWAY_URL` | `http://mcp-gateway:3000` | preferred inference path (agentgateway) |
| `GATEWAY_MASTER_KEY` | — | gateway auth (optional; agentgateway accepts any bearer) |
| `NINFER_API_KEY` | — | residency probe + direct fallback |
| `NINFER_CANDIDATES` | four container URLs (the 4 surviving NInfer profiles) | resident-container probe list |
| `DREAM_MODEL` | auto | force a model id (overrides loaded-model detection) |
| `DREAM_LOAD_MODEL` | `qwen4-35b-a3b-gsq` | model to load when nothing is on the GPU |
| `DREAM_NOTEBOOKS` / `DREAM_EXCLUDE` | all / none | notebook selection |
| `DREAM_MIN_AGE_DAYS` | 0 | consolidate Session/Checkpoint notes at least this old (0 = all active ones) |
| `DREAM_MAX_NOTES` | 30 | per-notebook candidate cap |
| `DREAM_MAX_CALLS` | 8 | LLM calls per cycle |
| `DREAM_TIMEOUT` | 3600 | wall-clock deadline |
| `DREAM_CONTROL_NOTEBOOK` | `dreaming` | control-plane notebook name |

## Guarantees

- Never deletes notes — only supersedes (marks + `Superseded-By` link).
- Never starts/stops containers. Uses the GPU model that is already loaded;
  otherwise loads `DREAM_LOAD_MODEL` and infers. Interactive requests may
  queue behind the dream on NInfer's single-concurrency slot.
- Idempotent: absorbed note IDs are tracked in `Dream State`, so re-runs do
  not re-digest.
- Defensive secret redaction before any note content reaches the model.
- Rollback is one command: remove the DAG file, `docker image rm
  glasswing/dreaming:latest`. Nothing else is touched.

## Secrets

`secrets.list` reuses `OPEN_NOTEBOOK_PASSWORD` (/open-notebook),
`NINFER_API_KEY` (/ninfer), `GATEWAY_MASTER_KEY` (legacy /litellm Infisical path). They must exist
under the `/dreaming` Infisical path:

```bash
./scripts/infisical-register.sh /dreaming stacks/dreaming/dreaming-config.registry
```

`dreaming-config.registry` is gitignored (local copy only; Infisical is the
source of truth).