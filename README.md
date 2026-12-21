# SafePassage (prototype)

A route planner for WoW: Forever that keeps you out of trouble. Drop a map pin (Ctrl-click the world map) and SafePassage plans the fastest route that suits your character's faction and level, then draws it on the world map and lists the steps.

## Walking
Walks follow real terrain using Shortest Path Forever's walking engine and maps (bundled; see `NOTICE.md`). SafePassage passes its own danger rules into the search, so walks bend around zones well above your level, enemy territory and hostile towns. Routes are drawn on the world map along the actual path.

## Player trails
While you're on foot, SafePassage notes the ground you walk (in 40-yard cells). Ground walked repeatedly becomes a trail, and walking routes prefer trails where they exist, which fixes spots where the terrain route is technically walkable but awkward. `/sp bad` marks the spot you're on as bad, and routes avoid it. Trails and bad spots are shared with your group and guild (`/sp sharetrails` turns this off).

## What's different
- **Danger-aware.** Walking legs cost more through zones above your level and through enemy territory. Routes never cross hostile guarded towns or enemy capitals unless you allow it (`/sp hostile`). Risky legs are drawn in red and name the zones involved.
- **Faction-aware.** Enemy flight masters are ignored, and so are zeppelins for Alliance and Alliance boats for Horde. Neutral boats such as Booty Bay to Ratchet are used by both.
- **Boat and zeppelin waiting times.** Each time you ride a boat, zeppelin or the tram, the addon records when it left and how long the ride took. From these it learns each route's cycle and predicts the next departure, so routes include a real wait rather than a guess.
- **Sharing.** `/sp share party|raid|guild|whisper Name` sends your destination. The other player gets a prompt and plans their own route with their own flight paths, faction and level. Departure times you record are shared with your group and guild automatically (`/sp schedules` turns this off), so a whole guild builds its timetables together.

## Commands
`/sp`, `/sp share ...`, `/sp hostile`, `/sp danger 0-3`, `/sp mount`, `/sp schedules`, `/sp bind`, `/sp boats`, `/sp status`, `/sp clear`

## Known limits (prototype)
- Walks between two intermediate stops (say, from a dock to a flight master) are still costed in a straight line; walks from your position and to the destination use real terrain.
- Multi-floor places (Undercity, cave levels) aren't handled the way Shortest Path Forever handles them.
- Flights are timed by distance, and every pair of known flight masters on a continent counts as connected. The real taxi network isn't modelled.
- Boats and zeppelins, including Forever's new crossings (Stormwind Harbor to Auberdine, Menethil–Southshore–Auberdine, the Feathermoon ferry, Steamwheedle Port to Riverglades, and the zeppelins to Zephras Isle), come from Shortest Path Forever's timetable. Zone level ranges and town positions are from the original game, and the Skyborne portal isn't included yet. Everything needs checking in game; `/sp status` lists any place the client couldn't find.
- Zones are matched by English name, so other client languages need localised names.
- Shared timetables assume everyone sees the same boat cycle. Layers or connected realms may break this.
- No sharing inside instances, which Midnight-era rules block.

## Licence
GPL-3.0-or-later (see `LICENSE`). Data derived from World of Warcraft game files belongs to Blizzard and is not covered by the GPL (see `NOTICE.md`).

## Development
`lua5.1 tests/run.lua` (router and timetables), `lua5.1 tests/trails_spec.lua` (trails), `lua5.1 tests/smoke.lua` (whole addon against a mocked WoW API), and `luajit tests/walk_spec.lua` (real-terrain walks with the bundled maps).

`tools/` holds the scripts that read a local WoW: Forever install: `casc.py` reads the game's storage, `db2.py` its data tables, and `build_painted_maps.py` builds the fully revealed painted maps that the road network is traced from.
