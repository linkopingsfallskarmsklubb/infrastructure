#!/usr/bin/env bash
set -euo pipefail

IMAGE="${1:?usage: $0 IMAGE}"
ENGINE="${CONTAINER_ENGINE:-}"
if [ -z "$ENGINE" ]; then
  if command -v docker >/dev/null 2>&1; then
    ENGINE=docker
  else
    ENGINE=podman
  fi
fi

user="$($ENGINE image inspect --format '{{.Config.User}}' "$IMAGE")"
case "$user" in
  70|70:70) ;;
  *) echo "ERROR: expected USER 70:70, got '$user'" >&2; exit 1 ;;
esac

version="$($ENGINE run --rm --entrypoint /usr/bin/postgres "$IMAGE" --version 2>&1)"
echo "$version" | grep -q 'PostgreSQL) 17\.10' || {
  echo "ERROR: expected PostgreSQL 17.10, got: $version" >&2
  exit 1
}

$ENGINE run --rm --entrypoint /usr/bin/psql "$IMAGE" --version | grep -q '17\.10' || {
  echo "ERROR: expected psql 17.10" >&2
  exit 1
}

if $ENGINE run --rm --entrypoint /sbin/apk "$IMAGE" --version >/dev/null 2>&1; then
  echo "ERROR: runtime image unexpectedly provides apk" >&2
  exit 1
fi

# Exercise the real entrypoint (fresh initdb, locale, init scripts directory) on a
# read-only root filesystem, then query the temporary server over its socket.
$ENGINE run --rm -i \
  --read-only \
  --tmpfs /tmp:mode=1777 \
  --tmpfs /var/run/postgresql:mode=1777 \
  --entrypoint /bin/bash "$IMAGE" -s <<'BASH'
set -euo pipefail
export PGDATA=/tmp/pgdata
export POSTGRES_PASSWORD=test-postgres-password
export POSTGRES_USER=shared
export POSTGRES_DB=shared
mkdir -p "$PGDATA"
chmod 700 "$PGDATA"

docker-entrypoint.sh postgres \
  -c listen_addresses= \
  -c unix_socket_directories=/tmp \
  -p 55432 >/tmp/postgres.log 2>&1 &
pid=$!
cleanup() {
  kill -TERM "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
}
trap cleanup EXIT

for _ in $(seq 1 60); do
  if [ -S /tmp/.s.PGSQL.55432 ]; then
    break
  fi
  if ! kill -0 "$pid" 2>/dev/null; then
    cat /tmp/postgres.log >&2
    exit 1
  fi
  sleep 0.5
done
if [ ! -S /tmp/.s.PGSQL.55432 ]; then
  cat /tmp/postgres.log >&2
  echo "ERROR: PostgreSQL did not create its socket" >&2
  exit 1
fi

values="$(psql -h /tmp -p 55432 -U shared -d shared -Atc "select current_setting('server_version') || '|' || (select datcollate from pg_database where datname = current_database())")"
echo "Server: $values"
[ "$values" = "17.10|en_US.utf8" ] || {
  echo "ERROR: expected 17.10|en_US.utf8, got $values" >&2
  exit 1
}
[ "$(psql -h /tmp -p 55432 -U shared -d postgres -Atc "select count(*) from pg_database where datname in ('shared','postgres','template0','template1')")" = "4" ]
BASH

echo "OK: $IMAGE runs PostgreSQL 17.10 as $user with en_US.utf8 locale"
