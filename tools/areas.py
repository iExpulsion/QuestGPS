"""Which zone a world point is in, from the client's terrain: each ADT tile holds 16x16 chunks of 33 1/3 yards, and
each chunk names its AreaTable area, whose top-level parent is the zone. Read once per map from the Blizzard
archives and cached in cache/areas.pkl; zone_at(map, x, y) answers 0 where there's no terrain (instances, sea
without tiles).

    py -I -X utf8 tools/areas.py [--rebuild]    builds the cache if needed (about 20 minutes) and checks known spots
"""
import collections, concurrent.futures, os, pickle, struct, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import dbc, paths

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(ROOT, "cache", "areas.pkl")
DBC_DIR = os.path.join(ROOT, "dbc")
# Continents with zone maps, by map ID and terrain folder
MAPS = {0: "Azeroth", 1: "Kalimdor", 530: "Expansion01", 571: "Northrend", 609: "DeathKnightStart"}
# Blizzard's archives only, highest priority first; terrain isn't localized
ARCH = ["patch-3.MPQ", "patch-2.MPQ", "patch.MPQ", "lichking.MPQ", "expansion.MPQ", "common-2.MPQ", "common.MPQ"]
TILE = 533.0 + 1.0 / 3.0


def _listing(archive):
    path = os.path.join(ROOT, "cache", "mpqlist-" + archive + ".txt")
    if not os.path.exists(path):
        out = subprocess.run([paths.MPQCLI, "list", os.path.join(paths.WOW_DATA, archive)], capture_output=True,
                             text=True, errors="replace").stdout
        with open(path, "w", encoding="utf8") as f:
            f.write(out)
    with open(path, encoding="utf8") as f:
        return {l.strip().lower() for l in f if l.strip()}


