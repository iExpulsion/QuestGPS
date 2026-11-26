r"""Zone passes: where the ground leads from one zone into the next, from AzerothCore's navmesh (mmaps).

Routes into another zone go through these instead of straight over the walls between zones (Felwood to Winterspring
goes through Timbermaw Hold, not over the mountains). For each continent:

1. Every walkable navmesh polygon (ground or water) gets the terrain zone under its middle (areas.zone_at); ground
   with no zone takes its nearest neighbor's.
2. Polygons are joined inside and across tiles, except by steps steeper than players climb. Each zone's small
   pieces that aren't its main ground (the rim above a crater, a road wandering over the border) join the zone
   whose main ground they touch.
3. Each link between two zones' main ground is a crossing (not open water on both sides). A zone pair's crossings
   are grouped (PASS_GAP yards); a group is one pass, or for a long open border, points every PASS_SPACING yards
   along it.

Tile files are <mmaps>/MMMxxyy.mmtile: a 56-byte MmapTileHeader, then a Detour tile (version 7). Detour works in
Recast coordinates, (y, z, x) of WoW's.

    py -I -X utf8 tools/passes.py [map] [zoneA zoneB]     prints a continent's passes, or one zone pair's
"""
import array, collections, glob, json, math, os, pickle, re, struct, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import areas, dbc, overrides, paths

MMAP_HEADER = 56
# Raise when Continent reads the navmesh differently, so load()'s pickles are made again
NAVMESH_VERSION = 3
# Each polygon keeps the middles of the COVER-yard squares it covers (tools/regions.py's sub-cells)
COVER = 10.0
EXT_LINK = 0x8000
# Detour area types: 1 ground, 8 water; magma and slime are left out
WALKABLE = {1, 8}
# A step between two neighboring polygons climbing steeper than this (between their middles) isn't walked: the
# navmesh is built for creatures, which manage 60 degrees (mmaps-config.yaml), over mountains players can't climb.
# Judged per step rather than per polygon: simplified polygons look steeper than the ground they stand for, which
# cut cave floors such as Timbermaw Hold's into pieces.
STEEP_DEG = 50.0
# A zone's main ground: its pieces (joined inside the zone) with at least this share of its biggest piece, or this
# many polygons; ledges, mesa tops and the rim above a crater's cliffs aren't
MAIN_SHARE, MAIN_SIZE = 0.2, 5000
# Crossings this close together are one pass; a pass this long is sampled every PASS_SPACING yards. At 150 the
# Thondroril River bridge between the Plaguelands joined the bank crossings 148 yards off, and the pass kept was
# a hillside 300 yards south of it
PASS_GAP, PASS_SPACING = 100.0, 400.0
# Crossings a pass needs: a narrow road can cross a border in a link or two (Un'Goro's road into Silithus), and
# both ends being on their zones' main ground already keeps stray polygons out
MIN_CROSSINGS = 1
# Points kept per zone pair, biggest passes first
MAX_PER_PAIR = 8
# Yards around a locked gate (across, and up or down) within which the navmesh is cut
DOOR_REACH, DOOR_HEIGHT = 15.0, 12.0
# Yards up or down within which a spawn stands on a polygon (ground_zones)
GROUND_NEAR = 8.0
# COVER squares around a spawn's own that ground_zones looks through when none of its own holds ground at its
# height: the Garrett Family Chest stands 15 yards off Uldaman's cave floor, under Loch Modan's hills
GROUND_RINGS = 2
# Yards around an elevator's shaft, and up or down from its stops, where its landings are looked for
LIFT_REACH, LIFT_HEIGHT = 25.0, 6.0


_NONE = ()
# Numbers a wall takes in Continent.walls
WALL = 6


def _wall(a, c):
    """The polygon edge from Recast corner a to c as a wall: WoW x, y of both ends, the middle's height, half the
    rise."""
    return a[2], a[0], c[2], c[0], (a[1] + c[1]) / 2, abs(a[1] - c[1]) / 2


