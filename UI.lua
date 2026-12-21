-- SafePassage: world map route lines, the route panel and the shared-route prompt.
local _, ns = ...

local UI = {}
ns.UI = UI

local COLORS = {
  walk     = { 1.00, 0.82, 0.00 },
  danger   = { 1.00, 0.30, 0.20 },
  flight   = { 0.35, 0.65, 1.00 },
  boat     = { 0.90, 0.95, 1.00 },
  zeppelin = { 0.90, 0.95, 1.00 },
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

function UI.RedrawMap()
  if not overlay then return end
  for _, d in ipairs(dots) do d:Hide() end
  if not route or not WorldMapFrame:IsShown() then return end
  raiseOverlay()
  local mapID = WorldMapFrame:GetMapID()
  local w, h = overlay:GetWidth(), overlay:GetHeight()
  local scale = (WorldMapFrame.GetCanvasScale and WorldMapFrame:GetCanvasScale()) or 1
  if scale <= 0 then scale = 1 end
  local size, gap = DOT_SIZE / scale, DOT_GAP / scale
  local n, legsDrawn = 0, 0
  for _, leg in ipairs(route.legs) do
    if leg.kind ~= "hearth" and leg.from.c == leg.to.c and n < MAX_DOTS then
      local color = COLORS[leg.kind] or COLORS.walk
      if leg.kind == "walk" and leg.warnings and #leg.warnings > 0 then color = COLORS.danger end
      -- A walk with a terrain path is dotted along it; anything else along a straight line.
      local pts = leg.points or { leg.from, leg.to }
      local px, py, carry = nil, nil, gap
      local drew = false
      for i = 1, #pts do
        local mx, my = ns.Game.ToMap(pts[i], mapID)
        local x, y = mx and mx * w, my and my * h
        if x and px then
          local dx, dy = x - px, y - py
          local len = math.sqrt(dx * dx + dy * dy)
          local t = gap - carry
          while t <= len and n < MAX_DOTS do
            local f = len > 0 and t / len or 0
            local cx, cy = px + dx * f, py + dy * f
            if cx >= -size and cy >= -size and cx <= w + size and cy <= h + size then
              n = n + 1
              local d = getDot(n)
              d:SetSize(size, size)
              d:SetVertexColor(color[1], color[2], color[3], 0.95)
              d:ClearAllPoints()
              d:SetPoint("CENTER", overlay, "TOPLEFT", cx, -cy)
              drew = true
            end
            t = t + gap
          end
          carry = len - (t - gap)
        end
        if x then px, py = x, y end
      end
      if drew then legsDrawn = legsDrawn + 1 end
    end
  end
  if ns.Log then
    ns.Log("draw", "map %s: %d dots over %d legs (overlay %.0fx%.0f, scale %.2f, level %d)",
      tostring(mapID), n, legsDrawn, w, h, scale, overlay:GetFrameLevel())
  end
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

function UI.ShowRoute(r, destName, err)
  route = r
  if not panel then buildPanel() end
  local rows = panel.rows
  for _, fs in ipairs(rows) do fs:SetText(""); fs:Hide() end

  if not r then
    panel.title:SetText("SafePassage")
    rows[1]:SetText(err or "No route."); rows[1]:Show()
    rows[1]:SetPoint("TOPLEFT", 10, -28)
    panel:SetHeight(84)
    panel:Show()
    UI.RedrawMap()
    return
  end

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
  panel:Show()
  UI.RedrawMap()
end

function UI.Hide()
  route = nil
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
