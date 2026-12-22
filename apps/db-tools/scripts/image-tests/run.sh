#!/usr/bin/env bash
set -euo pipefail

IMAGE="${1:?usage: $0 IMAGE}"
ENGINE="${CONTAINER_ENGINE:-}"
if [ -z "$ENGINE" ]; then
  if command -v docker >/dev/null 2>&1; then ENGINE=docker; else ENGINE=podman; fi
fi

user="$($ENGINE image inspect --format '{{.Config.User}}' "$IMAGE")"
case "$user" in
  10001|10001:10001) ;;
  *) echo "ERROR: expected USER 10001:10001, got '$user'" >&2; exit 1 ;;
esac

$ENGINE run --rm --read-only --tmpfs /tmp --tmpfs /work --entrypoint /bin/bash "$IMAGE" -eu -c '
  uid="$(id -u)"
  [ "$uid" = "10001" ]
  for bin in gcloud gsutil mysql mysqldump psql pg_dump; do
    command -v "$bin" >/dev/null
  done
  test -e /opt/mysql/lib/libncurses.so.6
  test -e /opt/mysql/lib/libtinfo.so.6
  test -f /usr/src/scripts/lib_mysql.sh
  test -f /usr/src/scripts/lib_pgsql.sh
  mysql --version | grep -q "Ver 8\.0"
  mysqldump --version | grep -q "Ver 8\.0"
  psql --version | grep -q " 17\."
  pg_dump --version | grep -q " 17\."
  echo "OK: db-tools runtime as uid $uid with gcloud, mysql 8.0, and postgres 17 clients"
'
