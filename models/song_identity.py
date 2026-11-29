"""Pure normalization key functions for song title, artist, and disambiguators."""

import re
import unicodedata

# Greek and Cyrillic lowercase visual homoglyphs mapped to Latin equivalents.
# Applied after NFKC, casefold, and NFD so accented characters match by base char.
_CONFUSABLES: dict[str, str] = {
    # Greek lowercase
    "\u03b1": "a",  # α
    "\u03b5": "e",  # ε
    "\u03b9": "i",  # ι
    "\u03ba": "k",  # κ
    "\u03bd": "v",  # ν
    "\u03bf": "o",  # ο
    "\u03c1": "p",  # ρ
    "\u03c4": "t",  # τ
    "\u03c5": "u",  # υ
    "\u03c7": "x",  # χ
    # Cyrillic lowercase
    "\u0430": "a",  # а
    "\u0435": "e",  # е
    "\u043a": "k",  # к
    "\u043e": "o",  # о
    "\u0440": "p",  # р
    "\u0441": "c",  # с
    "\u0443": "y",  # у
    "\u0445": "x",  # х
    "\u0455": "s",  # ѕ
    "\u0456": "i",  # і
    "\u0458": "j",  # ј
}
_CONFUSABLES_TABLE = str.maketrans(_CONFUSABLES)

_PRESERVED_MN = frozenset({"\u3099", "\u309a"})  # Japanese dakuten / handakuten
_DISAMBIGUATOR_RE = re.compile(r"^(.*\S)\((.+)\)$")
_ARTIST_MULTI_RE = re.compile(r"\s*[×✕]\s*|\s+x\s+")
_ARTIST_SEP_RE = re.compile(r"\s*([&/,+])\s*")
_ARTIST_WORD_SEP_RE = re.compile(r"\s*\b(vs|feat)\b\.?\s*")


def title_key(s: str | None) -> str:
    """Normalize a song title for deterministic cross-source matching."""
    if not s:
        return ""
    text = unicodedata.normalize("NFKC", s).casefold()
    text = unicodedata.normalize("NFD", text).translate(_CONFUSABLES_TABLE)
    text = "".join(
        ch for ch in text if unicodedata.category(ch) != "Mn" or ch in _PRESERVED_MN
    )
    text = unicodedata.normalize("NFC", text)
    return " ".join(text.split())


def artist_key(s: str | None) -> str:
    """Normalize an artist name, unifying common collaboration separators."""
    text = title_key(s)
    if not text:
        return ""
    text = _ARTIST_MULTI_RE.sub("x", text)
    text = _ARTIST_SEP_RE.sub(r"\1", text)
    text = _ARTIST_WORD_SEP_RE.sub(r"\1", text)
    return " ".join(text.split())


def split_disambiguator(title: str) -> tuple[str, str] | None:
    """Split a trailing parenthetical disambiguator with no preceding space."""
    m = _DISAMBIGUATOR_RE.match(title)
    if not m:
        return None
    return (m.group(1), m.group(2))
