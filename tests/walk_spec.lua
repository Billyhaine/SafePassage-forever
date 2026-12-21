-- Walking over real terrain with the vendored engine, plus SafePassage's hazards. Run from the addon folder:
--   luajit tests/walk_spec.lua
local V = "Vendor/ShortestPathForever/"
_G.C_EncodingUtil = assert(loadfile("tests/nav_encoding.lua"))()
_G.Enum = { CompressionMethod = { Zlib = 1 } }
local timers = {}
_G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
local function drain(maxFrames)
  local frames = 0
  while #timers > 0 and frames < (maxFrames or 100000) do
    local now = timers; timers = {}
    for _, fn in ipairs(now) do fn() end
    frames = frames + 1
  end
  return frames
end
_G.debugprofilestop = function() return os.clock() * 1000 end
for line in io.lines(V .. "Nav/Nav.xml") do
  local file = line:match('file="([^"]+)"')
  if file then assert(loadfile(V .. "Nav/" .. file))() end
end
local ns = {}
for _, f in ipairs({ "Data.lua", "Schedule.lua", "Trails.lua", "Router.lua", "Shim.lua",
  V .. "Data/RoadCells.lua", V .. "Data/RoadEdges.lua", V .. "Data/ZoneCells.lua", V .. "Routing/PathCeiling.lua",
  V .. "Routing/PathGrid.lua", V .. "Routing/Path.lua", V .. "Routing/PathJobs.lua", "Walk.lua" }) do
  assert(loadfile(f))("SafePassage", ns)
end

local passed, failed = 0, 0
local function check(name, cond, detail)
  if cond then passed = passed + 1; print("ok   " .. name)
  else failed = failed + 1; print("FAIL " .. name .. (detail and (" -- " .. tostring(detail)) or "")) end
end

-- Zone lookup from the zone rectangles (smallest rectangle wins), and map-coordinate conversion.
local zones = dofile("tests/fixtures/zones.lua")
local byName = {}
for _, z in ipairs(zones) do byName[z.name] = z end
local function zoneAt(c, x, y)
  local best, area
  for _, z in ipairs(zones) do
    if z.map == c and x >= z.minX and x <= z.maxX and y >= z.minY and y <= z.maxY then
      local a = (z.maxX - z.minX) * (z.maxY - z.minY)
      if not area or a < area then best, area = z.name, a end
    end
  end
  return best
end
local function world(zone, mx, my)
  local z = assert(byName[zone], zone)
  return { c = z.map, x = z.maxX - my * (z.maxX - z.minX), y = z.maxY - mx * (z.maxY - z.minY) }
