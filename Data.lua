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
Data.transports = {
  { key = "menethil-theramore", kind = "boat", faction = "A", ride = 150, period = 330,
    a = { name = "Menethil Harbor dock", zone = "Wetlands", x = 0.046, y = 0.571 },
    b = { name = "Theramore dock", zone = "Dustwallow Marsh", x = 0.715, y = 0.564 } },
  { key = "menethil-auberdine", kind = "boat", faction = "A", ride = 150, period = 330,
    a = { name = "Menethil Harbor dock", zone = "Wetlands", x = 0.046, y = 0.571 },
    b = { name = "Auberdine dock", zone = "Darkshore", x = 0.324, y = 0.438 } },
  { key = "auberdine-ruttheran", kind = "boat", faction = "A", ride = 90, period = 240,
    a = { name = "Auberdine dock", zone = "Darkshore", x = 0.333, y = 0.400 },
    b = { name = "Rut'theran Village dock", zone = "Teldrassil", x = 0.549, y = 0.968 } },
  { key = "bootybay-ratchet", kind = "boat", faction = "N", ride = 150, period = 330,
    a = { name = "Booty Bay dock", zone = "Stranglethorn Vale", x = 0.259, y = 0.731 },
    b = { name = "Ratchet dock", zone = "The Barrens", x = 0.637, y = 0.386 } },
  { key = "orgrimmar-undercity", kind = "zeppelin", faction = "H", ride = 120, period = 300,
    a = { name = "Orgrimmar zeppelin tower", zone = "Durotar", x = 0.506, y = 0.126 },
    b = { name = "Undercity zeppelin tower", zone = "Tirisfal Glades", x = 0.607, y = 0.588 } },
  { key = "orgrimmar-gromgol", kind = "zeppelin", faction = "H", ride = 120, period = 300,
    a = { name = "Orgrimmar zeppelin tower", zone = "Durotar", x = 0.506, y = 0.126 },
    b = { name = "Grom'gol zeppelin tower", zone = "Stranglethorn Vale", x = 0.314, y = 0.291 } },
  { key = "undercity-gromgol", kind = "zeppelin", faction = "H", ride = 120, period = 300,
    a = { name = "Undercity zeppelin tower", zone = "Tirisfal Glades", x = 0.619, y = 0.591 },
    b = { name = "Grom'gol zeppelin tower", zone = "Stranglethorn Vale", x = 0.314, y = 0.291 } },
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
