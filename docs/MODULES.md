# Server Modules

QuestGPS is built from AzerothCore's data and rules. A server that changes them (quests turned off, custom
quest givers, its own reward systems) gets a module: an addon of its own, `QuestGPS_<Server>`, in its own repo,
that lists `## Dependencies: QuestGPS` and uses `QuestGPS.Module`, and nothing else of QuestGPS's. QuestGPS itself
stays free of any one server's details. `QuestGPS.Module.version` is 4 (2 added `Skipping()`, 3 `CanQueue()`, 4 `Patch.AddQuest` and `Patch.Trigger`); it goes up when something is added.

## Reading

- `Data`, with the layouts `Q`, `NPC`, `OBJ`, `ITEM`, `QF` and `STATUS` (Fields.lua, described in docs/DATA.md),
  and `REASON` (`Availability.REASON`): QuestGPS's data, to read. Change it only through `Patch`.
- `State()`: the character's state as QuestGPS reads it (`level`, `race`, `class`, `log`, `rewarded`, ...), to read.
- `On(event, fn)`: game events and QuestGPS's messages (`QGPS_DB_READY`, `QGPS_STATE_CHANGED`).
- `Print(msg)`: a line in chat, as QuestGPS's own.
- Queries:
  - `CanTake(questID)`: whether and why not, as `Availability.CanTake`.
  - `Targets(questID)`, `Sources(target)` and `Step(questID, i)`: a quest's objectives and where each is done now.
  - `PlayerPosition()`: x, y, continent map and the zone's map key, or nil.
  - `Distance(x1, y1, x2, y2)`.
  - `WingAt(map, x, y)`: the Dungeon Finder entry of an instance door there.
  - `IsPlannedPickup(questID)`: below.
  - `Skipping()`: whether the player holds the Hold to Skip key now, so a server's own auto-accept leaves quests to
    them too.
  - `Chain(questID)` and `FirstStep(questID)`: what leads up to a quest.
  - `Focused()`: the focused quest and the Upcoming quest it's a step to.
  - `RouteGoal()`: the quest a chain route leads to, while one runs.
- Actions:
  - `Focus(questID, goal)`, `StopRoute()` and `StartChain(questID)`: below.
  - `CanQueue(wing)`: whether the Dungeon Finder can queue for that entry at all: not for a raid, which is entered
    at its door (whether it's locked for the character is `LFGLockList`'s to say).
  - `QueueWing(wing)`: queues for that entry, as the route's own queue stops do; never for a raid.
  - `RefreshTracker()`.

## Changing

- `Patch.Quest(questID, { [Q field] = value })`: sets fields of a quest's record from the server's own data. QuestGPS
  keeps what follows from them in step itself: a quest's previous chain quests follow the quests that lead on to it.
  Returns true when any changed.
