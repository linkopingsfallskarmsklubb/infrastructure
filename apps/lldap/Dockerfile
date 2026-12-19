# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
FROM docker.io/lldap/lldap:v0.6.4@sha256:e788c81d3533c9af927d0ec077103f36c298b542223366da965d39ad3af89703 AS upstream

FROM cgr.dev/chainguard/wolfi-base:latest@sha256:08fde33c72c0d405d41a7176291e445d12572ce9adc8fe494aa0be6e92f826a5 AS runtime-builder

USER root

RUN apk add --no-cache \
      ca-certificates-bundle \
      tzdata \
    && rm -rf /var/cache/apk/*

RUN set -eux; \
    mkdir -p /app /data /tmp; \
    chmod 1777 /tmp; \
    echo 'lldap:x:1000:1000:LLDAP:/data:/sbin/nologin' >> /etc/passwd; \
    echo 'lldap:x:1000:' >> /etc/group; \
    printf 'hosts: files dns\n' > /etc/nsswitch.conf; \
    cp /usr/share/zoneinfo/UTC /etc/localtime; \
    rm -rf /var/cache/apk

FROM cgr.dev/chainguard/wolfi-base:latest@sha256:08fde33c72c0d405d41a7176291e445d12572ce9adc8fe494aa0be6e92f826a5 AS tools-builder

USER root

RUN apk add --no-cache \
      bash \
      bash-binsh \
      ca-certificates-bundle \
      coreutils \
      curl \
      findutils \
      gawk \
      grep \
      jq \
      sed \
      wget \
    && rm -rf /var/cache/apk/*

RUN set -eux; \
    mkdir -p /app /data; \
    chmod 1777 /tmp; \
    echo 'lldap:x:1000:1000:LLDAP:/data:/bin/bash' >> /etc/passwd; \
    echo 'lldap:x:1000:' >> /etc/group; \
    printf 'hosts: files dns\n' > /etc/nsswitch.conf; \
    rm -f /bin/busybox /usr/bin/busybox; \
    find / -xdev -lname '*busybox*' -delete; \
    rm -rf /var/cache/apk /etc/apk /lib/apk /usr/share/apk /sbin/apk /usr/bin/apk

FROM scratch AS tools

ARG UPSTREAM_VERSION
LABEL org.opencontainers.image.version="${UPSTREAM_VERSION}" \
      org.opencontainers.image.source="https://github.com/linkopingsfallskarmsklubb/infrastructure"

ENV HOME=/tmp \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

WORKDIR /app

COPY --from=tools-builder / /
COPY --from=upstream --chown=0:0 --chmod=0444 /app/lldap_config.docker_template.toml /app/lldap_config.docker_template.toml

USER 1000:1000
CMD ["/bin/bash"]

FROM scratch AS runtime

ARG UPSTREAM_VERSION
LABEL org.opencontainers.image.version="${UPSTREAM_VERSION}" \
      org.opencontainers.image.source="https://github.com/linkopingsfallskarmsklubb/infrastructure"

ENV HOME=/tmp \
    PATH=/app:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    SSL_CERT_DIR=/etc/ssl/certs \
    TZ=UTC

WORKDIR /app

COPY --from=runtime-builder /etc/passwd /etc/passwd
COPY --from=runtime-builder /etc/group /etc/group
COPY --from=runtime-builder /etc/nsswitch.conf /etc/nsswitch.conf
COPY --from=runtime-builder /etc/localtime /etc/localtime
COPY --from=runtime-builder /etc/ssl/certs /etc/ssl/certs
COPY --from=runtime-builder /usr/share/zoneinfo /usr/share/zoneinfo
COPY --from=upstream --chown=0:0 --chmod=0555 /app/lldap /app/lldap
COPY --from=upstream --chown=0:0 --chmod=0444 /app/lldap_config.docker_template.toml /app/lldap_config.docker_template.toml
COPY --from=upstream --chown=0:0 /app/app /app/app

USER 1000:1000
EXPOSE 17170 3890
ENTRYPOINT ["/app/lldap"]
CMD ["run", "--config-file", "/data/lldap_config.toml"]
