"""Runs QuestGPS's Lua tests outside the game: loads the addon's files in .toc order with a mocked
3.3.5 API (wowmock.lua), then each test file. Fails if any check prints false or a test errors.

    py -I -X utf8 test/run.py [test.lua ...]
"""
import math, os, sys, time
from lupa import lua51

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
ADDON = os.path.join(ROOT, "QuestGPS")
sys.path.insert(0, os.path.join(ROOT, "tools"))
import luawrite, regions

TESTS = ["availability.lua", "fixtures.lua", "spawns.lua", "player.lua", "markers.lua", "mappins.lua", "objectives.lua", "madefrom.lua", "handins.lua", "events.lua", "minimap.lua", "tooltips.lua", "tracker.lua", "route.lua", "zonemap.lua", "chainroute.lua", "tail.lua", "patrols.lua", "caves.lua", "mines.lua", "height.lua", "travel.lua", "passes.lua", "regions.lua", "zonequests.lua", "sides.lua", "questitems.lua", "options.lua", "hooks.lua", "commands.lua", "sounds.lua", "automation.lua", "nameplates.lua", "agreement.lua", "api.lua", "replan.lua", "memory.lua", "chardb.lua"]
# Tests run as on a client with the patch that gives the player's height: the function is there before the addon loads,
# so Data/Heights.lua keeps its data
PATCHED = {"height.lua"}
# A server module's tests run here too: QGPS_MODULE is the module addon's folder; its files load after QuestGPS's,
# in its .toc order, with an addon table of their own, and test paths may then point at the module's tests.
MODULE = os.environ.get("QGPS_MODULE")


def toc_files(folder):
    toc = [f for f in os.listdir(folder) if f.endswith(".toc")][0]
    for line in open(os.path.join(folder, toc), encoding="utf8"):
        line = line.strip()
        if line and not line.startswith("#"):
            yield line.replace("\\", os.sep)


def addon_runtime(patched=False):
    """A Lua runtime with the mocked API and QuestGPS's files loaded, its namespace in NS (tools/coverage.py too)."""
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    L.execute(open(os.path.join(HERE, "wowmock.lua"), encoding="utf8").read())
    L.execute("NS = {}")
    if patched:
        L.execute("function GetPlayerWorldPosition() end")
    loader = L.eval("function(src, name) local f, err = loadstring(src, name) if not f then error(err) end "
                    "f('QuestGPS', NS) end")
    t = time.time()
    for f in toc_files(ADDON):
        loader(open(os.path.join(ADDON, f), encoding="utf8").read(), f)
    L.globals().LOAD_SECONDS = time.time() - t
    return L


