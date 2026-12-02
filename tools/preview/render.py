"""Renders the draw lists written by scene.lua into PNG previews.

    pip install pillow
    lua5.1 tools/preview/scene.lua <dir> koKR && python3 tools/preview/render.py <dir> <output dir>

The result is a mock-up of the addon window drawn with the real fonts, icons
and shapes. It is not a screenshot of the game.
"""
import json
import re
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[2]
ADDON = ROOT / "BigAuction"
SCALE = 2

_textures = {}
_fonts = {}


def texture(path):
    if path not in _textures:
        relative = path.replace("Interface\\AddOns\\BigAuction\\", "").replace("\\", "/")
        _textures[path] = Image.open(ADDON / relative).convert("RGBA")
    return _textures[path]


def font(path, size):
    lowered = path.lower()
    weight = "SemiBold" if "semibold" in lowered else "Bold" if "bold" in lowered else "Regular"
    key = (weight, size)
    if key not in _fonts:
        _fonts[key] = ImageFont.truetype(str(ADDON / "Media" / "Fonts" / f"Pretendard-{weight}.ttf"), round(size * SCALE))
    return _fonts[key]


def rgba(color):
    return tuple(max(0, min(255, round(c * 255))) for c in color)


def tinted(image, color):
    r, g, b, a = image.split()
    cr, cg, cb, ca = color
    r = r.point(lambda v: round(v * cr))
    g = g.point(lambda v: round(v * cg))
    b = b.point(lambda v: round(v * cb))
    a = a.point(lambda v: round(v * ca))
    return Image.merge("RGBA", (r, g, b, a))


