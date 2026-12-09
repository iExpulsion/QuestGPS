r"""Creatures AzerothCore's C++ scripts summon at fixed coordinates, read from the source text: the Twilight Corrupter
that zone_duskwood.cpp summons at Twilight Grove while the player is on its quest. A creature summoned only this way
has no spawn in the database, so the build places it here.

Only the open world's scripts are read (the zone_*.cpp files and World/), and only calls whose position is written
out as numbers: SummonCreature(NPC_CONST or id, x, y, z, ...). The constant is looked up in the same file (an enum
entry or a #define). The continent is the zone folder's; for World/ scripts, the one continent whose terrain has a
zone at the spot.

    py -I -X utf8 tools/scripts_scan.py      lists what it finds
"""
import collections, glob, os, re, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import areas, paths

FOLDER_MAP = {"EasternKingdoms": 0, "Kalimdor": 1, "Outland": 530, "Northrend": 571}
NUM = r"(-?\d+(?:\.\d+)?)f?"
SUMMON = re.compile(r"SummonCreature\(\s*(\w+)\s*,\s*" + NUM + r"\s*,\s*" + NUM + r"\s*,\s*" + NUM)
CONSTANT = re.compile(r"^\s*(?:#define\s+(\w+)\s+(\d+)|(\w+)\s*=\s*(\d+)\s*,?)", re.M)


def scripts_dir():
    """The scripts folder: AC_SCRIPTS, else next to AC_WORLD_SQL in the same checkout."""
    found = paths.AC_SCRIPTS
    if not found and paths.AC_WORLD_SQL:
        root = os.path.normpath(os.path.join(paths.AC_WORLD_SQL, "..", "..", "..", ".."))
        found = os.path.join(root, "src", "server", "scripts")
    return found if found and os.path.isdir(found) else None


def constants(text):
    consts = {}
    for c in CONSTANT.finditer(text):
        name, value = (c.group(1), c.group(2)) if c.group(1) else (c.group(3), c.group(4))
        consts.setdefault(name, int(value))
    return consts


AI_CLASS = re.compile(r"(?:struct|class)\s+(\w+)\s*(?:final\s*)?:\s*public\s+\w+")
AI_REGISTERED = re.compile(r"Register\w*?(Creature|GameObject)AI\w*\(\s*(\w+)")


def script_owners(text):
    """[(offset, "Creature" or "GameObject", ScriptName)] of a file's scripts in order: CreatureScript("name") and
    GameObjectScript("name") classes, and AI classes registered under their own name (RegisterCreatureAI(name),
    RegisterGameObjectAI(name), their WithFactory forms and dungeons' own, RegisterMoltenCoreCreatureAI(name))."""
    registered = {name: kind for kind, name in AI_REGISTERED.findall(text)}
    owners = [(m.start(), m.group(1), m.group(2)) for m in SCRIPT_OWNER.finditer(text)]
    owners += [(m.start(), registered[m.group(1)], m.group(1)) for m in AI_CLASS.finditer(text)
               if m.group(1) in registered]
    return sorted(owners)


POSITION = re.compile(r"Position\s+(?:const\s+)?(\w+)\s*(?:=\s*)?[({]\s*" + NUM + r"\s*,\s*" + NUM + r"\s*,\s*" + NUM)
_headers = {}


def folder_constants(path):
    """The constants and named positions ({name: (x, y, z)}) of the headers beside a script (a dungeon's enums of
    creature IDs, molten_core.h's NPC_RAGNAROS), cached per folder."""
    folder = os.path.dirname(path)
    if folder not in _headers:
        consts, positions = {}, {}
        for h in glob.glob(os.path.join(folder, "*.h")):
            text = open(h, encoding="utf8", errors="replace").read()
            for k, v in constants(text).items():
                consts.setdefault(k, v)
            for p in POSITION.finditer(text):
                positions.setdefault(p.group(1), (float(p.group(2)), float(p.group(3)), float(p.group(4))))
        _headers[folder] = (consts, positions)
    return _headers[folder]


# instance_template's script names by map, set by the build (use_instance_template), for instance scripts' maps
_instance_scripts = {}
_instance_folders = None


