"""Checks the walk graph against the navmesh it was made from: for random pairs of a zone's walk nodes under
MAX_STRAIGHT yards apart, the walk over the graph's links against the walk over the zone's navmesh polygons (through
their portals' middles, which runs a little long). A graph walk well under the polygons' is a link through rock (a
cell's ground made one node though nothing joins it there: Dreadmaul Rock's slope and the cave under it); one well
over is a detour.

    py -I -X utf8 tools/walkcheck.py <map> [zone ...]

Reads the build's cache (regions_<map>.json, navmesh_<map>.pkl), so run it after a build."""
import collections, heapq, json, math, os, pickle, random, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import areas, passes, regions  # noqa: F401  (passes: navmesh_<map>.pkl holds a passes.Continent)

MAX_STRAIGHT = 400.0
SOURCES, TARGETS = 25, 60
# A pair counts as through rock when the graph's walk is under SHORT times the polygons' less SHORT_SLACK yards, and as
# a detour when it's over LONG times plus LONG_SLACK
SHORT, SHORT_SLACK, LONG, LONG_SLACK = 0.6, 40.0, 1.4, 40.0


def _walks(adj, src, limit):
    dist, heap = {src: 0.0}, [(0.0, src)]
    while heap:
        d, n = heapq.heappop(heap)
        if d <= dist[n] and d <= limit:
            for m, w in adj(n):
                if d + w < dist.get(m, math.inf):
                    dist[m] = d + w
                    heapq.heappush(heap, (d + w, m))
    return dist


def check_zone(c, rec, zone):
    """(pairs, through rock, detours, worst through rock as (yards short, from, to)) for one zone's record."""
    x0, y0 = rec["grid"][0], rec["grid"][1]
    cell = regions.CELL
    pts = [((x0 + i) * cell + x, (y0 + j) * cell + y, z) for (i, j, x, y, _), z in zip(rec["nodes"], rec["node_z"])]
    adj = collections.defaultdict(list)
    for a, b in rec["links"]:
        w = math.dist(pts[a][:2], pts[b][:2])
        adj[a].append((b, w))
        adj[b].append((a, w))
    polys = [p for p in range(len(c.zone)) if c.zone[p] == zone]
    mine = set(polys)
    steps = collections.defaultdict(list)
    for a, b, lx, ly in ((link[0], link[1], link[2], link[3]) for link in c.links):
        if a in mine and b in mine:
            w = math.hypot(c.x[a] - lx, c.y[a] - ly) + math.hypot(lx - c.x[b], ly - c.y[b])
            steps[a].append((b, w))
            steps[b].append((a, w))
    near = collections.defaultdict(list)
    for p in polys:
        near[(int(c.x[p] // 10), int(c.y[p] // 10))].append(p)

    def poly_at(x, y, z):
        best, bd = None, 15.0
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                for p in near[(int(x // 10) + dx, int(y // 10) + dy)]:
                    d = math.hypot(c.x[p] - x, c.y[p] - y) + 2 * abs(c.z[p] - z)
                    if d < bd:
                        best, bd = p, d
        return best

    rng = random.Random(zone)
    pairs = short = long_ = 0
    worst = None
    for s in rng.sample(range(len(pts)), min(SOURCES, len(pts))):
        ps = poly_at(*pts[s])
        graph = _walks(lambda n: adj[n], s, 4000) if ps is not None else {}
        mesh = _walks(lambda n: steps[n], ps, 6000) if ps is not None else {}
        for t in rng.sample(range(len(pts)), min(TARGETS, len(pts))):
            pt = poly_at(*pts[t]) if t in graph else None
            if pt in mesh and math.dist(pts[s][:2], pts[t][:2]) < MAX_STRAIGHT:
                pairs += 1
                if graph[t] < SHORT * mesh[pt] - SHORT_SLACK:
                    short += 1
                    case = (round(mesh[pt] - graph[t]), [round(v) for v in pts[s]], [round(v) for v in pts[t]])
                    worst = case if worst is None or case > worst else worst
                long_ += graph[t] > LONG * mesh[pt] + LONG_SLACK
    return pairs, short, long_, worst


if __name__ == "__main__":
    mid = int(sys.argv[1])
    cache = os.path.join(areas.ROOT, "cache")
    recs = json.load(open(os.path.join(cache, "regions_%03d.json" % mid), encoding="utf8"))["zones"]
    with open(os.path.join(cache, "navmesh_%03d.pkl" % mid), "rb") as f:
        _, continent = pickle.load(f)
    wanted = sys.argv[2:] or sorted(z for z, r in recs.items() if r)
    total = [0, 0, 0]
    for z in wanted:
        rec = recs.get(z)
        found = check_zone(continent, rec, int(z)) if rec else (0, 0, 0, None)
        for k in range(3):
            total[k] += found[k]
        print("zone %s: %d pairs, through rock %d, detours %d%s" % (
            z, found[0], found[1], found[2], "  worst %s" % (found[3],) if found[3] else ""))
    print("map %d: %d pairs, through rock %d, detours %d" % (mid, *total))
