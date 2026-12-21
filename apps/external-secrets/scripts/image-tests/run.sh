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
  1000|1000:1000) ;;
  *) echo "ERROR: expected USER 1000:1000, got '$user'" >&2; exit 1 ;;
esac

# Shell-free scratch runtime.
if $ENGINE run --rm --entrypoint /bin/sh "$IMAGE" -c true >/dev/null 2>&1; then
  echo "ERROR: runtime image unexpectedly provides /bin/sh" >&2
  exit 1
fi

if $ENGINE run --rm --entrypoint /sbin/apk "$IMAGE" --version >/dev/null 2>&1; then
  echo "ERROR: runtime image unexpectedly provides apk" >&2
  exit 1
fi

# The statically linked operator binary must execute in scratch.
help="$($ENGINE run --rm --read-only --tmpfs /tmp --entrypoint /usr/bin/external-secrets "$IMAGE" --help 2>&1 || true)"
if ! grep -qi 'external-secrets' <<<"$help"; then
  echo "ERROR: unexpected external-secrets --help output: $help" >&2
  exit 1
fi

container_id="$($ENGINE create "$IMAGE")"
cleanup() {
  $ENGINE rm -f "$container_id" >/dev/null 2>&1 || true
}
trap cleanup EXIT
files="$($ENGINE export "$container_id" | tar -tf -)"
grep -qE '(^|/)usr/bin/external-secrets$' <<<"$files" || {
  echo "ERROR: runtime image is missing /usr/bin/external-secrets" >&2
  exit 1
}
grep -qE '(^|/)etc/ssl/certs/ca-certificates.crt$' <<<"$files" || {
  echo "ERROR: runtime image is missing CA certificates" >&2
  exit 1
}
grep -qE '(^|/)usr/share/zoneinfo/UTC$' <<<"$files" || {
  echo "ERROR: runtime image is missing tzdata" >&2
  exit 1
}
$ENGINE rm -f "$container_id" >/dev/null 2>&1 || true
trap - EXIT

echo "OK: $IMAGE runs as $user without a shell with CA certs, tzdata and external-secrets"
