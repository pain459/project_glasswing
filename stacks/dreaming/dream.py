#!/usr/bin/env python3
"""
Glasswing dreaming worker — nightly offline memory consolidation.

Reads Open Notebook notes (the ledger), consolidates Session/Checkpoint
notes into Digest notes with provenance, marks absorbed sources superseded
(never deletes), refreshes notebook index notes, and records state in the
dedicated `dreaming` control notebook.

Model selection: uses whichever model is actively loaded on the GPU. If
nothing is loaded, it loads DREAM_LOAD_MODEL (default qwen4-35b-a3b-gsq)
for the cycle. Inference goes through LiteLLM (cost ledger), falling back
to direct NInfer. The dreamer never starts or stops containers — it only
uses an already-running NInfer container.

Modes (DREAM_MODE or --mode):
  full      - synthesize, write back (default)
  dry-run   - full pipeline including inference, zero writes
  plan-only - no inference, no writes; report what would happen

See stacks/dreaming/README.md for the full configuration matrix.
Stdlib only — no pip installs (same discipline as stacks/situation/brief.py).
"""

import argparse
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

# ------------------------------------------------------------------ utilities


def log(msg):
    print(f"[dream {datetime.now().strftime('%H:%M:%S')}] {msg}", flush=True)


def env(name, default=""):
    return (os.environ.get(name) or "").strip() or default


def env_int(name, default):
    try:
        return int(env(name))
    except ValueError:
        return default


def http_json(method, url, payload=None, headers=None, timeout=60):
    """Return (status, parsed_json_or_None, error_text). Never raises."""
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    for k, v in (headers or {}).items():
        req.add_header(k, v)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            body = resp.read().decode("utf-8", "replace")
            try:
                return resp.status, json.loads(body), None
            except json.JSONDecodeError:
                return resp.status, None, body[:300]
    except urllib.error.HTTPError as e:
        try:
            body = e.read().decode("utf-8", "replace")[:300]
        except Exception:
            body = ""
        return e.code, None, body
    except Exception as e:
        return 0, None, f"{type(e).__name__}: {e}"


def unwrap(data, key):
    """Open Notebook returns bare arrays; unwrap dict-shaped variants."""
    if isinstance(data, list):
        return data
    if isinstance(data, dict):
        for k in (key, "items", "results", "data"):
            v = data.get(k)
            if isinstance(v, list):
                return v
    return []


REDACT_KV = re.compile(
    r"(?i)\b(password|passwd|api[_-]?key|secret|token|credential)\b(\s*[:=]\s*)(\S+)")
REDACT_TOKEN = re.compile(r"\b(?:sk-|Bearer\s+)[A-Za-z0-9._\-]{12,}\b")


def redact(text):
    text = REDACT_KV.sub(lambda m: f"{m.group(1)}{m.group(2)}[REDACTED]", text)
    return REDACT_TOKEN.sub("[REDACTED]", text)


def header_field(content, field):
    m = re.search(rf"^{re.escape(field)}:\s*(.+)$", content, re.MULTILINE)
    return m.group(1).strip() if m else ""


def note_status(content):
    raw = header_field(content, "Status")
    return raw.split()[0].lower() if raw else "active"


def note_content(nb_api, n):
    """Full content for a note item from a list response.

    GET /api/notes returns items with an EMPTY content field; only the
    detail endpoint carries it. Fetch once and cache on the item so the
    status filter, synthesis excerpts, supersede patches, and index
    refresh all operate on real content instead of "".
    """
    if not isinstance(n, dict):
        return ""
    cached = n.get("content_full")
    if cached is not None:
        return cached
    if n.get("content"):
        n["content_full"] = n["content"]
        return n["content"]
    try:
        detail = nb_api.note_detail(n.get("id") or "")
    except RuntimeError:
        n["content_full"] = ""
        return ""
    c = detail.get("content") or "" if isinstance(detail, dict) else ""
    n["content_full"] = c
    return c


def parse_ts(value):
    if not value:
        return None
    try:
        return datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    except ValueError:
        return None


# ------------------------------------------------------------- API clients


