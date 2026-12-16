ARG CRYSTAL_VERSION=1.22.3
ARG ALPINE_VERSION=3.21

FROM crystallang/crystal:${CRYSTAL_VERSION}-alpine AS builder

RUN apk add --no-cache \
  sqlite-dev \
  sqlite-static \
  gmp-static

WORKDIR /app

COPY shard.yml shard.lock* ./
RUN shards install --production

COPY config config
COPY src src
COPY manage.cr ./

RUN mkdir -p bin \
  && crystal build src/server.cr -o bin/server --static --release --no-debug \
  && crystal build manage.cr -o bin/manage --static --release --no-debug \
  && MARTEN_ENV=development bin/manage collectartifacts --no-input --dest-path /app/artifacts

FROM alpine:${ALPINE_VERSION} AS final

RUN apk add --no-cache \
  ca-certificates \
  tzdata

WORKDIR /app

RUN mkdir -p /data && chown -R nobody:nobody /app /data

COPY --from=builder --chown=nobody:nobody /app/bin/server /app/bin/server
COPY --from=builder --chown=nobody:nobody /app/bin/manage /app/bin/manage
COPY --from=builder --chown=nobody:nobody /app/artifacts /app/artifacts
COPY --chown=nobody:nobody docker-entrypoint.sh /app/docker-entrypoint.sh
RUN chmod +x /app/docker-entrypoint.sh

ENV MARTEN_ENV=production
ENV MARTEN_ROOT_PATH=/app/artifacts
ENV DATABASE_PATH=/data/dian.db

USER nobody

EXPOSE 8000
VOLUME ["/data"]

ENTRYPOINT ["/app/docker-entrypoint.sh"]
