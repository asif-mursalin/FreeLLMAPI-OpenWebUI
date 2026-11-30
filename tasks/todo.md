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
