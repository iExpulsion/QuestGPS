# Data Layout

`tools/build.py` writes `QuestGPS/Data/*.lua` from AzerothCore's world SQL and the client's DBCs. Each file fills a table in `NS.Data`. Records are arrays, so field numbers matter; `QuestGPS/Fields.lua` gives them names (`NS.Q`, `NS.NPC`, `NS.OBJ`, `NS.ITEM`, `NS.TRIGGER`). An empty list is stored as `nil`.

## Quests (`NS.Data.quests[id]`)

Disabled quests (`disables`, source type 1) are left out.

| # | Field | From |
|---|---|---|
| 1 | name | `LogTitle` |
| 2 | level (-1 = the player's level) | `QuestLevel` |
| 3 | minimum level | `MinLevel` |
| 4 | maximum level, 0 for none | `quest_template_addon.MaxLevel` |
| 5 | sort: above 0 a zone (AreaTable ID), below 0 a QuestSort category | `QuestSortID` |
| 6 | races (bit mask, 0 = any) | `AllowableRaces` |
| 7 | classes (bit mask, 0 = any) | `AllowableClasses` |
| 8 | QuestGPS flags, below | `Flags`, `SpecialFlags`, `TimeAllowed`, `QuestSortID` |
| 9, 10, 11 | started by NPCs, objects, items | `*_queststarter`, `item_template.startquest` |
| 12, 13 | turned in to NPCs, objects | `*_questender` |
| 14 | previous quests, signed: above 0 must be turned in, below 0 must be active | `PrevQuestID`, plus quests whose `NextQuestID` names this one |
| 15 | quests whose `RewardNextQuest` is this one | |
| 16 | `RewardNextQuest` | |
| 17 | exclusive group: above 0 one of the group, below 0 all of it | `ExclusiveGroup` |
| 18 | quest this one is a breadcrumb for | `BreadcrumbForQuestId` |
| 19, 20 | required skill and points | `RequiredSkillID`, `RequiredSkillPoints` |
| 21, 22 | minimum reputation faction and value | `RequiredMinRep*` |
| 23 | maximum reputations: `{faction, value, ...}` | `RequiredMaxRep*`, `RequiredFactionId2` / `RequiredFactionValue2` |
| 24 | creature and object objectives: `{{id, count, slot, creditId...}}`; a negative id is an object; slot is 0-3; creditIds are creatures whose `KillCredit` counts for it; for an objective creature that never spawns (a credit bunny), also those whose `smart_scripts` give its credit (action 33), turn into it (action 36, Felblood Initiates into Emaciated Felbloods), or cast or are hit by a spell whose kill credit effect (90, 134) names it, counting spells that trigger it (an action list's creature is its ID / 100); and those `tools/overrides.py` (`CREDIT_FROM`) names where the server's code decides (Toxic Tolerance's Venomhide Ravasaurs) | `RequiredNpcOrGo*` |
| 25 | item objectives: `{{item, count, slot}}`, slot 4-9 | `RequiredItemId*` |
| 26 | area triggers to explore | `areatrigger_involvedrelation` |
| 27 | world event the quest belongs to | `game_event_seasonal_questrelation` |
| 28 | conditions: alternatives (ElseGroups), each a list of `{type, value1, value2, negative}`; type 0 is one the client can't check and passes | `conditions`, source type 19 |
| 29 | item the quest giver hands over | `StartItem` |
| 30 | objective areas: `{{objective, map, worldMapArea, floor, points}}`; objective is the slot of fields 24 and 25, -1 the turn-in | `quest_poi`, `quest_poi_points` |
| 31 | quest type: 62, 81, 85, 88, 89 dungeon and raid, 82 world event, 41 PvP, 0 none | `QuestInfoID` |
| 32 | zones the quest is listed under in the Zone Quests window (AreaTable IDs with a zone map): its sort's area, up `AreaTable.dbc`'s parents to a zone with a map, or for a dungeon the zone its entrance is in (`Map.dbc`'s corpse point); for a sort that's a category, or none, the terrain zones of its givers' spawns (event spawns too), failing those its turn-ins' | `QuestSortID`, `creature`, `gameobject` |
| 33 | objectives a script completes: `{{id, killed}}`, the creature (positive) or object (negative) whose script calls "area explored or event happened" for the quest (actions 15 and 26), killed 1 when it runs on the creature's death, else 0 (used or talked to, such as the Crystal Pylons' gossip). Their objective area is Blizzard's slot 16 | `smart_scripts` |

QuestGPS flags (`NS.QF`): 1 daily, 2 weekly, 4 repeatable, 8 seasonal, 16 monthly, 32 timed, 64 auto-complete (`Flags` 0x10000 or `QuestType` 0: handed in at the giver, never taken into the log, such as The Super Egg-O-Matic), 128 tracking (never shown in the log), 256 unavailable, 512 Dungeon Finder, 1024 explore or event, 2048 PvP, 4096 spell cast, 8192 auto-accept, 16384 no giver marker (set from `tools/overrides.py` for quests a script hands out).

## NPCs, Objects, Items and Triggers

Only what a quest refers to is kept.

- `npcs[id]`: name, subname, minimum level, maximum level, spawns, quest giver (1 if `npcflag` has the quest giver bit and no `smart_scripts` row takes it away as the NPC spawns or resets, as Morja's does until Jubjub is found), event spawns, spawn zones, and the side it talks to: 1 Horde only, 2 Alliance only, 0 neither, `nil` both (its `faction` template in `FactionTemplate.dbc` is hostile to the Horde's group 4 or the Alliance's group 2, or names faction 67 or 469 among its enemies). A quest whose only givers attack the character's faction isn't offered to them. Last, the spawn heights: on instance maps only, one packed height (`position_z`) per packed spawn point, so an addon guiding inside can tell the floors apart. A creature with no spawn that a server event summons (`event_scripts` command 10), where a spell sends that event (`Spell.dbc` effect 61) at its spell focus, gets the summon's spot as a spawn, on the map of the focus object's spawn; the focus's own spot when the summon has none. Lar'korwi and Frostmaw come in this way. So does one a spell with a summon effect calls at its spell focus (at the focus), one a creature's or object's script summons (`smart_scripts` action 12: at the script's target position on its owner's map, else where its owner stands), and one `tools/overrides.py` (`SUMMONED_AT`) says the server's code summons where an object is used (at the object). Such a creature's last field is its bait (the spell's items, or the object to use): for an event, the names of the items whose on-use spell sends that event, after those sending an event that spawns the focus it needs (`event_scripts` command 9), so `{"Preserved Threshadon Meat", "Preserved Pheromone Mixture"}` for Lar'korwi.
- `objects[id]`: name, gameobject type, spawns, event spawns, spawn zones, spawn heights (as for NPCs), and what opening it takes: the ways in from its lock (`Lock.dbc`, by the lock field of its type), any one of which opens it, each `{0, item}` for a key or `{skill line, value}` for lockpicking, herbalism, mining, fishing or inscription; nil when anyone can open it. The keys of objects a quest sends players to come into the data with their own sources, so a route gets the key first.

Spawn zones are `{ [map] = "zzz..." }`, one packed AreaTable zone per usual spawn point, in the same order, from the client's terrain (`tools/areas.py`): the nearest area up the chunk's parents that has a zone map of its own. 0 means no terrain there. The maps leave out points whose zone isn't theirs.
- `items[id]`: name, creature drops, object loot, containers, vendors, quest the item starts, what it's made from (below), and for a quest objective item nothing else gives, the quests that reward it (`RewardItem*`, `RewardChoiceItemID*`; Venomhide Baby Teeth from the hatchling dailies). What it's made from: `{maker item, object, ...}` for a quest objective item another item's on-use spell creates (`item_template.spellid_N` with trigger 0, `Spell.dbc` effect 24 or 157 naming it), with the objects that spell has to be cast at (its `RequiresSpellFocus`, matched to `gameobject_template` type 8 by `Data0`). An objective item nothing makes that the server's code hands over once something is used at a place (the Silver Totem of Aquementas, after the Book of Aquor summons Aquementas at the circle in Tanaris) is made from the item the quest gives, or its starting item holds (`item_loot_template`), whose on-use spell needs a spell focus; an item that already makes another objective doesn't count. Drops are flat `{id, chance%, ...}` lists, highest chance first, without sources under 1% (grouped drops, chance 0, are kept) and at most 300 per item.
- `triggers[id]`: map, x, y, radius (yards).

Spawns are `{[map] = points}`. Event spawns are `{[event] = {[map] = points}}`: spawns that only exist while that game event runs (`game_event_creature` / `game_event_gameobject` with a positive event). Points pack world coordinates in yards three characters each (`tools/luawrite.py`, decoded by `NS.Spawns.Unpack`).

## Misc

- `skills[id]` and `factions[id]`: English names of the skills and factions quests refer to, to match the game's skill list.
- `creditItems`: `{[creature] = {item, object, ...}}`, for a creature objective that never spawns (a credit bunny) whose kill credit an item's on-use spell gives (`item_template.spellid_N` with trigger 0, `Spell.dbc` effect 90 or 134 naming it, or a spell that triggers one), with the objects that spell has to be cast at (its `RequiresSpellFocus`), none when it can be used anywhere. Silithid Eggs fed to a Venomhide Hatchling are `{46382}`: get the Silithid Egg, then use it. Laid out like an item's "made from".
- `passes`: `{[map] = {{zoneA, zoneB, x, y, name}, ...}}`, where the ground leads from one zone into the next, from the server's navmesh (`tools/passes.py`): every link between two zones' walkable polygons (by the client's terrain zones, without steps steeper than 50 degrees or open sea), grouped into passes 150 yards apart, a long open border sampled every 400 yards, at most 8 points per zone pair. Each zone's small pieces of ground that don't reach its main ground (the rim above Un'Goro's cliffs) count as the zone they border, so no pass leads onto them. The navmesh is built without game objects, so two kinds are added from the world SQL: gates spawned closed with the locked flag (`gameobject.state` 1, `gameobject_template_addon.flags` 0x2, Loch Modan's into Searing Gorge) cut the navmesh within 15 yards, and elevators and gondolas (type 11 transports whose `TransportAnimation.dbc` path climbs over 10 yards, the Great Lift) are a pass between the zones of the ground at their bottom and top stops, one at each stop. A stop is the path's lowest or highest point, its offset turned by the way the transport faces, so a gondola's far end lands where it really does. Crossings `tools/overrides.py` (`PASS_BLOCKED`) says players can't use are left out. `name` is the subzone at the point ("Timbermaw Hold"). Routes into another zone go from pass to pass (`NS.Passes`).
- `deadOnly`: `{[quest] = item}`, quests whose giver or turn-in only the dead see (`creature_template.flags_extra` 0x400, Gaeriyan of Meet at the Grave), with the item that kills the character to see them (an on-use spell with `Spell.dbc` effect 1, the Videre Elixir) among the items of the quest or the three quests before it, 0 when there's none.
- `holidays`: `{{name, texture, events}}`, the calendar holidays (`Holidays.dbc`, English name from `HolidayNames.dbc`) with the AzerothCore events (`game_event.holiday`) they run. Only the highest `holidayStage` is kept, the stage the calendar shows (the Darkmoon Faire itself, not its Building stage).
- `maps[worldMapAreaId]`: map, AreaTable zone (0 for a continent), internal name, the map's world bounds (left, right, top, bottom) for `NS.Spawns.ToZone`, and the zone's display name from AreaTable. The game's `GetCurrentMapAreaID()` is one more than this ID; use `NS.Spawns.MapArea`. A continent zone map drawn in floors (Dalaran) has no bounds in WorldMapArea.dbc, so it takes its first floor's from `DungeonMap.dbc`.
- `floors[worldMapAreaId]`: `{[floor] = {left, right, top, bottom}}` for those maps, each floor's bounds (`DungeonMap.dbc`), so a position and markers are placed on the floor `GetCurrentMapDungeonLevel()` shows: `NS.Spawns.MapArea(key, floor)`.
- `caves[worldMapAreaId]`: the cave and sub-zone maps WDM's client patch adds (Echo Ridge Mine, The Slithering Scar), laid out as `maps` with the zone's map ID last. The AreaTable zone is the zone's, not the cave's own, so the zone's spawns inside the cave's bounds show on it. `NS.Spawns.MapArea` finds them too, and `NS.Spawns.ZoneKey` turns a cave's key into its zone's, so the player's position, routes and markers treat a cave as its zone. Maps that name no zone take the one the terrain has at their middle. Empty when the build finds no WDM DBCs.
- `instances[mapId]`: continent map, x, y, name: where each dungeon and raid (`Map.dbc` instance types 1 and 2) is entered, from its corpse point, the spot a ghost goes back in. Objectives whose creatures or objects are only found inside one lead to its entrance (`NS.Spawns.AddEntrances`).
- `taxiNodes[id]`: map, x, y, name, side (1 Horde, 2 Alliance, 3 both), the flight paths on the four continents (`TaxiNodes.dbc`, nodes with a mount for either faction). The point is the flight master beside the node when AzerothCore spawns one within 300 yards. Quest and test nodes are in too; the addon only flies between nodes the character's flight map lists as known.
- `taxiPaths`: a flat `{from, to, seconds, ...}` list of the direct flights between those nodes (`TaxiPath.dbc`), timed from the length of the path's points (`TaxiPathNode.dbc`) at 32 yards a second plus its stops' delays.
