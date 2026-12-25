-- SafePassage: static data.
-- IMPORTANT: coordinates, level ranges, ride times and cycle periods are taken from the original
-- (vanilla) game and are approximations. WoW: Forever may differ; verify in game before release.
-- Zones and places are referenced by English name and resolved to uiMapIDs at runtime, so the
-- prototype does not depend on Forever's map ID numbering (it does depend on an English client).
local _, ns = ...
ns = ns or {}

local Data = {}
ns.Data = Data

-- Travel speeds in yards per second.
Data.RUN_SPEED = 7.0
Data.MOUNT_MULTIPLIER = 1.6        -- assumed level 40 mount
Data.MOUNT_LEVEL = 40
Data.FLIGHT_SPEED = 30.0
Data.FLIGHT_PATH_FACTOR = 1.25     -- taxi routes are not straight lines
Data.HEARTH_COST = 25              -- 10s cast + loading screen
Data.HEARTH_ITEM = 6948

-- faction: "A" Alliance, "H" Horde, "C" contested, "N" neutral/sanctuary
Data.zones = {
  -- Eastern Kingdoms
  ["Elwynn Forest"]        = { min = 1,  max = 10, faction = "A" },
  ["Dun Morogh"]           = { min = 1,  max = 10, faction = "A" },
  ["Tirisfal Glades"]      = { min = 1,  max = 10, faction = "H" },
  ["Loch Modan"]           = { min = 10, max = 20, faction = "A" },
  ["Westfall"]             = { min = 10, max = 20, faction = "A" },
  ["Silverpine Forest"]    = { min = 10, max = 20, faction = "H" },
  ["Redridge Mountains"]   = { min = 15, max = 25, faction = "C" },
  ["Duskwood"]             = { min = 18, max = 30, faction = "C" },
  ["Wetlands"]             = { min = 20, max = 30, faction = "C" },
  ["Hillsbrad Foothills"]  = { min = 20, max = 30, faction = "C" },
  ["Alterac Mountains"]    = { min = 30, max = 40, faction = "C" },
  ["Arathi Highlands"]     = { min = 30, max = 40, faction = "C" },
  ["Stranglethorn Vale"]   = { min = 30, max = 45, faction = "C" },
  ["Badlands"]             = { min = 35, max = 45, faction = "C" },
  ["Swamp of Sorrows"]     = { min = 35, max = 45, faction = "C" },
  ["The Hinterlands"]      = { min = 40, max = 50, faction = "C" },
  ["Searing Gorge"]        = { min = 43, max = 50, faction = "C" },
  ["Blasted Lands"]        = { min = 45, max = 55, faction = "C" },
  ["Burning Steppes"]      = { min = 50, max = 58, faction = "C" },
  ["Western Plaguelands"]  = { min = 51, max = 58, faction = "C" },
  ["Eastern Plaguelands"]  = { min = 53, max = 60, faction = "C" },
  ["Deadwind Pass"]        = { min = 55, max = 60, faction = "C" },
  ["Stormwind City"]       = { min = 1,  max = 60, faction = "A", city = true },
  ["Ironforge"]            = { min = 1,  max = 60, faction = "A", city = true },
  ["Undercity"]            = { min = 1,  max = 60, faction = "H", city = true },
  -- Kalimdor
  ["Durotar"]              = { min = 1,  max = 10, faction = "H" },
  ["Mulgore"]              = { min = 1,  max = 10, faction = "H" },
  ["Teldrassil"]           = { min = 1,  max = 10, faction = "A" },
  ["Darkshore"]            = { min = 10, max = 20, faction = "A" },
  ["The Barrens"]          = { min = 10, max = 25, faction = "H" },
  ["Stonetalon Mountains"] = { min = 15, max = 27, faction = "C" },
  ["Ashenvale"]            = { min = 18, max = 30, faction = "C" },
  ["Thousand Needles"]     = { min = 25, max = 35, faction = "C" },
  ["Desolace"]             = { min = 30, max = 40, faction = "C" },
  ["Dustwallow Marsh"]     = { min = 35, max = 45, faction = "C" },
  ["Feralas"]              = { min = 40, max = 50, faction = "C" },
  ["Tanaris"]              = { min = 40, max = 50, faction = "C" },
  ["Azshara"]              = { min = 45, max = 55, faction = "C" },
  ["Felwood"]              = { min = 48, max = 55, faction = "C" },
  ["Un'Goro Crater"]       = { min = 48, max = 55, faction = "C" },
  ["Silithus"]             = { min = 55, max = 60, faction = "C" },
  ["Winterspring"]         = { min = 55, max = 60, faction = "C" },
  ["Moonglade"]            = { min = 1,  max = 60, faction = "N" },
  ["Orgrimmar"]            = { min = 1,  max = 60, faction = "H", city = true },
  ["Thunder Bluff"]        = { min = 1,  max = 60, faction = "H", city = true },
  ["Darnassus"]            = { min = 1,  max = 60, faction = "A", city = true },
}

