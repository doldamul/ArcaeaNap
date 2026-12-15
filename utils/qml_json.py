"""JSON hand-off of large nested data to QML.

A QVariantList/QVariantMap property reaches QML as a lazy wrapper that converts the nested maps
again on every read, so data read from many bindings pays the conversion many times. Exposing the
same data as one JSON string lets QML JSON.parse it once into plain JS arrays/objects
(statistics_ui.qml parseHandlerJson maps null back to undefined, as None arrived before).
"""
import json
import logging
from typing import Any


def _default(o: Any) -> Any:
    if isinstance(o, (set, frozenset)):
        return list(o)
    raise TypeError(f"not JSON serializable: {type(o).__name__}")


def to_qml_json(data: Any, label: str) -> str:
    """Serialize for QML; "" when the data is not JSON-safe (e.g. NaN) so QML falls back to the QVariant property."""
    try:
        return json.dumps(data, ensure_ascii=False, separators=(",", ":"), allow_nan=False, default=_default)
    except (TypeError, ValueError) as e:
        logging.warning(f"[QML JSON] {label} falls back to QVariant: {e}")
        return ""
