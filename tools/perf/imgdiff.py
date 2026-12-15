"""Compare two capture folders (visual regression, 렌더링·성능 작업 1 design 6.8).

    python -m tools.perf.imgdiff <before_dir> <after_dir> --out <diff_dir>

For every PNG present in both folders it reports the largest and mean channel
difference and the share of changed pixels, and writes ``<name>.png`` into
``--out``: before | after | difference (x8) side by side, plus a 4x crop around
the most changed area (``<name>-zoom.png``). A Markdown table goes to
``<out>/imgdiff.md``.

Tolerances (why these numbers):
- A pixel counts as changed when any channel differs by more than
  ``PIXEL_TOLERANCE`` (8/255, about 3%). Smaller steps are gradient dithering and
  sub-pixel AA noise that is not visible at normal viewing distance.
- A view is "same" when under ``SAME_FRACTION`` (0.1%) of its pixels changed,
  roughly a short antialiased edge segment; anything above is listed for a look.
Repeat captures of an unchanged build set the real noise floor; check that first.
"""
from __future__ import annotations

import argparse
from pathlib import Path

PIXEL_TOLERANCE = 8
SAME_FRACTION = 0.001
ZOOM = 4
ZOOM_BOX = 96


def compare(a, b) -> dict:
    import numpy as np

    if a.shape != b.shape:
        return {"size_mismatch": True, "a": a.shape, "b": b.shape}
    diff = np.abs(a.astype(np.int16) - b.astype(np.int16)).max(axis=2)
    changed = diff > PIXEL_TOLERANCE
    frac = float(changed.mean())
    box = None
    if changed.any():
        # centre of the densest ZOOM_BOX cell
        h, w = diff.shape
        cells = {}
        ys, xs = np.nonzero(changed)
        for y, x in zip(ys // ZOOM_BOX, xs // ZOOM_BOX):
            cells[(y, x)] = cells.get((y, x), 0) + 1
        cy, cx = max(cells, key=cells.get)
        box = (cx * ZOOM_BOX, cy * ZOOM_BOX, min(w, (cx + 1) * ZOOM_BOX), min(h, (cy + 1) * ZOOM_BOX))
    return {
        "size_mismatch": False,
        "max": int(diff.max()),
        "mean": float(diff.mean()),
        "changed_fraction": frac,
        "verdict": "same" if frac < SAME_FRACTION else "look",
        "box": box,
        "diff": diff,
    }


def _panel(a, b, diff):
    import numpy as np

    amp = np.clip(diff.astype(np.int32) * 8, 0, 255).astype(np.uint8)
    d3 = np.stack([amp, amp, amp], axis=2)
    return np.concatenate([a[:, :, :3], b[:, :, :3], d3], axis=1)


def main(argv=None) -> int:
    import numpy as np
    from PIL import Image

    ap = argparse.ArgumentParser()
    ap.add_argument("before")
    ap.add_argument("after")
    ap.add_argument("--out", required=True)
    args = ap.parse_args(argv)
    before, after, out = Path(args.before), Path(args.after), Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    rows = ["| view | verdict | changed px | max | mean |", "|---|---|---|---|---|"]
    names = sorted({p.name for p in before.glob("*.png")} & {p.name for p in after.glob("*.png")})
    for name in names:
        a = np.asarray(Image.open(before / name).convert("RGBA"))
        b = np.asarray(Image.open(after / name).convert("RGBA"))
        r = compare(a, b)
        stem = name[:-4]
        if r["size_mismatch"]:
            rows.append(f"| {stem} | size {r['a'][:2]} -> {r['b'][:2]} | - | - | - |")
            continue
        Image.fromarray(_panel(a, b, r["diff"])).save(out / name)
        if r["box"]:
            x0, y0, x1, y1 = r["box"]
            crop = _panel(a[y0:y1, x0:x1], b[y0:y1, x0:x1], r["diff"][y0:y1, x0:x1])
            Image.fromarray(crop).resize((crop.shape[1] * ZOOM, crop.shape[0] * ZOOM), Image.NEAREST).save(
                out / f"{stem}-zoom.png")
        rows.append(f"| {stem} | {r['verdict']} | {r['changed_fraction'] * 100:.3f}% | {r['max']} | {r['mean']:.3f} |")
    only = sorted({p.name for p in before.glob("*.png")} ^ {p.name for p in after.glob("*.png")})
    if only:
        rows.append(f"\nOnly in one folder: {', '.join(only)}")
    (out / "imgdiff.md").write_text("\n".join(rows) + "\n", encoding="utf-8")
    print("\n".join(rows))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