-- Guarded towns. r = radius in yards. Whole capital cities are handled via zones[].city.
-- Innkeepers by the bind name GetBindLocation gives, for a Hearthstone set before SafePassage saw it (zone map
-- fractions, approximate). A bind the addon sees, or arriving by Hearthstone or Astral Recall, records the exact place.
Data.inns = {
  -- Alliance
  ["Goldshire"] = { "Elwynn Forest", 0.438, 0.659 },
  ["Kharanos"] = { "Dun Morogh", 0.474, 0.525 },
  ["Dolanaar"] = { "Teldrassil", 0.556, 0.598 },
  ["Stormwind City"] = { "Stormwind City", 0.526, 0.657 },
  ["Trade District"] = { "Stormwind City", 0.526, 0.657 },
  ["Ironforge"] = { "Ironforge", 0.181, 0.514 },
  ["Darnassus"] = { "Darnassus", 0.674, 0.157 },
  ["Lakeshire"] = { "Redridge Mountains", 0.270, 0.448 },
  ["Sentinel Hill"] = { "Westfall", 0.529, 0.537 },
  ["Darkshire"] = { "Duskwood", 0.739, 0.444 },
  ["Thelsamar"] = { "Loch Modan", 0.355, 0.484 },
  ["Menethil Harbor"] = { "Wetlands", 0.107, 0.609 },
  ["Southshore"] = { "Hillsbrad Foothills", 0.512, 0.589 },
  ["Auberdine"] = { "Darkshore", 0.370, 0.441 },
  ["Astranaar"] = { "Ashenvale", 0.370, 0.492 },
  ["Stonetalon Peak"] = { "Stonetalon Mountains", 0.356, 0.058 },
  ["Nijel's Point"] = { "Desolace", 0.662, 0.066 },
  ["Theramore Isle"] = { "Dustwallow Marsh", 0.666, 0.452 },
  ["Feathermoon Stronghold"] = { "Feralas", 0.310, 0.434 },
  ["Aerie Peak"] = { "The Hinterlands", 0.139, 0.416 },
  -- Horde
  ["Razor Hill"] = { "Durotar", 0.515, 0.416 },
  ["Bloodhoof Village"] = { "Mulgore", 0.466, 0.610 },
  ["Brill"] = { "Tirisfal Glades", 0.617, 0.520 },
  ["Orgrimmar"] = { "Orgrimmar", 0.541, 0.684 },
  ["Thunder Bluff"] = { "Thunder Bluff", 0.458, 0.646 },
  ["Undercity"] = { "Undercity", 0.677, 0.379 },
  ["The Crossroads"] = { "The Barrens", 0.519, 0.299 },
  ["Camp Taurajo"] = { "The Barrens", 0.456, 0.590 },
  ["Sun Rock Retreat"] = { "Stonetalon Mountains", 0.474, 0.620 },
  ["Tarren Mill"] = { "Hillsbrad Foothills", 0.628, 0.190 },
  ["Hammerfall"] = { "Arathi Highlands", 0.738, 0.326 },
  ["Grom'gol Base Camp"] = { "Stranglethorn Vale", 0.314, 0.296 },
  ["Kargath"] = { "Badlands", 0.026, 0.460 },
  ["Shadowprey Village"] = { "Desolace", 0.241, 0.682 },
  ["Camp Mojache"] = { "Feralas", 0.748, 0.452 },
  ["Splintertree Post"] = { "Ashenvale", 0.739, 0.606 },
  -- Neutral
  ["Ratchet"] = { "The Barrens", 0.620, 0.394 },
  ["Booty Bay"] = { "Stranglethorn Vale", 0.270, 0.773 },
  ["Gadgetzan"] = { "Tanaris", 0.526, 0.279 },
  ["Everlook"] = { "Winterspring", 0.614, 0.388 },
  ["Cenarion Hold"] = { "Silithus", 0.519, 0.392 },
}

