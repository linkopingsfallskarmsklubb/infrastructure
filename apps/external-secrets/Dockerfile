# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
FROM ghcr.io/external-secrets/external-secrets:v3.0.0@sha256:2400b8eb28f4e58ddfba772facbe46bb8cffd0dae3c8d66a75bfe8744d1c2069 AS upstream

FROM cgr.dev/chainguard/wolfi-base:latest@sha256:08fde33c72c0d405d41a7176291e445d12572ce9adc8fe494aa0be6e92f826a5 AS builder

USER root

RUN apk add --no-cache \
      ca-certificates-bundle \
      tzdata \
    && rm -rf /var/cache/apk/*

RUN set -eux; \
    mkdir -p /out/etc/ssl/certs /out/usr/share /out/tmp; \
    cp -L /etc/ssl/certs/ca-certificates.crt /out/etc/ssl/certs/ca-certificates.crt; \
    cp -a /usr/share/zoneinfo /out/usr/share/zoneinfo; \
    chmod 0444 /out/etc/ssl/certs/ca-certificates.crt; \
    chmod 1777 /out/tmp

FROM scratch

ARG UPSTREAM_VERSION
LABEL org.opencontainers.image.version="${UPSTREAM_VERSION}" \
      org.opencontainers.image.source="https://github.com/linkopingsfallskarmsklubb/infrastructure"

ENV HOME=/tmp \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    SSL_CERT_DIR=/etc/ssl/certs \
    TZ=UTC

COPY --from=builder --chown=0:0 /out/etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=builder --chown=0:0 /out/usr/share/zoneinfo /usr/share/zoneinfo
COPY --from=builder --chown=0:0 /out/tmp /tmp
COPY --from=upstream --chown=0:0 --chmod=0555 /usr/bin/external-secrets /usr/bin/external-secrets

USER 1000:1000
ENTRYPOINT ["/usr/bin/external-secrets"]
