"""Startup 핸들러: 앱 시작 시 songs.db 존재 확인 및 초기 데이터 로드."""
import os
import threading
from PyQt6.QtCore import QObject, pyqtSlot, pyqtSignal, pyqtProperty, QCoreApplication, QTimer
from PyQt6.QtQml import QQmlEngine
from repositories.song_repository import (
    SONGS_DB_SCHEMA_VERSION,
    get_db_path,
    get_songs_db_schema_version,
)
from utils.song_db_builder import rebuild_songs_db
from utils import perf_trace


class StartupHandler(QObject):
    loadingStarted = pyqtSignal()
    loadingFinished = pyqtSignal()
    errorOccurred = pyqtSignal(str)
    logAdded = pyqtSignal(str)
    songsDbMissing = pyqtSignal()  # songs.db 파일 없음
    songsDbOutdated = pyqtSignal()  # songs.db는 있으나 스키마 버전이 낮음(재구축 전까지 구 DB로 동작)
    appBecameIdle = pyqtSignal()  # 초기 렌더링 큐 소진 및 진정한 유휴 상태 도달 시그널
    _browserCheckCompleted = pyqtSignal()

    def __init__(self):
        super().__init__()
        self.thread = None
        self._idle_detected = False
        self._event_loop_idle = False
        self._target_window = None
        self._dispatcher_connected = False
        self._settings_handler = None
        self._browser_installed_result = None
        self._browser_check_done = True
        self._browserCheckCompleted.connect(self._on_browser_check_completed)
        # True only when the last loadingFinished followed an actual songs.db (re)build.
        # Handlers already load the existing DB in their constructors, so listeners skip reloading otherwise.
        self._db_rebuilt = False

    def _precheck_browser_installed(self):
        try:
            from services.browser_bootstrap import is_browser_installed
            self._browser_installed_result = is_browser_installed()
        except Exception:
            self._browser_installed_result = False
        finally:
            self._browser_check_done = True
            try:
                self._browserCheckCompleted.emit()
            except Exception:
                pass

    def _apply_browser_check_result(self):
        if (
            self._settings_handler is not None
            and self._browser_installed_result is not None
            and getattr(self._settings_handler, "_browser_installed", None) is None
        ):
            self._settings_handler._browser_installed = self._browser_installed_result

    def _on_browser_check_completed(self):
        perf_trace.mark("browser_check_done")
        self._apply_browser_check_result()
        self._try_emit_idle()

    @pyqtProperty(bool, notify=loadingFinished)
    def dbRebuilt(self) -> bool:
        return self._db_rebuilt

    @pyqtSlot()
    def checkAndLoad(self):
        db_path = get_db_path()
        if os.path.exists(db_path):
            version = get_songs_db_schema_version(db_path)
            if version < SONGS_DB_SCHEMA_VERSION:
                print(
                    f"songs.db schema version {version} < {SONGS_DB_SCHEMA_VERSION}. "
                    "Waiting for user decision..."
                )
                self.songsDbOutdated.emit()
                return
            print("songs.db exists. Skipping initial data load.")
            self._db_rebuilt = False
            self.loadingFinished.emit()
            return

        print("songs.db missing. Waiting for user decision...")
        self.songsDbMissing.emit()  # 자동 생성 대신 시그널 발생

    @pyqtSlot()
    def startInitialLoad(self):
        """사용자가 DB 생성을 수락했을 때 수동으로 호출되는 슬롯"""
        print("Starting initial data load...")
        self.loadingStarted.emit()

        self.thread = threading.Thread(target=self._load_data, daemon=True)
        self.thread.start()

    def _load_data(self):
        # Set before emitting: the queued loadingFinished is delivered after this assignment.
        self._db_rebuilt = True
        try:
            rebuild_songs_db()
            self.loadingFinished.emit()
        except Exception as e:
            print(f"Data loading failed: {e}")
            self.errorOccurred.emit(str(e))
            self.loadingFinished.emit()

    @pyqtSlot()
    @pyqtSlot(QObject)
    def start_idle_detection(self, window=None):
        """메인 윈도우 첫 프레임 스왑 후 QAbstractEventDispatcher가 유휴(aboutToBlock)로 전환되는 시점 1회 감지."""
        if self._idle_detected:
            return
        self._target_window = window
        if window is not None:
            try:
                ctx = QQmlEngine.contextForObject(window)
                if ctx is not None:
                    self._settings_handler = ctx.contextProperty("settingsHandler")
                    self._apply_browser_check_result()
            except Exception:
                pass
        if window is not None and hasattr(window, "frameSwapped"):
            try:
                window.frameSwapped.connect(self._on_window_frame_swapped)
                return
            except Exception:
                pass
        self._connect_about_to_block()

    def _on_window_frame_swapped(self):
        if self._target_window is not None:
            try:
                self._target_window.frameSwapped.disconnect(self._on_window_frame_swapped)
            except Exception:
                pass
        if self._settings_handler is not None and "PYTEST_CURRENT_TEST" not in os.environ:
            self._browser_check_done = False
            QTimer.singleShot(120, self._launch_browser_check_thread)
        self._connect_about_to_block()

    def _launch_browser_check_thread(self):
        threading.Thread(target=self._precheck_browser_installed, daemon=True).start()

    def _connect_about_to_block(self):
        if self._idle_detected or self._dispatcher_connected:
            return
        dispatcher = QCoreApplication.eventDispatcher()
        if dispatcher is None:
            self._on_about_to_block()
            return
        self._dispatcher_connected = True
        dispatcher.aboutToBlock.connect(self._on_about_to_block)

    def _on_about_to_block(self):
        dispatcher = QCoreApplication.eventDispatcher()
        if dispatcher is not None and self._dispatcher_connected:
            try:
                dispatcher.aboutToBlock.disconnect(self._on_about_to_block)
            except Exception:
                pass
            self._dispatcher_connected = False
        self._event_loop_idle = True
        perf_trace.mark("event_loop_idle")
        self._try_emit_idle()

    def _try_emit_idle(self):
        if self._idle_detected or not self._event_loop_idle or not self._browser_check_done:
            return
        self._apply_browser_check_result()
        self._idle_detected = True
        self.appBecameIdle.emit()
