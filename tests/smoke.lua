-- Smoke test: loads the whole addon against a mocked WoW API and exercises the main flows.
-- Mocks are deliberately simple: each zone is a 1000x1000-yard square laid out in a row on
-- continent 1. Run from the addon folder: lua5.1 tests/smoke.lua
local Data = (function() local ns = {}; assert(loadfile("Data.lua"))("SafePassage", ns); assert(loadfile("TransportData.lua"))("SafePassage", ns); return ns.Data end)()

-- Zone layout ----------------------------------------------------------------------------
local zoneList, byID = {}, {}
for name in pairs(Data.zones) do zoneList[#zoneList + 1] = name end
table.sort(zoneList)
for i, name in ipairs(zoneList) do byID[100 + i] = { name = name, off = (i - 1) * 1000 } end
local idOf = {}
for id, z in pairs(byID) do idOf[z.name] = id end

-- Generic frame mock -----------------------------------------------------------------------
local frames = {}
local function newObj()
  local o = { shown = false, scripts = {} }
  return setmetatable(o, { __index = function(t, k)
    local special = {
      CreateLine = function() local l = newObj(); frames[#frames + 1] = l; return l end,
      CreateFontString = function() local fs = newObj(); fs.text = ""; return fs end,
      CreateTexture = function() return newObj() end,
      CreateMaskTexture = function() return newObj() end,
      GetParent = function(self) return rawget(self, "parent") end,
      GetChildren = function() return end,
      SetFrameLevel = function(self, l) rawset(self, "level", l) end,
      SetText = function(self, s) self.text = s end,
      GetText = function(self) return self.text end,
      Show = function(self) self.shown = true end,
      Hide = function(self) self.shown = false end,
      IsShown = function(self) return self.shown end,
      GetWidth = function() return 1000 end, GetHeight = function() return 700 end,
      GetStringHeight = function() return 12 end, GetFrameLevel = function(self) return rawget(self, "level") or 1 end,
      SetScript = function(self, name, fn) self.scripts[name] = fn end,
      RegisterEvent = function() end,
      SetStartPoint = function(self, _, _, x, y) self.start = { x, y } end,
      SetEndPoint = function(self, _, _, x, y) self.finish = { x, y } end,
    }
    return special[k] or function() return nil end
  end })
end

_G.CreateFrame = function(_, name, parent) local o = newObj(); o.parent = parent; frames[#frames + 1] = o; if name then _G[name] = o end; return o end
_G.UIParent = newObj()
_G.WorldMapFrame = newObj()
WorldMapFrame.shown = true
local canvas = newObj()
WorldMapFrame.GetCanvas = function() return canvas end
WorldMapFrame.GetMapID = function() return idOf["Duskwood"] end
WorldMapFrame.GetCanvasScale = function() return 1 end
WorldMapFrame.ScrollContainer = newObj()

-- API mocks -------------------------------------------------------------------------------
local sent, waypoint = {}, nil
_G.Enum = { UIMapType = { Continent = 2, Zone = 3 }, FlightPathState = { Unreachable = 2 } }
_G.CreateVector2D = function(x, y) return { x = x, y = y } end
_G.issecretvalue = function() return false end
_G.C_Map = {
  GetFallbackWorldMapID = function() return 947 end,
  GetMapChildrenInfo = function(root, mapType)
    if mapType ~= 3 then return {} end
    local out = {}
    for id, z in pairs(byID) do out[#out + 1] = { mapID = id, name = z.name, mapType = 3 } end
    return out
  end,
  GetMapInfo = function(id) local z = byID[id]; return z and { mapID = id, name = z.name, mapType = 3 } end,
  GetWorldPosFromMapPos = function(id, v) return 1, { x = byID[id].off + v.x * 1000, y = v.y * 1000 } end,
  GetMapPosFromWorldPos = function(c, w, override)
    local id = override or (100 + math.floor(w.x / 1000) + 1)
    if not byID[id] then return nil end
    return id, { x = (w.x - byID[id].off) / 1000, y = w.y / 1000 }
  end,
  GetMapInfoAtPosition = function() return nil end,
  GetBestMapForUnit = function() return idOf["Elwynn Forest"] end,
  GetPlayerMapPosition = function() return { x = 0.5, y = 0.5 } end,
  CanSetUserWaypointOnMap = function() return true end,
  SetUserWaypoint = function(p) waypoint = p end,
  HasUserWaypoint = function() return waypoint ~= nil end,
  GetUserWaypoint = function() return waypoint end,
  ClearUserWaypoint = function() waypoint = nil end,
}
_G.UiMapPoint = { CreateFromCoordinates = function(id, x, y) return { uiMapID = id, position = { x = x, y = y } } end }
_G.C_TaxiMap = { GetTaxiNodesForMap = function() return {} end, GetAllTaxiNodes = function() return {} end }
_G.GetTaxiMapID = function() return nil end
_G.C_Timer = { NewTicker = function(_, fn) _G.__tick = fn end, After = function(_, fn) fn() end }
_G.C_ChatInfo = { RegisterAddonMessagePrefix = function() end,
  SendAddonMessage = function(p, m, c, t) sent[#sent + 1] = { p, m, c, t }; return 0 end }
_G.C_Container = { GetItemCooldown = function() return 0, 0, 1 end }
_G.C_Item = { GetItemCount = function() return 1 end }
_G.hooksecurefunc = function() end
_G.UnitLevel = function() return 20 end
_G.UnitFactionGroup = function() return "Alliance" end
_G.UnitName = function() return "Me" end
_G.GetRealmName = function() return "Realm" end
_G.UnitOnTaxi = function() return false end
_G.geterrorhandler = function() return print end
_G.GetServerTime = function() return 1000000 end
_G.GetTime = function() return 500 end
_G.GetBindLocation = function() return "Goldshire" end
_G.IsInInstance = function() return false end
_G.IsInGroup = function() return true end
_G.IsInRaid = function() return false end
_G.IsInGuild = function() return true end
_G.InCombatLockdown = function() return false end
_G.Ambiguate = function(n) return (n:gsub("%-.*", "")) end
_G.strsplit = function(sep, s)
  local out = {}
  for piece in (s .. sep):gmatch("(.-)%" .. sep) do out[#out + 1] = piece end
  return unpack(out)
end
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
_G.StaticPopupDialogs = {}
local popup
_G.StaticPopup_Show = function(name, a, b) popup = { name = name, a = a, b = b }; return popup end
_G.YES, _G.NO = "Yes", "No"
_G.SlashCmdList = {}
-- Settings API, minimap and tooltip mocks.
local registered, opened = {}, nil
_G.Settings = {
  VarType = { Boolean = "boolean", Number = "number" },
  RegisterVerticalLayoutCategory = function(name) local cat = { name = name, GetID = function() return 77 end }; return cat, { AddInitializer = function(_, i) registered[#registered + 1] = i end } end,
  RegisterAddOnSetting = function(cat, var, key, tbl, vt, name, def)
    local st = { var = var, key = key, tbl = tbl }
    st.SetValueChangedCallback = function(self, cb) self.cb = cb end
    st.SetValue = function(self, v) self.tbl[self.key] = v; if self.cb then self.cb(self, v) end end
    registered[#registered + 1] = st
    return st
  end,
  CreateCheckbox = function() end, CreateSlider = function() end,
  CreateSliderOptions = function() return { SetLabelFormatter = function() end } end,
  RegisterAddOnCategory = function(cat) registered.category = cat end,
  OpenToCategory = function(id) opened = id end,
}
_G.CreateSettingsButtonInitializer = function(label) return { label = label } end
_G.CreateSettingsListSectionHeaderInitializer = function(t) return { header = t } end
_G.Minimap = newObj(); Minimap.GetWidth = function() return 140 end; Minimap.GetCenter = function() return 0, 0 end
Minimap.GetZoom = function() return 0 end; Minimap.IsVisible = function() return true end
_G.GetCVar = function(k) if k == "minimapZoom" then return "0" end return "0" end
_G.GetPlayerFacing = function() return 0 end
_G.GameTooltip = newObj()
_G.IsShiftKeyDown = function() return false end
local alt = false
_G.IsAltKeyDown = function() return alt end
local canvasHandler
WorldMapFrame.AddCanvasClickHandler = function(_, fn) canvasHandler = fn end
_G.GetCursorPosition = function() return 0, 0 end
_G.C_AddOns = { GetAddOnMetadata = function() return "0.2.0-dev" end }
-- A mage who knows Teleport: Stormwind and carries a Rune of Teleportation.
_G.UnitClass = function() return "Mage", "MAGE" end
_G.IsResting = function() return false end
_G.UnitExists = function() return false end
_G.C_SpellBook = { IsSpellKnown = function(id) return id == 3561 end }
_G.C_Spell = { GetSpellCooldown = function() return { startTime = 0, duration = 0 } end, GetSpellName = function(id) return "Teleport: Stormwind" end,
  -- castable only with a rune in the bags, as on a client that asks for reagents
  IsSpellUsable = function(id) return C_Item.GetItemCount(17031) > 0, false end }
C_Item.GetItemCount = function(id) if id == 17031 then return 3 end if id == 6948 then return 1 end return 0 end
_G.date = os.date
_G.debugstack = function() return "stack" end
local printed = {}
_G.print = function(s) printed[#printed + 1] = s end

-- Load the addon in TOC order -------------------------------------------------------------
local ns = {}
for _, file in ipairs({ "Log.lua", "Data.lua", "TransportData.lua", "FlightData.lua", "Schedule.lua", "Trails.lua", "Router.lua", "Shim.lua", "Vendor/ShortestPathForever/Data/Teleports.lua", "Walk.lua", "Game.lua", "Share.lua", "UI.lua", "Options.lua", "MinimapButton.lua", "Main.lua" }) do
  assert(loadfile(file))("SafePassage", ns)
end
local eventFrame = frames[1]
local fire = function(e, ...) eventFrame.scripts.OnEvent(eventFrame, e, ...) end

local failures = 0
local function check(name, cond, detail)
  io.write((cond and "ok   " or "FAIL ") .. name .. (cond and "" or (" -- " .. tostring(detail))) .. "\n")
  if not cond then failures = failures + 1 end
end

fire("ADDON_LOADED", "SafePassage")
fire("PLAYER_LOGIN")
check("all towns resolved", #ns.Game.towns == #Data.towns, #ns.Game.towns)
check("all transports resolved", #ns.Game.transports == #Data.transports, #ns.Game.transports)

-- Drop a pin in Duskwood (contested, level 18-30) and plan.
waypoint = UiMapPoint.CreateFromCoordinates(idOf["Duskwood"], 0.2, 0.5)
fire("USER_WAYPOINT_UPDATED")
local panel = _G.SafePassagePanel
check("steps window off by default", SafePassageDB.options.showPanel == false and panel and not panel.shown)
SlashCmdList.SAFEPASSAGE("panel")
check("/sp panel shows the steps window", panel.shown == true)
check("panel title names Duskwood", panel and panel.title.text:find("Duskwood") ~= nil, panel and panel.title.text)
for _, fs in ipairs(panel.rows) do if fs.shown then io.write("  panel: " .. fs.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") .. "\n") end end
local drawn = 0
for _, f in ipairs(frames) do if rawget(f, "start") and f.shown then drawn = drawn + 1 end end

-- With the terrain engine: the line waits for the finished route, stays up while a replan for the same pin
-- runs, and goes at once when the pin moves. The finished route is kept for a reload.
do
  local realHas, realPlan, realRunner = ns.Walk.HasData, ns.Walk.Plan, ns.Walk.AsyncRunner
  local callbacks = {}
  ns.Walk.HasData = function() return true end
  ns.Walk.AsyncRunner = function() return {} end
  ns.Walk.Plan = function(ctx, run, cb) callbacks[#callbacks + 1] = { ctx = ctx, cb = cb } end
  waypoint = UiMapPoint.CreateFromCoordinates(idOf["Westfall"], 0.5, 0.5)
  fire("USER_WAYPOINT_UPDATED")
  check("new pin: no line before the route is finished", ns.UI.LineKey() == nil, ns.UI.LineKey())
  local c = callbacks[#callbacks]
  local r = { total = 60, legs = { { kind = "walk", from = c.ctx.start, to = c.ctx.dest, seconds = 60, yards = 400 } } }
  c.cb(r, nil, false)
  check("chosen but unfinished route: still no line", ns.UI.LineKey() == nil)
  c.cb(r, nil, true)
  local key = ns.UI.LineKey()
  check("finished route drawn", key ~= nil)
  check("finished route kept for a reload", SafePassageCharDB.lastLine and SafePassageCharDB.lastLine.key == key)
  SlashCmdList.SAFEPASSAGE("")        -- replan for the same pin
  check("replan keeps the old line", ns.UI.LineKey() == key)
  waypoint = UiMapPoint.CreateFromCoordinates(idOf["Westfall"], 0.3, 0.3)
  fire("USER_WAYPOINT_UPDATED")
  check("moved pin removes the old line at once", ns.UI.LineKey() == nil)
  callbacks[#callbacks - 1].cb(r, nil, true)   -- a late answer for the old pin is ignored
  check("late answer for the old pin ignored", ns.UI.LineKey() == nil)
  ns.Walk.HasData, ns.Walk.Plan, ns.Walk.AsyncRunner = realHas, realPlan, realRunner
  waypoint = UiMapPoint.CreateFromCoordinates(idOf["Duskwood"], 0.2, 0.5)
  fire("USER_WAYPOINT_UPDATED")
end

-- The finished route is drawn on the minimap around you too.
do
  local me = ns.Game.PlayerWorld()
  local ahead = { c = me.c, x = me.x + 100, y = me.y }      -- 100 yards north
  ns.UI.SetLine({ total = 20, legs = { { kind = "walk", from = me, to = ahead, seconds = 20, yards = 100,
    points = { me, ahead } } } }, "mm")
  check("route dots drawn on the minimap", ns.UI.MinimapDots() > 3, ns.UI.MinimapDots())
  local log = table.concat(SafePassageDB.devlog, "\n")
  check("minimap draw ran without error", not log:find("ERROR minimap", 1, true))
  ns.UI.ClearLine()
  check("cleared route leaves the minimap", ns.UI.MinimapDots() == 0)
end

-- Flight paths: none until this character has opened a flight master's map.
check("no flight paths known before a flight master", #ns.Game.KnownFlights() == 0, #ns.Game.KnownFlights())

-- Sharing a destination sends a well-formed addon message.
SlashCmdList.SAFEPASSAGE("share party")
local last = sent[#sent]
check("share sends R message to PARTY", last and last[2]:match("^R|%d+|0%.2000|0%.5000|Duskwood$") and last[3] == "PARTY", last and last[2])

-- Receiving a shared destination prompts the player; malformed input is ignored.
fire("CHAT_MSG_ADDON", "SafePsg", "R|" .. idOf["Westfall"] .. "|0.5|0.5|Sentinel Hill", "PARTY", "Friend-Realm")
check("shared route prompt", popup and popup.a == "Friend" and popup.b == "Sentinel Hill", popup and popup.b)
popup = nil
fire("CHAT_MSG_ADDON", "SafePsg", "R|99999|5|5|bad", "PARTY", "Friend-Realm")
check("bad shared route ignored", popup == nil)
StaticPopupDialogs.SAFEPASSAGE_SHARED_ROUTE.OnAccept(nil, { mapID = idOf["Westfall"], x = 0.5, y = 0.5, label = "Sentinel Hill" })
check("accepting sets map pin", waypoint and waypoint.uiMapID == idOf["Westfall"])

-- Our own messages coming back on GUILD are ignored, however Forever spells the sender.
popup = nil
fire("CHAT_MSG_ADDON", "SafePsg", "R|" .. idOf["Westfall"] .. "|0.5|0.5|Mine", "GUILD", "Me Realm")
fire("CHAT_MSG_ADDON", "SafePsg", "R|" .. idOf["Westfall"] .. "|0.5|0.5|Mine", "GUILD", "Me-Realm")
check("own messages ignored", popup == nil, popup and popup.b)

-- Received timetable observation is stored; unknown keys are rejected.
fire("CHAT_MSG_ADDON", "SafePsg", "S|bootybay-ratchet>b|999900|150", "GUILD", "Friend-Realm")
fire("CHAT_MSG_ADDON", "SafePsg", "S|madeup>b|999900|150", "GUILD", "Friend-Realm")
check("shared timetable stored", SafePassageDB.schedules["bootybay-ratchet>b"] ~= nil)
check("unknown transport rejected", SafePassageDB.schedules["madeup>b"] == nil)

-- Shared trail cells are taken in; a bad spot is marked.
fire("CHAT_MSG_ADDON", "SafePsg", "W|1|10:20,11:20,12:20", "GUILD", "Friend-Realm")
check("shared trail cells stored", SafePassageDB.trails.cells[1] and SafePassageDB.trails.cells[1]["11:20"] == 1)
SlashCmdList.SAFEPASSAGE("bad")
local bc = 0
for _ in pairs(SafePassageDB.trails.bad[1] or {}) do bc = bc + 1 end
check("/sp bad marks a cell", bc == 1, bc)

-- Settings panel, minimap button and dev log.
check("settings category registered", registered.category and registered.category.name == "SafePassage")
local nset, nbtn, danger = 0, 0
for _, r in ipairs(registered) do
  if r.var then nset = nset + 1; if r.key == "dangerWeight" then danger = r end end
  if r.label then nbtn = nbtn + 1 end
end
check("settings: 10 options incl. steps window, Hearthstone, teleports and developer echo", nset == 10, nset)
check("Hearthstone is off by default", SafePassageDB.options.useHearth == false)
check("settings: 5 action buttons", nbtn == 5, nbtn)
danger:SetValue(2.5)
check("changing a setting updates the option", SafePassageDB.options.dangerWeight == 2.5)
check("minimap button exists", _G.SafePassageMinimapButton ~= nil)
for _, l in ipairs(SafePassageDB.devlog) do if l:find("ERROR") then io.write(l, "\n") end end
SafePassageMinimapButton.scripts.OnClick(SafePassageMinimapButton, "LeftButton")
check("left-click opens settings", opened == 77, opened)
SlashCmdList.SAFEPASSAGE("minimap")
check("/sp minimap hides the button", SafePassageDB.options.showMinimap == false and not SafePassageMinimapButton.shown)
SlashCmdList.SAFEPASSAGE("minimap")
check("dev build logs", ns.DEV == true and #SafePassageDB.devlog > 10, #(SafePassageDB.devlog or {}))
local joined = table.concat(SafePassageDB.devlog, "\n")
check("log has session start and init lines", joined:find("session start", 1, true) and joined:find("init: resolved", 1, true))
check("log records plans", joined:find("plan: to", 1, true) ~= nil)
local dotsLine = joined:match("draw: map %d+: (%d+) dots")
check("route drawn as dots", tonumber(dotsLine or 0) > 5, dotsLine)
check("log records option changes", joined:find("options: dangerWeight = 2.5", 1, true) ~= nil)

-- A route that starts with a teleport marks the cast where you stand instead of leaving your zone's map empty.
do
  local here = ns.Game.ToWorld(idOf["Duskwood"], 0.5, 0.5)
  local there = ns.Game.ToWorld(idOf["Duskwood"], 0.6, 0.5)
  ns.UI.SetLine({ total = 30, legs = {
    { kind = "teleport", spell = "Teleport: Moonglade", from = here, to = there, seconds = 20 },
  } }, "test")
  local line = SafePassageDB.devlog[#SafePassageDB.devlog] or ""
  check("teleport start marked on the map", line:find("0 dots over 1 legs", 1, true) ~= nil, line)
end

-- Teleports: the mage's Teleport: Stormwind is offered (landing in Eastern Kingdoms, map 0).
local tps = ns.Game.Teleports()
local names = {}
for _, t in ipairs(tps) do names[#names + 1] = t.name end
check("known, reagent-ready teleport offered", #tps == 1 and tps[1].name == "Teleport: Stormwind", table.concat(names, ", "))
C_Item.GetItemCount = function(id) if id == 6948 then return 1 end return 0 end
check("not castable (no rune), no teleport", #ns.Game.Teleports() == 0)
-- An engineering transporter in the bags is offered only when the character can use it.
do
  local savedTeleports, savedCount, savedUsable = ns.Teleports, C_Item.GetItemCount, C_Item.IsUsableItem
  ns.Teleports = { { item = 18984, cast = 10000, to = { map = 1, x = 7000, y = -2000 } } }
  C_Item.GetItemCount = function(id) if id == 18984 then return 1 end return 0 end
  C_Item.GetItemCooldown = C_Item.GetItemCooldown or function() return 0, 0 end
  C_Item.IsUsableItem = function() return false end
  check("transporter without the skill not offered", #ns.Game.Teleports() == 0)
  C_Item.IsUsableItem = function() return true end
  check("transporter offered when usable", #ns.Game.Teleports() == 1)
  ns.Teleports, C_Item.GetItemCount, C_Item.IsUsableItem = savedTeleports, savedCount, savedUsable
end
-- Astral Recall goes to the bind point, found by its name when SafePassage never saw the bind, and says where.
do
  local saved, savedHearth = ns.Teleports, SafePassageCharDB.hearth
  ns.Teleports = { { spell = 556, bind = true, cast = 10000 } }
  SafePassageCharDB.hearth = nil
  _G.GetBindLocation = function() return "Darkshire" end
  ns.Game.ClearBindGuess()
  local savedName, savedKnown = C_Spell.GetSpellName, C_SpellBook.IsSpellKnown
  C_Spell.GetSpellName = function() return "Astral Recall" end
  C_SpellBook.IsSpellKnown = function(id) return id == 556 end
  C_Item.GetItemCount = function(id) if id == 17031 then return 1 end return 0 end
  local tp = ns.Game.Teleports()[1]
  check("Astral Recall offered to the inn by name", tp and tp.name == "Astral Recall to Darkshire", tp and tp.name)
  check("bind shown as approximate", ns.Game.BindText() == "Darkshire (approximate place)", ns.Game.BindText())
  C_Spell.GetSpellName, C_SpellBook.IsSpellKnown = savedName, savedKnown
  ns.Teleports, SafePassageCharDB.hearth = saved, savedHearth
end
SafePassageDB.options.useTeleports = false
SlashCmdList.SAFEPASSAGE("teleports")
check("/sp teleports toggles", SafePassageDB.options.useTeleports == true)

-- Alt-click on the world map routes there and sets the pin.
check("map click handler registered", canvasHandler ~= nil)
check("map button exists", _G.SafePassageMapButton ~= nil)
alt = true
local consumed = canvasHandler(nil, "LeftButton", 0.4, 0.6)
alt = false
check("alt-click is consumed", consumed == true)
check("alt-click sets the pin", waypoint and waypoint.uiMapID == idOf["Duskwood"] and math.abs(waypoint.position.x - 0.4) < 1e-9)
check("plain click is left alone", canvasHandler(nil, "LeftButton", 0.1, 0.1) == false)

-- Ticker runs without error; slash commands run without error.
for _ = 1, 16 do __tick() end
for _, cmd in ipairs({ "", "hostile", "hostile", "danger 2", "mount", "boats", "status", "bind", "trails", "sharetrails", "sharetrails", "options", "log", "log 5", "log echo", "log echo", "clear", "nonsense" }) do
  local ok, err = pcall(SlashCmdList.SAFEPASSAGE, cmd)
  check("slash /sp " .. cmd, ok, err)
end
print = function(...) io.write(table.concat({ ... }, " "), "\n") end
print(("lines drawn on map: %d; chat lines printed: %d"):format(drawn, #printed))
print(failures == 0 and "smoke test passed" or (failures .. " smoke failures"))
os.exit(failures == 0 and 0 or 1)
