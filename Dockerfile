FROM ubuntu:latest AS builder
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        curl \
        gnupg \
        software-properties-common \
        unzip \
        zip
ENV APP_DIR /opt/app
ENV SDKMAN_DIR="${APP_DIR}/.sdkman"
RUN curl -s "https://get.sdkman.io?ci=true&rcupdate=false" | bash
RUN bash -c "source $SDKMAN_DIR/bin/sdkman-init.sh && sdk install java 26-amzn"
ENV JAVA_HOME="$SDKMAN_DIR/candidates/java/current"
RUN bash -c "source $SDKMAN_DIR/bin/sdkman-init.sh && sdk install maven"
ENV PATH "${PATH}:$HOME/.local/bin:$HOME/.cargo/bin:${JAVA_HOME}/bin:${SDKMAN_DIR}/candidates/maven/current/bin:/usr/local/go/bin"
# app setup
WORKDIR "${APP_DIR}"
# dependency manifest first (rarely changes — cached unless pom.xml is touched)
COPY java_setup.sh pom.xml rules.xml ./
# pre-download all Maven dependencies (layer cached unless pom.xml changes)
RUN mvn --no-transfer-progress dependency:go-offline
# source code (changes most frequently — only invalidates compile, not download)
COPY src ./src/
# Docker does not inherit the runner's GITHUB_ACTIONS env; CI passes this build arg.
ARG GITHUB_ACTIONS
RUN "${APP_DIR}/java_setup.sh"

###############################################################################

# Common runtime base: Ubuntu + core tooling + the app user. No language
# runtimes are installed here; variant stages add only what they need.
FROM ubuntu:latest AS runtime-base
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        build-essential \
        cron \
        curl \
        gnupg \
        jq \
        less \
        locales \
        lsof \
        netcat-openbsd \
        procps \
        software-properties-common \
        supervisor \
        unzip \
        zip \
    && rm -rf /var/lib/apt/lists/*
# generate correct locales
ARG LANG
ARG LANGUAGE
RUN locale-gen ${LANGUAGE} \
    && locale-gen ${LANG} \
    && update-locale \
    && locale -a
# environment
ENV USER app
ENV HOME /home/app
ENV APP_DIR /opt/app
# production base image: uv installs main dependencies only (ignore default dependency groups)
ENV UV_NO_DEFAULT_GROUPS=1
ENV SDKMAN_DIR="${APP_DIR}/.sdkman"
ENV JAVA_HOME="${SDKMAN_DIR}/candidates/java/current"
ENV PATH "${PATH}:${HOME}/.local/bin:${HOME}/.cargo/bin:${JAVA_HOME}/bin:${SDKMAN_DIR}/candidates/maven/current/bin:/usr/local/go/bin"
# create no-password run-as user
RUN groupadd -f -r -g 999 app
# create run-as user
RUN useradd -r -u 999 -g 999 app
# user permissions
RUN adduser app audio
RUN adduser app video
# cron
RUN chmod u+s /usr/sbin/cron
# used by pip, awscli, app
RUN mkdir -p "${HOME}/.aws/" "${HOME}/.local/" "${HOME}/.config/uv" "${APP_DIR}/"
# file system permissions
RUN chown app /var/log/
RUN chown -R app:app "${APP_DIR}/"
RUN chown -R app:app "${HOME}/"
# app setup
WORKDIR "$APP_DIR"
# configuration: cron + supervisord contract needed before app_setup
COPY config/cron ./config/cron
COPY config/supervisord.conf ./config/supervisord.conf
COPY base_setup.sh app_setup.sh ./
RUN "${APP_DIR}/base_setup.sh"
RUN "${APP_DIR}/app_setup.sh"
# user scripts
COPY app_entrypoint.sh \
    base_entrypoint.sh \
    entrypoint.sh \
    base_job.sh \
    healthchecks_heartbeat.sh \
    healthcheck.sh \
    connect_to_app.sh \
    README.md \
    ./

# Container health: every supervised program must be RUNNING. Inherited by
# every derived image, so `docker ps` shows a status and a deploy can assert on it
# instead of grepping supervisord's log messages. Set HEALTHZ_URL to add an HTTP
# probe for apps that expose one (see healthcheck.sh).
HEALTHCHECK --interval=30s --timeout=10s --start-period=120s --retries=3 \
  CMD ["/opt/app/healthcheck.sh"]

CMD ["/opt/app/entrypoint.sh"]

###############################################################################

# Python-capable base: Rust toolchain + uv/Python, shared by every Python variant.
FROM runtime-base AS python-base
# Rust toolchain (cached unless rust_setup.sh changes)
COPY --chown=app:app rust_setup.sh ./
# Python deps + project (cached unless pyproject/uv.lock/app change)
COPY --chown=app:app python_setup.sh pyproject.toml ./
COPY --chown=app:app uv.lock ./
COPY --chown=app:app app ./app
USER app
RUN "${APP_DIR}/rust_setup.sh"
RUN "${APP_DIR}/python_setup.sh"
# Fast source COPYs (no RUN, cheap to invalidate)
COPY --chown=app:app Cargo.toml Cargo.lock ./
COPY --chown=app:app rapp ./rapp
COPY --chown=app:app rlib ./rlib
# Remaining config (frequent edits, cheap to invalidate)
COPY --chown=app:app config/app.conf ./config/app.conf
COPY --chown=app:app config/aws-config ./config/aws-config

###############################################################################

# Python-only final image: Python + Rust, no Java/Go toolchains.
FROM python-base AS python

###############################################################################

# Python + Java final image. Variants add toolchains only: derived images opt
# into the supervised Java program themselves with ENV RUN_JAVA_APP=true.
FROM python-base AS python-java
USER root
# copy SDKMAN + Java + Maven from the builder stage (avoids re-downloading)
COPY --from=builder "${SDKMAN_DIR}" "${SDKMAN_DIR}"
# Java fat jar (root-owned OK for read-only at runtime) - copied late so a
# Java change does not invalidate the Rust/Python setup layers above.
COPY --from=builder "${APP_DIR}/target/app-0.1.0-jar-with-dependencies.jar" ./app.jar
USER app

###############################################################################

# Python + Go final image. Derived images opt into RUN_GO_APP=true themselves.
FROM python-base AS python-golang
USER root
# Go toolchain (still root): install before copying source so source edits
# do not re-trigger the toolchain download.
COPY go_setup.sh ./
RUN "${APP_DIR}/go_setup.sh"
COPY internal ./internal
USER app

###############################################################################

# Go-only final image: Go toolchain only, no Python/Java/Rust.
FROM runtime-base AS golang
# No Python toolchain: suppress the base image's default Python program.
ENV NO_PYTHON_APP=true
USER root
COPY go_setup.sh ./
RUN "${APP_DIR}/go_setup.sh"
COPY internal ./internal
USER app