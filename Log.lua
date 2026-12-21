-- SafePassage: developer log. Only active in development copies: the release packager turns the
-- @debug@ block below into a comment, so ns.DEV stays false and ns.Log does nothing in releases.
-- Lines are kept in SafePassageDB.devlog (written to disk on /reload or logout), and can be echoed to chat.
local _, ns = ...

ns.DEV = false
--@debug@
ns.DEV = true
--@end-debug@

local MAX_LINES = 3000
local early = {}

local function now()
  return (date and date("%H:%M:%S")) or "--:--:--"
end

function ns.Ms()
  return debugprofilestop and debugprofilestop() or 0
end

function ns.Log(tag, fmt, ...)
  if not ns.DEV then return end
  local ok, msg = pcall(string.format, fmt, ...)
  if not ok then msg = tostring(fmt) end
  local line = now() .. " " .. tostring(tag) .. ": " .. msg
  local db = SafePassageDB
  if db and db.devlog then
    local log = db.devlog
    log[#log + 1] = line
    if #log > MAX_LINES then
      local keep = {}
      for i = #log - MAX_LINES + 1, #log do keep[#keep + 1] = log[i] end
      db.devlog = keep
    end
  else
    early[#early + 1] = line
  end
  if db and db.options and db.options.logEcho and print then
    print("|cff888888SP " .. line .. "|r")
  end
end

-- Called once saved variables are loaded: start a session in the log and keep earlier lines.
function ns.LogStart(version)
  if not ns.DEV then return end
  SafePassageDB.devlog = SafePassageDB.devlog or {}
  local log = SafePassageDB.devlog
  log[#log + 1] = ("==== %s session start, version %s ===="):format(date and date("%Y-%m-%d %H:%M:%S") or "", tostring(version))
  for _, line in ipairs(early) do log[#log + 1] = line end
  early = {}
end

-- Run fn; in development copies an error is logged with its stack, then re-raised so it still shows.
function ns.Guard(name, fn, ...)
  if not ns.DEV then return fn(...) end
  local args, n = { ... }, select("#", ...)
  return xpcall(function() return fn(unpack(args, 1, n)) end, function(err)
    ns.Log("ERROR", "%s: %s\n%s", name, tostring(err), debugstack and debugstack(2) or "")
    if geterrorhandler then geterrorhandler()(err) end
  end)
end

-- Print the last n log lines to chat.
function ns.LogPrint(n)
  local log = SafePassageDB and SafePassageDB.devlog or {}
  n = math.min(n or 20, #log)
  for i = #log - n + 1, #log do print("|cff888888" .. log[i] .. "|r") end
  if n == 0 then print("SafePassage: the log is empty" .. (ns.DEV and "." or " (logging only runs in development copies).")) end
end
