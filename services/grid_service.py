"""
Grid Mode Service (services/grid_service.py)

Provides pure functions for Statistics 'Grid' mode:
- 9 dynamic tier groupings: bp, level, s_bp, perceived_bp, version, score, potential, recent_played, title
- Intra-tier alphabetical ascending (A -> Z) card sorting
- M1 Mini-Dashboard tier statistics aggregation
- Score text formatting ('standard' vs 'percent' nn.nn + PM detail -N / MAX)
"""
from __future__ import annotations

import math
import re
import unicodedata
from datetime import datetime
from typing import Any, Dict, List, NamedTuple, Optional, Tuple

from PyQt6.QtCore import QCoreApplication

from models.constants import DIFFICULTY_ORDER
from models.potential import calculate_potential_from_score
from utils.app_language import fill_args


GRID_SORT_MODES: Tuple[str, ...] = (
    "bp",
    "level",
    "s_bp",
    "perceived_bp",
    "version",
    "score",
    "potential",
    "recent_played",
    "title",
)

DEFAULT_INNER_SORT_MAP: Dict[str, Tuple[str, bool]] = {
    "bp": ("score", False),
    "level": ("bp", False),
    "s_bp": ("s_bp", False),
    "perceived_bp": ("perceived_bp", False),
    "version": ("score", False),
    "score": ("score", False),
    "potential": ("potential", False),
    "recent_played": ("recent_played", False),
    "title": ("title", True),
}

# In-group dropdown order: the default first, then INNER_SORT_ORDER, with Title always last.
# "bp" and "level" sort the same way (level is derived from the constant); "BP" is offered where
# the card chip shows the BP value, "Level" where it does not.
INNER_SORT_ORDER: Tuple[str, ...] = (
    "score",
    "potential",
    "recent_played",
    "bp",
    "level",
    "s_bp",
    "perceived_bp",
    "title",
)

ALLOWED_INNER_SORTS_MAP: Dict[str, Tuple[str, ...]] = {
    "bp": ("score", "s_bp", "perceived_bp", "title"),
    "level": ("bp", "score", "potential", "title"),
    "s_bp": ("s_bp", "score", "bp", "title"),
    "perceived_bp": ("perceived_bp", "score", "bp", "title"),
    "version": ("score", "potential", "level", "title"),
    "score": ("score", "potential", "level", "title"),
    "potential": ("potential", "score", "level", "title"),
    "recent_played": ("recent_played", "score", "level", "title"),
    "title": ("title", "score", "level"),
}

INNER_SORT_LABELS: Dict[str, str] = {
    "bp": "BP",
    "level": "Level",
    "s_bp": "S-BP",
    "perceived_bp": "P-BP",
    "version": "Version",
    "score": "Score",
    "potential": "Potential",
    "recent_played": "Recent",
    "title": "Title",
}


def inner_sort_label(mode: str) -> str:
    """UI label of an inner sort option, translated."""
    if mode == "level":
        return QCoreApplication.translate("GridService", "Level")
    if mode == "s_bp":
        return QCoreApplication.translate("GridService", "S-BP")
    if mode == "perceived_bp":
        return QCoreApplication.translate("GridService", "P-BP")
    if mode == "version":
        return QCoreApplication.translate("GridService", "Version")
    if mode == "score":
        return QCoreApplication.translate("GridService", "Score")
    if mode == "potential":
        return QCoreApplication.translate("GridService", "Potential")
    if mode == "recent_played":
        return QCoreApplication.translate("GridService", "Recent")
    if mode == "title":
        return QCoreApplication.translate("GridService", "Title")
    return INNER_SORT_LABELS.get(mode, mode)


# Every Pack-Grid group is one pack, whatever the pack order, so one option set fits all orders.
# The card chip shows BP there, so the BP/Level sort is offered as "BP".
PACK_INNER_SORTS: Tuple[str, ...] = tuple(m for m in INNER_SORT_ORDER if m != "level")

# Pack order sort -> Pack-Grid in-group default (orders without a card-level counterpart use BP).
PACK_DEFAULT_INNER_MAP: Dict[str, str] = {
    "score": "score",
    "max": "score",
    "potential": "potential",
    "recent_played": "recent_played",
    "level": "bp",
    "bp": "bp",
    "s_bp": "s_bp",
    "perceived_bp": "perceived_bp",
    "title": "title",
}


def default_pack_inner_sort(pack_sort_mode: Optional[str] = None) -> Tuple[str, bool]:
    """Pack-Grid in-group default for a pack order sort (BP descending when it has no counterpart)."""
    mode = PACK_DEFAULT_INNER_MAP.get(str(pack_sort_mode or "").strip().lower(), "bp")
    return (mode, default_inner_sort_ascending(mode))


def pack_inner_sort_options(pack_sort_mode: Optional[str] = None) -> List[Dict[str, str]]:
    """QML-ready options for the Pack-Grid in-group sort: the order's default first."""
    def_mode = default_pack_inner_sort(pack_sort_mode)[0]
    ordered = [def_mode] + [m for m in PACK_INNER_SORTS if m != def_mode]
    return [{"text": inner_sort_label(m), "value": m} for m in ordered]


def default_inner_sort(sort_mode: str) -> Tuple[str, bool]:
    """Return default (inner_sort_mode, inner_sort_ascending) for a given group sort_mode."""
    mode = str(sort_mode or "bp").strip().lower()
    return DEFAULT_INNER_SORT_MAP.get(mode, ("score", False))


def default_inner_sort_ascending(inner_mode: str) -> bool:
    """Return default ascending flag for an inner sort option (Title=True, others=False)."""
    return str(inner_mode or "").strip().lower() == "title"


def allowed_inner_sorts(sort_mode: str) -> List[str]:
    """Return allowed inner sort mode keys (first item is default) for a group sort_mode."""
    mode = str(sort_mode or "bp").strip().lower()
    return list(ALLOWED_INNER_SORTS_MAP.get(mode, ALLOWED_INNER_SORTS_MAP["bp"]))


def inner_sort_options(sort_mode: str) -> List[Dict[str, str]]:
    """Return QML-ready option dicts [{'text': ..., 'value': ...}] for a group sort_mode."""
    return [
        {"text": inner_sort_label(m), "value": m}
        for m in allowed_inner_sorts(sort_mode)
    ]


class _ReverseStr:
    """Wrapper for descending string comparison inside ascending tuple sort."""

    __slots__ = ("val",)

    def __init__(self, val: str):
        self.val = val

    def __lt__(self, other: "_ReverseStr") -> bool:
        return self.val > other.val

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, _ReverseStr):
            return NotImplemented
        return self.val == other.val


_HALFWIDTH_KANA_RE = re.compile(r"[\uFF66-\uFF9F]+")


def _is_kana_char(ch: str) -> bool:
    return (
        "\u3040" <= ch <= "\u309F"
        or "\u30A0" <= ch <= "\u30FF"
        or "\uFF66" <= ch <= "\uFF9F"
    )


def _is_kanji_char(ch: str) -> bool:
    return (
        "\u4E00" <= ch <= "\u9FFF"
        or "\u3400" <= ch <= "\u4DBF"
        or "\uF900" <= ch <= "\uFAFF"
        or "\U00020000" <= ch <= "\U0002FA1F"
    )


def classify_title_group(title: str) -> Tuple[int, str, str]:
    """Return (group_rank, tier_id, tier_title) for a title's leading character.

    Order (ascending): '#' (0) -> 'A'..'Z' (1..26) -> 'あ' (27) -> '漢' (28) -> 'Ω' (29).
    """
    stripped = str(title or "").strip()
    if not stripped:
        return 0, "title_sym", "#"
    ch = stripped[0]
    if "A" <= ch <= "Z" or "a" <= ch <= "z":
        upper_ch = ch.upper()
        return 1 + (ord(upper_ch) - ord("A")), f"title_{upper_ch}", upper_ch
    if _is_kana_char(ch):
        return 27, "title_kana", "あ"
    if _is_kanji_char(ch):
        return 28, "title_kanji", "漢"
    if ord(ch) < 128:
        return 0, "title_sym", "#"
    return 29, "title_other", "Ω"


