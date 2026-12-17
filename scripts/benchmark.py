"""Benchmarks of a running stack: the latency that the gateway adds, and the
duration of a gate.

    python3 scripts/benchmark.py gateway [--n 200]
    STUDIO_PASSWORD=... python3 scripts/benchmark.py gate --model mock

``gateway`` sends n calls to the mock model. For each call, the added
latency is the time that the client measures minus the time with the
provider (header X-Upstream-Seconds). It includes the key check, the rate
limit, the queue and the HTTP hops, not the model.

``gate`` registers the agent ``bench-<model>`` in team ``support`` (or
uses it), creates a version with the model and runs the ``chat`` suite
once. A unique line in the prompt makes a new version, so the gate does
not reuse an earlier result. It needs the demo data (make demo).

Only the Python standard library is used.
"""

from __future__ import annotations

import argparse
import http.cookiejar
import json
import math
import os
import re
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path


class Percentiles:
    """Nearest-rank percentiles of a list of seconds."""

    def __init__(self, values: list[float]) -> None:
        self.values = sorted(values)

    def at(self, share: float) -> float:
        rank = max(1, math.ceil(share * len(self.values)))
        return self.values[rank - 1]

    def line(self, label: str) -> str:
        return (
            f"{label}: n={len(self.values)}  p50={self.at(0.50) * 1000:.1f} ms  "
            f"p95={self.at(0.95) * 1000:.1f} ms  max={self.values[-1] * 1000:.1f} ms"
        )


class GatewayBenchmark:
    UPSTREAM_HEADER = "X-Upstream-Seconds"

    def __init__(self, url: str, key: str, n: int) -> None:
        self.url = url.rstrip("/") + "/v1/chat/completions"
        self.key = key
        self.n = n

    @classmethod
    def admin_key(cls, keys_dir: Path) -> str:
        text = (keys_dir / "admin.env").read_text(encoding="utf-8")
        match = re.search(r"^LLM_API_KEY=(.+)$", text, re.MULTILINE)
        if match is None:
            raise SystemExit(
                f"no LLM_API_KEY in {keys_dir / 'admin.env'}; run make keys"
            )
        return match.group(1).strip()

    def call(self) -> tuple[float, float]:
        body = json.dumps(
            {
                "model": "mock",
                "messages": [{"role": "user", "content": "ping"}],
                "max_tokens": 8,
            }
        ).encode()
        request = urllib.request.Request(
            self.url,
            data=body,
            headers={
                "Authorization": f"Bearer {self.key}",
                "Content-Type": "application/json",
            },
        )
        started = time.perf_counter()
        with urllib.request.urlopen(request, timeout=60) as response:
            response.read()
            elapsed = time.perf_counter() - started
            upstream = float(response.headers[self.UPSTREAM_HEADER])
        return elapsed, upstream

    def run(self) -> list[str]:
        self.call()  # warm-up, not counted
        totals, added = [], []
        for _ in range(self.n):
            elapsed, upstream = self.call()
            totals.append(elapsed)
            added.append(max(0.0, elapsed - upstream))
        return [
            Percentiles(added).line("added by the gateway"),
            Percentiles(totals).line("total (mock model)"),
        ]


class StudioSession:
    """A signed-in session of the studio API (cookie and CSRF token)."""

    def __init__(self, url: str) -> None:
        self.url = url.rstrip("/")
        self.cookies = http.cookiejar.CookieJar()
        self.opener = urllib.request.build_opener(
            urllib.request.HTTPCookieProcessor(self.cookies)
        )
        self.csrf = ""

    def sign_in(self, username: str, password: str) -> None:
        self.send(
            "POST", "/api/v1/auth/login", {"username": username, "password": password}
        )
        self.csrf = next((c.value for c in self.cookies if c.name == "studio_csrf"), "")

    def send(self, method: str, path: str, body: dict | None = None) -> dict:
        request = urllib.request.Request(
            self.url + path,
            method=method,
            data=None if body is None else json.dumps(body).encode(),
            headers={"Content-Type": "application/json", "X-CSRF-Token": self.csrf},
        )
        try:
            with self.opener.open(request, timeout=60) as response:
                return json.loads(response.read() or b"{}")
        except urllib.error.HTTPError as error:
            raise SystemExit(
                f"{method} {path}: HTTP {error.code} {error.read()[:300]!r}"
            ) from None


