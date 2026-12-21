-- Trails unit tests. Run from the addon folder: lua5.1 tests/trails_spec.lua
local ns = {}
assert(loadfile("Trails.lua"))("SafePassage", ns)
local T = ns.Trails
local passed, failed = 0, 0
local function check(name, cond, detail)
  if cond then passed = passed + 1; print("ok   " .. name)
  else failed = failed + 1; print("FAIL " .. name .. (detail and (" -- " .. tostring(detail)) or "")) end
end

-- A walk along y = 0 from x = 0 to 400 yards, sampled every 10 yards.
local function walk(tr, c, y)
  for x = 0, 400, 10 do tr:Sample(c, x, y) end
  return tr:EndTrack()
end

do
  local tr = T.new({})
  local n = walk(tr, 1, 0)
  check("a walk records cells", n >= 10, n)
  check("one walk is not yet a trail", not tr:IsTrail(1, T.key(200, 0)))
  walk(tr, 1, 0)
  check("two walks make a trail", tr:IsTrail(1, T.key(200, 0)))
  check("on trail costs 1", tr:Factor(1, 200, 5) == 1)
  check("just off trail costs more", tr:Factor(1, 200, 100) > 1, tr:Factor(1, 200, 100))
  check("far from any trail costs 1", tr:Factor(1, 200, 2000) == 1)
  check("other continent unaffected", tr:Factor(0, 200, 5) == 1)
end

do
  local tr = T.new({})
  tr:Sample(1, 0, 0); tr:Sample(1, 3, 0)
  check("standing about records nothing", tr:EndTrack() == 0)
  -- a jump of 300 yards between samples fills the cells in between
  tr:Sample(1, 0, 0); tr:Sample(1, 300, 0); tr:Sample(1, 310, 0)
  tr:EndTrack()
  local cells = tr:Count(1)
  check("gaps between samples are filled", cells >= 7, cells)
end

do
  local tr = T.new({})
  tr:MarkBad(1, 100, 100, true)
  check("bad cell costs the maximum", tr:Factor(1, 105, 110) == 6)
  walk(tr, 1, 0); walk(tr, 1, 0)
  local msgs = tr:TakeMessages()
  local w, b = 0, 0
  for _, m in ipairs(msgs) do
    check("message under 255 bytes", #m < 255, #m)
    if m:sub(1, 1) == "W" then w = w + 1 else b = b + 1 end
  end
  check("walked and bad cells both queued", w >= 1 and b == 1, w .. "/" .. b)
  check("queue empties after taking", #tr:TakeMessages() == 0)

  local other = T.new({})
  local got = 0
  for _, m in ipairs(msgs) do got = got + (other:Receive(m) or 0) end
  check("receiver takes the cells", got > 10, got)
  check("receiver avoids the bad cell", other:Factor(1, 105, 110) == 6)
  check("receiver now has the trail", other:IsTrail(1, T.key(200, 0)))
  check("malformed message ignored", other:Receive("W|x|1:2") == nil and other:Receive("W|1|<script>") == nil)
  check("received cells are not re-shared", #other:TakeMessages() == 0)
end

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