def _normalize_kana_for_sort(text: str) -> str:
    """Convert halfwidth katakana to fullwidth and katakana to hiragana for unified kana sorting."""
    normalized = _HALFWIDTH_KANA_RE.sub(
        lambda m: unicodedata.normalize("NFKC", m.group(0)),
        text,
    )
    out = []
    for ch in normalized:
        if "\u30A1" <= ch <= "\u30F6" or ch in ("\u30FD", "\u30FE"):
            out.append(chr(ord(ch) - 0x60))
        else:
            out.append(ch)
    return "".join(out).casefold()


def make_title_sort_key(title: str, title_en: str = "") -> Tuple[int, int, str, str]:
    """Build canonical ascending title sort key shared between List and Grid modes.

    Returns (empty_flag, group_rank, primary_str, tie_str).
    - Kana group ('あ') normalizes katakana to hiragana.
    - Kanji group ('漢') sorts by title_en (falling back to title when empty).
    """
    stripped = str(title or "").strip()
    if not stripped:
        return 1, 0, "", ""
    group_rank, _, _ = classify_title_group(stripped)
    tie_str = stripped.casefold()
    if group_rank == 27:
        primary_str = _normalize_kana_for_sort(stripped)
    elif group_rank == 28:
        en_stripped = str(title_en or "").strip()
        primary_str = (en_stripped or stripped).casefold()
    else:
        primary_str = tie_str
    return 0, group_rank, primary_str, tie_str


def compute_grid_grade_key(
    score: Optional[int],
    is_max: bool = False,
    has_score: bool = True,
    clear_stage: int = 0,
) -> str:
    """Return gradeKey for a Grid card: 'pm' | 'exp' | 'ex' | 'aa' | 'b' | 'none'."""
    if not has_score:
        return "none"
    sc = int(score or 0)
    if clear_stage <= 0 and sc <= 0:
        return "none"
    if is_max or sc >= 10_000_000:
        return "pm"
    if sc >= 9_900_000:
        return "exp"
    if sc >= 9_800_000:
        return "ex"
    if sc >= 9_200_000:
        return "aa"
    return "b"


