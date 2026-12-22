# Wolfi / hardened application images

First-party application and database images are built in this repository from
Chainguard Wolfi packages and published to Google Artifact Registry under
`europe-west1-docker.pkg.dev/bitnami-ch3rudc/docker`. Deployments consume images
by digest (`repository@sha256:...`); tags are informational only.

Images marked `apko` are assembled from Wolfi packages with `apko`;
`apko+melange` additionally package pinned upstream artifacts with `melange`;
images marked `Dockerfile` still use multi-stage Docker builds. All paths run
the same per-app image tests.

For step-by-step recipes on choosing and building a runtime see
[`docs/packaging-applications.md`](./packaging-applications.md).

## Images

| Image | Source | Build | Runtime | Notes |
|---|---|---|---|---|
| `insidan-api` | `linkopingsfallskarmsklubb/insidan-api` | Dockerfile | `scratch`, static musl | Shell-free |
| `insidan-web` | `linkopingsfallskarmsklubb/insidan-web` | Dockerfile | Wolfi `nodejs-26` rootfs | Shell-free |
| `ellen` | `apps/ellen` | Dockerfile | Chainguard Python (Wolfi) | Shell-free |
| `weather` | `apps/weather` | Dockerfile | Chainguard Python (Wolfi) | Includes Python `tzdata` for `ZoneInfo` |
| `skywinone` | `apps/skywinone` | apko+melange | Wolfi OpenJDK 21 + Tomcat 10 | Pinned Tomcat/WAR downloads with checksums, exploded WAR, shell-free |
| `external-secrets` | `apps/external-secrets` | apko+melange | Minimal Wolfi/static Go | Upstream binary packaged from pinned image, shell-free |
| `argocd` | `apps/argocd` | apko+melange | Wolfi glibc rootfs | Argo CD + bundled Helm/Kustomize/git-lfs, UID 999, shell/git retained for repo-server, intended for Argo CD/Dex |
| `db-tools` | `apps/db-tools` | apko+melange | Wolfi rootfs | PostgreSQL 17 client + MySQL 8.0 client binaries + scripts |
| `adsb-state-events` | `linkopingsfallskarmsklubb/adsb-state-events` | Dockerfile | `scratch`, static musl | Shell-free |
| `authelia` | `apps/authelia` | apko+melange | Wolfi glibc rootfs | Upstream binary packaged from pinned image, shell-free |
| `lldap` | `apps/lldap` | apko+melange | Minimal Wolfi/static-pie | Upstream binary + `/app/app` front-end assets, shell-free |
| `lldaptools` | `apps/lldap` | apko | Wolfi rootfs | Helper image for the chart's init container and bootstrap Job |
| `postgres` | `apps/postgres` | apko+melange | Wolfi rootfs | PostgreSQL 17.10, UID 70, `en_US.utf8` locale |
| `mysql` | `apps/mysql` | apko+melange | Wolfi rootfs | MySQL 8.0.46 server/client binaries on Wolfi runtime libraries, UID 999 |
| `valkey` | `apps/valkey` | apko | Wolfi rootfs | Valkey 9.0.4 cache image for Argo CD, UID 999, shell-free |

All images in this table are built and pushed by per-app workflows in
`.github/workflows/` with SBOM generation and provenance attestations. Renovate
tracks image digests (via `renovate.json` custom managers for chart values and
`upstream_image` pins in `apps/*/melange.yaml`) and upstream base-image digests
in remaining Dockerfiles. Wolfi package versions pinned in `apko.yaml` (e.g.
`valkey`) and `skywinone` Tomcat/WAR versions are updated manually.

## apko / melange builds

Migrated images (`authelia`, `external-secrets`, `lldap`/`lldaptools`,
`postgres`, `mysql`, `db-tools`, `skywinone`, `valkey`, `argocd`) use:

- `apps/<app>/melange.yaml` (when needed): builds a local package that fetches
  pinned upstream files from an OCI image by digest (`crane export`) or pinned
  HTTP artifacts with checksums (`fetch`, e.g. Tomcat/WAR for skywinone), plus
  any subpackages (e.g. `lldap-config`). Pure-Wolfi apko images such as
  `valkey` omit `melange.yaml` and set `build_melange: false` in their caller.
- `apps/<app>/apko.yaml` (and `apko-tools.yaml` for LLDAP): declares packages,
  accounts, paths/permissions, environment, entrypoint/cmd, and annotations.
