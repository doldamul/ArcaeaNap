"""Application font registration and QML context mapping utilities.

QML `font.family` treats a comma-separated string as ONE family name, so a list
like "Segoe UI, Roboto, ..." resolves to a missing font (Windows falls back to
Tahoma). Candidate lists are therefore resolved here, and QML only ever receives
a single installed family name.
"""

from __future__ import annotations

import os
import sys
from collections.abc import Iterable

from PyQt6.QtGui import QFontDatabase

if sys.platform == "darwin":
    # Empty: macOS uses the system UI font (SF), matching main.py's app font.
    BASE_UI_FONT_CANDIDATES: tuple[str, ...] = ()
    MONO_FONT_CANDIDATES: tuple[str, ...] = ("Menlo", "SF Mono", "Monaco", "Courier New")
else:
    BASE_UI_FONT_CANDIDATES = ("Segoe UI", "Roboto", "Helvetica", "Arial")
    MONO_FONT_CANDIDATES = ("Consolas", "Cascadia Mono", "Courier New")
TITLE_FONT_DIRNAME = os.path.join("resources", "fonts")
TITLE_FONT_FILENAME = "NotoSansJP-VariableFont_wght.ttf"

CONTEXT_KEY_BASE_UI_FONT = "embeddedBaseUiFontFamily"
CONTEXT_KEY_TITLE_FONT = "embeddedTitleFontFamily"
CONTEXT_KEY_MONO_FONT = "embeddedMonoFontFamily"


def pick_installed_family(candidates: Iterable[str], installed: Iterable[str], fallback: str) -> str:
    """Return the first candidate that is installed (installed spelling), else fallback."""
    by_lower = {name.lower(): name for name in installed}
    for candidate in candidates:
        match = by_lower.get(candidate.lower())
        if match:
            return match
    return fallback


def _resolve_base_ui_family(installed: list[str]) -> str:
    system_family = QFontDatabase.systemFont(QFontDatabase.SystemFont.GeneralFont).family()
    return pick_installed_family(BASE_UI_FONT_CANDIDATES, installed, system_family)


def _resolve_mono_family(installed: list[str]) -> str:
    system_fixed = QFontDatabase.systemFont(QFontDatabase.SystemFont.FixedFont).family()
    return pick_installed_family(MONO_FONT_CANDIDATES, installed, system_fixed)


def _make_qml_context(base_ui_font_family: str, title_font_family: str, mono_font_family: str) -> dict[str, str]:
    return {
        CONTEXT_KEY_BASE_UI_FONT: base_ui_font_family,
        CONTEXT_KEY_TITLE_FONT: title_font_family,
        CONTEXT_KEY_MONO_FONT: mono_font_family,
    }

def get_app_root() -> str:
    if getattr(sys, "frozen", False):
        return os.path.dirname(sys.executable)
    return os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def register_embedded_fonts() -> dict[str, str]:
    """Register embedded title font and return QML context properties."""
    installed = QFontDatabase.families()
    base_ui_font_family = _resolve_base_ui_family(installed)
    mono_font_family = _resolve_mono_family(installed)
    title_font_family = base_ui_font_family
    print(f"[font] Base UI font '{base_ui_font_family}', mono font '{mono_font_family}'")

    font_path = os.path.join(get_app_root(), TITLE_FONT_DIRNAME, TITLE_FONT_FILENAME)
    if not os.path.exists(font_path):
        print(f"[font] Missing title font file: {font_path}")
        print("[font] Title font load skipped; fallback to base UI font")

        return _make_qml_context(base_ui_font_family, title_font_family, mono_font_family)

    font_id = QFontDatabase.addApplicationFont(font_path)
    if font_id == -1:
        print(f"[font] Failed to load title font: {font_path}")
        print("[font] Title font load skipped; fallback to base UI font")

        return _make_qml_context(base_ui_font_family, title_font_family, mono_font_family)

    families = QFontDatabase.applicationFontFamilies(font_id)
    if not families:
        print(f"[font] Loaded title font file but no family detected: {font_path}")
        print("[font] Title font load skipped; fallback to base UI font")

        return _make_qml_context(base_ui_font_family, title_font_family, mono_font_family)

    title_font_family = families[0]
    print(f"[font] Loaded title font '{title_font_family}' from {font_path}")

    return _make_qml_context(base_ui_font_family, title_font_family, mono_font_family)
