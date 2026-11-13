r"""Regions inside a zone: stretches of ground where walking goes about as straight as the crow flies, cut apart by
cliffs, drops and water no one climbs out of, from AzerothCore's navmesh (mmaps, read by tools/passes.py).

Routes and the arrow measure a straight line inside a region; between two regions they go through the connection
points between them (a ramp, a road down a ridge, a cave mouth), whose walking distances are worked out here. For
each zone:

1. The zone's walkable polygons are put in CELL-yard cells. Polygons in one cell joined to each other are a node
   (a cell can hold several: a cliff's top and foot, a cave under the ground), and nodes are joined where their
   polygons are, without steps steeper than players climb (passes.STEEP_DEG).
2. Regions grow from the most open ground outward. A node joins a region when walking to it from each of the
   region's anchors (nodes ANCHOR_GAP apart) is no more than FACTOR times the straight line plus SLACK yards; the
   others start regions of their own. Regions under MIN_REGION nodes join the neighbor they share most links with.
3. Where two regions' nodes are joined, they meet: those meeting points are grouped (CONN_GAP) into connection
   points, a long border sampled every CONN_SPACING yards, at most MAX_PER_PAIR per pair of regions. The walking
   distance between every two connection points of the zone is measured over the nodes.
4. The addon looks a point up by its cell, so each cell keeps one region: its highest node's (the ground on top,
   not a cave under it). A cave under a mountain has no ground above it and keeps its own region, reached through
   its mouth. Cells with no node take a neighbor's region, a few cells out.

    py -I -X utf8 tools/regions.py <map> <zone> [...]|all    prints each zone's regions, connections and data size
"""
import collections, glob, heapq, json, math, os, sys, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import areas, luawrite, passes, paths

CELL = 30.0
# Polygons of one cell less than this many yards apart in height are one node
LAYER_GAP = 5.0
# Ground joined to fewer nodes than this (tree tops, rocks, ledges no one reaches) is left out
MIN_PIECE = 12
# A region's ground: walking from an anchor no more than FACTOR times the straight line plus SLACK yards
FACTOR, SLACK = 1.3, 40.0
ANCHOR_GAP = 120.0
# Regions smaller than this many nodes are rocks and dips, not ground of their own
MIN_REGION = 12
# Meeting points this close together are one connection; a longer border gets one every CONN_SPACING yards
CONN_GAP, CONN_SPACING, MAX_PER_PAIR = 60.0, 250.0, 4
# Zones given regions so far, per continent (a prototype: QGPS_REGIONS=all builds every zone of a continent)
ZONES = {1: (361, 490)}
# Walking distances are kept in units of this many yards, two characters each; the top value is "no way"
WALK_UNIT, NO_WAY = 4, 4095
# Cells out from the ground an empty cell takes a neighbor's region (polygons wider than a cell leave gaps)
FILL_CELLS = 3


def _dijkstra(adj, src, limit=math.inf):
    dist = {src: 0.0}
    heap = [(0.0, src)]
    while heap:
        d, u = heapq.heappop(heap)
        if d <= dist.get(u, math.inf) and d <= limit:
            for v, w in adj[u]:
                nd = d + w
                if nd < dist.get(v, math.inf):
                    dist[v] = nd
                    heapq.heappush(heap, (nd, v))
    return dist


