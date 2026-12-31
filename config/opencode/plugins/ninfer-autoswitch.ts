import { Plugin } from "@opencode/plugin";
import { execFile } from "node:child_process";
import { existsSync } from "node:fs";
import { resolve } from "node:path";

/**
 * ninfer-autoswitch — global OpenCode plugin for the Glasswing GPU stack.
 *
 * VRAM-exclusivity manager for the uncensored-art stack (Inkling 2 Mini
 * Uncensored on llama.cpp + Qwen-Image-2.1-Turbo on stable-diffusion.cpp):
 *   - selecting the uncensored-art model boots the whole stack;
 *   - selecting any other model (e.g. a glasswing/NInfer model) stops it,
 *     freeing the RTX 4090 for the resident NInfer workload.
 *
 * NInfer model residency is NOT managed here. Switching is GitOps-native
 * (`make ninfer-switch` in glasswing-k8s), and switch-model.sh syncs the
 * global opencode config's default model to the resident model afterwards,
 * so opencode works from any directory. (The litellm-provider reconcile was
 * removed 2026-12-31: litellm is retired; agentgateway :30105/v1 is the
 * canonical path, provider `glasswing`.)
 *
 * Repo root resolution: walks up from the session's working directory looking
 * for stacks/uncensored-art/reconcile-uncensored-art.sh. Falls back to the
 * hardcoded Glasswing root if the walk-up finds nothing.
 *
 * Per-target promise lock: rapid switches serialize on the same reconcile so
 * two concurrent hooks don't race the script.
 */

const UNCENSORED_ART_PROVIDER = "uncensored-art";
const UNCENSORED_ART_MODEL = "inkling-2-mini-uncensored";
const UNCENSORED_ART_RECONCILE = "stacks/uncensored-art/reconcile-uncensored-art.sh";

// Hardcoded Glasswing repo root — fallback when the walk-up doesn't find the
// reconcile script (i.e. when running from a non-Glasswing repo).
const GLASSWING_ROOT = "/home/ravik/src_git/project_glasswing";

// Per-target lock: one in-flight reconcile per target.
const locks = new Map<string, Promise<void>>();

/**
 * Walk up from `startDir` looking for a directory that contains
 * `stacks/uncensored-art/reconcile-uncensored-art.sh`. Returns the repo root
 * or null. Falls back to GLASSWING_ROOT if it exists.
 */
function findRepoRoot(startDir: string): string | null {
  let dir = resolve(startDir);
  // Walk up to 8 levels (covers ~/src_git/project_glasswing and similar).
  for (let i = 0; i < 8; i++) {
    const candidate = resolve(dir, UNCENSORED_ART_RECONCILE);
    if (existsSync(candidate)) return dir;
    const parent = resolve(dir, "..");
    if (parent === dir) break; // reached filesystem root
    dir = parent;
  }
  // Fallback: use the hardcoded Glasswing root if it exists.
  if (existsSync(resolve(GLASSWING_ROOT, UNCENSORED_ART_RECONCILE))) {
    return GLASSWING_ROOT;
  }
  return null;
}

/**
 * Run the uncensored-art reconcile script (`up` or `down`) in the repo root.
 * Resolves when the script exits 0; rejects on non-zero exit.
 */
function runUncensoredArtReconcile(
  repoRoot: string,
  action: "up" | "down",
): Promise<void> {
  return new Promise((resolveP, rejectP) => {
    execFile(
      "bash",
      [UNCENSORED_ART_RECONCILE, action],
      {
        cwd: repoRoot,
        timeout: 420_000, // orchestrator cold start ~180s + image engine; headroom
        maxBuffer: 4 * 1024 * 1024,
        env: { ...process.env },
      },
      (error, stdout, stderr) => {
        if (error) {
          const detail = (stderr || stdout || error.message).trim();
          rejectP(new Error(`uncensored-art reconcile (${action}) failed: ${detail}`));
          return;
        }
        const lines = (stdout || "").trim().split("\n").filter(Boolean);
        for (const line of lines) {
          console.log(`[uncensored-art] ${line}`);
        }
        resolveP();
      },
    );
  });
}

/**
 * Boot the uncensored_art stack. Idempotent: the reconcile script no-ops when
 * the stack is already healthy. Serialized via the lock map.
 */
async function ensureUncensoredArtUp(repoRoot: string): Promise<void> {
  const existing = locks.get("uncensored-art");
  if (existing) {
    await existing;
    return;
  }
  const promise = runUncensoredArtReconcile(repoRoot, "up").finally(() => {
    locks.delete("uncensored-art");
  });
  locks.set("uncensored-art", promise);
  await promise;
}

/**
 * Stop the uncensored_art stack (free VRAM). Best-effort: a failure to stop is
 * logged but does not block the incoming request for another model.
 */
async function stopUncensoredArt(repoRoot: string): Promise<void> {
  try {
    await runUncensoredArtReconcile(repoRoot, "down");
  } catch (err) {
    console.error(
      `[uncensored-art] failed to stop stack:`,
      err instanceof Error ? err.message : err,
    );
  }
}

export default Plugin.define({
  id: "ninfer-autoswitch",
  setup(ctx) {
    const repoRoot = findRepoRoot(ctx.location.directory);
    if (!repoRoot) {
      // Not a Glasswing project; plugin loads but no-ops on every hook.
      return;
    }

    // Hook the uncensored-art provider (boot the stack on selection) and the
    // glasswing provider (stop the art stack on selection, freeing VRAM for
    // the resident NInfer model). NInfer residency itself is managed by
    // `make ninfer-switch` (GitOps), not here.
    const HOOK_PROVIDERS = ["glasswing", UNCENSORED_ART_PROVIDER] as const;

    const makeHook =
      (kind: string) =>
      async (event: { model: { providerID: string; id: string } }) => {
        const modelId = event.model.id;
        const providerID = event.model.providerID;

        // uncensored_art provider: boot the stack on selection.
        if (providerID === UNCENSORED_ART_PROVIDER) {
          try {
            await ensureUncensoredArtUp(repoRoot);
          } catch (err) {
            console.error(
              `[uncensored-art] reconcile failed for ${modelId} (${kind}):`,
              err instanceof Error ? err.message : err,
            );
          }
          return;
        }

        // Any other model (glasswing/NInfer): stop the art stack to free VRAM.
        // Best-effort; a stop failure does not block the request.
        await stopUncensoredArt(repoRoot);
      };

    // Register the model-call hooks scoped to the hooked providers.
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