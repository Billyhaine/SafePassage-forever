# SafePassage

**Drop a pin on the map and SafePassage draws the quickest safe way there: walking along real terrain, plus flights, boats, zeppelins and your class teleports, with a dotted line on your map and minimap.**

Made for **WoW: Forever**. No other addons required.

---

## What it does

Without SafePassage you work out a journey yourself: which flight master is closest, whether a boat is faster than flying, where the road through the mountains is, and whether you're about to walk through an enemy town. SafePassage does that for you every time you place a map pin.

### Routes to any map pin
- Place the game's own map pin (the user waypoint), **Alt-click anywhere on the world map**, or press the **SafePassage button** on the map. A route is planned straight away.
- The route is drawn as **small dots** on the world map, zone maps and continent maps, and follows you on the **minimap**.
- A step-by-step panel lists each leg with its time, for example: *Walk to Ironforge flight master (0:05) → Fly to Menethil Harbor (1:40) → Walk to the destination (2:25)*.
- As you walk, the route is updated from your new position. The old line stays visible until the new one is ready, so it never flickers or disappears.

### Walking that follows the ground
- Walks are planned on a walking map of the world's terrain, so routes go **round mountains, cliffs and water** rather than in straight lines.
- Routes **prefer roads**, so the line takes you along the road through Goldshire rather than cutting across fields.
- Routes **cross between zones at the real passes**. For example, Ironforge to the Wetlands goes through Loch Modan and Dun Algaz, not straight down the mountain.

### Every way of travelling, chosen for speed
- **Flight paths:** only the ones your character has discovered. SafePassage learns them the first time you talk to a flight master on each character, and uses real flight times between connected flight masters.
- **Boats, zeppelins and the Deeprun Tram,** including WoW: Forever's new crossings: Stormwind Harbor to Auberdine, Menethil Harbor – Southshore – Auberdine, the Feathermoon ferry, Steamwheedle Port to Riverglades, and the zeppelins to Zephras Isle.
- **Class teleports and items**, when they're ready to use: mage city teleports (with a Rune of Teleportation), Druid Teleport: Moonglade, Shaman Astral Recall, the engineering transporters, and the Scroll of Liminal Passage when you're in a party. A route that starts with a cast shows the spell's icon where you stand, labelled with what to cast.
- **Hearthstone**, if you turn it on (off by default).

### Safety by faction and level
- Each walk is coloured: **green** in friendly territory, **yellow** in contested zones, **red** in hostile zones or near enemy towns.
- Routes **avoid enemy towns and capitals**. A Horde route won't take an Alliance player through the Crossroads.
- A **danger slider** decides how strongly routes avoid zones well above your level.
- **Mark a bad spot** (a dangerous camp or a stuck point) and routes steer clear of it from then on.

### Boat and zeppelin waiting times
- SafePassage learns **boat and zeppelin departure times** as you ride them, so routes include a realistic wait at the dock instead of a guess.

### Sharing (optional; each can be turned off)
- **Share a destination** with your party, raid, guild or one player (`/sp share party|raid|guild|whisper Name`): other SafePassage users are offered a route to the same place.
- **Share boat timetables** with guildmates, so everyone's waiting times improve.
- **Share trails:** the paths you walk are recorded and, if you choose, shared with your guild. Routes then favour paths players actually use and avoid spots marked as bad.

All sharing goes through the game's addon messages to your group, guild or the player you name. Nothing is sent outside the game.

---

## How to use it

1. Install and log in. A SafePassage button appears on the minimap.
2. **Talk to any flight master once** on each character so routes can use your flight paths.
3. Open the world map and **Alt-click** where you want to go, or place a normal map pin.
4. Follow the dots. Clear the route with **Shift-click** on the minimap button or `/sp clear`.

### Settings
Open **Options → AddOns → SafePassage**, or left-click the minimap button:
- Avoid hostile towns and cities
- Danger avoidance (0–3)
- Use Hearthstone
- Use class teleports and items
- Assume a mount from level 40
- Share boat timetables
- Share trails
- Show minimap button

### Commands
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
| `/sp status` | Show what SafePassage knows: flight paths, transports, towns |

---

## Good to know
- **Performance:** routes are worked out a little each frame, so the game never freezes. Most plans finish within a few seconds, and walks are reused when you move the pin slightly or walk along the route.
- **Flights are learned per character.** Until a character has talked to a flight master, its routes walk, sail and teleport only.
- SafePassage **never casts spells, uses items or takes flights for you**. It shows the way; you make the moves.
- **Known limits:** dungeons and other instances aren't routed inside, and a few crossings without a painted road (such as Thandol Span) are treated with extra caution.

## Credits and licence
- SafePassage is free and open source under **GPL-3.0-or-later**. Source code and issue tracker: https://github.com/Billyhaine/SafePassage-forever
- The walking engine and terrain, road, zone, flight-network and transport data come from **Shortest Path Forever** (GPL-3.0-or-later), with thanks to its authors.
- Bug reports and suggestions are welcome on GitHub.
