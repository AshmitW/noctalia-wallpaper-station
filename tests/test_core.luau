--!nonstrict
local stub = T.stub

local LIB = "/home/test/Pictures/Wallpapers"

local function seedLibrary(n)
  local items = {}
  for i = 1, n do
    local portrait = i % 5 == 0
    table.insert(items, {
      path = string.format("%s/img%02d.jpg", LIB, i), mtime = i, size = 1000,
      width = portrait and 1080 or 2560, height = portrait and 1920 or 1440,
    })
    stub.fs[items[#items].path] = { content = "img" }
  end
  stub.fs["/data/library.json"] = { content = noctalia.json.encode({ schema = 1, scannedMs = 1, items = items }) }
  stub.dirs[LIB] = true
end

local function boot(config)
  stub.commands = { find = true, ffmpeg = true, ffprobe = true, hyprctl = true }
  for k, v in pairs(config or {}) do
    stub.config[k] = v
  end
  local env = T.entry("core.luau")
  return env, env.wallpaperStation
end

local function settle(env, ms)
  local elapsed = 0
  while elapsed < (ms or 1000) do
    stub.flush()
    env.update()
    stub.flush()
    stub.advance(50)
    elapsed = elapsed + 50
  end
end

T.test("boot publishes status, deps and current", function()
  seedLibrary(6)
  local env = boot({ rotation_enabled = true })
  settle(env, 200)
  local status = stub.state.status
  T.ok(status ~= nil, "status published")
  T.eq(status.libraryCount, 6)
  T.eq(stub.state.deps.renderer, "noctalia", "no awww installed")
  T.eq(status.preset, "local")
end)

T.test("scheduled change applies one item everywhere with the color source last", function()
  seedLibrary(6)
  local env, core = boot({ rotation_enabled = true, interval_minutes = 1 })
  settle(env, 200)
  stub.advance(61000)
  settle(env, 500)
  local sets = stub.calls("setWallpaper")
  T.eq(#sets, 2)
  T.eq(sets[1].a, "DP-5")
  T.eq(sets[2].a, "DP-6", "color source applied last")
  T.eq(sets[1].b, sets[2].b, "same image on both outputs")
  T.eq(#core.state.data.history, 1)
  T.ok(stub.state.status.nextChangeMs > stub.clock, "next change rescheduled")
end)

T.test("per-monitor scope picks a different, ratio-matched item per output", function()
  seedLibrary(10)
  local env = boot({ rotation_enabled = true, scope = "per-monitor" })
  settle(env, 200)
  env.onIpc("next", "")
  settle(env, 300)
  local sets = stub.calls("setWallpaper")
  T.eq(#sets, 2)
  T.ok(sets[1].b ~= sets[2].b, "different images")
  T.eq(sets[2].a, "DP-6")
  for _, s in ipairs(sets) do
    local n = tonumber(string.match(s.b, "img(%d+)"))
    T.ok(n % 5 ~= 0, "portrait images avoided while landscape ones exist")
  end
end)

T.test("per-monitor rotation never puts the portrait image on a landscape output, even when its size arrives late", function()
  local items = {}
  for i = 1, 9 do
    local p = string.format("%s/land%02d.jpg", LIB, i)
    table.insert(items, { path = p, mtime = i, size = 1000, width = 2560, height = 1440 })
    stub.fs[p] = { content = "img" }
  end
  local portrait = LIB .. "/tall.jpg"
  -- No size yet: the scan does not know it; the thumbnail fills it in later.
  table.insert(items, { path = portrait, mtime = 99, size = 1000 })
  stub.fs[portrait] = { content = "img" }
  stub.fs["/data/library.json"] = { content = noctalia.json.encode({ schema = 1, scannedMs = 1, items = items }) }
  stub.dirs[LIB] = true
  local env, core = boot({ rotation_enabled = true, scope = "per-monitor" })
  settle(env, 200)
  env.onIpc("next", "")
  settle(env, 300)
  core.library.get(portrait).width = 720
  core.library.get(portrait).height = 1280
  local before = #stub.calls("setWallpaper")
  for _ = 1, 20 do
    env.onIpc("next", "")
    settle(env, 300)
  end
  local sets = stub.calls("setWallpaper")
  T.ok(#sets - before >= 30, "changes happened: " .. (#sets - before))
  for i = before + 1, #sets do
    T.ok(sets[i].b ~= portrait, "portrait went to " .. tostring(sets[i].a))
  end
end)

T.test("a folder nobody has measured yet: rotation measures a pick before showing it", function()
  local items = {}
  for i = 1, 8 do
    for _, kind in ipairs({ "wide", "tall" }) do
      local p = string.format("%s/%s%02d.jpg", LIB, kind, i)
      table.insert(items, { path = p, mtime = i, size = 1000 })
      stub.fs[p] = { content = "img" }
    end
  end
  stub.fs["/data/library.json"] = { content = noctalia.json.encode({ schema = 1, scannedMs = 1, items = items }) }
  stub.dirs[LIB] = true
  -- The thumbnail pass reports each image's size on stderr.
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "ffmpeg" then
      local src, dest
      for i, a in ipairs(argv) do
        if a == "-i" then
          src = argv[i + 1]
        elseif a == "webp" and argv[i - 1] == "-f" then
          dest = argv[i + 1]
        end
      end
      if dest then
        stub.fs[dest] = { content = "thumb" }
        local size = string.find(src, "/tall", 1, true) and "1080x1920" or "2560x1440"
        return { exitCode = 0, stdout = "", stderr = "Stream #0:0: Video: mjpeg, yuvj420p, " .. size .. ", 1 fps\n" }
      end
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  local env, core = boot({ rotation_enabled = true, scope = "per-monitor" })
  -- Only the picks themselves get measured, not the background thumbnail pass.
  core.library.backfill = function()
    return 0
  end
  settle(env, 200)
  local before = #stub.calls("setWallpaper")
  for _ = 1, 10 do
    env.onIpc("next", "")
    settle(env, 300)
  end
  local sets = stub.calls("setWallpaper")
  T.ok(#sets - before >= 15, "changes happened: " .. (#sets - before))
  for i = before + 1, #sets do
    T.ok(string.find(sets[i].b, "/tall", 1, true) == nil, "portrait went to " .. tostring(sets[i].a))
  end
end)

T.test("Up next drops picks from a source that is no longer in use, and a stale queue is replaced at start", function()
  seedLibrary(6)
  noctalia.state.set("queue", { ["DP-6"] = { { id = "wallhaven:21j38m", kind = "wallhaven", state = "ready" } } })
  local env, core = boot({ rotation_enabled = true })
  T.eq(stub.state.queue["DP-6"], nil, "the earlier run's queue is gone")
  settle(env, 200)
  local q = core.station.queues["*"]
  table.insert(q, { item = { id = "wallhaven:abc123", kind = "wallhaven", source = "search:gone" }, state = "ready", path = "/x.jpg" })
  core.station.publishQueue()
  for _, e in ipairs(stub.state.queue["*"]) do
    T.ok(e.id ~= "wallhaven:abc123", "an item from a removed source is not shown")
  end
end)

T.test("on start every output not drawn by awww shows Noctalia's wallpaper, with or without a path", function()
  seedLibrary(3)
  stub.surfaces["DP-5"] = false
  stub.surfaces["DP-6"] = false
  stub.wallpapers["DP-5"] = nil
  local env = boot({})
  settle(env, 50)
  T.eq(stub.surfaces["DP-5"], true)
  T.eq(stub.surfaces["DP-6"], true)
end)

T.test("failed picks do not pile up in the queue", function()
  seedLibrary(6)
  local env, core = boot({ rotation_enabled = true })
  settle(env, 100)
  -- Every library file disappears: each pick fails as a missing file.
  for k in pairs(stub.fs) do
    if string.find(k, "/img", 1, true) then
      stub.fs[k] = nil
    end
  end
  for _ = 1, 20 do
    core.station.refill()
    settle(env, 20)
  end
  local q = core.station.queues["*"]
  T.ok(#q <= 4, "queue length " .. #q)
end)

T.test("dry run logs instead of applying", function()
  seedLibrary(3)
  local env = boot({ rotation_enabled = true, dry_run = true })
  settle(env, 200)
  env.onIpc("next", "")
  settle(env, 300)
  T.eq(#stub.calls("setWallpaper"), 0)
  local found = false
  for _, e in ipairs(stub.calls("log")) do
    if string.find(tostring(e.a), "[dry-run]", 1, true) then
      found = true
    end
  end
  T.ok(found, "dry-run log lines written")
end)

T.test("a due change waits while a window is fullscreen", function()
  seedLibrary(3)
  local fullscreen = true
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "hyprctl" then
      if argv[3] == "monitors" then
        return { exitCode = 0, stdout = '[{"name":"DP-6","activeWorkspace":{"id":1},"specialWorkspace":{"id":0}}]', stderr = "" }
      end
      return { exitCode = 0, stdout = string.format('[{"id":1,"hasfullscreen":%s}]', tostring(fullscreen)), stderr = "" }
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  local env, core = boot({ rotation_enabled = true, interval_minutes = 1 })
  settle(env, 500)
  stub.advance(61000)
  settle(env, 1000)
  T.eq(#stub.calls("setWallpaper"), 0)
  T.eq(stub.state.status.waiting, "fullscreen")
  fullscreen = false
  stub.emit("fullscreen", "0")
  settle(env, 1500)
  T.eq(#stub.calls("setWallpaper"), 2, "change runs once fullscreen ends")
end)

T.test("pause, resume and toggle over IPC", function()
  seedLibrary(3)
  local env, core = boot({ rotation_enabled = true, interval_minutes = 1 })
  settle(env, 100)
  env.onIpc("pause", "")
  T.eq(core.state.data.rotation.paused, true)
  stub.advance(61000)
  settle(env, 500)
  T.eq(#stub.calls("setWallpaper"), 0)
  T.eq(stub.state.status.waiting, "paused")
  env.onIpc("toggle-pause", "")
  settle(env, 3000)
  T.eq(#stub.calls("setWallpaper"), 2)
end)

T.test("prev returns to the previous wallpaper without a new history entry", function()
  seedLibrary(6)
  local env, core = boot({ rotation_enabled = true })
  settle(env, 100)
  env.onIpc("next", "")
  settle(env, 100)
  local first = stub.wallpapers["DP-6"]
  env.onIpc("next", "")
  settle(env, 100)
  T.ok(stub.wallpapers["DP-6"] ~= first)
  env.onIpc("prev", "")
  settle(env, 100)
  T.eq(stub.wallpapers["DP-6"], first)
  T.eq(#core.state.data.history, 2)
  env.onIpc("next", "")
  settle(env, 100)
  T.eq(#core.state.data.history, 2, "next after prev walks forward through history")
end)

T.test("settings change reschedules and rebuilds without restart", function()
  seedLibrary(3)
  local env, core = boot({ rotation_enabled = true, interval_minutes = 10 })
  settle(env, 100)
  local before = core.state.data.rotation.nextChangeMs
  stub.config.interval_minutes = 1
  env.onConfigChanged()
  T.ok(core.state.data.rotation.nextChangeMs < before)
end)

T.test("ui commands arrive through the cmd state key once", function()
  seedLibrary(3)
  local env, core = boot({ rotation_enabled = true })
  settle(env, 100)
  noctalia.state.set("cmd", { id = "grid:1:1", sender = "grid", verb = "pause", args = {} })
  T.eq(core.state.data.rotation.paused, true)
  core.state.data.rotation.paused = false
  noctalia.state.set("cmd", { id = "grid:1:1", sender = "grid", verb = "pause", args = {} })
  T.eq(core.state.data.rotation.paused, false, "duplicate id ignored")
end)

T.test("conflict with Noctalia rotation notifies at most once a day", function()
  seedLibrary(3)
  stub.settings["wallpaper.automation.enabled"] = true
  local env = boot({ rotation_enabled = true })
  stub.advance(61000)
  settle(env, 100)
  stub.advance(61000)
  settle(env, 100)
  local n = 0
  for _, note in ipairs(stub.notifications) do
    if note.title == "notify.conflict_title" then
      n = n + 1
      T.eq(#note.options.actions, 2)
    end
  end
  T.eq(n, 1)
end)

T.test("exit leaves awww drawing until the exit watcher stops it; the restore verb hands back", function()
  seedLibrary(3)
  local env = boot({})
  local mark = #stub.log
  env.onExit(0, "disable")
  for i = mark + 1, #stub.log do
    local e = stub.log[i]
    T.ok(e.kind ~= "setWallpaperEnabled", "no surface change in onExit")
    T.ok(e.kind ~= "run" or (type(e.a) == "table" and e.a[1] == "sh" and string.find(e.a[2], "exit-watch.sh", 1, true) ~= nil),
      "the only process is the exit watcher")
  end
  env.onIpc("restore", "")
  local last = stub.calls("run")
  T.eq(last[#last].a, { "awww", "kill", "-n", "wallpaper-station" })
end)

T.test("apply wallhaven:<id> fetches details, downloads, then applies", function()
  seedLibrary(2)
  stub.onHttp = function()
    return { ok = true, status = 200, body = T.fixture("wallhaven/wallpaper_detail.json") }
  end
  local env, core = boot({})
  settle(env, 100)
  env.onIpc("apply", "wallhaven:abc123")
  settle(env, 300)
  local http = stub.calls("http")
  T.ok(string.find(http[#http].a.url, "/w/abc123", 1, true) ~= nil)
  T.eq(#stub.calls("download"), 1)
  local sets = stub.calls("setWallpaper")
  T.eq(#sets, 2)
  T.ok(string.find(sets[2].b, "/wallhaven/full/", 1, true) ~= nil)
  T.eq(core.state.data.current["DP-6"].kind, "wallhaven")
end)

T.test("next with empty queues applies a remote pick once it is downloaded", function()
  seedLibrary(2)
  stub.onHttp = function(req)
    if string.find(req.url, "/search", 1, true) then
      return { ok = true, status = 200, body = T.fixture("wallhaven/search_toplist.json") }
    end
    return { ok = true, status = 200, body = T.fixture("wallhaven/wallpaper_detail.json") }
  end
  local env, core = boot({ rotation_enabled = true, scope = "per-monitor" })
  settle(env, 200)
  noctalia.state.set("cmd", { id = "g:1", sender = "grid", verb = "source-add", args = { kind = "search", query = "nature", wh = {} } })
  env.onIpc("preset", "wallhaven")
  env.onIpc("pause", "")
  stub.advance(61000)
  settle(env, 1500)
  -- A scope change rebuilds the queues, so `next` right after it finds them empty.
  core.station.queues = {}
  local before = #stub.calls("setWallpaper")
  env.onIpc("resume", "")
  env.onIpc("next", "")
  settle(env, 1500)
  local sets = stub.calls("setWallpaper")
  T.ok(#sets > before, "applied without waiting for the next tick")
  T.ok(string.find(sets[#sets].b, "/wallhaven/full/", 1, true) ~= nil)
end)

T.test("invalid wallhaven ids never reach the network", function()
  seedLibrary(2)
  local env = boot({})
  settle(env, 100)
  env.onIpc("apply", "wallhaven:../../etc")
  settle(env, 100)
  T.eq(#stub.calls("http"), 0)
end)

T.test("auto-save copies applied wallhaven images into the save folder", function()
  seedLibrary(2)
  stub.onHttp = function()
    return { ok = true, status = 200, body = T.fixture("wallhaven/wallpaper_detail.json") }
  end
  local env = boot({ auto_save = "wallhaven" })
  settle(env, 100)
  env.onIpc("apply", "wallhaven:abc123")
  settle(env, 300)
  local saved = false
  for path in pairs(stub.fs) do
    if string.match(path, "/Pictures/Wallpapers/Wallhaven/wallhaven%-%w+%.jpg$") then
      saved = true
    end
  end
  T.ok(saved, "saved into the save folder")
end)

T.test("selftest reports every check and notifies a summary", function()
  seedLibrary(2)
  stub.onHttp = function()
    return { ok = true, status = 200, body = '{"data":[],"meta":{}}' }
  end
  local env, core = boot({})
  settle(env, 100)
  env.onIpc("selftest", "")
  settle(env, 300)
  local report = core.selftestReport
  T.ok(report ~= nil)
  local names = {}
  for _, c in ipairs(report.checks) do
    names[c.name] = c
  end
  for _, n in ipairs({ "dependencies", "cache writable", "state file", "outputs", "compositor events", "noctalia rotation", "awww namespace", "wallhaven" }) do
    T.ok(names[n] ~= nil, "check " .. n)
  end
  T.ok(names.wallhaven.ok)
  T.eq(stub.state.status.selftest.summary, report.summary)
  local found = false
  for _, n in ipairs(stub.notifications) do
    if n.title == "notify.selftest_title" then
      found = true
    end
  end
  T.ok(found)
  T.eq(#stub.calls("http"), 1, "one wallhaven request")
end)

T.test("selftest flags other wallpaper tools and the status screen refreshes the awww check", function()
  local selftest = T.plugin("lib/selftest.luau")
  T.eq(selftest.otherWallpaperTools(table.concat({
    "101 awww-daemon -n wallpaper-station --no-cache -q",
    "102 awww-daemon",
    "103 /usr/bin/awww-daemon --namespace awwwall",
    "104 hyprpaper",
    "105 nvim notes-about-hyprpaper.md",
  }, "\n")), { "awww (default namespace)", "awww (namespace awwwall)", "hyprpaper" })
  T.eq(selftest.otherWallpaperTools(""), {})

  seedLibrary(2)
  stub.onHttp = function()
    return { ok = true, status = 200, body = '{"data":[],"meta":{}}' }
  end
  local awwwUp = false
  stub.onRun = function(argv)
    if argv[1] == "pgrep" then
      return { exitCode = 0, stdout = "77 awww-daemon\n", stderr = "" }
    elseif argv[1] == "awww" and argv[2] == "query" then
      return { exitCode = awwwUp and 0 or 1, stdout = "[]", stderr = "" }
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  local env, core = boot({ renderer = "hybrid" })
  stub.commands.pgrep = true
  stub.commands.awww = true
  stub.commands["awww-daemon"] = true
  core.refreshDeps()
  settle(env, 100)
  env.onIpc("selftest", "")
  settle(env, 300)
  local names = {}
  for _, c in ipairs(core.selftestReport.checks) do
    names[c.name] = c
  end
  T.eq(names["other wallpaper tools"].ok, false)
  T.eq(names["other wallpaper tools"].warn, true)
  T.eq(names["awww namespace"].detail, "idle (no GIF shown)", "not running is normal with no GIF")
  T.eq(names["awww namespace"].warn, nil)
  awwwUp = true
  noctalia.state.set("cmd", { id = "g:1", sender = "grid", verb = "selftest-refresh", args = {} })
  settle(env, 300)
  for _, c in ipairs(core.selftestReport.checks) do
    if c.name == "awww namespace" then
      T.eq(c.detail, "reachable", "refreshed without a new full run")
    end
  end
  T.ok(core.selftestReport.refreshedAt ~= nil)
end)

T.test("the freeze setting passes only the fullscreen outputs to the renderer", function()
  seedLibrary(3)
  local env, core = boot({ pause_gifs_fullscreen = true })
  settle(env, 100)
  core.compositor.setState({ any = true, perOutput = { ["DP-6"] = true, ["DP-5"] = false } })
  T.eq(core.renderer.freezeWanted, { ["DP-6"] = true })
  core.compositor.setState({ any = false, perOutput = { ["DP-6"] = false, ["DP-5"] = false } })
  T.eq(core.renderer.freezeWanted, {})
  stub.config.pause_gifs_fullscreen = false
  core.compositor.setState({ any = true, perOutput = { ["DP-6"] = true } })
  T.eq(core.renderer.freezeWanted, {}, "setting off: nothing freezes")
end)

T.test("Up next gets a head for every monitor before a second entry for any", function()
  seedLibrary(12)
  local env, core = boot({ rotation_enabled = true, scope = "per-monitor", prefetch_count = 2 })
  settle(env, 100)
  core.station.queues = {}
  local order = {}
  local realPrepare = core.station.prepare
  core.station.prepare = function(slot, entry)
    table.insert(order, slot)
    return realPrepare(slot, entry)
  end
  core.station.refill()
  local function count(slot)
    return #(core.station.queues[slot] or {})
  end
  settle(env, 300)
  T.eq(#order, 4)
  T.ok(order[1] ~= order[2], "the first two picks go to different monitors: " .. table.concat(order, ","))
  T.eq({ count("DP-5"), count("DP-6") }, { 2, 2 })
end)

T.test("changing a Wallhaven browse default applies it even after the panel saved a query", function()
  seedLibrary(2)
  local env, core = boot({})
  core.state.data.ui.query = { tab = "wallhaven", text = "", wh = { sfw = true, sketchy = false, nsfw = false, sorting = "toplist", categories = "111", topRange = "1M" } }
  stub.config.sorting_default = "date_added"
  stub.config.browse_purity_default = "sfw_sketchy"
  env.onConfigChanged()
  local wh = core.state.data.ui.query.wh
  T.eq(wh.sorting, "date_added")
  T.eq(wh.sketchy, true)
  T.eq(stub.state.ui.query.wh.sorting, "date_added", "published to the panel")
end)

T.test("Turn off Noctalia rotation runs Noctalia's config-set only when clicked", function()
  seedLibrary(2)
  local env = boot({ rotation_enabled = true })
  settle(env, 100)
  local function configSets()
    local n = 0
    for _, e in ipairs(stub.calls("run")) do
      if type(e.a) == "table" and e.a[1] == "noctalia" and e.a[3] == "config-set" then
        n = n + 1
      end
    end
    return n
  end
  T.eq(configSets(), 0)
  env.onConflictAction("turn_off")
  stub.flush()
  T.eq(configSets(), 1)
  local n = stub.calls("notify")
  T.eq(n[#n].a, "notify.conflict_fixed_title")
end)

T.test("restore and the self-test never change Noctalia's own settings", function()
  seedLibrary(2)
  stub.commands.pgrep = true
  local env = boot({ rotation_enabled = true })
  settle(env, 100)
  env.onIpc("selftest", "")
  settle(env, 300)
  env.onIpc("restore", "")
  settle(env, 300)
  for _, e in ipairs(stub.calls("run")) do
    T.ok(not (type(e.a) == "table" and e.a[1] == "noctalia"), "no noctalia command run: " .. (type(e.a) == "table" and table.concat(e.a, " ") or ""))
  end
end)

T.test("Q6: next on a monitor whose picture is still downloading says so, and shows it when ready", function()
  seedLibrary(4)
  local env, core = boot({ rotation_enabled = true, scope = "per-monitor" })
  settle(env, 100)
  -- Only a Wallhaven pick is available for DP-6, and its download takes a while.
  core.station.queues["DP-6"] = {}
  local held = {}
  stub.onDownload = function()
    return true
  end
  stub.holdImages = held
  for _, src in ipairs(core.state.data.rotation.sources) do
    src.enabled = src.kind == "picks"
  end
  core.state.data.rotation.preset = "custom"
  table.insert(core.state.data.picks, { id = "wallhaven:abc123", kind = "wallhaven", whId = "abc123", width = 2560, height = 1440,
    url = "https://w.wallhaven.cc/full/ab/wallhaven-abc123.jpg", ext = "jpg" })
  env.onIpc("next", "DP-6")
  settle(env, 200)
  T.eq(core.station.statusView().waiting, "preparing", "the footer says it is preparing")
  stub.advance(1600)
  env.update()
  local n = stub.calls("notify")
  T.eq(n[#n].a, "notify.preparing_title", "and a notification after a moment")
  stub.holdImages = nil
  for _, f in ipairs(held) do
    f(true)
  end
  settle(env, 300)
  T.ok(core.state.data.current["DP-6"] and core.state.data.current["DP-6"].id == "wallhaven:abc123", "applied once downloaded")
  T.eq(core.station.statusView().waiting, nil)
end)

T.test("Q7: rescan while a scan runs says Already scanning, not an error", function()
  seedLibrary(4)
  stub.dirs[LIB] = true
  local env, core = boot({})
  settle(env, 100)
  core.rescan()
  T.ok(core.library.scanning, "a scan is running")
  local before = #stub.calls("notifyError")
  env.onIpc("rescan", "")
  local e = stub.calls("notifyError")
  for i = before + 1, #e do
    local c = e[i]
    T.ok(c.a ~= "notify.scan_failed_title", "no failure notification: " .. tostring(c.b))
  end
  local n = stub.calls("notify")
  T.eq(n[#n].a, "notify.scan_running_title")
  settle(env, 200)
  T.ok(not core.library.scanning)
end)

T.test("R2: never acts on what is on screen while the next picture is still being drawn", function()
  seedLibrary(8)
  local env, core = boot({ rotation_enabled = true, scope = "per-monitor" })
  settle(env, 100)
  env.onIpc("next", "DP-5")
  settle(env, 300)
  local shown = core.state.data.current["DP-5"]
  T.ok(shown ~= nil, "DP-5 shows something")
  -- From here on, drawing is slow: applies are held until released.
  local held = {}
  local realApply = core.renderer.applyMany
  core.renderer.applyMany = function(items, done)
    table.insert(held, function()
      realApply(items, done)
    end)
  end
  env.onIpc("never", "DP-5")
  settle(env, 300)
  T.eq(core.state.data.current["DP-5"].id, shown.id, "current is still what is on screen")
  T.eq(core.station.statusView().waiting, "preparing", "the footer says a change is on its way")
  env.onIpc("unhide", "all")
  env.onIpc("never", "DP-5")
  settle(env, 300)
  T.ok(core.state.data.never[shown.id], "the second never hid the picture on screen again")
  core.renderer.applyMany = realApply
  for _, f in ipairs(held) do
    f()
  end
  settle(env, 300)
  T.ok(core.state.data.current["DP-5"].id ~= shown.id, "the new picture is current once drawn")
  T.eq(core.station.statusView().waiting, nil)
end)

T.test("S3: apply with a missing file says File not found", function()
  seedLibrary(2)
  local env = boot({})
  settle(env, 100)
  local before = #stub.calls("setWallpaper")
  env.onIpc("apply", "/nonexistent.jpg")
  settle(env, 100)
  local e = stub.calls("notify")
  T.ok(#e > 0, "a notification")
  T.eq({ e[#e].a, e[#e].b }, { "notify.file_not_found_title", "/nonexistent.jpg" })
  T.eq(#stub.calls("setWallpaper"), before, "nothing applied")
end)

-- One boot per test: the stubbed host is reset between tests only.
for _, outcome in ipairs({ "fail", "dropped" }) do
  T.test("S5: Preparing ends when the pending download " .. (outcome == "fail" and "fails" or "is dropped from its queue"), function()
    seedLibrary(4)
    local env, core = boot({ rotation_enabled = true, scope = "per-monitor" })
    settle(env, 100)
    core.station.queues["DP-6"] = {}
    local held = {}
    stub.holdImages = held
    for _, src in ipairs(core.state.data.rotation.sources) do
      src.enabled = src.kind == "picks"
    end
    core.state.data.rotation.preset = "custom"
    local wh = outcome == "fail" and "abc123" or "abc124"
    table.insert(core.state.data.picks, { id = "wallhaven:" .. wh, kind = "wallhaven", whId = wh, width = 2560, height = 1440,
      url = "https://w.wallhaven.cc/full/ab/wallhaven-" .. wh .. ".jpg", ext = "jpg" })
    env.onIpc("next", "DP-6")
    settle(env, 200)
    local waiting = core.station.statusView().waiting
    if outcome == "fail" then
      for _, f in ipairs(held) do
        f(false)
      end
    else
      core.station.queues = {}
    end
    stub.holdImages = nil
    T.eq(waiting, "preparing", outcome .. ": preparing while downloading")
    settle(env, 300)
    T.eq(core.station.statusView().waiting, nil, outcome .. ": nothing left to wait for")
  end)
end

T.test("S24: next on one monitor only refills that monitor's queue", function()
  seedLibrary(12)
  local env, core = boot({ rotation_enabled = true, scope = "per-monitor", prefetch_count = 2 })
  settle(env, 600)
  local st = core.station
  local real = st.pickFor
  local picks = {}
  st.pickFor = function(slot, ...)
    picks[slot] = (picks[slot] or 0) + 1
    return real(slot, ...)
  end
  env.onIpc("next", "DP-6")
  settle(env, 600)
  st.pickFor = real
  T.ok((picks["DP-6"] or 0) >= 1, "DP-6 refilled")
  for slot, n in pairs(picks) do
    if slot ~= "DP-6" then
      T.eq(n, 0, slot .. " was not re-picked")
    end
  end
end)

T.test("S24: a monitor that changes shape drops only its own queue", function()
  seedLibrary(12)
  local env, core = boot({ rotation_enabled = true, scope = "per-monitor", prefetch_count = 2 })
  settle(env, 600)
  local st = core.station
  local kept, old5 = st.queues["DP-6"], st.queues["DP-5"]
  T.ok(kept ~= nil and #kept > 0 and old5 ~= nil, "both have a queue")
  for _, o in ipairs(stub.outputsList) do
    if o.name == "DP-5" then
      o.width, o.height = o.height, o.width
    end
  end
  env.onOutputsChanged()
  T.ok(st.queues["DP-6"] == kept, "DP-6 keeps its queue")
  T.ok(st.queues["DP-5"] ~= old5, "DP-5 starts over")
end)

T.test("S4: taken out of plugins.enabled while still running, the core stops and hands back", function()
  seedLibrary(4)
  stub.settings["plugins.enabled"] = { "ashmitw/wallpaper-station", "noctalia/wallhaven" }
  local env, core = boot({ rotation_enabled = true })
  settle(env, 200)
  core.renderer.owned["DP-6"] = "/w/a.gif"
  noctalia.setWallpaperEnabled("DP-6", false)
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "pgrep" then
      return { exitCode = 1, stdout = "", stderr = "" }
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  stub.settings["plugins.enabled"] = { "noctalia/wallhaven" }
  env.onConfigChanged()
  T.eq(core.disabled, true)
  local sets = #stub.calls("setWallpaper")
  settle(env, 4000)
  local kill = false
  for _, e in ipairs(stub.calls("run")) do
    if type(e.a) == "table" and e.a[1] == "awww" and e.a[2] == "kill" then
      kill = true
    end
  end
  T.ok(kill, "awww stopped")
  T.eq(stub.surfaces["DP-6"], true, "Noctalia shows DP-6 again, as no other tool runs")
  env.onIpc("next", "")
  settle(env, 200)
  T.eq(#stub.calls("setWallpaper"), sets, "no rotation while switched off")
  stub.settings["plugins.enabled"] = { "ashmitw/wallpaper-station" }
  env.onConfigChanged()
  T.eq(core.disabled, false, "back on when enabled again")
end)

T.test("T1: next while Wallhaven results are still loading says Preparing, then applies once they arrive", function()
  seedLibrary(4)
  local held = {}
  local realHttp = noctalia.http
  noctalia.http = function(req, cb)
    table.insert(held, function()
      cb({ ok = true, status = 200, body = T.fixture("wallhaven/search_toplist.json") })
    end)
    return true
  end
  local env, core = boot({ rotation_enabled = true, scope = "per-monitor", min_resolution = "", ratios = "" })
  settle(env, 200)
  core.run({ verb = "save-search", args = { query = "", wh = {} } })
  env.onIpc("preset", "wallhaven")
  settle(env, 300)
  core.station.queues = {}
  local before = #stub.calls("notify")
  local sets = #stub.calls("setWallpaper")
  env.onIpc("next", "DP-5")
  settle(env, 2000)
  local notes = {}
  for i = before + 1, #stub.calls("notify") do
    table.insert(notes, stub.calls("notify")[i].a)
  end
  local count = 0
  for _, n in ipairs(notes) do
    if n == "notify.preparing_title" then
      count = count + 1
    end
  end
  T.eq(count, 1, "Preparing announced once, not on every retry: " .. table.concat(notes, ","))
  noctalia.http = realHttp
  for _, f in ipairs(held) do
    f()
  end
  settle(env, 6000)
  local s = stub.calls("setWallpaper")
  T.ok(#s > sets and s[#s].a == "DP-5", "applied once the results arrived")
end)

T.test("T1: a change that can never happen gives up with a notification", function()
  seedLibrary(4)
  local env, core = boot({ rotation_enabled = true })
  settle(env, 200)
  for _, src in ipairs(core.state.data.rotation.sources) do
    src.enabled = false
  end
  core.state.data.rotation.preset = "custom"
  local before = #stub.calls("notify")
  env.onIpc("next", "")
  settle(env, 200)
  local n = stub.calls("notify")
  T.ok(#n > before and n[#n].a == "notify.nothing_title", "Nothing to change to")
end)

T.test("U1: a queued picture shown since it was queued is not shown again", function()
  seedLibrary(8)
  local env, core = boot({ rotation_enabled = true, scope = "per-monitor", prefetch_count = 2 })
  settle(env, 600)
  local st = core.station
  local q = st.queues["DP-6"]
  local head
  for _, e in ipairs(q) do
    if e.state == "ready" then
      head = e
      break
    end
  end
  T.ok(head ~= nil, "a ready head")
  st.memory().push(head.item.id)
  env.onIpc("next", "DP-6")
  settle(env, 600)
  T.ok(core.state.data.current["DP-6"].id ~= head.item.id, "the remembered picture is skipped")
end)

T.test("W1: a monitor that comes back gets its picture drawn again", function()
  seedLibrary(4)
  local env, core = boot({})
  settle(env, 300)
  local calls = {}
  local real = core.renderer.reconcile
  core.renderer.reconcile = function(current)
    table.insert(calls, current)
    return real(current)
  end
  local saved = stub.outputsList[2]
  table.remove(stub.outputsList, 2)
  env.onOutputsChanged()
  settle(env, 2000)
  local before = #calls
  table.insert(stub.outputsList, saved)
  env.onOutputsChanged()
  settle(env, 2000)
  core.renderer.reconcile = real
  local found = nil
  for i = before + 1, #calls do
    if calls[i][saved.name] ~= nil then
      found = calls[i]
    end
  end
  T.ok(found ~= nil, saved.name .. " is reconciled once it is back")
  local keys = {}
  for k in pairs(found or {}) do
    table.insert(keys, k)
  end
  T.eq(keys, { saved.name }, "only the monitor that came back")
end)

T.test("F3: apply wallhaven:<unknown id> says there is no such wallpaper", function()
  seedLibrary(2)
  stub.onHttp = function()
    return { ok = true, status = 404, body = "" }
  end
  local env = boot({})
  settle(env, 100)
  env.onIpc("apply", "wallhaven:zzz")
  settle(env, 200)
  local n = stub.calls("notify")
  T.eq(n[#n].b, "notify.wallhaven_no_such_id{id=zzz}")
end)

T.test("F4: save-cached with nothing downloaded says there is nothing to save", function()
  seedLibrary(2)
  local env = boot({ save_folder = "/home/test/Pictures/Wallhaven" })
  settle(env, 100)
  env.onIpc("save-cached", "")
  settle(env, 300)
  local n = stub.calls("notify")
  T.eq(n[#n].b, "notify.nothing_to_save")
end)

T.test("F5: Previous skips a picture hidden since it was shown", function()
  seedLibrary(6)
  local env, core = boot({ rotation_enabled = true })
  settle(env, 300)
  env.onIpc("apply", LIB .. "/img01.jpg")
  settle(env, 300)
  env.onIpc("apply", LIB .. "/img02.jpg")
  settle(env, 300)
  env.onIpc("apply", LIB .. "/img03.jpg")
  settle(env, 300)
  -- History, newest first: img03, img02, img01. Hide img02, then go back.
  core.setHidden({ id = LIB .. "/img02.jpg", kind = "local", path = LIB .. "/img02.jpg" }, true)
  env.onIpc("prev", "")
  settle(env, 300)
  local cur = core.state.data.current["DP-6"]
  T.eq(cur and cur.id, LIB .. "/img01.jpg", "img02 is skipped")
end)

T.test("F7: per-monitor change notifications name each monitor, and Skip changes only that one", function()
  seedLibrary(10)
  local env, core = boot({ rotation_enabled = true, scope = "per-monitor", notify_on_change = true })
  settle(env, 600)
  local before = #stub.notifications
  core.station.change("schedule")
  settle(env, 600)
  local notes = {}
  for i = before + 1, #stub.notifications do
    local n = stub.notifications[i]
    if string.find(n.title, "notify.changed", 1, true) == 1 then
      table.insert(notes, n)
    end
  end
  T.eq(#notes, 2, "one per monitor")
  for _, n in ipairs(notes) do
    T.ok(string.find(n.title, "notify.changed_on_title{output=", 1, true) == 1, n.title)
  end
  local ctxFor = {}
  for _, n in ipairs(notes) do
    local out = string.match(n.options.context, "^([^\n]*)\n")
    ctxFor[out] = n.options.context
  end
  local other = core.state.data.current["DP-6"].id
  env.onChangeNotificationAction("skip", ctxFor["DP-5"])
  settle(env, 600)
  T.eq(core.state.data.current["DP-6"].id, other, "DP-6 keeps its picture")
end)

local function has(list, value)
  for _, v in ipairs(list) do
    if v == value then
      return true
    end
  end
  return false
end

local function picksOnlyWallhaven(env, core)
  for _, src in ipairs(core.state.data.rotation.sources) do
    src.enabled = src.kind == "picks"
  end
  core.state.data.rotation.preset = "custom"
  core.station.queues["DP-6"] = {}
  table.insert(core.state.data.picks, { id = "wallhaven:abc123", kind = "wallhaven", whId = "abc123", width = 2560, height = 1440,
    url = "https://w.wallhaven.cc/full/ab/wallhaven-abc123.jpg", ext = "jpg" })
end

local function said(from)
  local out = {}
  local n = stub.calls("notify")
  for i = from + 1, #n do
    table.insert(out, tostring(n[i].a))
  end
  return out
end

T.test("phase 2: a manual next whose picture fails to download ends with Nothing to change to", function()
  seedLibrary(4)
  local env, core = boot({ rotation_enabled = true, scope = "per-monitor" })
  settle(env, 100)
  stub.onDownload = function()
    return false
  end
  picksOnlyWallhaven(env, core)
  local before = #stub.calls("notify")
  env.onIpc("next", "DP-6")
  for _ = 1, 600 do
    stub.advance(100)
    env.update()
  end
  T.ok(#stub.calls("download") > 0, "the download was tried")
  T.eq(core.station.statusView().waiting, nil, "not left preparing")
  T.ok(has(said(before), "notify.nothing_title"), "says there is nothing to change to: " .. table.concat(said(before), ","))
end)

T.test("phase 2: a manual next whose picture never arrives gives up after the limit", function()
  seedLibrary(4)
  local env, core = boot({ rotation_enabled = true, scope = "per-monitor" })
  settle(env, 100)
  stub.holdImages = {}
  picksOnlyWallhaven(env, core)
  local before = #stub.calls("notify")
  env.onIpc("next", "DP-6")
  for _ = 1, 600 do
    stub.advance(100)
    env.update()
  end
  T.ok(#stub.holdImages > 0, "the download was started and never finished")
  T.eq(core.station.statusView().waiting, nil, "not left preparing")
  T.ok(has(said(before), "notify.nothing_title"), "says there is nothing to change to: " .. table.concat(said(before), ","))
end)

T.test("phase 2: clearing a category with no pictures leaves out the restart note", function()
  seedLibrary(2)
  local env, core = boot({})
  settle(env, 100)
  local before = #stub.calls("notify")
  core.run({ verb = "clear-cache", args = { category = "crops-tmp" } })
  settle(env, 100)
  local n = stub.calls("notify")
  T.ok(#n > before, "notifies")
  T.eq(n[#n].b, "notify.files_removed#0")
end)

T.test("phase 2: clearing thumbnails adds the restart note", function()
  seedLibrary(2)
  local env, core = boot({})
  settle(env, 100)
  local thumb = core.cacheDir() .. "/thumbs/x-1.webp"
  stub.fs[thumb] = { content = "t" }
  -- The cache lists its files with find; answer that with one thumbnail.
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "find" then
      return { exitCode = 0, stdout = "1\t10\t" .. thumb .. "\n", stderr = "", timedOut = false }
    end
    return { exitCode = 0, stdout = "", stderr = "", timedOut = false }
  end
  core.run({ verb = "clear-cache", args = { category = "thumbs" } })
  settle(env, 100)
  local n = stub.calls("notify")
  T.ok(string.find(tostring(n[#n].b), "notify.retired_note", 1, true) ~= nil, "body: " .. tostring(n[#n].b))
end)

T.test("phase 2: a crop socket under a long cache folder moves to the runtime folder", function()
  local media = T.plugin("lib/media.luau")
  local inData = "/home/u/.local/state/noctalia/plugins/data/ashmitw/wallpaper-station/cache/crops-tmp"
  T.eq(media.cropSocketPath(inData, 3), inData .. "/crop-3.sock", "fits under the limit in a usual data folder")
  local long = "/tmp/" .. string.rep("x", 120) .. "/crops-tmp"
  stub.env = stub.env or {}
  stub.env.XDG_RUNTIME_DIR = "/run/user/1000"
  T.eq(media.cropSocketPath(long, 3), "/run/user/1000/wallpaper-station-crop-3.sock")
end)

-- Store review 1699: the cache is the plugin's own data folder, never a folder it shares.
-- Every path the plugin writes, makes, renames or deletes, and every path it hands to a
-- command that writes (cp, chmod, find, ffmpeg's output), is checked.
local function writesOutside(from, allowed)
  local bad = {}
  local function check(p, what)
    if type(p) ~= "string" then
      return
    end
    for _, prefix in ipairs(allowed) do
      if string.sub(p, 1, #prefix) == prefix then
        return
      end
    end
    table.insert(bad, what .. " " .. p)
  end
  for i = from, #stub.log do
    local e = stub.log[i]
    if e.kind == "writeFile" or e.kind == "mkdirAll" or e.kind == "removeFile" then
      check(e.a, e.kind)
    elseif e.kind == "renameFile" then
      check(e.b, "renameFile")
    elseif e.kind == "run" and type(e.a) == "table" then
      local argv = e.a
      if argv[1] == "sh" and string.sub(tostring(argv[2]), -15) == "scripts/save.sh" then
        check(argv[5] .. "/", "save.sh folder")
        check(argv[8], "save.sh staging")
      elseif argv[1] == "chmod" or argv[1] == "find" then
        for k = 2, #argv do
          if string.sub(argv[k], 1, 1) == "/" then
            check(argv[k], argv[1])
          end
        end
      elseif argv[1] == "ffmpeg" and string.sub(argv[#argv], 1, 1) == "/" then
        check(argv[#argv], "ffmpeg")
      end
    end
  end
  return bad
end

T.test("store review: everything the cache writes is inside the plugin's data folder", function()
  seedLibrary(4)
  stub.fs[LIB .. "/anim.gif"] = { content = "gif" }
  local mark = #stub.log + 1
  local env, core = boot({ optimize_gifs = true, save_folder = "" })
  settle(env, 3000)
  T.eq(core.cacheDir(), "/data/cache")
  T.eq(core.cache.dir("thumbs"), "/data/cache/thumbs")
  core.library.requestThumb(core.library.items[1], true)
  core.gifStill(LIB .. "/anim.gif", function() end)
  core.run({ verb = "clear-cache", args = {} })
  core.run({ verb = "selftest", args = {} })
  settle(env, 1000)
  local bad = writesOutside(mark, { "/data/" })
  T.eq(#bad, 0, table.concat(bad, "\n"))
  T.ok(#stub.calls("mkdirAll") > 0, "the check saw the cache being made")
end)

T.test("store review: thumbnail and download paths saved by an older cache folder are not reused", function()
  local old = "/home/test/.cache/wallpaper-station"
  local items = {
    { path = LIB .. "/a.jpg", mtime = 1, size = 10, width = 2560, height = 1440, thumb = old .. "/thumbs/a.webp" },
    { path = LIB .. "/b.jpg", mtime = 1, size = 10, width = 2560, height = 1440, thumb = "/data/cache/thumbs/b.webp" },
  }
  for _, it in ipairs(items) do
    stub.fs[it.path] = { content = "img" }
    stub.fs[it.thumb] = { content = "t" }
  end
  stub.fs["/data/library.json"] = { content = noctalia.json.encode({ schema = 1, scannedMs = 1, items = items }) }
  stub.dirs[LIB] = true
  local whOld = old .. "/wallhaven/full/abc123-OLDTOKEN.jpg"
  stub.fs[whOld] = { content = "jpg" }
  local wh = { id = "wallhaven:abc123", kind = "wallhaven", whId = "abc123", ext = "jpg", path = whOld,
    url = "https://w.wallhaven.cc/full/ab/wallhaven-abc123.jpg", thumb = old .. "/wallhaven/thumbs/abc123-OLDTOKEN.jpg" }
  local localRef = { id = LIB .. "/a.jpg", kind = "local", path = LIB .. "/a.jpg", thumb = old .. "/thumbs/a.webp" }
  stub.fs["/data/state.json"] = { content = noctalia.json.encode({ schema = 2,
    current = { ["DP-5"] = localRef, ["DP-6"] = wh },
    history = { { at = 1, items = { ["DP-6"] = wh } } } }) }
  local env, core = boot({})
  settle(env, 500)
  local data = core.state.data
  T.eq(data.current["DP-6"].path, nil, "an old-cache download is not the file any more")
  T.eq(data.current["DP-6"].thumb, nil)
  T.eq(data.history[1].items["DP-6"].path, nil)
  T.eq(data.current["DP-5"].path, LIB .. "/a.jpg", "a local picture's own path is never touched")
  T.eq(data.current["DP-5"].thumb, nil)
  T.ok(core.library.get(LIB .. "/a.jpg").thumb ~= old .. "/thumbs/a.webp", "library thumbnail from the old folder dropped")
  T.eq(core.library.get(LIB .. "/b.jpg").thumb, "/data/cache/thumbs/b.webp", "this cache's thumbnail is kept")
  -- The old files themselves are left alone: the plugin never deletes outside its cache.
  T.ok(stub.fs[whOld] ~= nil and stub.fs[old .. "/thumbs/a.webp"] ~= nil)
  for _, e in ipairs(stub.calls("removeFile")) do
    T.ok(string.sub(e.a, 1, #old) ~= old, "deleted " .. e.a)
  end
  -- Fetching it again goes into this cache.
  local got
  core.remote.fetchItem({ id = "wallhaven:abc123", kind = "wallhaven", whId = "abc123", ext = "jpg",
    url = "https://w.wallhaven.cc/full/ab/wallhaven-abc123.jpg" }, function(p)
    got = p
  end, true)
  settle(env, 500)
  T.ok(got ~= nil and string.sub(got, 1, #"/data/cache/wallhaven/full/") == "/data/cache/wallhaven/full/", "fetched to " .. tostring(got))
end)

T.test("store review: a kept copy in the save folder is used for a Wallhaven picture, never downloaded again", function()
  seedLibrary(2)
  local folder = "/home/test/Pictures/Wallpapers/Wallhaven"
  stub.fs[folder .. "/wallhaven-abc123.jpg"] = { content = "jpg" }
  local env, core = boot({ save_folder = folder })
  settle(env, 200)
  local before = #stub.calls("download") + #stub.calls("http")
  local got
  core.remote.fetchItem({ id = "wallhaven:abc123", kind = "wallhaven", whId = "abc123", ext = "jpg",
    url = "https://w.wallhaven.cc/full/ab/wallhaven-abc123.jpg" }, function(p)
    got = p
  end, true)
  settle(env, 200)
  T.eq(got, folder .. "/wallhaven-abc123.jpg")
  T.eq(#stub.calls("download") + #stub.calls("http"), before)
end)

T.test("store review: without a data folder from Noctalia nothing is cached anywhere and nothing retries", function()
  seedLibrary(3)
  local real = noctalia.pluginDataDir
  noctalia.pluginDataDir = function()
    return nil, "no state directory"
  end
  T.unloadPlugin()
  local ok, err = xpcall(function()
    local util = T.plugin("lib/util.luau")
    T.eq(util.cacheRoot(), nil)
    local mark = #stub.log + 1
    local env, core = boot({ optimize_gifs = true, save_folder = "" })
    settle(env, 2000)
    T.eq(core.cacheDir(), nil)
    T.eq(core.remote.fullPath({ whId = "abc123", ext = "jpg" }), nil)
    local res = "unset"
    core.remote.fetchItem({ id = "wallhaven:abc123", kind = "wallhaven", whId = "abc123", ext = "jpg",
      url = "https://w.wallhaven.cc/full/ab/wallhaven-abc123.jpg" }, function(p, e)
      res = e
    end, true)
    T.eq(res, "no_cache")
    core.library.requestThumb(core.library.items[1], true)
    core.run({ verb = "clear-cache", args = {} })
    core.run({ verb = "selftest", args = {} })
    core.features.crop = { ok = true }
    core.startCrop({ id = LIB .. "/img01.jpg", kind = "local", path = LIB .. "/img01.jpg", width = 2560, height = 1440 }, "DP-5")
    settle(env, 2000)
    local bad = writesOutside(mark, { "/nowhere/" })
    T.eq(#bad, 0, table.concat(bad, "\n"))
    -- Searching Wallhaven needs no cache; fetching an image does.
    for _, e in ipairs(stub.calls("http")) do
      local url = type(e.a) == "table" and tostring(e.a.url) or ""
      T.ok(not string.find(url, "^https://w%.wallhaven%.cc/") and not string.find(url, "^https://th%.wallhaven%.cc/"), "image fetched: " .. url)
    end
    T.eq(#stub.calls("download"), 0, "no downloads")
    T.eq(#stub.calls("runStream"), 0, "no crop helper")
    local said = false
    for _, e in ipairs(stub.calls("notifyError")) do
      said = said or (e.a == "action.crop" and e.b == "reason.no_cache")
    end
    T.ok(said, "the crop says why it cannot start")
  end, debug.traceback)
  noctalia.pluginDataDir = real
  T.unloadPlugin()
  if not ok then
    error(err, 0)
  end
end)

T.test("store review: no plugin file reads a cache folder setting or builds its own cache path", function()
  local dir = T.pluginDir()
  T.ok(io.open(dir .. "/plugin.toml") ~= nil, "scans the real plugin folder")
  local p = io.popen("grep -rnE 'cache_dir|\\.cache/wallpaper|XDG_CACHE_HOME' " .. dir .. " --include='*.luau' --include='*.py' --include='*.sh' --include='*.toml' 2>/dev/null")
  local out = p and p:read("*a") or ""
  if p then
    p:close()
  end
  T.eq(out, "", out)
end)