def _extract(archive, name):
    with tempfile.TemporaryDirectory() as t:
        subprocess.run([paths.MPQCLI, "extract", os.path.join(paths.WOW_DATA, archive), "-f", name, "-o", t],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        p = os.path.join(t, name.split("\\")[-1])
        return open(p, "rb").read() if os.path.isfile(p) else None


def _chunk_areas(adt):
    """The 256 chunk areas of an ADT, row by row (indexY), each row by indexX."""
    out, pos = [0] * 256, 0
    while pos + 8 <= len(adt):
        magic, size = adt[pos:pos + 4], struct.unpack_from("<I", adt, pos + 4)[0]
        if magic == b"KNCM":
            ix, iy = struct.unpack_from("<II", adt, pos + 12)
            out[iy * 16 + ix] = struct.unpack_from("<I", adt, pos + 8 + 0x34)[0]
        pos += 8 + size
    return out


def floors():
    """{map: {floor: (left, right, top, bottom)}}: the floors of a continent zone map drawn in levels (Dalaran's city
    and Underbelly), from DungeonMap.dbc, in WorldMapArea's order (left and right are y, top and bottom x)."""
    out = collections.defaultdict(dict)
    for r in dbc.load(os.path.join(DBC_DIR, "DungeonMap.dbc"), "iiiffffi"):
        if r[1] in MAPS and r[3] != r[4]:
            out[r[1]][r[2]] = (r[4], r[3], r[6], r[5])
    return out


def world_map_areas():
    """WorldMapArea.dbc's rows, with a zone map drawn in floors (no bounds of its own) given its first floor's."""
    levels = floors()
    rows = []
    for r in dbc.load(os.path.join(DBC_DIR, "WorldMapArea.dbc"), "iiisffffiii"):
        first = levels.get(r[1], {}).get(1)
        if r[2] and r[4] == r[5] and first:
            r = r[:4] + list(first) + r[8:]
        rows.append(r)
    return rows


def _zone_of():
    """Area -> the nearest area up its parents that has a zone map of its own (so a city with its own map stays
    itself), else its top-level parent. Also the city maps whose bounds sit inside another zone map's, as (map, outer
    zone, city, left, right, top, bottom): cities built as one big model (Ironforge, Undercity, Dalaran) sit on their
    outer zone's terrain, which doesn't know about them."""
    rows = dbc.load(os.path.join(DBC_DIR, "AreaTable.dbc"), "iii" + "x" * 33)
    parent = {r[0]: r[2] for r in rows}
    maps = [r for r in world_map_areas() if r[2]]
    mapped = {r[2] for r in maps}

    def zone(a):
        seen = 0
        while a not in mapped and parent.get(a, 0) and seen < 10:
            a, seen = parent[a], seen + 1
        return a
    # How many terrain chunks each zone has, to tell a city drawn as a model (barely any of its own) from a zone whose
    # map happens to sit inside a bigger one's (Mulgore in the Barrens' bounds)
    chunks = collections.Counter()
    for tiles in (_grids or {}).values():
        for tile in tiles.values():
            for a in struct.unpack("<256H", tile):
                chunks[zone(a)] += 1
    cities = []
    for c in maps:
        size = abs((c[4] - c[5]) * (c[6] - c[7])) / (TILE / 16) ** 2
        for o in maps:
            inside = (o is not c and o[1] == c[1] and c[4] != c[5] and o[5] <= c[5] and c[4] <= o[4]
                      and o[7] <= c[7] and c[6] <= o[6])
            if inside and chunks[c[2]] < size * 0.15:
                cities.append((c[1], o[2], c[2], c[4], c[5], c[6], c[7]))
    return zone, cities


def build():
    paths.need("MPQCLI", "WOW_DIR")
    os.makedirs(os.path.dirname(CACHE), exist_ok=True)
    listings = [(a, _listing(a)) for a in ARCH]
    grids = {}
    for mid, folder in MAPS.items():
        jobs = []
        for bx in range(64):
            for by in range(64):
                name = "World\\Maps\\%s\\%s_%d_%d.adt" % (folder, folder, bx, by)
                archive = next((a for a, names in listings if name.lower() in names), None)
                if archive:
                    jobs.append((bx, by, archive, name))
        tiles = {}
        with concurrent.futures.ThreadPoolExecutor(8) as pool:
            for (bx, by, _, _), adt in zip(jobs, pool.map(lambda j: _extract(j[2], j[3]), jobs)):
                if adt:
                    tiles[(bx, by)] = struct.pack("<256H", *[min(a, 65535) for a in _chunk_areas(adt)])
        grids[mid] = tiles
        print("%s: %d tiles" % (folder, len(tiles)))
    with open(CACHE, "wb") as f:
        pickle.dump(grids, f)
    return grids


_grids, _zone, _cities = None, None, None


def _chunk_zone(tiles, gx, gy):
    """The zone of the chunk at whole-map chunk position (gx, gy), 0 when it has none."""
    tile = tiles and tiles.get((gx // 16, gy // 16))
    return _zone(struct.unpack_from("<H", tile, ((gy % 16) * 16 + gx % 16) * 2)[0]) if tile else 0


# How many chunks out (33 yards each) a point on a chunk without an area looks for the nearest one with one
NEAREST_RINGS = 8


def _load():
    global _grids, _zone, _cities
    if _grids is None:
        _grids = pickle.load(open(CACHE, "rb")) if os.path.exists(CACHE) else build()
        _zone, _cities = _zone_of()


def zone_of_area(area):
    """The zone an AreaTable area belongs to: the nearest area up its parents with a zone map of its own."""
    _load()
    return _zone(area)


def area_at(mid, x, y):
    """The AreaTable area of the terrain chunk under (x, y) on continent `mid` (a subzone), 0 when it has none."""
    _load()
    tiles = _grids.get(mid)
    gx, gy = int((32 - y / TILE) * 16), int((32 - x / TILE) * 16)
    tile = tiles and tiles.get((gx // 16, gy // 16))
    return struct.unpack_from("<H", tile, ((gy % 16) * 16 + gx % 16) * 2)[0] if tile else 0


def zone_at(mid, x, y):
    _load()
    tiles = _grids.get(mid)
    gx, gy = int((32 - y / TILE) * 16), int((32 - x / TILE) * 16)
    zone = _chunk_zone(tiles, gx, gy)
    # Some chunks have no area at all (cliffs and edges, such as above Marshal's Refuge): the nearest chunk that
    # has one, ring by ring, decides
    for ring in range(1, NEAREST_RINGS + 1):
        for dx in range(-ring, ring + 1):
            for dy in range(-ring, ring + 1):
                if zone == 0 and max(abs(dx), abs(dy)) == ring:
                    zone = _chunk_zone(tiles, gx + dx, gy + dy)
    for cmap, outer, city, left, right, top, bottom in _cities:
        if cmap == mid and outer == zone and right <= y <= left and bottom <= x <= top:
            return city
    return zone


if __name__ == "__main__":
    if "--rebuild" in sys.argv or not os.path.exists(CACHE):
        build()
    # Known spots: zones, terrain cities, model-built cities (Ironforge, Undercity, the Exodar), and zones whose map
    # bounds sit inside another's (Mulgore in the Barrens', Moonglade in Winterspring's)
    for label, args, want in [
        ("McBride", (0, -8902, -162), 12), ("Tabetha", (1, -4032, -3393), 15), ("Crossroads", (1, -452, -2650), 17),
        ("Kharanos", (0, -5582, -500), 1), ("Razor Hill", (1, 315, -4710), 14), ("Bloodhoof", (1, -2340, -370), 215),
        ("Moonglade", (1, 7900, -2500), 493), ("Ironforge", (0, -4918, -955), 1537),
        ("Undercity", (0, 1633, 240), 1497), ("Exodar", (530, -3950, -11650), 3557),
        ("Orgrimmar", (1, 1630, -4420), 1637), ("Stormwind", (0, -8830, 630), 1519),
        ("Thunder Bluff", (1, -1280, 127), 1638), ("Darnassus", (1, 9950, 2280), 1657),
        ("Shattrath", (530, -1850, 5400), 3703), ("J.D. Collie", (1, -6033, -1018), 490),
        ("Dalaran", (571, 5813, 448), 4395)]:
        got = zone_at(*args)
        print("%-10s zone %d %s" % (label, got, "ok" if got == want else "EXPECTED %d" % want))
