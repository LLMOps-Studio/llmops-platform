#!/bin/sh
# Every python-services container runs this same image. APP_MODULE picks
# which FastAPI app it serves -- set per-service in docker-compose.yml.
# Example: APP_MODULE=rag_benchmark_lab.api:app
# A service with a command (the Celery worker and beat) runs that instead.
set -eu

USER_NAME=evenbeam
if [ "$(id -u)" = 0 ]; then
  # A volume of an earlier release belongs to root.
  for folder in /data /data/*/; do
    if [ -d "$folder" ] && [ "$(stat -c %U "$folder")" != "$USER_NAME" ]; then
      chown -R "$USER_NAME:$USER_NAME" "$folder"
    fi
  done
  # The key file of the host is readable for its owner only.
  if [ -r "${GATEWAY_ADMIN_KEY_FILE:-}" ]; then
    rm -f /tmp/gateway-admin.env
    (umask 077 && cat "$GATEWAY_ADMIN_KEY_FILE" > /tmp/gateway-admin.env)
    chown "$USER_NAME" /tmp/gateway-admin.env
    export GATEWAY_ADMIN_KEY_FILE=/tmp/gateway-admin.env
  fi
  exec setpriv --reuid="$USER_NAME" --regid="$USER_NAME" --init-groups "$0" "$@"
fi

if [ "$#" -gt 0 ]; then
  exec "$@"
fi

if [ -z "${APP_MODULE:-}" ]; then
  echo "APP_MODULE env var is required (e.g. evenbeam.app:app)" >&2
  exit 1
fi

# Behind a proxy, FORWARDED_ALLOW_IPS names the proxy addresses whose
# X-Forwarded-For header is trusted. The default trusts only localhost.
exec uvicorn "${APP_MODULE}" --host 0.0.0.0 --port "${PORT:-8000}" \
  --proxy-headers --forwarded-allow-ips "${FORWARDED_ALLOW_IPS:-127.0.0.1}"