def use_instance_template(script_maps):
    """Tell the scan instance_template's {script name: map}, so a dungeon's scripts get its map."""
    global _instance_folders
    _instance_scripts.clear()
    _instance_scripts.update(script_maps)
    _instance_folders = None


def instance_folders(folder):
    """{folder: map} for each folder whose files register an instance script (InstanceMapScript("name", ...), the
    name written out or a constexpr string, or RegisterInstanceScript(name, ...)), by instance_template's map for
    that name."""
    global _instance_folders
    if _instance_folders is None:
        _instance_folders = {}
        texts = collections.defaultdict(str)
        for path in glob.glob(os.path.join(folder, "**", "*.*"), recursive=True):
            if path.endswith((".cpp", ".h")):
                texts[os.path.dirname(path)] += open(path, encoding="utf8", errors="replace").read()
        for where, text in texts.items():
            names = dict(re.findall(r"(?:constexpr|const)\s+(?:auto|char\s+const\s*\*|const\s+char\s*\*|char\s*\*)\s*"
                                    r"(?:const\s+)?(\w+)\s*(?:\[\])?\s*=\s*\"(\w+)\"", text))
            names.update(STRING_CONST.findall(text))
            for m in re.finditer(r"(?:InstanceMapScript|RegisterInstanceScript)\(\s*(?:\"(\w+)\"|(\w+))", text):
                name = m.group(1) or names.get(m.group(2), m.group(2))
                if name in _instance_scripts:
                    _instance_folders[where] = _instance_scripts[name]
    return _instance_folders


def map_at(path, folder, x, y):
    """The map a script's spot is on: its dungeon's, for a folder of instance scripts, else its zone folder's
    continent, else the one continent with a zone there."""
    top = os.path.relpath(path, folder).split(os.sep)[0]
    dungeon = instance_folders(folder).get(os.path.dirname(path))
    maps = [] if top in FOLDER_MAP or dungeon is not None else \
        [c for c in areas.MAPS if c != 609 and areas.zone_at(c, x, y)]
    return dungeon if dungeon is not None else FOLDER_MAP.get(top, maps[0] if len(maps) == 1 else None)


def summons(folder=None):
    """[(creature, map, x, y, z, "file:line")] for every fixed-coordinate summon found."""
    folder = folder or scripts_dir()
    files = []
    for name in FOLDER_MAP:
        files += glob.glob(os.path.join(folder, name, "zone_*.cpp"))
    files += glob.glob(os.path.join(folder, "World", "*.cpp"))
    out = []
    for path in sorted(files):
        text = open(path, encoding="utf8", errors="replace").read()
        consts = constants(text)
        for s in SUMMON.finditer(text):
            who = s.group(1)
            cid = int(who) if who.isdigit() else consts.get(who)
            x, y, z = float(s.group(2)), float(s.group(3)), float(s.group(4))
            # all zero is no spot: AzerothCore summons beside the caller then (the Scourge Cauldron's lords), not at
            # the world's middle in Alterac Mountains
            where = map_at(path, folder, x, y) if x or y or z else None
            if cid and where is not None:
                line = text.count("\n", 0, s.start()) + 1
                out.append((cid, where, x, y, z, "%s:%d" % (os.path.relpath(path, folder), line)))
    return out


GOSSIP_GATE = re.compile(r"GetQuestStatus\(\s*(\w+)\s*\)\s*==\s*QUEST_STATUS_INCOMPLETE")
GOSSIP_ADD = re.compile(r"AddGossipItemFor\(\s*\w+\s*,\s*(\w+)\s*,\s*(\w+|\"[^\"]*\")")
SCRIPT_OWNER = re.compile(r"(Creature|GameObject)Script\(\s*\"(\w+)\"")
STRING_CONST = re.compile(r"#define\s+(\w+)\s+\"([^\"]*)\"")
QUEST_CREDIT = re.compile(r"(?:CompleteQuest|AreaExploredOrEventHappens|GroupEventHappens)\(\s*(\w+)")
CAST = re.compile(r"(?:CastSpell|DoCast\w*)\(([^;]*)")
SUMMON_OBJECT = re.compile(r"SummonGameObject\(\s*(\w+)\s*,\s*" + NUM + r"\s*,\s*" + NUM + r"\s*,\s*" + NUM)


