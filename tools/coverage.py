"""How much of every quest QuestGPS can place, measured by the addon's own objective code on the built data: givers,
each objective (from data, or only from Blizzard's objective areas) and turn-ins, for every quest anyone can do.
build.py runs it after writing the data and puts the summary in its report, with the change since the last build;
the objectives it can't place are listed in cache/coverage_unplaced.txt (kind of quest, quest, title, objective, item,
and its first source's kind and id). Creatures and objects whose every open-world spawn stands on ground no one walks
to (the regions' cut-off ground) are counted too and listed in cache/coverage_cutoff.txt.

    py -I -X utf8 tools/coverage.py
"""
import json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "test"))
import paths

LAST = os.path.join(ROOT, "cache", "coverage.json")
UNPLACED = os.path.join(ROOT, "cache", "coverage_unplaced.txt")
CUT_OFF = os.path.join(ROOT, "cache", "coverage_cutoff.txt")


def measure():
    """The coverage numbers as a dict, or None when lupa (the test harness's Lua) isn't installed."""
    try:
        import run
    except ImportError:
        return None
    L = run.addon_runtime()
    L.execute(open(os.path.join(HERE, "coverage.lua"), encoding="utf8").read())
    c = L.globals().COVERAGE
    out = {k: c[k] for k in ("quests", "full", "giverMissing", "turnInMissing", "objectives", "byData", "byArea",
                             "noted", "nowhere")}
    out["categories"] = {name: {k: row[k] for k in ("quests", "full", "objectives", "nowhere")}
                         for name, row in c["categories"].items()}
    out["unplaced"] = [[u[i] for i in range(1, 8)] for u in c["unplaced"].values()]
    out["cutOff"] = c["cutOff"]
    out["cutOffList"] = [[u[1], u[2], u[3]] for u in c["cutOffList"].values()]
    return out


def lines(now, before):
    def pct(n, d):
        return "%.1f%%" % (100.0 * n / d) if d else "-"

    def delta(key, row=None, prev=None):
        value = (row or now)[key]
        old = (prev if row is not None else (before or {})).get(key)
        return "" if old is None or old == value else " (%+d)" % (value - old)
    out = [
        "coverage: %d quests anyone can do, %d fully placed (%s)%s" % (
            now["quests"], now["full"], pct(now["full"], now["quests"]), delta("full")),
        "coverage: objectives %d, from data %d (%s)%s, only from Blizzard's areas %d%s, only a note %d%s, "
        "nowhere %d%s" % (
            now["objectives"], now["byData"], pct(now["byData"], now["objectives"]), delta("byData"),
            now["byArea"], delta("byArea"), now["noted"], delta("noted"), now["nowhere"], delta("nowhere")),
        "coverage: givers unplaced %d%s, turn-ins unplaced %d%s" % (
            now["giverMissing"], delta("giverMissing"), now["turnInMissing"], delta("turnInMissing")),
        "coverage: creatures and objects only on ground no one walks to %d%s (cache/coverage_cutoff.txt)" % (
            now.get("cutOff", 0), delta("cutOff")),
    ]
    for name, row in sorted(now["categories"].items()):
        prev = (before or {}).get("categories", {}).get(name, {})
        out.append("coverage: %-10s %5d quests, %5d fully placed (%s), objectives nowhere %d%s" % (
            name, row["quests"], row["full"], pct(row["full"], row["quests"]), row["nowhere"],
            delta("nowhere", row, prev)))
    return out


def report():
    """The report lines, and the numbers saved for the next build's comparison."""
    now = measure()
    if now is None:
        return ["coverage: not measured (pip install lupa, as for the tests)"]
    before = json.load(open(LAST, encoding="utf8")) if os.path.isfile(LAST) else None
    out = lines(now, before)
    os.makedirs(os.path.dirname(LAST), exist_ok=True)
    with open(UNPLACED, "w", encoding="utf8") as f:
        for u in sorted(now.pop("unplaced"), key=lambda u: (u[0], u[1])):
            f.write("%s\t%d\t%s\t%s\t%d\t%s\t%d\n" % tuple(u))
    with open(CUT_OFF, "w", encoding="utf8") as f:
        for kind, eid, name in sorted(now.pop("cutOffList")):
            f.write("%s\t%d\t%s\n" % (kind, eid, name))
    json.dump(now, open(LAST, "w", encoding="utf8"), indent=1)
    return out


if __name__ == "__main__":
    print("\n".join(report()))
