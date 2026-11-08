# QuestGPS

A quest helper for WoW 3.3.5a, built on AzerothCore's data. QuestGPS will show which quests you can pick up, where their objectives are, and the route to do them.

**Status: early development.** What works so far:

- **The quest database**, and the check that decides whether your character can take a quest. It follows the server's own rules: previous quests, exclusive groups, breadcrumbs, class, race, level, skills, reputation, dailies and the server's quest conditions.
- **World map markers** for quest givers and turn-ins:
  - a yellow `!` for quests you can pick up, blue for repeatable ones, grey for low-level ones, and red for quests a level or two above you;
  - a yellow `?` where a finished quest is turned in, and a grey one for quests still in progress.

  Hover a marker to see the giver's quests, colored by difficulty.

World event quests, and givers that only appear during an event (such as the Darkmoon Faire), stay hidden until QuestGPS reads which events are running. There are no objective markers, minimap markers or tracker yet.

## Commands

- `/qgps here`: the quests you can pick up in the zone you're in.
- `/qgps why <quest ID or name>`: whether you can take a quest, and if not, why.
- `/qgps markers`: map markers on or off.
- `/qgps markers low` and `/qgps markers unfinished`: low-level quests, and turn-ins for unfinished quests, on or off.
- `/qgps markers upcoming <levels>`: also mark quests up to this many levels above you (2 by default, 0 for none).
- `/qgps markers size <percent>`: marker size.

## Building

See [docs/BUILDING.md](docs/BUILDING.md) for the data build and the tests, and [docs/DATA.md](docs/DATA.md) for the database layout.

## License

GPL-2.0. The quest data comes from [AzerothCore](https://github.com/azerothcore/azerothcore-wotlk) (GPL-2.0) and the 3.3.5a client.
