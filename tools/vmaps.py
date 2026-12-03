"""Read AzerothCore vmaps (the server's collision geometry: WMO walls and floors, doodads) and find which WMO group a
point stands in, as the server's area lookup does (VMapMgr2::GetAreaInfo). The client shows that group's
WMOAreaTable name as the subzone (GetSubZoneText), so in a city built as one big model (Undercity, the Exodar) the
name tells its stacked floors apart where the map can't.

Files (AzerothCore src/common/Collision, VMAP_4.8): <map>_xx_yy.vmtile = magic, spawn count, then per spawn a
ModelSpawn (flags, adt id (the placement's name set), id, position, rotation in degrees, scale, bounds when flagged,
name) and its tree index; <name>.vmo = magic, "WMOD" root WMO id, "GMOD" groups (bounds, MOGP flags, group WMO id,
"VERT" vertices, "TRIM" triangles, "MBIH" tree, "LIQU" liquid), "GBIH". The trees are skipped: points are tested
against spawn and group bounds, then triangles (numpy). Positions are in the server's internal frame:
(mid - x, mid - y, z)."""
import glob, math, os, struct

import numpy as np

MAGIC = b'VMAP_4.8'
MOD_M2, MOD_HAS_BOUND = 1, 4
MID = 0.5 * 64 * 533.3333
# MOGP flags: the group is indoors (IsIndoors() is true there)
MOGP_INDOOR = 0x2000
# Yards over a walk node's height its floor is looked for from, and how far under the node it can lie (Rooms.indoors):
# a node's height is its polygons' middle one, so on a slope the floor at its place is some yards off
FLOOR_LIFT, FLOOR_NEAR = 3.0, 8.0


def to_internal(p):
    return (MID - p[0], MID - p[1], p[2])


def _rot(rx, ry, rz):
    """G3D Matrix3::fromEulerAnglesZYX(pi * rot.y / 180, pi * rot.x / 180, pi * rot.z / 180)."""
    z, y, x = math.radians(ry), math.radians(rx), math.radians(rz)
    cz, sz, cy, sy, cx, sx = math.cos(z), math.sin(z), math.cos(y), math.sin(y), math.cos(x), math.sin(x)
    Rz = np.array([[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]])
    Ry = np.array([[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]])
    Rx = np.array([[1, 0, 0], [0, cx, -sx], [0, sx, cx]])
    return Rz @ (Ry @ Rx)


class _Reader:
    def __init__(self, data):
        self.b, self.o = data, 0

    def take(self, fmt):
        v = struct.unpack_from('<' + fmt, self.b, self.o)
        self.o += struct.calcsize('<' + fmt)
        return v

    def chunk(self, tag):
        got = self.b[self.o:self.o + len(tag)]
        self.o += len(tag)
        if got != tag:
            raise ValueError('expected %r, got %r at %d' % (tag, got, self.o))

    def skip_bih(self):
        self.o += 24
        n, = self.take('I')
        self.o += 4 * n
        n, = self.take('I')
        self.o += 4 * n


def _read_model(path):
    """(root WMO id, [(bound lo, bound hi, MOGP flags, group WMO id, triangles as (n, 3, 3) array)]) for the groups
    with geometry."""
    r = _Reader(open(path, 'rb').read())
    r.chunk(MAGIC)
    r.chunk(b'WMOD')
    _, root = r.take('II')
    groups = []
    if r.b[r.o:r.o + 4] == b'GMOD':
        r.chunk(b'GMOD')
        count, = r.take('I')
        for _ in range(count):
            lo, hi = r.take('3f'), r.take('3f')
            flags, group = r.take('II')
            r.chunk(b'VERT')
            r.take('I')
            nv, = r.take('I')
            if nv:
                verts = np.frombuffer(r.b, np.float32, nv * 3, r.o).reshape(nv, 3)
                r.o += 12 * nv
                r.chunk(b'TRIM')
                r.take('I')
                nt, = r.take('I')
                tris = np.frombuffer(r.b, np.uint32, nt * 3, r.o).reshape(nt, 3)
                r.o += 12 * nt
                r.chunk(b'MBIH')
                r.skip_bih()
                r.chunk(b'LIQU')
                size, = r.take('I')
                r.o += size
                if nt:
                    groups.append((np.array(lo), np.array(hi), flags, group, verts[tris].astype(np.float64)))
    return root, groups


def _ray_tris(o, d, tris, tmax):
    """The nearest hit along o + t d within (0, tmax) on any triangle, or None (both faces count, as the server's)."""
    v0, e1, e2 = tris[:, 0], tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0]
    p = np.cross(d, e2)
    a = np.einsum('ij,ij->i', e1, p)
    ok = np.abs(a) > 1e-5
    f = np.where(ok, 1.0 / np.where(ok, a, 1.0), 0.0)
    s = o - v0
    u = f * np.einsum('ij,ij->i', s, p)
    q = np.cross(s, e1)
    v = f * (q @ d)
    t = f * np.einsum('ij,ij->i', e2, q)
    hit = ok & (u >= 0) & (u <= 1) & (v >= 0) & (u + v <= 1) & (t > 0) & (t < tmax)
    return float(t[hit].min()) if hit.any() else None


def _inside(p, lo, hi):
    return bool(np.all(p >= lo) and np.all(p <= hi))


