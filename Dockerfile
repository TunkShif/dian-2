ARG CRYSTAL_VERSION=1.22.3
ARG DEBIAN_VERSION=bookworm-slim

FROM crystallang/crystal:${CRYSTAL_VERSION} AS builder

RUN apt-get update \
  && apt-get install -y --no-install-recommends \
  libsqlite3-dev \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY shard.yml shard.lock* ./
RUN shards install --production

COPY config config
COPY src src
COPY manage.cr ./

RUN mkdir -p bin \
  && crystal build src/server.cr -o bin/server --release --no-debug \
  && crystal build manage.cr -o bin/manage --release --no-debug \
  && MARTEN_ENV=development bin/manage collectartifacts --no-input --dest-path /app/artifacts

FROM debian:${DEBIAN_VERSION} AS final

RUN apt-get update \
  && apt-get install -y --no-install-recommends \
  ca-certificates \
  libevent-2.1-7 \
  libgc1 \
  libpcre2-8-0 \
  libsqlite3-0 \
  libssl3 \
  zlib1g \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app

RUN mkdir -p /data && chown -R nobody:nogroup /app /data

COPY --from=builder --chown=nobody:nogroup /app/bin/server /app/bin/server
COPY --from=builder --chown=nobody:nogroup /app/bin/manage /app/bin/manage
COPY --from=builder --chown=nobody:nogroup /app/artifacts /app/artifacts
COPY --chown=nobody:nogroup docker-entrypoint.sh /app/docker-entrypoint.sh
RUN chmod +x /app/docker-entrypoint.sh

ENV MARTEN_ENV=production
ENV MARTEN_ROOT_PATH=/app/artifacts
ENV DATABASE_PATH=/data/dian.db

USER nobody

EXPOSE 8000
VOLUME ["/data"]

ENTRYPOINT ["/app/docker-entrypoint.sh"]
