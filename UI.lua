-- SafePassage: world map route lines, the route panel and the shared-route prompt.
local _, ns = ...

local UI = {}
ns.UI = UI

local COLORS = {
  walk     = { 1.00, 0.82, 0.00 },
  danger   = { 1.00, 0.30, 0.20 },
  flight   = { 0.35, 0.65, 1.00 },
  boat     = { 0.95, 0.97, 1.00 },
  zeppelin = { 0.95, 0.97, 1.00 },
  tram     = { 0.70, 0.70, 0.70 },
}
local VERB = { walk = "Walk", flight = "Fly", boat = "Take the boat", zeppelin = "Take the zeppelin", tram = "Ride the tram", hearth = "Use your Hearthstone" }

local function fmtTime(s)
  s = math.floor(s + 0.5)
  if s >= 60 then return ("%dm %02ds"):format(math.floor(s / 60), s % 60) end
  return s .. "s"
end
UI.fmtTime = fmtTime

---------------------------------------------------------------------------------------------
-- World map overlay
---------------------------------------------------------------------------------------------
local overlay, dots, route = nil, {}, nil
local DOT = "Interface\\AddOns\\SafePassage\\media\\Dot"
local DOT_SIZE = 7          -- on-screen pixels
local DOT_GAP = 13          -- on-screen pixels between dot centres
local MAX_DOTS = 800

local function getDot(i)
  local d = dots[i]
  if not d then
    d = overlay:CreateTexture(nil, "OVERLAY")
    d:SetTexture(DOT)
    dots[i] = d
  end
  d:Show()
  return d
end

-- Keep the route layer above every other layer the map draws (tiles, overlays, pins).
local function raiseOverlay()
  local canvas = overlay:GetParent()
  local top = canvas:GetFrameLevel()
  for _, child in ipairs({ canvas:GetChildren() }) do
    if child ~= overlay then
      local lvl = child:GetFrameLevel()
      if lvl > top then top = lvl end
    end
  end
  if overlay:GetFrameLevel() <= top then overlay:SetFrameLevel(math.min(top + 5, 9000)) end
end

-- Territory colours for walking dots: your faction's or neutral ground, contested, or enemy.
local TERRITORY = {
  friendly  = { 0.30, 0.90, 0.35 },
  contested = { 1.00, 0.82, 0.00 },
  hostile   = { 1.00, 0.25, 0.20 },
}
local TRANSPORT = { boat = true, zeppelin = true, tram = true }
local zoneCache = {}

local function territory(c, x, y)
  local key = c .. ":" .. math.floor(x / 64) .. ":" .. math.floor(y / 64)
  local t = zoneCache[key]
  if t then return t end
  local mine = UnitFactionGroup("player") == "Horde" and "H" or "A"
  t = "contested"
  for _, town in ipairs(ns.Game.towns) do
    if town.c == c and town.faction ~= mine and ns.Router.dist(town, { x = x, y = y }) <= town.r then
      t = "hostile"
      break
    end
  end
  if t ~= "hostile" then
    local zone = ns.Game.ZoneAt(c, x, y)
    local info = zone and ns.Data.zones[zone]
    if info then
      if info.faction == mine or info.faction == "N" then t = "friendly"
      elseif info.faction == "C" then t = "contested"
      else t = "hostile" end
    end
  end
  zoneCache[key] = t
  return t
end