Data.towns = {
  -- Alliance
  { name = "Goldshire",         zone = "Elwynn Forest",       x = 0.421, y = 0.659, r = 150, faction = "A" },
  { name = "Kharanos",          zone = "Dun Morogh",          x = 0.474, y = 0.525, r = 150, faction = "A" },
  { name = "Thelsamar",         zone = "Loch Modan",          x = 0.350, y = 0.470, r = 150, faction = "A" },
  { name = "Sentinel Hill",     zone = "Westfall",            x = 0.563, y = 0.475, r = 150, faction = "A" },
  { name = "Lakeshire",         zone = "Redridge Mountains",  x = 0.278, y = 0.475, r = 200, faction = "A" },
  { name = "Darkshire",         zone = "Duskwood",            x = 0.745, y = 0.460, r = 200, faction = "A" },
  { name = "Menethil Harbor",   zone = "Wetlands",            x = 0.105, y = 0.585, r = 250, faction = "A" },
  { name = "Southshore",        zone = "Hillsbrad Foothills", x = 0.505, y = 0.575, r = 200, faction = "A" },
  { name = "Refuge Pointe",     zone = "Arathi Highlands",    x = 0.458, y = 0.465, r = 120, faction = "A" },
  { name = "Aerie Peak",        zone = "The Hinterlands",     x = 0.140, y = 0.460, r = 200, faction = "A" },
  { name = "Nethergarde Keep",  zone = "Blasted Lands",       x = 0.635, y = 0.170, r = 150, faction = "A" },
  { name = "Dolanaar",          zone = "Teldrassil",          x = 0.555, y = 0.580, r = 150, faction = "A" },
  { name = "Auberdine",         zone = "Darkshore",           x = 0.370, y = 0.440, r = 200, faction = "A" },
  { name = "Astranaar",         zone = "Ashenvale",           x = 0.365, y = 0.495, r = 150, faction = "A" },
  { name = "Nijel's Point",     zone = "Desolace",            x = 0.660, y = 0.080, r = 150, faction = "A" },
  { name = "Theramore Isle",    zone = "Dustwallow Marsh",    x = 0.665, y = 0.495, r = 300, faction = "A" },
  { name = "Feathermoon",       zone = "Feralas",             x = 0.305, y = 0.450, r = 200, faction = "A" },
  -- Horde
  { name = "Brill",             zone = "Tirisfal Glades",     x = 0.610, y = 0.520, r = 150, faction = "H" },
  { name = "The Sepulcher",     zone = "Silverpine Forest",   x = 0.430, y = 0.415, r = 150, faction = "H" },
  { name = "Tarren Mill",       zone = "Hillsbrad Foothills", x = 0.620, y = 0.205, r = 200, faction = "H" },
  { name = "Hammerfall",        zone = "Arathi Highlands",    x = 0.735, y = 0.335, r = 150, faction = "H" },
  { name = "Kargath",           zone = "Badlands",            x = 0.030, y = 0.470, r = 150, faction = "H" },
  { name = "Stonard",           zone = "Swamp of Sorrows",    x = 0.460, y = 0.550, r = 200, faction = "H" },
  { name = "Grom'gol",          zone = "Stranglethorn Vale",  x = 0.325, y = 0.285, r = 150, faction = "H" },
  { name = "Revantusk Village", zone = "The Hinterlands",     x = 0.770, y = 0.800, r = 150, faction = "H" },
  { name = "Razor Hill",        zone = "Durotar",             x = 0.520, y = 0.425, r = 150, faction = "H" },
  { name = "Sen'jin Village",   zone = "Durotar",             x = 0.555, y = 0.740, r = 120, faction = "H" },
  { name = "Bloodhoof Village", zone = "Mulgore",             x = 0.470, y = 0.590, r = 150, faction = "H" },
  { name = "The Crossroads",    zone = "The Barrens",         x = 0.520, y = 0.305, r = 200, faction = "H" },
  { name = "Camp Taurajo",      zone = "The Barrens",         x = 0.450, y = 0.585, r = 150, faction = "H" },
  { name = "Splintertree Post", zone = "Ashenvale",           x = 0.730, y = 0.610, r = 150, faction = "H" },
  { name = "Sun Rock Retreat",  zone = "Stonetalon Mountains",x = 0.470, y = 0.610, r = 150, faction = "H" },
  { name = "Freewind Post",     zone = "Thousand Needles",    x = 0.460, y = 0.510, r = 150, faction = "H" },
  { name = "Shadowprey Village",zone = "Desolace",            x = 0.240, y = 0.700, r = 150, faction = "H" },
  { name = "Brackenwall",       zone = "Dustwallow Marsh",    x = 0.360, y = 0.310, r = 150, faction = "H" },
  { name = "Camp Mojache",      zone = "Feralas",             x = 0.750, y = 0.440, r = 150, faction = "H" },
  { name = "Bloodvenom Post",   zone = "Felwood",             x = 0.345, y = 0.530, r = 120, faction = "H" },
}

-- Transports. Each runs both ways. ride/period in seconds are starting defaults;
-- Schedule.lua replaces them with observed values once rides have been recorded.
-- Boats and zeppelins come from TransportData.lua (generated from Shortest Path Forever's timetable), which
-- adds to this list. The tram is ours.
Data.transports = {
  { key = "deeprun-tram", kind = "tram", faction = "A", ride = 60, period = 120,
    a = { name = "Deeprun Tram (Stormwind)", zone = "Stormwind City", x = 0.690, y = 0.310 },
    b = { name = "Deeprun Tram (Ironforge)", zone = "Ironforge", x = 0.765, y = 0.512 } },
}

-- Danger tuning.
Data.LEVEL_GRACE = 2          -- zones up to this many levels above you count as safe
Data.LEVEL_PENALTY = 0.35     -- added walking-cost factor per level above the grace
Data.LEVEL_PENALTY_CAP = 4.0
Data.HOSTILE_ZONE_PENALTY = 1.5
Data.CONTESTED_PENALTY = 0.25
Data.SAMPLE_STEP = 80         -- yards between danger samples along a walk

return Data