def run(test):
    L = addon_runtime(os.path.basename(test) in PATCHED)
    if MODULE:
        L.execute("MODULE_NS = {}")
        name = os.path.basename(os.path.normpath(MODULE))
        module_loader = L.eval("function(src, file, name) local f, err = loadstring(src, file) if not f then error(err) end "
                               "f(name, MODULE_NS) end")
        for f in toc_files(MODULE):
            module_loader(open(os.path.join(MODULE, f), encoding="utf8").read(), f, name)
    # A packed sample from the build's own encoder, for spawns.lua to decode
    L.globals().PACKED_SAMPLE = luawrite.pack_points([(-8913.2, -137.6), (16000, -17000), (0, 0)])
    # A made-up zone packed by the build's own encoder, for regions.lua: 4 x 6 cells, region 1 west, region 2 east,
    # region 3 the east cells of the southmost row; connection 1 joins 1 and 2, connection 2 joins 2 and 3, with a
    # walk between them 104 yards longer than the straight line
    straight = math.dist((104, 88), (32, 152))
    L.globals().REGION_SAMPLE = L.table(*regions.record({
        "zone": 361, "grid": [0, 0, 6, 4], "cells": [1, 1, 1, 3, 3, 3] + [1, 1, 1, 2, 2, 2] * 3,
        "conns": [[104, 88, 1, 2], [32, 152, 2, 3]], "walks": [straight + 104], "heights": [0, 40, 40]}))
    # The sample with cell (1, 2), region 1's, split: its sub-cells on the east side (y 80 to 90) are region 2's
    L.globals().REGION_SPLIT = L.table(*regions.record({
        "zone": 361, "grid": [0, 0, 6, 4], "cells": [1, 1, 1, 3, 3, 3] + [1, 1, 1, 2, 2, 2] * 3,
        "conns": [[104, 88, 1, 2], [32, 152, 2, 3]], "walks": [straight + 104], "heights": [0, 40, 40],
        "fine": [[1, 2, 1, 1, 2, 1, 1, 2, 1, 1, 2]]}))
    # A 5 x 5 zone of one region with a wall down its middle column (y 60 to 90), open only in its last row (x 120 to
    # 150): its walk graph has a node in the middle of each other cell, linked to its eight neighbors'. Cell (1, 3)
    # holds a second node under its top (a cave floor), linked to nothing.
    walk_cells = [(i, j) for i in range(5) for j in range(5) if not (j == 2 and i < 4)]
    place = {c: n for n, c in enumerate(walk_cells)}
    walk_nodes = [[i, j, 15.0, 15.0, 1] for i, j in walk_cells]
    under = walk_cells.index((1, 3)) + 1
    walk_nodes.insert(under, [1, 3, 10.0, 10.0, 1])
    shift = lambda n: n + 1 if n >= under else n
    walk_links = sorted({(min(place[a], place[b]), max(place[a], place[b])) for a in walk_cells
                         for di in (-1, 0, 1) for dj in (-1, 0, 1)
                         for b in [(a[0] + di, a[1] + dj)] if b != a and b in place})
    L.globals().REGION_WALK = L.table(*regions.record({
        "zone": 361, "grid": [0, 0, 5, 5], "cells": [1] * 25, "conns": [], "walks": [], "heights": [0],
        "nodes": walk_nodes, "links": [[shift(a), shift(b)] for a, b in walk_links]}))
    # A 3 x 3 zone of ground (region 1, a node per cell linked to the cells beside it along x and y) with a cave
    # (region 2) under cells (1, 0) and (1, 1), entered only from cell (0, 0); a wall keeps (0, 0) from the ground
    # over the cave at (1, 0)
    tops = [(i, j) for i in range(3) for j in range(3)]
    stack_nodes = []
    for i, j in tops:
        stack_nodes.append([i, j, 15.0, 15.0, 1])
        if (i, j) in ((1, 0), (1, 1)):
            stack_nodes.append([i, j, 10.0, 10.0, 2])
    at = {}
    for n, (i, j, _, _, region) in enumerate(stack_nodes):
        at[(i, j, region)] = n
    pairs = [((i, j, 1), (i + di, j + dj, 1)) for i, j in tops for di, dj in ((0, 1), (1, 0))
             if (i + di, j + dj) in tops and {(i, j), (i + di, j + dj)} != {(0, 0), (1, 0)}]
    pairs += [((0, 0, 1), (1, 0, 2)), ((1, 0, 2), (1, 1, 2))]
    L.globals().REGION_STACK = L.table(*regions.record({
        "zone": 361, "grid": [0, 0, 3, 3], "cells": [1] * 9, "conns": [], "walks": [], "heights": [0, -20],
        "nodes": stack_nodes, "links": [sorted((at[a], at[b])) for a, b in pairs]}))
    # The same ground as a city with rooms (the Exodar's zone): its lower nodes, 20 yards down, are in an indoor
    # hall, the top outdoors in no room
    class Rooms:
        def at(self, x, y, z):
            return ("The Crystal Hall", True) if z < -10 else None
    rooms_rec = regions.record({
        "zone": 3557, "grid": [0, 0, 3, 3], "cells": [1] * 9, "conns": [], "walks": [], "heights": [0, -20],
        "nodes": stack_nodes, "links": [sorted((at[a], at[b])) for a, b in pairs],
        "node_z": [-20.0 if region == 2 else 0.0 for _, _, _, _, region in stack_nodes]}, rooms=Rooms())
    L.globals().REGION_ROOMS = L.table(*(rooms_rec[:15] + [L.table(*rooms_rec[15])] + rooms_rec[16:]))
    # A city strip of four cells along y (the Exodar's zone, one region): a node in the middle of each, the first link
    # bent round a wall by a corner at (5, 30), and under the last cell's node a lower one at (5, 95), 20 yards down,
    # where a spawn stands
    strip = [[0, j, 15.0, 15.0, 1] for j in range(4)] + [[0, 3, 5.0, 5.0, 1]]
    L.globals().REGION_CORNERS = L.table(*regions.record({
        "zone": 3557, "grid": [0, 0, 4, 1], "cells": [1] * 4, "conns": [], "walks": [], "heights": [0],
        "nodes": strip, "links": [[0, 1], [1, 2], [2, 3], [2, 4]], "node_z": [0.0, 0.0, 0.0, 0.0, -20.0],
        "vias": [[0, 1, [5.0, 30.0]]]}, regions.spawn_cells([(5, 95, -20.0)])))
    # The same zone with regions 1 and 3 swapped, which the encoder numbers back by their runs of cells
    L.globals().REGION_SWAPPED = L.table(*regions.record({
        "zone": 361, "grid": [0, 0, 6, 4], "cells": [3, 3, 3, 1, 1, 1] + [3, 3, 3, 2, 2, 2] * 3,
        "conns": [[32, 152, 1, 2], [104, 88, 2, 3]], "walks": [straight + 104], "heights": [40, 40, 0]}))
    # The sample with a cave under cell (1, 1): region 3's floor 40 yards under region 1's ground; a spawn on the
    # cave floor and one on the ground above. Region 3 is ground no one walks to.
    cave = {"zone": 361, "grid": [0, 0, 6, 4], "cells": [1, 1, 1, 3, 3, 3] + [1, 1, 1, 2, 2, 2] * 3,
            "conns": [[104, 88, 1, 2], [32, 152, 2, 3]], "walks": [straight + 104], "heights": [0, 40, 40],
            "layers": [[1, 1, 0.0, 3, 5, 40.0]], "cutoff": [3]}
    L.globals().REGION_CAVE = L.table(*regions.record(
        cave, regions.spawn_cells([(40, 40, 1.0), (50, 50, 39.0)])))
    # ...and, with that numbering turned off so the numbers stay as written, region numbers taking two and three
    # characters, a run of 100 cells and rows ending early
    wide = regions.renumber
    regions.renumber = lambda r: r
    L.globals().REGION_WIDE = L.table(*regions.record({
        "zone": 361, "grid": [10, 20, 5, 3], "cells": [0, 70, 70, 0, 0] + [200, 200, 1, 0, 0] + [0] * 5,
        "conns": [[340, 640, 70, 200]], "walks": [], "heights": [0] * 200}))
    L.globals().REGION_LONG = L.table(*regions.record({
        "zone": 361, "grid": [0, 0, 120, 1], "cells": [0] * 10 + [1] * 100 + [0] * 10, "conns": [], "walks": [],
        "heights": [0]}))
    regions.renumber = wide
    out = []
    L.globals().print = lambda *a: out.append("\t".join(str(x) for x in a))
    try:
        L.execute(open(os.path.join(HERE, test), encoding="utf8").read())
    except Exception as e:
        out.append("ERROR\t%s" % e)
    return out


if __name__ == "__main__":
    failed = 0
    for test in sys.argv[1:] or TESTS:
        lines = run(test)
        bad = [l for l in lines if "\tfalse" in l or l.startswith("ERROR")]
        failed += len(bad)
        print(("ok    " if not bad else "FAIL  ") + test)
        for l in lines:
            print("      " + l)
    sys.exit(1 if failed else 0)
