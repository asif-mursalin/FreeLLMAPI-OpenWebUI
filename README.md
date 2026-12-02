# FreeLLMAPI + Open WebUI

A chat and image-generation UI ([Open WebUI](https://github.com/open-webui/open-webui))
in front of [FreeLLMAPI](https://github.com/tashfeenahmed/freellmapi), which
combines many free LLM providers behind one OpenAI-compatible API. Both run in
Docker on this machine only, on Linux or on Windows with Docker Desktop.

| Service | URL | What it's for |
|---|---|---|
| Open WebUI | <http://localhost:3000> | Chat and image generation |
| FreeLLMAPI dashboard | <http://localhost:3001> | Provider keys, models, the unified key |

Both are published on `127.0.0.1` only, so other devices on your network can't
reach them. Data lives in `./data/` in this folder (gitignored). See
[SPEC.md](SPEC.md) for the full design.

**Contents:**
[Prerequisites](#prerequisites) ·
[First-time setup](#first-time-setup) ·
[Everyday commands](#everyday-commands) ·
[Windows](#windows-docker-desktop) ·
[Image generation](#image-generation) ·
[Upgrading](#upgrading) ·
[Troubleshooting](#troubleshooting) ·
[Data and secrets](#data-and-secrets)

**Setup guides for each system:**
[Windows setup](docs/SETUP-WINDOWS.md) ·
[Linux setup](docs/SETUP-LINUX.md)

## Prerequisites

- **Linux:** Docker with Compose v2+ (`docker compose version`), plus `bash`,
  `curl`, `jq` and `openssl` for the scripts.
- **Windows:** Docker Desktop (WSL 2 backend). Nothing else; see
  [Windows](#windows-docker-desktop).
- About 7 GB of disk for the images. Open WebUI alone is about 6.4 GB.

The commands below are for Linux. On Windows, every `docker compose …` command
is the same, and the scripts have `.cmd` versions (see the
[table](#windows-docker-desktop)).

## First-time setup

The order matters: Open WebUI copies its settings into its database the first
time it starts, so it must start **after** the unified key is in `.env`.

1. **Create `.env` with fresh secrets.** This refuses to run if `.env` already
   exists, and never prints the secrets.

   ```bash
   ./scripts/init.sh
   ```

2. **Start FreeLLMAPI on its own.**

   ```bash
   docker compose up -d freellmapi
   docker compose ps
   ```

   Wait until it shows `healthy`.

3. **Set up the dashboard** at <http://localhost:3001>.
   - Create your dashboard account. The first-run **setup code** printed in
     `docker compose logs -f freellmapi` is only for this step. It is **not**
     the unified key.
   - On **Keys**, add provider keys. Make sure at least one provider can make
     images: check **Models → Image**. Pollinations works without a key, but
     see [Image generation](#image-generation) for its limits.
   - Copy your **unified key** (it starts with `freellmapi-`).

4. **Paste the unified key into `.env`** as `FREELLMAPI_API_KEY=…`.

5. **Start everything.**

   ```bash
   docker compose up -d
   ```

6. **Create your Open WebUI admin** at <http://localhost:3000>. The first
   account becomes admin. After that, signup is closed.

7. **Check it all works.**

   ```bash
   ./scripts/smoke-test.sh
   ```

## Everyday commands

```bash
# Start / stop / status
docker compose up -d
docker compose down
docker compose ps

# Logs
docker compose logs -f freellmapi
docker compose logs -f open-webui

# Validate config
docker compose config --quiet

# Smoke test (health + model list + one chat completion + one image)
./scripts/smoke-test.sh

# Script tests
./tests/init.test.sh
./tests/compose.test.sh
./tests/smoke.test.sh
./tests/readme.test.sh
./tests/windows.test.sh
```

| Test | What it checks |
|---|---|
| `init.test.sh` | `init.sh` makes valid secrets, mode 600, never overwrites, never prints them (runs in a throwaway copy) |
| `compose.test.sh` | The compose file: pinned tags, localhost-only ports, data in `./data/`, Open WebUI wiring |
| `smoke.test.sh` | The smoke test itself. It briefly stops Open WebUI to check the failure is caught, then starts it again |
| `readme.test.sh` | This README lists every command from the spec, and contains no secrets |
| `windows.test.sh` | Static checks for the Windows files: line endings, launchers, PowerShell 5.1 syntax, same checks as the Linux scripts |

### Smoke test

`./scripts/smoke-test.sh` prints one `[ok]`/`[fail]` line per check and exits 0
only if all pass. It checks the compose config, pinned tags, localhost-only
ports, that both containers are healthy, that Open WebUI can reach FreeLLMAPI,
`/v1/models`, one chat completion and one image. It reads the key from `.env`
and never prints it.

The image check counts against the Pollinations limit (below). To skip it, for
example right after making an image yourself:

```bash
SMOKE_SKIP_IMAGE=1 ./scripts/smoke-test.sh
```

## Windows (Docker Desktop)

> **Status:** the Windows scripts have not been run on Windows yet. They pass
> the static checks in `./tests/windows.test.sh`, but the first real run is
> still pending (Checkpoint E in [tasks/todo.md](tasks/todo.md)). Please report
> anything that doesn't work.

### Setup on Windows

1. **Install Docker Desktop** from
   [docker.com](https://www.docker.com/products/docker-desktop/) and choose the
   **WSL 2** backend when asked. Start it and wait until it says
   "Engine running". Check it in a new PowerShell or cmd window:

   ```powershell
   docker compose version
   ```

   Nothing else is needed: the scripts use the PowerShell built into Windows
   (5.1) and also work in PowerShell 7.

2. **Put the project in a normal folder**, e.g. `C:\Users\you\freellmapi`.
   - Use Git to clone it if you can, rather than copying a ZIP.
     `.gitattributes` then gives every file the line endings it needs.
   - **Not in a OneDrive-synced folder**: Documents and Desktop often are, and
     OneDrive would upload your secrets and chats.

   Open PowerShell or cmd **in that folder** as your normal user, not "as
   administrator":

   ```powershell
   cd C:\Users\you\freellmapi
   ```

3. **Create `.env` with fresh secrets.** This refuses to run if `.env` already
   exists, never prints the secrets, and makes `.env` readable by your user
   only:

   ```powershell
   scripts\init.cmd
   ```

4. **Start FreeLLMAPI on its own** and wait until it shows `healthy`. This
   takes a minute or two the first time, while the images download.

   ```powershell
   docker compose up -d freellmapi
   docker compose ps
   ```

5. **Set up the dashboard** at <http://localhost:3001>.
   - Create your dashboard account. The **setup code** for this step is in the
     log; it is **not** the unified key. Press Ctrl+C to stop following the log.

     ```powershell
     docker compose logs -f freellmapi
     ```

   - On **Keys**, add provider keys. Make sure at least one can make images:
     check **Models → Image**.
   - Copy your **unified key** (it starts with `freellmapi-`).

6. **Paste the unified key into `.env`.** Open it in Notepad:

   ```powershell
   notepad .env
   ```

   Put the key after `FREELLMAPI_API_KEY=`, with no spaces or quotes. Save with
   **Ctrl+S**. Notepad keeps the file's encoding. If you use **Save As**, choose
   **UTF-8**, not "UTF-8 with BOM".

7. **Start everything.** Open WebUI's image is about 6.4 GB, so the first start
   takes a while.

   ```powershell
   docker compose up -d
   ```

8. **Create your Open WebUI admin** at <http://localhost:3000>. The first
   account becomes admin. After that, signup is closed.

9. **Check it all works:**

   ```powershell
   scripts\smoke-test.cmd
   ```

   Every line should start with `[ok]`, and it should end with "All smoke
   checks passed."

### Everyday use on Windows

Every `docker compose …` command in [Everyday commands](#everyday-commands) is
the same on Windows. Only the scripts differ. Each has a `.cmd` launcher that
works from **cmd or PowerShell**, and also avoids the "running scripts is
disabled on this system" error, for that one run only.

| Linux | Windows (cmd or PowerShell) |
|---|---|
| `./scripts/init.sh` | `scripts\init.cmd` |
| `./scripts/smoke-test.sh` | `scripts\smoke-test.cmd` |
| `./tests/init.test.sh` | `tests\init.test.cmd` |
| `./tests/smoke.test.sh` | `tests\smoke.test.cmd` |

To skip the image call in the smoke test:

```powershell
# PowerShell
$env:SMOKE_SKIP_IMAGE = "1"; scripts\smoke-test.cmd
# Turn the image check back on (the variable stays set in this window until you do):
Remove-Item Env:SMOKE_SKIP_IMAGE
```

```bat
:: cmd (keep the quotes, or cmd stores "1 " with a trailing space)
set "SMOKE_SKIP_IMAGE=1" && scripts\smoke-test.cmd
:: Turn the image check back on (the variable stays set in this window until you do):
set "SMOKE_SKIP_IMAGE="
```

**Windows notes:**

- If Docker Compose complains about the first line of `.env`, it was saved as
  "UTF-8 with BOM". Open it in Notepad, choose **Save As**, pick **UTF-8**,
  and save over it.
- Why not as administrator: `.env` would belong to the admin account, and your
  normal account couldn't read it.
- For faster disk access you can keep the project inside WSL instead
  (`\\wsl$\Ubuntu\home\you\...`). Then use the Linux scripts from a WSL shell
  (`./scripts/init.sh`, `./scripts/smoke-test.sh`), not the `.cmd` ones:
  cmd can't run from a `\\wsl$` folder, and Windows file permissions don't
  apply there.
- If `init.cmd` says it couldn't restrict access to your user, the folder isn't
  on an NTFS drive (e.g. a USB stick or network share). Move it to `C:\`, or use
  WSL as above.
- If your organisation sets the PowerShell execution policy through
  Group Policy, `-ExecutionPolicy Bypass` can't override it and the `.cmd`
  scripts won't run. Ask your IT team.
- To reset Open WebUI (see [Troubleshooting](#troubleshooting)), no `sudo` is
  needed:

  ```powershell
  docker compose stop open-webui
  Remove-Item -Recurse -Force .\data\open-webui\webui.db*, .\data\open-webui\uploads, .\data\open-webui\vector_db
  docker compose up -d
  ```

- Static checks for the Windows files run on Linux, macOS or Git Bash:
  `./tests/windows.test.sh`.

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

4. Run `./scripts/smoke-test.sh`.

## Troubleshooting

### Changing Open WebUI settings in `.env` or `docker-compose.yml` has no effect

Open WebUI copies its settings from the environment into its database the
**first time it starts** (when `./data/open-webui` is empty). After that, the
database wins. Change settings in Open WebUI under **Admin → Settings** instead
(Connections for chat, Images for image generation).

To start Open WebUI over from scratch instead, which **deletes all accounts and
chats**, stop it and remove its database, uploads and vector store. The files
are owned by root (the image runs as root), so on Linux this needs `sudo`
(on Windows, see the [PowerShell version](#windows-docker-desktop)):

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
- Run `./scripts/smoke-test.sh` to see which step fails.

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
