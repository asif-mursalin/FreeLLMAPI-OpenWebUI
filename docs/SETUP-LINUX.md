# Linux setup

Back to [README.md](../README.md).

## Prerequisites

- **Linux:** Docker with Compose v2+ (`docker compose version`), plus `bash`,
  `curl`, `jq` and `openssl` for the scripts.
- About 7 GB of disk for the images. Open WebUI alone is about 6.4 GB.

The commands below are for Linux. On Windows, every `docker compose …` command
is the same, and the scripts have `.cmd` versions (see the
[table](SETUP-WINDOWS.md#windows-docker-desktop)).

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
     see [Image generation](../README.md#image-generation) for its limits.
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
