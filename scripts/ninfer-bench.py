#!/usr/bin/env python3
"""bench_ninfer.py — decode throughput through LiteLLM at a target prompt size.

Usage: bench_ninfer.py <model-id> <target-prompt-tokens> [reps]
"""
import json
import subprocess
import sys
import time
import urllib.request

BASE = "http://192.168.68.62:3035"


def master_key() -> str:
    out = subprocess.run(
        ["docker", "exec", "glasswing-litellm", "printenv", "LITELLM_MASTER_KEY"],
        capture_output=True, text=True, check=True,
    )
    return out.stdout.strip()


def post(payload: dict, key: str, timeout: int = 600) -> dict:
    req = urllib.request.Request(
        f"{BASE}/v1/chat/completions",
        data=json.dumps(payload).encode(),
        headers={
            "Authorization": f"Bearer {key}",
            "Content-Type": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read().decode())


def main() -> int:
    model = sys.argv[1]
    target = int(sys.argv[2])
    reps = int(sys.argv[3]) if len(sys.argv) > 3 else 3

    # ~4 chars per token for repeated prose.
    chars = target * 4
    unit = "the quick brown fox jumps over the lazy dog while a wizard codes. "
    prompt = (unit * (chars // len(unit) + 1))[:chars]
    prompt += "\n\nReply with exactly one short sentence."

    print(f"model={model} target_prompt_tokens={target} reps={reps} "
          f"prompt_chars={len(prompt)}", flush=True)
    print(flush=True)

    for i in range(1, reps + 1):
        t0 = time.time()
        try:
            d = post({
                "model": model,
                "messages": [{"role": "user", "content": prompt}],
                "max_tokens": 256,
                "temperature": 0,
                "stream": False,
            }, master_key())
        except Exception as e:  # noqa: BLE001
            print(f"  rep{i}: REQUEST FAIL {type(e).__name__}: {str(e)[:160]}",
                  flush=True)
            time.sleep(3)
            continue
        wall = time.time() - t0

        if "error" in d:
            print(f"  rep{i}: ERROR {str(d['error'])[:160]}", flush=True)
            continue

        u = d.get("usage", {}) or {}
        t = d.get("timings", {}) or {}
        pt = u.get("prompt_tokens", 0) or 0
        ct = u.get("completion_tokens", 0) or 0
        det = u.get("prompt_tokens_details", {}) or {}
        cached = det.get("cached_tokens", 0) or 0
        pct = (cached / pt * 100) if pt else 0.0
        pps = t.get("predicted_per_second")
        ppr = t.get("prompt_per_second")
        if pps:
            print(f"  rep{i}: prompt={pt:,} cached={cached:,} ({pct:.1f}%) "
                  f"out={ct} decode={pps:.1f} tok/s prefill={ppr:.0f} tok/s "
                  f"wall={wall:.1f}s", flush=True)
        else:
            print(f"  rep{i}: prompt={pt:,} out={ct} wall={wall:.1f}s "
                  f"(no timings)", flush=True)
        time.sleep(2)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
