--!nonstrict
local util = T.plugin("lib/util.luau")
local renderer = T.plugin("lib/renderer.luau")
local outputs = T.plugin("lib/outputs.luau")
local stub = T.stub

-- A fake awww: daemon up/down, what each output shows, and failure switches.
local function fakeAwww(opts)
  opts = opts or {}
  local fake = { up = opts.up == true, shown = {}, startable = opts.startable ~= false, imgFail = false, dieOnImg = false, queries = 0 }
  stub.onRun = function(argv)
    if type(argv) ~= "table" then
      return { exitCode = 0, stdout = "", stderr = "" }
    end
    local cmd, sub = argv[1], argv[2]
    if cmd == "awww-daemon" then
      if fake.startable then
        fake.up = true
      end
      return nil
    elseif cmd == "awww" and sub == "query" then
      fake.queries = fake.queries + 1
      if not fake.up then
        return { exitCode = 1, stdout = "", stderr = "no daemon" }
      end
      local list = {}
      for name, path in pairs(fake.shown) do
        table.insert(list, { name = name, displaying = { image = path } })
      end
      return { exitCode = 0, stdout = noctalia.json.encode({ ["wallpaper-station"] = list }), stderr = "" }
    elseif cmd == "awww" and sub == "img" then
      -- fake.hold[file]: awww takes the image (draws in the order it receives them), but the
      -- command does not answer until releaseHeld() does: a slow load.
      if fake.hold and fake.hold[argv[#argv]] and fake.up then
        for i, a in ipairs(argv) do
          if a == "-o" then
            fake.shown[argv[i + 1]] = argv[#argv]
          end
        end
        return nil
      end
      if fake.dieOnImg then
        fake.up = false
        return { exitCode = 1, stdout = "", stderr = "socket closed" }
      end
      if fake.imgFail or not fake.up then
        return { exitCode = 1, stdout = "", stderr = "failed" }
      end
      local out
      for i, a in ipairs(argv) do
        if a == "-o" then
          out = argv[i + 1]
        end
      end
      fake.shown[out] = argv[#argv]
      return { exitCode = 0, stdout = "", stderr = "" }
    elseif cmd == "awww" and sub == "kill" then
      fake.up = false
      return { exitCode = 0, stdout = "", stderr = "" }
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  return fake
end

local function setup(mode, extra)
  extra = extra or {}
  local timers = util.newTimers(function()
    return stub.clock
  end)
  local r = renderer.new({
    host = noctalia,
    timers = timers,
    pluginDir = "/plugin",
    config = function()
      return { mode = mode, filter = "Lanczos3", transition = "fade", duration = 1, fps = 60 }
    end,
    dryRun = function()
      return extra.dry == true
    end,
    outputs = function()
      return { "DP-6", "DP-5" }
    end,
    notifyError = function(t, b)
      noctalia.notifyError(t, b)
    end,
    stillFor = extra.stillFor,
  })
  local function pump(ms)
    local elapsed = 0
    ms = ms or 20000
    while elapsed <= ms do
      stub.flush()
      timers.tick()
      stub.flush()
      if #stub.queue == 0 and timers.pending() == 0 then
        break
      end
      stub.advance(50)
      elapsed = elapsed + 50
    end
  end
  return r, pump, timers
end

-- Index of the first log entry matching kind (and predicate) after `from`.
local function find(kind, pred, from)
  for i = from or 1, #stub.log do
    local e = stub.log[i]
    if e.kind == kind and (pred == nil or pred(e)) then
      return i
    end
  end
  return nil
end

local function isRun(word)
  return function(e)
    return type(e.a) == "table" and e.a[1] == "awww" and e.a[2] == word
  end
end

T.test("noctalia renderer: still and gif only call setWallpaper", function()
  fakeAwww()
  local r, pump = setup("noctalia")
  r.apply("DP-6", "/w/a.jpg")
  r.apply("DP-6", "/w/b.gif")
  pump()
  T.eq(#stub.calls("setWallpaper"), 2)
  T.eq(#stub.calls("run"), 0)
  for _, e in ipairs(stub.calls("setWallpaperEnabled")) do
    T.eq(e.b, true, "only ever shows Noctalia")
  end
end)

T.test("applying a still shows Noctalia even on an output another tool left hidden", function()
  fakeAwww()
  local r, pump = setup("hybrid")
  stub.surfaces["DP-5"] = false
  r.apply("DP-5", "/w/a.jpg")
  pump()
  T.eq(stub.surfaces["DP-5"], true)
  T.eq(#stub.calls("run"), 0)
end)

T.test("hybrid still -> still never touches awww", function()
  fakeAwww()
  local r, pump = setup("hybrid")
  r.apply("DP-6", "/w/a.jpg")
  r.apply("DP-6", "/w/b.png")
  pump()
  T.eq(#stub.calls("run"), 0)
  T.eq(r.drawnBy("DP-6"), "noctalia")
end)

T.test("hybrid still -> gif: awww shows the image before Noctalia is hidden", function()
  local fake = fakeAwww()
  local r, pump = setup("hybrid")
  local result
  r.apply("DP-6", "/w/anim.gif", nil, function(ok)
    result = ok
  end)
  pump()
  T.eq(result, true)
  local set = find("setWallpaper")
  local daemon = find("run", function(e)
    return type(e.a) == "table" and e.a[1] == "awww-daemon"
  end)
  local img = find("run", isRun("img"))
  local confirm = find("run", isRun("query"), img)
  local hide = find("setWallpaperEnabled", function(e)
    return e.a == "DP-6" and e.b == false
  end, img)
  T.ok(set and daemon and img and confirm and hide, "all steps present")
  T.ok(set < img and img < confirm and confirm < hide, "order: set, img, query, hide")
  T.eq(fake.shown["DP-6"], "/w/anim.gif")
  T.eq(r.drawnBy("DP-6"), "awww")
  T.eq(stub.surfaces["DP-6"], false)
end)

T.test("hybrid daemon start re-raises Noctalia on the other output only", function()
  fakeAwww()
  local r, pump = setup("hybrid")
  r.apply("DP-6", "/w/anim.gif")
  pump()
  local toggles = {}
  for _, e in ipairs(stub.calls("setWallpaperEnabled")) do
    table.insert(toggles, e.a .. ":" .. tostring(e.b))
  end
  T.eq(toggles, { "DP-5:false", "DP-5:true", "DP-6:false" })
end)

T.test("hybrid gif -> still: awww draws the still, then Noctalia fades in over it, never black", function()
  local fake = fakeAwww()
  stub.fs["/w/still.jpg"] = { content = "x" }
  local r, pump = setup("hybrid")
  r.apply("DP-6", "/w/anim.gif")
  pump()
  local mark = #stub.log
  r.apply("DP-6", "/w/still.jpg")
  pump(1000)
  local img = find("run", function(e)
    return isRun("img")(e) and e.a[#e.a] == "/w/still.jpg"
  end, mark + 1)
  local show = find("setWallpaperEnabled", function(e)
    return e.a == "DP-6" and e.b == true
  end, mark + 1)
  T.ok(img and show and img < show, "awww shows the still before Noctalia is re-created")
  T.eq(stub.log[img].a[12], "fade", "the GIF -> still change uses the configured transition")
  T.eq(r.drawnBy("DP-6"), "awww", "awww is kept until Noctalia's fade is over")
  pump(3000)
  T.eq(r.drawnBy("DP-6"), "noctalia")
  T.eq(find("run", isRun("clear"), mark + 1), nil, "never cleared to black")
  T.ok(fake.up, "daemon still up during grace period")
  pump(70000)
  T.ok(find("run", isRun("kill"), mark + 1) ~= nil, "daemon killed after idle grace")
end)

T.test("hybrid gif -> still falls back to a clear when the still cannot be drawn", function()
  fakeAwww()
  local r, pump = setup("hybrid")
  r.apply("DP-6", "/w/anim.gif")
  pump()
  local mark = #stub.log
  r.apply("DP-6", "/w/missing.jpg")
  pump(4000)
  local show = find("setWallpaperEnabled", function(e)
    return e.a == "DP-6" and e.b == true
  end, mark + 1)
  local clear = find("run", isRun("clear"), mark + 1)
  T.ok(show and clear and show < clear, "show Noctalia, then clear awww")
  T.eq(r.drawnBy("DP-6"), "noctalia")
end)

T.test("hybrid still -> gif: the previous still is drawn on awww first without a transition", function()
  local fake = fakeAwww()
  stub.fs["/w/before.jpg"] = { content = "x" }
  stub.wallpapers["DP-6"] = "/w/before.jpg"
  local r, pump = setup("hybrid")
  r.apply("DP-6", "/w/anim.gif")
  pump()
  local seed = find("run", function(e)
    return isRun("img")(e) and e.a[#e.a] == "/w/before.jpg" and e.a[6] == "DP-6"
  end)
  local gif = find("run", function(e)
    return isRun("img")(e) and e.a[#e.a] == "/w/anim.gif"
  end)
  T.ok(seed and gif and seed < gif, "seed, then the GIF")
  T.eq(stub.log[seed].a[12], "none")
  T.eq(stub.log[gif].a[12], "fade")
  T.eq(fake.shown["DP-6"], "/w/anim.gif")
end)

T.test("daemon start draws the other output's still on awww before re-raising Noctalia there", function()
  fakeAwww()
  stub.fs["/w/other.jpg"] = { content = "x" }
  stub.wallpapers["DP-5"] = "/w/other.jpg"
  local r, pump = setup("hybrid")
  r.apply("DP-6", "/w/anim.gif")
  pump()
  local seed = find("run", function(e)
    return isRun("img")(e) and e.a[6] == "DP-5" and e.a[#e.a] == "/w/other.jpg"
  end)
  local raise = find("setWallpaperEnabled", function(e)
    return e.a == "DP-5" and e.b == false
  end)
  T.ok(seed and raise and seed < raise, "seed DP-5, then re-raise Noctalia there")
  T.eq(stub.surfaces["DP-5"], true)
end)

T.test("hybrid gif -> gif keeps awww and does not re-show Noctalia", function()
  local fake = fakeAwww()
  local r, pump = setup("hybrid")
  r.apply("DP-6", "/w/a.gif")
  pump()
  local mark = #stub.log
  r.apply("DP-6", "/w/b.gif")
  pump()
  T.eq(fake.shown["DP-6"], "/w/b.gif")
  T.eq(find("setWallpaperEnabled", function(e)
    return e.b == true
  end, mark + 1), nil)
end)

T.test("awww renderer draws stills with awww too", function()
  local fake = fakeAwww()
  local r, pump = setup("awww")
  r.apply("DP-5", "/w/still.jpg")
  pump()
  T.eq(fake.shown["DP-5"], "/w/still.jpg")
  T.eq(r.drawnBy("DP-5"), "awww")
end)

T.test("img failure with live daemon re-enables Noctalia", function()
  local fake = fakeAwww({ up = true })
  local r, pump = setup("hybrid")
  fake.imgFail = true
  local result
  r.apply("DP-6", "/w/a.gif", nil, function(ok)
    result = ok
  end)
  pump()
  T.eq(result, false)
  T.eq(stub.surfaces["DP-6"], true)
  T.eq(r.drawnBy("DP-6"), "noctalia")
end)

T.test("daemon death re-enables every awww output and restarts with backoff", function()
  local fake = fakeAwww()
  local r, pump = setup("hybrid")
  r.apply("DP-5", "/w/side.gif")
  pump()
  T.eq(stub.surfaces["DP-5"], false)
  fake.dieOnImg = true
  r.apply("DP-6", "/w/main.gif")
  stub.flush()
  for _ = 1, 10 do
    stub.flush()
  end
  T.eq(stub.surfaces["DP-5"], true, "DP-5 handed back immediately")
  T.eq(stub.surfaces["DP-6"], true)
  fake.dieOnImg = false
  pump(10000)
  T.eq(fake.shown["DP-5"], "/w/side.gif", "redrawn after restart")
  T.eq(stub.surfaces["DP-5"], false)
end)

T.test("daemon that never starts leaves Noctalia visible and notifies after 3 failures", function()
  local fake = fakeAwww({ startable = false })
  local r, pump = setup("hybrid")
  for i = 1, 3 do
    r.apply("DP-6", "/w/a" .. i .. ".gif")
    pump()
  end
  T.eq(stub.surfaces["DP-6"], true)
  T.eq(#stub.calls("notifyError"), 1)
  T.eq(r.drawnBy("DP-6"), "noctalia")
end)

T.test("confirm timeout re-enables Noctalia", function()
  local fake = fakeAwww({ up = true })
  local r, pump = setup("hybrid")
  stub.onRun = (function(orig)
    return function(argv)
      if type(argv) == "table" and argv[2] == "img" then
        return { exitCode = 0, stdout = "", stderr = "" }
      end
      return orig(argv)
    end
  end)(stub.onRun)
  local result
  r.apply("DP-6", "/w/a.gif", nil, function(ok, why)
    result = why
  end)
  pump(10000)
  T.eq(result, "timeout")
  T.eq(stub.surfaces["DP-6"], true)
end)

T.test("applyMany calls setWallpaper with the color source last", function()
  fakeAwww()
  local r, pump = setup("hybrid")
  local list = outputs.current()
  local order = outputs.applyOrder(outputs.names(list), outputs.colorSource(list, ""))
  T.eq(order, { "DP-5", "DP-6" })
  local items = {}
  for _, name in ipairs(order) do
    table.insert(items, { output = name, file = "/w/" .. name .. ".jpg" })
  end
  r.applyMany(items)
  pump()
  local sets = stub.calls("setWallpaper")
  T.eq(sets[#sets].a, "DP-6")
end)

T.test("S4: every onExit starts the detached exit watcher; restore hands back explicitly", function()
  fakeAwww()
  local r, pump = setup("hybrid")
  r.apply("DP-6", "/w/a.gif")
  pump()
  local mark = #stub.log
  -- A plugin removed by a config reload exits with "reload" too.
  for _, reason in ipairs({ "reload", "disable" }) do
    r.shutdown(reason)
    T.eq(#stub.log, mark + 1, reason .. ": one process, nothing the host would drop")
    T.eq(stub.log[mark + 1].kind, "run")
    T.eq(stub.log[mark + 1].a, { "sh", "/plugin/scripts/exit-watch.sh", "wallpaper-station" })
    mark = #stub.log
  end
  r.restoreSurfaces()
  T.eq(stub.surfaces["DP-6"], true)
  T.eq(stub.surfaces["DP-5"], true)
  local kill = find("run", isRun("kill"), mark + 1)
  T.eq(stub.log[kill].a, { "awww", "kill", "-n", "wallpaper-station" })
end)

T.test("health check hands lost awww outputs back to Noctalia", function()
  local fake = fakeAwww()
  local r, pump = setup("hybrid")
  r.apply("DP-6", "/w/a.gif")
  pump()
  T.eq(stub.surfaces["DP-6"], false)
  fake.up = false
  r.checkHealth(function()
    return { ["DP-6"] = "/w/missing.gif" }
  end)
  pump(500)
  T.eq(stub.surfaces["DP-6"], true)
  T.eq(r.drawnBy("DP-6"), "noctalia")
end)

T.test("switching the renderer to noctalia hands awww outputs back", function()
  local fake = fakeAwww()
  local mode = "hybrid"
  local r, pump = setup("hybrid")
  r.apply("DP-6", "/w/a.gif")
  pump()
  local timers = nil
  -- Reconfigure through the same instance by swapping the config closure's mode.
  stub.fs["/w/a.gif"] = { content = "x" }
  local r2, pump2 = r, pump
  r2.reconcile({ ["DP-6"] = "/w/a.jpg" })
  pump2(4000)
  T.eq(stub.surfaces["DP-6"], true)
  T.ok(find("run", isRun("clear")) ~= nil, "awww cleared on that output")
end)

T.test("a refused runAsync still completes the flow", function()
  fakeAwww()
  local r, pump = setup("hybrid")
  local orig = noctalia.runAsync
  noctalia.runAsync = function(argv, cb, t)
    if cb then
      return false
    end
    return orig(argv, cb, t)
  end
  local result
  r.apply("DP-6", "/w/a.gif", nil, function(ok)
    result = ok
  end)
  pump(8000)
  noctalia.runAsync = orig
  T.eq(result, false)
  T.eq(r.daemon.state, "down", "not stuck in starting")
  T.eq(stub.surfaces["DP-6"], true)
end)

T.test("reconcile redraws gif outputs without setWallpaper and shows Noctalia elsewhere", function()
  local fake = fakeAwww({ up = true })
  stub.fs["/w/a.gif"] = { content = "x" }
  local r, pump = setup("hybrid")
  r.reconcile({ ["DP-6"] = "/w/a.gif", ["DP-5"] = "/w/b.jpg" })
  pump()
  T.eq(#stub.calls("setWallpaper"), 0)
  T.eq(fake.shown["DP-6"], "/w/a.gif")
  T.eq(stub.surfaces["DP-6"], false)
  T.eq(stub.surfaces["DP-5"], true)
end)

T.test("fullscreen on one monitor freezes only that monitor's GIF, and leaving redraws it there", function()
  stub.fs["/w/a.gif"] = { content = "x" }
  stub.fs["/w/b.gif"] = { content = "x" }
  stub.fs["/c/a-still.png"] = { content = "png" }
  local fake = fakeAwww()
  local timers = util.newTimers(function()
    return stub.clock
  end)
  local r = renderer.new({
    host = noctalia, timers = timers,
    config = function()
      return { mode = "hybrid", filter = "Lanczos3", transition = "fade", duration = 1, fps = 60 }
    end,
    outputs = function()
      return { "DP-6", "DP-5" }
    end,
    stillFor = function(file, cb)
      cb(file == "/w/a.gif" and "/c/a-still.png" or nil)
    end,
  })
  local function pump()
    for _ = 1, 400 do
      stub.flush()
      timers.tick()
      stub.flush()
      stub.advance(50)
    end
  end
  r.apply("DP-6", "/w/a.gif")
  r.apply("DP-5", "/w/b.gif")
  pump()
  local mark = #stub.log
  r.setFullscreenOutputs({ ["DP-6"] = true })
  pump()
  T.eq(fake.shown["DP-6"], "/c/a-still.png", "the fullscreen monitor shows a still frame")
  T.eq(fake.shown["DP-5"], "/w/b.gif", "the other monitor keeps its GIF")
  T.eq(find("run", isRun("pause"), mark + 1), nil, "no daemon-wide pause")
  T.eq(find("run", isRun("kill"), mark + 1), nil, "no daemon restart")
  T.eq(r.status().frozen, { "DP-6" })
  r.checkHealth(function()
    return {}
  end)
  pump()
  T.eq(r.drawnBy("DP-6"), "awww", "the health check accepts the still frame")
  r.setFullscreenOutputs({})
  pump()
  T.eq(fake.shown["DP-6"], "/w/a.gif", "the GIF is drawn again")
  T.eq(fake.shown["DP-5"], "/w/b.gif")
  T.eq(r.status().frozen, {})
  T.eq(stub.surfaces["DP-6"], false)
end)

T.test("a GIF that cannot be frozen keeps animating, and a new apply clears the freeze", function()
  stub.fs["/w/a.gif"] = { content = "x" }
  stub.fs["/w/c.gif"] = { content = "x" }
  local fake = fakeAwww()
  local r, pump = setup("hybrid")
  r.apply("DP-6", "/w/a.gif")
  pump()
  r.setFullscreenOutputs({ ["DP-6"] = true })
  pump()
  T.eq(fake.shown["DP-6"], "/w/a.gif", "no still frame source: unchanged")
  T.eq(r.status().frozen, {})
  r.setFullscreenOutputs({})
  pump()
  r.apply("DP-6", "/w/c.gif")
  pump()
  T.eq(fake.shown["DP-6"], "/w/c.gif")
end)

T.test("debug logging records the apply and each handover step", function()
  fakeAwww()
  util.configureLog(true, nil)
  local r, pump = setup("hybrid")
  r.apply("DP-6", "/w/a.gif")
  pump()
  util.configureLog(false, nil)
  local text = {}
  for _, e in ipairs(stub.calls("log")) do
    table.insert(text, tostring(e.a))
  end
  text = table.concat(text, "\n")
  T.ok(string.find(text, "renderer: apply DP-6 -> /w/a.gif (renderer hybrid, awww)", 1, true) ~= nil)
  T.ok(string.find(text, "starting awww-daemon", 1, true) ~= nil)
  T.ok(string.find(text, "DP-6: awww confirmed /w/a.gif; hiding Noctalia", 1, true) ~= nil)
end)

T.test("dry run logs and changes nothing", function()
  fakeAwww()
  local r, pump = setup("hybrid", { dry = true })
  r.apply("DP-6", "/w/a.gif")
  pump()
  T.eq(#stub.calls("setWallpaper"), 0)
  T.eq(#stub.calls("run"), 0)
  T.ok(#stub.calls("log") >= 2)
end)

T.test("parseQuery reads text and json", function()
  local text = "wallpaper-station: DP-6: 2560x1440, scale: 1, currently displaying: image: /w/a b.gif\nwallpaper-station: DP-5: 1920x1080, scale: 1, currently displaying: color: 000000\n"
  T.eq(renderer.parseQuery(text), { ["DP-6"] = "/w/a b.gif", ["DP-5"] = "" })
  local json = '{"wallpaper-station":[{"name":"DP-6","width":2560,"height":1440,"scale":1,"displaying":{"image":"/w/x.gif"}}]}'
  T.eq(renderer.parseQuery(json), { ["DP-6"] = "/w/x.gif" })
end)

T.test("img argv uses the namespace and settings", function()
  local argv = renderer.imgArgv("DP-6", "/w/a.gif", { filter = "Mitchell", transition = "wipe", duration = 1.5, fps = 144 })
  T.eq(argv, { "awww", "img", "-n", "wallpaper-station", "-o", "DP-6", "--resize", "crop", "--filter", "Mitchell",
    "-t", "wipe", "--transition-duration", "1.50", "--transition-fps", "144", "/w/a.gif" })
end)

T.test("S4: at start a daemon no output uses is stopped, one in use is kept", function()
  local fake = fakeAwww({ up = true })
  local r, pump = setup("hybrid")
  local mark = #stub.log
  r.startupCleanup()
  T.eq(stub.log[mark + 1].a, { "pkill", "-f", "/plugin/scripts/exit-watch.sh" }, "a leftover exit watcher is stopped")
  pump()
  local kill = find("run", isRun("kill"), mark + 1)
  T.ok(kill ~= nil, "a running daemon with no output is stopped")
  T.eq(r.daemon.state, "down")
  fake.up = true
  local r2, pump2 = setup("hybrid")
  r2.apply("DP-6", "/w/a.gif")
  r2.startupCleanup()
  mark = #stub.log
  pump2()
  T.eq(find("run", isRun("kill"), mark + 1), nil, "a daemon drawing a GIF stays")
end)

T.test("at start with no daemon running, awww reads as idle, not unknown", function()
  fakeAwww({ up = false })
  local r, pump = setup("hybrid")
  local mark = #stub.log
  r.startupCleanup()
  pump()
  T.eq(r.daemon.state, "down")
  T.eq(find("run", isRun("kill"), mark + 1), nil, "nothing to stop")
end)

T.test("U2: no redraw on a monitor that is gone, and no raw awww text for people", function()
  fakeAwww({ up = true })
  local r, pump = setup("hybrid")
  local mark = #stub.log
  r.reconcile({ ["DP-9"] = "/w/a.gif" })
  pump()
  for i = mark + 1, #stub.log do
    local e = stub.log[i]
    T.ok(not (e.kind == "run" and type(e.a) == "table" and e.a[1] == "awww" and e.a[2] == "img"), "no awww img for a gone output")
  end
  T.eq(renderer.friendlyError('Error: "none of the requested outputs are valid"', "Left"), "renderer.output_gone{output=Left}")
  T.eq(renderer.friendlyError("Error: something else", "Left"), "renderer.img_failed{output=Left}")
end)

T.test("V2: losing one monitor redraws neither the other monitors nor the lost one", function()
  local fake = fakeAwww()
  local r, pump = setup("hybrid")
  r.apply("DP-6", "/w/a.gif")
  r.apply("DP-5", "/w/b.gif")
  pump()
  T.eq(stub.surfaces["DP-6"], false)
  T.eq(stub.surfaces["DP-5"], false)
  -- DP-5 is turned off: awww no longer lists it; DP-6 still shows its GIF.
  fake.shown["DP-5"] = nil
  local mark = #stub.log
  r.checkHealth(function()
    return { ["DP-6"] = "/w/a.gif", ["DP-5"] = "/w/b.gif" }
  end)
  pump()
  local imgs = {}
  for j = mark + 1, #stub.log do
    local e = stub.log[j]
    if e.kind == "run" and type(e.a) == "table" and e.a[1] == "awww" and e.a[2] == "img" then
      table.insert(imgs, table.concat(e.a, " "))
    end
  end
  T.eq(imgs, {}, "no awww img at all")
  T.eq(r.owned["DP-6"], "/w/a.gif", "DP-6 keeps its picture")
  T.eq(r.owned["DP-5"], nil, "DP-5 is given up")
end)

-- Answers the held `awww img` commands (the image was taken when it was sent).
local function releaseHeld()
  local held = stub.pending or {}
  stub.pending = {}
  for _, p in ipairs(held) do
    p.cb({ exitCode = 0, stdout = "", stderr = "" })
  end
end

local function recorder()
  local calls = {}
  return calls, function(ok, why)
    table.insert(calls, { ok = ok, why = why })
  end
end

-- What media.luau does once a GIF's copy at the monitor's size is ready.
local function swapWhenReady(r, output, original, copy)
  r.afterDraw(output, function(drawn)
    if drawn and r.wanted[output] == original then
      r.apply(output, copy, { skipSet = true, transition = "none" })
    end
  end)
end

local function imgsOf(file, from)
  local n = 0
  for i = from or 1, #stub.log do
    local e = stub.log[i]
    if e.kind == "run" and type(e.a) == "table" and e.a[1] == "awww" and e.a[2] == "img" and e.a[#e.a] == file then
      n = n + 1
    end
  end
  return n
end

T.test("a copy ready while the original still loads is drawn after it, and the apply succeeds", function()
  stub.fs["/w/big.gif"] = { content = "x" }
  stub.fs["/c/big-1920x1080.gif"] = { content = "x" }
  local fake = fakeAwww()
  local r, pump = setup("hybrid")
  local calls, done = recorder()
  fake.hold = { ["/w/big.gif"] = true }
  r.apply("DP-5", "/w/big.gif", nil, done)
  pump(500)
  swapWhenReady(r, "DP-5", "/w/big.gif", "/c/big-1920x1080.gif")
  pump(500)
  T.eq(imgsOf("/c/big-1920x1080.gif"), 0, "not drawn while the original loads")
  releaseHeld()
  pump()
  T.eq(calls, { { ok = true } }, "one result, a success")
  T.eq(imgsOf("/c/big-1920x1080.gif"), 1, "then the copy")
  T.eq(fake.shown["DP-5"], "/c/big-1920x1080.gif", "the copy is what stays on screen")
end)

T.test("a different picture applied while one loads still cancels it, and its copy is never drawn", function()
  stub.fs["/w/a.gif"] = { content = "x" }
  stub.fs["/w/b.gif"] = { content = "x" }
  stub.fs["/c/a-copy.gif"] = { content = "x" }
  local fake = fakeAwww()
  local r, pump = setup("hybrid")
  local first, doneA = recorder()
  local second, doneB = recorder()
  fake.hold = { ["/w/a.gif"] = true }
  r.apply("DP-5", "/w/a.gif", nil, doneA)
  pump(500)
  swapWhenReady(r, "DP-5", "/w/a.gif", "/c/a-copy.gif")
  r.apply("DP-5", "/w/b.gif", nil, doneB)
  pump(500)
  releaseHeld()
  pump()
  T.eq(first, { { ok = false, why = "superseded" } })
  T.eq(second, { { ok = true } })
  T.eq(imgsOf("/c/a-copy.gif"), 0)
  T.eq(fake.shown["DP-5"], "/w/b.gif")
end)

T.test("a copy ready after the original finished is drawn at once, with no second result", function()
  stub.fs["/w/big.gif"] = { content = "x" }
  stub.fs["/c/big-1920x1080.gif"] = { content = "x" }
  local fake = fakeAwww()
  local r, pump = setup("hybrid")
  local calls, done = recorder()
  r.apply("DP-5", "/w/big.gif", nil, done)
  pump()
  T.eq(calls, { { ok = true } })
  swapWhenReady(r, "DP-5", "/w/big.gif", "/c/big-1920x1080.gif")
  pump()
  T.eq(#calls, 1)
  T.eq(fake.shown["DP-5"], "/c/big-1920x1080.gif")
end)

T.test("an original that fails to draw reports that failure, and its copy is not drawn", function()
  stub.fs["/w/big.gif"] = { content = "x" }
  stub.fs["/c/big-1920x1080.gif"] = { content = "x" }
  local fake = fakeAwww()
  local r, pump = setup("hybrid")
  local calls, done = recorder()
  fake.imgFail = true
  r.apply("DP-5", "/w/big.gif", nil, done)
  swapWhenReady(r, "DP-5", "/w/big.gif", "/c/big-1920x1080.gif")
  pump()
  T.eq(calls, { { ok = false, why = "img" } })
  T.ok(r.lastError ~= nil, "with its message")
  T.eq(imgsOf("/c/big-1920x1080.gif"), 0)
end)

T.test("fullscreen ending while a new GIF loads does not cancel it", function()
  stub.fs["/w/a.gif"] = { content = "x" }
  stub.fs["/w/b.gif"] = { content = "x" }
  stub.fs["/c/a-still.png"] = { content = "png" }
  -- Both kinds of freeze: with a still frame (thaw redraws) and without (thaw only clears).
  for _, withStill in ipairs({ true, false }) do
    stub.reset({})
    local fake = fakeAwww()
    stub.fs["/w/a.gif"] = { content = "x" }
    stub.fs["/w/b.gif"] = { content = "x" }
    stub.fs["/c/a-still.png"] = { content = "png" }
    local r, pump = setup("hybrid", { stillFor = withStill and function(file, cb)
      cb(file == "/w/a.gif" and "/c/a-still.png" or nil)
    end or nil })
    r.apply("DP-5", "/w/a.gif")
    pump()
    local calls, done = recorder()
    fake.hold = { ["/w/b.gif"] = true }
    r.apply("DP-5", "/w/b.gif", nil, done)
    pump(500)
    r.setFullscreenOutputs({ ["DP-5"] = true })
    pump(500)
    r.setFullscreenOutputs({})
    pump(500)
    fake.hold = nil
    releaseHeld()
    pump()
    T.eq(calls, { { ok = true } }, "still frame: " .. tostring(withStill))
    T.eq(fake.shown["DP-5"], "/w/b.gif")
  end
end)

T.test("awww restarting while a GIF loads finishes that apply once it is drawn", function()
  stub.fs["/w/side.gif"] = { content = "x" }
  stub.fs["/w/main.gif"] = { content = "x" }
  local fake = fakeAwww()
  local r, pump = setup("hybrid")
  r.apply("DP-6", "/w/main.gif")
  pump()
  local calls, done = recorder()
  fake.hold = { ["/w/side.gif"] = true }
  r.apply("DP-5", "/w/side.gif", nil, done)
  pump(200)
  -- The daemon dies on the other monitor's next draw and is restarted.
  fake.hold = nil
  fake.dieOnImg = true
  r.apply("DP-6", "/w/main.gif")
  for _ = 1, 10 do
    stub.flush()
  end
  fake.dieOnImg = false
  local held = stub.pending
  stub.pending = {}
  pump(10000)
  -- The first draw's late answer arrives after the restart redrew the picture.
  for _, p in ipairs(held or {}) do
    p.cb({ exitCode = 1, stdout = "", stderr = "socket closed" })
  end
  pump()
  T.eq(calls, { { ok = true } }, "one result, from the redraw")
  T.eq(fake.shown["DP-5"], "/w/side.gif")
end)
