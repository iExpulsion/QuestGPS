"""AzerothCore's SmartAI scripts (smart_scripts) as one graph, worked out once for every pass of the build: who owns
each row, and what sets it off.

- A row's owner: the creature (source type 0) or object (1) its entryorguid names, or the one spawn a negative
  entryorguid names (its guid, mapped to the creature's or object's entry). An action list (source type 9, numbered
  owner * 100 + n) belongs to whatever calls it (action 80, or 87/88 naming lists), else to the creature or object
  its number names.
- A row's triggers: the event that sets it off, followed back through links (event 61 runs the row that links to
  it) and, for an action list's rows, the triggers of every row that calls the list.
"""
import collections

SAI_LINK = 61
SAI_CALL_LIST, SAI_CALL_RANDOM, SAI_CALL_RANDOM_RANGE = 80, 87, 88
CALL_LISTS = {SAI_CALL_LIST, SAI_CALL_RANDOM, SAI_CALL_RANDOM_RANGE}
MAX_DEPTH = 10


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
        self._owners, self._triggers = {}, {}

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

    def triggers(self, r, depth=0):
        """The events that set row r off: its own, or through the rows linking on to it, the first that isn't a
        link; for an action list's row, the triggers of every row calling the list."""
        k = self.key(r)
        found = self._triggers.get(k)
        if found is None:
            c = self.c
            row, seen = r, 0
            while row[c["event_type"]] == SAI_LINK and self.key(row) in self.linked_from and seen < MAX_DEPTH:
                src, entry, rid = self.key(row)
                row, seen = self.linked_from[(src, entry, rid)], seen + 1
            out = set()
            if k[0] == 9:
                for caller in self.list_callers.get(k[1], []) if depth < MAX_DEPTH else []:
                    out |= self.triggers(caller, depth + 1)
                # an action list's own rows are timed (event 0): what runs the list is what counts
                if not out:
                    out.add(row[c["event_type"]])
            else:
                out.add(row[c["event_type"]])
            found = frozenset(out)
            if depth == 0:
                self._triggers[k] = found
        return found

    def with_action(self, actions):
        """The rows whose action is one of `actions`."""
        c = self.c
        return [r for r in self.rows if r[c["action_type"]] in actions]