end
local towns = {}
for _, t in ipairs(ns.Data.towns) do
  local w = world(t.zone, t.x, t.y)
  w.r, w.faction, w.name = t.r, t.faction, t.name
  towns[#towns + 1] = w
end

local function ctxFor(faction, level, from, to)
  return { start = from, dest = to, faction = faction, level = level, runSpeed = 7, now = 0,
    flights = {}, transports = {}, towns = towns, zoneAt = zoneAt, avoidHostile = true }
end

local function minDistTo(points, t)
  local best = math.huge
  for _, p in ipairs(points or {}) do
    best = math.min(best, math.sqrt((p.x - t.x) ^ 2 + (p.y - t.y) ^ 2))
  end
  return best
end

local crossroads
for _, t in ipairs(towns) do if t.name == "The Crossroads" then crossroads = t end end

-- 1. Horde, Crossroads to Ratchet: a real walk with a path.
do
  local from, to = world("The Barrens", 0.515, 0.304), world("The Barrens", 0.625, 0.370)
  local got
  local t = os.clock()
  ns.Walk.Plan(ctxFor("H", 20, from, to), ns.Walk.syncRunner, function(route) got = route end)
  local leg = got and got.legs[1]
  check(("Horde walk Crossroads to Ratchet (%.2fs)"):format(os.clock() - t), leg and leg.kind == "walk")
  check("walk has a terrain path", leg and leg.points and #leg.points > 10, leg and leg.points and #leg.points)
  check("walk time is plausible", got and got.total > 120 and got.total < 400, got and got.total)
end

-- 2. Alliance must not walk through the Crossroads; Horde may.
do
  local from, to = world("The Barrens", 0.515, 0.36), world("The Barrens", 0.515, 0.24)   -- either side of it
  local h, a
  ns.Walk.Plan(ctxFor("H", 30, from, to), ns.Walk.syncRunner, function(r) h = r end)
  ns.Walk.Plan(ctxFor("A", 30, from, to), ns.Walk.syncRunner, function(r) a = r end)
  local dh = minDistTo(h and h.legs[1].points, crossroads)
  local da = minDistTo(a and a.legs[1].points, crossroads)
  print(("     closest approach to the Crossroads: Horde %.0f yd, Alliance %.0f yd (radius %d)"):format(dh, da, crossroads.r))
  check("Horde passes close to the Crossroads", dh < crossroads.r)
  check("Alliance keeps out of the Crossroads", da > crossroads.r * 0.8, da)
  check("Alliance route is longer", a and h and a.total > h.total, a and h and (a.total .. " vs " .. h.total))
end

-- 3. Hazard factors on SPF's scale.
do
  local d = ns.Router.NewDanger(ctxFor("A", 10, world("The Barrens", 0.5, 0.5), world("The Barrens", 0.5, 0.5)))
  local hz = ns.Walk.Hazards(d, {})
  local w = world("Silithus", 0.5, 0.5)
  local f = hz.Point(w.c, w.x, w.y)
  check("level 10 in Silithus is costly but capped", f > 3 and f <= 6, f)
  local e = world("Teldrassil", 0.5, 0.5)
  check("own starting zone costs nothing extra", hz.Point(e.c, e.x, e.y) == 1, hz.Point(e.c, e.x, e.y))
end

-- 4. A spot marked bad by players is walked around.
do
  local from, to = world("The Barrens", 0.515, 0.304), world("The Barrens", 0.625, 0.370)
  local before
  ns.Walk.Plan(ctxFor("H", 20, from, to), ns.Walk.syncRunner, function(r) before = r end)
  local pts = before.legs[1].points
  local mid = pts[math.floor(#pts / 2)]
  ns.trails = ns.Trails.new({})
  for dx = -60, 60, 40 do for dy = -60, 60, 40 do ns.trails:MarkBad(1, mid.x + dx, mid.y + dy) end end
  ns.trailsVersion = 1
  local after
  ns.Walk.Plan(ctxFor("H", 20, from, to), ns.Walk.syncRunner, function(r) after = r end)
  local d = minDistTo(after.legs[1].points, mid)
  print(("     closest approach to the bad spot: %.0f yd"):format(d))
  check("route avoids a spot marked bad", d > 60, d)
  ns.trails = nil
end

-- 4b. Walks are kept: walking along the drawn route, or nudging the pin, plans again without new searches.
do
  local from, to = world("Elwynn Forest", 0.42, 0.66), world("Westfall", 0.56, 0.48)
  local searches = 0
  local realLeg = ns.Walk.LegPath
  ns.Walk.LegPath = function(...) searches = searches + 1; return realLeg(...) end
  local function plan(a, b)
    local r; ns.Walk.Plan(ctxFor("A", 20, a, b), ns.Walk.syncRunner, function(x, _, f) if f then r = x end end); return r
  end
  ns.Walk.ClearCache()
  local r = plan(from, to)
  check("first plan searches its walks", searches >= 1, searches)
  local pts = r and r.legs[1].points
  local along = pts and pts[math.floor(#pts / 3)]
  searches = 0
  local r2 = plan({ c = along.c, x = along.x + 5, y = along.y - 5 }, to)
  check("walking along the route: no new search", searches == 0 and r2 ~= nil, searches)
  searches = 0
  local r3 = plan(from, { c = to.c, x = to.x + 20, y = to.y + 15 })
  check("pin nudged 25 yards: no new search", searches == 0 and r3 ~= nil, searches)
  searches = 0
  plan(from, { c = to.c, x = to.x + 400, y = to.y })
  check("pin moved far: searched again", searches >= 1, searches)
  ns.Walk.LegPath = realLeg
end

-- 4c. Ironforge to the middle of the Wetlands: the ground allows a walk straight down the ridge, but nobody takes
-- it; the walk goes round by Loch Modan and Dun Algaz, and with flights known, flying is quicker.
do
  local from, to = { c = 0, x = -4823, y = -1155 }, { c = 0, x = -3238, y = -2444 }
  local c = ctxFor("A", 36, from, to)
  local r; local t = os.clock()
  ns.Walk.Plan(c, ns.Walk.syncRunner, function(x, _, final) if final then r = x end end)
  local secs = os.clock() - t
  local leg = r and r.legs[#r.legs]
  local viaLoch = false
  for _, p in ipairs(leg and leg.points or {}) do if ns.Walk.ZoneId(0, p.x, p.y) == 1432 then viaLoch = true end end
  check(("walk from Ironforge goes round by Loch Modan (%.2fs)"):format(secs), viaLoch)
  check("no off-road ridge crossing left", leg and ns.Walk.OffRoadCrossing(leg.points) == nil)
  c = ctxFor("A", 36, from, to)
  c.flights = { { id = 6, name = "Ironforge", c = 0, x = -4821.8, y = -1155.4, faction = 2 },
    { id = 7, name = "Menethil Harbor", c = 0, x = -3792.3, y = -783.3, faction = 2 } }
  r = nil
  ns.Walk.Plan(c, ns.Walk.syncRunner, function(x, _, final) if final then r = x end end)
  local kinds = {}
  for i, l in ipairs(r and r.legs or {}) do kinds[i] = l.kind end
  check("with the Menethil flight known, the route flies", table.concat(kinds, ","):find("flight") ~= nil, table.concat(kinds, ","))
end

-- 5. In-game path: frame-sliced searches through PathJobs, bounded targets, cancelling, budget restored.
do
  local from, to = world("Elwynn Forest", 0.42, 0.66), world("Westfall", 0.56, 0.48)   -- Goldshire to Sentinel Hill
  local flights = {}
  for i = 1, 40 do   -- many flight masters across the continent, as in game
    local a = i * 2.4
    flights[i] = { id = i, c = 0, x = from.x + math.cos(a) * 9000 * i / 40, y = from.y + math.sin(a) * 9000 * i / 40, name = "FP" .. i, faction = 2 }
  end
  local ctx = ctxFor("A", 60, from, to); ctx.flights = flights
  local before = ns.Path.budget
  local updates, final = 0, nil
  local t = os.clock()
  local runner = ns.Walk.AsyncRunner()
  local midBudget
  ns.Walk.Plan(ctx, runner, function(route, _, fin)
    updates = updates + 1; final = route
    if not fin then midBudget = ns.Path.budget end
    if fin then runner.done() end
  end)
  check("budget raised while waiting", ns.Path.budget == 12, ns.Path.budget)
  local frames = drain()
  print(("     async plan: %d frames, %.2fs CPU, %d updates"):format(frames, os.clock() - t, updates))
  check("async plan delivers a route", final ~= nil and updates >= 1)
  local pts = 0
  for _, leg in ipairs(final and final.legs or {}) do if leg.points then pts = pts + #leg.points end end
  check("async plan delivers terrain paths", pts > 10, pts)
  check("budget stays raised between a plan's searches", midBudget == 12, midBudget)
  check("budget restored afterwards", ns.Path.budget == before, ns.Path.budget)
  check("no searches left running", not ns.Walk.Busy())

  -- A new plan cancels the old one's searches; only the newest plan's answer lands.
  local first, second = 0, 0
  ns.Walk.ClearCache()   -- (a kept search answers at once, with nothing to cancel)
  -- (the first, estimated route is told at once; what matters is that no finished one comes from the old plan)
  ns.Walk.Plan(ctx, ns.Walk.AsyncRunner(), function(_, _, f) if f then first = first + 1 end end)
  ns.Walk.Plan(ctx, ns.Walk.AsyncRunner(), function(_, _, f) if f then second = second + 1 end end)
  drain()
  check("replaced plan stays silent", first == 0, first)
  check("newest plan answers", second >= 1, second)
  check("nothing left running after replacement", not ns.Walk.Busy())
end

-- 6. Walks follow the road: the south-west Elwynn case goes north to the road and through Goldshire.
do
  local from, to = world("Elwynn Forest", 0.304, 0.899), world("Elwynn Forest", 0.823, 0.864)
  local gold = world("Elwynn Forest", 0.42, 0.66)
  local road = ns.Walk.NearestRoad(from.c, from.x, from.y)
  check("a road is found near the start", road ~= nil and ns.Router.dist(road, from) < 350, road and ns.Router.dist(road, from))
  local d = ns.Router.NewDanger(ctxFor("A", 60, from, to))
  local hz = ns.Walk.Hazards(d, {})
  local got, t = nil, os.clock()
  ns.Walk.LegPath(ns.Walk.syncRunner, from, to, hz, function(points) got = points end)
  local secs = os.clock() - t
  local near = minDistTo(got, gold)
  print(("     road path: %d points, %.2fs, nearest Goldshire %.0f yd"):format(got and #got or 0, secs, near))
  check("road path passes through Goldshire", near < 80, near)
  check("road path is fast", secs < 1.5, secs)
  check("road path starts and ends at the walk's ends", got and ns.Router.dist({ x = got[1].x, y = got[1].y }, from) < 30
    and ns.Router.dist({ x = got[#got].x, y = got[#got].y }, to) < 30)
end

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
