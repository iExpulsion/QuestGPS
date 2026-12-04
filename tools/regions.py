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

    py -I -X utf8 tools/regions.py <map> [zone ...]    prints each zone's regions, connections and data size,
                                                       working the named zones out again
"""
import collections, concurrent.futures, glob, heapq, json, math, os, sys, time

import numpy

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import areas, luawrite, passes, paths

CELL = 30.0
# Cells holding more than one region's ground are split in SUB x SUB sub-cells (passes.COVER yards), each the
# region of its highest polygon
SUB = round(CELL / passes.COVER)
# A sub-cell is packed only when its ground is this many yards above or below its cell's top
SPLIT_RISE = 8.0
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
# Raise when regions are worked out differently, so every zone's cached regions are made again (the numbers above
# count by themselves)
REGIONS_VERSION = 10
# A walk node sits where its ground has the most room from walls at its height (within CLEAR_HEIGHT yards), counted
# up to CLEAR_CAP yards; each yard further from the node's middle costs CLEAR_TIE yards of room, so open ground keeps
# its node near the middle. Felwood: nodes within 3 yd of a wall 3,879 -> 1,594 of 6,635; a cap of 8 gained little
# more and moved nodes twice as far, off single tree trunks
CLEAR_CAP, CLEAR_HEIGHT, CLEAR_TIE = 5.0, 2.5, 0.15
# Ground this many yards under a cell's top is a layer of its own (a cave floor, a road under a bridge)
BELOW_GAP = 8.0
# A spawn stands on a lower layer only within this many yards of its height
LOW_NEAR = 10.0
# A spawn with no ground at its height in its own cell stands on that of the cells around within this many yards
# (floors_around)
FLOOR_AROUND = 35.0
# A piece of the continent's ground with fewer polygons than this, apart from a zone's main piece, is ground no one
# walks to (a mesa top); a bigger one is an island reached by boat or flight
CUT_OFF_SIZE = 3000
# Continents given regions: everywhere one walks (Outland and Northrend too, until the character can fly there)
MAPS = (0, 1, 530, 571)
# Cells out from the ground an empty cell takes a neighbor's region (polygons wider than a cell leave gaps)
FILL_CELLS = 3
# Cities built as one big model whose walk nodes carry the room they're in (vmaps.Rooms: the subzone the game names
# there, and whether it's indoors), so the addon tells their stacked floors apart by GetSubZoneText and IsIndoors:
# Undercity under the ruins and the Exodar's halls under Azuremyst's ground read the ground above them otherwise.
# Their cached records keep each node's height ("node_z") for it.
ROOM_ZONES = {
    1497: "Undercity", 3557: "The Exodar", 3487: "Silvermoon City", 1537: "Ironforge", 1519: "Stormwind City",
    1637: "Orgrimmar", 1638: "Thunder Bluff", 1657: "Darnassus", 3703: "Shattrath City", 4395: "Dalaran",
}
# Raise when ROOM_ZONES' nodes are worked out differently, so only their cached records are made again
CITY_VERSION = 2
# In ROOM_ZONES, polygons of one cell at about the same height are one node only when a walk over the cells around
# joins them within NEAR_FACTOR times the straight line plus NEAR_SLACK yards
NEAR_FACTOR, NEAR_SLACK = 1.5, 10.0


def _dijkstra(adj, src, limit=math.inf, targets=None):
    """Walking distances from node `src` over `adj`, up to `limit` yards; with `targets`, stopping once all are
    reached."""
    dist = {src: 0.0}
    heap = [(0.0, src)]
    left = set(targets) - {src} if targets is not None else None
    while heap and left != set():
        d, u = heapq.heappop(heap)
        if left is not None:
            left.discard(u)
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

    def __init__(self, c, zone, polys, links, pieces=None, piece_size=None, walls=None):
        self.piece_size = piece_size or {}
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
        self.polys = polys
        pairs = [(pos[a], pos[b]) for a, b, *_ in links]
        self.portals = [(pos[a], pos[b], x, y) for a, b, x, y in links]
        for a, b in pairs:
            if cells[a] == cells[b]:
                union(a, b)
        # polygons of one cell at about the same height are one stretch of ground, joined or not inside the cell; with
        # `walls` (a city's), only where a short walk joins them (near_walk): Undercity's corridors either side of a
        # wall, made one node, linked the walk through it, and a sunken bit of canal floor no one reaches put the
        # node's place in the canal
        by_cell = collections.defaultdict(list)
        for k, p in enumerate(polys):
            by_cell[cells[k]].append((c.z[p], k))
        step = collections.defaultdict(list)
        for a, b, x, y in self.portals if walls else ():
            w = math.hypot(c.x[polys[a]] - x, c.y[polys[a]] - y) + math.hypot(x - c.x[polys[b]], y - c.y[polys[b]])
            step[a].append((b, w))
            step[b].append((a, w))
        for (ci, cj), members in by_cell.items():
            members.sort()
            for (za, a), (zb, b) in zip(members, members[1:]):
                if zb - za < LAYER_GAP and (walls is None or find(a) == find(b) or self._near_walk(
                        c, polys, cells, step, a, b)):
                    union(a, b)
        node_of = {}
        sx, sy, sz, cnt, cell = [], [], [], [], []
        self.node, self.piece = [], []
        for k, p in enumerate(polys):
            r = find(k)
            n = node_of.get(r)
            if n is None:
                n = node_of[r] = len(cnt)
                sx.append(0.0); sy.append(0.0); sz.append(0.0); cnt.append(0); cell.append(cells[k])
                # the continent's piece of ground the node is on (pieces), its first polygon's
                self.piece.append(pieces[p] if pieces else 0)
            sx[n] += c.x[p]; sy[n] += c.y[p]; sz[n] += c.z[p]; cnt[n] += 1
            self.node.append(n)
        # each polygon's height and the sub-cells it covers (its middle's when it covers none), for the sub-cells
        self.poly_z = [c.z[p] for p in polys]
        self.poly_cover = [c.cover[p] or (math.floor(c.x[p] / passes.COVER), math.floor(c.y[p] / passes.COVER))
                           for p in polys]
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

    @staticmethod
    def _near_walk(c, polys, cells, step, a, b):
        """Whether polygons a and b are joined by a walk over the polygons of their cell and the cells around it no
        longer than NEAR_FACTOR times the straight line plus NEAR_SLACK yards."""
        limit = NEAR_FACTOR * math.hypot(c.x[polys[a]] - c.x[polys[b]], c.y[polys[a]] - c.y[polys[b]]) + NEAR_SLACK
        ci, cj = cells[a]
        dist, heap = {a: 0.0}, [(0.0, a)]
        while heap:
            d, u = heapq.heappop(heap)
            if u == b:
                return True
            if d <= dist[u]:
                for v, w in step[u]:
                    nd = d + w
                    if nd <= limit and nd < dist.get(v, math.inf) and abs(cells[v][0] - ci) <= 1 \
                            and abs(cells[v][1] - cj) <= 1:
                        dist[v] = nd
                        heapq.heappush(heap, (nd, v))
        return False

    def place(self, c, walls):
        """Where each node is drawn and followed in the addon (self.px, self.py): the spot of its ground with the most
        room from walls (up to CLEAR_CAP yards), so paths run down the middle of a ramp or a pass rather than along
        its rim; on open ground, the spot nearest its middle. The spots tried are its polygons' middles and the
        middles of the edges joining them (in a strip of ground, those run down its middle)."""
        self.px, self.py = list(self.x), list(self.y)
        by_cell = collections.defaultdict(list)
        for k, node in enumerate(self.node):
            p = self.polys[k]
            by_cell[self.cell[node]].append((node, c.x[p], c.y[p], c.z[p]))
        for a, b, x, y in self.portals:
            node = self.node[a]
            ci, cj = self.cell[node]
            if node == self.node[b] and int(x // CELL) == ci and int(y // CELL) == cj:
                by_cell[(ci, cj)].append((node, x, y, (c.z[self.polys[a]] + c.z[self.polys[b]]) / 2))
        for (ci, cj), spots in by_cell.items():
            near = walls.around(ci, cj)
            # the node's middle too, when its own ground reaches it: no wall between it and its nearest polygon's
            nearest = {}
            for s in spots:
                d = math.hypot(s[1] - self.x[s[0]], s[2] - self.y[s[0]])
                if s[0] not in nearest or d < nearest[s[0]][0]:
                    nearest[s[0]] = (d, s)
            for node, (_, s) in nearest.items():
                if not walls.crosses(near, s[1], s[2], self.x[node], self.y[node], self.z[node]):
                    spots.append((node, self.x[node], self.y[node], self.z[node]))
            arr = numpy.array([s[1:] for s in spots], dtype=numpy.float64)
            owner = numpy.array([s[0] for s in spots])
            clear = walls.clearance(near, arr[:, 0], arr[:, 1], arr[:, 2])
            mx = numpy.array([self.x[o] for o in owner])
            my = numpy.array([self.y[o] for o in owner])
            score = clear - CLEAR_TIE * numpy.hypot(arr[:, 0] - mx, arr[:, 1] - my)
            for node in set(owner.tolist()):
                mine = numpy.nonzero(owner == node)[0]
                best = mine[numpy.argmax(score[mine])]
                self.px[node], self.py[node] = float(arr[best, 0]), float(arr[best, 1])

    def bends(self, c, walls):
        """For links whose straight line between their nodes' places (place()) crosses a wall (a city's corridors are
        narrower than a cell), the corners to walk by (self.via, {(a, b): [(x, y), ...]} from node a to b, a < b):
        the way over the two nodes' polygons through the middles of the edges they share, from the polygon nearest
        a's place to the one nearest b's, kept only where a straight line on would cross a wall. The way may cross
        the ground of the cells around the two nodes, since a node's ground can be joined through a neighbor's
        (Zone._near_walk)."""
        self.via = {}
        polys_of = collections.defaultdict(list)
        for k, node in enumerate(self.node):
            polys_of[node].append(k)
        poly_cell = [self.cell[node] for node in self.node]
        steps = collections.defaultdict(list)
        for pa, pb, x, y in self.portals:
            steps[pa].append((pb, x, y))
            steps[pb].append((pa, x, y))
        for a, b in self.edges:
            ci, cj = self.cell[a]
            near = walls.around(ci, cj)
            z = (self.z[a] + self.z[b]) / 2
            ax, ay, bx, by = self.px[a], self.py[a], self.px[b], self.py[b]
            if walls.crosses(near, ax, ay, bx, by, z):
                ends = (self.cell[a], self.cell[b])
                start = min(polys_of[a], key=lambda k: (c.x[self.polys[k]] - ax) ** 2 + (c.y[self.polys[k]] - ay) ** 2)
                goal = min(polys_of[b], key=lambda k: (c.x[self.polys[k]] - bx) ** 2 + (c.y[self.polys[k]] - by) ** 2)
                # the cheapest way over the polygons, through the shared edges' middles
                best = {start: (0.0, None, ax, ay)}
                heap = [(0.0, start)]
                while heap:
                    d, k = heapq.heappop(heap)
                    if k == goal:
                        heap = []
                    elif d <= best[k][0]:
                        px, py = best[k][2], best[k][3]
                        for m, x, y in steps[k]:
                            nd = d + math.hypot(x - px, y - py)
                            if nd < best.get(m, (math.inf,))[0] and any(
                                    abs(poly_cell[m][0] - e[0]) <= 1 and abs(poly_cell[m][1] - e[1]) <= 1
                                    for e in ends):
                                best[m] = (nd, k, x, y)
                                heapq.heappush(heap, (nd, m))
                pts = []
                k = goal if goal in best else None
                while k is not None and best[k][1] is not None:
                    pts.append((best[k][2], best[k][3]))
                    k = best[k][1]
                pts.reverse()
                line = [(ax, ay)] + pts + [(bx, by)]
                near = numpy.union1d(near, walls.around(*self.cell[b]))
                # from each kept point, on to the farthest the straight line reaches without crossing a wall
                kept, i = [], 0
                while i < len(line) - 1:
                    j = len(line) - 1
                    while j > i + 1 and walls.crosses(near, line[i][0], line[i][1], line[j][0], line[j][1], z):
                        j -= 1
                    if j < len(line) - 1:
                        kept.append(line[j])
                    i = j
                if kept:
                    self.via[(a, b)] = kept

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
        # only between connections of one region: the addon searches over these
        near = collections.defaultdict(set)
        for own in self.region_conns():
            for i in own:
                near[i].update(own)
        walk = []
        for i, (x, y, _, _, node) in enumerate(conns):
            want = {conns[j][4]: j for j in near[i] if j != i}
            geo = _dijkstra(self.adj, node, targets=set(want))
            walk.append({j: geo[n] for n, j in want.items() if n in geo})
        self.walk = walk

    def region_conns(self):
        """Each region's connections (indexes into self.conns, ascending), regions in order from 1."""
        own = [[] for _ in range(self.regions)]
        for i, c in enumerate(self.conns):
            own[c[2] - 1].append(i)
            own[c[3] - 1].append(i)
        return own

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


