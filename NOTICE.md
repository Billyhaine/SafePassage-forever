# Notice

SafePassage's code, including the tools in `tools/`, is licensed under the GNU General Public License, version 3 or later (GPL-3.0-or-later). See `LICENSE`.

## Game data
Some data in this project is derived from World of Warcraft game files: road and terrain data traced from the game's world maps, and place positions. World of Warcraft and its art and data are © Blizzard Entertainment, Inc. **This material is not covered by the GPL.** It is included only so the addon can work.

Map images extracted while building the data are working material and are not distributed with the addon.

## Shortest Path Forever
`Vendor/ShortestPathForever/` is copied from Shortest Path Forever by Cillian Berragan
(https://github.com/cjber/shortest-path-forever), GPL-3.0-or-later, at revision `bfc865132b26d8d3a191ed60153cea347fec906c`. Its licence is in
`Vendor/ShortestPathForever/LICENSE`. Copied unchanged except that the global `ShortestPathForeverPathData` is renamed
`SafePassagePathData` so the two addons can be installed together:
- `Nav/*`: walking maps baked from the WoW: Forever client's terrain with TrinityCore's tools (Recast/Detour).
- `Data/RoadCells.lua`, `Data/RoadEdges.lua`: roads from the client's terrain textures, with capital trails recorded
  by Fitz for Polestar (https://github.com/fitzforge/polestar, GPL-3.0-or-later), used by Shortest Path Forever with
  permission.
- `Routing/PathCeiling.lua`, `PathGrid.lua`, `Path.lua`, `PathJobs.lua`: its walking search.
- `Data/Teleports.lua`: class and item teleports with their landing points, from the client's tables (wago.tools) and
  CMaNGOS classic-db (GPL-3.0).
`tests/nav_encoding.lua` is also copied from it (test only). Data derived from the game client remains Blizzard's.

## Tools and references
- `tools/` reads a local game install using the community listfile (https://github.com/wowdev/wow-listfile) and the WoWDBDefs table definitions (https://github.com/wowdev/WoWDBDefs). Both are fetched when the tools run and are not included here.

SafePassage is not affiliated with or endorsed by Blizzard Entertainment.
