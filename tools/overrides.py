"""Hand-written corrections for what AzerothCore's tables can't say, each with where it comes from (each table's own
comment has its layout). tools/overrides_found.py has the ones found quest by quest from the coverage report. The
build report lists any entry naming a creature, object, item or quest AzerothCore no longer has.

Instances: WING_TELEPORT (a Dungeon Finder entry's teleporter, where its name doesn't match), WING_POINT (a wing with
no teleporter of its own: a creature standing for its inside).
Quests: NO_GIVER_MARKER (offered only after a script runs), SCRIPTED_BY (completed by C++ at a creature or object),
SIDE_FACTIONS (picking a side by setting a faction's standing).
Creatures: CREDIT_FROM (credit bunnies' real sources), SUMMONED_AT (summoned when an object is used), BECOMES (turned
into by C++), NPC_NOTES (what to do there), GIVER_STOPS (walking givers' offering stop), LED_TO (followers led to
another creature).
Items: ITEM_FROM (handed over by C++), SCRIPT_NEEDS (what C++ checks for first).
Walking: PASS_BLOCKED (navmesh borders players can't cross), WALK_LINKS (ground the navmesh has no polygons for).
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

# (the build finds most from the scripts itself: a creature that turns its quest giver flag on for an emote, like
# CLUCK!'s chicken, tools/scripts_scan.py)
NO_GIVER_MARKER = {
}

CREDIT_FROM = {
    # Toxic Tolerance: the Venomhide Poison aura (spell 14792, kill credit for 34157) lands while fighting Venomhide
    # Ravasaurs; no table says who applies it (SpellEffects.cpp special-cases it)
    34157: ([6508], "Toxic Tolerance Kill Credit Bunny: splashed with blood fighting Venomhide Ravasaurs"),
    # On Nethery Wings: the Protectorate Nether Drake's flight (World/npc_taxi.cpp:86) credits the Void Conduit
    20899: ([20903], "Void Conduit: credited by the Nether Drake's flight"),
}

# (an object's script summoning a creature itself, by spell or SummonCreature, is read by tools/scripts_scan.py:
# Terokk at the Ancient Skull Pile, Sangrias Stillblade from the Gilded Brazier)
SUMMONED_AT = {
    # Guardian of the Monument: go_apexis_relic (Outland/zone_blades_edge_mountains.cpp:1042) starts the monument's
    # game for 35 Apexis Shards, and the game's bunny (npc_simon_bunny) summons the Apexis Guardian there; the
    # relic and the monument share the script, which picks by entry, so the scan can't tell them apart
    22275: (185944, "Apexis Guardian: summoned at an Apexis Monument"),
}

# SCRIPTED_BY: quests the server's C++ completes at a creature or object, which no table says: quest -> (kind, id,
# why). They join the objectives smart_scripts completes.
SCRIPTED_BY = {
    # An Apexis Relic: go_apexis_relic (Outland/zone_blades_edge_mountains.cpp:1042) runs the relic's game, which
    # completes the quest
    11058: ("o", 185890, "Apexis Relic: its game, for an Apexis Shard"),
}

# ITEM_FROM: objective items the server's C++ hands over from a creature, which no loot table says: item ->
# (creature, what to do there, why). The creature becomes the item's source, and what to do its stop's note.
ITEM_FROM = {
    # A Blade Fit For A Champion: npc_lake_frog (Northrend/zone_grizzly_hills.cpp:805) turns a kissed quest frog into
    # the Maiden of Ashwood Lake, whose gossip gives the Ashwood Brand, to a player with the Warts-B-Gone Lip Balm on
    44981: (33224, "Use Warts-B-Gone Lip Balm, Then /kiss a Lake Frog", "Ashwood Brand: from a kissed Lake Frog"),
}

# BECOMES: creatures with no spawn that the server's C++ turns another into (UpdateEntry): creature -> (the one it
# turns from, what turns it, why). They take that one's spawns, and what turns it is their stop's note.
BECOMES = {
    # Stave of the Ancients: npc_stave_of_ancients (World/npc_stave_of_ancients.cpp, entries in its .h) reveals each
    # demon when a player on the quest, without its head yet, talks to its disguise
    14535: (14531, "Talk to Artorius the Amiable", "Artorius the Doombringer: Artorius the Amiable revealed"),
    14533: (14527, "Talk to Simone the Inconspicuous", "Simone the Seductress: Simone the Inconspicuous revealed"),
    14530: (14536, "Talk to Nelson the Nice", "Solenor the Slayer: Nelson the Nice revealed"),
    14534: (14529, "Talk to Franklin the Friendly", "Klinfran the Crazed: Franklin the Friendly revealed"),
}

# NPC_NOTES: what to do at a creature the server's C++ acts on, for its stop's note: creature -> (note, why)
NPC_NOTES = {
    # On Nethery Wings: npc_taxi (World/npc_taxi.cpp:86) offers the Protectorate Nether Drake's flight, which credits
    # the Void Conduit, to a player on the quest with the Phase Disruptor it hands over
    20903: ("Talk to the Nether Drake and Fly", "Protectorate Nether Drake: the flight over the Void Conduit"),
    # Cold Hearted: npc_freed_protodrake (Northrend/zone_storm_peaks.cpp:441) flies home once ridden into the Valley
    # of Ancient Winters and credits the drake and the prisoners aboard there
    29708: ("Ride It, Free Prisoners, Fly Back to Brunnhildar Village",
        "Captive Proto-Drake: the ride the prisoners are freed from"),
    29639: ("Free From a Captive Proto-Drake, Fly Back to Brunnhildar Village",
        "Brunnhildar Prisoner: freed from the drake, credited at the village"),
    # Kodo Roundup: npc_aged_dying_ancient_kodo (Kalimdor/zone_desolace.cpp:435) turns a kodo hit by the Kodo
    # Kombobulator into a Tamed Kodo following the player (LED_TO)
    11627: ("Use Kodo Kombobulator on an Aged, Dying or Ancient Kodo", "Tamed Kodo: a wild kodo, kombobulated"),
}

# GIVER_STOPS: quest givers that walk a path and offer their quests only at one stop on it: creature -> ((map, x, y),
# what to know there, why). Their spot is that stop, in place of their spawns, and its note goes on their pickups.
GIVER_STOPS = {
    # The Gizelton Caravan (Kalimdor/zone_desolace.cpp:255, waypoints in script_waypoint 11625) loops through Desolace
    # and turns its quest giver flag on only at its hire stops, for 4 minutes (TIME_HIRE_STOP): Cork Gizelton heading
    # south at waypoint 77 (Bodyguard for Hire), Rigger Gizelton, whom Cork summons, heading north at waypoint 208
    # (Gizelton Caravan)
    11625: ((1, -684.6, 1232.1), "Offered for 4 Minutes When the Caravan Stops Here Heading South",
        "Cork Gizelton: Bodyguard for Hire only at the southbound hire stop"),
    11626: ((1, -1802.8, 2194.0), "Offered for 4 Minutes When the Caravan Stops Here Heading North",
        "Rigger Gizelton: Gizelton Caravan only at the northbound hire stop"),
}

# LED_TO: creatures that follow the player to another creature, where their credit is given: creature -> (the aura
# the player has while one follows, the creature to bring it to, what to do there, why). While the player has the
# aura its objective leads to that creature, and travel goes on foot.
LED_TO = {
    # Kodo Roundup: npc_aged_dying_ancient_kodo (Kalimdor/zone_desolace.cpp:435): a Tamed Kodo within 10 yards of
    # Smeed Scrabblescrew stops and offers its gossip, which credits the quest and takes away the player's
    # Kombobulator aura (spell 18172)
    11627: (18172, 11596, "Talk to the Tamed Kodo Beside Smeed", "Tamed Kodo: credited beside Smeed"),
}

# SCRIPT_NEEDS: items the server's C++ checks for before something a quest needs happens, which no table says (the
# 2026-11-11 audit, hub plans/questgps-script-requirements.md): ("i", item) for using an item, ("n", creature) or
# ("o", object) for a target -> ([(item, count)], why). They join the reagents and lock keys: the stop says what's
# missing and the route gets it first.
# The scripts' own HasItemCount checks are read where the build can tie them to a step (tools/scripts_scan.py:
# Terokk's offering, the claws and heart Aquementas wants with the Book of Aquor); these are the rest.
SCRIPT_NEEDS = {
    # Outland/zone_blades_edge_mountains.cpp:1042: a relic's game takes 1 Apexis Shard, a monument's 35 (one count
    # picked by entry: `large ? 35 : 1`)
    ("o", 185890): ([(32569, 1)], "Apexis Relic: its game takes a shard"),
    ("n", 22275): ([(32569, 35)], "Apexis Guardian: the monument's game takes 35 shards"),
}

# PASS_BLOCKED: zone borders tools/passes.py finds in the navmesh that players can't cross: (map, zone, zone) ->
# why. The navmesh is built for creatures; locked gates are cut out of it from the game object data already.
PASS_BLOCKED = {
    # Dun Morogh to Searing Gorge: the navmesh climbs the mountains between them, too steep for players
    (0, 1, 51): "mountains between Dun Morogh and Searing Gorge",
}

# WALK_LINKS: ground players walk across that the navmesh has no polygons for: map -> [(end, end, why)], each end
# (x, y, z) on its side's ground. tools/passes.py joins the nearest polygons at the two ends.
WALK_LINKS = {
    0: [
        # Blackrock Mountain's floor by the Blackrock Depths door (Overmaster Pyron, Lothos Riftwaker): the navmesh
        # leaves 26 flat yards between the door's side and Lothos's, so the door's side (603 polygons under both
        # Searing Gorge and Burning Steppes) was ground no one walks to, and routes led into Blackchar Cave above it
        ((-7522, -1049, 182), (-7535, -1072, 182), "Blackrock Mountain floor by the Blackrock Depths door"),
    ],
}

# SIDE_FACTIONS: quests of an exclusive group that pick a side by setting a faction's standing through a scripted
# spell, which no table says: quest -> (faction, why). That side's quests are those rewarding the faction's
# reputation (tools/build.py, Misc `sideLines`; the addon's Sides.lua).
SIDE_FACTIONS = {
    # Sholazar Basin: Frenzyheart Champion's reward spell 53492 casts 53487, a dummy effect (base points 1103, 9000)
    # the server's script reads as Honored with the Frenzyheart Tribe; Hand of the Oracles' 54016 casts 54015 (1104,
    # 9000) for the Oracles. The other tribe turns Hated, and its givers won't talk to you.
    12582: (1104, "Frenzyheart Champion: Honored with the Frenzyheart Tribe"),
    12689: (1105, "Hand of the Oracles: Honored with the Oracles"),
}
