#!/bin/sh
# Every python-services container runs this same image. APP_MODULE picks
# which FastAPI app it serves -- set per-service in docker-compose.yml.
# Example: APP_MODULE=rag_benchmark_lab.api:app
# A service with a command (the Celery worker and beat) runs that instead.
set -eu

if [ "$#" -gt 0 ]; then
  exec "$@"
fi

if [ -z "${APP_MODULE:-}" ]; then
  echo "APP_MODULE env var is required (e.g. llmops_studio.app:app)" >&2
  exit 1
fi

# Behind a proxy, FORWARDED_ALLOW_IPS names the proxy addresses whose
# X-Forwarded-For header is trusted. The default trusts only localhost.
exec uvicorn "${APP_MODULE}" --host 0.0.0.0 --port "${PORT:-8000}" \
  --proxy-headers --forwarded-allow-ips "${FORWARDED_ALLOW_IPS:-127.0.0.1}"