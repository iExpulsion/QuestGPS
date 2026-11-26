"""AzerothCore's SmartAI scripts (smart_scripts) as one graph, worked out once for every pass of the build: who owns
each row, and what sets it off.

- A row's owner: the creature (source type 0) or object (1) its entryorguid names, or the one spawn a negative
  entryorguid names (its guid, mapped to the creature's or object's entry). An action list (source type 9, numbered
  owner * 100 + n) belongs to whatever calls it (action 80, or 87/88 naming lists), else to the creature or object
  its number names.
- A row's triggers: the event that sets it off, followed back through links (event 61 runs the row that links to
  it) and, for an action list's rows, the triggers of every row that calls the list. An event another row causes is
  followed back to that row too: a data set (event 38) to the rows setting that data on the owner (action 45), an
  action done (72) to those doing it on the owner (223), a timed event (59) to the owner's rows creating it (67). So
  Aquanos summoning the Clean Laundry on an action done goes back to the gossip option on Shandy Glossgleam whose
  script does that action on him.
"""
import collections

SAI_LINK = 61
SAI_CALL_LIST, SAI_CALL_RANDOM, SAI_CALL_RANDOM_RANGE = 80, 87, 88
CALL_LISTS = {SAI_CALL_LIST, SAI_CALL_RANDOM, SAI_CALL_RANDOM_RANGE}
MAX_DEPTH = 10
# events another row causes, and the action causing each
SAI_DATA_SET, SAI_ACTION_DONE, SAI_TIMED_EVENT = 38, 72, 59
SAI_SET_DATA, SAI_DO_ACTION, SAI_CREATE_TIMED = 45, 223, 67
CAUSED_BY = {SAI_DATA_SET: SAI_SET_DATA, SAI_ACTION_DONE: SAI_DO_ACTION, SAI_TIMED_EVENT: SAI_CREATE_TIMED}
# events that come by themselves (in or out of combat, a timer, an update) in a phase come from whatever sets the phase
# (action 22): Shandy Glossgleam's laundry steps run out of combat in phase 1, which his gossip option sets
SAI_SET_PHASE = 22
SAI_SELF_TIMED = {0, 1, 59, 60}
# targets naming a creature or an object by entry (target_param1), or one spawn (guid, then entry, in param2)
TARGET_SELF = 1
TARGET_CREATURE_ENTRY, TARGET_OBJECT_ENTRY = {9, 11, 19}, {13, 15, 20}
TARGET_CREATURE_GUID, TARGET_OBJECT_GUID = 10, 14