class NotebookAPI:
    """Open Notebook REST client (same surface as .local/notebook-note.sh)."""

    def __init__(self, base_url, password, timeout=60):
        self.base = base_url.rstrip("/")
        self.headers = {"Authorization": f"Bearer {password}"}
        self.timeout = timeout

    def get(self, path):
        return http_json("GET", self.base + path, headers=self.headers, timeout=self.timeout)

    def post(self, path, payload):
        return http_json("POST", self.base + path, payload, self.headers, self.timeout)

    def put(self, path, payload):
        return http_json("PUT", self.base + path, payload, self.headers, self.timeout)

    def notebooks(self):
        status, data, err = self.get("/api/notebooks")
        if status != 200:
            raise RuntimeError(f"GET /api/notebooks -> HTTP {status} {err}")
        return unwrap(data, "notebooks")

    def notes(self, notebook_id):
        q = urllib.parse.quote(notebook_id, safe="")
        status, data, err = self.get(f"/api/notes?notebook_id={q}")
        if status != 200:
            raise RuntimeError(f"GET /api/notes -> HTTP {status} {err}")
        return unwrap(data, "notes")

    def note_detail(self, note_id):
        """Full note object including content (the list endpoint omits it)."""
        q = urllib.parse.quote(note_id, safe="")
        status, data, err = self.get(f"/api/notes/{q}")
        if status != 200 or not isinstance(data, dict):
            raise RuntimeError(f"GET /api/notes/{note_id} -> HTTP {status} {err}")
        inner = data.get("note")
        return inner if isinstance(inner, dict) else data

    def create_notebook(self, name, description):
        status, data, err = self.post("/api/notebooks",
                                      {"name": name, "description": description})
        if status not in (200, 201) or not isinstance(data, dict):
            raise RuntimeError(f"POST /api/notebooks -> HTTP {status} {err}")
        return data.get("id")

    def create_note(self, title, content, notebook_id, note_type="ai"):
        status, data, err = self.post("/api/notes", {
            "title": title, "content": content,
            "note_type": note_type, "notebook_id": notebook_id,
        })
        if status not in (200, 201):
            raise RuntimeError(f"POST /api/notes -> HTTP {status} {err}")
        return (data or {}).get("id") if isinstance(data, dict) else None

    def update_note(self, note_id, title, content, note_type="ai"):
        status, _, err = self.put(f"/api/notes/{note_id}", {
            "title": title, "content": content, "note_type": note_type,
        })
        if status not in (200, 201):
            raise RuntimeError(f"PUT /api/notes/{note_id} -> HTTP {status} {err}")


class NInferProbe:
    """Resident-container detection and model loading over the NInfer control plane.

    Health/models/residency/load queries only for the control plane; inference
    itself goes through LiteLLM or, as fallback, direct /v1/chat/completions.
    """

    def __init__(self, candidates, api_key, timeout=5):
        self.candidates = candidates          # list of http://host:8080 base URLs
        self.api_key = api_key
        self.timeout = timeout

    def _auth(self):
        return {"Authorization": f"Bearer {self.api_key}"} if self.api_key else {}

    def find_resident(self):
        """Return the base URL of the running NInfer container, or None."""
        for base in self.candidates:
            status, _, _ = http_json("GET", base + "/health", timeout=self.timeout)
            if status == 200:
                return base
        return None

    def all_models(self, base):
        status, data, _ = http_json("GET", base + "/models",
                                    headers=self._auth(), timeout=self.timeout)
        return unwrap(data, "data") if data else []

    def loaded_model(self, base):
        """The model actively loaded on the GPU, or None if nothing is loaded."""
        for m in self.all_models(base):
            st = (m.get("status") or {}).get("value", "")
            if st in ("loaded", "active", "resident"):
                return m.get("id")
        return None

    def residency(self, base, model_id):
        """Return a state string like 'loaded'/'suspended'/'resident', or ''."""
        q = urllib.parse.quote(model_id, safe="")
        status, data, _ = http_json("GET", f"{base}/v1/models/{q}/residency",
                                    headers=self._auth(), timeout=self.timeout)
        if status == 200 and isinstance(data, dict):
            return str(data.get("status") or data.get("state") or "")
        # Fallback: /models status.value
        for m in self.all_models(base):
            if m.get("id") == model_id:
                return str((m.get("status") or {}).get("value", ""))
        return ""

    def ensure_loaded(self, base, model_id, wait_seconds=120, poll_seconds=5):
        """Load (or resume) a model so the GPU holds it. Best effort.

        Tries resume first (suspended -> resident), then the /models/load
        endpoint, polling residency in between. Returns True when residency
        confirms loaded. Even on False, inference may still auto-resume the
        model (auto_resume=true) behind LiteLLM's retry window.
        """
        q = urllib.parse.quote(model_id, safe="")
        for attempt in ("resume", "load"):
            if attempt == "resume":
                http_json("POST", f"{base}/v1/models/{q}/resume", {},
                          self._auth(), timeout=30)
            else:
                http_json("POST", base + "/models/load", {"model": model_id},
                          self._auth(), timeout=30)
            deadline = time.time() + wait_seconds
            while time.time() < deadline:
                if self.residency(base, model_id).lower() in ("loaded", "resident", "active"):
                    return True
                time.sleep(poll_seconds)
        return False

    def chat(self, base, model_id, messages, max_tokens=4096, timeout=360):
        """Direct NInfer inference (fallback path). Returns text or raises."""
        status, data, err = http_json(
            "POST", base + "/v1/chat/completions",
            {"model": model_id, "messages": messages, "max_tokens": max_tokens},
            headers=self._auth(), timeout=timeout)
        if status != 200 or not isinstance(data, dict):
            raise RuntimeError(f"NInfer chat -> HTTP {status} {err}")
        try:
            return data["choices"][0]["message"]["content"]
        except (KeyError, IndexError):
            raise RuntimeError(f"NInfer chat -> unexpected shape: {str(data)[:200]}")


