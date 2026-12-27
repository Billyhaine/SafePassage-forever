-- SafePassage: settings panel under the game's Options > AddOns, built with the Settings API.
-- Every setting here is also available as a /sp command.
local _, ns = ...

local function log(...) if ns.Log then ns.Log(...) end end

local OPTIONS = {
  { key = "avoidHostile", type = "bool", name = "Avoid hostile towns and cities",
    tip = "Routes never pass through the other faction's guarded towns or capitals. Off: they may, and are marked as dangerous." },
  { key = "dangerWeight", type = "number", name = "Danger avoidance", min = 0, max = 3, step = 0.5,
    tip = "How strongly walks avoid zones above your level and enemy territory. 0 ignores danger, 3 avoids it hard." },
  { key = "useHearth", type = "bool", name = "Use Hearthstone",
    tip = "Let routes start with your Hearthstone when it's off cooldown and saves time. Off by default." },
  { key = "useTeleports", type = "bool", name = "Use class teleports and items",
    tip = "Mage teleports (with a Rune of Teleportation), Teleport: Moonglade, Astral Recall, engineering transporters and the Scroll of Liminal Passage, when ready." },
  { key = "mount", type = "bool", name = "Assume a mount from level 40",
    tip = "Walking times use mounted speed once you reach level 40." },
  { key = "shareSchedules", type = "bool", name = "Share boat timetables",
    tip = "Send the boat, zeppelin and tram departures you see to your group and guild, and use theirs." },
  { key = "shareTrails", type = "bool", name = "Share trails",
    tip = "Send the ground you walk and spots you mark as bad to your group and guild, and use theirs." },
  { key = "showMinimap", type = "bool", name = "Show minimap button" },
  { key = "showPanel", type = "bool", name = "Show route steps window",
    tip = "A window listing each leg of the route and its time. The route is drawn on the map either way." },
}
local DEV_OPTIONS = {
  { key = "logEcho", type = "bool", name = "Developer: echo the log to chat",
    tip = "Development copies only. Every log line is also printed to chat." },
}

local BUTTONS = {
  { label = "Route to map pin", text = "Route", run = function() SlashCmdList.SAFEPASSAGE("") end },
  { label = "Clear the route", text = "Clear", run = function() SlashCmdList.SAFEPASSAGE("clear") end },
  { label = "Set hearthstone location to here", text = "Set", run = function() SlashCmdList.SAFEPASSAGE("bind") end },
  { label = "Mark this spot as bad to walk", text = "Mark", run = function() SlashCmdList.SAFEPASSAGE("bad") end },
  { label = "Print status to chat", text = "Status", run = function() SlashCmdList.SAFEPASSAGE("status") end },
}

local category

local function onChanged(key, value)
  log("options", "%s = %s", key, tostring(value))
  if key == "showMinimap" and ns.UpdateMinimapButton then ns.UpdateMinimapButton() end
  if key == "showPanel" and ns.UI and ns.UI.UpdatePanel then ns.UI.UpdatePanel() end
  if key ~= "showMinimap" and key ~= "showPanel" and key ~= "logEcho" and key ~= "shareSchedules" and key ~= "shareTrails" and ns.Plan then
    ns.Plan()
  end
end

local function addOption(o)
  local opts = SafePassageDB.options
  local variable = "SafePassage_" .. o.key
  local varType = o.type == "bool" and Settings.VarType.Boolean or Settings.VarType.Number
  local default = opts[o.key]
  local setting = Settings.RegisterAddOnSetting(category, variable, o.key, opts, varType, o.name, default)
  if o.type == "bool" then
    Settings.CreateCheckbox(category, setting, o.tip)
  else
    local so = Settings.CreateSliderOptions(o.min, o.max, o.step)
    if MinimalSliderWithSteppersMixin and so.SetLabelFormatter then
      so:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, function(v) return ("%.1f"):format(v) end)
    end
    Settings.CreateSlider(category, setting, so, o.tip)
  end
  local cb = function(_, value) onChanged(o.key, value) end
  if setting.SetValueChangedCallback then
    setting:SetValueChangedCallback(cb)
  elseif Settings.SetOnValueChangedCallback then
    Settings.SetOnValueChangedCallback(variable, cb)
  end
end

function ns.InitOptions()
  if not (Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterAddOnSetting) then
    log("options", "Settings API not available; panel not created")
    return
  end
  local ok, err = pcall(function()
    local layout
    category, layout = Settings.RegisterVerticalLayoutCategory("SafePassage")
    for _, o in ipairs(OPTIONS) do addOption(o) end
    if ns.DEV then for _, o in ipairs(DEV_OPTIONS) do addOption(o) end end
    if CreateSettingsButtonInitializer and layout and layout.AddInitializer then
      if CreateSettingsListSectionHeaderInitializer then
        layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("Actions"))
      end
      for _, b in ipairs(BUTTONS) do
        layout:AddInitializer(CreateSettingsButtonInitializer(b.label, b.text, b.run, nil, true))
      end
    end
    Settings.RegisterAddOnCategory(category)
  end)
  log("options", ok and "settings panel created" or ("settings panel failed: " .. tostring(err)))
end

function ns.OpenOptions()
  if category and Settings and Settings.OpenToCategory then
    Settings.OpenToCategory(category:GetID())
    log("options", "opened")
  else
    ns.Print("The settings panel isn't available; use /sp for the commands.")
  end
end
