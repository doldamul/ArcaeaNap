"""ArcaeaNap 앱 엔트리포인트."""
import sys
import os

from PyQt6.QtGui import QGuiApplication, QSurfaceFormat, QIcon, QImageReader, QPixmap, QFont, QFontDatabase
from PyQt6.QtQml import QQmlApplicationEngine
from PyQt6.QtCore import QUrl, QByteArray, QBuffer, QIODevice, Qt, QTimer, QObject, pyqtSlot

from utils.app_fonts import (
    register_embedded_fonts,
    apply_app_ui_font_fallback,
    get_app_root,
    CONTEXT_KEY_BASE_UI_FONT,
    CONTEXT_KEY_UI_FALLBACK_FONT,
)
from utils.app_language import AppLanguage, default_i18n_dir
from utils.configuration import config
from handlers.startup_handler import StartupHandler
from handlers.analysis_handler import AnalysisHandler
from handlers.stats_handler import StatsHandler
from handlers.statistics_handler import StatisticsHandler
from handlers.profile_handler import ProfileHandler
from handlers.settings_handler import SettingsHandler
from handlers.theme_handler import ThemeHandler
from handlers.update_handler import UpdateHandler
from services.about_service import build_about_context
from utils.native_frame_windows import NativeTitleBarController
from utils.native_frame_mac import MacWindowController
try:
    from utils.embedded_app_icon import get_embedded_app_icon
except Exception:
    def get_embedded_app_icon() -> QIcon:
        return QIcon()


def _icon_to_data_url(icon: QIcon, size: int = 64) -> str:
    if icon.isNull():
        return ""
    pixmap = icon.pixmap(size, size)
    if pixmap.isNull():
        return ""
    data = QByteArray()
    buffer = QBuffer(data)
    if not buffer.open(QIODevice.OpenModeFlag.WriteOnly):
        return ""
    pixmap.save(buffer, "PNG")
    buffer.close()
    return "data:image/png;base64," + bytes(data.toBase64()).decode("ascii")


def _build_multi_size_icon_from_embedded() -> QIcon:
    try:
        from utils import embedded_app_icon as embedded_icon_module
    except Exception:
        return QIcon()

    raw_b64 = getattr(embedded_icon_module, "_ICON_B64", "")
    if not raw_b64:
        return QIcon()

    binary = QByteArray.fromBase64(raw_b64.encode("ascii"))
    buffer = QBuffer(binary)
    if not buffer.open(QIODevice.OpenModeFlag.ReadOnly):
        return QIcon()

    reader = QImageReader(buffer, b"ico")
    if not reader.canRead():
        buffer.close()
        return QIcon()

    icon = QIcon()
    while True:
        image = reader.read()
        if image.isNull():
            break
        pixmap = QPixmap.fromImage(image)
        if not pixmap.isNull():
            icon.addPixmap(pixmap)
        if not reader.jumpToNextImage():
            break

    buffer.close()
    return icon


def _resolve_icons():
    icon = _build_multi_size_icon_from_embedded()
    if icon.isNull():
        icon = get_embedded_app_icon()
    if not icon.isNull():
        return icon, _icon_to_data_url(icon, size=256)

    fallback_ico = os.path.join(get_app_root(), "resources", "logo.ico")
    if os.path.isfile(fallback_ico):
        file_icon = QIcon(fallback_ico)
        return file_icon, _icon_to_data_url(file_icon, size=256)

    return QIcon(), ""


def _set_windows_app_user_model_id():
    if os.name != "nt":
        return
    try:
        import ctypes
        ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID("ArcaeaNap.Desktop.App")
    except Exception as e:
        print(f"[main] Failed to set AppUserModelID: {e}")


def _configure_text_antialiasing():
    # Qt Quick's default distance-field text on Windows uses subpixel AA (RGB fringes on dense
    # Hangul). Grayscale keeps the same glyph shapes without fringes. Must run before
    # QGuiApplication is created; an explicit user value wins.
    if sys.platform == "win32":
        os.environ.setdefault("QSG_DISTANCEFIELD_ANTIALIASING", "gray")


