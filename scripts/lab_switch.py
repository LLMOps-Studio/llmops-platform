"""Starts, stops and guards the lab in this container.

Evenbeam turns a lab on, off, or on only when somebody uses it (Operate,
Labs). It has no access to Docker, so this process runs in the container of
each lab in front of the lab:

- port 8000 (PORT) takes the requests and gives them to the lab;
- port 8010 (LAB_SWITCH_PORT) has GET and PUT /switch for Evenbeam. No port
  of the host leads to it.

A lab that sleeps answers /health and /metrics from here, so a health check
or Prometheus does not wake it. Any other request starts the lab and waits.

Only the standard library: compose mounts this file into the image.
"""

import asyncio
import json
import os
import signal
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import ClassVar


@dataclass(frozen=True)
class Request:
    """The first lines of an HTTP request."""

    method: str
    path: str
    head: bytes

    LIMIT = 64 * 1024
    TIMEOUT_S = 30

    # Checks of the platform: they do not count as use of the lab.
    QUIET = ("/health", "/metrics")

    @classmethod
    async def read(cls, reader: asyncio.StreamReader) -> "Request | None":
        try:
            head = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), cls.TIMEOUT_S)
            method, target, _ = head.split(b"\r\n", 1)[0].decode("latin-1").split(" ")
        except (
            asyncio.IncompleteReadError,
            asyncio.LimitOverrunError,
            ConnectionError,
            TimeoutError,
            ValueError,
        ):
            return None
        return cls(method, target.split("?", 1)[0], head)

    @property
    def quiet(self) -> bool:
        return self.path in self.QUIET

    def forwarded(self, client: str) -> bytes:
        """One request for each connection, so that each request is seen here.
        The lab gets the address of the client from here only."""
        first, *lines = self.head.removesuffix(b"\r\n\r\n").split(b"\r\n")
        kept = [
            line
            for line in lines
            if line.split(b":", 1)[0].strip().lower()
            not in (b"connection", b"keep-alive", b"x-forwarded-for")
        ]
        kept += [b"Connection: close", b"X-Forwarded-For: " + client.encode()]
        return b"\r\n".join([first, *kept]) + b"\r\n\r\n"

    def length(self) -> int:
        for line in self.head.split(b"\r\n")[1:]:
            name, _, value = line.partition(b":")
            if name.strip().lower() == b"content-length" and value.strip().isdigit():
                return int(value)
        return 0


class Answer:
    """A small HTTP answer of the switch itself."""

    REASONS: ClassVar[dict[int, str]] = {
        200: "OK",
        400: "Bad Request",
        404: "Not Found",
    }

    @classmethod
    def json(cls, status: int, body: dict[str, object]) -> bytes:
        return cls.text(status, json.dumps(body), "application/json")

    @classmethod
    def text(cls, status: int, body: str, kind: str = "text/plain") -> bytes:
        data = body.encode()
        reason = cls.REASONS.get(status, "Service Unavailable")
        return (
            f"HTTP/1.1 {status} {reason}\r\nContent-Type: {kind}\r\n"
            f"Content-Length: {len(data)}\r\nConnection: close\r\n\r\n"
        ).encode() + data


class Lab:
    """The process of the lab."""

    HOST = "127.0.0.1"
    START_S = 120.0
    STOP_S = 30.0
    RETRY_S = 3.0

    def __init__(self, command: list[str], port: int) -> None:
        self._command = command
        self.port = port
        self._process: asyncio.subprocess.Process | None = None
        self._lock = asyncio.Lock()
        self._ready = False
        self._not_before = 0.0

    @property
    def alive(self) -> bool:
        return self._process is not None and self._process.returncode is None

    @property
    def running(self) -> bool:
        return self.alive and self._ready

    async def start(self) -> bool:
        """False: the lab did not come up in time."""
        async with self._lock:
            if self.running:
                return True
            if not self.alive:
                await asyncio.sleep(max(0.0, self._not_before - time.monotonic()))
                self._ready = False
                self._not_before = time.monotonic() + self.RETRY_S
                self._process = await asyncio.create_subprocess_exec(*self._command)
            end = time.monotonic() + self.START_S
            while self.alive and time.monotonic() < end:
                if await self._answers():
                    self._ready = True
                    return True
                await asyncio.sleep(0.2)
            return False

    async def stop(self) -> None:
        async with self._lock:
            process, self._ready = self._process, False
            if process is None or process.returncode is not None:
                return
            process.terminate()
            try:
                await asyncio.wait_for(process.wait(), self.STOP_S)
            except TimeoutError:
                process.kill()
                await process.wait()

    def memory_mb(self) -> int | None:
        """The memory that the lab holds now."""
        if not self.running or self._process is None:
            return None
        try:
            status = Path(f"/proc/{self._process.pid}/status").read_text()
        except OSError:
            return None
        for line in status.splitlines():
            if line.startswith("VmRSS:"):
                return round(int(line.split()[1]) / 1024)
        return None

    async def _answers(self) -> bool:
        try:
            _, writer = await asyncio.open_connection(self.HOST, self.port)
        except OSError:
            return False
        writer.close()
        return True


