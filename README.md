# dian-reloaded

A Crystal + [Marten](https://martenframework.com/) rewrite of `dian-bot-ng` for archiving QQ group quotes ("入典"), monitoring Steam activity and achievements, and delivering notifications through [NapCat](https://napneko.github.io/).

## Features

- **Message Archiving ("入典")**: Save single messages or stage multi-message threads transactionally, recursively expand merged forwards and quoted replies, persist images to S3-compatible storage (GarageHQ, MinIO, R2, AWS S3) with dual deduplication, and recall random quotes inline or as native QQ forward cards.
- **Steam Watchers & Banners**: Polls Steam status and achievements, records play sessions in SQLite, and posts localized alerts with `resvg`-rendered PNG cards.
- **Bot Command Framework**: QQ group role-based access control (`BOT_ADMIN_QQ_IDS` for super admins), two-step `/confirm` (`/y`) & `/cancel` (`/n`) flows, sliding-timeout transactional commands, and searchable `/help` (`zh` default, `en` fallback).

## Bot Commands

| Command | Aliases | Role | Description |
| --- | --- | --- | --- |
| `/thread:save` | `/sj`, `/rd` | Member | Reply to a message to archive it |
| `/thread:append` | `/ssj`, `/rrd` | Member | Stage a replied message into a multi-message thread (auto-commits after 5m) |
| `/thread:done` | `/done` | Member | Commit staged messages as one archived thread |
| `/thread:cancel` | `/tc` | Member | Discard currently staged messages |
| `/thread:random [count] [@user]` | `/dian`, `/lucky` | Member | Recall 1–5 random archived threads from this group (batched as a forward card when >1) |
| `/thread:today [MM-DD] [@user]` | `/today`, `/otd`, `/hist` | Member | Recall past-year archives on this day (auto-expands ±3d / ±7d if no exact match) |
| `/steam:status @user` | `/zgsm` | Member | Check a bound member's live Steam status |
| `/steam:bind [@user] <Steam64>` | — | Member / Admin | Bind your own Steam64 ID (Admins+ may bind others; requires `/confirm`) |
| `/steam:unbind @user` | — | Admin | Unbind a member's Steam account (requires `/confirm`) |
| `/steam:list` | — | Member | List bound Steam players in the current group |
| `/notify [target] [on\|off]` | — | Admin | View or toggle per-group notifications (`status`, `achievements`, `daily`, `bot`, `all`) |
| `/help [page\|cmd\|keyword]` | — | Member | Browse commands, inspect usage details, or view `roles` / `confirm` guides |

- **Roles**: Permissions follow each member's QQ group role (`Member` < `Admin` < `Owner`); `BOT_ADMIN_QQ_IDS` grants `SuperAdmin` across all groups.
- **Two-step confirmation**: Commands that mutate bindings (`/steam:bind`, `/steam:unbind`) preview the change first—reply `/confirm` (`/y`) to apply or `/cancel` (`/n`) to abort (expires in 2 minutes).
- **Transactional staging**: `/thread:append` stages multiple replied messages per `(group, user)` until `/thread:done` commits them as one thread (or auto-commits after 5 minutes of inactivity; `/thread:cancel` discards).

## Requirements

- Crystal `>= 1.22.3` and Rust/Cargo (builds the native `resvg` SVG-to-PNG library)
- SQLite3 (`libsqlite3-dev` for building, `libsqlite3-0` at runtime)
- [Steam Web API key](https://steamcommunity.com/dev/apikey)
- NapCat with HTTP (outbound actions) and WebSocket (inbound events) enabled
- S3-compatible object storage (e.g. GarageHQ) for persisting archived images

## Configuration

| Variable | Required (Prod) | Default (Dev) | Description |
| --- | --- | --- | --- |
| `MARTEN_ENV` | Yes (`production`) | `development` | Marten runtime environment |
| `MARTEN_SECRET_KEY` | Yes | Insecure dev key | Cryptographic signing secret (`openssl rand -hex 32`) |
| `MARTEN_ALLOWED_HOSTS` | Yes | — | Comma-separated allowed HTTP hostnames |
| `DATABASE_PATH` | No | `dian.db` (`/data/dian.db` in Docker) | Path to the SQLite database file |
| `LOG_LEVEL` | No | `info` | Log severity (`debug`, `info`, `warn`, `error`) |
| `STEAM_API_KEY` | Yes | `""` | Steam Web API key (watchers disabled if empty) |
| `NAPCAT_HTTP_URL` | Yes | `http://127.0.0.1:2778` | NapCat HTTP API base URL |
| `NAPCAT_WS_URL` | Yes | `ws://127.0.0.1:3001` | NapCat WebSocket URL |
| `NAPCAT_TOKEN` | Yes | `__napcat_token__` | Bearer token for NapCat API authentication |
| `BOT_ADMIN_QQ_IDS` | No | `""` | Comma-separated super-admin QQ IDs (bypass group role checks) |
| `S3_ENDPOINT` | No | `""` | S3-compatible endpoint URL (e.g. `http://garage:3900`) |
| `S3_REGION` | No | `garage` | S3 signing region |
| `S3_BUCKET` | No | `""` | Target bucket name for archived media |
| `S3_ACCESS_KEY_ID` | No | `""` | S3 access key ID |
| `S3_SECRET_ACCESS_KEY` | No | `""` | S3 secret access key |
| `S3_PATH_STYLE` | No | `true` | Use path-style addressing (`/<bucket>/<key>`, required by GarageHQ) |
| `MARTEN_ROOT_PATH` | Set by Docker | Project root | Path to collected runtime artifacts (`/app/artifacts` in Docker) |

## Local Development

```bash
shards install
just manage migrate
just run
```

Common checks (see `justfile`):

```bash
just spec          # build native library and run Crystal specs
just format-check  # verify Crystal formatting (excluding migrations)
just lint          # run Ameba linter
just build         # compile release binaries into bin/
```

## Docker Deployment

The multi-stage `Dockerfile` builds the native renderer and release binaries, collects runtime artifacts, and runs `bin/manage migrate` automatically on startup. Mount a persistent volume at `/data` (matching `DATABASE_PATH=/data/dian.db`):

```bash
docker build -t dian-reloaded .

docker run -d --name dian-reloaded \
  -p 8000:8000 \
  -v dian-data:/data \
  -e MARTEN_SECRET_KEY="$(openssl rand -hex 32)" \
  -e MARTEN_ALLOWED_HOSTS="localhost,127.0.0.1" \
  -e STEAM_API_KEY="your_steam_api_key" \
  -e NAPCAT_HTTP_URL="http://napcat:2778" \
  -e NAPCAT_WS_URL="ws://napcat:3001" \
  -e NAPCAT_TOKEN="your_napcat_token" \
  -e S3_ENDPOINT="http://garage:3900" \
  -e S3_REGION="garage" \
  -e S3_BUCKET="dian" \
  -e S3_ACCESS_KEY_ID="your_key_id" \
  -e S3_SECRET_ACCESS_KEY="your_secret_key" \
  dian-reloaded
```
