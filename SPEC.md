# Spec: FreeLLMAPI + Open WebUI (Docker)

## Objective

Run [FreeLLMAPI](https://github.com/tashfeenahmed/freellmapi) locally in Docker. It combines the free tiers of many LLM providers behind one OpenAI-compatible `/v1` endpoint. Put **Open WebUI** in front of it as a ChatGPT-style chat interface. Both services start with one `docker compose up -d`.

**User:** one person on this machine (single-user, local only).

**User stories**
- As the user, I open `http://localhost:3000` and chat with any model from my FreeLLMAPI pool, including `auto` routing.
- As the user, I generate images from Open WebUI (the image button in a chat), served by FreeLLMAPI's `/v1/images/generations`.
- As the user, I open `http://localhost:3001` to manage provider keys, the fallback chain and analytics in the FreeLLMAPI dashboard.
- As the user, my keys, chats and settings survive `docker compose down` / `up` and image upgrades.

### Assumptions (confirmed)
1. Use the **prebuilt image** `ghcr.io/tashfeenahmed/freellmapi`, pinned to a release tag. No source build.
2. Bind both services to **127.0.0.1 only**. Nothing is reachable from the LAN or the internet.
3. In Open WebUI, the first signup becomes admin, then **signup is disabled**.
4. **No Ollama**. FreeLLMAPI is the only model backend.
5. Docker 29.x and Compose v5 are installed on the host. **This phase supports Linux only.** Windows comes in the next phase.

### Architecture

```
Browser ──► 127.0.0.1:3000 ──► open-webui ──(internal net)──► http://freellmapi:3001/v1
Browser ──► 127.0.0.1:3001 ──► freellmapi (dashboard + /v1) ──► free LLM providers (internet)
```

Open WebUI uses the **same base URL and key for both** chat (`/v1/chat/completions`) and images (`/v1/images/generations`). FreeLLMAPI returns images in the OpenAI format (`b64_json` or `url`), and `model` is optional (it routes automatically when left out). Open WebUI reaches FreeLLMAPI by its service name on the compose network. It authenticates with FreeLLMAPI's **unified API key** (`freellmapi-…`).

**No CORS setup needed:** the browser only talks to Open WebUI (`:3000`) and the FreeLLMAPI dashboard (`:3001`), and each serves its own pages and API from its own address. Open WebUI's calls to FreeLLMAPI are server-to-server. Keep Open WebUI's "Direct Connections" (browser → API) turned off. That feature is the one that would bring CORS into play.

### Bootstrap order (the key is chicken-and-egg)
The unified key only exists after FreeLLMAPI's first-run setup. So the first start looks like this:
1. `docker compose up -d freellmapi`. Open :3001 and create the dashboard account.
2. Add at least one provider key on **Keys**, then copy the unified key. For images to work, at least one of the added providers must serve image models. Check the dashboard's **Models → Image** tab.
3. Put it in `.env` as `FREELLMAPI_API_KEY=…` and run `docker compose up -d`. Open WebUI then starts with the connection preconfigured.

## Tech Stack

| Component | Image | Pin |
|---|---|---|
| FreeLLMAPI | `ghcr.io/tashfeenahmed/freellmapi` | `v0.16.55` (verified on ghcr) |
| Open WebUI | `ghcr.io/open-webui/open-webui` | `v0.13.5` (verified on ghcr) |
| Orchestration | Docker Compose v5 | — |

Image tags live in `.env` (`FREELLMAPI_TAG`, `OPENWEBUI_TAG`). `:latest` is never used.

## Commands

```bash
# First-time setup: generates .env with secrets (ENCRYPTION_KEY, WEBUI_SECRET_KEY)
./scripts/init.sh

# Start / stop / status
docker compose up -d
docker compose down
docker compose ps

# Logs
docker compose logs -f freellmapi
docker compose logs -f open-webui

# Script tests
./tests/init.test.sh
./tests/compose.test.sh
./tests/smoke.test.sh

# Validate config
docker compose config --quiet

# Smoke test (health + model list + one chat completion + one image)
./scripts/smoke-test.sh

# Upgrade: bump the tags in .env, then
docker compose pull && docker compose up -d

```

## Project Structure

```
.
├── SPEC.md               → This spec
├── README.md             → Quick start + bootstrap steps
├── docker-compose.yml    → Both services and their network
├── data/                 → All persistent data, bind-mounted (gitignored)
│   ├── freellmapi/       → FreeLLMAPI SQLite DB (encrypted provider keys, settings, usage)
│   └── open-webui/       → Open WebUI DB, chats, generated images
├── .env.example          → Every variable, documented, no secrets
├── .env                  → Real values (gitignored)
├── .gitignore            → .env
├── scripts/
│   ├── init.sh           → Create .env from the example with generated secrets (refuses to overwrite)
│   └── smoke-test.sh     → End-to-end checks (see Testing)
├── tests/
│   └── init.test.sh      → Tests for init.sh (runs in a throwaway copy, never touches the real .env)
└── tasks/                → plan.md / todo.md (spec workflow)
```

## Code Style

**Compose:** a pinned tag on every image, ports always bound to `127.0.0.1`, healthchecks, data bind-mounted under `./data/`, secrets only from `.env`.

```yaml
services:
  freellmapi:
    image: ghcr.io/tashfeenahmed/freellmapi:${FREELLMAPI_TAG:?set in .env}
    env_file: .env
    environment:
      NODE_ENV: production
      PORT: 3001
    ports:
      - "127.0.0.1:3001:3001"
    volumes:
      - ./data/freellmapi:/app/server/data
    extra_hosts:
      - "host.docker.internal:host-gateway"
    healthcheck:
      test: ["CMD", "node", "-e", "fetch('http://127.0.0.1:3001/api/ping').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]
      interval: 30s
      timeout: 5s
      retries: 3
    restart: unless-stopped

  open-webui:
    image: ghcr.io/open-webui/open-webui:${OPENWEBUI_TAG:?set in .env}
    depends_on:
      freellmapi:
        condition: service_healthy
    environment:   # no env_file: .env's PORT=3001 would move Open WebUI off 8080
      OPENAI_API_BASE_URL: http://freellmapi:3001/v1
      OPENAI_API_KEY: ${FREELLMAPI_API_KEY:-}
      ENABLE_OLLAMA_API: "false"
      ENABLE_SIGNUP: "false"        # first account is still allowed and becomes admin
      ENABLE_DIRECT_CONNECTIONS: "false"
      ENABLE_IMAGE_GENERATION: "true"
      IMAGE_GENERATION_ENGINE: openai
      IMAGES_OPENAI_API_BASE_URL: http://freellmapi:3001/v1
      IMAGES_OPENAI_API_KEY: ${FREELLMAPI_API_KEY:-}
      IMAGE_GENERATION_MODEL: ${IMAGE_MODEL:-auto}   # check that `auto` is accepted; otherwise set a model id from Models → Image
      WEBUI_SECRET_KEY: ${WEBUI_SECRET_KEY:?set in .env}
    ports:
      - "127.0.0.1:3000:8080"
    volumes:
      - ./data/open-webui:/app/backend/data
    restart: unless-stopped
```

**Shell scripts:** `#!/usr/bin/env bash`, `set -euo pipefail`, no secrets echoed, non-zero exit on failure, short output in `[ok]` / `[fail]` lines.

> Checked against the v0.13.5 source (2026-11-30): the first admin is never gated by `ENABLE_SIGNUP`, and signup turns itself off after the first user. All image env var names above exist. **Correction (Task 4):** on its *first* start (empty `./data/open-webui`) Open WebUI copies all env-provided settings into its DB, about 410 rows. From then on the DB wins, and changing these env vars has no effect. The image settings are also turned once into an `images.connections` entry. So the env vars only configure a **fresh** install; later changes go through Admin → Settings. Open WebUI must not get `env_file: .env`, because its `start.sh` would listen on `PORT=3001`.

## Testing Strategy

This is infrastructure, so testing means **verifying the running stack**, not unit tests.

| Level | Check | How |
|---|---|---|
| Script | `init.sh` makes valid secrets, mode 600, never overwrites, never prints secrets | `./tests/init.test.sh` |
| Static | Compose file is valid, no `:latest`, all ports on 127.0.0.1 | `docker compose config --quiet` + grep in `smoke-test.sh` |
| Health | Both containers are `healthy`/`running` | `docker compose ps` |
| API | `GET /v1/models` with the unified key returns ≥1 model | `curl` in `smoke-test.sh` |
| E2E API | `POST /v1/chat/completions` (model `auto`) returns non-empty content | `curl` in `smoke-test.sh` |
| E2E images | `POST /v1/images/generations` returns `data[0]` with `b64_json` or `url` | `curl` in `smoke-test.sh` |
| Network | Open WebUI container can reach `http://freellmapi:3001/api/ping` | `docker compose exec open-webui curl …` |
| Exposure | Neither port answers on the LAN IP | `ss -tlnp` shows only `127.0.0.1:3000/3001` |
| Manual UI | Log in to Open WebUI, pick a model, get a streamed reply, and generate one image in a chat | browser |
| Persistence | After `down` + `up`, the admin login, chats and provider keys still exist | manual |

## Boundaries

**Always**
- Pin image tags. Keep secrets only in `.env` (gitignored), never in compose or scripts.
- Bind published ports to `127.0.0.1`.
- Run `docker compose config --quiet` before telling the user something is done.
- Keep all persistent data in `./data/` inside this project folder (bind mounts, not Docker named volumes), so it's visible and easy to move with the project.

**Ask first**
- Exposing anything beyond localhost (LAN, reverse proxy, tunnel).
- Turning on FreeLLMAPI's `autoupdate`/Watchtower profile (it needs the Docker socket, which is root-equivalent).
- Adding services (Ollama, a reverse proxy, a vector DB, …).
- Deleting anything under `./data/`, `docker compose down -v`, or anything else that deletes data.
- Upgrading image tags.

**Never**
- Commit or print `ENCRYPTION_KEY`, `WEBUI_SECRET_KEY`, the unified key or provider keys.
- Use `:latest` tags.
- Regenerate `ENCRYPTION_KEY` on an existing install. That makes the stored provider keys unreadable.
- Use `WEBUI_AUTH=False`.

## Success Criteria

1. `docker compose up -d` from a clean checkout (after `init.sh` and the bootstrap steps) brings up both containers healthy in under 2 minutes.
2. `http://localhost:3000` shows Open WebUI login. The first account becomes admin, and a second signup attempt is refused.
3. The Open WebUI model picker lists FreeLLMAPI models (including `auto`), with no manual connection setup in the UI.
4. A chat message gets a streamed reply in Open WebUI.
5. Image generation is on in Open WebUI with no manual setup, and asking for an image in a chat shows the generated image.
6. `http://localhost:3001` serves the FreeLLMAPI dashboard.
7. `./scripts/smoke-test.sh` exits 0.
8. Neither service is reachable from another device on the LAN.
9. Data persists across `docker compose down && docker compose up -d`.

## Next Phase

- **Windows support.** Add PowerShell versions of the scripts (`init.ps1`, `smoke-test.ps1`) that behave the same as the `.sh` ones and run on Docker Desktop, plus a `.gitattributes` for line endings. Spec it once this phase works.

## Out of Scope

- Backups. FreeLLMAPI's own Backups page and Open WebUI's export are available if needed.
- Video, text-to-speech and speech-to-text through FreeLLMAPI (it supports them, but they aren't needed now).
- Ollama or local models, a reverse proxy, LAN or internet exposure, auto-updates.

## Open Questions

- Image model: start with `auto`. If Open WebUI insists on a specific model id, pick one from FreeLLMAPI's **Models → Image** tab and set `IMAGE_MODEL` in `.env`.
- ~~Exact ghcr tag format?~~ Checked on 2026-11-30: `ghcr.io/tashfeenahmed/freellmapi:v0.16.55` and `ghcr.io/open-webui/open-webui:v0.13.5` both exist. FreeLLMAPI only publishes tags with the `v` prefix.
- ~~Host ports 3000/3001 free?~~ Checked on 2026-11-30: both are free.
