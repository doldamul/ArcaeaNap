"""Source strings of Qt's own Qt Quick Controls UI that the app shows, for lupdate.

Since Qt 6.9 a Basic TextField has a default right-click menu (TextEditingContextMenu). Its items
are qsTr() calls inside QtQuick/Controls/impl/*Action.qml, so their translation context is the
file name (e.g. "CutAction"). Qt's own qtdeclarative_ko.qm has no entries for them, so the app's
translator (arcaeanap_ko.qm) provides them instead. This module only exists so that
tools/update_translations.py extracts these (context, source) pairs; nothing calls it at runtime.
"""
from PyQt6.QtCore import QCoreApplication

QT_TEXT_EDITING_MENU_STRINGS = (
    ("UndoAction", "Undo"),
    ("RedoAction", "Redo"),
    ("CutAction", "Cut"),
    ("CopyAction", "Copy"),
    ("PasteAction", "Paste"),
    ("DeleteAction", "Delete"),
    ("SelectAllAction", "Select All"),
)


def _lupdate_markers() -> None:  # pragma: no cover - parsed by lupdate, never executed
    QCoreApplication.translate("UndoAction", "Undo")
    QCoreApplication.translate("RedoAction", "Redo")
    QCoreApplication.translate("CutAction", "Cut")
    QCoreApplication.translate("CopyAction", "Copy")
    QCoreApplication.translate("PasteAction", "Paste")
    QCoreApplication.translate("DeleteAction", "Delete")
    QCoreApplication.translate("SelectAllAction", "Select All")
