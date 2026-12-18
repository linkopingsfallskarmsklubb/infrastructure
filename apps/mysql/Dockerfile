# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
FROM docker.io/library/mysql:8.0.46@sha256:7dcddc01f13bab2f15cde676d44d01f61fc9f99fe7785e86196dfc07d358ae2b AS upstream

FROM cgr.dev/chainguard/wolfi-base:latest@sha256:a3d83c66a74e1b56efd55040a69a92e1f7b6d23176636e404379be291b7902f2 AS builder

USER root

RUN apk add --no-cache \
      bash \
      bash-binsh \
      bzip2 \
      ca-certificates-bundle \
      coreutils \
      cyrus-sasl-mit-libs \
      findutils \
      gawk \
      grep \
      gzip \
      keyutils-libs \
      krb5-libs \
      libaio \
      libcom_err \
      libgcc \
      libpcre2-8-0 \
      libselinux \
      libssl3 \
      libstdc++ \
      libtirpc \
      libudev \
      libxcrypt2 \
      ncurses \
      openssl \
      sed \
      tzdata \
      xz \
      zstd \
    && rm -rf /var/cache/apk/*

COPY --from=upstream /usr/sbin/mysqld /usr/sbin/mysqld
COPY --from=upstream /usr/bin/mysql /usr/bin/mysql
COPY --from=upstream /usr/bin/mysqladmin /usr/bin/mysqladmin
COPY --from=upstream /usr/bin/mysqldump /usr/bin/mysqldump
COPY --from=upstream /usr/bin/mysql_tzinfo_to_sql /usr/bin/mysql_tzinfo_to_sql
COPY --from=upstream /usr/lib64/mysql /usr/lib/mysql
COPY --from=upstream /usr/share/mysql-8.0 /usr/share/mysql-8.0
COPY --from=upstream /etc/my.cnf /etc/my.cnf
COPY --from=upstream /usr/local/bin/docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh

RUN set -eux; \
    mkdir -p /var/lib/mysql /var/lib/mysql-files /var/run/mysqld /var/log /docker-entrypoint-initdb.d /etc/mysql/conf.d /usr/local/bin /tmp; \
    echo 'mysql:x:999:999:MySQL:/var/lib/mysql:/bin/bash' >> /etc/passwd; \
    echo 'mysql:x:999:' >> /etc/group; \
    printf 'hosts: files dns\n' > /etc/nsswitch.conf; \
    chown 999:999 /var/lib/mysql /var/lib/mysql-files /var/run/mysqld; \
    chmod 0755 /var/lib/mysql /var/run/mysqld; \
    chmod 0750 /var/lib/mysql-files; \
    chmod 1777 /tmp; \
    touch /var/log/mysqld.log; \
    chown 999:999 /var/log/mysqld.log; \
    chmod 0640 /var/log/mysqld.log; \
    chmod 0555 /usr/sbin/mysqld /usr/bin/mysql /usr/bin/mysqladmin /usr/bin/mysqldump /usr/bin/mysql_tzinfo_to_sql /usr/local/bin/docker-entrypoint.sh; \
    cp /usr/share/zoneinfo/UTC /etc/localtime; \
    echo UTC > /etc/timezone; \
    rm -f /bin/busybox /usr/bin/busybox; \
    find / -xdev -lname '*busybox*' -delete; \
    rm -rf /var/cache/apk /etc/apk /lib/apk /usr/share/apk /sbin/apk /usr/bin/apk

FROM scratch

ARG UPSTREAM_VERSION
LABEL org.opencontainers.image.version="${UPSTREAM_VERSION}" \
      org.opencontainers.image.source="https://github.com/linkopingsfallskarmsklubb/infrastructure"

ENV HOME=/var/lib/mysql \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    MYSQL_MAJOR=8.0 \
    MYSQL_VERSION=8.0.46-1.el9 \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    SSL_CERT_DIR=/etc/ssl/certs \
    TZ=UTC

WORKDIR /

COPY --from=builder / /

VOLUME ["/var/lib/mysql"]
EXPOSE 3306 33060
USER 999:999
ENTRYPOINT ["docker-entrypoint.sh"]
CMD ["mysqld"]
