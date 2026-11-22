"""Compares the generated data (QuestGPS/Data) with the data at a git commit, record by record, naming each field by
the layouts in Fields.lua: "SCRIPTED changed on 65 quests", with samples. A regression check for tools/build.py:
a change outside the fields a build change meant to touch is a regression.

    py -I -X utf8 tools/data_diff.py [ref] [--samples N]

`ref` defaults to HEAD, so after a build it shows what the build changed against the last commit.
"""
import argparse, collections, os, subprocess, sys, tempfile
from lupa import lua51

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ADDON = os.path.join(ROOT, "QuestGPS")
FILES = ["Quests.lua", "NPCs.lua", "Objects.lua", "Items.lua", "Misc.lua"]
# record tables and the Fields.lua layout naming their fields
LAYOUTS = {"quests": "Q", "npcs": "NPC", "objects": "OBJ", "items": "ITEM"}


def load(data_dir):
    """NS.Data and the field layouts, from Fields.lua and the Data files in `data_dir`."""
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    L.execute("NS = {}")
    run = L.eval("function(src, name) local f, err = loadstring(src, name) if not f then error(err) end "
                 "f('QuestGPS', NS) end")
    run(open(os.path.join(ADDON, "Fields.lua"), encoding="utf8").read(), "Fields.lua")
    for f in FILES:
        run(open(os.path.join(data_dir, f), encoding="utf8").read(), f)
    ns = L.globals().NS
    layouts = {}
    for table, layout in LAYOUTS.items():
        names = {}
        for name, index in (ns[layout] or {}).items():
            names[index] = name
        layouts[table] = names
    return ns.Data, layouts


def plain(v):
    """A Lua value as a comparable Python value (tables as sorted tuples of pairs)."""
    if lua51.lua_type(v) == "table":
        return tuple(sorted(((repr(plain(k)), plain(x)) for k, x in v.items()), key=lambda p: p[0]))
    return v


def at_ref(ref, out_dir):
    for f in FILES:
        blob = subprocess.run(["git", "-C", ROOT, "show", "%s:QuestGPS/Data/%s" % (ref, f)],
                              capture_output=True, check=True).stdout
        open(os.path.join(out_dir, f), "wb").write(blob)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ref", nargs="?", default="HEAD")
    ap.add_argument("to", nargs="?", default=None, help="a second commit to compare with, instead of the working data")
    ap.add_argument("--samples", type=int, default=5)
    a = ap.parse_args()
    with tempfile.TemporaryDirectory() as old_dir, tempfile.TemporaryDirectory() as new_dir:
        at_ref(a.ref, old_dir)
        old, _ = load(old_dir)
        if a.to:
            at_ref(a.to, new_dir)
        new, layouts = load(new_dir if a.to else os.path.join(ADDON, "Data"))
        keys = sorted(set(k for k, _ in old.items()) | set(k for k, _ in new.items()))
        changed_any = False
        for key in keys:
            o, n = old[key], new[key]
            names = layouts.get(key)
            if names is None:
                po, pn = plain(o), plain(n)
                if po != pn:
                    changed_any = True
                    if isinstance(po, tuple) and isinstance(pn, tuple):
                        do, dn = dict(po), dict(pn)
                        diff = [k for k in set(do) | set(dn) if do.get(k) != dn.get(k)]
                        print("%s: %d entries changed, e.g. %s" % (key, len(diff), ", ".join(sorted(diff)[:a.samples])))
                    else:
                        print("%s: changed" % key)
                continue
            ro = {k: v for k, v in o.items()} if o else {}
            rn = {k: v for k, v in n.items()} if n else {}
            added, removed = sorted(set(rn) - set(ro)), sorted(set(ro) - set(rn))
            fields = collections.defaultdict(list)
            for rid in set(ro) & set(rn):
                fo, fn = ro[rid], rn[rid]
                # the highest field set (Lua's # stops at a gap, and records have them: a nil field before a set one)
                width = max([k for k, _ in fo.items() if isinstance(k, int)] +
                            [k for k, _ in fn.items() if isinstance(k, int)] + [0])
                for i in range(1, width + 1):
                    if plain(fo[i]) != plain(fn[i]):
                        fields[names.get(i, "field %d" % i)].append(rid)
            if added or removed or fields:
                changed_any = True
                print("%s: %d added, %d removed" % (key, len(added), len(removed)))
                if added:
                    print("  added: %s" % ", ".join(str(r) for r in added[:a.samples]))
                if removed:
                    print("  removed: %s" % ", ".join(str(r) for r in removed[:a.samples]))
                for field, ids in sorted(fields.items(), key=lambda p: -len(p[1])):
                    ids.sort()
                    print("  %s changed on %d, e.g. %s" % (field, len(ids), ", ".join(str(r) for r in ids[:a.samples])))
        if not changed_any:
            print("No changes against %s." % a.ref)
    return 0


if __name__ == "__main__":
    sys.exit(main())
