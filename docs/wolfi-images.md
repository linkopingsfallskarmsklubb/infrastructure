# Wolfi / hardened application images

First-party application and database images are built in this repository from
Chainguard Wolfi bases and published to Google Artifact Registry under
`europe-west1-docker.pkg.dev/bitnami-ch3rudc/docker`. Deployments consume images
by digest (`repository@sha256:...`); tags are informational only.

For repository rules and agent guidance see [`AGENTS.md`](../AGENTS.md). For
step-by-step recipes on choosing and building a runtime see
[`docs/packaging-applications.md`](./packaging-applications.md).

## Images

| Image | Source | Runtime | Notes |
|---|---|---|---|
| `insidan-api` | `linkopingsfallskarmsklubb/insidan-api` | `scratch`, static musl | Shell-free |
| `insidan-web` | `linkopingsfallskarmsklubb/insidan-web` | Wolfi `nodejs-26` rootfs | Shell-free |
| `ellen` | `apps/ellen` | Chainguard Python (Wolfi) | Shell-free |
| `weather` | `apps/weather` | Chainguard Python (Wolfi) | Includes Python `tzdata` for `ZoneInfo` |
| `skywinone` | `apps/skywinone` | Wolfi OpenJDK 21 + Tomcat 10 | Exploded WAR, shell-free |
| `db-tools` | `apps/db-tools` | Wolfi rootfs | PostgreSQL 17 client + MySQL 8.0 client binaries |
| `adsb-state-events` | `linkopingsfallskarmsklubb/adsb-state-events` | `scratch`, static musl | Shell-free |
| `authelia` | `apps/authelia` | Wolfi glibc rootfs | Upstream binary copied from pinned image, shell-free |
| `lldap` | `apps/lldap` | `scratch` | Upstream static-pie binary + `/app/app` front-end assets, shell-free |
| `lldaptools` | `apps/lldap` | Wolfi rootfs | Helper image for the chart's init container and bootstrap Job |
| `postgres` | `apps/postgres` | Wolfi rootfs | PostgreSQL 17.10, UID 70, `en_US.utf8` locale |
| `mysql` | `apps/mysql` | Wolfi rootfs | MySQL 8.0.46 server/client binaries on Wolfi runtime libraries, UID 999 |

All images in this table are built and pushed by per-app workflows in
`.github/workflows/` with SBOM and provenance enabled. Renovate tracks image
digests (via `renovate.json` custom managers for chart values) and upstream
base-image digests in Dockerfiles.

## Packaging guide

See [`docs/packaging-applications.md`](./packaging-applications.md) for the
runtime decision matrix and recipes for:

- static Rust/Go binaries on `scratch`;
- Python `uv` apps on Chainguard Python;
- Java/Tomcat exploded WAR images;
- rebased upstream glibc and static binaries on Wolfi/`scratch`;
- helper images for chart init/bootstrap tooling;
- PostgreSQL/MySQL binary rebases and compatibility tests.

## Image tags

- Internal apps use their GitVersion release version as the image tag
  (`insidan-web:4.9.2`, `weather:0.5.11`, `adsbstateevents:0.4.x`, etc.).
- Rebased wrapper images use the **upstream application version** as the image
  tag (`authelia:4.39.28`, `lldap:v0.6.4`, `postgres:17.10-wolfi`,
  `mysql:8.0.46-wolfi`). Rebuilds of the same upstream version keep the tag and
  produce a new digest, which is the actual deployed identity; Renovate updates
  the chart digest pinned for that tag. The `org.opencontainers.image.version`
  label records the upstream version.
- Wrapper workflows do not use GitVersion. Their GitHub releases use the tag
  and title `<app>/<upstream-tag>-<YYYYMMDDHHMMSS>` and
  `<app> <upstream-tag>-<YYYYMMDDHHMMSS>` (UTC build timestamp), e.g.
  `authelia/4.39.28-20261218144100`. These release tags are immutable build
  history; container image tags remain the upstream versions above.

## Intentional exceptions

These images are not rebased onto Wolfi:

- **ADS-B Ultrafeeder** (`ghcr.io/sdr-enthusiasts/docker-adsb-ultrafeeder`):
  requires privileged RTL-SDR USB access and ships an upstream s6/readsb/dump1090/nginx
  stack that is not practical to rebase.
- **Argo CD platform** (`quay.io/argoproj/argocd`, Dex, Redis): deployed and
  versioned by the upstream `argo-cd` Helm chart. Chart updates are tracked by
  Renovate. Redis can be swapped for a pinned hardened image separately if desired.
- **External Secrets operator** (`oci.external-secrets.io/external-secrets/external-secrets`):
  upstream cluster operator, version-tracked upstream rather than built here.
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
