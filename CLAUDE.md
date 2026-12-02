# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

There is no application code here. The repo is a Docker Compose deployment of two pinned upstream images, plus setup and verification scripts for Linux (Bash) and Windows (PowerShell 5.1+ with `.cmd` launchers):

- **FreeLLMAPI** (`ghcr.io/tashfeenahmed/freellmapi`): a single OpenAI-compatible `/v1` API in front of many free LLM providers. Its dashboard and API are both on `127.0.0.1:3001`.
- **Open WebUI** (`ghcr.io/open-webui/open-webui`): the chat and image UI, on port 3000 on **all interfaces** (meant to be forwarded from the router for public access; HTTPS is planned), which maps to 8080 inside the container. It reaches FreeLLMAPI at `http://freellmapi:3001/v1` over the compose network and uses the same base URL and key for chat and images.

`SPEC.md` is the source of truth for the design, boundaries and the Windows phase. `tasks/plan.md` and `tasks/todo.md` track the spec → plan → build workflow; Checkpoint E, a real run on Windows, is still open. `README.md` is a hub; the setup steps live in `docs/SETUP-LINUX.md` and `docs/SETUP-WINDOWS.md`.

## Commands

```bash
./scripts/init.sh                 # create .env with generated secrets (refuses to overwrite)
docker compose config --quiet     # validate; run before calling anything done
docker compose up -d freellmapi   # first start only (bootstrap, see below)
docker compose up -d / down / ps / logs -f <service>
./scripts/smoke-test.sh           # live end-to-end checks; SMOKE_SKIP_IMAGE=1 skips the image call
```

Each test is its own script; there is no runner. Run one at a time:

- `./tests/init.test.sh`: works in a throwaway copy and never touches the real `.env`.
- `./tests/compose.test.sh`: static checks on the resolved compose config. Starts nothing.
- `./tests/windows.test.sh`: static checks on the PowerShell and `.cmd` files. Runs on Linux.
- `./tests/readme.test.sh`: checks the docs against SPEC.md (see Docs below).
- `./tests/smoke.test.sh`: **needs the stack running**. It briefly stops `open-webui` for a negative test and calls the image endpoint.
- Windows: `tests\init.test.cmd`, `tests\smoke.test.cmd`. These have never been run on real Windows.

Pollinations, the free image provider, allows **1 image per 45 s** and returns 402 if you go faster. Never fire image requests in parallel or back to back. When the stack is busy, it returns 503 on long prompts, which is why the smoke test uses a short prompt.

## Non-obvious behaviour

- **Bootstrap order:** the unified key (`freellmapi-…`) only exists after FreeLLMAPI's first-run setup. So the first start is: start `freellmapi` alone → create the dashboard account and add provider keys on :3001 → copy the unified key into `FREELLMAPI_API_KEY` in `.env` → `docker compose up -d`.
- **Open WebUI env settings only apply on its first start**, while `./data/open-webui` is empty. After that its DB wins and changing the compose env does nothing. Later changes go through Admin → Settings.
- **`open-webui` must not get `env_file: .env`.** The `PORT=3001` in `.env` is meant for FreeLLMAPI, and Open WebUI's `start.sh` would listen on it instead of 8080. Its values are interpolated one by one in `environment:`.
- **`ENCRYPTION_KEY` encrypts the stored provider keys.** Never regenerate it on an existing install. This is why init refuses to overwrite `.env`.
- Data lives in bind mounts under `./data/`, not named volumes, so `down -v` doesn't delete it. `./data/open-webui` is owned by root, so a reset on Linux needs `sudo`.

## Conventions

- Image tags are pinned through `FREELLMAPI_TAG` and `OPENWEBUI_TAG` in `.env`. Never use `:latest`. FreeLLMAPI (3001, dashboard with provider keys) must stay on `127.0.0.1`; `open-webui:3000` is the only port published beyond it. `compose.test.sh` enforces both.
- Scripts print one `[ok]   …` or `[fail] …` line per check and exit non-zero on any failure. Keep `.sh` and `.ps1` in step: `windows.test.sh` checks that the check names in `smoke-test.ps1` and `smoke-test.sh` match.
- **PowerShell 5.1 pitfalls** (enforced by `windows.test.sh`):
  - ASCII-only files, `#Requires -Version 5.1`, no syntax that only PS7 has (`&&`, `||`, `??`, ternary, `-AsHashtable`, `-SkipHttpErrorCheck`).
  - Write `.env` with `[IO.File]::WriteAllText` and `UTF8Encoding($false)`, never `Set-Content` or `Out-File`. A BOM breaks Compose.
  - Use `Invoke-WebRequest -UseBasicParsing` and catch the 4xx/5xx exceptions it throws.
  - Use the `Get-Array` and `Get-Prop` helpers to work around `@($null)` and StrictMode.
- Every `.ps1` has a `.cmd` launcher: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0x.ps1" %*` followed by `exit /b %ERRORLEVEL%`.
- Line endings are pinned in `.gitattributes`: LF for `.sh`, `.yml`, `.md` and `.env.example`; CRLF for `.ps1` and `.cmd`.
- **Docs:** `readme.test.sh` requires that the docs contain every command in SPEC.md's Commands blocks, verbatim. It also requires that:
  - `README.md` does not repeat the setup-guide sections.
  - `docs/SETUP-WINDOWS.md` doesn't mention Linux outside its `## Good to know` section.
  - No doc contains test status or task tracking.

## Boundaries

- **Never:**
  - Print or commit `.env` values (`ENCRYPTION_KEY`, `WEBUI_SECRET_KEY`, the unified key, provider keys). Check keys only by prefix and length, and redact them as `freellmapi-***`.
  - Never print `docker compose config` output: it contains the secrets.
  - Never set `WEBUI_AUTH=False`.
- **Ask first:**
  - Deleting anything under `./data/`, or `down -v`.
  - Exposing ports beyond localhost.
  - Adding services, or enabling FreeLLMAPI's Watchtower or autoupdate.
  - Bumping image tags.
  - Changing the compose file or `.env` format for Windows.
  - Force-pushing.
