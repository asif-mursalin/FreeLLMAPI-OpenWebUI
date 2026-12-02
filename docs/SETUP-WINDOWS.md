# Windows setup

Back to [README.md](../README.md).

## Prerequisites

- **Windows:** Docker Desktop (WSL 2 backend). Nothing else; see
  [Windows](#windows-docker-desktop).
- About 7 GB of disk for the images. Open WebUI alone is about 6.4 GB.

## Windows (Docker Desktop)

## First-time setup

The order matters: Open WebUI copies its settings into its database the first
time it starts, so it must start **after** the unified key is in `.env`.

**Before you start** (once per computer):

- **Install Docker Desktop** from
  [docker.com](https://www.docker.com/products/docker-desktop/) and choose the
  **WSL 2** backend when asked. Start it and wait until it says
  "Engine running". Check it in a new PowerShell or cmd window:

  ```powershell
  docker compose version
  ```

  Nothing else is needed: the scripts use the PowerShell built into Windows
  (5.1) and also work in PowerShell 7.

- **Put the project in a normal folder**, e.g. `C:\Users\you\freellmapi`.
  - Use Git to clone it if you can, rather than copying a ZIP.
    `.gitattributes` then gives every file the line endings it needs.
  - **Not in a OneDrive-synced folder**: Documents and Desktop often are, and
    OneDrive would upload your secrets and chats.

  Open PowerShell or cmd **in that folder** as your normal user, not "as
  administrator":

  ```powershell
  cd C:\Users\you\freellmapi
  ```

1. **Create `.env` with fresh secrets.** This refuses to run if `.env` already
   exists, never prints the secrets, and makes `.env` readable by your user
   only:

   ```powershell
   scripts\init.cmd
   ```

2. **Start FreeLLMAPI on its own** and wait until it shows `healthy`. This
   takes a minute or two the first time, while the images download.

   ```powershell
   docker compose up -d freellmapi
   docker compose ps
   ```

3. **Set up the dashboard** at <http://localhost:3001>.
   - Create your dashboard account. The **setup code** for this step is in the
     log; it is **not** the unified key. Press Ctrl+C to stop following the log.

     ```powershell
     docker compose logs -f freellmapi
     ```

   - On **Keys**, add provider keys. Make sure at least one can make images:
     check **Models → Image**.
   - Copy your **unified key** (it starts with `freellmapi-`).

4. **Paste the unified key into `.env`.** Open it in Notepad:

   ```powershell
   notepad .env
   ```

   Put the key after `FREELLMAPI_API_KEY=`, with no spaces or quotes. Save with
   **Ctrl+S**. Notepad keeps the file's encoding. If you use **Save As**, choose
   **UTF-8**, not "UTF-8 with BOM".

5. **Start everything.** Open WebUI's image is about 6.4 GB, so the first start
   takes a while.

   ```powershell
   docker compose up -d
   ```

6. **Create your Open WebUI admin** at <http://localhost:3000>. The first
   account becomes admin. After that, signup is closed.

7. **Check it all works:**

   ```powershell
   scripts\smoke-test.cmd
   ```

   Every line should start with `[ok]`, and it should end with "All smoke
   checks passed."

## Everyday use on Windows

Run these in PowerShell or cmd, in the project folder:

```powershell
# Start / stop / status
docker compose up -d
docker compose down
docker compose ps

# Logs (press Ctrl+C to stop following)
docker compose logs -f freellmapi
docker compose logs -f open-webui

# Validate config
docker compose config --quiet

# Smoke test (health + model list + one chat completion + one image)
scripts\smoke-test.cmd

# Script tests
tests\init.test.cmd
tests\smoke.test.cmd
```

The `.cmd` scripts work from **cmd or PowerShell**, and also avoid the
"running scripts is disabled on this system" error, for that one run only.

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
- If `init.cmd` says it couldn't restrict access to your user, the folder isn't
  on an NTFS drive (e.g. a USB stick or network share). Move it to `C:\`.
- If your organisation sets the PowerShell execution policy through
  Group Policy, `-ExecutionPolicy Bypass` can't override it and the `.cmd`
  scripts won't run. Ask your IT team.
- To reset Open WebUI (see [Troubleshooting](../README.md#troubleshooting)):

  ```powershell
  docker compose stop open-webui
  Remove-Item -Recurse -Force .\data\open-webui\webui.db*, .\data\open-webui\uploads, .\data\open-webui\vector_db
  docker compose up -d
  ```

## Good to know

- For faster disk access you can keep the project inside WSL instead
  (`\\wsl$\Ubuntu\home\you\...`). Then use the Linux scripts from a WSL shell
  (`./scripts/init.sh`, `./scripts/smoke-test.sh`), not the `.cmd` ones:
  cmd can't run from a `\\wsl$` folder, and Windows file permissions don't
  apply there.