class LabSwitch:
    ALWAYS, NEEDED, OFF = "always", "needed", "off"
    MODES = (ALWAYS, NEEDED, OFF)
    TICK_S = 1.0

    def __init__(self, lab: Lab, port: int, switch_port: int) -> None:
        self._lab = lab
        self._port = port
        self._switch_port = switch_port
        self._mode = self.ALWAYS
        self._sleep_after_s = 900.0
        self._last_use = time.monotonic()
        self._in_use = 0
        self._changed = asyncio.Event()

    @classmethod
    def from_env(cls) -> "LabSwitch":
        module = os.environ.get("APP_MODULE")
        if not module:
            sys.exit("APP_MODULE env var is required")
        inner = int(os.environ.get("LAB_INNER_PORT", "8001"))
        command = [
            *("uvicorn", module, "--host", Lab.HOST, "--port", str(inner)),
            *("--proxy-headers", "--forwarded-allow-ips", Lab.HOST),
        ]
        return cls(
            Lab(command, inner),
            int(os.environ.get("PORT", "8000")),
            int(os.environ.get("LAB_SWITCH_PORT", "8010")),
        )

    async def run(self) -> None:
        stopped = asyncio.Event()
        loop = asyncio.get_running_loop()
        for name in (signal.SIGTERM, signal.SIGINT):
            loop.add_signal_handler(name, stopped.set)
        servers = [
            await asyncio.start_server(
                self._serve, "0.0.0.0", self._port, limit=Request.LIMIT
            ),
            await asyncio.start_server(self._control, "0.0.0.0", self._switch_port),
        ]
        keeper = asyncio.create_task(self._keep())
        try:
            await stopped.wait()
        finally:
            for server in servers:
                server.close()
            keeper.cancel()
            await asyncio.gather(keeper, return_exceptions=True)
            await self._lab.stop()

    async def _keep(self) -> None:
        """Brings the lab to its mode, also after the lab crashed."""
        while True:
            if self._mode == self.ALWAYS and not self._lab.running:
                await self._lab.start()
            elif self._lab.alive and (self._mode == self.OFF or self._idle):
                await self._lab.stop()
            self._changed.clear()
            try:
                await asyncio.wait_for(self._changed.wait(), self.TICK_S)
            except TimeoutError:
                continue

    @property
    def _idle(self) -> bool:
        return (
            self._mode == self.NEEDED
            and self._in_use == 0
            and time.monotonic() - self._last_use >= self._sleep_after_s
        )

    async def _serve(
        self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter
    ) -> None:
        try:
            request = await Request.read(reader)
            if request is None:
                return
            if request.quiet:
                await self._check(request, reader, writer)
                return
            self._in_use += 1
            try:
                await self._use(request, reader, writer)
            finally:
                self._in_use -= 1
                self._last_use = time.monotonic()
        except ConnectionError:
            pass
        finally:
            writer.close()

    async def _check(
        self,
        request: Request,
        reader: asyncio.StreamReader,
        writer: asyncio.StreamWriter,
    ) -> None:
        if self._lab.running:
            await self._forward(request, reader, writer)
        elif self._mode != self.NEEDED:
            state = "off" if self._mode == self.OFF else "starting"
            writer.write(Answer.json(503, {"status": state}))
        elif request.path == "/metrics":
            writer.write(Answer.text(200, ""))
        else:
            writer.write(Answer.json(200, {"status": "healthy", "asleep": True}))
        await writer.drain()

    async def _use(
        self,
        request: Request,
        reader: asyncio.StreamReader,
        writer: asyncio.StreamWriter,
    ) -> None:
        if self._mode == self.OFF:
            detail = "An admin turned this lab off (Operate, Labs)."
        elif await self._lab.start():
            await self._forward(request, reader, writer)
            return
        else:
            detail = "The lab did not start. Read the log of its container."
        writer.write(Answer.json(503, {"detail": detail}))
        await writer.drain()

    async def _forward(
        self,
        request: Request,
        reader: asyncio.StreamReader,
        writer: asyncio.StreamWriter,
    ) -> None:
        client = str(writer.get_extra_info("peername")[0])
        try:
            lab_reader, lab_writer = await asyncio.open_connection(
                Lab.HOST, self._lab.port
            )
        except OSError:
            writer.write(Answer.json(503, {"detail": "The lab does not answer."}))
            await writer.drain()
            return
        lab_writer.write(request.forwarded(client))
        upload = asyncio.create_task(self._copy(reader, lab_writer))
        try:
            await self._copy(lab_reader, writer)
        finally:
            upload.cancel()
            await asyncio.gather(upload, return_exceptions=True)
            lab_writer.close()

    @staticmethod
    async def _copy(source: asyncio.StreamReader, target: asyncio.StreamWriter) -> None:
        while data := await source.read(64 * 1024):
            target.write(data)
            await target.drain()

    async def _control(
        self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter
    ) -> None:
        try:
            request = await Request.read(reader)
            if request is None:
                return
            if request.path != "/switch" or request.method not in ("GET", "PUT"):
                writer.write(Answer.json(404, {"detail": "GET or PUT /switch"}))
            elif request.method == "PUT" and not await self._set(request, reader):
                writer.write(Answer.json(400, {"detail": "mode and sleep_after_s"}))
            else:
                writer.write(Answer.json(200, self._state()))
            await writer.drain()
        except (ConnectionError, asyncio.IncompleteReadError):
            pass
        finally:
            writer.close()

    async def _set(self, request: Request, reader: asyncio.StreamReader) -> bool:
        length = request.length()
        if not 0 < length <= 4096:
            return False
        try:
            body = json.loads(await reader.readexactly(length))
            mode, sleep = body["mode"], float(body["sleep_after_s"])
        except (ValueError, KeyError, TypeError):
            return False
        if mode not in self.MODES or not sleep > 0:
            return False
        if mode != self._mode:
            self._last_use = time.monotonic()
        self._mode, self._sleep_after_s = mode, sleep
        self._changed.set()
        return True

    def _state(self) -> dict[str, object]:
        return {
            "mode": self._mode,
            "running": self._lab.running,
            "memory_mb": self._lab.memory_mb(),
            "sleep_after_s": self._sleep_after_s,
        }


if __name__ == "__main__":
    asyncio.run(LabSwitch.from_env().run())
