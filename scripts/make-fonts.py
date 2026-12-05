#!/usr/bin/env python3
"""Cut Meterkat's static Archivo fonts from the variable font.

Dev tool only (needs fontTools: `pip install fonttools`); the apps ship the
generated files, which are committed. Rerun after updating the source font:

    python3 scripts/make-fonts.py path/to/Archivo[wdth,wght].ttf

The source is the OFL variable font from github.com/google/fonts
(ofl/archivo). Static instances render the same in SwiftUI, widget
extensions, Compose, Glance and Wear without variation-axis APIs.
"""
import os
import sys

from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# (family, style, PostScript name, Android resource name, axes)
INSTANCES = [
    ("Archivo ExtraCondensed", "Black", "ArchivoExtraCondensed-Black", "archivo_display", {"wdth": 62, "wght": 900}),
    ("Archivo", "Regular", "Archivo-Regular", "archivo_regular", {"wdth": 100, "wght": 400}),
    ("Archivo", "Medium", "Archivo-Medium", "archivo_medium", {"wdth": 100, "wght": 500}),
    ("Archivo", "SemiBold", "Archivo-SemiBold", "archivo_semibold", {"wdth": 100, "wght": 600}),
]

APPLE_DIR = os.path.join(ROOT, "Shared", "Fonts")
ANDROID_DIRS = [
    os.path.join(ROOT, "Android", "app", "src", "main", "res", "font"),
    os.path.join(ROOT, "Android", "wear", "src", "main", "res", "font"),
]


def set_names(font, family, style, ps_name):
    name = font["name"]
    # Drop typographic and variation names so each file is a plain family.
    for record in list(name.names):
        if record.nameID in (16, 17, 25) or record.nameID >= 256:
            name.removeNames(nameID=record.nameID)
    full = f"{family} {style}"
    if family == "Archivo":
        name.setName(family, 1, 3, 1, 0x409)
        name.setName(style, 2, 3, 1, 0x409)
    else:
        # The display cut is its own family, style Regular, so
        # Font.custom(ps_name) and Android's FontFamily resolve it directly.
        name.setName(full, 1, 3, 1, 0x409)
        name.setName("Regular", 2, 3, 1, 0x409)
    name.setName(f"{ps_name};meterkat", 3, 3, 1, 0x409)
    name.setName(full, 4, 3, 1, 0x409)
    name.setName(ps_name, 6, 3, 1, 0x409)


def main(src):
    os.makedirs(APPLE_DIR, exist_ok=True)
    for d in ANDROID_DIRS:
        os.makedirs(d, exist_ok=True)
    for family, style, ps_name, res_name, axes in INSTANCES:
        font = instantiateVariableFont(TTFont(src), axes, updateFontNames=False)
        set_names(font, family, style, ps_name)
        if "STAT" in font:
            del font["STAT"]
        font.save(os.path.join(APPLE_DIR, f"{ps_name}.ttf"))
        for d in ANDROID_DIRS:
            font.save(os.path.join(d, f"{res_name}.ttf"))
        print(ps_name, axes)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
