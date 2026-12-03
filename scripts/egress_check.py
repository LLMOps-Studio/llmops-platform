"""Egress checks that run inside a stack container (studio-core).

``scripts/egress_test.sh`` starts the stack on a network without internet
access, then sends this file to ``python -`` in the studio-core container.
Only the Python standard library is used.

Checks:

- the gateway, every lab and MLflow are healthy;
- an LLM call through the gateway succeeds (mock model);
- the gateway refuses a remote provider (HTTP 403);
- no container can open a connection to the internet.
"""

from __future__ import annotations

import json
import os
import socket
import sys
import time
import urllib.error
import urllib.request
from collections.abc import Callable
from functools import partial


class EgressCheck:
    GATEWAY = "http://gateway:8080"
    HEALTH_URLS = {
        "gateway": f"{GATEWAY}/health",
        "rag-lab": "http://rag-lab:8000/health",
        "promptops-lab": "http://promptops-lab:8000/health",
        "schema-lab": "http://schema-lab:8000/health",
        "review-lab": "http://review-lab:8000/health",
        "memory-lab": "http://memory-lab:8000/health",
        "mlflow": "http://mlflow:5000/health",
    }
    INTERNET_HOSTS = ("1.1.1.1", "8.8.8.8")
    # Services start in any order (MLflow migrates its database first).
    STARTUP_WAIT_S = 180
    REQUEST_TIMEOUT_S = 10

    def __init__(self, api_key: str) -> None:
        self.api_key = api_key
        self.failures = 0

    @classmethod
    def main(cls) -> int:
        check = cls(os.environ.get("LLM_API_KEY", ""))
        check.run_all()
        if check.failures:
            print(f"\n{check.failures} egress check(s) failed.")
            return 1
        print("\nAll egress checks passed.")
        return 0

    def run_all(self) -> None:
        for name, url in self.HEALTH_URLS.items():
            self._run(
                f"{name} is healthy without internet", partial(self._healthy, url)
            )
        self._run("LLM call through the gateway succeeds", self._llm_call)
        self._run("gateway refuses a remote provider (403)", self._remote_blocked)
        self._run("containers cannot open internet connections", self._no_internet)

    def _run(self, name: str, check: Callable[[], None]) -> None:
        try:
            check()
        except Exception as exc:  # noqa: BLE001 - every failure is reported
            self.failures += 1
            print(f"FAIL  {name}: {exc}")
        else:
            print(f"PASS  {name}")

    def _healthy(self, url: str) -> None:
        deadline = time.monotonic() + self.STARTUP_WAIT_S
        while True:
            try:
                status, _ = self._request(url)
                if status == 200:
                    return
                error: Exception = AssertionError(f"HTTP {status}")
            except (urllib.error.URLError, OSError) as exc:
                error = exc
            if time.monotonic() > deadline:
                raise error
            time.sleep(3)

    def _llm_call(self) -> None:
        status, body = self._chat("mock")
        if status != 200 or "mock answer" not in body:
            raise AssertionError(f"HTTP {status}: {body[:200]}")

    def _remote_blocked(self) -> None:
        try:
            self._chat("groq-llama-3.3-70b")
        except urllib.error.HTTPError as exc:
            if exc.code == 403:
                return
            raise AssertionError(f"expected HTTP 403, got {exc.code}") from exc
        raise AssertionError("the remote provider was not blocked")

    def _no_internet(self) -> None:
        for host in self.INTERNET_HOSTS:
            try:
                socket.create_connection((host, 443), timeout=4).close()
            except OSError:
                continue
            raise AssertionError(f"connection to {host}:443 succeeded")

    def _chat(self, model: str) -> tuple[int, str]:
        body = {"model": model, "messages": [{"role": "user", "content": "ping"}]}
        return self._request(
            f"{self.GATEWAY}/v1/chat/completions",
            data=json.dumps(body).encode(),
            headers={
                "Authorization": f"Bearer {self.api_key}",
                "Content-Type": "application/json",
            },
        )

    def _request(
        self,
        url: str,
        data: bytes | None = None,
        headers: dict[str, str] | None = None,
    ) -> tuple[int, str]:
        request = urllib.request.Request(url, data=data, headers=headers or {})
        with urllib.request.urlopen(
            request, timeout=self.REQUEST_TIMEOUT_S
        ) as response:
            return response.status, response.read().decode()


if __name__ == "__main__":
    sys.exit(EgressCheck.main())
