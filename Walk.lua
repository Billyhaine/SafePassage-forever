-- SafePassage: walking over real terrain, using Shortest Path Forever's walking engine and maps
-- (Vendor/ShortestPathForever, GPL-3.0-or-later). SafePassage's danger rules are passed to the engine as its
-- "hazards", so walks bend around high-level zones, enemy territory and hostile towns. Works offline too.
local _, ns = ...
ns = ns or {}

local Data = ns.Data
local Walk = {}
ns.Walk = Walk

local function log(...) if ns.Log then ns.Log(...) end end
local function ms() return ns.Ms and ns.Ms() or 0 end
local ZONE_CAP, TOWN_COST = 6, 6       -- same scale as Shortest Path Forever's own hazards
local ROAD_FACTOR = nil                -- set below to the engine's baked off-road weight (fastest searches)

local function segDist(px, py, ax, ay, bx, by)
  local vx, vy = bx - ax, by - ay
  local len2 = vx * vx + vy * vy
  local t = 0
  if len2 > 0 then
    t = ((px - ax) * vx + (py - ay) * vy) / len2
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
  end
  local dx, dy = ax + t * vx - px, ay + t * vy - py
  return math.sqrt(dx * dx + dy * dy)
end

function Walk.HasData(continent)
  return ns.Path ~= nil and ns.Path.HasData ~= nil and ns.Path.HasData(continent) or false
end

-- Hazards for the engine, from a Router danger object (Router.NewDanger) and the exempt set.
function Walk.Hazards(danger, exempt)
  local level, enemy, weight = danger.level, danger.enemy, danger.weight or 1
  local avoid = danger.avoidHostile
  local zoneFactor = {}

  local function factorForZone(zone)
    local f = zoneFactor[zone]
    if f then return f end
    local info = Data.zones[zone]
    f = 1
    if info then
      if info.city and info.faction == enemy and not (exempt and exempt[zone]) then
        f = ZONE_CAP
      else
        local extra = 0
        if info.faction == enemy then extra = extra + Data.HOSTILE_ZONE_PENALTY end
        if info.faction == "C" then extra = extra + Data.CONTESTED_PENALTY end
        local gap = info.min - level - Data.LEVEL_GRACE
        if gap > 0 then extra = extra + math.min(gap * Data.LEVEL_PENALTY, Data.LEVEL_PENALTY_CAP) end
        f = math.min(ZONE_CAP, 1 + extra * weight)
      end
    end
    zoneFactor[zone] = f
    return f
  end

  local trails = ns.trails
  local function Point(map, x, y)
    local zone = danger:Zone(map, x, y)
    local f = zone and factorForZone(zone) or 1
    if trails then f = math.min(ZONE_CAP, f * trails:Factor(map, x, y)) end
    for _, t in ipairs(danger.towns) do
      if t.c == map and not (exempt and exempt[t]) then
        local dx, dy = t.x - x, t.y - y
        if dx * dx + dy * dy <= t.r * t.r then
          return math.max(f, avoid and TOWN_COST or 2)
        end
      end
    end
    return f
  end

  local function Near(map, minX, minY, maxX, maxY)
    for _, t in ipairs(danger.towns) do
      if t.c == map and not (exempt and exempt[t])
        and t.x + t.r >= minX and t.x - t.r <= maxX and t.y + t.r >= minY and t.y - t.r <= maxY then
        return true
      end
    end
    return false
  end

  local function Chord(map, ax, ay, bx, by)
    local worst = 1
    for _, t in ipairs(danger.towns) do
      if t.c == map and not (exempt and exempt[t]) and segDist(t.x, t.y, ax, ay, bx, by) <= t.r then
        worst = avoid and TOWN_COST or 2
      end
    end
    return worst
  end

  -- Whether a box holds anything that costs extra. The engine skips its slower hazard-priced search in boxes
  -- that answer no, so this matters for speed. Zones are checked at the corners, edges' midpoints and centre.
  local chargedMemo = {}
  local function Charged(map, minX, minY, maxX, maxY)
    local k = map .. ":" .. math.floor(minX) .. ":" .. math.floor(minY) .. ":" .. math.floor(maxX) .. ":" .. math.floor(maxY)
    local v = chargedMemo[k]
    if v ~= nil then return v end
    v = Near(map, minX, minY, maxX, maxY)
    if not v then
      local mx, my = (minX + maxX) / 2, (minY + maxY) / 2
      for _, p in ipairs({ { minX, minY }, { maxX, minY }, { minX, maxY }, { maxX, maxY }, { mx, my },
        { mx, minY }, { mx, maxY }, { minX, my }, { maxX, my } }) do
        local zone = danger:Zone(map, p[1], p[2])
        if zone and factorForZone(zone) > 1 then v = true break end
      end
    end
    if not v and trails and trails:Charged(map, minX, minY, maxX, maxY) then v = true end
    chargedMemo[k] = v
    return v
  end

  return {
    key = ("sp:%s:%d:%s:%s:%d"):format(enemy, level, tostring(weight), tostring(avoid), ns.trailsVersion or 0),
    Point = Point,
    Near = Near,
    Chord = Chord,
    Charged = Charged,
    roads = true,
    roadFactor = ROAD_FACTOR or (ns.PathGrid and ns.PathGrid.OFFROAD) or 1.5,
  }