def _prepare(c, wanted=None):
    """What working out the continent's zones (those in `wanted`, or all) shares: each zone's polygons and links, the
    continent's connected pieces of ground (across zones, for telling ground no one reaches) and its walls."""
    polys, links = collections.defaultdict(list), collections.defaultdict(list)
    for i, z in enumerate(c.zone):
        if z and (wanted is None or z in wanted):
            polys[z].append(i)
    for link in c.links:
        z = c.zone[link[0]]
        if z == c.zone[link[1]] and z in polys:
            links[z].append(link)
    pieces, piece_size = c.pieces() if polys else (None, None)
    walls = Walls(c) if polys else None
    return polys, links, pieces, piece_size, walls


def _zone(c, z, shared):
    polys, links, pieces, piece_size, walls = shared
    zone = Zone(c, z, polys[z], links[z], pieces, piece_size, walls if z in ROOM_ZONES else None)
    zone.grow()
    zone.connect()
    zone.place(c, walls)
    if z in ROOM_ZONES:
        zone.bends(c, walls)
    return zone


def zones_of(c, wanted=None):
    """{zone: Zone} for the continent's zones (those in `wanted`, or all), regions and connections worked out."""
    shared = _prepare(c, wanted)
    return {z: _zone(c, z, shared) for z in sorted(shared[0])}


# Zones are worked out in this many processes at once (QGPS_REGION_WORKERS), each with its own copy of the
# continent's navmesh: about 1.6 GB each (2.3 at its peak, Kalimdor)
WORKERS = int(os.environ.get("QGPS_REGION_WORKERS", "4"))
_worker = {}


def _start(mmaps, mid, doors, cache):
    c = passes.load(mmaps, mid, doors, cache)
    _worker["c"], _worker["shared"] = c, _prepare(c)


def _work(z):
    return z, raw(_zone(_worker["c"], z, _worker["shared"]))


