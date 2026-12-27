#!/usr/bin/python3 -I
"""Copy an Icon Composer file and add a short label in its bottom right corner.

    AgentTools/label_icon.py SOURCE.icon DESTINATION.icon LABEL

A build phase runs this for apps that only developers see, so their icon always follows Plume.icon. The label is
one more vector layer, so Xcode draws every size and appearance as it does for the original.
Icon Composer files can't hold text. The letters are outlines from a font that comes with macOS.
Runs with the system Python and its standard library only.
"""

import json
import os
import shutil
import struct
import sys
import tempfile
from pathlib import Path

FONT = Path("/System/Library/Fonts/Supplemental/Arial Rounded Bold.ttf")
CANVAS = 1024
LAYER = "label"
# The badge stays inside the rounded corner that macOS cuts from the canvas. The feather leaves this corner empty, so
# its tip and most of its quill stay visible even beside a long label.
MARGIN, HEIGHT, LETTERS, PADDING = 72, 184, 118, 56
TOP = CANVAS - MARGIN - HEIGHT
# Icon Composer allows this many groups, and the label is one of them.
GROUPS = 4


def fail(message):
    print(f"error: {message}", file=sys.stderr)
    sys.exit(1)


class Font:
    """The outlines of simple glyphs in a TrueType font."""

    def __init__(self, path):
        self.data = path.read_bytes()
        count = struct.unpack_from(">H", self.data, 4)[0]
        self.tables = {}
        for index in range(count):
            tag, _, offset, _ = struct.unpack_from(">4sIII", self.data, 12 + index * 16)
            self.tables[tag.decode()] = offset
        self.units = struct.unpack_from(">H", self.data, self.tables["head"] + 18)[0]
        self.long = struct.unpack_from(">h", self.data, self.tables["head"] + 50)[0] == 1
        self.metrics = struct.unpack_from(">H", self.data, self.tables["hhea"] + 34)[0]
        self.capital = self.top("H")

    def glyph(self, letter):
        """The glyph number, from the font's Unicode table for the first 65,536 characters."""
        table = self.tables["cmap"]
        for index in range(struct.unpack_from(">H", self.data, table + 2)[0]):
            platform, _, offset = struct.unpack_from(">HHI", self.data, table + 4 + index * 8)
            start = table + offset
            if platform not in (0, 3) or struct.unpack_from(">H", self.data, start)[0] != 4:
                continue
            double = struct.unpack_from(">H", self.data, start + 6)[0]
            for segment in range(0, double, 2):
                end = struct.unpack_from(">H", self.data, start + 14 + segment)[0]
                first = struct.unpack_from(">H", self.data, start + 16 + double + segment)[0]
                if not first <= ord(letter) <= end:
                    continue
                delta = struct.unpack_from(">H", self.data, start + 16 + 2 * double + segment)[0]
                place = start + 16 + 3 * double + segment
                jump = struct.unpack_from(">H", self.data, place)[0]
                if not jump:
                    return (ord(letter) + delta) % 65536
                found = struct.unpack_from(">H", self.data, place + jump + 2 * (ord(letter) - first))[0]
                return (found + delta) % 65536 if found else 0
        return 0

    def advance(self, letter):
        index = min(self.glyph(letter), self.metrics - 1)
        return struct.unpack_from(">H", self.data, self.tables["hmtx"] + index * 4)[0]

    def outline(self, letter):
        """Closed contours of (x, y, on the curve) points."""
        index = self.glyph(letter)
        if not index:
            fail(f"the label can't use {letter!r}")
        size, scale = (">I", 4) if self.long else (">H", 2)
        begin, end = (struct.unpack_from(size, self.data, self.tables["loca"] + (index + step) * scale)[0]
                      * (1 if self.long else 2) for step in (0, 1))
        if begin == end:
            return []
        at = self.tables["glyf"] + begin
        contours = struct.unpack_from(">h", self.data, at)[0]
        if contours < 0:
            fail(f"the label can't use {letter!r}")
        ends = struct.unpack_from(f">{contours}H", self.data, at + 10)
        at += 10 + 2 * contours
        at += 2 + struct.unpack_from(">H", self.data, at)[0]
        flags = []
        while len(flags) <= ends[-1]:
            flag = self.data[at]
            at += 1
            repeat = 1
            if flag & 8:
                repeat += self.data[at]
                at += 1
            flags += [flag] * repeat
        axes = []
        for short, same in ((2, 16), (4, 32)):
            value, values = 0, []
            for flag in flags:
                if flag & short:
                    value += self.data[at] if flag & same else -self.data[at]
                    at += 1
                elif not flag & same:
                    value += struct.unpack_from(">h", self.data, at)[0]
                    at += 2
                values.append(value)
            axes.append(values)
        points = [(x, y, bool(flag & 1)) for x, y, flag in zip(*axes, flags)]
        return [points[first:last + 1] for first, last in zip((0, *(end + 1 for end in ends)), ends)]

    def top(self, letter):
        return max(y for contour in self.outline(letter) for _, y, _ in contour)

    def bottom(self, letter):
        return min((y for contour in self.outline(letter) for _, y, _ in contour), default=0)