-- Map-space points for a leg on the map being shown, each with its world point (for colouring) where known.
local function legPoints(leg, mapID, w, h)
  local out = {}
  if TRANSPORT[leg.kind] then
    -- A sea or air crossing: a gentle arc between the docks, drawn whenever both ends are on this map
    -- (both continents on the world map), like the loading screens.
    local x1, y1 = ns.Game.ToMap(leg.from, mapID)
    local x2, y2 = ns.Game.ToMap(leg.to, mapID)
    if not (x1 and x2) then return out end
    x1, y1, x2, y2 = x1 * w, y1 * h, x2 * w, y2 * h
    local mx, my = (x1 + x2) / 2, (y1 + y2) / 2
    local dx, dy = x2 - x1, y2 - y1
    local bend = 0.18
    local cx, cy = mx - dy * bend, my + dx * bend
    for i = 0, 24 do
      local t = i / 24
      local a, b, c = (1 - t) ^ 2, 2 * (1 - t) * t, t * t
      out[#out + 1] = { a * x1 + b * cx + c * x2, a * y1 + b * cy + c * y2 }
    end
    return out
  end
  if leg.from.c ~= leg.to.c then return out end
  local pts = leg.points or { leg.from, leg.to }
  for i, p in ipairs(pts) do
    local x, y = ns.Game.ToMap(p, mapID)
    if x then out[#out + 1] = { x * w, y * h, p } end
  end
  return out
end

-- A route that starts with a teleport or the Hearthstone has nothing to walk where you stand; mark the cast there
-- instead: the spell's icon in a gold ring, and a label in outlined white text on a dark strip.
local HEARTH_ICON = 134414
local DEFAULT_ICON = 136235
local cast
local function castMarker()
  if cast then return cast end
  cast = CreateFrame("Frame", nil, overlay)
  cast.icon = cast:CreateTexture(nil, "ARTWORK")
  cast.icon:SetAllPoints()
  cast.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  cast.mask = cast:CreateMaskTexture()
  cast.mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
  cast.mask:SetAllPoints(cast.icon)
  cast.icon:AddMaskTexture(cast.mask)
  cast.ring = cast:CreateTexture(nil, "BORDER")           -- a gold disc just larger than the icon
  cast.ring:SetTexture(DOT)
  cast.ring:SetVertexColor(1.0, 0.82, 0.2, 1)
  cast.bg = cast:CreateTexture(nil, "BACKGROUND")
  cast.bg:SetColorTexture(0, 0, 0, 0.7)
  cast.text = cast:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  cast.text:SetTextColor(1, 1, 1)
  local font, size = cast.text:GetFont()
  if font then cast.text:SetFont(font, size or 12, "OUTLINE") end
  return cast
end

local function markCast(leg, mapID, w, h, scale)
  local x, y = ns.Game.ToMap(leg.from, mapID)
  if not x then return false end
  local cx, cy = x * w, y * h
  if cx < 0 or cy < 0 or cx > w or cy > h then return false end
  local m = castMarker()
  local s = 26 / scale                              -- about 26 pixels on screen at any zoom
  m:SetSize(s, s)
  m:ClearAllPoints()
  m:SetPoint("CENTER", overlay, "TOPLEFT", cx, -cy)
  m.icon:SetTexture(leg.icon or (leg.kind == "hearth" and HEARTH_ICON) or DEFAULT_ICON)
  m.ring:ClearAllPoints()
  m.ring:SetPoint("CENTER", m, "CENTER")
  m.ring:SetSize(s * 1.3, s * 1.3)
  m.text:SetScale(1 / scale)
  m.text:SetText(leg.kind == "hearth" and "Use your Hearthstone" or ("Cast " .. (leg.spell or "teleport")))
  m.text:ClearAllPoints()
  m.text:SetPoint("LEFT", m, "RIGHT", 8, 0)
  m.bg:ClearAllPoints()
  m.bg:SetPoint("TOPLEFT", m.text, "TOPLEFT", -5, 3)
  m.bg:SetPoint("BOTTOMRIGHT", m.text, "BOTTOMRIGHT", 5, -3)
  m:Show()
  return true
end

local function redraw()
  if not overlay then return end
  for _, d in ipairs(dots) do d:Hide() end
  if cast then cast:Hide() end
  if not route or not WorldMapFrame:IsShown() then return end
  raiseOverlay()
  local mapID = WorldMapFrame:GetMapID()
  local w, h = overlay:GetWidth(), overlay:GetHeight()
  local scale = (WorldMapFrame.GetCanvasScale and WorldMapFrame:GetCanvasScale()) or 1
  if scale <= 0 then scale = 1 end
  local size, gap = DOT_SIZE / scale, DOT_GAP / scale
  local n, legsDrawn = 0, 0
  for i, leg in ipairs(route.legs) do
    if (leg.kind == "hearth" or leg.kind == "teleport") and i == 1 then
      if markCast(leg, mapID, w, h, scale) then legsDrawn = legsDrawn + 1 end
    elseif leg.kind ~= "hearth" and leg.kind ~= "teleport" and n < MAX_DOTS then
      local pts = legPoints(leg, mapID, w, h)
      local fixed = COLORS[leg.kind] or COLORS.walk
      local carry, drew = gap, false
      for i = 2, #pts do
        local a, b = pts[i - 1], pts[i]
        local dx, dy = b[1] - a[1], b[2] - a[2]
        local len = math.sqrt(dx * dx + dy * dy)
        local t = gap - carry
        while t <= len and n < MAX_DOTS do
          local f = len > 0 and t / len or 0
          local cx, cy = a[1] + dx * f, a[2] + dy * f
          if cx >= -size and cy >= -size and cx <= w + size and cy <= h + size then
            local color = fixed
            if leg.kind == "walk" and a[3] and b[3] then
              local wx = a[3].x + (b[3].x - a[3].x) * f
              local wy = a[3].y + (b[3].y - a[3].y) * f
              color = TERRITORY[territory(a[3].c or leg.from.c, wx, wy)]
            end
            n = n + 1
            local d = getDot(n)
            local s = TRANSPORT[leg.kind] and size * 0.8 or size
            d:SetSize(s, s)
            d:SetVertexColor(color[1], color[2], color[3], 0.95)
            d:ClearAllPoints()
            d:SetPoint("CENTER", overlay, "TOPLEFT", cx, -cy)
            drew = true
          end
          t = t + gap
        end
        carry = len - (t - gap)
      end
      if drew then legsDrawn = legsDrawn + 1 end
    end
  end
  if ns.Log then
    ns.Log("draw", "map %s: %d dots over %d legs (overlay %.0fx%.0f, scale %.2f, level %d)",
      tostring(mapID), n, legsDrawn, w, h, scale, overlay:GetFrameLevel())
  end
end

-- Several hooks fire for one map change; draw once per frame.
local redrawQueued = false
function UI.RedrawMap()
  if redrawQueued then return end
  redrawQueued = true
  C_Timer.After(0, function()
    redrawQueued = false
    redraw()
  end)
end

-- Routing from the map: Alt-click anywhere routes there; the SafePassage button on the map routes to
-- your map pin, or clears the route when one is shown.
local function mapClick(mapID, x, y)
  if not mapID or not x then return end
  if ns.Log then ns.Log("map", "alt-click on map %d at %.3f, %.3f", mapID, x, y) end
  ns.RouteToMapPoint(mapID, x, y, nil, true)
end

local function initMapRouting()
  if WorldMapFrame.AddCanvasClickHandler then
    WorldMapFrame:AddCanvasClickHandler(function(_, mouse, cx, cy)
      if mouse == "LeftButton" and IsAltKeyDown() then
        mapClick(WorldMapFrame:GetMapID(), cx, cy)
        return true
      end
      return false
    end)
  elseif WorldMapFrame.ScrollContainer then
    WorldMapFrame.ScrollContainer:HookScript("OnMouseUp", function(_, mouse)
      if mouse == "LeftButton" and IsAltKeyDown() then
        local x, y = WorldMapFrame:GetNormalizedCursorPosition()
        mapClick(WorldMapFrame:GetMapID(), x, y)
      end
    end)
  end

  local parent = WorldMapFrame.ScrollContainer or WorldMapFrame
  local b = CreateFrame("Button", "SafePassageMapButton", parent)
  b:SetSize(30, 30)
  b:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -8, -8)
  b:SetFrameStrata("HIGH")
  local icon = b:CreateTexture(nil, "ARTWORK")
  icon:SetTexture("Interface\\AddOns\\SafePassage\\media\\Icon")
  icon:SetAllPoints()
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  b:RegisterForClicks("AnyUp")
  b:SetScript("OnClick", function()
    if route then
      SlashCmdList.SAFEPASSAGE("clear")
    elseif C_Map.HasUserWaypoint() then
      SlashCmdList.SAFEPASSAGE("")
    else
      ns.Print("Alt-click a spot on the map to route there.")
    end
  end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("SafePassage")
    GameTooltip:AddLine(route and "Click: clear the route" or "Click: route to your map pin", 1, 1, 1)
    GameTooltip:AddLine("Alt-click the map: route to that spot", 1, 1, 1)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

function UI.InitMap()
  initMapRouting()
  local canvas = WorldMapFrame:GetCanvas()
  overlay = CreateFrame("Frame", nil, canvas)
  overlay:SetAllPoints(canvas)
  overlay:SetFrameLevel(canvas:GetFrameLevel() + 50)
  hooksecurefunc(WorldMapFrame, "OnMapChanged", UI.RedrawMap)
  if WorldMapFrame.OnCanvasScaleChanged then
    hooksecurefunc(WorldMapFrame, "OnCanvasScaleChanged", function() C_Timer.After(0, UI.RedrawMap) end)
  end
  WorldMapFrame:HookScript("OnShow", UI.RedrawMap)
  if WorldMapFrame.ScrollContainer then
    hooksecurefunc(WorldMapFrame.ScrollContainer, "SetZoomTarget", function() C_Timer.After(0, UI.RedrawMap) end)
  end
end

---------------------------------------------------------------------------------------------
-- Route panel
---------------------------------------------------------------------------------------------
local panel
local MAX_ROWS = 14

local function buildPanel()
  panel = CreateFrame("Frame", "SafePassagePanel", UIParent, "BackdropTemplate")
  panel:SetSize(380, 80)
  panel:SetPoint("RIGHT", UIParent, "RIGHT", -80, 80)
  panel:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14,
    insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  panel:SetBackdropColor(0, 0, 0, 0.8)
  panel:SetMovable(true); panel:EnableMouse(true); panel:RegisterForDrag("LeftButton")
  panel:SetScript("OnDragStart", panel.StartMoving)
  panel:SetScript("OnDragStop", panel.StopMovingOrSizing)
  panel:SetClampedToScreen(true)

  panel.title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  panel.title:SetPoint("TOPLEFT", 10, -9)
  panel.title:SetPoint("RIGHT", -30, 0)
  panel.title:SetJustifyH("LEFT")

  local close = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)
  close:SetScript("OnClick", function() ns.ClearRoute() end)

  panel.rows = {}
  for i = 1, MAX_ROWS do
    local fs = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetJustifyH("LEFT"); fs:SetWordWrap(true); fs:SetWidth(356)
    panel.rows[i] = fs
  end

  local share = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  share:SetSize(80, 20); share:SetText("Share")
  share:SetPoint("BOTTOMRIGHT", -8, 8)
  share:SetScript("OnClick", function()
    local channel = IsInRaid() and "RAID" or IsInGroup() and "PARTY" or IsInGuild() and "GUILD"
    if channel then ns.ShareDestination(channel) else ns.Print("Join a group or guild to share, or use /sp share whisper Name.") end
  end)
  panel.share = share
end

---------------------------------------------------------------------------------------------
-- Minimap: the same dots around you, for the walks and crossings of the finished route
---------------------------------------------------------------------------------------------
-- Yards across the minimap at each zoom level, outdoors and indoors (the client's fixed scales).
local MM_OUTDOOR = { [0] = 466.67, 400, 333.33, 266.67, 200, 133.33 }
local MM_INDOOR = { [0] = 300, 240, 180, 120, 80, 50 }
local MM_STEP = 8               -- yards between the route's sample points
local MM_DOTS = 120
local mmSamples, mmDots, mmFrame, mmShown = {}, {}, nil, 0

-- The route as points every MM_STEP yards with their colour; flights are left off (their line isn't the path).
local function sampleRoute(r)
  local out = {}
  for _, leg in ipairs(r and r.legs or {}) do
    local pts
    if leg.kind == "walk" then
      pts = leg.points or { leg.from, leg.to }
    elseif TRANSPORT[leg.kind] then
      pts = { leg.from, leg.to }
    end
    if pts and leg.from.c == leg.to.c then
      local fixed = COLORS[leg.kind] or COLORS.walk
      local carry = 0
      for i = 2, #pts do
        local a, b = pts[i - 1], pts[i]
        local dx, dy = b.x - a.x, b.y - a.y
        local len = math.sqrt(dx * dx + dy * dy)
        local t = carry
        while t <= len do
          local x, y = a.x + dx * (len > 0 and t / len or 0), a.y + dy * (len > 0 and t / len or 0)
          local color = leg.kind == "walk" and TERRITORY[territory(leg.from.c, x, y)] or fixed
          out[#out + 1] = { c = leg.from.c, x = x, y = y, color = color }
          t = t + MM_STEP
        end
        carry = t - len
      end
    end
  end
  return out
end

local function mmDot(i)
  local d = mmDots[i]
  if not d then
    d = mmFrame:CreateTexture(nil, "OVERLAY")
    d:SetTexture(DOT)
    mmDots[i] = d
  end
  d:Show()
  return d
end

local function minimapRedraw()
  for _, d in ipairs(mmDots) do d:Hide() end
  mmShown = 0
  if #mmSamples == 0 or not Minimap:IsVisible() then return end
  local me = ns.Game.PlayerWorld()
  if not me then return end
  local zoom = Minimap:GetZoom() or 0
  local outdoors = tonumber(GetCVar("minimapZoom")) == zoom
  local across = (outdoors and MM_OUTDOOR or MM_INDOOR)[zoom] or 466.67
  local radius = across / 2
  local half = Minimap:GetWidth() / 2
  local px = half / radius
  local rotate = GetCVar("rotateMinimap") == "1"
  local facing = rotate and ns.safe(GetPlayerFacing()) or 0
  local cosf, sinf = math.cos(facing), math.sin(facing)
  local stride = math.max(1, math.floor(across / 28 / MM_STEP))   -- about 14 dots across the minimap
  local n = 0
  for i = 1, #mmSamples, stride do
    local p = mmSamples[i]
    if p.c == me.c then
      local east, north = me.y - p.y, p.x - me.x
      if east * east + north * north < (radius * 0.92) ^ 2 then
        if rotate then east, north = east * cosf + north * sinf, -east * sinf + north * cosf end
        n = n + 1
        if n > MM_DOTS then break end
        local d = mmDot(n)
        d:SetSize(5, 5)
        d:SetVertexColor(p.color[1], p.color[2], p.color[3], 0.95)
        d:ClearAllPoints()
        d:SetPoint("CENTER", Minimap, "CENTER", east * px, north * px)
        mmShown = n
      end
    end
  end
end

function UI.MinimapDots() return mmShown end

function UI.MinimapRoute(r)
  if not Minimap then return end
  if not mmFrame then
    mmFrame = CreateFrame("Frame", nil, Minimap)
    mmFrame:SetAllPoints()
    mmFrame:SetFrameLevel(Minimap:GetFrameLevel() + 5)
    local elapsed = 0
    mmFrame:SetScript("OnUpdate", function(_, dt)
      elapsed = elapsed + dt
      if elapsed < 0.1 then return end
      elapsed = 0
      ns.Guard("minimap", minimapRedraw)
    end)
  end
  mmSamples = sampleRoute(r)
  if #mmSamples == 0 then mmFrame:Hide() else mmFrame:Show() end
  minimapRedraw()
end

-- The map line is set apart from the panel: the panel shows each plan as soon as it's known, the line only a
-- finished one (every walk along the ground), and it stays up while a replan for the same pin is worked out.
local lineKey
function UI.SetLine(r, key)
  route, lineKey = r, key
  UI.RedrawMap()
  UI.MinimapRoute(r)
end
function UI.ClearLine()
  route, lineKey = nil, nil
  UI.RedrawMap()
  UI.MinimapRoute(nil)
end
function UI.LineKey() return lineKey end

-- The step-by-step window is optional (off by default): the route is still worked out and drawn without it,
-- and turning the option on shows the current route's steps.
local panelHasRoute = false
function UI.UpdatePanel()
  if not panel then return end
  local opts = SafePassageDB and SafePassageDB.options or {}
  if opts.showPanel and panelHasRoute then panel:Show() else panel:Hide() end
end

function UI.ShowRoute(r, destName, err)
  panelHasRoute = true
  if not panel then buildPanel() end
  local rows = panel.rows
  for _, fs in ipairs(rows) do fs:SetText(""); fs:Hide() end

  if not r then
    -- With the steps window off, say so in chat instead (once per destination and reason).
    local opts = SafePassageDB and SafePassageDB.options or {}
    local said = tostring(destName) .. "|" .. tostring(err)
    if not opts.showPanel and said ~= UI.lastNoRoute then
      UI.lastNoRoute = said
      ns.Print(("No route to %s: %s"):format(destName or "the pin", err or "none found"))
    end
    panel.title:SetText("SafePassage")
    rows[1]:SetText(err or "No route."); rows[1]:Show()
    rows[1]:SetPoint("TOPLEFT", 10, -28)
    panel:SetHeight(84)
    UI.UpdatePanel()
    UI.RedrawMap()
    return
  end

  UI.lastNoRoute = nil
  panel.title:SetText(("To %s - about %s"):format(destName or "destination", fmtTime(r.total)))
  local y, i = -28, 0
  for idx, leg in ipairs(r.legs) do
    if i >= MAX_ROWS then break end
    i = i + 1
    local text
    if leg.kind == "walk" then
      text = ("%d. Walk %d yd to %s (%s)"):format(idx, leg.yards or 0, leg.to.name, fmtTime(leg.seconds))
      if leg.warnings and #leg.warnings > 0 then
        text = text .. "\n|cffff5533   Danger: " .. table.concat(leg.warnings, ", ") .. "|r"
      end
    elseif leg.kind == "flight" then
      text = ("%d. Fly to %s (%s)"):format(idx, leg.to.name, fmtTime(leg.seconds))
    elseif leg.kind == "hearth" then
      text = ("%d. Use your Hearthstone (%s)"):format(idx, leg.to.name)
    elseif leg.kind == "teleport" then
      text = ("%d. Cast %s (%s)"):format(idx, leg.spell or "teleport", fmtTime(leg.seconds))
    else
      local waitText = leg.confident and ("next departure in %s"):format(fmtTime(leg.wait))
        or ("wait about %s (no timetable yet)"):format(fmtTime(leg.wait))
      text = ("%d. %s to %s: %s, ride %s"):format(idx, VERB[leg.kind] or leg.kind, leg.to.name, waitText, fmtTime(leg.ride))
    end
    local fs = rows[i]
    fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", 10, y)
    fs:SetText(text); fs:Show()
    y = y - fs:GetStringHeight() - 4
  end
  panel:SetHeight(-y + 36)
  UI.UpdatePanel()
  UI.RedrawMap()
end

function UI.Hide()
  panelHasRoute = false
  route, lineKey = nil, nil
  UI.MinimapRoute(nil)
  if panel then panel:Hide() end
  UI.RedrawMap()
end

---------------------------------------------------------------------------------------------
-- Shared route prompt
---------------------------------------------------------------------------------------------
StaticPopupDialogs["SAFEPASSAGE_SHARED_ROUTE"] = {
  text = "%s shared a destination with you:\n%s\n\nPlan a route there?",
  button1 = YES, button2 = NO,
  OnAccept = function(self, data) ns.RouteToMapPoint(data.mapID, data.x, data.y, data.label, true) end,
  timeout = 60, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

function UI.OfferSharedRoute(sender, mapID, x, y, label)
  if InCombatLockdown() then return end
  local dialog = StaticPopup_Show("SAFEPASSAGE_SHARED_ROUTE", sender, label)
  if dialog then dialog.data = { mapID = mapID, x = x, y = y, label = label } end
end

return UI