def format_grid_score_text(
    score: Optional[int],
    clear_type: int,
    note_count: Optional[int] = 0,
    is_max: bool = False,
    display_mode: str = "standard",
    pm_detail_enabled: bool = True,
    score_loss: Optional[int] = None,
) -> str:
    """Format a chart's score for the 20px top Score Bar of a Grid card.

    Args:
        score: Numeric score (0..10,002,221+) or None.
        clear_type: Normalized clear stage (0=Unplayed, 1=Lost, 2=Easy, 3=Complete, 4=Hard, 5=FR, 6=PM).
        note_count: Total note count of the chart.
        is_max: Whether the chart achieved Theoretical Max (MAX).
        display_mode: 'standard' (comma-separated integer) or 'percent' (nn.nn without '%').
        pm_detail_enabled: When True and display_mode == 'percent', PM charts show 'MAX' or '-N'.
        score_loss: Optional precalculated shiny loss below MAX.
    """
    ct = int(clear_type or 0)
    sc = int(score or 0)

    # Unplayed: clear_type == 0 and no positive score
    if ct == 0 and sc <= 0:
        return "-"

    mode = str(display_mode or "standard").strip().lower()
    if mode != "percent":
        return f"{sc:,}"

    # Percentage mode ('percent')
    if pm_detail_enabled and (sc >= 10_000_000 or is_max or ct == 6):
        nc = int(note_count or 0)
        if is_max or (nc > 0 and sc >= 10_000_000 + nc) or (score_loss is not None and score_loss <= 0):
            return "MAX"
        if score_loss is not None and 0 < score_loss < 100_000:
            return f"-{int(score_loss)}"
        if nc > 0 and sc >= 10_000_000:
            loss = (10_000_000 + nc) - sc
            if loss <= 0:
                return "MAX"
            return f"-{loss}"

    if is_max or sc >= 10_000_000:
        return "100"

    # Truncate (floor) at second decimal place, omit '%' symbol; strictly < 100.00 below 10,000,000
    pct_hundredths = min(9999, max(0, sc) // 1000)
    return f"{pct_hundredths // 100}.{pct_hundredths % 100:02d}"


def parse_level_sort_key(level_str: str) -> float:
    """Convert official level string (e.g. '10+', '11', '?') to numeric sort key."""
    s = str(level_str or "").strip()
    if not s or s == "?":
        return -1.0
    is_plus = s.endswith("+")
    base_str = s[:-1].strip() if is_plus else s
    try:
        base = float(base_str)
        return base + (0.5 if is_plus else 0.0)
    except ValueError:
        return -1.0


def parse_version_sort_key(version_str: str) -> Tuple[int, ...]:
    """Convert version string (e.g. '6.0', 'v5.10.2') to integer tuple for sorting."""
    s = str(version_str or "").strip().lstrip("vV")
    if not s or s == "-" or s == "?":
        return (-1, -1, -1)
    parts: List[int] = []
    for token in s.split("."):
        digits = "".join(ch for ch in token if ch.isdigit())
        parts.append(int(digits) if digits else 0)
    while len(parts) < 3:
        parts.append(0)
    return tuple(parts[:3])


def _normalize_chart_clear_and_max(chart: Dict[str, Any]) -> Tuple[int, str, bool, Optional[int]]:
    """Return (clear_stage 0..6, lamp_key, is_max, loss) from either StatisticsService chart item or test dict."""
    score = int(chart.get("bestScore", chart.get("score", 0)) or 0)
    note_count = int(chart.get("noteCount", chart.get("note_count", 0)) or 0)

    # Calculate loss if judgment counts or scoreBelowMax exist
    loss: Optional[int] = None
    pure = int(chart.get("pure", 0) or 0)
    shiny = int(chart.get("shinyPure", 0) or 0)
    far = int(chart.get("far", 0) or 0)
    lost = int(chart.get("lost", 0) or 0)
    if pure > 0 or shiny > 0 or far > 0 or lost > 0:
        loss = pure + far + lost - shiny
    elif "scoreBelowMax" in chart and chart.get("scoreBelowMax") is not None:
        sbm = int(chart.get("scoreBelowMax") or 0)
        if 0 <= sbm < 100_000 and (chart.get("hasScore", False) or score > 0):
            loss = sbm
    elif score >= 10_000_000 and note_count > 0:
        loss = max(0, (10_000_000 + note_count) - score)

    if "hasScore" in chart:
        has_score = bool(chart.get("hasScore"))
        if not has_score:
            return 0, "unplayed", False, None
        bct = int(chart.get("bestClearType", chart.get("clearType", 0)) or 0)
        # Arcaea DB best_clear_type: 0=Lost, 1=Complete, 2=FR, 3=PM, 4=Easy, 5=Hard
        if bct == 3 or score >= 10_000_000:
            stage, lamp = 6, "pm"
        elif bct == 2:
            stage, lamp = 5, "fr"
        elif bct == 5:
            stage, lamp = 4, "hard"
        elif bct == 1:
            stage, lamp = 3, "complete"
        elif bct == 4:
            stage, lamp = 2, "easy"
        else:
            stage, lamp = 1, "lost"
    else:
        # Already normalized 0..6 stage (e.g. unit test fixtures)
        raw_stage = int(chart.get("clearStage", chart.get("clearType", 0)) or 0)
        stage = max(0, min(6, raw_stage))
        stage_to_lamp = {
            6: "pm",
            5: "fr",
            4: "hard",
            3: "complete",
            2: "easy",
            1: "lost",
            0: "unplayed",
        }
        lamp = stage_to_lamp.get(stage, "unplayed")

    is_max = bool(chart.get("isMax", False)) or bool(
        stage > 0
        and score >= 10_000_000
        and ((loss is not None and loss <= 0) or (note_count > 0 and score >= 10_000_000 + note_count))
    )
    return stage, lamp, is_max, loss


def _is_frame(chart: Dict[str, Any], is_max: bool) -> bool:
    """Return True if chart is non-MAX and meets FRAME cut via scoreBelowMax + cut200."""
    if is_max:
        return False
    sbm = chart.get("scoreBelowMax")
    c200 = chart.get("cut200")
    if sbm is None or c200 is None:
        return False
    try:
        sbm_val = float(sbm)
        c200_val = float(c200)
    except (TypeError, ValueError):
        return False
    return 0 <= sbm_val < 100_000 and c200_val < 0 and (sbm_val + c200_val <= 0)


def _resolve_valid_potential(chart: Dict[str, Any]) -> Optional[float]:
    """Return non-negative potential if valid for the chart, else None.

    A known chart constant with a very low score floors at 0.0 and is valid; when the constant
    is missing (virtual or bp <= 0), a <= 0 potential is treated as unknown/missing.
    """
    if chart.get("hasScore") is False:
        return None
    pot = chart.get("potential")
    if pot is None:
        return None
    try:
        pot_val = float(pot)
    except (TypeError, ValueError):
        return None
    constant = float(chart.get("bp", chart.get("rating", 0.0)) or 0.0)
    is_unknown_constant = bool(chart.get("isVirtual", chart.get("is_virtual", False))) or constant <= 0
    if pot_val <= 0 and is_unknown_constant:
        return None
    return max(0.0, pot_val)


def _get_tier_info(
    chart: Dict[str, Any],
    sort_mode: str,
    clear_stage: int,
    is_max: bool,
    now_dt: datetime,
    use_song_version: bool = False,
) -> Tuple[bool, Any, str, str]:
    """Return (is_valid, tier_sort_key, tier_id, tier_title) for a chart under sort_mode.

    ``use_song_version`` groups Version by the song's release version instead of the chart's
    (a Beyond added later still belongs to the song's version in Song Grid).
    """
    score = int(chart.get("bestScore", chart.get("score", 0)) or 0)
    mode = str(sort_mode or "bp").strip().lower()

    if mode == "bp":
        bp_val = float(chart.get("bp", chart.get("rating", 0.0)) or 0.0)
        if bp_val <= 0:
            return False, -1.0, "bp_unknown", "BP ?"
        rounded = round(bp_val, 1)
        return True, rounded, f"bp_{rounded:.1f}", f"BP {rounded:.1f}"

    if mode == "level":
        lvl = str(chart.get("level", "") or "").strip()
        lvl_key = parse_level_sort_key(lvl)
        if lvl_key < 0:
            return False, -1.0, "level_unknown", QCoreApplication.translate("GridService", "Level ?")
        return True, lvl_key, f"level_{lvl}", fill_args(QCoreApplication.translate("GridService", "Level %1"), lvl)

    if mode == "s_bp":
        s_bp = float(chart.get("s_bp", 0.0) or 0.0)
        if s_bp <= 0:
            return False, -1.0, "s_bp_unknown", QCoreApplication.translate("GridService", "S-BP N/A")
        bucket = math.floor(s_bp * 10.0 + 1e-6) / 10.0
        return True, round(bucket, 1), f"s_bp_{bucket:.1f}", fill_args(QCoreApplication.translate("GridService", "S-BP %1"), f"{bucket:.1f}")

    if mode == "perceived_bp":
        p_bp = float(chart.get("perceived_bp", 0.0) or 0.0)
        if p_bp <= 0:
            return False, -1.0, "p_bp_unknown", QCoreApplication.translate("GridService", "P-BP N/A")
        bucket = math.floor(p_bp * 10.0 + 1e-6) / 10.0
        return True, round(bucket, 1), f"p_bp_{bucket:.1f}", fill_args(QCoreApplication.translate("GridService", "P-BP %1"), f"{bucket:.1f}")

    if mode == "version":
        if use_song_version:
            ver_raw = chart.get("songVersion") or chart.get("version")
        else:
            ver_raw = chart.get("version") or chart.get("songVersion")
        ver = str(ver_raw or "").strip().lstrip("vV")
        ver_key = parse_version_sort_key(ver)
        if ver_key[0] < 0:
            return False, (-1, -1, -1), "ver_unknown", QCoreApplication.translate("GridService", "Version ?")
        # Group by major.minor (e.g. v6.0)
        mm_key = (ver_key[0], ver_key[1])
        label = f"v{ver_key[0]}.{ver_key[1]}"
        return True, mm_key, f"ver_{ver_key[0]}_{ver_key[1]}", label

    if mode == "score":
        if clear_stage == 0 and score <= 0:
            return False, 0, "score_unplayed", QCoreApplication.translate("GridService", "Unplayed")
        if is_max:
            return True, 9, "score_max", "MAX"
        if _is_frame(chart, is_max):
            return True, 8, "score_frame", "FRAME"
        if score >= 10_000_000:
            return True, 7, "score_pm", "PM"
        if score >= 9_900_000:
            return True, 6, "score_ex_plus", "EX+"
        if score >= 9_800_000:
            return True, 5, "score_ex", "EX"
        if score >= 9_500_000:
            return True, 4, "score_aa", "AA"
        if score >= 9_200_000:
            return True, 3, "score_a", "A"
        if score >= 8_900_000:
            return True, 2, "score_b", "B"
        if score >= 8_600_000:
            return True, 1, "score_c", "C"
        return True, 0, "score_d", "D"

    if mode == "potential":
        if clear_stage == 0:
            return False, -2.0, "ptt_unplayed", QCoreApplication.translate("GridService", "Unplayed")
        pot_val = _resolve_valid_potential(chart)
        if pot_val is None:
            return False, -1.0, "ptt_unknown", QCoreApplication.translate("GridService", "PTT ?")
        if pot_val >= 13.0:
            return True, 13.0, "ptt_13_0", QCoreApplication.translate("GridService", "PTT 13.00+")
        bucket = math.floor(pot_val * 2.0 + 1e-6) / 2.0
        upper = bucket + 0.49
        return True, round(bucket, 2), f"ptt_{bucket:.1f}", fill_args(QCoreApplication.translate("GridService", "PTT %1 - %2"), f"{bucket:.2f}", f"{upper:.2f}")

    if mode == "recent_played":
        ts_raw = float(chart.get("timePlayed", chart.get("date", 0)) or 0)
        if ts_raw > 100_000_000_000:
            ts_raw /= 1000.0
        if ts_raw <= 0:
            return False, -999999, "recent_never", QCoreApplication.translate("GridService", "Never Played")
        try:
            dt = datetime.fromtimestamp(ts_raw)
            d = (now_dt.date() - dt.date()).days
            if d <= 0:
                return True, 0, "recent_d0", QCoreApplication.translate("GridService", "Today")
            if d == 1:
                return True, -1, "recent_d1", QCoreApplication.translate("GridService", "Yesterday")
            if d <= 6:
                return True, -d, f"recent_d{d}", fill_args(QCoreApplication.translate("GridService", "%1 days ago"), d)
            if d <= 29:
                w = d // 7
                label = QCoreApplication.translate("GridService", "1 week ago") if w == 1 else fill_args(QCoreApplication.translate("GridService", "%1 weeks ago"), w)
                return True, -(w * 7), f"recent_w{w}", label
            if d <= 364:
                m = min(11, d // 30)
                label = QCoreApplication.translate("GridService", "1 month ago") if m == 1 else fill_args(QCoreApplication.translate("GridService", "%1 months ago"), m)
                return True, -(m * 30), f"recent_m{m}", label
            y = d // 365
            label = QCoreApplication.translate("GridService", "1 year ago") if y == 1 else fill_args(QCoreApplication.translate("GridService", "%1 years ago"), y)
            return True, -(y * 365), f"recent_y{y}", label
        except (OSError, ValueError, OverflowError):
            return False, -999999, "recent_never", QCoreApplication.translate("GridService", "Never Played")

    if mode == "title":
        rank, tier_id, tier_title = classify_title_group(chart.get("title") or "")
        return True, rank, tier_id, tier_title

    # Fallback to BP
    bp_val = float(chart.get("bp", chart.get("rating", 0.0)) or 0.0)
    rounded = round(bp_val, 1)
    return True, rounded, f"bp_{rounded:.1f}", f"BP {rounded:.1f}"


def _format_bp_extra(bp_val: float) -> str:
    """Format BP with 1 decimal place if 2nd decimal is 0, else 2 decimal places."""
    if bp_val <= 0:
        return ""
    s = f"{bp_val:.2f}"
    if s.endswith("0"):
        s = s[:-1]
    return s


def _format_card_extra(
    chart: Dict[str, Any],
    sort_mode: str,
    now_dt: datetime,
    inner_sort_mode: Optional[str] = None,
) -> Tuple[str, str]:
    """Return (extraLabel, extraValue) for a Grid card based on group sort_mode and inner_sort_mode.

    The chip shows the in-group sort value when the card does not show it already (BP, S-BP,
    P-BP, Potential, Recent); otherwise (Score, Level, Title) it shows the group's own chip.
    """
    mode = str(sort_mode or "bp").strip().lower()
    if mode not in GRID_SORT_MODES:
        mode = "bp"
    eff_inner = str(inner_sort_mode or "").strip().lower()
    key = eff_inner if eff_inner in _INNER_CHIP_KEYS else _GROUP_CHIP_KEY.get(mode, "")
    return _format_chip(chart, key, now_dt)


# In-group sorts whose value is not visible on the card body, so the chip shows it.
_INNER_CHIP_KEYS = frozenset({"bp", "s_bp", "perceived_bp", "potential", "recent_played"})

# Group sort -> chip shown when the in-group sort value is already on the card.
_GROUP_CHIP_KEY: Dict[str, str] = {
    "bp": "potential",
    "score": "potential",
    "potential": "potential",
    "level": "bp",
    "title": "bp",
    "s_bp": "s_bp",
    "perceived_bp": "perceived_bp",
    "recent_played": "recent_played",
    "version": "",
}


def _format_chip(chart: Dict[str, Any], key: str, now_dt: datetime) -> Tuple[str, str]:
    """Return (extraLabel, extraValue) of a chart for one chip value key ('' = no chip)."""
    mode = key
    if mode == "bp":
        bp_val = float(chart.get("bp", chart.get("rating", 0.0)) or 0.0)
        return "BP", _format_bp_extra(bp_val)

    if mode == "s_bp":
        s_bp = float(chart.get("s_bp", 0.0) or 0.0)
        s_bp_label = QCoreApplication.translate("GridService", "S-BP")
        if s_bp <= 0:
            return s_bp_label, ""
        return s_bp_label, f"{s_bp:.2f}"

    if mode == "perceived_bp":
        p_bp = float(chart.get("perceived_bp", 0.0) or 0.0)
        p_bp_label = QCoreApplication.translate("GridService", "P-BP")
        if p_bp <= 0:
            return p_bp_label, ""
        return p_bp_label, f"{p_bp:.2f}"

    if mode == "potential":
        pot_val = _resolve_valid_potential(chart)
        ptt_label = QCoreApplication.translate("GridService", "PTT")
        if pot_val is None:
            return ptt_label, ""
        return ptt_label, f"{pot_val:.2f}"

    if mode == "recent_played":
        ts_raw = float(chart.get("timePlayed", chart.get("date", 0)) or 0)
        if ts_raw > 100_000_000_000:
            ts_raw /= 1000.0
        if ts_raw <= 0:
            return "", ""
        try:
            dt = datetime.fromtimestamp(ts_raw)
        except (OSError, ValueError, OverflowError):
            return "", ""
        if dt.date() == now_dt.date():
            return "", dt.strftime("%H:%M")
        if dt.year == now_dt.year:
            return "", dt.strftime("%m/%d")
        return "", dt.strftime("%Y/%m/%d")

    return "", ""


def format_pack_card_extra(chart: Dict[str, Any], inner_mode: str, now_dt: datetime) -> Tuple[str, str]:
    """Pack-Grid card chip: the value of the in-group sort, when the card does not show it already."""
    mode = str(inner_mode or "").strip().lower()
    return _format_chip(chart, mode if mode in _INNER_CHIP_KEYS else "", now_dt)


def _make_inner_sort_key(
    card: Dict[str, Any],
    inner_mode: str,
    inner_ascending: bool,
) -> Tuple[Any, ...]:
    """Build intra-tier sort key: missing values always last, tie-breaker title A->Z -> songDbId -> difficulty."""
    raw = card.get("_raw", card)
    tie_title = str(card.get("title") or "").casefold()
    tie_song_id = int(card.get("songDbId") or 0)
    tie_diff = int(card.get("difficulty") or 0)
    tie_key = (tie_title, tie_song_id, tie_diff)

    if inner_mode == "bp":
        val = float(raw.get("bp", raw.get("rating", 0.0)) or 0.0)
        if val <= 0:
            return (1, 0.0, *tie_key)
        return (0, val if inner_ascending else -val, *tie_key)

    if inner_mode == "s_bp":
        val = float(raw.get("s_bp", 0.0) or 0.0)
        if val <= 0:
            return (1, 0.0, *tie_key)
        return (0, val if inner_ascending else -val, *tie_key)

    if inner_mode == "perceived_bp":
        val = float(raw.get("perceived_bp", 0.0) or 0.0)
        if val <= 0:
            return (1, 0.0, *tie_key)
        return (0, val if inner_ascending else -val, *tie_key)

    if inner_mode == "level":
        lvl_key = parse_level_sort_key(raw.get("level", ""))
        bp_val = float(raw.get("bp", raw.get("rating", 0.0)) or 0.0)
        bp_sub = (1, 0.0) if bp_val <= 0 else (0, bp_val if inner_ascending else -bp_val)
        if lvl_key < 0:
            return (1, 0.0, *bp_sub, *tie_key)
        return (0, lvl_key if inner_ascending else -lvl_key, *bp_sub, *tie_key)

    if inner_mode == "version":
        ver_str = str(raw.get("version") or raw.get("songVersion") or "").strip().lstrip("vV")
        ver_key = parse_version_sort_key(ver_str)
        if ver_key[0] < 0:
            return (1, (0, 0, 0), *tie_key)
        primary = ver_key if inner_ascending else (-ver_key[0], -ver_key[1], -ver_key[2])
        return (0, primary, *tie_key)

    if inner_mode == "score":
        sc = int(card.get("score", 0) or 0)
        has_score = (raw.get("hasScore", True) is not False) and sc > 0
        if not has_score:
            return (1, 0, *tie_key)
        return (0, sc if inner_ascending else -sc, *tie_key)

    if inner_mode == "potential":
        pot_val = _resolve_valid_potential(raw)
        if pot_val is None:
            return (1, 0.0, *tie_key)
        return (0, pot_val if inner_ascending else -pot_val, *tie_key)

    if inner_mode == "recent_played":
        ts_raw = float(raw.get("timePlayed", raw.get("date", 0)) or 0)
        if ts_raw > 100_000_000_000:
            ts_raw /= 1000.0
        if ts_raw <= 0:
            return (1, 0.0, *tie_key)
        return (0, ts_raw if inner_ascending else -ts_raw, *tie_key)

    if inner_mode == "title":
        raw_title = str(card.get("title") or "").strip()
        raw_title_en = str(raw.get("title_en") or card.get("title_en") or "").strip()
        empty_flag, group_rank, primary_str, tie_str = make_title_sort_key(raw_title, raw_title_en)
        if inner_ascending:
            return (empty_flag, group_rank, primary_str, tie_str, *tie_key)
        return (
            empty_flag,
            -group_rank,
            _ReverseStr(primary_str),
            _ReverseStr(tie_str),
            *tie_key,
        )

    val = float(raw.get("bp", raw.get("rating", 0.0)) or 0.0)
    if val <= 0:
        return (1, 0.0, *tie_key)
    return (0, val if inner_ascending else -val, *tie_key)


def _format_play_time(total_seconds: int) -> str:
    """Format play time in seconds as 'Xh Ym' or 'Ym' matching Pack Dashboard."""
    sec = max(0, int(total_seconds or 0))
    total_mins = sec // 60
    hours = total_mins // 60
    mins = total_mins % 60
    if hours > 0:
        return fill_args(QCoreApplication.translate("GridService", "%1h %2m"), hours, mins)
    return fill_args(QCoreApplication.translate("GridService", "%1m"), mins)


def compute_b50_cut_score(chart_constant: float, floor_potential: float) -> Optional[int]:
    """Return min integer score (0..10_000_000) whose cleared potential strictly exceeds floor_potential, or None."""
    try:
        cc = float(chart_constant or 0.0)
        floor = float(floor_potential or 0.0)
    except (TypeError, ValueError):
        return None
    if cc <= 0:
        return None
    if calculate_potential_from_score(cc, 10_000_000, is_cleared=True) <= floor:
        return None
    if calculate_potential_from_score(cc, 0, is_cleared=True) > floor:
        return 0

    lo, hi = 0, 10_000_000
    while lo < hi:
        mid = (lo + hi) // 2
        if calculate_potential_from_score(cc, mid, is_cleared=True) > floor:
            hi = mid
        else:
            lo = mid + 1
    return lo


def _format_b50_cut_text(cut_score: Optional[int], score_display_mode: str) -> str:
    """Format B50 entry cut score text for a valid BP tier header (QML draws the flag icon)."""
    if cut_score is None:
        return ""
    cut_score = max(0, int(cut_score))
    mode = str(score_display_mode or "standard").strip().lower()
    if mode == "percent":
        ceil_hundredths = (int(cut_score) + 999) // 1000
        return f"{ceil_hundredths // 100}.{ceil_hundredths % 100:02d}%"
    return f"{int(cut_score):,}"


class _CardContext(NamedTuple):
    sort_mode: str
    score_mode: str
    pm_detail_enabled: bool
    pack_mode: str
    inner_mode: str
    now_dt: datetime


def _build_card(chart: Dict[str, Any], ctx: _CardContext) -> Dict[str, Any]:
    """Build one Grid card dict (with ``_raw``) from a chart item."""
    clear_stage, lamp, is_max, loss = _normalize_chart_clear_and_max(chart)
    score = int(chart.get("bestScore", chart.get("score", 0)) or 0)
    note_count = int(chart.get("noteCount", chart.get("note_count", 0)) or 0)
    score_text = format_grid_score_text(
        score=score,
        clear_type=clear_stage,
        note_count=note_count,
        is_max=is_max,
        display_mode=ctx.score_mode,
        pm_detail_enabled=ctx.pm_detail_enabled,
        score_loss=loss,
    )

    if ctx.pack_mode == "strict":
        pack_abbr = chart.get("strictPackAbbr") or chart.get("packAbbr") or ""
    else:
        pack_abbr = chart.get("conceptualPackAbbr") or chart.get("packAbbr") or ""

    diff_name = chart.get("difficultyName") or chart.get("diffName") or ""
    diff_color_tag = chart.get("diffColorTag") or str(diff_name).lower()
    song_db_id = chart.get("songDbId")
    if song_db_id is None:
        song_db_id = chart.get("id")
    arcaea_id = chart.get("arcaeaId", "")
    difficulty = int(chart.get("difficulty", 2) or 0)
    has_score_flag = chart.get("hasScore", True) is not False
    grade_key = compute_grid_grade_key(
        score,
        is_max=is_max,
        has_score=has_score_flag,
        clear_stage=clear_stage,
    )
    extra_label, extra_value = _format_card_extra(chart, ctx.sort_mode, ctx.now_dt, ctx.inner_mode)

    return {
        "songDbId": song_db_id,
        "arcaeaId": arcaea_id,
        "title": chart.get("title") or "",
        "difficulty": difficulty,
        "diffName": diff_name,
        "diffColorTag": diff_color_tag,
        "isInscribed": bool(chart.get("isInscribed", chart.get("is_inscribed", False))) and difficulty == 3,
        "isVirtual": bool(chart.get("isVirtual", chart.get("is_virtual", False))),
        "level": str(chart.get("level") or ""),
        "rating": float(chart.get("bp", chart.get("rating", 0.0)) or 0.0),
        "score": score,
        "scoreText": score_text,
        "clearType": clear_stage,
        "clearStage": clear_stage,
        "lamp": lamp,
        "gradeKey": grade_key,
        "extraLabel": extra_label,
        "extraValue": extra_value,
        "isMax": is_max,
        "isFr": clear_stage == 5,
        "packAbbr": pack_abbr,
        "packName": chart.get("strictPack") or chart.get("pack") or "",
        "strictPackAbbr": chart.get("strictPackAbbr") or pack_abbr,
        "conceptualPackAbbr": chart.get("conceptualPackAbbr") or chart.get("packAbbr") or pack_abbr,
        "packColor": chart.get("packColor") or "",
        "isSongFavorite": bool(chart.get("isSongFavorite", False)),
        "isChartFavorite": bool(chart.get("isChartFavorite", chart.get("isFavorite", False))),
        "ignoreChart": bool(chart.get("ignoreChart", chart.get("ignore_chart", False))),
        "skillIssues": bool(chart.get("skillIssues", chart.get("skill_issues", False))),
        "hardBpm": bool(chart.get("hardBpm", chart.get("hard_bpm", False))),
        "noteCount": note_count,
        "scoreLoss": loss,
        "_raw": chart,
    }


def _build_stat_entry(chart: Dict[str, Any]) -> Dict[str, Any]:
    """Build a lightweight dict with only the fields needed by ``_aggregate_tier_stats``."""
    clear_stage, _lamp, is_max, _loss = _normalize_chart_clear_and_max(chart)
    score = int(chart.get("bestScore", chart.get("score", 0)) or 0)
    song_db_id = chart.get("songDbId")
    if song_db_id is None:
        song_db_id = chart.get("id")
    return {
        "songDbId": song_db_id,
        "arcaeaId": chart.get("arcaeaId", ""),
        "clearStage": clear_stage,
        "score": score,
        "isMax": is_max,
        "_raw": chart,
    }


def _aggregate_tier_stats(stat_cards: List[Dict[str, Any]]) -> Dict[str, Any]:
    """Aggregate M1 mini-dashboard statistics over Grid cards (reads ``_raw`` without removing it)."""
    chart_count = len(stat_cards)
    distinct_songs = {
        c["songDbId"]
        if (c.get("songDbId") is not None and c.get("songDbId") != -1)
        else c.get("arcaeaId")
        for c in stat_cards
    }
    song_count = len(distinct_songs)

    total_plays = 0
    play_time_sec = 0
    this_year_play_time_sec = 0
    played_scores: List[int] = []
    max_count = 0
    pm_count = 0
    frame_count = 0

    lamp_counts = {
        "max": 0,
        "pm_pure": 0,
        "pm": 0,
        "fr": 0,
        "hard": 0,
        "complete": 0,
        "easy": 0,
        "lost": 0,
        "unplayed": 0,
    }
    grade_counts = {
        "pm": 0,
        "ex_plus": 0,
        "ex": 0,
        "aa": 0,
        "under_aa": 0,
        "unplayed": 0,
    }

    for card in stat_cards:
        raw = card.get("_raw", {})
        plays = int(raw.get("totalPlayCount", 0) or 0)
        this_year_plays = int(raw.get("thisYearPlayCount", 0) or 0)
        length = int(raw.get("length", 0) or 0)
        if length <= 0:
            length = 135
        total_plays += plays
        play_time_sec += plays * length
        this_year_play_time_sec += this_year_plays * length

        st = card["clearStage"]
        sc = card["score"]
        is_m = card["isMax"]

        if is_m:
            max_count += 1
            lamp_counts["max"] += 1

        if st == 6:
            pm_count += 1
            lamp_counts["pm"] += 1
            if not is_m:
                lamp_counts["pm_pure"] += 1
        elif st == 5:
            lamp_counts["fr"] += 1
        elif st == 4:
            lamp_counts["hard"] += 1
        elif st == 3:
            lamp_counts["complete"] += 1
        elif st == 2:
            lamp_counts["easy"] += 1
        elif st == 1:
            lamp_counts["lost"] += 1
        else:
            lamp_counts["unplayed"] += 1

        if st > 0 or sc > 0:
            played_scores.append(sc)
            if sc >= 10_000_000:
                grade_counts["pm"] += 1
            elif sc >= 9_900_000:
                grade_counts["ex_plus"] += 1
            elif sc >= 9_800_000:
                grade_counts["ex"] += 1
            elif sc >= 9_500_000:
                grade_counts["aa"] += 1
            else:
                grade_counts["under_aa"] += 1

            # FRAME count check
            if raw.get("cut200") is not None and raw.get("scoreBelowMax") is not None:
                if is_m or _is_frame(raw, is_m):
                    frame_count += 1
            else:
                if 9_990_000 <= sc < 10_000_000:
                    frame_count += 1
        else:
            grade_counts["unplayed"] += 1

    frpm_count = lamp_counts["pm"] + lamp_counts["fr"]
    clr_count = frpm_count + lamp_counts["hard"] + lamp_counts["complete"] + lamp_counts["easy"]
    avg_score = (sum(played_scores) / len(played_scores)) if played_scores else 0.0

    return {
        "chart_count": chart_count,
        "chartCount": chart_count,
        "song_count": song_count,
        "songCount": song_count,
        "total_plays": total_plays,
        "totalPlays": total_plays,
        "frpm_count": frpm_count,
        "frpmCount": frpm_count,
        "clr_count": clr_count,
        "clrCount": clr_count,
        "all_count": chart_count,
        "allCount": chart_count,
        "lamp_counts": lamp_counts,
        "lampCounts": lamp_counts,
        "grade_counts": grade_counts,
        "gradeCounts": grade_counts,
        "avg_score": avg_score,
        "avgScore": avg_score,
        "max_count": max_count,
        "maxCount": max_count,
        "pm_count": pm_count,
        "pmCount": pm_count,
        "frame_count": frame_count,
        "frameCount": frame_count,
        "play_time_sec": play_time_sec,
        "playTimeSec": play_time_sec,
        "play_time_str": _format_play_time(play_time_sec),
        "playTimeStr": _format_play_time(play_time_sec),
        "this_year_play_time_sec": this_year_play_time_sec,
        "thisYearPlayTimeSec": this_year_play_time_sec,
        "this_year_play_time_str": _format_play_time(this_year_play_time_sec),
        "thisYearPlayTimeStr": _format_play_time(this_year_play_time_sec),
    }


_SONG_REP_KEY: Dict[str, str] = {
    "bp": "bp",
    "level": "bp",
    "s_bp": "s_bp",
    "perceived_bp": "perceived_bp",
    "score": "score",
    "potential": "potential",
    "recent_played": "recent",
    "version": "bp",
    "title": "bp",
}


def _rep_value(chart: Dict[str, Any], key: str) -> Optional[float]:
    """Value a chart competes with for a song's representative difficulty (None = not eligible)."""
    if key in ("bp", "s_bp", "perceived_bp"):
        raw = chart.get(key, chart.get("rating", 0.0) if key == "bp" else 0.0)
        val = float(raw or 0.0)
        return val if val > 0 else None
    played = chart.get("hasScore", True) is not False
    if key == "score":
        val = int(chart.get("bestScore", chart.get("score", 0)) or 0)
        return float(val) if played and val > 0 else None
    if key == "potential":
        pot = chart.get("potential")
        if not played or pot is None:
            return None
        try:
            return float(pot)
        except (TypeError, ValueError):
            return None
    if key == "recent":
        ts = float(chart.get("timePlayed", chart.get("date", 0)) or 0)
        return ts if ts > 0 else None
    return None


def _is_chart_played(chart: Dict[str, Any]) -> bool:
    """Return True if the chart has a play record."""
    if "hasScore" in chart:
        return bool(chart.get("hasScore"))
    clear_stage = int(chart.get("clearStage", chart.get("clearType", 0)) or 0)
    score = int(chart.get("bestScore", chart.get("score", 0)) or 0)
    ts = float(chart.get("timePlayed", chart.get("date", 0)) or 0)
    return clear_stage > 0 or score > 0 or ts > 0


def pick_song_rep_diff(song_charts: List[Dict[str, Any]], mode: str) -> int:
    """Representative difficulty of a song for a Grid sort mode.

    Mirrors StatisticsService._build_song_item's bestDiffFor* rules: the first chart in the
    given order with the strictly highest value wins. Falls back to the highest-BP chart, then
    to the highest played difficulty, then to the highest difficulty overall.
    """
    if not song_charts:
        return -1
    key = _SONG_REP_KEY.get(str(mode or "bp").strip().lower(), "bp")
    for k in (key, "bp"):
        best_diff, best_val = -1, None
        for chart in song_charts:
            val = _rep_value(chart, k)
            if val is not None and (best_val is None or val > best_val):
                best_val, best_diff = val, int(chart.get("difficulty", 0) or 0)
        if best_diff >= 0:
            return best_diff
    diff_rank = {d: i for i, d in enumerate(DIFFICULTY_ORDER)}
    played_charts = [c for c in song_charts if _is_chart_played(c)]
    pool = played_charts if played_charts else song_charts
    best = max(pool, key=lambda c: diff_rank.get(int(c.get("difficulty", 0) or 0), -1))
    return int(best.get("difficulty", 0) or 0)


def _group_song_charts(charts: List[Dict[str, Any]]) -> List[List[Dict[str, Any]]]:
    """Group chart items by song, keeping first-seen song order and DIFFICULTY_ORDER inside a song."""
    groups: Dict[Any, List[Dict[str, Any]]] = {}
    for chart in charts:
        sid = chart.get("songDbId")
        if sid is None:
            sid = chart.get("arcaeaId")
        groups.setdefault(sid, []).append(chart)
    order = {d: i for i, d in enumerate(DIFFICULTY_ORDER)}
    for group in groups.values():
        group.sort(key=lambda c: order.get(int(c.get("difficulty", 0) or 0), 99))
    return list(groups.values())


def _chart_diff(chart: Dict[str, Any]) -> int:
    return int(chart.get("difficulty", 0) or 0)


def _pick_played_top_bp_diff(song_charts: List[Dict[str, Any]]) -> int:
    """Highest-BP chart among the played ones; the highest-BP chart overall when none is played."""
    played = [c for c in song_charts if _is_chart_played(c)]
    return pick_song_rep_diff(played or song_charts, "bp")


def pick_song_group_rep_diff(
    song_charts: List[Dict[str, Any]],
    sort_mode: str,
    inner_mode: str,
    now_dt: datetime,
) -> Tuple[int, Tuple[bool, Any, str, str]]:
    """Song Grid representative difficulty and the tier it belongs to.

    The group sort picks the song's tier (``pick_song_rep_diff`` on the group sort); among the
    song's charts in that tier the in-group sort picks the representative:
    - Title, and Score in Title / Version groups: the highest-BP played chart (highest BP overall
      when none is played).
    - Otherwise: the chart with the highest in-group sort value (``pick_song_rep_diff``).
    Invalid tiers (unknown / unplayed) keep the group sort's own pick.
    """
    mode = str(sort_mode or "bp").strip().lower()
    inner = str(inner_mode or "").strip().lower()

    def tier_of(chart: Dict[str, Any]) -> Tuple[bool, Any, str, str]:
        clear_stage, _lamp, is_max, _loss = _normalize_chart_clear_and_max(chart)
        return _get_tier_info(chart, mode, clear_stage, is_max, now_dt, use_song_version=True)

    group_diff = pick_song_rep_diff(song_charts, mode)
    group_chart = next(c for c in song_charts if _chart_diff(c) == group_diff)
    tier = tier_of(group_chart)
    if not tier[0]:
        # Unknown / unplayed tiers lump every chart together; keep the group sort's fallback pick.
        return group_diff, tier
    candidates = [c for c in song_charts if c is group_chart or tier_of(c)[2] == tier[2]]

    if inner == "title" or (inner == "score" and mode in ("title", "version")):
        return _pick_played_top_bp_diff(candidates), tier
    return pick_song_rep_diff(candidates, inner or mode), tier


def _diff_chips(song_charts: List[Dict[str, Any]], rep_diff: int) -> List[Dict[str, Any]]:
    chips = []
    for chart in song_charts:
        diff = int(chart.get("difficulty", 0) or 0)
        name = chart.get("difficultyName") or chart.get("diffName") or ""
        chips.append({
            "difficulty": diff,
            "diffColorTag": chart.get("diffColorTag") or str(name).lower(),
            "level": str(chart.get("level") or ""),
            "isRep": diff == rep_diff,
        })
    return chips


def build_grid_tiers(
    charts: List[Dict[str, Any]],
    sort_mode: str = "bp",
    sort_ascending: bool = False,
    score_display_mode: str = "standard",
    pm_detail_enabled: bool = True,
    pack_classification_mode: str = "strict",
    inner_sort_mode: Optional[str] = None,
    inner_sort_ascending: Optional[bool] = None,
    b50_floor_potential: Optional[float] = None,
    item_kind: str = "chart",
) -> List[Dict[str, Any]]:
    """Group filtered charts into dynamic Grid tiers with M1 mini-dashboard statistics.

    ``item_kind == "song"``: ``charts`` holds every filtered chart; each song becomes one card at
    its representative difficulty (``pick_song_rep_diff``) and tier stats aggregate over those
    representative cards (1 per song) while keeping ``chartCount`` as the filtered chart total.
    """
    if not charts:
        return []

    now_dt = datetime.now()
    norm_pack_mode = str(pack_classification_mode or "strict").strip().lower()
    norm_score_mode = str(score_display_mode or "standard").strip().lower()
    norm_sort_mode = str(sort_mode or "bp").strip().lower()

    def_inner_mode, def_inner_asc = default_inner_sort(norm_sort_mode)
    allowed_inner = allowed_inner_sorts(norm_sort_mode)
    cand_inner_mode = str(inner_sort_mode or "").strip().lower() if inner_sort_mode is not None else ""
    if cand_inner_mode in allowed_inner:
        eff_inner_mode = cand_inner_mode
        eff_inner_asc = (
            default_inner_sort_ascending(eff_inner_mode)
            if inner_sort_ascending is None
            else bool(inner_sort_ascending)
        )
    elif not cand_inner_mode:
        eff_inner_mode = def_inner_mode
        eff_inner_asc = def_inner_asc if inner_sort_ascending is None else bool(inner_sort_ascending)
    else:
        eff_inner_mode = def_inner_mode
        eff_inner_asc = def_inner_asc

    tier_buckets: Dict[str, Dict[str, Any]] = {}

    ctx = _CardContext(norm_sort_mode, norm_score_mode, pm_detail_enabled, norm_pack_mode, eff_inner_mode, now_dt)

    is_song = str(item_kind or "chart").strip().lower() == "song"
    if is_song:
        entries = []
        for song_charts in _group_song_charts(charts):
            rep_diff, tier_info = pick_song_group_rep_diff(
                song_charts, norm_sort_mode, eff_inner_mode, now_dt
            )
            rep = next(c for c in song_charts if _chart_diff(c) == rep_diff)
            entries.append((rep, song_charts, rep_diff, tier_info))
    else:
        entries = [(chart, None, -1, None) for chart in charts]

    for chart, song_charts, rep_diff, tier_info in entries:
        if tier_info is None:
            clear_stage, _lamp, is_max, _loss = _normalize_chart_clear_and_max(chart)
            tier_info = _get_tier_info(chart, norm_sort_mode, clear_stage, is_max, now_dt)
        is_valid, tier_key, tier_id, tier_title = tier_info

        if tier_id not in tier_buckets:
            tier_buckets[tier_id] = {
                "is_valid": is_valid,
                "tier_key": tier_key,
                "id": tier_id,
                "title": tier_title,
                "raw_items": [],
            }

        card = _build_card(chart, ctx)
        if is_song:
            card["cardKind"] = "song"
            card["diffChips"] = _diff_chips(song_charts, rep_diff)
            card["_songChartCount"] = len(song_charts)
        else:
            card["cardKind"] = "chart"
            card["diffChips"] = []
        tier_buckets[tier_id]["raw_items"].append(card)

    # Sort tiers: valid tiers first (ordered by tier_key and sort_ascending), invalid/unplayed tiers at the bottom
    valid_tiers = [b for b in tier_buckets.values() if b["is_valid"]]
    invalid_tiers = [b for b in tier_buckets.values() if not b["is_valid"]]
    invalid_tiers.sort(key=lambda b: b["tier_key"], reverse=True)

    valid_tiers.sort(key=lambda b: b["tier_key"], reverse=not bool(sort_ascending))
    ordered_buckets = valid_tiers + invalid_tiers

    result_tiers: List[Dict[str, Any]] = []
    for bucket in ordered_buckets:
        cards = bucket["raw_items"]
        cards.sort(key=lambda c: _make_inner_sort_key(c, eff_inner_mode, eff_inner_asc))

        stats = _aggregate_tier_stats(cards)
        if is_song:
            filtered_chart_count = sum(int(card.pop("_songChartCount", 1)) for card in cards)
            stats["chart_count"] = filtered_chart_count
            stats["chartCount"] = filtered_chart_count
        for card in cards:
            card.pop("_raw", None)

        if norm_sort_mode == "bp" and b50_floor_potential is not None and bucket["is_valid"]:
            b50_cut_score = compute_b50_cut_score(bucket["tier_key"], b50_floor_potential)
            b50_cut_text = _format_b50_cut_text(b50_cut_score, norm_score_mode)
        else:
            b50_cut_score = None
            b50_cut_text = ""

        tier = {
            "id": bucket["id"],
            "tierId": bucket["id"],
            "title": bucket["title"],
            "tierLabel": bucket["title"],
            "b50CutScore": b50_cut_score,
            "b50CutText": b50_cut_text,
            "itemKind": "song" if is_song else "chart",
        }
        tier.update(stats)
        tier["charts"] = cards
        result_tiers.append(tier)

    return result_tiers


def _pack_record(
    key: str,
    value: str,
    song_title: str = "",
    diff_color_tag: str = "",
    level: str = "",
    jacket: str = "",
    song_id: str = "",
    diff_index: int = -1,
    song_db_id: int = -1,
) -> Dict[str, Any]:
    return {
        "key": key,
        "value": value,
        "songTitle": song_title,
        "diffColorTag": diff_color_tag,
        "level": level,
        "jacketPath": jacket,
        "songId": song_id,
        "diffIndex": diff_index,
        "songDbId": song_db_id,
    }


def _to_song_db_id(raw: Any) -> int:
    try:
        return int(raw) if raw is not None else -1
    except (ValueError, TypeError):
        return -1


def _pack_rec_db_id(rec: Dict[str, Any]) -> int:
    raw = rec.get("song_db_id")
    if raw is None:
        raw = rec.get("songDbId")
    return _to_song_db_id(raw)


def _pack_payload(pack: Dict[str, Any]) -> Dict[str, Any]:
    """Left-list Pack-Grid item data: identity, sort representative and the three fixed records."""
    pot = pack.get("top_potential") or {}
    pot_val = float(pot.get("potential") or pot.get("value") or 0.0)
    best_ptt = (
        _pack_record("best_ptt", f"{pot_val:.2f}", pot.get("song_title", ""), pot.get("diff_color_tag", ""),
                     pot.get("level_str", ""), pot.get("jacket_path", ""),
                     str(pot.get("song_id") or ""), int(pot.get("diff_index", -1) if pot.get("diff_index") is not None else -1),
                     _pack_rec_db_id(pot))
        if pot_val > 0 else _pack_record("best_ptt", "-")
    )
    sc = pack.get("top_score") or {}
    sc_val = int(sc.get("score") or sc.get("value") or 0)
    best_score = (
        _pack_record("best_score", f"{sc_val:,}", sc.get("song_title", ""), sc.get("diff_color_tag", ""),
                     sc.get("level_str", ""), sc.get("jacket_path", ""),
                     str(sc.get("song_id") or ""), int(sc.get("diff_index", -1) if sc.get("diff_index") is not None else -1),
                     _pack_rec_db_id(sc))
        if sc_val > 0 else _pack_record("best_score", "-")
    )
    mp_count = int(pack.get("most_played_song_count") or 0)
    mp_db_id = pack.get("most_played_song_db_id")
    if mp_db_id is None and pack.get("most_played_list"):
        mp_db_id = (pack["most_played_list"][0] or {}).get("song_db_id")
    mp_db_id_int = _to_song_db_id(mp_db_id)
    # Most Played is a per-song count: no difficulty, so the level cell stays empty.
    most_played = (
        _pack_record("most_played", str(mp_count), pack.get("most_played_song_title", ""), "", "",
                     pack.get("most_played_jacket_path", ""), str(pack.get("most_played_song_id") or ""),
                     int(pack.get("most_played_thumb_diff") if pack.get("most_played_thumb_diff") is not None else -1),
                     mp_db_id_int)
        if mp_count > 0 else _pack_record("most_played", "-")
    )
    return {
        "name": pack.get("name", ""),
        "version": str(pack.get("version") or ""),
        "packColor": pack.get("pack_color") or pack.get("color") or "",
        "songCount": int(pack.get("song_count") or 0),
        "totalPlays": int(pack.get("total_plays") or 0),
        "isPackFavorite": bool(pack.get("isPackFavorite", False)),
        "isPackFavoritable": bool(pack.get("isPackFavoritable", True)),
        "rep": dict(pack.get("top_representative") or {}),
        "records": [best_ptt, best_score, most_played],
    }


def build_pack_grid_tiers(
    packs: List[Dict[str, Any]],
    charts: List[Dict[str, Any]],
    inner_mode: Optional[str],
    inner_ascending: Optional[bool],
    score_display_mode: str,
    pm_detail_enabled: bool,
    pack_classification_mode: str,
    pack_sort_mode: Optional[str] = None,
) -> List[Dict[str, Any]]:
    """Pack-Grid tiers: one per pack, in the given pack order; song cards at the in-group sort's rep diff.

    ``charts`` holds every filtered chart item; a pack's cards are its ``songs`` that still have charts.
    """
    def_mode, def_asc = default_pack_inner_sort(pack_sort_mode)
    cand_mode = str(inner_mode or "").strip().lower() if inner_mode is not None else ""
    if cand_mode in PACK_INNER_SORTS:
        mode = cand_mode
        eff_asc = (
            default_inner_sort_ascending(mode)
            if inner_ascending is None
            else bool(inner_ascending)
        )
    elif not cand_mode:
        mode = def_mode
        eff_asc = def_asc if inner_ascending is None else bool(inner_ascending)
    else:
        mode = def_mode
        eff_asc = def_asc
    now_dt = datetime.now()
    ctx = _CardContext(
        "title",
        str(score_display_mode or "standard").strip().lower(),
        pm_detail_enabled,
        str(pack_classification_mode or "strict").strip().lower(),
        mode,
        now_dt,
    )
    by_song: Dict[str, List[Dict[str, Any]]] = {}
    by_arcaea_fallback: Dict[str, List[Dict[str, Any]]] = {}
    for group in _group_song_charts(charts):
        raw_db_id = group[0].get("songDbId")
        arcaea_key = str(group[0].get("arcaeaId", ""))
        song_key = str(raw_db_id) if raw_db_id is not None else arcaea_key
        by_song[song_key] = group
        if arcaea_key and arcaea_key not in by_arcaea_fallback:
            by_arcaea_fallback[arcaea_key] = group

    result: List[Dict[str, Any]] = []
    for pack in packs:
        cards: List[Dict[str, Any]] = []
        stat_cards: List[Dict[str, Any]] = []
        for song in pack.get("songs", []):
            raw_song_db_id = song.get("songDbId")
            if raw_song_db_id is None:
                raw_song_db_id = song.get("song_db_id")
            if raw_song_db_id is not None:
                song_charts = by_song.get(str(raw_song_db_id))
            else:
                fallback_key = str(song.get("arcaeaId") or song.get("id") or "")
                song_charts = by_song.get(fallback_key) or by_arcaea_fallback.get(fallback_key)
            if not song_charts:
                continue
            rep_diff = pick_song_rep_diff(song_charts, mode)
            rep = next(c for c in song_charts if int(c.get("difficulty", 0) or 0) == rep_diff)
            card = _build_card(rep, ctx)
            card["extraLabel"], card["extraValue"] = format_pack_card_extra(rep, mode, now_dt)
            card["cardKind"] = "song"
            card["diffChips"] = _diff_chips(song_charts, rep_diff)
            cards.append(card)
            stat_cards.append(card)
            for c in song_charts:
                if c is not rep:
                    stat_cards.append(_build_stat_entry(c))
        if not cards:
            continue
        cards.sort(key=lambda c: _make_inner_sort_key(c, mode, eff_asc))
        stats = _aggregate_tier_stats(stat_cards)
        for card in cards:
            card.pop("_raw", None)
        name = str(pack.get("name", ""))
        tier = {
            "id": "pack_" + name,
            "tierId": "pack_" + name,
            "title": name,
            "tierLabel": name,
            "b50CutScore": None,
            "b50CutText": "",
            "itemKind": "pack",
            "pack": _pack_payload(pack),
        }
        tier.update(stats)
        tier["charts"] = cards
        result.append(tier)
    return result