class LiteLLMClient:
    def __init__(self, base_url, master_key, timeout=360):
        self.base = base_url.rstrip("/")
        self.timeout = timeout
        self.headers = {"Authorization": f"Bearer {master_key}"} if master_key else {}

    def chat(self, model_id, messages, max_tokens=4096):
        status, data, err = http_json(
            "POST", self.base + "/v1/chat/completions",
            {"model": model_id, "messages": messages, "max_tokens": max_tokens},
            headers=self.headers, timeout=self.timeout)
        if status != 200 or not isinstance(data, dict):
            raise RuntimeError(f"LiteLLM chat -> HTTP {status} {err}")
        try:
            return data["choices"][0]["message"]["content"]
        except (KeyError, IndexError):
            raise RuntimeError(f"LiteLLM chat -> unexpected shape: {str(data)[:200]}")


# ------------------------------------------------------------- dream logic

CANDIDATE_TITLE_RE = re.compile(r"^(Session|Checkpoint)\s*-", re.IGNORECASE)
NOTE_ID_RE = re.compile(r"^note:[a-z0-9]+", re.IGNORECASE)

SYSTEM_PROMPT = (
    "You are the dreaming consolidation cycle of the Glasswing memory system. "
    "You consolidate a region of an agent's memory notes into one digest. "
    "Never invent facts. Every insight must cite the source notes that support it. "
    "Answer with a single JSON object and nothing else."
)

USER_PROMPT_TEMPLATE = """Consolidate these memory notes from the Open Notebook
notebook "{notebook}" into one digest for future agents.

Notes (id | title | updated | content excerpt):
{notes_block}

Produce JSON with exactly these keys:
- "digest_markdown": markdown with sections ## Overview, ## Decisions and Outcomes,
  ## Errors and Resolutions, ## Recurring Themes, ## Open Follow-Ups.
  Cite sources inline as (note:xxxx) after each claim. Max ~1500 words.
- "summary": one-sentence plain-English summary of this consolidation.
"""


def select_candidates(nb_api, notes, absorbed_ids, min_age_days, max_notes):
    """Session/Checkpoint notes, active, at least min_age_days old, not absorbed."""
    now = datetime.now(timezone.utc)
    out = []
    for n in notes:
        title = (n.get("title") or "").strip()
        if not CANDIDATE_TITLE_RE.match(title):
            continue
        if note_status(note_content(nb_api, n)) != "active":
            continue
        if (n.get("id") or "") in absorbed_ids:
            continue
        ts = parse_ts(n.get("updated") or n.get("created"))
        age_days = (now - ts).total_seconds() / 86400 if ts else None
        if age_days is not None and age_days < min_age_days:
            continue  # too fresh to consolidate yet
        out.append((n, age_days))
    # Newest first (most recent experience matters most), then cap.
    out.sort(key=lambda t: parse_ts(t[0].get("updated")) or datetime.min.replace(tzinfo=timezone.utc),
             reverse=True)
    return out[:max_notes]


