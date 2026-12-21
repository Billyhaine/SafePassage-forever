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
local ROAD_FACTOR = 1.5                -- an off-road yard costs this many road yards when choosing a walk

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

  return {
    key = ("sp:%s:%d:%s:%s:%d"):format(enemy, level, tostring(weight), tostring(avoid), ns.trailsVersion or 0),
    Point = Point,
    Near = Near,
    Chord = Chord,
    Charged = function() return true end,   -- conservative: always sample
    roads = true,
    roadFactor = ROAD_FACTOR,
  }
end

local function point(p) return { map = p.c, x = p.x, y = p.y } end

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
local function costsFor(state, origin, reverse, hazards, run, done)
  if not Walk.HasData(origin.c) then return done(nil) end
  local targets, index = {}, {}
  for _, n in ipairs(state.nodes) do
    if n ~= origin and n.c == origin.c then
      targets[#targets + 1] = n
      index[#targets] = n.index
    end
  end
  if #targets == 0 then return done({}) end
  local t = ms()
  run.many(origin, targets, hazards, reverse, function(costs, reason)
    local byNode, reach = {}, 0
    if costs then
      for i, nodeIndex in ipairs(index) do
        byNode[nodeIndex] = costs[i]
        if costs[i] then reach = reach + 1 end
      end
    end
    log("walk", "%s costs: %d of %d targets reachable in %.0f ms%s", reverse and "to-destination" or "from-start",
      reach, #targets, ms() - t, reason and (" (" .. tostring(reason) .. ")") or "")
    done(byNode)
  end)
end

-- onRoute(route) is called once the route is chosen (legs drawn straight), and again when the
-- real walking paths have arrived (legs carry .points).
function Walk.Plan(ctx, run, onRoute)
  local state = ns.Router.Plan(setmetatable({ nodesOnly = true }, { __index = ctx }))
  local hazards = Walk.Hazards(state.danger, state.exempt)
  costsFor(state, state.start, false, hazards, run, function(fromStart)
    costsFor(state, state.dest, true, hazards, run, function(toDest)
      ctx.walk = { fromStart = fromStart, toDest = toDest }
      local route, err = ns.Router.Plan(ctx)
      if route then
        local kinds = {}
        for i, leg in ipairs(route.legs) do kinds[i] = leg.kind end
        log("walk", "route: %s, %.0f s", table.concat(kinds, " > "), route.total)
      else
        log("walk", "no route: %s", tostring(err))
      end
      onRoute(route, err)
      if not route then return end
      local pending = 0
      for _, leg in ipairs(route.legs) do
        if leg.kind == "walk" and leg.from.c == leg.to.c and Walk.HasData(leg.from.c) then
          pending = pending + 1
          local t = ms()
          run.path(leg.from, leg.to, hazards, function(points, cost)
            log("walk", "path %s -> %s: %s points, %s yd, %.0f ms", tostring(leg.from.name), tostring(leg.to.name),
              points and #points or "no", type(cost) == "number" and ("%.0f"):format(cost) or tostring(cost), ms() - t)
            if points and #points > 1 then
              leg.points = {}
              for i, p in ipairs(points) do leg.points[i] = { c = leg.from.c, x = p.x, y = p.y } end
            end
            pending = pending - 1
            if pending == 0 then onRoute(route) end
          end)
        end
      end
    end)
  end)
end

-- Runners -------------------------------------------------------------------------------------
Walk.syncRunner = {
  many = function(origin, targets, hazards, reverse, cb) cb((Walk.CostsSync(origin, targets, hazards, reverse))) end,
  path = function(a, b, hazards, cb) cb((Walk.PathSync(a, b, hazards))) end,
}

-- In game: the engine's own frame-sliced jobs (PathJobs.lua). Only the latest plan's callbacks land.
local generation = 0
function Walk.AsyncRunner()
  generation = generation + 1
  local mine = generation
  local function live(cb) return function(...) if mine == generation then cb(...) end end end
  return {
    many = function(origin, targets, hazards, reverse, cb)
      local pts = {}
      for i, t in ipairs(targets) do pts[i] = point(t) end
      ns.Path.FindMany(origin.c, point(origin), pts, live(function(costs, reason) cb(costs, reason) end), false, reverse, nil, hazards)
    end,
    path = function(a, b, hazards, cb)
      ns.Path.Find(a.c, point(a), point(b), live(function(points, cost) cb(points, cost) end), false, hazards)
    end,
  }
end

return Walk
