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
    local minX, maxX = math.min(ax, bx), math.max(ax, bx)
    local minY, maxY = math.min(ay, by), math.max(ay, by)
    for _, t in ipairs(danger.towns) do
      if t.c == map and t.x + t.r >= minX and t.x - t.r <= maxX and t.y + t.r >= minY and t.y - t.r <= maxY
        and not (exempt and exempt[t]) and segDist(t.x, t.y, ax, ay, bx, by) <= t.r then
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

-- Zone borders run along mountain ridges, crossed by roads at the passes: a walk may follow the ground over a ridge
-- the game's walking map allows but nobody would take (Dun Morogh straight down into the Wetlands). A walk found to
-- leave one zone for another away from a road is searched again with the borders priced high except near roads.
Walk.BORDER_BAND = 64     -- yards: a square next to another zone's
Walk.BORDER_ROAD = 60     -- a crossing this close to a road is a pass
Walk.BORDER_FACTOR = 40

-- Capital cities have maps of their own; their gates aren't ridges, so they count as the zone around them.
local CITY_ZONE = { [1453] = 1429, [1455] = 1426, [1454] = 1411, [1456] = 1412, [1457] = 1438, [1458] = 1420 }

-- The zone map id under a world point, from the client's answers baked per 64-yard square
-- (Vendor/ShortestPathForever/Data/ZoneCells.lua): a table lookup where C_Map costs several calls.
local ZONE_CELL = 64
local zoneColumns = {}
function Walk.ZoneId(map, x, y, raw)
  local grid = ns.ZoneCells and ns.ZoneCells[map]
  if not grid then return nil end
  local i, j = math.floor(x / ZONE_CELL), math.floor(y / ZONE_CELL)
  local columns = zoneColumns[map]
  if not columns then columns = {}; zoneColumns[map] = columns end
  local runs = columns[i]
  if runs == nil then
    local text = grid.columns[i - grid.i0 + 1]
    runs = false
    if text then
      runs = {}
      local at = grid.j0
      for zone, count in text:gmatch("(%d+) (%d+)") do
        at = at + tonumber(count)
        runs[#runs + 1], runs[#runs + 2] = at, tonumber(zone)
      end
    end
    columns[i] = runs
  end
  if not runs or j < grid.j0 then return nil end
  for k = 1, #runs, 2 do
    if j < runs[k] then
      local z = runs[k + 1]
      if z == 0 then return nil end
      return raw and z or CITY_ZONE[z] or z
    end
  end
  return nil
end

-- Whether a road lies within about 32-64 yards: road coverage summarised per 32-yard square (scanned once each),
-- read for the 3 x 3 squares around the point. Much cheaper than NearestRoad's ring search, asked per cell.
local ROAD_SQ = 32
local roadSquares = {}
local function roadInSquare(map, i, j)
  local m = roadSquares[map]
  if not m then m = {}; roadSquares[map] = m end
  local k = i * 65536 + j
  local v = m[k]
  if v ~= nil then return v end
  v = false
  local Grid = ns.PathGrid
  local ok, st = pcall(Grid.State, map)
  if ok and st and st.cs then
    local cs, C, ny = st.cs, st.C, st.ny
    local gx0, gy0 = math.floor((i * ROAD_SQ - st.x0) / cs), math.floor((j * ROAD_SQ - st.y0) / cs)
    local n = math.ceil(ROAD_SQ / cs)
    for gx = gx0, gx0 + n - 1 do
      for gy = gy0, gy0 + n - 1 do
        if gx >= 0 and gy >= 0 and gx < st.GX and gy < st.GY then
          local set = Grid.roads(st, math.floor(gx / C) * ny + math.floor(gy / C))
          local cov = set and set[(gx % C) * C + gy % C]
          if cov and cov >= Walk.ROAD_MIN then v = true break end
        end
      end
      if v then break end
    end
  end
  m[k] = v
  return v
end

function Walk.RoadNear(map, x, y)
  if not (ns.PathGrid and ns.PathGrid.State and ns.PathGrid.roads and Walk.HasData(map)) then return false end
  local i, j = math.floor(x / ROAD_SQ), math.floor(y / ROAD_SQ)
  for di = -1, 1 do
    for dj = -1, 1 do
      if roadInSquare(map, i + di, j + dj) then return true end
    end
  end
  return false
end

-- Whether a point is on a zone border (its square or a neighbouring one is another zone) away from any road.
function Walk.BorderCheck()
  local memo = {}
  local function offRoadBorder(map, x, y)
    local mm = memo[map]
    if not mm then mm = {}; memo[map] = mm end
    local k = (math.floor(x / 24) + 32768) * 65536 + math.floor(y / 24) + 32768
    local v = mm[k]
    if v ~= nil then return v end
    v = false
    local z = Walk.ZoneId(map, x, y)
    if z then
      local B = Walk.BORDER_BAND
      for _, d in ipairs({ { B, 0 }, { -B, 0 }, { 0, B }, { 0, -B } }) do
        local o = Walk.ZoneId(map, x + d[1], y + d[2])
        if o and o ~= z then v = true break end
      end
      if v and Walk.RoadNear(map, x, y) then v = false end
    end
    mm[k] = v
    return v
  end
  return offRoadBorder
end

-- Where a drawn walk crosses into another zone away from a road, or nil.
function Walk.OffRoadCrossing(points)
  if not points or #points < 2 then return nil end
  local c = points[1].c or points[1].map or 0
  local prevZone
  for i = 2, #points do
    local a, b = points[i - 1], points[i]
    local len = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
    local steps = math.max(1, math.ceil(len / 20))
    for s = 0, steps do
      local x, y = a.x + (b.x - a.x) * s / steps, a.y + (b.y - a.y) * s / steps
      local z = Walk.ZoneId(c, x, y)
      if z and prevZone and z ~= prevZone and not Walk.RoadNear(c, x, y) then
        return { c = c, x = x, y = y, from = prevZone, to = z }
      end
      if z then prevZone = z end
    end
  end
  return nil
end

-- The same hazards, with off-road zone borders priced BORDER_FACTOR times.
function Walk.BorderHazards(base)
  local offRoad = Walk.BorderCheck()
  local h = {}
  for k, v in pairs(base) do h[k] = v end
  h.key = base.key .. ":borders"
  h.Point = function(map, x, y)
    local f = base.Point(map, x, y)
    if offRoad(map, x, y) then f = f * Walk.BORDER_FACTOR end
    return f
  end
  -- Whether a box straddles two zones, read from the baked squares; only those boxes pay for priced searches.
  local boxMemo = {}
  local function straddles(map, minX, minY, maxX, maxY)
    local k = map .. ":" .. math.floor(minX) .. ":" .. math.floor(minY) .. ":" .. math.floor(maxX) .. ":" .. math.floor(maxY)
    local v = boxMemo[k]
    if v ~= nil then return v end
    v = false
    local first
    local step = ZONE_CELL
    for x = minX - step, maxX + step, step do
      for y = minY - step, maxY + step, step do
        local z = Walk.ZoneId(map, x, y)
        if z then
          if first and z ~= first then v = true break end
          first = first or z
        end
      end
      if v then break end
    end
    boxMemo[k] = v
    return v
  end
  h.Near = function(map, minX, minY, maxX, maxY)
    return base.Near(map, minX, minY, maxX, maxY) or straddles(map, minX, minY, maxX, maxY)
  end
  -- A long edge is charged where it passes through the border band away from a road, read every 64 yards (the
  -- band is twice that wide). The engine asks for the same edges again and again, so answers are kept.
  local chordMemo = {}
  h.Chord = function(map, ax, ay, bx, by)
    local k = map .. ":" .. math.floor(ax) .. ":" .. math.floor(ay) .. ":" .. math.floor(bx) .. ":" .. math.floor(by)
    local f = chordMemo[k]
    if f then return f end
    f = base.Chord(map, ax, ay, bx, by)
    local len = math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
    local steps = math.max(1, math.ceil(len / 64))
    for i = 0, steps do
      if offRoad(map, ax + (bx - ax) * i / steps, ay + (by - ay) * i / steps) then
        f = math.max(f, Walk.BORDER_FACTOR)
        break
      end
    end
    chordMemo[k] = f
    return f
  end
  h.Charged = function(map, minX, minY, maxX, maxY)
    return base.Charged(map, minX, minY, maxX, maxY) or straddles(map, minX, minY, maxX, maxY)
  end
  return h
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
Walk.NEAREST = 5   -- more targets make a search reach much further (8 took three times as long)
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
local pathCache = {}
function Walk.ClearCache() destCache = {}; pathCache = {} end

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
  -- Searches are kept by where they start, what they reach and the danger settings: the destination's while you
  -- walk towards it, and your own while you try pins from one spot.
  local cacheKey
  do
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
      log("walk", "%s costs: %d of %d targets reachable (reused)", origin.kind == "dest" and "destination" or "start", reach, #targets)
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
local function pathLength(pts)
  local n = 0
  for i = 2, #pts do n = n + math.sqrt((pts[i].x - pts[i - 1].x) ^ 2 + (pts[i].y - pts[i - 1].y) ^ 2) end
  return n
end

local function setPoints(leg, points)
  if points and #points > 1 then
    leg.points = {}
    for i, p in ipairs(points) do leg.points[i] = { c = leg.from.c, x = p.x, y = p.y } end
  end
end

function Walk.Plan(ctx, run, onRoute)
  local state = ns.Router.Plan(setmetatable({ nodesOnly = true }, { __index = ctx }))
  -- Every search keeps to the passes between zones (see BorderHazards), so the costs the route is chosen on
  -- are the walks that will be drawn.
  local hazards = Walk.BorderHazards(Walk.Hazards(state.danger, state.exempt))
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
        local pk = placeKey(leg.from) .. ">" .. placeKey(leg.to) .. ";" .. dangerKey(state)
        local hit = pathCache[pk]
        local legPath = Walk.LegPath
        if hit and (GetTime or os.clock)() - hit.at < DEST_CACHE_SECONDS then
          legPath = function(_, _, _, _, cb) cb(hit.points, hit.cost) end   -- the same walk as last time
        end
        legPath(run, leg.from, leg.to, hazards, function(points, cost)
          if not hit and points then pathCache[pk] = { at = (GetTime or os.clock)(), points = points, cost = cost } end
          log("walk", "path %s -> %s: %s points, %s yd, %.0f ms", tostring(leg.from.name), tostring(leg.to.name),
            points and #points or "no", type(cost) == "number" and ("%.0f"):format(cost) or tostring(cost), ms() - t)
          setPoints(leg, points)
          -- Show the time the walk takes on the ground drawn (costs carry the hazard pricing, not time).
          if leg.points and ctx.runSpeed then
            local yards = pathLength(leg.points)
            local secs = yards / ctx.runSpeed
            route.total = route.total + secs - (leg.seconds or 0)
            leg.seconds, leg.yards = secs, yards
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

-- The larger slice lasts until the plan is finished (runner.done) or replaced, not just until one search ends:
-- the searches of a plan run one after another, and the later ones used to crawl at the normal slice.
local function settle()
  if normalBudget and ns.Path then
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
  end
  local function live(cb)
    local job
    return function(...)
      if job then finish(job) end
      if mine == generation then cb(...) end
    end, function(j) job = j end
  end
  return {
    done = function()
      if mine == generation and #jobs == 0 then settle() end
    end,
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
