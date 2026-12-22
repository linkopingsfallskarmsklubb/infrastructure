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

entrypoint="$($ENGINE image inspect --format '{{json .Config.Entrypoint}}' "$IMAGE")"
echo "$entrypoint" | grep -q '/usr/bin/tini' || {
  echo "ERROR: expected /usr/bin/tini entrypoint, got: $entrypoint" >&2
  exit 1
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
ARGOCD_MELANGE="$REPO_ROOT/apps/argocd/melange.yaml"
expected_version="$(
  sed -n -E 's#^  upstream_image: .*:v?([^@:]+)@sha256:.*#\1#p' "$ARGOCD_MELANGE" | head -n 1
)"
expected_dex_version="$(
  sed -n -E 's#^  dex_image: .*:v?([^@:]+)@sha256:.*#\1#p' "$ARGOCD_MELANGE" | head -n 1
)"
if [ -z "$expected_version" ]; then
  echo "ERROR: could not parse upstream_image tag from $ARGOCD_MELANGE" >&2
  exit 1
fi
if [ -z "$expected_dex_version" ]; then
  echo "ERROR: could not parse dex_image tag from $ARGOCD_MELANGE" >&2
  exit 1
fi

# The chart's repo-server copyutil init container runs sh -c with /bin/cp and
# /bin/ln, so the runtime must keep a working shell and coreutils.
$ENGINE run --rm --read-only --tmpfs /tmp --entrypoint /bin/sh "$IMAGE" -eu -c '
  /bin/cp /etc/gitconfig /tmp/gitconfig
  /bin/ln -sf /tmp/gitconfig /tmp/gitconfig-link
  test -f /tmp/gitconfig-link
'

# Exercise the default tini entrypoint the same way the chart passes args.
version="$($ENGINE run --rm --read-only --tmpfs /tmp "$IMAGE" /usr/local/bin/argocd version --client 2>&1)"
echo "$version" | grep -Fq "argocd: v${expected_version}" || {
  echo "ERROR: expected Argo CD v${expected_version}, got: $version" >&2
  exit 1
}

for component in argocd-server argocd-repo-server argocd-application-controller argocd-dex argocd-cmp-server; do
  $ENGINE run --rm --read-only --entrypoint "/usr/local/bin/$component" "$IMAGE" --help >/dev/null
done
$ENGINE run --rm --read-only --entrypoint /usr/local/bin/argocd "$IMAGE" \
  admin redis-initial-password --help >/dev/null

dex_version="$($ENGINE run --rm --read-only --entrypoint /usr/local/bin/dex "$IMAGE" version 2>&1)"
echo "$dex_version" | grep -Fq "Dex Version: v${expected_dex_version}" || {
  echo "ERROR: expected Dex v${expected_dex_version}, got: $dex_version" >&2
  exit 1
}

git_version="$($ENGINE run --rm --read-only --entrypoint /usr/bin/git "$IMAGE" --version)"
echo "$git_version" | grep -q 'git version' || {
  echo "ERROR: unexpected git version output: $git_version" >&2
  exit 1
}
$ENGINE run --rm --read-only --entrypoint /usr/bin/git "$IMAGE" config --system --list | grep -q '^filter\.lfs\.clean='

helm_version="$($ENGINE run --rm --read-only --entrypoint /usr/local/bin/helm "$IMAGE" version --short)"
echo "$helm_version" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+' || {
  echo "ERROR: unexpected helm version output: $helm_version" >&2
  exit 1
}
$ENGINE run --rm --read-only --tmpfs /tmp --entrypoint /bin/sh "$IMAGE" -eu -c '
  helm create /tmp/chart >/dev/null
  helm template smoke /tmp/chart >/dev/null
'
kustomize_version="$($ENGINE run --rm --read-only --entrypoint /usr/local/bin/kustomize "$IMAGE" version)"
echo "$kustomize_version" | grep -Eq '^\{?v[0-9]+\.[0-9]+\.[0-9]+' || {
  echo "ERROR: unexpected kustomize version output: $kustomize_version" >&2
  exit 1
}
git_lfs_version="$($ENGINE run --rm --read-only --entrypoint /usr/local/bin/git-lfs "$IMAGE" version)"
echo "$git_lfs_version" | grep -Eq '^git-lfs/[0-9]+\.[0-9]+\.[0-9]+' || {
  echo "ERROR: unexpected git-lfs version output: $git_lfs_version" >&2
  exit 1
}
$ENGINE run --rm --read-only --entrypoint /usr/bin/gpg "$IMAGE" --version | grep -q 'GnuPG'
$ENGINE run --rm --read-only --entrypoint /usr/local/bin/gpg-wrapper.sh "$IMAGE" --version | grep -q 'GnuPG'
$ENGINE run --rm --read-only --entrypoint /usr/bin/ssh "$IMAGE" -V 2>&1 | grep -q 'OpenSSH'
$ENGINE run --rm --read-only --entrypoint /usr/bin/tini "$IMAGE" --version | grep -q 'tini version'
proxy_output="$($ENGINE run --rm --read-only --entrypoint /usr/bin/connect-proxy "$IMAGE" 2>&1 || true)"
echo "$proxy_output" | grep -q 'usage:.*connect-proxy' || {
  echo "ERROR: connect-proxy did not start correctly: $proxy_output" >&2
  exit 1
}

$ENGINE run --rm --read-only --entrypoint /bin/sh "$IMAGE" -eu -c '
  test -f /app/config/ssh/ssh_known_hosts
  test "$(stat -c %a /app/config/ssh/ssh_known_hosts)" = 644
  test -L /etc/ssh/ssh_known_hosts
  test "$(readlink /etc/ssh/ssh_known_hosts)" = /app/config/ssh/ssh_known_hosts
  test "$(stat -c %u:%g:%a /app/config/gpg/keys)" = 999:999:700
  test "$(stat -c %u:%g:%a /home/argocd)" = 999:999:775
  test -x /usr/local/bin/entrypoint.sh
  test -x /usr/local/bin/gpg-wrapper.sh
  test -x /usr/local/bin/git-verify-wrapper.sh
  test -L /usr/local/bin/argocd-server
  test -L /usr/local/bin/uid_entrypoint.sh
  test -x /usr/local/bin/dex
  test -d /srv/dex/web
  test -f /srv/dex/web/themes/light/styles.css
'

echo "OK: $IMAGE runs Argo CD ${expected_version} as $user with bundled tools and read-only rootfs support"