- `.github/workflows/apko-images.yml` is a reusable workflow (`workflow_call`)
  shared by thin per-app caller workflows; it uses official
  `chainguard-dev/actions/melange-build` and
  `chainguard-images/actions/apko-build` / `apko-publish` actions, with
  `MELANGE_VERSION` and `APKO_IMAGE` (SDK image digest) pinned in its `env`
  and tracked by Renovate alongside action refs.

For apko+melange images, `melange` produces a local signed APK repository for
each workflow run and `apko` consumes it together with the Wolfi repository.
Pure apko images consume the Wolfi repository directly. No `apk add` shell
steps or manual cache/shell cleanup are required. Image SBOMs are emitted by
`apko`, uploaded as workflow artifacts, and attested to the published image;
per-package SBOMs are also stored in `/var/lib/db/sbom` inside the image.

Remaining images (`ellen`, `weather`) and images in separate repositories
keep Dockerfiles. They use pinned Chainguard Python/Node images or Rust build
stages where apko/melange would not simplify the build.

## Packaging guide

See [`docs/packaging-applications.md`](./packaging-applications.md) for the
runtime decision matrix and recipes for:

- static Rust/Go binaries on minimal/`scratch` runtimes;
- apko and apko + melange images (Wolfi packages, plus pinned upstream files or release downloads packaged as APKs);
- Python `uv` apps on Chainguard Python;
- Java/Tomcat exploded WAR images;
- helper images for chart init/bootstrap tooling;
- PostgreSQL/MySQL binary rebases and compatibility tests.

## Image tags

- Internal apps use their GitVersion release version as the image tag
  (`insidan-web:4.9.2`, `weather:0.5.11`, `dbtools:1.2.5`, etc.).
- `skywinone` combines the supplier version from `apps/skywinone/melange.yaml`
  (`package.version`, currently `26.3.0`) with its GitVersion release version
  (`26.3.0-0.2.0`).
- Rebased wrapper images use the **upstream application version** as the image
  tag (`authelia:4.39.28`, `lldap:v0.6.4`, `postgres:17.10-wolfi`,
  `mysql:8.0.46-wolfi`, `argocd:v<upstream>-wolfi`). Rebuilds of the same upstream
  version keep the tag and produce a new digest, which is the actual deployed
  identity; Renovate updates the chart digest pinned for that tag. The
  `org.opencontainers.image.version` label records the upstream version.
- Upstream wrapper workflows (`authelia`, `external-secrets`, `lldap`,
  `postgres`, `mysql`, `argocd`) do not use GitVersion. Their GitHub releases
  use the tag and title `<app>/<upstream-tag>-<YYYYMMDDHHMMSS>` and
  `<app> <upstream-tag>-<YYYYMMDDHHMMSS>` (UTC build timestamp), e.g.
  `authelia/4.39.28-20261218144100`. These release tags are immutable build
  history; container image tags remain the upstream versions above.
  `valkey` uses the static Wolfi package tag `9.0.4-wolfi` and the same
  timestamped release format. `db-tools` and `skywinone` releases use
  `<app>/<image-tag>` and `<app> <image-tag>`.

## Intentional exceptions

These images are not rebased onto Wolfi:

- **ADS-B Ultrafeeder** (`ghcr.io/sdr-enthusiasts/docker-adsb-ultrafeeder`):
  requires privileged RTL-SDR USB access and ships an upstream s6/readsb/dump1090/nginx
  stack that is not practical to rebase.
- **Argo CD platform** (`argo-cd` Helm chart): chart/config structure is
  upstream-managed and tracked by Renovate. The ephemeral cache uses the local
  `valkey` image; the Argo CD/Dex application image is built locally as
  `argocd` (chart wiring follows).
- **k3s cluster infrastructure** (Traefik, CoreDNS, local-path-provisioner,
  metrics-server, svclb): managed by k3s itself.

Utility images:

- The `busybox` init container in the `mysql` and `postgres` charts is a tiny
  digest-pinned helper used only to `chown` the PVC before the database starts.
- CI service containers (for example `postgres:17` in the weather workflow) are
  test-only and not deployed.
- The ADSB simulator image in `charts/adsb-state-events` already uses the
  Chainguard Python (Wolfi) image.

## Database version notes

- PostgreSQL stays on **17.10**. The Wolfi image runs the same major/minor
  version as the previous Alpine image, so existing data directories are
  compatible. The 17 → 19 migration remains a separate dump/restore project and
  is suppressed in Renovate until then.
- MySQL stays on **8.0.46** (same upstream server/client binaries, rebased onto
  Wolfi runtime libraries), avoiding a data-format upgrade. MySQL 8.0 is past
  upstream end-of-life; a future MySQL 9.x upgrade and `db-tools` client update
  should be planned separately.