def absorbed_ids_from_state(state_content):
    ids = set()
    in_section = False
    for line in (state_content or "").splitlines():
        if line.startswith("## Absorbed Note IDs"):
            in_section = True
            continue
        if in_section:
            if line.startswith("##"):
                break
            m = NOTE_ID_RE.match(line.strip())
            if m:
                ids.add(m.group(0))
    return ids


def build_notes_block(nb_api, candidates, max_chars_per_note, total_char_budget=60000):
    lines, used = [], 0
    for n, age_days in candidates:
        excerpt = note_content(nb_api, n)[:max_chars_per_note]
        excerpt = redact(excerpt)
        age = f"{age_days:.0f}d old" if age_days is not None else "age unknown"
        lines.append(f"- {n.get('id')} | {n.get('title')} | {age}\n  {excerpt}")
        used += len(excerpt)
        if used > total_char_budget:
            lines.append(f"- ... {len(candidates) - len(lines)} older notes truncated")
            break
    return "\n".join(lines)


def extract_json(text):
    """Parse the LLM reply into a dict; fall back to raw text as the digest."""
    text = text.strip()
    for candidate in (text,):
        try:
            obj = json.loads(candidate)
            if isinstance(obj, dict):
                return obj
        except json.JSONDecodeError:
            pass
    m = re.search(r"```(?:json)?\s*(\{.*?\})\s*```", text, re.DOTALL)
    if m:
        try:
            obj = json.loads(m.group(1))
            if isinstance(obj, dict):
                return obj
        except json.JSONDecodeError:
            pass
    start = text.find("{")
    if start >= 0:
        depth = 0
        for i in range(start, len(text)):
            depth += text[i] == "{"
            if text[i] == "}":
                depth -= 1
                if depth == 0:
                    try:
                        obj = json.loads(text[start:i + 1])
                        if isinstance(obj, dict):
                            return obj
                    except json.JSONDecodeError:
                        break
    return {"digest_markdown": text, "summary": "(unparsed LLM output)"}


def synthesize(litellm, ninfer, base_url, model_id, messages):
    """Try LiteLLM first (cost ledger), fall back to direct NInfer."""
    errors = []
    if litellm is not None:
        try:
            return litellm.chat(model_id, messages), "litellm", []
        except RuntimeError as e:
            errors.append(f"litellm: {e}")
    if ninfer is not None and base_url:
        try:
            return ninfer.chat(base_url, model_id, messages), "ninfer-direct", errors
        except RuntimeError as e:
            errors.append(f"ninfer: {e}")
    raise RuntimeError("; ".join(errors) or "no inference path available")


def digest_title_for(nb_api, candidates, notebook_name, when):
    repos = [first_token(header_field(note_content(nb_api, n), "Repo"))
             for n, _ in candidates]
    repos = [r for r in repos if r]
    repo = max(set(repos), key=repos.count) if repos else notebook_name
    return f"Digest - {when.strftime('%Y-%m')} - {repo}"


def first_token(s):
    """First whitespace-delimited token — header lines pack several fields
    onto one line (Repo: x     Branch: y     Commit: z)."""
    parts = (s or "").split()
    return parts[0] if parts else ""


def build_digest_note(digest_title, notebook_name, repo, when, model_id,
                      path_used, result, candidates):
    header = (
        f"Date: {when.strftime('%Y-%m-%d')}\n"
        f"Repo: {repo}     Notebook: {notebook_name}     Commit: (dreaming cycle)\n"
        f"Components: dreaming, open-notebook\n"
        f"Keywords: digest, consolidation, dreaming, memory\n"
        f"Tags: #digest #dreaming\n"
        f"Status: active\n"
        f"Related: Dream Log (dreaming notebook)\n\n"
    )
    sources = "\n".join(
        f"- {n.get('id')} — {n.get('title')}" for n, _ in candidates)
    cycle = (
        f"## Cycle {when.strftime('%Y-%m-%d %H:%M')} — model {model_id} via {path_used}\n\n"
        f"{result.get('digest_markdown', '').strip()}\n\n"
        f"### Sources absorbed this cycle\n{sources}\n"
    )
    return header + cycle


