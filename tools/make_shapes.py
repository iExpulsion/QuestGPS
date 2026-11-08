r"""Draws the objective marker shapes beside Media/Dot.tga, in its style: 16x16, a white fill the game tints, a gray
rim, smooth edges from 8x8 supersampling.

    py -I -X utf8 tools/make_shapes.py
"""
import os, struct, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import paths

SIZE, SS = 16, 8
RIM = 1.6  # rim width in pixels


def inside_diamond(x, y):
    """Distance in pixels inside the diamond's edge (negative outside)."""
    c = SIZE / 2
    return (c - 0.5 - (abs(x - c) + abs(y - c))) / 2 ** 0.5


def inside_square(x, y):
    c = SIZE / 2
    return c - 2.5 - max(abs(x - c), abs(y - c))


def render(inside):
    out = bytearray()
    # bottom-left origin, as Dot.tga
    for py in reversed(range(SIZE)):
        for px in range(SIZE):
            cover, fill = 0, 0
            for sy in range(SS):
                for sx in range(SS):
                    d = inside(px + (sx + 0.5) / SS, py + (sy + 0.5) / SS)
                    if d >= 0:
                        cover += 1
                        fill += 1 if d >= RIM else 0
            a = cover / SS ** 2
            shade = 255 if cover == 0 else round(110 + 145 * fill / cover)
            out += bytes((shade, shade, shade, round(255 * a)))
    return out


def write(name, inside):
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, SIZE, SIZE, 32, 8)
    path = os.path.join(paths.ADDON, "Media", name + ".tga")
    with open(path, "wb") as f:
        f.write(header + render(inside))
    print(path)


if __name__ == "__main__":
    write("Diamond", inside_diamond)
    write("Square", inside_square)
