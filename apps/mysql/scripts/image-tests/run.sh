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
  999|999:999) ;;
  *) echo "ERROR: expected USER 999:999, got '$user'" >&2; exit 1 ;;
esac

version="$($ENGINE run --rm --entrypoint /usr/sbin/mysqld "$IMAGE" --version 2>&1)"
echo "$version" | grep -q '8\.0\.46' || {
  echo "ERROR: expected MySQL 8.0.46, got: $version" >&2
  exit 1
}
$ENGINE run --rm --entrypoint /usr/bin/mysql "$IMAGE" --version | grep -q '8\.0\.46' || {
  echo "ERROR: expected mysql client 8.0.46" >&2
  exit 1
}

if $ENGINE run --rm --entrypoint /sbin/apk "$IMAGE" --version >/dev/null 2>&1; then
  echo "ERROR: runtime image unexpectedly provides apk" >&2
  exit 1
fi

# Exercise the real entrypoint (fresh initialization + server startup) on a
# read-only root filesystem using temporary persistent/socket directories.
$ENGINE run --rm -i \
  --read-only \
  --tmpfs /tmp:mode=1777 \
  --tmpfs /var/lib/mysql:size=512m,mode=1777 \
  --tmpfs /var/run/mysqld:mode=1777 \
  -e MYSQL_ROOT_PASSWORD=test-root-password \
  -e MYSQL_DATABASE=skywin \
  -e MYSQL_USER=skywin \
  -e MYSQL_PASSWORD=test-skywin-password \
  --entrypoint /bin/bash "$IMAGE" -s <<'BASH'
set -euo pipefail
socket=/var/run/mysqld/mysqld.sock

docker-entrypoint.sh mysqld \
  --socket="$socket" \
  --bind-address=127.0.0.1 \
  --port=53306 >/tmp/mysqld.log 2>&1 &
pid=$!
cleanup() {
  kill -TERM "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
}
trap cleanup EXIT

ready=0
for _ in $(seq 1 120); do
  if mysql --socket="$socket" --user=root --password=test-root-password -Nse 'SELECT 1' >/dev/null 2>&1; then
    ready=1
    break
  fi
  if ! kill -0 "$pid" 2>/dev/null; then
    cat /tmp/mysqld.log >&2
    exit 1
  fi
  sleep 0.5
done
if [ "$ready" != "1" ]; then
  cat /tmp/mysqld.log >&2
  echo "ERROR: MySQL server did not become ready" >&2
  exit 1
fi

server_version="$(mysql --socket="$socket" --user=root --password=test-root-password -Nse 'SELECT VERSION()' 2>/dev/null)"
echo "Server: $server_version"
echo "$server_version" | grep -q '^8\.0\.46' || {
  echo "ERROR: expected server 8.0.46, got $server_version" >&2
  exit 1
}

mysql --socket="$socket" --user=skywin --password=test-skywin-password skywin 2>/dev/null \
  --execute="CREATE TABLE wolfi_test (id int primary key, value varchar(32)); INSERT INTO wolfi_test VALUES (1, 'ok'); SELECT CONCAT('row=', value) FROM wolfi_test;"

admin_user="$(mysql --socket="$socket" --user=root --password=test-root-password -Nse "SELECT user FROM mysql.user WHERE user='skywin'" 2>/dev/null)"
[ "$admin_user" = "skywin" ]

mysqladmin --socket="$socket" --user=root --password=test-root-password shutdown
wait "$pid"
trap - EXIT
BASH

echo "OK: $IMAGE runs MySQL 8.0.46 as $user on Wolfi"
