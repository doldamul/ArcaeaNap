"""Recap 핸들러: 타이틀바 Recap 아이콘 노출 판정."""
import json
import os
import sqlite3
from datetime import datetime

from PyQt6.QtCore import QObject, QRectF, Qt, QUrl, pyqtProperty, pyqtSignal, pyqtSlot
from PyQt6.QtGui import QBrush, QDesktopServices, QGuiApplication, QImage, QPainter

from repositories.score_repository import CountModeCompletionRepository
from services.connection_store import load_client_connections
from repositories import song_repository
from services.recap_export import next_save_path, save_dir
from services.recap_service import build_recap, is_recap_available
from utils.configuration import get_cache_dir


# 저장 카드의 모퉁이 반경. 너비 1120px 기준이며 다른 크기에서는 비례한다.
_CORNER_RADIUS_RATIO = 48 / 1120


def _round_corners(image: QImage) -> QImage:
    """모퉁이를 둥글게 깎고 바깥을 투명하게 한 복사본."""
    rounded = QImage(image.size(), QImage.Format.Format_ARGB32_Premultiplied)
    rounded.fill(Qt.GlobalColor.transparent)
    painter = QPainter(rounded)
    painter.setRenderHint(QPainter.RenderHint.Antialiasing)
    painter.setPen(Qt.PenStyle.NoPen)
    painter.setBrush(QBrush(image))
    radius = image.width() * _CORNER_RADIUS_RATIO
    painter.drawRoundedRect(QRectF(rounded.rect()), radius, radius)
    painter.end()
    return rounded


def _now() -> datetime:
    return datetime.now()


def _is_connected() -> bool:
    try:
        return bool(load_client_connections().get("arcaea_online", {}).get("connected", False))
    except Exception as e:
        print(f"[RecapHandler] Error loading connections: {e}")
        return False


def _load_completions() -> dict:
    try:
        db_path = os.path.join(get_cache_dir(), "user_scores.db")
        if not os.path.exists(db_path):
            return {}
        conn = sqlite3.connect(db_path)
        try:
            return CountModeCompletionRepository().get_all(conn.cursor())
        finally:
            conn.close()
    except Exception as e:
        print(f"[RecapHandler] Error loading completions: {e}")
        return {}


def _load_profile() -> dict:
    try:
        ao = load_client_connections().get("arcaea_online", {})
        if not ao.get("connected", False):
            return {}
        return {"name": ao.get("name", ""), "rating": ao.get("rating")}
    except Exception as e:
        print(f"[RecapHandler] Error loading profile: {e}")
        return {}


class RecapHandler(QObject):
    availabilityChanged = pyqtSignal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._available = False
        self._promo_visible = False
        self._b50_floor_provider = None

    def set_b50_floor_provider(self, fn):
        self._b50_floor_provider = fn

    @pyqtProperty(bool, notify=availabilityChanged)
    def available(self):
        return self._available

    @pyqtProperty(bool, notify=availabilityChanged)
    def promoVisible(self):
        return self._promo_visible

    @pyqtSlot()
    def refresh(self):
        now = _now()
        connected = _is_connected()
        available = is_recap_available(now, connected, _load_completions())
        promo = now.month == 12 and connected and not available
        if available != self._available or promo != self._promo_visible:
            self._available = available
            self._promo_visible = promo
            self.availabilityChanged.emit()

    @pyqtSlot(result="QVariant")
    def buildSlides(self):
        floor = None
        if self._b50_floor_provider is not None:
            try:
                floor = self._b50_floor_provider()
            except Exception as e:
                print(f"[RecapHandler] Error getting b50 floor: {e}")
        songs_db = song_repository.get_db_path()
        slides = build_recap(
            os.path.join(get_cache_dir(), "user_scores.db"),
            songs_db if os.path.exists(songs_db) else None,
            _now().year,
            _load_profile(),
            floor,
        )
        # QVariant 변환을 위해 튜플 등을 JSON 호환 타입으로 정리
        return json.loads(json.dumps(slides, default=str))

    @pyqtSlot(int, result=str)
    def nextSavePath(self, slideNo):
        return next_save_path(save_dir(), _now().year, slideNo)

    @pyqtSlot(str, result=bool)
    def finishSave(self, path):
        image = QImage(path)
        if image.isNull():
            return False
        if not _round_corners(image).save(path, "PNG"):
            return False
        # 클립보드는 알파를 지원하지 않는 곳이 있어 모퉁이를 깎지 않은 원본을 넣는다.
        QGuiApplication.clipboard().setImage(image)
        return True

    @pyqtSlot()
    def openSaveFolder(self):
        QDesktopServices.openUrl(QUrl.fromLocalFile(save_dir()))
