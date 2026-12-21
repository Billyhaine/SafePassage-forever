-- SafePassage: trails learned from where players actually walk. Pure Lua (no WoW API), testable offline.
--
-- Walked ground is kept as CELL-yard cells per continent with a count of separate visits. Cells walked
-- often enough are "trail"; cells next to a trail but off it cost a little more, so walking routes snap
-- onto ground people really use. Players can also mark a cell as bad, which makes routes avoid it.
local _, ns = ...
ns = ns or {}

local Trails = {}
Trails.__index = Trails
ns.Trails = Trails

local CELL = 40
local TRAIL_MIN = 2          -- visits before a cell counts as trail
local NEAR = 4               -- cells: how far "next to a trail" reaches
local OFF_TRAIL = 1.25       -- cost factor for ground near a trail but off it
local BAD = 6                -- cost factor for a cell players marked as bad (hazard cap)
local MIN_STEP = 8           -- yards moved before a new sample counts
Trails.CELL = CELL

function Trails.new(store)
  store = store or {}
  store.cells = store.cells or {}   -- [c] = { [key] = visits }
  store.bad = store.bad or {}       -- [c] = { [key] = true }
  return setmetatable({ store = store, track = nil, pending = {} }, Trails)
end

local function key(x, y) return math.floor(x / CELL) .. ":" .. math.floor(y / CELL) end
Trails.key = key

local function cells(self, c)
  local t = self.store.cells[c]
  if not t then t = {}; self.store.cells[c] = t end
  return t
end

-- Add a visit to a cell. `fresh` marks it for sharing. Returns true if the cell just became a trail.
function Trails:Visit(c, k, fresh)
  local t = cells(self, c)
  local before = t[k] or 0
  t[k] = before + 1
  if fresh then
    self.pending[#self.pending + 1] = { c, k }
  end
  return before + 1 == TRAIL_MIN
end

-- Feed the player's position on foot. A track's cells each get one visit when the track ends.
function Trails:Sample(c, x, y)
  local tr = self.track
  if tr and tr.c ~= c then self:EndTrack(); tr = nil end
  if not tr then
    tr = { c = c, lx = x, ly = y, seen = {}, list = {} }
    self.track = tr
  elseif (x - tr.lx) ^ 2 + (y - tr.ly) ^ 2 < MIN_STEP * MIN_STEP then
    return
  end
  -- Fill the cells between samples too, so fast movement leaves no holes.
  local dx, dy = x - tr.lx, y - tr.ly
  local steps = math.max(1, math.ceil(math.sqrt(dx * dx + dy * dy) / (CELL / 2)))
  for i = 1, steps do
    local k = key(tr.lx + dx * i / steps, tr.ly + dy * i / steps)
    if not tr.seen[k] then tr.seen[k] = true; tr.list[#tr.list + 1] = k end
  end
  tr.lx, tr.ly = x, y
end

-- Call when the player mounts a taxi or transport, enters an instance, or stops for a while.
function Trails:EndTrack()
  local tr = self.track
  self.track = nil
  if not tr or #tr.list < 3 then return 0 end   -- ignore standing about
  for _, k in ipairs(tr.list) do self:Visit(tr.c, k, true) end
  return #tr.list
end

function Trails:MarkBad(c, x, y, fresh)
  local b = self.store.bad[c]
  if not b then b = {}; self.store.bad[c] = b end
  local k = key(x, y)
  b[k] = true
  if fresh then self.pending[#self.pending + 1] = { c, k, bad = true } end
  return k
end

function Trails:IsTrail(c, k)
  local t = self.store.cells[c]
  return t ~= nil and (t[k] or 0) >= TRAIL_MIN
end

-- Cost factor at a world point, for the walking engine's hazards (>= 1).
function Trails:Factor(c, x, y)
  local bad = self.store.bad[c]
  local cx, cy = math.floor(x / CELL), math.floor(y / CELL)
  local k = cx .. ":" .. cy
  if bad and bad[k] then return BAD end
  local t = self.store.cells[c]
  if not t then return 1 end
  if (t[k] or 0) >= TRAIL_MIN then return 1 end
  for r = 1, NEAR do
    for i = -r, r do
      for j = -r, r, (i == -r or i == r) and 1 or 2 * r do
        if (t[(cx + i) .. ":" .. (cy + j)] or 0) >= TRAIL_MIN then return OFF_TRAIL end
      end
    end
  end
  return 1
end

-- Whether any trail, near-trail or bad cell could fall inside a box (for the engine's hazard check).
function Trails:Charged(c, minX, minY, maxX, maxY)
  local cells, bad = self.store.cells[c], self.store.bad[c]
  if not cells and not bad then return false end
  local pad = NEAR * CELL
  local x0, y0 = math.floor((minX - pad) / CELL), math.floor((minY - pad) / CELL)
  local x1, y1 = math.floor((maxX + pad) / CELL), math.floor((maxY + pad) / CELL)
  for _, t in ipairs({ cells or {}, bad or {} }) do
    for k in pairs(t) do
      local cx, cy = k:match("^(%-?%d+):(%-?%d+)$")
      cx, cy = tonumber(cx), tonumber(cy)
      if cx and cx >= x0 and cx <= x1 and cy >= y0 and cy <= y1 then return true end
    end
  end
  return false
end

function Trails:Count(c)
  local n, trail = 0, 0
  for _, v in pairs(self.store.cells[c] or {}) do
    n = n + 1
    if v >= TRAIL_MIN then trail = trail + 1 end
  end
  return n, trail
end

-- Sharing ----------------------------------------------------------------------------------------
-- Messages: "W|c|k1,k2,..." walked cells, "B|c|k1,..." bad cells. Each under 255 bytes.
function Trails:TakeMessages(maxLen)
  maxLen = maxLen or 240
  local out, groups = {}, {}
  for _, p in ipairs(self.pending) do
    local g = (p.bad and "B" or "W") .. "|" .. p[1]
    groups[g] = groups[g] or {}
    table.insert(groups[g], p[2])
  end
  self.pending = {}
  for head, keys in pairs(groups) do
    local msg = head .. "|"
    local first = true
    for _, k in ipairs(keys) do
      if #msg + #k + 1 > maxLen then
        out[#out + 1] = msg
        msg, first = head .. "|", true
      end
      msg = msg .. (first and "" or ",") .. k
      first = false
    end
    if not first then out[#out + 1] = msg end
  end
  return out
end

-- Apply a received message. Returns the number of cells taken, or nil if malformed.
function Trails:Receive(msg)
  local kind, c, list = msg:match("^([WB])|(%-?%d+)|([%-%d:,]+)$")
  c = tonumber(c)
  if not kind or not c then return nil end
  local n = 0
  for k in list:gmatch("[^,]+") do
    if k:match("^%-?%d+:%-?%d+$") then
      if kind == "W" then self:Visit(c, k, false) else
        local b = self.store.bad[c]
        if not b then b = {}; self.store.bad[c] = b end
        b[k] = true
      end
      n = n + 1
      if n >= 60 then break end
    end
  end
  return n
end

return Trails
