"""ai-agent-utils: agent-safe repository bootstrapper with Level-4 security out of the box."""
from __future__ import annotations

from importlib.metadata import PackageNotFoundError, version

try:
    __version__ = version("ai-agent-utils")
except PackageNotFoundError:
    __version__ = "0.0.0-dev"

__all__ = ["__version__"]
