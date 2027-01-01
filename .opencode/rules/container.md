---
globs:
  - "Dockerfile"
  - "docker-compose.yml"
  - "*.sh"
  - "config/supervisord.conf"
  - "config/cron/**"
---

# base-app Container & Process Management

base-app is a **Docker base image**: a single Ubuntu container running
**supervisord** as the process manager, with a layered entrypoint/setup
convention designed so a fork can override behaviour without editing the
template's core scripts. This file documents the container lifecycle and the
**override seam** that makes the template reusable.

## 1. Multi-stage build

The `Dockerfile` has a `builder` stage plus a common `runtime-base` stage and
four final variant stages:

- **`builder`** — installs SDKMAN + Java + Maven, compiles the Java app, and
  produces the fat JAR (`target/app-0.1.0-jar-with-dependencies.jar`).
- **`runtime-base`** — Ubuntu + core tooling + the `app` user and the
  template entrypoint/setup contract. No language toolchains.
- **`python`** (Python-only) — `runtime-base` + Rust + uv/Python.
- **`python-java`** — `python` + Java (SDKMAN) + `app.jar`.
- **`python-golang`** — `python` + the Go toolchain.
- **`golang`** (Golang-only) — `runtime-base` + the Go toolchain only.

Each final image carries only the runtimes it needs; select the variant with
`docker build --target <stage>` (CI builds them in parallel). Build toolchains
stay in `builder`; the runtime stages copy the compiled JAR with
`COPY --from=builder`, never recompile.

**Rule:** variant stages provide toolchains only and must not set
`RUN_JAVA_APP`/`RUN_GO_APP`/`RUN_RUST_APP`. Those flags are inherited by every
derived image and change its runtime contract: a derived image using
`python-java` just for the Maven build will otherwise supervise the base JAR as
`japp`, and `healthcheck.sh` fails as soon as it exits. Derived images opt in
explicitly; `golang` keeps only `NO_PYTHON_APP=true` because it has no Python
toolchain at all.

## 2. Entrypoint layering (the override seam)

The container's `CMD` is `/opt/app/entrypoint.sh`, which sources two scripts
in order before `exec supervisord`:

```sh
. /opt/app/base_entrypoint.sh
. /opt/app/app_entrypoint.sh
exec env supervisord -n -c /opt/app/supervisord.conf
```

- **`base_entrypoint.sh`** is the **template's contract**: it interpolates
  config, copies `config/supervisord.conf`, appends the cron program, exports
  `cron.env`, writes AWS config, and appends the supervised program blocks for
  each enabled runtime.
- **`app_entrypoint.sh`** is the **fork's override point** — it is shipped as
  an empty stub and is where a derived app adds its own startup logic.

The same split applies to the build-time setup scripts:

- **`base_setup.sh`** — template contract (currently a no-op stub).
- **`app_setup.sh`** — fork override (currently registers crons).

**Rule:** a fork must not edit `base_entrypoint.sh`/`base_setup.sh`; it should
put its own logic in `app_entrypoint.sh`/`app_setup.sh` so upstream template
changes can be merged without conflict.

## 3. supervisord program generation via feature flags

`config/supervisord.conf` is a **sample/comment file** — it contains no active
`[program:*]` sections (its one active section is the `[unix_http_server]`
control socket described in §8). The actual programs are appended at container
start by `base_entrypoint.sh`, each guarded by an environment feature flag:

| Flag | Program | Command |
|---|---|---|
| `NO_PYTHON_APP` (unset) | `app` | `uv run --frozen --no-sync app` |
| `RUN_RUST_APP=true` | `rapp` | `cargo run --release` |
| `RUN_JAVA_APP=true` | `japp` | `java -jar app.jar` |
| `RUN_GO_APP=true` | `gapp` | `go run ./internal/main.go` |
| `NO_CRON` (unset) | `cron` | `/usr/sbin/cron -f -L 4` |

Each program block sets `priority`, `directory=/opt/app/`, `user=app`,
`autorestart=unexpected`, `stopwaitsecs=30`, and routes stdout/stderr to
`/dev/stdout`/`/dev/stderr` with `stdout_events_enabled=true`.

**Rule:** a fork adds its own supervised program by appending a `[program:*]`
block in `app_entrypoint.sh` (guarded by a feature flag), never by editing
`config/supervisord.conf`. Every integration gets a feature switch so the
template stays runnable with zero external dependencies.

