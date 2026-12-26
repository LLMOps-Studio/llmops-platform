#!/bin/sh
# End-to-end test on a new, empty stack: build the images from the
# branches, start every service, load the demo data, run the Playwright
# specs one time, then remove the test stack.
#
# Usage (from this folder):
#   scripts/e2e.sh            all steps in one run (make e2e; CI)
#   scripts/e2e.sh up         new test stack with the demo data; it stays
#                             (make e2e-up)
#   scripts/e2e.sh spec NAME  one step on the test stack (make e2e-spec
#                             SPEC=NAME): demo, acceptance, stage2, stage3,
#                             stage4,
#                             screenshots, clips or benchmark. Run demo
#                             first: the other specs read its gates.
#   scripts/e2e.sh down       remove the test stack (make e2e-down)
#
# The test stack is a compose project of its own (E2E_PROJECT) with its own
# volumes and image names. The volumes of your stack (evenbeam_*)
# are not changed: the models are copied from your Ollama volume, so the
# test does not download them again. Your stack must be stopped first
# (make down), because both stacks use the same container names and ports.
#
# Settings:
#   E2E_PROJECT      compose project of the test stack (default evenbeam-e2e)
#   E2E_MODEL        model of the demo versions and the specs
#                    (default llama3.2:3b; "mock": the gateway's mock model;
#                    groq-<name>: a Groq model, no local Ollama; needs
#                    GROQ_API_KEY in .env. The free Groq plan gives 100
#                    requests a day and 10 a minute for each model:
#                    groq-qwen3.8-27b, groq-gpt-oss-20b, groq-gpt-oss-120b)
#   E2E_JUDGE_MODEL  Groq mode: the model of calls that name no model (the
#                    LLM judge of the labs). Default: E2E_MODEL. Another
#                    model takes these requests off the daily limit of
#                    E2E_MODEL. Set it at "up".
#   E2E_SPEC_MODELS  model of some specs, for example
#                    "stage2=groq-qwen3.8-27b,stage3=groq-gpt-oss-20b".
#                    Another model for each spec spreads the requests over
#                    the daily limits of the models. demo and acceptance
#                    use E2E_MODEL: M10 reads the demo gates of that model.
#   E2E_GATE_ROWS    items of the small set that the gates of the specs
#                    read (e2e/GateRows.ts). Groq mode: default 10; else
#                    none, so the gates read the full suites.
#   E2E_UI_DIR       evenbeam-ui folder with the specs
#                    (default ../evenbeam-ui)
#   E2E_SCREENSHOTS  1: also write the README screenshots to docs/images
#   E2E_CLIPS        1: also record the promo clips (e2e/clips.spec.ts;
#                    WebM files in ../media/clips)
#   E2E_BENCHMARK    1: also measure the gate duration (scripts/benchmark.py)
#   E2E_TEST_TIMEOUT_S, E2E_EXPECT_TIMEOUT_S  time of one test and of one
#                    check (default 2400 and 60 s: a real model on a small
#                    machine is slow)
#   E2E_PROFILES     compose profiles of the test stack, for a small computer
#                    (default: all). Without mlflow, also set
#                    STACK_MLFLOW_URI=file:///tmp/mlruns.
#   E2E_KEEP         1: keep the test stack after the run, to look at it
#   E2E_OLLAMA_FROM  volume to copy the models from
#                    (default evenbeam_ollama_data, when it exists)
#   E2E_OUT          folder for the logs (default e2e-results)
#   STUDIO_REF, STUDIO_UI_REF, GATEWAY_REF, REPO_REFS, GIT_REF: the
#   branches to build (see README, "Test a pull request").
#
# Every spec runs, also after a failure, so one run shows all failures.
# Exit code: 0 when every step passed.
set -eu

MODE="${1:-all}"
[ $# -gt 0 ] && shift
PROJECT="${E2E_PROJECT:-evenbeam-e2e}"
MODEL="${E2E_MODEL:-llama3.2:3b}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
UI_DIR="$(cd "${E2E_UI_DIR:-$HERE/../evenbeam-ui}" && pwd)"
OUT="${E2E_OUT:-$HERE/e2e-results}"
PROFILES="${E2E_PROFILES:-ollama,lab-prompt,lab-schema,lab-review,lab-memory,lab-rag,mlflow,monitoring}"

case "$PROJECT" in
  evenbeam | evenbeam-platform | llmops-platform)
    echo "E2E_PROJECT must not be $PROJECT: the test removes its volumes." >&2
    exit 2
    ;;
