# AGENTS.md — LFK Infrastructure

This file explains how this repository is organized, how changes flow to the
clusters, and the rules for packaging and hardening application images. It is
written for coding agents and developers working in this repo and in the
application repositories that publish images consumed here.

## 1. Repository Overview

LFK Infrastructure is a GitOps repository for k3s clusters (development, cloud
and `dz`), deployed with Argo CD using the "App of Apps" pattern. It also
contains the build definitions for images that are built first-party in this
repository.

| Path | Purpose |
|---|---|
| `apps/<name>/` | Build sources for images built in this repo: `melange.yaml` (when packaging upstream artifacts) + `apko*.yaml` for apko/melange images, `apko.yaml` only for pure-Wolfi apko images, or `Dockerfile` + `.dockerignore` for Dockerfile images; `scripts/image-tests/run.sh`; `GitVersion.yml` for internal apps. |
| `.github/workflows/<app>.yml` | Per-app CI entrypoint: path-filtered triggers/callers for app workflows. apko/melange apps (and pure apko images) are thin callers of `.github/workflows/apko-images.yml`; Dockerfile apps keep full jobs. `infra-tag.yml` creates `infra/X.Y.Z` releases. |
| `.github/workflows/apko-images.yml` | Reusable workflow (`workflow_call`) for apko/melange images: optional package build, image check, GAR publish, SBOM/provenance attestations and GitHub release. Holds shared `MELANGE_VERSION`/`APKO_IMAGE` pins. |
| `charts/<name>/` | Helm charts deployed by Argo CD. Runtime images are pinned by digest in `values.yaml` (and `toolsImage` for helpers). |
| `clusters/development/` | Development environment; manifests track `HEAD` of `main`. |
| `clusters/cloud/` | Cloud environment; `manifests/values.yaml` pins `revision: infra/X.Y.Z`. |
| `clusters/dz/` | Dropzone environment for the on-prem Skywin MySQL proxy; pinned to an infra revision. |
| `k3s/` | k3s bootstrap scripts and configuration. |
| `docs/` | Documentation for images, packaging and operations. |
| `renovate.json` | Renovate config for dependency, base-image and chart digest updates. |
| `GitVersion.yml` | Root GitVersion config for `infra/X.Y.Z` releases. |

Images built in **separate repositories** and consumed here:
- `linkopingsfallskarmsklubb/insidan-api` → `insidanapi`
- `linkopingsfallskarmsklubb/insidan-web` → `insidanweb`
- `linkopingsfallskarmsklubb/adsb-state-events` → `adsbstateevents`

Those repositories own their Dockerfiles, image tests and image workflows. This
repository only pins the resulting GAR digests in the charts.

## 2. Release and Deployment Flow

- **Development** tracks `HEAD`; merging to `main` deploys automatically via
  Argo CD.
- **Cloud** is promoted explicitly:
  1. Run the `infra-tag` GitHub workflow to create a release tag
     `infra/X.Y.Z`.
  2. Bump `revision` in `clusters/cloud/manifests/values.yaml` from the old
     `infra/...` tag to the new one.
  3. Let Argo CD sync and verify the rollout.
- Infrastructure releases are versioned by GitVersion from `infra/X.Y.Z` tags
  (see `GitVersion.yml`). App workflows create per-app releases as described
  below.
- Images are published to GAR under
  `europe-west1-docker.pkg.dev/bitnami-ch3rudc/docker/<image>`.
- Charts consume images as `repository@sha256:<digest>` and templates fail to
  render if a digest is missing. Tags are informational only; digest changes
  are what actually roll out rebuilds.

### Image versioning and tags

