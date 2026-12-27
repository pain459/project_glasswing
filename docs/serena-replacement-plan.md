# Serena → codeintel-mcp Replacement Plan

**Status:** proposed (for review) · **Date:** 2026-12-27
**Scope:** `/home/ravik/src_git/project_glasswing` + local OpenCode instance (`~/.config/opencode/`)
**Goal:** deprecate Serena entirely; code intelligence on the glasswing stack is served by
**codeintel-mcp** (`http://192.168.68.62:8081/mcp`, already registered in the global
OpenCode config as `codeintel`).

---

## 1. Current wiring (what Serena is today)

| Where | What | Disposition |
|---|---|---|
| `stacks/serena/` (9 tracked files) | `glasswing-serena` container — MCP `:9121`, dashboard `:24282`; active project = `project_glasswing` | remove |
| `~/.config/opencode/opencode.json` | `serena` remote MCP entry (`:9121`) | remove entry (`codeintel` already registered at `:8081`) |
| `~/.config/opencode/AGENTS.md` | protocol built around Serena (§1,2,3,4,5,10,13,14 + checklist) | rewrite (mapping below) |
| `~/.config/opencode/skills/serena-active-project/` | Serena-only skill | delete |
| `~/.config/opencode/skills/repo-survey/` | SKILL.md + toolmap.md reference Serena | update to codeintel-mcp |
| `.serena/` (tracked: project.yml, memories/notebook-index.md) | Serena project config + hot-set memory | migrate memory, then remove |
| `stacks/VERSIONS.yaml` | `serena: glasswing/serena:2.1.1-node22` | remove entry |
| `stacks/homepage/config/services.yaml` | Serena homepage card (dashboard `:24282`) | replace with codeintel card (or remove — see §7) |
| `stacks/catalog/index.html`, `stacks/wiki/docs/services/{overview,mcp-servers}.md` | catalog/wiki entries | update |
| `stacks/infisical-plan.md` | `/serena` Infisical path row | remove row |
| `tests/test_mcp_stacks.py` | `test_serena_stack` | remove test |
| `DR_RUNBOOK.md` | `make up STACK=serena` line | remove line |
| `docs/decision_tree.md` | Serena lines + `serena_repl` workflow | rewrite to codeintel-mcp |
| Open Notebook `serena` notebook | historical Serena knowledge | keep (optionally archive) |

Makefile is generic (`STACK ?= …`, `stacks/$(STACK)`) and `scripts/mcp-preflight.py`
takes `--name` — **no changes needed**; removing `stacks/serena/` suffices.

## 2. Function mapping (Serena → replacement)

| Serena capability | Replacement | Notes |
|---|---|---|
| `find_symbol`, `get_symbols_overview` | codeintel `find_symbol` | 67 ms p50 post-pg_trgm; name-based |
| `find_referencing_symbols` | codeintel `find_references` | name-based (tradeoff, §4) |
| `find_declaration` / `find_implementations` | codeintel `get_definition` / `find_references` | no direct `find_implementations` |
| `search_for_pattern` | codeintel `search_code` (Zoekt) | covers **all** file types incl. yaml/shell/Makefile |
| project memory (`list_memories`/`read_memory`) | Open Notebook (glasswing notebook) | index note becomes the hot-set |
| `onboarding` | Open Notebook index + session notes | trivial |
| `replace_symbol_body`, `insert_*_symbol`, `replace_in_files` | OpenCode native `edit` / `replace_content` / `grep` | text-level, no symbol AST |
| `rename_symbol` (LSP-aware) | `grep` + `edit` (manual) | loses cross-file rename safety |
| `safe_delete_symbol`, `get_diagnostics_for_file` | native tools + `shell` (py_compile etc.) | loses LSP diagnostics |
| `serena_repl` (decision_tree workflow) | **direct codeintel MCP tool calls** | no REPL wrapper needed |

## 3. Coverage of glasswing's own code

codeintel-mcp `EXT_LANG`: python, javascript, go, java, clang, dotnet, typescript, rust.
Glasswing composition: **76 yaml + 60 py + 45 sh + 50 md + 25 js**.

- **python (60) + javascript (25)** → full symbol structure via codeintel ✅
- **yaml / sh / Makefile / md (~170 files)** → **no symbol index**, but Zoekt
  `search_code` covers their content (Serena's LSP support for yaml/shell is weak
  anyway — near-parity in practice)
- **Prerequisite:** `project_glasswing` is **not yet registered** in codeintel-mcp.

## 4. Tradeoffs accepted (honest list)

1. **Reference precision:** tree-sitter references are name-based, not LSP-semantic
   (false positives on common names; misses dynamic dispatch). Fine for glasswing's
   scripts; already accepted for the big-corpus repos.
2. **Editing helpers lost:** symbol-level edits, LSP rename, diagnostics,
   `find_implementations`. Native `edit`/`grep`/`shell` cover text-level work.
3. **Index lag:** codeintel is async — freshly edited glasswing code is stale in the
   index until sync/re-index. Mitigation: `POST /repos/project_glasswing/sync` (or
   index-all) after large edits; the sync loop pulls + re-indexes on HEAD moves.
