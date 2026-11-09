"""Hand-written corrections for what AzerothCore's tables can't say, each with where it comes from.

NO_GIVER_MARKER: quests whose giver only offers them after a script runs, so a giver marker would mislead.
CREDIT_FROM: objective creatures (credit bunnies) the server credits from creatures its code picks, with those
creatures, which join the objective's kill credit sources.
"""

NO_GIVER_MARKER = {
    3861: "CLUCK!: npc_chicken_cluck (scripts/World/npcs_special.cpp) offers it only after /chicken at a chicken",
}

CREDIT_FROM = {
    # Toxic Tolerance: the Venomhide Poison aura (spell 14792, kill credit for 34157) lands while fighting Venomhide
    # Ravasaurs; no table says who applies it (SpellEffects.cpp special-cases it)
    34157: ([6508], "Toxic Tolerance Kill Credit Bunny: splashed with blood fighting Venomhide Ravasaurs"),
}
