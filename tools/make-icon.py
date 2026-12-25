#!/usr/bin/env python3
"""Regenerate the desktop front end's icon files from the repository's one icon source.

`assets/app-icon.svg` is a 1024-pixel SVG that carries a PNG data URI — the artwork is a
raster, and the SVG is the wrapper it ships in. The Rust crate's build script already unpacks that
URI for its own window icon; this does the same for the Qt front end, which needs two shaped files
CMake can hand to the linker and to the resource system:

  assets/app-icon.png   256x256, for the window icon (PNG is built into QtGui; no image plugin)
  assets/app-icon.ico   a multi-size Windows icon, for the executable's own icon

Run it after changing the source artwork:

    python tools/make-icon.py

Nothing else in the build reads these files before they exist, so the outputs are kept in the tree
rather than generated per build — a build machine without Pillow can still compile the app.
"""

from __future__ import annotations

import base64
import pathlib
import sys

try:
    from PIL import Image
except ImportError:  # pragma: no cover - a build machine without Pillow is a real case
    sys.exit("Pillow is needed to regenerate the icon: python -m pip install pillow")

HERE = pathlib.Path(__file__).resolve().parent
DESKTOP = HERE.parent
SOURCE = DESKTOP / "assets" / "app-icon.svg"
OUT_DIR = DESKTOP / "assets"

MARKER = "data:image/png;base64,"

# The sizes Windows itself asks for: the title bar and task bar (16, 24, 32), the shell's medium
# icons (48), and the large views in Explorer (64-256).
SIZES = [16, 24, 32, 48, 64, 128, 256]


def embedded_png(svg: pathlib.Path) -> bytes:
    text = svg.read_text(encoding="utf-8")
    start = text.find(MARKER)
    if start < 0:
        raise SystemExit(f"{svg} carries no embedded PNG data URI")
    start += len(MARKER)
    end = text.find('"', start)
    if end < 0:
        raise SystemExit(f"{svg}: the data URI is not closed")
    return base64.b64decode(text[start:end])


def main() -> int:
    png = embedded_png(SOURCE)
    source = Image.open(__import__("io").BytesIO(png)).convert("RGBA")
    if source.size != (1024, 1024):
        print(f"note: source is {source.size[0]}x{source.size[1]}, not 1024x1024")

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    window = source.resize((256, 256), Image.LANCZOS)
    window.save(OUT_DIR / "app-icon.png", format="PNG", optimize=True)
    source.save(
        OUT_DIR / "app-icon.ico",
        format="ICO",
        sizes=[(size, size) for size in SIZES],
    )
    for name in ("app-icon.png", "app-icon.ico"):
        print(f"wrote {(OUT_DIR / name).relative_to(DESKTOP)}  ({(OUT_DIR / name).stat().st_size} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
