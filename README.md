# QuestGPS

A quest helper for WoW 3.3.5a, built on AzerothCore's data. QuestGPS will show which quests you can pick up, where their objectives are, and the route to do them.

**Status: early development.** What works so far:

- **The quest database**, and the check that decides whether your character can take a quest. It follows the server's own rules: previous quests, exclusive groups, breadcrumbs, class, race, level, skills, reputation, dailies and the server's quest conditions.
- **World map markers** for quest givers and turn-ins:
  - a yellow `!` for quests you can pick up, blue for repeatable ones, grey for low-level ones, and red for quests a level or two above you;
  - a yellow `?` where a finished quest is turned in, and a grey one for quests still in progress.

  Hover a marker to see the giver's quests, colored by difficulty.
- **Objective markers** for the quests in your log, gone once an objective is done:
  - red dots on creatures to kill, blue on objects to use, yellow where quest items drop (with the drop chance) or are sold, green on places to explore;
  - a purple ring on Blizzard's objective area when the target can't be placed, such as creatures a script summons.

  Nearby targets share one marker. Hover it for the creatures there and your progress.

- **World events** from the in-game calendar: holiday quests, and givers that only appear during a holiday (such as the Darkmoon Faire), show while the calendar says it's running. Because the calendar shows what the server sends, this follows the server's own holiday schedule. Events that aren't calendar holidays aren't known yet.

- **Minimap markers**: the same givers, turn-ins and objectives around you, following the minimap's zoom and rotation, on round and square minimaps. Hover one for its tooltip.
- **Tooltips**: creatures, objects and items say which quest in your log needs them and your progress ("Kobold Camp Cleanup: Kobold Vermin slain: 3/8"), with the drop chance on creatures that drop a quest item. Quest givers show the quests they have for you and where to turn in, and items that start a quest say so.

- **Quest tracker** in place of the stock one: your quests under their zone headings, the zone you're in first, each with its objective lines and the distance to its nearest unfinished objective (or its turn-in, once it's done). Finished objectives grey out and then drop off; timed quests show the time left.
  - Click a quest to focus it: its markers grow on the world map and minimap. Right-click for Focus, Show on Map, Pin, Link to Chat, Share and Abandon. Shift-click links it in chat, and click a zone heading to fold it.
  - Quests with a usable item get its button beside the tracker. It's a secure button, so in combat it stays where it is until combat ends.
  - Drag the title bar to move it; the `-` button folds it to its title.

There's no route yet.

## Commands

- `/qgps here`: the quests you can pick up in the zone you're in.
- `/qgps why <quest ID or name>`: whether you can take a quest, and if not, why.
- `/qgps events`: the holidays running now, and the events QuestGPS takes them for.
- `/qgps markers`: map markers on or off.
- `/qgps markers low`, `unfinished`, `objectives` and `minimap`: low-level quests, turn-ins for unfinished quests, objectives, and the minimap markers, on or off.
- `/qgps tooltips`: quest lines on tooltips on or off.
- `/qgps tracker`: the tracker on or off (the stock tracker comes back while it's off). `/qgps tracker all`, `zone` or `pinned` picks what it lists; `lock`, `sort` (log order or distance), `width <px>`, `height <px>` (before it scrolls), `opacity <percent>`, `font small` or `normal`, and `reset` (its position) adjust it.
- `/qgps markers upcoming <levels>`: also mark quests up to this many levels above you (2 by default, 0 for none).
- `/qgps markers size <percent>`: marker size.

## Building

See [docs/BUILDING.md](docs/BUILDING.md) for the data build and the tests, and [docs/DATA.md](docs/DATA.md) for the database layout.

## License

GPL-2.0. The quest data comes from [AzerothCore](https://github.com/azerothcore/azerothcore-wotlk) (GPL-2.0) and the 3.3.5a client. `QuestGPS/UI/Style.lua` is [MaterialCraftUI](https://github.com/iExpulsion/MaterialCraftUI) (MIT).
