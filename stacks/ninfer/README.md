# NInfer

Profile-gated NInfer inference services for Glasswing on the single RTX 4090.
**Exactly one container may run at a time** — every service claims the whole GPU.

## Active profiles

| Model ID | Compose service | Port | Config | Runtime |
|---|---|---:|---|---|
| `qwen4-35b-a3b-ud` | `ninfer-qwen4ud` | 18082 | `config-qwen4ud/` | 2026-12-04.5 |
| `qwen4-35b-a3b-gsq` | `ninfer-qwen4gsq` | 18084 | `config-qwen4gsq/` | 2026-12-06.4 |
| `qwen4-35b-a3b-gsq-iq3xxs-uncensored` | `ninfer-qwen4gsq3xxsunc` | 18086 | `config-qwen4gsq3xxsunc/` | 2026-12-24.2 |
| `muse-glimmer-1.5-30b-iq3xxs` | `ninfer-museglimmer` | 18087 | `config-museglimmer/` | 2026-12-24.2 |

Pinned artifact provenance (repos, revisions, sizes, SHA-256s) lives in
`models.lock.json`. The uncensored Qwen4 profile additionally requires the
38.15 GiB BF16 n-gram table on disk (default `ngram-residency = disk`).

- **Model storage:** `${NINFER_MODEL_DIR:-/mnt/storage/ninfer/models}`, read-only
- **Cache:** `/srv/glasswing/ninfer/cache-<profile>` (created by the Docker daemon on first start)
- **Secrets:** `NINFER_API_KEY` in Infisical `/ninfer`, injected by `scripts/with-infisical.sh`; no key is committed
- **API:** OpenAI-compatible `/v1/chat/completions` and `/v1/models`, `/health`, `/metrics`
- **Provider path:** agentgateway is the only provider path from OpenCode (`glasswing/<model-id>`); the gateway runs in glasswing-k8s (`manifests/mcp-gateway`)

## Switching models

```bash
make ninfer-model MODEL=qwen4-35b-a3b-gsq-iq3xxs-uncensored
make ninfer-status                     # show which container is up + health
```

`reconcile-model.sh` is the single arbitration point: it resolves `NINFER_API_KEY`,
no-ops when the target is already healthy and no other NInfer container is running,
otherwise stops every other NInfer container, starts the target with its compose
profile, waits for `/health`, and verifies the model is listed in `/v1/models`.
The global OpenCode plugin (`~/.config/opencode/plugins/ninfer-autoswitch.ts`,
tracked copy in `config/opencode/plugins/`) manages VRAM exclusivity for the
`uncensored-art` stack only; NInfer residency is switched with `make ninfer-model`
(compose era) or `make ninfer-switch` in glasswing-k8s (k8s era). No resident
process; the agentgateway retry window (16 attempts × 8 s backoff ≈ 128 s)
covers cold starts as a safety net.

Manual compose control (with Infisical injection):

```bash
./scripts/with-infisical.sh /ninfer stacks/ninfer/secrets.list -- \
  docker compose -f stacks/ninfer/compose.yaml --profile qwen4gsq3xxsunc up -d ninfer-qwen4gsq3xxsunc
```

## Onboarding a new model

Use the `ninfer-model` skill plus `scripts/ninfer-onboard.sh` (JSON on stdin,
`--dry-run` first). The executor writes the config dir, compose service,
reconcile branch, `.env.example` vars, `models.lock.json` entry, and never
starts a container.
Create `/srv/glasswing/ninfer/cache-<profile>` (or let Docker create it on first
start), verify SHA-256 against upstream `SHA256SUMS`, register the model with the
gateway (agentgateway llm config + global OpenCode config), then switch with
`make ninfer-model MODEL=<id>`.

## Native lifecycle endpoints

Bearer `NINFER_API_KEY` (or `x-api-key`) required; `/health` is lightweight and
does not wake a suspended model.

- `POST /models/load` `{"model":"<id>"}`
- `POST /models/sleep` `{"model":"<id>"}`
- `POST /models/unload` `{"model":"<id>"}`
- `POST /v1/models/<id>/suspend`
- `POST /v1/models/<id>/resume`
- `GET /v1/models/<id>/residency`
- `GET /models`, `GET /models/sse`

## GPU ownership

NInfer is the sole GPU workload on the RTX 4090 (apart from the separately
reconciled `uncensored-art` stack, which must never run alongside it).
`scripts/gpu-mode.sh status` reports GPU and NInfer state.
