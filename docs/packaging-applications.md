# Packaging Custom Applications

This guide explains how first-party applications and upstream wrapper images
are packaged in `LFK Infrastructure`. For the current image inventory, tag
conventions and intentional exceptions, see
[`docs/wolfi-images.md`](./wolfi-images.md).

The hardening approach is built around these shared patterns: minimal Wolfi
or `scratch` runtime, immutable app files, numeric non-root users, no shells or
package managers in runtimes unless required, pinned bases, and dedicated image
tests.

## 1. Choose the Runtime

```
Is the deliverable a static binary (Rust musl/rustls, Go CGO_ENABLED=0, static-pie)?
  ├─ yes → FROM scratch
  └─ no
      ├─ Python (uv) app?        → Chainguard Python dev builder + Python runtime (Wolfi)
      ├─ Java/Tomcat app?        → Wolfi OpenJDK + Tomcat, preferably exploded WAR
      ├─ Upstream static binary? → FROM scratch (copy binary + assets)
      ├─ Upstream dynamic/glibc? → Wolfi glibc rootfs + upstream binaries/assets
      ├─ Database needing entrypoint/CLI? → Wolfi rootfs (document shell/tools need)
      ├─ Chart needs shell/CLI helper? → separate Wolfi helper image (e.g. lldaptools)
      └─ Hardware/platform image? → keep upstream digest-pinned, document exception
```

Key trade-offs:

| Runtime | Use when | Avoid when |
|---|---|---|
| `scratch` | Fully static binary and minimal file tree; zero OS packages/CVEs | Binary is dynamically linked, needs shell/tools, timezone database, or native TLS/OpenSSL |
| Wolfi rootfs from `cgr.dev/chainguard/wolfi-base` | glibc compatibility needed (native Python wheels, JNI, upstream binaries, database tools) | You only need a static binary (use `scratch`) |
| Chainguard Python runtime | Python + `uv` apps | Non-Python workloads |
| Upstream image directly | Hardware/platform operator not practical to rebase | First-party app or easily rebased service |

Do not use Alpine/musl for native Python wheels or JNI workloads; Wolfi uses
glibc and avoids musl ABI surprises. Do not use `:latest` as a deployed tag.

## 2. Standard App Layout

For an app built in this repository:

```text
apps/<app>/
├── Dockerfile
├── .dockerignore
├── GitVersion.yml              # internal apps only; omitted for wrapper images
└── scripts/image-tests/run.sh
.github/workflows/<app>.yml
charts/<app>/values.yaml
charts/<app>/templates/...
docs/wolfi-images.md            # update image inventory
```

For a helper image (e.g. LLDAP), the same `apps/lldap/Dockerfile` can have two
final targets (`runtime`, `tools`) and the workflow publishes both GAR images
with the same upstream tag.

For images built in separate app repos (`insidan-api`, `insidan-web`,
`adsb-state-events`), keep the same packaging/test principles there; the
infrastructure repo only pins their GAR digests in charts.

## 3. Common Hardening Rules

1. Pin `# syntax=docker/dockerfile:1@sha256:...` and every `FROM` by digest.
2. Allow-list `.dockerignore` for source-built apps:
   ```gitignore
   *
   !app/
   !.python-version
   !pyproject.toml
   !uv.lock
   !README.md
   ```
   Never include `.git`, `.env`, local caches, tests or credentials. For
   context-free wrapper builds, exclude `.git`, docs and scripts.
3. Use numeric non-root `USER` matching the chart `securityContext`
   (`65532:65532`, `10001:10001`, `1000:1000`, `70:70`, `999:999`).
4. Set `ENV HOME=/tmp` (or writable working dir) and ensure the app works with
   `readOnlyRootFilesystem: true`; mount `/tmp` and state volumes as needed.
5. Copy application files as `root:root` and remove write bits
   (`--chmod=0444` for data, `0555` for binaries/scripts, or `chmod -R a-w`).
6. No secrets in `ARG`/`ENV`; use BuildKit `--mount=type=secret` if a build
   ever needs credentials.
7. Remove `apk` and unnecessary shells/tools from runtime stages. Keep only
   documented entrypoint needs.
8. Add OCI labels (`org.opencontainers.image.version`, `source`), non-privileged
   ports (`>=1024`), and no `:latest` tag.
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

Used by `skywinone`.

- Builder: `cgr.dev/chainguard/wolfi-base` with OpenJDK 21 headless packages
  and `curl`, `unzip`, `gzip`, `coreutils`, `tzdata`, `ca-certificates-bundle`.
- Download and verify checksums (WAR SHA-256, Tomcat tarball SHA-512).
- Remove default Tomcat webapps/logs/work/temp; extract the WAR into
  `/opt/tomcat/webapps/skywinone/` (Micronaut requires an exploded directory),
  disable `unpackWARs` in `server.xml`, make `/opt/tomcat` immutable and
  logs/temp/work writable by app UID.
