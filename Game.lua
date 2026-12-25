-- SafePassage: everything that talks to the WoW API for positions, flight paths, the hearthstone
-- and transport-ride detection. Assumes the modern (Mainline 12.x) API that Forever ships.
local _, ns = ...

local Data = ns.Data
local Game = {}
ns.Game = Game

local DOCK_RADIUS = 70          -- yards: "standing at the dock"
local RIDE_TIMEOUT = 900        -- seconds: forget a dock visit after this
local HEARTH_SPELL = 8690

-- Midnight-era secret values: treat a secret as "unknown".
local function safe(v)
  if v ~= nil and issecretvalue and issecretvalue(v) then return nil end
  return v
end
ns.safe = safe

---------------------------------------------------------------------------------------------
-- Coordinates
---------------------------------------------------------------------------------------------
function Game.ToWorld(uiMapID, x, y)
  local ok, c, pos = pcall(C_Map.GetWorldPosFromMapPos, uiMapID, CreateVector2D(x, y))
  if not ok or not c or not pos then return nil end
  return { c = c, x = pos.x, y = pos.y }
end

-- World position -> normalised position on a given uiMap (nil when not on that map).
function Game.ToMap(w, uiMapID)
  local ok, mapID, pos = pcall(C_Map.GetMapPosFromWorldPos, w.c, CreateVector2D(w.x, w.y), uiMapID)
  if not ok or not pos then return nil end
  return pos.x, pos.y, mapID
end

function Game.PlayerWorld()
  local mapID = safe(C_Map.GetBestMapForUnit("player"))
  if not mapID then return nil end
  local pos = safe(C_Map.GetPlayerMapPosition(mapID, "player"))
  if not pos then return nil end  -- nil inside instances
  local w = Game.ToWorld(mapID, pos.x, pos.y)
  if w then w.name = "Your position" end
  return w, mapID
end

-- Zone name index (English names), built once from the world map tree.
local zoneIDs
local function buildZoneIndex()
  zoneIDs = {}
  local roots = { C_Map.GetFallbackWorldMapID and C_Map.GetFallbackWorldMapID() or nil, 947, 946 }
  for _, root in ipairs(roots) do
    if root then
      local ok, children = pcall(C_Map.GetMapChildrenInfo, root, Enum.UIMapType.Zone, true)
      if ok and children then
        for _, info in ipairs(children) do
          if not zoneIDs[info.name] then zoneIDs[info.name] = info.mapID end
        end
      end
    end
    if next(zoneIDs) then break end
  end
end

function Game.ZoneID(name)
  if not zoneIDs then buildZoneIndex() end
  return zoneIDs[name]
end

local NOUN_FALLBACK = "Unknown"
local function resolvePlace(p)
  if p.c then  -- already in world yards (TransportData.lua); unnamed ends take their zone's name
    local name = p.name or ((Game.ZoneAt(p.c, p.x, p.y) or NOUN_FALLBACK) .. " " .. (p.noun or "dock"))
    return { c = p.c, x = p.x, y = p.y, name = name }
  end
  local id = Game.ZoneID(p.zone)
  if not id then return nil end
  local w = Game.ToWorld(id, p.x, p.y)
  if w then w.name = p.name end
  return w
end

-- Zone name at a world position.
-- Zone name at a world position: from the baked 64-yard squares when they cover it (a table lookup), else asked
-- of C_Map (several calls; searches ask thousands of points).
local zoneNames = {}
function Game.ZoneAt(c, x, y)
  local id = ns.Walk and ns.Walk.ZoneId and ns.Walk.ZoneId(c, x, y, true)
  if id then
    local name = zoneNames[id]
    if name == nil then
      local info = C_Map.GetMapInfo(id)
      name = info and safe(info.name) or false
      zoneNames[id] = name
    end
    if name then return name end
  end
  return Game.ZoneAtMap(c, x, y)
end

Game.mapZoneLookups = 0     -- dev log: how often a search had to ask C_Map
function Game.ZoneAtMap(c, x, y)
  Game.mapZoneLookups = Game.mapZoneLookups + 1
  local ok, mapID, pos = pcall(C_Map.GetMapPosFromWorldPos, c, CreateVector2D(x, y))
  if not ok or not mapID then return nil end
  local info = C_Map.GetMapInfo(mapID)
  if info and info.mapType == Enum.UIMapType.Continent and pos then
    local sub = C_Map.GetMapInfoAtPosition(mapID, pos.x, pos.y)
    if sub then info = sub end
  end
  local guard = 0
  while info and info.mapType > Enum.UIMapType.Zone and info.parentMapID and guard < 6 do
    info = C_Map.GetMapInfo(info.parentMapID)
    guard = guard + 1
  end
  return info and info.mapType == Enum.UIMapType.Zone and info.name or nil