| Image type | GitVersion | Image tag | GitHub release tag/name |
|---|---|---|---|
| Internal apps (`ellen`, `weather`, `db-tools`) | `apps/<app>/GitVersion.yml` | app version (`0.5.11`, `4.9.2`, etc.) | `<app>/<version>` and `<app> <version>` |
| `skywinone` | `apps/skywinone/GitVersion.yml` (tag prefix from previous tags) + melange `package.version` supplier | `<supplier>-<gitversion>` (`26.3.0-0.2.0`) | `skywinone/<combined>` and `skywinone <combined>` |
| `valkey` (pure apko) | No GitVersion; static `static_version` | pinned Wolfi package version (`9.0.4-wolfi`) | `valkey/<tag>-<YYYYMMDDHHMMSS>` and `valkey <tag>-<YYYYMMDDHHMMSS>` (UTC) |
| Rebased wrapper images (`authelia`, `external-secrets`, `lldap`/`lldaptools`, `postgres`, `mysql`, `argocd`) | No GitVersion | upstream version (`4.39.28`, `v3.0.0`, `v0.6.4`, `17.10-wolfi`, `8.0.46-wolfi`) | `<app>/<upstream-tag>-<YYYYMMDDHHMMSS>` and `<app> <upstream-tag>-<YYYYMMDDHHMMSS>` (UTC) |
| External repos (`insidan-api`, `insidan-web`, `adsb-state-events`) | Their own versioning | their release version | their own releases |

Per-app workflows derive the image tag and
`org.opencontainers.image.version` annotation from the pinned
`vars.upstream_image` line in `apps/<app>/melange.yaml` (upstream wrapper
images), GitVersion (`apps/<app>/GitVersion.yml`) for db-tools/skywinone, or the
Dockerfile `FROM` line (remaining Dockerfile images). Skywinone combines the
GitVersion tag with the supplier version from melange `package.version`.
Rebuilds of the same upstream version keep the same image tag and produce a new
digest; Renovate updates the chart digest for that fixed tag.

**Never publish `:latest` for new images/workflows.** Digest-pinned charts are
the supported deployment model. (`adsb-state-events` currently still publishes
a legacy `:latest` tag in its own workflow; that is a future cleanup item.)

## 3. How Images Are Packaged

Choose the smallest runtime that correctly runs the application. The core
principle is: use `apko` for application/database images (assembled from Wolfi
packages, with `melange` when pinned upstream artifacts or release downloads
must be packaged as local APKs), use `scratch` for truly static first-party
builds, and keep `Dockerfile` only for Python runtime images (`ellen`,
`weather`) or custom source builds. Never ship a full upstream OS image for an
easily rebased service.

### Decision matrix

| Workload | Approach | Examples |
|---|---|---|
| Static Rust binary | Dockerfile `scratch`, compile for `x86_64-unknown-linux-musl` with `+crt-static -C relocation-model=static`, prefer `rustls` over OpenSSL | `insidan-api`, `adsb-state-events` |
| Upstream static/static-pie Go or Rust binary | `apko` + `melange`: extract pinned files with `crane export` into a local package, assemble minimal rootfs | `external-secrets`, `lldap`/`lldaptools` |
| Dynamic/glibc upstream binary | `apko` + `melange`: Wolfi glibc/certs/tzdata packages + local package with upstream binary/assets | `authelia` |
| Python (`uv`) app | Chainguard Python `latest-dev` builder + `latest` runtime (both Wolfi) | `ellen`, `weather` |
| Java / Tomcat app | `apko` + `melange`: OpenJDK 21 packages + local package built with pinned `fetch` downloads (Tomcat/WAR checksums), exploded WAR, shell-free runtime | `skywinone` |
| Database needing entrypoint/CLI | `apko` + `melange`: Wolfi database packages + local package for upstream binaries/entrypoint | `postgres`, `mysql` |
| Redis-compatible cache | `apko`: pinned Wolfi Valkey packages only, UID 999, shell-free | `valkey` for Argo CD |
| Argo CD / Dex component image | `apko` + `melange`: upstream binaries/tools + Wolfi git/gpg/ssh/tini/shell runtime | `argocd` |
| Shell/CLI helper for init/bootstrap Jobs | Separate `apko` Wolfi image (do not add shells to shell-free runtime) | `lldaptools` for `lldap`, `db-tools` |
| Upstream platform/hardware image | Keep upstream image digest-pinned and document as exception | Ultrafeeder, k3s infrastructure (Argo CD chart remains upstream-managed) |

