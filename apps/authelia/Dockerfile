# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
FROM ghcr.io/authelia/authelia:4.39.28@sha256:bd97cff4fcbf715b5ff1f9ae286afbe6033afce385302520b0368122d43a6f54 AS upstream

FROM cgr.dev/chainguard/wolfi-base:latest@sha256:2784fca8e78c1f0625487a63bc01b0c86c5fe66c1f3f67ed6bbed48aa6f16200 AS builder

USER root

RUN apk add --no-cache \
      ca-certificates-bundle \
      coreutils \
      glibc \
      tzdata \
    && rm -rf /var/cache/apk/*

RUN set -eux; \
    mkdir -p /app /config/assets /secrets /tmp; \
    echo 'authelia:x:65532:65532:Authelia:/tmp:/sbin/nologin' >> /etc/passwd; \
    echo 'authelia:x:65532:' >> /etc/group; \
    printf 'hosts: files dns\n' > /etc/nsswitch.conf; \
    cp /usr/share/zoneinfo/UTC /etc/localtime; \
    echo UTC > /etc/timezone; \
    chown -R 65532:65532 /config; \
    chmod 0755 /config /config/assets; \
    rm -f /bin/busybox /usr/bin/busybox /bin/sh; \
    rm -rf /var/cache/apk /etc/apk /lib/apk /usr/share/apk /sbin/apk /usr/bin/apk

FROM scratch

ARG UPSTREAM_VERSION
LABEL org.opencontainers.image.version="${UPSTREAM_VERSION}" \
      org.opencontainers.image.source="https://github.com/linkopingsfallskarmsklubb/infrastructure"

ENV HOME=/tmp \
    PATH=/app:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    SSL_CERT_DIR=/etc/ssl/certs \
    TZ=UTC \
    X_AUTHELIA_CONFIG=/config/configuration.yml

WORKDIR /app

COPY --from=builder / /
COPY --from=upstream --chown=0:0 --chmod=0555 /app/authelia /app/authelia
COPY --from=upstream --chown=0:0 /app/LICENSE /app/LICENSE

USER 65532:65532
EXPOSE 9091
ENTRYPOINT ["/app/authelia"]