- Remove busybox/curl/gzip/unzip and apk metadata; run `FROM scratch` with
  `USER 10001:10001` and direct `java` entrypoint. Verify Java 21 and the
  exploded `WEB-INF` directory in the image test.

### 4.4 Upstream glibc binary on Wolfi rootfs (`authelia` pattern)

```dockerfile
# syntax=docker/dockerfile:1@sha256:...
FROM ghcr.io/authelia/authelia:<version>@sha256:... AS upstream
FROM cgr.dev/chainguard/wolfi-base:latest@sha256:... AS builder
USER root
RUN apk add --no-cache ca-certificates-bundle coreutils glibc tzdata
# create user/group matching chart UID/GID, /etc/nsswitch.conf, /etc/localtime,
# remove busybox and apk metadata

FROM scratch
ARG UPSTREAM_VERSION
LABEL org.opencontainers.image.version="${UPSTREAM_VERSION}" \
      org.opencontainers.image.source="https://github.com/linkopingsfallskarmsklubb/infrastructure"
ENV HOME=/tmp PATH=/app:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    SSL_CERT_DIR=/etc/ssl/certs TZ=UTC
WORKDIR /app
COPY --from=builder / /
COPY --from=upstream --chown=0:0 --chmod=0555 /app/authelia /app/authelia
USER 65532:65532
ENTRYPOINT ["/app/authelia"]
```

- Copy the full set of files the binary expects; check upstream `/app` and
  running processes for assets/config templates.
- Verify dynamic loader compatibility by running the binary version in the
  final image (test uses `--entrypoint /app/authelia` and also `--entrypoint
  authelia` to prove PATH lookup works for the chart command).
- Workflow extracts the upstream version from the pinned `FROM` line, passes
  `UPSTREAM_VERSION` build arg, and pushes under the upstream tag. GitHub
  release tags are timestamped and do not use GitVersion.

### 4.5 Upstream static binary on `scratch` (`lldap` / `external-secrets` patterns)

- `FROM docker.io/lldap/lldap:<tag>@sha256:... AS upstream`.
- Runtime stage is `FROM scratch`, copies the static-pie `/app/lldap`, config
  template, and **`/app/app` front-end assets**; copies minimal passwd/group,
  CA certs, timezone files from a minimal Wolfi builder; sets `USER 1000:1000`,
  `WORKDIR /app`, `HOME=/tmp`, `ENTRYPOINT ["/app/lldap"]`.
- Tools stage (`target: tools`) is a small Wolfi rootfs with
  `bash`, `bash-binsh`, `curl`, `jq`, `wget`, `coreutils`, `findutils`, `grep`,
  `sed`, `gawk`, and the config template. It is used for the chart's
  `fix-permissions` initContainer and `lldap-bootstrap` Job.
- Workflow pushes both `lldap:<upstream-tag>` and `lldaptools:<upstream-tag>`.
  Chart values have `image:` and `toolsImage:` blocks pinned by digest; both
  chart templates use `required "toolsImage.digest is required"`.
- Image test must verify shell-free runtime AND asset presence
  (`/app/app/index.html`), plus helper tools/template existence.
- Chart bootstrap/init scripts must use the LLDAP endpoints that actually
  exist in the pinned version: health is `/health` (not `/api/health`).
  When Job specs change, ensure Argo can replace immutable Jobs
  (`argocd.argoproj.io/sync-options: Force=true`).

For a single-binary static Go operator such as `external-secrets`, the same
`scratch` pattern applies without a helper image: copy `/usr/bin/external-secrets`
plus CA certs, `tzdata`, and a `1777` `/tmp` from a minimal Wolfi builder, set
`USER 1000:1000`, and use `--help` in the image test. Check the upstream Helm
chart for **multiple image fields** — external-secrets 3.0 uses
`image`, `webhook.image`, and `certController.image` — and override all of them
to the same pinned GAR digest (see `charts/external-secrets/values.yaml`).

### 4.6 Rebased database binaries (`postgres`, `mysql`)

Keep the existing major/minor version and on-disk format; only replace the OS
runtime.

**PostgreSQL (`17.10`)**
- `FROM docker.io/library/postgres:17.10-alpine3.22@sha256:... AS upstream`.
- Wolfi builder: install `postgresql-17`, `postgresql-17-client`,
  `postgresql-17-contrib`, `bash`, `bash-binsh`, `coreutils`, `findutils`,
  `grep`, `gzip`, `procps`, `sed`, `tzdata`, `glibc-locale-en`, `ca-certificates-bundle`,
  `gawk`, `xz`, `zstd`.
- Copy upstream `docker-entrypoint.sh`; compile nothing new.
- Create `postgres` UID/GID `70`, `/var/lib/postgresql/data` (`0700`),
  `/var/run/postgresql`, `PGDATA`, `LANG=en_US.utf8`, `TZ=UTC`.
- Final `FROM scratch` copying builder `/`; `USER 70:70`;
  `ENTRYPOINT ["docker-entrypoint.sh"]`, `CMD ["postgres"]`.
- Test fresh entrypoint init on read-only rootfs, check `17.10|en_US.utf8`, and
  test starting data initialized by the previous Alpine image before rollout.