### `scratch` rules

- Compile truly static binaries (for Rust: `x86_64-unknown-linux-musl`,
  `+crt-static`, `-C relocation-model=static`; verify with `readelf -l` that
  there is no `INTERP` and `readelf -d` has no `NEEDED`; prefer `rustls` over
  `native-tls`/OpenSSL).
- Copy only what the binary needs: CA bundle
  (`/etc/ssl/certs/ca-certificates.crt` and `SSL_CERT_FILE`/`SSL_CERT_DIR`),
  `tzdata` if timezone conversion is used, `/etc/passwd`/`/etc/group` entries if
  libc/app requires a numeric user lookup, and required static assets.
- Set numeric `USER` (matching the chart securityContext), `ENV HOME=/tmp`, and
  make app files non-writable. Make sure `/tmp` is a writable `emptyDir`/tmpfs
  when running with a read-only rootfs.
- Remember `scratch` has no `/etc/mime.types` (Go web servers serving JS/TS
  assets must register MIME types explicitly), no shell, no package manager,
  and no timezone database.

### Wolfi rules

These rules apply to Dockerfile images that use
`cgr.dev/chainguard/wolfi-base` or another Wolfi runtime image (for example in
separate repositories). There are no `wolfi-base` Dockerfiles in this repo
today (`ellen`/`weather` use Chainguard Python images); apko/melange images
declare packages directly in `apko.yaml` and do not need `apk`/`busybox`
cleanup.

- Pin the Wolfi base (`cgr.dev/chainguard/wolfi-base:latest@sha256:...` or a
  Chainguard runtime image) by digest, just like every other `FROM`.
- In Dockerfile builds, run `apk add --no-cache <needed packages>` only in a
  builder stage; final images should not contain `apk` or a package manager.
  Remove `busybox` manually if it remains from the base (verify with
  `test ! -e /bin/busybox` or `test ! -e /bin/sh` as appropriate) and remove
  `/var/cache/apk`, `/etc/apk`, `/lib/apk`, `/usr/share/apk`, `/sbin/apk`,
  `/usr/bin/apk`.
- Wolfi uses glibc and symlinks `/bin -> usr/bin`, `/lib -> usr/lib`, and
  `/var/run -> ../run`. Install binaries under `/usr/bin`/`/usr/local/bin`,
  not `/bin`; when staging a rootfs under `/out`, stage `/var/run` content under
  `/out/run/...` to avoid BuildKit symlink collision errors.
- Use `glibc-locale-en` and explicit `LANG=en_US.utf8` where database collation
  matters (Postgres). Install `tzdata` or copy `/usr/share/zoneinfo` for apps
  needing timezone data. Python `ZoneInfo` needs the `tzdata` Python package
  when the runtime has no system zoneinfo.
- Avoid Alpine/musl bases for native Python wheels and JNI code; Wolfi glibc
  is the default for those workloads.
- Keep runtime shells/tools only when required by the chart or app entrypoint
  (for example database entrypoints and `db-tools`). Otherwise split helper
  tooling into a separate image.

### Rebasing upstream binaries (apko + melange)

Pattern used for `authelia`, `external-secrets`, `lldap`/`lldaptools`,
`postgres`, `mysql`, `db-tools`, and `argocd`:

```yaml
# apps/<app>/melange.yaml
vars:
  upstream_image: <upstream>:<tag>@sha256:<digest>
environment:
  contents:
    packages: [busybox, crane]
    repositories: [https://packages.wolfi.dev/os]
    keyring: [https://packages.wolfi.dev/os/wolfi-signing.rsa.pub]
pipeline:
  - runs: |
      mkdir -p "${{targets.destdir}}/app"
      crane export "${{vars.upstream_image}}" - | tar -x -C "${{targets.destdir}}" app/...
      chmod 0555 "${{targets.destdir}}/app/..."
```