## 4. Run-as-user convention

- The app runs as a **no-password user `app` with UID/GID `999`** (created in
  the Dockerfile with `useradd -r -u 999 -g 999 app`).
- The Dockerfile switches to `USER app` **before** running `rust_setup.sh` and
  `python_setup.sh`, because `uv` does not infer the target user from the
  environment — toolchain installs that write to `$HOME` must run as `app`.
- The host-side `data/` directory is owned by `USER_ID:GROUP_ID` (default
  `999:999`) so the in-container `app` user can write to it; override with
  `make datadir USER_ID=... GROUP_ID=...`.
- `make-app-user.sh` mirrors the `app` user/group on the host for
  Docker-out-of-Docker workflows.

## 5. Toolchain installation

Java and Maven are installed via **SDKMAN** (not apt), with `JAVA_HOME` and
`PATH` wired to the SDKMAN candidates directory:

```dockerfile
ENV SDKMAN_DIR="${APP_DIR}/.sdkman"
RUN bash -c "source $SDKMAN_DIR/bin/sdkman-init.sh && sdk install java 26-amzn"
ENV JAVA_HOME="$SDKMAN_DIR/candidates/java/current"
```

Python is managed by `uv`; Rust via `rustup`; Go via a versioned tarball
(`go_setup.sh` pins `GO_VERSION`). Keep these installers in their dedicated
`*_setup.sh` scripts rather than inlining them in the Dockerfile.

## 6. Cron orchestration

- `app_setup.sh` concatenates every file in `config/cron/*` into a single
  crontab registered for the `app` user (`crontab -u app`).
- `base_entrypoint.sh` exports the full environment to `/opt/app/cron.env`
  (`printenv`), which cron jobs source before running (see
  `healthchecks_heartbeat.sh`, `base_job.sh`).
- The cron program itself is appended by `base_entrypoint.sh` unless
  `NO_CRON=true`.

**Rule:** add a new scheduled job by dropping a crontab file into
`config/cron/` and sourcing `cron.env` inside the script it invokes.

## 7. Graceful shutdown

- `docker-compose.yml` sets `stop_grace_period: 45s`.
- Each supervised program sets `stopwaitsecs=30` and
  `autorestart=unexpected`.
- The Python app handles signals via `SignalHandler` + `thread_nanny` and
  tears down ZMQ sockets in `die()`/`zmq_term()` (see `coding.md`).
- The Java app registers a JVM shutdown hook that flushes OTEL (`otel.close()`).

Graceful shutdown is mandatory in every runtime — signal handling and
resource teardown must be wired so a container stop does not drop in-flight
work or telemetry.

## 8. Container health

The base image owns the health contract, so derived projects inherit it instead
of each inventing one:

- **Control socket.** `config/supervisord.conf` enables `[unix_http_server]` at
  `/data/supervisor.sock` (mode `0700`; supervisord and the probe both run as
  `app`). The stock sample ships that section commented out, which leaves
  `supervisorctl` with no channel — so a container whose supervised programs had
  died looked healthy from outside. supervisord replaces a socket left behind by
  an unclean shutdown itself (it binds a temp path and unlinks on `EADDRINUSE`),
  so `/data` needs no cleanup step.
- **`/opt/app/healthcheck.sh`.** Prints one line — `ok: app=RUNNING
  cron=RUNNING` or `fail: app=RUNNING ftp=BACKOFF` — and exits non-zero unless
  every supervised program is `RUNNING`. Set `HEALTHZ_URL` to add an HTTP probe
  for an app that exposes one (e.g. event-processor's `/api/running`): a RUNNING
  process says nothing about a wedged thread, an endpoint that answers does.
- **`HEALTHCHECK` in the Dockerfile.** Every derived image inherits
  `HEALTHCHECK ... CMD ["/opt/app/healthcheck.sh"]` (30s interval, 120s start
  period), so `docker ps` shows `(healthy)`/`(unhealthy)` with no per-project
  compose change, and a deploy can assert `State.Health.Status == healthy`.

**Rule:** assert health through this probe (or `docker exec <cid> supervisorctl
status`), never by grepping log text: `grep -q` closes the pipe, `docker logs`
then dies of SIGPIPE, `pipefail` reports that match as a failure, and a
long-lived container's log also contains history that a no-op deploy did not
cause (see a derived project's `deploy.md`).