# Todo: FreeLLMAPI + Open WebUI

See [`plan.md`](plan.md) and [`../SPEC.md`](../SPEC.md).

## Phase 1: Foundation

### Task 1: Scaffolding: `.env.example`, `.gitignore`, `scripts/init.sh`
**Description:** Create the config skeleton and a script that writes a ready `.env` with generated secrets and pinned image tags.

**Acceptance criteria:**
- [x] `.env.example` documents every variable: `FREELLMAPI_TAG=v0.16.55`, `OPENWEBUI_TAG=v0.13.5`, `ENCRYPTION_KEY`, `WEBUI_SECRET_KEY`, `FREELLMAPI_API_KEY` (empty), `IMAGE_MODEL=auto`, `PORT=3001`. Each one has a one-line comment, and the file contains no real secrets.
- [x] `init.sh` writes `.env` with a 64-hex `ENCRYPTION_KEY` and a random `WEBUI_SECRET_KEY`. It refuses to run if `.env` exists, and prints no secret values.
- [x] `.gitignore` covers `.env`.

**Verification:**
- [x] `bash -n scripts/init.sh` is clean (shellcheck isn't installed here)
- [x] `./scripts/init.sh` → `.env` exists, `grep -E '^ENCRYPTION_KEY=[0-9a-f]{64}$' .env` matches
- [x] Running it a second time exits non-zero and leaves `.env` unchanged (same checksum)

**Dependencies:** None
**Files:** `.env.example`, `.gitignore`, `scripts/init.sh`, `tests/init.test.sh`
**Status:** Done. `./tests/init.test.sh` → 17/17 pass
**Scope:** S

### Task 2: FreeLLMAPI service runs healthy
**Description:** Add the `freellmapi` service to `docker-compose.yml` as described in the spec: pinned tag, `127.0.0.1:3001`, bind mount `./data/freellmapi`, healthcheck on `/api/ping`, `host.docker.internal` mapping, no Watchtower.

**Acceptance criteria:**
- [x] `docker compose up -d freellmapi` → the container reports `healthy`.
- [x] http://localhost:3001 serves the dashboard, and the port is bound only to `127.0.0.1`.
- [x] Data lives in `./data/freellmapi` in the project folder, owned by your user (UID 1000).

**Verification:**
- [x] `docker compose config --quiet` passes, and `grep -n ':latest' docker-compose.yml` finds nothing
- [x] `docker compose ps` shows healthy, and `curl -fsS http://127.0.0.1:3001/api/ping` succeeds
- [x] `ss -tlnH | grep 3001` shows only `127.0.0.1:3001`

**Dependencies:** Task 1
**Files:** `docker-compose.yml`, `tests/compose.test.sh`, `.gitignore`
**Status:** Done. `./tests/compose.test.sh` → 13/13 pass; container healthy; `/api/ping` OK; dashboard HTTP 200; only `127.0.0.1:3001` listening; DB in `./data/freellmapi` owned by UID 1000.
**Scope:** S

### ✅ Checkpoint A: FreeLLMAPI up + human bootstrap
- [x] `freellmapi` is healthy
- [x] **You:** create the dashboard account, add provider keys (at least one image-capable provider), and set `FREELLMAPI_API_KEY` in `.env`
- [x] `curl -fsS -H "Authorization: Bearer $KEY" http://127.0.0.1:3001/v1/models` lists models

## Phase 2: Vertical slices

### Task 3: Chat slice: Open WebUI talks to FreeLLMAPI
**Description:** Add the `open-webui` service: pinned tag, `127.0.0.1:3000→8080`, bind mount `./data/open-webui`, `depends_on: freellmapi (service_healthy)`, OpenAI connection to `http://freellmapi:3001/v1` with the unified key, Ollama off, signup off after the first admin, `WEBUI_SECRET_KEY` from `.env`. Before choosing the final env vars, check the pinned version's behaviour for `ENABLE_SIGNUP` (first admin) and for persisted config.

**Acceptance criteria:**
- [x] The first signup at http://localhost:3000 becomes admin, and a second signup is refused. (Admin: you. Refusal: 403 proven on a fresh install; live `/api/config` shows `enable_signup=false`.)
- [x] The model picker lists FreeLLMAPI models, including `auto`, without any manual connection setup.
- [x] A chat message gets a streamed reply.

**Verification:**
- [x] `docker compose config --quiet` passes, and both services are healthy/running
- [x] `docker compose exec open-webui curl -fsS http://freellmapi:3001/api/ping` succeeds
- [x] `ss -tlnH` shows only `127.0.0.1:3000` and `127.0.0.1:3001`
- [x] Manual: log in, choose `auto`, send "hi", and get a streamed reply

**Dependencies:** Task 2, Checkpoint A
**Files:** `docker-compose.yml`, `tests/compose.test.sh`
**Status:** Automated parts done. `./tests/compose.test.sh` → 26/26; both containers healthy; in-container `/v1/models` → 338 models; `auto` chat completion OK (routed to kilo/nemotron); `/api/config` shows signup=false, auth=true. UI criteria confirmed by you in Checkpoint B.
**Notes:** no `env_file` on open-webui (its `start.sh` would pick up `PORT=3001`); `./data/open-webui` files are owned by root (the image runs as root).
**Scope:** S

### Task 4: Image slice: generation through FreeLLMAPI
**Description:** Check the Open WebUI v0.13.5 image env var names, then add them to the `open-webui` service: engine `openai`, base URL `http://freellmapi:3001/v1`, unified key, model `${IMAGE_MODEL:-auto}`.

**Acceptance criteria:**
- [x] Image generation is turned on in Open WebUI with no admin-panel changes.
- [x] Asking for an image in a chat shows the generated image.
- [x] If `auto` is rejected, `IMAGE_MODEL` is set to a working model id and documented. (`auto` works, so nothing to change.)

**Verification:**
- [x] `curl -fsS -X POST http://127.0.0.1:3001/v1/images/generations -H "Authorization: Bearer $KEY" -H 'Content-Type: application/json' -d '{"prompt":"a red apple"}'` returns `data[0].b64_json` or `data[0].url`
- [x] Manual: an image prompt in a chat shows the image

**Dependencies:** Task 3
**Files:** `docker-compose.yml`, `tests/compose.test.sh`, `SPEC.md`, `tasks/plan.md`
**Status:** Built for **fresh installs**, verified end to end with a throwaway Open WebUI: first-admin signup OK, second signup 403, `images.connections` created with model `auto`, and `POST /api/v1/images/generations` → HTTP 200 with a real 512×512 JPEG. `./tests/compose.test.sh` → 31/31.
**Resolved:** your existing Open WebUI had saved `image_generation.enable=false` on its first start in Task 3. At your request I reset it: deleted `webui.db`, `uploads/` and `vector_db/`, kept `cache/` (the embedding model). It restarted with image generation on and the `auto` connection. You need to sign up again (Checkpoint B).
**Note:** the only image provider right now is Pollinations, which allows 1 image every 45 s per IP. Requests faster than that fail with 402 `FREE_LIMIT`. When Pollinations is busy it also refuses **long** prompts with 503 "Classic API is at its limit" while short ones still work (2026-11-30: 4 long prompts failed, 2 short ones succeeded). Open WebUI's chat model writes long prompts, so ask it to use a short prompt verbatim, or add a second image provider.
**Scope:** XS

### ✅ Checkpoint B: UI end to end
- [x] **You:** check chat and image generation in the browser, and confirm a second signup is refused (chat + image confirmed by you; signup off per `/api/config`)

## Phase 3: Verification + docs

### Task 5: `scripts/smoke-test.sh`
**Description:** One script that runs every automated check from the spec's testing table and prints `[ok]` / `[fail]` lines.

**Acceptance criteria:**
- [x] Checks: compose config is valid; no `:latest`; ports only on 127.0.0.1; both containers healthy/running; Open WebUI → FreeLLMAPI ping; `/v1/models` ≥1; chat completion returns non-empty content; image generation returns `b64_json`/`url`.
- [x] Reads the key from `.env` and never prints it. Fails clearly if the key is missing. Retries once on 429/5xx.
- [x] Exits 0 only if every check passes.

**Verification:**
- [x] `bash -n` is clean (shellcheck isn't installed here)
- [x] `./scripts/smoke-test.sh` → exit 0 on the running stack
- [x] Negative test: `docker compose stop open-webui` → script exits non-zero with a `[fail]` line, then restart the service

**Dependencies:** Task 4
**Files:** `scripts/smoke-test.sh`, `tests/smoke.test.sh`
**Status:** Done. `./tests/smoke.test.sh` → 6/6 (syntax; missing key → clear `[fail]`; open-webui stopped → non-zero + `[fail]`; full run → 13/13 `[ok]` incl. a real image; the key is never printed). Image check uses a short prompt and waits 46 s before its one retry. `SMOKE_SKIP_IMAGE=1` skips the image call.
**Scope:** S

### Task 6: `README.md`
**Description:** A short guide covering prerequisites, `init.sh`, the bootstrap steps (start freellmapi → dashboard → keys including an image provider → unified key into `.env` → `up -d`), URLs, the smoke test, the upgrade steps (bump tags → pull → up), troubleshooting for persisted Open WebUI config, and a warning never to change `ENCRYPTION_KEY`.

**Acceptance criteria:**
- [x] Following the README from scratch on a clean checkout reaches a working stack.
- [x] Commands match the spec's Commands section exactly.

**Verification:**
- [x] Manual read-through against the spec

**Dependencies:** Task 5
**Files:** `README.md`, `tests/readme.test.sh`, `SPEC.md` (Commands now lists all three test scripts)
**Status:** Done. `./tests/readme.test.sh` → 29/29 (every SPEC command verbatim, bootstrap order, key topics, links resolve, no secrets). "From scratch on a clean checkout" is checked by the read-through, not re-run, since that would mean wiping your data.
**Scope:** XS

### ✅ Checkpoint C: Complete
- [x] `./scripts/smoke-test.sh` exits 0
- [x] After `docker compose down && docker compose up -d`, the login, chats and provider keys persist
- [x] All 9 spec success criteria are met (2026-11-30: data survived your down/up; both healthy within ~2 min; smoke test 0; LAN IP 192.168.x:3000/3001 refused, listeners 127.0.0.1 only)
- [ ] Your final review

---

# Phase 2: Windows support

See [`plan.md` → Phase 2](plan.md#phase-2-windows-support) and [`SPEC.md` → Phase 2](../SPEC.md#phase-2-windows-support).
**Verification:** checks marked *(here)* run on this machine. Checks marked *(Windows)* are for you to run on Windows later.

## Phase 2a: Foundation

### Task 7: `.gitattributes` + `tests/windows.test.sh`
**Description:** Pin line endings per file type, and start the static Windows test with line-ending checks.

**Acceptance criteria:**
- [x] `.gitattributes`: `*.sh`, `*.yml`, `.env.example`, `*.md` → `eol=lf`; `*.ps1`, `*.cmd` → `eol=crlf`.
- [x] `tests/windows.test.sh` checks each rule with `git check-attr eol`.
- [x] Existing files don't change in the index (`git add --renormalize .` shows no diff).

**Verification:**
- [x] *(here)* `./tests/windows.test.sh` fails before `.gitattributes` exists and passes after
- [x] *(here)* `git add --renormalize . && git status --short` shows nothing unexpected

**Dependencies:** None
**Files:** `.gitattributes`, `tests/windows.test.sh`
**Status:** Done. `./tests/windows.test.sh` → 15/15 (14 per-path eol rules via `git check-attr`, plus no committed non-Windows file has CRLF). `git add --renormalize .` changed nothing.
**Scope:** XS

## Phase 2b: Vertical slices

### Task 8: Init slice
**Description:** `scripts/init.ps1` with the same behaviour as `init.sh`, a `scripts/init.cmd` launcher, and `tests/init.test.ps1` + `tests/init.test.cmd` covering the same cases as `init.test.sh`, plus no BOM, LF only and a user-only ACL.

**Acceptance criteria:**
- [x] `init.ps1`:
  - Refuses if `.env` exists.
  - Writes two different 64-hex secrets from `RandomNumberGenerator`.
  - Keeps the tags from `.env.example` and leaves `FREELLMAPI_API_KEY` empty.
  - UTF-8 without BOM, LF only.
  - User-only ACL.
  - Prints no secret.
  - Works from any directory.
- [x] `init.cmd` launches it with `-NoProfile -ExecutionPolicy Bypass` and returns its exit code.
- [x] `init.test.ps1` runs in a throwaway copy and never touches the real `.env`.
- [x] `windows.test.sh` additionally checks:
  - Every `.ps1` in `scripts/` and `tests/` has a `.cmd` launcher with `Bypass` and `exit /b`.
  - No PowerShell-7-only syntax.
  - No `Set-Content`/`Out-File` writing `.env`.
  - `#Requires -Version 5.1`.

**Verification:**
- [x] *(here)* `./tests/windows.test.sh` fails before the files exist and passes after
- [x] *(here)* `./tests/init.test.sh` still passes
- [ ] *(Windows)* `tests\init.test.cmd` passes from cmd and from PowerShell 5.1

**Dependencies:** Task 7
**Files:** `scripts/init.ps1`, `scripts/init.cmd`, `tests/init.test.ps1`, `tests/init.test.cmd`, `tests/windows.test.sh`
**Status:** Done here; **not yet run on Windows.** `./tests/windows.test.sh` → 34/34 (launchers, `#Requires 5.1`, no PS7-only syntax, ASCII only, CRLF in the working tree, no Set-Content/Out-File, no secret printed, BOM-less write, crypto RNG, ACL). All 7 deliberate breakages were caught. `init.test.ps1` has 18 cases, including no BOM, no CR and a user-only ACL. It runs through `init.cmd` on Windows, or with the current pwsh elsewhere. Git stores the files as LF and checks them out as CRLF.
**Scope:** S

### Task 9: Smoke slice
**Description:** `scripts/smoke-test.ps1` mirrors `smoke-test.sh`: the same checks, names, order, short image prompt, 46 s retry and `SMOKE_SKIP_IMAGE`. It also gets a `scripts/smoke-test.cmd` launcher, and `tests/smoke.test.ps1` + `tests/smoke.test.cmd` covering the same cases as `smoke.test.sh`.

**Acceptance criteria:**
- [x] It uses `ConvertFrom-Json` and an `Invoke-Api` helper (`-UseBasicParsing`, 4xx/5xx caught, returns status and body). `Get-NetTCPConnection` gives `[skip]` when it's unavailable.
- [x] It reads the key from `.env`, never prints it, and fails clearly if it's missing. It exits 0 only if every check passes.
- [x] `windows.test.sh` checks that the `[ok]`/`[fail]` check names in `smoke-test.ps1` match `smoke-test.sh`.

**Verification:**
- [x] *(here)* `./tests/windows.test.sh` passes, including name parity
- [x] *(here)* `./tests/smoke.test.sh` still passes
- [ ] *(Windows)* `scripts\smoke-test.cmd` exits 0, and `tests\smoke.test.cmd` passes

**Dependencies:** Task 7 (Task 8 for the launcher checks)
**Files:** `scripts/smoke-test.ps1`, `scripts/smoke-test.cmd`, `tests/smoke.test.ps1`, `tests/smoke.test.cmd`, `tests/windows.test.sh`
**Status:** Done here; **not yet run on Windows.** `./tests/windows.test.sh` → 55/55, including "reports the same 13 checks as smoke-test.sh". All 6 deliberate breakages were caught (renamed check, dropped check, no UseBasicParsing, Invoke-RestMethod, long prompt, `??`). Native commands run with `ErrorActionPreference=Continue`, because in 5.1 stderr would throw under Stop. `Get-Array` avoids `@($null).Count == 1`. `smoke-test.sh` is unchanged, so its live test wasn't re-run.
**Scope:** M

## Phase 2c: Docs

### Task 10: README Windows section
**Description:** Add a "Windows (Docker Desktop)" section to the README. It covers the prerequisites, the `.cmd` commands from cmd and PowerShell, how to set `SMOKE_SKIP_IMAGE` in each shell (with quotes in cmd), and a note that Windows is unverified until Checkpoint E.

**Acceptance criteria:**
- [x] Every Windows command in SPEC Phase 2 → Commands appears verbatim in the README.
- [x] `readme.test.sh` checks those commands as well.

**Verification:**
- [x] *(here)* `./tests/readme.test.sh` fails before the section exists and passes after

**Dependencies:** Tasks 8, 9
**Files:** `README.md`, `tests/readme.test.sh`
**Status:** Done. `./tests/readme.test.sh` → 39/39: every SPEC Phase 2 Windows command appears verbatim, `SMOKE_SKIP_IMAGE` is shown for both shells (quoted in cmd), and the "not run on Windows yet" status is stated. The section also covers saving `.env` in Notepad as UTF-8 without BOM, cloning rather than downloading a ZIP, keeping the project in WSL for speed, and a PowerShell reset command that needs no sudo.
**Scope:** XS

### ✅ Checkpoint D: Done here
- [x] `./tests/windows.test.sh` passes (55/55)
- [x] All phase-1 tests still pass (init 17, compose 31, readme 39; smoke 6 at Task 5, scripts unchanged since)
- [x] Your review of the `.ps1` scripts. An independent reviewer found no critical issues and five important ones, all fixed:
  1. `smoke-test.ps1` could skip a check on an unexpected error and still exit 0. It now has a script-level `trap` that counts the error as a failure, with the key hidden.
  2. The exposure check skipped where Bash fails. It now reports `[fail]` when no listener is visible, and `[skip]` only when the cmdlet is missing.
  3. The README pointed to a `\\wsl$` location that the `.cmd` scripts can't use. It now says to use the Linux scripts from a WSL shell, and `init.ps1` prints a clear message about NTFS/WSL when it can't set permissions.
  4. PowerShell 7 was never run on Windows. Both `.test.ps1` files now also run with `pwsh` when it's installed.
  5. The temp file had its folder's inherited permissions for a short window. Secrets are now written inside a user-only temp folder that its files inherit from.

  Also fixed:
  - The key is hidden before error text is shortened, in both `.ps1` and `.sh`.
  - `Push-Location` instead of `Set-Location`.
  - An empty body is no longer parsed as JSON.
  - `$r` is reset before each run in the tests, and setup failures are reported.
  - The PowerShell-7-only parameter grep was extended.
  - README: how to clear `SMOKE_SKIP_IMAGE`, and warnings about OneDrive, Group Policy and running as administrator.

  Nits skipped:
  - `[fail]` output goes to stdout, not stderr.
  - Three slightly different `.env` readers.
  - An empty `docker inspect` state message.
  - An `@{}` error print.

  **Note:** `windows.test.sh` guards against the scripts drifting from the Bash versions and against known 5.1 pitfalls. It doesn't prove the behaviour; only Checkpoint E does.

### ⏳ Checkpoint E: Verified on Windows (needs a Windows machine)
- [ ] *(Windows)* `scripts\init.cmd` from cmd and from PowerShell 5.1 → working `.env` (no BOM, LF, user-only ACL); a second run refuses
- [ ] *(Windows)* `scripts\smoke-test.cmd` exits 0 on Docker Desktop
- [ ] *(Windows)* `tests\init.test.cmd` and `tests\smoke.test.cmd` pass