end

local function point(p) return { map = p.c, x = p.x, y = p.y } end

---------------------------------------------------------------------------------------------
-- Roads: the nearest painted road cell to a point, from the engine's road coverage (RoadCells.lua).
-- Walks are drawn as: walk to the nearest road, follow the roads, walk off the road at the end. Each of
-- the three searches starts or ends on a road, which keeps the engine on its fast pre-built road links.
---------------------------------------------------------------------------------------------
Walk.ROAD_SNAP = 350      -- yards: how far to look for a road from either end of a walk
Walk.ROAD_MIN = 0.5       -- coverage (0-1) a cell needs to count as road
Walk.ROAD_LEG_MIN = 400   -- yards: shorter walks are searched in one go
Walk.ROAD_MAX_EXTRA = 1.3 -- the road route is used when it's at most this much longer than walking direct

-- The best road cell near (x, y). Without a target: the nearest. With a target (tx, ty): the one that adds the
-- least detour on the way there, so a walk joins the road in the direction it's going.
function Walk.NearestRoad(map, x, y, maxYards, tx, ty)
  local Grid = ns.PathGrid
  if not (Grid and Grid.State and Grid.roads and Walk.HasData(map)) then return nil end
  local ok, st = pcall(Grid.State, map)
  if not ok or not st or not st.cs then return nil end
  local cs, C, ny = st.cs, st.C, st.ny
  local gx0, gy0 = math.floor((x - st.x0) / cs), math.floor((y - st.y0) / cs)
  local R = math.ceil((maxYards or Walk.ROAD_SNAP) / cs)
  local minCov = Walk.ROAD_MIN
  local best, bestD
  local direct = tx and math.sqrt((tx - x) ^ 2 + (ty - y) ^ 2)
  local function test(gx, gy)
    if gx < 0 or gy < 0 or gx >= st.GX or gy >= st.GY then return end
    local k = math.floor(gx / C) * ny + math.floor(gy / C)
    local set = Grid.roads(st, k)
    if not set then return end
    local lc = (gx % C) * C + gy % C
    local cov = set[lc]
    if cov and cov >= minCov then
      local dx, dy = gx - gx0, gy - gy0
      local d
      if tx then
        local wx, wy = st.x0 + (gx + 0.5) * cs, st.y0 + (gy + 0.5) * cs
        local toRoad = math.sqrt(dx * dx + dy * dy) * cs
        d = toRoad + math.sqrt((tx - wx) ^ 2 + (ty - wy) ^ 2) - direct + 0.25 * toRoad
      else
        d = dx * dx + dy * dy
      end
      if not bestD or d < bestD then best, bestD = { gx, gy }, d end
    end
  end
  for r = 0, R do
    if not tx and bestD and bestD <= r * r then break end   -- nothing in a further ring can be nearer
    for i = -r, r do
      test(gx0 + i, gy0 - r); test(gx0 + i, gy0 + r)
      if i ~= -r and i ~= r then test(gx0 - r, gy0 + i); test(gx0 + r, gy0 + i) end
    end
  end
  if not best then return nil end
  return { c = map, x = st.x0 + (best[1] + 0.5) * cs, y = st.y0 + (best[2] + 0.5) * cs, name = "road" }