```yaml
# apps/<app>/apko.yaml
contents:
  repositories: [https://packages.wolfi.dev/os]
  keyring: [https://packages.wolfi.dev/os/wolfi-signing.rsa.pub]
  packages: [<runtime packages>, <local package>]
accounts:
  groups: [{ groupname: <name>, gid: <numeric> }]
  users: [{ username: <name>, uid: <numeric>, gid: <numeric>, shell: /sbin/nologin, homedir: /tmp }]
  run-as: "<numeric>:<numeric>"
paths:
  - { path: /tmp, type: directory, uid: 0, gid: 0, permissions: 0o1777 }
  - { path: /etc/localtime, type: symlink, source: /usr/share/zoneinfo/UTC }
annotations:
  org.opencontainers.image.source: https://github.com/linkopingsfallskarmsklubb/infrastructure
entrypoint:
  command: /app/<binary>
```

- Package only the **complete runtime tree** needed by the app (binary, assets,
  templates, plugins). Missing `/app/app` in `lldap` broke its web UI even though
  the binary started. Use melange subpackages for shared subsets (e.g.
  `lldap-config`).
- `postgres` packages only the pinned upstream `docker-entrypoint.sh`
  (`postgres-entrypoint`); the server/client binaries come from Wolfi
  `postgresql-17*` packages.