class Walls:
    """The continent's walls (passes.Continent.walls) cut into pieces no longer than PIECE yards and sorted by the
    CELL their middle is in, for looking up the walls around a cell."""

    PIECE = 15.0

    def __init__(self, c):
        w = numpy.frombuffer(c.walls, dtype=numpy.float32).reshape(-1, passes.WALL).astype(numpy.float64)
        length = numpy.hypot(w[:, 2] - w[:, 0], w[:, 3] - w[:, 1])
        parts = numpy.maximum(1, numpy.ceil(length / self.PIECE)).astype(numpy.int64)
        row = numpy.repeat(numpy.arange(len(w)), parts)
        first = numpy.repeat(numpy.cumsum(parts) - parts, parts)
        k = numpy.arange(len(row)) - first
        t0, t1 = k / parts[row], (k + 1) / parts[row]
        ax, ay, bx, by = w[row, 0], w[row, 1], w[row, 2], w[row, 3]
        self.ax, self.ay = ax + (bx - ax) * t0, ay + (by - ay) * t0
        self.bx, self.by = ax + (bx - ax) * t1, ay + (by - ay) * t1
        self.z, self.rise = w[row, 4], w[row, 5]
        ci = numpy.floor((self.ax + self.bx) / 2 / CELL).astype(numpy.int64)
        cj = numpy.floor((self.ay + self.by) / 2 / CELL).astype(numpy.int64)
        self.key = (ci << 32) + (cj & 0xFFFFFFFF)
        order = numpy.argsort(self.key, kind="stable")
        for name in ("ax", "ay", "bx", "by", "z", "rise", "key"):
            setattr(self, name, getattr(self, name)[order])

    def around(self, i, j):
        """Indices of the wall pieces whose middle is in cell (i, j) or one of its eight neighbors."""
        out = []
        for di in (-1, 0, 1):
            for dj in (-1, 0, 1):
                key = ((i + di) << 32) + ((j + dj) & 0xFFFFFFFF)
                lo, hi = numpy.searchsorted(self.key, [key, key + 1])
                if hi > lo:
                    out.append(numpy.arange(lo, hi))
        return numpy.concatenate(out) if out else numpy.zeros(0, dtype=numpy.int64)

    def crosses(self, idx, x1, y1, x2, y2, z):
        """Whether the line from (x1, y1) to (x2, y2) at height z crosses any of the wall pieces `idx` there."""
        idx = idx[numpy.abs(self.z[idx] - z) <= CLEAR_HEIGHT + self.rise[idx]]
        ax, ay, bx, by = self.ax[idx], self.ay[idx], self.bx[idx], self.by[idx]
        dx, dy = x2 - x1, y2 - y1
        ex, ey = bx - ax, by - ay
        den = dx * ey - dy * ex
        ok = numpy.abs(den) > 1e-9
        den = numpy.where(ok, den, 1.0)
        t = ((ax - x1) * ey - (ay - y1) * ex) / den
        u = ((ax - x1) * dy - (ay - y1) * dx) / den
        return bool(numpy.any(ok & (t >= 0) & (t <= 1) & (u >= 0) & (u <= 1)))

    def clearance(self, idx, px, py, pz):
        """Yards from each point (px, py at height pz, arrays) to the nearest of the wall pieces `idx` at its height
        (CLEAR_HEIGHT, as for walking there), at most CLEAR_CAP."""
        if not len(idx):
            return numpy.full(len(px), CLEAR_CAP)
        ax, ay, bx, by = self.ax[idx], self.ay[idx], self.bx[idx], self.by[idx]
        dx, dy = bx - ax, by - ay
        L2 = numpy.maximum(dx * dx + dy * dy, 1e-9)
        qx, qy = px[:, None] - ax, py[:, None] - ay
        t = numpy.clip((qx * dx + qy * dy) / L2, 0.0, 1.0)
        d = numpy.hypot(qx - t * dx, qy - t * dy)
        level = numpy.abs(self.z[idx] - pz[:, None]) <= CLEAR_HEIGHT + self.rise[idx]
        d = numpy.where(level, d, CLEAR_CAP)
        return numpy.minimum(d.min(axis=1), CLEAR_CAP)


def _b64(n, width):
    return "".join(luawrite.ALPHABET[(n >> (6 * (width - 1 - k))) & 63] for k in range(width))


def raw(zone):
    """A zone's worked-out regions before packing, what the cache keeps (so a change of packing needs no new
    search): {zone, grid: [x0, y0, width, height], cells, conns: [[x, y, regionA, regionB]], walks (each region's
    connection pairs in order, yards or None for no way), heights}."""
    x0, y0, w, h, cells = zone.grid()
    walks = []
    for own in zone.region_conns():
        for a, i in enumerate(own):
            for j in own[a + 1:]:
                d = zone.walk[i].get(j, math.inf)
                walks.append(None if d == math.inf else round(d, 1))
    total, high = collections.Counter(), collections.Counter()
    for k, r in enumerate(zone.region):
        total[r] += zone.count[k]
        high[r] += zone.z[k] * zone.count[k]
    # the ground under each cell's top, where it's another region (a cave under the hills, a road under a bridge)
    top = {}
    for k, c in enumerate(zone.cell):
        if zone.region[k] and (c not in top or zone.z[k] > zone.z[top[c]]):
            top[c] = k
    layers = []
    for k, c in enumerate(zone.cell):
        t = top.get(c)
        if zone.region[k] and t is not None and zone.z[t] - zone.z[k] > BELOW_GAP \
                and zone.region[k] != zone.region[t]:
            layers.append([c[0] - x0, c[1] - y0, round(zone.z[k], 1), zone.region[k], zone.count[k],
                           round(zone.z[t], 1)])
    # sub-cells: each the region of its highest polygon (the ground on top, as a cell's); kept for the cells where
    # they aren't all the cell's own (a cliff's top and foot, a ledge, a ramp), as [i, j, SUB * SUB regions, SUB * SUB
    # heights above the cell's top] by rows along x, region 0 where no polygon covers one (record() packs those
    # that matter)
    sub_top = {}
    for k, cover in enumerate(zone.poly_cover):
        region = zone.region[zone.node[k]]
        z = zone.poly_z[k]
        for a in range(0, len(cover), 2) if region else ():
            key = (cover[a], cover[a + 1])
            if key not in sub_top or z > sub_top[key][0]:
                sub_top[key] = (z, region)
    fine = []
    for c in sorted(top):
        i, j = c[0] - x0, c[1] - y0
        own = cells[i * w + j]
        tops = [sub_top.get((c[0] * SUB + a, c[1] * SUB + b)) for a in range(SUB) for b in range(SUB)]
        subs = [t[1] if t else 0 for t in tops]
        if any(s and s != own for s in subs):
            cell_z = zone.z[top[c]]
            fine.append([i, j] + subs + [round(t[0] - cell_z, 1) if t else 0.0 for t in tops])
    # ground no one walks to: regions wholly on small pieces of the continent's ground other than the zone's main one
    # (a mesa top, a ledge); an island the zone is on (Teldrassil) is its main piece
    weight = collections.Counter()
    for k, r in enumerate(zone.region):
        if r:
            weight[zone.piece[k]] += zone.count[k]
    main = weight.most_common(1)[0][0] if weight else None
    reached = set()
    for k, r in enumerate(zone.region):
        if r and (zone.piece[k] == main or zone.piece_size.get(zone.piece[k], 0) >= CUT_OFF_SIZE):
            reached.add(r)
    cutoff = sorted(set(r for r in zone.region if r) - reached)
    # the walk graph, for the addon's paths: the nodes with a region, by cell (rows along x, then along y) and from
    # the top down, as [i, j, x, y, region] (x and y in yards from the cell's corner), and the links between them as
    # pairs of their places in that order, the first the earlier (links only join neighboring cells)
    order = sorted((k for k in range(len(zone.count)) if zone.region[k]),
                   key=lambda k: (zone.cell[k][0], zone.cell[k][1], -zone.z[k]))
    place = {k: n for n, k in enumerate(order)}
    px, py = getattr(zone, "px", zone.x), getattr(zone, "py", zone.y)
    nodes = [[zone.cell[k][0] - x0, zone.cell[k][1] - y0, round(px[k] - zone.cell[k][0] * CELL, 1),
              round(py[k] - zone.cell[k][1] * CELL, 1), zone.region[k]] for k in order]
    links = sorted((min(place[a], place[b]), max(place[a], place[b])) for a, b in zone.edges
                   if a in place and b in place)
    # links' corners (bends()), from the earlier node in that order to the later, as flat x, y lists
    vias = []
    for (a, b), pts in getattr(zone, "via", {}).items():
        if a in place and b in place:
            pts = pts if place[a] < place[b] else pts[::-1]
            vias.append([min(place[a], place[b]), max(place[a], place[b]),
                         [round(v, 1) for p in pts for v in p]])
    vias.sort()
    out = {"zone": zone.zone, "grid": [x0, y0, w, h], "cells": cells,
           "conns": [[round(x, 1), round(y, 1), ra, rb] for x, y, ra, rb, _ in zone.conns], "walks": walks,
           "heights": [round(high[r] / total[r], 1) for r in range(1, zone.regions + 1)], "layers": layers,
           "cutoff": cutoff, "fine": fine, "nodes": nodes, "links": [list(link) for link in links],
           "node_z": [round(zone.z[k], 1) for k in order], "vias": vias}
    if zone.zone in ROOM_ZONES:
        out["city"] = _city_settings()
    return out


