"""Analysis 핸들러: ArcaeaOnline 분석기와 QML 간 브릿지."""
import os
import random
import sqlite3
import threading
from datetime import datetime
from utils.configuration import config, get_cache_dir
from PyQt6.QtCore import QObject, pyqtSlot, pyqtSignal, QVariant, QUrl, QCoreApplication
from utils.web_arcaeaonline import ArcaeaOnline
from repositories.score_repository import PinRepository, CountModeCompletionRepository, PlayCountRepository
from services.year_boundary import current_count_year
from services.write_conflict_guard import detect_recent_external_activity


def _now() -> datetime:
    return datetime.now()


def _format_timestamp(ts) -> str:
    """Unix 타임스탬프(ms) → 'YYYY-MM-DD HH:MM' 포맷. 유효하지 않으면 '-'."""
    if not ts or ts <= 0:
        return "-"
    try:
        dt = datetime.fromtimestamp(ts / 1000)
        return dt.strftime("%Y-%m-%d %H:%M")
    except (OSError, ValueError, OverflowError):
        return "-"


class AnalysisHandler(QObject):
    logAdded = pyqtSignal(str, arguments=['message'])
    dataUpdated = pyqtSignal()  # Emitted when user_scores.db or thumbnails are updated
    pinUpdated = pyqtSignal()   # Emitted when pin data is updated
    statusChanged = pyqtSignal(str, arguments=['status'])  # Emitted when analysis status changes
    progressChanged = pyqtSignal()  # Emitted when progress data (checked_page/total_page) changes
    sessionReset = pyqtSignal(str, arguments=['message'])  # Emitted when session is auto-reset
    writeConflictDetected = pyqtSignal(str, arguments=['message'])
    browserNotInstalled = pyqtSignal()  # Emitted when browser is not found

    def __init__(self, theme_handler=None):
        super().__init__()
        self._theme_handler = theme_handler
        self.analyzer = ArcaeaOnline(dark_mode=bool(theme_handler.isDarkMode) if theme_handler else False)  # Create on init to load pin_updates from DB
        self.thread = None
        self._settings_handler = None  # Reference to SettingsHandler
        self._pin_repo = PinRepository()
        self._force_start_once = False
        if theme_handler:
            theme_handler.isDarkModeChanged.connect(self._handle_dark_mode_changed)

    def _handle_dark_mode_changed(self, is_dark_mode):
        if self.analyzer:
            self.analyzer.set_dark_mode(is_dark_mode)

    def _current_browser_dark_mode(self):
        if not self._theme_handler:
            return False
        return bool(self._theme_handler.isDarkMode)

    def set_settings_handler(self, settings_handler):
        """Set reference to SettingsHandler for connection status updates."""
        self._settings_handler = settings_handler

    @pyqtSlot()
    def startAnalysis(self):
        if self.thread and self.thread.is_alive():
            print("Analysis already running, bringing browser to front...")
            if self.analyzer:
                self.analyzer.bring_to_front()
            return

        # Check browser installation before starting
        from services.browser_bootstrap import is_browser_installed
        if not is_browser_installed():
            self.browserNotInstalled.emit()
            return

        if not self._force_start_once:
            conflict = detect_recent_external_activity("user_scores_db")
            if conflict:
                message = (
                    "Recent write activity to user_scores.db was detected from another client.\n"
                    f"- host: {conflict.hostname}\n"
                    f"- operation: {conflict.operation or 'unknown'}\n"
                    "Force Start may cause data conflicts."
                )
                self.writeConflictDetected.emit(message)
                return
        self._force_start_once = False

        print("Starting analysis thread...")
        # Reuse existing analyzer or create new one
        if not self.analyzer:
            self.analyzer = ArcaeaOnline(dark_mode=self._current_browser_dark_mode())
        self.analyzer.set_log_callback(self.emit_log)
        self.analyzer.set_data_changed_callback(self.emit_data_updated)
        self.analyzer.set_pin_changed_callback(self.emit_pin_updated)
        self.analyzer.set_status_changed_callback(self.emit_status_changed)
        self.analyzer.set_progress_changed_callback(self.emit_progress_changed)
        self.analyzer.set_session_reset_callback(self.emit_session_reset)
        self.analyzer.set_login_completed_callback(self.emit_login_completed)

        self.thread = threading.Thread(target=self.analyzer.start, daemon=True)
        self.thread.start()

    @pyqtSlot()
    def startAnalysisForce(self):
        self._force_start_once = True
        self.startAnalysis()

    @pyqtSlot()
    def stopAnalysis(self):
        if self.analyzer:
            print("Stopping analysis...")
            self.analyzer.stop()
            # Thread will join naturally as start() returns

    def emit_log(self, message):
        self.logAdded.emit(message)

    def emit_data_updated(self):
        self.dataUpdated.emit()

    def emit_pin_updated(self):
        self.pinUpdated.emit()

    def emit_status_changed(self):
        if self.analyzer:
            self.statusChanged.emit(self.analyzer.status.status)

    def emit_progress_changed(self):
        self.progressChanged.emit()

    def emit_session_reset(self, message):
        self.sessionReset.emit(message)

    def emit_login_completed(self):
        """Called when login is completed - notify SettingsHandler to update UI."""
        if self._settings_handler:
            self._settings_handler.arcaeaOnlineConnectionChanged.emit()

    @pyqtSlot()
    def refreshViewData(self):
        """Force Analyze tab to re-read status/pin/progress/thumbnail data from current cache path."""
        self.pinUpdated.emit()
        self.progressChanged.emit()
        self.dataUpdated.emit()
        self.statusChanged.emit(self.getStatus())

    @pyqtSlot(result=str)
    def getStatus(self):
        """Returns current analysis status: 'closed', 'login', 'ready', 'analyzing'"""
        if self.analyzer:
            return self.analyzer.status.status
        return 'closed'

    @pyqtSlot(result='QVariant')
    def getPinDates(self):
        """
        Returns extended pin data for each difficulty.
        Returns:
            dict: {
                difficulty_code(str): {
                    'updated_at': int,     # pin updated timestamp (ms)
                    'time_played': int,    # score time_played (ms)
                    'arcaea_id': str       # song ID for thumbnail lookup
                }
            }
        """
        result = {}

        try:
            db_path = os.path.join(get_cache_dir(), 'user_scores.db')
            if not os.path.exists(db_path):
                return {}

            with sqlite3.connect(db_path) as conn:
                cursor = conn.cursor()
                pin_details = self._pin_repo.get_pin_details_with_scores(cursor)

                for difficulty, data in pin_details.items():
                    data['formatted_updated_at'] = _format_timestamp(data.get('updated_at'))
                    data['formatted_time_played'] = _format_timestamp(data.get('time_played'))
                    result[str(difficulty)] = data

        except Exception as e:
            print(f"Error in getPinDates: {e}")
            # Fallback to simple pin_updates if DB query fails
            if self.analyzer and self.analyzer.status.pin_updates:
                for k, v in self.analyzer.status.pin_updates.items():
                    result[str(k)] = {
                        'updated_at': v,
                        'time_played': 0,
                        'arcaea_id': '',
                        'formatted_updated_at': _format_timestamp(v),
                        'formatted_time_played': '-',
                    }

        return result

    @pyqtSlot(result='QVariant')
    def getProgress(self):
        """Returns current scraping progress for each difficulty."""
        if not self.analyzer:
            return {}

        result = {}
        for diff in range(5):
            checked = len(self.analyzer.checked_page.get(diff, set()))
            total = self.analyzer.total_page.get(diff)
            result[str(diff)] = {"checked": checked, "total": total}
        return result

    @pyqtSlot(result=bool)
    def isPlayCountMode(self):
        """Returns whether Play Count Analyze Mode is active."""
        if not self.analyzer:
            return False
        return self.analyzer.play_count_mode

    @pyqtSlot(result='QVariant')
    def getCountModeProgress(self):
        """Returns Play Count Analyze Mode progress for each difficulty."""
        if not self.analyzer:
            return {}

        cm = self.analyzer.count_mode
        result = {}
        for diff in range(5):
            checked = len(cm.checked_pages.get(diff, set()))
            total = cm.total_pages.get(diff)
            completed = diff in cm.completed
            result[str(diff)] = {
                "checked": checked, "total": total, "completed": completed,
                "lastUpdatedId": cm.last_updated.get(diff, ""),
                "justCompleted": diff in cm.just_completed,
                "current": cm.current == diff,
            }
        return result

    @staticmethod
    def _ago_text(completed: datetime, now: datetime) -> str:
        if completed.year < now.year:
            return QCoreApplication.translate("AnalysisHandler", "Last year")
        days = (now.date() - completed.date()).days
        if days <= 0:
            return QCoreApplication.translate("AnalysisHandler", "Today")
        return QCoreApplication.translate("AnalysisHandler", "%n day(s) ago", "", days)

    @pyqtSlot(result='QVariant')
    def getCountModeCompletions(self):
        """난이도별 최근 플레이 횟수 분석 완료 기록.
        {str(diff): {"date": "YYYY-MM-DD HH:MM", "ago": str, "thisYear": bool}}; 기록 없는 난이도는 키 없음."""
        if not self.analyzer:
            return {}
        try:
            db_path = os.path.join(get_cache_dir(), 'user_scores.db')
            if not os.path.exists(db_path):
                return {}
            conn = sqlite3.connect(db_path)
            try:
                cursor = conn.cursor()
                latest = CountModeCompletionRepository().latest_by_difficulty(cursor)
                now = _now()
                count_year = current_count_year(cursor, int(now.timestamp() * 1000))
            finally:
                conn.close()
            result = {}
            for diff, (ts, year) in latest.items():
                completed = datetime.fromtimestamp(ts / 1000)
                result[str(diff)] = {
                    "date": _format_timestamp(ts),
                    "ago": self._ago_text(completed, now),
                    "thisYear": year == count_year,
                }
            return result
        except Exception as e:
            print(f"Error in getCountModeCompletions: {e}")
            return {}

    @pyqtSlot(str, int, result=int)
    def getYearlyPlayCount(self, arcaea_id, difficulty):
        """올해 해당 채보의 play_count (툴팁용). 없으면 0."""
        try:
            db_path = os.path.join(get_cache_dir(), 'user_scores.db')
            if not os.path.exists(db_path):
                return 0
            conn = sqlite3.connect(db_path)
            try:
                cursor = conn.cursor()
                year = current_count_year(cursor, int(_now().timestamp() * 1000))
                return PlayCountRepository().get_yearly_count(cursor, arcaea_id, difficulty, year)
            finally:
                conn.close()
        except Exception as e:
            print(f"Error in getYearlyPlayCount: {e}")
            return 0

    @pyqtSlot(result='QVariant')
    def getRandomThumbnails(self):
        """Returns 5 random thumbnail paths if available, otherwise empty list."""
        try:
            thumbnails_dir = os.path.join(get_cache_dir(), 'thumbnails')
            if not os.path.exists(thumbnails_dir):
                return []

            files = [f for f in os.listdir(thumbnails_dir) if f.lower().endswith(('.jpg', '.png'))]
            if len(files) < 5:
                return []

            from services.thumbnail_service import is_file_hydrated
            random.shuffle(files)
            hydrated = []
            for f in files:
                full_path = os.path.join(thumbnails_dir, f)
                if is_file_hydrated(full_path):
                    hydrated.append(QUrl.fromLocalFile(full_path).toString())
                    if len(hydrated) == 5:
                        break

            if len(hydrated) < 5:
                return []
            return hydrated
        except Exception as e:
            print(f"Error getting random thumbnails: {e}")
            return []