# One quest-gated option: quest, kind ("n" or "o"), ScriptName, option text, side ("A" or "H" when it's offered to
# one faction only), where ("file:line"), and what the owner's script does: completes (it credits the quest itself),
# spells (those it casts), objects ([(object, map, x, y, z)] it places at written-out coordinates).
Gossip = collections.namedtuple("Gossip", "quest kind script text side where completes spells objects")


def gate_block(lines, i):
    """What an if statement starting at line i covers: (index of its last condition line, [(index, line)] of its
    body: a braced block, else the one statement after it)."""
    j = i
    while j < len(lines) - 1 and j < i + 4 and not lines[j].rstrip().endswith((")", "{")) \
            and "AddGossipItemFor" not in lines[j]:
        j += 1
    braced = lines[j].rstrip().endswith("{") or (j + 1 < len(lines) and lines[j + 1].strip() == "{")
    first = j if "AddGossipItemFor" in lines[j] or lines[j].rstrip().endswith("{") else j + 1
    body, depth = [], 0
    for n in range(first, len(lines)):
        body.append((n, lines[n]))
        depth += lines[n].count("{") - lines[n].count("}")
        if (braced and depth <= 0) or (not braced and lines[n].rstrip().endswith(";")):
            break
    return j, body


def gossips(option_text, folder=None):
    """Gossip options a script offers only while a quest is in progress, the step the quest has players take there,
    as Gossips. `option_text(menu, option)` gives a database option's text, for calls naming a menu and an option;
    others give the text (or a #define of it) themselves. The owner is the creature or object script the call sits
    under; its script reaches to the next one."""
    folder = folder or scripts_dir()
    out = []
    for path in sorted(glob.glob(os.path.join(folder, "**", "*.cpp"), recursive=True)):
        text = open(path, encoding="utf8", errors="replace").read()
        if "OnGossipHello" in text and "AddGossipItemFor" in text:
            consts = dict(folder_constants(path)[0])
            consts.update(constants(text))
            strings = dict(STRING_CONST.findall(text))
            owners = script_owners(text)
            lines = text.split("\n")
            starts = [0]
            for line in lines:
                starts.append(starts[-1] + len(line) + 1)
            value = lambda word: consts.get(word) or (int(word) if word.isdigit() else None)
            i = 0
            while i < len(lines):
                gate = GOSSIP_GATE.search(lines[i])
                last, body = gate_block(lines, i) if gate else (i, [])
                quests = [value(g.group(1)) for n in range(i, last + 1) for g in GOSSIP_GATE.finditer(lines[n])]
                at = [o for o in owners if o[0] < starts[i]][-1:]
                end = min([o[0] for o in owners if o[0] > starts[i]] or [len(text)])
                span = text[at[0][0]:end] if at else ""
                credited = {value(c) for c in QUEST_CREDIT.findall(span)}
                spells = [value(w) for c in CAST.findall(span) for w in re.findall(r"\bSPELL_\w+", c)]
                objects = []
                for s in SUMMON_OBJECT.finditer(span):
                    x, y, z = float(s.group(2)), float(s.group(3)), float(s.group(4))
                    oid, where = value(s.group(1)), map_at(path, folder, x, y)
                    if oid and where is not None:
                        objects.append((oid, where, x, y, z))
                side = None
                for n, line in body if at else []:
                    stripped = line.strip()
                    side = "A" if "TEAM_ALLIANCE" in line else "H" if "TEAM_HORDE" in line else \
                        {"A": "H", "H": "A"}.get(side, side) if stripped.startswith("else") else side
                    add = GOSSIP_ADD.search(line)
                    option = None
                    if add:
                        first, second = add.group(1), add.group(2)
                        if second.startswith('"'):
                            option = second.strip('"')
                        elif second in strings:
                            option = strings[second]
                        else:
                            menu, index = consts.get(first, first), consts.get(second, second)
                            option = option_text(int(menu), int(index)) \
                                if str(menu).isdigit() and str(index).isdigit() else None
                    for quest in [q for q in quests if q] if option else []:
                        kind = "n" if at[0][1] == "Creature" else "o"
                        out.append(Gossip(quest, kind, at[0][2], option, side,
                                          "%s:%d" % (os.path.relpath(path, folder), n + 1),
                                          quest in credited, [s for s in spells if s], objects))
                i = last + 1
    return out