class Zone:
    """One zone's nodes, regions and connection points, from the continent `c` (passes.Continent), its polygons
    `polys` and the links between them `links` ((a, b) pairs, both in the zone)."""

    def __init__(self, c, zone, polys, links):
        self.zone = zone
        pos = {p: k for k, p in enumerate(polys)}
        cells = [(int(c.x[p] // CELL), int(c.y[p] // CELL)) for p in polys]
        parent = list(range(len(polys)))

        def find(i):
            while parent[i] != i:
                parent[i] = parent[parent[i]]
                i = parent[i]
            return i
        def union(a, b):
            ra, rb = find(a), find(b)
            if ra != rb:
                parent[ra] = rb
        pairs = [(pos[a], pos[b]) for a, b in links]
        for a, b in pairs:
            if cells[a] == cells[b]:
                union(a, b)
        # polygons of one cell at about the same height are one stretch of ground, joined or not inside the cell
        by_cell = collections.defaultdict(list)
        for k, p in enumerate(polys):
            by_cell[cells[k]].append((c.z[p], k))
        for members in by_cell.values():
            members.sort()
            for (za, a), (zb, b) in zip(members, members[1:]):
                if zb - za < LAYER_GAP:
                    union(a, b)
        node_of = {}
        sx, sy, sz, cnt, cell = [], [], [], [], []
        self.node = []
        for k, p in enumerate(polys):
            r = find(k)
            n = node_of.get(r)
            if n is None:
                n = node_of[r] = len(cnt)
                sx.append(0.0); sy.append(0.0); sz.append(0.0); cnt.append(0); cell.append(cells[k])
            sx[n] += c.x[p]; sy[n] += c.y[p]; sz[n] += c.z[p]; cnt[n] += 1
            self.node.append(n)
        self.x = [sx[n] / cnt[n] for n in range(len(cnt))]
        self.y = [sy[n] / cnt[n] for n in range(len(cnt))]
        self.z = [sz[n] / cnt[n] for n in range(len(cnt))]
        self.count, self.cell = cnt, cell
        edges = set()
        for a, b in pairs:
            na, nb = self.node[a], self.node[b]
            if na != nb:
                edges.add((min(na, nb), max(na, nb)))
        self.adj = [[] for _ in cnt]
        for a, b in edges:
            w = math.dist((self.x[a], self.y[a], self.z[a]), (self.x[b], self.y[b], self.z[b]))
            self.adj[a].append((b, w))
            self.adj[b].append((a, w))
        self.edges = sorted(edges)
        piece = list(range(len(cnt)))

        def top(i):
            while piece[i] != i:
                piece[i] = piece[piece[i]]
                i = piece[i]
            return i
        for a, b in self.edges:
            ra, rb = top(a), top(b)
            if ra != rb:
                piece[ra] = rb
        size = collections.Counter(top(i) for i in range(len(cnt)))
        self.keep = [size[top(i)] >= MIN_PIECE for i in range(len(cnt))]

    def _flat(self, a, b):
        return math.hypot(self.x[a] - self.x[b], self.y[a] - self.y[b])

    def grow(self):
        """Splits the nodes into regions (self.region, a region number per node)."""
        n = len(self.count)
        region = [-1 if self.keep[k] else 0 for k in range(n)]
        self.anchors = 0
        rid = 0
        for seed in sorted(range(n), key=lambda k: (-self.count[k], k)):
            if region[seed] == -1:
                rid += 1
                region[seed] = rid
                anchors, geos = [seed], [_dijkstra(self.adj, seed)]
                rejected = set()
                todo = collections.deque([seed])
                while todo:
                    u = todo.popleft()
                    for v, _ in self.adj[u]:
                        if region[v] == -1 and v not in rejected:
                            if all(g.get(v, math.inf) <= FACTOR * self._flat(a, v) + SLACK
                                   for a, g in zip(anchors, geos)):
                                region[v] = rid
                                todo.append(v)
                                if min(self._flat(a, v) for a in anchors) > ANCHOR_GAP:
                                    anchors.append(v)
                                    geos.append(_dijkstra(self.adj, v))
                            else:
                                rejected.add(v)
                self.anchors += len(anchors)
        self.region = region
        self._merge_small()

    def _merge_small(self):
        region = self.region
        for _ in range(4):
            size = collections.Counter(region)
            touch = collections.defaultdict(collections.Counter)
            for a, b in self.edges:
                ra, rb = region[a], region[b]
                if ra != rb and ra and rb:
                    if size[ra] < MIN_REGION:
                        touch[ra][rb] += 1
                    if size[rb] < MIN_REGION:
                        touch[rb][ra] += 1
            # the smallest first, each into a neighbor that isn't itself being merged away this round
            new = {}
            for r in sorted(touch, key=lambda r: size[r]):
                for other, _ in touch[r].most_common():
                    if other not in new:
                        new[r] = other
                        break
            if not new:
                break
            for i, r in enumerate(region):
                region[i] = new.get(r, r)
        size = collections.Counter(r for r in region if r)
        ids = {r: k + 1 for k, r in enumerate(sorted(size, key=lambda r: (-size[r], r)))}
        ids[0] = 0
        self.region = [ids[r] for r in region]
        self.regions = len(size)

    def connect(self):
        """The connection points between regions: self.conns [(x, y, regionA, regionB, node)] and self.walk, the
        walking yards between every two of them (a flat list, row by row)."""
        meet = collections.defaultdict(list)
        for a, b in self.edges:
            ra, rb = self.region[a], self.region[b]
            if ra != rb:
                key = (min(ra, rb), max(ra, rb))
                meet[key].append(((self.x[a] + self.x[b]) / 2, (self.y[a] + self.y[b]) / 2, a if ra < rb else b))
        conns = []
        for (ra, rb), pts in sorted(meet.items()):
            node_at = {(p[0], p[1]): p[2] for p in pts}
            groups = sorted(passes._groups([(p[0], p[1]) for p in pts], CONN_GAP), key=len, reverse=True)
            kept = []
            for g in groups:
                kept += _sample(g, CONN_SPACING)
            for x, y in kept[:MAX_PER_PAIR]:
                conns.append((x, y, ra, rb, node_at[(x, y)]))
        self.conns = conns
        walk = []
        for x, y, _, _, node in conns:
            geo = _dijkstra(self.adj, node)
            walk.append([geo.get(o[4], math.inf) for o in conns])
        self.walk = walk

    def grid(self):
        """(x0, y0, width, height, cells): the region of each CELL-yard cell from (x0, y0) (cell numbers, x rows of
        `width` cells along y), 0 where there's no ground; the highest node's region in each cell."""
        top = {}
        for k, c in enumerate(self.cell):
            if self.region[k] and (c not in top or self.z[k] > self.z[top[c]]):
                top[c] = k
        val = {c: self.region[k] for c, k in top.items()}
        for _ in range(FILL_CELLS):
            add = {}
            for (cx, cy) in val:
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    o = (cx + dx, cy + dy)
                    if o not in val and o not in add:
                        add[o] = val[(cx, cy)]
            val.update(add)
        xs, ys = [c[0] for c in top], [c[1] for c in top]
        x0, x1, y0, y1 = min(xs), max(xs), min(ys), max(ys)
        w, h = y1 - y0 + 1, x1 - x0 + 1
        cells = [val.get((x0 + i, y0 + j), 0) for i in range(h) for j in range(w)]
        return x0, y0, w, h, cells


def _sample(group, spacing):
    mx, my = sum(p[0] for p in group) / len(group), sum(p[1] for p in group) / len(group)
    kept = [min(group, key=lambda p: (p[0] - mx) ** 2 + (p[1] - my) ** 2)]
    while True:
        far = max(group, key=lambda p: min(math.dist(p, k) for k in kept))
        if min(math.dist(far, k) for k in kept) <= spacing:
            break
        kept.append(far)
    return kept


def zones_of(c, wanted=None):
    """{zone: Zone} for the continent's zones (those in `wanted`, or all), regions and connections worked out."""
    polys, links = collections.defaultdict(list), collections.defaultdict(list)
    for i, z in enumerate(c.zone):
        if z and (wanted is None or z in wanted):
            polys[z].append(i)
    for a, b, _, _ in c.links:
        z = c.zone[a]
        if z == c.zone[b] and z in polys:
            links[z].append((a, b))
    out = {}
    for z in sorted(polys):
        zone = Zone(c, z, polys[z], links[z])
        zone.grow()
        zone.connect()
        out[z] = zone
    return out


def _b64(n, width):
    return "".join(luawrite.ALPHABET[(n >> (6 * (width - 1 - k))) & 63] for k in range(width))


def record(zone):
    """A zone's data for the addon (docs/DATA.md, Misc `regions`): [zone, x0, y0, width, height, cells, connections,
    walks, heights]."""
    x0, y0, w, h, cells = zone.grid()
    runs = []
    for i in range(h):
        row = cells[i * w:(i + 1) * w]
        j = 0
        while j < w:
            k = j
            while k + 1 < w and row[k + 1] == row[j] and k + 1 - j < 64:
                k += 1
            runs.append(_b64(row[j], 2) + _b64(k - j, 1))
            j = k + 1
    conns = "".join(luawrite.pack_coord(x) + luawrite.pack_coord(y) + _b64(ra, 2) + _b64(rb, 2)
                    for x, y, ra, rb, _ in zone.conns)
    walk = []
    for i in range(len(zone.conns)):
        for j in range(i + 1, len(zone.conns)):
            d = zone.walk[i][j]
            walk.append(_b64(NO_WAY if d == math.inf else min(NO_WAY - 1, round(d / WALK_UNIT)), 2))
    total, high = collections.Counter(), collections.Counter()
    for k, r in enumerate(zone.region):
        total[r] += zone.count[k]
        high[r] += zone.z[k] * zone.count[k]
    heights = "".join(luawrite.pack_coord(high[r] / total[r]) for r in range(1, zone.regions + 1))
    return [zone.zone, x0, y0, w, h, "".join(runs), conns, "".join(walk), heights]


def regions(mmaps, mid, report=None, cache=None, doors=(), wanted=None):
    """[record] for the zones of continent `mid` given regions (ZONES, or `wanted`; "all" for every zone). With
    `cache` (a folder), kept there until this file, tools/passes.py, the terrain zones, the tiles or the doors
    change."""
    wanted = wanted if wanted is not None else ZONES.get(mid, ())
    if wanted == "all" or wanted:
        files = sorted(glob.glob(os.path.join(mmaps, "%03d*.mmtile" % mid)))
        stamp = [os.path.getmtime(__file__), os.path.getmtime(passes.__file__),
                 os.path.getmtime(areas.CACHE) if os.path.exists(areas.CACHE) else 0, len(files),
                 max((os.path.getmtime(f) for f in files), default=0), [list(d) for d in doors],
                 wanted if wanted == "all" else sorted(wanted)]
        path = cache and os.path.join(cache, "regions_%03d.json" % mid)
        kept = json.load(open(path, encoding="utf8")) if path and os.path.exists(path) else None
        if kept and kept["stamp"] == json.loads(json.dumps(stamp)):
            out, note = kept["regions"], kept["note"]
        else:
            t = time.time()
            c = passes.Continent(mmaps, mid, doors)
            c.absorb_enclaves()
            zones = zones_of(c, None if wanted == "all" else set(wanted))
            out = [record(z) for z in zones.values()]
            note = "%d regions, %d connections, %.0f s" % (
                sum(z.regions for z in zones.values()), sum(len(z.conns) for z in zones.values()), time.time() - t)
            if path:
                os.makedirs(cache, exist_ok=True)
                json.dump({"stamp": stamp, "regions": out, "note": note}, open(path, "w", encoding="utf8"))
        if report is not None:
            report.append("zone regions on map %d: %d zones, %d KB (%s)" % (
                mid, len(out), sum(len(r[5]) + len(r[6]) + len(r[7]) + len(r[8]) for r in out) // 1024, note))
    else:
        out = []
    return out


if __name__ == "__main__":
    paths.need("AC_MMAPS")
    mid = int(sys.argv[1])
    wanted = "all" if sys.argv[2:] == ["all"] else {int(z) for z in sys.argv[2:]}
    t = time.time()
    c = passes.Continent(paths.AC_MMAPS, mid)
    c.absorb_enclaves()
    print("navmesh %.1f s" % (time.time() - t))
    t = time.time()
    size = 0
    for z, zone in zones_of(c, None if wanted == "all" else wanted).items():
        rec = record(zone)
        size += sum(len(v) for v in rec[5:])
        print("zone %d: %d nodes, %d regions, %d connections, %d bytes" % (
            z, len(zone.count), zone.regions, len(zone.conns), sum(len(v) for v in rec[5:])))
    print("%.1f s, %d KB" % (time.time() - t, size // 1024))
