"""Records with named fields, laid out by QuestGPS/Fields.lua: the one place a record's layout is written down, for
the build as for the addon. A record is a list (written to Lua as one, field N at Lua index N) whose fields also
read and write by name: rec.ITEM_OBJECTIVES is rec[24] for a quest (NS.Q.ITEM_OBJECTIVES = 25). Setting a field past
the end grows the record, so passes can fill fields in any order without counting positions.
"""
import os, re

FIELDS = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "QuestGPS", "Fields.lua")


def layout(name):
    """{field name: 0-based index} of NS.<name> = { ... } in Fields.lua."""
    text = open(FIELDS, encoding="utf8").read()
    body = re.search(r"NS\.%s = \{(.*?)\n\}" % re.escape(name), text, re.S)
    if not body:
        raise KeyError("no layout NS.%s in Fields.lua" % name)
    return {k: int(v) - 1 for k, v in re.findall(r"(\w+)\s*=\s*(\d+)", body.group(1))}


def record_type(name):
    """A list type whose fields read and write by the names of layout NS.<name>."""
    index = layout(name)

    class Record(list):
        __slots__ = ()
        FIELDS = index

    # a property per field (the build reads fields millions of times; a property is found at once, where
    # __getattr__ runs only after the normal lookup has failed)
    def Field(i):
        def get(self):
            return self[i] if i < len(self) else None

        def put(self, value):
            while len(self) <= i:
                self.append(None)
            self[i] = value
        return property(get, put)

    for field, i in index.items():
        setattr(Record, field, Field(i))
    Record.__name__ = name + "Record"
    return Record


Quest = record_type("Q")
Npc = record_type("NPC")
Object = record_type("OBJ")
Item = record_type("ITEM")