# Packing (docs/DATA.md): small numbers take one character of the spawn alphabet, below SMALL; "+" and one more
# character the next 64; "/" and two more anything above
SMALL = 62
# Connections sit at (x0, y0) of their grid plus this many yards a unit, two characters each way
CONN_UNIT = 4
# Walks are the straight line between their connections plus this many yards a unit
EXCESS_UNIT = 8
# Heights are kept in units of HEIGHT_UNIT yards above HEIGHT_FLOOR, two characters each
HEIGHT_UNIT, HEIGHT_FLOOR = 2, -2000
# Ends a row of cells early: the rest of the row has no ground
ROW_END = "."


def _num(n):
    assert 0 <= n < SMALL + 64 + 4096, n
    return (luawrite.ALPHABET[n] if n < SMALL else
            "+" + luawrite.ALPHABET[n - SMALL] if n < SMALL + 64 else "/" + _b64(n - SMALL - 64, 2))


def _fixed(v, width):
    assert 0 <= v < 64 ** width, v
    return _b64(v, width)


def conn_points(r):
    """The connections' points as the addon reads them back (grid-relative, CONN_UNIT yards)."""
    x0, y0 = r["grid"][0] * CELL, r["grid"][1] * CELL
    return [(x0 + round((x - x0) / CONN_UNIT) * CONN_UNIT, y0 + round((y - y0) / CONN_UNIT) * CONN_UNIT)
            for x, y, _, _ in r["conns"]]


def _row_runs(row):
    """A row's runs [(region, length)], without the empty run at its end."""
    end = len(row)
    while end and row[end - 1] == 0:
        end -= 1
    out, j = [], 0
    while j < end:
        k = j
        while k + 1 < end and row[k + 1] == row[j]:
            k += 1
        out.append((row[j], k - j + 1))
        j = k + 1
    return out


def renumber(r):
    """raw() with regions numbered by how many runs of cells they have, most first, so the most runs take a
    one-character number; connections and their walks follow."""
    x0, y0, w, h = r["grid"]
    count = collections.Counter(v for i in range(h) for v, _ in _row_runs(r["cells"][i * w:(i + 1) * w]) if v)
    regions_ = len(r["heights"])
    order = sorted(range(1, regions_ + 1), key=lambda v: (-count[v], v))
    new = {old: k + 1 for k, old in enumerate(order)}
    new[0] = 0
    walk_of, k = {}, 0
    own = [[] for _ in range(regions_)]
    for i, (_, _, ra, rb) in enumerate(r["conns"]):
        own[ra - 1].append(i)
        own[rb - 1].append(i)
    for mine in own:
        for a, i in enumerate(mine):
            for j in mine[a + 1:]:
                walk_of[(i, j)] = walk_of[(j, i)] = r["walks"][k]
                k += 1
    conns = sorted(((min(new[ra], new[rb]), max(new[ra], new[rb]), x, y, i) for i, (x, y, ra, rb) in
                    enumerate(r["conns"])))
    back = {n: c[4] for n, c in enumerate(conns)}
    own = [[] for _ in range(regions_)]
    for n, (ra, rb, _, _, _) in enumerate(conns):
        own[ra - 1].append(n)
        own[rb - 1].append(n)
    walks = [walk_of[(back[i], back[j])] for mine in own for a, i in enumerate(mine) for j in mine[a + 1:]]
    return {"zone": r["zone"], "grid": r["grid"], "cells": [new[v] for v in r["cells"]],
            "conns": [[x, y, ra, rb] for ra, rb, x, y, _ in conns], "walks": walks,
            "heights": [r["heights"][old - 1] for old in order],
            "layers": [[i, j, z, new[region], n, top] for i, j, z, region, n, top in r.get("layers", ())],
            "cutoff": sorted(new[region] for region in r.get("cutoff", ())),
            "fine": [[i, j] + [new[v] for v in rest[:SUB * SUB]] + rest[SUB * SUB:] for i, j, *rest in r.get("fine", ())],
            "nodes": [[i, j, x, y, new[region]] for i, j, x, y, region in r.get("nodes", ())],
            "links": r.get("links", []), "node_z": r.get("node_z"), "vias": r.get("vias", []),
            "indoor": r.get("indoor", [])}


