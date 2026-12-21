-- Offline tests for SafePassage's pure-Lua modules. Run from the addon folder: lua5.1 tests/run.lua
local ns = {}
local function load(file)
  local chunk = assert(loadfile(file))
  chunk("SafePassage", ns)
end
load("Data.lua"); load("FlightData.lua"); load("Schedule.lua"); load("Router.lua")

local passed, failed = 0, 0
local function check(name, cond, detail)
  if cond then passed = passed + 1; print("ok   " .. name)
  else failed = failed + 1; print("FAIL " .. name .. (detail and (" -- " .. detail) or "")) end
end

-- Fake continent 1, 10000 x 10000 yards. Zones by x band:
--   x < 3000  Elwynn Forest (A, 1-10)
--   x < 6000  Duskwood (C, 18-30)        (in y < 5000)
--             Burning Steppes (C, 50-58) (in y >= 5000)
--   x >= 6000 Durotar (H, 1-10)  (pretend, to test enemy territory)
local function zoneAt(c, x, y)
  if c ~= 1 then return nil end
  if x < 3000 then return "Elwynn Forest" end
  if x < 6000 then return y < 5000 and "Duskwood" or "Burning Steppes" end
  return "Durotar"
end

local function base()
  return {
    start = { c = 1, x = 1000, y = 6000, name = "Start" },
    dest  = { c = 1, x = 5000, y = 6000, name = "Goal" },
    faction = "A", level = 20, runSpeed = 7, now = 1000,
    flights = {}, transports = {}, towns = {}, zoneAt = zoneAt,
  }
end

