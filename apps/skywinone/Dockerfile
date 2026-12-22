# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
FROM cgr.dev/chainguard/wolfi-base:latest@sha256:2784fca8e78c1f0625487a63bc01b0c86c5fe66c1f3f67ed6bbed48aa6f16200 AS builder

USER root

ARG TOMCAT_VERSION=10.1.63
ARG SKYWINONE_VERSION=26.3.0
ARG SKYWINONE_SHA256=4e69cff8f8f1a16f2c30d2036b8e0d11704f320a6baeaf8f7c964084c439c1dd

RUN apk add --no-cache \
      ca-certificates-bundle \
      coreutils \
      curl \
      gzip \
      openjdk-21-default-jvm-headless \
      openjdk-21-jre-headless \
      tzdata \
      unzip

RUN set -eux; \
    curl -fsSL -o /tmp/skywinone.war \
      "https://www.skywinner.se/skywin/_files/skywinone/${SKYWINONE_VERSION}/skywinone.war"; \
    echo "${SKYWINONE_SHA256}  /tmp/skywinone.war" | sha256sum -c -; \
    curl -fsSL -o /tmp/apache-tomcat-${TOMCAT_VERSION}.tar.gz \
      "https://archive.apache.org/dist/tomcat/tomcat-10/v${TOMCAT_VERSION}/bin/apache-tomcat-${TOMCAT_VERSION}.tar.gz"; \
    curl -fsSL -o /tmp/apache-tomcat-${TOMCAT_VERSION}.tar.gz.sha512 \
      "https://archive.apache.org/dist/tomcat/tomcat-10/v${TOMCAT_VERSION}/bin/apache-tomcat-${TOMCAT_VERSION}.tar.gz.sha512"; \
    expected_sha512="$(awk '{print $1}' /tmp/apache-tomcat-${TOMCAT_VERSION}.tar.gz.sha512)"; \
    echo "${expected_sha512}  /tmp/apache-tomcat-${TOMCAT_VERSION}.tar.gz" | sha512sum -c -; \
    mkdir -p /opt/tomcat; \
    tar -xzf /tmp/apache-tomcat-${TOMCAT_VERSION}.tar.gz --strip-components=1 -C /opt/tomcat; \
    rm -rf /opt/tomcat/webapps/* /opt/tomcat/logs/* /opt/tomcat/work/* /opt/tomcat/temp/*; \
    cp /tmp/skywinone.war /tmp/skywinone-copy.war; \
    mkdir -p /opt/tomcat/webapps/skywinone; \
    unzip -q /tmp/skywinone.war -d /opt/tomcat/webapps/skywinone; \
    rm -f /tmp/skywinone.war /tmp/skywinone-copy.war; \
    sed -i 's/unpackWARs="true"/unpackWARs="false"/' /opt/tomcat/conf/server.xml; \
    grep -q 'unpackWARs="false"' /opt/tomcat/conf/server.xml; \
    mkdir -p /opt/tomcat/conf/Catalina/localhost /opt/tomcat/logs /opt/tomcat/temp /opt/tomcat/work /var/log/skywin; \
    chown -R root:root /opt/tomcat; \
    chmod -R a+rX /opt/tomcat; \
    chmod -R a-w /opt/tomcat; \
    chown 10001:10001 /opt/tomcat/logs /opt/tomcat/temp /opt/tomcat/work /var/log/skywin; \
    chmod 0755 /opt/tomcat/logs /opt/tomcat/temp /opt/tomcat/work /var/log/skywin; \
    echo 'appuser:x:10001:10001:appuser:/tmp:/sbin/nologin' >> /etc/passwd; \
    echo 'appuser:x:10001:' >> /etc/group; \
    rm -rf /tmp/*; \
    apk del busybox curl gzip unzip; \
    rm -f /bin/busybox /bin/sh /usr/bin/busybox; \
    rm -rf /var/cache/apk /etc/apk /lib/apk /usr/share/apk /sbin/apk /usr/bin/apk

FROM scratch

ENV JAVA_HOME=/usr/lib/jvm/default-jvm \
    CATALINA_HOME=/opt/tomcat \
    CATALINA_BASE=/opt/tomcat \
    HOME=/tmp \
    LANG=C.UTF-8

WORKDIR /opt/tomcat

COPY --from=builder / /

USER 10001:10001
EXPOSE 8080

ENTRYPOINT [ \
  "/usr/bin/java", \
  "-XX:MaxRAMPercentage=75.0", \
  "-Djava.awt.headless=true", \
  "-Dfile.encoding=UTF-8", \
  "-Djava.util.logging.config.file=/opt/tomcat/conf/logging.properties", \
  "-Djava.util.logging.manager=org.apache.juli.ClassLoaderLogManager", \
  "-Djdk.tls.ephemeralDHKeySize=2048", \
  "-Djava.protocol.handler.pkgs=org.apache.catalina.webresources", \
  "-Dorg.apache.catalina.security.SecurityListener.UMASK=0027", \
  "-Dcatalina.base=/opt/tomcat", \
  "-Dcatalina.home=/opt/tomcat", \
  "-Djava.io.tmpdir=/opt/tomcat/temp", \
  "-classpath", "/opt/tomcat/bin/bootstrap.jar:/opt/tomcat/bin/tomcat-juli.jar", \
  "org.apache.catalina.startup.Bootstrap", \
  "start" \
]
