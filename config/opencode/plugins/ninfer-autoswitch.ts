import { Plugin } from "@opencode/plugin";
import { execFile } from "node:child_process";
import { existsSync } from "node:fs";
import { resolve } from "node:path";

/**
 * ninfer-autoswitch — global OpenCode plugin for Glasswing NInfer.
 *
 * On model selection (context/compaction/generate/title hooks, scoped to the
 * `litellm` provider), maps the selected model to its NInfer backend service
 * and runs `make ninfer-model MODEL=<id>` in the repo root. The reconcile
 * script probes health, stops the non-target container, starts the target,
 * health-gates on the LAN IP, and verifies exactly one NInfer container is
 * running. The hook awaits completion before OpenCode dispatches the request.
 *
 * Model -> service mapping:
 *   qwen3.8-27b      -> glasswing-ninfer         (:18080)
 *   qwen3.6-27b      -> glasswing-ninfer         (:18080)
 *   qwen4-35b-a3b    -> glasswing-ninfer-qwen4   (:18081)
 *   qwen4-35b-a3b-ud -> glasswing-ninfer-qwen4ud (:18082)
 *
 * 27B <-> 27B switching is handled natively by NInfer's model-suspend; the
 * reconcile script is a no-op when the target is already healthy. Only
 * cross-service switches (27B <-> qwen4) trigger a container handoff.
 *
 * Repo root resolution: walks up from the session's working directory looking
 * for stacks/ninfer/reconcile-model.sh. If not found (non-Glasswing project),
 * the hook no-ops silently.
 *
 * Per-model promise lock: rapid model switches serialize on the same target
 * so two concurrent hooks don't race the reconcile script.
 */

// Model ID -> whether it needs the qwen4 profile (affects nothing here; the
// reconcile script handles it). Kept as a set for clarity and future use.
const NINFER_MODELS = new Set([
  "qwen3.8-27b",
  "qwen3.6-27b",
  "qwen4-35b-a3b",
  "qwen4-35b-a3b-ud",
  "inkling-2-mini",
  "qwen4-35b-a3b-gsq",
  "qwen3.8-27b-uncensored",
]);

// Per-model lock: one in-flight reconcile per model ID.
const locks = new Map<string, Promise<void>>();

// Hardcoded Glasswing repo root — used as fallback when the walk-up doesn't
// find the reconcile script (i.e. when running from a non-Glasswing repo).
const GLASSWING_ROOT = "/home/ravik/src_git/project_glasswing";

/**
 * Walk up from `startDir` looking for a directory that contains
 * `stacks/ninfer/reconcile-model.sh`. Returns the repo root or null.
 * Falls back to GLASSWING_ROOT if the walk-up doesn't find it.
 */
function findRepoRoot(startDir: string): string | null {
  let dir = resolve(startDir);
  // Walk up to 8 levels (covers ~/src_git/project_glasswing and similar).
  for (let i = 0; i < 8; i++) {
    const candidate = resolve(dir, "stacks/ninfer/reconcile-model.sh");
    if (existsSync(candidate)) return dir;
    const parent = resolve(dir, "..");
    if (parent === dir) break; // reached filesystem root
    dir = parent;
  }
  // Fallback: use the hardcoded Glasswing root if it exists.
  if (existsSync(resolve(GLASSWING_ROOT, "stacks/ninfer/reconcile-model.sh"))) {
    return GLASSWING_ROOT;
  }
  return null;
}

/**
 * Run `make ninfer-model MODEL=<modelId>` in the repo root.
 * Resolves when the reconcile script exits 0; rejects on non-zero exit.
 */
function runReconcile(repoRoot: string, modelId: string): Promise<void> {
  return new Promise((resolveP, rejectP) => {
    execFile(
      "make",
      ["--no-print-directory", "ninfer-model", `MODEL=${modelId}`],
      {
        cwd: repoRoot,
        timeout: 240_000, // qwen4 cold start ~100s; 240s headroom
        maxBuffer: 4 * 1024 * 1024,
        env: { ...process.env },
      },
      (error, stdout, stderr) => {
        if (error) {
          const detail = (stderr || stdout || error.message).trim();
          rejectP(new Error(`ninfer-model failed: ${detail}`));
          return;
        }
        // Log the reconcile output for visibility.
        const lines = (stdout || "").trim().split("\n").filter(Boolean);
        for (const line of lines) {
          console.log(`[ninfer-autoswitch] ${line}`);
        }
        resolveP();
      },
    );
  });
}

/**
 * Ensure the NInfer backend for `modelId` is up and healthy.
 * Idempotent: if the target is already healthy, the reconcile script no-ops.
 * Serialized per model ID via the lock map.
 */
async function ensureBackend(
  repoRoot: string | null,
  modelId: string,
): Promise<void> {
  if (!repoRoot) return; // non-Glasswing project; no-op
  if (!NINFER_MODELS.has(modelId)) return; // not an NInfer model; no-op

  // If a reconcile for this model is already in flight, await it.
  const existing = locks.get(modelId);
  if (existing) {
    await existing;
    return;
  }

  const promise = runReconcile(repoRoot, modelId).finally(() => {
    locks.delete(modelId);
  });
  locks.set(modelId, promise);
  await promise;
}

export default Plugin.define({
  id: "ninfer-autoswitch",
  setup(ctx) {
    const repoRoot = findRepoRoot(ctx.location.directory);
    if (!repoRoot) {
      // Not a Glasswing project; plugin loads but no-ops on every hook.
      return;
    }

    // LiteLLM is the only provider that reaches a NInfer model. The direct
    // `ninfer` provider was removed from the OpenCode config, so hooking it
    // would register handlers that never fire.
    const HOOK_PROVIDERS = ["litellm"] as const;

    const makeHook =
      (kind: string) =>
      async (event: { model: { providerID: string; id: string } }) => {
        const modelId = event.model.id;
        if (!NINFER_MODELS.has(modelId)) return;
        try {
          await ensureBackend(repoRoot, modelId);
        } catch (err) {
          // Log but do not block the request: LiteLLM's retry window
          // (num_retries=16 x retry_after=8s ~ 128s) spans the start window,
          // so a failed reconcile still lets the request retry through.
          console.error(
            `[ninfer-autoswitch] reconcile failed for ${modelId} (${kind}):`,
            err instanceof Error ? err.message : err,
          );
        }
      };

    // Register all four model-call hooks scoped to the litellm provider.
    for (const providerID of HOOK_PROVIDERS) {
      const hookOpts = { providerID } as const;
      void ctx.session.hook("context", makeHook("context"), hookOpts);
      void ctx.session.hook("compaction", makeHook("compaction"), hookOpts);
      void ctx.session.hook("generate", makeHook("generate"), hookOpts);
      void ctx.session.hook("title", makeHook("title"), hookOpts);
    }

    return () => {
      // Cleanup: nothing to dispose (hooks are tied to the plugin lifecycle).
    };
  },
});