CLICK_HANDLERS = ("OnGossipHello", "OnUse", "OnGossipSelect")
FUNCTION = re.compile(r"\b(?:bool|void)\s+(\w+)\s*\(")


def click_credits(folder=None):
    """Quests a creature or object script completes when the player clicks or talks to it, while the quest is in
    progress: a GetQuestStatus(quest) == QUEST_STATUS_INCOMPLETE test in its OnGossipHello, OnUse or OnGossipSelect
    whose body credits that quest (the Tablet of Theka's go_table_theka for The Spider God). [(quest, kind ("n" or
    "o"), ScriptName, "file:line")]."""
    folder = folder or scripts_dir()
    out = []
    for path in sorted(glob.glob(os.path.join(folder, "**", "*.cpp"), recursive=True)):
        text = open(path, encoding="utf8", errors="replace").read()
        if GOSSIP_GATE.search(text) and QUEST_CREDIT.search(text):
            consts = dict(folder_constants(path)[0])
            consts.update(constants(text))
            owners = script_owners(text)
            lines = text.split("\n")
            starts = [0]
            for line in lines:
                starts.append(starts[-1] + len(line) + 1)
            value = lambda word: consts.get(word) or (int(word) if word.isdigit() else None)
            for i, line in enumerate(lines):
                gate = GOSSIP_GATE.search(line)
                at = [o for o in owners if o[0] < starts[i]][-1:] if gate else []
                # the test sits in a click handler: the last function opened before it is one
                opened = FUNCTION.findall(text, at[0][0], starts[i]) if at else []
                if opened and opened[-1] in CLICK_HANDLERS:
                    quest = value(gate.group(1))
                    _, body = gate_block(lines, i)
                    credits = {value(c) for _, b in body for c in QUEST_CREDIT.findall(b)}
                    if quest and quest in credits:
                        out.append((quest, "n" if at[0][1] == "Creature" else "o", at[0][2],
                                    "%s:%d" % (os.path.relpath(path, folder).replace("\\", "/"), i + 1)))
    return out


def text_emotes(folder=None):
    """{emote id: chat command} from SharedDefines.h's TEXT_EMOTE_ names (22: "chicken"), the ids smart_scripts'
    receive-emote events and the C++ compare against."""
    folder = folder or scripts_dir()
    path = os.path.join(folder, "..", "shared", "SharedDefines.h") if folder else ""
    text = open(path, encoding="utf8", errors="replace").read() if os.path.isfile(path) else ""
    return {int(n): name.lower() for name, n in re.findall(r"\bTEXT_EMOTE_(\w+)\s*=\s*(\d+)", text)}


TEXT_EMOTE = re.compile(r"\bTEXT_EMOTE_(\w+)")
GOSSIP_ON = re.compile(r"SetNpcFlag\(\s*UNIT_NPC_FLAG_GOSSIP")
GIVER_ON = re.compile(r"SetNpcFlag\(\s*UNIT_NPC_FLAG_QUESTGIVER")
NOT_TAKEN = re.compile(r"GetQuestStatus\(\s*(\w+)\s*\)\s*==\s*QUEST_STATUS_NONE")
# One emote a creature's script answers for a quest: quest, ScriptName, emote command, talk (it then offers its
# gossip), credits (it credits the quest itself), offers (it only then offers the quest, to a player without it),
# where ("file:line").
Emote = collections.namedtuple("Emote", "quest script emote talk credits offers where")