def supersede_content(original, digest_title):
    """Patch header Status -> superseded, add Superseded-By. Never deletes."""
    content = original or ""
    if re.search(r"^Status:\s*active\s*$", content, re.MULTILINE):
        content = re.sub(r"^Status:\s*active\s*$",
                         f"Status: superseded\nSuperseded-By: {digest_title}",
                         content, count=1, flags=re.MULTILINE)
    else:
        content = (f"Status: superseded\nSuperseded-By: {digest_title}\n\n" + content)
    return content


def upsert_note(nb_api, notebook_id, title, build_content, existing_content=None):
    """Create note, or update existing note (found by exact title in notebook)."""
    notes = nb_api.notes(notebook_id)
    existing = next((n for n in notes
                     if (n.get("title") or "").strip() == title), None)
    if existing:
        new_content = build_content(note_content(nb_api, existing))
        nb_api.update_note(existing["id"], title, new_content,
                           existing.get("note_type") or "ai")
        return existing["id"], "updated"
    new_content = build_content("")
    note_id = nb_api.create_note(title, new_content, notebook_id)
    return note_id, "created"


# ------------------------------------------------------------------- cycle





def process_notebook(nb_api, nb, cfg, ninfer, litellm, base_url, model_id,
                     deadline, calls_left, writes):
    """Consolidate one notebook region. Returns a result dict."""
    result = {"notebook": nb.get("name"), "id": nb.get("id"),
              "candidates": 0, "digest": None, "superseded": 0,
              "errors": [], "skipped": None}
    when = datetime.now(timezone.utc)
    try:
        notes = nb_api.notes(nb["id"])
    except RuntimeError as e:
        result["errors"].append(str(e))
        return result

    # Absorbed ids from previous cycles (idempotency).
    state_id, absorbed = None, set()
    try:
        state_title = state_note_title(nb)
        state_notes = nb_api.notes(cfg.control_notebook_id) if cfg.control_notebook_id else []
        state = next((n for n in state_notes
                      if (n.get("title") or "").strip() == state_title), None)
        if state:
            state_id = state["id"]
            absorbed = absorbed_ids_from_state(note_content(nb_api, state))
    except RuntimeError as e:
        result["errors"].append(f"state read: {e}")

    candidates = select_candidates(nb_api, notes, absorbed, cfg.min_age_days,
                                   cfg.max_notes)
    result["candidates"] = len(candidates)
    if not candidates:
        result["skipped"] = "nothing to consolidate"
        log(f"[{nb.get('name')}] no candidates (active Session/Checkpoint notes "
            f"at least {cfg.min_age_days}d old)")
        return result

    if time.time() > deadline:
        result["skipped"] = "deadline reached"
        return result
    if calls_left[0] <= 0:
        result["skipped"] = f"LLM budget exhausted ({cfg.max_calls} calls)"
        log(f"[{nb.get('name')}] {result['skipped']}")
        return result

    digest_title = digest_title_for(nb_api, candidates, nb.get("name"), when)
    repo = first_token(header_field(note_content(nb_api, candidates[0][0]),
                                    "Repo")) or nb.get("name")
    log(f"[{nb.get('name')}] {len(candidates)} candidates -> '{digest_title}'")

    if cfg.plan_only:
        # Never run inference in plan-only mode.
        result["planned"] = digest_title
        log(f"[{nb.get('name')}] plan-only: would consolidate {len(candidates)} "
            f"notes into '{digest_title}' (no inference, no writes)")
        return result

    messages = [
        {"role": "system", "content": SYSTEM_PROMPT},
        {"role": "user", "content": USER_PROMPT_TEMPLATE.format(
            notebook=nb.get("name"),
            notes_block=build_notes_block(nb_api, candidates,
                                          cfg.max_chars_per_note))},
    ]
    try:
        text, path_used, path_errors = synthesize(
            litellm, ninfer, base_url, model_id, messages)
        calls_left[0] -= 1
        result["errors"].extend(path_errors)
    except RuntimeError as e:
        result["errors"].append(f"synthesis: {e}")
        result["skipped"] = "inference failed"
        return result

    parsed = extract_json(text)
    result["digest"] = digest_title
    result["path"] = path_used
    log(f"[{nb.get('name')}] synthesized via {path_used}: "
        f"{(parsed.get('summary') or '')[:120]}")

    if writes:
        try:
            # 1. Digest note (create or append cycle section).
            def build_digest(existing):
                if existing:
                    return existing.rstrip() + "\n\n" + cycle_section(
                        when, model_id, path_used, parsed, candidates)
                return build_digest_note(digest_title, nb.get("name"), repo,
                                         when, model_id, path_used, parsed, candidates)
            digest_id, action = upsert_note(nb_api, nb["id"], digest_title, build_digest)
            log(f"[{nb.get('name')}] digest note {action} ({digest_id})")

            # 2. Mark sources superseded (never delete).
            by_id = {n.get("id"): n for n in notes}
            for n, _ in candidates:
                try:
                    nb_api.update_note(n["id"], n.get("title"),
                                       supersede_content(note_content(nb_api, n),
                                                         digest_title),
                                       n.get("note_type") or "ai")
                    result["superseded"] += 1
                except RuntimeError as e:
                    result["errors"].append(f"supersede {n.get('id')}: {e}")

            # 3. Refresh the notebook's Index note.
            try:
                refresh_index(nb_api, nb, digest_title, digest_id, when)
            except RuntimeError as e:
                result["errors"].append(f"index: {e}")

            # 4. Dream State + Dream Log in the control notebook.
            record_state(nb_api, cfg, nb, state_id, result, candidates,
                         digest_title, when, model_id, path_used)
        except RuntimeError as e:
            result["errors"].append(f"writeback: {e}")
    else:
        log(f"[{nb.get('name')}] {cfg.mode}: would consolidate '{digest_title}' "
            f"and supersede {len(candidates)} notes (no writes)")
    return result