class VMap:
    """One map's collision: every WMO spawned in its tiles (or the one global model of an untiled map). Doodads (M2)
    carry no area, so they're left out."""

    def __init__(self, vmap_dir, mapid):
        self.dir, self.spawns, self.models = vmap_dir, {}, {}
        tiles = glob.glob(os.path.join(vmap_dir, '%03d_*.vmtile' % mapid))
        for path in tiles:
            r = _Reader(open(path, 'rb').read())
            r.chunk(MAGIC)
            n, = r.take('I')
            for _ in range(n):
                spawn = self._spawn(r)
                r.take('I')   # tree index
                if not spawn['flags'] & MOD_M2:
                    self.spawns[spawn['id']] = spawn
        if not tiles:
            tree = os.path.join(vmap_dir, '%03d.vmtree' % mapid)
            if os.path.exists(tree):
                r = _Reader(open(tree, 'rb').read())
                r.chunk(MAGIC)
                tiled, = r.take('B')
                r.chunk(b'NODE')
                r.skip_bih()
                r.chunk(b'GOBJ')
                if not tiled and r.o < len(r.b):
                    spawn = self._spawn(r)
                    self.spawns[spawn['id']] = spawn
        self.ok = bool(self.spawns)
        # spawns by the 30-yard cells their bounds cover, so a lookup tests only the few around the point
        self.by_cell = {}
        for s in self.spawns.values():
            if s['bound'] is not None:
                lo, hi = s['bound']
                # internal frame back to WoW x, y: both flip
                xs = sorted((MID - lo[0], MID - hi[0]))
                ys = sorted((MID - lo[1], MID - hi[1]))
                for i in range(math.floor(xs[0] / 30), math.floor(xs[1] / 30) + 1):
                    for j in range(math.floor(ys[0] / 30), math.floor(ys[1] / 30) + 1):
                        self.by_cell.setdefault((i, j), []).append(s)

    @staticmethod
    def _spawn(r):
        flags, adt, sid = r.take('IHI')
        pos, rot, (scale,) = r.take('3f'), r.take('3f'), r.take('f')
        bound = (r.take('3f'), r.take('3f')) if flags & MOD_HAS_BOUND else None
        n, = r.take('I')
        name = r.b[r.o:r.o + n].decode('latin-1')
        r.o += n
        R = _rot(*rot)
        return {'id': sid, 'flags': flags, 'adt': adt, 'pos': np.array(pos), 'rot': R, 'inv': R.T, 'scale': scale,
                'name': name, 'bound': (np.array(bound[0]), np.array(bound[1])) if bound else None}

    def _model(self, name):
        if name not in self.models:
            path = os.path.join(self.dir, name + '.vmo')
            self.models[name] = _read_model(path) if os.path.exists(path) else (0, [])
        return self.models[name]

    def area(self, p):
        """The WMO group the point (WoW coordinates) stands in, as the server finds it: of every WMO whose bounds hold
        the point, the group whose bounds hold it with the nearest floor straight under it, then the WMO whose floor
        there is highest. (root WMO id, name set, group WMO id, MOGP flags, floor height), or None outside every
        WMO."""
        o = np.array(to_internal(p), float)
        best, best_z = None, -math.inf
        for s in self.by_cell.get((math.floor(p[0] / 30), math.floor(p[1] / 30)), ()):
            if s['bound'] is None or not _inside(o, *s['bound']):
                continue
            mo = s['inv'] @ (o - s['pos']) / s['scale']
            md = s['inv'] @ np.array((0.0, 0.0, -1.0))
            root, groups = self._model(s['name'])
            hit, near = None, math.inf
            for lo, hi, flags, group, tris in groups:
                if _inside(mo, lo, hi):
                    t = _ray_tris(mo - 0.1 * md, md, tris, math.inf)
                    if t is not None and t - 0.1 < near:
                        near, hit = t - 0.1, (flags, group)
            if hit:
                ground = mo + near * md
                z = float((s['rot'] @ ground * s['scale'] + s['pos'])[2])
                if z > best_z:
                    best_z, best = z, (root, s['adt'], hit[1], hit[0], z)
        return best


class Rooms:
    """The room a point stands in, as the game names it (its subzone) and whether it's indoors: the WMO group
    (VMap.area) looked up in WMOAreaTable.dbc by root, name set and group, else the root's entry for every group
    (group -1); the entry's own name, else its AreaTable's. None outside every WMO or where no entry names it."""

    def __init__(self, vmap_dir, mapid, dbc_dir):
        import dbc
        self.vmap = VMap(vmap_dir, mapid)
        self.ok = self.vmap.ok
        area = {r[0]: r[1] for r in dbc.load(os.path.join(dbc_dir, "AreaTable.dbc"), "uxxx" + "x" * 7 + "s" + "x" * 24)}
        self.names = {}
        for root, name_set, group, area_id, name in dbc.load(os.path.join(dbc_dir, "WMOAreaTable.dbc"),
                                                              "xuiixxxxxxu" + "s" + "x" * 16):
            self.names[(root, name_set, group)] = name or area.get(area_id, "")

    def at(self, x, y, z):
        """(name, indoors) of the room the ground at (x, y, z) belongs to, or None. Looked up from a yard over it: the
        navmesh's heights stray a little from the floor's."""
        found = self.vmap.area((x, y, z + 1.0))
        room = None
        if found:
            root, name_set, group, flags, _ = found
            name = self.names.get((root, name_set, group)) or self.names.get((root, name_set, -1))
            room = (name, bool(flags & MOGP_INDOOR)) if name else None
        return room

    def indoors(self, x, y, z):
        """Whether the ground at (x, y, z) is the floor of an indoor WMO group, named or not: a floor within
        FLOOR_NEAR yards under it, so the hills over a mine are outdoors though the mine's bounds hold them."""
        found = self.vmap.area((x, y, z + FLOOR_LIFT))
        return bool(found and found[3] & MOGP_INDOOR and z - found[4] < FLOOR_NEAR)
