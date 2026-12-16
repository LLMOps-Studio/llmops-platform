#!/bin/sh
# End-to-end test on a new, empty stack: build the images from the
# branches, start every service, load the demo data, run the Playwright
# specs one time, then remove the test stack.
#
# Usage (from this folder): make e2e
#
# The test stack is a compose project of its own (E2E_PROJECT) with its own
# volumes and image names. The volumes of your stack (llmops-platform_*)
# are not changed: the models are copied from your Ollama volume, so the
# test does not download them again. Your stack must be stopped first
# (make down), because both stacks use the same container names and ports.
#
# Settings:
#   E2E_PROJECT      compose project of the test stack (default llmops-e2e)
#   E2E_MODEL        model of the demo versions and the specs
#                    (default llama3.2:3b; "mock": the gateway's mock model)
#   E2E_UI_DIR       llmops-studio-ui folder with the specs
#                    (default ../llmops-studio-ui)
#   E2E_SCREENSHOTS  1: also write the README screenshots to docs/images
#   E2E_CLIPS        1: also record the promo clips (e2e/clips.spec.ts;
#                    WebM files in ../media/clips)
#   E2E_BENCHMARK    1: also measure the gate duration (scripts/benchmark.py)
#   E2E_TEST_TIMEOUT_S, E2E_EXPECT_TIMEOUT_S  time of one test and of one
#                    check (default 2400 and 60 s: a real model on a small
#                    machine is slow)
#   E2E_KEEP         1: keep the test stack after the run, to look at it
#   E2E_OLLAMA_FROM  volume to copy the models from
#                    (default llmops-platform_ollama_data, when it exists)
#   E2E_OUT          folder for the logs (default e2e-results)
#   STUDIO_REF, STUDIO_UI_REF, GATEWAY_REF, REPO_REFS, GIT_REF: the
#   branches to build (see README, "Test a pull request").
#
# Every spec runs, also after a failure, so one run shows all failures.
# Exit code: 0 when every step passed.
set -eu

PROJECT="${E2E_PROJECT:-llmops-e2e}"
MODEL="${E2E_MODEL:-llama3.2:3b}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
UI_DIR="$(cd "${E2E_UI_DIR:-$HERE/../llmops-studio-ui}" && pwd)"
OUT="${E2E_OUT:-$HERE/e2e-results}"
PROFILES="ollama,lab-prompt,lab-schema,lab-review,lab-memory,lab-rag,mlflow,monitoring"

if [ "$PROJECT" = "llmops-platform" ]; then
  echo "E2E_PROJECT must not be llmops-platform: the test removes its volumes." >&2
  exit 2
fi
# The containers have fixed names (llmops-platform_*) in every project:
# only a stack of another project blocks the test stack.
if docker ps --filter name=llmops-platform_ --format '{{.Label "com.docker.compose.project"}}' | grep -qvx "$PROJECT"; then
  echo "Another stack runs (containers llmops-platform_*). Stop it first: make down." >&2
  exit 2
fi

export COMPOSE_PROJECT_NAME="$PROJECT"
export COMPOSE_PROFILES="$PROFILES"
export PYTHON_IMAGE="$PROJECT-python:latest"
export GATEWAY_IMAGE="$PROJECT-gateway:latest"
export DEMO_MODEL="$MODEL"
cd "$HERE"
mkdir -p "$OUT"
failed=""

step() {
  echo
  echo "=== $1"
}

finish() {
  status=$?
  if [ -n "$failed" ] || [ "$status" -ne 0 ]; then
    docker compose ps -a > "$OUT/services.txt" 2>&1 || true
    docker compose logs --no-color > "$OUT/stack.log" 2>&1 || true
    echo "Logs: $OUT/stack.log; Playwright traces: $UI_DIR/test-results"
  fi
  if [ "${E2E_KEEP:-0}" = "1" ]; then
    echo "The test stack stays (E2E_KEEP=1). Remove it: COMPOSE_PROJECT_NAME=$PROJECT COMPOSE_PROFILES=$PROFILES docker compose down -v"
  else
    step "remove the test stack"
    docker compose down -v --remove-orphans >/dev/null 2>&1 || true
  fi
  if [ -n "$failed" ]; then
    echo
    echo "FAILED:$failed"
    exit 1
  fi
  exit "$status"
}
trap finish EXIT

