--!nonstrict
-- Noctalia gives every plugin callback 25 ms of CPU and checks it at each Luau call and loop
-- back-edge with a clock_gettime syscall, so Luau runs far slower there than here. These
-- tests count call and line events per host callback (a proxy for those checks) and fail
-- when one callback's work grows with the library size.
local stub = T.stub
local LIB = "/home/test/Pictures/Wallpapers"

local meter = { current = nil, counts = {}, events = 0 }

-- Only plugin code counts: the stub's JSON and helpers are native code in Noctalia.
local byFn = {}
local function hook()
  if meter.current == nil then
    return
  end
  local info = debug.getinfo(2, "S")
  if info == nil or string.find(info.short_src, "wallpaper-station", 1, true) == nil then
    return
  end
  meter.events = meter.events + 1
  if os.getenv("BUDGET_FUNCS") then
    local k = info.short_src .. ":" .. tostring(info.linedefined)
    byFn[k] = (byFn[k] or 0) + 1
  end
end

-- Hooks are per coroutine and jobs run in coroutines: every new one gets the hook too.
local realCreate = coroutine.create
local function hookedCreate(fn)
  local co = realCreate(fn)
  debug.sethook(co, hook, "cl")
  return co
end

-- Runs fn as one host callback and records its event count under `name`.
local function callback(name, fn, ...)
  if meter.current ~= nil then
    return fn(...)
  end
  meter.current = name
  meter.events = 0
  byFn = {}
  coroutine.create = hookedCreate
  debug.sethook(hook, "cl")
  local results = table.pack(xpcall(fn, debug.traceback, ...))
  debug.sethook()
  coroutine.create = realCreate
  local n = meter.events
  meter.current = nil
  local prev = meter.counts[name]
  if prev == nil or n > prev then
    meter.counts[name] = n
    meter.worstBreakdown = meter.worstBreakdown or {}
    meter.worstBreakdown[name] = byFn
    if os.getenv("BUDGET_FUNCS") and name == "update" then
      local sum = 0
      for _, v in pairs(byFn) do sum = sum + v end
      print("new max", name, n, "breakdown sum", sum)
    end
  end
  byFn = {}
  if not results[1] then
    error(results[2], 0)
  end
  return table.unpack(results, 2, results.n)
end

local function scanText(n)
  local lines = {}
  for i = 1, n do
    local sub = i % 3 == 0 and "Anime" or (i % 3 == 1 and "Nature" or "Misc")
    local path = string.format("%s/%s/img%05d.%s", LIB, sub, i, i % 10 == 0 and "gif" or "jpg")
    stub.fs[path] = { content = "img" }
    table.insert(lines, string.format("%d.0\t%d\t%s", 1000 + i, 5000 + i, path))
  end
  return table.concat(lines, "\n") .. "\n"
end

-- The stub's JSON is Lua; Noctalia's is native. Running it with the hook off keeps these
-- tests fast (it is never counted either way).
local function unhooked(fn)
  return function(...)
    local h, m = debug.gethook()
    debug.sethook()
    local r = table.pack(fn(...))
    if h then
      debug.sethook(h, m)
    end
    return table.unpack(r, 1, r.n)
  end
end

local function boot(n)
  local realJson = noctalia.json
  noctalia.json = { encode = unhooked(realJson.encode), decode = unhooked(realJson.decode) }
  stub.commands = { find = true, ffmpeg = true, ffprobe = true }
  stub.dirs[LIB] = true
  stub.config.library_folders = { LIB }
  local text = scanText(n)
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "sh" and string.find(argv[2] or "", "scan.sh", 1, true) then
      stub.fs[argv[3]] = { content = text }
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  -- Every async delivery is its own host callback.
  local realFlush = stub.flush
  stub.flush = function(limit)
    limit = limit or 1000
    local done = 0
    while #stub.queue > 0 and done < limit do
      local item = table.remove(stub.queue, 1)
      callback("async", item)
      done = done + 1
    end
    return done
  end
  local env = callback("load", T.entry, "core.luau")
  env.wallpaperStation.env = env
  return env, env.wallpaperStation, function()
    stub.flush = realFlush
    noctalia.json = realJson
  end
end

local function settle(env, ticks)
  for _ = 1, ticks do
    stub.flush()
    callback("update", env.update)
    stub.flush()
    stub.advance(100)
  end
end