end

---------------------------------------------------------------------------------------------
-- Static places resolved to world coordinates (after login)
---------------------------------------------------------------------------------------------
Game.towns, Game.transports, Game.unresolved = {}, {}, {}

function Game.ResolveStatic()
  wipe(Game.towns); wipe(Game.transports); wipe(Game.unresolved)
  if Game.ClearBindGuess then Game.ClearBindGuess() end
  for _, t in ipairs(Data.towns) do
    local w = resolvePlace(t)
    if w then
      w.r, w.faction = t.r, t.faction
      table.insert(Game.towns, w)
    else
      table.insert(Game.unresolved, t.name)
    end
  end
  for _, t in ipairs(Data.transports) do
    local a, b = resolvePlace(t.a), resolvePlace(t.b)
    if a and b then
      table.insert(Game.transports, { key = t.key, kind = t.kind, faction = t.faction,
        ride = t.ride, period = t.period, oneway = t.oneway, route = t.route, a = a, b = b })
    else
      table.insert(Game.unresolved, t.key)
    end
  end
end

---------------------------------------------------------------------------------------------
-- Flight paths
---------------------------------------------------------------------------------------------
-- SafePassageDB.taxi[nodeID] = {c,x,y,name,faction}   (positions, account-wide)
-- SafePassageCharDB.known[nodeID] = true               (learned per character)
local function storeNode(nodeID, uiMapID, pos, name, faction)
  local w = Game.ToWorld(uiMapID, pos.x, pos.y)
  if not w then return end
  local db = SafePassageDB.taxi
  local old = db[nodeID]
  db[nodeID] = { c = w.c, x = w.x, y = w.y, name = name, faction = faction or (old and old.faction) or 0 }
end

-- Positions of every flight master on the continents, without needing to visit them.
function Game.ScanTaxiPositions()
  if not C_TaxiMap or not C_TaxiMap.GetTaxiNodesForMap then return end
  local world = C_Map.GetFallbackWorldMapID and C_Map.GetFallbackWorldMapID() or 947
  local ok, continents = pcall(C_Map.GetMapChildrenInfo, world, Enum.UIMapType.Continent, true)
  if not ok or not continents then return end
  for _, cont in ipairs(continents) do
    local ok2, nodes = pcall(C_TaxiMap.GetTaxiNodesForMap, cont.mapID)
    if ok2 and nodes then
      for _, n in ipairs(nodes) do
        if n.position then storeNode(n.nodeID, cont.mapID, n.position, n.name, n.faction) end
      end
    end
  end
end

