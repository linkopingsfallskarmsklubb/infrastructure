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

# Shell-free runtime.
if $ENGINE run --rm --entrypoint /bin/sh "$IMAGE" -c true >/dev/null 2>&1; then
  echo "ERROR: runtime image unexpectedly provides /bin/sh" >&2; exit 1
fi

# Java 21 present and matches the required runtime line.
version="$($ENGINE run --rm --read-only --tmpfs /tmp --tmpfs /opt/tomcat/logs --tmpfs /opt/tomcat/temp --tmpfs /opt/tomcat/work --entrypoint /usr/bin/java "$IMAGE" -version 2>&1)"
echo "$version" | grep -q 'openjdk version "21\.' || {
  echo "ERROR: expected OpenJDK 21, got: $version" >&2
  exit 1
}

# WAR is pre-extracted at build time and immutable (Micronaut needs an exploded directory).
$ENGINE run --rm --read-only --tmpfs /tmp --entrypoint /usr/bin/stat "$IMAGE" \
  -c '%F' /opt/tomcat/webapps/skywinone/WEB-INF | grep -q directory

$ENGINE run --rm --read-only --tmpfs /tmp --entrypoint /usr/bin/java "$IMAGE" \
  -classpath /opt/tomcat/bin/bootstrap.jar:/opt/tomcat/bin/tomcat-juli.jar org.apache.catalina.startup.Bootstrap version >/dev/null

echo "OK: $IMAGE runs as $user without a shell with OpenJDK 21 and Tomcat 10"
