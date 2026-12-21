-- SafePassage: minimap button (and the addon-list "compartment" entry where the client has one).
-- Left-click: settings. Right-click: route to your map pin. Shift-click: clear the route. Drag to move it.
local _, ns = ...

local ICON = "Interface\\AddOns\\SafePassage\\media\\Icon"
local button

local function log(...) if ns.Log then ns.Log(...) end end

local function place()
  local angle = math.rad(SafePassageDB.options.minimapAngle or 210)
  local r = (Minimap:GetWidth() / 2) + 10
  button:ClearAllPoints()
  button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

local function onClick(_, mouse)
  if IsShiftKeyDown() then
    SlashCmdList.SAFEPASSAGE("clear")
  elseif mouse == "RightButton" then
    SlashCmdList.SAFEPASSAGE("")
  else
    ns.OpenOptions()
  end
end

local function tooltip(owner)
  GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
  GameTooltip:AddLine("SafePassage")
  GameTooltip:AddLine("Left-click: settings", 1, 1, 1)
  GameTooltip:AddLine("Right-click: route to your map pin", 1, 1, 1)
  GameTooltip:AddLine("Shift-click: clear the route", 1, 1, 1)
  GameTooltip:AddLine("On the world map, Alt-click a spot to route there.", 0.7, 0.7, 0.7)
  GameTooltip:Show()
end

function ns.InitMinimapButton()
  if button or not Minimap then return end
  button = CreateFrame("Button", "SafePassageMinimapButton", Minimap)
  button:SetSize(31, 31)
  button:SetFrameStrata("MEDIUM")
  button:SetFrameLevel(8)
  button:RegisterForClicks("AnyUp")
  button:RegisterForDrag("LeftButton")
  button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  local icon = button:CreateTexture(nil, "BACKGROUND")
  icon:SetTexture(ICON)
  icon:SetSize(20, 20)
  icon:SetPoint("CENTER", 0, 1)
  local border = button:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")

  button:SetScript("OnClick", onClick)
  button:SetScript("OnEnter", tooltip)
  button:SetScript("OnLeave", function() GameTooltip:Hide() end)
  button:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local cx, cy = GetCursorPosition()
      local scale = Minimap:GetEffectiveScale()
      SafePassageDB.options.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
      place()
    end)
  end)
  button:SetScript("OnDragStop", function(self)
    self:SetScript("OnUpdate", nil)
    log("minimap", "moved to %.0f degrees", SafePassageDB.options.minimapAngle or 0)
  end)
  place()
  ns.UpdateMinimapButton()
  log("minimap", "button created")
end

function ns.UpdateMinimapButton()
  if not button then return end
  if SafePassageDB.options.showMinimap == false then button:Hide() else button:Show() end
end

-- Addon compartment (the addon list button by the minimap), named in the TOC.
function SafePassage_OnAddonCompartmentClick(_, mouse)
  onClick(nil, mouse)
end
function SafePassage_OnAddonCompartmentEnter(_, owner)
  tooltip(owner)
end
function SafePassage_OnAddonCompartmentLeave()
  GameTooltip:Hide()
end