def emotes(folder=None):
    """Emotes creature scripts react to for a quest, as Emotes: a ReceiveEmote handler with an emote compared in, or
    under, a GetQuestStatus(...) == QUEST_STATUS_INCOMPLETE test ("Plucky" Johnson turns back into a gnome for a
    /beckon), or in, or just above, a QUEST_STATUS_NONE test that turns its quest giver flag on (a chicken offers
    CLUCK! after a /chicken)."""
    out = []
    folder = folder or scripts_dir()
    for path in sorted(glob.glob(os.path.join(folder, "**", "*.cpp"), recursive=True)):
        text = open(path, encoding="utf8", errors="replace").read()
        if "ReceiveEmote" in text and "TEXT_EMOTE_" in text and "UNIT_NPC_FLAG_QUESTGIVER" in text:
            consts = dict(folder_constants(path)[0])
            consts.update(constants(text))
            owners = script_owners(text)
            lines = text.split("\n")
            starts = [0]
            for line in lines:
                starts.append(starts[-1] + len(line) + 1)
            handler = None
            for i, line in enumerate(lines):
                handler = i if "ReceiveEmote(" in line else handler
                gate = handler is not None and i - handler < 40 and NOT_TAKEN.search(line)
                at = [o for o in owners if o[0] < starts[i] and o[1] == "Creature"][-1:] if gate else []
                last, body = gate_block(lines, i) if at else (i, [])
                covered = lines[max(i - 2, handler or 0):last + 1] + [b for _, b in body]
                quest = at and (consts.get(gate.group(1)) or (int(gate.group(1)) if gate.group(1).isdigit() else None))
                if quest and any(GIVER_ON.search(c) for c in covered):
                    for emote in dict.fromkeys(e.lower() for c in covered for e in TEXT_EMOTE.findall(c)):
                        out.append(Emote(quest, at[0][2], emote, False, False, True,
                                         "%s:%d" % (os.path.relpath(path, folder), i + 1)))
    return out + _progress_emotes(folder)


# What a creature or object script does, read from its whole span (the script class and its AI): kind ("n" or
# "o"), ScriptName, credits (creatures it gives kill credit for), summons ([(creature, (map, x, y, z) or None when
# beside the owner)]), spells (those it casts), needs ([(item, count)] it checks the player holds), stores (items it
# hands over), places (objects it summons, like summons), where ("file:line"), becomes (creatures it turns its owner
# into, UpdateEntry or SetEntry), areas ({creature: area} for a summon beside the owner under a `case AREA_...:` of
# a switch on the owner's area: the Scourge Cauldron calls a different Cauldron Lord at each of its four spawns).
Act = collections.namedtuple("Act", "kind script credits summons spells needs stores places where becomes areas")
AREA_CASE = re.compile(r"case\s+(AREA_\w+)\s*:")
_areas = {}


def area_constants(folder):
    """AzerothCore's AREA_ constants (game/Maps/AreaDefines.h beside the scripts folder), {} when it isn't there."""
    if folder not in _areas:
        path = os.path.join(folder, "..", "game", "Maps", "AreaDefines.h")
        text = open(path, encoding="utf8", errors="replace").read() if os.path.isfile(path) else ""
        _areas[folder] = {k: v for k, v in constants(text).items() if k.startswith("AREA_")}
    return _areas[folder]


def area_gate(span, at, area_ids):
    """The area of the last `case AREA_...:` before offset `at` in a span, when no break comes between, else None."""
    gate = None
    for c in AREA_CASE.finditer(span, 0, at):
        gate = c
    covered = span[gate.end():at] if gate else ""
    return area_ids.get(gate.group(1)) if gate and "break;" not in covered else None
BECOMES_ENTRY = re.compile(r"(?:UpdateEntry|SetEntry)\(\s*(\w+)")
KILL_CREDIT = re.compile(r"(?:KilledMonsterCredit|RewardPlayerAndGroupAtEvent)\(\s*(\w+)")
SUMMON_ANY = re.compile(r"SummonCreature\(\s*(\w+)\s*,([^;]*)")
PLACE_ANY = re.compile(r"SummonGameObject\(\s*(\w+)\s*,([^;]*)")
HOLDS = re.compile(r"(!?)\s*\w+->HasItemCount\(\s*(\w+)\s*(?:,\s*(\w+))?")
STORES = re.compile(r"(?:AddItem|StoreNewItem\([^;]*?,[^;]*?,[^;]*?,)\s*\(?\s*(\w+)")


def first_word(args):
    """The first argument's name in what follows a call's first argument (", SlaughterPos)" gives SlaughterPos: a
    plain split kept the closing parenthesis, so a position named last was never found)."""
    m = re.match(r"\s*,?\s*(\w+)", args)
    return m.group(1) if m else None


