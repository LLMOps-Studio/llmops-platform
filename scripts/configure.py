"""Choose the services of the stack for this computer.

Shows the memory and the GPU, asks for a stack and writes the
COMPOSE_PROFILES line of .env. The other lines of .env do not change and
are not shown. `make up` then starts the chosen profiles.

    python3 scripts/configure.py                      # asks
    python3 scripts/configure.py --profiles core,ollama,lab-prompt
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Profile:
    name: str
    title: str
    # Approximate memory of its containers, without the model.
    memory_gb: float


class HostInfo:
    """Memory and GPU of this computer, as far as it can tell."""

    MEMINFO = Path("/proc/meminfo")

    def memory_gb(self) -> float | None:
        if not self.MEMINFO.is_file():
            return None
        for line in self.MEMINFO.read_text(encoding="utf-8").splitlines():
            if line.startswith("MemTotal:"):
                return int(line.split()[1]) / 1024 / 1024
        return None

    def gpu(self) -> str | None:
        if shutil.which("nvidia-smi") is None:
            return None
        try:
            result = subprocess.run(
                ["nvidia-smi", "--query-gpu=name,memory.total", "--format=csv,noheader"],
                capture_output=True,
                text=True,
                timeout=10,
                check=True,
            )
        except (OSError, subprocess.SubprocessError):
            return None
        return result.stdout.strip().splitlines()[0] if result.stdout.strip() else None


class EnvFile:
    """Changes one line of a .env file and keeps every other line."""

    KEY = "COMPOSE_PROFILES"

    def __init__(self, path: Path) -> None:
        self.path = path

    def write_profiles(self, profiles: list[str]) -> None:
        lines = (
            self.path.read_text(encoding="utf-8").splitlines()
            if self.path.is_file()
            else []
        )
        kept = [line for line in lines if not line.startswith(f"{self.KEY}=")]
        kept.append(f"{self.KEY}={','.join(profiles)}")
        self.path.write_text("\n".join(kept) + "\n", encoding="utf-8")


class Configurator:
    PROFILES = (
        Profile("ollama", "Local models (Ollama). Not needed with Groq only", 1.0),
        Profile("lab-prompt", "Prompt lab", 0.5),
        Profile("lab-schema", "Schema lab (extraction)", 0.5),
        Profile("lab-review", "Review lab (code review)", 0.7),
        Profile("lab-memory", "Memory lab (+ ChromaDB)", 1.0),
        Profile("lab-rag", "RAG lab (+ ChromaDB)", 1.2),
        Profile("mlflow", "MLflow experiment tracking", 0.6),
        Profile("monitoring", "Prometheus and Grafana", 0.5),
    )
    CORE_GB = 2.5
    STACKS = {
        "lite": ["core", "ollama", "lab-prompt"],
        "full": ["core"] + [profile.name for profile in PROFILES],
    }

    def __init__(self, env_file: EnvFile, host: HostInfo) -> None:
        self.env_file = env_file
        self.host = host
        self.names = {profile.name for profile in self.PROFILES}

    @classmethod
    def main(cls) -> int:
        parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
        parser.add_argument("--profiles", help="comma-separated; no questions")
        parser.add_argument(
            "--env-file",
            type=Path,
            default=Path(__file__).resolve().parent.parent / ".env",
        )
        args = parser.parse_args()
        configurator = cls(EnvFile(args.env_file), HostInfo())
        try:
            profiles = (
                configurator.parse(args.profiles)
                if args.profiles is not None
                else configurator.ask()
            )
        except ValueError as error:
            print(error, file=sys.stderr)
            return 2
        configurator.env_file.write_profiles(profiles)
        print(f"COMPOSE_PROFILES={','.join(profiles)} written to {args.env_file}.")
        print("Start the stack with: make up")
        return 0

    def parse(self, text: str) -> list[str]:
        chosen = [item.strip() for item in text.split(",") if item.strip()]
        unknown = [item for item in chosen if item != "core" and item not in self.names]
        if unknown:
            raise ValueError(
                f"Unknown profile(s): {', '.join(unknown)}. "
                f"Known: core, {', '.join(sorted(self.names))}."
            )
        # The core services always run; "core" keeps the list not empty.
        return ["core"] + [item for item in chosen if item != "core"]

    def memory_gb(self, profiles: list[str]) -> float:
        return self.CORE_GB + sum(
            profile.memory_gb for profile in self.PROFILES if profile.name in profiles
        )

    def ask(self) -> list[str]:
        memory = self.host.memory_gb()
        gpu = self.host.gpu()
        print(f"Memory: {f'{memory:.1f} GB' if memory else 'unknown'}")
        print(f"GPU:    {gpu or 'none found (models run on the CPU)'}")
        print()
        for name, profiles in self.STACKS.items():
            print(f"  {name:<6} {', '.join(profiles)} (~{self.memory_gb(profiles):.1f} GB + model)")
        print("  custom choose each profile")
        answer = input("Stack [lite/full/custom] (lite): ").strip().lower() or "lite"
        if answer in self.STACKS:
            return list(self.STACKS[answer])
        if answer != "custom":
            raise ValueError(f"Unknown stack '{answer}'.")
        chosen = ["core"]
        for profile in self.PROFILES:
            reply = input(f"{profile.title} [{profile.name}]? [y/N]: ").strip().lower()
            if reply in ("y", "yes"):
                chosen.append(profile.name)
        print(f"About {self.memory_gb(chosen):.1f} GB of memory plus the model.")
        return chosen


if __name__ == "__main__":
    sys.exit(Configurator.main())