class GateBenchmark:
    TEAM = "support"
    SUITE = "chat"
    POLL_S = 5

    def __init__(self, session: StudioSession, model: str, timeout_s: int) -> None:
        self.session = session
        self.model = model
        self.timeout_s = timeout_s
        self.agent = "bench-" + re.sub(r"[^a-z0-9-]", "-", model.lower())

    def run(self) -> list[str]:
        base = f"/api/v1/teams/{self.TEAM}/agents"
        agents = {item["slug"] for item in self.session.send("GET", base)}
        if self.agent not in agents:
            self.session.send("POST", base, {"slug": self.agent, "type": "chat"})
        template = (
            "Answer the refund question with yes or no.\n{question}\n"
            f"# benchmark {int(time.time())}"
        )
        version = self.session.send(
            "POST",
            f"{base}/{self.agent}/versions",
            {"model": self.model, "prompt": {"name": self.agent, "template": template}},
        )
        started = time.perf_counter()
        gate = self.session.send(
            "POST",
            f"{base}/{self.agent}/versions/{version['number']}/gates",
            {"suite": self.SUITE, "baseline": None},
        )
        run = self.wait(gate["run_id"])
        seconds = time.perf_counter() - started
        record = self.session.send("GET", f"/api/v1/gates/{gate['id']}")
        items = next(
            (rate["n"] for rate in (record.get("summary") or {}).get("rates", [])), None
        )
        line = (
            f"gate {self.SUITE}@{self.model}: {seconds:.1f} s, run {run['status']}, "
            f"verdict {record.get('verdict')}, items {items}"
        )
        return [line]

    def wait(self, run_id: str) -> dict:
        deadline = time.monotonic() + self.timeout_s
        while True:
            run = self.session.send("GET", f"/api/v1/runs/{run_id}")
            if run["status"] not in ("queued", "running"):
                return run
            if time.monotonic() > deadline:
                raise SystemExit(
                    f"the gate run {run_id} did not finish in {self.timeout_s} s"
                )
            time.sleep(self.POLL_S)


class BenchmarkCommand:
    ROOT = Path(__file__).resolve().parent.parent

    @classmethod
    def parser(cls) -> argparse.ArgumentParser:
        parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
        sub = parser.add_subparsers(dest="kind", required=True)
        gateway = sub.add_parser("gateway", help="latency that the gateway adds")
        gateway.add_argument("--url", default="http://localhost:8080")
        gateway.add_argument("--n", type=int, default=200)
        gate = sub.add_parser("gate", help="duration of one gate of the chat suite")
        gate.add_argument("--url", default="http://localhost:8000")
        gate.add_argument("--model", default="mock")
        gate.add_argument(
            "--username", default=os.environ.get("STUDIO_USERNAME", "admin")
        )
        gate.add_argument("--timeout-s", type=int, default=3600)
        return parser

    @classmethod
    def main(cls) -> int:
        args = cls.parser().parse_args()
        if args.kind == "gateway":
            key = GatewayBenchmark.admin_key(cls.ROOT / "gateway" / "keys")
            lines = GatewayBenchmark(args.url, key, args.n).run()
        else:
            password = os.environ.get("STUDIO_PASSWORD", "")
            if not password:
                raise SystemExit(
                    "set STUDIO_PASSWORD to the password of the studio user"
                )
            session = StudioSession(args.url)
            session.sign_in(args.username, password)
            lines = GateBenchmark(session, args.model, args.timeout_s).run()
        print("\n".join(lines))
        return 0


if __name__ == "__main__":
    sys.exit(BenchmarkCommand.main())