def cycle_section(when, model_id, path_used, parsed, candidates):
    sources = "\n".join(f"- {n.get('id')} — {n.get('title')}" for n, _ in candidates)
    return (f"## Cycle {when.strftime('%Y-%m-%d %H:%M')} — model {model_id} via {path_used}\n\n"
            f"{parsed.get('digest_markdown', '').strip()}\n\n"
            f"### Sources absorbed this cycle\n{sources}\n")


def state_note_title(nb):
    nb_id = nb.get("id") or ""
    suffix = nb_id.split(":")[-1][-8:] if ":" in nb_id else nb_id[-8:]
    return f"Dream State - {nb.get('name')} [{suffix}]"


def refresh_index(nb_api, nb, digest_title, digest_id, when):
    notes = nb_api.notes(nb["id"])
    idx = next((n for n in notes
                if (n.get("title") or "").startswith("Index -")), None)
    if not idx:
        return  # no index note to refresh
    content = note_content(nb_api, idx)
    if digest_title in content:
        return
    entry = (f"\n- **{digest_title}**\n"
             f"  ID: `{digest_id}`\n"
             f"  Updated: {when.strftime('%Y-%m-%d')}\n")
    nb_api.update_note(idx["id"], idx.get("title"),
                       content.rstrip() + "\n" + entry,
                       idx.get("note_type") or "ai")


