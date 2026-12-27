-- SafePassage: start-up, events and slash commands.
local addonName, ns = ...

local Game, Router, UI, Share = ns.Game, ns.Router, ns.UI, ns.Share
local current  -- { uiMapID, mx, my, name, world }
local ticks = 0
local REPLAN_EVERY = 10
local REPLAN_MOVED = 100
local ARRIVED_YARDS = 25

function ns.Print(msg)
  print("|cff66ccffSafePassage|r: " .. msg)
end

local DEFAULTS = { avoidHostile = true, dangerWeight = 1, mount = true, shareSchedules = true, shareTrails = true,
  showMinimap = true, showPanel = false, logEcho = false, useHearth = false, useTeleports = true }
local log = ns.Log

local function initDB()
  SafePassageDB = SafePassageDB or {}
  SafePassageDB.taxi = SafePassageDB.taxi or {}
  SafePassageDB.schedules = SafePassageDB.schedules or {}
  SafePassageDB.options = SafePassageDB.options or {}
  for k, v in pairs(DEFAULTS) do
    if SafePassageDB.options[k] == nil then SafePassageDB.options[k] = v end
  end
  SafePassageCharDB = SafePassageCharDB or {}
  SafePassageCharDB.known = SafePassageCharDB.known or {}
  -- Before 0.2.9 every flight master the client listed was counted as known (Forever reports none undiscovered).
  -- Start again: flight paths are now learned only from a flight master's map.
  if SafePassageCharDB.knownVersion ~= 2 then
    SafePassageCharDB.known, SafePassageCharDB.flightsSeen, SafePassageCharDB.knownVersion = {}, nil, 2
  end
  ns.schedule = ns.Schedule.new(SafePassageDB.schedules)
  SafePassageDB.trails = SafePassageDB.trails or {}
  ns.trails = ns.Trails.new(SafePassageDB.trails)
  local version = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(addonName, "Version") or "?"
  ns.LogStart(version)
  log("init", "saved variables loaded; dev=%s", tostring(ns.DEV))
end

local lastPlanPos
-- The finished route is kept per character, so a reload shows it again at once for the same pin.
local function pinKey(mapID, x, y) return ("%d:%.4f:%.4f"):format(mapID, x, y) end
local function savePoint(p) return p and { c = p.c, x = p.x, y = p.y, name = p.name } end
local function saveLine(route, key)
  local legs = {}
  for i, leg in ipairs(route.legs) do
    local pts
    if leg.points then
      pts = {}
      for j, p in ipairs(leg.points) do pts[j] = { c = p.c, x = p.x, y = p.y } end
    end
    legs[i] = { kind = leg.kind, from = savePoint(leg.from), to = savePoint(leg.to), points = pts,
      spell = leg.spell, icon = leg.icon }
  end
  SafePassageCharDB.lastLine = { key = key, route = { total = route.total, legs = legs } }
end

