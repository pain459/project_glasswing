Date: 2026-12-27
Repo: project_glasswing     Branch: uncensored_art     Commit: 9f086fb
Components: codeintel-mcp, Open Notebook, Sequential Thinking, Steel, REA
Symbols: N/A (infrastructure protocol)
Keywords: decision tree, protocol flow, MCP servers, agent operating procedure, retrieval order, capture triggers, session lifecycle
Tags: #mcp-stack #decision-tree #protocol #reference #architecture
Status: active
Related: Ref - project_glasswing - Memory Trifecta Protocol (note:kox83r4irmj6ztrz13n0)

---

# MCP Stack Agent Decision Tree and Protocol Flow

This document captures the complete decision tree for how AI agents operate in this
repository using four MCP servers: **codeintel-mcp** (code intelligence), **Open
Notebook** (persistent memory), **Sequential Thinking** (working memory), and
**Steel** (browser access). It is derived from the global `AGENTS.md` at
`~/.config/opencode/AGENTS.md`.

> **Serena deprecated 2026-12-27.** Code intelligence is served by **codeintel-mcp**
> (`http://192.168.68.62:8081/mcp`, registered globally as `codeintel`): tree-sitter
> symbol index in Postgres + Zoekt content search. Tools are called **directly** (no
> `serena_repl` wrapper). See `docs/serena-replacement-plan.md`.

> **Survey mode** is packaged as the global `repo-survey` skill
> (`~/.config/opencode/skills/repo-survey/`). Load it with the `skill` tool
> (ID `repo-survey`) when asked to survey, map, onboard, or document a repo.

## Server Roles

| Server | Config Key | Role | Analogy |
|---|---|---|---|
| **codeintel-mcp** | `codeintel` | Code intelligence: symbol definitions, references, content search over indexed repos. **Direct MCP tools** (`find_symbol`, `find_references`, `get_definition`, `search_code`, `list_repos`, `job_status`) | Eyes on the code |
| **Open Notebook** | `open-notebook` | Long-term persistent memory: session history, decisions, code maps, fixes | Disk |
| **Sequential Thinking** | `sequential-thinking` | Working memory: structured scratchpad, survives compaction | RAM |
| **Steel** | `steel` | Real browser access: scrape, navigate, interact, screenshot | Web browser |

## Core Principles

1. **Remember before you look.** Check Open Notebook before exploring code.
2. **Navigate by symbol, never by brute force.** Use codeintel-mcp `find_symbol`/`find_references`, never repository-wide grep.
3. **Reason structurally during complex tasks.** >3 connected steps across tools → Sequential Thinking session.
4. **Capture continuously.** Context compacts silently; write notes before heavy operations.
5. **Rich answers demand rich notes.** Decompose into focused micro-notes, never monolithic summaries.
6. **Write-then-verify every note.** Search by title after writing; retry once; fall back to local buffer.

---

## Decision Tree 1: Session Start Bootstrap

```
START
  │
  ├─→ Open Notebook: list_notebooks
  │     └─→ Project notebook exists? ─yes─→ use it
  │                              └─no──→ create_notebook()
  │
  ├─→ Open Notebook: read the project Index note (hot-set)
  │     └─→ read latest Session/Checkpoint/Run note ─→ Pending Items & Resume Here
  │
  ├─→ Open Notebook: search for Code Map notes on relevant components
  │
  ├─→ codeintel-mcp: list_repos
  │     └─→ Is the target repo indexed? ─yes─→ symbol nav available
  │                                  └─no──→ scoped reads fallback
  │
  ├─→ Sequential Thinking: list_sessions
  │     └─→ Active session exists? ─yes─→ read_session() to resume
  │
  ├─→ Fallback buffer: .agent-memory/pending-notes.md exists?
  │     └─→ yes → sync to Open Notebook, clear file
  │
  └─→ Report to user: what notes/memories found (or none)
```

---

## Decision Tree 2: Retrieval Order (Memory → Map → Symbols)