def record_state(nb_api, cfg, nb, state_id, result, candidates,
                 digest_title, when, model_id, path_used):
    """Upsert Dream State note + append to the daily Dream Log (control notebook)."""
    ctrl = cfg.control_notebook_id
    absorbed = sorted({n.get("id") for n, _ in candidates if n.get("id")})
    state_lines = [
        f"Date: {when.strftime('%Y-%m-%d')}",
        f"Repo: dreaming     Components: open-notebook, dreaming",
        f"Keywords: dream-state, {nb.get('name')}",
        f"Tags: #dream-state #dreaming",
        f"Status: active",
        f"Related: Decision - project_glasswing - Agent Dreaming Integration",
        "",
        "## Last Run",
        f"- When: {when.strftime('%Y-%m-%d %H:%M UTC')}",
        f"- Model: {model_id} via {path_used}",
        f"- Mode: {cfg.mode}",
        f"- Notebook: {nb.get('name')} ({nb.get('id')})",
        f"- Candidates: {result['candidates']}  Superseded: {result['superseded']}",
        f"- Digest: {digest_title or '(none)'}",
        f"- Skipped: {result.get('skipped') or 'no'}",
        f"- Errors: {len(result['errors'])}",
        "",
        "## Absorbed Note IDs",
    ]
    state_lines.extend(absorbed[:200])  # bounded history
    if result["errors"]:
        state_lines += ["", "## Recent Errors"]
        state_lines.extend(f"- {e}" for e in result["errors"][-5:])
    state_content = "\n".join(state_lines) + "\n"

    if state_id:
        nb_api.update_note(state_id, state_note_title(nb), state_content, "ai")
    else:
        new_id = nb_api.create_note(state_note_title(nb), state_content, ctrl)
        cfg.state_ids[nb.get("id")] = new_id

    # Daily Dream Log (shared across notebooks for this run).
    log_title = f"Dream Log - {when.strftime('%Y-%m-%d')}"
    section = (f"\n## {nb.get('name')} — {when.strftime('%H:%M UTC')}\n"
               f"- model {model_id} via {path_used}, mode {cfg.mode}\n"
               f"- digest: {digest_title or 'none'}; candidates {result['candidates']}; "
               f"superseded {result['superseded']}\n"
               f"- summary: {(result.get('summary') or '')[:200]}\n")
    if result["errors"]:
        section += "- errors:\n" + "".join(f"  - {e}\n" for e in result["errors"][-5:])

    notes = nb_api.notes(ctrl)
    existing = next((n for n in notes
                     if (n.get("title") or "").strip() == log_title), None)
    if existing:
        nb_api.update_note(existing["id"], log_title,
                           note_content(nb_api, existing) + section, "ai")
    else:
        header = (f"Date: {when.strftime('%Y-%m-%d')}\n"
                  f"Repo: dreaming     Components: dreaming\n"
                  f"Keywords: dream-log, dreaming\nTags: #dream-log #dreaming\n"
                  f"Status: active\n\n# Dream Log {when.strftime('%Y-%m-%d')}\n")
        nb_api.create_note(log_title, header + section, ctrl)


def parse_args():
    p = argparse.ArgumentParser(description="Glasswing dreaming worker")
    p.add_argument("--mode", choices=("full", "dry-run", "plan-only"),
                   default=env("DREAM_MODE", "full"))
    return p.parse_args()


class Config:
    pass