local function planNow()
  if not current then return end
  local ctx, err = Game.Context(current.world)
  if not ctx then
    log("plan", "no context: %s", tostring(err))
    UI.ShowRoute(nil, current.name, err)
    return
  end
  local name = current.name
  log("plan", "to %s | start c=%s (%.0f, %.0f) dest c=%s (%.0f, %.0f) | %s level %d | %d flight paths | hearth %s | engine %s",
    name, tostring(ctx.start.c), ctx.start.x, ctx.start.y, tostring(ctx.dest.c), ctx.dest.x, ctx.dest.y,
    ctx.faction, ctx.level, #ctx.flights, ctx.hearth and "ready" or "no",
    tostring(ns.Walk and ns.Walk.HasData(ctx.start.c)))
  lastPlanPos = ctx.start
  local key = current.key
  if ns.Walk and ns.Walk.HasData(ctx.start.c) then
    -- The panel shows a straight-line estimate at once and then the terrain plan; the map line waits for the
    -- finished route (Shortest Path Forever's engine), and until then keeps the last one drawn for this pin.
    local t = ns.Ms()
    local quick, qerr = Router.Plan(setmetatable({}, { __index = ctx }))
    log("plan", "quick plan in %.0f ms: %s", ns.Ms() - t, quick and (#quick.legs .. " legs") or tostring(qerr))
    UI.ShowRoute(quick, name, qerr)
    local t0 = ns.Ms()
    local runner = ns.Walk.AsyncRunner()
    ns.Walk.Plan(ctx, runner, function(route, perr, final)
      if final and runner.done then runner.done() end
      if not current or current.key ~= key then return end
      log("plan", "terrain %s after %.0f ms (zone lookups via C_Map so far: %d)", final and "route finished" or "plan",
        ns.Ms() - t0, Game.mapZoneLookups or 0)
      UI.ShowRoute(route or quick, name, route and perr or qerr)
      if final and route then
        UI.SetLine(route, key)
        saveLine(route, key)
      end
    end)
  else
    local t = ns.Ms()
    local route, perr = Router.Plan(ctx)
    log("plan", "straight-line plan in %.0f ms: %s", ns.Ms() - t, route and (#route.legs .. " legs") or tostring(perr))
    UI.ShowRoute(route, name, perr)
    if route then UI.SetLine(route, key); saveLine(route, key) end
  end
end
-- Plans are batched: several requests within a moment (dragging a slider, a burst of events) make one plan.
local pending = false
local function plan()
  if pending then return end
  pending = true
  C_Timer.After(0.3, function()
    pending = false
    ns.Guard("plan", planNow)
  end)
end
ns.Plan = plan

function ns.ClearRoute()
  current = nil
  SafePassageCharDB.lastLine = nil
  if ns.Walk and ns.Walk.CancelAll then ns.Walk.CancelAll() end
  UI.Hide()
end

function ns.RouteToMapPoint(mapID, x, y, label, setPin)
  local world = Game.ToWorld(mapID, x, y)
  if not world then ns.Print("That spot can't be routed to.") return end
  local info = C_Map.GetMapInfo(mapID)
  local name = label or (info and info.name) or "map pin"
  world.name = name
  local key = pinKey(mapID, x, y)
  current = { uiMapID = mapID, mx = x, my = y, name = name, world = world, key = key }
  if UI.LineKey() ~= key then UI.ClearLine() end     -- a new pin: the old line goes at once
  log("route", "destination %s (map %d, %.3f, %.3f)", name, mapID, x, y)
  if setPin and C_Map.CanSetUserWaypointOnMap(mapID) then
    C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, x, y))
  end
  plan()
end

local function routeToUserWaypoint()
  if not C_Map.HasUserWaypoint() then return false end
  local p = C_Map.GetUserWaypoint()
  if not p then return false end
  if current and current.uiMapID == p.uiMapID and math.abs(current.mx - p.position.x) < 1e-4
    and math.abs(current.my - p.position.y) < 1e-4 then
    -- Same pin: a plan already under way from about here stands (the login events repeat the pin).
    local me = Game.PlayerWorld()
    local busy = pending or (ns.Walk and ns.Walk.Busy())
    if busy and me and lastPlanPos and me.c == lastPlanPos.c and Router.dist(me, lastPlanPos) < REPLAN_MOVED then
      return true
    end
    plan()
  else
    ns.RouteToMapPoint(p.uiMapID, p.position.x, p.position.y)
  end
  return true
end

function ns.ShareDestination(channel, target)
  local ok, err = Share.SendDestination(current, channel, target)
  ns.Print(ok and ("Destination shared with " .. (target or channel:lower()) .. ".") or err)
end

local function tick()
  Game.TrackRides(function(dirKey, t, ride)
    log("ride", "departure %s at %d, ride %ds", dirKey, t, ride)
    ns.Print(("Recorded a departure (%s, ride %s). Timetable updated."):format(dirKey, UI.fmtTime(ride)))
    Share.BroadcastObservation(dirKey, t, ride)
  end)
  if GetServerTime() % 10 == 0 then Share.FlushTrails() end
  if not current then return end
  local me = Game.PlayerWorld()
  if me and me.c == current.world.c and Router.dist(me, current.world) < ARRIVED_YARDS then
    log("route", "arrived at %s", current.name)
    ns.Print("You have arrived at " .. current.name .. ".")
    ns.ClearRoute()
    return
  end
  -- Replan as you travel: every REPLAN_EVERY seconds, once you've moved REPLAN_MOVED yards, and
  -- never while the last plan's searches are still running.
  ticks = ticks + 1
  if ticks >= REPLAN_EVERY and not UnitOnTaxi("player") and not (ns.Walk and ns.Walk.Busy())
    and me and (not lastPlanPos or lastPlanPos.c ~= me.c or Router.dist(me, lastPlanPos) > REPLAN_MOVED) then
    ticks = 0
    plan()
  end
end

---------------------------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------------------------
local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
local onEvent
f:SetScript("OnEvent", function(self, event, ...) ns.Guard("event " .. event, onEvent, self, event, ...) end)
onEvent = function(_, event, ...)
  if event ~= "CHAT_MSG_ADDON" and event ~= "UNIT_SPELLCAST_SUCCEEDED" and event ~= "ADDON_LOADED" then
    log("event", "%s", event)
  end
  if event == "ADDON_LOADED" then
    if ... == addonName then initDB() end
  elseif event == "PLAYER_LOGIN" then
    Share.Init()
    Game.ResolveStatic()
    log("init", "resolved %d transports, %d towns; not found: %s", #Game.transports, #Game.towns,
      #Game.unresolved > 0 and table.concat(Game.unresolved, ", ") or "none")
    Game.ScanTaxiPositions()
    local nodes, known = 0, 0
    for _ in pairs(SafePassageDB.taxi) do nodes = nodes + 1 end
    for _ in pairs(SafePassageCharDB.known) do known = known + 1 end
    log("init", "flight masters with positions: %d; known to this character: %s", nodes,
      SafePassageCharDB.flightsSeen and tostring(known) or "none yet (no flight master opened on this character)")
    if not SafePassageCharDB.flightsSeen then
      ns.Print("Routes won't use flights until you talk to a flight master on this character.")
    end
    log("init", "walking engine: Path=%s HasData(0)=%s HasData(1)=%s", tostring(ns.Path ~= nil),
      tostring(ns.Walk and ns.Walk.HasData(0)), tostring(ns.Walk and ns.Walk.HasData(1)))
    local w, m = Game.PlayerWorld()
    log("init", "player %s level %s on map %s at %s", tostring(UnitFactionGroup("player")), tostring(UnitLevel("player")),
      tostring(m), w and ("c=%d (%.0f, %.0f) zone=%s"):format(w.c, w.x, w.y, tostring(Game.ZoneAt(w.c, w.x, w.y))) or "unknown")
    UI.InitMap()
    -- After a reload, show the last finished route again if the pin hasn't moved, then replan behind it.
    local saved = SafePassageCharDB.lastLine
    local wp = C_Map.HasUserWaypoint() and C_Map.GetUserWaypoint()
    if saved and wp and saved.key == pinKey(wp.uiMapID, wp.position.x, wp.position.y) then
      UI.SetLine(saved.route, saved.key)
      log("init", "restored the last route's line (%d legs)", #saved.route.legs)
      routeToUserWaypoint()
    else
      SafePassageCharDB.lastLine = nil
    end
    if ns.InitOptions then ns.InitOptions() end
    if ns.InitMinimapButton then ns.InitMinimapButton() end
    C_Timer.NewTicker(1, tick)
    for _, e in ipairs({ "USER_WAYPOINT_UPDATED", "TAXIMAP_OPENED", "HEARTHSTONE_BOUND", "UNIT_SPELLCAST_SUCCEEDED",
      "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "CHAT_MSG_ADDON" }) do
      f:RegisterEvent(e)
    end
  elseif event == "USER_WAYPOINT_UPDATED" then
    if not routeToUserWaypoint() then ns.ClearRoute() end
  elseif event == "TAXIMAP_OPENED" then
    Game.OnTaxiMapOpened()
  elseif event == "HEARTHSTONE_BOUND" then
    Game.RecordBind()
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    Game.OnSpellSucceeded(...)
  elseif event == "PLAYER_ENTERING_WORLD" then
    Game.OnEnteringWorld()
    if current then C_Timer.After(3, plan) end
  elseif event == "ZONE_CHANGED_NEW_AREA" then
    if current then plan() end
  elseif event == "CHAT_MSG_ADDON" then
    Share.OnAddonMessage(...)
  end
end

---------------------------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------------------------
local HELP = {
  "/sp - route to your map pin. On the world map: Alt-click a spot to route there, or use the SafePassage button.",
  "/sp share party|raid|guild|whisper <name> - share your destination",
  "/sp hostile - allow or avoid hostile towns and cities",
  "/sp danger 0-3 - how strongly to avoid high-level and enemy zones (default 1)",
  "/sp mount - toggle assuming a mount from level 40",
  "/sp hearth - toggle using your Hearthstone in routes (off by default)",
  "/sp teleports - toggle class teleports and teleport items in routes",
  "/sp schedules - toggle sharing boat timetables with group and guild",
  "/sp bind - set your hearthstone location to where you stand",
  "/sp bad - mark the ground you stand on as bad to walk (shared with group and guild)",
  "/sp trails - show learned trails; /sp sharetrails toggles sharing them",
  "/sp boats - show learned boat and zeppelin timetables",
  "/sp status - flight paths, hearthstone and data checks",
  "/sp clear - remove the route",
  "/sp options - open the settings panel (also: left-click the minimap button)",
  "/sp minimap - show or hide the minimap button",
  "/sp log [n|clear|echo] - developer log (development copies only)",
}

SLASH_SAFEPASSAGE1, SLASH_SAFEPASSAGE2 = "/sp", "/safepassage"
SlashCmdList.SAFEPASSAGE = function(msg)
  local cmd, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()
  local opts = SafePassageDB.options
  if cmd ~= "log" then log("slash", "/sp %s %s", cmd, rest) end
  if cmd == "" then
    if not routeToUserWaypoint() then
      for _, line in ipairs(HELP) do ns.Print(line) end
    end
  elseif cmd == "share" then
    local channel, target = rest:match("^(%S+)%s*(%S*)")
    channel = (channel or "party"):upper()
    if channel == "WHISPER" and (not target or target == "") then ns.Print("Usage: /sp share whisper Name") return end
    ns.ShareDestination(channel, target ~= "" and target or nil)
  elseif cmd == "hostile" then
    opts.avoidHostile = not opts.avoidHostile
    ns.Print(opts.avoidHostile and "Avoiding hostile towns and cities." or "Hostile areas allowed (shown as danger).")
    plan()
  elseif cmd == "danger" then
    local n = tonumber(rest)
    if n and n >= 0 and n <= 3 then opts.dangerWeight = n; ns.Print("Danger weight set to " .. n .. "."); plan()
    else ns.Print("Usage: /sp danger 0-3") end
  elseif cmd == "mount" then
    opts.mount = not opts.mount
    ns.Print(opts.mount and "Assuming a mount from level 40." or "Assuming no mount.")
    plan()
  elseif cmd == "hearth" then
    opts.useHearth = not opts.useHearth
    ns.Print(opts.useHearth and "Routes may use your Hearthstone." or "Routes won't use your Hearthstone.")
    plan()
  elseif cmd == "teleports" then
    opts.useTeleports = opts.useTeleports == false
    ns.Print(opts.useTeleports and "Routes may use class teleports and items." or "Routes won't use class teleports or items.")
    plan()
  elseif cmd == "schedules" then
    opts.shareSchedules = not opts.shareSchedules
    ns.Print(opts.shareSchedules and "Sharing timetables with group and guild." or "Not sharing timetables.")
  elseif cmd == "bad" then
    local w = Game.PlayerWorld()
    if not w then ns.Print("Your position is unavailable here.") return end
    ns.trails:MarkBad(w.c, w.x, w.y, true)
    ns.trailsVersion = (ns.trailsVersion or 0) + 1
    ns.Print("Marked this spot as bad. Routes will avoid it.")
    plan()
  elseif cmd == "trails" then
    local w = Game.PlayerWorld()
    local c = w and w.c
    if not c then ns.Print("Your position is unavailable here.") return end
    local cells, trail = ns.trails:Count(c)
    ns.Print(("This continent: %d walked cells, %d used often enough to count as trail."):format(cells, trail))
  elseif cmd == "sharetrails" then
    opts.shareTrails = not opts.shareTrails
    ns.Print(opts.shareTrails and "Sharing trails with group and guild." or "Not sharing trails.")
  elseif cmd == "bind" then
    Game.RecordBind()
    ns.Print("Hearthstone location set here.")
  elseif cmd == "boats" then
    local any = false
    for _, t in ipairs(Game.transports) do
      for _, dir in ipairs({ ">a", ">b" }) do
        local key = t.key .. dir
        local e = SafePassageDB.schedules[key]
        if e and #e.departures > 0 then
          any = true
          ns.Print(("%s: %d departures seen, cycle %s, ride %s"):format(key, #e.departures,
            UI.fmtTime(ns.schedule:Period(key, t.period)), UI.fmtTime(ns.schedule:Ride(key, t.ride))))
        end
      end
    end
    if not any then ns.Print("No timetables yet. Ride a boat or zeppelin, or get them from guildmates.") end
  elseif cmd == "status" then
    local known = 0
    for _ in pairs(SafePassageCharDB.known) do known = known + 1 end
    local flights = SafePassageCharDB.flightsSeen and (known .. " flight paths known")
      or "Flight paths not learned yet (talk to a flight master)"
    ns.Print(("%s, %d transports and %d guarded towns resolved."):format(flights, #Game.transports, #Game.towns))
    ns.Print("Hearthstone and Astral Recall set to: " .. Game.BindText() .. ".")
    if #Game.unresolved > 0 then ns.Print("Not found on this client's maps: " .. table.concat(Game.unresolved, ", ")) end
  elseif cmd == "options" or cmd == "config" or cmd == "settings" then
    ns.OpenOptions()
  elseif cmd == "minimap" then
    opts.showMinimap = not opts.showMinimap
    ns.UpdateMinimapButton()
    ns.Print(opts.showMinimap and "Minimap button shown." or "Minimap button hidden. /sp minimap brings it back.")
  elseif cmd == "panel" or cmd == "steps" then
    opts.showPanel = not opts.showPanel
    UI.UpdatePanel()
    ns.Print(opts.showPanel and "Route steps window shown." or "Route steps window hidden. /sp panel brings it back.")
  elseif cmd == "log" then
    if rest == "clear" then SafePassageDB.devlog = {}; ns.Print("Log cleared.")
    elseif rest == "echo" then opts.logEcho = not opts.logEcho; ns.Print("Log echo " .. (opts.logEcho and "on." or "off."))
    else ns.LogPrint(tonumber(rest) or 20) end
  elseif cmd == "clear" then
    if C_Map.HasUserWaypoint() then C_Map.ClearUserWaypoint() end
    ns.ClearRoute()
  else
    for _, line in ipairs(HELP) do ns.Print(line) end
  end
end
