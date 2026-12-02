# FreeLLMAPI + Open WebUI

A chat and image-generation UI ([Open WebUI](https://github.com/open-webui/open-webui))
in front of [FreeLLMAPI](https://github.com/tashfeenahmed/freellmapi), which
combines many free LLM providers behind one OpenAI-compatible API. Both run in
Docker on this machine only, on Linux or on Windows with Docker Desktop.

| Service | URL | What it's for |
|---|---|---|
| Open WebUI | <http://localhost:3000> | Chat and image generation |
| FreeLLMAPI dashboard | <http://localhost:3001> | Provider keys, models, the unified key |

Open WebUI listens on every network interface (port 3000), so you can forward it
from your router for access from outside. The FreeLLMAPI dashboard stays on
`127.0.0.1` only, so no other device can reach it or your provider keys. Data lives in `./data/` in this folder (gitignored). See
[SPEC.md](SPEC.md) for the full design.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/freellmapi-open-webui-stack-dark.svg">
  <img alt="Architecture: your browser and internet users (through a router port forward) reach Open WebUI on port 3000; Open WebUI calls FreeLLMAPI's /v1 API over the Docker Compose network; FreeLLMAPI (127.0.0.1 only) calls the free LLM providers. Both store data under ./data/ and read secrets from .env, which the init script creates once." src="docs/freellmapi-open-webui-stack-light.svg">
</picture>

**Setup guides for each system:**
- [Windows setup](docs/SETUP-WINDOWS.md)
- [Linux setup](docs/SETUP-LINUX.md)

**Contents:**
[Image generation](#image-generation) ·
[Upgrading](#upgrading) ·
[Troubleshooting](#troubleshooting) ·
[Data and secrets](#data-and-secrets)

## Image generation

In a chat, turn on image generation with the image button and ask for a picture.
Image requests go to FreeLLMAPI with model `auto`, which picks an image provider.

If Pollinations is your only image provider:

- It allows **1 image every 45 seconds** per IP. Faster requests fail with
  `FREE_LIMIT` (HTTP 402). Wait a minute and try again.
- When it's busy, it refuses **long** prompts with "The Classic API is at its
  limit right now" (HTTP 503), while short ones still work. Open WebUI's chat
  model rewrites your request as a long, detailed prompt, so ask for a short
  one, e.g. *"Generate an image. Use exactly this prompt and nothing more: a
  red apple on a wooden table"*.
- The lasting fix is to add a second image provider on FreeLLMAPI's **Keys**
  page (for example Cloudflare Workers AI, which has a free tier). `auto` then
  falls back to it automatically.

## Upgrading

1. Check the release notes for both projects.
2. Change `FREELLMAPI_TAG` and/or `OPENWEBUI_TAG` in `.env`. Always use a
   specific version, never `latest`.
3. Pull and restart:

   ```bash
   docker compose pull && docker compose up -d
   ```

4. Run `./scripts/smoke-test.sh` (on Windows: `scripts\smoke-test.cmd`).

## Troubleshooting

### Changing Open WebUI settings in `.env` or `docker-compose.yml` has no effect

Open WebUI copies its settings from the environment into its database the
**first time it starts** (when `./data/open-webui` is empty). After that, the
database wins. Change settings in Open WebUI under **Admin → Settings** instead
(Connections for chat, Images for image generation).

To start Open WebUI over from scratch instead, which **deletes all accounts and
chats**, stop it and remove its database, uploads and vector store. The files
are owned by root (the image runs as root), so on Linux this needs `sudo`
(on Windows, see the [PowerShell version](docs/SETUP-WINDOWS.md#everyday-use-on-windows)):

```bash
docker compose stop open-webui
sudo rm -rf ./data/open-webui/webui.db* ./data/open-webui/uploads ./data/open-webui/vector_db
docker compose up -d
```

Keeping `./data/open-webui/cache` avoids downloading the embedding model again.

### Never change `ENCRYPTION_KEY`

FreeLLMAPI encrypts your provider keys with `ENCRYPTION_KEY`. If it changes,
the stored keys can't be read any more and you'd have to add them all again.
Never run `init.sh` (or `init.cmd`) again on a working install, and keep a safe
copy of `.env`.

### Open WebUI shows no models

- Check `FREELLMAPI_API_KEY` in `.env` is the unified key, not the setup code.
- If you added the key after Open WebUI's first start, set it under
  **Admin → Settings → Connections** (see above).
- Run `./scripts/smoke-test.sh` (on Windows: `scripts\smoke-test.cmd`) to see which step fails.

### Chat replies include the model's "thinking"

`auto` sometimes routes to reasoning models whose replies include their
reasoning text. Pick a specific model in the model picker if that bothers you.

## Data and secrets

- `./data/freellmapi`: FreeLLMAPI's database, including your encrypted
  provider keys. On Linux it's owned by your user (UID 1000).
- `./data/open-webui`: Open WebUI's accounts, chats, uploads and model cache.
  On Linux it's owned by root.
- `.env`: all secrets (`ENCRYPTION_KEY`, `WEBUI_SECRET_KEY`,
  `FREELLMAPI_API_KEY`). It's gitignored, and readable only by you (mode 600
  on Linux, a user-only permission on Windows). Never commit it or paste it
  anywhere.

Data persists across `docker compose down` and `docker compose up -d`.
`docker compose down -v` doesn't delete it either, because it's in `./data/`
rather than Docker volumes. Back up `./data/` and `.env` together if you want
a copy.
