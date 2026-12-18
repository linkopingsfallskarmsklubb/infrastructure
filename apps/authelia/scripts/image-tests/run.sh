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
  65532|65532:65532) ;;
  *) echo "ERROR: expected USER 65532:65532, got '$user'" >&2; exit 1 ;;
esac

# Shell-free runtime.
if $ENGINE run --rm --entrypoint /bin/sh "$IMAGE" -c true >/dev/null 2>&1; then
  echo "ERROR: runtime image unexpectedly provides /bin/sh" >&2
  exit 1
fi

# The upstream binary must run against the Wolfi glibc rootfs.
version="$($ENGINE run --rm --read-only --tmpfs /tmp --entrypoint /app/authelia "$IMAGE" --version 2>&1)"
echo "$version" | grep -q 'authelia version v4\.39\.28' || {
  echo "ERROR: unexpected authelia version output: $version" >&2
  exit 1
}

# The Helm chart overrides the command with "authelia", so it must be resolvable via PATH.
command_version="$($ENGINE run --rm --read-only --tmpfs /tmp --entrypoint authelia "$IMAGE" --version 2>&1)"
echo "$command_version" | grep -q 'authelia version v4\.39\.28' || {
  echo "ERROR: authelia is not resolvable via PATH: $command_version" >&2
  exit 1
}

if $ENGINE run --rm --entrypoint /sbin/apk "$IMAGE" --version >/dev/null 2>&1; then
  echo "ERROR: runtime image unexpectedly provides apk" >&2
  exit 1
fi

echo "OK: $IMAGE runs as $user without a shell and reports $version"