def floors_around(r, spawns, points):
    """{(x, y): region} for the spawns under their cell's top with none of its ground at their height (and none in
    `points`, which below() found a layer for): the ground at their height nearest them in the cells around, within
    FLOOR_AROUND yards. The Secret Plans (179826) in the Slag Pit's upper mine, on a floor whose polygons all count
    for the next cell, read the gorge's ground 40 yards over them."""
    x0, y0, w, h = r["grid"]
    by_cell = collections.defaultdict(list)
    for (i, j, x, y, region), z in zip(r.get("nodes", ()), r.get("node_z") or ()):
        by_cell[(i, j)].append((z, region, (x0 + i) * CELL + x, (y0 + j) * CELL + y))
    fine = {(i, j): rest for i, j, *rest in r.get("fine", ())}
    found = {}
    for (i, j), own in by_cell.items() if spawns else ():
        top = max(n[0] for n in own)
        for x, y, z in spawns.get((x0 + i, y0 + j), ()):
            heights = [n[0] for n in own]
            rest = fine.get((i, j))
            if rest and len(rest) > SUB * SUB:
                a = min(SUB - 1, int((x - (x0 + i) * CELL) // (CELL / SUB)))
                b = min(SUB - 1, int((y - (y0 + j) * CELL) // (CELL / SUB)))
                heights.append(top + rest[SUB * SUB + a * SUB + b])
            if (x, y) not in points and top - z > LOW_NEAR and min(abs(v - z) for v in heights) >= LOW_NEAR:
                near = [(math.dist(n[2:], (x, y)), n[1]) for di in (-1, 0, 1) for dj in (-1, 0, 1)
                        for n in by_cell.get((i + di, j + dj), ()) if abs(n[0] - z) < LOW_NEAR]
                d, region = min(near, default=(math.inf, 0))
                if d < FLOOR_AROUND and region != r["cells"][i * w + j]:
                    found[(x, y)] = region
    return found


def below(r, spawns=()):
    """What lies under the tops of a zone's cells (raw()'s layers): {cell index: region} for every cell with a lower
    layer, the region of its biggest one (a cave floor; the addon reads it for the player while the game says
    they're indoors or shows a cave map); and {(x, y): region} for the spawns nearer one of their cell's lower layers
    than its top, or on a floor of the cells around (floors_around). `spawns`: {(cell x, cell y): [(x, y, z), ...]}
    in world cells, as spawn_cells() makes."""
    x0, y0, w, h = r["grid"]
    by_cell = collections.defaultdict(list)
    for i, j, z, region, n, top in r.get("layers", ()):
        by_cell[(i, j)].append((z, region, n, top))
    cells = {}
    for (i, j), layers in by_cell.items():
        cells[i * w + j] = max(layers, key=lambda layer: layer[2])[1]
    points = {}
    for (i, j), layers in by_cell.items():
        for x, y, z in spawns.get((x0 + i, y0 + j), ()) if spawns else ():
            z_, region, _, top = min(layers, key=lambda layer: abs(layer[0] - z))
            # standing on it: nearer it than the top, and close to its height (a placeholder height of 0 isn't)
            if abs(z - z_) < abs(z - top) and abs(z - z_) < LOW_NEAR:
                points[(int(round(x)), int(round(y)))] = region
    points.update(floors_around(r, spawns, points))
    return cells, points


def over_floors(zones, spots):
    """The names of the (name, x, y) spots standing in a cell of `zones` ({zone: raw()}) with walk nodes more than
    LOW_NEAR yards over each other, sorted."""
    cells = {(math.floor(x / CELL), math.floor(y / CELL)) for _, x, y in spots}
    low, high = {}, {}
    for r in zones.values():
        x0, y0 = r["grid"][:2]
        for (i, j, *_), z in zip(r.get("nodes", ()), r.get("node_z") or ()):
            cell = (x0 + i, y0 + j)
            if cell in cells:
                low[cell], high[cell] = min(z, low.get(cell, z)), max(z, high.get(cell, z))
    stacked = {cell for cell in low if high[cell] - low[cell] > LOW_NEAR}
    return sorted({name for name, x, y in spots if (math.floor(x / CELL), math.floor(y / CELL)) in stacked})


def spawn_cells(points):
    """(x, y, z) spawn points bucketed by world cell, for below(), at the whole yards the addon reads them at (a
    spawn at x 1919.9 is in the cell of 1920)."""
    out = collections.defaultdict(list)
    for x, y, z in points:
        x, y = int(round(x)), int(round(y))
        out[(math.floor(x / CELL), math.floor(y / CELL))].append((x, y, z))
    return out


def node_rooms(r, rooms):
    """The rooms of a zone's walk nodes (from renumber()), for the addon: (names, tags), `names` the rooms' names in
    order of first use and `tags` a packed number per node, its room's place in `names` (from 1, 0 for none) times
    two, plus one indoors. None when no node is in a named room or the nodes' heights aren't known. `rooms` is a
    vmaps.Rooms."""
    x0, y0 = r["grid"][0], r["grid"][1]
    heights = r.get("node_z")
    found = None
    if heights and len(heights) == len(r["nodes"]):
        names, tags = [], []
        for (i, j, x, y, _), z in zip(r["nodes"], heights):
            room = rooms.at((x0 + i) * CELL + x, (y0 + j) * CELL + y, z)
            place = 0
            if room:
                if room[0] not in names:
                    names.append(room[0])
                place = names.index(room[0]) + 1
            tags.append(_num(place * 2 + (1 if room and room[1] else 0)))
        found = (names, "".join(tags)) if names else None
    return found


def indoor_nodes(r, rooms):
    """The places in raw()'s node order of the walk nodes indoors (caves, mines and buildings, where the game's
    IsIndoors() is true), kept with the zone's cached record: a full continent takes about a minute."""
    x0, y0 = r["grid"][0], r["grid"][1]
    return [n for n, ((i, j, x, y, _), z) in enumerate(zip(r["nodes"], r["node_z"]))
            if rooms.indoors((x0 + i) * CELL + x, (y0 + j) * CELL + y, z)]


def pack_indoor(r):
    """indoor_nodes() packed: each run of them as the nodes outdoors since the last run and its length (packed
    numbers; a run past the biggest number goes on after a gap of 0)."""
    out, end, k = [], 0, 0
    inside = r.get("indoor", ())
    biggest = SMALL + 64 + 4095
    while k < len(inside):
        first = k
        while k + 1 < len(inside) and inside[k + 1] == inside[k] + 1 and k + 1 - first < biggest:
            k += 1
        gap = inside[first] - end
        while gap > biggest:
            out.append(_num(biggest) + _num(0))
            gap -= biggest
        out.append(_num(gap) + _num(k - first + 1))
        end = inside[k] + 1
        k += 1
    return "".join(out)


def record(r, spawns=(), served_points=(), rooms=None):
    """A zone's data for the addon (docs/DATA.md, Misc `regions`): [zone, x0, y0, width, height, cells, connections,
    walks, heights, cave cells, lower spawns, cut-off regions, split cells, walk layers, walk nodes], and for
    ROOM_ZONES with `rooms` (a vmaps.Rooms) room names and walk node rooms, elsewhere its indoor walk nodes
    (pack_indoor), from raw(); `spawns` as below() takes them, `served_points` the (x, y, z) spawns of NPCs players
    deal with, whose ground is never cut off."""
    r = renumber(r)
    x0, y0, w, h = r["grid"]
    cells = r["cells"]
    runs = []
    for i in range(h):
        row = _row_runs(cells[i * w:(i + 1) * w])
        for v, length in row:
            runs.append(_num(v) + _num(length - 1))
        if sum(length for _, length in row) < w:
            runs.append(ROW_END)
    points = conn_points(r)
    conns, prev = [], 0
    for (x, y), (_, _, ra, rb) in zip(points, r["conns"]):
        conns.append(_fixed(round((x - x0 * CELL) / CONN_UNIT), 2) + _fixed(round((y - y0 * CELL) / CONN_UNIT), 2)
                     + _num(ra - prev) + _num(rb - ra - 1))
        prev = ra
    own = [[] for _ in r["heights"]]
    for i, (_, _, ra, rb) in enumerate(r["conns"]):
        own[ra - 1].append(i)
        own[rb - 1].append(i)
    walks, k = [], 0
    for mine in own:
        for a, i in enumerate(mine):
            for j in mine[a + 1:]:
                d = r["walks"][k]
                k += 1
                if d is None:
                    walks.append("/")
                else:
                    excess = max(0, round((d - math.dist(points[i], points[j])) / EXCESS_UNIT))
                    walks.append(luawrite.ALPHABET[excess] if excess < SMALL else "+" + _fixed(excess, 2))
    heights = "".join(_fixed(round((z - HEIGHT_FLOOR) / HEIGHT_UNIT), 2) for z in r["heights"])
    cave_cells, low_spawns = below(r, spawns)
    caves_packed, last = [], 0
    biggest = SMALL + 64 + 4095
    for index in sorted(cave_cells):
        # a step past the biggest packed number goes in steps of region 0, which the addon passes over
        while index - last > biggest:
            caves_packed.append(_num(biggest) + _num(0))
            last += biggest
        caves_packed.append(_num(index - last) + _num(cave_cells[index]))
        last = index
    ox, oy = int(x0 * CELL), int(y0 * CELL)
    lows = "".join(_fixed(x - ox, 3) + _fixed(y - oy, 3) + _num(region)
                   for (x, y), region in sorted(low_spawns.items())
                   if 0 <= x - ox < 64 ** 3 and 0 <= y - oy < 64 ** 3)
    # ground where an NPC players deal with stands (a trainer, a vendor, a quest giver) is reached, whatever the
    # navmesh says: steps steeper than STEEP_DEG cut stairs and ramps (Orgrimmar's Cleft of Shadow)
    layered = collections.defaultdict(list)
    for i, j, z, region, _, top in r.get("layers", ()):
        layered[(i, j)].append((z, region, top))
    served = set()
    for x, y, z in served_points or ():
        i, j = math.floor(round(x) / CELL) - x0, math.floor(round(y) / CELL) - y0
        if 0 <= i < h and 0 <= j < w:
            region = cells[i * w + j]
            for z_, lower, top in layered.get((i, j), ()):
                region = lower if abs(z - z_) < abs(z - top) and abs(z - z_) < LOW_NEAR else region
            served.add(region)
    cutoff, last = [], 0
    for region in (c for c in r.get("cutoff", ()) if c not in served):
        cutoff.append(_num(region - last))
        last = region
    # split cells: each as its index counted on from the last one's, then its sub-cells' regions (0: the cell's own).
    # Only sub-cells SPLIT_RISE yards above or below the cell's top count: regions also meet on level ground, where
    # either side is as good
    fine_packed, last = [], 0
    for i, j, *rest in r.get("fine", ()):
        index = i * w + j
        own = cells[index]
        subs = [s if s != own and abs(dz) > SPLIT_RISE else 0
                for s, dz in zip(rest[:SUB * SUB], rest[SUB * SUB:] or [math.inf] * (SUB * SUB))]
        while any(subs) and index - last > biggest:
            fine_packed.append(_num(biggest) + _num(0) + _num(0) * (SUB * SUB))
            last += biggest
        # one other region (most): that region and which sub-cells are its, a bit each from the first; else 0 and
        # all the sub-cells' regions
        others = set(subs) - {0}
        one = others.pop() if len(others) == 1 else None
        if one:
            mask = sum(1 << k for k, s in enumerate(subs) if s)
            fine_packed.append(_num(index - last) + _num(one) + _fixed(mask, 2))
            last = index
        elif others:
            fine_packed.append(_num(index - last) + _num(0) + "".join(_num(s) for s in subs))
            last = index
    layers_packed, nodes_packed = walk_graph(r)
    out = [r["zone"], x0, y0, w, h, "".join(runs), "".join(conns), "".join(walks), heights, "".join(caves_packed),
           lows, "".join(cutoff), "".join(fine_packed), layers_packed, nodes_packed]
    city = r["zone"] in ROOM_ZONES
    found = node_rooms(r, rooms) if rooms and city else None
    vias, stands = pack_vias(r) if city else "", pack_spawn_nodes(r, spawns, low_spawns)
    indoor = "" if city else pack_indoor(r)
    if found or vias or stands or indoor:
        out += [found[0] if found else [], found[1] if found else "", vias, stands, indoor]
    return out


def pack_heights(r):
    """The heights of a zone's walk nodes (raw()) for the addon, in their order and HEIGHT_UNIT yards (Data/Heights.lua):
    each cell's top node counted on from the last cell's, as a packed number of twice the step (down: less one, of its
    size), and each node under it as the units it lies under the one before."""
    out, cell, top, last = [], None, 0, 0
    for (i, j, *_), z in zip(r["nodes"], r["node_z"]):
        h = round(z / HEIGHT_UNIT)
        if (i, j) != cell:
            step = h - top
            out.append(_num(2 * step if step >= 0 else -2 * step - 1))
            cell, top = (i, j), h
        else:
            out.append(_num(last - h))
        last = h
    return "".join(out)


def pack_vias(r):
    """A city's links' corners (raw()'s vias) packed: each link as its first node's place counted on from the last
    link's, its second's counted on from one past its first (packed numbers), how many corners (a packed number),
    then each corner's x and y in yards from the grid's corner, two characters each."""
    ox, oy = r["grid"][0] * CELL, r["grid"][1] * CELL
    out, last = [], 0
    for a, b, flat in r.get("vias", ()):
        pts = [(round(flat[k] - ox), round(flat[k + 1] - oy)) for k in range(0, len(flat), 2)]
        if all(0 <= x < 4096 and 0 <= y < 4096 for x, y in pts):
            out.append(_num(a - last) + _num(b - a - 1) + _num(len(pts)) + "".join(_fixed(x, 2) + _fixed(y, 2)
                                                                                  for x, y in pts))
            last = a
    return "".join(out)


def _pieces(count, links):
    """How many walk nodes are joined to each of `count` nodes by `links`, itself included."""
    parent = list(range(count))

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    for a, b in links:
        parent[find(a)] = find(b)
    size = collections.Counter(find(i) for i in range(count))
    return [size[find(i)] for i in range(count)]


def spawn_nodes(r, spawns, lows):
    """{(x, y): (walk node, the one the addon would take by region alone)} for the spawns standing on another node than
    that: the node of their cell nearest their height, or with none within LOW_NEAR yards of it, the nearest one that
    is in the cells around, within FLOOR_AROUND yards. Faranell stands on the Apothecarium's lower floor, 28 yards under
    its upper one, both one region. Not where fewer nodes are joined to the right one: no walk may lead there. `r` is
    renumber()'s, `lows` below()'s spawns."""
    x0, y0 = r["grid"][:2]
    nodes, heights = r.get("nodes") or (), r.get("node_z") or ()
    found = {}
    if spawns and heights:
        by_cell = collections.defaultdict(list)
        for n, (i, j, *_) in enumerate(nodes):
            by_cell[(i, j)].append(n)
        walker, joined = _Walker(r), _pieces(len(nodes), r.get("links", ()))

        def away(n, x, y):
            i, j, nx, ny, _ = nodes[n]
            return math.dist(((x0 + i) * CELL + nx, (y0 + j) * CELL + ny), (x, y))

        for (i, j), own in by_cell.items():
            for x, y, z in spawns.get((x0 + i, y0 + j), ()):
                region = lows.get((x, y)) or walker.region(x, y)
                around = [n for di in (-1, 0, 1) for dj in (-1, 0, 1) for n in by_cell.get((i + di, j + dj), ())]
                # as NS.Walk's NodeAt
                taken = next((n for n in own if nodes[n][4] == region), None)
                if taken is None:
                    taken = min((n for n in around if nodes[n][4] == region), key=lambda n: away(n, x, y),
                                default=own[0])
                right = min(own, key=lambda n: abs(heights[n] - z))
                if abs(heights[right] - z) >= LOW_NEAR:
                    right = min((n for n in around if abs(heights[n] - z) < LOW_NEAR and away(n, x, y) < FLOOR_AROUND),
                                key=lambda n: away(n, x, y), default=taken)
                if right != taken and abs(heights[right] - heights[taken]) > LAYER_GAP \
                        and joined[right] >= joined[taken]:
                    found[(x, y)] = (right, taken)
    return found


def pack_spawn_nodes(r, spawns, lows):
    """spawn_nodes() packed: each spawn's yards from the grid's corner (x, then y, three characters each), then, as a
    packed number, its node's place in the node's cell from the top times 9 plus which cell that is of the 3 x 3 around
    the spawn's (rows along x, 4 its own)."""
    x0, y0 = r["grid"][:2]
    nodes = r.get("nodes") or ()
    first = {}
    for n, (i, j, *_) in enumerate(nodes):
        first.setdefault((i, j), n)
    ox, oy = int(x0 * CELL), int(y0 * CELL)
    out = []
    for (x, y), (n, _) in sorted(spawn_nodes(r, spawns, lows).items()):
        i, j = nodes[n][:2]
        di, dj = i - (math.floor(x / CELL) - x0), j - (math.floor(y / CELL) - y0)
        if 0 <= x - ox < 64 ** 3 and 0 <= y - oy < 64 ** 3:
            out.append(_fixed(x - ox, 3) + _fixed(y - oy, 3) + _num((n - first[(i, j)]) * 9 + (di + 1) * 3 + dj + 1))
    return "".join(out)


# A node's place in its cell: one of NODE_STEPS x NODE_STEPS squares (one character)
NODE_STEPS = 8
# A node's links to its later neighbors, a bit each: the next cell along y, then the next row's cells at y - 1, y and
# y + 1; bit SAME_REGION says its region is the node before's
FORWARD = ((0, 1), (1, -1), (1, 0), (1, 1))
SAME_REGION = 16
# Nodes of one cell a link can reach (three characters of six); a cell's nodes past these get no links from before
MAX_LAYERS = 18


def walk_graph(r):
    """The walk graph packed (docs/DATA.md, `walk layers` and `walk nodes`): how many nodes each cell has, as runs per
    row like the cells, and each node in order: its place in the cell (NODE_STEPS), its links to later neighbors
    (FORWARD) with SAME_REGION, its region unless that's set, and, for each linked neighbor cell holding more than
    one node, which of them (a bit each, from the top)."""
    x0, y0, w, h = r["grid"]
    nodes = r.get("nodes", ())
    count = collections.Counter((i, j) for i, j, *_ in nodes)
    first = {}
    for n, (i, j, *_) in enumerate(nodes):
        first.setdefault((i, j), n)
    runs = []
    for i in range(h):
        row = _row_runs([count.get((i, j), 0) for j in range(w)])
        for v, length in row:
            runs.append(_num(v) + _num(length - 1))
        if sum(length for _, length in row) < w:
            runs.append(ROW_END)
    linked = collections.defaultdict(set)
    for a, b in r.get("links", ()):
        linked[a].add(b)
    out, prev = [], None
    step = CELL / NODE_STEPS
    for n, (i, j, x, y, region) in enumerate(nodes):
        mask, extra = 0, []
        for d, (di, dj) in enumerate(FORWARD):
            cell = (i + di, j + dj)
            k = count.get(cell, 0)
            # one character holds six layers (Felwood's deepest cell has six); a cell of more (a city's, its ground
            # split at walls: Undercity's hold up to 13) takes one more character for each six more, up to MAX_LAYERS
            layers = sum(1 << m for m in range(min(k, MAX_LAYERS)) if first[cell] + m in linked[n]) if k else 0
            if layers:
                mask |= 1 << d
                if k > 1:
                    extra.append(_fixed(layers, (min(k, MAX_LAYERS) + 5) // 6))
        sx = min(NODE_STEPS - 1, max(0, int(x / step)))
        sy = min(NODE_STEPS - 1, max(0, int(y / step)))
        same = region == prev
        out.append(luawrite.ALPHABET[sx * NODE_STEPS + sy] + luawrite.ALPHABET[mask | (SAME_REGION if same else 0)]
                   + ("" if same else _num(region)) + "".join(extra))
        prev = region
    return "".join(runs), "".join(out)


class _Walker:
    """A zone's ways on foot as the addon finds them from its packed record (NS.Regions' Spread and Reach): the
    connections' points and walks as read back, so legs worked out here are the ones the addon would work out."""

    def __init__(self, r):
        r = renumber(r)
        self.x0, self.y0, self.w, self.h = r["grid"]
        self.cells = r["cells"]
        own = self.cells
        self.fine = {}
        for i, j, *rest in r.get("fine", ()):
            subs = [s if s != own[i * self.w + j] and abs(dz) > SPLIT_RISE else 0
                    for s, dz in zip(rest[:SUB * SUB], rest[SUB * SUB:] or [math.inf] * (SUB * SUB))]
            if any(subs):
                self.fine[(i, j)] = subs
        self.points = conn_points(r)
        self.own = collections.defaultdict(list)
        for i, (_, _, ra, rb) in enumerate(r["conns"]):
            self.own[ra].append(i)
            self.own[rb].append(i)
        self.adj = collections.defaultdict(list)
        k = 0
        for region in range(1, len(r["heights"]) + 1):
            mine = self.own.get(region, [])
            for a, i in enumerate(mine):
                for j in mine[a + 1:]:
                    d = r["walks"][k]
                    k += 1
                    if d is not None:
                        straight = math.dist(self.points[i], self.points[j])
                        walk = straight + max(0, round((d - straight) / EXCESS_UNIT)) * EXCESS_UNIT
                        self.adj[i].append((j, walk))
                        self.adj[j].append((i, walk))

    def region(self, x, y):
        i, j = math.floor(x / CELL) - self.x0, math.floor(y / CELL) - self.y0
        own = self.cells[i * self.w + j] if 0 <= i < self.h and 0 <= j < self.w else 0
        subs = self.fine.get((i, j))
        sub = subs and subs[min(SUB - 1, int((x / CELL - math.floor(x / CELL)) * SUB)) * SUB
                            + min(SUB - 1, int((y / CELL - math.floor(y / CELL)) * SUB))]
        return sub or own

    def spread(self, x, y):
        """The region at (x, y) and the walking yards from there to every connection."""
        ra = self.region(x, y)
        dist, heap = {}, []
        for i in self.own.get(ra, ()) if ra else ():
            dist[i] = math.dist((x, y), self.points[i])
            heap.append((dist[i], i))
        heapq.heapify(heap)
        while heap:
            d, u = heapq.heappop(heap)
            if d <= dist[u]:
                for v, w in self.adj[u]:
                    if d + w < dist.get(v, math.inf):
                        dist[v] = d + w
                        heapq.heappush(heap, (d + w, v))
        return ra, dist

    def reach(self, ra, dist, ax, ay, bx, by):
        """The walk from spread()'s point to (bx, by): the straight line where there's no way or no ground."""
        rb = self.region(bx, by)
        best = math.inf
        if ra and rb and ra == rb:
            best = math.dist((ax, ay), (bx, by))
        elif ra and rb:
            best = min((dist.get(j, math.inf) + math.dist(self.points[j], (bx, by)) for j in self.own.get(rb, ())),
                       default=math.inf)
        return best if best < math.inf else math.dist((ax, ay), (bx, by))


def pass_legs(zones, pass_list):
    """Adds to each pass of `pass_list` ([zoneA, zoneB, x, y, name], NS.Data.passes' order) its walks on foot to the
    passes bordering each of its two zones, through that zone ({zone: raw()}): two lists, each in the order those
    passes come in the list, whole yards."""
    by_zone = collections.defaultdict(list)
    for i, p in enumerate(pass_list):
        by_zone[p[0]].append(i)
        by_zone[p[1]].append(i)
    walkers = {}
    for p in pass_list:
        legs = []
        for zone in p[:2]:
            r = zones.get(zone)
            if r and zone not in walkers:
                walkers[zone] = _Walker(r)
            walker = walkers.get(zone)
            ra, dist = walker.spread(p[2], p[3]) if walker else (0, {})
            legs.append([round(walker.reach(ra, dist, p[2], p[3], pass_list[v][2], pass_list[v][3]) if walker
                               else math.dist(p[2:4], pass_list[v][2:4])) for v in by_zone[zone]])
        p.extend(legs)
    return pass_list


def point_legs(zones, pass_list, x, y):
    """For a point (a flight master): the zone whose ground it stands on ({zone: raw()}) and its walks in whole
    yards to the passes bordering that zone, in the order they come in `pass_list`; (0, []) off every zone's
    ground."""
    walkers = point_legs.walkers = getattr(point_legs, "walkers", {})
    found, legs = 0, []
    for zone, r in sorted(zones.items()):
        if not found and r:
            walker = walkers.get(id(r)) or _Walker(r)
            walkers[id(r)] = walker
            ra, dist = walker.spread(x, y)
            if ra:
                found = zone
                legs = [round(walker.reach(ra, dist, x, y, p[2], p[3])) for p in pass_list if zone in p[:2]]
    return found, legs


def _settings():
    return [REGIONS_VERSION, CELL, LAYER_GAP, MIN_PIECE, FACTOR, SLACK, ANCHOR_GAP, MIN_REGION, CONN_GAP,
            CONN_SPACING, MAX_PER_PAIR, FILL_CELLS, BELOW_GAP, CUT_OFF_SIZE, CLEAR_CAP, CLEAR_HEIGHT, CLEAR_TIE]


def _city_settings():
    return [CITY_VERSION, NEAR_FACTOR, NEAR_SLACK]


def regions(mmaps, mid, report=None, cache=None, doors=(), redo=(), spawns=None, served=(),
            pass_list=None, keep=None, rooms=None):
    """[record] for every zone of continent `mid`, sorted by zone, and with `pass_list` (the continent's passes)
    each pass's legs added (pass_legs); with `keep` (a dict), keep[mid] is {zone: raw()} for point_legs. With
    `cache` (a folder), each zone's record is
    kept in regions_<map>.json, like InstanceGPS's instances: only zones missing there, or in `redo` (the build's
    QGPS_REGION_ZONES), are worked out again and merged into the rest. Everything is made again when the settings
    above (REGIONS_VERSION included) or the navmesh (passes.load's stamp: tiles, terrain zones, doors, walk links)
    change. With `rooms` (a vmaps.Rooms for the continent), ROOM_ZONES' walk nodes get their rooms (record()); their
    cached records made with other city settings (_city_settings) are worked out again."""
    files = sorted(glob.glob(os.path.join(mmaps, "%03d*.mmtile" % mid)))
    ground = [passes.NAVMESH_VERSION, len(files), max((os.path.getmtime(f) for f in files), default=0),
              os.path.getmtime(areas.CACHE) if os.path.exists(areas.CACHE) else 0, [list(d) for d in doors],
              [[list(a), list(b)] for a, b, _ in passes.overrides.WALK_LINKS.get(mid, [])]]
    path = cache and os.path.join(cache, "regions_%03d.json" % mid)
    kept = json.load(open(path, encoding="utf8")) if path and os.path.exists(path) else {}
    same = kept.get("ground") == json.loads(json.dumps(ground)) and kept.get("settings") == _settings()
    zones = {int(z): rec for z, rec in kept.get("zones", {}).items()
             if not (int(z) in ROOM_ZONES and rec and rec.get("city") != _city_settings())} if same else {}
    every = set(kept.get("every", ())) if same else set()
    todo = (every - set(zones)) | (set(redo) & every) if every else None
    t = time.time()
    if todo is None or todo:
        c = passes.load(mmaps, mid, doors, cache)
        every = {z for z in set(c.zone) if z}
        todo = (every - set(zones)) | (set(redo) & every)
        workers = min(WORKERS, len(todo))
        if workers > 1:
            # the biggest zones first, so no worker is left with one at the end
            size = collections.Counter(c.zone)
            order = sorted(todo, key=lambda z: -size[z])
            del c
            with concurrent.futures.ProcessPoolExecutor(workers, initializer=_start,
                                                        initargs=(mmaps, mid, list(doors), cache)) as pool:
                for z, rec in pool.map(_work, order):
                    zones[z] = rec
        else:
            for z, zone in zones_of(c, todo).items():
                zones[z] = raw(zone)
        # zones whose ground is all scraps get no record, so they aren't worked out again either
        for z in todo:
            zones.setdefault(z, None)
    # which walk nodes are indoors (cities have their rooms instead)
    bare = [r for z, r in zones.items() if r and "indoor" not in r and z not in ROOM_ZONES] if rooms else []
    for r in bare:
        r["indoor"] = indoor_nodes(r, rooms)
    if path and (todo or bare):
        os.makedirs(cache, exist_ok=True)
        json.dump({"ground": ground, "settings": _settings(), "every": sorted(every),
                   "zones": {str(z): rec for z, rec in zones.items()}}, open(path, "w", encoding="utf8"))
    out = [record(zones[z], spawns, served, rooms) for z in sorted(zones) if zones[z]]
    if pass_list is not None:
        pass_legs({z: r for z, r in zones.items() if r}, pass_list)
    if keep is not None:
        keep[mid] = {z: r for z, r in zones.items() if r}
    if report is not None:
        report.append("zone regions on map %d: %d zones, %d KB (%d KB of cave cells and spawns below ground, %d KB of "
                      "split cells, %d KB of walk graph), %d worked out again (%.0f s)" % (
                          mid, len(out), sum(sum(len(v) for v in r[5:15]) for r in out) // 1024,
                          sum(len(r[9]) + len(r[10]) for r in out) // 1024, sum(len(r[12]) for r in out) // 1024,
                          sum(len(r[13]) + len(r[14]) for r in out) // 1024, len(todo), time.time() - t))
        for r in out:
            if r[0] in ROOM_ZONES and len(r) > 16:
                report.append("ROOMS zone %d (%s): %d named rooms, %d of %d walk nodes in one (%d indoors), %d B of "
                              "link corners, %d B of spawns' nodes: %s" % (
                                  r[0], ROOM_ZONES[r[0]], len(r[15]), sum(1 for c in r[16] if c != "A"), len(r[16]),
                                  sum(1 for c in r[16] if luawrite.ALPHABET.index(c) % 2), len(r[17]), len(r[18]),
                                  ", ".join(r[15])))
        report.append("walk nodes indoors on map %d, outside the cities: %d (%d KB), looked up again for %d zones" % (
            mid, sum(len(r.get("indoor", ())) for r in zones.values() if r),
            sum(len(r[19]) for r in out if len(r) > 19) // 1024, len(bare)))
        report.append("spawns walked to on a floor of their own on map %d: %d KB" % (
            mid, sum(len(r[18]) for r in out if len(r) > 18) // 1024))
        if rooms is None:
            report.append("ROOMS on map %d: none, AC_VMAPS isn't set (tools/paths.py)" % mid)
    return out


if __name__ == "__main__":
    paths.need("AC_MMAPS")
    mid = int(sys.argv[1])
    # a cache of its own: the build's has the locked gates cut out of the navmesh, which this doesn't read
    tool_cache = os.path.join(areas.ROOT, "cache", "regions_tool")
    rep = []
    recs = regions(paths.AC_MMAPS, mid, rep, tool_cache, redo={int(z) for z in sys.argv[2:]})
    for rec in recs:
        print("zone %d: %d regions, %d bytes (cells %d, connections %d, walks %d)" % (
            rec[0], len(rec[8]) // 2, sum(len(v) for v in rec[5:]), len(rec[5]), len(rec[6]), len(rec[7])))
    print("\n".join(rep))
