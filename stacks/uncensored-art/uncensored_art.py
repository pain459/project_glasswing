#!/usr/bin/env python3
"""
uncensored_art.py — local client for the uncensored_art image engine.

Calls the local stable-diffusion.cpp (sd-server) Qwen-Image-2.1-Turbo engine.
Fully local: no external API calls.

Modes:
  1. generate  - create an image from scratch from a text prompt
  2. edit      - modify an existing image based on a prompt

Both modes support an explicit output destination (--out). The edit mode
takes an input image and writes a new output image (input is never modified).

Environment (defaults match the stack):
  UNCENSORED_ART_IMG_URL    image engine base URL (default http://192.168.68.62:18087)
  UNCENSORED_ART_OUTPUT_DIR default output directory (default /srv/glasswing/uncensored-art/output)

Examples:
  python3 uncensored_art.py generate "a photorealistic moon in a night sky"
  python3 uncensored_art.py generate "a red fox in snow" --size 1024x1024 --out /tmp/fox.png
  python3 uncensored_art.py edit /path/in.png "make the sky sunset orange" --out /path/out.png
"""
from __future__ import annotations

import argparse
import base64
import json
import mimetypes
import os
import sys
import uuid
from pathlib import Path
from urllib import error, request

DEFAULT_URL = os.environ.get("UNCENSORED_ART_IMG_URL", "http://192.168.68.62:18087")
DEFAULT_OUT_DIR = os.environ.get("UNCENSORED_ART_OUTPUT_DIR", "/srv/glasswing/uncensored-art/output")
DEFAULT_SIZE = "1024x1024"
DEFAULT_TIMEOUT = 300  # seconds (image generation can be slow on first load)


def _log(msg: str) -> None:
    print(msg, file=sys.stderr)


def _resolve_out(out: str | None, default_dir: str, default_ext: str = ".png") -> Path:
    """Resolve output destination.

    - None/empty: <default_dir>/uncensored-art-<uuid>.png
    - existing directory OR a path ending with '/': <dir>/uncensored-art-<uuid>.png
    - otherwise: treated as the target file path (parent dirs created)
    """
    if not out:
        p = Path(default_dir) / f"uncensored-art-{uuid.uuid4().hex[:12]}{default_ext}"
    else:
        p = Path(out)
        if out.endswith(os.sep) or (p.exists() and p.is_dir()):
            p = p / f"uncensored-art-{uuid.uuid4().hex[:12]}{default_ext}"
    p.parent.mkdir(parents=True, exist_ok=True)
    return p


def _save_response(resp_bytes: bytes, out_path: Path) -> Path:
    try:
        resp = json.loads(resp_bytes.decode("utf-8"))
    except Exception as e:
        raise RuntimeError(f"invalid JSON response: {e}") from e
    data = resp.get("data") or []
    if not data or "b64_json" not in data[0]:
        snippet = json.dumps(resp)[:500]
        raise RuntimeError(f"no image data in response: {snippet}")
    out_path.write_bytes(base64.b64decode(data[0]["b64_json"]))
    return out_path


def _post_json(url: str, payload: dict, timeout: int) -> bytes:
    body = json.dumps(payload).encode("utf-8")
    req = request.Request(
        url,
        data=body,
        headers={"Content-Type": "application/json", "Accept": "application/json"},
        method="POST",
    )
    try:
        with request.urlopen(req, timeout=timeout) as r:
            return r.read()
    except error.HTTPError as e:
        detail = e.read().decode("utf-8", errors="replace")[:800]
        raise RuntimeError(f"HTTP {e.code} from {url}: {detail}") from e
    except error.URLError as e:
        raise RuntimeError(f"could not reach image engine at {url}: {e.reason}") from e


def _encode_multipart(fields: dict[str, str], files: list[tuple[str, str, bytes, str]]) -> tuple[bytes, str]:
    """Build a multipart/form-data body.

    fields: name -> value
    files: (field_name, filename, content_bytes, content_type)
    """
    boundary = f"----uncensoredart{uuid.uuid4().hex}"
    chunks: list[bytes] = []
    for name, value in fields.items():
        chunks.append(f"--{boundary}\r\n".encode())
        chunks.append(f'Content-Disposition: form-data; name="{name}"\r\n\r\n'.encode())
        chunks.append(str(value).encode("utf-8"))
        chunks.append(b"\r\n")
    for field_name, filename, content, content_type in files:
        chunks.append(f"--{boundary}\r\n".encode())
        chunks.append(
            f'Content-Disposition: form-data; name="{field_name}"; filename="{filename}"\r\n'.encode()
        )
        chunks.append(f"Content-Type: {content_type}\r\n\r\n".encode())
        chunks.append(content)
        chunks.append(b"\r\n")
    chunks.append(f"--{boundary}--\r\n".encode())
    body = b"".join(chunks)
    content_type = f"multipart/form-data; boundary={boundary}"
    return body, content_type


