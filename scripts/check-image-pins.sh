#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

values=charts/argo-cd/values.yaml
argocd_repo='europe-west1-docker.pkg.dev/bitnami-ch3rudc/docker/argocd'

[ "$(grep -c '^_argocdImage: &argocdImage$' "$values" || true)" -eq 1 ] ||
  fail "expected one _argocdImage anchor in $values"
[ "$(grep -c "^  repository: ${argocd_repo}$" "$values" || true)" -eq 1 ] ||
  fail "expected the argocd repository to be defined once in $values"
[ "$(grep -c '^    image: \*argocdImage$' "$values" || true)" -eq 2 ] ||
  fail "expected global.image and dex.image to both alias *argocdImage"
grep -Eq '^  tag: "v[0-9]+\.[0-9]+\.[0-9]+-wolfi@sha256:[a-f0-9]{64}"$' "$values" ||
  fail "expected a digest-pinned argocd tag in $values"

argocd_melange=apps/argocd/melange.yaml
grep -Eq '^  upstream_image: [^:]+:v[^@]+@sha256:[a-f0-9]{64}$' "$argocd_melange" ||
  fail "expected digest-pinned upstream_image in $argocd_melange"
grep -Eq '^  dex_image: [^:]+:v[^@]+@sha256:[a-f0-9]{64}$' "$argocd_melange" ||
  fail "expected digest-pinned dex_image in $argocd_melange"

apko_version="$(
  sed -n -E 's/^    - valkey-9\.0=([0-9]+\.[0-9]+\.[0-9]+)-r[0-9]+$/\1/p' apps/valkey/apko.yaml
)"
cli_version="$(
  sed -n -E 's/^    - valkey-9\.0-cli=([0-9]+\.[0-9]+\.[0-9]+)-r[0-9]+$/\1/p' apps/valkey/apko.yaml
)"
static_version="$(
  sed -n -E 's/^      static_version: ([0-9]+\.[0-9]+\.[0-9]+)-wolfi$/\1/p' .github/workflows/valkey.yml
)"
chart_version="$(
  sed -n -E 's/^      tag: "([0-9]+\.[0-9]+\.[0-9]+)-wolfi@sha256:[a-f0-9]{64}"$/\1/p' "$values"
)"

for pair in "apko:$apko_version" "apko-cli:$cli_version" "workflow:$static_version" "chart:$chart_version"; do
  name="${pair%%:*}"
  value="${pair#*:}"
  [ -n "$value" ] || fail "could not parse valkey ${name} version"
done

[ "$apko_version" = "$cli_version" ] ||
  fail "valkey server/cli package pins differ: $apko_version vs $cli_version"
[ "$apko_version" = "$static_version" ] ||
  fail "valkey apko pin ($apko_version) differs from workflow static_version ($static_version)"
[ "$apko_version" = "$chart_version" ] ||
  fail "valkey apko pin ($apko_version) differs from chart tag ($chart_version)"

echo "OK: Argo CD image is single-sourced via _argocdImage and digest-pinned"
echo "OK: Valkey pins are consistent at ${apko_version}"