4. **Unindexed repos:** for repos not in codeintel-mcp, the protocol keeps the
   scoped-reads fallback (AGENTS.md cold-start scoping) — codeintel only helps
   registered repos.

## 5. Execution phases (ordered so Serena stays available until verified)

### P1 — Register + index glasswing in codeintel-mcp (prerequisite)
- `POST http://192.168.68.62:8081/repos` — connector `location`,
  path `/home/ravik/src_git/project_glasswing`, languages `python,javascript`
  (or via UI `/repos/new`).
- Wait for jobs done; verify: `find_symbol` on a glasswing python symbol
  (e.g. a `stacks/dreaming/` function), `get_definition`, `find_references`,
  `search_code` on a yaml/shell file.
- Sync loop will `git pull --ff-only` this repo on the 600 s timer — expected.

### P2 — Migrate Serena memory → Open Notebook
- Fold `.serena/memories/notebook-index.md` (hot-set index: power/pricing notes)
  into the Open Notebook `project_glasswing` index note (`Index - project_glasswing - Note Index`);
  keep the glasswing-power historical pointers searchable.
- After migration, `git rm -r .serena/`.

### P3 — Glasswing repo updates
- `git rm -r stacks/serena/` (after P5 teardown; do the doc edits first)
- `stacks/VERSIONS.yaml`: remove `serena` block
- `stacks/homepage/config/services.yaml`: remove Serena card → add codeintel card
  (UI `http://192.168.68.62:8081`, "Code Intelligence MCP") — see §7
- `stacks/catalog/index.html` + `stacks/wiki/docs/services/{overview,mcp-servers}.md`: update
- `stacks/infisical-plan.md`: remove `/serena` row
- `tests/test_mcp_stacks.py`: remove `test_serena_stack`; run suite
- `DR_RUNBOOK.md`: remove `make up STACK=serena` line
- `docs/decision_tree.md`: Serena lines → codeintel-mcp tools; `serena_repl` → direct MCP calls

### P4 — Local OpenCode instance (`~/.config/opencode/`)
- `opencode.json`: remove `serena` entry (keep `codeintel` at `:8081/mcp`)
- `AGENTS.md` rewrite:
  - §1 table: code intelligence → **codeintel-mcp** (indexed repos) / scoped reads (others); drop Serena rows
  - §2 session start: drop Serena steps 1–3; keep Open Notebook steps; hot-set = Open Notebook index note
  - §3 retrieval: step 3 "Navigate with Serena" → codeintel tools for indexed repos, scoped reads otherwise
  - §4 navigation: Serena symbol tools → `find_symbol`/`find_references`/`get_definition`/`search_code`; keep budgets
  - §5 editing: `replace_symbol_body`/`insert_*`/`replace_in_files`/`rename_symbol`/`safe_delete_symbol`/`get_diagnostics_for_file` → native `edit`/`grep`/`shell`
  - §10 fallback: "Serena unavailable" → "codeintel-mcp unavailable" (scoped reads)
  - §13 survey: Serena tools → codeintel + scoped reads; update `repo_survey_prompt.md`
  - §14 dreaming: drop the `.serena/memories` rule (moot)
  - Quick Checklist: same substitutions
- Skills: update `repo-survey/SKILL.md` + `references/toolmap.md`; delete `serena-active-project/`
- Restart: `/home/ravik/.opencode/bin/opencode service restart`

### P5 — Teardown + verify
- `make down STACK=serena` (stops `glasswing-serena` + `init-permissions`)
- Optional: `docker rmi glasswing/serena:2.1.1-node22`
- Verify end-to-end: fresh OpenCode session on glasswing → session-start protocol
  (Open Notebook only) → `find_symbol` via codeintel works → serena tools gone.

## 6. Verification checklist

- [ ] `project_glasswing` registered + indexed (jobs done; `find_symbol` returns glasswing symbols)
- [ ] `search_code` finds yaml/shell content (Zoekt, all file types)
- [ ] notebook-index migrated; Open Notebook index note updated
- [ ] glasswing test suite passes (`tests/test_mcp_stacks.py` without serena)
- [ ] AGENTS.md + skills reference no Serena; `opencode.json` has no serena entry
- [ ] `glasswing-serena` container gone; `stacks/serena/` removed; VERSIONS/catalog/wiki updated
- [ ] Fresh agent session: codeintel tools present, serena tools absent, protocol runs clean

## 7. Open questions (for review)

1. **Homepage card:** replace the Serena card with a codeintel card, or just remove it?
   (codeintel lives in a separate repo — is it "ours" enough for the glasswing catalog?)
2. **Serena image:** `docker rmi` now, or keep `glasswing/serena:2.1.1-node22` cached for rollback?
3. **Open Notebook `serena` notebook:** keep active (historical) or archive?
4. **Branch:** current glasswing branch is `uncensored_art` — land the changes there, or a dedicated branch?

## 8. Rollback

Everything is git-tracked and reversible: `git revert` the doc/stack commits,
re-add the `serena` MCP entry + `stacks/serena/`, `make up STACK=serena`.
Serena memory migrates additively (no destructive Open Notebook writes).