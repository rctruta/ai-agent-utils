"""Thin Python CLI shim invoking the bundled init-agent-project.sh script."""
from __future__ import annotations

import pathlib
import shutil
import subprocess
import sys

from ai_agent_utils import __version__


def locate_init_script() -> pathlib.Path:
    """Resolve init-agent-project.sh from the installed wheel bundle or source checkout."""
    pkg_dir = pathlib.Path(__file__).resolve().parent
    bundled = pkg_dir / "_bundle" / "init-agent-project.sh"
    if bundled.is_file():
        return bundled
    checkout = pkg_dir.parent.parent / "init-agent-project.sh"
    if checkout.is_file():
        return checkout
    raise FileNotFoundError(
        "Could not locate init-agent-project.sh in package bundle or repository root."
    )


def main(argv: list[str] | None = None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)
    if args and args[0] in ("--version", "-V"):
        print(f"init-agent-project (ai-agent-utils {__version__})")
        return 0

    bash = shutil.which("bash")
    if not bash:
        print("Error: 'bash' is required on PATH to run init-agent-project.", file=sys.stderr)
        return 1

    script = locate_init_script()
    proc = subprocess.run([bash, str(script), *args], check=False)
    return proc.returncode


if __name__ == "__main__":
    raise SystemExit(main())
