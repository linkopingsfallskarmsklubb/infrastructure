#!/usr/bin/env bash
set -euo pipefail

IMAGE="${1:?usage: $0 RUNTIME_IMAGE TOOLS_IMAGE}"
TOOLS_IMAGE="${2:?usage: $0 RUNTIME_IMAGE TOOLS_IMAGE}"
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
  1000|1000:1000) ;;
  *) echo "ERROR: expected runtime USER 1000:1000, got '$user'" >&2; exit 1 ;;
esac

# Shell-free runtime.
if $ENGINE run --rm --entrypoint /bin/sh "$IMAGE" -c true >/dev/null 2>&1; then
  echo "ERROR: runtime image unexpectedly provides /bin/sh" >&2
  exit 1
fi

version="$($ENGINE run --rm --read-only --tmpfs /tmp --entrypoint /app/lldap "$IMAGE" --version 2>&1)"
echo "$version" | grep -q 'lldap 0\.6\.4' || {
  echo "ERROR: unexpected lldap version output: $version" >&2
  exit 1
}

# The runtime image must include the front-end assets served from ./app.
container_id="$($ENGINE create "$IMAGE")"
cleanup() {
  $ENGINE rm -f "$container_id" >/dev/null 2>&1 || true
}
trap cleanup EXIT
files="$($ENGINE export "$container_id" | tar -tf -)"
grep -qE '(^|/)app/app/index\.html$' <<<"$files" || {
  echo "ERROR: runtime image is missing /app/app/index.html front-end assets" >&2
  exit 1
}
$ENGINE rm -f "$container_id" >/dev/null 2>&1 || true
trap - EXIT

if $ENGINE run --rm --entrypoint /sbin/apk "$IMAGE" --version >/dev/null 2>&1; then
  echo "ERROR: runtime image unexpectedly provides apk" >&2
  exit 1
fi

# The helper image provides the shell/tooling needed by the chart's init container and bootstrap job.
$ENGINE run --rm --read-only --tmpfs /tmp --entrypoint /bin/sh "$TOOLS_IMAGE" -c '
set -eu
[ "$(id -u)" = 1000 ]
for cmd in bash curl jq wget cp chown sleep; do
  command -v "$cmd" >/dev/null
done
test -r /app/lldap_config.docker_template.toml
bash -c "echo bash-ok" | grep -q bash-ok
curl --version >/dev/null
jq --version >/dev/null
wget --version >/dev/null
'

echo "OK: $IMAGE runs as $user without a shell; $TOOLS_IMAGE provides bootstrap tooling"
