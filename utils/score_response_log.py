"""Remembers when each Arcaea Online score response arrived.

A page is saved some time after the server produced it. Around New Year that gap matters, so the data
read from the page is matched back to the response that carried it.
"""
from __future__ import annotations

import time
from collections import deque
from dataclasses import dataclass
from email.utils import parsedate_to_datetime

# The API the score page calls on its own. Responses are only observed, never requested.
SCORES_URL_PART = "webapi/score/song/me/"
MAX_RESPONSES = 50


@dataclass(frozen=True)
class Observation:
    at: int        # epoch ms
    exact: bool    # False: no matching response, `at` is the save time (later than the real one)


def _find_scores(node) -> list[dict]:
    """Every score dict in the payload. The surrounding structure is not assumed."""
    if isinstance(node, dict):
        if "song_id" in node and "time_played" in node:
            return [node]
        node = list(node.values())
    if isinstance(node, list):
        return [score for child in node for score in _find_scores(child)]
    return []


def _signature(scores: list[dict]) -> frozenset:
    return frozenset(
        (s.get("song_id"), s.get("difficulty"), s.get("time_played"), s.get("yearly_play_count"))
        for s in scores
    )


class ScoreResponseLog:
    def __init__(self):
        self._entries: deque[tuple[frozenset, int]] = deque(maxlen=MAX_RESPONSES)

    def handle_response(self, response) -> None:
        """Playwright "response" listener. Never raises."""
        try:
            if SCORES_URL_PART not in response.url:
                return
            received_at = int(time.time() * 1000)
            headers = response.headers
            if "json" not in headers.get("content-type", "").lower():
                return
            scores = _find_scores(response.json())
            if not scores:
                return
            self._entries.append((_signature(scores), self._server_time(headers) or received_at))
        except Exception:
            # Unreadable responses stay unmatched; the page is then treated as inexact.
            pass

    @staticmethod
    def _server_time(headers: dict) -> int | None:
        try:
            return int(parsedate_to_datetime(headers["date"]).timestamp() * 1000)
        except (KeyError, TypeError, ValueError):
            return None

    def observe(self, scores: list[dict], now_ms: int) -> Observation:
        """When the page holding ``scores`` was received. The earliest match wins: identical counts
        cannot appear on both sides of the reset unless they are all 0, and then nothing is counted."""
        if scores:
            signature = _signature(scores)
            times = [at for entry, at in self._entries if entry == signature]
            if times:
                return Observation(min(times), True)
        return Observation(now_ms, False)
