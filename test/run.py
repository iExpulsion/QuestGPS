"""Runs QuestGPS's Lua tests outside the game: loads the addon's files in .toc order with a mocked
3.3.5 API (wowmock.lua), then each test file. Fails if any check prints false or a test errors.

    py -I -X utf8 test/run.py [test.lua ...]
"""
import os, sys, time
from lupa import lua51

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
ADDON = os.path.join(ROOT, "QuestGPS")
sys.path.insert(0, os.path.join(ROOT, "tools"))
import luawrite

TESTS = ["availability.lua", "fixtures.lua", "spawns.lua", "player.lua", "markers.lua", "mappins.lua", "objectives.lua", "madefrom.lua", "events.lua", "minimap.lua", "tooltips.lua", "tracker.lua", "route.lua", "caves.lua", "travel.lua", "passes.lua", "regions.lua", "zonequests.lua", "options.lua", "hooks.lua", "commands.lua", "sounds.lua", "automation.lua", "nameplates.lua", "memory.lua", "chardb.lua"]
# A server module's tests run here too: QGPS_MODULE is the module addon's folder; its files load after QuestGPS's,
# in its .toc order, with an addon table of their own, and test paths may then point at the module's tests.
MODULE = os.environ.get("QGPS_MODULE")


def toc_files(folder):
    toc = [f for f in os.listdir(folder) if f.endswith(".toc")][0]
    for line in open(os.path.join(folder, toc), encoding="utf8"):
        line = line.strip()
        if line and not line.startswith("#"):
            yield line.replace("\\", os.sep)


def addon_runtime():
    """A Lua runtime with the mocked API and QuestGPS's files loaded, its namespace in NS (tools/coverage.py too)."""
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    L.execute(open(os.path.join(HERE, "wowmock.lua"), encoding="utf8").read())
    L.execute("NS = {}")
    loader = L.eval("function(src, name) local f, err = loadstring(src, name) if not f then error(err) end "
                    "f('QuestGPS', NS) end")
    t = time.time()
    for f in toc_files(ADDON):
        loader(open(os.path.join(ADDON, f), encoding="utf8").read(), f)
    L.globals().LOAD_SECONDS = time.time() - t
    return L


def run(test):
    L = addon_runtime()
    if MODULE:
        L.execute("MODULE_NS = {}")
        name = os.path.basename(os.path.normpath(MODULE))
        module_loader = L.eval("function(src, file, name) local f, err = loadstring(src, file) if not f then error(err) end "
                               "f(name, MODULE_NS) end")
        for f in toc_files(MODULE):
            module_loader(open(os.path.join(MODULE, f), encoding="utf8").read(), f, name)
    # A packed sample from the build's own encoder, for spawns.lua to decode
    L.globals().PACKED_SAMPLE = luawrite.pack_points([(-8913.2, -137.6), (16000, -17000), (0, 0)])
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
