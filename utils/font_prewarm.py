"""Font work moved off the main thread at startup.

1. ``start()`` (Windows): warm DirectWrite's system font collection.
2. ``start_qt_font_population()`` (Windows): populate Qt's whole font database.

Both call native code through ctypes, which releases the GIL, so they overlap the main
thread's Python work.

DirectWrite warm-up:

Qt's first font-database query (QFontDatabase, first QML Text) builds the DirectWrite system
font collection on the main thread: 170-800 ms on a cold start. PyQt holds the GIL during that
call, so a Python thread calling Qt cannot overlap it. ctypes calls release the GIL, so this
thread opens every system font through DirectWrite directly while the main thread imports
modules and builds handlers. The factory is DWRITE_FACTORY_TYPE_SHARED, which Qt also uses, so
the font objects it builds are reused by Qt (cold start -240 ms, warm -225 ms, 2026-12-10).

Started from the top of main.py, before the PyQt imports. Any failure just ends the thread:
Qt then builds the collection itself, as before.
"""
from __future__ import annotations

import sys
import threading

_started = False
_keep_alive: list = []  # factory + collection, so the shared cache outlives the thread


def _run() -> int:
    """Open every font of the system collection. Returns the number of fonts opened."""
    import ctypes
    import uuid
    from ctypes import HRESULT, POINTER, byref, c_void_p, wintypes

    class _GUID(ctypes.Structure):
        _fields_ = [("a", ctypes.c_uint32), ("b", ctypes.c_uint16), ("c", ctypes.c_uint16),
                    ("d", ctypes.c_ubyte * 8)]

    def method(obj: c_void_p, index: int, restype, *argtypes):
        vtable = ctypes.cast(obj, POINTER(POINTER(c_void_p))).contents
        return ctypes.WINFUNCTYPE(restype, c_void_p, *argtypes)(vtable[index])

    iid = uuid.UUID("b859ee5a-d838-4b5b-a2e8-1adc7d93db48")  # IDWriteFactory
    guid = _GUID()
    guid.a, guid.b, guid.c = iid.fields[0], iid.fields[1], iid.fields[2]
    guid.d[:] = iid.bytes[8:]

    factory = c_void_p()
    shared = 0  # DWRITE_FACTORY_TYPE_SHARED
    if ctypes.WinDLL("dwrite").DWriteCreateFactory(shared, byref(guid), byref(factory)) != 0 or not factory:
        return 0
    collection = c_void_p()
    # IDWriteFactory::GetSystemFontCollection(collection, checkForUpdates)
    if method(factory, 3, HRESULT, POINTER(c_void_p), wintypes.BOOL)(factory, byref(collection), False) != 0 \
            or not collection:
        return 0
    _keep_alive.append((factory, collection))

    family_count = method(collection, 3, ctypes.c_uint32)(collection)  # GetFontFamilyCount
    get_family = method(collection, 4, HRESULT, ctypes.c_uint32, POINTER(c_void_p))  # GetFontFamily
    opened = 0
    for i in range(family_count):
        family = c_void_p()
        if get_family(collection, i, byref(family)) != 0 or not family:
            continue
        font_count = method(family, 4, ctypes.c_uint32)(family)  # IDWriteFontList::GetFontCount
        get_font = method(family, 5, HRESULT, ctypes.c_uint32, POINTER(c_void_p))  # GetFont
        for j in range(font_count):
            font = c_void_p()
            if get_font(family, j, byref(font)) == 0 and font:
                opened += 1
                method(font, 2, ctypes.c_ulong)(font)  # Release
        method(family, 2, ctypes.c_ulong)(family)  # Release
    return opened


def _thread_main() -> None:
    try:
        _run()
    except Exception:  # noqa: BLE001 - best effort; Qt builds the collection itself
        pass
    finally:
        perf_trace = sys.modules.get("utils.perf_trace")
        if perf_trace is not None:
            perf_trace.mark("dwrite_prewarm_done")


def start() -> bool:
    """Start the warm-up thread once. Returns False when it does not apply (not Windows)."""
    global _started
    if sys.platform != "win32" or _started:
        return False
    _started = True
    threading.Thread(target=_thread_main, name="dwrite-prewarm", daemon=True).start()
    return True


# --- Qt font database population ------------------------------------------------
#
# The first text with a glyph the primary font lacks (Hangul in Segoe UI, kana, symbols) makes
# Qt build the fallback list: QPlatformFontDatabase::fallbacksForFamily populates *every*
# installed family (600+ on Windows: font face + OS/2 table each) on the main thread, inside
# engine.load: ~650 ms warm, 1.3-3.4 s cold (macOS/CoreText looks up lazily: ~60/120 ms).
# QFontDatabase::writingSystems() populates the same families. Called through ctypes it runs without the GIL, so the main thread keeps importing
# and building handlers while it runs; Qt guards its font database with a mutex, so a main
# thread font query meanwhile just waits for it.
#
# Start it after the embedded fonts are registered and the app font is set: those calls take
# the same mutex and would wait for the whole population.

_QT_WRITING_SYSTEMS = "?writingSystems@QFontDatabase@@SA?AV?$QList@W4WritingSystem@QFontDatabase@@@@XZ"
_qt_started = False
_qt_result = None  # QList<WritingSystem> return storage; leaked on purpose (a few bytes)


def _populate_qt_font_database() -> None:
    import ctypes

    global _qt_result
    try:
        # Already loaded by PyQt6.QtGui: a bare name returns the loaded module.
        fn = getattr(ctypes.WinDLL("Qt6Gui.dll"), _QT_WRITING_SYSTEMS)
        fn.restype = ctypes.c_void_p
        fn.argtypes = [ctypes.c_void_p]  # MSVC x64: hidden pointer to the returned QList
        _qt_result = ctypes.create_string_buffer(64)  # QList is 24 bytes
        fn(_qt_result)
    except Exception:  # noqa: BLE001 - best effort; Qt populates lazily as before
        pass
    finally:
        perf_trace = sys.modules.get("utils.perf_trace")
        if perf_trace is not None:
            perf_trace.mark("qt_font_db_populated")


def start_qt_font_population() -> bool:
    """Populate Qt's font database on a background thread once (Windows; needs QGuiApplication).

    Not on macOS: CoreText looks families up lazily, so the whole population is extra work
    there, and QML waited for it (home_complete cold +450 ms, warm +140 ms, 2026-12-10)."""
    global _qt_started
    if sys.platform != "win32" or _qt_started:
        return False
    _qt_started = True
    threading.Thread(target=_populate_qt_font_database, name="qt-font-populate", daemon=True).start()
    return True
