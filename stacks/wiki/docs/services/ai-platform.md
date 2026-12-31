# AI Platform

Local AI inference, agent workflows, observability, and RAG — all running on the RTX 4090.

---

## NInfer

> **Local LLM inference on NVIDIA RTX 4090**

- **URL:** [http://192.168.68.62:18086](http://192.168.68.62:18086)
- **Port:** `:18086` (active default profile; others on `:18082`, `:18084`, `:18087`)
- **Container:** `glasswing-ninfer-qwen4gsq3xxsunc` (one profile-gated container at a time)
- **Stack:** `stacks/ninfer/`

### How it works

NInfer serves OpenAI-compatible chat completions on the RTX 4090. Every model
runs in its own profile-gated service; `make ninfer-model MODEL=<id>` stops all
other NInfer containers and starts the target. Active models: `qwen4-35b-a3b-ud`,
`qwen4-35b-a3b-gsq`, `qwen4-35b-a3b-gsq-iq3xxs-uncensored`, and
`muse-glimmer-1.5-30b-iq3xxs` (1M context, `int8` KV). NInfer is the sole GPU
workload on the RTX 4090; `scripts/gpu-mode.sh status` reports GPU and NInfer
state.

```
Client (Flowise, AnythingLLM, agentgateway/OpenCode)
    │
    │  HTTP POST /v1/chat/completions  (Bearer NINFER_API_KEY)
    ▼
NInfer :18086 (qwen4-35b-a3b-gsq-iq3xxs-uncensored)
```

### GPU passthrough

The container has direct GPU access via NVIDIA Container Toolkit. VRAM is used
for model weights and the KV cache (rk4v4).

### Key endpoints

- `POST /v1/chat/completions` — Chat completion (OpenAI-compatible, Bearer auth)
- `GET /v1/models` — List served models
- `GET /health` — Health check (does not wake a suspended model)

---

## TEI

> **CPU embeddings server**

- **URL:** [http://192.168.68.62:3046](http://192.168.68.62:3046)
- **Port:** `:3046`
- **Container:** `glasswing-tei`
- **Stack:** `stacks/tei/`

Text Embeddings Inference serves `nomic-embed-text-v1.5` embeddings for RAG
workloads (AnythingLLM, Open Notebook) without consuming GPU VRAM.

---

## Flowise

> **Visual AI agent & workflow builder**

- **URL:** [http://192.168.68.62:3002](http://192.168.68.62:3002)
- **Port:** `:3002`
- **Container:** `glasswing-flowise`
- **Stack:** `stacks/flowise/`

### How it works

Drag-and-drop interface for building LLM workflows. Connects to the local NInfer
backend as the model provider. Supports:
- Chat chains with memory
- Tool calling (web search, code execution)
- Document loaders for RAG
- Conditional branching

```
User → Flowise → NInfer (llm)
                ↘ Vector Store (RAG)
                ↘ Tools (search, calculator)
```

---

## AnythingLLM

> **Local RAG — chat with documents, knowledge bases**

- **URL:** [http://192.168.68.62:3012](http://192.168.68.62:3012)
- **Port:** `:3012`
- **Container:** `glasswing-anythingllm`
- **Stack:** `stacks/anythingllm/`

### How it works

Document-based AI chat. Upload PDFs, text files, or web pages, then chat with them using NInfer as the LLM backend.

```
Document upload
    │
    ▼
Text extraction → Chunking → Embedding
    │
    ▼
Vector Store (local)
    │
    ▼
Chat → Retrieve relevant chunks → NInfer generates response
```

### Workspaces

Each workspace is isolated with its own documents, vector store, and conversation history.

---

## SearXNG

> **Private metasearch engine — no tracking, 70+ sources**

- **URL:** [http://192.168.68.62:3028](http://192.168.68.62:3028)
- **Port:** `:3028`
- **Containers:** `glasswing-searxng`, `glasswing-searxng-valkey`
- **Stack:** `stacks/searxng/`

### How it works

Self-hosted metasearch aggregator. Queries 70+ search engines and aggregates results without tracking.

```
User query
    │
    ├── Google, Bing, DuckDuckGo (web)
    ├── Wikipedia, Wikidata (knowledge)
    ├── GitHub, GitLab (code)
    ├── Reddit, HackerNews (social)
    └── ... (70+ sources)
    │
    ▼
Aggregated results → User
```

### MCP integration

Exposed as an MCP server (`glasswing-searxng-mcp` on `:8005`) for AI agents to perform web searches.

### Caching

Valkey (Redis fork) caches search results to reduce redundant queries and rate limiting.
