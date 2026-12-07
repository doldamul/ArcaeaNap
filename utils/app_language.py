"""UI language manager: installs the Qt translator and retranslates QML.

UI text is wrapped with qsTr() in QML and QCoreApplication.translate()/self.tr() in
Python, with the English source text as the key. Korean translations live in
resources/i18n/arcaeanap_ko.ts (source) and arcaeanap_ko.qm (compiled, committed);
regenerate both with tools/update_translations.py.
"""

from __future__ import annotations

import os
import re
import sys

from PyQt6.QtCore import QObject, QTranslator, pyqtProperty, pyqtSignal, pyqtSlot

SUPPORTED_LANGUAGES = ("en", "ko")
TRANSLATION_BASENAME = "arcaeanap"

_PLACEHOLDER = re.compile(r"%(\d+)")


def default_i18n_dir() -> str:
    if getattr(sys, "frozen", False):
        root = os.path.dirname(sys.executable)
    else:
        root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    return os.path.join(root, "resources", "i18n")


def fill_args(text: str, *args) -> str:
    """Fill Qt-style numbered placeholders (%1, %2, ...) like QString::arg."""
    def repl(match):
        index = int(match.group(1))
        if 1 <= index <= len(args):
            return str(args[index - 1])
        return match.group(0)

    return _PLACEHOLDER.sub(repl, text)


class AppLanguage(QObject):
    languageChanged = pyqtSignal()

    def __init__(self, app, engine, i18n_dir: str, parent=None):
        super().__init__(parent)
        self._app = app
        self._engine = engine
        self._i18n_dir = i18n_dir
        self._translator: QTranslator | None = None
        self._language = "en"

    def set_engine(self, engine) -> None:
        self._engine = engine

    @pyqtProperty(str, notify=languageChanged)
    def language(self) -> str:
        return self._language

    @pyqtSlot(str, result=bool)
    def apply(self, lang: str) -> bool:
        """Switch the UI language. Returns False (and stays/falls back to English) on failure."""
        lang = str(lang or "").strip().lower()
        if lang not in SUPPORTED_LANGUAGES:
            lang = "en"

        if self._translator is not None:
            self._app.removeTranslator(self._translator)
            self._translator = None

        ok = True
        if lang != "en":
            translator = QTranslator(self)
            qm_path = os.path.join(self._i18n_dir, f"{TRANSLATION_BASENAME}_{lang}.qm")
            if translator.load(qm_path):
                self._app.installTranslator(translator)
                self._translator = translator
            else:
                print(f"[i18n] Failed to load translation: {qm_path}; falling back to English")
                lang = "en"
                ok = False

        changed = lang != self._language
        self._language = lang
        if changed:
            self.languageChanged.emit()
        if self._engine is not None:
            self._engine.retranslate()
        return ok