-- At a flight master: every node on this continent that is not Unreachable is known. (The other continent's
-- flight paths are learned at a flight master there.)
function Game.OnTaxiMapOpened()
  local mapID = GetTaxiMapID and GetTaxiMapID()
  if not mapID or not C_TaxiMap.GetAllTaxiNodes then return end
  local nodes = C_TaxiMap.GetAllTaxiNodes(mapID)
  local unreachable = Enum.FlightPathState and Enum.FlightPathState.Unreachable or 2
  SafePassageCharDB.flightsSeen = true
  local count = 0
  for _, n in ipairs(nodes or {}) do
    if n.state ~= unreachable then SafePassageCharDB.known[n.nodeID] = true; count = count + 1 end
    if n.position and not SafePassageDB.taxi[n.nodeID] then storeNode(n.nodeID, mapID, n.position, n.name) end
  end
  if ns.Log then ns.Log("taxi", "flight map %s opened: %d of %d nodes known", tostring(mapID), count, #(nodes or {})) end
  if ns.Plan then ns.Plan() end   -- replan with the flights just learned
end

-- Only the flight masters a flight master's map has shown as reachable; none until this character opens one.
function Game.KnownFlights()
  local out = {}
  for id in pairs(SafePassageCharDB.known) do
    local n = SafePassageDB.taxi[id]
    if n then out[#out + 1] = { id = id, c = n.c, x = n.x, y = n.y, name = n.name .. " (flight master)", faction = n.faction } end
  end
  return out
end

---------------------------------------------------------------------------------------------
-- Hearthstone
---------------------------------------------------------------------------------------------
-- Where the Hearthstone (and Astral Recall) is set: the name the game gives, and the place. The place is exact when
-- SafePassage saw the bind or an arrival there; otherwise it comes from the inn list, or the flight master or town
-- of that name, and is marked approximate; nil when none of those know the name.
function Game.BindName()
  return GetBindLocation and safe(GetBindLocation()) or nil
end

local bindGuess = {}
function Game.ClearBindGuess() wipe(bindGuess) end
function Game.BindPoint()
  local name = Game.BindName()
  local h = SafePassageCharDB.hearth
  if h and (not name or h.bind == name or (not h.bind and h.name == "Hearth: " .. name)) then return h, "exact" end
  if not name then return nil end
  if bindGuess[name] ~= nil then return bindGuess[name] or nil, bindGuess[name] and "approximate" end
  local w
  local inn = Data.inns and Data.inns[name]
  if inn then
    local id = Game.ZoneID(inn[1])
    w = id and Game.ToWorld(id, inn[2], inn[3])
  end
  if not w then
    for _, n in pairs(SafePassageDB.taxi or {}) do
      if n.name and n.name:match("^[^,]+") == name then w = { c = n.c, x = n.x, y = n.y } break end
    end
  end
  if not w then
    for _, t in ipairs(Game.towns or {}) do
      if t.name == name then w = { c = t.c, x = t.x, y = t.y } break end
    end
  end
  if w then w = { c = w.c, x = w.x, y = w.y, name = "Hearth: " .. name, bind = name, approx = true } end
  bindGuess[name] = w or false
  if ns.Log then
    ns.Log("hearth", "bind %s: %s", name, w and ("approximate place c=%d (%.0f, %.0f)"):format(w.c, w.x, w.y) or "place unknown")
  end
  return w, w and "approximate"
end

-- A readable line for the bind, for /sp status and the panel.
function Game.BindText()
  local name = Game.BindName()
  local p, how = Game.BindPoint()
  if not name and not p then return "not known" end
  return (name or (p and p.name) or "?") .. (p and (how == "exact" and "" or " (approximate place)") or " (place not known yet)")
end

function Game.RecordBind()
  local w = Game.PlayerWorld()
  if w then
    local name = Game.BindName()
    w.name = "Hearth: " .. (name or "inn")
    w.bind = name
    SafePassageCharDB.hearth = w
    wipe(bindGuess)
    if ns.Log then ns.Log("hearth", "bind point set: %s c=%d (%.0f, %.0f)", w.name, w.c, w.x, w.y) end
  end
end

-- Arriving by Hearthstone or Astral Recall lands at the bind point: record it. Self-correcting.
local BIND_SPELLS = { [HEARTH_SPELL] = true, [556] = true }   -- Hearthstone, Astral Recall
local hearthCast
function Game.OnSpellSucceeded(unit, _, spellID)
  if unit == "player" and BIND_SPELLS[safe(spellID)] then hearthCast = true end
end

function Game.OnEnteringWorld()
  if hearthCast then
    hearthCast = nil
    C_Timer.After(2, Game.RecordBind)
  end
end

function Game.Hearth()
  local h = Game.BindPoint()
  if not h then return nil end
  local count = C_Item and C_Item.GetItemCount and C_Item.GetItemCount(Data.HEARTH_ITEM) or GetItemCount(Data.HEARTH_ITEM)
  if not safe(count) or count < 1 then return nil end
  local start, duration = C_Container.GetItemCooldown(Data.HEARTH_ITEM)
  start, duration = safe(start), safe(duration)
  if start == nil then return nil end
  if start > 0 and duration > 1.5 and (start + duration - GetTime()) > 0 then return nil end
  return h
end

---------------------------------------------------------------------------------------------
-- Transport ride detection -> Schedule observations
---------------------------------------------------------------------------------------------
local lastDock  -- { name, c, x, y, leftAt }

local function nearestDock(w)
  for _, t in ipairs(Game.transports) do
    for _, side in ipairs({ "a", "b" }) do
      local d = t[side]
      if d.c == w.c and ns.Router.dist(d, w) <= DOCK_RADIUS then return d end
    end
  end
end

-- Trails: sample the player's position while on foot.
local FOOT_SPEED_MAX = 16        -- yd/s: faster than any mount here means a boat, zeppelin or taxi
local STILL_END = 60             -- seconds standing still ends a track
local lastPos, lastMove
local function endTrack(why)
  local n = ns.trails:EndTrack()
  if n > 0 and ns.Log then ns.Log("trails", "track ended (%s): %d cells recorded", why, n) end
end
local function trackTrails(w, now)
  local trails = ns.trails
  if not trails then return end
  if not w or UnitOnTaxi("player") or IsInInstance() then
    endTrack("taxi, instance or no position"); lastPos = nil
    return
  end
  if lastPos and lastPos.c == w.c then
    local d = ns.Router.dist(lastPos, w)
    local dt = math.max(1, now - lastPos.t)
    if d / dt > FOOT_SPEED_MAX then
      endTrack(("moving %.0f yd/s"):format(d / dt))
    elseif d > 2 then
      lastMove = now
      trails:Sample(w.c, w.x, w.y)
    elseif lastMove and now - lastMove > STILL_END then
      lastMove = nil
      endTrack("standing still")
    end
  end
  lastPos = { c = w.c, x = w.x, y = w.y, t = now }
end

-- Called about once a second.
function Game.TrackRides(onObservation)
  local w = Game.PlayerWorld()
  trackTrails(w, GetServerTime())
  if not w then return end
  local now = GetServerTime()
  local dock = nearestDock(w)
  if dock then
    if lastDock and lastDock.name ~= dock.name and lastDock.leftAt and now - lastDock.leftAt < RIDE_TIMEOUT then
      -- Arrived at a different dock: find the transport between the two.
      for _, t in ipairs(Game.transports) do
        local dir
        if t.a.name == lastDock.name and t.b.name == dock.name then dir = ">b"
        elseif not t.oneway and t.b.name == lastDock.name and t.a.name == dock.name then dir = ">a" end
        if dir then
          local ride = now - lastDock.leftAt
          if ns.schedule:AddDeparture(t.key .. dir, lastDock.leftAt, ride) and onObservation then
            onObservation(t.key .. dir, lastDock.leftAt, ride)
          end
          break
        end
      end
    end
    lastDock = { name = dock.name, leftAt = nil }
  elseif lastDock and not lastDock.leftAt then
    lastDock.leftAt = now   -- just left the dock (the boat moved off)
  elseif lastDock and lastDock.leftAt and now - lastDock.leftAt > RIDE_TIMEOUT then
    lastDock = nil
  end
end

---------------------------------------------------------------------------------------------
-- Class and item teleports (Vendor/ShortestPathForever/Data/Teleports.lua), plus the Scroll of Liminal Passage
---------------------------------------------------------------------------------------------
local HEARTH_SPELL_ID, HEARTH_ITEM_ID = 8690, 6948
local LIMINAL_ITEM = 213548
local LOAD_SECONDS = 10

local function spellKnown(id)
  if C_SpellBook and C_SpellBook.IsSpellKnown then
    local ok, v = pcall(C_SpellBook.IsSpellKnown, id)
    if ok and safe(v) then return true end
  end
  if IsPlayerSpell then
    local ok, v = pcall(IsPlayerSpell, id)
    if ok and safe(v) then return true end
  end
  return false
end

-- Whether the game says it can be used now: for an item, that the character meets its requirements (an
-- engineering transporter needs the skill); for a spell, that it can be cast with the bags as they are (Forever
-- can waive reagents, so they aren't counted here).
local function castable(t)
  if t.item then
    if not (C_Item and C_Item.IsUsableItem) then return true end
    local ok, usable = pcall(C_Item.IsUsableItem, t.item)
    return ok and safe(usable) == true
  end
  local IsSpellUsable = C_Spell and C_Spell.IsSpellUsable or IsUsableSpell
  if not IsSpellUsable then return true end
  local ok, usable, noPower = pcall(IsSpellUsable, t.spell)
  return ok and (safe(usable) == true or safe(noPower) == true)
end

local function spellReady(id)
  if C_Spell and C_Spell.GetSpellCooldown then
    local ok, cd = pcall(C_Spell.GetSpellCooldown, id)
    if ok and type(cd) == "table" then
      local start, duration = safe(cd.startTime), safe(cd.duration)
      if start == nil or duration == nil then return false end
      return start == 0 or duration <= 1.5 or start + duration - GetTime() <= 0
    end
  end
  return true
end

local function itemCount(id)
  local fn = (C_Item and C_Item.GetItemCount) or GetItemCount
  local ok, n = pcall(fn, id)
  return ok and safe(n) or 0
end

local function itemReady(id)
  local ok, start, duration = pcall(C_Container.GetItemCooldown, id)
  start, duration = ok and safe(start), ok and safe(duration)
  if start == nil then return false end
  return start == 0 or duration <= 1.5 or start + duration - GetTime() <= 0
end

local function spellName(id)
  if C_Spell and C_Spell.GetSpellName then
    local ok, n = pcall(C_Spell.GetSpellName, id)
    if ok and safe(n) then return n end
  end
  return "Teleport"
end

local function iconOf(t)
  local ok, icon
  if t.item and C_Item and C_Item.GetItemIconByID then ok, icon = pcall(C_Item.GetItemIconByID, t.item) end
  if not (ok and safe(icon)) and t.spell and C_Spell and C_Spell.GetSpellTexture then
    ok, icon = pcall(C_Spell.GetSpellTexture, t.spell)
  end
  return ok and safe(icon) or nil
end

local function itemName(id)
  if C_Item and C_Item.GetItemNameByID then
    local ok, n = pcall(C_Item.GetItemNameByID, id)
    if ok and safe(n) then return n end
  end
  return "Teleport item"
end

-- Teleports usable right now: { {name, c, x, y, cost}, ... }.
function Game.Teleports()
  local out = {}
  for _, t in ipairs(ns.Teleports or {}) do
    if t.spell ~= HEARTH_SPELL_ID and t.item ~= HEARTH_ITEM_ID then     -- the Hearthstone has its own setting
      local usable
      if t.item then
        usable = itemCount(t.item) > 0 and itemReady(t.item) and (t.bind or castable(t))
      else
        usable = spellKnown(t.spell) and spellReady(t.spell) and castable(t)
      end
      local to, bindName = t.to, nil
      if usable and t.bind then
        local h = Game.BindPoint()
        to = h and { map = h.c, x = h.x, y = h.y } or nil
        bindName = h and h.bind
      end
      if usable and to then
        local cost = (t.cast or 0) / 1000 + LOAD_SECONDS + (t.requiresEquip and 5 or 0)
        local name = t.item and itemName(t.item) or spellName(t.spell)
        if bindName then name = name .. " to " .. bindName end
        out[#out + 1] = { name = name, c = to.map, x = to.x, y = to.y, cost = cost, icon = iconOf(t) }
      end
    end
  end
  -- Scroll of Liminal Passage (Forever, mage only): teleport to a party member; you and they must be resting.
  -- We can see your resting state but not theirs, so a member counts when standing in a capital.
  local _, class = UnitClass("player")
  if class == "MAGE" and IsInGroup() and IsResting() and itemCount(LIMINAL_ITEM) > 0 and itemReady(LIMINAL_ITEM) then
    for i = 1, 4 do
      local unit = "party" .. i
      if UnitExists(unit) then
        local map = safe(C_Map.GetBestMapForUnit(unit))
        local pos = map and safe(C_Map.GetPlayerMapPosition(map, unit))
        local w = pos and Game.ToWorld(map, pos.x, pos.y)
        local zone = w and Game.ZoneAt(w.c, w.x, w.y)
        local info = zone and ns.Data.zones[zone]
        if w and info and info.city then
          out[#out + 1] = { name = itemName(LIMINAL_ITEM) .. " to " .. (safe(UnitName(unit)) or unit),
            c = w.c, x = w.x, y = w.y, cost = 10 + LOAD_SECONDS, icon = iconOf({ item = LIMINAL_ITEM }) }
        end
      end
    end
  end
  return out
end

---------------------------------------------------------------------------------------------
-- Build a planner context for the current character
---------------------------------------------------------------------------------------------
function Game.Context(dest)
  local start = Game.PlayerWorld()
  if not start then return nil, "Your position is unavailable here (instances hide it)." end
  local opts = SafePassageDB.options
  local level = safe(UnitLevel("player")) or 1
  local speed = Data.RUN_SPEED
  if opts.mount ~= false and level >= Data.MOUNT_LEVEL then speed = speed * Data.MOUNT_MULTIPLIER end
  local faction = (UnitFactionGroup("player") == "Horde") and "H" or "A"
  return {
    start = start, dest = dest, faction = faction, level = level, runSpeed = speed,
    now = GetServerTime(), flights = Game.KnownFlights(), transports = Game.transports,
    flightEdges = Data.flightEdges, flightClass = Data.flightClass, class = select(2, UnitClass("player")),
    towns = Game.towns, hearth = opts.useHearth and Game.Hearth() or nil,
    teleports = opts.useTeleports ~= false and Game.Teleports() or nil, zoneAt = Game.ZoneAt, schedule = ns.schedule,
    avoidHostile = opts.avoidHostile, dangerWeight = opts.dangerWeight,
  }
end

return Game
