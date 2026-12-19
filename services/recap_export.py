"""Recap 이미지 저장 경로 계산."""
import os

from PyQt6.QtCore import QStandardPaths

SAVE_FOLDER_NAME = "ArcaeaNap Recap"


def save_dir() -> str:
    """Pictures/ArcaeaNap Recap 경로. 디렉터리는 만들지 않는다."""
    pictures = QStandardPaths.writableLocation(QStandardPaths.StandardLocation.PicturesLocation)
    if not pictures:
        pictures = os.path.join(os.path.expanduser("~"), "Pictures")
    return os.path.join(pictures, SAVE_FOLDER_NAME)


def next_save_path(directory: str, year: int, slide_no: int) -> str:
    """{year}_{slide_no:02d}.png, 이미 있으면 _2, _3... 디렉터리를 만든다."""
    os.makedirs(directory, exist_ok=True)
    base = f"{year}_{slide_no:02d}"
    path = os.path.join(directory, f"{base}.png")
    n = 2
    while os.path.exists(path):
        path = os.path.join(directory, f"{base}_{n}.png")
        n += 1
    return path
