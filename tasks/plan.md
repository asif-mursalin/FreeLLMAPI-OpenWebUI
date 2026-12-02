# Implementation Plan: FreeLLMAPI + Open WebUI (Docker, Linux)

Source of truth: [`SPEC.md`](../SPEC.md).

## Overview

One Docker Compose stack on this Linux machine:
- **FreeLLMAPI** (`v0.16.55`) on `127.0.0.1:3001`. It combines many free LLM providers behind one OpenAI-compatible `/v1` API and has its own admin dashboard.
- **Open WebUI** (`v0.13.5`) on `127.0.0.1:3000`. It provides the chat interface and image generation, and calls FreeLLMAPI over the internal Docker network.

The deliverables are a compose file, an `.env.example`, two Bash scripts (`init.sh`, `smoke-test.sh`) and a README. There is no application code.

## Architecture Decisions

- **Prebuilt, pinned images.** Both tags were checked on ghcr on 2026-11-30. FreeLLMAPI only publishes `v`-prefixed tags.
- **Data in the project folder.** Both services bind-mount `./data/<service>`, which is gitignored, instead of using Docker named volumes.
- **Localhost only.** Every published port is `127.0.0.1:…`. No LAN access, reverse proxy or Watchtower.
- **One backend, two uses.** Open WebUI's chat and image settings both point at `http://freellmapi:3001/v1` and use the same unified key. Ollama is turned off.
- **Two-step bootstrap.** FreeLLMAPI starts first. You create its dashboard account, add provider keys and copy the unified key into `.env`. Only then does Open WebUI start. This matters because Open WebUI saves some env-provided settings to its database on first boot (see Risks).
- **Secrets only in `.env`.** `init.sh` generates `ENCRYPTION_KEY` and `WEBUI_SECRET_KEY`, refuses to overwrite an existing `.env`, and never prints secrets.
- **No CORS config.** The browser only talks to each service on its own address, and Open WebUI → FreeLLMAPI is server-to-server. Direct Connections stays off.

## Dependency Graph

```
.env.example + init.sh  (secrets, tags)
        │
        ▼
compose: freellmapi service ──► [HUMAN] bootstrap: dashboard account,
        │                        provider keys (incl. one image provider),
        │                        unified key → .env
        ▼
compose: open-webui service (chat)
        │
        ▼
open-webui image-generation settings
        │
        ▼
smoke-test.sh  ──►  README.md
```

The order is strictly sequential: each step needs the one before it running. There's no useful parallel work at this size.

## Task List

### Phase 1: Foundation
- [x] **Task 1:** Scaffolding: `.env.example`, `.gitignore`, `scripts/init.sh` (S)
- [x] **Task 2:** FreeLLMAPI service runs healthy on `127.0.0.1:3001` (S)

### Checkpoint A: FreeLLMAPI up + human bootstrap
- [x] `docker compose ps` shows `freellmapi` healthy
- [x] **You:** create the dashboard account at http://localhost:3001, add provider keys (at least one with image models; check **Models → Image**), and paste the unified key into `.env` as `FREELLMAPI_API_KEY`
- [x] `curl` `/v1/models` with that key returns models

### Phase 2: Vertical slices
- [x] **Task 3:** Chat slice: Open WebUI connected to FreeLLMAPI, admin-only signup (S)
- [x] **Task 4:** Image slice: Open WebUI image generation through FreeLLMAPI (XS)

### Checkpoint B: UI works end to end
- [x] **You:** log in, send a chat, and generate one image in the browser
- [x] A second signup attempt is refused

### Phase 3: Verification + docs
- [x] **Task 5:** `scripts/smoke-test.sh` covering every automated check in the spec (S)
- [x] **Task 6:** `README.md` quick start and bootstrap guide (XS)

### Checkpoint C: Complete
- [x] `./scripts/smoke-test.sh` exits 0
- [x] `docker compose down && docker compose up -d` keeps the login, chats and provider keys
- [x] All 9 spec success criteria are met (2026-11-30: data survived your down/up; both healthy within ~2 min; smoke test 0; LAN IP 192.168.x:3000/3001 refused, listeners 127.0.0.1 only)
- [ ] Your review

## Risks and Mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| Open WebUI saves env settings to its DB on first boot, so later `.env` changes have no effect. **Confirmed in Task 4** (my Task 3 reading was wrong): 410 config rows written on first start, including `images.connections`. | High | Env configures fresh installs only (proven with a throwaway instance). For an existing install, use Admin → Settings. Documented in compose comments, SPEC and README. | Start Open WebUI only after the key is in `.env` (Checkpoint A). In Task 3, check the pinned version's behaviour and `ENABLE_PERSISTENT_CONFIG`. Document the fix in the README: Admin → Settings, or reset `./data/open-webui` with your approval. |
| ~~Image env var names may differ~~ **Checked in v0.13.5 `config.py`:** `ENABLE_IMAGE_GENERATION`, `IMAGE_GENERATION_ENGINE`, `IMAGE_GENERATION_MODEL`, `IMAGES_OPENAI_API_BASE_URL`, `IMAGES_OPENAI_API_KEY` all exist. | Low | In Task 4, check them against the Open WebUI docs or the image's `config.py` before use. |
| `auto` isn't accepted as an image model by Open WebUI or FreeLLMAPI | Med | Fall back to a specific model id from **Models → Image** through `IMAGE_MODEL` in `.env`. |
| None of the added providers serves images | Med | Checkpoint A explicitly asks for an image-capable provider. The smoke test reports a clear `[fail]` for images. |
| Open WebUI's `start.sh` listens on `$PORT`; `.env` has `PORT=3001` for FreeLLMAPI | High | Open WebUI gets no `env_file`, only explicit vars. `tests/compose.test.sh` guards it. |
| Free-tier rate limits make the smoke test flaky | Low | Short prompts, one retry on 429/5xx, and a clear message. |
| Pollinations (only image provider) refuses long prompts with 503 when busy, and allows 1 image / 45 s per IP | Med | **Seen at Checkpoint B.** Smoke test uses a short prompt and spaces image calls ≥45 s. README tells you to ask for a short prompt or add a second image provider. |
| ~~`ENABLE_SIGNUP=false` blocks the first admin~~ **Checked in `routers/auths.py`:** the first admin is never gated, and signup turns itself off after the first user. | Low | Check in Task 3. If it does, start with signup on, create the admin, then turn it off. |
| A `${VAR:?}` guard on `FREELLMAPI_API_KEY` would stop `freellmapi` from starting alone during bootstrap | Low | Use `${FREELLMAPI_API_KEY:-}` in compose. `smoke-test.sh` checks that the key is set. |

