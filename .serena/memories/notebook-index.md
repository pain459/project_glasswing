# Open Notebook hot-set index (project_glasswing)
# NOTE: glasswing-power stack was REMOVED on 2026-11-09 (user has a new approach).
# The 6 glasswing-power notes below are historical — the stack no longer exists.
# Keep them searchable for the RAPL gotcha (still valid kernel knowledge) and the
# pricing math (still valid), but do NOT treat the stack as running.
# Power & pricing (2026-11-15 wall-meter calibration live; USD booked, ₹ = USD x 94.91):
# - Ref - project_glasswing - Electricity Token Pricing (note:fhkkcmg2dzonvmos3sgb) <- rate card, read first
# - Runbook - project_glasswing - Recalibrate Electricity Token Pricing (note:4j3ooln58qoqpd3vzcw5)
# - Gotcha - project_glasswing - Token Pricing Unit Conflation Rupees Booked as Dollars (note:8djehx1wtqjgehxguwo7)
# - Gotcha - project_glasswing - LiteLLM Pricing Loaded at Startup Only (note:8d52vbcyiiu1go9br5ms)
# - Gotcha - project_glasswing - Model List Vanishes When opencode.json Is Invalid JSON (note:brfr908c3n5iv4j57bzh)
# - Session - 2026-11-15 - Electricity Pricing Recalibration and Whole-Ledger Rewrite (note:nmrpbc5jqwbo1cp6cs8d)
# - Code Map - project_glasswing - OpenCode LiteLLM Token Tracking (note:7ucgrzhromzfac7mxffp)
# - Session - 2026-11-10 - Wall-Meter Calibration and Ledger Reset (note:5s8tdx6kz8wmthvmp39o) [superseded]
# - Fix - project_glasswing - Electricity Pricing Idle Amortization Inconsistent (note:um2fbafn789e4b3j18yr)
# - Ref - project_glasswing - Local Inference Baseline (note:pde0wf50ft38giffvoa9)
# - Runbook - project_glasswing - RAPL Read Access via udev (note:00ohwue8wyd0rb4tmvse)
# - Gotcha - glasswing-power - AMD RAPL Energy Counters 1000x Inflated, Use Power Gauges (note:62jhrtb69igpq1j8tv08)
# - Fix - glasswing-power - Local Cost Power-Based Calculation (note:1g4kmw8dk233rv644wvm)
# - Code Map - glasswing-power - Metric Contract and Attribution Math (note:ltp3rxluarquu998klcc)
# - Code Map - glasswing-power - GPU Power Exporter (Rust Sidecar) (note:uv8hjy3w5nlkt107orvi)
# - Ref - glasswing-power - Grafana Dashboard Design and Cost Formulas (note:tcrax7vtjjjewnc2utkp)
# - Decision - glasswing-power - GPU Sidecar Architecture (note:vv5oxa9p0ulajq15ypi0)
# NInfer / GPU arbitration (2026-12-02, main 300c674; supersedes the vLLM notes above):
# - Code Map - project_glasswing - NInfer Model Switching and GPU Arbitration (note:uxtber3unksrd971a7zf)
# - Decision - project_glasswing - NInfer Native Model Suspend/Resume Replaces vLLM One-Model Invariant (note:b2cxtjgiyjiis7huj9sk)
# - Gotcha - project_glasswing - NInfer Suspended Models Still Hold VRAM (note:iqbcx2qirjgngy3uv6p2)
# - Ref - project_glasswing - NInfer VRAM and RAM Footprint (note:q2e0xdfisbgqif5rx3rs)
# Infra:
# - Code Map - project_glasswing - AI & MCP Infrastructure (note:kt8xikmgdvzaa6vmjb5q)
# - Runbook - project_glasswing - Switch Serena Active Project (note:vy6enywq6eprzafiea5u)
# - Fix - project_glasswing - Serena 'No Active Project' on Startup (note:d0nz2qh8czn2hf0fbv5i)
# - Ref - project_glasswing - CI/CD and Operations (note:6ib4vaglp2mk511z0vhb)

