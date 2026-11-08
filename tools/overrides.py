"""Hand-written corrections for what AzerothCore's tables can't say, each with where it comes from.

NO_GIVER_MARKER: quests whose giver only offers them after a script runs, so a giver marker would mislead.
"""

NO_GIVER_MARKER = {
    3861: "CLUCK!: npc_chicken_cluck (scripts/World/npcs_special.cpp) offers it only after /chicken at a chicken",
}
