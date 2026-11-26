# AI Platform

Local AI inference, agent workflows, observability, and RAG — all running on the RTX 4090.

---

## vLLM

> **Local LLM inference on NVIDIA RTX 4090**

- **URL:** [http://192.168.68.62:3043](http://192.168.68.62:3043)
- **Ports:** `:3043` (primary), `:3044` (failback)
- **Container:** `glasswing-vllm-qwen38`
- **Stack:** `stacks/vllm/`

### How it works

vLLM serves OpenAI-compatible chat completions on the RTX 4090. The primary
model is `qwen3.8-opencode` (27B, 131k context); `qwen3.6` is the failback on
port 3044. Exactly one model may run at a time — the GPU is shared with ComfyUI
and the two are arbitrated by `scripts/gpu-mode.sh`.

```
Client (Flowise, AnythingLLM, LiteLLM/OpenCode)
    │
    │  HTTP POST /v1/chat/completions
    ▼
vLLM :3043 (qwen3.8-opencode)
vLLM :3044 (qwen3.6, failback)
```

### GPU passthrough

The container has direct GPU access via NVIDIA Container Toolkit. VRAM is used
for model weights and the KV cache.

### Key endpoints

- `POST /v1/chat/completions` — Chat completion (OpenAI-compatible)
- `GET /v1/models` — List served models
- `GET /health` — Health check
- `POST /sleep`, `POST /wake_up` — Sleep/wake for GPU arbitration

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

Drag-and-drop interface for building LLM workflows. Connects to the local vLLM
backend as the model provider. Supports:
- Chat chains with memory
- Tool calling (web search, code execution)
- Document loaders for RAG
- Conditional branching

```
User → Flowise → vLLM (llm)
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

Document-based AI chat. Upload PDFs, text files, or web pages, then chat with them using vLLM as the LLM backend.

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
Chat → Retrieve relevant chunks → vLLM generates response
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
