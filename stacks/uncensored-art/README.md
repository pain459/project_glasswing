# uncensored_art stack

A fully local, chat-driven image generation/editing stack. A vision-capable
uncensored orchestrator (Inkling 2 Mini Uncensored on llama.cpp) chats with the
user, and a local image engine (Qwen-Image-2.1-Turbo on stable-diffusion.cpp)
produces or edits images. No external APIs at inference.

## Components

| Service | Container | Port | Role |
|---|---|---|---|
| `orchestrator` | `glasswing-uncensored-art-orchestrator` | 18086 | Inkling 2 Mini Uncensored AD-IQ3_S (llama.cpp server), vision via mmproj, OpenAI-compatible `/v1/chat/completions` |
| `images` | `glasswing-uncensored-art-images` | 18087 | Qwen-Image-2.1-Turbo Q4_K_M (sd-server), `/v1/images/generations` + `/v1/images/edits` |

Both share the single RTX 4090. The orchestrator keeps MoE expert layers for
blocks 0-5 and 18-23 on CPU (`-ot`) so the image engine has VRAM headroom; the
image engine keeps its text encoder in RAM (`--params-backend te=cpu`) and tiles
the VAE.

## Lifecycle

This stack is **not** a NInfer model and is **not** routed through the gateway. It is
triggered from OpenCode when the `uncensored-art` model is selected (via the
`ninfer-autoswitch` plugin), which runs `reconcile-uncensored-art.sh up`.
Selecting any other model runs `reconcile-uncensored-art.sh down` (VRAM freed).

Manual control:

```sh
make uncensored-art-up      # boot the stack
make uncensored-art-down    # stop the stack (free VRAM)
make uncensored-art-status  # container states + health
```

## Models

Downloaded by `download-models.sh` (run via `with-infisical.sh` for the HF
token) into `/mnt/storage/uncensored-art/models/`:

- `orchestrator/Inkling-2-Mini-Uncensored-AD-IQ3_S.gguf` (~13.3 GB)
- `orchestrator/mmproj-Inkling-2-Mini-Uncensored-F16.gguf` (~0.64 GB)
- `images/qwen-image-2.1-turbo-Q4_K_M.gguf` (~4.4 GB)
- `images/text_encoders/qwen3vl_8b_int8_convrot.safetensors` (~9.35 GB)
- `images/vae/qwen_image_2.1_vae_bf16.safetensors` (~0.68 GB)
- `images/mmproj-Qwen3VL-8B-Instruct-F16.gguf` (~1.16 GB)

## Chat workflow

The orchestrator (vision-capable) sees a reference image, formulates an edit
prompt, and invokes `uncensored-art-image.sh` via shell:

```sh
# text-to-image
stacks/uncensored-art/uncensored-art-image.sh generate "a neon sign reading QWEN" 1024x1024

# edit a reference image
stacks/uncensored-art/uncensored-art-image.sh edit /path/to/ref.png "change the text to HELLO"
```

The script writes the image to `/srv/glasswing/uncensored-art/output/` and
prints the absolute path.