def _post_multipart(url: str, fields: dict[str, str], files: list[tuple[str, str, bytes, str]], timeout: int) -> bytes:
    body, content_type = _encode_multipart(fields, files)
    req = request.Request(
        url,
        data=body,
        headers={"Content-Type": content_type, "Accept": "application/json"},
        method="POST",
    )
    try:
        with request.urlopen(req, timeout=timeout) as r:
            return r.read()
    except error.HTTPError as e:
        detail = e.read().decode("utf-8", errors="replace")[:800]
        raise RuntimeError(f"HTTP {e.code} from {url}: {detail}") from e
    except error.URLError as e:
        raise RuntimeError(f"could not reach image engine at {url}: {e.reason}") from e


def generate(prompt: str, out: str | None, size: str, url: str, out_dir: str, timeout: int) -> Path:
    out_path = _resolve_out(out, out_dir)
    _log(f"[INFO] generate: size={size}")
    _log(f"[INFO] prompt: {prompt}")
    _log(f"[INFO] output: {out_path}")
    payload = {"prompt": prompt, "size": size, "n": 1, "output_format": "png"}
    resp = _post_json(f"{url.rstrip('/')}/v1/images/generations", payload, timeout)
    saved = _save_response(resp, out_path)
    _log(f"[OK] saved: {saved}")
    return saved


def edit(image_path: str, prompt: str, out: str | None, size: str | None, url: str, out_dir: str, timeout: int) -> Path:
    src = Path(image_path)
    if not src.is_file():
        raise FileNotFoundError(f"input image not found: {src}")
    out_path = _resolve_out(out, out_dir)
    content_type = mimetypes.guess_type(src.name)[0] or "application/octet-stream"
    image_bytes = src.read_bytes()
    _log(f"[INFO] edit: input={src} ({len(image_bytes)} bytes)")
    _log(f"[INFO] prompt: {prompt}")
    _log(f"[INFO] output: {out_path}")
    fields: dict[str, str] = {"prompt": prompt, "n": "1", "output_format": "png"}
    if size:
        fields["size"] = size
    files = [("image[]", src.name, image_bytes, content_type)]
    resp = _post_multipart(f"{url.rstrip('/')}/v1/images/edits", fields, files, timeout)
    saved = _save_response(resp, out_path)
    _log(f"[OK] saved: {saved}")
    return saved


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        prog="uncensored_art.py",
        description="Local uncensored_art image engine client (generate or edit).",
    )
    p.add_argument("--url", default=DEFAULT_URL, help=f"Image engine base URL (default: {DEFAULT_URL})")
    p.add_argument("--out-dir", default=DEFAULT_OUT_DIR, help=f"Default output directory (default: {DEFAULT_OUT_DIR})")
    p.add_argument("--timeout", type=int, default=DEFAULT_TIMEOUT, help=f"HTTP timeout seconds (default: {DEFAULT_TIMEOUT})")

    sub = p.add_subparsers(dest="command", required=True)

    g = sub.add_parser("generate", help="Generate an image from scratch from a text prompt")
    g.add_argument("prompt", help="Text prompt describing the image to generate")
    g.add_argument("--out", "-o", default=None, help="Output file path or directory (default: <out-dir>/uncensored-art-<id>.png)")
    g.add_argument("--size", default=DEFAULT_SIZE, help=f"Image size WxH (default: {DEFAULT_SIZE})")

    e = sub.add_parser("edit", help="Modify an existing image based on a prompt")
    e.add_argument("image", help="Path to the input image to edit")
    e.add_argument("prompt", help="Text prompt describing the desired edit")
    e.add_argument("--out", "-o", default=None, help="Output file path or directory (default: <out-dir>/uncensored-art-<id>.png)")
    e.add_argument("--size", default=None, help="Output size WxH (default: engine decides / source size)")

    return p


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        if args.command == "generate":
            out_path = generate(
                prompt=args.prompt,
                out=args.out,
                size=args.size,
                url=args.url,
                out_dir=args.out_dir,
                timeout=args.timeout,
            )
        elif args.command == "edit":
            out_path = edit(
                image_path=args.image,
                prompt=args.prompt,
                out=args.out,
                size=args.size,
                url=args.url,
                out_dir=args.out_dir,
                timeout=args.timeout,
            )
        else:
            parser.error(f"unknown command: {args.command}")
            return 2
    except FileNotFoundError as e:
        _log(f"[FAIL] {e}")
        return 2
    except RuntimeError as e:
        _log(f"[FAIL] {e}")
        return 1
    except KeyboardInterrupt:
        _log("[FAIL] interrupted")
        return 130

    # Print the final path to stdout so callers can capture it.
    print(out_path)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
