"""Tests of lab_switch.py: python3 scripts/test_lab_switch.py"""

import asyncio
import json
import socket
import sys
import time
import unittest

from lab_switch import Lab, LabSwitch

LAB = """
import http.server, json, sys, time
class H(http.server.BaseHTTPRequestHandler):
    def answer(self):
        size = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(size).decode()
        if self.path == "/slow":
            time.sleep(1.5)
        data = json.dumps({"path": self.path, "body": body,
                           "client": self.headers.get_all("X-Forwarded-For")}).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    do_GET = do_POST = answer
    def log_message(self, *args): pass
http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
"""


class LabSwitchTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self) -> None:
        inner, self.port, self.control = (self.free_port() for _ in range(3))
        self.lab = Lab([sys.executable, "-c", LAB, str(inner)], inner)
        self.switch = LabSwitch(self.lab, self.port, self.control)
        self.switch.TICK_S = 0.05
        self.lab.RETRY_S = 0.1
        self.task = asyncio.create_task(self.switch.run())
        await self.until(True)

    async def asyncTearDown(self) -> None:
        self.task.cancel()
        await asyncio.gather(self.task, return_exceptions=True)
        self.switch._mode = LabSwitch.OFF
        await self.lab.stop()

    @staticmethod
    def free_port() -> int:
        with socket.socket() as found:
            found.bind(("127.0.0.1", 0))
            return found.getsockname()[1]

    async def until(self, running: bool) -> None:
        end = time.monotonic() + 10
        while self.lab.running != running:
            self.assertLess(time.monotonic(), end, "the lab did not change")
            await asyncio.sleep(0.02)

    async def send(
        self, port: int, method: str, path: str, body: str = "", extra: str = ""
    ) -> tuple[int, str]:
        reader, writer = await asyncio.open_connection("127.0.0.1", port)
        writer.write(
            f"{method} {path} HTTP/1.1\r\nHost: lab\r\n{extra}"
            f"Content-Length: {len(body)}\r\n\r\n{body}".encode()
        )
        answer = (await asyncio.wait_for(reader.read(), 15)).decode()
        writer.close()
        head, _, text = answer.partition("\r\n\r\n")
        return int(head.split()[1]), text

    async def mode(self, mode: str, sleep_after_s: float = 60) -> dict[str, object]:
        body = json.dumps({"mode": mode, "sleep_after_s": sleep_after_s})
        status, text = await self.send(self.control, "PUT", "/switch", body)
        self.assertEqual(status, 200)
        return json.loads(text)

    async def test_gives_the_request_to_the_lab(self) -> None:
        body = "x" * 300_000
        status, text = await self.send(
            self.port, "POST", "/run", body, "X-Forwarded-For: 6.6.6.6\r\n"
        )
        answer = json.loads(text)
        self.assertEqual((status, answer["body"]), (200, body))
        self.assertEqual(answer["client"], ["127.0.0.1"])

    async def test_reports_the_memory(self) -> None:
        _, text = await self.send(self.control, "GET", "/switch")
        state = json.loads(text)
        self.assertTrue(state["running"])
        self.assertGreater(state["memory_mb"], 0)

    async def test_off_stops_the_lab_and_refuses(self) -> None:
        await self.mode("off")
        await self.until(False)
        self.assertEqual((await self.send(self.port, "GET", "/run"))[0], 503)
        self.assertEqual((await self.send(self.port, "GET", "/health"))[0], 503)
        self.assertFalse(self.lab.running)
        await self.mode("always")
        await self.until(True)

    async def test_sleeps_and_wakes_for_a_request_only(self) -> None:
        await self.mode("needed", 0.3)
        await self.until(False)
        for path in ("/health", "/metrics"):
            self.assertEqual((await self.send(self.port, "GET", path))[0], 200)
        self.assertFalse(self.lab.running)
        self.assertEqual((await self.send(self.port, "GET", "/run"))[0], 200)

    async def test_does_not_sleep_during_a_request(self) -> None:
        await self.mode("needed", 0.2)
        status, _ = await self.send(self.port, "GET", "/slow")
        self.assertEqual(status, 200)
        await self.until(False)

    async def test_starts_again_after_a_crash(self) -> None:
        self.lab._process.kill()
        await self.until(False)
        await self.until(True)

    async def test_refuses_a_wrong_change(self) -> None:
        for body in ("", "[]", '{"mode": "x", "sleep_after_s": 5}'):
            status, _ = await self.send(self.control, "PUT", "/switch", body)
            self.assertEqual(status, 400)
        self.assertEqual((await self.send(self.control, "GET", "/"))[0], 404)


if __name__ == "__main__":
    unittest.main()