class Graph:
    def __init__(self, rows, c, creatures, objects, creature_guids=None, object_guids=None):
        """rows and c: smart_scripts and its columns; creatures and objects: the template entries that exist;
        creature_guids and object_guids: {guid: entry} for rows scoped to one spawn."""
        self.rows, self.c = rows, c
        self.creatures, self.objects = creatures, objects
        self.creature_guids, self.object_guids = creature_guids or {}, object_guids or {}
        self.by_key = {(r[c["source_type"]], r[c["entryorguid"]], r[c["id"]]): r for r in rows}
        # the row linking on to each (src, entry, id): its link names that id
        self.linked_from = {(r[c["source_type"]], r[c["entryorguid"]], r[c["link"]]): r for r in rows if r[c["link"]]}
        self.list_callers = collections.defaultdict(list)
        for r in rows:
            act = r[c["action_type"]]
            if act in CALL_LISTS:
                lists = [r[c["action_param1"]]] if act == SAI_CALL_LIST else \
                    [r[c["action_param%d" % k]] for k in range(1, 7)]
                for lid in lists:
                    if lid:
                        self.list_callers[lid].append(r)
        # the rows causing another's event, by (action, first parameter)
        self.causers = collections.defaultdict(list)
        for r in rows:
            if r[c["action_type"]] in CAUSED_BY.values() or r[c["action_type"]] == SAI_SET_PHASE:
                self.causers[(r[c["action_type"]], r[c["action_param1"]])].append(r)
        self._owners, self._triggers = {}, {}

    def _entries(self, owners):
        """Owners as ("n"|"o", entry), a spawn-scoped one by its entry."""
        out = set()
        for o in owners:
            if o[0] in ("n", "o"):
                out.add(o)
            elif self.entry_of(o):
                out.add((o[0][1], self.entry_of(o)))
        return out

    def target_entries(self, r):
        """The creatures and objects row r's action is aimed at, as ("n"|"o", entry), where its target names them."""
        c = self.c
        t, p1, p2 = r[c["target_type"]], r[c["target_param1"]], r[c["target_param2"]]
        if t == TARGET_SELF:
            return self._entries(self.owners(r))
        if t in TARGET_CREATURE_ENTRY and p1:
            return {("n", p1)}
        if t in TARGET_OBJECT_ENTRY and p1:
            return {("o", p1)}
        if t == TARGET_CREATURE_GUID:
            entry = p2 or self.creature_guids.get(p1)
            return {("n", entry)} if entry else set()
        if t == TARGET_OBJECT_GUID:
            entry = p2 or self.object_guids.get(p1)
            return {("o", entry)} if entry else set()
        return set()

    def causes(self, row):
        """The rows that cause row's event when another row does (a data set, an action done, a timed event): those
        aimed at its owner with matching parameters, or for a timed event the owner's own rows creating it."""
        c = self.c
        ev = row[c["event_type"]]
        action = CAUSED_BY.get(ev)
        mine = self._entries(self.owners(row)) if action else set()
        out = []
        for x in self.causers.get((action, row[c["event_param1"]]), []) if mine else []:
            matched = (ev != SAI_DATA_SET or x[c["action_param2"]] == row[c["event_param2"]])
            aimed = self._entries(self.owners(x)) if ev == SAI_TIMED_EVENT else self.target_entries(x)
            if matched and aimed & mine:
                out.append(x)
        # one that comes by itself in a phase: the owner's rows setting that phase
        mask = row[c["event_phase_mask"]]
        if not out and ev in SAI_SELF_TIMED and mask:
            mine = self._entries(self.owners(row))
            for phase in range(1, 13):
                for x in self.causers.get((SAI_SET_PHASE, phase), []) if mask & (1 << (phase - 1)) else []:
                    if self._entries(self.owners(x)) & mine:
                        out.append(x)
        return out

    def key(self, r):
        c = self.c
        return r[c["source_type"]], r[c["entryorguid"]], r[c["id"]]

    def own_owner(self, r):
        """The creature or object a row of source type 0 or 1 is written for: ("n", entry) or ("o", entry), or for a
        row scoped to one spawn ("gn", guid) or ("go", guid), that spawn alone and not every one of its entry (the
        ELM General Purpose Bunny on one beach); None for another source type."""
        src, entry = r[self.c["source_type"]], r[self.c["entryorguid"]]
        if src in (0, 1):
            kind = "n" if src == 0 else "o"
            return (kind, entry) if entry > 0 else ("g" + kind, -entry)
        return None

    def entry_of(self, owner):
        """A spawn-scoped owner's creature or object entry, or None."""
        guids = self.creature_guids if owner[0] == "gn" else self.object_guids if owner[0] == "go" else {}
        return guids.get(owner[1])

    def owners(self, r, depth=0):
        """Every creature and object that runs row r, as sorted ("n"|"o", entry) pairs."""
        k = self.key(r)
        found = self._owners.get(k)
        if found is None:
            src, entry = k[0], k[1]
            out = set()
            if src == 9:
                callers = self.list_callers.get(entry, [])
                for caller in callers if depth < MAX_DEPTH else []:
                    out.update(self.owners(caller, depth + 1))
                if not out:
                    listed = entry // 100
                    out.add(("n", listed) if listed in self.creatures else ("o", listed) if listed in self.objects
                            else None)
                    out.discard(None)
            else:
                own = self.own_owner(r)
                if own:
                    out.add(own)
            found = sorted(out)
            if depth == 0:
                self._owners[k] = found
        return found

    def roots(self, r, depth=0):
        """The rows whose events set row r off, with those events' parameters (which emote, which quest taken):
        r itself, or through the rows linking on to it the first that isn't a link; for an action list's row, the
        roots of every row calling the list (its own timed row when nothing calls it)."""
        c = self.c
        row, seen = r, 0
        while row[c["event_type"]] == SAI_LINK and self.key(row) in self.linked_from and seen < MAX_DEPTH:
            row, seen = self.linked_from[self.key(row)], seen + 1
        out = []
        if r[c["source_type"]] == 9:
            for caller in self.list_callers.get(r[c["entryorguid"]], []) if depth < MAX_DEPTH else []:
                out += self.roots(caller, depth + 1)
        # an event another row causes goes back to that row (a timed event a row of the same script creates)
        for cause in self.causes(row) if not out and depth < MAX_DEPTH else []:
            if cause is not row:
                out += self.roots(cause, depth + 1)
        return out or [row]

    def triggers(self, r):
        """The events that set row r off (roots' event types)."""
        k = self.key(r)
        found = self._triggers.get(k)
        if found is None:
            found = frozenset(root[self.c["event_type"]] for root in self.roots(r))
            self._triggers[k] = found
        return found

    def with_action(self, actions):
        """The rows whose action is one of `actions`."""
        c = self.c
        return [r for r in self.rows if r[c["action_type"]] in actions]
