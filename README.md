# QuestGPS

A quest helper for WoW 3.3.5a, built on AzerothCore's data. QuestGPS will show which quests you can pick up, where their objectives are, and the route to do them.

**Status: early development.** What works so far is the quest database and the check that decides whether your character can take a quest. It follows the server's own rules: previous quests, exclusive groups, breadcrumbs, class, race, level, skills, reputation, dailies and the server's quest conditions. World event quests count as unavailable until QuestGPS reads which events are running. There are no map markers or tracker yet.

## Commands

- `/qgps here`: the quests you can pick up in the zone you're in.
- `/qgps why <quest ID or name>`: whether you can take a quest, and if not, why.

## Building

See [docs/BUILDING.md](docs/BUILDING.md) for the data build and the tests, and [docs/DATA.md](docs/DATA.md) for the database layout.

## License

GPL-2.0. The quest data comes from [AzerothCore](https://github.com/azerothcore/azerothcore-wotlk) (GPL-2.0) and the 3.3.5a client.
