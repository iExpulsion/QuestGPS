r"""Draws a continent's zone passes over its navmesh as a PNG, for checking tools/passes.py by eye: each zone's main
ground in its own color, ground that isn't any zone's main ground in gray, passes as white squares, north up.

    py -I -X utf8 tools/passes_map.py <map> <out.png> [left right top bottom]   (bounds as WorldMapArea gives them)
"""
import os, struct, sys, zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import passes, paths

YARDS_PER_PIXEL = float(os.environ.get("PASSES_YPP", 8.0))


def _png(path, w, h, rgb):
    rows = b"".join(b"\x00" + bytes(rgb[y * w * 3:(y + 1) * w * 3]) for y in range(h))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(rows, 6)) + chunk(b"IEND", b""))


def _color(zone):
    h = (zone * 2654435761) & 0xFFFFFF
    return (64 + (h & 0x7F), 64 + ((h >> 8) & 0x7F), 64 + ((h >> 16) & 0x7F))


def draw(mid, out, bounds=None):
    c = passes.Continent(paths.AC_MMAPS, mid)
    c.absorb_enclaves()
    main = c.main_ground()
    found = passes.passes_of(c, main)
    # WorldMapArea's order: left and right are y, top and bottom x; north (bigger x) is up, west (bigger y) left
    left, right, top, bottom = bounds or (max(c.y), min(c.y), max(c.x), min(c.x))
    w, h = int((left - right) / YARDS_PER_PIXEL) + 1, int((top - bottom) / YARDS_PER_PIXEL) + 1
    rgb = bytearray(w * h * 3)
    for i in range(len(c.x)):
        px, py = int((left - c.y[i]) / YARDS_PER_PIXEL), int((top - c.x[i]) / YARDS_PER_PIXEL)
        if 0 <= px < w and 0 <= py < h:
            col = _color(c.zone[i]) if main[i] else (70, 70, 70)
            rgb[(py * w + px) * 3:(py * w + px) * 3 + 3] = bytes(col)
    for _, _, x, y, _ in found:
        cx, cy = int((left - y) / YARDS_PER_PIXEL), int((top - x) / YARDS_PER_PIXEL)
        for dx in range(-3, 4):
            for dy in range(-3, 4):
                if 0 <= cx + dx < w and 0 <= cy + dy < h and max(abs(dx), abs(dy)) >= 2:
                    rgb[((cy + dy) * w + cx + dx) * 3:((cy + dy) * w + cx + dx) * 3 + 3] = b"\xff\xff\xff"
    _png(out, w, h, rgb)
    return found


if __name__ == "__main__":
    paths.need("AC_MMAPS")
    b = tuple(float(v) for v in sys.argv[3:7]) if len(sys.argv) > 6 else None
    for p in draw(int(sys.argv[1]), sys.argv[2], b):
        print(p)
