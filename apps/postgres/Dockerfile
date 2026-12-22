# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
FROM docker.io/library/postgres:17.10-alpine3.22@sha256:b02d9b5bcf608c2719da32cdabee274a33841202487fd5dc9b065b63f886753f AS upstream

FROM cgr.dev/chainguard/wolfi-base:latest@sha256:2784fca8e78c1f0625487a63bc01b0c86c5fe66c1f3f67ed6bbed48aa6f16200 AS builder

USER root

RUN apk add --no-cache \
      bash \
      bash-binsh \
      ca-certificates-bundle \
      coreutils \
      findutils \
      gawk \
      glibc-locale-en \
      grep \
      gzip \
      postgresql-17 \
      postgresql-17-client \
      postgresql-17-contrib \
      procps \
      sed \
      tzdata \
      xz \
      zstd \
    && rm -rf /var/cache/apk/*

COPY --from=upstream /usr/local/bin/docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh

RUN set -eux; \
    mkdir -p /var/lib/postgresql/data /var/run/postgresql /docker-entrypoint-initdb.d /tmp; \
    echo 'postgres:x:70:70:PostgreSQL:/var/lib/postgresql:/bin/bash' >> /etc/passwd; \
    echo 'postgres:x:70:' >> /etc/group; \
    printf 'hosts: files dns\n' > /etc/nsswitch.conf; \
    chown 70:70 /var/lib/postgresql /var/lib/postgresql/data /var/run/postgresql; \
    chmod 0700 /var/lib/postgresql/data; \
    chmod 0775 /var/run/postgresql; \
    chmod 1777 /tmp; \
    chmod 0555 /usr/local/bin/docker-entrypoint.sh; \
    cp /usr/share/zoneinfo/UTC /etc/localtime; \
    echo UTC > /etc/timezone; \
    rm -f /bin/busybox /usr/bin/busybox; \
    find / -xdev -lname '*busybox*' -delete; \
    rm -rf /var/cache/apk /etc/apk /lib/apk /usr/share/apk /sbin/apk /usr/bin/apk

FROM scratch

ARG UPSTREAM_VERSION
LABEL org.opencontainers.image.version="${UPSTREAM_VERSION}" \
      org.opencontainers.image.source="https://github.com/linkopingsfallskarmsklubb/infrastructure"

ENV HOME=/var/lib/postgresql \
    LANG=en_US.utf8 \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    PG_MAJOR=17 \
    PG_VERSION=17.10 \
    PGDATA=/var/lib/postgresql/data \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    SSL_CERT_DIR=/etc/ssl/certs \
    TZ=UTC

WORKDIR /

COPY --from=builder / /

VOLUME ["/var/lib/postgresql/data"]
EXPOSE 5432
USER 70:70
ENTRYPOINT ["docker-entrypoint.sh"]
CMD ["postgres"]