- `mysql` packages the pinned upstream MySQL 8.0.46 binaries/plugins/share/
  `my.cnf`/entrypoint (`mysql-upstream`), with the server binary at
  `/usr/bin/mysqld` (melange usrmerge linter; `/usr/sbin/mysqld` resolves via
  Wolfi's `/usr/sbin` symlink).
- `db-tools` packages MySQL 8.0.46 client binaries/libs into `/opt/mysql`,
  wrappers, and repo scripts into `/usr/src/scripts/`. Local melange builds
  need `--source-dir "$PWD"` so repo files are visible; the workflow
  `melange-build` action passes `source-dir` automatically.
- `skywinone` uses melange `fetch` steps with pinned SHA-256/SHA-512 checksums
  for Tomcat and the SkyWinOne WAR, then explodes the WAR and patches
  `server.xml`; runtime apko includes OpenJDK 21 headless + `coreutils`
  (needed for `/usr/bin/stat` in image tests).
- `valkey` is a pure-Wolfi apko image (no `melange.yaml`, caller sets
  `build_melange: false`, `version_source: static`, `static_version`):
  pinned `valkey-9.0`/`valkey-9.0-cli` packages, UID/GID 999, `/data`, `/tmp`,
  `/etc/localtime`, entrypoint `/usr/bin/valkey-server`, shell-free. Wolfi's
  transitive `posix-libc-utils` dependency pulls `bash`; `apko.yaml` masks
  `/usr/bin/bash` with a non-executable `empty-file` path, and the image test
  verifies no executable `/bin/sh` or `/usr/bin/bash`. Redis-compatible
  symlinks (`redis-server`, `redis-cli`) are retained for the Argo CD chart.
- `argocd` packages the pinned upstream `quay.io/argoproj/argocd`
  binaries/tools (`argocd` + component symlinks, Helm/Kustomize/git-lfs,
  wrapper/entrypoint scripts, `connect-proxy`, `/etc/gitconfig`) plus the
  pinned `ghcr.io/dexidp/dex` `dex` binary and `/srv/dex/web` assets, and adds
  Wolfi git, GPG, OpenSSH client, tini, coreutils, bash/`/bin/sh`, CA certs,
  and tzdata. `argocd-dex rundex` execs `dex` from `PATH`, so the binary must
  stay in the image. Shell is required (repo-server `copyutil` runs `sh -c`,
  wrappers are `/bin/sh`); UID/GID 999, `/home/argocd`, `/app/config/...`,
  `/etc/ssh/ssh_known_hosts` symlink, entrypoint `/usr/bin/tini --`. The same
  image serves Argo CD Dex via the chart's `dex.image` override. The workflow
  rewrites `package.version` from `upstream_image` at build time because
  `argocd` sets `sync_package_version: true`. The chart defines the image once
  via the `_argocdImage` YAML anchor and aliases it into
  `global.image`/`dex.image`; `scripts/check-image-pins.sh` (run by the
  `image-pins` workflow) verifies that and the Valkey apko/workflow/chart pin
  alignment.
- Verify every binary/plugin resolves shared libraries in the final image.
  Wolfi runtimes often lack `ldd`; use `LD_TRACE_LOADED_OBJECTS=1 <binary>` or
  test actually starting the project. Do not assume `ldd` is available.
- Match `accounts` UID/GID and `paths` modes to the chart; check existing data
  directory version/locale compatibility. No on-disk format change without an
  explicit migration plan.
- Do not upgrade PostgreSQL major (17 → 19 is deferred and suppressed in
  Renovate) or MySQL major/minor (stays 8.0.46; 9.x needs a separate migration).
- apko image quirks: no `EXPOSE` directive; `/etc/nsswitch.conf` comes from
  `wolfi-baselayout`; apko keeps `/etc/apk` metadata and empty `/var/cache/apk`
  but no `/sbin/apk`; `/var/run` is a symlink to `../run`; package SBOMs are
  installed under `/var/lib/db/sbom`.

### Python, Java and helper-image notes

- **Python (`uv`)**: use `cgr.dev/chainguard/python:latest-dev@sha256` as
  builder and `cgr.dev/chainguard/python:latest@sha256` as runtime, pin the
  Python version in `.python-version`/`pyproject.toml`, copy the `.venv`, run
  `rm -f /app/.lock /app/.venv/.lock`, `chown -R root:root /app`, and
  `chmod -R a-w /app`. Runtime should have no shell.
- **Java**: use Wolfi headless OpenJDK packages in the apko runtime and a
  melange package that downloads pinned Tomcat/WAR artifacts with checksums;
  pre-extract WARs when the framework (e.g. Micronaut) needs an exploded
  directory.
- **Helper images**: publish a separate helper image with the same tag
  workflow and pin both in chart values (`image` and `toolsImage`). For
  apko/melange apps use a second apko config (e.g. `apps/lldap/apko-tools.yaml`)
  with a melange subpackage for shared assets; for Dockerfile apps use a
  multi-stage target (`target: runtime`, `target: tools`). Never put `curl`,
  `wget`, `bash`, `jq`, etc. in a shell-free runtime just for a chart
  init/bootstrap Job.

## 4. Hardening Invariants

These apply to every image built here:

1. **Pinned origins:** pin `vars.upstream_image` by tag + digest in
   `apps/*/melange.yaml` (or pinned HTTP artifact URLs + checksums for
   `skywinone`), pin exact Wolfi package versions in `apko.yaml` for pure-apko
   images (`valkey`), pin every remaining Dockerfile `FROM` by digest (and
   the syntax directive), and pin melange versions (`MELANGE_VERSION`) and the
   apko SDK image digest (`APKO_IMAGE`) in workflow `env`, tracked by Renovate.
   Official actions (`chainguard-dev/actions/melange-build`,
   `chainguard-images/actions/apko-build`/`apko-publish`) are pinned by
   action tag and updated by Renovate. Do not use unpinned mutable tags.
2. **Allow-list build context:** for Dockerfiles, `.dockerignore` should start
   with `*` and explicitly `!` only required build inputs. Never copy `.git`,
   `.env`, local caches, test artifacts or credentials into the image.
   apko/melange builds do not use a Docker build context; extract only pinned
   upstream files with `crane export`.
3. **Non-root numeric user:** set numeric `USER` (e.g. `65532:65532`,
   `10001:10001`, `1000:1000`, `70:70`, `999:999`) matching the chart
   `securityContext`. Set `HOME=/tmp` or a writable app directory as needed.
4. **Read-only rootfs compatible:** app code/config files must be owned
   `root:root` and non-writable (`0444`/`0555` or `chmod -R a-w`). Writable
   state belongs on mounted volumes/emptyDir (`/tmp`, database data dirs).
5. **No secrets in build args/env:** never pass tokens/passwords via `ARG` or
   `ENV`; use BuildKit `--mount=type=secret` if a build ever needs credentials.
6. **Minimal shell surface:** prefer shell-free runtimes. In apko, only list
   packages actually needed; don't include `busybox`, shells, `curl`/`wget`,
   compilers, or package managers in shell-free images. In Dockerfiles remove
   `apk`/busybox leftovers. Use a dedicated helper image when tools are needed.
7. **Non-privileged ports:** listen on ports `>= 1024` (8000, 8080, etc.).
8. **OCI metadata:** add `org.opencontainers.image.version` and
   `org.opencontainers.image.source` labels/annotations. For apko/melange
   images, `apko.yaml` sets source and the workflow adds version via
   `--annotations`; Dockerfile images use build args for version metadata where
   needed.
9. **No `:latest`:** publish versioned tags only (see exceptions note above).

### Required image tests

Every `apps/<app>/scripts/image-tests/run.sh` must run in PR CI and verify at
least:

- `USER` is the expected numeric non-root user;
- shell-free runtimes genuinely reject executable shells (at least `/bin/sh`,
  and `/usr/bin/bash` where a Wolfi dependency pulls bash);
- the binary/entrypoint starts and reports the expected version;
- required assets/entrypoints/templates are present (for example LLDAP
  `/app/app/index.html`; use `container export | tar -tf -` or another
  engine-compatible method for shell-free images);
- for databases/entrypoints: fresh initialization on a read-only rootfs,
  expected locale, and data compatibility with existing data directories where
  possible.

Tests accept `CONTAINER_ENGINE` (`docker` in GitHub Actions, rootless `podman`
locally) and must not require network access beyond the image itself.

Workflow conventions:
- apko/melange images use the reusable workflow
  `.github/workflows/apko-images.yml`; per-app workflows are thin callers passing
  `app`, `image`, `test_tag`, optional `tag_suffix`/tools inputs,
  `build_melange`, `sync_package_version`, and version inputs
  (`version_source: gitversion|static`, `supplier_version_var`,
  `gitversion_tag_prefix`, `static_version`) and the `GCP_SA_KEY` secret.
  Pure-Wolfi apko images (`valkey`) set `build_melange: false`; `argocd` sets
  `sync_package_version: true`; db-tools keeps a separate `lint` job before the
  caller build job. The reusable workflow holds the pinned
  `MELANGE_VERSION`/`APKO_IMAGE` env and official action steps:
  `chainguard-dev/actions/melange-build` for the local signed APK repo (when
  `build_melange` is true), `chainguard-images/actions/apko-build` + docker
  load/tag + image tests for `image-check`, then
  `chainguard-images/actions/apko-publish` with GAR token login, version
  annotation, `sbom-path`, `image-refs`, SBOM artifacts, provenance/SBOM
  attestations and the GitHub release for non-PR runs.
- Dockerfile images: PR workflows build once with Buildx (`load: true`,
  `push: false`) and run image tests; `Build, Push, and Release` uses
  `platforms: linux/amd64`, `sbom: true`, `provenance: true`, and GAR
  credentials via `GCP_SA_KEY`.
- Keep `concurrency` groups so PR runs cancel and main/release runs serialize.
- Internal apps run GitVersion (`gittools/actions` v5 + GitVersion `7.0.x`);
  wrapper apps do not.

## 5. Chart Conventions

- Images must be pinned in `charts/<name>/values.yaml` as:

  ```yaml
  image:
    repository: europe-west1-docker.pkg.dev/bitnami-ch3rudc/docker/<image>
    tag: "<upstream-or-app-tag>"
    digest: sha256:<64-hex>
    pullPolicy: IfNotPresent
  ```

- Templates use:
  `image: "{{ .Values.image.repository }}@{{ required "image.digest is required" .Values.image.digest }}"`
- Authelia subchart uses the `registry` / `repository` / `tag`
  `"<version>@sha256:<digest>"` format.
- LLDAP uses both `image` (runtime) and `toolsImage` (init/bootstrap helper);
  both blocks require digests.
- Keep the exact three-line (`repository`/`tag`/`digest`) shape: the Renovate
  custom regex managers depend on it. Verify with Renovate dashboard/PRs after
  changing chart image blocks.
- Do not use `helm-values` Renovate manager for these images; it is disabled to
  avoid duplicate/conflicting extraction.
- Render charts before committing:
  - `helm template <release> charts/<chart>`
  - Authelia has a Helm dependency; run `helm dependency build charts/authelia`
    (gitignored under `charts/**/charts`) before `helm template`, then remove
    the generated dependency directory if desired.
- Keep chart securityContexts aligned with image `USER`, filesystem layout,
  and writable mounts.

## 6. Renovate and Updates

`renovate.json` in this repo:
- Uses Mend Community Cloud with the `GAR_READER_KEY_B64` repo secret in
  `hostRules` for `europe-west1-docker.pkg.dev` (service account has read-only
  Artifact Registry access).
- Custom regex managers extract chart image `repository/tag/digest` blocks,
  Authelia's `tag@digest`, and `apps/*/melange.yaml` `upstream_image`
  tag+digest pins.
- First-party GAR image tag bumps are disabled; digest updates are enabled and
  grouped as `image digests`. Rebuilds of the same tag produce new digests and
  Renovate opens the chart update PR automatically.
- Internal app chart tag bumps (new app release versions) are manual; wrapper
  upstream tag bumps are explicit too.
- Dockerfile `FROM` digests (remaining Dockerfile images) and
  `apps/*/melange.yaml` `upstream_image` tag+digest pins (apko/melange images)
  are pinned/tracked; `skywinone` Tomcat/WAR versions and checksums in
  `apps/skywinone/melange.yaml` are updated manually; `gittools/actions` and
  other GitHub Actions are grouped.
- Postgres major updates are disabled until a manual dump/restore migration;
  MySQL major/minor updates are disabled (stays on 8.0.x).
- App repositories (`insidan-api`, `insidan-web`, `adsb-state-events`) have
  their own `renovate.json` files for Cargo/npm/Dockerfile/action dependencies.

When adding a new image/app:
1. Add build files/workflow/image test under `apps/<app>/` and
   `.github/workflows/<app>.yml` (see `docs/packaging-applications.md`).
2. Merge the build PR; the workflow publishes to GAR and creates a release.
3. Query the published digest/tag, add/update chart values and templates.
4. Update `docs/wolfi-images.md` (and this file if conventions change).
5. Confirm Renovate detects the new chart dependency (dependency dashboard/PR).

## 7. Local Tooling and Commands

- This environment has **no `docker` CLI**; use rootless `podman` for
  Dockerfile images:
  ```sh
  podman build --platform linux/amd64 -t <app>:test apps/<app>
  bash apps/<app>/scripts/image-tests/run.sh <app>:test
  ```
- For apko/melange images, install/pin `apko`/`melange` (the
  CI action shows pinned releases/checksums), generate a local key, build the
  package, and use `apko publish --local` (with a Docker-compatible daemon) or
  `apko build` + `podman load` (RepoTags get a `-amd64` suffix):
  ```sh
  tmp=$(mktemp -d)
  melange keygen "$tmp/melange.rsa"
  melange build apps/<app>/melange.yaml --arch amd64 --source-dir "$PWD" \
    --signing-key "$tmp/melange.rsa" --out-dir "$tmp/packages"
  apko publish apps/<app>/apko.yaml <app>:test --local --sbom=false \
    --arch x86_64 --repository-append "$tmp/packages" \
    --keyring-append "$tmp/melange.rsa.pub"
  CONTAINER_ENGINE=podman bash apps/<app>/scripts/image-tests/run.sh <app>:test
  ```
  LLDAP builds `apps/lldap/apko.yaml` → `lldap:test` and
  `apps/lldap/apko-tools.yaml` → `lldap-tools:test` from the same local package
  repo. Pure-Wolfi apko images (e.g. `valkey`) skip `melange build` and
  `--repository-append`/`--keyring-append`.
- `CONTAINER_ENGINE=podman` is auto-detected by image tests when `docker` is
  absent.
- `helm`, `kubectl`, `gcloud`, and `skopeo` are available locally. `kubectl`
  points at the development k3s node `seagull`; `gcloud` is authenticated for
  project `bitnami-ch3rudc`.
- Inspect images/digests:
  ```sh
  gcloud artifacts docker images describe \
    europe-west1-docker.pkg.dev/bitnami-ch3rudc/docker/<image>:<tag> \
    --format='value(image_summary.digest)'
  ```
- `skopeo inspect` is useful for checking upstream image config/env/file layout.

## 8. Safety and Scope Rules for Agents

- Treat live clusters, GCP, and GitHub account state as sensitive. Do not
  modify production/live systems, delete resources, force-push, open/merge
  releases, or merge PRs unless the user explicitly asks. Read-only inspection
  is allowed.
- Never overwrite or clean up unrelated local edits or user worktrees. Use
  dedicated worktrees under `/home/masen/dev/lfk/insidan-work/` when needed.
- Do not report success without running the relevant build/image tests (and
  `helm template` for chart changes).
- Keep documentation in sync: update `docs/wolfi-images.md`,
  `docs/packaging-applications.md`, and `AGENTS.md` when changing image
  conventions, exceptions, or release flows.
- **Cloud promotion is explicit** — see Section 2. Do not bump
  `clusters/cloud/manifests/values.yaml` as part of an unrelated image change.

## 9. Known Exceptions and Gotchas

Intentional upstream-image exceptions are documented in
`docs/wolfi-images.md` (ADS-B Ultrafeeder hardware/privileged stack, k3s
infrastructure; Argo CD's Helm chart remains upstream-managed while its
component images are local `argocd`/`valkey`). The `busybox` init container in
postgres/mysql charts is a pinned tiny chown helper.

Lessons learned from real incidents:
- Always copy **assets**, not just binaries, when rebasing upstream images
  (`lldap` `/app/app`).
- Chart scripts' health endpoints must match the image's actual endpoint
  (`lldap` `/health`, not `/api/health`).
- In Dockerfile builds based on `wolfi-base` (legacy/separate-repo builds),
  `apk del busybox` can report busybox cannot be removed from `wolfi-base`;
  explicitly remove `/bin/busybox`, `/usr/bin/busybox`, unwanted symlinks and
  `/bin/sh` when building a shell-free image, and verify with the image test.
  In apko, simply do not include `busybox`/shell packages in shell-free images.
- Melange usrmerge linter rejects `/usr/sbin` package paths (use `/usr/bin`,
  e.g. `/usr/bin/mysqld`); repo-copy pipelines need `--source-dir "$PWD"` in
  local builds (CI action supplies it). Use melange `fetch` with pinned
  checksums for HTTP-downloaded artifacts to keep SBOM/provenance.
- In BuildKit, `COPY --chmod=0444 src /new/dir/file` can apply restrictive
  modes to auto-created parent directories; stage directories in the builder
  with `install -d -m 0755` and copy the staged tree without `--chmod` when
  permissions matter.
- For Python `uv`, delete `/app/.lock`/`/app/.venv/.lock` and strip write bits
  from `/app` so read-only rootfs works.
- For `scratch` Go/Node-served apps, register MIME types explicitly or serve
  static assets with a server that knows them.
- Never let `:latest` be deployed; use digests and explicit tags.

See `docs/packaging-applications.md` for end-to-end recipes and
`docs/wolfi-images.md` for the current image inventory and exceptions.