def trace(contour, place):
    """One contour as an SVG path. Two control points in a row meet at a point halfway between them."""
    full = []
    for point, following in zip(contour, contour[1:] + contour[:1]):
        full.append(point)
        if not point[2] and not following[2]:
            full.append(((point[0] + following[0]) / 2, (point[1] + following[1]) / 2, True))
    start = next(index for index, point in enumerate(full) if point[2])
    full = full[start:] + full[:start + 1]
    path = "M" + place(full[0])
    index = 1
    while index < len(full):
        if full[index][2]:
            path += "L" + place(full[index])
            index += 1
        else:
            path += "Q" + place(full[index]) + " " + place(full[index + 1])
            index += 2
    return path + "Z"


def drawing(path):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{CANVAS}" height="{CANVAS}" '
            f'viewBox="0 0 {CANVAS} {CANVAS}"><path d="{path}"/></svg>\n')


def artwork(text):
    """The badge and its letters, as two drawings that Icon Composer can color separately."""
    font = Font(FONT)
    scale = LETTERS / font.capital
    width = sum(font.advance(letter) for letter in text) * scale
    if width + 2 * PADDING > CANVAS - 2 * MARGIN:
        fail(f"the label {text!r} is too long for an icon")
    right, radius = CANVAS - MARGIN, HEIGHT / 2
    left = right - width - 2 * PADDING
    badge = (f"M{left + radius:.1f} {TOP}H{right - radius:.1f}"
             f"A{radius} {radius} 0 0 1 {right - radius:.1f} {TOP + HEIGHT}H{left + radius:.1f}"
             f"A{radius} {radius} 0 0 1 {left + radius:.1f} {TOP}Z")
    # Center the letters with the tails below their line, as in "g", so none touches the edge.
    tail = min(font.bottom(letter) for letter in text) * scale
    x, baseline, letters = left + PADDING, TOP + (HEIGHT + LETTERS + tail) / 2, ""
    for letter in text:
        for contour in font.outline(letter):
            letters += trace(contour, lambda point: f"{x + point[0] * scale:.1f} {baseline - point[1] * scale:.1f}")
        x += font.advance(letter) * scale
    return drawing(badge), drawing(letters)


def layer(name, color, gray):
    """A flat layer. Glass and shadows would blur small letters."""
    return {"image-name": f"{name}.svg", "name": name, "glass": False, "fill-specializations": [
        {"value": {"solid": color}}, {"appearance": "tinted", "value": {"solid": gray}}]}


def main(arguments):
    if len(arguments) != 3 or not arguments[2].strip():
        fail("usage: label_icon.py SOURCE.icon DESTINATION.icon LABEL")
    source, destination, text = Path(arguments[0]), Path(arguments[1]), arguments[2].strip()
    if source.suffix != ".icon" or destination.suffix != ".icon" or source.resolve() == destination.resolve():
        fail("the source and the destination must be two Icon Composer files")
    icon = json.loads((source / "icon.json").read_text())
    if len(icon["groups"]) >= GROUPS:
        fail(f"the label needs one of the {GROUPS} groups an icon can have, so the source can use {GROUPS - 1}")
    badge, letters = artwork(text)
    # Groups are listed from front to back.
    icon["groups"].insert(0, {
        "layers": [layer(f"{LAYER}-text", "srgb:1.00000,1.00000,1.00000,1.00000", "extended-gray:0.00000,1.00000"),
                   layer(f"{LAYER}-badge", "srgb:0.78000,0.22000,0.09000,1.00000", "extended-gray:1.00000,1.00000")],
        "shadow": {"kind": "none", "opacity": 0.5}, "specular": False,
        "translucency": {"enabled": False, "value": 0.5}})
    # Xcode's script sandbox allows only the exact output path. Finish the file in the target's own temporary folder,
    # then move it there at once.
    with tempfile.TemporaryDirectory(dir=os.environ.get("TARGET_TEMP_DIR", destination.parent)) as scratch:
        draft = Path(scratch) / "new.icon"
        assets = draft / "Assets"
        assets.mkdir(parents=True)
        for file in sorted((source / "Assets").iterdir()):
            shutil.copyfile(file, assets / file.name)
        (assets / f"{LAYER}-badge.svg").write_text(badge)
        (assets / f"{LAYER}-text.svg").write_text(letters)
        (draft / "icon.json").write_text(json.dumps(icon, indent=1) + "\n")
        if destination.exists():
            destination.rename(Path(scratch) / "old.icon")
        draft.rename(destination)


if __name__ == "__main__":
    main(sys.argv[1:])