local function runScan(n)
  meter.counts = {}
  local t0 = os.clock()
  local env, core, restore = boot(n)
  settle(env, 3)
  if os.getenv("BUDGET_TIME") then print("boot", os.clock() - t0, #core.jobs.list) end
  callback("ipc", env.onIpc, "rescan", "")
  local samples = {}
  if os.getenv("BUDGET_SAMPLE") then
    local realCreate2 = coroutine.create
    local function sampler()
      local info = debug.getinfo(2, "Sl")
      if info then
        local k = info.short_src .. ":" .. tostring(info.currentline)
        samples[k] = (samples[k] or 0) + 1
      end
    end
    debug.sethook(sampler, "", 1000)
    coroutine.create = function(fn) local co = realCreate2(fn); debug.sethook(co, sampler, "", 1000); return co end
  end
  for i = 1, 8 do
    settle(env, 50)
    if os.getenv("BUDGET_TIME") then
      local keys = {}
      for _, j in ipairs(core.jobs.list) do table.insert(keys, j.key) end
      print("scan", i * 50, os.clock() - t0, #core.library.items, core.library.scanning, table.concat(keys, ","), "timers", core.timers.pending(), "log", #stub.log, "hist", #core.state.data.history, "waiting", tostring(core.station.waiting), "deferred", tostring(core.station.deferred ~= nil))
    end
  end
  if os.getenv("BUDGET_SAMPLE") then
    debug.sethook()
    local list = {}
    for k, v in pairs(samples) do table.insert(list, { k, v }) end
    table.sort(list, function(a, b) return a[2] > b[2] end)
    for i = 1, 15 do if list[i] then print("sample", list[i][2], list[i][1]) end end
  end
  -- A UI asking for the first page, as the grid does on open.
  callback("state watch", noctalia.state.set, "cmd", { id = "g:1", sender = "grid", verb = "query", args = { tab = "local", offset = 0, limit = 120, sort = "name" } })
  settle(env, 150)
  callback("state watch", noctalia.state.set, "cmd", { id = "g:2", sender = "grid", verb = "query", args = { tab = "local", offset = 0, limit = 120, text = "img0", sort = "date" } })
  settle(env, 150)
  restore()
  local worst, worstName = 0, nil
  for name, c in pairs(meter.counts) do
    if c > worst then
      worst, worstName = c, name
    end
  end
  return core, worst, worstName, meter.counts
end

T.test("profile: callback cost by library size", function()
  if os.getenv("BUDGET_PROFILE") == nil then
    return
  end
  if os.getenv("BUDGET_ROTATION") then
    stub.config.rotation_enabled = true
    stub.config.scope = "per-monitor"
  end
  for _, n in ipairs(os.getenv("BUDGET_N") and { tonumber(os.getenv("BUDGET_N")) } or { 50, 100, 400, 1600 }) do
    local core, worst, name, counts = runScan(n)
    local parts = {}
    for k, v in pairs(counts) do
      table.insert(parts, k .. "=" .. v)
    end
    table.sort(parts)
    if os.getenv("BUDGET_FUNCS") then
      local list = {}
      for k, v in pairs((meter.worstBreakdown or {}).update or {}) do table.insert(list, { k, v }) end
      table.sort(list, function(a, b) return a[2] > b[2] end)
      for i = 1, 25 do if list[i] then print(list[i][2], list[i][1]) end end
      byFn = {}
    end
    print(string.format("n=%5d items=%5d worst=%8d (%s)  %s", n, #core.library.items, worst, tostring(name), table.concat(parts, " ")))
  end
end)

-- About half of what fails on the live machine (49 files passed, 80 failed: roughly
-- 6,000 to 10,000 plugin events per callback before slicing).
local CALLBACK_LIMIT = 4000
-- Script load has a 100 ms budget instead of 25 ms.
local LOAD_LIMIT = 12000

T.test("a 5000-file library scans, queries and rotates without any callback growing with it", function()
  stub.config.rotation_enabled = true
  stub.config.scope = "per-monitor"
  local core, _, _, counts = runScan(5000)
  local scanBreakdown = meter.worstBreakdown or {}
  meter.worstBreakdown = {}
  T.eq(#core.library.items, 5000, "the scan finished")
  T.eq(core.library.scanning, false)
  T.eq(stub.state["result:grid"].total, 5000, "the text query (img0 matches all) was published")
  T.eq(#stub.state["result:grid"].items, 120)
  local before = #stub.calls("setWallpaper")
  meter.counts = {}
  local env = core.env
  callback("ipc", env.onIpc, "next", "")
  settle(env, 40)
  T.ok(#stub.calls("setWallpaper") > before, "rotation applied a pick")
  if os.getenv("BUDGET_FUNCS") then
    for cb, n in pairs(counts) do print("count", cb, n) end
    local list = {}
    for k, v in pairs(scanBreakdown.update or {}) do table.insert(list, { k, v }) end
    table.sort(list, function(a, b) return a[2] > b[2] end)
    for i = 1, 20 do if list[i] then print(list[i][2], list[i][1]) end end
  end
  for cb, n in pairs(counts) do
    local limit = cb == "load" and LOAD_LIMIT or CALLBACK_LIMIT
    T.ok(n <= limit, cb .. " used " .. n .. " events (limit " .. limit .. ")")
  end
  for cb, n in pairs(meter.counts) do
    T.ok(n <= CALLBACK_LIMIT, "rotation: " .. cb .. " used " .. n .. " events")
  end
end)

T.test("a scan job that fails leaves the library usable and the next rescan works", function()
  local env, core, restore = boot(200)
  settle(env, 3)
  env.onIpc("rescan", "")
  -- Breaks the merge step of this scan only.
  core.library.roots = 5
  settle(env, 50)
  T.eq(core.library.scanning, false, "not stuck scanning")
  T.ok(core.library.scanError ~= nil)
  env.onIpc("rescan", "")
  settle(env, 50)
  restore()
  T.eq(core.library.scanning, false)
  T.eq(#core.library.items, 200, "the second scan worked")
end)

-- Typing in a large library: each keystroke is a new query. The sorted list is built once,
-- then every text change only filters it, so results come back in a few ticks.
T.test("typing a search in a 3400-file library answers each keystroke in a few ticks", function()
  local env, core, restore = boot(3400)
  settle(env, 3)
  env.onIpc("rescan", "")
  settle(env, 400)
  T.eq(#core.library.items, 3400)
  local reqId = 0
  local function ask(text)
    reqId = reqId + 1
    meter.counts = {}
    callback("state watch", noctalia.state.set, "cmd", { id = "t:" .. reqId, sender = "grid", verb = "query",
      args = { reqId = reqId, tab = "local", offset = 0, limit = 24, text = text, sort = "name" } })
    local ticks = 0
    while (stub.state["result:grid"] or {}).reqId ~= reqId and ticks < 500 do
      settle(env, 1)
      ticks = ticks + 1
      if os.getenv("BUDGET_JOBS") and ticks % 10 == 0 then
        local keys = {}
        for _, j in ipairs(core.jobs.list) do table.insert(keys, j.key) end
        print("tick", ticks, table.concat(keys, ","))
      end
    end
    if os.getenv("BUDGET_FUNCS") then
      local list = {}
      for k, v in pairs((meter.worstBreakdown or {}).update or {}) do table.insert(list, { k, v }) end
      table.sort(list, function(a, b) return a[2] > b[2] end)
      for i = 1, 12 do if list[i] then print(text, list[i][2], list[i][1]) end end
    end
    for cb, n in pairs(meter.counts) do
      T.ok(n <= CALLBACK_LIMIT, text .. ": " .. cb .. " used " .. n .. " events")
    end
    return ticks, stub.state["result:grid"].total
  end
  ask("")
  -- Ticks are 16 ms apart while jobs run. The first text pays for building each item's
  -- search text once; later texts filter at most the whole list; repeated texts (Backspace,
  -- clearing) come from the cache.
  local limits = { i = 45, im = 20, img = 20, img0 = 20, img00 = 20, img001 = 20 }
  local seen = {}
  local ticks, total
  for _, text in ipairs({ "i", "im", "img", "img0", "img00", "img001", "img00", "" }) do
    ticks, total = ask(text)
    if os.getenv("BUDGET_TIME") then print(text, ticks, total) end
    local limit = (seen[text] or text == "") and 3 or limits[text]
    seen[text] = true
    T.ok(ticks <= limit, "'" .. text .. "' took " .. ticks .. " ticks (limit " .. limit .. ")")
  end
  T.eq(total, 3400, "clearing the text shows everything again")
  ticks, total = ask("img001")
  T.eq(total, 100, "img00100 to img00199")
  restore()
end)
