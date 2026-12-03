#!/usr/bin/env bash
# Brings LLMOps Studio up pointed at an Ollama that already runs on the host
# (instead of the stack's own demo Ollama), then runs the smoke test.
# Run from the llmops-platform directory.
#
# Usage: ./scripts/eval_model.sh <model-name>
#   HOST_OLLAMA_URL_LOCAL  Ollama URL as seen from this machine
#                          (default http://localhost:11434)

set -u
MODEL_NAME="${1:-}"
HOST_OLLAMA_URL_LOCAL="${HOST_OLLAMA_URL_LOCAL:-http://localhost:11434}"

if [ -z "$MODEL_NAME" ]; then
  echo "Usage: $0 <model-name>"
  exit 2
fi

echo "== Checking the host Ollama ($HOST_OLLAMA_URL_LOCAL) =="
tags=$(curl -fsS --max-time 5 "$HOST_OLLAMA_URL_LOCAL/api/tags" 2>/dev/null)
if [ $? -ne 0 ]; then
  echo "❌ Can't reach Ollama at $HOST_OLLAMA_URL_LOCAL. Start it first."
  exit 1
fi
echo "✅ Reachable."

echo
echo "== Checking '$MODEL_NAME' is loaded =="
if echo "$tags" | grep -q "\"$MODEL_NAME"; then
  echo "✅ '$MODEL_NAME' is present."
else
  echo "❌ '$MODEL_NAME' is not in this Ollama instance."
  echo "   Load it first, for example: ollama create $MODEL_NAME -f Modelfile"
  exit 1
fi

echo
echo "== Bringing up LLMOps Studio, pointed at the host Ollama =="
if ! docker compose -f docker-compose.yml -f docker-compose.host-ollama.yml up -d; then
  echo "❌ docker compose up failed -- see output above."
  exit 1
fi

echo
echo "== Waiting for services to warm up (30s) =="
sleep 30

echo
echo "== Running smoke test =="
if [ -x "./scripts/smoke_test.sh" ]; then
  ./scripts/smoke_test.sh
else
  echo "⚠️  scripts/smoke_test.sh not found or not executable -- skipping."
fi

echo
echo "----------------------------------------"
echo "Ready. Open http://localhost:5173 and select '$MODEL_NAME'"
echo "in any lab's model selector."
