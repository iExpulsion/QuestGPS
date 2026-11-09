"""Hand-written corrections for what AzerothCore's tables can't say, each with where it comes from.

NO_GIVER_MARKER: quests whose giver only offers them after a script runs, so a giver marker would mislead.
CREDIT_FROM: objective creatures (credit bunnies) the server credits from creatures its code picks, with those
creatures, which join the objective's kill credit sources.
SUMMONED_AT: creatures with no spawn that the server's code summons when an object is used, with that object: the
object's spawns count as theirs, and using it is their bait.
"""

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
