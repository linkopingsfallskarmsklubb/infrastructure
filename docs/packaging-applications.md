# Packaging Custom Applications

This guide explains how first-party applications and upstream wrapper images
are packaged in `LFK Infrastructure`. For the current image inventory, tag
conventions and intentional exceptions, see
[`docs/wolfi-images.md`](./wolfi-images.md).

The hardening approach is built around these shared patterns: minimal Wolfi
rootfs or static-only runtime, immutable app files, numeric non-root users,
no shells or package managers in runtimes unless required, pinned upstream
origins, and dedicated image tests. Migrated images use `apko`, with `melange`
where upstream artifacts need packaging into local APKs; Python apps and images
in separate repositories still use Dockerfiles.

## 1. Choose the Runtime

```
Is the deliverable a static binary (Rust musl/rustls, Go CGO_ENABLED=0, static-pie)?
  ├─ yes → minimal apko image (or FROM scratch Dockerfile)
  └─ no
      ├─ Python (uv) app?        → Chainguard Python dev builder + Python runtime (Wolfi)
      ├─ Java/Tomcat app?        → apko + melange (OpenJDK packages + pinned WAR/Tomcat fetch)
      ├─ Upstream static binary? → apko + melange (package upstream artifact from pinned image)
      ├─ Upstream dynamic/glibc? → apko + melange (Wolfi glibc packages + upstream artifact)
      ├─ Database needing entrypoint/CLI? → apko + melange (Wolfi DB packages + upstream artifacts)
      ├─ Redis-compatible cache?  → apko (pinned Wolfi Valkey packages, shell-free)
      ├─ Argo CD/Dex component image? → apko + melange (upstream binaries/tools + Wolfi git/gpg/ssh/tini/shell)
      ├─ Chart needs shell/CLI helper? → separate apko/Wolfi helper image (e.g. lldaptools, db-tools)
      └─ Hardware/platform image? → keep upstream digest-pinned, document exception
```

Key trade-offs:

| Runtime | Use when | Avoid when |
|---|---|---|
| `apko` minimal rootfs | Wrapper images and rootfs assembly from Wolfi packages; no shell package/cache boilerplate | You need to build application source code (use a Dockerfile build stage or melange build) |
| Dockerfile `scratch` | Fully static first-party binary and minimal file tree; build steps in Dockerfile | Binary is dynamically linked, needs shell/tools, timezone database, or native TLS/OpenSSL |
| Dockerfile Wolfi rootfs from `cgr.dev/chainguard/wolfi-base` | Legacy Dockerfile images that still need a full Wolfi rootfs in their own repo | Migrated apko/melange images or simple package/account/path setups |
| Chainguard Python runtime | Python + `uv` apps | Non-Python workloads |
| Upstream image directly | Hardware/platform operator not practical to rebase | First-party app or easily rebased service |

Do not use Alpine/musl for native Python wheels or JNI workloads; Wolfi uses
glibc and avoids musl ABI surprises. Do not use `:latest` as a deployed tag.

## 2. Standard App Layout

For an apko/melange image:

```text
apps/<app>/
├── melange.yaml                # optional; pinned upstream package (+ subpackages)
├── apko.yaml                   # runtime image config
├── apko-tools.yaml             # optional helper image config (lldap)
├── GitVersion.yml              # internal apps only (db-tools, skywinone)
└── scripts/image-tests/run.sh
.github/workflows/<app>.yml   # thin caller: triggers + with/secrets
.github/workflows/apko-images.yml  # shared reusable workflow
charts/<app>/values.yaml
charts/<app>/templates/...
docs/wolfi-images.md            # update image inventory
```

For an image still built with Docker:

```text
apps/<app>/
├── Dockerfile
├── .dockerignore
├── GitVersion.yml              # internal apps only (ellen, weather)
└── scripts/image-tests/run.sh
```

For a helper image (e.g. LLDAP), `apps/lldap/apko.yaml` publishes the runtime
image and `apps/lldap/apko-tools.yaml` publishes `lldaptools`; the workflow
publishes both GAR images with the same upstream tag.

Pure-Wolfi apko images (e.g. `valkey`) omit `melange.yaml` and set
`build_melange: false` in their caller workflow; they consume the Wolfi
repository directly.