def _covered(pts):
    """The COVER squares whose middles lie inside the convex polygon `pts` ((x, y) corners), as a flat tuple
    (sx, sy, ...) of square numbers (x // COVER)."""
    xs, ys = [p[0] for p in pts], [p[1] for p in pts]
    out = []
    n = len(pts)
    for sx in range(math.floor(min(xs) / COVER), math.floor(max(xs) / COVER) + 1):
        mx = (sx + 0.5) * COVER
        for sy in range(math.floor(min(ys) / COVER), math.floor(max(ys) / COVER) + 1):
            my = (sy + 0.5) * COVER
            sign = 0
            inside = True
            for k in range(n):
                ax, ay = pts[k]
                bx, by = pts[(k + 1) % n]
                cross = (bx - ax) * (my - ay) - (by - ay) * (mx - ax)
                side = (cross > 0) - (cross < 0)
                inside = inside and not (side and sign and side != sign)
                sign = sign or side
            if inside:
                out += (sx, sy)
    return tuple(out) if out else _NONE


class Continent:
    """A continent's walkable polygons: their middles (WoW x, y, height), zones, and the links between them."""

    def __init__(self, mmaps, mid, doors=()):
        self.mid = mid
        self.x, self.y, self.z, self.zone, self.water = [], [], [], [], []
        self.cover = []          # per polygon, the COVER squares whose middles it covers: (sx, sy, sx, sy, ...)
        self.links = []          # (a, b, portal middle x, y)
        # where walkable ground ends (a cliff's rim, a wall's foot, a step too steep): WALL numbers each, the edge's
        # ends (WoW x, y), its middle's height and half its rise
        self.walls = array.array("f")
        self.zone_cache = {}
        self._portals = []       # each link's edge, as a wall, while links are dropped below
        ext = collections.defaultdict(list)
        for f in sorted(glob.glob(os.path.join(mmaps, "%03d*.mmtile" % mid))):
            self._tile(open(f, "rb").read(), ext)
        self._link_tiles(ext)
        steep = math.tan(math.radians(STEEP_DEG))
        x, y, z = self.x, self.y, self.z
        kept, kept_portals = [], []
        for link, portal in zip(self.links, self._portals):
            if abs(z[link[0]] - z[link[1]]) <= steep * math.hypot(x[link[0]] - x[link[1]], y[link[0]] - y[link[1]]):
                kept.append(link)
                kept_portals.append(portal)
            else:
                self.walls.extend(portal)
        self.links, self._portals = kept, kept_portals
        # The navmesh is built without game objects, so a gate the server keeps locked is open ground to it: the
        # ground is cut there
        if doors:
            cell = DOOR_REACH
            near = collections.defaultdict(list)
            for d in doors:
                near[(int(d[0] // cell), int(d[1] // cell))].append(d)

            def shut(link):
                lx, ly, lz = link[2], link[3], z[link[0]]
                cx, cy = int(lx // cell), int(ly // cell)
                return any(math.hypot(lx - d[0], ly - d[1]) < DOOR_REACH and abs(lz - d[2]) < DOOR_HEIGHT
                           for dx in (-1, 0, 1) for dy in (-1, 0, 1) for d in near.get((cx + dx, cy + dy), ()))
            kept, kept_portals = [], []
            for link, portal in zip(self.links, self._portals):
                if shut(link):
                    self.walls.extend(portal)
                else:
                    kept.append(link)
                    kept_portals.append(portal)
            self.cut = len(self.links) - len(kept)
            self.links = kept
        del self._portals
        self._fill_zoneless()

    def _fill_zoneless(self):
        """Ground whose terrain has no zone (canyon floors, the Un'Goro road into Silithus) takes the zone of the
        nearest ground that has one, walking along the links, so it neither cuts a zone apart nor hides a border."""
        n = len(self.x)
        degree = array.array("i", bytes(4 * (n + 1)))
        for a, b, _, _ in self.links:
            degree[a + 1] += 1
            degree[b + 1] += 1
        for i in range(n):
            degree[i + 1] += degree[i]
        start = degree
        fill = array.array("i", start[:n])
        nbr = array.array("i", bytes(4 * start[n]))
        for a, b, _, _ in self.links:
            nbr[fill[a]], nbr[fill[b]] = b, a
            fill[a] += 1
            fill[b] += 1
        zone = self.zone
        frontier = [i for i in range(n) if zone[i] and any(zone[j] == 0 for j in nbr[start[i]:start[i + 1]])]
        while frontier:
            nxt = []
            for i in frontier:
                for j in nbr[start[i]:start[i + 1]]:
                    if zone[j] == 0:
                        zone[j] = zone[i]
                        nxt.append(j)
            frontier = nxt

    def _zone(self, x, y):
        key = (int(x // 33), int(y // 33))
        zone = self.zone_cache.get(key)
        if zone is None:
            zone = areas.zone_at(self.mid, x, y)
            self.zone_cache[key] = zone
        return zone

    def _tile(self, b, ext):
        off = MMAP_HEADER
        h = struct.unpack_from("<15i", b, off)
        magic, version, tx, ty, _layer, _uid, npoly, nvert = h[:8]
        if magic == 0x444E4156 and version == 7:
            off += 100
            verts = struct.unpack_from("<%df" % (nvert * 3), b, off)
            off += (nvert * 12 + 3) & ~3
            raw = list(struct.iter_unpack("<I6H6HHBB", b[off:off + npoly * 32]))
            index = [None] * npoly
            for i, r in enumerate(raw):
                vc, at = r[14], r[15]
                vs = [verts[v * 3:v * 3 + 3] for v in r[1:1 + vc]]
                if at >> 6 == 0 and (at & 0x3F) in WALKABLE and vc >= 3:
                    cx = sum(v[2] for v in vs) / vc
                    cy = sum(v[0] for v in vs) / vc
                    index[i] = len(self.x)
                    self.x.append(cx)
                    self.y.append(cy)
                    self.z.append(sum(v[1] for v in vs) / vc)
                    self.water.append(at & 0x3F == 8)
                    self.zone.append(self._zone(cx, cy))
                    self.cover.append(_covered([(v[2], v[0]) for v in vs]))
            for i, r in enumerate(raw):
                pi = index[i]
                if pi is not None:
                    vc = r[14]
                    vs = [verts[v * 3:v * 3 + 3] for v in r[1:1 + vc]]
                    for e in range(vc):
                        nei = r[7 + e]
                        a, c = vs[e], vs[(e + 1) % vc]
                        if nei & EXT_LINK:
                            ext[(tx, ty, nei & 0xFF)].append((pi, a, c))
                        elif not nei or index[nei - 1] is None:
                            self.walls.extend(_wall(a, c))
                        elif index[nei - 1] > pi:
                            self.links.append((pi, index[nei - 1], (a[2] + c[2]) / 2, (a[0] + c[0]) / 2))
                            self._portals.append(_wall(a, c))

    def _link_tiles(self, ext):
        # a tile's border edges on side s meet the neighbor's on side (s + 4) & 7
        step = {0: (1, 0), 1: (1, 1), 2: (0, 1), 3: (-1, 1), 4: (-1, 0), 5: (-1, -1), 6: (0, -1), 7: (1, -1)}
        met = set()
        for (tx, ty, side), edges in ext.items():
            if side in (0, 2, 1, 7):
                ox, oy = step[side]
                okey = (tx + ox, ty + oy, (side + 4) & 7)
                other = ext.get(okey, ())
                axis = 2 if side in (0, 4) else 0
                for ei, (pi, a, c) in enumerate(edges):
                    lo, hi = sorted((a[axis], c[axis]))
                    for ej, (pj, a2, c2) in enumerate(other):
                        lo2, hi2 = sorted((a2[axis], c2[axis]))
                        if min(hi, hi2) - max(lo, lo2) > 0.01 and abs((a[1] + c[1]) - (a2[1] + c2[1])) < 4.0:
                            self.links.append((pi, pj, (a[2] + c[2]) / 2, (a[0] + c[0]) / 2))
                            self._portals.append(_wall(a, c))
                            met.add(((tx, ty, side), ei))
                            met.add((okey, ej))
        # a tile's edge that meets no ground in the next tile is where the ground ends
        for key, edges in ext.items():
            for ei, (_, a, c) in enumerate(edges):
                if (key, ei) not in met:
                    self.walls.extend(_wall(a, c))

    def pieces(self, same_zone=False):
        """Each polygon's piece of connected ground (union-find over the links), and each piece's size. With
        `same_zone`, only links inside one zone count: a zone's own pieces, such as Un'Goro's crater floor apart from
        the strip of rim above its cliffs."""
        parent = list(range(len(self.x)))

        def find(i):
            while parent[i] != i:
                parent[i] = parent[parent[i]]
                i = parent[i]
            return i
        zone = self.zone
        for a, b, _, _ in self.links:
            if not same_zone or zone[a] == zone[b]:
                ra, rb = find(a), find(b)
                if ra != rb:
                    parent[ra] = rb
        roots = [find(i) for i in range(len(parent))]
        return roots, collections.Counter(roots)

    def add_links(self, links):
        """Joins the polygons nearest each pair of ends ((x, y, z), (x, y, z), why): ground players walk across that
        the navmesh has none for (tools/overrides.py WALK_LINKS)."""
        for a, b, _ in links:
            ends = [min(range(len(self.x)), key=lambda i, p=p: math.hypot(self.x[i] - p[0], self.y[i] - p[1])
                        + abs(self.z[i] - p[2])) for p in (a, b)]
            self.links.append((ends[0], ends[1], (a[0] + b[0]) / 2, (a[1] + b[1]) / 2))

    def absorb_enclaves(self, rounds=12):
        """A zone's small pieces of ground that aren't its main ground (the strip of Un'Goro rim above the crater's
        cliffs, the stretches of the Silithus road that wander over the border) join the zone whose main ground they
        border most, so crossings stay where one zone's main ground meets the next's. Only main ground pulls: two
        enclaves bordering each other would otherwise swap zones every round. Pieces that touch none (islands,
        mesa tops) keep theirs."""
        for _ in range(rounds):
            main = self.main_ground()
            roots, _ = self.pieces(True)
            touch = collections.defaultdict(collections.Counter)
            for a, b, _, _ in self.links:
                za, zb = self.zone[a], self.zone[b]
                if za != zb:
                    if not main[a] and main[b]:
                        touch[roots[a]][zb] += 1
                    if not main[b] and main[a]:
                        touch[roots[b]][za] += 1
            new = {root: counts.most_common(1)[0][0] for root, counts in touch.items()}
            if not new:
                break
            for i, r in enumerate(roots):
                if r in new:
                    self.zone[i] = new[r]

    def main_ground(self):
        """Per polygon, whether it's on its zone's main ground: a piece of the zone (its own links only) holding at
        least MAIN_SHARE of the zone's biggest piece, or MAIN_SIZE polygons."""
        roots, size = self.pieces(True)
        biggest = collections.Counter()
        for root, n in size.items():
            z = self.zone[root]
            biggest[z] = max(biggest[z], n)
        return [size[r] >= min(MAIN_SIZE, biggest[self.zone[r]] * MAIN_SHARE) for r in roots]


def _groups(points, gap):
    """Single-linkage groups of (x, y) points: those within `gap` of each other, through a grid of gap-sized cells."""
    cells = collections.defaultdict(list)
    for i, (x, y) in enumerate(points):
        cells[(int(x // gap), int(y // gap))].append(i)
    seen, out = set(), []
    for start in range(len(points)):
        if start not in seen:
            seen.add(start)
            todo, group = [start], []
            while todo:
                i = todo.pop()
                group.append(i)
                x, y = points[i]
                cx, cy = int(x // gap), int(y // gap)
                for dx in (-1, 0, 1):
                    for dy in (-1, 0, 1):
                        for j in cells.get((cx + dx, cy + dy), ()):
                            if j not in seen and math.dist(points[j], (x, y)) <= gap:
                                seen.add(j)
                                todo.append(j)
            out.append([points[i] for i in group])
    return out


def _sample(group):
    """A pass's points: the crossing nearest the group's middle, then the farthest crossing from those kept while
    it's more than PASS_SPACING from all of them (a long open border gets points along it)."""
    mx, my = sum(p[0] for p in group) / len(group), sum(p[1] for p in group) / len(group)
    kept = [min(group, key=lambda p: (p[0] - mx) ** 2 + (p[1] - my) ** 2)]
    while True:
        far = max(group, key=lambda p: min(math.dist(p, k) for k in kept))
        if min(math.dist(far, k) for k in kept) <= PASS_SPACING:
            break
        kept.append(far)
    return kept


def ground_zones(c, points, near=GROUND_NEAR, rings=GROUND_RINGS):
    """{(x, y, z): zone} for the (x, y, z) `points` standing on the continent's walkable ground (a polygon covering
    their COVER square within `near` yards up or down, else one in the nearest ring of squares around it that has
    one, up to `rings` out): the zone that ground counts for once enclaves are absorbed."""
    square = lambda x, y: (math.floor(x / COVER), math.floor(y / COVER))
    wanted = {(sx + di, sy + dj) for sx, sy in (square(x, y) for x, y, _ in points)
              for di in range(-rings, rings + 1) for dj in range(-rings, rings + 1)}
    by_square = collections.defaultdict(list)
    for i, cov in enumerate(c.cover):
        for k in range(0, len(cov), 2):
            key = (cov[k], cov[k + 1])
            if key in wanted:
                by_square[key].append(i)
    out = {}
    for x, y, z in points:
        sx, sy = square(x, y)
        best = None
        for ring in range(rings + 1):
            if best is None:
                polys = [i for di in range(-ring, ring + 1) for dj in range(-ring, ring + 1)
                         if max(abs(di), abs(dj)) == ring for i in by_square.get((sx + di, sy + dj), ())
                         if abs(c.z[i] - z) <= near]
                best = min(polys, key=lambda i: abs(c.z[i] - z), default=None)
        if best is not None and c.zone[best]:
            out[(x, y, z)] = c.zone[best]
    return out


def load(mmaps, mid, doors=(), cache=None):
    """Continent `mid`'s navmesh with each zone's enclaves absorbed (what passes and tools/regions.py work from).
    With `cache` (a folder), pickled there as navmesh_<map>.pkl (about 2 s to load instead of 80) until the tiles,
    the terrain zones, the doors, the walk links (tools/overrides.py) or NAVMESH_VERSION change."""
    files = sorted(glob.glob(os.path.join(mmaps, "%03d*.mmtile" % mid)))
    walk_links = overrides.WALK_LINKS.get(mid, [])
    stamp = (NAVMESH_VERSION, STEEP_DEG, MAIN_SHARE, MAIN_SIZE, DOOR_REACH, DOOR_HEIGHT, len(files),
             max((os.path.getmtime(f) for f in files), default=0),
             os.path.getmtime(areas.CACHE) if os.path.exists(areas.CACHE) else 0, tuple(tuple(d) for d in doors),
             tuple((tuple(a), tuple(b)) for a, b, _ in walk_links))
    path = cache and os.path.join(cache, "navmesh_%03d.pkl" % mid)
    c = None
    if path and os.path.exists(path):
        with open(path, "rb") as f:
            kept_stamp, kept = pickle.load(f)
        c = kept if kept_stamp == stamp else None
    if c is None:
        c = Continent(mmaps, mid, doors)
        c.add_links(walk_links)
        c.absorb_enclaves()
        c.zone_cache = {}
        if path:
            os.makedirs(cache, exist_ok=True)
            with open(path, "wb") as f:
                pickle.dump((stamp, c), f, protocol=pickle.HIGHEST_PROTOCOL)
    return c


def passes(mmaps, mid, report=None, cache=None, doors=(), lifts=()):
    """[(zoneA, zoneB, x, y, area)] for continent `mid`, zoneA < zoneB; `area` is the subzone at the point. `doors`:
    locked gates as (x, y, z), cut out of the navmesh; `lifts`: elevators and gondolas as (bottom x, y, z, top x, y, z), each a pass
    between the zones at its stops. With `cache` (a folder), kept there until this file, the terrain zones, the
    continent's tiles, the doors or the lifts change."""
    files = sorted(glob.glob(os.path.join(mmaps, "%03d*.mmtile" % mid)))
    stamp = [os.path.getmtime(__file__), os.path.getmtime(areas.CACHE) if os.path.exists(areas.CACHE) else 0,
             len(files), max((os.path.getmtime(f) for f in files), default=0),
             [list(d) for d in doors], [list(f) for f in lifts]]
    path = cache and os.path.join(cache, "passes_%03d.json" % mid)
    kept = json.load(open(path, encoding="utf8")) if path and os.path.exists(path) else None
    if kept and kept["stamp"] == json.loads(json.dumps(stamp)):
        out, note = [tuple(p) for p in kept["passes"]], kept["note"]
    else:
        c = load(mmaps, mid, doors, cache)
        out = passes_of(c, c.main_ground())
        added = lift_passes(c, lifts)
        out += added
        note = "%d polygons, %d links, %d cut at %d locked gates, %d elevator passes" % (
            len(c.x), len(c.links), getattr(c, "cut", 0), len(doors), len(added))
        if path:
            os.makedirs(cache, exist_ok=True)
            json.dump({"stamp": stamp, "passes": out, "note": note}, open(path, "w", encoding="utf8"))
    if report is not None:
        report.append("zone passes on map %d: %d points between %d zone pairs (%s)" % (
            mid, len(out), len({(p[0], p[1]) for p in out}), note))
    return out


def lift_passes(c, lifts):
    """Elevators and gondolas the navmesh has no way across (the Great Lift, Howling Fjord's gondola): between the
    zone of the ground at the bottom stop and the one at the top, when they differ, a pass at each stop, so the way
    boards at the near end whichever side it comes from. `lifts`: (bottom x, y, z, top x, y, z)."""
    cell = LIFT_REACH
    grid = {}
    for lift in lifts:
        for x, y in ((lift[0], lift[1]), (lift[3], lift[4])):
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    grid[(int(x // cell) + dx, int(y // cell) + dy)] = []
    for i in range(len(c.x)):
        key = (int(c.x[i] // cell), int(c.y[i] // cell))
        if key in grid:
            grid[key].append(i)
    out = []
    for lift in lifts:
        stops = ((lift[0], lift[1], lift[2]), (lift[3], lift[4], lift[5]))
        zones = []
        for x, y, z in stops:
            found = collections.Counter()
            cx, cy = int(x // cell), int(y // cell)
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    for i in grid.get((cx + dx, cy + dy), ()):
                        if math.hypot(c.x[i] - x, c.y[i] - y) < LIFT_REACH and abs(c.z[i] - z) < LIFT_HEIGHT \
                                and c.zone[i]:
                            found[c.zone[i]] += 1
            zones.append(found.most_common(1)[0][0] if found else 0)
        za, zb = zones
        c.lift_zones = getattr(c, "lift_zones", []) + [zones]
        for x, y, _ in stops if za and zb and za != zb else ():
            p = (min(za, zb), max(za, zb), round(x), round(y), areas.area_at(c.mid, x, y))
            # a lift straight up has both stops at one spot, and two cars share a shaft
            if p not in out:
                out.append(p)
    return out


def passes_of(c, main):
    """The passes of a loaded continent, given which polygons are on their zone's main ground."""
    mid = c.mid
    # Seas are subzones of the zones on their coasts (Durotar's The Great Sea), so they go by name
    seas = {r[0] for r in dbc.load(os.path.join(areas.DBC_DIR, "AreaTable.dbc"), "i" + "x" * 10 + "s" + "x" * 24)
            if re.search(r"\b(Sea|Seas|Ocean)\b", r[1])}

    def at_sea(x, y, swim):
        area = areas.area_at(mid, x, y)
        return area in seas or (area == 0 and swim)
    crossings = collections.defaultdict(list)
    for a, b, x, y in c.links:
        za, zb = c.zone[a], c.zone[b]
        # The sea is no way to travel (Teldrassil to Desolace across the Veiled Sea, Wetlands to Hillsbrad along
        # the coast, over the seabed the navmesh counts as ground): no crossing on a sea's terrain, or in water
        # where the terrain has no area; a river such as the Southfury is its zone's own
        swim = c.water[a] or c.water[b]
        if za != zb and za and zb and main[a] and main[b] and not (c.water[a] and c.water[b]) \
                and not at_sea(x, y, swim):
            crossings[(min(za, zb), max(za, zb))].append((x, y))
    out = []
    for (za, zb), pts in sorted(crossings.items()):
        groups = sorted((g for g in _groups(pts, PASS_GAP) if len(g) >= MIN_CROSSINGS), key=len, reverse=True)
        kept = []
        for g in groups:
            kept += _sample(g)
        for x, y in kept[:MAX_PER_PAIR]:
            out.append((za, zb, round(x), round(y), areas.area_at(mid, x, y)))
    return out


if __name__ == "__main__":
    paths.need("AC_MMAPS")
    mid = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    pair = tuple(sorted(int(z) for z in sys.argv[2:4])) if len(sys.argv) > 3 else None
    rep = []
    for p in passes(paths.AC_MMAPS, mid, rep):
        if pair is None or (p[0], p[1]) == pair:
            print(p)
    print("\n".join(rep))