local function kinds(route)
  local t = {}
  for _, l in ipairs(route.legs) do t[#t + 1] = l.kind end
  return table.concat(t, ",")
end

-- 1. Direct walk when nothing else exists.
do
  local r = ns.Router.Plan(base())
  check("direct walk", r and kinds(r) == "walk", r and kinds(r))
  check("walk is penalised for level-50 zone", r and r.total > 4000 / 7 * 1.2, r and tostring(r.total))
  local w = r.legs[1].warnings or {}
  check("warning names Burning Steppes", w[1] and w[1]:find("Burning Steppes") ~= nil, table.concat(w, "; "))
end

-- 2. Hostile town on the straight line blocks it; route bends via a detour node.
do
  local ctx = base()
  ctx.dest = { c = 1, x = 2800, y = 6000, name = "Goal" }
  ctx.towns = { { name = "Crossroads", faction = "H", c = 1, x = 1900, y = 6000, r = 200 } }
  ctx.flights = {
    { id = 1, c = 1, x = 1000, y = 5000, name = "FP North", faction = 2 },
    { id = 2, c = 1, x = 2800, y = 5000, name = "FP East", faction = 2 },
  }
  local r = ns.Router.Plan(ctx)
  check("avoids hostile town", r ~= nil and kinds(r) ~= "walk", r and kinds(r))
  ctx.avoidHostile = false
  local r2 = ns.Router.Plan(ctx)
  check("hostile allowed -> may walk straight", r2 ~= nil)
end

-- 3. Horde flight masters are ignored for Alliance.
do
  local ctx = base()
  ctx.flights = {
    { id = 1, c = 1, x = 1100, y = 6000, name = "Horde FP A", faction = 1 },
    { id = 2, c = 1, x = 4900, y = 6000, name = "Horde FP B", faction = 1 },
  }
  local r = ns.Router.Plan(ctx)
  check("enemy flight paths unused", r and kinds(r) == "walk", r and kinds(r))
  ctx.flights[1].faction = 2; ctx.flights[2].faction = 2
  r = ns.Router.Plan(ctx)
  check("own flight paths used", r and kinds(r) == "walk,flight,walk", r and kinds(r))
end

-- 4. Boat across continents with schedule-dependent wait.
do
  local ctx = base()
  ctx.dest = { c = 2, x = 500, y = 500, name = "Other continent" }
  ctx.transports = { { key = "test-boat", kind = "boat", faction = "N", ride = 150, period = 300,
    a = { c = 1, x = 1200, y = 6000, name = "Dock A" }, b = { c = 2, x = 400, y = 500, name = "Dock B" } } }
  local sched = ns.Schedule.new({})
  ctx.schedule = sched
  local r = ns.Router.Plan(ctx)
  check("boat route found", r and kinds(r) == "walk,boat,walk", r and kinds(r))
  local boat = r.legs[2]
  check("unknown schedule -> half-period wait", boat.wait == 150 and boat.confident == false, tostring(boat.wait))
  -- Player reaches Dock A ~28.6s after now=1000. Observed departure at 1000-300+40 = 740 -> next 1040.
  sched:AddDeparture("test-boat>b", 740, 160)
  sched:AddDeparture("test-boat>b", 440, 150)
  r = ns.Router.Plan(ctx)
  boat = r.legs[2]
  local arrive = 1000 + r.legs[1].seconds
  check("predicted wait from schedule", boat.confident and math.abs((arrive + boat.wait) - 1040) < 1,
    ("wait %.1f arrive %.1f"):format(boat.wait, arrive))
  check("ride uses observed median", math.abs(boat.ride - 155) < 0.01, tostring(boat.ride))
  check("dedupe repeat departure", sched:AddDeparture("test-boat>b", 745, 150) == false)
end

-- 4b. A one-way leg of a loop is only offered in its direction of travel.
do
  local ctx = base()
  ctx.dest = { c = 2, x = 500, y = 500, name = "Other continent" }
  ctx.transports = { { key = "loop", kind = "boat", faction = "N", ride = 150, period = 300, oneway = true,
    a = { c = 2, x = 400, y = 500, name = "Dock B" }, b = { c = 1, x = 1200, y = 6000, name = "Dock A" } } }
  ctx.schedule = ns.Schedule.new({})
  local r = ns.Router.Plan(ctx)
  check("one-way boat not taken backwards", not r or not kinds(r):find("boat"), r and kinds(r))
  ctx.transports[1].a, ctx.transports[1].b = ctx.transports[1].b, ctx.transports[1].a
  r = ns.Router.Plan(ctx)
  check("one-way boat taken forwards", r and kinds(r) == "walk,boat,walk", r and kinds(r))
end

-- 4c. Moonglade: the Nighthaven druid flight master only flies to Rut'theran, so a druid going to Auberdine
-- walks to the Moonglade flight master south of the lake.
do
  local function flight(id, x, y, name) return { id = id, c = 1, x = x, y = y, name = name, faction = 2 } end
  local ctx = {
    start = { c = 1, x = 7991.9, y = -2679.8, name = "Teleport: Moonglade landing" },
    dest = { c = 1, x = 6420, y = 520, name = "Auberdine" },
    faction = "A", level = 60, runSpeed = 14, now = 0, class = "DRUID",
    flights = { flight(62, 7793.6, -2403.5, "Nighthaven"), flight(49, 7458.5, -2487.2, "Moonglade"),
      flight(26, 6343.2, 561.7, "Auberdine"), flight(27, 8640.6, 841.1, "Rut'theran Village") },
    flightEdges = ns.Data.flightEdges, flightClass = ns.Data.flightClass,
    transports = {}, towns = {}, zoneAt = function() return nil end,
  }
  local r = ns.Router.Plan(ctx)
  local firstFlight
  for _, l in ipairs(r and r.legs or {}) do if l.kind == "flight" then firstFlight = l; break end end
  check("druid to Auberdine flies from the Moonglade master, not Nighthaven",
    firstFlight and firstFlight.from.name == "Moonglade", firstFlight and firstFlight.from.name)
  ctx.class = "WARRIOR"
  ctx.dest = { c = 1, x = 8640, y = 850, name = "Rut'theran" }
  r = ns.Router.Plan(ctx)
  local usedNighthaven = false
  for _, l in ipairs(r and r.legs or {}) do if l.from.name == "Nighthaven" and l.kind == "flight" then usedNighthaven = true end end
  check("non-druids never use the Nighthaven druid flights", not usedNighthaven)
end

-- 5. Period refinement.
do
  local s = ns.Schedule.new({})
  s:AddDeparture("x>b", 0); s:AddDeparture("x>b", 620); s:AddDeparture("x>b", 1550)
  local p = s:Period("x>b", 300)
  check("period refined towards 310", math.abs(p - 310) < 1, tostring(p))
end

-- 6. Hearthstone used when it beats walking.
do
  local ctx = base()
  ctx.dest = { c = 1, x = 9000, y = 1000, name = "Far" }
  ctx.faction = "H"
  ctx.hearth = { c = 1, x = 8900, y = 1000, name = "Inn" }
  local r = ns.Router.Plan(ctx)
  check("hearth used", r and kinds(r) == "hearth,walk", r and kinds(r))
end

-- 6b. A ready teleport is used when it beats walking, and only from the start.
do
  local ctx = base()
  ctx.dest = { c = 1, x = 9500, y = 9500, name = "Far" }
  ctx.faction = "H"
  ctx.teleports = { { name = "Teleport: Somewhere", c = 1, x = 9400, y = 9400, cost = 20 } }
  local r = ns.Router.Plan(ctx)
  check("teleport used", r and kinds(r) == "teleport,walk", r and kinds(r))
  check("teleport leg names the spell", r and r.legs[1].spell == "Teleport: Somewhere")
  ctx.teleports = nil
  r = ns.Router.Plan(ctx)
  check("no teleport when none ready", r and kinds(r) == "walk", r and kinds(r))
  -- A teleport to where you already are (Teleport: Ironforge in Ironforge) is never offered.
  ctx.start = { c = 1, x = 9300, y = 9300, name = "Start" }
  ctx.teleports = { { name = "Teleport: Here", c = 1, x = 9400, y = 9400, cost = 20 } }
  r = ns.Router.Plan(ctx)
  check("no teleport to where you stand", r and kinds(r) == "walk", r and kinds(r))
end

-- 7. Performance: 120 flight masters + docks.
do
  local ctx = base()
  ctx.flights = {}
  for i = 1, 120 do
    ctx.flights[i] = { id = i, c = 1, x = (i * 733) % 10000, y = (i * 389) % 10000, name = "FP" .. i, faction = 2 }
  end
  local t0 = os.clock()
  local r = ns.Router.Plan(ctx)
  local dt = os.clock() - t0
  check(("plan with 120 flight masters (%.3fs)"):format(dt), r ~= nil and dt < 2)
end

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