## Open Questions

- ~~The folder isn't a git repo.~~ Resolved: you ran `git init`; every task is committed.

---

# Phase 2: Windows support

Source of truth: [`SPEC.md` → Phase 2](../SPEC.md#phase-2-windows-support).

## Overview

Windows versions of the two user-facing scripts, for Docker Desktop:
- `init.ps1` and `smoke-test.ps1`, which run in PowerShell 5.1 and 7.
- `.cmd` launchers so both also run from cmd.
- A `.gitattributes` that keeps line endings correct.
- PowerShell tests for you to run on Windows.
- `tests/windows.test.sh` for the checks that can run here.

The compose file and `.env` format stay the same.

## Architecture Decisions

- **PowerShell does the work; `.cmd` only launches it.** Each launcher calls `powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0<name>.ps1"` and passes the exit code through. There's one implementation per script, it works from both shells, and it sidesteps the execution-policy error.
- **Target PowerShell 5.1.** If it runs on 5.1 it runs on 7. No `&&`/`||`/`??`/ternary.
- **No external tools on Windows.** `ConvertFrom-Json` replaces jq, `Invoke-WebRequest -UseBasicParsing` replaces curl, and `Get-NetTCPConnection` replaces ss. `docker` is the only dependency.
- **Mirror, don't redesign.** The same check names, order and output as the `.sh` scripts. `windows.test.sh` checks that the check names match, so the two can't drift apart.
- **Two kinds of verification.** The static checks run here on every task. The behaviour tests (`*.test.ps1`) are written now and run by you on Windows later.

## Dependency Graph

```
.gitattributes + windows.test.sh (line-ending checks)
        │
        ├──► init slice: init.ps1 + init.cmd + init.test.ps1/.cmd
        │
        └──► smoke slice: smoke-test.ps1 + smoke-test.cmd + smoke.test.ps1/.cmd
                     │
                     ▼
              README Windows section
```

The init and smoke slices are independent of each other. They run in sequence only so each stays small and reviewable.

## Task List

### Phase 2a: Foundation
- [x] **Task 7:** `.gitattributes` + `tests/windows.test.sh` with line-ending checks (XS)

### Phase 2b: Vertical slices
- [x] **Task 8:** Init slice: `init.ps1`, `init.cmd`, `init.test.ps1`, `init.test.cmd` (S)
- [x] **Task 9:** Smoke slice: `smoke-test.ps1`, `smoke-test.cmd`, `smoke.test.ps1`, `smoke.test.cmd` (M)

### Phase 2c: Docs
- [x] **Task 10:** README Windows section + `readme.test.sh` checks (XS)

### Checkpoint D: Done here
- [x] `./tests/windows.test.sh` passes
- [x] All phase-1 tests still pass (`init`, `compose`, `smoke`, `readme`)
- [x] Your review of the `.ps1` scripts (independent review; 5 important findings fixed, see todo.md)

### Checkpoint E: Verified on Windows (open until you have a Windows machine)
- [ ] `scripts\init.cmd` from cmd and from PowerShell 5.1: `.env` works (no BOM, LF, user-only ACL); a second run refuses
- [ ] `scripts\smoke-test.cmd` exits 0 on Docker Desktop after the bootstrap steps
- [ ] `tests\init.test.cmd` and `tests\smoke.test.cmd` pass

## Risks and Mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| Nothing can run on Windows during the build | High | Static checks in `windows.test.sh`. Keep the PowerShell plain and close to the Bash version. Checkpoint E stays open, and the README says Windows is unverified until then. |
| PowerShell 5.1 `Invoke-WebRequest` throws on 4xx/5xx | Med | One `Invoke-Api` helper that catches `WebException` and returns `{Status, Body}`. Always `-UseBasicParsing`. |
| `.env` gets a BOM or CRLF and breaks compose | High | `[IO.File]::WriteAllText(path, text, (New-Object Text.UTF8Encoding $false))`, joined with `"`n"`. `init.test.ps1` checks the first bytes and that there's no `\r`. `windows.test.sh` bans `Set-Content`/`Out-File` on `.env`. |
| PowerShell-7-only syntax sneaks in | Med | `windows.test.sh` greps for `&&`, `||`, `??`, `?.`, ternary and `-Parallel` in `.ps1` files. |
| Git `autocrlf` rewrites `.sh`/`.env.example` on Windows | Med | `.gitattributes` with explicit `eol` per type, checked with `git check-attr`. |
| `.cmd` launchers stored with LF misbehave in cmd | Low | `*.cmd text eol=crlf`. `windows.test.sh` checks that the committed blob gets CRLF on checkout. |
| Bind-mount ownership on Docker Desktop (UID 1000) | Low | Docker Desktop doesn't enforce UIDs on Windows paths. Check at Checkpoint E. |