- `Patch.AddQuest(questID, name, { [Q field] = value })`: adds a record for a quest the data doesn't have (a server's
  own), named `name`, with the fields set as `Patch.Quest` sets them. Fields not given are level -1 (the player's)
  and 0 for the minimum and maximum level, sort, races, classes and flags. Returns true when added, false when the
  data already has the quest. A quest in the log with no record gets no markers or stops.
- `Patch.Trigger(map, x, y, radius)`: adds an area to explore, on continent `map` at world point (x, y) with a radius
  in yards, and returns its id for a quest's `Q.TRIGGERS` list. The quest's objective is then to go there, until the
  quest is complete.
- `Patch.AddStarter(questID, kind, id)`: adds a creature (`"n"`) or object (`"o"`) as one of the quest's givers.
- `Patch.Spawns(kind, id, name, map, points, questGiver)`: adds spawns the data lacks.
  - kind is `"n"` or `"o"`, on continent `map`, with `points` as `{ x1, y1, ... }` world yards.
  - A missing NPC or object gets a record named `name`; `questGiver` marks a new NPC as one.
  - Each point's zone is guessed (the zone map it sits deepest inside), so zone maps and routes leave out points
    across their borders.
- `Changed(kind)`: tells QuestGPS what changed outside it, and QuestGPS works out what depends on it:
  - `"data"` after patching quests or spawns, or when a provider's answers changed: what's offered, the markers and
    the route.
  - `"items"` when a store of items a `heldCount` provider counts changed (no `BAG_UPDATE` comes for it), as a bag
    update does.
  - `"travel"` when warps, flights or shortcuts changed, or a teleport was seen landing: travel and the route.
  - `"route"` after a setting that changes what the route picks up: planned again at once.
  - `"display"` after a setting that changes only what's shown: markers and the tracker.

## Providing

`Provide(kind, fn)` adds a hook. Each kind and what `fn` is asked:

| Kind | What it does |
|---|---|
| `"verdict"` | `fn(state, questID, reason)` runs after QuestGPS's own checks and returns the reason to use, or `nil` for "can take". Return `reason` to leave it alone. `REASON.SERVER` ("turned off on this server") and `REASON.DONE` ("already done, by the server's count") are there for modules. |
| `"badge"` | `fn(questID)` returns a short text shown after the quest's name in tooltips and the tracker (or `nil`), and optionally a color `{ r, g, b }` to ring its giver's marker with. |
| `"debugLine"` | `fn()` returns a line of text added to `/qgps debug map` (such as whether the server's data has come in), or `nil`. |
| `"menuOption"` | `fn(questID)` returns a menu item `{ text, action, disabled }` for the quest's tracker menu, or `nil`. |
| `"trackerSection"` | `fn()` returns a list for the tracker, `{ title, entries }`, shown above the quests under a heading of its own (below the tracked achievements and above Later in This Zone, collapsible like a zone's), or nil; a section with no entries isn't shown. Each entry is a card: `{ name, icon, progress, completed, completedText, lines, click, menu, tooltip }`, where `progress` is the text on its right ("Rank 2/3"), `lines` are `{ text, have, need, count }` (have and need draw a count and progress bar, `count` replaces the "have/need" text), `click(entry, shift)` runs on a left-click, `menu(entry)` returns the right-click menu's items (`{ text, action, disabled, danger }`) and `tooltip(entry, GameTooltip)` fills the tooltip. Only the first few lines show, the rest summed up as "+N More". Call `RefreshTracker()` when what it shows changes. |
| `"pickupFilter"` | `fn(questID)` returns `false` to keep a quest out of Completionist Assist's pickups. |
| `"repLock"` | `fn(factionID, value)` returns `true` for a faction whose standing can't drop on this server (one locked at Exalted). Of two rival factions, a route normally picks up only the side standing higher; a rival locked this way costs nothing to grind against, so the other side's quests are picked up too. |
| `"heldCount"` | `fn(itemID)` returns how many of the item the server keeps for the character outside the bags (a bank of its own) and counts toward quest objectives, or `nil`; answers add up. QuestGPS counts it as held for everything but buttons (an item in a bank can't be clicked): routes plan no stop to gather items already held, and an item objective whose log line lags behind counts as done once that many are held. When the store changes, call `Changed("items")`. |
| `"flightTime"` | `fn(seconds)` returns how long a flight path's flight of that many seconds really takes on this server (0 when flights are instant). |
| `"teleports"` | `fn(map, x, y, wing)` returns the teleports that land on continent `map` on the way to world point (x, y) (`wing`: the Dungeon Finder entry the route goes there for when that's an instance's door, else nil; two wings can share a door, so use it before `WingAt`): a list of `{ key, label, seconds, map, x, y, cast, hint, saving }`, where `seconds` is the cast plus any loading screen, (`x`, `y`) where it lands, `cast()` casts it when the player clicks the route arrow, and `hint` replaces the arrow's distance ("Click to Warp"). The arrow takes one when it beats riding and flying by `saving` seconds, 10 when not given; give 0 for a way that's started wherever the player stands, such as a dungeon queue: a focused quest's on the way to the quest, also to another continent, and a zone route's on the way to its first stop. After a cast the route is planned again from where the player lands; a module that sees a teleport land can call `Changed("travel")` to plan again sooner. |
| `"shortcuts"` | `fn(zoneKey)` returns a way into the zone with that map key (`GetCurrentMapAreaID`'s numbering) that the player can take with a click, where it lands known or not: `{ key, label, icon, cast }`, or nil. While the arrow leads to another zone than the player's (a focused quest's, or a route's), a button with the first one's `icon` sits on the arrow's right, and clicking it calls `cast()`; it's left out when the arrow's own stop already has that `key`, or is a teleport to click itself (a quicker one landing in another zone), so the arrow and the button never offer different ones. |

## Routes

| Call | What it does |
|---|---|
| `StartChain(questID)` | Starts a chain route to the quest, for a server's own list of quests to do (one that rewards an item the player is after): the route goes through the chain leading to it, zone after zone, from the first quest still to do, picking each up once the one before is turned in, and ends with the quest's turn-in. Like a zone route it takes the arrow (ending any focus), the tracker's route card, Skip and Stop Route; the arrow and the card count the chain's quests left ("3 Quests Left") and say which quest it's for. Returns `false`, starting nothing, when QuestGPS can't lead the character there. `RouteGoal()` is the quest while one runs, `nil` otherwise. |
| `StopRoute()` | Stops the route, as Stop Route does. |
| `Focus(questID, goal)` | Focuses a quest, as the tracker's click does (`goal`: the Upcoming quest it's a step to); `Focus(nil)` stops focusing. |
| `IsPlannedPickup(questID)` | Whether the active route (a zone's or a quest's) still has a stop to pick this quest up, one that isn't skipped. It makes no garbage, so a server's own code polling it on a timer (such as an auto-accept for nearby quests) is fine. |

## Options Page

`Options.PAGES`: insert a page `{ key, title, group, settings }` before the window first opens; `group` is the
sidebar heading it goes under: `"Modules"`, the default, at the bottom of the sidebar, or one of QuestGPS's own
(`"General"`, `"Questing"`, `"In the World"`). `Options.Check`, `Slider`, `Dropdown` and `Grid` build its settings
the way QuestGPS's own pages do, `Section(label, columns)` heads a group of them, `Button` runs an action and
`Indent` sets a setting under the one above. Their settings function returns the settings table and its defaults,
which Reset This Page and Reset All put back.


## Other Addons

Addons that work alongside QuestGPS, such as InstanceGPS inside dungeons, use `QuestGPS.API` and nothing else of
QuestGPS's: look it up when it's needed (`QuestGPS and QuestGPS.API`), not at load, and check `API.version` (3 now:
2 added `where`, `covers` and `InstanceStopsChanged()`, 3 `RouteLeadsInto()`; it goes up when something is added).

| `QuestGPS.API.` | Use |
| --- | --- |
| `AddCard(fn)` | Puts a card at the top of QuestGPS's tracker, above the route card. `fn()` returns `{ title, right, where, later, menu }` (the card's title, the text on its right such as a distance, the line under the title, a last line, and a function returning the right-click menu's items), or nil for no card. Call `RefreshCards()` when the card changes: it redraws just the cards, and the whole tracker only when a card comes or goes. |
| `TrackerInDungeon()` | Whether QuestGPS's tracker shows inside dungeons: it's on and not set to fold or hide there. An addon with a tracker of its own shows that one when this is false. |
| `SetInstanceGuide(fn, covers)` | For an addon that guides inside instances: `fn()` returns `true` while its arrow leads, and QuestGPS's arrow and the button beside it step aside meanwhile. `covers(id)`, optional, returns `true` for an `InstanceObjectives` entry's `id` that the guide leads to itself (its card names it): the route card then leaves that stop out, and with none left there it says what comes after the instance ("After Blackrock Depths"), or goes when nothing does. Call `InstanceStopsChanged()` when what `covers` answers changes. |
| `InstanceStopsChanged()` | Draws the route card again, for an instance guide whose covered stops changed. |
| `RouteLeadsInto(mapId)` | Whether the route the tracker shows (a zone route, a chain or a focused quest) has a stop still to do inside the instance on that map, or one of its wings. An instance guide can read it on entering, to tell a run the route brought the player in for from one they started themselves. |
| `InstanceObjectives(mapId)` | What the quests in the log have to do on an instance map: `{ { id, qid, index, title, text, kind, points, heights, note, item, where } }`. `where` names the first creature or object found on that map (the turn-in's monument, the giver, what drops the item), or is nil. `kind` is `"objective"` for an unfinished objective or `"turnin"` for a finished quest whose turn-in is inside; `points` are its spawns as `{ x1, y1, x2, y2, ... }` in world yards on that map, and `heights` the height of each point (`{ z1, z2, ... }`), for telling the floors apart. `index` is the objective's place among the quest's targets (0 for the turn-in), and `id` (`"qid:index"`) stays the same while the quest is in the log, whatever its text says. An objective done by using an item there has `note` saying so (`"Use Filled Cerulean Vial on a Vylestem Vine"`) and `item`, that item's ID when QuestGPS knows it; both are nil otherwise. A quest the player has focused but not taken yet that starts inside gets `kind` `"pickup"` and `index` `"start"`: its giver, or what drops the item that starts it (`"Loot Strange Water Globe"` at Baron Aquanis in Blackfathom Deeps). The route's own stops inside for quests not in the log are listed the same way: a pickup, or a quest handed in without ever being in the log (The Spectral Chalice in Blackrock Depths). A turn-in that takes something first has a `note` saying what. |
| `AddLevelHook(fn)` | For an addon that knows an instance's map levels: `fn(mapId, x, y, z, level)` says where a spawn at world point (x, y, z) on that instance map is from map level `level` (the player's): `"here"`, `"above"`, `"below"` or `"other"`, and the spawn's level; nil when it can't tell. The game's own minimap icons show objects on every level alike, so inside an instance the tooltip of one for an object a quest needs adds "Below you, on level 4". |
| `OnInstanceObjectivesChanged(fn)` | Runs `fn()` whenever `InstanceObjectives` may answer differently: the quest log or its progress, the focused quest (the `"pickup"` entry), the route, or where to go (an item got, such as the next Khan's gem, or a reputation step reached). It can run more than once for one change. |

## Testing

QuestGPS's test harness runs a module's tests with the module loaded after QuestGPS:

```
QGPS_MODULE=<module repo>/QuestGPS_<Server> py -I -X utf8 test/run.py <module repo>/test/<test>.lua
```
