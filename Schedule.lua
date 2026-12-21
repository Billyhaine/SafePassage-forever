-- SafePassage: boat / zeppelin / tram waiting-time prediction. Pure Lua (no WoW API), testable offline.
--
-- Model: each direction of a transport ("<key>>a" or "<key>>b", meaning "towards a" or "towards b")
-- departs on a fixed cycle. Every time the player rides it, Game.lua records the departure
-- time (server time when the player left the start dock) and the ride duration. From those we
-- estimate the cycle period and its phase, and predict the next departure.
local _, ns = ...
ns = ns or {}

local Schedule = {}
Schedule.__index = Schedule
ns.Schedule = Schedule

local MAX_OBS = 30
local DEDUPE_SECONDS = 15
local MAX_EXTRAPOLATED_CYCLES = 40  -- beyond this, clocks drift too much; fall back to the average wait

function Schedule.new(store)
  return setmetatable({ store = store or {} }, Schedule)
end

local function entry(self, dirKey)
  local e = self.store[dirKey]
  if not e then
    e = { departures = {}, rides = {} }
    self.store[dirKey] = e
  end
  return e
end

-- Record a departure. Returns true if it was new (not a duplicate of a known one).
function Schedule:AddDeparture(dirKey, departTime, rideSeconds)
  local e = entry(self, dirKey)
  for _, t in ipairs(e.departures) do
    if math.abs(t - departTime) < DEDUPE_SECONDS then return false end
  end
  table.insert(e.departures, departTime)
  table.sort(e.departures)
  while #e.departures > MAX_OBS do table.remove(e.departures, 1) end
  if rideSeconds and rideSeconds > 10 and rideSeconds < 900 then
    table.insert(e.rides, rideSeconds)
    while #e.rides > MAX_OBS do table.remove(e.rides, 1) end
  end
  return true
end

local function median(list)
  if #list == 0 then return nil end
  local c = {}
  for i, v in ipairs(list) do c[i] = v end
  table.sort(c)
  local m = math.floor((#c + 1) / 2)
  if #c % 2 == 1 then return c[m] end
  return (c[m] + c[m + 1]) / 2
end

-- Refine the period from gaps between observed departures, using the default as a guide.
function Schedule:Period(dirKey, defaultPeriod)
  local e = self.store[dirKey]
  if not e or #e.departures < 2 then return defaultPeriod end
  local estimates = {}
  for i = 2, #e.departures do
    local gap = e.departures[i] - e.departures[i - 1]
    local n = math.floor(gap / defaultPeriod + 0.5)
    if n >= 1 and n <= 20 then
      table.insert(estimates, gap / n)
    end
  end
  return median(estimates) or defaultPeriod
end

function Schedule:Ride(dirKey, defaultRide)
  local e = self.store[dirKey]
  return (e and median(e.rides)) or defaultRide
end

-- Seconds until the next departure in this direction, if the traveller reaches the dock at
-- `arriveTime`. Returns wait, confident (boolean).
function Schedule:Wait(dirKey, arriveTime, defaultPeriod)
  local period = self:Period(dirKey, defaultPeriod)
  local e = self.store[dirKey]
  if not e or #e.departures == 0 then
    return period / 2, false
  end
  local last = e.departures[#e.departures]
  local cycles = (arriveTime - last) / period
  if cycles > MAX_EXTRAPOLATED_CYCLES or cycles < -MAX_EXTRAPOLATED_CYCLES then
    return period / 2, false
  end
  local nextDep = last + math.ceil(cycles) * period
  if nextDep < arriveTime then nextDep = nextDep + period end
  return nextDep - arriveTime, true
end

-- Export recent observations for sharing: { {dirKey, time, ride}, ... }
function Schedule:Recent(maxAgeSeconds, now)
  local out = {}
  for dirKey, e in pairs(self.store) do
    local ride = median(e.rides)
    for _, t in ipairs(e.departures) do
      if now - t <= maxAgeSeconds then
        table.insert(out, { dirKey, t, ride })
      end
    end
  end
  return out
end

return Schedule
