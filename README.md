<a name="readme-top"></a>

[![Contributors][contributors-shield]][contributors-url]
[![Forks][forks-shield]][forks-url]
[![Stargazers][stars-shield]][stars-url]
[![Issues][issues-shield]][issues-url]
[![MIT License][license-shield]][license-url]

## About The Project

This Docker application was created by factoring out many reusable code artifacts from my [various projects][tailucas-url] over a number of years. Since this work was not a part of a group effort, the test coverage is predictably abysmal :raised_eyebrow: and Python documentation notably absent :expressionless:. This package takes a submodule dependency on another one of my [common packages][pylib-url]. While this application is almost entirely boilerplate, it can run as a stand-alone application and serves the basis for any well-behaved Python application. The design is opinionated with the use of [ZeroMQ][zmq-url] but this is not a strict requirement. This project has a required dependency on [1Password][1p-url] for both build and run time (explained later). If this is unacceptable, you'll need to fork this project or send a pull request for a substitute like Bitwarden or equivalent.

Enough talk! What do I get?

* An Ubuntu-based Docker application specifically designed to act as a Docker base image for derived applications, or can be run standalone. This includes boilerplate entrypoint scripts (`base_entrypoint.sh`, `app_entrypoint.sh`) that can be easily overridden.
* Multi-language support: Python (with [uv][uv-url] dependency management), Java (Amazon Corretto 26 via SDKMan), Go (`internal/`), and Rust (workspace with `rapp` and `rlib` crates).
* Powerful threading and inter-thread data handling via [ZeroMQ][zmq-url] with significant resilience to unchecked thread death.
* Sample [Healthchecks][healthchecks-url] integration with built-in cron job orchestration.
* Pre-configured process control using [supervisor](http://supervisord.org/), including a control socket and a container health probe (`healthcheck.sh`) that derived images inherit as a `HEALTHCHECK`.
* Automatic syslog configuration to log to the Docker host rsyslog.
* Support for AWS-CLI if appropriate AWS environment variables are present (e.g., `AWS_DEFAULT_REGION`).
* Support for [Cronitor][cronitor-url] health check monitoring via configuration.

### Project Architecture

The project is organized into multiple language components:

**Python Application** (`app/`)
* [app.__main__.py](app/__main__.py): The primary application entrypoint using `asyncio`. Demonstrates [ZeroMQ][zmq-url]-based inter-thread communication patterns.
  - `DataReader`: Example thread that generates data and pushes it via ZeroMQ
  - `DataRelay`: Demonstrates the `ZmqRelay` pattern for message transformation
  - `EventProcessor`: Example consumer thread that receives and processes data
* Uses [tailucas_pylib][pylib-url] for common utilities including threading, configuration, credentials management, and ZeroMQ helpers
* Integrates [Sentry][sentry-url] for error tracking
* Managed dependencies via [uv][uv-url] (see [pyproject.toml](pyproject.toml))

**Java Application** (`src/`)
* Maven-based build using Java 26 (Amazon Corretto)
* Compiled as part of the Docker build into an executable JAR (`app.jar`)
* Example application in `src/main/java/tailucas/app/App.java`

**Rust Components** (`rapp/`, `rlib/`)
* `rlib/`: Shared Rust library with utility functions
* `rapp/`: Example Rust application demonstrating library usage
* Built as part of container initialization (see [rust_setup.sh](rust_setup.sh))

**Configuration & Orchestration**
* `config/supervisord.conf`: Process supervision configuration for running multiple services, including the `[unix_http_server]` control socket that `healthcheck.sh` (and `supervisorctl`) use
* `healthcheck.sh`: Container health probe, inherited as a `HEALTHCHECK` by derived images
* `config/app.conf`: Application configuration with credential references
* `config/cron/`: Crontab entries for scheduled jobs
* `entrypoint.sh`: Orchestrates base setup, app setup, and supervisor startup

The sample Python application demonstrates key resilience patterns:
* Thread lifecycle management with automatic death tracking via `thread_nanny`
* [ZeroMQ][zmq-url] "lockless programming" for safe inter-thread communication
* Graceful shutdown with signal handling and socket cleanup
* Configuration and credential management via 1Password Secrets Automation

### OpenTelemetry

Both the Python (`app/`) and Java (`src/`) applications emit all three telemetry signals via OTLP, configured entirely through the standard environment variables — `OTEL_EXPORTER_OTLP_ENDPOINT` (plus `OTEL_EXPORTER_OTLP_PROTOCOL` for `grpc` vs `http/protobuf`), `OTEL_SERVICE_NAME` (sets `service.name`), and `OTEL_RESOURCE_ATTRIBUTES` (e.g. `deployment.environment`). `OTEL_SDK_DISABLED=true` is the kill switch: nothing leaves the process. The Java app uses SDK autoconfigure (`OtelSupport`); the Python app wires the SDK exporters with default constructors (HTTP/protobuf). Both emit the same demo signals at startup — an `otel-demo-startup` span, a `demo_events` counter increment, and a bridged log record.

* **Traces**: each pipeline message forms one trace — `data.generate` (producer) → `data.relay` → `data.process` (consumer) — correlated by the W3C trace ID propagated in the message payload (`traceparent`). `device.name` travels as [baggage](https://opentelemetry.io/docs/concepts/signals/baggage/) and is stamped as a span attribute on downstream stages; exceptions are recorded as span events with error status.
* **Metrics**: `zmq_recv_duration_seconds` histogram (consumer receive cadence), `zmq_messages_in_flight` up-down counter (pipeline backlog), and a `demo_events` startup counter; exported every 10 seconds.
* **Logs**: the application logger is bridged to OTEL (Python `LoggingHandler`; log4j2 `OpenTelemetry` appender), so log records emitted inside a span carry `trace_id`/`span_id` for log↔trace correlation in Grafana.

To derive RED (rate/errors/duration) metrics from these traces, add a [spanmetrics connector](https://grafana.com/docs/alloy/latest/reference/components/otelcol/otelcol.connector.spanmetrics/) to your Alloy pipeline, e.g.:

```hcl
otelcol.connector.spanmetrics "pipeline" {
  histogram {
    explicit { buckets = ["1ms", "10ms", "100ms", "1s"] }
  }
  output { metrics = [otelcol.exporter.otlp.default.metrics.input] }
}
```

<p align="right">(<a href="#readme-top">back to top</a>)</p>

### Built With

Technologies that help make this package useful:

[![1Password][1p-shield]][1p-url]
[![Amazon AWS][aws-shield]][aws-url]
[![uv][uv-shield]][uv-url]
[![Python][python-shield]][python-url]
[![RabbitMQ][rabbit-shield]][rabbit-url]
[![Sentry][sentry-shield]][sentry-url]
[![ZeroMQ][zmq-shield]][zmq-url]

> RabbitMQ is shown above as a *possible* messaging pattern (documented in
> [`.opencode/rules/mq.md`](.opencode/rules/mq.md)), not an active runtime dependency.

Also:

* [Cronitor][cronitor-url]
* [Healthchecks][healthchecks-url]
* [MessagePack][msgpack-url]

![GitHub](https://img.shields.io/static/v1?style=for-the-badge&message=GitHub&color=181717&logo=GitHub&logoColor=FFFFFF&label=)

* [Botoflow][botoflow-url]

<p align="right">(<a href="#readme-top">back to top</a>)</p>

### Forking & Deriving

This project is a **template**: the [various projects][tailucas-url] that
derive from it reuse the same skeleton rather than copying bespoke code. The
canonical, machine-readable guidance for a fork lives in the
[`.opencode/rules/`](.opencode/rules/) directory — this README is the summary; those
files are the contract. See the [Extension Points](#extension-points) table
below for the full map.

The key extension seams a fork must understand:

* **Entrypoint layering.** `base_entrypoint.sh` and `base_setup.sh` are the
  template's contract — do not edit them. `app_entrypoint.sh` and
  `app_setup.sh` are the fork's override points (shipped as empty stubs). Put
  your own startup logic there so upstream template changes merge cleanly.
  See [`.opencode/rules/container.md`](.opencode/rules/container.md).
* **Supervised programs via feature flags.** `config/supervisord.conf` carries
  the runtime contract and the control socket but no active programs.
  `base_entrypoint.sh` appends one `[program:*]` block per enabled runtime,
  gated by `NO_PYTHON_APP`, `RUN_RUST_APP`, `RUN_JAVA_APP`, `RUN_GO_APP`, and
  `NO_CRON`. Add your own program the same way — append a guarded block in
  `app_entrypoint.sh`, never edit the sample file. See
  [`.opencode/rules/container.md`](.opencode/rules/container.md).
* **Container health.** `healthcheck.sh` reports every supervised program's state
  and exits non-zero unless all are `RUNNING`; the image declares it as a
  `HEALTHCHECK`, so `docker ps` shows `(healthy)` without any compose change, and
  a deploy can assert `State.Health.Status` instead of grepping log text. Set
  `HEALTHZ_URL` to add an HTTP probe for apps that expose an endpoint. See
  [`.opencode/rules/container.md`](.opencode/rules/container.md) §8.
* **Configuration & secrets.** Secrets and configuration are resolved at
  container start from 1Password Secrets Automation, through `.env`, into
  interpolated `%(VAR)s` templates. To substitute a different secret store,
  preserve the same boundary — a `dot_env` that emits `KEY=value` lines and a
  `cred_tool`-equivalent entry point. `.env` generation needs no container:
  `make configure` runs `dot_env` from `tailucas-pylib` via `uv`. See
  [`.opencode/rules/config.md`](.opencode/rules/config.md).
* **Build graph.** The `Makefile` models artifacts as file targets so repeated
  invocations skip up-to-date work. Preserve its conventions when adding or
  removing a runtime. See [`.opencode/rules/build.md`](.opencode/rules/build.md).

### Extension Points

Each concern is documented in a dedicated rule file under
[`.opencode/rules/`](.opencode/rules/):

| Concern | Rule file |
|---|---|
| Coding standards & posture | [`.opencode/rules/coding.md`](.opencode/rules/coding.md) |
| Container lifecycle & process management | [`.opencode/rules/container.md`](.opencode/rules/container.md) |
| Build system & multi-language toolchains | [`.opencode/rules/build.md`](.opencode/rules/build.md) |
| Configuration & secrets management | [`.opencode/rules/config.md`](.opencode/rules/config.md) |
| Structured logging | [`.opencode/rules/logging.md`](.opencode/rules/logging.md) |
| Messaging (ZeroMQ / RabbitMQ / MQTT) | [`.opencode/rules/mq.md`](.opencode/rules/mq.md) |
| Observability (OpenTelemetry) | [`.opencode/rules/observability.md`](.opencode/rules/observability.md) |

<p align="right">(<a href="#readme-top">back to top</a>)</p>


<!-- GETTING STARTED -->
## Getting Started

Here is some detail about the intended use of this package.

### Prerequisites

Beyond the Python dependencies defined in the [project configuration](pyproject.toml), the application has runtime dependencies on [Sentry][sentry-url] and [1Password][1p-url] for secrets management. The application also includes Java (using Amazon Corretto via SDKMan) and Rust components. Unless you want these integrations and are extending this [base project][baseapp-url], you're likely better off forking this package and cutting out what you do not need.

### Required Tools
Install these tools and make sure that they are on the environment `$PATH`.

* `make` for project build orchestration (GNU Make): https://www.gnu.org/software/make/

* `docker` and `docker-compose` for container builds and execution: https://docs.docker.com/engine/install/
* `mvn` Maven for Java build orchestration: https://maven.apache.org/download.cgi
* `uv` for Python dependency management: https://docs.astral.sh/uv/getting-started/installation/

* `java` and `javac` for Java build and runtime: Amazon Corretto or similar JDK
* `python3` for Python runtime: https://www.python.org/downloads/
* `cargo` and `rustc` for Rust build and runtime: https://www.rust-lang.org/tools/install

### Installation

0. :stop_sign: This project uses [1Password Secrets Automation][1p-url] to store both application configuration and runtime secrets. It is assumed that the 1Password Connect server container is already running in your environment. If you do not want to use this, fork this package and adapt the configuration management accordingly. 1Password is a paid product with a free tier for secrets automation. 

   Your 1Password Secrets Automation vault must contain an entry called `ENV.base_app` with these minimum keys:
   * `DEVICE_NAME`: For container naming. Default: `base-app`
   * `APP_NAME`: Application name for logging. Default: `base_app`
   * `OP_CONNECT_HOST`, `OP_CONNECT_TOKEN`, `OP_VAULT`: 1Password Connect server configuration
   * `HC_PING_URL`: [Healthchecks][healthchecks-url] URL for health check status reporting
   * `CRONITOR_MONITOR_KEY`: [Cronitor][cronitor-url] API key for cron job monitoring (optional)

   Additionally, the application requires:
   * `Sentry/__APP_NAME__/dsn`: [Sentry][sentry-url] DSN for error tracking (see [app.conf](config/app.conf))

1. Clone the repo
   ```sh
   git clone https://github.com/tailucas/base-app.git
   cd base-app
   ```

2. Start the development container
   ```sh
   make dev
   ```
   This uses [Dev Container CLI](https://code.visualstudio.com/docs/devcontainers/devcontainer-cli) to set up a development environment with Python, Java, Rust, and Docker-in-Docker capabilities.

3. Inside the development container, build the project artifacts
   ```sh
   make build
   ```
   This builds Java components with Maven and prepares the Docker image.

4. Configure the application by generating the `.env` file with secrets from 1Password
   ```sh
   make configure
   ```
   This creates the runtime configuration needed by the application.

5. Run the application:
   
   For foreground (interactive, see logs in real-time):
   ```sh
   make run
   ```
   
   For background (detached mode):
   ```sh
   make rund
   ```
   
   The background mode works with Docker-out-of-Docker, allowing you to exit the dev container without stopping the running application.

<p align="right">(<a href="#readme-top">back to top</a>)</p>

## Build System

The project uses a make-based build system:

* **[Makefile](Makefile)**: Single entry point for build orchestration and development container setup. Run `make help` to list all targets. Key targets:
  - `make build`: Build Docker container image
  - `make run`: Run container in foreground with full output
  - `make rund`: Run container detached in background
  - `make configure`: Regenerate `.env` from 1Password (`dot_env` over `base.env`; no image build, no container)
  - `make java`: Build Java artifacts (requires Java 26+, Maven, and `javac`)
  - `make python`: Initialize Python virtual environment with [uv][uv-url]
  - `make datadir`: Create and configure shared data directory
  - `make dev`: Build and enter the development container (host only)
  - `make check`: Verify required tools are installed

* **[Dockerfile](Dockerfile)**: Multi-stage Docker build
  - **Builder stage**: Compiles Java artifacts using Maven and Amazon Corretto 26
  - **Runtime stages**: A common `runtime-base` (Ubuntu + core tooling) plus four final variants that carry only the runtimes they need:
    - `python` (Python + Rust)
    - `python-java` (Python + Rust + Java)
    - `python-golang` (Python + Rust + Go)
    - `golang` (Go only)
  - User `app` (UID 999) runs the application with appropriate permissions

* **Published image variants** (multi-arch `linux/amd64`, `linux/arm64`; compressed sizes for the amd64 manifest):

  | Variant tag | Contents | Approx. size |
  |---|---|---|
  | `python` | Python + Rust | ~659 MB |
  | `python-java` | Python + Rust + Java | ~1133 MB |
  | `python-golang` | Python + Rust + Go | ~723 MB |
  | `golang` | Go only | ~277 MB |

* **.devcontainer**: VS Code dev container configuration with Docker-out-of-Docker, Python, Java, and Rust support

* **GitHub Actions** ([.github/workflows/main.yml](.github/workflows/main.yml)): Automated multi-architecture builds
  - Builds the four image variants (`python`, `python-java`, `python-golang`, `golang`) in parallel jobs for `linux/amd64` and `linux/arm64` (arm64 is kept for a future move to Graviton)
  - Pushes to GitHub Container Registry only: `ghcr.io/tailucas/base-app:<variant>` plus an immutable `:<variant>-<commit sha>` that derived projects pin; `:latest` tracks the `python` variant
  - Triggered on push to the `master` branch or manual dispatch
### Consuming the base image (derived projects)

```dockerfile
ARG BASE_TAG=python
FROM ghcr.io/tailucas/base-app:${BASE_TAG}
```

Choose the variant that matches the image's toolchain needs (`python`,
`python-java`, `python-golang`, or `golang`) and pin the committed
`.base-app-tag` to `:<variant>-<commit sha>` (e.g.
`python-java-<commit sha>`); CI and the derived `make build` pass that tag, so
each build is reproducible and a base-image regression is rolled back by one
line. The `ARG` default covers a bare `docker build`. `:latest` tracks the
`python` variant only, and the package is public, so a build needs no registry
credential.

Variants provide **toolchains only**. They do not enable `RUN_JAVA_APP=true`
or `RUN_GO_APP=true`, so a derived image must opt into those supervised
programs explicitly (or use its own `app_entrypoint.sh`). This keeps a derived
image's healthcheck from failing on an inherited demo program that is not
meant to stay running.

### Makefile Features

The [Makefile](Makefile) encodes the project's build graph, not just a list of commands. Derived applications reuse this same skeleton. Notable behaviors:

* **Self-documenting**: Running `make` with no arguments (or `make help`) lists every target with a one-line description, extracted from the `##` comments alongside each target.
* **Incremental builds via real file targets**: Generated artifacts — `.env`, `data/`, `.venv`, the Java jar, `go.mod`/`go.sum` — are modeled as file targets and are only rebuilt when missing or when their inputs change. Repeated `make run` invocations skip them entirely.
  - `.env` is generated by `dot_env` from `base.env` plus the 1Password item: duplicate keys are refused, and the file is replaced atomically at `0600` (`--check` reports drift by key name only).
  - `.venv` re-syncs only when `pyproject.toml` or `uv.lock` changes.
  - `target/app-0.1.0-jar-with-dependencies.jar` rebuilds when `pom.xml` or any Java source under `src/` changes.
* **Failure safety**: `.DELETE_ON_ERROR` deletes the partial output of a failed recipe (e.g. an interrupted `make java`), so a stale artifact can never look up-to-date. `.env` needs no such protection: `dot_env` writes a temporary file and renames it, so a failed run leaves the previous `.env` intact.
* **Ordered prerequisites**: `make run` resolves `data/` → `build` → `.env` in order before starting the container, mirroring the intended setup flow. Prerequisite order is only guaranteed for serial builds — do not use `make -j`.
* **Inlined preconditions**: Tool checks (`docker`, `uv`, `java`/`javac`/`mvn`, `go`) and environment checks (a running 1Password Connect container) fail fast with clear messages before any work is done.
* **Parameterized ownership**: The data directory is owned by `USER_ID`:`GROUP_ID` (default `999:999`, the in-container `app` user) when first created; override per invocation, e.g. `make datadir USER_ID=1000 GROUP_ID=1000`.
* **Host vs. container awareness**: `make dev`, `dev-build` and `dev-up` manage the VS Code dev container and are guarded by `make check`, which refuses to run *inside* the container. All other targets work identically on the host or in the dev container via Docker-outside-of-Docker.
* **Multi-language artifact builds**: `make java` (Maven package and dependency tree) and `make golang` (Go module initialization) build host-side artifacts independently of the image build, which compiles the same artifacts in its own builder stages.

### Upgrading Java Dependencies

The project uses the [versions-maven-plugin](https://www.mojohaus.org/versions/versions-maven-plugin/) to manage dependency and plugin versions. Version properties are defined in `pom.xml` and upgrade rules are in `rules.xml`.

**Check for available updates** (does not modify `pom.xml`):
```sh
mvn versions:display-dependency-updates versions:display-plugin-updates
```

**Apply available updates to version properties** (modifies `pom.xml`):
```sh
mvn versions:update-properties
```

After upgrading, rebuild and test:
```sh
make java
```

<p align="right">(<a href="#readme-top">back to top</a>)</p>

<!-- USAGE EXAMPLES -->
## Usage

I have [various projects][tailucas-url] that extend this Docker application. This [Base Project](https://github.com/tailucas/base-app) serves as my [Docker base image](https://hub.docker.com/repository/docker/tailucas/base-app/tags?page=1&ordering=last_updated) from which other projects are derived. While I may briefly run it locally in order to get basic functions, it it usually built, tagged and pushed to Docker so that the other applications can extend the functionality as needed.

<p align="right">(<a href="#readme-top">back to top</a>)</p>


<!-- LICENSE -->
## License

Distributed under the MIT License. See [LICENSE](LICENSE) for more information.

<p align="right">(<a href="#readme-top">back to top</a>)</p>


<!-- ACKNOWLEDGMENTS -->
## Acknowledgments

* [Template on which this README is based](https://github.com/othneildrew/Best-README-Template)
* [All the Shields](https://github.com/progfay/shields-with-icon)

<p align="right">(<a href="#readme-top">back to top</a>)</p>

<!-- MARKDOWN LINKS & IMAGES -->
<!-- https://www.markdownguide.org/basic-syntax/#reference-style-links -->
[contributors-shield]: https://img.shields.io/github/contributors/tailucas/base-app.svg?style=for-the-badge
[contributors-url]: https://github.com/tailucas/base-app/graphs/contributors
[forks-shield]: https://img.shields.io/github/forks/tailucas/base-app.svg?style=for-the-badge
[forks-url]: https://github.com/tailucas/base-app/network/members
[stars-shield]: https://img.shields.io/github/stars/tailucas/base-app.svg?style=for-the-badge
[stars-url]: https://github.com/tailucas/base-app/stargazers
[issues-shield]: https://img.shields.io/github/issues/tailucas/base-app.svg?style=for-the-badge
[issues-url]: https://github.com/tailucas/base-app/issues
[license-shield]: https://img.shields.io/github/license/tailucas/base-app.svg?style=for-the-badge
[license-url]: https://github.com/tailucas/base-app/blob/master/LICENSE

[baseapp-url]: https://github.com/tailucas/base-app
[pylib-url]: https://github.com/tailucas/pylib
[tailucas-url]: https://github.com/tailucas

[1p-url]: https://developer.1password.com/docs/connect/
[1p-shield]: https://img.shields.io/static/v1?style=for-the-badge&message=1Password&color=0094F5&logo=1Password&logoColor=FFFFFF&label=
[aws-url]: https://aws.amazon.com/
[aws-shield]: https://img.shields.io/static/v1?style=for-the-badge&message=Amazon+AWS&color=232F3E&logo=Amazon+AWS&logoColor=FFFFFF&label=
[botoflow-url]: https://github.com/boto/botoflow
[cronitor-url]: https://cronitor.io/
[healthchecks-url]: https://healthchecks.io/
[msgpack-url]: https://msgpack.org/
[uv-url]: https://docs.astral.sh/uv/
[uv-shield]: https://img.shields.io/static/v1?style=for-the-badge&message=uv&color=60A5FA&logo=uv&logoColor=FFFFFF&label=
[python-url]: https://www.python.org/
[python-shield]: https://img.shields.io/static/v1?style=for-the-badge&message=Python&color=3776AB&logo=Python&logoColor=FFFFFF&label=
[rabbit-url]: https://www.rabbitmq.com/
[rabbit-shield]: https://img.shields.io/static/v1?style=for-the-badge&message=RabbitMQ&color=FF6600&logo=RabbitMQ&logoColor=FFFFFF&label=
[sentry-url]: https://sentry.io/
[sentry-shield]: https://img.shields.io/static/v1?style=for-the-badge&message=Sentry&color=362D59&logo=Sentry&logoColor=FFFFFF&label=
[zmq-url]: https://zeromq.org/
[zmq-shield]: https://img.shields.io/static/v1?style=for-the-badge&message=ZeroMQ&color=DF0000&logo=ZeroMQ&logoColor=FFFFFF&label=
