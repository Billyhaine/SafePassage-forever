-- SafePassage: the few hooks Shortest Path Forever's walking engine (Vendor/ShortestPathForever) expects from
-- its own addon. Loaded before the vendored files.
local _, ns = ...

ns.core = ns.core or {
  RecordError = function(what, err)
    if ns.Print then ns.Print(("walking search error (%s): %s"):format(tostring(what), tostring(err))) end
  end,
  SafeCall = function(_, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok and geterrorhandler then geterrorhandler()(err) end
  end,
}
