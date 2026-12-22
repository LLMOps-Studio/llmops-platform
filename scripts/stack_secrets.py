"""Create the random secrets of the stack: no fixed password ships in git.

Output (git-ignored), each file mode 600:

- ``secrets/postgres.env``: the password of the Postgres superuser
  (``mlflow``), for Postgres and the MLflow server.
- ``secrets/postgres-studio.env``: the password of the ``studio`` database
  role, for the Postgres init script.
- ``secrets/studio.env``: the database URL of studio-core and its workers,
  and the first platform admin (``admin`` with a random password).
- ``secrets/review-lab.env``: the GitHub webhook secret of review-lab.
- ``secrets/grafana.env``: the password of the Grafana user ``admin``.

The script writes only the files that do not exist, so a restart keeps the
same passwords. A Postgres volume made before ``secrets/postgres.env``
existed still has the old password: run ``make postgres-password`` once. ``--force`` makes new ones; then recreate the studio database
role (``make studio-db``) and restart the stack. Only the Python standard
library is used, so the host needs no packages.

Usage: ``python3 scripts/stack_secrets.py [--force]`` (``make keys``).
"""

from __future__ import annotations

import argparse
import os
import secrets
from pathlib import Path


class StackSecretGenerator:
    DEFAULT_DIR = Path(__file__).resolve().parent.parent / "secrets"
    DB_ROLE = "studio"
    DB_NAME = "studio"
    ADMIN = "admin"

    def __init__(self, output_dir: Path = DEFAULT_DIR) -> None:
        self.output_dir = output_dir
        self.files = {
            "postgres.env": self._postgres_admin,
            "postgres-studio.env": self._postgres,
            "studio.env": self._studio,
            "review-lab.env": self._review_lab,
            "grafana.env": self._grafana,
        }

    @classmethod
    def main(cls) -> int:
        parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
        parser.add_argument("--force", action="store_true", help="new secrets")
        args = parser.parse_args()
        generator = cls()
        if generator.complete() and not args.force:
            print(f"Stack secrets exist ({generator.output_dir}). Use --force to rotate.")
            return 0
        written = generator.generate(force=args.force)
        print(
            f"Created {', '.join(written)} in {generator.output_dir}. The studio "
            f"admin password is STUDIO_ADMIN_PASSWORD in "
            f"{generator.output_dir / 'studio.env'}."
        )
        return 0

    def complete(self) -> bool:
        return all((self.output_dir / name).exists() for name in self.files)

    def generate(self, force: bool = False) -> list[str]:
        """Write the missing files (all files with ``force``); return their names."""
        self.output_dir.mkdir(parents=True, exist_ok=True)
        # The studio role and studio-core share one password: keep the one
        # that exists unless all files are new.
        db_password = (None if force else self._existing_db_password()) or (
            secrets.token_urlsafe(24)
        )
        written = []
        for name, render in self.files.items():
            path = self.output_dir / name
            if path.exists() and not force:
                continue
            path.write_text(render(db_password), encoding="utf-8")
            os.chmod(path, 0o600)
            written.append(name)
        return written

    def _existing_db_password(self) -> str | None:
        path = self.output_dir / "postgres-studio.env"
        if not path.exists():
            return None
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.startswith("STUDIO_DB_PASSWORD="):
                return line.split("=", 1)[1]
        return None

    def _postgres_admin(self, _: str) -> str:
        return f"POSTGRES_PASSWORD={secrets.token_urlsafe(24)}\n"

    def _grafana(self, _: str) -> str:
        return f"GF_SECURITY_ADMIN_PASSWORD={secrets.token_urlsafe(18)}\n"

    def _postgres(self, db_password: str) -> str:
        return f"STUDIO_DB_PASSWORD={db_password}\n"

    def _studio(self, db_password: str) -> str:
        url = (
            f"postgresql+asyncpg://{self.DB_ROLE}:{db_password}"
            f"@postgres:5432/{self.DB_NAME}"
        )
        return (
            f"STUDIO_DATABASE_URL={url}\n"
            f"STUDIO_ADMIN_USERNAME={self.ADMIN}\n"
            f"STUDIO_ADMIN_PASSWORD={secrets.token_urlsafe(18)}\n"
        )

    def _review_lab(self, _: str) -> str:
        return f"GITHUB_WEBHOOK_SECRET={secrets.token_hex(32)}\n"


if __name__ == "__main__":
    raise SystemExit(StackSecretGenerator.main())