For images built in separate app repos (`insidan-api`, `insidan-web`,
`adsb-state-events`), keep the same packaging/test principles there; the
infrastructure repo only pins their GAR digests in charts.

## 3. Common Hardening Rules

1. Pin upstream OCI images by tag + digest in `melange.yaml`
   (`vars.upstream_image`) or Dockerfile `FROM`; for pure-Wolfi apko images pin
   exact Wolfi package versions in `apko.yaml` (e.g. `valkey-9.0=9.0.4-r0`).
   Pin melange version (`MELANGE_VERSION`) and the apko SDK image digest
   (`APKO_IMAGE`) in workflow `env` (tracked by Renovate) and pin official
   action refs. Never use unpinned mutable tags.
2. Allow-list `.dockerignore` for source-built Docker apps; apko/melange
   wrapper builds do not use a Docker build context. Never include `.git`,
   `.env`, local caches, tests or credentials.
3. Use numeric non-root `USER` / `accounts.run-as` matching the chart
   `securityContext` (`65532:65532`, `10001:10001`, `1000:1000`, `70:70`,
   `999:999`).
4. Set `HOME=/tmp` (or writable working dir) and ensure the app works with
   `readOnlyRootFilesystem: true`; mount `/tmp` and state volumes as needed.
5. Application files must be owned `root:root` and non-writable (`0444`/`0555`
   in melange/Dockerfile staging or `chmod -R a-w`).
6. No secrets in `ARG`, `ENV`, or melange vars; use BuildKit
   `--mount=type=secret` if a build ever needs credentials.
7. Runtime images should have no `apk` package manager or unnecessary
   shells/tools. In apko, only list packages actually needed; `busybox`/`apk`
   are not implicitly present. In Dockerfile builders, remove `apk`/busybox
   leftovers manually. Keep runtime shells only when required (e.g. LLDAP
   tools, database entrypoints).
8. Add OCI labels (`org.opencontainers.image.version`, `source`) via apko
   `annotations` / workflow `--annotations` or Dockerfile `LABEL`. Keep
   non-privileged ports (`>=1024`) and no `:latest` tags.
9. Every image must have an image test that runs in PR CI and locally.

## 4. Recipes

### 4.1 Rust static binary on `scratch`

Used by `insidan-api` and `adsb-state-events`.

- Build with the musl target:
  `x86_64-unknown-linux-musl`, `+crt-static`, and
  `-C relocation-model=static`. Prefer `rustls` over `native-tls`/OpenSSL.
- Verify at build time:
  ```dockerfile
  RUN cargo build --release --locked --target x86_64-unknown-linux-musl \
      && install -D -m 0555 target/x86_64-unknown-linux-musl/release/<app> /out/<app> \
      && readelf -l /out/<app> | tee /tmp/readelf-l.txt \
      && ! grep -q 'INTERP' /tmp/readelf-l.txt \
      && readelf -d /out/<app> | tee /tmp/readelf-d.txt \
      && ! grep -q 'NEEDED' /tmp/readelf-d.txt
  ```
- Final stage:
  ```dockerfile
  FROM scratch
  ENV HOME=/tmp \
      SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
      SSL_CERT_DIR=/etc/ssl/certs
  WORKDIR /app
  COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
  COPY --from=build --chown=0:0 /out/<app> /app/<app>
  USER 10001:10001
  ENTRYPOINT ["/app/<app>"]
  ```
- If timezone data is needed, copy `/usr/share/zoneinfo` from a builder stage.
  If the app uses `getpwuid`/numeric lookup, copy minimal `/etc/passwd` and
  `/etc/group` entries. Remember there is no MIME database for Go static web
  servers serving JS/TS assets—register types explicitly.
- Test in CI/local with the binary expected to fail config parsing without
  config (proves the loader/binary works in `scratch`), plus no `/bin/sh`.

### 4.2 Python with `uv` on Chainguard Python (Wolfi)

Used by `ellen` and `weather`.

