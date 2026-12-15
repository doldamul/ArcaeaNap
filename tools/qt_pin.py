"""Check the installed Qt/PyQt packages against ``constraints.txt``.

Both OSes must run (and be measured/built) on the same Qt, so the versions are
pinned in ``constraints.txt`` and verified by tests and the build preflight.
"""
from __future__ import annotations

from importlib import metadata
from pathlib import Path
import re


def _normalize(name: str) -> str:
    return re.sub(r"[-_.]+", "-", name).lower()


def read_pins(path: Path) -> dict[str, str]:
    pins: dict[str, str] = {}
    for raw in Path(path).read_text(encoding="utf-8").splitlines():
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        name, sep, version = line.partition("==")
        if not sep:
            continue
        pins[_normalize(name.strip())] = version.strip()
    return pins


def find_mismatches(path: Path) -> list[str]:
    problems: list[str] = []
    for name, pinned in read_pins(path).items():
        try:
            installed = metadata.version(name)
        except metadata.PackageNotFoundError:
            problems.append(f"{name}: pinned {pinned} but not installed")
            continue
        if installed != pinned:
            problems.append(f"{name}: pinned {pinned} but installed {installed}")
    return problems
