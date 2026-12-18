#!/usr/bin/env bash
set -euo pipefail
IMAGE="${1:?usage: $0 IMAGE}"
ENGINE="${CONTAINER_ENGINE:-}"
if [ -z "$ENGINE" ]; then
  if command -v docker >/dev/null 2>&1; then ENGINE=docker; else ENGINE=podman; fi
fi
user="$($ENGINE image inspect --format '{{.Config.User}}' "$IMAGE")"
case "$user" in
  65532|65532:65532) ;;
  *) echo "ERROR: expected USER 65532:65532, got '$user'" >&2; exit 1 ;;
esac
if $ENGINE run --rm --entrypoint /bin/sh "$IMAGE" -c true >/dev/null 2>&1; then
  echo "ERROR: runtime image unexpectedly provides /bin/sh" >&2; exit 1
fi
$ENGINE run --rm -i --read-only --tmpfs /tmp --entrypoint /app/.venv/bin/python "$IMAGE" - <<'PY'
import importlib.metadata as m, os, stat, sys
count = len(list(m.distributions()))
assert count > 0, "no python dependencies installed in venv"
for p in ["/app/app/main.py"]:
    mode = os.stat(p).st_mode
    assert not (mode & (stat.S_IWUSR | stat.S_IWGRP | stat.S_IWOTH)), f"{p} is writable"
for mod in ["asyncpg", "bs4", "niquests", "pydantic"]:
    __import__(mod)
from zoneinfo import ZoneInfo
assert ZoneInfo("Europe/Stockholm").key == "Europe/Stockholm"
print(f"OK: Python {sys.version.split()[0]}, {count} packages, imports + ZoneInfo ok, immutable app files")
PY