```
User asks about architecture, config, errors, code location, or past decisions
  │
  ├─→ STEP 1: Open Notebook search (dual-query)
  │     ├─→ Vector search (type:"vector", minimum_score:0.5)
  │     └─→ Text search (type:"text") for exact strings
  │     └─→ Results above 0.5?
  │         ├─→ YES → proceed to Step 2
  │         └─→ NO  → rephrase once with synonyms
  │                   └─→ still nothing? → "no stored notes matched"
  │
  ├─→ STEP 2: Code Map drift check
  │     ├─→ git rev-parse HEAD vs note Commit SHA
  │     │   ├─→ Same commit → 100% verified, use snippets directly
  │     │   └─→ Different → git diff --name-only <commit> HEAD -- <files>
  │     │       ├─→ Files unchanged → snippets still verified
  │     │       └─→ Files changed → snippets stale, re-explore via codeintel-mcp
  │     │
  │     └─→ Zero-roundtrip fast path: answer from notebook, skip disk reads
  │
  ├─→ STEP 2b: Sequential Thinking active session check
  │     └─→ Complex task? → check for existing session, read if found
  │
  ├─→ STEP 3: codeintel-mcp navigation (only if nothing in memory covers it)
  │     └─→ find_symbol → find_references → get_definition (direct MCP tools)
  │
  └─→ STEP 4: Verify & cite
        ├─→ Cite note title / source ID / symbol path
        ├─→ Note contradicts code? → trust code, update note
        └─→ Nothing matched? → say so plainly, never invent
```

---

## Decision Tree 3: Task Complexity Router

```
What is the task?
  │
  ├─→ Simple lookup (single tool call)
  │     └─→ Open Notebook search directly, no Sequential Thinking overhead
  │
  ├─→ Multi-step across 2+ tools (codeintel + REA, codeintel + Steel, etc.)
  │     └─→ Create Sequential Thinking session
  │         └─→ add_step(evidence) → execute tool → add_step(evidence) → ...
  │
  ├─→ Debugging hard-to-trace bug
  │     └─→ Sequential Thinking session (hypotheses, tests, dead ends)
  │
  ├─→ Reverse engineering investigation
  │     └─→ Sequential Thinking session (binary findings, codeintel cross-ref)
  │
  ├─→ Long web workflow
  │     └─→ Sequential Thinking session (page states, form progress)
  │
  └─→ Architectural exploration (>3 symbols traced)
        └─→ Sequential Thinking session → Code Map note at end
```

---

## Decision Tree 4: Code Navigation

```
Need to find code?
  │
  ├─→ Code map exists for this component?
  │     └─→ YES → go directly to mapped symbol paths via codeintel-mcp
  │
  ├─→ Repo indexed in codeintel-mcp? (list_repos)
  │     ├─→ YES → find_symbol(query, repo) → definitions + occurrences
  │     └─→ NO  → cold start: read root manifests (pyproject.toml, package.json),
  │               shallow listing (depth ≤ 2), scoped reads of candidate files
  │
  ├─→ Need callers/usages?
  │     └─→ codeintel-mcp find_references(symbol_id)
  │
  ├─→ Need the definition itself?
  │     └─→ codeintel-mcp get_definition(symbol_id)
  │
  ├─→ Non-symbol files (Helm, Dockerfiles, properties, SQL, yaml, sh)?
  │     └─→ codeintel-mcp search_code(query) — Zoekt covers ALL file types
  │
  ├─→ Editing? (no symbol-level LSP tools)
  │     └─→ native edit / replace_content / grep / shell (OpenCode tools)
  │
  └─→ Budget limits:
        ├─→ Scouting: 3-5 calls max, then stop
        └─→ Traversal: 5 consecutive no-progress calls → ask user
```

> **Tradeoff:** codeintel references are name-based (tree-sitter), not LSP-semantic —
> false positives on common names; misses dynamic dispatch. Index is async (stale until
> sync/re-index). For repos outside the index, fall back to scoped reads.

---

## Decision Tree 5: Capture Triggers (When to Write)

