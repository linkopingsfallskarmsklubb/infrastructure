# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
FROM docker.io/library/mysql:8.0.46@sha256:7dcddc01f13bab2f15cde676d44d01f61fc9f99fe7785e86196dfc07d358ae2b AS mysql_source

FROM cgr.dev/chainguard/wolfi-base:latest@sha256:2784fca8e78c1f0625487a63bc01b0c86c5fe66c1f3f67ed6bbed48aa6f16200 AS builder

USER root

RUN apk add --no-cache \
      bash \
      bash-binsh \
      ca-certificates-bundle \
      coreutils \
      findutils \
      google-cloud-sdk \
      grep \
      libssl3 \
      libstdc++ \
      libgcc \
      postgresql-17-client \
      procps \
      sed \
      tzdata \
      zlib \
    && rm -rf /var/cache/apk/*

# Reuse the MySQL 8.0 client binaries so mysqldump matches the 8.0 server.
COPY --from=mysql_source /usr/bin/mysql /opt/mysql/bin/mysql
COPY --from=mysql_source /usr/bin/mysqldump /opt/mysql/bin/mysqldump
COPY --from=mysql_source /lib64/libncurses.so.6 /opt/mysql/lib/libncurses.so.6
COPY --from=mysql_source /lib64/libtinfo.so.6 /opt/mysql/lib/libtinfo.so.6

RUN mkdir -p /usr/local/bin \
    && printf '%s\n' \
      '#!/bin/sh' \
      'export LD_LIBRARY_PATH=/opt/mysql/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}' \
      'exec /opt/mysql/bin/mysql "$@"' \
      > /usr/local/bin/mysql \
    && printf '%s\n' \
      '#!/bin/sh' \
      'export LD_LIBRARY_PATH=/opt/mysql/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}' \
      'exec /opt/mysql/bin/mysqldump "$@"' \
      > /usr/local/bin/mysqldump \
    && chmod 0555 /usr/local/bin/mysql /usr/local/bin/mysqldump /opt/mysql/bin/mysql /opt/mysql/bin/mysqldump

COPY scripts/ /usr/src/scripts/

RUN chown -R root:root /usr/src/scripts /opt/mysql \
    && chmod -R a-w /opt/mysql \
    && chmod 0555 /usr/src/scripts/*.sh \
    && echo 'appuser:x:10001:10001:appuser:/tmp:/bin/bash' >> /etc/passwd \
    && echo 'appuser:x:10001:' >> /etc/group \
    && mkdir -p /work \
    && chown 10001:10001 /work \
    && chmod 0755 /work \
    && apk del busybox \
    && rm -rf /var/cache/apk /etc/apk /lib/apk /usr/share/apk /sbin/apk /usr/bin/apk

FROM scratch

COPY --from=builder / /

ENV HOME=/tmp \
    CLOUDSDK_CONFIG=/tmp/gcloud \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

WORKDIR /work
USER 10001:10001
CMD ["/bin/bash"]
