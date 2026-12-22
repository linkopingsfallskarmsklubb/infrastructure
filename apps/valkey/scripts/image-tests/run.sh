#!/usr/bin/env bash
set -euo pipefail

IMAGE="${1:?usage: $0 IMAGE}"
ENGINE="${CONTAINER_ENGINE:-}"
if [ -z "$ENGINE" ]; then
  if command -v docker >/dev/null 2>&1; then ENGINE=docker; else ENGINE=podman; fi
fi

user="$($ENGINE image inspect --format '{{.Config.User}}' "$IMAGE")"
case "$user" in
  999|999:999) ;;
  *) echo "ERROR: expected USER 999:999, got '$user'" >&2; exit 1 ;;
esac

# Shell-free runtime.
for shell in /bin/sh /usr/bin/bash; do
  if $ENGINE run --rm --entrypoint "$shell" "$IMAGE" -c true >/dev/null 2>&1; then
    echo "ERROR: runtime image unexpectedly provides an executable shell at $shell" >&2
    exit 1
  fi
done

server_version="$($ENGINE run --rm --entrypoint /usr/bin/valkey-server "$IMAGE" --version 2>&1)"
echo "$server_version" | grep -q '9\.0\.4' || {
  echo "ERROR: expected Valkey 9.0.4, got: $server_version" >&2
  exit 1
}

cli_version="$($ENGINE run --rm --entrypoint /usr/bin/valkey-cli "$IMAGE" --version 2>&1)"
echo "$cli_version" | grep -q '9\.0\.4' || {
  echo "ERROR: expected valkey-cli 9.0.4, got: $cli_version" >&2
  exit 1
}

# Exercise the server with the same no-persistence settings the Argo CD chart
# uses on a read-only root filesystem.
name="valkey-test-$$"
cleanup() {
  $ENGINE rm -f "$name" >/dev/null 2>&1 || true
}
trap cleanup EXIT

$ENGINE run -d --rm --read-only --name "$name" "$IMAGE" \
  --save "" \
  --appendonly no \
  --requirepass test-valkey-password \
  --bind 127.0.0.1 \
  --port 6379 >/dev/null

ready=0
for _ in $(seq 1 60); do
  if $ENGINE exec "$name" /usr/bin/valkey-cli \
    -h 127.0.0.1 -p 6379 -a test-valkey-password --no-auth-warning ping 2>/dev/null | grep -q PONG; then
    ready=1
    break
  fi
  if [ "$($ENGINE inspect --format '{{.State.Running}}' "$name" 2>/dev/null || echo false)" != "true" ]; then
    $ENGINE logs "$name" >&2 || true
    echo "ERROR: Valkey server exited before becoming ready" >&2
    exit 1
  fi
  sleep 0.5
done
if [ "$ready" != "1" ]; then
  $ENGINE logs "$name" >&2 || true
  echo "ERROR: Valkey server did not become ready" >&2
  exit 1
fi

$ENGINE exec "$name" /usr/bin/valkey-cli \
  -h 127.0.0.1 -p 6379 -a test-valkey-password --no-auth-warning set wolfi_test ok >/dev/null
value="$($ENGINE exec "$name" /usr/bin/valkey-cli \
  -h 127.0.0.1 -p 6379 -a test-valkey-password --no-auth-warning --raw get wolfi_test)"
[ "$value" = "ok" ] || {
  echo "ERROR: expected GET wolfi_test to return ok, got: $value" >&2
  exit 1
}

# Redis-compatible names must remain available for the Argo CD chart.
redis_ping="$($ENGINE exec "$name" /usr/bin/redis-cli \
  -h 127.0.0.1 -p 6379 -a test-valkey-password --no-auth-warning ping)"
[ "$redis_ping" = "PONG" ] || {
  echo "ERROR: expected redis-cli ping to return PONG, got: $redis_ping" >&2
  exit 1
}

echo "OK: $IMAGE runs Valkey 9.0.4 as $user without a shell on a read-only root filesystem"
