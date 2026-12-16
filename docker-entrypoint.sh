#!/bin/sh
set -eu

/app/bin/manage migrate
exec /app/bin/server "$@"
