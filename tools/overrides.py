"""Hand-written corrections for what AzerothCore's tables can't say, each with where it comes from.

NO_GIVER_MARKER: quests whose giver only offers them after a script runs, so a giver marker would mislead.
CREDIT_FROM: objective creatures (credit bunnies) the server credits from creatures its code picks, with those
creatures, which join the objective's kill credit sources.
SUMMONED_AT: creatures with no spawn that the server's code summons when an object is used, with that object: the
object's spawns count as theirs, and using it is their bait.
WING_TELEPORT: Dungeon Finder entries (LFGDungeons.dbc) whose teleporter's name in areatrigger_teleport doesn't
match theirs, with the teleporter's ID. It gives the wing its inside point (to tell which wing a spawn is in) and
its own door outside.
"""

WING_TELEPORT = {
    # areatrigger_teleport names them "Dire Maul, East Wing [West] (Entrance)" and so on; one door per wing is
    # enough to tell them apart (East's three entrances lie south of the rest, West's to the north, North's east)
    34: (3183, "Dire Maul - East: East Wing [West] (Entrance)"),
    36: (3186, "Dire Maul - West: West Wing [South] (Entrance)"),
    38: (3189, "Dire Maul - North: North Wing (Entrance)"),
    # all three are "Stratholme - Eastern Plaguelands Instance": 2216 lands at the main gate, 2214 at the back
    40: (2216, "Stratholme - Main Gate"),
    274: (2214, "Stratholme - Service Entrance"),
    26: (3133, "Maraudon - Orange Crystals: Foulspore Cavern [Orange Wing] (Entrance)"),
    272: (3134, "Maraudon - Purple Crystals: The Wicked Grotto [Purple Wing] (Entrance)"),
}

# WING_POINT: wings with no teleporter of their own (reached from inside another, or sharing one door), with a
# creature whose spawn there stands for the wing's inside point. The door stays the instance's.
WING_POINT = {
    273: (12201, "Maraudon - Pristine Waters: Princess Theradras, at its far end"),
    276: (9019, "Blackrock Depths - Upper City: Emperor Dagran Thaurissan"),
    30: (9018, "Blackrock Depths - Prison: High Interrogator Gerstahn, by the entrance"),
    # Lower and Upper Blackrock Spire are left out: they're stacked floors of one map (Omokk and Drakkisath stand 60
    # yards apart across), so a flat nearest point can't tell them apart; they share the one door anyway
}

NO_GIVER_MARKER = {
    3861: "CLUCK!: npc_chicken_cluck (scripts/World/npcs_special.cpp) offers it only after /chicken at a chicken",
}

CREDIT_FROM = {
    # Toxic Tolerance: the Venomhide Poison aura (spell 14792, kill credit for 34157) lands while fighting Venomhide
    # Ravasaurs; no table says who applies it (SpellEffects.cpp special-cases it)
    34157: ([6508], "Toxic Tolerance Kill Credit Bunny: splashed with blood fighting Venomhide Ravasaurs"),
    # They're Alive! Maybe...: npc_webbed_creature (scripts/Kalimdor/zone_bloodmyst_isle.cpp) frees a researcher
    # one time in three when a Webbed Creature dies, and credits it
    17681: ([17680], "Expedition Researcher: freed from Webbed Creatures"),
}

SUMMONED_AT = {
    # The First Trial: go_gilded_brazier (scripts/World/go_scripts.cpp) summons Sangrias Stillblade when used
    17716: (181956, "Sangrias Stillblade: summoned at the Gilded Brazier"),
}

# PASS_BLOCKED: zone borders tools/passes.py finds in the navmesh that players can't cross: (map, zone, zone) ->
# why. The navmesh is built for creatures and has no doors in it.
PASS_BLOCKED = {
    # Dun Morogh to Searing Gorge: the navmesh climbs the mountains between them, too steep for players
    (0, 1, 51): "mountains between Dun Morogh and Searing Gorge",
    # Loch Modan to Searing Gorge: the Searing Gorge gate is locked in 3.3.5 (opened in Cataclysm)
    (0, 38, 51): "the locked Searing Gorge gate",
}
