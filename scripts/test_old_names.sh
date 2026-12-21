#!/bin/sh
# Checks the fallback from the old LLMOPS_* names to the EVENBEAM_* names.
# Needs docker compose and make. Exit code 0: all checks pass.
set -eu
cd "$(dirname "$0")/.."
fail() { echo "FAIL: $1" >&2; exit 1; }


out="$(env -u EVENBEAM_VERSION LLMOPS_VERSION=v9.9.1 sh -c 'docker compose -f docker-compose.yml config --images')"
echo "$out" | grep -q 'evenbeam-python:v9.9.1' || fail "LLMOPS_VERSION is not used when EVENBEAM_VERSION is not set"

out="$(LLMOPS_VERSION=v9.9.1 EVENBEAM_VERSION=v9.9.2 docker compose -f docker-compose.yml config --images)"
echo "$out" | grep -q 'evenbeam-python:v9.9.2' || fail "EVENBEAM_VERSION does not win over LLMOPS_VERSION"

out="$(env -u EVENBEAM_SUBNET LLMOPS_SUBNET=172.29.0.0/24 sh -c 'docker compose -f docker-compose.yml config')"
echo "$out" | grep -q '172.29.0.0/24' || fail "LLMOPS_SUBNET is not used when EVENBEAM_SUBNET is not set"

warnings="$(LLMOPS_VERSION=v9.9.1 make -n down 2>&1 >/dev/null | grep -c 'deprecated' || true)"
[ "$warnings" = "1" ] || fail "make gives $warnings warnings for LLMOPS_VERSION, expected 1"

if [ ! -f .env ] || ! grep -q '^LLMOPS_' .env; then
  warnings="$(env -u LLMOPS_VERSION -u LLMOPS_SUBNET -u LLMOPS_DYNAMIC_RANGE make -n down 2>&1 >/dev/null | grep -c 'deprecated' || true)"
  [ "$warnings" = "0" ] || fail "make gives a warning with no old name set"
fi
echo "old names: all checks pass"
