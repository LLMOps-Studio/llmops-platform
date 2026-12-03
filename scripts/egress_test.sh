#!/usr/bin/env bash
# Egress test: run the stack without internet access and prove that it works.
#
# 1. Starts the stack on an internal network (docker-compose.egress-test.yml).
# 2. From inside studio-core, checks: the gateway and every lab are healthy,
#    an LLM call through the gateway succeeds, and a connection to the
#    internet fails.
# 3. Checks that the gateway refuses a remote provider (HTTP 403).
#
# Build the images first (they download code). Usage:
#   ./scripts/egress_test.sh            # uses docker-compose.yml
#   COMPOSE_EXTRA="-f docker-compose.ci.yml" ./scripts/egress_test.sh
set -uo pipefail
cd "$(dirname "$0")/.."
FILES="-f docker-compose.yml ${COMPOSE_EXTRA:-} -f docker-compose.egress-test.yml"
DC="docker compose $FILES"

./scripts/init_gateway_keys.sh >/dev/null
# The network must be created again with internal: true.
docker compose -f docker-compose.yml ${COMPOSE_EXTRA:-} down --remove-orphans >/dev/null 2>&1
$DC up -d --no-build || exit 1

echo "Waiting for studio-core..."
for i in $(seq 1 40); do
  $DC exec -T studio-core python -c "import urllib.request;urllib.request.urlopen('http://localhost:8000/health',timeout=3)" >/dev/null 2>&1 && break
  sleep 3
done

$DC exec -T studio-core python - <<'PY'
import json, os, socket, sys, time, urllib.error, urllib.request

KEY = os.environ.get("LLM_API_KEY", "")
fails = 0

def get(url, headers=None, data=None, timeout=10):
    req = urllib.request.Request(url, data=data, headers=headers or {})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.status, r.read().decode()

def check(name, fn):
    global fails
    try:
        fn()
        print(f"PASS  {name}")
    except Exception as exc:  # noqa: BLE001 - report every failure
        fails += 1
        print(f"FAIL  {name}: {exc}")

def healthy(url, wait_s=180):
    # Services start in any order (MLflow migrates its database first), so
    # retry until the deadline before the check fails.
    def run():
        deadline = time.monotonic() + wait_s
        while True:
            try:
                status, _ = get(url)
                assert status == 200, status
                return
            except Exception:  # noqa: BLE001 - retry any start-up error
                if time.monotonic() > deadline:
                    raise
                time.sleep(3)
    return run

for name, url in [
    ("gateway", "http://gateway:8080/health"),
    ("rag-lab", "http://rag-lab:8000/health"),
    ("promptops-lab", "http://promptops-lab:8000/health"),
    ("schema-lab", "http://schema-lab:8000/health"),
    ("review-lab", "http://review-lab:8000/health"),
    ("memory-lab", "http://memory-lab:8000/health"),
    ("mlflow", "http://mlflow:5000/health"),
]:
    check(f"{name} is healthy without internet", healthy(url))

def llm_call():
    body = json.dumps({"model": "mock", "messages": [{"role": "user", "content": "ping"}]})
    status, out = get(
        "http://gateway:8080/v1/chat/completions",
        headers={"Authorization": f"Bearer {KEY}", "Content-Type": "application/json"},
        data=body.encode(),
    )
    assert status == 200 and "mock answer" in out, out[:200]
check("LLM call through the gateway succeeds", llm_call)

def remote_blocked():
    body = json.dumps({"model": "groq-llama-3.3-70b", "messages": [{"role": "user", "content": "x"}]})
    try:
        get(
            "http://gateway:8080/v1/chat/completions",
            headers={"Authorization": f"Bearer {KEY}", "Content-Type": "application/json"},
            data=body.encode(),
        )
    except urllib.error.HTTPError as e:
        assert e.code == 403, e.code
        return
    raise AssertionError("remote provider was not blocked")
check("gateway refuses a remote provider (403)", remote_blocked)

def no_internet():
    for host in ("1.1.1.1", "8.8.8.8"):
        try:
            socket.create_connection((host, 443), timeout=4).close()
        except OSError:
            continue
        raise AssertionError(f"connection to {host}:443 succeeded")
check("containers cannot open internet connections", no_internet)

print(f"\n{'All egress checks passed.' if fails == 0 else f'{fails} egress check(s) failed.'}")
sys.exit(1 if fails else 0)
PY
RESULT=$?
# Return to the normal network.
$DC down --remove-orphans >/dev/null 2>&1
exit $RESULT