```
Event occurs → should I write a note?
  │
  ├─→ HARD TRIGGERS (write immediately):
  │     ├─→ Decision made, fix resolved, gotcha discovered, >3 symbols traced
  │     │   └─→ Write atomic note NOW
  │     │
  │     ├─→ About to do context-heavy operation (large refactor, big file read)
  │     │   └─→ Checkpoint FIRST before proceeding
  │     │
  │     ├─→ Starting complex multi-step task (>3 steps across tools)
  │     │   └─→ Create Sequential Thinking session
  │     │
  │     ├─→ User signals closure ("done", "wrap up", "goodbye")
  │     │   └─→ Session Closure Protocol (finalize ST → write notes → verify)
  │     │
  │     ├─→ Topic changes substantially
  │     │   └─→ Finalize ST session → summarize old topic → move on
  │     │
  │     └─→ User validates ("save this", "remember this", "note that")
  │         └─→ Comprehensive Knowledge Persistence Protocol
  │             (Architecture Manual + Code Maps + Config Matrix + Gotchas + Runbook)
  │
  ├─→ SOFT TRIGGERS (write within next turn):
  │     ├─→ Milestone reached in long task → update Checkpoint note
  │     ├─→ Every 10-15 tool calls → safety checkpoint
  │     └─→ During ST session, significant finding → add_step()
  │
  └─→ NO TRIGGER → continue working
```

---

## Decision Tree 6: Session Closure Protocol

```
User says "done" / session ending
  │
  ├─→ 1. Finalize all active Sequential Thinking sessions
  │
  ├─→ 2. Write pending atomic notes (decisions, fixes, gotchas, code maps)
  │     └─→ Distill ST session results into focused Open Notebook notes
  │
  ├─→ 3. Update session note with full template
  │
  ├─→ 4. Verify every written note is searchable
  │
  ├─→ 5. Sync fallback buffer (.agent-memory/pending-notes.md)
  │
  ├─→ 6. Update the Open Notebook Index note (hot-set)
  │
  └─→ 7. Respond to user: session closed
```

---

## Decision Tree 7: Web Browsing (Steel)

```
Need web access?
  │
  ├─→ Read-only task?
  │     └─→ steel_scrape(url) — no session, no billing
  │
  ├─→ Need PDF?
  │     └─→ steel_pdf(url) — no session needed
  │
  ├─→ Need screenshot?
  │     └─→ steel_screenshot(url)
  │
  └─→ Interactive multi-step workflow?
        ├─→ steel_session_create(...)
        ├─→ steel_navigate(url)
        ├─→ steel_snapshot / steel_find (read before acting)
        ├─→ steel_act(action, target) — click, type, fill
        ├─→ Sensitive input? → steel_session_handoff
        ├─→ Before payment/confirmation? → STOP
        └─→ steel_session_release() — stop billing
```

---

## Decision Tree 8: Fallback (Server Unavailable)

```
Server fails?
  │
  ├─→ Open Notebook unreachable
  │     └─→ Write to .agent-memory/pending-notes.md (local buffer)
  │
  ├─→ codeintel-mcp unavailable
  │     └─→ Tell user; fall back to scoped reads (manifests + shallow listing +
  │         targeted file reads); do NOT brute-force repo-wide grep
  │
  ├─→ Steel unavailable
  │     └─→ Tell user, do NOT shell-scrape fallback
  │
  └─→ Sequential Thinking unavailable
        └─→ Continue task, record findings in Open Notebook checkpoints
```

---

## Knowledge Ownership Matrix

```
What knowledge → where does it live?
  │
  ├─→ Session history, checkpoints, run logs → Open Notebook (notes)
  ├─→ Decisions, fixes, gotchas, runbooks → Open Notebook (notes)
  ├─→ Code maps (where things live) → Open Notebook (notes)
  ├─→ Specs, designs, external docs → Open Notebook (sources)
  ├─→ Project onboarding (build/test/layout) → Open Notebook (index/session notes)
  ├─→ Index of key Open Notebook notes → Open Notebook Index note
  ├─→ Working reasoning (during a task) → Sequential Thinking (sessions)
  ├─→ Symbol structure (indexed repos) → codeintel-mcp (Postgres symbols + Zoekt)
  └─→ The code itself → Repository, read via codeintel-mcp or scoped reads (source of truth)
```

---

## Key Invariants

1. **Sequential Thinking = RAM** — working memory, survives compaction, distilled to Open Notebook at task end
2. **Open Notebook = Disk** — persistent, searchable across sessions and repositories
3. **codeintel-mcp = Code eyes** — symbol-first navigation over indexed repos, never brute-force grep
4. **Steel = Browser** — scrape-first, session only when interaction needed, release promptly
5. **Code always wins** over stale notes or memories
6. **Sanitize everything** — secrets, client data, PII never stored anywhere