def acts(folder=None):
    """Every creature and object script's span, as Acts; a dungeon's scripts place things on its map."""
    folder = folder or scripts_dir()
    out = []
    for path in sorted(glob.glob(os.path.join(folder, "**", "*.cpp"), recursive=True)):
        rel = os.path.relpath(path, folder)
        text = open(path, encoding="utf8", errors="replace").read()
        owners = script_owners(text)
        shared, named = folder_constants(path) if owners else ({}, {})
        consts = dict(shared)
        consts.update(constants(text) if owners else {})
        positions = dict(named)
        positions.update({p.group(1): (float(p.group(2)), float(p.group(3)), float(p.group(4)))
                          for p in POSITION.finditer(text)} if owners else {})
        value = lambda word: consts.get(word) or (int(word) if word.isdigit() else None)
        area_ids = area_constants(folder) if owners else {}
        for n, (start, kind, script) in enumerate(owners):
            span = text[start:owners[n + 1][0] if n + 1 < len(owners) else len(text)]
            summons, places, gates = [], [], {}
            for pattern, out_list in ((SUMMON_ANY, summons), (PLACE_ANY, places)):
                for s in pattern.finditer(span):
                    coords = re.match(r"\s*" + NUM + r"\s*,\s*" + NUM + r"\s*,\s*" + NUM, s.group(2))
                    named_at = positions.get(first_word(s.group(2)))
                    x, y, z = (float(coords.group(1)), float(coords.group(2)), float(coords.group(3))) if coords \
                        else named_at or (0, 0, 0)
                    where = map_at(path, folder, x, y) if x or y else None
                    fixed = (where, x, y, z) if where is not None else None
                    if value(s.group(1)):
                        out_list.append((value(s.group(1)), fixed))
                    gate = area_gate(span, s.start(), area_ids) if fixed is None and out_list is summons else None
                    if gate and value(s.group(1)):
                        gates[value(s.group(1))] = gate
            needs = [(value(h.group(2)), value(h.group(3) or "1")) for h in HOLDS.finditer(span)
                     if not h.group(1) and value(h.group(2)) and value(h.group(3) or "1")]
            spells = [value(w) for c in CAST.findall(span) for w in re.findall(r"\bSPELL_\w+", c)]
            out.append(Act("n" if kind == "Creature" else "o", script,
                           [c for c in (value(k) for k in KILL_CREDIT.findall(span)) if c],
                           summons, [s for s in spells if s], list(dict.fromkeys(needs)),
                           [i for i in (value(k) for k in STORES.findall(span)) if i], places,
                           "%s:%d" % (rel, text.count("\n", 0, start) + 1),
                           [c for c in (value(k) for k in BECOMES_ENTRY.findall(span)) if c], gates))
    return out


INSTANCE_MAKES = re.compile(r"(?:Summon(Creature|GameObject)|UpdateEntry|SetEntry)\(\s*(\w+)\s*(,[^;]*)?")


def instance_summons(folder=None):
    """What a dungeon's scripts summon or turn a creature into, owned by a script or not (the instance script
    itself calls Jaina and Sylvanas in the Frozen Halls): [(kind, entry, map, (x, y, z) or None, "file:line")], the
    spot when it's written out or named."""
    folder = folder or scripts_dir()
    out = []
    for where, m in instance_folders(folder).items():
        for path in sorted(glob.glob(os.path.join(where, "*.cpp"))):
            text = open(path, encoding="utf8", errors="replace").read()
            shared, named = folder_constants(path)
            consts = dict(shared)
            consts.update(constants(text))
            positions = dict(named)
            positions.update({p.group(1): (float(p.group(2)), float(p.group(3)), float(p.group(4)))
                              for p in POSITION.finditer(text)})
            for s in INSTANCE_MAKES.finditer(text):
                entry = consts.get(s.group(2)) or (int(s.group(2)) if s.group(2).isdigit() else None)
                rest = (s.group(3) or ",").lstrip(",")
                coords = re.match(r"\s*" + NUM + r"\s*,\s*" + NUM + r"\s*,\s*" + NUM, rest)
                spot = (float(coords.group(1)), float(coords.group(2)), float(coords.group(3))) if coords \
                    else positions.get(first_word(rest))
                if entry:
                    out.append(("o" if s.group(1) == "GameObject" else "n", entry, m, spot,
                                "%s:%d" % (os.path.relpath(path, folder), text.count("\n", 0, s.start()) + 1)))
    return out


