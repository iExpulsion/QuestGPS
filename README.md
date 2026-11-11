# QuestGPS

A quest helper for WoW 3.3.5a, built on AzerothCore's data. QuestGPS will show which quests you can pick up, where their objectives are, and the route to do them.

**Status: early development.** What works so far:

- **The quest database**, and the check that decides whether your character can take a quest. It follows the server's own rules: previous quests, exclusive groups, breadcrumbs, class, race, level, skills, reputation, dailies and the server's quest conditions.
- **World map markers** for quest givers and turn-ins:
  - a yellow `!` for quests you can pick up, blue for repeatable ones, gray for low-level ones, and red for quests a level or two above you;
  - a yellow `?` where a finished quest is turned in, and a gray one for quests still in progress.

  Hover a marker to see the giver's quests, colored by difficulty. Each zone map shows its own zone only: givers and targets just across its border stay on their own zone's map, and so do routes. Continent maps show every zone's markers, and Azeroth's world map shows those of Kalimdor, the Eastern Kingdoms and Northrend.
- **Objective markers** for the quests in your log, gone once an objective is done:
  - each quest in a color of its own, the same every session, so you can tell one quest's markers from another's; its card in the tracker carries the same color;
  - the shape says what to do: a dot on creatures to kill, a diamond where quest items drop (with the drop chance) or are sold, a square on objects to use, a ring on places to explore;
  - for an item you make by using another (the Etched Phial filled at a moonwell), markers on where that item comes from until it's in your bags, then on where it's used; routes make these two stops, "Get Etched Phial" and "Use Etched Phial";
  - for quests a server script completes when you use or talk to something (Un'Goro's Crystal Pylons) or kill a creature, a marker on it;
  - for targets found only inside a dungeon or raid, a marker on the door of the wing they're in ("Inside Scarlet Monastery - Library"); routes make it an "Enter Scarlet Monastery - Library" stop, and the arrow and tracker lead there. Clicking the arrow there, or "Queue for …" in the quest's menu, queues for that wing in the Dungeon Finder;
  - for creatures with no spawn of their own that a bait summons at a set spot (Frostmaw and Lar'korwi, called by the Fresh Carcass and the Preserved Threshadon Meat), a marker where they appear; the route's stop there says which bait to use ("Use Preserved Threshadon Meat, Then Preserved Pheromone Mixture"), under the arrow and on the route card;
  - a large ring on Blizzard's objective area when the target can't be placed, such as creatures a script summons somewhere unknown. Its tooltip and the arrow say "Quest Area, Exact Spot Unknown", since the target is somewhere around it, not on it, and the route's stop there is named for the objective's line in your quest log.

  Nearby targets of one quest share a marker. Hover it for the creatures there and your progress.

- **World events** from the in-game calendar: holiday quests, and givers that only appear during a holiday (such as the Darkmoon Faire), show while the calendar says it's running. Because the calendar shows what the server sends, this follows the server's own holiday schedule. Events that aren't calendar holidays aren't known yet.

- **Minimap markers**: the same givers, turn-ins and objectives around you, following the minimap's zoom and rotation, on round and square minimaps. Hover one for its tooltip.
- **Tooltips**: creatures, objects and items say which quest in your log needs them and your progress ("Kobold Camp Cleanup: Kobold Vermin slain: 3/8"), with the drop chance on creatures that drop a quest item. Quest givers show the quests they have for you and where to turn in, and items that start a quest say so.

- **Quest tracker** in place of the stock one: your quests under their zone headings, the zone you're in first, each with its objective lines and the distance to its nearest unfinished objective (or its turn-in, once it's done). Each quest is a card with its level in a badge, both colored by difficulty; a check marks the turn-in line of quests ready to turn in, and objectives with a count show it with a progress bar. The window takes the theme's frame, and its title shows how many quests your log holds. Finished objectives gray out and then drop off; timed quests show the time left. An item only other quests give as their reward, such as the Venomhide Baby Teeth, says so on its line ("From 4 Daily Quests"); hover it for those quests and which are done today. It has no marker or route stop, and while it's all that's left the quest shows no distance.
  - Click a quest to focus it: its markers grow on the world map and minimap. Right-click for Focus, Show on Map (the zone the quest leads to), Pin, Link to Chat, Share and Abandon. Shift-click links it in chat and Ctrl-click shows it on the map; all three clicks can be set to other actions. Click a zone heading to fold it.
  - In combat or a dungeon it can fold to its title or hide. Quests ready to turn in can show their title only, or drop off.
  - Quests with a usable item get its button in their card, under the level badge (in its place when level badges are off, since objective lines keep the badge's indent either way), and so do quests that have you use an item from your bags for an objective, such as the Etched Phial filled at a moonwell, once it's in your bags. It's a secure button, which can't move in combat, so while one shows the cards keep their places during a fight and catch up when it ends.
  - The map on the title bar routes the zone you're in, and stops the route while one runs; it lights up then.
  - Drag the title bar to move it; the `-` button folds it to its title. It grows away from the screen corner it's nearest, so a tracker at the bottom grows upward and one on the left keeps its menus and item buttons on its right. The Anchor option sets a corner instead.

- **Routes** through a zone: QuestGPS orders every pickup, objective and turn-in into one path and leads you along it.
  - An arrow points at the next stop with its distance, and inside a kill or loot area it points at the nearest target. The world map shows the route as numbered rings, the next stop large and gold, joined by a dotted line that's bright up to the next stop and faint after; click a ring to go there next. It's drawn on every map that shows the way: each zone map on the continent with the stops inside it (the flight out of Tanaris on Tanaris's map), the continent's map, and Azeroth's world map. The minimap shows dots toward the next few, and a card at the top of the tracker shows the next stop, where it is, how many are left and the two after it. When the next stop is an objective of a quest with an item button, the card carries that button too, under its arrow as on a quest card, so it's at hand with the quest's zone folded.
  - Kill and collect objectives go to their densest camp, and a big objective weighs more than a single NPC. An item that one other quest gives you is got by doing that quest on the way: The Videre Elixir's elixir is Gregan Brewspewer's, for an Evoroot, so the route gets the Evoroot and hands it in to him before going on. Items several quests or dailies give (Venomhide Baby Teeth) stay a note in the tracker. A quest is always picked up before its objectives and turned in after them. A quest the giver takes straight away without it ever entering your log (The Super Egg-O-Matic and its Hippogryph Egg) has no pickup: the route gets its items, then hands them in. Since only the hand-in ties it to a zone, it joins a zone's route only when the hand-in and every item still needed are there, or the items are already in your bags; The Spectral Chalice's Gold Bars aren't hunted in Tanaris for a hand-in in Blackrock Depths.
  - **Completionist Assist** (on by default) also picks up every quest in the zone you can take, low-level ones included, and adds the follow-ups each turn-in opens, up to three steps down a chain. A quest only an item starts is picked up by looting the item from the nearest creature or object that drops it at least 10% of the time ("Loot Sharptalon's Claw"), unless it's already in your bags. The Routes page can leave low-level, dungeon and raid, profession, PvP or world event quests out of its pickups; quests already in your log stay on the route.
  - The order stays put while you walk; it's worked out again when a stop is done, when you skip one, or when you change zones. Within a zone it goes in straight lines; into another zone it goes through the passes between zones, worked out from the server's navmesh: from Felwood to Winterspring the arrow says "To Winterspring" and leads through Timbermaw Hold, not over the mountains, then on once you're through. Where you can fly, it flies straight.
  - **Cave maps**: with WDM's map patch in the client, the cave maps it adds (Echo Ridge Mine, The Slithering Scar) show the markers and route of the zone around them, and the arrow, tracker and route carry on inside as in the zone. Markers in a cave's bounds include those on the ground above it.
  - The map on the tracker's title bar routes the zone you're in, as does `/qgps route`. For a quest in another zone on your continent, Route to Quest in its menu routes just that quest: its objectives, then its turn-in, moving on to the next zone when its part in one is done. For one in your zone, focus it.
  - **Flight paths**: Route to Quest flies when that's quicker than riding there. Riding is timed along the straight line with an allowance for going around things, and into another zone along the passes between zones (Tanaris to Un'Goro's southern hive goes around the crater wall, down its ramp). The arrow takes you to the flight master ("Fly to Thunder Bluff"), a pulsing gold ring marks the destination on the flight map, and the route goes on from where you land. It only uses flight paths your character knows, which QuestGPS learns each time you open a flight master's map: open one once per continent. `/qgps flights` lists what it knows, and the Routes page can turn this off. Boats, zeppelins and portals aren't known yet. Server modules can add their own ways around, such as a server's teleports, which you cast by clicking the arrow. Routes through your own zone take a teleport too, when it saves at least 30 seconds on the way to the next stop. Right-click the arrow to skip a stop, or the tracker's route card to skip, plan again or stop. Focusing a quest points the arrow at it, route or not, planned just as Route to Quest plans it: the flight, warp or pass on the way first ("Fly to Marshal's Refuge", or "Warp to Un'Goro Crater" to click, even for a quest on another continent), then its objectives camp by camp in a fixed order, named for their quest log lines ("Get Etched Phial", "Enter Sunken Temple"), then its turn-in. The world map shows its dotted line and numbered stops, and the minimap its dots, in place of the route's while it's focused; click a stop on the map to go there next, and right-click the arrow to skip one. Once its stops are done, right-click stops focusing, and the arrow goes back to the route; so does clicking the quest in the tracker again. The tracker's distances for quests in another zone follow the passes too. A quest whose objectives can't be placed, such as an escort, points at its nearest known spot. When a server module has a way into the zone the arrow leads to that the arrow isn't taking, such as a warp it hasn't seen land yet or one slower than the flight, a button for it sits on the arrow's right.

Routes stay in one zone; stops in other zones are left out.

- **Zone Quests**: every quest of a zone, opened with the book on the tracker's title bar or `/qgps zone`. It opens on the zone you're in; the continent menu and the searchable zone picker at the top pick another, and the search box narrows the list by title. Quests are grouped as In Progress, Available, Repeatable, Upcoming (with the level they open at), Unavailable (with why, such as "Needs an earlier quest first") and Completed, with All showing every group under its heading; each sorts by level, title or status, and the group and sort are remembered. Quests that scale to your level show "Any". Quests for another class, race or faction aren't listed. A quest is listed under the zone its quest log heading names (a dungeon's quests under the zone with its entrance, a city's under the city), or, for class, profession and holiday quests, where its givers stand. Hover a quest for its level and givers, or for a quest an item starts, the item and what drops it most often; click it for the zone's map.
- **Nameplate icons**: crossed swords over the nameplates of creatures a quest still needs killed, a bag over those it needs looted, and the objective's count beside them if you like.
- **Automation** (off by default): accepts the quests NPCs offer and turns in finished ones. Repeatable and low-level quests have their own switches, a choice of rewards waits for you, quests players share are never taken, and holding Shift (or another key you pick) leaves an NPC to you.
- **Sounds** (off by default) when a quest is ready to turn in, an objective is done, or an objective moves on.

- **Options window**, opened with `/qgps`, the gear on the tracker's title bar, or Interface → AddOns → QuestGPS. Changes apply as you make them, each setting says what it does, and each page can be reset.
  - **General**: the theme (Material, Classic or Cognac, after a reload), Snap to Screen Pixels (the tracker and options window scaled so their thin lines stay sharp), window positions, and Reset All.
  - **Questing**: **Tracker** (what it lists and in what order, finished quests, combat and dungeons, clicks, level badges, text sizes, size, opacity, anchor and lock), **Routes** (Completionist Assist and the quest types it picks up, flight paths, the arrow), **Automation** and **Sounds**.
  - **In the World**: **Map Markers** (markers on the world map, the minimap and zoomed-out maps; each kind of quest giver (available, repeatable, dungeon and raid, profession, PvP, world event, and creatures that drop an item starting a quest at least 10% of the time, shown one marker per camp) and of quest progress (objectives and turn-ins) on or off for the map and the minimap; low-level quests down to how far below you; quests above your level; Only Pinned Quests; marker sizes), **Nameplates** (the icons, their count and where they sit) and **Tooltips**.
  - **Modules**: a page for each server module, such as a server.

## Commands

- `/qgps`: the options window.
- `/qgps help`: the list of commands.
- `/qgps here`: the quests you can pick up in the zone you're in.
- `/qgps why <quest ID or name>`: whether you can take a quest, and if not, why.
- `/qgps events`: the holidays running now, and the events QuestGPS takes them for.
- `/qgps markers`: map markers on or off.
- `/qgps markers low`, `unfinished`, `objectives` and `minimap`: low-level quests, turn-ins for unfinished quests, objectives, and the minimap markers, on or off.
- `/qgps tooltips`: quest lines on tooltips on or off.
- `/qgps tracker`: the tracker on or off (the stock tracker comes back while it's off). `/qgps tracker all`, `zone` or `pinned` picks what it lists; `lock`, `sort` (log order or distance), `width <px>`, `height <px>` (before it scrolls), `opacity <percent>`, `font <size>` (quest titles), and `reset` (its position) adjust it.
- `/qgps markers upcoming <levels>`: also mark quests up to this many levels above you (2 by default, 0 for none).
- `/qgps markers size <percent>`: marker size.

- `/qgps zone`: the Zone Quests window.
- `/qgps flights`: the flight paths QuestGPS knows your character has, per continent.
- `/qgps route`: start or stop a route through this zone. `/qgps route skip` skips the next stop, `again` plans the route again from where you are, `completionist` turns Completionist Assist on or off, and `arrow` hides or shows the arrow.

## Server Modules

Servers that change quests get a module of their own: an addon next to QuestGPS that hides the quests the server turned off, adds its quest givers and marks its own rewards. [docs/MODULES.md](docs/MODULES.md) describes the hooks, along with those for addons that work alongside QuestGPS: InstanceGPS can put its dungeon card on QuestGPS's tracker and take the quest objectives inside the dungeon you're in.

## Building

See [docs/BUILDING.md](docs/BUILDING.md) for the data build and the tests, and [docs/DATA.md](docs/DATA.md) for the database layout.

## License

GPL-2.0. The quest data comes from [AzerothCore](https://github.com/azerothcore/azerothcore-wotlk) (GPL-2.0) and the 3.3.5a client. `QuestGPS/UI/Style.lua` and its skins are [MaterialCraftUI](https://github.com/iExpulsion/MaterialCraftUI) and `QuestGPS/RouteUtils` is RouteUtils, both MIT. The Cognac art in `QuestGPS/UI/Skins/Cognac` is from [AttuneNext](https://github.com/speedyrulz/AttuneNext) and isn't covered by either license.