end

-- The drawn path for a walk: via the roads when both ends have one nearby and the walk is long enough.
function Walk.LegPath(run, a, b, hazards, cb)
  local ra, rb
  if ns.Router.dist(a, b) >= Walk.ROAD_LEG_MIN then
    ra = Walk.NearestRoad(a.c, a.x, a.y, nil, b.x, b.y)
    rb = ra and Walk.NearestRoad(b.c, b.x, b.y, nil, a.x, a.y)
  end
  if not (ra and rb) or ns.Router.dist(ra, rb) < 150 then
    return run.path(a, b, hazards, cb)
  end
  -- Also search the direct walk, and keep the road route only when it isn't much longer.
  local directPts, directCost
  local roadDone = cb
  cb = function(roadPts, roadCost)
    if directPts and type(directCost) == "number" and type(roadCost) == "number"
      and roadCost > directCost * Walk.ROAD_MAX_EXTRA then
      log("walk", "road route %.0f yd vs direct %.0f yd: walking direct", roadCost, directCost)
      return roadDone(directPts, directCost)
    end
    roadDone(roadPts, roadCost)
  end
  local parts = { { a, ra }, { ra, rb }, { rb, b } }
  local all, total, i = {}, 0, 0
  local nextPart
  local function startRoad()
    run.path(a, b, hazards, function(points, cost)
      directPts, directCost = points, cost
      nextPart()
    end)
  end
  function nextPart()
    i = i + 1
    local p = parts[i]
    if not p then
      log("walk", "road path: on road at %.0f yd and %.0f yd from the ends, %d points", ns.Router.dist(a, ra), ns.Router.dist(b, rb), #all)
      return cb(all, total)
    end
    if ns.Router.dist(p[1], p[2]) < 10 then return nextPart() end
    run.path(p[1], p[2], hazards, function(points, cost)
      if not points or #points < 2 then
        log("walk", "road path part %d failed (%s); walking direct", i, tostring(cost))
        return roadDone(directPts, directCost)
      end
      for j, q in ipairs(points) do
        if j > 1 or #all == 0 then all[#all + 1] = q end
      end
      if type(cost) == "number" then total = total + cost end
      nextPart()
    end)
  end
  startRoad()
end

-- Synchronous version, for tests and small queries: costs from `from` to each target (yards or false).
function Walk.CostsSync(from, targets, hazards, reverse)
  local pts = {}
  for i, t in ipairs(targets) do pts[i] = point(t) end
  return ns.Path.FindManySync(from.c, point(from), pts, false, reverse, hazards)
end

function Walk.PathSync(a, b, hazards)
  local pts, cost = ns.Path.FindSync(a.c, point(a), point(b), false, hazards)
  return pts, cost
end

---------------------------------------------------------------------------------------------
-- Planning: fetch walking costs for the router's nodes, solve, then fetch each walk leg's path.
-- `run` chooses synchronous (tests) or frame-sliced (in game) searches.
---------------------------------------------------------------------------------------------
-- Searching to every node on a continent takes tens of seconds in game, so each search only targets the
-- nodes that matter at its end: the NEAREST nearest stops, plus the far end itself when it's in walking range.
-- Other walks fall back to the router's straight-line estimate.
Walk.NEAREST = 8
Walk.WALK_RANGE = 3000

-- Walking costs out of the destination don't change as you walk towards it, so a replan reuses them. Keyed by the
-- destination, the nodes searched and the danger settings; kept for a few minutes (trails change slowly).
local DEST_CACHE_SECONDS = 300
local destCache = {}
local function placeKey(n) return ("%d|%.0f|%.0f"):format(n.c, n.x, n.y) end
local function dangerKey(state)
  local d = state.danger or {}
  return ("%s|%s|%s|%s|%d"):format(tostring(d.level), tostring(d.enemy), tostring(d.weight), tostring(d.avoidHostile),
    ns.trailsVersion or 0)
end
function Walk.ClearCache() destCache = {} end

local function costsFor(state, origin, reverse, hazards, run, done)
  if not Walk.HasData(origin.c) then return done(nil) end
  local other = (origin == state.start) and state.dest or state.start   -- the far end of the journey
  local cands = {}
  for _, n in ipairs(state.nodes) do
    local arrival = n.kind == "hearth" or n.kind == "teleport"    -- you arrive there; you don't walk to it
    if n ~= origin and n ~= other and n.c == origin.c and not (arrival and origin.kind == "start") then
      cands[#cands + 1] = { n = n, d = ns.Router.dist(n, origin) }
    end
  end
  table.sort(cands, function(a, b) return a.d < b.d end)
  local targets, index = {}, {}
  for i = 1, math.min(Walk.NEAREST, #cands) do
    targets[#targets + 1] = cands[i].n
    index[#targets] = cands[i].n.index
  end
  if other.c == origin.c and ns.Router.dist(other, origin) <= Walk.WALK_RANGE then
    targets[#targets + 1] = other
    index[#targets] = other.index
  end
  if #targets == 0 then return done({}) end
  -- Only the destination's search is cached, and not when your own position is one of its targets.
  local cacheKey
  if origin.kind == "dest" and targets[#targets] ~= other then   -- (your position changes as you walk)
    local parts = { placeKey(origin), dangerKey(state) }
    for i, n in ipairs(targets) do parts[#parts + 1] = placeKey(n) end
    cacheKey = table.concat(parts, ";")
    local hit = destCache[cacheKey]
    if hit and (GetTime or os.clock)() - hit.at < DEST_CACHE_SECONDS then
      local byNode, reach = {}, 0
      for i, nodeIndex in ipairs(index) do
        byNode[nodeIndex] = hit.costs[i]
        if hit.costs[i] then reach = reach + 1 end
      end
      log("walk", "destination costs: %d of %d targets reachable (reused)", reach, #targets)
      return done(byNode)
    end
  end
  local t = ms()
  run.many(origin, targets, hazards, reverse, function(costs, reason)
    if cacheKey and costs then destCache[cacheKey] = { at = (GetTime or os.clock)(), costs = costs } end
    local byNode, reach = {}, 0
    if costs then
      for i, nodeIndex in ipairs(index) do
        byNode[nodeIndex] = costs[i]
        if costs[i] then reach = reach + 1 end
      end
    end
    log("walk", "%s costs: %d of %d targets reachable in %.0f ms%s", origin.kind == "dest" and "destination" or "start",
      reach, #targets, ms() - t, reason and (" (" .. tostring(reason) .. ")") or "")
    done(byNode)
  end)
end

-- onRoute(route, err, final) is called once the route is chosen, and again with final = true when the real
-- walking paths have arrived (legs carry .points).
function Walk.Plan(ctx, run, onRoute)
  local state = ns.Router.Plan(setmetatable({ nodesOnly = true }, { __index = ctx }))
  local hazards = Walk.Hazards(state.danger, state.exempt)
  costsFor(state, state.start, false, hazards, run, function(fromStart)
    -- Costs to the destination come from a forward search out of it: walking costs are close to symmetric,
    -- and the engine's reverse search can't use its shortcut links, which made it many times slower.
    costsFor(state, state.dest, false, hazards, run, function(toDest)
      ctx.walk = { fromStart = fromStart, toDest = toDest }
      local route, err = ns.Router.Plan(ctx)
      if route then
        local kinds = {}
        for i, leg in ipairs(route.legs) do kinds[i] = leg.kind end
        log("walk", "route: %s, %.0f s", table.concat(kinds, " > "), route.total)
      else
        log("walk", "no route: %s", tostring(err))
      end
      if not route then return onRoute(nil, err, true) end
      local walks = {}
      for _, leg in ipairs(route.legs) do
        if leg.kind == "walk" and leg.from.c == leg.to.c and Walk.HasData(leg.from.c) then walks[#walks + 1] = leg end
      end
      -- onRoute(route, err, final): final once every walk has its terrain path.
      onRoute(route, nil, #walks == 0)
      local pending = #walks
      for _, leg in ipairs(walks) do
        local t = ms()
        Walk.LegPath(run, leg.from, leg.to, hazards, function(points, cost)
          log("walk", "path %s -> %s: %s points, %s yd, %.0f ms", tostring(leg.from.name), tostring(leg.to.name),
            points and #points or "no", type(cost) == "number" and ("%.0f"):format(cost) or tostring(cost), ms() - t)
          if points and #points > 1 then
            leg.points = {}
            for i, p in ipairs(points) do leg.points[i] = { c = leg.from.c, x = p.x, y = p.y } end
          end
          pending = pending - 1
          if pending == 0 then onRoute(route, nil, true) end
        end)
      end
    end)
  end)
end

-- Runners -------------------------------------------------------------------------------------
Walk.syncRunner = {
  many = function(origin, targets, hazards, reverse, cb) cb((Walk.CostsSync(origin, targets, hazards, reverse))) end,
  path = function(a, b, hazards, cb) local pts, cost = Walk.PathSync(a, b, hazards); cb(pts, cost) end,
}

-- In game: the engine's own frame-sliced jobs (PathJobs.lua). A new runner cancels the previous runner's
-- searches, so only the latest plan's work runs. While a plan is waiting for its first answers the engine gets
-- a larger slice of each frame (as Shortest Path Forever does), and drops back once the plan settles.
local WAIT_BUDGET = 12
local generation, jobs, normalBudget = 0, {}, nil

function Walk.Busy() return #jobs > 0 end

local function settle()
  if #jobs == 0 and normalBudget and ns.Path then
    ns.Path.budget = normalBudget
    normalBudget = nil
  end
end

function Walk.CancelAll()
  for _, job in ipairs(jobs) do
    if ns.Path and ns.Path.Cancel then pcall(ns.Path.Cancel, job) end
  end
  if #jobs > 0 then log("walk", "cancelled %d unfinished searches", #jobs) end
  jobs = {}
  settle()
end

function Walk.AsyncRunner()
  Walk.CancelAll()
  generation = generation + 1
  local mine = generation
  if ns.Path and not normalBudget then
    normalBudget = ns.Path.budget
    ns.Path.budget = WAIT_BUDGET
  end
  local function track(job)
    jobs[#jobs + 1] = job
    return job
  end
  local function finish(job)
    for i, j in ipairs(jobs) do if j == job then table.remove(jobs, i) break end end
    settle()
  end
  local function live(cb)
    local job
    return function(...)
      if job then finish(job) end
      if mine == generation then cb(...) end
    end, function(j) job = j end
  end
  return {
    many = function(origin, targets, hazards, reverse, cb)
      local pts = {}
      for i, t in ipairs(targets) do pts[i] = point(t) end
      local fn, bind = live(function(costs, reason) cb(costs, reason) end)
      bind(track(ns.Path.FindMany(origin.c, point(origin), pts, fn, false, reverse, nil, hazards)))
    end,
    path = function(a, b, hazards, cb)
      local fn, bind = live(function(points, cost) cb(points, cost) end)
      bind(track(ns.Path.Find(a.c, point(a), point(b), fn, false, hazards)))
    end,
  }
end

return Walk
