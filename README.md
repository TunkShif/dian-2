# dian-reloaded

A Crystal + [Marten](https://martenframework.com/) rewrite of `dian-bot-ng` for monitoring Steam play activity and achievement unlocks and sending QQ group notifications through [NapCat](https://napneko.github.io/).

## Features

- **Steam Status Watcher**: Polls Steam player summaries, tracks play sessions in SQLite, and notifies enabled QQ groups when players start or stop playing a game.
- **Steam Achievement Watcher**: Tracks per-game achievement snapshots and notifies groups on new unlocks (individual messages for 1–2 unlocks, batched summary for 3+, with completion milestones).
- **Localized Templates**: Notification messages are rendered via ECR templates (`src/templates/notifications/`) backed by Marten I18n (`zh` default, `en` fallback).
- **SQLite Storage**: Configured with WAL mode and `busy_timeout = 5000` via Marten database options, with automatic migrations on container startup.

## Requirements

- Crystal `>= 1.22.3`
- SQLite3 (`libsqlite3-dev` for building, `libsqlite3-0` at runtime)
- A [Steam Web API key](https://steamcommunity.com/dev/apikey)
- A running NapCat instance with HTTP (outbound actions) and WebSocket (inbound events) servers enabled

## Configuration

| Variable | Required (Prod) | Default (Dev) | Description |
| --- | --- | --- | --- |
| `MARTEN_ENV` | Yes (`production`) | `development` | Marten runtime environment |
| `MARTEN_SECRET_KEY` | Yes | Insecure dev key | Cryptographic signing secret (`openssl rand -hex 32`) |
| `MARTEN_ALLOWED_HOSTS` | Yes | — | Comma-separated allowed HTTP hostnames (e.g. `localhost,127.0.0.1`) |
| `DATABASE_PATH` | No | `dian.db` (`/data/dian.db` in Docker) | Path to the SQLite database file |
| `STEAM_API_KEY` | Yes | `""` (watchers disabled if empty) | Steam Web API key |
| `NAPCAT_HTTP_URL` | Yes | `http://127.0.0.1:2778` | NapCat HTTP API base URL |
| `NAPCAT_WS_URL` | Yes | `ws://127.0.0.1:3001` | NapCat WebSocket URL |
| `NAPCAT_TOKEN` | Yes | `__napcat_token__` | Bearer token for NapCat API authentication |
| `MARTEN_ROOT_PATH` | Set by Docker | Project root | Path to collected runtime artifacts (`/app/artifacts` in Docker) |

## Local Development

```bash
shards install
crystal run manage.cr -- migrate
STEAM_API_KEY=your_key NAPCAT_HTTP_URL=http://127.0.0.1:3000 NAPCAT_TOKEN=your_token \
  crystal run src/server.cr
```

Run the test suite:

```bash
crystal spec
```

Build release binaries locally:

```bash
crystal build src/server.cr -o bin/server --release
crystal build manage.cr -o bin/manage --release
```

## Docker Deployment

The multi-stage `Dockerfile` compiles `bin/server` and `bin/manage`, collects runtime artifacts (`src/locales/`, etc.), and runs `bin/manage migrate` automatically in `docker-entrypoint.sh` before starting the server.

```bash
docker build -t dian-reloaded .

docker run -d --name dian-reloaded \
  -p 8000:8000 \
  -v dian-data:/data \
  -e MARTEN_SECRET_KEY="$(openssl rand -hex 32)" \
  -e MARTEN_ALLOWED_HOSTS="localhost,127.0.0.1" \
  -e STEAM_API_KEY="your_steam_api_key" \
  -e NAPCAT_HTTP_URL="http://napcat:3000" \
  -e NAPCAT_WS_URL="ws://napcat:3001" \
  -e NAPCAT_TOKEN="your_napcat_token" \
  dian-reloaded
```

Mount a persistent volume at `/data` (matching `DATABASE_PATH=/data/dian.db`). On first boot, SQLite creates `/data/dian.db` and `bin/manage migrate` initializes all tables automatically.

## Importing Players & Groups

Until bot commands are added, insert tracked Steam players and enabled QQ groups directly into SQLite:

```sql
INSERT INTO steam_players (steam_id, qq_id, display_name, created_at, updated_at)
VALUES ('76561198000000000', '123456789', 'PlayerName', datetime('now'), datetime('now'));

INSERT INTO group_settings (
  group_id,
  enabled,
  steam_status_enabled,
  steam_achievements_enabled,
  daily_steam_summary_enabled,
  created_at,
  updated_at
)
VALUES ('987654321', 1, 1, 1, 0, datetime('now'), datetime('now'));
```

- `steam_id` must be a 17-digit Steam64 ID (`7656...`).
- `qq_id` must be a 5–13 digit QQ number.
- A group receives notifications only when `enabled = 1` and the corresponding feature flag (`steam_status_enabled` or `steam_achievements_enabled`) is `1`.

## Project Layout

```text
config/                  Marten settings (base, development, production, test) and routes
src/
  bootstrap.cr           Dian::Bootstrap lifecycle for pollers and notifier fibers
  server.cr              Server entrypoint
  dian.cr                Shared Steam and NapCat client accessors
  clients/               Steam Web API and NapCat HTTP/WebSocket clients
  features/
    steam/               Game schema cache
    steam_watcher/       Status/achievement pollers, session tracker, notifiers
  locales/               I18n YAML translations (zh, en)
  migrations/            Marten database migrations
  models/                SteamPlayer, PlaySession, AchievementSnapshot, GroupSetting
  templates/             ECR notification templates
spec/                    Unit specs and HTTP/WebSocket fixtures
```
