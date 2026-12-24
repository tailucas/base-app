---
globs:
  - 'app/**'
  - 'src/**'
  - 'internal/**'
  - 'rapp/**'
  - 'rlib/**'
  - 'pyproject.toml'
  - 'pom.xml'
---
# base-app Messaging Patterns (ZeroMQ, RabbitMQ, MQTT)

Generic consumer rules for `tailucas_pylib` messaging live in
`agent-toolkit/rules/15-tailucas-pylib-messaging.md`. This file keeps the
base-app example:

- In `app/__main__.py` the in-process pipeline is `DataReader (PUSH)` →
  `DataRelay (PULL→PUSH)` → `EventProcessor (PULL)` over `inproc://`.
- `DataRelay` receives a message, re-injects a refreshed trace context and
  forwards it; `PipelineMessage` carries `trace_context: dict[str, str]` inside
  the pickled payload rather than relying on a broker.
- The socket lifecycle uses `tailucas_pylib.handler.exception_handler`: it binds
  `PULL`/`PUB`/`REP` and connects `PUSH`/`REQ`; `zmq_term()` shuts the shared
  context down at process exit.
- The `mq` extra in `pyproject.toml` pulls `pika` (RabbitMQ) and `pyzmq`
  (ZeroMQ). RabbitMQ and MQTT are not used by base-app itself; see the global
  rule for the bridge patterns available to derived apps.
- Keep the broker at the edge when a fork adds one: translate at the bridge
  boundary rather than leaking broker types into the domain.
