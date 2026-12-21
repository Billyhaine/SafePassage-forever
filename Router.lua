-- SafePassage: route planning. Pure Lua (no WoW API calls), testable offline.
-- All positions are world coordinates in yards: { c = continentInstanceID, x = ..., y = ... }.
local _, ns = ...
ns = ns or {}

local Data = ns.Data
local Router = {}
ns.Router = Router

local TRANSFER_RANGE = 2000   -- max walk between two intermediate nodes (yards)
local TAKEOFF_COST = 5
local TELEPORT_NEAR = 600       -- yards: a teleport landing this close to you is no use
local GRID = 40               -- zone lookup cache cell size (yards)
local DEST_REACHED = 1e-6

local function dist(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return math.sqrt(dx * dx + dy * dy)
end

-- Distance from point p to segment ab.
local function segDist(p, a, b)
  local vx, vy = b.x - a.x, b.y - a.y
  local len2 = vx * vx + vy * vy
  local t = 0
  if len2 > 0 then
    t = ((p.x - a.x) * vx + (p.y - a.y) * vy) / len2
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
  end
  local dx, dy = a.x + t * vx - p.x, a.y + t * vy - p.y
  return math.sqrt(dx * dx + dy * dy)
end

local function enemyOf(faction)
  return faction == "A" and "H" or "A"
end

local FLIGHT_FACTION = { [0] = "N", [1] = "H", [2] = "A" }

---------------------------------------------------------------------------------------------
-- Danger assessment
---------------------------------------------------------------------------------------------
local Danger = {}
Danger.__index = Danger

function Router.NewDanger(ctx)
  local d = setmetatable({}, Danger)
  d.zoneAt = ctx.zoneAt
  d.level = ctx.level
  d.faction = ctx.faction
  d.enemy = enemyOf(ctx.faction)
  d.avoidHostile = ctx.avoidHostile ~= false
  d.weight = ctx.dangerWeight or 1
  d.cache = {}
  d.towns = {}
  for _, t in ipairs(ctx.towns or {}) do
    if t.faction == d.enemy then table.insert(d.towns, t) end
  end
  return d
end

function Danger:Zone(c, x, y)
  local key = c .. ":" .. math.floor(x / GRID) .. ":" .. math.floor(y / GRID)
  local z = self.cache[key]
  if z == nil then
    z = self.zoneAt(c, x, y) or false
    self.cache[key] = z
  end
  return z or nil
end

-- Towns (enemy) that contain point p.
function Danger:TownsContaining(p)
  local set = {}
  for _, t in ipairs(self.towns) do
    if t.c == p.c and dist(p, t) <= t.r then set[t] = true end
  end
  return set
end

-- Assess walking from a to b. `exempt` is a set of towns the traveller is allowed to enter
-- (because the start or the destination is inside them).
-- Returns multiplier (>=1) or nil when blocked, plus a list of warning strings.
function Danger:Walk(a, b, exempt, wantWarnings)
  local length = dist(a, b)
  local nearTowns = {}
  for _, t in ipairs(self.towns) do
    if t.c == a.c and segDist(t, a, b) <= t.r then
      if exempt and exempt[t] then
        if wantWarnings then nearTowns[#nearTowns + 1] = t end
      elseif self.avoidHostile then
        return nil, { "passes through hostile " .. t.name }
      else
        nearTowns[#nearTowns + 1] = t
      end
    end
  end

  local steps = math.max(1, math.floor(length / Data.SAMPLE_STEP))
  local total = 0
  local seen, warnings = {}, {}
  for i = 0, steps do
    local f = i / steps
    local x, y = a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f
    local d = 0
    local zone = self:Zone(a.c, x, y)
    local info = zone and Data.zones[zone]
    if info then
      local reason
      if info.city and info.faction == self.enemy then
        local nearEnd = (i == 0 or i == steps)
        if self.avoidHostile and not nearEnd and not (exempt and exempt[zone]) then
          return nil, { "passes through hostile city " .. zone }
        end
        d = d + 5
        reason = "hostile city"
      elseif info.faction == self.enemy then
        d = d + Data.HOSTILE_ZONE_PENALTY
        reason = "enemy territory"
      elseif info.faction == "C" then
        d = d + Data.CONTESTED_PENALTY
      end
      local gap = info.min - self.level - Data.LEVEL_GRACE
      if gap > 0 then
        d = d + math.min(gap * Data.LEVEL_PENALTY, Data.LEVEL_PENALTY_CAP)
        reason = (reason and reason .. ", " or "") .. ("level %d-%d"):format(info.min, info.max)
      end
      if wantWarnings and reason and not seen[zone] then
        seen[zone] = true
        warnings[#warnings + 1] = zone .. " (" .. reason .. ")"
      end
    end
    total = total + d
  end
  if wantWarnings then
    for _, t in ipairs(nearTowns) do warnings[#warnings + 1] = t.name .. " (hostile guards)" end
  end
  return 1 + (total / (steps + 1)) * self.weight, warnings
end

Router.Danger = Danger

---------------------------------------------------------------------------------------------
-- Planner
---------------------------------------------------------------------------------------------
-- ctx fields:
--   start, dest            positions ({c,x,y,name})
--   faction ("A"/"H"), level, runSpeed (yd/s), now (server seconds)
--   flights                 { {id, c, x, y, name, faction(0/1/2)} } known flight masters only
--   flightEdges, flightClass, class   the flight network (FlightData.lua) and the player's class
--   transports              { {key, kind, faction, ride, period, oneway?, a={c,x,y,name}, b={...}} }
--   hearth                  {c,x,y,name} or nil (only pass it when the hearthstone is ready)
--   towns                   { {c,x,y,r,faction,name} }
--   zoneAt(c, x, y)         -> zone name or nil
--   schedule                Schedule object (optional)
--   avoidHostile, dangerWeight (optional)
function Router.Plan(ctx)
  local danger = Router.NewDanger(ctx)
  local nodes = {}
  local function add(n) nodes[#nodes + 1] = n; n.index = #nodes; return n end

  local start = add({ kind = "start", c = ctx.start.c, x = ctx.start.x, y = ctx.start.y, name = ctx.start.name or "Your position" })
  local dest = add({ kind = "dest", c = ctx.dest.c, x = ctx.dest.x, y = ctx.dest.y, name = ctx.dest.name or "Destination" })

  -- Towns the traveller may enter: those around the start or the destination.
  local exempt = {}
  for t in pairs(danger:TownsContaining(start)) do exempt[t] = true end
  for t in pairs(danger:TownsContaining(dest)) do exempt[t] = true end
  local zs, zd = danger:Zone(start.c, start.x, start.y), danger:Zone(dest.c, dest.x, dest.y)
  if zs then exempt[zs] = true end
  if zd then exempt[zd] = true end

  local function factionOk(f)
    return f == "N" or f == ctx.faction or ctx.avoidHostile == false
  end

  local flightClass = ctx.flightClass or {}
  for _, f in ipairs(ctx.flights or {}) do
    local fac = FLIGHT_FACTION[f.faction] or "N"
    local cls = flightClass[f.id]
    if factionOk(fac) and (not cls or cls == ctx.class) then
      add({ kind = "flight", c = f.c, x = f.x, y = f.y, name = f.name, id = f.id })
    end
  end

  -- Flight times between known flight masters over the real network (ctx.flightEdges: [from] = {{to, seconds}}),
  -- passing only through flight masters you know, as the game does. Masters missing from the network data fall
  -- back to an estimate from the distance.
  local flightTime, inNetwork
  if ctx.flightEdges then
    flightTime, inNetwork = {}, {}
    local byId = {}
    for _, n in ipairs(nodes) do if n.kind == "flight" and n.id then byId[n.id] = n end end
    for from, list in pairs(ctx.flightEdges) do
      inNetwork[from] = true
      for _, e in ipairs(list) do inNetwork[e[1]] = true end
    end
    for id in pairs(byId) do
      local best, done = { [id] = 0 }, {}
      while true do
        local u, bu
        for k, v in pairs(best) do if not done[k] and (not bu or v < bu) then u, bu = k, v end end
        if not u then break end
        done[u] = true
        for _, e in ipairs(ctx.flightEdges[u] or {}) do
          local to, secs = e[1], e[2]
          if byId[to] and not done[to] and (not best[to] or bu + secs < best[to]) then best[to] = bu + secs end
        end
      end
      best[id] = nil
      flightTime[id] = best
    end
  end

  -- Docks: one node per distinct dock name+continent.
  local docks = {}
  local function dock(p)
    local k = p.c .. "|" .. p.name
    if not docks[k] then docks[k] = add({ kind = "dock", c = p.c, x = p.x, y = p.y, name = p.name }) end
    return docks[k]
  end
  local transportEdges = {}  -- from index -> list
  for _, t in ipairs(ctx.transports or {}) do
    if factionOk(t.faction) and t.a and t.b then
      local na, nb = dock(t.a), dock(t.b)
      transportEdges[na.index] = transportEdges[na.index] or {}
      transportEdges[nb.index] = transportEdges[nb.index] or {}
      table.insert(transportEdges[na.index], { to = nb, t = t, dirKey = t.key .. ">b" })
      if not t.oneway then  -- a loop with more than two stops only runs one way between a pair
        table.insert(transportEdges[nb.index], { to = na, t = t, dirKey = t.key .. ">a" })
      end
    end
  end

  local teleportNodes = {}
  for _, t in ipairs(ctx.teleports or {}) do
    if not (t.c == start.c and dist(t, start) < TELEPORT_NEAR) then   -- not to where you already are
      local n = add({ kind = "teleport", c = t.c, x = t.x, y = t.y, name = t.name .. " landing", spell = t.name, icon = t.icon })
      teleportNodes[#teleportNodes + 1] = { node = n, cost = t.cost }
    end
  end

  local hearthNode
  if ctx.hearth then
    hearthNode = add({ kind = "hearth", c = ctx.hearth.c, x = ctx.hearth.x, y = ctx.hearth.y, name = ctx.hearth.name or "Hearthstone location" })
  end

  if ctx.nodesOnly then
    return { nodes = nodes, start = start, dest = dest, exempt = exempt, danger = danger }
  end

  -- Static walk costs, memoised. ctx.walk (from Walk.lua) holds real terrain walking yards, already weighted
  -- by danger, from the start to each node and from each node to the destination; they win when present.
  local walkMemo = {}
  local runSpeed = ctx.runSpeed or Data.RUN_SPEED
  local walk = ctx.walk
  local function walkCost(u, v)
    if u.c ~= v.c then return nil end
    if walk then
      local y = walk.pairs and walk.pairs[u.index * 4096 + v.index]
      if y then return y / runSpeed end
      if u == start and walk.fromStart then y = walk.fromStart[v.index] end
      if y == nil and v == dest and walk.toDest then y = walk.toDest[u.index] end
      if y == false then return nil end
      if y then return y / runSpeed end
    end
    local k = u.index * 4096 + v.index
    local m = walkMemo[k]
    if m == nil then
      local d = dist(u, v)
      if u ~= start and v ~= dest and d > TRANSFER_RANGE then
        m = false
      else
        local mult = danger:Walk(u, v, exempt, false)
        -- Planning walk by walk (Walk.lua), a straight line through a hostile town isn't the walk: the search goes
        -- round it, so it stays a candidate at a little more than its length until searched.
        if not mult and walk and walk.pairs then mult = 1.2 end
        m = mult and (d / runSpeed) * mult or false
      end
      walkMemo[k] = m
    end
    return m or nil
  end

  -- Dijkstra (earliest arrival; transport waits depend on arrival time).
  local now = ctx.now or 0
  local best, prev, prevEdge, done = {}, {}, {}, {}
  for i = 1, #nodes do best[i] = math.huge end
  best[start.index] = 0

  local function relax(u, v, cost, edge)
    local t = best[u.index] + cost
    if t < best[v.index] then
      best[v.index] = t
      prev[v.index] = u
      prevEdge[v.index] = edge
    end
  end

  while true do
    local u, bu = nil, math.huge
    for i = 1, #nodes do
      if not done[i] and best[i] < bu then u, bu = nodes[i], best[i] end
    end
    if not u or u == dest then break end
    done[u.index] = true

    for _, v in ipairs(nodes) do
      if v ~= u and not done[v.index] and v ~= start then
        local wc = walkCost(u, v)
        if wc then relax(u, v, wc, { kind = "walk" }) end
        if u.kind == "flight" and v.kind == "flight" and u.c == v.c then
          local fc
          if flightTime and inNetwork[u.id] and inNetwork[v.id] then
            local t = flightTime[u.id] and flightTime[u.id][v.id]
            fc = t and (t + TAKEOFF_COST)
          else
            fc = dist(u, v) * Data.FLIGHT_PATH_FACTOR / Data.FLIGHT_SPEED + TAKEOFF_COST
          end
          if fc then relax(u, v, fc, { kind = "flight" }) end
        end
      end
    end
    for _, e in ipairs(transportEdges[u.index] or {}) do
      if not done[e.to.index] then
        local arrive = now + best[u.index]
        local wait, confident = e.t.period / 2, false
        local ride = e.t.ride
        if ctx.schedule then
          wait, confident = ctx.schedule:Wait(e.dirKey, arrive, e.t.period)
          ride = ctx.schedule:Ride(e.dirKey, e.t.ride)
        end
        relax(u, e.to, wait + ride, { kind = e.t.kind, wait = wait, ride = ride, confident = confident, dirKey = e.dirKey })
      end
    end
    if u == start and hearthNode then
      relax(u, hearthNode, Data.HEARTH_COST, { kind = "hearth" })
    end
    if u == start then
      for _, t in ipairs(teleportNodes) do
        if not done[t.node.index] then relax(u, t.node, t.cost, { kind = "teleport" }) end
      end
    end
  end

  if best[dest.index] == math.huge then
    return nil, "No safe route found. Try /sp hostile to allow routes through hostile areas."
  end

  -- Rebuild legs.
  local legs = {}
  local v = dest
  while prev[v.index] do
    local u = prev[v.index]
    local e = prevEdge[v.index]
    local leg = {
      kind = e.kind, from = u, to = v,
      seconds = best[v.index] - best[u.index],
      wait = e.wait, ride = e.ride, confident = e.confident, dirKey = e.dirKey,
      spell = v.spell, icon = v.icon,
    }
    if e.kind == "walk" then
      local _, warnings = danger:Walk(u, v, exempt, true)
      leg.warnings = warnings
      leg.yards = dist(u, v)
    end
    table.insert(legs, 1, leg)
    v = u
  end
  return { legs = legs, total = best[dest.index], nodes = nodes }
end

Router.dist = dist
return Router
