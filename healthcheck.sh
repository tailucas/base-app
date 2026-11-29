#!/usr/bin/env bash
# Container health probe: one line, one exit code.
#
# The base image's runtime contract is supervisord, so its view of the programs is
# the only signal that says "the thing that serves is actually running" in every
# derived project -- the Python apps have no HTTP surface at all, and the metrics
# ports belong to optional Java companions. With the control socket enabled
# (config/supervisord.conf) this is also what `docker ps` reports as health, and
# what a deploy can assert instead of grepping logs for supervisord's messages.
#
# Set HEALTHZ_URL to also probe an HTTP endpoint, for apps that have one. A
# RUNNING process says nothing about a wedged thread; an endpoint that answers
# does, and only that belongs in a readiness check.
set -eu
set -o pipefail

SUPERVISOR_CONFIG="${SUPERVISOR_CONFIG:-/opt/app/supervisord.conf}"

# supervisorctl prints "<name> <STATE> pid <pid>, uptime <uptime>" per program.
# Anything that is not RUNNING means the container is not serving; lines that are
# not program rows (e.g. a connection error) are ignored, and no rows at all is a
# failure in its own right.
status="$(supervisorctl -c "${SUPERVISOR_CONFIG}" status 2>&1 || true)"
programs=""
unhealthy=0
reported=0
while read -r name rest; do
  [ -n "${name}" ] || continue
  state="${rest%% *}"
  case "${state}" in
    RUNNING | STARTING | STOPPED | EXITED | BACKOFF | FATAL | UNKNOWN) ;;
    *) continue ;;
  esac
  reported=$((reported + 1))
  programs="${programs}${programs:+ }${name}=${state}"
  if [ "${state}" != "RUNNING" ]; then
    unhealthy=1
  fi
done <<< "${status}"

if [ "${reported}" -eq 0 ]; then
  echo "fail: supervisord reported no programs: ${status}"
  exit 1
fi

if [ "${unhealthy}" -ne 0 ]; then
  echo "fail: ${programs}"
  exit 1
fi

if [ -n "${HEALTHZ_URL:-}" ]; then
  if ! curl -fsS -m 5 -o /dev/null "${HEALTHZ_URL}" 2>/dev/null; then
    echo "fail: every program is RUNNING but ${HEALTHZ_URL} did not answer: ${programs}"
    exit 1
  fi
fi

echo "ok: ${programs}"
