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

from PyQt6.QtGui import QFont, QFontDatabase

if sys.platform == "darwin":
    # Empty: macOS uses the system UI font (SF), matching main.py's app font.
    BASE_UI_FONT_CANDIDATES: tuple[str, ...] = ()
    MONO_FONT_CANDIDATES: tuple[str, ...] = ("Menlo", "SF Mono", "Monaco", "Courier New")
else:
    BASE_UI_FONT_CANDIDATES = ("Segoe UI", "Roboto", "Helvetica", "Arial")
    MONO_FONT_CANDIDATES = ("Consolas", "Cascadia Mono", "Courier New")
TITLE_FONT_DIRNAME = os.path.join("resources", "fonts")
TITLE_FONT_FILENAME = "NotoSansJP-VariableFont_wght.ttf"
UI_FALLBACK_FONT_FILENAME = "PretendardJPVariable.ttf"
MONO_FONT_FILENAME = "MonoplexKR-Regular.ttf"

CONTEXT_KEY_BASE_UI_FONT = "embeddedBaseUiFontFamily"
CONTEXT_KEY_TITLE_FONT = "embeddedTitleFontFamily"
CONTEXT_KEY_UI_FALLBACK_FONT = "embeddedUiFallbackFontFamily"
CONTEXT_KEY_MONO_FONT = "embeddedMonoFontFamily"


def pick_installed_family(candidates: Iterable[str], installed: Iterable[str], fallback: str) -> str:
    """Return the first candidate that is installed (installed spelling), else fallback."""
    by_lower = {name.lower(): name for name in installed}
    for candidate in candidates:
        match = by_lower.get(candidate.lower())
        if match:
            return match
    return fallback


def _installed_candidates(candidates: Iterable[str]) -> list[str]:
    """The candidates that are installed. QFontDatabase.styles(name) populates only that family;
    QFontDatabase.families() populates every installed family (600+ on Windows), which cost
    80-400 ms on each app start."""
    return [name for name in candidates if QFontDatabase.styles(name)]


def _resolve_base_ui_family(installed: list[str]) -> str:
    system_family = QFontDatabase.systemFont(QFontDatabase.SystemFont.GeneralFont).family()
    return pick_installed_family(BASE_UI_FONT_CANDIDATES, installed, system_family)


def _resolve_mono_family(installed: list[str]) -> str:
    system_fixed = QFontDatabase.systemFont(QFontDatabase.SystemFont.FixedFont).family()
    return pick_installed_family(MONO_FONT_CANDIDATES, installed, system_fixed)


def _make_qml_context(
    base_ui_font_family: str,
    title_font_family: str,
    mono_font_family: str,
    ui_fallback_font_family: str = "",
) -> dict[str, str]:
    return {
        CONTEXT_KEY_BASE_UI_FONT: base_ui_font_family,
        CONTEXT_KEY_TITLE_FONT: title_font_family,
        CONTEXT_KEY_UI_FALLBACK_FONT: ui_fallback_font_family or base_ui_font_family,
        CONTEXT_KEY_MONO_FONT: mono_font_family,
    }


def _load_embedded_font(font_path: str, label: str, fallback: str) -> str:
    if not os.path.exists(font_path):
        print(f"[font] Missing {label} file: {font_path}")
        print(f"[font] {label} load skipped; fallback to base UI font")
        return fallback

    font_id = QFontDatabase.addApplicationFont(font_path)
    if font_id == -1:
        print(f"[font] Failed to load {label}: {font_path}")
        print(f"[font] {label} load skipped; fallback to base UI font")
        return fallback

    families = QFontDatabase.applicationFontFamilies(font_id)
    if not families:
        print(f"[font] Loaded {label} file but no family detected: {font_path}")
        print(f"[font] {label} load skipped; fallback to base UI font")
        return fallback

    family = families[0]
    print(f"[font] Loaded {label} '{family}' from {font_path}")
    return family


def get_app_root() -> str:
    if getattr(sys, "frozen", False):
        return os.path.dirname(sys.executable)
    return os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def register_embedded_fonts() -> dict[str, str]:
    """Register embedded title, UI fallback, and monospace fonts and return QML context properties."""
    installed = _installed_candidates((*BASE_UI_FONT_CANDIDATES, *MONO_FONT_CANDIDATES))
    base_ui_font_family = _resolve_base_ui_family(installed)
    system_mono_font_family = _resolve_mono_family(installed)
    print(f"[font] Base UI font '{base_ui_font_family}', system mono font '{system_mono_font_family}'")

    fonts_dir = os.path.join(get_app_root(), TITLE_FONT_DIRNAME)
    title_font_family = _load_embedded_font(
        os.path.join(fonts_dir, TITLE_FONT_FILENAME),
        "title font",
        base_ui_font_family,
    )
    ui_fallback_font_family = _load_embedded_font(
        os.path.join(fonts_dir, UI_FALLBACK_FONT_FILENAME),
        "UI fallback font",
        base_ui_font_family,
    )
    mono_font_family = _load_embedded_font(
        os.path.join(fonts_dir, MONO_FONT_FILENAME),
        "mono font",
        system_mono_font_family,
    )

    add_hangul_fallback_for_title_font(title_font_family, ui_fallback_font_family)

    return _make_qml_context(
        base_ui_font_family,
        title_font_family,
        mono_font_family,
        ui_fallback_font_family,
    )


def add_hangul_fallback_for_title_font(title_font_family: str, fallback_font_family: str) -> None:
    """Let title-font text fall back to the embedded UI fallback font for missing glyphs.

    The title font (Noto Sans JP) has no Hangul, so Korean in title-font text (e.g. the
    translated "Uncategorized" pack name) otherwise falls back to an arbitrary system font
    (Gulim on Windows). A substitution is also used as a glyph fallback by Qt.
    """
    if not title_font_family or not fallback_font_family or title_font_family == fallback_font_family:
        return
    if fallback_font_family not in QFont.substitutes(title_font_family):
        QFont.insertSubstitution(title_font_family, fallback_font_family)


def apply_app_ui_font_fallback(app, base_ui_font_family: str, fallback_font_family: str) -> list[str]:
    """Keep the platform base UI font primary and append the embedded CJK font as fallback.

    Latin, digits, and English-only UI elements stay rendered in the platform UI font
    regardless of UI language, while Hangul/CJK glyphs fall back to Pretendard JP.
    """
    families: list[str] = []
    for family in (base_ui_font_family, fallback_font_family):
        if family and family not in families:
            families.append(family)
    if families:
        font = QFont(app.font())
        font.setFamilies(families)
        app.setFont(font)
    return families