**MySQL (`8.0.46`)**
- `FROM docker.io/library/mysql:8.0.46@sha256:... AS upstream`.
- Wolfi builder installs the runtime libraries required by `mysqld`, clients,
  plugins and private libs: `bash`, `bash-binsh`, `coreutils`, `findutils`,
  `gawk`, `grep`, `sed`, `gzip`, `bzip2`, `xz`, `zstd`, `libaio`, `libgcc`,
  `libssl3`, `libstdc++`, `ncurses`, `openssl`, `tzdata`, `krb5-libs`,
  `cyrus-sasl-mit-libs`, `libselinux`, `libudev`, `libtirpc`,
  `libpcre2-8-0`, `libcom_err`, `keyutils-libs`, `libxcrypt2`, and other
  dependencies verified via loader.
- Copy `/usr/sbin/mysqld`, `/usr/bin/{mysql,mysqladmin,mysqldump,mysql_tzinfo_to_sql}`,
  `/usr/lib64/mysql` (plugins/private libs) to `/usr/lib/mysql`, `/usr/share/mysql-8.0`,
  `/etc/my.cnf`, and upstream `docker-entrypoint.sh`.
- Create `mysql` UID/GID `999`, data/run/mysql-files/log directories,
  `/var/lib/mysql-files` (`0750`), `/etc/mysql/conf.d`; final `USER 999:999`.
- Test real entrypoint fresh init and queries on read-only rootfs; test starting
  a data directory initialized by the official MySQL 8.0.46 image.
- Verify every binary and plugin resolves libraries using
  `LD_TRACE_LOADED_OBJECTS=1` (not `ldd`, which is absent in Wolfi runtime).
- MySQL 8.0 is EOL upstream; a MySQL 9.x upgrade is a separate migration
  project. PostgreSQL 17 → 19 is similarly deferred.

## 5. Workflow Pattern

Per-app workflow `.github/workflows/<app>.yml`:

- Triggers on pushes to `main`, PRs and `workflow_dispatch` for
  `apps/<app>/**` and the workflow file; uses a `concurrency` group.
- `image-check` (pull requests and every run): build with Buildx
  (`load: true`, `push: false`), run `scripts/image-tests/run.sh`.
- `build-and-release` (not PRs): authenticate to GCP with `GCP_SA_KEY`,
  configure Docker for GAR, build/push with `platforms: linux/amd64`,
  `sbom: true`, `provenance: true`, then create GitHub release.
- **Internal apps**: GitVersion (`gittools/actions@v5.0.0`, `versionSpec:
  "7.0.x"`, `configFilePath: apps/<app>/GitVersion.yml`) supplies image tag
  and release tag/name.
- **Wrapper apps**: no GitVersion. A step extracts the upstream version from
  the Dockerfile `FROM` line (e.g. `4.39.28`, `v0.6.4`, `17.10-wolfi`,
  `8.0.46-wolfi`), passes `UPSTREAM_VERSION` build arg, pushes that image tag,
  and creates release tag/name `<app>/<upstream-tag>-<YYYYMMDDHHMMSS>` (UTC).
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
# Build + test every new/changed image locally with rootless podman
podman build --platform linux/amd64 -t <app>:test apps/<app>
bash apps/<app>/scripts/image-tests/run.sh <app>:test

# Wrapper image builds need the upstream label arg; LLDAP has two targets
podman build --platform linux/amd64 --build-arg UPSTREAM_VERSION=<tag> -t <app>:test apps/<app>
podman build --platform linux/amd64 --build-arg UPSTREAM_VERSION=v0.6.4 --target runtime -t lldap:test apps/lldap
podman build --platform linux/amd64 --build-arg UPSTREAM_VERSION=v0.6.4 --target tools -t lldap-tools:test apps/lldap
bash apps/lldap/scripts/image-tests/run.sh lldap:test lldap-tools:test

# Helm render and Renovate regex sanity checks
helm template <name> charts/<name>
```

Additional checks:

- DB images: test fresh entrypoint init on `--read-only` rootfs with tmpfs
  `/tmp`, `/var/run/...`, `/var/lib/...`, plus start existing data initialized
  by the previous image.
- Wrapper binaries: verify shared libraries via loader and test version output.
- Shell-free runtimes: assert `/bin/sh` does not exist and required assets
  exist.
- Wrap-up: update `docs/wolfi-images.md`; after merge confirm GAR tag/digest,
  update charts and verify Renovate detects the dependency.

## 8. Common Pitfalls

- **Missing assets:** copying only the binary from an upstream image can omit
  static frontend files, templates or plugins (`lldap` `/app/app`). Compare the
  complete application directory and test assets.
- **Wrong health endpoint:** chart probes/bootstrap scripts can drift from the
  upstream version (`/api/health` vs `/health`).
- **Busybox removal:** `apk del busybox` may refuse because `wolfi-base`
  depends on it; remove the binary/symlinks explicitly when building
  shell-free images.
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