def item_icon(size):
    """Placeholder for a game item icon."""
    tile = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(tile)
    draw.rounded_rectangle((0, 0, size - 1, size - 1), radius=size // 6, fill=(44, 50, 64, 255), outline=(70, 78, 96, 255))
    glyph = tinted(texture("Interface\\AddOns\\BigAuction\\Media\\Icons\\box.tga"), (0.62, 0.66, 0.74, 1))
    inner = round(size * 0.6)
    glyph = glyph.resize((inner, inner), Image.LANCZOS)
    tile.alpha_composite(glyph, ((size - inner) // 2, (size - inner) // 2))
    return tile


def clipped(canvas, layer, clip):
    """Composite `layer` onto the canvas, optionally limited to a clip rectangle."""
    if clip:
        x, y, w, h = (round(v * SCALE) for v in clip)
        mask = Image.new("L", canvas.size, 0)
        ImageDraw.Draw(mask).rectangle((x, y, x + w, y + h), fill=255)
        empty = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
        layer = Image.composite(layer, empty, mask)
    canvas.alpha_composite(layer)


def draw_texture(canvas, op):
    w, h = max(1, round(op["w"] * SCALE)), max(1, round(op["h"] * SCALE))
    x, y = round(op["x"] * SCALE), round(op["y"] * SCALE)
    file = op["file"]
    color = op["color"]
    if file == "color":
        piece = Image.new("RGBA", (w, h), rgba(color))
    elif isinstance(file, (int, float)):
        piece = item_icon(max(w, h))
    else:
        source = texture(file)
        coords = op.get("coords")
        if coords and len(coords) == 4:
            u1, u2, v1, v2 = coords
            box = (round(u1 * source.width), round(v1 * source.height), round(u2 * source.width), round(v2 * source.height))
            if box[2] <= box[0] or box[3] <= box[1]:
                return
            source = source.crop(box)
        piece = tinted(source.resize((w, h), Image.LANCZOS), color)
    layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    layer.alpha_composite(piece, (x, y))
    clipped(canvas, layer, op.get("clip"))


SEGMENT = re.compile(r"\|c[0-9a-fA-F]{2}([0-9a-fA-F]{6})|\|r")


def segments(text, base):
    """Split WoW colour escapes into (text, colour) runs."""
    runs, color, position = [], base, 0
    for match in SEGMENT.finditer(text):
        if match.start() > position:
            runs.append((text[position:match.start()], color))
        if match.group(1):
            value = match.group(1)
            color = (int(value[0:2], 16), int(value[2:4], 16), int(value[4:6], 16), base[3])
        else:
            color = base
        position = match.end()
    if position < len(text):
        runs.append((text[position:], color))
    return runs


def wrap_lines(text, face, limit):
    lines = []
    for paragraph in text.split("\n"):
        line = ""
        for word in re.findall(r"\S+\s*", paragraph) or [""]:
            if face.getlength(line + word) <= limit or not line:
                line += word
            else:
                lines.append(line.rstrip())
                line = word
        lines.append(line.rstrip())
    return lines


def draw_text(canvas, op):
    face = font(op["font"], op["size"])
    base = rgba(op["color"])
    x, y = op["x"] * SCALE, op["y"] * SCALE
    w, h = op["w"] * SCALE, op["h"] * SCALE
    layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    plain = SEGMENT.sub("", op["text"])
    line_height = op["size"] * SCALE * 1.28

    if op["wrap"] and op["constrained"]:
        lines = wrap_lines(plain, face, max(w, 10))
        total = line_height * len(lines)
        top = y + (h - total) / 2 if h > total else y
        for index, line in enumerate(lines):
            length = face.getlength(line)
            left = x if op["justify"] == "LEFT" else x + w - length if op["justify"] == "RIGHT" else x + (w - length) / 2
            draw.text((left, top + index * line_height), line, font=face, fill=base)
        clipped(canvas, layer, op.get("clip"))
        return

    runs = segments(op["text"].replace("\n", " "), base)
    length = sum(face.getlength(run) for run, _ in runs)
    if op["constrained"] and length > w + 1:
        # truncate with an ellipsis, as the game does
        budget = w - face.getlength("…")
        kept, used = [], 0
        for run, color in runs:
            text = ""
            for char in run:
                advance = face.getlength(char)
                if used + advance > budget:
                    break
                text += char
                used += advance
            kept.append((text, color))
            if len(text) < len(run):
                break
        kept.append(("…", base))
        runs, length = kept, sum(face.getlength(run) for run, _ in kept)
    if op["justify"] == "RIGHT":
        left = x + w - length
    elif op["justify"] == "CENTER":
        left = x + (w - length) / 2
    else:
        left = x
    ascent, descent = face.getmetrics()
    top = y + (h - (ascent + descent)) / 2
    for run, color in runs:
        draw.text((left, top), run, font=face, fill=color)
        left += face.getlength(run)
    clipped(canvas, layer, op.get("clip"))


def draw_line(canvas, op):
    layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(layer).line(
        (op["x1"] * SCALE, op["y1"] * SCALE, op["x2"] * SCALE, op["y2"] * SCALE),
        fill=rgba(op["color"]), width=max(1, round(op["thickness"] * SCALE)),
    )
    clipped(canvas, layer, op.get("clip"))


def draw_runs(draw, left, top, text, face, base):
    for run, color in segments(text, base):
        draw.text((left, top), run, font=face, fill=color)
        left += face.getlength(run)


def draw_tooltip(canvas, tip):
    """A game tooltip: a dark box with a title and left/right lines."""
    pad, gap = 10 * SCALE, 24 * SCALE
    title_face, face = font("semibold", 14), font("regular", 12)
    title_h, line_h = 14 * SCALE * 1.45, 12 * SCALE * 1.4
    plain = lambda text: SEGMENT.sub("", text or "")
    width = title_face.getlength(tip["title"])
    longest_wrap = 0
    for line in tip["lines"]:
        if line.get("right") is not None:
            width = max(width, face.getlength(plain(line["left"])) + gap + face.getlength(plain(line["right"])))
        elif line.get("wrap"):
            longest_wrap = max(longest_wrap, face.getlength(plain(line["left"])))
        else:
            width = max(width, face.getlength(plain(line["left"])))
    width = max(width, min(longest_wrap, 300 * SCALE), 200 * SCALE)
    rows = []
    for line in tip["lines"]:
        if line.get("right") is None and line.get("wrap"):
            for part in wrap_lines(plain(line["left"]), face, width):
                rows.append({"left": part, "color": line["color"]})
        else:
            rows.append(line)
    height = pad * 2 + title_h + sum(line_h * (0.6 if row["left"].strip() == "" else 1) for row in rows)
    box_w = width + pad * 2
    x, y = tip["x"] * SCALE, tip["y"] * SCALE
    if y + height > canvas.height - 8 * SCALE:
        y = tip["rowTop"] * SCALE - height - 4 * SCALE
    x = min(x, canvas.width - box_w - 8 * SCALE)
    layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    draw.rounded_rectangle((x + 3 * SCALE, y + 4 * SCALE, x + box_w + 3 * SCALE, y + height + 4 * SCALE),
                           radius=5 * SCALE, fill=(0, 0, 0, 90))
    draw.rounded_rectangle((x, y, x + box_w, y + height), radius=5 * SCALE,
                           fill=(10, 12, 18, 246), outline=(74, 82, 102, 255), width=max(1, SCALE))
    top = y + pad
    draw_runs(draw, x + pad, top, tip["title"], title_face, (255, 255, 255, 255))
    top += title_h
    for row in rows:
        if row["left"].strip() == "":
            top += line_h * 0.6
            continue
        draw_runs(draw, x + pad, top, row["left"], face, rgba(list(row["color"]) + [1]))
        if row.get("right") is not None:
            right_color = rgba(list(row.get("rightColor") or [1, 1, 1]) + [1])
            draw_runs(draw, x + pad + width - face.getlength(plain(row["right"])), top, row["right"], face, right_color)
        top += line_h
    canvas.alpha_composite(layer)


def render(source, target):
    scene = json.loads(source.read_text(encoding="utf-8"))
    size = (round(scene["width"] * SCALE), round(scene["height"] * SCALE))
    canvas = Image.new("RGBA", size, (16, 18, 24, 255))
    for op in scene["ops"]:
        if op["t"] == "tex":
            draw_texture(canvas, op)
        elif op["t"] == "text":
            draw_text(canvas, op)
        elif op["t"] == "line":
            draw_line(canvas, op)
    if scene.get("tooltip"):
        draw_tooltip(canvas, scene["tooltip"])
    canvas.convert("RGB").save(target, optimize=True)
    print("rendered", target)


def main():
    source_dir, target_dir = Path(sys.argv[1]), Path(sys.argv[2])
    target_dir.mkdir(parents=True, exist_ok=True)
    for source in sorted(source_dir.glob("*.json")):
        render(source, target_dir / (source.stem + ".png"))


if __name__ == "__main__":
    main()