# The maps of the battlegrounds and Wintergrasp, by the file their code lives in (src/server/game/Battlegrounds/Zones
# and Battlefield/Zones): Map.dbc's IDs, fixed by the client
BATTLE_MAPS = {"BattlegroundAV": 30, "BattlegroundWS": 489, "BattlegroundAB": 529, "BattlegroundEY": 566,
               "BattlegroundSA": 607, "BattlegroundIC": 628, "BattlefieldWG": 571}
SPAWN_ROW = re.compile(r"\{\s*(?:(\w+)\s*,\s*)?" + NUM + r"\s*,\s*" + NUM + r"\s*,\s*" + NUM + r"\s*,\s*" + NUM
                       + r"\s*(?:,([^}]*))?\}\s*,?\s*(?://\s*(\d+))?")


def battle_spawns(folder=None):
    """Creatures and objects a battleground's or Wintergrasp's code spawns from its position tables, which no
    database table has (Alterac Valley's quartermasters, Wintergrasp's commanders): [(entry, map, x, y, z)]. A row is
    {x, y, z, o, ...} naming its entries after the position (constants, or a number in a comment after it, as
    Alterac Valley's), or {entry, x, y, z, o}."""
    folder = folder or scripts_dir()
    game = os.path.normpath(os.path.join(folder, "..", "game")) if folder else ""
    out = []
    for path in sorted(glob.glob(os.path.join(game, "Battle*", "Zones", "*.*"))):
        m = BATTLE_MAPS.get(os.path.splitext(os.path.basename(path))[0])
        text = open(path, encoding="utf8", errors="replace").read() if m is not None else ""
        consts = constants(text)
        for row in SPAWN_ROW.finditer(text):
            first, x, y, z, rest, comment = (row.group(1), float(row.group(2)), float(row.group(3)),
                                             float(row.group(4)), row.group(6) or "", row.group(7))
            words = re.findall(r"[A-Za-z_]\w*|\d+", rest)
            named = [consts.get(w) or (int(w) if w.isdigit() and int(w) > 100 else None) for w in words]
            entries = [int(comment)] if comment else [e for e in named if e]
            entries += [consts[first] if first in consts else int(first)] \
                if first and (first.isdigit() or first in consts) else []
            out += [(e, m, x, y, z) for e in entries if e]
    return out


SPELL_CLASS = re.compile(r"class\s+(\w+)\s*(?:final\s*)?:\s*public\s+(?:SpellScript|AuraScript)\b")
SPELL_LOADER = re.compile(r"SpellScriptLoader\(\s*\"(\w+)\"")
# what a C++ spell script does (its class, from spell_script_names): casts (spells it casts), credits (creatures it
# gives kill credit for), items (items it hands over), summons (creatures it summons), where ("file:line")
SpellScript = collections.namedtuple("SpellScript", "name casts credits items summons where")


ESCORT_START = re.compile(r"\b(?:Start|StartFollow)\(")
QUEST_CONST = re.compile(r"\bQUEST_\w+")


def escorts(folder=None):
    """{creature ScriptName: {quest, ...}} for the creature scripts that start an escort or a follow (EscortAI's
    Start, FollowerAI's StartFollow) and name quests (QUEST_ constants): the quests the creature walks or follows
    the player for, while it's alive with them. The build keeps those the creature gives."""
    folder = folder or scripts_dir()
    out = collections.defaultdict(set)
    for path in sorted(glob.glob(os.path.join(folder, "**", "*.cpp"), recursive=True)):
        text = open(path, encoding="utf8", errors="replace").read()
        owners = script_owners(text) if ESCORT_START.search(text) else []
        consts = constants(text) if owners else {}
        for n, (start, kind, script) in enumerate(owners):
            span = text[start:owners[n + 1][0] if n + 1 < len(owners) else len(text)]
            for q in QUEST_CONST.findall(span) if kind == "Creature" and ESCORT_START.search(span) else ():
                if consts.get(q):
                    out[script].add(consts[q])
    return out


