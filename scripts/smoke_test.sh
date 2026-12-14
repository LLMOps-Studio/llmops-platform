#!/usr/bin/env bash
# One-command health/consistency check for the full LLMOps Studio stack.
# Run after `docker compose up -d` (give it ~30-60s to warm up first).
#
# Usage: ./scripts/smoke_test.sh
#
# Checks HTTP-level reachability, the gateway rules, a release gate through
# the worker and the UI proxy. Exit code 0 only if every check passes.

set -u
FAILURES=0
BASE="http://localhost"
cd "$(dirname "$0")/.." || exit 1
# The services that run now: a service of a profile that is not started
# is skipped, not failed (make up-lite runs no RAG lab).
RUNNING=$(COMPOSE_PROFILES=ollama,lab-prompt,lab-schema,lab-review,lab-memory,lab-rag,mlflow,monitoring \
  docker compose ps --services --status running 2>/dev/null)
running() { printf '%s\n' "$RUNNING" | grep -qx "$1"; }
check_if() {
  local service="$1"; shift
  if running "$service"; then check "$@"; else echo "➖ $1 -- not started (skipped)"; fi
}

check() {
  local name="$1"
  local url="$2"
  local grep_for="${3:-}"

  body=$(curl -fsS --max-time 5 "$url" 2>/dev/null)
  status=$?

  if [ $status -ne 0 ]; then
    echo "❌ $name -- unreachable ($url)"
    FAILURES=$((FAILURES + 1))
    return
  fi

  if [ -n "$grep_for" ] && ! echo "$body" | grep -q "$grep_for"; then
    echo "⚠️  $name -- reachable but response looks wrong (expected to contain '$grep_for')"
    echo "    got: $(echo "$body" | head -c 200)"
    FAILURES=$((FAILURES + 1))
    return
  fi

  echo "✅ $name"
}

echo "== Core infrastructure =="
check_if ollama   "Ollama"   "$BASE:11435/api/tags"
check_if chromadb "ChromaDB" "$BASE:8088/api/v1/heartbeat"
check_if mlflow   "MLflow"   "$BASE:5000/health"

echo
echo "== LLM gateway =="
check "Gateway"        "$BASE:8080/health" "healthy"
ADMIN_KEY=$(sed -n 's/^LLM_API_KEY=//p' gateway/keys/admin.env 2>/dev/null)
expect_status() {
  local name="$1" want="$2"; shift 2
  got=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$@")
  if [ "$got" = "$want" ]; then echo "✅ $name"; else
    echo "❌ $name -- expected HTTP $want, got $got"; FAILURES=$((FAILURES + 1)); fi
}
CHAT='{"model":"mock","messages":[{"role":"user","content":"ping"}]}'
expect_status "Gateway rejects a request without a key" 401 \
  -H 'content-type: application/json' -d "$CHAT" "$BASE:8080/v1/chat/completions"
expect_status "Gateway serves the mock model with a key" 200 \
  -H "Authorization: Bearer $ADMIN_KEY" -H 'content-type: application/json' \
  -d "$CHAT" "$BASE:8080/v1/chat/completions"
if [ "$(curl -fsS --max-time 5 "$BASE:8080/health" | grep -o '"egress_mode":"[a-z-]*"')" = '"egress_mode":"local-only"' ]; then
  expect_status "Gateway blocks a remote provider in local-only mode" 403 \
    -H "Authorization: Bearer $ADMIN_KEY" -H 'content-type: application/json' \
    -d '{"model":"groq-llama-3.3-70b","messages":[{"role":"user","content":"x"}]}' \
    "$BASE:8080/v1/chat/completions"
fi

echo
echo "== Python services (health endpoints) =="
check "Studio Core"    "$BASE:8000/health" "healthy"
check_if rag-lab       "RAG Lab"       "$BASE:8002/health" "healthy"
check_if promptops-lab "PromptOps Lab" "$BASE:8003/health" "healthy"
check_if schema-lab    "Schema Lab"    "$BASE:8004/health" "healthy"
check_if review-lab    "Review Lab"    "$BASE:8005/health" "healthy"
check_if memory-lab    "Memory Lab"    "$BASE:8006/health" "healthy"


echo
echo "== Studio release gate (studio-core, Postgres, Valkey, Celery worker, gateway) =="
SECRETS="secrets/studio.env"
ADMIN_PASSWORD=$(sed -n 's/^STUDIO_ADMIN_PASSWORD=//p' "$SECRETS" 2>/dev/null)
JAR=$(mktemp)
if curl -fsS --max-time 10 -c "$JAR" -H 'content-type: application/json' \
    -d "{\"username\":\"admin\",\"password\":\"$ADMIN_PASSWORD\"}" \
    "$BASE:8000/api/v1/auth/login" >/dev/null; then
  echo "✅ Studio admin sign-in"
  CSRF=$(awk '$6 == "studio_csrf" {print $7}' "$JAR")
  if curl -fsS --max-time 10 -b "$JAR" "$BASE:8000/api/v1/models" | grep -q '"mock"'; then
    echo "✅ Studio reads the models of the gateway"
  else
    echo "❌ Studio reads the models of the gateway -- GET /api/v1/models has no 'mock'"
    FAILURES=$((FAILURES + 1))
  fi
  studio_post() {
    curl -sS --max-time 10 -b "$JAR" -H "X-CSRF-Token: $CSRF" \
      -H 'content-type: application/json' -d "$2" "$BASE:8000$1"
  }
  AGENT="smoke-$(date +%s)"
  studio_post /api/v1/teams '{"slug":"smoke","name":"Smoke test"}' >/dev/null
  studio_post /api/v1/teams/smoke/agents "{\"slug\":\"$AGENT\",\"type\":\"rag\"}" >/dev/null
  studio_post "/api/v1/teams/smoke/agents/$AGENT/versions" \
    '{"model":"mock","prompt":{"name":"smoke","template":"Context: {context}\nQuestion: {question}"}}' >/dev/null
  GATE_ID=$(studio_post "/api/v1/teams/smoke/agents/$AGENT/versions/1/gates" '{"suite":"rag"}' \
    | sed -n 's/.*"id":\([0-9]*\).*/\1/p')
  VERDICT=""
  for _ in $(seq 60); do
    VERDICT=$(curl -fsS --max-time 5 -b "$JAR" "$BASE:8000/api/v1/gates/$GATE_ID" \
      | sed -n 's/.*"verdict":"\([A-Z_]*\)".*/\1/p')
    [ -n "$VERDICT" ] && break
    sleep 2
  done
  if [ "$VERDICT" = "PASS" ]; then
    echo "✅ Gate run through the worker: PASS (gate $GATE_ID)"
  else
    echo "❌ Gate run through the worker -- verdict '${VERDICT:-none after 120 s}' (gate ${GATE_ID:-?})"
    FAILURES=$((FAILURES + 1))
  fi
else
  echo "❌ Studio admin sign-in -- check $SECRETS and the studio-core logs"
  FAILURES=$((FAILURES + 1))
fi
rm -f "$JAR"

echo
echo "== UI =="
check "config.js is generated (not the empty default)" "$BASE:5173/config.js" "RAG_LAB_URL"
expect_status "UI sends /api to studio-core (sign-in required)" 401 "$BASE:5173/api/v1/me"

echo
echo "----------------------------------------"
if [ "$FAILURES" -eq 0 ]; then
  echo "All checks passed."
  exit 0
else
  echo "$FAILURES check(s) failed. See above."
  echo "Common causes: containers still warming up (wait and re-run), a build"
  echo "that predates the current code (rebuild with --no-cache), or a"
  echo "genuinely new regression."
  exit 1
fi
