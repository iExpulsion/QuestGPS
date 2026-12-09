r"""Build QuestGPS's database (QuestGPS/Data/*.lua) from AzerothCore's world SQL and the client's DBCs.

    py -I -X utf8 build.py [--cache ../cache] [--dbc ../dbc] [--out ../QuestGPS/Data]

The record layouts are documented in docs/DATA.md; QuestGPS/Fields.lua names the same indices.
Quest chains follow the server's own reading of the tables (ObjectMgr::LoadQuests and
Player::CanTakeQuest), so the addon can decide availability the way the server does.
"""
import argparse, collections, math, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import paths, sqlparse, dbc, luawrite, overrides, overrides_found, areas, records, smart

# Quest flags (quest_template.Flags) and special flags (quest_template_addon.SpecialFlags), from QuestDef.h
QF_TRACKING, QF_DAILY, QF_PVP, QF_UNAVAILABLE, QF_WEEKLY, QF_AUTOCOMPLETE = 0x400, 0x1000, 0x2000, 0x4000, 0x8000, 0x10000
QSF_REPEATABLE, QSF_EXPLORE, QSF_AUTO_ACCEPT, QSF_DF, QSF_MONTHLY, QSF_CAST = 0x1, 0x2, 0x4, 0x8, 0x10, 0x20
# conditions.SourceTypeOrReferenceId for creature and gameobject loot, and the ConditionTypeOrReference values loot
# needs are read from (ConditionMgr.h)
LOOT_COND_CREATURE, LOOT_COND_OBJECT = 1, 4
COND_AURA, COND_ITEM, COND_SKILL, COND_QUEST_REWARDED, COND_QUEST_TAKEN, COND_QUEST_NONE, COND_QUEST_COMPLETE = \
    1, 2, 7, 8, 9, 14, 28
COND_QUESTSTATE, SPELL_AURA_PHASE = 47, 261
# item_template.FlagsExtra bits for an item only one faction gets, and that faction's races
ITEM_SIDE_FLAGS, ITEM_SIDE_RACES = 3, {1: 690, 2: 1101}
# the kinds of loot needs in the data (docs/DATA.md, items' LOOT_NEEDS; Objectives.lua reads them)
LOOT_HELD, LOOT_AURA, LOOT_REWARDED, LOOT_TAKEN, LOOT_TAKEN_OR_DONE, LOOT_SKILL = 1, 2, 3, 4, 5, 6
# QuestSort IDs that make a quest seasonal (Quest::IsSeasonal)
SEASONAL_SORTS = {22, 284, 366, 369, 370, 376, 374}

# QuestGPS's own flag bits (Fields.lua F_*)
F = dict(DAILY=1, WEEKLY=2, REPEATABLE=4, SEASONAL=8, MONTHLY=16, TIMED=32, AUTOCOMPLETE=64, TRACKING=128,
         UNAVAILABLE=256, DUNGEON_FINDER=512, EXPLORE=1024, PVP=2048, CAST=4096, AUTO_ACCEPT=8192,
         NO_GIVER_MARKER=16384, EVENT_LINE=32768)

# Item sources below this drop chance (percent) are left out, and at most this many sources are kept per item:
# common trade goods otherwise list thousands of creatures.
MIN_DROP_CHANCE = 1.0
MAX_ITEM_SOURCES = 300

# Condition types QuestGPS evaluates (ConditionMgr.h). Others are kept out of the data and pass.
UNIT_NPC_FLAG_FLIGHTMASTER = 0x2000
# Spell effects that create an item (SPELL_EFFECT_CREATE_ITEM, _CREATE_ITEM_2), the item spell trigger for "on use",
# and the gameobject type a spell focus is
SPELL_CREATE_ITEM = {24, 157}
AURA_CHANNEL_DEATH_ITEM = 86
# A spell aura making a faction treat the character as friendly (Force Reaction: the Rotten Apple's Scarlet Illusion)
AURA_FORCE_REACTION = 139
# Spell auras hiding a unit, and letting one see it, by invisibility type (their misc value): Magistrate Marduke's
# Caer Darrow Ghosts (type 4), seen with the Spectral Essence's Visions of the Past
AURA_INVISIBILITY, AURA_INVISIBILITY_DETECT = 18, 19
# Spell effect 1 kills the target outright (the Videre Elixir's Quest Suicide); flags_extra 0x400 makes a creature
# seen only by the dead (Gaeriyan)
SPELL_INSTAKILL, FLAG_EXTRA_GHOST_VISIBILITY = 1, 0x400
# Game object types and the locked flag, for the gates and elevators the navmesh doesn't know; an elevator climbs at
# least this many yards
GO_DOOR, GO_TRANSPORT, GO_FLAG_LOCKED, LIFT_MIN_CLIMB = 0, 11, 0x2, 10.0
# Locks: a way to open one is a key item (type 1) or a lock type (type 2) that may need a skill. The lock types that
# are skills, as their skill lines (LockType.dbc): lockpicking, herbalism, mining, fishing, inscription; the rest
# (open, treasure, quick open...) anyone can do. Which of an object's data fields is its lock, by object type: door,
# button, quest giver, chest, goober, fishing hole.
LOCK_KEY_ITEM, LOCK_KEY_SKILL = 1, 2
LOCK_SKILL_LINE = {1: 633, 2: 182, 3: 186, 19: 356, 20: 773}
LOCK_FIELD = {0: "Data1", 1: "Data1", 2: "Data0", 3: "Data0", 10: "Data0", 25: "Data4"}
ITEM_SPELL_ON_USE, ITEM_SPELL_ON_EQUIP, ITEM_SPELL_LEARN = 0, 1, 6
GO_SPELL_FOCUS = 8
GO_CHEST = 3
# LFGDungeons.dbc's flag for a holiday boss's queue (the Headless Horseman), left out of the wings
LFG_HOLIDAY = 4
# LFGDungeons.dbc's type for a raid: listed, but the Dungeon Finder can't queue for one (it's entered at its door)
LFG_RAID = 2
# Continents with flight paths, how far a node's flight master may stand from it (yards), and taxi speed
# (yards per second) for turning a path's length into flight time
TAXI_MAPS = {0, 1, 530, 571}
FLIGHT_MASTER_RANGE = 300
TAXI_SPEED = 32

# Ships and portals between places on the continents. A crossing is { kind, side, from map, x, y, to map, x, y,
# seconds aboard (or through the portal), average wait for a departure, the place it arrives at, the place it leaves
# from }. Side as the flight paths' (1 Horde, 2 Alliance, 3 both).
LOADING_SECONDS = 10
PORTAL_SECONDS = 5
DOCK_MERGE = 100
CITY_SIDE = {1637: 1, 1497: 1, 1638: 1, 3487: 1, 1519: 2, 1537: 2, 1657: 2, 3557: 2}
NAMED_SIDE = {"Stonard": 1, "Theramore": 2, "Sunreaver's Sanctuary": 1, "The Silver Enclave": 2}
# Portals that are no way to travel: a class's own hall, a battle zone's while its side holds it, quest steps, and the
# rooms inside Dalaran
PORTAL_SKIP = ("Acherus", "Wintergrasp", "Socrethar", "Netherstorm", "Purple Parlor", "Violet Citadel",
               "Inner Maraudon", "Karazhan")


def crossings(T, a, got, gotc, path_points):
    zone_names = {r[0]: r[1] for r in dbc.load(os.path.join(a.dbc, "AreaTable.dbc"), "i" + "x" * 10 + "s" + "x" * 24)}
    tpl = {r[gotc["entry"]]: r for r in got}
    out = []
    tr, trc = T("transports")
    for r in tr:
        t = tpl.get(r[trc["entry"]])
        title = r[trc["name"]]
        pts = sorted(path_points.get(t[gotc["Data0"]], [])) if t else []
        speed = (t[gotc["Data1"]] if t else 0) or 30
        docks = []
        for i, p in enumerate(pts):
            near = any(pts[d][1] == p[1] and math.dist(pts[d][2:4], p[2:4]) < DOCK_MERGE for d in docks)
            if p[4] > 0 and p[1] in TAXI_MAPS and not near:
                docks.append(i)
        # a ship between two named places: not the Sister Mercy circling Garvan's Reef, nor the Icecrown gunships
        if len(docks) >= 2 and " and " in title and "Gunship" not in title:
            n = len(pts)

            def leg(i, j):
                total, k = 0.0, i
                while k != j:
                    nxt = (k + 1) % n
                    p, q = pts[k], pts[nxt]
                    total += math.dist(p[2:4], q[2:4]) / speed if p[1] == q[1] else LOADING_SECONDS
                    total += q[4] if nxt != j else 0
                    k = nxt
                return total

            period = sum(leg(d, e) + pts[e][4] for d, e in zip(docks, docks[1:] + docks[:1]))
            side = 1 if "Horde" in title else 2 if "Alliance" in title else 3
            kind = title.split("(", 1)[1].split(",")[0].split(")")[0].strip().lower() if "(" in title else "boat"
            parts = [s.strip() for s in title.split("(", 1)[0].split(" and ")]
            places = {}
            for d in docks:
                zone = zone_names.get(areas.zone_at(pts[d][1], pts[d][2], pts[d][3]), "")
                for s in parts:
                    if d not in places and s.endswith(", " + zone) and s not in places.values():
                        places[d] = s
            for d in docks:
                if d not in places:
                    places[d] = next((s for s in parts if s not in places.values()), parts[0])
            for d in docks:
                for e in docks:
                    if d != e:
                        p, q = pts[d], pts[e]
                        out.append([kind, side, p[1], round(p[2]), round(p[3]), q[1], round(q[2]), round(q[3]),
                                    round(leg(d, e)), round(period / 2), places[e].split(",")[0],
                                    places[d].split(",")[0]])
    targets = {}
    for r in sqlparse.rows("spell_target_position", a.cache):
        if r[1] == 0:
            targets[r[0]] = (r[2], r[3], r[4])
    gos, gosc = T("gameobject")
    seen = set()
    for r in gos:
        t = tpl.get(r[gosc["id"]])
        name = t and t[gotc["name"]] or ""
        dest = t and t[gotc["type"]] == 22 and targets.get(t[gotc["Data0"]])
        m, x, y = r[gosc["map"]], r[gosc["position_x"]], r[gosc["position_y"]]
        key = dest and (m, round(x / 20), round(y / 20), dest)
        useful = (dest and m in TAXI_MAPS and dest[0] in TAXI_MAPS and (r[gosc["phaseMask"]] or 1) & 1
                  and not any(s in name for s in PORTAL_SKIP) and "Portal to " in name
                  and (dest[0] != m or math.dist(dest[1:], (x, y)) > 1000) and key not in seen)
        if useful:
            seen.add(key)
            place = name.split("Portal to ", 1)[1]
            side = (CITY_SIDE.get(areas.zone_at(*dest)) or CITY_SIDE.get(areas.zone_at(m, x, y))
                    or NAMED_SIDE.get(place) or NAMED_SIDE.get(zone_names.get(areas.area_at(m, x, y), "")) or 3)
            out.append(["portal", side, m, round(x), round(y), dest[0], round(dest[1]), round(dest[2]),
                        PORTAL_SECONDS + (LOADING_SECONDS if dest[0] != m else 0), 0, place,
                        zone_names.get(areas.zone_at(m, x, y), "")])
    out.sort(key=lambda c: (c[0], c[2], c[3], c[4], c[5]))
    return out


