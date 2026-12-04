#!/usr/bin/env bash
# Egress test: run the stack without internet access and prove that it works.
#
# 1. Starts the stack on an internal network (docker-compose.egress-test.yml).
# 2. Runs scripts/egress_check.py inside studio-core (see that file).
#
# Build the images first (they download code). Usage:
#   ./scripts/egress_test.sh            # uses docker-compose.yml
#   COMPOSE_EXTRA="-f docker-compose.ci.yml" ./scripts/egress_test.sh
set -uo pipefail
cd "$(dirname "$0")/.."
FILES="-f docker-compose.yml ${COMPOSE_EXTRA:-} -f docker-compose.egress-test.yml"
DC="docker compose $FILES"

python3 scripts/gateway_keys.py >/dev/null
python3 scripts/stack_secrets.py >/dev/null
# The network must be created again with internal: true.
docker compose -f docker-compose.yml ${COMPOSE_EXTRA:-} down --remove-orphans >/dev/null 2>&1
$DC up -d --no-build || exit 1

echo "Waiting for studio-core..."
for i in $(seq 1 40); do
  $DC exec -T studio-core python -c "import urllib.request;urllib.request.urlopen('http://localhost:8000/health',timeout=3)" >/dev/null 2>&1 && break
  sleep 3
done

$DC exec -T studio-core python - < scripts/egress_check.py
RESULT=$?
# Return to the normal network.
$DC down --remove-orphans >/dev/null 2>&1
exit $RESULT
