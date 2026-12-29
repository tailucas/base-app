#!/usr/bin/env bash
set -u

. <(sed 's/^/export /' /opt/app/cron.env)

HEALTH_URL="${HEALTHZ_URL:-}"
HC_URL="${HC_PING_URL:-}"

if [ -n "$HEALTH_URL" ]; then
    health_json="$(curl -fsS -m 5 "$HEALTH_URL" 2>/dev/null || printf '{"status":"down","ready":false,"healthy":false,"last_error":"health endpoint unreachable"}')"
    status="$(printf '%s' "$health_json" | sed -n 's/.*"status"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
    [ -n "$status" ] || status="down"

    if [ "$status" = "ok" ]; then
        if [ -n "$HC_URL" ]; then
            curl -fsS -m 10 --retry 3 --data-binary "$health_json" "$HC_URL" >/dev/null 2>&1 || true
        fi
    else
        if [ -n "$HC_URL" ]; then
            curl -fsS -m 10 --retry 3 --data-binary "$health_json" "$HC_URL/fail" >/dev/null 2>&1 || true
        fi
    fi

    [ "$status" = "ok" ] || exit 1
else
    curl -fsS -m 10 --retry 5 --data-raw "$(hostname) $(uptime)" "${HC_PING_URL}"
fi