esac

export COMPOSE_PROJECT_NAME="$PROJECT"
export COMPOSE_PROFILES="$PROFILES"
export PYTHON_IMAGE="$PROJECT-python:latest"
export GATEWAY_IMAGE="$PROJECT-gateway:latest"
export UI_IMAGE="$PROJECT-ui:latest"
export DEMO_MODEL="$MODEL"
cd "$HERE"
mkdir -p "$OUT"
failed=""
# A real model gives the verdicts that demo.spec checks (v1 FAIL, v2 PASS).
real=0
[ "$MODEL" != "mock" ] && real=1

# A Groq model: the calls go to api.groq.com, so the local Ollama does not
# run and this machine only runs the services (docker-compose.groq.yml).
GROQ=0
case "$MODEL" in
  groq-*)
    GROQ=1
    export COMPOSE_FILE="docker-compose.yml:docker-compose.groq.yml"
    export COMPOSE_PROFILES="lab-prompt,lab-schema,lab-review,lab-memory,lab-rag,mlflow,monitoring"
    export GROQ_MODEL="${E2E_JUDGE_MODEL:-$MODEL}"
    # The free plan gives 100 requests a day for each model, and a chat gate
    # of the full suite sends 80 (160 with a baseline). The specs give their
    # gates a small set of E2E_GATE_ROWS items (e2e/GateRows.ts). These gates
    # end with NOT_ENOUGH_DATA, so the verdict checks need the local model.
    export E2E_GATE_ROWS="${E2E_GATE_ROWS:-10}"
    real=0
    ;;
esac

step() {
  echo
  echo "=== $1"
}

# The containers have fixed names (evenbeam_*) in every project:
# only a stack of another project blocks the test stack.
check_free() {
  if docker ps --filter name=evenbeam_ --format '{{.Label "com.docker.compose.project"}}' | grep -qvx "$PROJECT"; then
    echo "Another stack runs (containers evenbeam_*). Stop it first: make down." >&2
    exit 2
  fi
}

save_logs() {
  docker compose ps -a > "$OUT/services.txt" 2>&1 || true
  docker compose logs --no-color > "$OUT/stack.log" 2>&1 || true
  echo "Logs: $OUT/stack.log; Playwright traces: $UI_DIR/test-results"
}

down() {
  step "remove the test stack"
  docker compose down -v --remove-orphans >/dev/null 2>&1 || true
}

up() {
  check_free
  if [ "$GROQ" = "1" ] && ! grep -q '^GROQ_API_KEY=.' .env 2>/dev/null; then
    echo "Set GROQ_API_KEY in .env first (free key: https://console.groq.com/keys)." >&2
    exit 2
  fi
  step "new test stack $PROJECT (model $MODEL)"
  docker compose down -v --remove-orphans >/dev/null 2>&1 || true
  python3 scripts/gateway_keys.py
  python3 scripts/stack_secrets.py

  source_volume="${E2E_OLLAMA_FROM:-evenbeam_ollama_data}"
  if [ "$MODEL" != "mock" ] && [ "$GROQ" = "0" ] && docker volume inspect "$source_volume" >/dev/null 2>&1; then
    step "copy the models from $source_volume (read only)"
    docker volume create "${PROJECT}_ollama_data" >/dev/null
    docker run --rm -v "$source_volume:/from:ro" -v "${PROJECT}_ollama_data:/to" alpine sh -c 'cp -a /from/. /to/'
  fi

  step "build from the branches"
  # The Python services share one image. Build it with one service first:
  # parallel builds of a new image name fail with "already exists".
  REPO_HEADS="$(sh scripts/repo_heads.sh)"
  STUDIO_HEAD="$(sh scripts/repo_heads.sh studio)"
  export REPO_HEADS STUDIO_HEAD
  docker compose build studio-core
  docker compose build
  echo "studio: ${STUDIO_REF:-main}, ui: ${STUDIO_UI_REF:-main}, gateway: ${GATEWAY_REF:-main}, others: ${REPO_REFS:-${GIT_REF:-main}}"

  step "start every service"
  docker compose up -d
  sh scripts/wait_for.sh http://localhost:8000/health 600
  sh scripts/wait_for.sh http://localhost:5173/ 120

  step "demo data"
  if [ "$MODEL" != "mock" ] && [ "$GROQ" = "0" ]; then
    docker compose exec -T ollama ollama pull "$MODEL"
  fi
  docker compose exec -T -e STUDIO_DEMO_MODEL="$MODEL" studio-core python -m evenbeam.demo
}