def main():
    args = parse_args()
    cfg = Config()
    cfg.mode = args.mode
    cfg.plan_only = cfg.mode == "plan-only"
    cfg.writes = cfg.mode == "full"

    cfg.nb_url = env("OPEN_NOTEBOOK_URL", "http://open_notebook:5055")
    cfg.nb_password = env("OPEN_NOTEBOOK_PASSWORD")
    cfg.litellm_url = env("LITELLM_URL", "http://glasswing-litellm:4000")
    cfg.litellm_key = env("LITELLM_MASTER_KEY")
    cfg.ninfer_key = env("NINFER_API_KEY")
    cfg.ninfer_candidates = [u.strip() for u in env(
        "NINFER_CANDIDATES",
        "http://glasswing-ninfer:8080,http://glasswing-ninfer-qwen4:8080,"
        "http://glasswing-ninfer-qwen4ud:8080,http://glasswing-ninfer-inkling2:8080,"
        "http://glasswing-ninfer-qwen4gsq:8080,http://glasswing-ninfer-qwen38uncensored:8080"
    ).split(",") if u.strip()]
    cfg.dream_model = env("DREAM_MODEL")
    cfg.dream_load_model = env("DREAM_LOAD_MODEL", "qwen4-35b-a3b-gsq")
    cfg.notebooks_filter = [s.strip() for s in env("DREAM_NOTEBOOKS").split(",") if s.strip()]
    cfg.exclude = [s.strip() for s in env("DREAM_EXCLUDE").split(",") if s.strip()]
    cfg.min_age_days = env_int("DREAM_MIN_AGE_DAYS", 0)
    cfg.max_notes = env_int("DREAM_MAX_NOTES", 30)
    cfg.max_calls = env_int("DREAM_MAX_CALLS", 8)
    cfg.timeout = env_int("DREAM_TIMEOUT", 3600)
    cfg.max_chars_per_note = env_int("DREAM_MAX_CHARS_PER_NOTE", 1200)
    cfg.control_notebook_name = env("DREAM_CONTROL_NOTEBOOK", "dreaming")
    cfg.control_notebook_id = None
    cfg.state_ids = {}

    if not cfg.nb_password:
        log("FATAL: OPEN_NOTEBOOK_PASSWORD is required")
        return 2

    deadline = time.time() + cfg.timeout
    nb_api = NotebookAPI(cfg.nb_url, cfg.nb_password)

    # 1. Ledger reachability + notebook enumeration.
    try:
        all_nbs = nb_api.notebooks()
    except RuntimeError as e:
        log(f"FATAL: Open Notebook unreachable at {cfg.nb_url}: {e}")
        return 1
    log(f"ledger: {len(all_nbs)} notebooks "
        f"({sum(1 for n in all_nbs if not n.get('archived'))} active)")

    # Control notebook (dreaming) — created lazily only when writes are enabled.
    ctrl = next((n for n in all_nbs if n.get("name") == cfg.control_notebook_name), None)
    if ctrl and not ctrl.get("archived"):
        cfg.control_notebook_id = ctrl["id"]
    elif cfg.writes:
        try:
            cfg.control_notebook_id = nb_api.create_notebook(
                cfg.control_notebook_name,
                "Dreaming control plane: Dream State and Dream Log notes")
            log(f"created control notebook '{cfg.control_notebook_name}'")
        except RuntimeError as e:
            log(f"WARNING: could not create control notebook: {e}")

    targets = [n for n in all_nbs
               if not n.get("archived")
               and n.get("name") != cfg.control_notebook_name
               and (not cfg.exclude or n.get("name") not in cfg.exclude)
               and (not cfg.notebooks_filter
                    or n.get("name") in cfg.notebooks_filter
                    or n.get("id") in cfg.notebooks_filter)]
    log(f"target notebooks: {[n.get('name') for n in targets]}")

    # 2. Resident container + model selection: use whatever is actively loaded
    #    on the GPU; if nothing is loaded, load the configured dream model.
    ninfer = NInferProbe(cfg.ninfer_candidates, cfg.ninfer_key)
    base_url = ninfer.find_resident()
    if not base_url:
        log("no NInfer container running — skipping dream cycle. Start one "
            "first, e.g.: make ninfer-model MODEL=qwen4-35b-a3b-gsq")
        return 0
    log(f"resident container: {base_url}")

    if cfg.dream_model:
        model_id = cfg.dream_model
        known = [m.get("id") for m in ninfer.all_models(base_url)]
        if known and model_id not in known:
            log(f"WARNING: DREAM_MODEL '{model_id}' not listed by the router "
                f"(router knows: {known}) — attempting anyway")
        log(f"dream model: {model_id} (DREAM_MODEL override)")
    else:
        model_id = ninfer.loaded_model(base_url)
        if model_id:
            log(f"dream model: {model_id} (actively loaded on the GPU)")
        else:
            model_id = cfg.dream_load_model
            log(f"nothing loaded on the GPU — loading '{model_id}' for this cycle")
            if cfg.plan_only:
                log(f"plan-only: would load '{model_id}'")
            elif ninfer.ensure_loaded(base_url, model_id):
                log(f"model '{model_id}' loaded")
            else:
                log(f"WARNING: load of '{model_id}' not confirmed — the first "
                    f"inference may cold-start (auto_resume)")

    litellm = LiteLLMClient(cfg.litellm_url, cfg.litellm_key)

    # 4. Per-notebook consolidation.
    calls_left = [cfg.max_calls]
    results = []
    for nb in targets:
        if time.time() > deadline:
            log("deadline reached — stopping cycle")
            break
        results.append(process_notebook(nb_api, nb, cfg, ninfer, litellm,
                                        base_url, model_id, deadline,
                                        calls_left, cfg.writes))

    # 5. Report.
    log("=" * 60)
    for r in results:
        if r.get("skipped"):
            status = r["skipped"]
        elif r.get("planned"):
            status = (f"PLANNED digest '{r['planned']}' "
                      f"({r['candidates']} notes, no inference)")
        elif r["digest"]:
            status = (f"digest '{r['digest']}' via {r.get('path')}, "
                      f"superseded {r['superseded']}")
        else:
            status = "no digest"
        log(f"  {r['notebook']}: candidates={r['candidates']} -> {status}")
        for e in r["errors"]:
            log(f"    ERROR: {e}")
    mode_note = {"full": "writes enabled", "dry-run": "dry-run (no writes)",
                 "plan-only": "plan-only (no inference, no writes)"}[cfg.mode]
    log(f"cycle complete ({mode_note}, model={model_id}, calls used={cfg.max_calls - calls_left[0]})")
    fatal = any(r["errors"] and not r.get("skipped") for r in results)
    return 1 if fatal else 0


if __name__ == "__main__":
    sys.exit(main())