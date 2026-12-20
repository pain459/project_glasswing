# Glasswing Dreaming — Agent Dreaming / Offline Memory Consolidation

The dreaming cycle is the third leg of the Glasswing memory trifecta:

1. **Open Notebook** — the ledger (long-term memory, searched by agents)
2. **Serena** — repository symbols (code intelligence)
3. **Dreaming** — this stack: nightly offline consolidation that keeps the
   ledger worth reading

Each cycle reads the ledger, consolidates aged `Session`/`Checkpoint` notes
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
- **Model:** whichever NInfer model the user currently has selected. The
  dreamer auto-detects the resident container (probes
  `glasswing-ninfer{,-qwen4,-qwen4ud,-inkling2,-qwen4gsq,-qwen38uncensored}`
  on `:8080`), then infers via **LiteLLM** (cost ledger) under that model
  name, falling back to direct NInfer when no LiteLLM route exists.
- **Idle gate:** NInfer runs `max-concurrency = 1`, so the dreamer refuses to
  infer until the resident model reports idle (NInfer auto-suspends after
  `sleep-idle-seconds = 300`, so "suspended" proves ≥5 minutes without
  traffic). Manual runs wait up to `DREAM_WAIT_SECONDS` then skip.
  `DREAM_FORCE=1` bypasses the gate — testing only; interactive requests
  would queue behind the dream.
- **Boot path untouched:** the dreamer never starts/stops containers, never
  touches `reconcile-model.sh`, `models.lock.json`, or the autoswitch plugin.
  If no model container is resident, the cycle skips with a log line.

## Modes

| Mode | Inference | Writes | Use for |
|---|---|---|---|
| `full` (default) | yes | yes | nightly cycle |
| `dry-run` | yes | no | preview a cycle end-to-end |
| `plan-only` | no | no | check detection/enumeration safely |

Notes must be **at least `DREAM_MIN_AGE_DAYS` (30) old** to be consolidated —
matching the AGENTS.md monthly-digest hygiene rule. Fresh notebooks therefore
yield "nothing to consolidate" until their notes mature. To exercise the full
pipeline against recent notes, use `DREAM_MIN_AGE_DAYS=0` with `dry-run`.

## Manual triggers

```bash
make dream                          # full cycle (idle gate enforced)
make dream DREAM_MODE=plan-only     # safest first run
make dream DREAM_MODE=dry-run       # full pipeline, zero writes
make dream DREAM_FORCE=1            # skip idle gate (testing only)
make dream DREAM_NOTEBOOKS=langserv # ad-hoc subset
make dream DREAM_EXCLUDE=esp32_worldclock
```

## Configuration (env vars, defaults)

| Var | Default | Meaning |
|---|---|---|
| `OPEN_NOTEBOOK_URL` | `http://open_notebook:5055` | ledger REST API |
| `OPEN_NOTEBOOK_PASSWORD` | — (required) | Bearer token |
| `LITELLM_URL` | `http://glasswing-litellm:4000` | preferred inference path |
| `LITELLM_MASTER_KEY` | — | LiteLLM auth |
| `NINFER_API_KEY` | — | residency probe + direct fallback |
| `NINFER_CANDIDATES` | six container URLs | resident-container probe list |
| `DREAM_MODEL` | auto | force a model id |
| `DREAM_NOTEBOOKS` / `DREAM_EXCLUDE` | all / none | notebook selection |
| `DREAM_MIN_AGE_DAYS` | 30 | consolidate notes at least this old |
| `DREAM_MAX_NOTES` | 30 | per-notebook candidate cap |
| `DREAM_MAX_CALLS` | 8 | LLM calls per cycle |
| `DREAM_WAIT_SECONDS` | 1800 | idle wait before skipping |
| `DREAM_TIMEOUT` | 3600 | wall-clock deadline |
| `DREAM_CONTROL_NOTEBOOK` | `dreaming` | control-plane notebook name |

## Guarantees

- Never deletes notes — only supersedes (marks + `Superseded-By` link).
- Never starts/stops containers; never contends with interactive inference
  (idle-gated by default).
- Idempotent: absorbed note IDs are tracked in `Dream State`, so re-runs do
  not re-digest.
- Defensive secret redaction before any note content reaches the model.
- Rollback is one command: remove the DAG file, `docker image rm
  glasswing/dreaming:latest`. Nothing else is touched.

## Secrets

`secrets.list` reuses `OPEN_NOTEBOOK_PASSWORD` (/open-notebook),
`NINFER_API_KEY` (/ninfer), `LITELLM_MASTER_KEY` (/litellm). They must exist
under the `/dreaming` Infisical path:

```bash
./scripts/infisical-register.sh /dreaming stacks/dreaming/dreaming-config.registry
```

`dreaming-config.registry` is gitignored (local copy only; Infisical is the
source of truth).