CONDITIONS = {5: "REPUTATION_RANK", 7: "SKILL", 8: "QUESTREWARDED", 9: "QUESTTAKEN", 12: "ACTIVE_EVENT",
              14: "QUEST_NONE", 15: "CLASS", 16: "RACE", 28: "QUEST_COMPLETE", 47: "QUESTSTATE"}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", default=os.path.join(paths.ROOT, "cache"))
    ap.add_argument("--dbc", default=os.path.join(paths.ROOT, "dbc"))
    ap.add_argument("--out", default=os.path.join(paths.ADDON, "Data"))
    a = ap.parse_args()
    os.makedirs(a.cache, exist_ok=True)
    report = []

    # Each table is loaded once and shared by every pass (its rows are tuples; passes don't change them)
    loaded, columns = {}, {}

    def Rows(name, _cache=None):
        if name not in loaded:
            loaded[name] = sqlparse.rows(name, a.cache)
        return loaded[name]

    def T(name):
        if name not in columns:
            columns[name] = sqlparse.columns(name)
        return Rows(name), columns[name]

    def spell_rows(fmt):
        """Spell.dbc's rows in `fmt` (dbc.load's format), with AzerothCore's spell_dbc table merged in: spells the
        server adds or replaces (the spell that hands over the Blood Knight Insignia), its columns in the same
        order as the client file's fields."""
        picked = [i for i, f in enumerate(fmt) if f != "x"]
        added = {r[0]: [r[i] for i in picked] for r in Rows("spell_dbc", a.cache)}
        for r in dbc.load(os.path.join(a.dbc, "Spell.dbc"), fmt):
            if r[0] not in added:
                yield r
        for r in added.values():
            yield [v or 0 for v in r]

    qt, qc = T("quest_template")
    qa, qac = T("quest_template_addon")
    addon = {r[qac["ID"]]: r for r in qa}
    disabled = {r[1] for r in Rows("disables", a.cache) if r[0] == 1}
    quests = {}
    for r in qt:
        qid = r[qc["ID"]]
        if qid not in disabled:
            quests[qid] = r
    report.append("quests: %d (%d disabled ones left out)" % (len(quests), len(disabled)))

    def ad(qid, col, default=0):
        r = addon.get(qid)
        return r[qac[col]] if r is not None and r[qac[col]] is not None else default

    # Quest chains, the way ObjectMgr::LoadQuests fills prevQuests / prevChainQuests
    prev = collections.defaultdict(list)
    prev_chain = collections.defaultdict(list)
    for qid, r in quests.items():
        nxt = r[qc["RewardNextQuest"]]
        if nxt in quests:
            prev_chain[nxt].append(qid)
        p = ad(qid, "PrevQuestID")
        if p and abs(p) in quests:
            prev[qid].append(p)
        n = ad(qid, "NextQuestID")
        if n and n in quests:
            prev[n].append(qid)

    starters = collections.defaultdict(lambda: ([], []))
    enders = collections.defaultdict(lambda: ([], []))
    for tbl, store, kind in (("creature_queststarter", starters, 0), ("gameobject_queststarter", starters, 1),
                             ("creature_questender", enders, 0), ("gameobject_questender", enders, 1)):
        for oid, qid in Rows(tbl, a.cache):
            if qid in quests and oid not in store[qid][kind]:
                store[qid][kind].append(oid)

    it, ic = T("item_template")
    items_all = {r[ic["entry"]]: r for r in it}
    start_items = collections.defaultdict(list)
    for iid, r in items_all.items():
        sq = r[ic["startquest"]]
        if sq in quests:
            start_items[sq].append(iid)

    triggers_for = collections.defaultdict(list)
    for atid, qid in Rows("areatrigger_involvedrelation", a.cache):
        if qid in quests:
            triggers_for[qid].append(atid)

    seasonal_event = {q: e for q, e in Rows("game_event_seasonal_questrelation", a.cache)}

    # Kill credit: objective creature -> other creatures whose kills count for it
    ct, cc = T("creature_template")
    creature_tpl = {r[cc["entry"]]: r for r in ct}
    credit_from = collections.defaultdict(list)
    for cid, r in creature_tpl.items():
        for k in ("KillCredit1", "KillCredit2"):
            target = r[cc[k]]
            if target:
                credit_from[target].append(cid)
    for target, (sources, _) in overrides.CREDIT_FROM.items():
        credit_from[target].extend(s for s in sources if s not in credit_from[target])
    # and where research found a credit bunny is earned (tools/overrides_found.py CREDIT_AT): at creatures here,
    # at objects once their spawns are read
    for target, ways in overrides_found.CREDIT_AT.items():
        credit_from[target].extend(eid for (kind, eid), _ in ways if kind == "n" and eid not in credit_from[target])
    # and creatures whose server script gives an objective's credit (tools/scripts_scan.py, KilledMonsterCredit or
    # RewardPlayerAndGroupAtEvent in the script: a dying Webbed Creature can free an Expedition Researcher)
    import scripts_scan
    got, goc = T("gameobject_template")
    script_entries = {"n": collections.defaultdict(list), "o": collections.defaultdict(list)}
    for cid, r in creature_tpl.items():
        if r[cc["ScriptName"]]:
            script_entries["n"][r[cc["ScriptName"]]].append(cid)
    for r in got:
        if r[goc["ScriptName"]]:
            script_entries["o"][r[goc["ScriptName"]]].append(r[goc["entry"]])
    itp, itc = T("instance_template")
    scripts_scan.use_instance_template({r[itc["script"]]: r[itc["map"]] for r in itp if r[itc["script"]]})
    script_acts = scripts_scan.acts() if scripts_scan.scripts_dir() else []
    objective_npcs = {r[qc["RequiredNpcOrGo%d" % i]] for r in quests.values() for i in range(1, 5)}
    for act in script_acts:
        for target in act.credits if act.kind == "n" else []:
            for cid in script_entries["n"].get(act.script, []) if target in objective_npcs else []:
                if cid != target and cid not in credit_from[target]:
                    credit_from[target].append(cid)
    # Credit a creature's script gives: smart_scripts action 33 ("killed monster") for the objective, or a spell
    # whose kill credit effect (90, 134) names it, cast by the script or hitting the creature (event 8), counting the
    # spells that trigger it. The script's creature is where to go; an action list (source type 9) is its owner's,
    # numbered owner * 100 + n. Gameobjects' scripts are left out: credit sources are creatures.
    ss_rows, ssc_ = T("smart_scripts")
    # every pass asks one graph who runs a script row and what sets it off (tools/smart.py)
    got_early, goc_early = T("gameobject_template")
    cr_guids, crc_guids = T("creature")
    go_guids, goc_guids = T("gameobject")
    smartg = smart.Graph(ss_rows, ssc_, set(creature_tpl), {r[goc_early["entry"]] for r in got_early},
                         {r[crc_guids["guid"]]: r[crc_guids["id1"]] for r in cr_guids},
                         {r[goc_guids["guid"]]: r[goc_guids["id"]] for r in go_guids})
    SPELL_KILL_CREDIT, SAI_KILLED_MONSTER, SAI_CASTS, SAI_SPELLHIT = {90, 134}, 33, {11, 85, 86, 134}, 8
    # a creature whose script turns it into the objective (action 36, the Felblood Initiates your Fel Siphon makes
    # Emaciated Felbloods) is one too
    SAI_UPDATE_TEMPLATE = 36
    sp_fmt = ["x"] * 234
    # ID, Effect 1-3, EffectMiscValue 1-3, EffectTriggerSpell 1-3 (fields 116-118; 113-115 are EffectMiscValueB) and
    # RequiresSpellFocus
    for i in (0, 71, 72, 73, 110, 111, 112, 116, 117, 118, 18):
        sp_fmt[i] = "i"
    credit_spell_for = collections.defaultdict(set)
    triggered_by = collections.defaultdict(set)
    SPELL_QUEST_COMPLETE, SPELL_QUEST_START = 16, 150
    spell_quests = set()
    # the spell focus a quest-complete spell is cast at (a Hakkari Bijou's, destroyed at the Altar of Zanza)
    complete_focus, complete_spells = collections.defaultdict(set), collections.defaultdict(set)
    for r in spell_rows("".join(sp_fmt)):
        for k in range(3):
            if r[2 + k] in SPELL_KILL_CREDIT and r[5 + k]:
                credit_spell_for[r[0]].add(r[5 + k])
            if r[8 + k]:
                triggered_by[r[8 + k]].add(r[0])
            if r[2 + k] in (SPELL_QUEST_COMPLETE, SPELL_QUEST_START) and r[5 + k]:
                spell_quests.add(r[5 + k])
            if r[2 + k] == SPELL_QUEST_COMPLETE and r[5 + k] and r[1]:
                complete_focus[r[5 + k]].add(r[1])
                complete_spells[r[5 + k]].add(r[0])
    # and the server's own links (spell_linked_spell: casting one spell casts another, as a Lunar Fireworks rocket
    # casts its kill credit), counted as triggering it
    for r in Rows("spell_linked_spell", a.cache):
        if r[0] > 0 and r[1] > 0:
            triggered_by[r[1]].add(r[0])
    # and the C++ spell scripts attached to spells (spell_script_names, tools/scripts_scan.py): the spells they cast
    # count as triggered, their kill credit as the spell's, and the items they hand over and creatures they summon as
    # made by it (Brann's Communicator casts Contact Brann, which summons him)
    import scripts_scan
    by_script = scripts_scan.spell_scripts() if scripts_scan.scripts_dir() else {}
    script_creates, script_summons = collections.defaultdict(set), collections.defaultdict(set)
    for r in Rows("spell_script_names", a.cache):
        spell, s = abs(r[0]), by_script.get(r[1])
        for cast in s.casts if s else []:
            triggered_by[cast].add(spell)
        credit_spell_for[spell].update(s.credits if s else [])
        script_creates[spell].update(s.items if s else [])
        script_summons[spell].update(s.summons if s else [])
    def to_casters(effects):
        """{spell: what it does} spread to every spell that casts or triggers it, directly or not (Spell.dbc's
        trigger effects, spell_linked_spell, C++ spell scripts): what casting each spell ends up doing."""
        out = collections.defaultdict(set)
        for spell, done in effects.items():
            todo, seen = [spell], {spell}
            while todo and done:
                s = todo.pop()
                out[s] |= done
                for p in triggered_by.get(s, set()) - seen:
                    seen.add(p)
                    todo.append(p)
        return out

    credited = to_casters(credit_spell_for)

    # a script run by one spawn (a negative entryorguid) counts as its creature's when the creature has few spawns:
    # Thassarian, who plays out Last Rites, yes; an ELM General Purpose Bunny, of which hundreds stand across
    # Northrend, no
    SPAWN_SCOPED_MAX = 3
    spawn_count = collections.Counter(r[crc_guids["id1"]] for r in cr_guids)

    object_spawn_count = collections.Counter(r[goc_guids["id"]] for r in go_guids)

    def script_runners(r):
        """The creatures ("n", entry) and objects ("o", entry) that run a script row (smart.Graph)."""
        out = []
        for o in smartg.owners(r):
            kind = o[0][-1]
            e = o[1] if o[0] in ("n", "o") else smartg.entry_of(o)
            few = (spawn_count if kind == "n" else object_spawn_count)[e] <= SPAWN_SCOPED_MAX if e else False
            if e and (o[0] in ("n", "o") or few) and (kind, e) not in out:
                out.append((kind, e))
        return out

    def script_creatures(r):
        """The creatures (by entry) that run a script row."""
        return [e for kind, e in script_runners(r) if kind == "n"]

    def script_owner(r):
        """The creature that runs a script row, when one alone does, else None."""
        owners = script_creatures(r)
        return owners[0] if len(owners) == 1 else None
    # only for objectives whose own creature never spawns (credit bunnies), so real targets keep their markers alone
    spawned_creatures = set()
    cr_early, crc_early = T("creature")
    for r in cr_early:
        spawned_creatures.update((r[crc_early["id1"]], r[crc_early["id2"]], r[crc_early["id3"]]))
    derived = 0
    for r in ss_rows:
        act = r[ssc_["action_type"]]
        targets = set()
        if act in (SAI_KILLED_MONSTER, SAI_UPDATE_TEMPLATE):
            targets.add(r[ssc_["action_param1"]])
        if act in SAI_CASTS:
            targets |= credited.get(r[ssc_["action_param1"]], set())
        if r[ssc_["event_type"]] == SAI_SPELLHIT:
            targets |= credited.get(r[ssc_["event_param1"]], set())
        # every creature that runs it (an action list two cauldron targets call is both theirs)
        for owner in script_creatures(r) if targets - spawned_creatures else ():
            for target in targets - spawned_creatures:
                if owner in creature_tpl and owner != target and owner not in credit_from[target]:
                    credit_from[target].append(owner)
                    derived += 1
    report.append("kill credit sources from creatures' scripts: %d" % derived)

    conds, condc = T("conditions")
    quest_conds = collections.defaultdict(lambda: collections.defaultdict(list))
    skipped_conds = collections.Counter()
    for r in conds:
        if r[condc["SourceTypeOrReferenceId"]] == 19:
            ctype = r[condc["ConditionTypeOrReference"]]
            qid = r[condc["SourceEntry"]]
            if qid in quests:
                # Types the client can't check become type 0, which passes, so an OR group stays an alternative
                kept = ctype in CONDITIONS
                quest_conds[qid][r[condc["ElseGroup"]]].append(
                    [ctype, r[condc["ConditionValue1"]], r[condc["ConditionValue2"]], r[condc["NegativeCondition"]]]
                    if kept else [0])
                if not kept:
                    skipped_conds[ctype] += 1
    report.append("quest conditions for %d quests; types passed as unknown: %s" % (len(quest_conds), dict(skipped_conds)))
    # Quest givers standing only in a phase of their own (creature.phaseMask without the base phase 1) show only to a
    # character with that phase's aura, which spell_area gives in the giver's area by quests' states: King Jokkum, at
    # Dun Niffelem once Forging an Alliance is taken. Each way to see every giver joins the quest's conditions as
    # QUESTSTATE rows; a giver with a way that needs no quest, or none found, adds nothing.
    phase_fmt = ["x"] * 234
    for i in (0, 95, 96, 97, 110, 111, 112):
        phase_fmt[i] = "i"
    phase_of = collections.Counter()
    for r in spell_rows("".join(phase_fmt)):
        for k in range(3):
            if r[1 + k] == SPELL_AURA_PHASE:
                phase_of[r[0]] |= r[4 + k]
    area_parent = {r[0]: r[2] for r in dbc.load(os.path.join(a.dbc, "AreaTable.dbc"), "iii" + "x" * 33)}
    phase_ways = collections.defaultdict(list)
    for spell, area, qstart, qend, aura, _, _, _, sstatus, estatus in Rows("spell_area", a.cache):
        if phase_of[spell] and not aura:
            way = ([[COND_QUESTSTATE, qstart, sstatus, 0]] if qstart else []) + \
                  ([[COND_QUESTSTATE, qend, estatus, 0]] if qend else [])
            phase_ways[area].append((phase_of[spell], way))
    giver_spawns = collections.defaultdict(list)
    for r in cr_early:
        giver_spawns[r[crc_early["id1"]]].append((r[crc_early["map"]], r[crc_early["position_x"]],
                                                  r[crc_early["position_y"]], r[crc_early["phaseMask"]]))

    def seen_ways(cid, qid):
        """The ways (lists of conditions, any one enough) a character sees every spawn of giver `cid`, else None
        when one needs no quest or isn't explained."""
        ways = []
        for m, x, y, mask in giver_spawns[cid]:
            area, found = areas.area_at(m, x, y) if m in areas.MAPS else 0, []
            while area and mask & 1 == 0:
                found += [w for pm, w in phase_ways[area] if pm & mask and all(c[1] != qid for c in w)]
                area = area_parent.get(area, 0)
            ways = None if ways is None or mask & 1 or not found or [] in found else ways + found
        return ways

    phase_gated = 0
    for qid in quests:
        givers = starters[qid][0] if qid in starters else []
        gates = [seen_ways(cid, qid) for cid in givers]
        gated = givers and not starters[qid][1] and None not in gates and all(gates)
        if gated:
            ways = list({repr(w): w for w in gates[0]}.values())
            old = [grp for _, grp in sorted(quest_conds[qid].items())] or [[]]
            quest_conds[qid] = {i: grp + w for i, (grp, w) in enumerate((g, w) for g in old for w in ways)}
            phase_gated += 1
    report.append("quests whose givers stand in a quest's phase: %d" % phase_gated)
    # Loot that drops only for a character meeting conditions (creature and object loot conditions): Corrupted Soul
    # Shards only with a Cenarion Beacon in the bags, Scourgestones only with the Argent Dawn Commission's aura, the
    # Ashenvale Hunt's trophies only once it's turned in. Each as (kind, value...) by its OR group (ElseGroup):
    # {item: {(group, need): loot entries}}, kinds as docs/DATA.md says (items, LOOT_NEEDS)
    loot_cond = collections.defaultdict(lambda: collections.defaultdict(set))
    for r in conds:
        ctype, neg = r[condc["ConditionTypeOrReference"]], r[condc["NegativeCondition"]]
        v1, v2 = r[condc["ConditionValue1"]], r[condc["ConditionValue2"]]
        need = (None if neg and ctype != COND_QUEST_NONE else
                (LOOT_HELD, v1, max(v2 or 1, 1)) if ctype == COND_ITEM else
                (LOOT_AURA, v1) if ctype == COND_AURA else
                (LOOT_REWARDED, v1) if ctype == COND_QUEST_REWARDED else
                (LOOT_TAKEN, v1) if ctype in (COND_QUEST_TAKEN, COND_QUEST_COMPLETE) else
                (LOOT_TAKEN_OR_DONE, v1) if ctype == COND_QUEST_NONE and neg else
                (LOOT_SKILL, v1, v2 or 0) if ctype == COND_SKILL else None)
        if need and r[condc["SourceTypeOrReferenceId"]] in (LOOT_COND_CREATURE, LOOT_COND_OBJECT):
            loot_cond[r[condc["SourceEntry"]]][(r[condc["ElseGroup"]], need)].add(
                (r[condc["SourceTypeOrReferenceId"]], r[condc["SourceGroup"]]))

    poi_rows, poic = T("quest_poi")
    pts_rows, ptc = T("quest_poi_points")
    poi_pts = collections.defaultdict(list)
    bad_points = 0
    for r in sorted(pts_rows, key=lambda r: (r[0], r[1], r[2])):
        x, y = r[ptc["X"]], r[ptc["Y"]]
        if abs(x) < 18000 and abs(y) < 18000:
            poi_pts[(r[ptc["QuestID"]], r[ptc["Idx1"]])].append((x, y))
        else:
            bad_points += 1
    report.append("POI points outside the world left out: %d" % bad_points)
    # A dungeon quest's area filed on a continent its dungeon isn't on, whose every point lies on the dungeon's own
    # spawns, is the dungeon's inside coordinates (The Madness Within's Immol'thar on Eastern Kingdoms, where they
    # fall in Alterac): left out. Areas there that aren't (a battlemaster, a giver in a city) stay.
    poi_area_map = {r[0]: r[1] for r in dbc.load(os.path.join(a.dbc, "AreaTable.dbc"), "ii" + "x" * 34)}
    poi_entrance = {r[0]: r[59] for r in dbc.load(os.path.join(a.dbc, "Map.dbc"), "i" * 58 + "fiff" + "i" * 4)}
    CELL = 60
    inside_cells = set()
    for rows_, cols in (T("creature"), T("gameobject")):
        for r in rows_:
            if r[cols["map"]] not in areas.MAPS:
                inside_cells.add((r[cols["map"]], int(r[cols["position_x"]] // CELL), int(r[cols["position_y"]] // CELL)))

    def on_inside(m, x, y):
        cx, cy = int(x // CELL), int(y // CELL)
        return any((m, cx + i, cy + j) in inside_cells for i in (-1, 0, 1) for j in (-1, 0, 1))

    misfiled = 0
    poi_for = collections.defaultdict(list)
    for r in sorted(poi_rows, key=lambda r: (r[0], r[1])):
        qid = r[poic["QuestID"]]
        sort = quests[qid][qc["QuestSortID"]] or 0 if qid in quests else 0
        inside = poi_area_map.get(sort) if sort > 0 else None
        pts = poi_pts.get((qid, r[poic["id"]]), [])
        wrong = (inside not in areas.MAPS and poi_entrance.get(inside) in areas.MAPS
                 and r[poic["MapID"]] in areas.MAPS and r[poic["MapID"]] != poi_entrance[inside]
                 and all(on_inside(inside, x, y) for x, y in pts))
        misfiled += 1 if qid in quests and pts and wrong else 0
        if qid in quests and not wrong:
            if pts:
                poi_for[qid].append([r[poic["ObjectiveIndex"]], r[poic["MapID"]], r[poic["WorldMapAreaId"]],
                                     r[poic["Floor"]], luawrite.pack_points(pts)])
    report.append("dungeon quest areas on a continent the dungeon isn't on, left out: %d" % misfiled)

    # Objectives a script completes (smart_scripts actions 15 and 26, "area explored or event happened" for the
    # quest in action_param1), from every creature or object that runs the row (smart.Graph: its own script, an
    # action list it calls): the Crystal Pylons of Un'Goro, done by choosing their gossip; Lorekeeper Lydros, at the
    # end of his story. A creature that runs it on its death (event 6, through links and list calls) is killed,
    # anything else is used or talked to. An action list an escort's walk runs is left out: the escort's done where
    # its walk ends (found below).
    SMART_COMPLETE, SMART_DEATH = {15, 26}, 6
    SMART_WALK_EVENTS = {40, 55, 56, 57, 58}
    scripted_for = collections.defaultdict(list)
    # A creature whose script acts only once it's near another (event 75, its param2 the other's entry) does its
    # part there: the summoned Common Kitten, following the player, offers its gossip only beside Winna Hazzard
    SAI_NEAR_CREATURE = 75
    near_of = {r[ssc_["entryorguid"]]: r[ssc_["event_param2"]] for r in ss_rows
               if r[ssc_["source_type"]] == 0 and r[ssc_["event_type"]] == SAI_NEAR_CREATURE and r[ssc_["event_param2"]]}
    scripted_near = {}
    from_lists = set()
    for r in smartg.with_action(SMART_COMPLETE):
        src, entry, qid = r[ssc_["source_type"]], r[ssc_["entryorguid"]], r[ssc_["action_param1"]]
        if src == 0 and entry in near_of:
            scripted_near[(qid, entry)] = near_of[entry]
        # its own events only: a champion's death setting data on Gurgthock, who credits the Ring of Blood, isn't
        # Gurgthock's death
        runners = script_runners(r)
        triggers = {root[ssc_["event_type"]] for root in smartg.roots(r) if set(script_runners(root)) & set(runners)}
        for kind, e in runners if not (src == 9 and triggers & SMART_WALK_EVENTS) else ():
            target = [e if kind == "n" else -e, 1 if kind == "n" and SMART_DEATH in triggers else 0]
            if target not in scripted_for[qid]:
                scripted_for[qid].append(target)
                if src == 9:
                    from_lists.add((qid, e))
    # and those the server's C++ completes (tools/overrides.py SCRIPTED_BY: An Apexis Relic's relics)
    for qid, (kind, oid, _) in overrides.SCRIPTED_BY.items():
        target = [oid if kind == "n" else -oid, 0]
        if target not in scripted_for[qid]:
            scripted_for[qid].append(target)
    # Gossip options the server's C++ offers only while a quest is in progress (tools/scripts_scan.py), offered to
    # the quest's faction, and the creatures and objects whose scripts offer them. An owner whose script credits the
    # quest itself is where its event is done: Shaman Vekjik's peace offering, Varian's call to the Undercity.
    gmo, gmoc = T("gossip_menu_option")
    option_texts = {(r[gmoc["MenuID"]], r[gmoc["OptionID"]]): (r[gmoc["OptionText"]] or "").replace("''", "'")
                    for r in gmo}
    ALLIANCE_RACES, HORDE_RACES = 1101, 690

    def offered(step):
        races = (quests[step.quest][qc["AllowableRaces"]] or 0) if step.quest in quests else None
        side = {"A": ALLIANCE_RACES, "H": HORDE_RACES}.get(step.side)
        return races is not None and (not side or not races or bool(races & side))
    gossip_steps = [s for s in scripts_scan.gossips(lambda m, o: option_texts.get((m, o))) if offered(s)] \
        if scripts_scan.scripts_dir() else []
    for step in gossip_steps:
        for eid in script_entries[step.kind].get(step.script, []) if step.completes else []:
            target = [eid if step.kind == "n" else -eid, 0]
            if target not in scripted_for[step.quest]:
                scripted_for[step.quest].append(target)
    # and a script completing the quest when its owner is clicked or talked to while the quest is in progress (the
    # Tablet of Theka for The Spider God)
    clicked = 0
    for qid, kind, script, _ in scripts_scan.click_credits() if scripts_scan.scripts_dir() else []:
        for eid in script_entries[kind].get(script, []):
            target = [eid if kind == "n" else -eid, 0]
            if target not in scripted_for[qid]:
                scripted_for[qid].append(target)
                clicked += 1
    report.append("quests a script completes when its creature or object is clicked: %d" % clicked)
    # and a quest a spell completes at a spell focus, with no objective, area trigger or log line to say where: done
    # at the focus objects (A Bijou for Zanza: a Hakkari Bijou destroyed at the Altar of Zanza). One with a log line
    # (Winterhoof Cleansing) gets field 39 below.
    focus_spawns, focus_reach = collections.defaultdict(list), {}
    for r in got:
        if r[goc["type"]] == GO_SPELL_FOCUS and r[goc["Data0"]]:
            focus_spawns[r[goc["Data0"]]].append(r[goc["entry"]])
            focus_reach[r[goc["entry"]]] = r[goc["Data1"]]
    at_focus = 0
    for qid, focuses in complete_focus.items():
        r = quests.get(qid)
        bare = r is not None and not any(r[qc["RequiredNpcOrGo%d" % i]] for i in range(1, 5)) \
            and not any(r[qc["RequiredItemId%d" % i]] for i in range(1, 7)) \
            and not triggers_for.get(qid) and not scripted_for.get(qid) and not (r[qc["AreaDescription"]] or "").strip()
        objs = sorted(o for f in focuses for o in focus_spawns.get(f, [])) if bare else []
        scripted_for[qid] += [[-oid, 0] for oid in objs]
        at_focus += 1 if objs else 0
    report.append("quests a spell completes at a spell focus, done at its objects: %d" % at_focus)
    # Emotes a quest has players make at a creature, {[quest] = {[creature] = {command, talk}}}: smart_scripts'
    # receive-emote event whose row, the rows linked from it or an action list it calls gives kill credit or
    # completes the quest (the Hallow's End innkeepers' /chicken), and creature scripts' ReceiveEmote handlers
    # (tools/scripts_scan.py: "Plucky" Johnson's /beckon, after which he talks). One that credits the quest makes the
    # creature where its event is done.
    SAI_RECEIVE_EMOTE, SAI_KILL_CREDIT = 22, 33
    emote_names = scripts_scan.text_emotes() if scripts_scan.scripts_dir() else {}
    quests_needing = collections.defaultdict(set)
    for qid, r in quests.items():
        for i in range(1, 5):
            if (r[qc["RequiredNpcOrGo%d" % i]] or 0) > 0:
                quests_needing[r[qc["RequiredNpcOrGo%d" % i]]].add(qid)
    emote_steps = collections.defaultdict(dict)
    # rows that credit or complete a quest, set off by an emote at a creature (smart.Graph's roots: through links
    # and action lists)
    for x in smartg.with_action({SAI_KILL_CREDIT} | SMART_COMPLETE):
        action, param = x[ssc_["action_type"]], x[ssc_["action_param1"]]
        qids = quests_needing.get(param, set()) if action == SAI_KILL_CREDIT else {param} & set(quests)
        for root in smartg.roots(x) if qids else []:
            name = emote_names.get(root[ssc_["event_param1"]])
            for entry in script_creatures(root) if root[ssc_["event_type"]] == SAI_RECEIVE_EMOTE and name else []:
                for qid in qids:
                    emote_steps[qid][entry] = [name, 0]
                    target = [entry, 0]
                    if action in SMART_COMPLETE and target not in scripted_for[qid]:
                        scripted_for[qid].append(target)
    # a quest a creature only offers after an emote (a chicken's CLUCK! after a /chicken) gets no giver marker
    script_emotes = scripts_scan.emotes() if scripts_scan.scripts_dir() else []
    offered_by_emote = {e.quest for e in script_emotes if e.offers}
    for e in [e for e in script_emotes if not e.offers]:
        for eid in script_entries["n"].get(e.script, []) if e.quest in quests else []:
            emote_steps[e.quest][eid] = [e.emote, 1 if e.talk else 0]
            if e.credits and [eid, 0] not in scripted_for[e.quest]:
                scripted_for[e.quest].append([eid, 0])

    # Quests no one can do: a minimum level no character reaches (255, AzerothCore's mark for a removed quest), or
    # nothing gives them, nothing takes them in and nothing else completes them (a seasonal relation, an area
    # trigger, a spell's quest-complete or quest-start effect as the Candy Buckets use, a script). They're marked
    # unavailable like the flagged ones.
    SAI_ADD_QUEST = 7
    script_quests = {r[ssc_["action_param1"]] for r in ss_rows if r[ssc_["action_type"]] == SAI_ADD_QUEST}
    dead_quests = {qid for qid, r in quests.items()
                   if r[qc["MinLevel"]] == 255
                   or not (qid in starters or qid in start_items or qid in enders or qid in seasonal_event
                           or qid in triggers_for or qid in spell_quests or qid in script_quests
                           or scripted_for.get(qid))}
    report.append("quests no one can do (nothing gives, takes in or completes them, or level 255): %d"
                  % len(dead_quests))

    # Quest records (layout: docs/DATA.md)
    need_npcs, need_objects, need_items = set(), set(), set()
    out_quests = {}
    item_sided = 0
    for qid, r in sorted(quests.items()):
        g = lambda c: r[qc[c]]
        flags = 0
        qflags, sflags = g("Flags") or 0, ad(qid, "SpecialFlags")
        sort = g("QuestSortID") or 0
        repeatable = bool(sflags & QSF_REPEATABLE)
        for cond, bit in ((qflags & QF_DAILY, "DAILY"), (qflags & QF_WEEKLY, "WEEKLY"), (repeatable, "REPEATABLE"),
                          (sort < 0 and -sort in SEASONAL_SORTS and not repeatable, "SEASONAL"),
                          (sflags & QSF_MONTHLY, "MONTHLY"), (g("TimeAllowed"), "TIMED"),
                          (qflags & QF_AUTOCOMPLETE or g("QuestType") == 0, "AUTOCOMPLETE"),
                          (qflags & QF_TRACKING, "TRACKING"),
                          (qflags & QF_UNAVAILABLE or qid in dead_quests, "UNAVAILABLE"), (sflags & QSF_DF, "DUNGEON_FINDER"),
                          (sflags & QSF_EXPLORE, "EXPLORE"), (qflags & QF_PVP, "PVP"), (sflags & QSF_CAST, "CAST"),
                          (sflags & QSF_AUTO_ACCEPT, "AUTO_ACCEPT"),
                          (qid in overrides.NO_GIVER_MARKER or qid in offered_by_emote, "NO_GIVER_MARKER"),
                          (sflags & QSF_EXPLORE and (g("AreaDescription") or "").strip(), "EVENT_LINE")):
            if cond:
                flags |= F[bit]
        npc_obj = []
        for i in range(1, 5):
            oid, cnt = g("RequiredNpcOrGo%d" % i), g("RequiredNpcOrGoCount%d" % i)
            if oid:
                # The slot (0-3) is what quest_poi.ObjectiveIndex refers to
                entry = [oid, cnt, i - 1]
                if oid > 0:
                    need_npcs.add(oid)
                    for alt in credit_from.get(oid, []):
                        entry.append(alt)
                        need_npcs.add(alt)
                else:
                    need_objects.add(-oid)
                npc_obj.append(entry)
        item_obj = []
        for i in range(1, 7):
            iid, cnt = g("RequiredItemId%d" % i), g("RequiredItemCount%d" % i)
            if iid:
                item_obj.append([iid, cnt, i + 3])
                need_items.add(iid)
        for i in range(1, 5):
            iid = g("ItemDrop%d" % i)
            if iid:
                need_items.add(iid)
        for sid, _ in scripted_for.get(qid, []):
            if sid > 0:
                need_npcs.add(sid)
            else:
                need_objects.add(-sid)
            if (qid, sid) in scripted_near:
                need_npcs.add(scripted_near[(qid, sid)])
        st, en = starters.get(qid, ([], [])), enders.get(qid, ([], []))
        # A quest only items start, each dropping for one faction only (item_template.FlagsExtra 1 Horde, 2
        # Alliance: the Moss-twined Heart), is that faction's
        races = g("AllowableRaces") or 0
        sides = {items_all[i][ic["FlagsExtra"]] & ITEM_SIDE_FLAGS for i in start_items.get(qid, [])}
        if not races and not st[0] and not st[1] and len(sides) == 1:
            races = ITEM_SIDE_RACES.get(sides.pop(), 0)
            item_sided += races != 0
        need_npcs.update(st[0], en[0])
        need_objects.update(st[1], en[1])
        need_items.update(start_items.get(qid, []))
        src_item = g("StartItem") or 0
        if src_item:
            need_items.add(src_item)
        max_rep = []
        if ad(qid, "RequiredMaxRepFaction"):
            max_rep += [ad(qid, "RequiredMaxRepFaction"), ad(qid, "RequiredMaxRepValue")]
        if g("RequiredFactionId2"):
            max_rep += [g("RequiredFactionId2"), g("RequiredFactionValue2")]
        conds_q = [grp for _, grp in sorted(quest_conds.get(qid, {}).items())]
        # fields by name (records.Quest, laid out by Fields.lua's NS.Q); later passes fill the rest the same way
        rec = records.Quest()
        rec.NAME, rec.LEVEL, rec.MIN_LEVEL, rec.MAX_LEVEL, rec.SORT = \
            g("LogTitle"), g("QuestLevel"), g("MinLevel") or 0, ad(qid, "MaxLevel"), sort
        rec.RACES, rec.CLASSES, rec.FLAGS = races, ad(qid, "AllowableClasses"), flags
        rec.START_NPCS, rec.START_OBJECTS, rec.START_ITEMS, rec.END_NPCS, rec.END_OBJECTS = \
            st[0], st[1], start_items.get(qid, []), en[0], en[1]
        rec.PREV, rec.PREV_CHAIN, rec.NEXT_CHAIN = prev.get(qid, []), prev_chain.get(qid, []), g("RewardNextQuest") or 0
        rec.EXCLUSIVE, rec.BREADCRUMB_FOR = ad(qid, "ExclusiveGroup"), ad(qid, "BreadcrumbForQuestId")
        rec.SKILL, rec.SKILL_POINTS = ad(qid, "RequiredSkillID"), ad(qid, "RequiredSkillPoints")
        rec.MIN_REP_FACTION, rec.MIN_REP_VALUE, rec.MAX_REP = \
            ad(qid, "RequiredMinRepFaction"), ad(qid, "RequiredMinRepValue"), max_rep
        rec.NPC_OBJECTIVES, rec.ITEM_OBJECTIVES, rec.TRIGGERS, rec.EVENT = \
            npc_obj, item_obj, triggers_for.get(qid, []), seasonal_event.get(qid, 0)
        rec.CONDITIONS, rec.SOURCE_ITEM, rec.POI, rec.TYPE = \
            conds_q, src_item, poi_for.get(qid, []), g("QuestInfoID") or 0
        out_quests[qid] = rec
    report.append("quests only one faction's items start, kept to that faction: %d" % item_sided)

    # Reputation goals: a quest done once the character reaches a standing with a faction (RequiredFactionId1 and
    # RequiredFactionValue1: Gelkis Alliance, Friendly with the Gelkis Clan Centaur), and the creatures whose kills
    # raise it (creature_onkill_reputation: Magram centaurs, +20 Gelkis each), which become that goal's kill stops.
    # A kill raises the standing only up to the top of its MaxStanding rank (5: Honored, 20999 for the Magram).
    # Misc `repKills`: {[faction] = {creature, reputation per kill, highest standing it raises, ...}}.
    rep_goal = {}
    for qid in out_quests:
        r = quests[qid]
        faction, value = r[qc["RequiredFactionId1"]] or 0, r[qc["RequiredFactionValue1"]] or 0
        if faction and value > 0:
            rep_goal[qid] = [faction, value]
    # Two goal factions are rivals when kills raising one lower the other (Gelkis and Magram): a route works toward
    # one only. Misc `repRivals`: {[faction] = {faction, ...}}.
    goal_factions = {g[0] for g in rep_goal.values()}
    # the highest standing in each rank, Hated to Exalted (AzerothCore's ReputationMgr::ReputationRankToStanding)
    RANK_TOP = [-6001, -3001, -1, 2999, 8999, 20999, 41999, 42999]
    out_rep_kills, out_rep_rivals = collections.defaultdict(list), collections.defaultdict(set)
    for r in Rows("creature_onkill_reputation", a.cache):
        # (creature, faction 1, faction 2, max standing 1, team award 1, value 1, max standing 2, team award 2, value 2)
        pairs = ((r[1], r[5], r[3]), (r[2], r[8], r[6]))
        for faction, value, cap in pairs:
            if faction in goal_factions and value > 0:
                out_rep_kills[faction] += [r[0], round(value), RANK_TOP[min(cap, 7)]]
                need_npcs.add(r[0])
                out_rep_rivals[faction] |= {f for f, v, _ in pairs if f in goal_factions and v < 0}
    out_rep_kills = dict(out_rep_kills)
    out_rep_rivals = {f: sorted(r) for f, r in out_rep_rivals.items() if r}
    report.append("quests with a reputation goal: %d, factions whose kills raise one: %d, with rivals: %d"
                  % (len(rep_goal), len(out_rep_kills), len(out_rep_rivals)))
    # A side picked by a faction's standing (tools/overrides.py SIDE_FACTIONS: Frenzyheart or the Oracles): its quests
    # are those rewarding that faction's reputation, but for the ones leading up to the choice, which every side
    # does. Misc `sideLines`: {[quest that picks the side] = {quest, ...}}.
    before_choice = set()
    pending = [q for q in overrides.SIDE_FACTIONS if q in quests]
    while pending:
        q = pending.pop()
        for p in [abs(x) for x in prev.get(q, ())] + list(prev_chain.get(q, ())):
            if p not in before_choice:
                before_choice.add(p)
                pending.append(p)
    reward_cols = [(qc["RewardFactionID%d" % k], qc["RewardFactionValue%d" % k]) for k in range(1, 6)]
    out_side_lines = {}
    for start, (faction, _) in overrides.SIDE_FACTIONS.items():
        line = [qid for qid in sorted(out_quests) if qid != start and qid not in before_choice
                and any(quests[qid][f] == faction and (quests[qid][v] or 0) > 0 for f, v in reward_cols)]
        if line:
            out_side_lines[start] = line
    report.append("sides picked by a faction's standing: %d, their quests: %d"
                  % (len(out_side_lines), sum(len(v) for v in out_side_lines.values())))

    # Item sources
    ref_rows = Rows("reference_loot_template", a.cache)
    refs = collections.defaultdict(list)
    for r in ref_rows:
        refs[r[0]].append(r)

    def expand(loot_rows, keep):
        """entry -> {item: chance%} for items in keep, following one level of reference loot."""
        out = collections.defaultdict(dict)
        for r in loot_rows:
            entry, item, ref, chance = r[0], r[1], r[2], r[3] or 0
            if ref:
                for rr in refs.get(ref, []):
                    if rr[1] in keep and not rr[2]:
                        c = (chance or 100) * (rr[3] or 0) / 100
                        out[entry][rr[1]] = max(out[entry].get(rr[1], 0), c)
            elif item in keep:
                out[entry][item] = max(out[entry].get(item, 0), abs(chance))
        return out

    # Objective items made by using another item (an Etched Phial filled at a moonwell): the item's on-use spell
    # creates the objective item (Spell.dbc's create-item effects), and its spell focus says which objects it has
    # to be used at. The item it's made from comes into the data with its own sources.
    # A spell whose aura makes an item if its target dies with it on (Spell.dbc aura 86, the Burning Gem's Capture
    # Spirit, as Drain Soul does) makes it too: used on a creature, then the creature killed
    spell_fmt = ["x"] * 234
    for i in (0, 18, 71, 72, 73, 95, 96, 97, 107, 108, 109, 110, 111, 112):
        spell_fmt[i] = "i"
    creates, spell_focus, focus_of = {}, {}, {}
    suicide_spells, death_item_spells, befriending_spells = set(), set(), {}
    hides, reveals = {}, {}
    for r in spell_rows("".join(spell_fmt)):
        focus_of[r[0]] = r[1]
        for aura, out in ((AURA_INVISIBILITY, hides), (AURA_INVISIBILITY_DETECT, reveals)):
            if aura in r[5:8]:
                out[r[0]] = {r[11 + k] for k in range(3) if r[5 + k] == aura}
        if SPELL_INSTAKILL in r[2:5]:
            suicide_spells.add(r[0])
        made = {r[8 + k] for k in range(3) if r[2 + k] in SPELL_CREATE_ITEM and r[8 + k]}
        dies = {r[8 + k] for k in range(3) if r[5 + k] == AURA_CHANNEL_DEATH_ITEM and r[8 + k]}
        if dies:
            death_item_spells.add(r[0])
        if AURA_FORCE_REACTION in r[5:8]:
            # the factions (Faction.dbc) it befriends, its effects' misc values
            befriending_spells[r[0]] = {r[11 + k] for k in range(3) if r[5 + k] == AURA_FORCE_REACTION}
        if made | dies:
            creates[r[0]], spell_focus[r[0]] = made | dies, r[1]
    # what a spell's own loot gives (spell_loot_template: an Inscription tarot spell's Darkmoon cards) is made by it
    for r in Rows("spell_loot_template", a.cache):
        if r[1]:
            script_creates[r[0]].add(r[1])
    for spell, items in script_creates.items():
        if items:
            creates[spell] = creates.get(spell, set()) | items
            spell_focus.setdefault(spell, focus_of.get(spell, 0))
    objective_items ={o[0] for rec in out_quests.values() for o in rec.ITEM_OBJECTIVES}
    made_from, made_by_spell = {}, {}
    for maker, r in items_all.items():
        for k in range(1, 6):
            spell = r[ic["spellid_%d" % k]]
            if spell and r[ic["spelltrigger_%d" % k]] == ITEM_SPELL_ON_USE:
                for made in creates.get(spell, set()) & objective_items:
                    if made != maker and made not in made_from:
                        made_from[made] = (maker, spell_focus[spell])
                        made_by_spell[made] = spell
    # The creatures an item is used on to make another (the Empty Cursed Ooze Jar on Cursed Oozes): the targets its
    # spell's conditions allow (types 13 and 17, a creature entry). A death-item spell has none, so its creatures
    # are those the quest's text names ("one of the Burning Blade", "the Infernals found in Desolace") standing in
    # the quest's objective areas, leaving out its own givers and turn-ins
    COND_SPELL_TARGETS, COND_OBJECT_ENTRY, TYPEID_UNIT = (13, 17), 31, 3
    spell_targets = collections.defaultdict(set)
    for r in conds:
        if (r[condc["SourceTypeOrReferenceId"]] in COND_SPELL_TARGETS
                and r[condc["ConditionTypeOrReference"]] == COND_OBJECT_ENTRY
                and r[condc["ConditionValue1"]] == TYPEID_UNIT and r[condc["ConditionValue2"]]
                and not r[condc["NegativeCondition"]]):
            spell_targets[r[condc["SourceEntry"]]].add(r[condc["ConditionValue2"]])
    poi_map_of = {(r[poic["QuestID"]], r[poic["id"]]): r[poic["MapID"]] for r in poi_rows}
    needed_by = collections.defaultdict(list)
    for qid, rec in out_quests.items():
        for o in rec.ITEM_OBJECTIVES:
            needed_by[o[0]].append(qid)

    def named_in_text(qid):
        r = quests[qid]
        text = " ".join(str(r[qc[k]] or "") for k in ("QuestDescription", "LogDescription")).lower()
        areas_ = [(poi_map_of[key], x, y) for key, pts_ in poi_pts.items() if key[0] == qid and key in poi_map_of
                  for x, y in pts_]
        own = set(out_quests[qid].START_NPCS or []) | set(out_quests[qid].END_NPCS or [])
        found = set()
        for row in cr_early if areas_ else []:
            cid = row[crc_early["id1"]]
            # near the quest's areas first (cheap), then named in its text
            near = cid not in found and cid in creature_tpl and cid not in own and any(
                m == row[crc_early["map"]] and math.hypot(x - row[crc_early["position_x"]],
                                                          y - row[crc_early["position_y"]]) < 400
                for m, x, y in areas_)
            name = creature_tpl[cid][cc["name"]].lower().split() if near else []
            # the whole name, its first words ("Burning Blade" of a Burning Blade Adept) or its last ("Infernals")
            says = [" ".join(name[:n]) for n in range(len(name), 1, -1)] + name[-1:]
            if near and any(re.search(r"\b%ss?\b" % re.escape(s), text) for s in says):
                found.add(cid)
        return found

    used_on, kill_after_use = {}, set()
    for made, (maker, focus) in made_from.items():
        spell = made_by_spell.get(made)
        cids = set(spell_targets.get(spell, ()))
        if spell in death_item_spells:
            kill_after_use.add(maker)
            for qid in needed_by[made] if not cids else []:
                cids |= named_in_text(qid)
        if cids and not focus:
            used_on[made] = sorted(cids)
            need_npcs.update(cids)
    report.append("objective items used on creatures: %d (%d by the quest's text), then killed: %d" % (
        len(used_on), sum(1 for m in used_on if not spell_targets.get(made_by_spell[m])), len(kill_after_use)))
    # Objective items the server's code hands over once something is used at a place (the Silver Totem of Aquementas:
    # Aquementas gives it after the Book of Aquor summons him at the circle in Tanaris): an item the quest gives, or
    # its starting item holds, whose on-use spell needs a spell focus is used there. Only for items nothing makes;
    # in game, only while nothing else is known to give the item either.
    used_at_place = []
    # an item already known to make another objective (Fragments of the Past's Empty Water Vial) isn't also how the
    # others are got
    makers = {maker for maker, _ in made_from.values()}
    item_contents = collections.defaultdict(set)
    for r in Rows("item_loot_template", a.cache):
        item_contents[r[0]].add(r[1])
    for qid, rec in sorted(out_quests.items()):
        given = {rec.SOURCE_ITEM} | item_contents.get(rec.SOURCE_ITEM, set()) if rec.SOURCE_ITEM else set()
        for o in rec.ITEM_OBJECTIVES:
            for maker in sorted(given - {o[0]} - makers):
                r = items_all.get(maker)
                for k in range(1, 6):
                    spell = r and r[ic["spellid_%d" % k]]
                    if spell and r[ic["spelltrigger_%d" % k]] == ITEM_SPELL_ON_USE and focus_of.get(spell) \
                            and o[0] not in made_from:
                        made_from[o[0]] = (maker, focus_of[spell])
                        used_at_place.append((qid, o[0], maker))
    need_items.update(maker for maker, _ in made_from.values())
    # A quest with a log line that a spell completes at a spell focus (Grim Message: Nimboya's Laden Pike, driven in
    # within 100 yards of a "Witherbark Village" object): {yards, item, maker, objects...}. The item casts the spell;
    # the maker is the item the giver hands over when using that makes it (Nimboya's Pike, with 20 skulls).
    casts = collections.defaultdict(set)
    for iid, r in items_all.items():
        for k in range(1, 6):
            if r[ic["spellid_%d" % k]] and r[ic["spelltrigger_%d" % k]] == ITEM_SPELL_ON_USE:
                casts[r[ic["spellid_%d" % k]]].add(iid)
    quest_focus = {}
    for qid, focuses in complete_focus.items():
        rec = out_quests.get(qid)
        lined = rec is not None and rec.FLAGS & F["EVENT_LINE"] and not rec.TRIGGERS and not scripted_for.get(qid)
        objs = sorted(o for f in focuses for o in focus_spawns.get(f, []) if object_spawn_count[o]) if lined else []
        if objs:
            users = set().union(*(casts[s] for s in complete_spells[qid]))
            given = rec.SOURCE_ITEM
            item = given if given in users else (min(users) if len(users) == 1 else 0)
            maker = given if item and item != given and any(
                item in creates.get(items_all[given][ic["spellid_%d" % k]], ()) for k in range(1, 6)
                if given in items_all) else 0
            quest_focus[qid] = [min(focus_reach[o] for o in objs), item, maker] + objs
            need_objects.update(objs)
            need_items.update(i for i in (item, maker) if i)
    report.append("quests with a log line a spell completes at a spell focus: %d" % len(quest_focus))
    # Disguises: an item the quest gives, or the container it gives holds, whose on-use spell makes a faction treat
    # the character as friendly (Nathanos' Ruse's Rotten Apple, in Nathanos' Chest: Scarlet Illusion, without which
    # Crusader Lord Valdelmar attacks rather than taking the command): {item, spell}
    disguises = {}
    for qid, rec in sorted(out_quests.items()):
        given = {rec.SOURCE_ITEM} | item_contents.get(rec.SOURCE_ITEM, set()) if rec.SOURCE_ITEM else set()
        for item in sorted(given):
            r = items_all.get(item)
            for k in range(1, 6):
                spell = r and r[ic["spellid_%d" % k]]
                if spell in befriending_spells and r[ic["spelltrigger_%d" % k]] == ITEM_SPELL_ON_USE \
                        and qid not in disguises:
                    disguises[qid] = [item, spell]
    report.append("quests whose own item disguises the character: %d" % len(disguises))
    # ...and the quests after one whose giver or turn-in belongs to the faction it befriends (Emberstrife gives and
    # takes The Test of Skulls quests only from those wearing The Black Dragonflight's Amulet of Draconic Subversion,
    # handed over by Emberstrife before them): {item, spell, at}, at 1 the pickup, 2 the turn-in, 3 both. A quest's
    # own disguise counts for all of its stops.
    templates = {r[0]: r for r in dbc.load(os.path.join(a.dbc, "FactionTemplate.dbc"), "i" * 14)}
    followers = collections.defaultdict(set)
    for qid, rec in out_quests.items():
        for p in set(rec.PREV or []) | set(rec.PREV_CHAIN or []):
            followers[abs(p)].add(qid)

    def of_faction(npcs, factions):
        return any(creature_tpl.get(n) is not None
                   and templates.get(creature_tpl[n][cc["faction"]], (0, 0))[1] in factions for n in npcs or [])

    carried = 0
    for qid, (item, spell) in sorted(list(disguises.items())):
        factions = befriending_spells[spell]
        seen, todo = {qid}, list(followers.get(qid, ()))
        while todo:
            f = todo.pop()
            if f not in seen:
                seen.add(f)
                todo.extend(followers.get(f, ()))
                rec = out_quests[f]
                at = (1 if of_faction(rec.START_NPCS, factions) else 0) | \
                    (2 if of_faction(rec.END_NPCS, factions) else 0)
                if at and f not in disguises:
                    disguises[f] = [item, spell, at]
                    carried += 1
    need_items.update(d[0] for d in disguises.values())
    report.append("later quests at a disguise's faction, carrying it on: %d" % carried)
    # Credit bunnies an item's on-use spell credits (Silithid Eggs fed to a Venomhide Hatchling), or the spell a
    # recipe teaches (Pilgrim's Bounty's Spice Bread Stuffing proxy, credited for learning the recipe): the objective
    # creature never spawns, so the item stands in, got from its own sources and used at its spell focus, or
    # anywhere when it has none
    npc_objectives = {o[0] for rec in out_quests.values() for o in (rec.NPC_OBJECTIVES or []) if o[0] > 0}
    credit_from_item = {}
    for maker in sorted(items_all):
        r = items_all[maker]
        for k in range(1, 6):
            spell = r[ic["spellid_%d" % k]]
            if spell and r[ic["spelltrigger_%d" % k]] in (ITEM_SPELL_ON_USE, ITEM_SPELL_LEARN):
                for target in (credited.get(spell, set()) & npc_objectives) - spawned_creatures:
                    if target not in credit_from_item:
                        # learning a recipe happens anywhere, whatever the recipe's own spell needs to be cast at
                        learned = r[ic["spelltrigger_%d" % k]] == ITEM_SPELL_LEARN
                        credit_from_item[target] = (maker, 0 if learned else focus_of.get(spell, 0))
    need_items.update(maker for maker, _ in credit_from_item.values())

    object_tpl = {r[goc["entry"]]: r for r in got}
    # What opening an object takes, from its lock (Lock.dbc): any one of a key item {0, item} or a profession at a
    # skill level {skill line, value}. Nil when anyone can open it, which is also so when one of its ways needs
    # neither (a plain "open").
    lock_ways = {}
    for r in dbc.load(os.path.join(a.dbc, "Lock.dbc"), "i" * 33):
        ways, free = [], False
        for k in range(8):
            kind, index, skill = r[1 + k], r[9 + k], r[17 + k]
            if kind == LOCK_KEY_ITEM and index:
                ways.append([0, index])
            elif kind == LOCK_KEY_SKILL and index in LOCK_SKILL_LINE:
                ways.append([LOCK_SKILL_LINE[index], skill])
            elif kind == LOCK_KEY_SKILL:
                free = True
        lock_ways[r[0]] = ways if ways and not free else None

    def object_lock(oid):
        r = object_tpl.get(oid)
        field = r and LOCK_FIELD.get(r[goc["type"]])
        return lock_ways.get(r[goc[field]]) if field else None
    # the keys of objects a quest sends players to (objectives, quest givers, objects that drop objective items), so
    # where each key comes from is known too
    chest_of = collections.defaultdict(list)
    for oid, r in object_tpl.items():
        if r[goc["type"]] in (3, 25) and r[goc["Data1"]]:
            chest_of[r[goc["Data1"]]].append(oid)
    quest_objects = set(need_objects)
    for r in Rows("gameobject_loot_template", a.cache):
        if r[1] in objective_items:
            quest_objects.update(chest_of.get(r[0], []))
    for oid in quest_objects:
        need_items.update(way[1] for way in object_lock(oid) or [] if way[0] == 0)
    # What using an item takes besides the item (its on-use spell's reagents and tools, Spell.dbc): {item, count}, a
    # tool's count 0 since it's kept. They come into the data with their own sources, so a route gets them first.
    needs_fmt = ["x"] * 234
    for i in [0, 50, 51] + list(range(52, 68)) + [71, 72, 73, 110, 111, 112]:
        needs_fmt[i] = "i"
    SUMMON_EFFECTS = {28, 41, 42, 56, 74, 75, 76, 87, 112}
    spell_needs, spell_summoned, spell_sends = {}, collections.defaultdict(set), collections.defaultdict(set)
    # effects that summon an object: Trans Door, Summon Object Wild and the four slot summons
    OBJECT_SUMMON_EFFECTS = {50, 76, 104, 105, 106, 107}
    spell_places = collections.defaultdict(set)
    for r in spell_rows("".join(needs_fmt)):
        needs = [[r[3 + k], r[11 + k] or 1] for k in range(8) if r[3 + k] > 0] + [[t, 0] for t in r[1:3] if t > 0]
        if needs:
            spell_needs[r[0]] = needs
        for k in range(3):
            if r[19 + k] in SUMMON_EFFECTS and r[22 + k] > 0:
                spell_summoned[r[0]].add(r[22 + k])
            if r[19 + k] in OBJECT_SUMMON_EFFECTS and r[22 + k] > 0:
                spell_places[r[0]].add(r[22 + k])
            if r[19 + k] == 61 and r[22 + k] > 0:
                spell_sends[r[0]].add(r[22 + k])
    # a spell that sends an event summons what the event's script does (Summon Terokk's event 15014)
    ers, ersc = T("event_scripts")
    event_summons = collections.defaultdict(set)
    for r in ers:
        if r[ersc["command"]] == 10:
            event_summons[r[ersc["id"]]].add(r[ersc["datalong"]])
    for spell, events in spell_sends.items():
        for e in events:
            spell_summoned[spell] |= event_summons.get(e, set())
    for spell, cids in script_summons.items():
        spell_summoned[spell] |= cids

    def use_needs(iid):
        r = items_all.get(iid)
        needs = []
        for k in range(1, 6):
            spell = r and r[ic["spellid_%d" % k]]
            if spell and r[ic["spelltrigger_%d" % k]] == ITEM_SPELL_ON_USE:
                needs += [n for n in spell_needs.get(spell, []) if n[0] != iid and n not in needs]
        # and what the server's code checks for when it's used (tools/overrides.py SCRIPT_NEEDS), or what the
        # creature script handing over the item it makes checks the player holds (Aquementas gives the totem the
        # Book of Aquor makes only with the claws and the heart, tools/scripts_scan.py)
        needs += [list(n) for n in overrides.SCRIPT_NEEDS.get(("i", iid), ([], ""))[0] if list(n) not in needs]
        needs += [list(n) for n in hands_over_needs.get(iid, []) if list(n) not in needs]
        return needs or None
    hands_over_needs = collections.defaultdict(list)
    for act in script_acts:
        for made in act.stores if act.kind == "n" else []:
            maker = made_from.get(made, (None,))[0]
            hands_over_needs[maker] += [n for n in act.needs if n[0] not in (maker, made)] if maker else []
    for iid in list(need_items):
        need_items.update(n[0] for n in use_needs(iid) or [])
    # what targets need held before the server's code lets them happen: {n = {[creature] = needs}, o = {...}}
    out_script_needs = {"n": {}, "o": {}}
    for (kind, oid), (needs, _) in overrides.SCRIPT_NEEDS.items():
        if kind in out_script_needs:
            out_script_needs[kind][oid] = [list(n) for n in needs]
            need_items.update(n[0] for n in needs)
    # Objective creatures a gossip option's spell summons (the Skull Pile's descendants for Adversarial Blood): they
    # appear where the option's owner is, and need what the spell takes
    gossip_summons = {}
    for step in gossip_steps:
        kills = {o[0] for o in out_quests[step.quest].NPC_OBJECTIVES or []} if step.quest in out_quests else set()
        for spell in step.spells:
            for cid in spell_summoned.get(spell, set()) & kills:
                gossip_summons.setdefault(cid, (step, spell))
    for cid, (_, spell) in gossip_summons.items():
        if spell in spell_needs and cid not in out_script_needs["n"]:
            out_script_needs["n"][cid] = spell_needs[spell]
            need_items.update(n[0] for n in spell_needs[spell])
    # Creatures with no spawn an object's script summons, by spell or SummonCreature (Terokk at the Ancient Skull
    # Pile, Sangrias Stillblade from the Gilded Brazier): they come at the object, or at the summon's written-out
    # spot, using the object is their bait, and what the script checks the player holds is their need
    crr, crrc = T("creature")
    spawned_ids = {r[crrc[k]] for r in crr for k in ("id1", "id2", "id3")}
    object_summons = {}
    for act in script_acts:
        made = act.summons + [(c, None) for s in act.spells for c in spell_summoned.get(s, ())]
        for cid, fixed in made if act.kind == "o" else []:
            if cid in need_npcs and cid not in spawned_ids:
                object_summons.setdefault(cid, (act, fixed))
    for cid, (act, _) in object_summons.items():
        if act.needs and cid not in out_script_needs["n"]:
            out_script_needs["n"][cid] = [list(n) for n in act.needs]
            need_items.update(n[0] for n in act.needs)
    # Creatures with no spawn that using an item summons, by its on-use spell or a spell that one triggers (an
    # orphan's whistle, a Venomhide Hatchling): a giver or turn-in among them is wherever the item is used. The items
    # come into the data with their sources.
    triggers = collections.defaultdict(set)
    for target, casters in triggered_by.items():
        for s in casters:
            triggers[s].add(target)
    summoned_by = collections.defaultdict(list)
    for iid, r in items_all.items():
        for k in range(1, 6):
            spell = r[ic["spellid_%d" % k]]
            if spell and r[ic["spelltrigger_%d" % k]] == ITEM_SPELL_ON_USE:
                for s in {spell} | triggers.get(spell, set()):
                    for cid in spell_summoned.get(s, ()):
                        if cid in need_npcs and cid not in spawned_ids and iid not in summoned_by[cid]:
                            summoned_by[cid].append(iid)
    for items in summoned_by.values():
        need_items.update(items)
    report.append("creatures an item summons, with no spawn: %d" % len(summoned_by))
    # Where those items work: their on-use spell's AreaGroup (Spell.dbc field 224, AreaGroup.dbc chained by its last
    # field), each area taken up to its zone. The Venomhide Hatchling only in Un'Goro Crater, Tanaris and Silithus.
    spell_fmt = ["x"] * 234
    spell_fmt[0] = spell_fmt[224] = "i"
    area_group_of = {r[0]: r[1] for r in spell_rows("".join(spell_fmt)) if r[1]}
    area_groups = {r[0]: r for r in dbc.load(os.path.join(a.dbc, "AreaGroup.dbc"), "iiiiiiii")}

    def zone_of(area):
        seen = set()
        while area_parent.get(area, 0) and area not in seen:
            seen.add(area)
            area = area_parent[area]
        return area

    def group_zones(group):
        zones, seen = set(), set()
        while group and group in area_groups and group not in seen:
            seen.add(group)
            r = area_groups[group]
            zones.update(zone_of(x) for x in r[1:7] if x)
            group = r[7]
        return sorted(zones)

    use_zones = {}
    for items in summoned_by.values():
        for iid in items:
            r = items_all[iid]
            for k in range(1, 6):
                spell = r[ic["spellid_%d" % k]]
                if spell and r[ic["spelltrigger_%d" % k]] == ITEM_SPELL_ON_USE and area_group_of.get(spell):
                    use_zones[iid] = group_zones(area_group_of[spell])
    report.append("summoning items usable only in some zones: %d" % len(use_zones))
    # Objective items whose every source is a creature or object no one spawns that using an item calls up (the
    # Evergreen Pouch grows a Morrowgrain plant): made from that item, like an item another's use makes, used at its
    # spell focus or anywhere
    use_spells = collections.defaultdict(set)
    for iid, r in items_all.items():
        for k in range(1, 6):
            spell = r[ic["spellid_%d" % k]]
            if spell and r[ic["spelltrigger_%d" % k]] == ITEM_SPELL_ON_USE:
                use_spells[iid] |= {spell} | triggers.get(spell, set())
    calls_up = collections.defaultdict(list)
    for iid, spells in use_spells.items():
        for s in spells:
            for thing in [("n", c) for c in spell_summoned.get(s, ())] + [("o", o) for o in spell_places.get(s, ())]:
                calls_up[thing].append((iid, focus_of.get(s, 0)))
    gw, gwc = T("gameobject")
    spawned_objects = {r[gwc["id"]] for r in gw}
    lootid_creatures, chest_objects = collections.defaultdict(list), collections.defaultdict(list)
    for cid, r in creature_tpl.items():
        if r[cc["lootid"]]:
            lootid_creatures[r[cc["lootid"]]].append(("n", cid))
    for oid, r in object_tpl.items():
        if r[goc["type"]] in (3, 25) and r[goc["Data1"]]:
            chest_objects[r[goc["Data1"]]].append(("o", oid))
    sources_of = collections.defaultdict(set)
    for table, holders in (("creature_loot_template", lootid_creatures), ("gameobject_loot_template", chest_objects)):
        for r in Rows(table, a.cache):
            if r[1] in objective_items:
                sources_of[r[1]].update(holders.get(r[0], []))
    made_by_call = {}
    for item, srcs in sorted(sources_of.items()):
        unplaced = not any(t[1] in (spawned_ids if t[0] == "n" else spawned_objects) for t in srcs)
        for thing in sorted(srcs) if unplaced and item not in made_from else []:
            for maker, focus in calls_up.get(thing, []):
                made_by_call.setdefault(item, (maker, focus))
    # and those found only in a container another item's use creates (Morrowgrain in the Evergreen Herb Casing an
    # Evergreen Pouch makes): made from that first item
    made_by_use = collections.defaultdict(list)
    for maker, spells in use_spells.items():
        for s in spells:
            for created in creates.get(s, set()):
                made_by_use[created].append((maker, focus_of.get(s, 0)))
    in_containers = collections.defaultdict(set)
    for r in Rows("item_loot_template", a.cache):
        if r[1] in objective_items:
            in_containers[r[1]].add(r[0])
    for item, boxes in sorted(in_containers.items()):
        for box in sorted(boxes) if item not in made_from and not sources_of.get(item) else []:
            for maker, focus in made_by_use.get(box, []):
                made_by_call.setdefault(item, (maker, focus))
    # the containers an objective item comes in join the data, so it can be got by opening one (the Extraordinary
    # Egg, in the Egg Crate a quest rewards)
    objective_boxes = {box for boxes in in_containers.values() for box in boxes}
    need_items.update(objective_boxes)
    need_items.update(maker for maker, _ in made_by_call.values())
    report.append("objective items from what an item's use calls up or creates: %d" % len(made_by_call))
    # a quest-starting item another item's use makes (a Darkmoon deck, from its cards): that item comes into the data
    start_item_set = {i for items in start_items.values() for i in items}
    start_made = {i: made_by_use[i][0][0] for i in start_item_set if made_by_use.get(i)}
    need_items.update(start_made.values())
    # and the containers one comes in (a Combat Task Briefing in its war effort crate), with their own sources
    # (and the containers those come in, three deep: a Combat Task Briefing is in a Hive Dossier, which is in the
    # Combat Assignment a quest rewards)
    # (a container's reference loot counts as its own: the Dalaran fishing bag's recipes are in a reference)
    box_rows = list(Rows("item_loot_template", a.cache)) + list(Rows("reference_loot_template",
                                                                                         a.cache))
    start_boxes, inner = set(), set(start_item_set) | set(start_made.values())
    for _ in range(3):
        inner = {r[0] for r in box_rows if r[1] in inner or r[2] in inner} - start_boxes
        start_boxes |= inner
    need_items.update(start_boxes)
    # items that simply arrive: by mail (a riding pamphlet at level 20) or in a new character's bags (a gift voucher)
    mailed_items = {r[1] for r in Rows("mail_loot_template", a.cache)}
    mailed_items |= {r[2] for r in Rows("playercreateinfo_item", a.cache)}

    # Objective items a profession makes (Strong Troll's Blood Elixir, Alchemy): a spell creating the item that a
    # trainer teaches (npc_trainer, with its skill line and rank) or a recipe item does (an item spell learned on use,
    # the recipe's required skill and rank), the lowest rank first. Its reagents and tools (Spell.dbc) come into the
    # data with their sources, and its spell focus (an anvil, a forge) says where it's made.
    recipe_skill, trained, recipe_item = {}, set(), {}
    trn, trc = T("npc_trainer")
    for r in trn:
        if r[trc["ReqSkillLine"]]:
            recipe_skill.setdefault(r[trc["SpellID"]], (r[trc["ReqSkillLine"]], r[trc["ReqSkillRank"]]))
            trained.add(r[trc["SpellID"]])
    for iid, r in items_all.items():
        for k in range(1, 6):
            spell = r[ic["spellid_%d" % k]]
            if spell and r[ic["spelltrigger_%d" % k]] == ITEM_SPELL_LEARN and r[ic["RequiredSkill"]]:
                recipe_skill.setdefault(spell, (r[ic["RequiredSkill"]], r[ic["RequiredSkillRank"]]))
                recipe_item.setdefault(spell, iid)
    # and spells a profession has with no trainer or recipe rank in the data (Smelt Copper and Linen Bandage come with
    # the skill; quest-taught smithing plans): SkillLineAbility.dbc names the profession, its rank stays unknown (0)
    sla_path = os.path.join(a.dbc, "SkillLineAbility.dbc")
    professions = {129, 164, 165, 171, 182, 185, 186, 197, 202, 333, 356, 393, 755, 773}
    for r in dbc.load(sla_path, "i" * 14) if os.path.isfile(sla_path) else []:
        if r[1] in professions:
            recipe_skill.setdefault(r[2], (r[1], 0))
    craft_of = {}
    for spell, made in creates.items():
        # objective items, and what a quest-starting item is made from or comes in (a Darkmoon deck's cards, the
        # Mysterious Tarot an Inscription spell makes)
        for item in made & (objective_items | set(start_made.values()) | start_boxes) if spell in recipe_skill \
                else set():
            skill, rank = recipe_skill[spell]
            if item not in craft_of or rank < craft_of[item][2]:
                craft_of[item] = (spell, skill, rank)
    for spell, _, _ in craft_of.values():
        need_items.update(n[0] for n in spell_needs.get(spell, []))
        # the recipe item that teaches it, with its sources (Pattern: Mooncloth, sold in Everlook)
        need_items.update([recipe_item[spell]] if spell in recipe_item and spell not in trained else [])
    report.append("objective items a profession makes: %d (%d learned from a recipe item)" % (
        len(craft_of), sum(1 for s, _, _ in craft_of.values() if s in recipe_item and s not in trained)))

    # the items whose wearer has an aura (an on-equip spell): the Argent Dawn Commission's, for the Scourgestones
    aura_items = collections.defaultdict(list)
    for iid, r in sorted(items_all.items()):
        for k in range(1, 6):
            if r[ic["spellid_%d" % k]] and r[ic["spelltrigger_%d" % k]] == ITEM_SPELL_ON_EQUIP:
                aura_items[r[ic["spellid_%d" % k]]].append(iid)
    # what a needed item's loot needs held or worn comes into the data with its sources (the Cenarion Beacon)
    for iid in list(need_items):
        for _, need in loot_cond.get(iid, {}):
            need_items.update([need[1]] if need[0] == LOOT_HELD else aura_items.get(need[1], [])
                              if need[0] == LOOT_AURA else [])
    creature_loot = expand(Rows("creature_loot_template", a.cache), need_items)
    loot_creatures = collections.defaultdict(list)
    for cid, r in creature_tpl.items():
        if r[cc["lootid"]]:
            loot_creatures[r[cc["lootid"]]].append(cid)
    focus_objects = collections.defaultdict(list)
    for oid, r in object_tpl.items():
        if r[goc["type"]] == GO_SPELL_FOCUS and r[goc["Data0"]]:
            focus_objects[r[goc["Data0"]]].append(oid)
    made_with = {}
    for made, (maker, focus) in made_from.items():
        objs = focus_objects.get(focus, []) if focus else []
        need_objects.update(objs)
        # the creatures it's used on follow as negative IDs
        made_with[made] = [maker] + objs + [-cid for cid in used_on.get(made, [])]
    for made, (maker, focus) in made_by_call.items():
        objs = focus_objects.get(focus, []) if focus else []
        need_objects.update(objs)
        made_with[made] = [maker] + objs
    # each spell focus a recipe needs, once: {[focus] = {objects}}
    out_spell_focus = {}
    for spell, _, _ in craft_of.values():
        focus = spell_focus.get(spell)
        if focus and focus_objects.get(focus):
            out_spell_focus[focus] = sorted(focus_objects[focus])
            need_objects.update(focus_objects[focus])
    report.append("objective items made from another item: %d (%d used at an object)" % (
        len(made_with), sum(1 for v in made_with.values() if len(v) > 1)))
    out_credit_items = {}
    for target, (maker, focus) in sorted(credit_from_item.items()):
        objs = focus_objects.get(focus, []) if focus else []
        need_objects.update(objs)
        out_credit_items[target] = [maker] + objs
    report.append("objective creatures credited by using an item: %d" % len(out_credit_items))

    # Quest givers and turn-ins only the dead can see (creature_template.flags_extra's ghost visibility): the quest
    # names them in deadOnly, with the item that kills the character for it (an on-use spell with the instakill
    # effect) among the items of the quest or of the quests before it, 0 when there's none
    ghosts = {cid for cid, r in creature_tpl.items() if (r[cc["flags_extra"]] or 0) & FLAG_EXTRA_GHOST_VISIBILITY}
    suicide_items = set()
    for iid, r in items_all.items():
        for k in range(1, 6):
            if r[ic["spellid_%d" % k]] in suicide_spells and r[ic["spelltrigger_%d" % k]] == ITEM_SPELL_ON_USE:
                suicide_items.add(iid)

    def quest_items(qid, depth):
        rec = out_quests.get(qid)
        found = set()
        if rec and depth >= 0:
            found |= {o[0] for o in rec.ITEM_OBJECTIVES or []} | ({rec.SOURCE_ITEM} if rec.SOURCE_ITEM else set())
            for p in rec.PREV or []:
                found |= quest_items(abs(p), depth - 1)
        return found
    def use_focus(iid):
        r = items_all[iid]
        spells = [r[ic["spellid_%d" % k]] for k in range(1, 6) if r[ic["spelltrigger_%d" % k]] == ITEM_SPELL_ON_USE]
        return sorted({o for s in spells for o in focus_objects.get(focus_of.get(s, 0), [])})
    out_dead_only = {}
    for qid, rec in out_quests.items():
        if ghosts & set((rec.START_NPCS or []) + (rec.END_NPCS or [])):
            items = sorted(quest_items(qid, 3) & suicide_items)
            # the item, then the objects it has to be used at (the Videre Elixir: at the Tanaris graveyard)
            out_dead_only[qid] = [items[0]] + use_focus(items[0]) if items else [0]
            need_items.update(items[:1])
            need_objects.update(out_dead_only[qid][1:])
    report.append("quests with a giver or turn-in only the dead see: %d" % len(out_dead_only))
    loot_objects = collections.defaultdict(list)
    for oid, r in object_tpl.items():
        if r[goc["type"]] in (3, 25) and r[goc["Data1"]]:
            loot_objects[r[goc["Data1"]]].append(oid)
    object_loot = expand(Rows("gameobject_loot_template", a.cache), need_items)
    item_loot = expand(Rows("item_loot_template", a.cache), need_items)
    vendors = collections.defaultdict(list)
    for r in Rows("npc_vendor", a.cache):
        if r[2] in need_items and r[0] not in vendors[r[2]]:
            vendors[r[2]].append(r[0])

    drops = collections.defaultdict(list)
    for lootid, its in creature_loot.items():
        for item, chance in its.items():
            for cid in loot_creatures.get(lootid, []):
                drops[item].append((chance, cid))
    # items the server's C++ hands over from a creature (tools/overrides.py ITEM_FROM: the Ashwood Brand from a kissed
    # Lake Frog), as if it always dropped them
    for item, (cid, _, _) in overrides.ITEM_FROM.items():
        drops[item].append((100, cid))
    # and items a creature's or object's script hands over: smart_scripts adding it (action 56) or casting a spell that
    # creates it, directly or by a spell it triggers (Jaina's Autograph, the orphan whistles), and C++ storing it or
    # casting such a spell (tools/scripts_scan.py: Cairne's Hoofprint). A smart_scripts row run by a gossip option
    # (event 62) gives that option for the quest's stop there.
    SAI_ADD_ITEM, SAI_GOSSIP_SELECT = 56, 62
    obj_givers_early = collections.defaultdict(set)
    made_by = to_casters({spell: items & need_items for spell, items in creates.items()})
    # an object whose click casts such a spell gives the item (a Midsummer bonfire's flame): a goober's spell
    # (type 10, Data10) or a spell caster's (type 22, Data0)
    GO_GOOBER, GO_SPELLCASTER = 10, 22
    for oid, r in object_tpl.items():
        click = r[goc["Data10"]] if r[goc["type"]] == GO_GOOBER else r[goc["Data0"]] \
            if r[goc["type"]] == GO_SPELLCASTER else 0
        for item in made_by.get(click, set()) if click else set():
            obj_givers_early[item].add(oid)
    npc_givers, obj_givers = collections.defaultdict(set), obj_givers_early
    gossip_gives = []
    # A gossip option offered only once a quest is turned in that rewards the item it gives replaces a lost one
    # (Barnil's "I seem to have misplaced Chapter I.", once Chapter I is done): no way to get it the first time
    GOSSIP_OPTION_COND = 15
    rewards_of = collections.defaultdict(set)
    for qid, r in quests.items():
        for k in ["RewardItem%d" % n for n in range(1, 5)] + ["RewardChoiceItemID%d" % n for n in range(1, 7)]:
            if r[qc[k]]:
                rewards_of[qid].add(r[qc[k]])
    replaces = collections.defaultdict(set)
    for r in conds:
        if r[condc["SourceTypeOrReferenceId"]] == GOSSIP_OPTION_COND and not r[condc["NegativeCondition"]] \
                and r[condc["ConditionTypeOrReference"]] == COND_QUEST_REWARDED:
            replaces[(r[condc["SourceGroup"]], r[condc["SourceEntry"]])] |= rewards_of.get(r[condc["ConditionValue1"]],
                                                                                            set())
    replacements = 0
    for r in ss_rows:
        src, entry, action, param = (r[ssc_["source_type"]], r[ssc_["entryorguid"]], r[ssc_["action_type"]],
                                     r[ssc_["action_param1"]])
        given = ({param} & need_items) if action == SAI_ADD_ITEM else made_by.get(param, set()) \
            if action in SAI_CASTS else set()
        option = (r[ssc_["event_param1"]], r[ssc_["event_param2"]]) \
            if r[ssc_["event_type"]] == SAI_GOSSIP_SELECT and src == 0 else None
        replacements += len(given & replaces.get(option, set()))
        given = given - replaces.get(option, set())
        # every creature and object that runs the row (smart.Graph), the first for the gossip text
        runners = script_runners(r) if given else []
        owner = runners[0] if runners else None
        for item in given if owner else set():
            for kind, e in runners:
                (npc_givers if kind == "n" else obj_givers)[item].add(e)
            text = option_texts.get(option) if option else None
            if text:
                gossip_gives.append((item, owner[1], text))
    report.append("items a gossip option only replaces once their reward quest is done: %d" % replacements)
    for act in script_acts:
        given = set(act.stores) & need_items
        given |= {i for s in act.spells for i in made_by.get(s, ())}
        for eid in script_entries[act.kind].get(act.script, []):
            for item in given:
                (npc_givers if act.kind == "n" else obj_givers)[item].add(eid)
    obj_drops = collections.defaultdict(list)
    for lootid, its in object_loot.items():
        for item, chance in its.items():
            for oid in loot_objects.get(lootid, []):
                obj_drops[item].append((chance, oid))
    # Loot only for those with a quest for it (QuestRequired) goes by the quest log, so it never drops for a quest
    # handed in straight away, which is never in there (QuestType 0). An item only such quests take, with an object
    # giving it to anyone for certain, comes from the object alone: the Seal of the Earth's runestones from their
    # pillars, not the Scalding Whelps
    taken_by = collections.defaultdict(set)
    for qid, r in quests.items():
        for k in ["RequiredItemId%d" % n for n in range(1, 7)] + ["ItemDrop%d" % n for n in range(1, 5)]:
            if r[qc[k]]:
                taken_by[r[qc[k]]].add(qid)
    never_logged = {i for i, ids in taken_by.items() if all(quests[q][qc["QuestType"]] == 0 for q in ids)}
    object_rows, orc = T("gameobject_loot_template")
    sure_objects = {r[orc["Item"]] for r in object_rows if r[orc["Item"]] in never_logged and obj_drops.get(r[orc["Item"]])
                    and not r[orc["QuestRequired"]] and r[orc["Chance"]] == 100}
    creature_rows, crlc = T("creature_loot_template")
    for_quest = {(r[crlc["Item"]], r[crlc["Entry"]]) for r in creature_rows
                 if r[crlc["Item"]] in sure_objects and r[crlc["QuestRequired"]]}
    left_out = 0
    for item, lootid in for_quest:
        gone = set(loot_creatures.get(lootid, []))
        kept = [s for s in drops[item] if s[1] not in gone]
        left_out += len(drops[item]) - len(kept)
        drops[item] = kept
    report.append("droppers left out, as the quest taking their item is never in the log: %d" % left_out)
    containers = collections.defaultdict(list)
    for container, its in item_loot.items():
        for item, chance in its.items():
            containers[item].append((chance, container))
    # Items gathered rather than looted: skinned (creature_template.skinloot into skinning_loot_template), fished in
    # a zone (fishing_loot_template, keyed by the zone or an area in it), or got by disenchanting, prospecting or
    # milling (their loot tables), each needing its profession: Enchanting, Jewelcrafting, Inscription
    skin_loot = expand(Rows("skinning_loot_template", a.cache), need_items)
    skinned_by = collections.defaultdict(list)
    for cid, r in creature_tpl.items():
        if r[cc["skinloot"]]:
            skinned_by[r[cc["skinloot"]]].append(cid)
    skins = collections.defaultdict(list)
    for lootid, its in skin_loot.items():
        for item, chance in its.items():
            skins[item] += [(chance, cid) for cid in skinned_by.get(lootid, [])]
    fish_zones = collections.defaultdict(set)
    for area, its in expand(Rows("fishing_loot_template", a.cache), need_items).items():
        for item in its:
            zone = areas.zone_of_area(area) or area
            fish_zones[item].add(zone)
    ENCHANTING, JEWELCRAFTING, INSCRIPTION = 333, 755, 773
    gather_skill = {}
    for table, skill in (("disenchant_loot_template", ENCHANTING), ("prospecting_loot_template", JEWELCRAFTING),
                         ("milling_loot_template", INSCRIPTION)):
        for _, its in expand(Rows(table, a.cache), need_items).items():
            for item in its:
                gather_skill.setdefault(item, skill)
    # script givers only for items nothing ordinary gives: as sure sources they'd sort ahead of the usual drops; and
    # not for one another item's use makes, whose way is that use (the Book of Aquor at the circle, then Aquementas)
    for item in set(npc_givers) | set(obj_givers):
        if not (drops.get(item) or obj_drops.get(item) or vendors.get(item) or containers.get(item)
                or item in made_from):
            drops[item] = [(100, cid) for cid in sorted(npc_givers.get(item, ()))]
            obj_drops[item] = [(100, oid) for oid in sorted(obj_givers.get(item, ()))]
    # who research found hands an item over (tools/overrides_found.py GIVEN_BY), ahead of anything else: the Scourge
    # Invasion letters drop from minions only the event's Minion Finders call up
    for item, ways in overrides_found.GIVEN_BY.items():
        for (kind, eid), _ in ways:
            pairs = drops[item] if kind == "n" else obj_drops[item]
            if (100, eid) not in pairs:
                pairs.insert(0, (100, eid))

    def top(sources, kind_set):
        # Chance 0 is a grouped drop with an equal share in its group: keep those
        keep = sorted((s for s in sources if s[0] >= MIN_DROP_CHANCE or s[0] == 0), key=lambda s: -s[0])
        # an item only ever a rare drop (a libram, 0.003% to 3% from world mobs) keeps its likeliest few sources
        # rather than none
        keep = keep or sorted(sources, key=lambda s: -s[0])[:20]
        cut = len(keep) > MAX_ITEM_SOURCES
        keep = keep[:MAX_ITEM_SOURCES]
        flat = []
        for chance, oid in keep:
            flat += [oid, round(chance)]
            kind_set.add(oid)
        return flat, cut

    # Quests whose reward an item is, for objective items nothing else gives (Venomhide Baby Teeth, one per hatchling
    # daily): they're got by doing those quests, so there's nowhere to go for them
    rewarded_by = collections.defaultdict(list)
    for qid in sorted(out_quests):
        r = quests[qid]
        # and the item a quest hands over when it's taken (the Library Scrip, from Stormwind Library's giver)
        for k in ["RewardItem%d" % n for n in range(1, 5)] + ["RewardChoiceItemID%d" % n for n in range(1, 7)] \
                + ["StartItem"]:
            if r[qc[k]] and qid not in rewarded_by[r[qc[k]]]:
                rewarded_by[r[qc[k]]].append(qid)
    # the quests an item is an objective of: the loot needs of having one of those in the log go without saying
    item_needers = collections.defaultdict(set)
    for qid, r in quests.items():
        for k in range(1, 7):
            if r[qc["RequiredItemId%d" % k]]:
                item_needers[r[qc["RequiredItemId%d" % k]]].add(qid)

    def LootNeeds(iid):
        """What a character needs for the item to drop at all, as OR groups of needs, or None: the conditions every
        loot entry with it has, each group of them met for the drop. A need of its own quest in the log, or of the
        item itself (not looting a second), goes without saying, and a group left with none means no need."""
        looted = {(LOOT_COND_CREATURE, e) for e, its in creature_loot.items() if iid in its} \
            | {(LOOT_COND_OBJECT, e) for e, its in object_loot.items() if iid in its}
        groups, seen = collections.defaultdict(list), set()
        for (group, need), entries in sorted(loot_cond.get(iid, {}).items()):
            if looted and looted <= entries:
                seen.add(group)
                implied = (need[0] in (LOOT_TAKEN, LOOT_TAKEN_OR_DONE) and need[1] in item_needers[iid]) \
                    or (need[0] == LOOT_HELD and need[1] == iid)
                worn = aura_items.get(need[1], []) if need[0] == LOOT_AURA else None
                if not implied and worn != []:
                    groups[group].append(list(need[:1]) + (worn or list(need[1:])))
        free = any(not groups[g] for g in seen)
        return None if free or not groups else [groups[g] for g in sorted(groups)]

    out_items, capped, reward_only, loot_held = {}, 0, 0, 0
    for iid in sorted(need_items):
        r = items_all.get(iid)
        if r is not None:
            # drops all under the usual cut lose to a craft or a gathering way (the Rugged Armor Kit is made)
            rare = drops.get(iid) and all(0 < s[0] < MIN_DROP_CHANCE for s in drops[iid])
            d, c1 = top([] if rare and (iid in craft_of or skins.get(iid) or iid in gather_skill) else
                        drops.get(iid, []), need_npcs)
            o, c2 = top(obj_drops.get(iid, []), need_objects)
            c, _ = top(containers.get(iid, []), set())
            capped += c1 or c2
            v = vendors.get(iid, [])
            need_npcs.update(v)
            made = made_with.get(iid, []) or ([start_made[iid]] if iid in start_made and not (d or o or c or v)
                                              else [])
            elsewhere = d or o or c or v or made or iid in made_from
            only_rewarded = ((iid in objective_items or iid in start_item_set or iid in start_boxes
                              or iid in objective_boxes) and not elsewhere and rewarded_by.get(iid))
            reward_only += bool(only_rewarded)
            spell, skill, rank = craft_of.get(iid, (0, 0, 0))
            focus = spell_focus.get(spell) if spell_focus.get(spell) in out_spell_focus else 0
            # the spell, for checking it's known, when a trainer or a recipe item teaches it (not one that comes
            # with the profession), and the recipe item when no trainer does
            learned = spell in trained or spell in recipe_item
            recipe = recipe_item.get(spell, 0) if spell not in trained else 0
            craft = [skill, rank, spell_needs.get(spell) or [], focus, spell if learned else 0, recipe] \
                if spell else None
            skin, _ = top(skins.get(iid, []), need_npcs)
            gather = [skin, sorted(fish_zones.get(iid, ())), gather_skill.get(iid, 0)] \
                if skin or fish_zones.get(iid) or gather_skill.get(iid) else None
            loot_needs = LootNeeds(iid)
            loot_held += bool(loot_needs)
            out_items[iid] = records.Item([r[ic["name"]], d, o, c, v, r[ic["startquest"]] or 0, made,
                                           only_rewarded or None, use_needs(iid), craft, gather,
                                           1 if iid in mailed_items and not elsewhere else None, loot_needs,
                                           use_zones.get(iid)])
    report.append("objective items only quests reward: %d" % reward_only)
    report.append("items dropping only while another is held: %d" % loot_held)
    sourceless = [u for u in used_at_place if u[1] in out_items and not any(out_items[u[1]][1:5])]
    report.append("objective items got by using a quest's item at a place: %d (%d with no other source)" % (
        len(used_at_place), len(sourceless)))
    if os.environ.get("QGPS_LIST_USED_AT_PLACE"):
        for qid, item, maker in sourceless:
            print("used at place", qid, out_quests[qid].NAME, "|", items_all[item][ic["name"]], "<-",
                  items_all[maker][ic["name"]])
    report.append("items: %d (%d with sources capped at %d)" % (len(out_items), capped, MAX_ITEM_SOURCES))

    # Spawns
    # Spawns that only exist while a game event runs (game_event_creature/gameobject with a positive
    # event; negative ones despawn during the event and are normal spawns otherwise) are kept apart
    # An event a quest giver's script starts as the quest is taken (smart_scripts event 19, action 112) runs for
    # whoever has the quest: Nathanos starts the Scarlet Oracle as The Scarlet Oracle, Demetria is taken. Its
    # spawns are the quest's usual ones.
    SAI_QUEST_ACCEPTED, SAI_START_EVENT = 19, 112
    quest_events = {r[ssc_["action_param1"]] for r in ss_rows
                    if r[ssc_["event_type"]] == SAI_QUEST_ACCEPTED and r[ssc_["action_type"]] == SAI_START_EVENT}
    report.append("game events a quest's taking starts: %s" % sorted(quest_events))
    creature_event = {g: e for e, g in Rows("game_event_creature", a.cache) if e > 0 and e not in quest_events}
    object_event = {g: e for e, g in Rows("game_event_gameobject", a.cache) if e > 0 and e not in quest_events}
    nested = lambda: collections.defaultdict(lambda: collections.defaultdict(list))
    # Heights of the usual spawns, in step with their points, for telling an instance's floors apart
    cr, crc = T("creature")
    # the disguises the server's code turns into a needed creature (tools/overrides.py BECOMES), for their spawns
    need_npcs.update(was for cid, (was, _, _) in overrides.BECOMES.items() if cid in need_npcs)
    # a heroic or battleground-bracket copy (creature_template.difficulty_entry_N, "Murmur (1)") never spawns itself:
    # it's the normal creature's spawn in that mode, so it takes that one's spawns
    base_of = {}
    for cid, r in creature_tpl.items():
        for k in ("difficulty_entry_1", "difficulty_entry_2", "difficulty_entry_3"):
            if r[cc[k]]:
                base_of.setdefault(r[cc[k]], cid)
    need_npcs.update(base_of[cid] for cid in list(need_npcs) if cid in base_of)
    npc_spawns, npc_event_spawns, npc_heights = nested(), collections.defaultdict(nested), nested()
    for r in cr:
        for k in ("id1", "id2", "id3"):
            cid = r[crc[k]]
            if cid in need_npcs:
                ev = creature_event.get(r[crc["guid"]])
                target = npc_event_spawns[cid][ev] if ev else npc_spawns[cid]
                target[r[crc["map"]]].append((r[crc["position_x"]], r[crc["position_y"]]))
                if not ev:
                    npc_heights[cid][r[crc["map"]]].append(r[crc["position_z"]])
    # Patrols: a creature with few spawns that walks a waypoint path (MovementType 2, the path from creature_addon
    # or its template's) is seldom where it spawned: Ursius walks 470 yards of Winterspring's slopes and back. Each
    # path's points about PATROL_STEP yards apart, in walking order, on the spawn's map. Creatures with more spawns
    # than PATROL_MAX_SPAWNS are found by their camp.
    PATROL_STEP, PATROL_MAX_SPAWNS, WAYPOINT_MOVEMENT = 15, 3, 2
    path_of = {r[0]: r[1] for r in Rows("creature_addon", a.cache) if r[1]}
    template_path = {r[0]: r[1] for r in Rows("creature_template_addon", a.cache) if r[1]}
    waypoints = collections.defaultdict(list)
    for r in Rows("waypoint_data", a.cache):
        waypoints[r[0]].append((r[1], r[2], r[3], r[4]))
    # A spawn this far from every point of its own path isn't where the creature walks (Demetria waits at the Marris
    # Stead and is moved to Tyr's Hand as her event starts): it's put at the path's start
    PATROL_OFF_PATH = 100
    moved_to_path = 0
    npc_patrols = collections.defaultdict(lambda: collections.defaultdict(list))
    for r in cr:
        cid, guid = r[crc["id1"]], r[crc["guid"]]
        path = path_of.get(guid) or template_path.get(cid)
        few = sum(len(p) for p in npc_spawns.get(cid, {}).values()) <= PATROL_MAX_SPAWNS
        if (cid in need_npcs and r[crc["MovementType"]] == WAYPOINT_MOVEMENT and path in waypoints
                and creature_event.get(guid) is None and few):
            kept = []
            for _, x, y, _ in sorted(waypoints[path]):
                if not kept or math.hypot(x - kept[-1][0], y - kept[-1][1]) >= PATROL_STEP:
                    kept.append((x, y))
            if len(kept) > 1:
                m = r[crc["map"]]
                npc_patrols[cid][m].append(
                    "".join(luawrite.pack_coord(x) + luawrite.pack_coord(y) for x, y in kept))
                sx, sy = r[crc["position_x"]], r[crc["position_y"]]
                pts = npc_spawns[cid][m]
                if (sx, sy) in pts and min(math.hypot(x - sx, y - sy) for x, y in kept) > PATROL_OFF_PATH:
                    i = pts.index((sx, sy))
                    pts[i] = kept[0]
                    npc_heights[cid][m][i] = min(waypoints[path])[3]
                    moved_to_path += 1
    report.append("creatures walking a patrol: %d (%d spawns moved onto their path)" % (len(npc_patrols),
                                                                                      moved_to_path))
    copies = 0
    for cid, base in base_of.items():
        if cid in need_npcs and not npc_spawns.get(cid) and not npc_event_spawns.get(cid) \
                and (npc_spawns.get(base) or npc_event_spawns.get(base)):
            copies += 1
            for m, pts in list(npc_spawns.get(base, {}).items()):
                npc_spawns[cid][m] = list(pts)
                npc_heights[cid][m] = list(npc_heights.get(base, {}).get(m, []))
            for ev, by_map in list(npc_event_spawns.get(base, {}).items()):
                for m, pts in by_map.items():
                    npc_event_spawns[cid][ev][m] = list(pts)
    report.append("heroic and bracket copies placed at their normal creature's spawns: %d" % copies)
    gr, grc = T("gameobject")
    obj_spawns, obj_event_spawns, obj_heights = nested(), collections.defaultdict(nested), nested()
    obj_respawns = collections.defaultdict(list)
    for r in gr:
        oid = r[grc["id"]]
        if oid in need_objects:
            ev = object_event.get(r[grc["guid"]])
            target = obj_event_spawns[oid][ev] if ev else obj_spawns[oid]
            target[r[grc["map"]]].append((r[grc["position_x"]], r[grc["position_y"]]))
            if not ev:
                obj_heights[oid][r[grc["map"]]].append(r[grc["position_z"]])
                obj_respawns[oid].append(r[grc["spawntimesecs"]] or 0)

    # Creatures with no spawn that a server event summons (event_scripts command 10) where a spell sends that event
    # (effect 61) at its spell focus, such as Lar'korwi, summoned when his bait is placed on Un'Goro Flat Rock: the
    # focus counts as a spawn, where the player uses the bait and the creature comes to them, not the summon's own
    # spot (Shadra's is in the pool 30 yards from the Shadra'Alor Altar, and the stop sent players off the altar)
    SEND_EVENT, SUMMON_CREATURE = 61, 10
    sfmt = ["x"] * 234
    for i in (0, 18, 71, 72, 73, 110, 111, 112):
        sfmt[i] = "i"
    SUMMON_EFFECTS = {28, 41, 42, 56, 74, 75, 76, 87, 112}
    event_focus = collections.defaultdict(set)
    dbc_spell_events = collections.defaultdict(set)
    spell_summons = collections.defaultdict(set)
    for r in spell_rows("".join(sfmt)):
        for k in range(3):
            if r[2 + k] == SEND_EVENT and r[5 + k] and r[1]:
                event_focus[r[5 + k]].add(r[1])
                dbc_spell_events[r[0]].add(r[5 + k])
            if r[2 + k] in SUMMON_EFFECTS and r[5 + k] and r[1]:
                spell_summons[r[5 + k]].add((r[1], r[0]))
    focus_spots = collections.defaultdict(list)
    focus_objects = {r[goc["entry"]]: r[goc["Data0"]] for r in got if r[goc["type"]] == 8}
    for r in gr:
        if r[grc["id"]] in focus_objects:
            focus_spots[focus_objects[r[grc["id"]]]].append(
                (r[grc["map"]], r[grc["position_x"]], r[grc["position_y"]], r[grc["position_z"]]))
    er, erc = T("event_scripts")
    # The bait: the items whose on-use spell sends the summoning event, after those that send an event spawning the
    # focus it needs (Lar'korwi's Preserved Threshadon Meat leaves the carcass his Pheromone Mixture is used at)
    RESPAWN_OBJECT = 9
    event_items, spell_items = collections.defaultdict(list), collections.defaultdict(list)
    for r in items_all.values():
        for k in range(1, 6):
            spell = r[ic["spellid_%d" % k]]
            if spell and r[ic["spelltrigger_%d" % k]] == ITEM_SPELL_ON_USE:
                spell_items[spell].append(r[ic["name"]])
                for s in dbc_spell_events.get(spell, ()):
                    event_items[s].append(r[ic["name"]])
    focus_of_guid = {r[grc["guid"]]: focus_objects[r[grc["id"]]] for r in gr if r[grc["id"]] in focus_objects}
    spawns_focus = collections.defaultdict(set)
    for r in er:
        if r[erc["command"]] == RESPAWN_OBJECT and r[erc["datalong"]] in focus_of_guid:
            spawns_focus[focus_of_guid[r[erc["datalong"]]]].add(r[erc["id"]])
    npc_bait = {}
    # What to do at a creature the server's C++ acts on, its stop's note (tools/overrides.py): the Lake Frog's kiss,
    # the Nether Drake's flight, a disguised demon's reveal
    npc_note = {cid: note for cid, note, _ in overrides.ITEM_FROM.values()}
    npc_note.update({cid: note for cid, (note, _) in overrides.NPC_NOTES.items()})
    npc_note.update({cid: note for cid, (_, note, _) in overrides.BECOMES.items()})
    npc_note.update({cid: note for cid, (_, note, _) in overrides.GIVER_STOPS.items()})
    # Creatures hidden by an aura (creature_template_addon's or a spawn's creature_addon auras) that a worn item's
    # aura lets the player see: Magistrate Marduke shows only to a player wearing the Spectral Essence
    wears = collections.defaultdict(set)
    for spell, kinds in reveals.items():
        for iid in aura_items.get(spell, []):
            for kind in kinds:
                wears[kind].add(iid)
    hidden = collections.defaultdict(set)
    ta, tac = T("creature_template_addon")
    for r in ta:
        hidden[r[tac["entry"]]].update(int(s) for s in (r[tac["auras"]] or "").split() if s.isdigit())
    sa, sac = T("creature_addon")
    spawn_of = {r[crc["guid"]]: r[crc["id1"]] for r in cr}
    for r in sa:
        if r[sac["guid"]] in spawn_of:
            hidden[spawn_of[r[sac["guid"]]]].update(int(s) for s in (r[sac["auras"]] or "").split() if s.isdigit())
    # ...one the quests at the creature or the ones before them give or ask for: an invisibility type is shared (the
    # Spectral Essence also sees Shattrath's spirits), so another item that happens to see it says nothing
    quests_at = collections.defaultdict(set)
    for qid, rec in out_quests.items():
        for cid in (rec.START_NPCS or []) + (rec.END_NPCS or []) + [o[0] for o in rec.NPC_OBJECTIVES or []]:
            quests_at[cid].add(qid)

    rewards_of = collections.defaultdict(set)
    for iid, qids in rewarded_by.items():
        for qid in qids:
            rewards_of[qid].add(iid)

    def chain_items(qid, depth):
        """The items quest `qid` asks for or hands over, and those of the quests before it, `depth` steps back."""
        rec = out_quests.get(qid)
        found = set(rewards_of.get(qid, ()))
        if rec and depth >= 0:
            found |= {o[0] for o in rec.ITEM_OBJECTIVES or []} | ({rec.SOURCE_ITEM} if rec.SOURCE_ITEM else set())
            found |= {i for p in rec.PREV or [] for i in chain_items(abs(p), depth - 1)}
        return found
    worn_to_see = 0
    for cid, auras in sorted(hidden.items()):
        related = {i for qid in quests_at.get(cid, ()) for i in chain_items(qid, 3)}
        items = sorted({i for s in auras for kind in hides.get(s, ()) for i in wears.get(kind, ())} & related)
        if items and cid not in npc_note:
            npc_note[cid] = "Wear %s to See Them" % " or ".join(items_all[i][ic["name"]] for i in items[:2])
            worn_to_see += 1
    report.append("creatures seen only while wearing an item: %d" % worn_to_see)
    summoned = 0
    for r in er:
        cid, eid = r[erc["datalong"]], r[erc["id"]]
        if r[erc["command"]] == SUMMON_CREATURE and cid in need_npcs and not npc_spawns.get(cid):
            for focus in sorted(event_focus.get(eid, ())):
                for m, fx, fy, fz in focus_spots.get(focus, [])[:1]:
                    npc_spawns[cid][m].append((fx, fy))
                    npc_heights[cid][m].append(fz)
                    summoned += 1
                    bait = [n for e in sorted(spawns_focus.get(focus, ())) for n in event_items.get(e, [])]
                    bait += event_items.get(eid, [])
                    npc_bait[cid] = list(dict.fromkeys(npc_bait.get(cid, []) + bait)) or None
    report.append("summoned creatures placed at their event's spell focus: %d" % summoned)
    # ...and where an object sends the event when used (a goober's Data2), as the Ever-burning Pyre on Wyrmscar Island
    # calls Razormaw once the Bundle of Dragon Bones opens its lock: at the object, where the player uses it, as at a
    # spell focus (Razormaw comes from 175 yards off and flies to the pyre); the lock's key items are the bait
    goober_spots = collections.defaultdict(list)
    for r in gr:
        t = object_tpl.get(r[grc["id"]])
        if t and t[goc["type"]] == 10 and t[goc["Data2"]]:
            goober_spots[t[goc["Data2"]]].append((r[grc["id"]], r[grc["map"]], r[grc["position_x"]],
                                                  r[grc["position_y"]], r[grc["position_z"]]))
    goober_summoned = 0
    for r in er:
        cid, eid = r[erc["datalong"]], r[erc["id"]]
        if r[erc["command"]] == SUMMON_CREATURE and cid in need_npcs and not npc_spawns.get(cid):
            for oid, m, ox, oy, oz in goober_spots.get(eid, []):
                npc_spawns[cid][m].append((ox, oy))
                npc_heights[cid][m].append(oz)
                goober_summoned += 1
                keys = [items_all[w[1]][ic["name"]] for w in object_lock(oid) or []
                        if w[0] == 0 and w[1] in items_all]
                npc_bait[cid] = list(dict.fromkeys((npc_bait.get(cid) or []) + keys)) or None
    report.append("summoned creatures placed at the object whose use calls them: %d" % goober_summoned)

    # Other summons of a creature with no spawn: a spell with a summon effect used at its spell focus (the Exorcism
    # Censer's Terrordale Spirits), at the focus, its items the bait; or a creature's or object's script (smart_scripts
    # action 12), at the script's target position (target type 8) on its owner's map, else where its owner stands. An
    # action list (source type 9) is its owner's, numbered owner * 100 + n.
    SAI_SUMMON, TARGET_POSITION = 12, 8
    unspawned = {cid for cid in need_npcs if not npc_spawns.get(cid)}
    for cid in sorted(unspawned):
        for focus, spell in sorted(spell_summons.get(cid, ())):
            for m, fx, fy, fz in focus_spots.get(focus, [])[:1]:
                npc_spawns[cid][m].append((fx, fy))
                npc_heights[cid][m].append(fz)
                summoned += 1
                npc_bait[cid] = list(dict.fromkeys(npc_bait.get(cid, []) + spell_items.get(spell, []))) or None
    summon_rows = [r for r in ss_rows if r[ssc_["action_type"]] == SAI_SUMMON and r[ssc_["action_param1"]] in unspawned]
    # the items whose on-use spell a creature's script reacts to (a spell hit row): the Primal Ooze's goes on, once hit
    # by the Encased Corrupt Ooze's Releasing Corrupt Ooze, to summon a Gargantuan Ooze
    creature_hit_items = collections.defaultdict(list)
    for r in ss_rows:
        for item in spell_items.get(r[ssc_["event_param1"]], []) if r[ssc_["event_type"]] == SAI_SPELLHIT else []:
            for kind, e in script_runners(r):
                if kind == "n" and item not in creature_hit_items[e]:
                    creature_hit_items[e].append(item)
    owners = collections.defaultdict(list)
    # every creature and object that runs the summon (smart.Graph: an object's action list is the object's)
    for r in summon_rows:
        for owner in script_runners(r):
            owners[owner] = []
    for r in cr:
        if ("n", r[crc["id1"]]) in owners:
            owners[("n", r[crc["id1"]])].append(
                (r[crc["map"]], r[crc["position_x"]], r[crc["position_y"]], r[crc["position_z"]]))
    for r in gr:
        if ("o", r[grc["id"]]) in owners:
            owners[("o", r[grc["id"]])].append(
                (r[grc["map"]], r[grc["position_x"]], r[grc["position_y"]], r[grc["position_z"]]))
    script_summoned = 0
    go_names = {r[goc["entry"]]: r[goc["name"]] for r in got}
    # the items whose use sets an object out (the Brazier of Beckoning)
    object_items = collections.defaultdict(list)
    for spell, oids in spell_places.items():
        for oid in oids:
            object_items[oid] += [i for i in spell_items.get(spell, []) if i not in object_items[oid]]

    def chain_bait(r, owner):
        """What sets off a summon whose script another creature, object or timer calls for (smart.Graph's roots past
        the summoner): an item's spell hitting a creature ("Scrap Reaver X6000 Controller on a Scrap Reaver X6000"),
        else an object used, or the item that sets that object out (the Brazier of Beckoning, whose brazier calls up
        Valthalak's lieutenants). None when the chain starts elsewhere (a death, a place walked into)."""
        for root in smartg.roots(r):
            runners = script_runners(root)
            first = runners[0] if runners else None
            hit_by = spell_items.get(root[ssc_["event_param1"]], []) \
                if root[ssc_["event_type"]] == SAI_SPELLHIT else []
            if first and first != owner and hit_by and first[0] == "n" and first[1] in creature_tpl:
                was = creature_tpl[first[1]][cc["name"]]
                return ["%s on %s %s" % (hit_by[0], "an" if was[:1] in "AEIOU" else "a", was)]
            if first and first != owner and first[0] == "o":
                return object_items.get(first[1]) or [go_names.get(first[1], "?")]
        return None
    # the objects whose use calls each creature up (for the quests whose item it drops, below)
    object_summoners = collections.defaultdict(set)
    for r in summon_rows:
        cid = r[ssc_["action_param1"]]
        for owner in script_runners(r):
            stands = owners.get(owner, [])[:10]
            tx, ty, tz = r[ssc_["target_x"]], r[ssc_["target_y"]], r[ssc_["target_z"]]
            if r[ssc_["target_type"]] == TARGET_POSITION and (tx or ty) and stands:
                stands = [(stands[0][0], tx, ty, tz)]
            for m, x, y, z in stands:
                if (x, y) not in npc_spawns[cid][m]:
                    npc_spawns[cid][m].append((x, y))
                    npc_heights[cid][m].append(z)
                    script_summoned += 1
            # an object's script summons it when the object is used: using it is the bait (the Fathom Stone calls
            # Baron Aquanis in Blackfathom Deeps); or when an item's spell hits the object, using the item on it (the
            # Filled Cerulean Vial on a Vylestem Vine calls up Noxxious Scions in Maraudon), which wins over plain use
            hit_by = spell_items.get(r[ssc_["event_param1"]], []) if r[ssc_["event_type"]] == SAI_SPELLHIT else []
            go_name = go_names.get(owner[1], "?")
            if stands and owner[0] == "o" and (hit_by or not npc_bait.get(cid)):
                npc_bait[cid] = ["%s on %s %s" % (hit_by[0], "an" if go_name[:1] in "AEIOU" else "a", go_name)] \
                    if hit_by else [go_name]
            # a creature's script that summons it once an item's spell hits that creature, anywhere in the script
            # (the Encased Corrupt Ooze on a Primal Ooze, whose phase it sets, calls up a Gargantuan Ooze): using the
            # item on it is the bait; a creature no one can target (a trigger, flags_extra 0x80, or unselectable,
            # unit_flags 0x02000000: the Signal Fire Invisman) isn't named, the item alone is
            hits = creature_hit_items.get(owner[1], []) if owner[0] == "n" else []
            if stands and hits and not npc_bait.get(cid) and owner[1] in creature_tpl:
                was = creature_tpl[owner[1]][cc["name"]]
                trigger = (creature_tpl[owner[1]][cc["flags_extra"]] or 0) & 0x80 \
                    or (creature_tpl[owner[1]][cc["unit_flags"]] or 0) & 0x02000000
                npc_bait[cid] = [hits[0] if trigger else
                                 "%s on %s %s" % (hits[0], "an" if was[:1] in "AEIOU" else "a", was)]
            if stands and not npc_bait.get(cid):
                npc_bait[cid] = chain_bait(r, owner)
            # one another creature's death calls for (Joseph Redpath, once Redpath the Corrupted dies), unless the
            # summoner's own script calls for it too (Tabetha's Mana Surges, each also calling the next as it dies)
            roots = smartg.roots(r)
            own = any(owner in script_runners(root) and root[ssc_["event_type"]] != SMART_DEATH for root in roots)
            died = [first[0][1] for first in (script_runners(root)[:1] for root in roots
                                              if root[ssc_["event_type"]] == SMART_DEATH)
                    if first and first[0] != owner and first[0] != ("n", cid) and first[0][0] == "n"
                    and first[0][1] in creature_tpl]
            if died and not own and not npc_bait.get(cid) and not npc_note.get(cid):
                npc_note[cid] = "After %s Dies" % creature_tpl[died[0]][cc["name"]]
            if stands and owner[0] == "o":
                object_summoners[cid].add(owner[1])
    for cid, (oid, _) in overrides.SUMMONED_AT.items():
        for r in (gr if cid in unspawned else []):
            if r[grc["id"]] == oid:
                npc_spawns[cid][r[grc["map"]]].append((r[grc["position_x"]], r[grc["position_y"]]))
                npc_heights[cid][r[grc["map"]]].append(r[grc["position_z"]])
                npc_bait[cid] = [go_names.get(oid, "?")]
                script_summoned += 1
    report.append("summoned creatures placed by a spell focus or a script's summon: %d" % (summoned + script_summoned))
    # Creatures the server's C++ scripts summon at fixed coordinates (tools/scripts_scan.py: the Twilight Corrupter at
    # Twilight Grove), for those still without a spawn
    code_summoned = set()
    if scripts_scan.scripts_dir():
        still = {cid for cid in unspawned if not any(npc_spawns.get(cid, {}).values())}
        for cid, m, x, y, z, _ in scripts_scan.summons():
            if cid in still and (x, y) not in npc_spawns[cid][m]:
                npc_spawns[cid][m].append((x, y))
                npc_heights[cid][m].append(z)
                code_summoned.add(cid)
        report.append("creatures placed where a server script summons them: %d" % len(code_summoned))
    else:
        report.append("creatures placed where a server script summons them: none, no scripts folder found")
    # creatures the C++ turns another into take that one's spawns (tools/overrides.py BECOMES: the Stave's demons)
    for cid, (was, _, _) in overrides.BECOMES.items():
        if cid in unspawned and not any(npc_spawns.get(cid, {}).values()):
            for m, pts in list(npc_spawns.get(was, {}).items()):
                npc_spawns[cid][m] = list(pts)
                npc_heights[cid][m] = list(npc_heights.get(was, {}).get(m, [0] * len(pts)))
    # creatures a gossip option's spell summons stand at the option's owner (the Skull Piles of Skettis), and objects
    # an option's script places at written-out coordinates are spawns there (Shandy Glossgleam's Clean Laundry)
    gossip_placed = 0
    for cid, (step, _) in gossip_summons.items():
        owner_ids = set(script_entries[step.kind].get(step.script, []))
        rows = [(r[crc["map"]], r[crc["position_x"]], r[crc["position_y"]], r[crc["position_z"]])
                for r in cr if r[crc["id1"]] in owner_ids] if step.kind == "n" else \
            [(r[grc["map"]], r[grc["position_x"]], r[grc["position_y"]], r[grc["position_z"]])
             for r in gr if r[grc["id"]] in owner_ids]
        if rows and cid in unspawned and not any(npc_spawns.get(cid, {}).values()):
            gossip_placed += 1
            for m, x, y, z in rows:
                npc_spawns[cid][m].append((x, y))
                npc_heights[cid][m].append(z)
    for oid, m, x, y, z in {o for step in gossip_steps for o in step.objects}:
        if oid in need_objects and not any(obj_spawns.get(oid, {}).values()):
            obj_spawns[oid][m].append((x, y))
            obj_heights[oid][m].append(z)
            gossip_placed += 1
    report.append("creatures and objects placed where a quest's gossip summons them: %d" % gossip_placed)
    object_placed = 0
    for cid, (act, fixed) in object_summons.items():
        owner_ids = set(script_entries["o"].get(act.script, []))
        rows = [fixed] if fixed else [(r[grc["map"]], r[grc["position_x"]], r[grc["position_y"]],
                                       r[grc["position_z"]]) for r in gr if r[grc["id"]] in owner_ids]
        if rows and not any(npc_spawns.get(cid, {}).values()):
            object_placed += 1
            for m, x, y, z in rows:
                npc_spawns[cid][m].append((x, y))
                npc_heights[cid][m].append(z)
        npc_bait[cid] = npc_bait.get(cid) or sorted({object_tpl[o][goc["name"]] for o in owner_ids}) or None
        object_summoners[cid].update(owner_ids)
    report.append("creatures placed where an object's script summons them: %d" % object_placed)

    # Creatures and objects a battleground's or Wintergrasp's code spawns from its own position tables, which no
    # database table has (tools/scripts_scan.py: Alterac Valley's quartermasters, Wintergrasp's commanders)
    battle = scripts_scan.battle_spawns() if scripts_scan.scripts_dir() else []
    bare_n = {e for e, *_ in battle if e in need_npcs and not any(npc_spawns.get(e, {}).values())}
    bare_o = {e for e, *_ in battle if e in need_objects and not any(obj_spawns.get(e, {}).values())}
    for e, m, x, y, z in battle:
        for bare, spawns, heights in ((bare_n, npc_spawns, npc_heights), (bare_o, obj_spawns, obj_heights)):
            if e in bare and (x, y) not in spawns[e][m]:
                spawns[e][m].append((x, y))
                heights[e][m].append(z)
    report.append("creatures and objects placed from battleground code: %d" % len(bare_n | bare_o))

    # Whatever is still without a spawn that something placed summons: a smart_scripts summon (action 12 a creature,
    # 50 an object) or spell cast (11, 85, 86, 134) whose spell summons it, directly or through an event's script; or
    # a creature or object script's SummonCreature, SummonGameObject or spell (tools/scripts_scan.py, a dungeon's
    # scripts on its map: Majordomo Executus calls Ragnaros). It comes at the summon's written-out spot, else the
    # target position smart_scripts gives, else where the summoner stands; a summoner placed this way places what it
    # summons in turn. An action list (source type 9, numbered owner * 100 + n) is a creature's or an object's.
    SAI_SUMMON_OBJECT = 50
    edges = collections.defaultdict(list)
    become_bait = {}
    # each creature an item's spell turns into another: the names of the creatures it's used on, {name: article}
    become_from, npc_used_on = {}, {}

    # what a summon sets out only when another creature's or object's script calls for it (smart.Graph's roots past
    # the summoner: Shandy Glossgleam's option sets off Aquanos, who sets out the Clean Laundry), or a data set, an
    # action done or a timed event nothing in the database causes (the server's C++, a vehicle's spell). The report
    # below lists the quests that need one with nothing saying what to do; walking into an areatrigger needs nothing.
    SAI_FROM_OUTSIDE, SOURCE_AREATRIGGER = {38, 59, 72}, 2
    set_out_from_outside = set()
    # who runs each row (smart.Graph): a creature or object, one spawn ("gn"/"go", by guid), or for an action list
    # whatever calls it
    for r in ss_rows:
        action, param = r[ssc_["action_type"]], r[ssc_["action_param1"]]
        owners = smartg.owners(r)
        owner = owners[0] if owners else None
        tx, ty, tz = r[ssc_["target_x"]], r[ssc_["target_y"]], r[ssc_["target_z"]]
        at = (tx, ty, tz) if r[ssc_["target_type"]] == TARGET_POSITION and (tx or ty) else None
        # update entry (36) turns the owner into the creature: it stands where the owner does (Vaelan)
        made = [("n", param)] if action in (SAI_SUMMON, SAI_UPDATE_TEMPLATE) else [("o", param)] \
            if action == SAI_SUMMON_OBJECT else \
            [("n", c) for c in spell_summoned.get(param, ())] + [("o", o) for o in spell_places.get(param, ())] \
            if action in SAI_CASTS else []
        for thing in made:
            edges[thing] += [(o, None, at) for o in owners]
        roots = smartg.roots(r) if action in (SAI_SUMMON, SAI_SUMMON_OBJECT) and param else []
        # every way in a chain: one of the summoner's own (Tabetha's Mana Surges, as Mana Surges is taken) explains it
        chained = [root for root in roots if root[ssc_["source_type"]] != SOURCE_AREATRIGGER and (
            root[ssc_["event_type"]] in SAI_FROM_OUTSIDE or not set(smartg.owners(root)) & set(owners))]
        if roots and len(chained) == len(roots):
            set_out_from_outside.update(made)
        # a creature an item's spell turns another into: using the item on that one is its bait (the Amulet of
        # Spirits on Spirit of Kolk makes Kolk, who drops the Gem of the First Khan)
        hit_by = spell_items.get(r[ssc_["event_param1"]], []) if r[ssc_["event_type"]] == SAI_SPELLHIT else []
        if action == SAI_UPDATE_TEMPLATE and hit_by and owner and owner[0] == "n" and owner[1] in creature_tpl:
            was = creature_tpl[owner[1]][cc["name"]]
            many = sum(len(pts) for pts in npc_spawns.get(owner[1], {}).values()) > 1
            article = ("an " if was[:1] in "AEIOU" else "a ") if many else ""
            become_from.setdefault(param, {}).setdefault(was, article)
            become_bait[param] = ["%s on %s" % (hit_by[0], " or ".join(
                "%s%s" % (art, name) for name, art in sorted(become_from[param].items())))]
    # fixed summon positions (creature_summon_groups, gameobject_summon_groups): a creature's, an object's or a map's
    # own (Hyjal's waves; Stratholme puts the Enchanted Scarlet Thread at one of four spots)
    for table, made in (("creature_summon_groups", "n"), ("gameobject_summon_groups", "o")):
        for r in Rows(table, a.cache):
            summoner, kind, entry, x, y, z = r[0], r[1], r[3], r[4], r[5], r[6]
            owner = ("n", summoner) if kind == 0 else ("o", summoner) if kind == 1 else ("map", summoner)
            edges[(made, entry)].append((owner, (summoner, x, y, z) if kind == 2 else None, (x, y, z)))
    # a creature's own spells (creature_template_spell) that summon something put it where the creature is
    for r in Rows("creature_template_spell", a.cache):
        cid, spell = r[0], r[2] or 0
        for thing in [("n", c) for c in spell_summoned.get(spell, ())] + [("o", o) for o in spell_places.get(spell, ())]:
            edges[thing].append((("n", cid), None, None))
    # a summon under a switch on the owner's area comes only at the owner's spawns in that area (each Scourge Cauldron
    # calls its own Cauldron Lord)
    spawns_of = collections.defaultdict(list)
    for r in cr:
        spawns_of[r[crc["id1"]]].append((r[crc["guid"]], r[crc["map"]], r[crc["position_x"]], r[crc["position_y"]]))

    def gated_owners(eid, area):
        return [("gn", g) for g, m, x, y in spawns_of.get(eid, [])
                if area in (areas.area_at(m, x, y), areas.zone_at(m, x, y))]
    for act in script_acts:
        for eid in script_entries[act.kind].get(act.script, []):
            made = [(("n", c), fixed) for c, fixed in act.summons] + [(("o", o), fixed) for o, fixed in act.places]
            made += [(("n", c), None) for s in act.spells for c in spell_summoned.get(s, ())]
            made += [(("o", o), None) for s in act.spells for o in spell_places.get(s, ())]
            made += [(("n", c), None) for c in act.becomes if act.kind == "n"]
            for thing, fixed in made:
                gate = act.areas.get(thing[1]) if thing[0] == "n" and act.kind == "n" and not fixed else None
                for owner in (gate and gated_owners(eid, gate)) or [(act.kind, eid)]:
                    edges[thing].append((owner, fixed, None))
    # a vehicle's passengers (vehicle_template_accessory) ride where the vehicle is, spawned or summoned (Warlord
    # Tartek on Zeptek)
    for r in Rows("vehicle_template_accessory", a.cache):
        edges[("n", r[1])].append((("n", r[0]), None, None))
    # a dungeon's scripts summoning or turning a creature into it with no owner to stand by (the instance script
    # calls Jaina in the Frozen Halls): on the dungeon's map, at the written-out spot, else where its entrance lands
    for kind, entry, m, spot, _ in scripts_scan.instance_summons() if scripts_scan.scripts_dir() else []:
        edges[(kind, entry)].append((("map", m), (m,) + spot if spot else None, None))
    entrance_of = {}
    att, atc = T("areatrigger_teleport")
    for r in att:
        entrance_of.setdefault(r[atc["target_map"]], (r[atc["target_map"]], r[atc["target_position_x"]],
                                                      r[atc["target_position_y"]], r[atc["target_position_z"]]))
    by_guid = {("gn", r[crc["guid"]]): (r[crc["map"]], r[crc["position_x"]], r[crc["position_y"]],
                                        r[crc["position_z"]]) for r in cr}
    by_guid.update({("go", r[grc["guid"]]): (r[grc["map"]], r[grc["position_x"]], r[grc["position_y"]],
                                             r[grc["position_z"]]) for r in gr})

    # the continents of the zones the quests needing a creature or object are filed under (QuestSortID > 0, an
    # AreaTable zone), through its own objective or an objective item it drops or holds
    area_table_map = {r[0]: r[1] for r in dbc.load(os.path.join(a.dbc, "AreaTable.dbc"), "ii" + "x" * 34)}
    item_holders = collections.defaultdict(set)
    for item, pairs in drops.items():
        for _, cid in pairs:
            item_holders[("n", cid)].add(item)
    for item, pairs in obj_drops.items():
        for _, oid in pairs:
            item_holders[("o", oid)].add(item)

    # the quests wanting each creature or object as an objective, and each item (indexed once: asked for many)
    quests_wanting, quests_wanting_item = collections.defaultdict(set), collections.defaultdict(set)
    for qid, rec in out_quests.items():
        for o in rec.NPC_OBJECTIVES or []:
            quests_wanting[("n", o[0]) if o[0] > 0 else ("o", -o[0])].add(qid)
        for o in rec.ITEM_OBJECTIVES or []:
            quests_wanting_item[o[0]].add(qid)

    def quest_maps_of(thing):
        found = set()
        qids = set(quests_wanting.get(thing, ()))
        for item in item_holders.get(thing, ()):
            qids |= quests_wanting_item.get(item, set())
        for qid in qids:
            rec = out_quests[qid]
            if rec.SORT > 0 and rec.SORT in area_table_map:
                found.add(area_table_map[rec.SORT])
            # filed under no zone (the Argent Tournament's quests): the continents its givers stand on
            if rec.SORT <= 0:
                found.update(m for g in rec.START_NPCS or [] for m in npc_spawns.get(g, {}) if m in areas.MAPS)
        return found

    def stands_of(kind, eid):
        spawns, heights = (npc_spawns, npc_heights) if kind == "n" else (obj_spawns, obj_heights)
        out = [by_guid[(kind, eid)]] if (kind, eid) in by_guid else \
            [entrance_of[eid]] if kind == "map" and eid in entrance_of else []
        for m, pts in spawns.get(eid, {}).items() if kind in ("n", "o") else []:
            hs = heights.get(eid, {}).get(m, [])
            out += [(m, x, y, hs[i] if i < len(hs) else 0) for i, (x, y) in enumerate(pts[:10])]
        return out
    chained = 0
    for _ in range(3):
        for (kind, eid), ways in edges.items():
            spawns, heights = (npc_spawns, npc_heights) if kind == "n" else (obj_spawns, obj_heights)
            wanted = eid in (need_npcs if kind == "n" else need_objects)
            if wanted and not any(spawns.get(eid, {}).values()):
                spots = []
                for owner, fixed, at in ways:
                    stands = stands_of(*owner)
                    # a target position with no placed owner to give its map: the one continent with a zone there
                    # (the Blade of Drak'Mar, set out by a Maiden no one spawns)
                    lone = [m for m in areas.MAPS if m != 609 and areas.zone_at(m, at[0], at[1])] \
                        if at and not stands and not fixed else []
                    # several continents have a zone there: the one the quests needing it are filed under
                    lone = [m for m in lone if m in quest_maps_of((kind, eid))] if len(lone) > 1 else lone
                    spots += [fixed] if fixed else [(stands[0][0],) + at] if at and stands else \
                        [(lone[0],) + at] if len(lone) == 1 else stands
                for m, x, y, z in spots[:20]:
                    spawns[eid][m].append((x, y))
                    heights[eid][m].append(z)
                chained += 1 if spots else 0
                owner_objects = [o for (k, o), _, _ in ways if k == "o"]
                if kind == "n" and spots and owner_objects and not npc_bait.get(eid):
                    npc_bait[eid] = sorted({object_tpl[o][goc["name"]] for o in owner_objects if o in object_tpl})
                if kind == "n" and spots:
                    object_summoners[eid].update(owner_objects)
    report.append("creatures and objects placed where whatever summons them stands: %d" % chained)
    for cid, bait in become_bait.items():
        if cid in need_npcs and not npc_bait.get(cid):
            npc_bait[cid] = bait
            npc_used_on[cid] = sorted(become_from[cid])
    # Creatures only handing in a repeatable quest calls up (smart_scripts event 20: Hematus and Blacklash, for the
    # three runestones Seal of the Earth takes), as [seconds they stay, quests]: that quest comes first, so there's
    # no "use the object" bait
    SAI_REWARDED, SUMMON_SECONDS, STAYS_FOR = 20, 300, {1, 2, 3, 4}
    called_by, other_ways = {}, set()
    for r in summon_rows:
        cid = r[ssc_["action_param1"]]
        roots = smartg.roots(r)
        ids = {root[ssc_["event_param1"]] for root in roots if root[ssc_["event_type"]] == SAI_REWARDED}
        if ids and len(roots) == sum(1 for root in roots if root[ssc_["event_type"]] == SAI_REWARDED) \
                and all(q in out_quests and out_quests[q].FLAGS & F["REPEATABLE"] for q in ids):
            stay = r[ssc_["action_param3"]] // 1000 if r[ssc_["action_param2"]] in STAYS_FOR else 0
            entry = called_by.setdefault(cid, [stay or SUMMON_SECONDS, set()])
            entry[1] |= ids
        else:
            other_ways.add(cid)
    called_by = {cid: [stay] + sorted(ids) for cid, (stay, ids) in called_by.items() if cid not in other_ways}
    for cid in called_by:
        npc_bait.pop(cid, None)
    report.append("creatures handing in a repeatable quest calls up: %d" % len(called_by))
    # heroic copies of creatures placed only now, as summons (Nazan (1), once Nazan is placed where Vazruden calls him)
    late_copies = 0
    for cid, base in base_of.items():
        if cid in need_npcs and not any(npc_spawns.get(cid, {}).values()) and any(npc_spawns.get(base, {}).values()):
            late_copies += 1
            for m, pts in list(npc_spawns.get(base, {}).items()):
                npc_spawns[cid][m] = list(pts)
                npc_heights[cid][m] = list(npc_heights.get(base, {}).get(m, []))
    report.append("heroic copies of summoned creatures placed: %d" % late_copies)
    # Givers that offer their quests only at one stop of the path they walk stand there (tools/overrides.py
    # GIVER_STOPS: the Gizelton Caravan's hire stops)
    for cid, ((m, x, y), _, _) in overrides.GIVER_STOPS.items():
        npc_spawns[cid] = collections.defaultdict(list, {m: [(x, y)]})
        npc_heights[cid] = collections.defaultdict(list, {m: [0]})
    # Last, what research found for things still without a spot (tools/overrides_found.py): PLACED_AT's spots, and a
    # credit bunny earned at objects (CREDIT_AT) standing where those objects are
    found_placed = 0
    for (kind, eid), (spots, _) in overrides_found.PLACED_AT.items():
        spawns, heights = (npc_spawns, npc_heights) if kind == "n" else (obj_spawns, obj_heights)
        if eid in (need_npcs if kind == "n" else need_objects) and not any(spawns.get(eid, {}).values()):
            found_placed += 1
            for m, x, y, *z in spots:
                spawns[eid][m].append((x, y))
                heights[eid][m].append(z[0] if z else 0)
    for target, ways in overrides_found.CREDIT_AT.items():
        for (kind, eid), _ in ways if target in need_npcs and not any(npc_spawns.get(target, {}).values()) else []:
            for m, pts in (obj_spawns.get(eid, {}) if kind == "o" else {}).items():
                npc_spawns[target][m] += list(pts)
                npc_heights[target][m] += list(obj_heights.get(eid, {}).get(m, [0] * len(pts)))
    report.append("creatures and objects placed from research (tools/overrides_found.py): %d" % found_placed)

    def spawns(by_map):
        return {m: luawrite.pack_points(pts) for m, pts in sorted(by_map.items())}

    # One packed height per packed point, on instance maps only (the open world has no floors to tell apart)
    def spawn_heights(by_map, heights):
        out = {}
        for m, pts in sorted(by_map.items()):
            if m not in areas.MAPS:
                seen, packed = set(), []
                for (x, y), z in zip(pts, heights[m]):
                    key = (int(round(x)), int(round(y)))
                    if key not in seen:
                        seen.add(key)
                        packed.append(luawrite.pack_coord(z))
                out[m] = "".join(packed)
        return out

    # The navmesh is built without game objects. Gates the server keeps shut (spawned closed, with the locked flag:
    # Loch Modan's into Searing Gorge) are cut out of it; elevators (transports whose animation climbs, Thunder
    # Bluff's) join the ground at their bottom and top stops. Per map, for tools/passes.py and tools/regions.py.
    doors, lifts = collections.defaultdict(list), collections.defaultdict(list)
    if paths.AC_MMAPS:
        gat, gatc = T("gameobject_template_addon")
        locked = {r[gatc["entry"]] for r in gat if (r[gatc["flags"]] or 0) & GO_FLAG_LOCKED}
        # each transport's path as offsets from where it spawns, in its own frame: (x, y, z)
        climb = collections.defaultdict(list)
        for r in dbc.load(os.path.join(a.dbc, "TransportAnimation.dbc"), "xixfffx"):
            climb[r[0]].append((r[1], r[2], r[3]))
        gos, gosc = T("gameobject")
        for r in gos:
            oid, mid = r[gosc["id"]], r[gosc["map"]]
            tpl, x, y, z = object_tpl.get(oid), r[gosc["position_x"]], r[gosc["position_y"]], r[gosc["position_z"]]
            if tpl and tpl[goc["type"]] == GO_DOOR and r[gosc["state"]] == 1 and oid in locked:
                doors[mid].append((round(x, 1), round(y, 1), round(z, 1)))
            elif tpl and tpl[goc["type"]] == GO_TRANSPORT and climb.get(oid):
                # its lowest and highest points, turned by the way it faces: a gondola travels sideways too
                low, high = min(climb[oid], key=lambda p: p[2]), max(climb[oid], key=lambda p: p[2])
                o = r[gosc["orientation"]]
                cos, sin = math.cos(o), math.sin(o)
                stops = [(round(x + px * cos - py * sin, 1), round(y + px * sin + py * cos, 1), round(z + pz, 1))
                         for px, py, pz in (low, high)]
                if high[2] - low[2] > LIFT_MIN_CLIMB:
                    lifts[mid].append(stops[0] + stops[1])

    # The zone of the ground each spawn stands on, where it isn't the terrain's above it: ground the passes and
    # regions count for another zone (tools/passes.py absorbs a zone's stray pieces into the zone they open into).
    # Overmaster Pyron's floor by the Blackrock Depths door lies under Searing Gorge's map but is Burning Steppes'
    # ground inside the mountain. {(map, x, y): zone}, at whole yards.
    ground_zone = {}
    if paths.AC_MMAPS:
        import passes as zone_passes
        for mid in (0, 1, 530, 571):
            points = set()
            for by_kind, heights in ((npc_spawns, npc_heights), (obj_spawns, obj_heights)):
                for eid, by_map in by_kind.items():
                    pts, zs = by_map.get(mid, ()), heights.get(eid, {}).get(mid, ())
                    if len(pts) == len(zs):
                        points |= {(int(round(x)), int(round(y)), z) for (x, y), z in zip(pts, zs) if z}
            c = zone_passes.load(paths.AC_MMAPS, mid, sorted(doors[mid]), a.cache)
            for (x, y, _), zone in zone_passes.ground_zones(c, points).items():
                if zone != areas.zone_at(mid, x, y):
                    ground_zone[(mid, x, y)] = zone
            del c
        report.append("spawns filed under the zone of the ground they stand on, not the terrain's: %d"
                      % len(ground_zone))

    # Each usual spawn's zone (the ground's, else the terrain's, tools/areas.py), in the same order as its packed
    # point, so the maps can leave out spawns across a zone's border. Maps without terrain get none.
    def spawn_zones(by_map):
        out = {}
        for m, pts in sorted(by_map.items()):
            if m in areas.MAPS:
                seen, zones = set(), []
                for x, y in pts:
                    key = (int(round(x)), int(round(y)))
                    if key not in seen:
                        seen.add(key)
                        zones.append(luawrite.pack_coord(ground_zone.get((m,) + key) or areas.zone_at(m, x, y)))
                out[m] = "".join(zones)
        return out

    def event_spawns(by_event):
        return {e: spawns(by_map) for e, by_map in sorted(by_event.items())}

    UNIT_NPC_FLAG_QUESTGIVER = 0x2
    # NPCs whose script takes the quest giver flag away as they spawn or reset (Morja, until Jubjub is found):
    # their quests only open after a scripted event, so they don't count as givers
    SMART_EVENTS_AT_SPAWN = {11, 25, 37}  # respawn, reset, AI init
    SET_NPC_FLAG, REMOVE_NPC_FLAG, TARGET_SELF = 81, 83, 1
    ss, ssc = T("smart_scripts")
    scripted_off = set()
    for r in ss:
        if (r[ssc["source_type"]] == 0 and r[ssc["entryorguid"]] > 0
                and r[ssc["event_type"]] in SMART_EVENTS_AT_SPAWN and r[ssc["target_type"]] == TARGET_SELF):
            action, flags = r[ssc["action_type"]], r[ssc["action_param1"]]
            if ((action == REMOVE_NPC_FLAG and flags & UNIT_NPC_FLAG_QUESTGIVER)
                    or (action == SET_NPC_FLAG and not flags & UNIT_NPC_FLAG_QUESTGIVER)):
                scripted_off.add(r[ssc["entryorguid"]])
    report.append("quest givers a script turns off at spawn: %d" % len(scripted_off & need_npcs))
    out_npcs = {}
    # Which faction each NPC talks to, from its faction template (FactionTemplate.dbc): hostile to a faction's group
    # (Horde 4, Alliance 2) or naming its faction (Horde 67, Alliance 469) among its enemies, it attacks that side.
    # 1 Horde only, 2 Alliance only, 0 neither; nil for both, the usual case. (templates: loaded for disguises)

    def talks_to(template):
        t = templates.get(template)
        side = 3
        if t:
            side = ((0 if t[5] & 4 or 67 in t[6:10] else 1) | (0 if t[5] & 2 or 469 in t[6:10] else 2))
        return side if side != 3 else None

    # The reputation an NPC answers to: its template's faction when that has a standing (Faction.dbc's
    # reputationListID). The server takes the player's own rank with it, so below Neutral the NPC won't talk
    # (Player::GetNPCIfCanInteractWith, Unit::GetFactionReactionTo).
    with_rep = {r[0] for r in dbc.load(os.path.join(a.dbc, "Faction.dbc"), "ii" + "x" * 55) if r[1] >= 0}

    def rep_faction(template):
        t = templates.get(template)
        return t[1] if t and t[1] in with_rep else None

    for cid in sorted(need_npcs):
        r = creature_tpl.get(cid)
        if r is not None:
            flagged = (r[cc["npcflag"]] or 0) & UNIT_NPC_FLAG_QUESTGIVER
            giver = 1 if flagged and cid not in scripted_off else 0
            out_npcs[cid] = records.Npc([
                r[cc["name"]], r[cc["subname"]] or "", r[cc["minlevel"]], r[cc["maxlevel"]],
                spawns(npc_spawns.get(cid, {})), giver, event_spawns(npc_event_spawns.get(cid, {})),
                spawn_zones(npc_spawns.get(cid, {})), talks_to(r[cc["faction"]]),
                spawn_heights(npc_spawns.get(cid, {}), npc_heights.get(cid, {})), npc_bait.get(cid),
                npc_note.get(cid), sorted(summoned_by[cid]) if summoned_by.get(cid) else None,
                {m: paths_ for m, paths_ in sorted(npc_patrols[cid].items())} if cid in npc_patrols else None,
                rep_faction(r[cc["faction"]]),
                list(overrides.LED_TO[cid][:3]) if cid in overrides.LED_TO else None, npc_used_on.get(cid),
                called_by.get(cid)])
    report.append("npcs one side only: %d Horde, %d Alliance" % (
        sum(1 for v in out_npcs.values() if v.SIDE == 1), sum(1 for v in out_npcs.values() if v.SIDE == 2)))
    # A chest with several spawns comes back this many seconds after it's looted (its spawns' most common
    # spawntimesecs), so a route can send players to another spawn meanwhile (the Half-Buried Bottles' 15 minutes)
    def respawn(oid, kind):
        times = [t for t in obj_respawns.get(oid, ()) if t > 0]
        return collections.Counter(times).most_common(1)[0][0] if kind == GO_CHEST and len(times) > 1 else None

    out_objects, keyed = {}, 0
    for oid in sorted(need_objects):
        r = object_tpl.get(oid)
        if r is not None:
            lock = object_lock(oid)
            keyed += bool(lock)
            # an unseen focus object goes by what it stands for ("Altar of Zanza Spell Focus")
            name = r[goc["name"]]
            name = re.sub(r" Spell Focus( \(DND\))?$", "", name) if r[goc["type"]] == GO_SPELL_FOCUS else name
            out_objects[oid] = records.Object([
                name, r[goc["type"]], spawns(obj_spawns.get(oid, {})),
                event_spawns(obj_event_spawns.get(oid, {})), spawn_zones(obj_spawns.get(oid, {})),
                spawn_heights(obj_spawns.get(oid, {}), obj_heights.get(oid, {})), lock,
                respawn(oid, r[goc["type"]])])
    report.append("objects needing a key or a profession to open: %d" % keyed)
    report.append("event-only spawns: %d NPCs, %d objects" % (len(npc_event_spawns), len(obj_event_spawns)))
    report.append("npcs: %d (%d without spawns), objects: %d (%d without spawns)" % (
        len(out_npcs), sum(1 for v in out_npcs.values() if not v.SPAWNS),
        len(out_objects), sum(1 for v in out_objects.values() if not v.SPAWNS)))

    # Each quest's zones, for the zone quest list: its QuestSortID area up AreaTable's parents to a zone with a map
    # (a dungeon's area goes to the zone its entrance is in, from Map.dbc's corpse point), else the terrain zones
    # its givers stand in, failing those where it's turned in
    area_map = {r[0]: r[1] for r in dbc.load(os.path.join(a.dbc, "AreaTable.dbc"), "iii" + "x" * 33)}
    entrance = {r[0]: (r[59], r[60], r[61])
                for r in dbc.load(os.path.join(a.dbc, "Map.dbc"), "i" * 58 + "fiff" + "i" * 4)}
    zone_maps = {r[2] for r in areas.world_map_areas()
                 if r[2] and r[1] in areas.MAPS}

    def area_zone(area):
        m = area_map.get(area)
        zone = 0
        if m in areas.MAPS:
            zone = areas.zone_of_area(area)
        elif m in entrance and entrance[m][0] in areas.MAPS:
            zone = areas.zone_at(*entrance[m])
        return zone if zone in zone_maps else 0

    def spawn_zone_set(kind, ids):
        found = set()
        usual, by_event = (npc_spawns, npc_event_spawns) if kind == "n" else (obj_spawns, obj_event_spawns)
        for i in ids:
            for by_map in [usual.get(i, {})] + list(by_event.get(i, {}).values()):
                for m, pts in by_map.items():
                    if m in areas.MAPS:
                        found.update(areas.zone_at(m, x, y) for x, y in pts)
        return found & zone_maps

    zoned = collections.Counter()
    for qid, rec in out_quests.items():
        zone = area_zone(rec.SORT) if rec.SORT > 0 else 0
        zones = {zone} if zone else spawn_zone_set("n", rec.START_NPCS) | spawn_zone_set("o", rec.START_OBJECTS)
        zones = zones or spawn_zone_set("n", rec.END_NPCS) | spawn_zone_set("o", rec.END_OBJECTS)
        rec.ZONES = sorted(zones)
        zoned["sort" if zone else ("spawns" if zones else "none")] += 1
    report.append("quest zones: %d from their sort, %d from givers or turn-ins, %d with none" % (
        zoned["sort"], zoned["spawns"], zoned["none"]))
    for qid, rec in out_quests.items():
        # each [creature or -object, killed], and the creature it's done beside when its script acts only there
        rec.SCRIPTED = [t + [scripted_near[(qid, t[0])]] if (qid, t[0]) in scripted_near else t
                        for t in scripted_for[qid]] if scripted_for.get(qid) else None
    report.append("quests a script completes, with its creature or object: %d"
                  % sum(1 for q in out_quests if scripted_for.get(q)))

    # Quests that start from an item only a creature drops that an object calls up, where the object opens only for
    # a player who needs what's in it (gameobject_template_addon flag 4): the item can only be got while a quest
    # needing that loot is in the log. The Fathom Stone holds Amongst the Ruins' Fathom Core, and opening it calls
    # Baron Aquanis, whose Strange Water Globe starts Baron Aquanis. Field 34: those quests, one of which has to be
    # in the log.
    GO_FLAG_INTERACT_COND = 4
    gat_, gatc_ = T("gameobject_template_addon")
    cond_objects = {r[gatc_["entry"]] for r in gat_ if (r[gatc_["flags"]] or 0) & GO_FLAG_INTERACT_COND}
    loot_of_object = collections.defaultdict(set)
    for r in Rows("gameobject_loot_template", a.cache):
        for oid in loot_objects.get(r[0], []):
            loot_of_object[oid].add(r[1])
    needed_by = collections.defaultdict(set)
    for qid, rec in out_quests.items():
        for o in rec.ITEM_OBJECTIVES or []:
            needed_by[o[0]].add(qid)
    during = 0
    for qid, rec in out_quests.items():
        windows, free = set(), False
        for item in rec.START_ITEMS or []:
            for _, cid in drops.get(item, []):
                gates = {q for o in object_summoners.get(cid, ()) if o in cond_objects
                         for i in loot_of_object.get(o, ()) for q in needed_by.get(i, ()) if q != qid}
                windows |= gates if cid not in spawned_ids else set()
                free = free or not gates or cid in spawned_ids
        gated = sorted(windows) if windows and not free else None
        rec.START_DURING = gated
        during += 1 if gated else 0
    report.append("quests starting from an item got only while another quest is in the log: %d" % during)

    # Escorts: quests a creature walks with the player (or follows them) once it's taken, failed if it dies, so the
    # player stays with it on foot: a warp or a flight would leave it behind. Field 35: [creature, map, x, y], the
    # creature and where its walk ends (the quest's done there), or [creature] when that isn't known.
    # From smart_scripts: taking the quest starts a waypoint path (event 19 ACCEPTED_QUEST, its links included, to
    # action 53 WP_START), or a path carries the quest to complete at its end (WP_START's fourth parameter, Captured
    # Arko'narin's second path); from the C++ scripts (tools/scripts_scan.py escorts), a creature that starts an
    # escort or a follow and gives the quest.
    SAI_ACCEPTED_QUEST, SAI_WP_START = 19, 53
    escort_of, escort_path = {}, {}
    # a walk started (action 53) for the quest it names, or set off by the quest being taken (smart.Graph's roots:
    # through links and action lists)
    for r in smartg.with_action({SAI_WP_START}):
        owner = script_owner(r)
        q = r[ssc_["action_param4"]]
        if owner and q in out_quests:
            escort_of.setdefault(q, owner)
            escort_path[q] = r[ssc_["action_param2"]]
        # the walker's own script only: another creature's quest setting it walking (Mogor into the Ring of Blood,
        # Tapoke Jahn to the fight) isn't an escort
        for root in smartg.roots(r) if owner else []:
            q = root[ssc_["event_param1"]] if root[ssc_["event_type"]] == SAI_ACCEPTED_QUEST else None
            if q in out_quests and ("n", owner) in script_runners(root):
                escort_of.setdefault(q, owner)
                escort_path.setdefault(q, r[ssc_["action_param2"]])
    script_escorts = scripts_scan.escorts() if scripts_scan.scripts_dir() else {}
    cpp_escorts = 0
    for cid, r in creature_tpl.items():
        for q in script_escorts.get(r[cc["ScriptName"]], ()) if r[cc["ScriptName"]] else ():
            if q in out_quests and cid in (out_quests[q].START_NPCS or []) and q not in escort_of:
                escort_of[q] = cid
                cpp_escorts += 1
    path_end = {}
    for table in ("waypoints", "script_waypoint"):
        for r in Rows(table, a.cache):
            entry, point, x, y = r[0], r[1], r[2], r[3]
            if (table, entry) not in path_end or point > path_end[(table, entry)][0]:
                path_end[(table, entry)] = (point, x, y)
    escorts_out = 0
    for qid, rec in out_quests.items():
        cid = escort_of.get(qid)
        end = path_end.get(("waypoints", escort_path.get(qid))) or path_end.get(("script_waypoint", cid))
        home = next(iter(npc_spawns.get(cid, {})), None) if cid else None
        rec.ESCORT = ([cid, home, round(end[1], 1), round(end[2], 1)] if end and home is not None else [cid]) \
            if cid else None
        escorts_out += 1 if cid else 0
        # an escort is done where its walk ends: an action list crediting it (Rescue OOX-17/TN!) is no place to go
        kept = [t for t in rec.SCRIPTED or [] if (qid, t[0]) not in from_lists] if cid else rec.SCRIPTED
        rec.SCRIPTED = kept or None
    report.append("escort quests: %d (%d from C++ scripts), %d with where the walk ends"
                  % (escorts_out, cpp_escorts, sum(1 for rec in out_quests.values() if rec.ESCORT and len(rec.ESCORT) > 1)))
    # the reputation goal: {faction, standing} (worked out with the quests)
    # quest pools: {pool, how many of its quests a period offers} (pool_quest, pool_template), the server offering
    # only that many a day of a pool's dailies (Toxic Tolerance's hatchling dailies: one of four)
    pool_limit = {r[0]: r[1] for r in Rows("pool_template", a.cache)}
    quest_pool = {r[0]: [r[1], pool_limit[r[1]]] for r in Rows("pool_quest", a.cache) if pool_limit.get(r[1])}
    for qid, rec in out_quests.items():
        rec.REP_GOAL = rep_goal.get(qid)
        rec.DISGUISE = disguises.get(qid)
        rec.POOL = quest_pool.get(qid)
        if qid in quest_focus:
            rec.FOCUS = quest_focus[qid]
    report.append("quests in a pool a period offers only some of: %d" % sum(1 for q in quest_pool if q in out_quests))

    # Client DBCs: area triggers, and names the addon matches against the game's localized API
    at = dbc.load(os.path.join(a.dbc, "AreaTrigger.dbc"), "iiffffffff")
    used_at = {t for q in out_quests.values() for t in q[25]}
    out_triggers = {r[0]: [r[1], round(r[2]), round(r[3]), round(max(r[5], r[6], r[7]) or 5)]
                    for r in at if r[0] in used_at}
    skills = dbc.load(os.path.join(a.dbc, "SkillLine.dbc"), "iii" + "s" + "x" * 16 + "x" * 17 + "x" + "x" * 17 + "x")
    used_skills = {q[18] for q in out_quests.values() if q[18]}
    used_skills |= {c[1] for q in out_quests.values() for grp in q[27] for c in grp if c[0] == 7}
    used_skills |= {way[0] for o in out_objects.values() for way in o[6] or [] if way[0]}
    used_skills |= {skill for _, skill, _ in craft_of.values()} | set(gather_skill.values())
    out_skills = {r[0]: r[3] for r in skills if r[0] in used_skills}
    faction_fmt = "i" + "x" * 22 + "s" + "x" * 33
    factions = dbc.load(os.path.join(a.dbc, "Faction.dbc"), faction_fmt)
    used_factions = set()
    for q in out_quests.values():
        if q[20]:
            used_factions.add(q[20])
        used_factions.update(q[22][0::2])
        used_factions.update(c[1] for grp in q[27] for c in grp if c[0] == 5)
    used_factions.update(n[14] for n in out_npcs.values() if n[14])
    out_factions = {r[0]: r[1] for r in factions if r[0] in used_factions}
    # WorldMapArea: the zone maps' world bounds, for placing points on them; a zone map drawn in floors (Dalaran)
    # has none of its own and takes its first floor's, and each floor's bounds go with it (DungeonMap.dbc)
    wma = areas.world_map_areas()
    levels = areas.floors()
    plain = {r[0]: r[4] != r[5] for r in dbc.load(os.path.join(a.dbc, "WorldMapArea.dbc"), "iiisffffiii")}
    out_floors = {r[0]: {f: [round(v, 1) for v in b] for f, b in sorted(levels[r[1]].items())}
                  for r in wma if r[2] and not plain[r[0]] and levels.get(r[1])}
    # AreaTable: the zones' display names ("Dustwallow Marsh", where WorldMapArea says "Dustwallow")
    zone_names = {r[0]: r[1] for r in dbc.load(os.path.join(a.dbc, "AreaTable.dbc"), "i" + "x" * 10 + "s" + "x" * 24)}
    out_maps = {r[0]: [r[1], r[2], r[3], round(r[4], 1), round(r[5], 1), round(r[6], 1), round(r[7], 1),
                       zone_names.get(r[2], r[3])] for r in wma}
    # WDM's cave and sub-zone maps (dbc/wdm, tools/extract_wdm.py): a map the client switches to inside a cave,
    # drawn within its zone's map. Each takes its zone's AreaTable zone, so the zone's spawns inside its bounds show,
    # and the zone's map ID; a map that names no zone takes the zone the terrain has at its middle.
    out_caves = {}
    wdm_wma = os.path.join(a.dbc, "wdm", "WorldMapArea.dbc")
    if os.path.isfile(wdm_wma):
        wdm_names = {r[0]: r[1] for r in dbc.load(os.path.join(a.dbc, "wdm", "AreaTable.dbc"),
                                                  "i" + "x" * 10 + "s" + "x" * 24)}
        zones = {k: m for k, m in out_maps.items() if m[1] and m[3] != m[4]}
        zone_map = {(m[0], m[1]): k for k, m in zones.items()}
        for r in dbc.load(wdm_wma, "iiisffffiii"):
            middle = r[1] in areas.MAPS and areas.zone_at(r[1], (r[6] + r[7]) / 2, (r[4] + r[5]) / 2)
            parent = r[10] if r[10] in zones else zone_map.get((r[1], middle))
            if r[0] not in out_maps and r[1] in areas.MAPS and r[4] != r[5] and parent:
                out_caves[r[0]] = [r[1], zones[parent][1], r[3], round(r[4], 1), round(r[5], 1), round(r[6], 1),
                                   round(r[7], 1), wdm_names.get(r[2], r[3]), parent]
    report.append("cave maps (WDM): %d" % len(out_caves))
    # Zone passes from the server's navmesh (tools/passes.py): where the ground leads from one zone into the next,
    # each { zoneA, zoneB, x, y, the subzone's name }
    out_passes, out_regions, region_zones = {}, {}, {}
    if paths.AC_MMAPS:
        import passes as zone_passes
        # (doors and lifts: worked out above, before the spawns' zones)
        for mid in (0, 1, 530, 571):
            out_passes[mid] = [[za, zb, x, y, zone_names.get(area, "")]
                               for za, zb, x, y, area in zone_passes.passes(
                                   paths.AC_MMAPS, mid, report, a.cache, sorted(doors[mid]), sorted(lifts[mid]))
                               if (mid, za, zb) not in overrides.PASS_BLOCKED]
        report.append("zone passes blocked by hand: %d zone pairs" % len(overrides.PASS_BLOCKED))
        # Regions inside zones (tools/regions.py): ground cut apart by cliffs, joined at ramps and cave mouths
        import regions as zone_regions
        # QGPS_REGION_ZONES=361,490 works those zones out again; the others come from the cache
        redo = {int(z) for z in os.environ.get("QGPS_REGION_ZONES", "").split(",") if z.strip()}
        for mid in zone_regions.MAPS:
            # what's under the ground: spawns nearer a lower layer than the top
            points, flat = [], []
            for kind, by_kind, heights in (("n", npc_spawns, npc_heights), ("o", obj_spawns, obj_heights)):
                for eid, by_map in by_kind.items():
                    pts, zs = by_map.get(mid, ()), heights.get(eid, {}).get(mid, ())
                    # only heights that line up with their points (copied spawns can come with none)
                    if len(pts) == len(zs):
                        points += [(x, y, z) for (x, y), z in zip(pts, zs)]
                    flat += [("%s%d" % (kind, eid), x, y) for k, (x, y) in enumerate(pts)
                             if len(pts) != len(zs) or not zs[k]]
            # NPCs players deal with (any NPC flag: quest givers, vendors, trainers) stand where players can walk
            served = [(r[crc["position_x"]], r[crc["position_y"]], r[crc["position_z"]]) for r in cr
                      if r[crc["map"]] == mid and (creature_tpl.get(r[crc["id1"]]) or [0] * (cc["npcflag"] + 1))
                      [cc["npcflag"]]]
            # the cities' rooms, from the server's collision (optional: tools/vmaps.py, numpy)
            rooms = None
            if paths.AC_VMAPS:
                import vmaps
                rooms = vmaps.Rooms(paths.AC_VMAPS, mid, a.dbc)
            found = zone_regions.regions(paths.AC_MMAPS, mid, report, a.cache, sorted(doors[mid]), redo,
                                         zone_regions.spawn_cells(points), served,
                                         out_passes.get(mid), region_zones, rooms if rooms and rooms.ok else None)
            if found:
                out_regions[mid] = found
                # a spot with no height over a mine or a city's lower floor reads the top one: give it one
                unsure = zone_regions.over_floors(region_zones[mid], flat)
                report.append("spots without a height where floors lie over each other on map %d: %d%s" % (
                    mid, len(unsure), unsure and " (%s)" % ", ".join(unsure) or ""))
    else:
        report.append("zone passes: none, AC_MMAPS isn't set (tools/paths.py)")
    # WorldMapContinent: where each continent map sits on the world map (offset in tiles, scale), keyed by the
    # continent's WorldMapArea; only those drawn on Azeroth's world map (Outland has its own)
    continent_area = {r[1]: r[0] for r in wma if r[2] == 0}
    out_world = {continent_area[r[1]]: [r[6], r[7], round(r[8], 3)]
                 for r in dbc.load(os.path.join(a.dbc, "WorldMapContinent.dbc"), "iiiiiifffffffi")
                 if r[13] == 1 and r[1] in continent_area}
    # Dungeons and raids (Map.dbc instance types 1 and 2): where each is entered on a continent (its corpse point,
    # where a ghost goes back in) and its name, so objectives inside one lead to its door
    map_fmt = ["x"] * 66
    for i, c in ((0, "i"), (2, "i"), (5, "s"), (59, "i"), (60, "f"), (61, "f")):
        map_fmt[i] = c
    map_rows = dbc.load(os.path.join(a.dbc, "Map.dbc"), "".join(map_fmt))
    out_instances = {r[0]: [r[3], round(r[4]), round(r[5]), r[2]]
                     for r in map_rows if r[1] in (1, 2) and r[3] in areas.MAPS and (r[4] or r[5])}
    # One with no corpse point (The Arcatraz, the Ruby Sanctum, the Deeprun Tram) is entered where a teleporter
    # into it stands on a continent (areatrigger_teleport, AreaTrigger.dbc)
    # Battlegrounds (Map.dbc instance type 3) by name: a quest whose targets or turn-in are only in one says to queue
    out_battlegrounds = {r[0]: r[2] for r in map_rows if r[1] == 3}
    trigger_pos = {r[0]: r for r in dbc.load(os.path.join(a.dbc, "AreaTrigger.dbc"), "iiffffffff")}
    tp_rows, tpc_ = T("areatrigger_teleport")
    for r in map_rows:
        if r[1] in (0, 1, 2) and r[0] not in areas.MAPS and r[0] not in out_instances:
            door = next((trigger_pos[t[tpc_["ID"]]] for t in tp_rows if t[tpc_["target_map"]] == r[0]
                         and t[tpc_["ID"]] in trigger_pos and trigger_pos[t[tpc_["ID"]]][1] in areas.MAPS), None)
            if door:
                out_instances[r[0]] = [door[1], round(door[2]), round(door[3]), r[2]]
    # Each instance's Dungeon Finder entries, its wings where it has several (Scarlet Monastery's four): the entry's
    # ID and name (LFGDungeons.dbc, normal dungeons and raids, no holiday ones), where its teleporter puts you
    # inside (areatrigger_teleport, matched by name) and where that teleporter stands outside (AreaTrigger.dbc), else
    # the instance's own entrance, and 1 for a raid. An objective inside is in the wing whose inside point is nearest it.
    lfg_fmt = ["x"] * 49
    for i, c in ((0, "i"), (1, "s"), (23, "i"), (24, "i"), (25, "i"), (26, "i")):
        lfg_fmt[i] = c
    entries = [r for r in dbc.load(os.path.join(a.dbc, "LFGDungeons.dbc"), "".join(lfg_fmt))
               if r[2] in out_instances and r[3] == 0 and not r[4] & LFG_HOLIDAY and r[5] in (1, 2)]
    trigger_at = {r[0]: r for r in at}
    teleports, tpc = T("areatrigger_teleport")
    by_map = collections.Counter(r[2] for r in entries)
    out_wings = collections.defaultdict(list)
    for lid, name, m, _, _, kind in entries:
        own = overrides.WING_TELEPORT.get(lid)
        tps = [t for t in teleports if t[tpc["target_map"]] == m
               and (t[tpc["ID"]] == own[0] if own else (t[tpc["Name"]].split(" (")[0] == name or by_map[m] == 1))]
        tp = tps[0] if tps else None
        door = trigger_at.get(tp[tpc["ID"]]) if tp else None
        outside = (door[1], door[2], door[3]) if door and door[1] in areas.MAPS else tuple(out_instances[m][:3])
        inside = (round(tp[tpc["target_position_x"]]), round(tp[tpc["target_position_y"]])) if tp else (0, 0)
        point = overrides.WING_POINT.get(lid)
        stand_in = point and next((r for r in cr if r[crc["map"]] == m and point[0] in
                                   (r[crc["id1"]], r[crc["id2"]], r[crc["id3"]])), None)
        if stand_in:
            inside = (round(stand_in[crc["position_x"]]), round(stand_in[crc["position_y"]]))
        wing = [lid, name, inside[0], inside[1], outside[0], round(outside[1]), round(outside[2])]
        if kind == LFG_RAID:
            wing.append(1)
        out_wings[m].append(wing)
    report.append("dungeon finder entries: %d, in %d instances" % (len(entries), len(out_wings)))

    # Holidays as the game's calendar shows them (English name and texture), with the AzerothCore events
    # they run. Several events can share a holiday as stages (Darkmoon Faire Building, then the Faire):
    # the calendar shows the main one, the highest stage.
    ge, gec = T("game_event")
    by_holiday = collections.defaultdict(list)
    for r in ge:
        if r[gec["holiday"]]:
            by_holiday[r[gec["holiday"]]].append((r[gec["holidayStage"]] or 0, r[gec["eventEntry"]]))
    holiday_names = {r[0]: r[1] for r in dbc.load(os.path.join(a.dbc, "HolidayNames.dbc"), "is" + "x" * 16)}
    out_holidays = []
    for r in dbc.load(os.path.join(a.dbc, "Holidays.dbc"), "i" * 51 + "s" + "iii"):
        stages = by_holiday.get(r[0], [])
        top = max((s for s, _ in stages), default=0)
        events = sorted(e for s, e in stages if s == top)
        if events:
            out_holidays.append([holiday_names.get(r[49], ""), r[51], events])
    report.append("calendar holidays tied to events: %d" % len(out_holidays))

    # Flight paths: the client's taxi nodes on the four continents with a gryphon or wind rider for a faction
    # (side 1 Horde, 2 Alliance, 3 both), placed on the flight master beside them when AzerothCore spawns one,
    # and the flights between them in seconds. Quest and test nodes stay in: the addon only flies between
    # nodes the character's own flight map lists as known.
    flight_masters = {cid for cid, r in creature_tpl.items() if (r[cc["npcflag"]] or 0) & UNIT_NPC_FLAG_FLIGHTMASTER}
    fm_spawns = collections.defaultdict(list)
    for r in cr:
        if r[crc["id1"]] in flight_masters:
            fm_spawns[r[crc["map"]]].append((r[crc["position_x"]], r[crc["position_y"]]))
    out_taxi_nodes = {}
    for r in dbc.load(os.path.join(a.dbc, "TaxiNodes.dbc"), "iifffs" + "x" * 16 + "ii"):
        nid, m, x, y, name, horde, alliance = r[0], r[1], r[2], r[3], r[5], r[6], r[7]
        if m in TAXI_MAPS and (horde or alliance):
            near = min(((math.dist((x, y), p), p) for p in fm_spawns.get(m, [])), default=None)
            if near and near[0] <= FLIGHT_MASTER_RANGE:
                x, y = near[1]
            out_taxi_nodes[nid] = [m, round(x), round(y), name, (1 if horde else 0) | (2 if alliance else 0)]
            # the zone it stands in and its walks to that zone's passes (tools/regions.py), so riding to it or on
            # from it across zones goes through the passes without a search in game
            if region_zones.get(m) and out_passes.get(m):
                import regions as zone_regions
                zone, legs = zone_regions.point_legs(region_zones[m], out_passes[m], round(x), round(y))
                out_taxi_nodes[nid] += [zone, legs] if zone else []
    path_points = collections.defaultdict(list)
    for r in dbc.load(os.path.join(a.dbc, "TaxiPathNode.dbc"), "iiiifffiiii"):
        path_points[r[1]].append((r[2], r[3], r[4], r[5], r[8]))
    out_taxi_paths = []
    for pid, src, dst, _ in dbc.load(os.path.join(a.dbc, "TaxiPath.dbc"), "iiii"):
        pts = sorted(path_points.get(pid, []))
        if src in out_taxi_nodes and dst in out_taxi_nodes and pts and {p[1] for p in pts} == {out_taxi_nodes[src][0]}:
            length = sum(math.dist(p[2:4], q[2:4]) for p, q in zip(pts, pts[1:]))
            out_taxi_paths += [src, dst, round(length / TAXI_SPEED + sum(p[4] for p in pts))]
    report.append("flight nodes: %d, flights: %d" % (len(out_taxi_nodes), len(out_taxi_paths) // 3))
    # A transport's map (Orgrim's Hammer and the Skybreaker over Icecrown, the Sister Mercy) holds its crew at
    # places on the ship, not the world: they're where the ship waits longest on its path (gameobject_template
    # type 15: Data0 the path, Data6 the map), named for the ship
    got, gotc = T("gameobject_template")
    transports = 0
    for r in got:
        tmap, path = r[gotc["Data6"]], path_points.get(r[gotc["Data0"]], [])
        on_world = [p for p in path if p[1] in areas.MAPS]
        if r[gotc["type"]] == 15 and tmap not in areas.MAPS and tmap not in out_instances and on_world:
            wait = max(on_world, key=lambda p: p[4])
            out_instances[tmap] = [wait[1], round(wait[2]), round(wait[3]), r[gotc["name"]], 1]
            transports += 1
    report.append("instances with an entrance: %d, transports placed: %d" % (len(out_instances), transports))
    out_crossings = crossings(T, a, got, gotc, path_points)
    report.append("crossings (ships and portals): %d" % len(out_crossings))

    # Gossip options offered only while a quest is in progress, the step a quest has players take at a creature or
    # object: {[quest] = {n = {[creature] = option text}, o = {...}}}. From the database's gossip option conditions
    # (type 9, quest taken; type 47, quest state with "incomplete" in its mask) on the creature's gossip menu, and the
    # server's C++ (tools/scripts_scan.py: options added under a GetQuestStatus(...) == QUEST_STATUS_INCOMPLETE test).
    QUEST_TAKEN, QUEST_STATE, STATE_INCOMPLETE = 9, 47, 8
    menu_creatures = collections.defaultdict(list)
    for cid, r in creature_tpl.items():
        if r[cc["gossip_menu_id"]] and cid in out_npcs:
            menu_creatures[r[cc["gossip_menu_id"]]].append(cid)
    out_gossip = collections.defaultdict(lambda: {"n": {}, "o": {}})
    option_quests = collections.defaultdict(set)
    for r in conds:
        kind, value, value2 = r[condc["ConditionTypeOrReference"]], r[condc["ConditionValue1"]], r[condc["ConditionValue2"]]
        in_progress = kind == QUEST_TAKEN or (kind == QUEST_STATE and value2 & STATE_INCOMPLETE)
        text = option_texts.get((r[condc["SourceGroup"]], r[condc["SourceEntry"]]))
        if r[condc["SourceTypeOrReferenceId"]] == 15 and in_progress and not r[condc["NegativeCondition"]] \
                and text and value in out_quests:
            for cid in menu_creatures.get(r[condc["SourceGroup"]], []):
                out_gossip[value]["n"][cid] = text
            option_quests[(r[condc["SourceGroup"]], r[condc["SourceEntry"]])].add(value)
    # A creature or object a script summons, set off by a quest's gossip option somewhere back along the script, its
    # own or another's (smart.Graph's roots: "Tipsy" McManus's barrel; A Suitable Disguise's Clean Laundry, which
    # Aquanos sets out once Shandy Glossgleam's option has run its course): {text, whom to ask} on it, for that quest
    spawned_objects = {r[grc["id"]] for r in gr}
    for r in ss_rows:
        action, made = r[ssc_["action_type"]], r[ssc_["action_param1"]]
        kind = "n" if action == SAI_SUMMON else "o" if action == SAI_SUMMON_OBJECT else None
        owned = {"n": out_npcs, "o": out_objects}.get(kind, {})
        for root in smartg.roots(r) if made in owned else []:
            asked = script_runners(root)
            option = (root[ssc_["event_param1"]], root[ssc_["event_param2"]])
            if root[ssc_["event_type"]] == SAI_GOSSIP_SELECT and asked and asked[0][0] == "n":
                for qid in option_quests.get(option, ()):
                    out_gossip[qid][kind].setdefault(made, [option_texts[option],
                                                            creature_tpl[asked[0][1]][cc["name"]]])
    # A creature an option summons takes the option naming it (or the only one); an object an option's script places
    # takes it with whom to ask, as {text, name}
    options_of = collections.defaultdict(list)
    for step in gossip_steps:
        options_of[(step.quest, step.script)].append(step.text)
    for step in gossip_steps:
        owned = {"n": out_npcs, "o": out_objects}[step.kind]
        for eid in script_entries[step.kind].get(step.script, []) if step.quest in out_quests else []:
            if eid in owned:
                out_gossip[step.quest][step.kind].setdefault(eid, step.text)
        owner_name = next((creature_tpl[e][cc["name"]] if step.kind == "n" else object_tpl[e][goc["name"]]
                           for e in script_entries[step.kind].get(step.script, [])), None)
        for oid in {o[0] for o in step.objects} if step.quest in out_quests and owner_name else set():
            if oid in out_objects:
                out_gossip[step.quest]["o"].setdefault(oid, [step.text, owner_name])
    # the option a creature's script hands an objective item over for (Jaina's Autograph)
    item_quests = collections.defaultdict(list)
    for qid, rec in out_quests.items():
        for o in rec.ITEM_OBJECTIVES or []:
            item_quests[o[0]].append(qid)
    for item, cid, text in gossip_gives:
        for qid in item_quests.get(item, []) if cid in out_npcs else []:
            out_gossip[qid]["n"].setdefault(cid, text)
    for cid, (step, _) in gossip_summons.items():
        name = creature_tpl[cid][cc["name"]].lower()
        options = options_of[(step.quest, step.script)]
        text = next((t for t in options if name in t.lower()), options[0] if len(options) == 1 else None)
        if text and cid in out_npcs and step.quest in out_quests:
            out_gossip[step.quest]["n"].setdefault(cid, text)
    # an option offered only beside another creature (the Corrupted Saber's, beside Winna Hazzard) is chosen there,
    # on the creature that offers it: {text, whom to talk to} under the one it's beside
    for (qid, entry), near in sorted(scripted_near.items()):
        own = out_gossip[qid]["n"] if qid in out_gossip else {}
        text = own.get(entry)
        whom = next((c for c in sorted(own) if c != entry), entry)
        if text and near in out_npcs:
            own.setdefault(near, [text, creature_tpl[whom][cc["name"]]])
    report.append("quests with a gossip option to choose: %d" % len(out_gossip))
    # Quests a target of which (a creature or object to kill or use, or what drops an objective item) has no spawn
    # and comes only from a summon another creature's script or a timer sets off, with no gossip note there: what the
    # player does to make it come is in a script chain the build doesn't follow. One line each in
    # cache/script_chains.txt; a growing list is the sign to teach smart.Graph data sets, actions done and timers.
    spawned_npcs = {r[crc["id1"]] for r in cr} | {r[crc["id2"]] for r in cr} | {r[crc["id3"]] for r in cr}
    # a dropper counts for a quest item, or one it gives at least half the time (not Fras Siabi's Runecloth)
    QUEST_ITEM_CLASS, SURE_DROP = 12, 50
    hidden = []
    for qid, rec in sorted(out_quests.items()):
        targets = {("n", o[0]) if o[0] > 0 else ("o", -o[0]) for o in rec.NPC_OBJECTIVES or []}
        for o in rec.ITEM_OBJECTIVES or []:
            quest_item = o[0] in items_all and items_all[o[0]][ic["class"]] == QUEST_ITEM_CLASS
            targets |= {("n", cid) for chance, cid in drops.get(o[0], []) if quest_item or chance >= SURE_DROP}
            targets |= {("o", oid) for chance, oid in obj_drops.get(o[0], []) if quest_item or chance >= SURE_DROP}
        noted = out_gossip[qid] if qid in out_gossip else {"n": {}, "o": {}}
        for kind, entry in sorted(targets & set_out_from_outside):
            spawned = entry in (spawned_npcs if kind == "n" else spawned_objects)
            # a bait, a note or the items that call it up say what to do already (the Brazier of Beckoning)
            said = kind == "n" and bool(npc_bait.get(entry) or npc_note.get(entry) or summoned_by.get(entry)
                                       or called_by.get(entry))
            if not spawned and not said and entry not in noted[kind]:
                name = (creature_tpl[entry][cc["name"]] if kind == "n" and entry in creature_tpl
                        else object_tpl[entry][goc["name"]] if kind == "o" and entry in object_tpl else "?")
                hidden.append("%d\t%s\t%s\t%d\t%s" % (qid, rec.NAME, kind, entry, name))
    with open(os.path.join(a.cache, "script_chains.txt"), "w", encoding="utf8") as f:
        f.write("".join(line + "\n" for line in hidden))
    report.append("quests needing a target only another script or a timer sets out, with no note there: %d "
                  "(cache/script_chains.txt)" % len({line.split("\t")[0] for line in hidden}))
    out_emotes = {}
    for qid, by_npc in emote_steps.items():
        kept = {cid: v for cid, v in by_npc.items() if cid in out_npcs}
        if kept and qid in out_quests:
            out_emotes[qid] = kept
    report.append("quests with an emote to make: %d" % len(out_emotes))

    # Quests no one can finish: an objective item nothing in AzerothCore gives, by any loot table, vendor, quest,
    # starting gear, achievement, spell that creates items or script that hands items over (the old mount exchanges
    # want mount items no longer handed out). They're marked unavailable.
    obtainable = set()
    for table in ("creature_loot_template", "gameobject_loot_template", "item_loot_template", "reference_loot_template",
                  "fishing_loot_template", "skinning_loot_template", "pickpocketing_loot_template",
                  "disenchant_loot_template", "prospecting_loot_template", "milling_loot_template", "mail_loot_template",
                  "spell_loot_template"):
        obtainable.update(r[1] for r in Rows(table, a.cache))
    obtainable.update(r[2] for r in Rows("npc_vendor", a.cache))
    handed_at_start = collections.defaultdict(set)
    for qid, r in quests.items():
        obtainable.update(r[qc[k]] for k in ["RewardItem%d" % n for n in range(1, 5)]
                          + ["RewardChoiceItemID%d" % n for n in range(1, 7)]
                          + ["ItemDrop%d" % n for n in range(1, 5)] if r[qc[k]])
        if r[qc["StartItem"]]:
            handed_at_start[r[qc["StartItem"]]].add(qid)
    pci, pcc = T("playercreateinfo_item")
    obtainable.update(r[pcc["itemid"]] for r in pci)
    # the quest items creatures and objects are listed as giving (creature_questitem, gameobject_questitem)
    obtainable.update(r[2] for r in Rows("creature_questitem", a.cache))
    obtainable.update(r[2] for r in Rows("gameobject_questitem", a.cache))
    arw, arc = T("achievement_reward")
    obtainable.update(r[arc["ItemID"]] for r in arw if r[arc["ItemID"]])
    obtainable.update(i for items in creates.values() for i in items)
    obtainable.update(r[ssc_["action_param1"]] for r in ss_rows if r[ssc_["action_type"]] == SAI_ADD_ITEM)
    obtainable.update(scripts_scan.handed_items() if scripts_scan.scripts_dir() else ())
    # and, to be safe, anything a script names at all (C++ or a smart_scripts parameter): a quest is only hidden when
    # nothing could give its item
    obtainable.update(scripts_scan.mentioned_numbers() if scripts_scan.scripts_dir() else ())
    obtainable.update(v for r in ss_rows for v in r[ssc_["action_param1"]:ssc_["action_param6"] + 1])
    unobtainable = 0
    for qid, rec in out_quests.items():
        # an item a quest hands over at its start counts for that quest, and for a quest started by it, only when
        # another quest hands it over (the promotional gift vouchers start their own quest and come from nowhere)
        got = lambda item: item in obtainable or bool(handed_at_start.get(item, set()) - {qid})
        missing = [o[0] for o in rec.ITEM_OBJECTIVES or [] if not (got(o[0]) or qid in handed_at_start.get(o[0], ()))]
        only_items = rec.START_ITEMS and not rec.START_NPCS and not rec.START_OBJECTS
        missing += [i for i in rec.START_ITEMS or [] if only_items and not got(i)]
        if missing and not rec.FLAGS & F["UNAVAILABLE"]:
            rec.FLAGS |= F["UNAVAILABLE"]
            unobtainable += 1
            if os.environ.get("QGPS_LIST_UNOBTAINABLE"):
                print("unobtainable", qid, rec.NAME, "|", ", ".join(items_all[i][ic["name"]] if i in items_all else str(i)
                                                                  for i in missing))
    report.append("quests needing an item nothing gives, marked unavailable: %d" % unobtainable)
    # and those research found AzerothCore can't complete (tools/overrides_found.py NOT_ON_AZEROTHCORE: an Alterac
    # Valley commander it never spawns, the old Naxxramas runes)
    not_on_ac = [q for q in overrides_found.NOT_ON_AZEROTHCORE if q in out_quests]
    for qid in not_on_ac:
        out_quests[qid].FLAGS |= F["UNAVAILABLE"]
    report.append("quests AzerothCore can't complete, from research: %d" % len(not_on_ac))
    # what to do, for what research found no place for (TARGET_NOTES): {["n123"] = note}, by kind and ID
    out_notes = {"%s%d" % key: note for key, (note, _) in overrides_found.TARGET_NOTES.items()}

    # Quest items whose use leads to a quest some steps on, for the addon's quest item clean-up: what an item's on-use
    # spell makes (Cuergo's Treasure Map from the Map Fragments), summons (Spell.dbc effects 28, 50, 76; event_scripts
    # command 10 for an event it sends, effect 61: Yeh'kinya's Scroll calls up the Avatar of Hakkar) or wakes (a
    # smart_scripts spell-hit on a creature or object, then what that one's scripts summon or credit: Omokk's Head at
    # Urok's Tribute Pile), followed up to ITEM_USE_DEPTH steps, until an item, creature or object that's part of a
    # quest. Only items the game files as quest items (class 12) and that aren't already a quest's objective, handed
    # over item or starting item.
    ITEM_CLASS_QUEST, ITEM_USE_DEPTH, ITEM_USE_SURE_DROP = 12, 5, 50
    SPELL_SUMMON, SPELL_SEND_EVENT, SPELL_OBJECTS = 28, 61, {50, 76}
    SAI_SPELLHIT, SAI_SUMMON, SAI_SUMMON_GO, SAI_CREDIT, SAI_QUEST = 8, 12, 50, 33, {15, 26}
    EVENT_CREDIT, EVENT_QUEST, EVENT_SUMMON = 8, 7, 10
    use_fmt = ["x"] * 234
    for i in (0, 71, 72, 73, 110, 111, 112):
        use_fmt[i] = "i"
    spell_leads = collections.defaultdict(set)
    for r in spell_rows("".join(use_fmt)):
        for k in range(3):
            effect, misc = r[1 + k], r[4 + k]
            if effect == SPELL_SUMMON and misc:
                spell_leads[r[0]].add(("n", misc))
            elif effect in SPELL_OBJECTS and misc:
                spell_leads[r[0]].add(("o", misc))
            elif effect == SPELL_SEND_EVENT and misc:
                spell_leads[r[0]].add(("e", misc))
    for spell, made in creates.items():
        spell_leads[spell].update(("i", i) for i in made)
    event_leads = collections.defaultdict(set)
    for r in Rows("event_scripts", a.cache):
        if r[2] in (EVENT_SUMMON, EVENT_CREDIT) and r[3]:
            event_leads[r[0]].add(("n", r[3]))
        elif r[2] == EVENT_QUEST and r[3]:
            event_leads[r[0]].add(("q", r[3]))
    # a timed action list (source type 9, called by action 80) counts as part of the script that calls it: the
    # Challenge to Urok's list summons Urok
    SAI_TIMED_LIST, SOURCE_TIMED_LIST = 80, 9
    script_leads = collections.defaultdict(set)
    for r in ss_rows:
        kind = {0: "n", 1: "o", SOURCE_TIMED_LIST: "t"}.get(r[ssc_["source_type"]])
        entry, action, p1 = r[ssc_["entryorguid"]], r[ssc_["action_type"]], r[ssc_["action_param1"]]
        if kind and entry > 0:
            if r[ssc_["event_type"]] == SAI_SPELLHIT and r[ssc_["event_param1"]] and kind != "t":
                spell_leads[r[ssc_["event_param1"]]].add((kind, entry))
            lead = (("n", p1) if action in (SAI_SUMMON, SAI_CREDIT) else ("o", p1) if action == SAI_SUMMON_GO
                    else ("q", p1) if action in SAI_QUEST else ("t", p1) if action == SAI_TIMED_LIST else None)
            if lead and p1:
                script_leads[(kind, entry)].add(lead)
    # what each item, creature and object is part of
    part_of = collections.defaultdict(set)
    for qid, rec in out_quests.items():
        for o in rec.NPC_OBJECTIVES or []:
            part_of[("n", o[0]) if o[0] > 0 else ("o", -o[0])].add(qid)
            for credit in o[3:]:
                part_of[("n", credit)].add(qid)
        for o in rec.ITEM_OBJECTIVES or []:
            part_of[("i", o[0])].add(qid)
            # a creature or object is part of the quest by dropping its item: a quest item, or one it gives at least
            # half the time (Urok's Warosh's Mojo); not Runecloth, which Urok drops like most creatures there
            quest_drop = o[0] in items_all and items_all[o[0]][ic["class"]] == ITEM_CLASS_QUEST
            for chance, cid in drops.get(o[0], []):
                if quest_drop or chance >= ITEM_USE_SURE_DROP:
                    part_of[("n", cid)].add(qid)
            for chance, oid in obj_drops.get(o[0], []):
                if quest_drop or chance >= ITEM_USE_SURE_DROP:
                    part_of[("o", oid)].add(qid)
        for i in ([rec.SOURCE_ITEM] if rec.SOURCE_ITEM else []) + list(rec.START_ITEMS or []):
            part_of[("i", i)].add(qid)
    for iid, r in items_all.items():
        if r[ic["startquest"]] in out_quests:
            part_of[("i", iid)].add(r[ic["startquest"]])
    direct = {key[1] for key in part_of if key[0] == "i"}

    def use_leads(iid):
        found, seen = set(), set()
        r = items_all[iid]
        frontier = {("s", r[ic["spellid_%d" % k]]) for k in range(1, 6)
                    if r[ic["spellid_%d" % k]] and r[ic["spelltrigger_%d" % k]] == ITEM_SPELL_ON_USE}
        for _ in range(ITEM_USE_DEPTH):
            step = set()
            for node in frontier - seen:
                seen.add(node)
                kind, nid = node
                if kind == "q":
                    found.add(nid)
                else:
                    found |= part_of.get(node, set()) if kind != "s" else set()
                    step |= spell_leads.get(nid, set()) if kind == "s" else set()
                    step |= event_leads.get(nid, set()) if kind == "e" else set()
                    step |= script_leads.get(node, set()) if kind in ("n", "o", "t") else set()
            frontier = step
        return sorted(q for q in found if q in out_quests)

    out_item_quests = {}
    for iid, r in items_all.items():
        if r[ic["class"]] == ITEM_CLASS_QUEST and iid not in direct:
            quests = use_leads(iid)
            if quests:
                out_item_quests[iid] = quests
    report.append("quest items led to a quest by their use: %d" % len(out_item_quests))

    # The capitals (AreaTable flag AREA_FLAG_CAPITAL) and whose they are (team 2 Alliance, 4 Horde), as QuestGPS's
    # sides (1 Horde, 2 Alliance): an object in the other side's capital is out of reach (Ironforge's Testing
    # Equipment for a Horde character, whose own is in Undercity)
    AREA_FLAG_CAPITAL, TEAM_SIDE = 0x100, {2: 2, 4: 1}
    out_capitals = {r[0]: TEAM_SIDE[r[2]]
                    for r in dbc.load(os.path.join(a.dbc, "AreaTable.dbc"), "ixxxi" + "x" * 23 + "i" + "x" * 7)
                    if r[1] & AREA_FLAG_CAPITAL and r[2] in TEAM_SIDE}
    report.append("capitals: %d" % len(out_capitals))

    luawrite.write_split(os.path.join(a.out, "Quests.lua"), "quests", out_quests)
    luawrite.write_split(os.path.join(a.out, "NPCs.lua"), "npcs", out_npcs)
    luawrite.write_split(os.path.join(a.out, "Objects.lua"), "objects", out_objects)
    luawrite.write_split(os.path.join(a.out, "Items.lua"), "items", out_items)
    luawrite.write_split(os.path.join(a.out, "Misc.lua"), "triggers", out_triggers,
                         extra={"skills": out_skills, "factions": out_factions, "maps": out_maps, "world": out_world,
                                "holidays": out_holidays, "taxiNodes": out_taxi_nodes, "taxiPaths": out_taxi_paths,
                                "crossings": out_crossings,
                                "floors": out_floors, "instances": out_instances, "wings": dict(out_wings),
                                "battlegrounds": out_battlegrounds, "capitals": out_capitals,
                                "caves": out_caves, "creditItems": out_credit_items, "passes": out_passes,
                                "regions": out_regions, "deadOnly": out_dead_only, "scriptNeeds": out_script_needs,
                                "gossipNotes": dict(out_gossip), "emoteNotes": out_emotes,
                                "spellFocus": out_spell_focus, "targetNotes": out_notes,
                                "killAfterUse": {m: True for m in sorted(kill_after_use)},
                                "itemQuests": out_item_quests, "repKills": out_rep_kills,
                                "repRivals": out_rep_rivals, "sideLines": out_side_lines})
    # The walk nodes' heights, for clients that give the player's
    heights = {mid: {z: zone_regions.pack_heights(r) for z, r in sorted(zones.items())}
               for mid, zones in region_zones.items()}
    luawrite.write_heights(os.path.join(a.out, "Heights.lua"), heights)
    report.append("walk node heights: %d zones, %d KB" % (
        sum(len(v) for v in heights.values()), sum(len(s) for v in heights.values() for s in v.values()) // 1024))
    report.append("triggers: %d, skills: %d, factions: %d" % (len(out_triggers), len(out_skills), len(out_factions)))
    report.append("quests with POI areas: %d" % len(poi_for))
    # Hand-written overrides whose creature, object, item or quest AzerothCore no longer has (after an update): each
    # is a correction that no longer applies, to look at
    known = {"n": set(creature_tpl), "o": set(object_tpl), "i": set(items_all), "q": set(out_quests)}
    by_kind = [("n", overrides.CREDIT_FROM), ("n", overrides.SUMMONED_AT), ("n", overrides.BECOMES),
               ("n", overrides.NPC_NOTES), ("n", overrides.GIVER_STOPS), ("n", overrides.LED_TO),
               ("n", overrides_found.CREDIT_AT), ("q", overrides.SCRIPTED_BY), ("q", overrides.SIDE_FACTIONS),
               ("q", overrides.NO_GIVER_MARKER), ("q", overrides_found.NOT_ON_AZEROTHCORE),
               ("i", overrides.ITEM_FROM), ("i", overrides_found.GIVEN_BY)]
    stale = [("%s %s" % (kind, k)) for kind, table in by_kind for k in table if k not in known[kind]]
    # (object 0 is a note's stand-in for the objective of hidden tracking quests, not an object)
    stale += ["%s %s" % k for table in (overrides_found.PLACED_AT, overrides_found.TARGET_NOTES) for k in table
              if k[1] != 0 and k[1] not in known[k[0]]]
    report.append("overrides naming nothing AzerothCore has: %d%s" % (len(stale), (" (" + ", ".join(stale[:10]) + ")")
                  if stale else ""))
    import coverage
    report.extend(coverage.report())
    rp =os.path.join(paths.ADDON, "build_report.txt")
    open(rp, "w", encoding="utf8").write("\n".join(report) + "\n")
    print("\n".join(report))


if __name__ == "__main__":
    main()