# NInfer Qwen4-35B-A3B (2026-12-04, main 7eb5843; UNCOMMITTED opt-in service ninfer-qwen4 profile qwen4; 27B pinned; never both at once):
# - Decision - project_glasswing - Qwen4-35B-A3B MTP Width 2 (note:2bfvgjysbhqeew694upj) <- MTP width2 256K; plain 71/71.6 -> 90.2/107.9 tok/s @21440MiB; lossless
# - Decision - project_glasswing - Qwen4-35B-A3B DFlash2 Not Usable (note:8ghrv1z4aaro082wlc1g) <- DFlash2 blocked: engine 32/8+Q4_0 vs drafter 16/2+Q8_0; no kernel patch; MTP instead
# - Session - 2026-12-04 - Qwen4 MTP integration (note:fm69snig0ds4m7n538kp); retired checkpoint note:kbbu4z4ck61fzlx25k00 (superseded)
# Qwen4 LIVE (2026-12-04): ninfer-qwen4 RUNNING profile qwen4 on 192.168.68.62:18081; 27B stopped; NEVER run both on one GPU; litellm restarted; opencode live config has litellm/qwen4-35b-a3b; HF private backup kumarrav3053/qwen4-35b-a3b-ninfer (uploading); no secrets in notes.
# HF backup COMPLETE: kumarrav3053/qwen4-35b-a3b-ninfer (PUBLIC) = qwen4_35b_a3b_mtp.ninfer only; sha256 45822b41ff99b35641ea4e051e5ef73b28145b8b2177035a9542e46090d538f7; size 43047399168; commit 6a2da75da2ed3109e49979aee5ab2a50daef2b12; no secrets.
# Repo PUBLIC + model card updated (commit 4bbde70a): https://huggingface.co/kumarrav3053/qwen4-35b-a3b-ninfer ; only qwen4_35b_a3b_mtp.ninfer + README; sha256 45822b41...d538f7; no secrets.
# save-this protocol (2026-12-04): +Code Map - project_glasswing - NInfer Qwen4 MTP Integration (note:wsmhbgih2ge8hcjv5gt5); +Ref - project_glasswing - Comprehensive Configuration Properties and Pod Overrides (note:ptadoz7d2mx76urrrpom); +Runbook - project_glasswing - Build, Test, Run (note:sisduqugebu3qk4jeo1a, unverified); DFlash2 note updated (RadixArk original IS safetensors BF16 vs foobarbif Q8_0 GGUF; still 16/2+Q4_0 blocked); uncensored base dropped.
# NInfer autoswitch (2026-12-04, main 0d78afa; committed): on-demand model switching via global OpenCode plugin + reconcile-model.sh; no resident process; exclusivity invariant (1 container); no-op guard requires healthy+model-served+other-not-running; /health != model state; with-infisical stdout gotcha; LAN IP probe; 27B<->27B native suspend; cross-service handoff; verified end-to-end (no-op, 27B->qwen4, qwen4->27B); live decode 149-286 tok/s.
# - Code Map - project_glasswing - NInfer Autoswitch Plugin and Reconcile Script (note:ar77r4nl3y69mbc65kl6)
# - Runbook - project_glasswing - Build, Test, Run (note:sisduqugebu3qk4jeo1a) updated with ninfer-model/ninfer-status
#
# Qwen4 UD-IQ4_XS THIRD PROFILE (2026-12-05, main 07fa48f; COMMITTED; LIVE; now the DEFAULT model):
# - Gotcha - project_glasswing - NInfer UD-IQ4_XS Profile Startup Traps (note:slmf06yysy8aes5yzouh) <- READ FIRST: 3 traps (no NINFER_IMAGE_ARCH on GHCR image; load-on-startup required per preset model; expert-cache-mib must be explicit not auto)
# - Ref - project_glasswing - Qwen4 UD-IQ4_XS Benchmark Results vs 43GB Baseline (note:93xspmrigupmd7lz0zne) <- 210-225 tok/s vs 87-103 (~2.4x); TTFT 60-107ms; loads 9.7s @262144
# - Ref - project_glasswing - Qwen4 GSQ-RCO IQ3_S Benchmark Results (note:7u1y2cljvph9qisuilvw) <- 243-257 tok/s warm decode; ~2.6x 43GB baseline; prefill 8650 tok/s; MTP width 2; host experts
# - Code Map - project_glasswing - NInfer Three-Container Model Switching (note:4ghhuwj6m66njtfzu20d) <- supersedes the two-container map; ALL_CONTAINERS/stop_others; LiteLLM needs restart; plugin NINFER_MODELS is OUTSIDE the repo
# - Decision - project_glasswing - Qwen4 UD Profile Uses MTP Width 2, DFlash2 Deferred (note:epx43sz0sajutie6qelm) <- DFlash2 a wash at 261666; device expert residency is the top remaining experiment (+17% upstream, unproven)
# - Session - 2026-12-05 - Qwen4 UD-IQ4_XS Profile Live and Benchmarked (note:f0swcsz1u7sn7uz92gq0); retired checkpoint note:1jaxus9buqd2asc3xv2z (superseded)
# TOPOLOGY (2026-12-24): glasswing-ninfer-{qwen4ud(:18082),qwen4gsq(:18084),qwen4gsq3xxsunc(:18086),museglimmer(:18087)}. ONE at a time on the RTX 4090.
# DEFAULT MODEL: ~/.config/opencode/opencode.json -> litellm/qwen4-35b-a3b-ud (host config, NOT git-tracked).
# UNTRACKED LOOSE END: ~/.config/opencode/plugins/ninfer-autoswitch.ts needs qwen4-35b-a3b-ud in NINFER_MODELS; if that host config is reinstalled, autoswitch silently breaks for UD (symptom: LiteLLM "Invalid model name").
# ROLLBACK: docker compose -f stacks/ninfer/compose.yaml --profile qwen4 start ninfer-qwen4
#
# PROVIDER SIMPLIFICATION (2026-12-05, main 2998281; pushed): the direct `ninfer` OpenCode provider is REMOVED. LiteLLM is the ONLY path to a NInfer model.
# - Decision - project_glasswing - LiteLLM Is the Only Provider Path to NInfer (note:jnuogqgmjessa534e179) <- why; what was NOT removed and why (LiteLLM carries spend ledger + the 128s retry window that spans NInfer's 30-60s model switch)
# - Ref - project_glasswing - HF_TOKEN and NInfer Artifact Download Path (note:nnrpu0ppac1l6u1pfbcr) <- HF_TOKEN at Infisical /ninfer; Infisical API gotchas (v3 create needs workspaceId; /api/v4/secrets/raw ignores secretKey)
# GOTCHA: repo opencode.jsonc and host ~/.config/opencode/opencode.json DRIFT independently. Host had the UD default but not the UD model definition. Check both when adding a model.
# Plugin copies: config/opencode/plugins/ninfer-autoswitch.ts (tracked) and ~/.config/opencode/plugins/ (executes). Update BOTH.
#
# MODEL ONBOARDING (2026-12-05, main 4552608; pushed): skill + executor split.
# - Runbook - project_glasswing - Onboard a NInfer Model (note:jeft2e0ygbyrfg91lkky) <- skill drives, scripts/ninfer-onboard.sh executes; JSON on stdin; never starts a container
# - Skill: .opencode/skills/ninfer-model/SKILL.md (registered as ninfer-model) <- research/propose/download/verify; hard rule: propose BEFORE downloading, never auto-start
#
# BACKUP SYSTEM (2026-12-08, main d756c8d; pushed): unified restic backups via Makefile.
# - Ref - project_glasswing - Comprehensive Backup Strategy (note:scfzojooc3myx4wib30l) <- make backup* targets, retention, restic repo layout
# - Runbook - project_glasswing - Backup and Recovery Operations (note:e3cy5g025vspj9ss77f6) <- backup/restore procedures
# - Gotcha - project_glasswing - Restic Stale Lock Issue (note:8igmz3nkwejx4p44wtbl) <- Makefile auto-unlocks; scripts/fix-restic-lock.sh
# - Session - 2026-12-08 - Glasswing Backup System Implementation (note:31sxuxa3u8q1u9c4die3)
#
# REPO CLEANUP (2026-12-08, main f4f7c2a; pushed): removed 47 files (~2.38M lines), 63GB releases/.
# - Session - 2026-12-08 - Repo Cleanup Execution (note:qtr4ns5dnqaqk7smpnwg) <- what was deleted and why; 96MB JSON left in history (user declined purge)
# - Checkpoint - 2026-12-08 - Repo Cleanup Survey (note:e2jximmoofv7laoi7vpr) [superseded]
#
# AGENT DREAMING (2026-12-20, uncensored_art 59b9954; stacks/dreaming + Dagu DAG dreaming.yaml 30 3 * * *; nightly memory consolidation):
# - Ref - project_glasswing - Memory Trifecta Protocol (note:kox83r4irmj6ztrz13n0) <- open-notebook=ledger, serena=symbols, dreaming=consolidator; boundaries; reads stay on the ledger
# - Decision - project_glasswing - Agent Dreaming Integration (note:09dkuvzwwf21wr1yb4ut) <- ALL active notebooks; LiteLLM path; never deletes; NO idle gate (user-directed 2026-12-20): uses the GPU-loaded model, else loads DREAM_LOAD_MODEL (default qwen4-35b-a3b-gsq)
# - Ref - project_glasswing - Agent Dreaming Research (note:5qcunmp0rph7wqef8po4) <- patterns: sleep-time compute, reflection trees, region replacement, sleep gating
# - Code Map - project_glasswing - Dreaming Stack (note:ha986c8hdhacoa9mwu6c) <- dream.py pipeline; note_content detail-fetch invariant; writeback = digest + supersede + index refresh
# - Fix - project_glasswing - Dreaming Worker Overwrote Notes (note:ngcf2le0k1i46l6fgab5) <- READ FIRST: list API returns EMPTY content; never PATCH from list items; full recovery runbook (OpenCode session DB + archived notebook); 44 notes restored 2026-12-20
# - Session - 2026-12-20 - Agent Dreaming Research and Phase 1 Build (note:9wnr9tjfwsmalpbk2sw0) [superseded into Digest - 2026-12 - project_glasswing]
# Trigger: make dream (DREAM_MODE=plan-only|dry-run|full; DREAM_MIN_AGE_DAYS default 0; DREAM_MODEL/DREAM_LOAD_MODEL overrides); secrets: Infisical /dreaming; plan-only verified live.
# NInfer cleanup (2026-12-24): 5 old models removed (inkling-2-mini, qwen3.8-27b, qwen3.6-27b, qwen4-35b-a3b, qwen3.8-27b-uncensored); 4 NInfer models remain; ~199 GiB freed.
# - Code Map - project_glasswing - NInfer Profile-Gated Model Switching (note:rrapbnm8o1a0472wt15b)
# - Ref - project_glasswing - Active NInfer Model Inventory (note:be34lr40z5r9ye4thukp)
# - Session - 2026-12-24 - WaveCut Model Onboarding and Old Model Cleanup (note:747do1xkmscfw3ldgbdb)
#
# LOCAL IMAGE GENERATION (2026-12-24, uncensored_art c1b13e5):
# - Ref - project_glasswing - Local Image Generation (uncensored-art stack) (note:hie7z4cn6uhlxzbyjzta) <- Qwen-Image-2.1-Turbo on stable-diffusion.cpp, natively uncensored; Inkling 2 Mini orchestrator; CLI uncensored-art-image.sh generate/edit; provider NOT in opencode.json
# - Session - 2026-12-24 - Local image creation models research (note:6mv6als6d0q41h9vcncm)