```dockerfile
# syntax=docker/dockerfile:1@sha256:...
FROM cgr.dev/chainguard/python:latest-dev@sha256:... AS builder
USER root
RUN apk add --no-cache build-base libffi-dev pkgconf
ENV UV_CACHE_DIR=/cache UV_PYTHON_DOWNLOADS=never UV_COMPILE_BYTECODE=1 UV_LINK_MODE=copy
WORKDIR /app
COPY pyproject.toml uv.lock README.md ./
RUN --mount=type=cache,target=/cache uv sync --frozen --no-dev --no-install-project
COPY app ./app
RUN rm -f /app/.lock /app/.venv/.lock \
    && chown -R root:root /app \
    && chmod -R a-w /app

FROM cgr.dev/chainguard/python:latest@sha256:... AS runtime
ENV HOME=/tmp PATH=/app/.venv/bin:$PATH PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app
COPY --from=builder /app/.venv /app/.venv
COPY --from=builder /app/app /app/app
USER 65532:65532
ENTRYPOINT []
CMD ["/app/.venv/bin/python", "-m", "app.main"]
```

- Match `.python-version`/`pyproject.toml`/`uv.lock`; pin the builder and
  runtime Python image digests and keep their Python minor aligned.
- `uv` creates a writable `/app/.lock`; always remove `.lock` files and strip
  write bits so read-only rootfs works.
- Chainguard's hardened Python runtime has no system `/usr/share/zoneinfo`; add
  the Python `tzdata` dependency if the app uses `zoneinfo.ZoneInfo`.

### 4.3 Java / Tomcat (exploded WAR)

Used by `skywinone` (apko + melange).

- `melange.yaml` uses built-in `fetch` steps with pinned checksums
  (`vars.tomcat_version`, `tomcat_sha512`, `skywinone_sha256`; supplier version
  is `package.version`), downloads Tomcat 10.1.63 and the SkyWinOne WAR, then:
  - extracts Tomcat into `/opt/tomcat`, removes default
    webapps/logs/work/temp;
  - explodes the WAR into `/opt/tomcat/webapps/skywinone/` (Micronaut requires
    an exploded directory) and patches `server.xml` to `unpackWARs="false"`;
  - creates `conf/Catalina/localhost`, logs/temp/work and `/var/log/skywin`;
    makes `/opt/tomcat` root-owned/readable/non-writable.
- `apko.yaml` packages `openjdk-21-default-jvm-headless`,
  `openjdk-21-jre-headless`, `coreutils` (needed for `/usr/bin/stat` in image
  tests), `ca-certificates-bundle`, `tzdata`, and local `skywinone`; UID/GID
  `10001`, paths for logs/temp/work and `/var/log/skywin`, full direct `java`
  entrypoint (no shell), workdir `/opt/tomcat`.
- Image test checks UID 10001, no `/bin/sh`, OpenJDK 21, exploded
  `WEB-INF` directory and Tomcat bootstrap.

### 4.4 Upstream wrapper, database and helper images with apko + melange

Used by `external-secrets`, `authelia`, `lldap`/`lldaptools`, `postgres`,
`mysql`, `db-tools`, and `argocd`. These images no longer use Dockerfiles.

Each app has:

- `melange.yaml` — builds a local APK package from a pinned upstream OCI image
  (plus subpackages where needed).
- `apko.yaml` — declares packages, accounts, paths/permissions, environment,
  entrypoint/cmd, and annotations for the runtime image.
- `apko-tools.yaml` — separate helper image where needed (`lldap`).
- `scripts/image-tests/run.sh` — unchanged runtime behavior checks.

`melange.yaml` extracts upstream files with `crane export` inside the build
environment:

```yaml
package:
  name: authelia
  version: 4.39.28
  epoch: 0
  description: Authelia authentication and authorization server
  copyright:
    - license: Apache-2.0

vars:
  upstream_image: ghcr.io/authelia/authelia:4.39.28@sha256:...

environment:
  contents:
    repositories:
      - https://packages.wolfi.dev/os
    keyring:
      - https://packages.wolfi.dev/os/wolfi-signing.rsa.pub
    packages:
      - busybox
      - crane

pipeline:
  - runs: |
      mkdir -p "${{targets.destdir}}/app"
      crane export "${{vars.upstream_image}}" - | tar -x -C "${{targets.destdir}}" app/authelia app/LICENSE
      chmod 0555 "${{targets.destdir}}/app/authelia"
```

- Keep the upstream image pinned by tag + digest in `vars.upstream_image`;
  Renovate's custom regex manager tracks `apps/*/melange.yaml`.
