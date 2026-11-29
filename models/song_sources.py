"""Dataclasses representing raw song sources and linked song entities."""

from dataclasses import dataclass


@dataclass
class SheetChart:
    difficulty: int
    level: str | None
    bp: float | None
    perceived_bp: float | None
    s_bp: float | None
    note_count: int | None
    cut_200: int | None
    ignore_chart: int | None
    skill_issues: int | None
    hard_bpm: int | None
    is_inscribed: int


@dataclass
class SheetSong:
    title: str
    charts: dict[int, SheetChart]


@dataclass
class WikiSong:
    title: str
    artist: str
    length: int | None
    bpm: str | None
    pack: str | None
    pack_abbr: str | None
    version: str | None
    pack_color: str | None
    chart_versions: dict[int, str]
    is_inscribed_byd: bool


@dataclass
class AoObservation:
    arcaea_id: str
    difficulty: int
    title_en: str
    title_jp: str
    artist: str
    note_count: int | None


@dataclass
class AoUnit:
    arcaea_id: str
    title_en: str
    title_jp: str
    artist: str
    note_counts: dict[int, int | None]


@dataclass
class Entity:
    sheet: SheetSong | None
    ao: AoUnit | None
    wiki: WikiSong | None

    @property
    def difficulties(self) -> set[int]:
        diffs: set[int] = set()
        if self.sheet is not None:
            diffs.update(self.sheet.charts.keys())
        if self.ao is not None:
            diffs.update(self.ao.note_counts.keys())
        return diffs

    @property
    def anchor_difficulty(self) -> int | None:
        diffs = self.difficulties
        return min(diffs) if diffs else None

    @property
    def link_status(self) -> str:
        if self.sheet is not None and self.ao is not None:
            return "full" if self.wiki is not None else "no_wiki"
        if self.ao is not None:
            return "no_sheet" if self.wiki is not None else "ao_only"
        if self.sheet is not None:
            return "sheet_only"
        return "wiki_only"


@dataclass
class LinkResult:
    entities: list[Entity]
    warnings: list[str]