admin_password() {
  sed -n 's/^STUDIO_ADMIN_PASSWORD=//p' secrets/studio.env
}

# The model of one spec: its entry in E2E_SPEC_MODELS, else E2E_MODEL.
spec_model() {
  for pair in $(echo "${E2E_SPEC_MODELS:-}" | tr ',' ' '); do
    if [ "${pair%%=*}" = "$1" ]; then
      echo "${pair#*=}"
      return
    fi
  done
  echo "$MODEL"
}

# One step on the running test stack; a failure goes to $failed.
spec() {
  name="$1"
  if [ "$name" = "benchmark" ]; then
    step "benchmark: gate duration"
    if ! STUDIO_PASSWORD="$(admin_password)" python3 "$HERE/scripts/benchmark.py" gate --model "$MODEL" | tee "$OUT/benchmark-gate.txt"; then
      failed="$failed benchmark"
    fi
    return
  fi
  if [ ! -f "$UI_DIR/e2e/$name.spec.ts" ]; then
    echo "No spec $name: use demo, acceptance, stage2, stage3, stage4, v11, screenshots, clips or benchmark." >&2
    exit 2
  fi
  spec_model="$(spec_model "$name")"
  step "spec $name ($spec_model)"
  [ "$name" = "screenshots" ] && mkdir -p docs/images
  if ! (cd "$UI_DIR" && E2E_BASE_URL=http://localhost:5173 E2E_PASSWORD="$(cd "$HERE" && admin_password)" E2E_MODEL="$spec_model" \
    E2E_REAL="$real" E2E_PLATFORM_DIR="$HERE" E2E_SCREENSHOT_DIR="$HERE/docs/images" \
    E2E_SCREENSHOTS="$([ "$name" = "screenshots" ] && echo 1 || echo "${E2E_SCREENSHOTS:-0}")" \
    E2E_CLIPS="$([ "$name" = "clips" ] && echo 1 || echo "${E2E_CLIPS:-0}")" \
    E2E_TEST_TIMEOUT_S="${E2E_TEST_TIMEOUT_S:-2400}" E2E_EXPECT_TIMEOUT_S="${E2E_EXPECT_TIMEOUT_S:-60}" \
    npx playwright test "e2e/$name.spec.ts" --workers=1 --output="test-results/$name"); then
    failed="$failed $name"
  fi
}

report() {
  if [ -n "$failed" ]; then
    # A stack that is gone has no logs: "all" saved them before.
    [ "$MODE" = "all" ] || save_logs
    echo
    echo "FAILED:$failed"
    exit 1
  fi
  echo
  echo "PASSED"
}

case "$MODE" in
  up)
    trap 'status=$?; [ "$status" -eq 0 ] || save_logs' EXIT
    up
    trap - EXIT
    echo "The test stack runs: http://localhost:5173. Next: make e2e-spec SPEC=demo"
    ;;
  spec)
    [ $# -gt 0 ] || { echo "Give a spec: demo, acceptance, stage2, stage3, stage4, v11, screenshots, clips or benchmark." >&2; exit 2; }
    curl -fsS -o /dev/null http://localhost:8000/health || { echo "No test stack runs: make e2e-up first." >&2; exit 2; }
    for name in "$@"; do spec "$name"; done
    report
    ;;
  down)
    down
    ;;
  all)
    trap 'status=$?; [ "$status" -eq 0 ] || save_logs' EXIT
    up
    trap - EXIT
    # The order matters: acceptance (M10), stage2 (N6) and stage3 (S5) read
    # the demo gates.
    for name in demo acceptance stage2 stage3 stage4 v11; do spec "$name"; done
    [ "${E2E_SCREENSHOTS:-0}" = "1" ] && spec screenshots
    [ "${E2E_CLIPS:-0}" = "1" ] && spec clips
    [ "${E2E_BENCHMARK:-0}" = "1" ] && spec benchmark
    [ -z "$failed" ] || save_logs
    [ "${E2E_KEEP:-0}" = "1" ] || down
    report
    ;;
  *)
    echo "Usage: scripts/e2e.sh [all | up | spec NAME... | down]" >&2
    exit 2
    ;;
esac