class BridgeManager(QObject):
    def __init__(self, theme_handler: ThemeHandler, parent=None):
        super().__init__(parent)
        _ = theme_handler

    @pyqtSlot(QObject, QObject, int)
    def attachBridgeStyle(self, bridge: QObject, qml_window: QObject, toolbar_style: int):
        if not bridge or not qml_window:
            return

        try:
            win_id = int(qml_window.winId())
            window_attach = getattr(bridge, "attach_window", None)
            if callable(window_attach):
                attached = window_attach(win_id, qml_window, toolbar_style)
            else:
                attached = bridge.attach(win_id, toolbar_style)

            if not attached:
                print(f"[BridgeManager] Failed to attach bridge: {bridge.errorMessage}")
        except Exception as e:
            print(f"[BridgeManager] attach error: {e}")


def main():
    _set_windows_app_user_model_id()
    _configure_text_antialiasing()

    fmt = QSurfaceFormat()
    fmt.setSamples(8)  # MSAA 8x
    QSurfaceFormat.setDefaultFormat(fmt)


    uses_app_window_title_bar = sys.platform == "win32"
    uses_mac_cocoa_window = sys.platform == "darwin"

    app = QGuiApplication(sys.argv)
    if uses_mac_cocoa_window:
        # macOS maps 1pt to ~1px (72dpi), so 9pt renders much smaller than on
        # Windows (Segoe UI 9pt ~= 12px). Use the system UI font with an explicit
        # pixel size instead.
        app_font = QFontDatabase.systemFont(QFontDatabase.SystemFont.GeneralFont)
        app_font.setPixelSize(13)
    else:
        app_font = QFont("Segoe UI", 9)
    app.setFont(app_font)

    # C++ 브리지가 메인 윈도우(QWindow)의 NSWindow를 하이재킹하면서,
    # macOS가 메인 윈도우를 숨겨진 것으로 간주할 수 있습니다.
    # 이 상태에서 About이나 Settings 같은 보조 창을 닫으면,
    # 활성화된 창이 하나도 없다고 판단하여 앱이 강제로 종료되어 버립니다.
    # 이를 방지하기 위해 마지막 창이 닫혀도 앱이 종료되지 않도록 설정합니다.
    # 앱 종료는 main.qml의 onClosing(Qt.quit())에서 명시적으로 처리합니다.
    app.setQuitOnLastWindowClosed(False)

    qml_font_context = register_embedded_fonts()
    apply_app_ui_font_fallback(
        app,
        qml_font_context[CONTEXT_KEY_BASE_UI_FONT],
        qml_font_context[CONTEXT_KEY_UI_FALLBACK_FONT],
    )
    app_icon, app_logo_source = _resolve_icons()
    about_context = build_about_context(get_app_root())

    # On macOS the Dock/app icon comes from the app bundle (Assets.car / .icns).
    # Calling setWindowIcon here would override that bundle icon at runtime with the
    # embedded legacy icon, so only set it programmatically off-macOS (Windows/Linux
    # taskbar need it).
    if sys.platform != "darwin":
        if not app_icon.isNull():
            app.setWindowIcon(app_icon)
        else:
            print("[main] App icon file not found; using default executable icon.")

    print(f"Arcaea Nap v{about_context['appVersion']}")

    print("UI loading...")
    engine = QQmlApplicationEngine()
    theme_handler = ThemeHandler()
    engine.rootContext().setContextProperty("themeHandler", theme_handler)

    bridge_manager = BridgeManager(theme_handler)
    engine.rootContext().setContextProperty("bridgeManager", bridge_manager)
    engine.rootContext().setContextProperty("usesAppWindowTitleBar", uses_app_window_title_bar)
    engine.rootContext().setContextProperty("usesMacCocoaWindow", uses_mac_cocoa_window)

    # Pre-create bridges for known windows so they are properly introspected by QML
    main_bridge = NativeTitleBarController() if uses_app_window_title_bar else MacWindowController()
    about_bridge = NativeTitleBarController() if uses_app_window_title_bar else MacWindowController()
    settings_bridge = NativeTitleBarController() if uses_app_window_title_bar else MacWindowController()

    engine.rootContext().setContextProperty("mainNativeBridge", main_bridge)
    engine.rootContext().setContextProperty("aboutNativeBridge", about_bridge)
    engine.rootContext().setContextProperty("settingsNativeBridge", settings_bridge)

    for key, value in qml_font_context.items():
        engine.rootContext().setContextProperty(key, value)

    app_language = AppLanguage(app, engine, default_i18n_dir())
    engine.rootContext().setContextProperty("appLanguage", app_language)
    engine.rootContext().setContextProperty(
        "appLogoSource",
        app_logo_source,
    )
    consultant_favicon_path = os.path.join(get_app_root(), "resources", "consultant_favicon.png")
    consultant_favicon_source = (
        QUrl.fromLocalFile(consultant_favicon_path).toString()
        if os.path.isfile(consultant_favicon_path)
        else ""
    )
    engine.rootContext().setContextProperty(
        "consultantFaviconSource",
        consultant_favicon_source,
    )
    for key, value in about_context.items():
        engine.rootContext().setContextProperty(key, value)

    analysis_handler = AnalysisHandler(theme_handler)
    engine.rootContext().setContextProperty("analysisHandler", analysis_handler)

    startup_handler = StartupHandler()
    engine.rootContext().setContextProperty("startupHandler", startup_handler)

    stats_handler = StatsHandler()
    engine.rootContext().setContextProperty("statsHandler", stats_handler)

    statistics_handler = StatisticsHandler()
    engine.rootContext().setContextProperty("statisticsHandler", statistics_handler)

    profile_handler = ProfileHandler()
    engine.rootContext().setContextProperty("profileHandler", profile_handler)

    settings_handler = SettingsHandler()
    settings_handler.set_theme_handler(theme_handler)
    settings_handler.set_analyzer(analysis_handler.analyzer)
    analysis_handler.set_settings_handler(settings_handler)  # Enable connection status updates
    statistics_handler.set_settings_handler(settings_handler)  # Enable pack classification mode updates
    settings_handler.set_app_language(app_language)
    engine.rootContext().setContextProperty("settingsHandler", settings_handler)
    app_language.apply(config['general']['ui_language'])

    update_handler = UpdateHandler()
    engine.rootContext().setContextProperty("updateHandler", update_handler)

    # Refresh profile when Arcaea Online connection changes
    settings_handler.arcaeaOnlineConnectionChanged.connect(profile_handler.refreshProfile)

    qml_filename = "main.qml"
    if getattr(sys, "frozen", False):
        qml_filepath = os.path.join(get_app_root(), "resources", "ui", qml_filename)
    else:
        qml_filepath = os.path.join(get_app_root(), "ui", qml_filename)

    engine.load(QUrl.fromLocalFile(qml_filepath))

    if not engine.rootObjects():
        sys.exit(-1)

    root_window = engine.rootObjects()[0]

    # We don't attach the bridge here manually anymore.
    # QML will call BridgeManager.attachToWindow() in Component.onCompleted.

    if sys.platform != "darwin" and hasattr(root_window, "setIcon"):
        if not app_icon.isNull():
            root_window.setIcon(app_icon)

    # Stop browser on app exit
    app.aboutToQuit.connect(analysis_handler.stopAnalysis)

    # 시작 후 3초 뒤 백그라운드 업데이트 체크(실패 시 조용히 무시).
    QTimer.singleShot(3000, update_handler.check_on_startup)

    sys.exit(app.exec())


if __name__ == "__main__":
    main()
