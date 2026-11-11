r"""Creatures AzerothCore's C++ scripts summon at fixed coordinates, read from the source text: the Twilight Corrupter
that zone_duskwood.cpp summons at Twilight Grove while the player is on its quest. A creature summoned only this way
has no spawn in the database, so the build places it here.

Only the open world's scripts are read (the zone_*.cpp files and World/), and only calls whose position is written
out as numbers: SummonCreature(NPC_CONST or id, x, y, z, ...). The constant is looked up in the same file (an enum
entry or a #define). The continent is the zone folder's; for World/ scripts, the one continent whose terrain has a
zone at the spot.

    py -I -X utf8 tools/scripts_scan.py      lists what it finds
"""
import glob, os, re, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import areas, paths

FOLDER_MAP = {"EasternKingdoms": 0, "Kalimdor": 1, "Outland": 530, "Northrend": 571}
NUM = r"(-?\d+(?:\.\d+)?)f?"
SUMMON = re.compile(r"SummonCreature\(\s*(\w+)\s*,\s*" + NUM + r"\s*,\s*" + NUM + r"\s*,\s*" + NUM)
CONSTANT = re.compile(r"^\s*(?:#define\s+(\w+)\s+(\d+)|(\w+)\s*=\s*(\d+)\s*,?)", re.M)


def scripts_dir():
    """The scripts folder: AC_SCRIPTS, else next to AC_WORLD_SQL in the same checkout."""
    found = os.environ.get("AC_SCRIPTS")
    if not found and paths.AC_WORLD_SQL:
        root = os.path.normpath(os.path.join(paths.AC_WORLD_SQL, "..", "..", "..", ".."))
        found = os.path.join(root, "src", "server", "scripts")
    return found if found and os.path.isdir(found) else None


def summons(folder=None):
    """[(creature, map, x, y, z, "file:line")] for every fixed-coordinate summon found."""
    folder = folder or scripts_dir()
    files = []
    for name, m in FOLDER_MAP.items():
        files += [(f, m) for f in glob.glob(os.path.join(folder, name, "zone_*.cpp"))]
    files += [(f, None) for f in glob.glob(os.path.join(folder, "World", "*.cpp"))]
    out = []
    for path, m in sorted(files):
        text = open(path, encoding="utf8", errors="replace").read()
        consts = {}
        for c in CONSTANT.finditer(text):
            name, value = (c.group(1), c.group(2)) if c.group(1) else (c.group(3), c.group(4))
            consts.setdefault(name, int(value))
        for s in SUMMON.finditer(text):
            who = s.group(1)
            cid = int(who) if who.isdigit() else consts.get(who)
            x, y, z = float(s.group(2)), float(s.group(3)), float(s.group(4))
            where = m
            if where is None:
                maps = [c for c in areas.MAPS if c != 609 and areas.zone_at(c, x, y)]
                where = maps[0] if len(maps) == 1 else None
            if cid and where is not None:
                line = text.count("\n", 0, s.start()) + 1
                out.append((cid, where, x, y, z, "%s:%d" % (os.path.relpath(path, folder), line)))
    return out


GOSSIP_GATE = re.compile(r"GetQuestStatus\(\s*(\w+)\s*\)\s*==\s*QUEST_STATUS_INCOMPLETE")
GOSSIP_ADD = re.compile(r"AddGossipItemFor\(\s*\w+\s*,\s*(\w+)\s*,\s*(\w+|\"[^\"]*\")")
SCRIPT_OWNER = re.compile(r"(Creature|GameObject)Script\(\s*\"(\w+)\"")
STRING_CONST = re.compile(r"#define\s+(\w+)\s+\"([^\"]*)\"")


def gossips(option_text, folder=None):
    """Gossip options a script offers only while a quest is in progress, the step the quest has players take there:
    [(quest, "n" or "o", ScriptName, option text, "file:line")]. `option_text(menu, option)` gives a database option's
    text, for calls naming a menu and an option; others give the text (or a #define of it) themselves. The owner is
    the creature or object script the call sits under."""
    folder = folder or scripts_dir()
    out = []
    for path in sorted(glob.glob(os.path.join(folder, "**", "*.cpp"), recursive=True)):
        text = open(path, encoding="utf8", errors="replace").read()
        if "OnGossipHello" in text and "AddGossipItemFor" in text:
            consts = {}
            for c in CONSTANT.finditer(text):
                name, value = (c.group(1), c.group(2)) if c.group(1) else (c.group(3), c.group(4))
                consts.setdefault(name, int(value))
            strings = dict(STRING_CONST.findall(text))
            owners = [(m.start(), m.group(1), m.group(2)) for m in SCRIPT_OWNER.finditer(text)]
            lines = text.split("\n")
            starts = [0]
            for line in lines:
                starts.append(starts[-1] + len(line) + 1)
            for i, line in enumerate(lines):
                gate = GOSSIP_GATE.search(line)
                add = gate and GOSSIP_ADD.search("\n".join(lines[i:i + 4]))
                quest = gate and (consts.get(gate.group(1)) or (int(gate.group(1)) if gate.group(1).isdigit() else None))
                owner = [o for o in owners if o[0] < starts[i]][-1:] if add else []
                if quest and add and owner:
                    first, second = add.group(1), add.group(2)
                    if second.startswith('"'):
                        option = second.strip('"')
                    elif second in strings:
                        option = strings[second]
                    else:
                        menu, index = consts.get(first, first), consts.get(second, second)
                        option = option_text(int(menu), int(index)) if str(menu).isdigit() and str(index).isdigit() \
                            else None
                    if option:
                        kind = "n" if owner[0][1] == "Creature" else "o"
                        out.append((quest, kind, owner[0][2], option,
                                    "%s:%d" % (os.path.relpath(path, folder), i + 1)))
    return out


if __name__ == "__main__":
    found = summons()
    for f in found:
        print(f)
    print(len(found), "summons")