- Extract only needed upstream files/assets and keep upstream binaries
  unmodified. Use melange subpackages when another image needs a subset (for
  example `lldap-config` in `apps/lldap/melange.yaml`, included by both LLDAP
  runtime and `lldaptools`).
- For `postgres`, only `usr/local/bin/docker-entrypoint.sh` is packaged
  (`postgres-entrypoint`); server/client binaries come from Wolfi
  `postgresql-17*` packages.
- For `mysql`, `mysql-upstream` packages the pinned MySQL 8.0.46 binaries,
  plugins, `/usr/share/mysql-8.0`, `/etc/my.cnf`, and `docker-entrypoint.sh`.
  Melange's usrmerge linter requires the server binary at `/usr/bin/mysqld`
  (Wolfi's `/usr/sbin` resolves to `bin`, so `/usr/sbin/mysqld` still works).
- For `db-tools`, the local package extracts the pinned MySQL 8.0.46 client
  binaries/libs into `/opt/mysql`, creates the LD_LIBRARY_PATH wrappers, and
  copies `apps/db-tools/scripts/` into `/usr/src/scripts/`. The APK package
  version is a static wrapper version; image and release tags come from
  GitVersion. Melange needs `--source-dir "$PWD"` locally (the `melange-build`
  action passes `source-dir` automatically) so repo scripts are available to
  the pipeline.
- For `valkey` (pure apko, no melange), `apko.yaml` pins Wolfi
  `valkey-9.0=9.0.4-r0` and `valkey-9.0-cli=9.0.4-r0`, runs as UID/GID 999,
  and uses `/usr/bin/valkey-server` as the entrypoint. The `valkey-cli` package
  and Wolfi's Redis-compatible symlinks (`redis-server`, `redis-cli`) remain
  available for the Argo CD chart. Wolfi's `posix-libc-utils` dependency pulls
  `bash`, so `apko.yaml` masks `/usr/bin/bash` as a non-executable file and the
  image test verifies both `/bin/sh` and `/usr/bin/bash` are unavailable.
- For `argocd`, `melange.yaml` extracts the pinned upstream `argocd` binary and
  component symlinks, Helm/Kustomize/git-lfs, wrapper/entrypoint scripts,
  `connect-proxy`, and `/etc/gitconfig` from the pinned
  `quay.io/argoproj/argocd` image, plus the pinned `dex` binary and
  `/srv/dex/web` assets from `ghcr.io/dexidp/dex` (Argo CD's `argocd-dex
  rundex` execs `dex` from `PATH`). `apko.yaml` adds Wolfi git, GPG,
  OpenSSH client, tini, coreutils, bash/`/bin/sh`, CA certs, and tzdata. The
  shell is required because the chart's repo-server `copyutil` init container
  runs `sh -c` and the wrapper scripts are `/bin/sh`. The image runs as UID/GID
  999, preserves `/home/argocd` and `/app/config/...` (`gpg/keys` 0700 owned by
  999), links `/etc/ssh/ssh_known_hosts` to `/app/config/ssh/ssh_known_hosts`,
  and uses `/usr/bin/tini --` as entrypoint. The same image serves the Argo CD
  Dex container via the chart `dex.image` override. The workflow rewrites
  `package.version` from the upstream tag before building when
  `sync_package_version: true` (used by `argocd`), keeping local APK/SBOM
  metadata aligned after Renovate bumps.

`apko.yaml` replaces base-image assembly, `apk add`, `passwd`/`group`, and
filesystem setup with declarative config:

```yaml
contents:
  repositories:
    - https://packages.wolfi.dev/os
  keyring:
    - https://packages.wolfi.dev/os/wolfi-signing.rsa.pub
  packages:
    - authelia
    - ca-certificates-bundle
    - coreutils
    - glibc
    - tzdata

accounts:
  groups:
    - groupname: authelia
      gid: 65532
  users:
    - username: authelia
      uid: 65532
      gid: 65532
      shell: /sbin/nologin
      homedir: /tmp
  run-as: "65532:65532"

paths:
  - path: /config
    type: directory
    uid: 65532
    gid: 65532
    permissions: 0o755
  - path: /tmp
    type: directory
    uid: 0
    gid: 0
    permissions: 0o1777
  - path: /etc/localtime
    type: symlink
    source: /usr/share/zoneinfo/UTC

annotations:
  org.opencontainers.image.source: https://github.com/linkopingsfallskarmsklubb/infrastructure

entrypoint:
  command: /app/authelia
```

- No `apk add`, cache cleanup, busybox/`apk` removal, or `chmod` shell steps.
  `wolfi-baselayout` provides `/etc/nsswitch.conf`; `ca-certificates-bundle`
  provides the CA bundle; `tzdata` provides `/usr/share/zoneinfo`.
- apko has no `EXPOSE` directive; chart manifests define container ports.
  `annotations` become OCI labels; workflows add
  `org.opencontainers.image.version` via `--annotations`.
- Keep shell-free runtimes shell-free by not listing shell/tool packages.
  apko emits image SBOMs and package SBOMs are installed under
  `/var/lib/db/sbom`.
- Per-app specifics:
  - `external-secrets`: single static Go binary `/usr/bin/external-secrets`
    from the pinned upstream image; runtime packages `ca-certificates-bundle`,
    `tzdata`, local `external-secrets`. The upstream Helm chart needs
    `image`, `webhook.image`, and `certController.image` overridden to the same
    GAR digest (see `charts/external-secrets/values.yaml`).
  - `authelia`: UID/GID 65532; paths `/app`, `/config`, `/config/assets`
    (owned 65532), `/secrets`, `/tmp`, `/etc/localtime`; shell-free glibc
    runtime. Test both `/app/authelia` and `authelia` via PATH lookup.
  - `lldap`/`lldaptools`: runtime has `lldap` + `lldap-config` packages,
    UID/GID 1000, `/data`, `/tmp`, `/etc/localtime`, `cmd: run --config-file
    /data/lldap_config.toml`; check `/app/app/index.html` assets. Tools image
    adds `bash`, `bash-binsh`, `coreutils`, `curl`, `findutils`, `gawk`,
    `grep`, `jq`, `sed`, `wget`, `lldap-config` and uses UID/GID 1000 with
    `/bin/bash` command.
  - `postgres`: Wolfi packages `postgresql-17`, `-client`, `-contrib`, plus
    shell/CLI tools and `postgres-entrypoint`; UID/GID 70,
    `/var/lib/postgresql/data` (`0700`), `/var/run/postgresql` (`0775`),
    `/docker-entrypoint-initdb.d`, `/tmp`, `/etc/localtime`;
    `LANG=en_US.utf8`, `PGDATA`, `PG_MAJOR=17`, `PG_VERSION=17.10`;
    entrypoint `/usr/local/bin/docker-entrypoint.sh`, `cmd: postgres`.
    Test fresh initdb on read-only rootfs and starting data initialized by the
    previous image before rollout.
  - `mysql`: `mysql-upstream` package from pinned `docker.io/library/mysql:8.0.46`
    image; Wolfi MySQL runtime library packages (same list as before); UID/GID
    999; paths `/var/lib/mysql` (`0755`), `/var/lib/mysql-files` (`0750`),
    `/var/run/mysqld` (`0755`), `/var/log/mysqld.log` (`0640`), initdb/conf
    dirs, `/tmp`, `/etc/localtime`; env `MYSQL_MAJOR`, HOME/PATH/SSL/TZ;
    entrypoint `/usr/local/bin/docker-entrypoint.sh`,
    `cmd: mysqld`. Test fresh init + query on read-only rootfs.
  - `db-tools`: `db-tools` package + Wolfi `google-cloud-sdk`,
    `postgresql-17-client`, bash/coreutils/tools; UID/GID 10001, `/work`,
    `/tmp`; `cmd: /bin/bash`; verify gcloud/gsutil, MySQL 8 clients, Postgres 17
    clients and scripts.

### 4.5 Database version and compatibility notes

- Keep MySQL on `8.0.46` and PostgreSQL on `17.10`; no on-disk format changes.
- Verify every binary and plugin resolves libraries using
  `LD_TRACE_LOADED_OBJECTS=1` (not `ldd`, which is absent in Wolfi runtime).
- Test fresh entrypoint init on read-only rootfs plus existing data
  compatibility before rollout where possible.
- MySQL 8.0 is EOL upstream; a MySQL 9.x upgrade is a separate migration
  project. PostgreSQL 17 → 19 is similarly deferred.

## 5. Workflow Pattern

**apko/melange images** use a shared reusable workflow
`.github/workflows/apko-images.yml` (`on: workflow_call`). Per-app workflows
(`authelia.yml`, `external-secrets.yml`, `lldap.yml`, `postgres.yml`,
`mysql.yml`, `db-tools.yml`, `skywinone.yml`, `valkey.yml`, `argocd.yml`) are thin callers
with path-filtered triggers, concurrency, job permissions and the `with` inputs
(`app`, `image`, `test_tag`, optional `tag_suffix`, tools inputs,
`build_melange`, `sync_package_version`, and version inputs `version_source`,
`supplier_version_var`, `gitversion_tag_prefix`, `static_version`); they pass
`GCP_SA_KEY` explicitly.
The db-tools caller keeps its separate `lint` job (ShellCheck + `bash -n`)
before the reusable build job. Pure-Wolfi images (`valkey`) pass
`build_melange: false`, `version_source: static` and `static_version` instead
of a melange package.

The reusable workflow holds the shared `MELANGE_VERSION` and `APKO_IMAGE` env
pins (Renovate tracks them once) and the common job logic:

- `image-check` (all events): when `build_melange` is true,
  `chainguard-dev/actions/melange-build` (`sign-with-temporary-key: true`,
  pinned `version` from `env.MELANGE_VERSION`) builds the local signed APK
  repo; `chainguard-images/actions/apko-build` (pinned `apko-image` digest from
  `env.APKO_IMAGE`) builds `output.tar` from Wolfi plus the local repo when
  enabled; the workflow loads/tags it and runs
  `apps/<app>/scripts/image-tests/run.sh`. LLDAP sets
  `tools_image`/`tools_apko_config`/`tools_test_tag` to build/load the helper
  image too. Local APK repo and signing key live in the workspace because the
  apko actions run in containers that mount the workspace.
- `build-and-release` (not PRs): determines the image tag — from
  `vars.upstream_image` in `apps/<app>/melange.yaml` for upstream wrapper images
  (postgres passes `tag_suffix: wolfi` to map `17.10-alpine3.22` →
  `17.10-wolfi`; mysql maps `8.0.46` → `8.0.46-wolfi`), from GitVersion for
  `db-tools`/`skywinone` (`skywinone` prefixes the supplier version from
  `package.version` in `melange.yaml` and computes its GitVersion tag prefix
  from previous release tags), or from `static_version` for pure apko images
  (`valkey: 9.0.4-wolfi`) — rebuilds the package when `build_melange` is true,
  authenticates to GCP with `GCP_SA_KEY`, gets a GAR access token
  (`oauth2accesstoken`), logs in to Docker for attestations, and uses
  `chainguard-images/actions/apko-publish` with `generic-user`/`generic-pass`
  GAR credentials, `--arch x86_64`, version annotation, `sbom-path`, and
  `image_refs` (twice when tools image is configured). Uploads SBOMs as
  workflow artifacts, attests provenance and SBOM to the published image(s)
  with `actions/attest-build-provenance` / `actions/attest`, then creates the
  GitHub release.
- Upstream wrapper workflows (`authelia`, `external-secrets`, `lldap`,
  `postgres`, `mysql`, `argocd`) and the static Wolfi image (`valkey`) do not
  use GitVersion. Release tags/names use
  `<app>/<upstream-tag>-<YYYYMMDDHHMMSS>` and
  `<app> <upstream-tag>-<YYYYMMDDHHMMSS>` (UTC), e.g.
  `authelia/4.39.28-20261218144100`; container image tags remain the upstream
  or pinned Wolfi package versions.
- GitVersion apps (`db-tools`, `skywinone`) run GitVersion from
  `apps/<app>/GitVersion.yml`; releases use `<app>/<image-tag>` and
  `<app> <image-tag>`.

**Dockerfile images** (`ellen`, `weather`) keep per-app workflows with full
jobs:
- `image-check` uses Buildx (`load: true`, `push: false`) and runs the image
  tests.
- `build-and-release` authenticates to GCP, configures Docker for GAR,
  builds/pushes with `platforms: linux/amd64`, `sbom: true`,
  `provenance: true`, then creates the GitHub release.
- Internal Dockerfile apps (`ellen`, `weather`) run GitVersion
  (`gittools/actions@v5.0.0`, `versionSpec: "7.0.x"`,
  `configFilePath: apps/<app>/GitVersion.yml`).
- Never push `:latest`; pin chart values by digest.

## 6. Wiring into Helm Charts

### Standard image block

```yaml
image:
  repository: europe-west1-docker.pkg.dev/bitnami-ch3rudc/docker/<image>
  tag: "<tag>"
  digest: sha256:<64 hex>
  pullPolicy: IfNotPresent
```

```yaml
image: "{{ .Values.image.repository }}@{{ required "image.digest is required" .Values.image.digest }}"
```

The three-line `repository`/`tag`/`digest` sequence must stay exact so the
Renovate custom regex manager can update digests.

### Authelia subchart

```yaml
authelia:
  image:
    registry: europe-west1-docker.pkg.dev
    repository: bitnami-ch3rudc/docker/authelia
    tag: "4.39.28@sha256:<64 hex>"
```

Renovate's second custom manager extracts `registry`, `repository`, and
`tag@digest`.

### Argo CD subchart images

The upstream `argo-cd` chart renders `repository:tag`, so pinned images use
`tag: "<tag>@sha256:<64 hex>"` to produce a valid `repository:tag@sha256:<64 hex>`
reference. The local `argocd` image is defined once as `_argocdImage:
&argocdImage` and aliased into both `global.image` and `dex.image` (Dex runs
`/shared/argocd-dex` from the same image and uses `runAsUser: 999`), so the two
components cannot drift; the local `valkey` cache image has its own block.
Renovate's Argo CD custom manager extracts `repository` and `tag@digest` for
both blocks. `scripts/check-image-pins.sh` (run by the `image-pins` workflow)
verifies the single-source Argo CD anchor and that the Valkey apko package pin,
workflow `static_version`, and chart tag stay aligned.

### LLDAP helper image

```yaml
image:
  repository: europe-west1-docker.pkg.dev/bitnami-ch3rudc/docker/lldap
  tag: v0.6.4
  digest: sha256:<hex>
  pullPolicy: IfNotPresent

toolsImage:
  repository: europe-west1-docker.pkg.dev/bitnami-ch3rudc/docker/lldaptools
  tag: v0.6.4
  digest: sha256:<hex>
  pullPolicy: IfNotPresent
```

Use `toolsImage` for initContainers/bootstrap Jobs; both image blocks are
tracked by Renovate.

### Chart verification

```sh
helm template lldap charts/lldap
helm template pg charts/postgres
helm template mysql charts/mysql
helm template adsb-state-events charts/adsb-state-events

# Authelia chart has an upstream dependency:
helm dependency build charts/authelia
helm template authelia charts/authelia
```

## 7. Testing Checklist

Before opening a PR:

```sh
# apko + melange images (local loop with rootless podman)
tmp=$(mktemp -d)
melange keygen "$tmp/melange.rsa"
melange build apps/authelia/melange.yaml --arch amd64 \
  --source-dir "$PWD" --signing-key "$tmp/melange.rsa" --out-dir "$tmp/packages"

# Option A: load into a running Docker-compatible daemon (matches CI/GitHub Docker)
apko publish apps/authelia/apko.yaml authelia:test --local --sbom=false \
  --arch x86_64 --repository-append "$tmp/packages" \
  --keyring-append "$tmp/melange.rsa.pub"

# Option B: with rootless podman, build an archive, load it, and note apko adds
# the architecture suffix to RepoTags (e.g. authelia:test-amd64)
apko build apps/authelia/apko.yaml authelia:test "$tmp/authelia.tar" \
  --arch x86_64 --sbom=false --repository-append "$tmp/packages" \
  --keyring-append "$tmp/melange.rsa.pub"
podman load -i "$tmp/authelia.tar"
CONTAINER_ENGINE=podman bash apps/authelia/scripts/image-tests/run.sh authelia:test-amd64

# LLDAP builds two images from the same local package repository:
# apps/lldap/apko.yaml -> lldap:test, apps/lldap/apko-tools.yaml -> lldap-tools:test
CONTAINER_ENGINE=podman bash apps/lldap/scripts/image-tests/run.sh lldap:test lldap-tools:test

# Pure-Wolfi apko image (no local melange package)
apko build apps/valkey/apko.yaml valkey:test "$tmp/valkey.tar" \
  --arch x86_64 --sbom=false
podman load -i "$tmp/valkey.tar"
CONTAINER_ENGINE=podman bash apps/valkey/scripts/image-tests/run.sh valkey:test-amd64

# Dockerfile-based images
podman build --platform linux/amd64 -t <app>:test apps/<app>
bash apps/<app>/scripts/image-tests/run.sh <app>:test

# Helm render, image-pin, and Renovate regex sanity checks
helm template <name> charts/<name>
bash scripts/check-image-pins.sh
```

Additional checks:

- DB images: test fresh entrypoint init on `--read-only` rootfs with tmpfs
  `/tmp`, `/var/run/...`, `/var/lib/...`, plus start existing data initialized
  by the previous image.
- Wrapper binaries: verify shared libraries via loader and test version output.
- Shell-free runtimes: assert shells (`/bin/sh`, and `/usr/bin/bash` where a
  Wolfi dependency pulls bash) are not executable, and required assets exist.
- For apko/melange changes: verify `melange build` succeeds without errors and
  check generated `/var/lib/db/sbom` entries if package contents change.
- Wrap-up: update `docs/wolfi-images.md`; after merge confirm GAR tag/digest
  (and attestations/SBOM artifact), update charts and verify Renovate detects
  the dependency.

## 8. Common Pitfalls

- **Missing assets:** copying only the binary from an upstream image can omit
  static frontend files, templates or plugins (`lldap` `/app/app`). Compare the
  complete application directory and test assets.
- **Wrong health endpoint:** chart probes/bootstrap scripts can drift from the
  upstream version (`/api/health` vs `/health`).
- **Busybox removal:** in Dockerfiles, `apk del busybox` may refuse because
  `wolfi-base` depends on it; remove the binary/symlinks explicitly when
  building shell-free images. In apko, only include `busybox` if truly needed.
- **apko local build quirks:** `apko publish --local` requires a Docker daemon;
  `apko build` archives get an architecture suffix in Docker `RepoTags`
  (`<tag>-amd64`). Use `--sbom=false` for test-only builds to avoid writing SBOM
  files into the workspace. apko keeps `/etc/apk` metadata directories and an
  empty `/var/cache/apk` but does not install `/sbin/apk`; image tests check for
  the `apk` binary, not `/etc/apk`. apko has no `EXPOSE` directive.
- **apko paths through `/var/run`:** Wolfi symlinks `/var/run -> ../run`;
  path mutations like `/var/run/postgresql` resolve under `/run/postgresql`.
- **Transitive shells from Wolfi packages:** `valkey-9.0` depends on
  `posix-libc-utils`, which pulls `bash`. For shell-free runtimes, mask
  `/usr/bin/bash` (for example an `empty-file` path with mode `0o000`) and
  assert both `/bin/sh` and `/usr/bin/bash` are non-executable in the image
  test.
- **Melange usrmerge and local files:** Melange's usrmerge linter requires
  `/usr/bin/mysqld` rather than `/usr/sbin/mysqld` (Wolfi's `/usr/sbin`
  resolves to `bin`). Pipelines that copy repo files (e.g. `db-tools` scripts)
  need `--source-dir "$PWD"` for local melange builds; the workflow action
  passes it automatically. Use built-in `fetch` with pinned checksums for
  HTTP-downloaded artifacts (Tomcat/WAR) so they appear in the package SBOM.
- **Parent directory permissions with BuildKit:** `COPY --chmod=0444` can
  restrict auto-created parent dirs; stage with `install -d -m 0755` in the
  builder and copy without `--chmod` when needed.
- **Wolfi symlinks:** `/bin -> usr/bin`, `/lib -> usr/lib`, `/var/run -> ../run`;
  install under `/usr/...` and stage `/var/run` as `/out/run`.
- **Python locks:** remove `/app/.lock`/`.venv/.lock` and strip write bits.
- **Timezone data:** scratch and distroless Python may lack system tzdata;
  include `tzdata` explicitly (Python package or Wolfi package/files).
- **Locale:** Postgres libc collation needs `glibc-locale-en` and matching
  `LANG`; test existing data.
- **No MIME types on scratch:** Go/Node-served JS/TS static apps need explicit
  MIME registrations.
- **No `:latest`, no mutable deployment tags:** always deploy digests.