step "new test stack $PROJECT (model $MODEL)"
docker compose down -v --remove-orphans >/dev/null 2>&1 || true
python3 scripts/gateway_keys.py
python3 scripts/stack_secrets.py

source_volume="${E2E_OLLAMA_FROM:-llmops-platform_ollama_data}"
if [ "$MODEL" != "mock" ] && docker volume inspect "$source_volume" >/dev/null 2>&1; then
  step "copy the models from $source_volume (read only)"
  docker volume create "${PROJECT}_ollama_data" >/dev/null
  docker run --rm -v "$source_volume:/from:ro" -v "${PROJECT}_ollama_data:/to" alpine sh -c 'cp -a /from/. /to/'
fi

step "build from the branches"
# The Python services share one image. Build it with one service first:
# parallel builds of a new image name fail with "already exists".
REPO_HEADS="$(sh scripts/repo_heads.sh)"
export REPO_HEADS
docker compose build studio-core
docker compose build
echo "studio: ${STUDIO_REF:-main}, ui: ${STUDIO_UI_REF:-main}, gateway: ${GATEWAY_REF:-main}, others: ${REPO_REFS:-${GIT_REF:-main}}"

step "start every service"
docker compose up -d
sh scripts/wait_for.sh http://localhost:8000/health 300
sh scripts/wait_for.sh http://localhost:5173/ 120

step "demo data"
if [ "$MODEL" != "mock" ]; then
  docker compose exec -T ollama ollama pull "$MODEL"
fi
docker compose exec -T -e STUDIO_DEMO_MODEL="$MODEL" studio-core python -m llmops_studio.demo

ADMIN_PASSWORD="$(sed -n 's/^STUDIO_ADMIN_PASSWORD=//p' secrets/studio.env)"
real=0
[ "$MODEL" = "llama3.2:3b" ] && real=1

spec() {
  step "spec $1"
  if ! (cd "$UI_DIR" && E2E_BASE_URL=http://localhost:5173 E2E_PASSWORD="$ADMIN_PASSWORD" E2E_MODEL="$MODEL" \
    E2E_REAL="$real" E2E_PLATFORM_DIR="$HERE" E2E_SCREENSHOT_DIR="$HERE/docs/images" \
    E2E_TEST_TIMEOUT_S="${E2E_TEST_TIMEOUT_S:-2400}" E2E_EXPECT_TIMEOUT_S="${E2E_EXPECT_TIMEOUT_S:-60}" \
    npx playwright test "e2e/$1.spec.ts" --workers=1 --output="test-results/$1"); then
    failed="$failed $1"
  fi
}

# The order matters: acceptance (M10) and stage2 (N6) read the demo gates.
spec demo
spec acceptance
spec stage2
if [ "${E2E_SCREENSHOTS:-0}" = "1" ]; then
  mkdir -p docs/images
  export E2E_SCREENSHOTS
  spec screenshots
fi
if [ "${E2E_CLIPS:-0}" = "1" ]; then
  export E2E_CLIPS
  spec clips
fi

if [ "${E2E_BENCHMARK:-0}" = "1" ]; then
  step "benchmark: gate duration"
  cd "$HERE"
  if ! STUDIO_PASSWORD="$ADMIN_PASSWORD" python3 "$HERE/scripts/benchmark.py" gate --model "$MODEL" | tee "$OUT/benchmark-gate.txt"; then
    failed="$failed benchmark"
  fi
fi
