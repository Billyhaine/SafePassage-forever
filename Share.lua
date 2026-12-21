-- SafePassage: sharing with other players who have the addon, over hidden addon messages.
--   R|uiMapID|x|y|label     a destination. The receiver plans it with their OWN flight paths,
--                           faction and level, so the route suits them.
--   S|dirKey|time|ride      a boat/zeppelin/tram departure someone observed, which improves
--                           everyone's waiting-time predictions.
-- Midnight's rules block addon messages inside instances, so nothing is sent there.
local _, ns = ...

local Share = {}
ns.Share = Share

local PREFIX = "SafePsg"
local MAX_LABEL = 40

local function sanitize(s)
  s = tostring(s or ""):gsub("[|\n\r]", ""):sub(1, MAX_LABEL)
  return s
end

local function canSend()
  local inInstance = IsInInstance()
  return not inInstance
end

local function send(msg, channel, target)
  if not canSend() then return false, "Sharing is disabled inside instances." end
  local result = C_ChatInfo.SendAddonMessage(PREFIX, msg, channel, target)
  if ns.Log then ns.Log("share", "sent %s on %s: %s -> %s", msg:sub(1, 1), channel, msg:sub(1, 60), tostring(result)) end
  -- 12.x returns an Enum.SendAddonMessageResult; 0 is Success. Older clients return a boolean.
  if result == false or (type(result) == "number" and result ~= 0) then
    return false, "The message could not be sent (" .. tostring(result) .. ")."
  end
  return true
end

function Share.Init()
  C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
end

-- channel: "PARTY", "RAID", "GUILD" or "WHISPER" (with target).
function Share.SendDestination(dest, channel, target)
  if not dest or not dest.uiMapID then return false, "No destination set." end
  local msg = ("R|%d|%.4f|%.4f|%s"):format(dest.uiMapID, dest.mx, dest.my, sanitize(dest.name))
  return send(msg, channel, target)
end

-- Called when this client records a new departure: pass it on to group and guild.
function Share.BroadcastObservation(dirKey, t, ride)
  if not SafePassageDB.options.shareSchedules then return end
  local msg = ("S|%s|%d|%d"):format(sanitize(dirKey), t, math.floor((ride or 0) + 0.5))
  if IsInGroup() then send(msg, IsInRaid() and "RAID" or "PARTY") end
  if IsInGuild() then send(msg, "GUILD") end
end

-- Called every few seconds: send any newly walked or marked-bad trail cells to group and guild.
function Share.FlushTrails()
  if not ns.trails or not SafePassageDB.options.shareTrails then
    if ns.trails then ns.trails.pending = {} end
    return
  end
  local msgs = ns.trails:TakeMessages()
  for i, msg in ipairs(msgs) do
    if i > 4 then break end   -- keep well under the addon message rate limit
    if IsInGroup() then send(msg, IsInRaid() and "RAID" or "PARTY") end
    if IsInGuild() then send(msg, "GUILD") end
  end
end

-- Our own messages come back to us on GUILD. Forever's sender names can differ in form from UnitName (a space or
-- the realm in place of the hyphen), so compare letters only, with and without the realm.
local function squash(s) return (tostring(s or ""):gsub("[%s%-']", ""):lower()) end
local function isSelf(sender)
  local name, realm = ns.safe(UnitName("player")), ns.safe(GetRealmName and GetRealmName())
  if not name then return false end
  local who = squash(sender)
  return who == squash(name) or (realm and who == squash(name .. realm)) or squash(Ambiguate(sender, "short")) == squash(name)
end

function Share.OnAddonMessage(prefix, text, channel, sender)
  if prefix ~= PREFIX then return end
  text, sender = ns.safe(text), ns.safe(sender)
  if not text or not sender or isSelf(sender) then return end
  if ns.Log then ns.Log("share", "received %s from %s on %s: %s", text:sub(1, 1), tostring(sender), tostring(channel), text:sub(1, 60)) end

  local first = text:sub(1, 2)
  if first == "W|" or first == "B|" then
    if ns.trails and SafePassageDB.options.shareTrails then
      local n = ns.trails:Receive(text)
      if n and n > 0 then ns.trailsVersion = (ns.trailsVersion or 0) + 1 end
    end
    return
  end
  local kind, a, b, c, d = strsplit("|", text)
  if kind == "R" then
    local mapID, x, y = tonumber(a), tonumber(b), tonumber(c)
    if not mapID or not x or not y or x < 0 or x > 1 or y < 0 or y > 1 then return end
    local info = C_Map.GetMapInfo(mapID)
    if not info then return end
    ns.UI.OfferSharedRoute(Ambiguate(sender, "short"), mapID, x, y, sanitize(d ~= "" and d or info.name))
  elseif kind == "S" then
    local t, ride = tonumber(b), tonumber(c)
    local now = GetServerTime()
    -- Accept only plausible, recent observations for transports we know about.
    if not a or not t or math.abs(now - t) > 6 * 3600 then return end
    local key = a:match("^(.-)>[ab]$")
    local known = false
    for _, tr in ipairs(ns.Game.transports) do if tr.key == key then known = true break end end
    if known then ns.schedule:AddDeparture(a, t, ride) end
  end
end

return Share
