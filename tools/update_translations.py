"""Regenerate the Korean translation files from the app sources.

Usage:
    python tools/update_translations.py [--sources DIR ...] [--ts PATH] [--qm PATH]

Runs `pyside6-lupdate` over QML (qsTr) and Python (QCoreApplication.translate / self.tr)
sources to update resources/i18n/arcaeanap_ko.ts, then `pyside6-lrelease` to compile
resources/i18n/arcaeanap_ko.qm. Both files are committed. The tools come from PySide6
(dev-only dependency; the app itself runs on PyQt6). Fill new <translation> entries in the
.ts file, then run this script again to refresh the .qm.
"""
from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_SOURCES = ["ui", "handlers", "services", "utils", "models"]
DEFAULT_TS = "resources/i18n/arcaeanap_ko.ts"
DEFAULT_QM = "resources/i18n/arcaeanap_ko.qm"


def _tool(name: str) -> str | None:
    found = shutil.which(name)
    if found:
        return found
    candidate = Path(sys.executable).parent / name
    return str(candidate) if candidate.exists() else None


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--sources", nargs="+", default=DEFAULT_SOURCES)
    parser.add_argument("--ts", default=DEFAULT_TS)
    parser.add_argument("--qm", default=DEFAULT_QM)
    args = parser.parse_args(argv)

    lupdate, lrelease = _tool("pyside6-lupdate"), _tool("pyside6-lrelease")
    if not lupdate or not lrelease:
        print("pyside6-lupdate / pyside6-lrelease not found. Install PySide6 in the dev environment.")
        return 1

    sources = [str((ROOT / s) if not Path(s).is_absolute() else Path(s)) for s in args.sources]
    ts = Path(args.ts) if Path(args.ts).is_absolute() else ROOT / args.ts
    qm = Path(args.qm) if Path(args.qm).is_absolute() else ROOT / args.qm
    ts.parent.mkdir(parents=True, exist_ok=True)
    qm.parent.mkdir(parents=True, exist_ok=True)

    # lupdate's directory scan skips .py files, so pass an explicit file list (@list file
    # keeps the Windows command line short).
    files = []
    for source in sources:
        path = Path(source)
        if path.is_file():
            files.append(path)
        else:
            files.extend(p for p in sorted(path.rglob("*")) if p.suffix in (".qml", ".py") and "__pycache__" not in p.parts)
    with tempfile.NamedTemporaryFile("w", suffix=".lst", delete=False, encoding="utf-8") as lst:
        lst.write("\n".join(str(f) for f in files))
    try:
        subprocess.run(
            [lupdate, f"@{lst.name}", "-target-language", "ko_KR",
             "-locations", "relative", "-no-obsolete", "-ts", str(ts)],
            check=True,
        )
    finally:
        Path(lst.name).unlink(missing_ok=True)
    subprocess.run([lrelease, str(ts), "-qm", str(qm)], check=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
