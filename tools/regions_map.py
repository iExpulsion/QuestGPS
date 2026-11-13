r"""Draws a zone's regions (tools/regions.py) as a PNG, for checking them by eye: each region in its own color, at
the region grid's cells as the addon sees them, connection points as white squares, north up.

    py -I -X utf8 tools/regions_map.py <map> <zone> <out.png>
"""
import os, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import passes, passes_map, paths, regions

SCALE = 4  # pixels per cell


def _color(r):
    h = (r * 2654435761) & 0xFFFFFF
    return (60 + (h & 0xBF), 60 + ((h >> 8) & 0xBF), 60 + ((h >> 16) & 0xBF)) if r else (0, 0, 0)


def draw(zone, out):
    x0, y0, w, h, cells = zone.grid()
    # north (bigger x) up, west (bigger y) left
    W, H = w * SCALE, h * SCALE
    rgb = bytearray(W * H * 3)
    for i in range(h):
        for j in range(w):
            col = bytes(_color(cells[i * w + j]))
            for dy in range(SCALE):
                py = (h - 1 - i) * SCALE + dy
                for dx in range(SCALE):
                    px = (w - 1 - j) * SCALE + dx
                    rgb[(py * W + px) * 3:(py * W + px) * 3 + 3] = col
    for x, y, _, _, _ in zone.conns:
        cx = int((w - 1 - (y // regions.CELL - y0)) * SCALE + SCALE / 2)
        cy = int((h - 1 - (x // regions.CELL - x0)) * SCALE + SCALE / 2)
        for dx in range(-4, 5):
            for dy in range(-4, 5):
                if 0 <= cx + dx < W and 0 <= cy + dy < H and max(abs(dx), abs(dy)) >= 3:
                    rgb[((cy + dy) * W + cx + dx) * 3:((cy + dy) * W + cx + dx) * 3 + 3] = b"\xff\xff\xff"
    passes_map._png(out, W, H, rgb)


if __name__ == "__main__":
    paths.need("AC_MMAPS")
    c = passes.load(paths.AC_MMAPS, int(sys.argv[1]), (), os.path.join(regions.areas.ROOT, "cache", "regions_tool"))
    z = int(sys.argv[2])
    draw(regions.zones_of(c, {z})[z], sys.argv[3])
