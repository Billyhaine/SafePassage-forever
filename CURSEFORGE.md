# SafePassage

Place a map pin, or Alt-click anywhere on the world map, and SafePassage plans the quickest safe way there and draws it as a dotted line on your map and minimap, with an optional window listing each step and its time. Walks follow the real terrain: along roads and through mountain passes rather than over cliffs. The route chooses between the flight paths your character has discovered, boats and zeppelins (including WoW: Forever's new crossings such as Stormwind Harbor to Auberdine and the zeppelins to Zephras Isle), the Deeprun Tram, and class teleports such as the mage city teleports and Teleport: Moonglade. The dots are green in friendly territory, yellow in contested zones and red in hostile ones, and routes steer around enemy towns and zones well above your level.

Everything is set from **Options → AddOns → SafePassage**, the minimap button or `/sp` (commands below). Talk to a flight master once on each character so routes can use your flight paths. Boat timetables, walked trails and destinations can optionally be shared with your group or guild through addon messages. SafePassage never casts, moves or flies for you, and needs no other addons.

## Commands

| Command | What it does |
|---|---|
| `/sp` | Route to your current map pin |
| `/sp clear` | Clear the route |
| `/sp options` | Open the settings |
| `/sp share [party\|raid\|guild\|whisper Name]` | Share your destination (party by default) |
| `/sp bad` | Mark where you stand as a bad spot |
| `/sp hostile` | Toggle avoiding hostile towns |
| `/sp danger <0-3>` | Set danger avoidance |
| `/sp hearth` / `/sp teleports` | Toggle the Hearthstone / class teleports |
| `/sp bind` | Record where your Hearthstone is set |
| `/sp boats` | List boats and zeppelins with learned timetables |
| `/sp trails` / `/sp sharetrails` | Trail recording / sharing |
| `/sp minimap` | Show or hide the minimap button |
| `/sp panel` | Show or hide the route steps window (off by default) |
| `/sp status` | Show what SafePassage knows: flight paths, transports, towns |

The walking engine and map data come from [Shortest Path Forever](https://www.curseforge.com/wow/addons/shortest-path-forever) by **cjber**, used under GPL-3.0. SafePassage is open source under GPL-3.0-or-later: [source and issues on GitHub](https://github.com/Billyhaine/SafePassage-forever).