def spell_scripts(folder=None):
    """{script name: SpellScript} for every C++ spell or aura script, both the class style and the older
    SpellScriptLoader("name") style (Brann's Communicator, spell_item_branns_communicator, casts Contact Brann)."""
    folder = folder or scripts_dir()
    out = {}
    for path in sorted(glob.glob(os.path.join(folder, "**", "*.cpp"), recursive=True)):
        text = open(path, encoding="utf8", errors="replace").read()
        starts = sorted([(m.start(), m.group(1)) for m in SPELL_CLASS.finditer(text)]
                        + [(m.start(), m.group(1)) for m in SPELL_LOADER.finditer(text)])
        consts = dict(folder_constants(path)[0]) if starts else {}
        consts.update(constants(text) if starts else {})
        value = lambda word: consts.get(word) or (int(word) if word.isdigit() else None)
        bounds = sorted(set([s for s, _ in starts] + [o[0] for o in script_owners(text)] + [len(text)]))
        for start, name in starts:
            end = min(b for b in bounds if b > start)
            span = text[start:end]
            casts = [value(w) for c in CAST.findall(span) for w in re.findall(r"\bSPELL_\w+|\b\d{4,6}\b", c)]
            out.setdefault(name, SpellScript(
                name, [c for c in casts if c], [c for c in (value(k) for k in KILL_CREDIT.findall(span)) if c],
                [i for i in (value(k) for k in STORES.findall(span)) if i],
                [c for c in (value(s.group(1)) for s in SUMMON_ANY.finditer(span)) if c],
                "%s:%d" % (os.path.relpath(path, folder), text.count("\n", 0, start) + 1)))
    return out


def mentioned_numbers(folder=None):
    """Every number the scripts name, written out or as a constant's value: a wide net, for telling what no
    script could possibly touch."""
    folder = folder or scripts_dir()
    out = set()
    for path in glob.glob(os.path.join(folder, "**", "*.*"), recursive=True):
        if path.endswith((".cpp", ".h")):
            text = open(path, encoding="utf8", errors="replace").read()
            out.update(int(n) for n in re.findall(r"\b(\d{3,7})\b", text))
    return out


def handed_items(folder=None):
    """Every item any script hands over (AddItem, StoreNewItem), spell and instance scripts included, by entry."""
    folder = folder or scripts_dir()
    out = set()
    for path in glob.glob(os.path.join(folder, "**", "*.cpp"), recursive=True):
        text = open(path, encoding="utf8", errors="replace").read()
        if "AddItem" in text or "StoreNewItem" in text:
            consts = dict(folder_constants(path)[0])
            consts.update(constants(text))
            for word in STORES.findall(text):
                entry = consts.get(word) or (int(word) if word.isdigit() else None)
                if entry:
                    out.add(entry)
    return out


def _progress_emotes(folder):
    out = []
    for path in sorted(glob.glob(os.path.join(folder, "**", "*.cpp"), recursive=True)):
        text = open(path, encoding="utf8", errors="replace").read()
        if "ReceiveEmote" in text and "TEXT_EMOTE_" in text:
            consts = dict(folder_constants(path)[0])
            consts.update(constants(text))
            owners = script_owners(text)
            lines = text.split("\n")
            starts = [0]
            for line in lines:
                starts.append(starts[-1] + len(line) + 1)
            value = lambda word: consts.get(word) or (int(word) if word.isdigit() else None)
            handler = None
            for i, line in enumerate(lines):
                handler = i if "ReceiveEmote(" in line else handler
                gate = handler is not None and i - handler < 40 and GOSSIP_GATE.search(line)
                at = [o for o in owners if o[0] < starts[i] and o[1] == "Creature"][-1:] if gate else []
                if at:
                    last, body = gate_block(lines, i)
                    covered = lines[i:last + 1] + [b for _, b in body]
                    quest = value(gate.group(1))
                    found = [e.lower() for c in covered for e in TEXT_EMOTE.findall(c)]
                    talk = any(GOSSIP_ON.search(c) for c in covered)
                    credits = any(value(q) == quest for c in covered for q in QUEST_CREDIT.findall(c))
                    for emote in dict.fromkeys(found) if quest else []:
                        out.append(Emote(quest, at[0][2], emote, talk, credits, False,
                                         "%s:%d" % (os.path.relpath(path, folder), i + 1)))
    return out


if __name__ == "__main__":
    found = summons()
    for f in found:
        print(f)
    print(len(found), "summons")
