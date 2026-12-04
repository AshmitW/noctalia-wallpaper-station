--!nonstrict
local convert = T.plugin("lib/convert.luau")
local util = T.plugin("lib/util.luau")
local stub = T.stub

T.test("frames and estimates", function()
  T.eq(convert.frames(6, 15), 90)
  T.eq(convert.frames(0.5, 15), 8)
  -- Real footage: 6 s at 15 fps, 2560x1440 came out at 158.6 MB.
  local low, high = convert.estimateGifRange(2560, 1440, 90)
  T.ok(low < 158.6e6 and high >= 158.6e6, "measured size inside the range")
  T.eq(convert.estimateGifBytes(2560, 1440, 90), high)
  -- Calibration points: 30 frames on 1440p + 1080p about 320 MB; 90 frames on 1080p 367 MB.
  T.near(convert.estimateAwwwMb(30, { { width = 2560, height = 1440 }, { width = 1920, height = 1080 } }), 320, 15)
  T.near(convert.estimateAwwwMb(90, { { width = 1920, height = 1080 } }), 367, 15)
  T.eq(convert.estimateAwwwMb(1, {}), 3)
end)

T.test("dialog estimates: awww per monitor at the monitor's size, size as a range", function()
  local mediaView = T.plugin("lib/ui/media_view.luau")
  local outs = { { name = "DP-6", width = 2560, height = 1440 }, { name = "DP-5", width = 1920, height = 1080 } }
  local est = mediaView.estimates({ length = 6, fps = 15, size = "largest" }, outs)
  T.eq(est.frames, 90)
  T.near(est.ramMb, 3 + 90 * 2560 * 1440 * 1.9 / 1e6, 2)
  T.near(est.ramAllMb, 3 + 90 * (2560 * 1440 + 1920 * 1080) * 1.9 / 1e6, 2)
  T.eq(est.ramWarn, false, "a normal wallpaper does not trip the 1500 MB warning")
  T.eq(est.sizeWarn, false, "nor does the default conversion trip the size warning")
  T.ok(est.bytesLow < 158.6e6 and est.bytes >= 158.6e6)
  T.eq(est.monitors, 2)
end)

T.test("suggestions shrink length and fps until under the limit", function()
  local sizes = { { width = 2560, height = 1440 }, { width = 1920, height = 1080 } }
  T.eq(convert.suggest(2, 10, sizes, 1500), nil)
  local s = convert.suggest(10, 30, sizes, 500)
  T.ok(s ~= nil)
  T.ok(convert.estimateAwwwMb(convert.frames(s.length, s.fps), sizes) <= 500)
end)

T.test("targets per mode", function()
  local outs = { { width = 2560, height = 1440 }, { width = 1920, height = 1080 }, { width = 2560, height = 1440 } }
  T.eq(#convert.targets("per_monitor", outs), 2, "duplicate sizes collapse")
  T.eq(convert.targets("largest", outs)[1], { width = 2560, height = 1440 })
  T.eq(convert.targets("custom", outs, 1281)[1], { width = 1280, height = 720 })
end)

T.test("convert argv follows the reference pipeline", function()
  local argv = convert.convertArgv({ input = "/v/a b.mp4", output = "/o/x.gif.part", start = 2, length = 4, fps = 12, width = 2560, height = 1440, progress = "/t/p" })
  local s = table.concat(argv, " ")
  T.ok(string.find(s, "fps=12,scale=2560:1440:force_original_aspect_ratio=increase:flags=lanczos,crop=2560:1440", 1, true) ~= nil, s)
  T.ok(string.find(s, "palettegen=stats_mode=diff", 1, true) ~= nil)
  T.ok(string.find(s, "paletteuse=dither=sierra2_4a:diff_mode=rectangle", 1, true) ~= nil)
  T.ok(util.contains(argv, "/v/a b.mp4"), "path passed as one argument")
  T.eq(argv[#argv], "/o/x.gif.part")
  T.ok(util.contains(argv, "-progress"))
  local bad = convert.convertArgv({ input = "-evil.mp4", output = "/o/x.gif", length = 1, fps = 10, width = 640, height = 360, dither = "$(rm)" })
  T.ok(util.contains(bad, "./-evil.mp4"))
  T.ok(string.find(table.concat(bad, " "), "dither=sierra2_4a", 1, true) ~= nil, "unknown dither replaced")
end)

T.test("crop rect matches the helper's box", function()
  -- Portrait 1080x1920 for a 2560x1440 monitor: full width, 16:9 tall band.
  local r = convert.cropRect(1080, 1920, 2560, 1440, 0.5, 0.5)
  T.eq(r.w, 1080)
  T.eq(r.h, 607)
  T.eq(r.x, 0)
  T.eq(r.y, 657)
  local top = convert.cropRect(1080, 1920, 2560, 1440, 0.5, 0)
  T.eq(top.y, 0)
  local whole = convert.cropRect(7680, 4320, 2560, 1440, 0.5, 0.5)
  T.eq({ whole.w, whole.h, whole.x, whole.y }, { 7680, 4320, 0, 0 }, "starts as the largest box that fits")
  T.near(convert.cropMinSize(7680, 4320, 2560, 1440), 1 / 3, 1e-9)
  local big = convert.cropRect(5120, 2880, 2560, 1440, 1, 1, 0.1)
  T.eq({ big.w, big.h }, { 2560, 1440 }, "zooming in stops at the monitor's pixel size")
  T.eq({ big.x, big.y }, { 2560, 1440 })
  local small = convert.cropRect(1280, 720, 2560, 1440, 0.5, 0.5, 0.5)
  T.eq({ small.w, small.h }, { 1280, 720 }, "a smaller image cannot zoom in")
end)

T.test("probe and progress parsing", function()
  local info = convert.parseProbe('{"streams":[{"width":1280,"height":720,"r_frame_rate":"30000/1001","nb_frames":"240"}],"format":{"duration":"8.008"}}')
  T.eq(info.width, 1280)
  T.near(info.fps, 29.97, 0.01)
  T.near(info.duration, 8.008, 0.001)
  T.eq(convert.parseProbe("nope"), nil)
  local p = convert.parseProgress("frame=10\nout_time_us=1500000\nprogress=continue\nframe=20\nout_time_us=3000000\nprogress=end\n")
  T.eq(p.seconds, 3)
  T.eq(p.done, true)
end)

T.test("pid wrapper keeps arguments out of the shell", function()
  local argv = convert.withPidFile("/t/x.pid", { "ffmpeg", "-i", "/a b/$(x).mp4" })
  T.eq(argv[1], "sh")
  T.eq(argv[3], 'echo "$$" > "$1"; shift; exec "$@"')
  T.eq(argv[5], "/t/x.pid")
  T.eq(argv[#argv], "/a b/$(x).mp4")
end)

T.test("runner finishes on progress=end and renames the part file", function()
  local timers = util.newTimers(function()
    return stub.clock
  end)
  local runner = convert.newRunner({ timers = timers })
  local result
  local job = runner.start({
    kind = "convert", label = "x", output = "/o/x.gif", duration = 4, dir = "/t",
    argvFor = function(part, progress)
      return { "ffmpeg", "-progress", progress, part }
    end,
    onDone = function(ok)
      result = ok
    end,
  })
  T.eq(stub.calls("run")[1].a[1], "sh")
  stub.fs[job.progressFile] = { content = "out_time_us=2000000\nprogress=continue\n" }
  stub.advance(600)
  timers.tick()
  stub.flush()
  T.near(job.progress, 0.5, 0.01)
  stub.fs[job.partFile] = { content = "gif" }
  stub.fs[job.progressFile] = { content = "out_time_us=4000000\nprogress=end\n" }
  stub.advance(600)
  timers.tick()
  stub.flush()
  T.eq(result, true)
  T.ok(stub.fs["/o/x.gif"] ~= nil)
  T.eq(stub.fs[job.partFile], nil)
  T.eq(runner.view()[1].state, "done")
end)

T.test("runner cancel kills by pid and removes partial output", function()
  local timers = util.newTimers(function()
    return stub.clock
  end)
  local runner = convert.newRunner({ timers = timers })
  local job = runner.start({ kind = "convert", output = "/o/y.gif", duration = 4, dir = "/t", argvFor = function()
    return { "ffmpeg" }
  end })
  stub.fs[job.pidFile] = { content = "4242\n" }
  stub.fs[job.partFile] = { content = "partial" }
  runner.cancel(job.id)
  local kill = stub.calls("run")[2].a
  T.eq(kill, { "kill", "-TERM", "4242" })
  T.eq(stub.fs[job.partFile], nil)
  T.eq(job.state, "cancelled")
end)

-- Integration through the real core.
local LIB = "/home/test/Pictures/Wallpapers"

local function boot(config)
  stub.commands = { find = true, ffmpeg = true, ffprobe = true, awww = true, ["awww-daemon"] = true, python3 = true }
  stub.fs[LIB .. "/anim.gif"] = { content = "gif" }
  stub.fs[LIB .. "/small.gif"] = { content = "gif" }
  stub.fs[LIB .. "/tall.jpg"] = { content = "jpg" }
  stub.fs["/data/library.json"] = { content = noctalia.json.encode({ schema = 1, scannedMs = 1, items = {
    { path = LIB .. "/anim.gif", mtime = 1, size = 10, gif = true, width = 3840, height = 2160 },
    { path = LIB .. "/small.gif", mtime = 1, size = 10, gif = true, width = 960, height = 540 },
    { path = LIB .. "/tall.jpg", mtime = 1, size = 10, width = 1080, height = 1920 },
  } }) }
  stub.dirs[LIB] = true
  for k, v in pairs(config or {}) do
    stub.config[k] = v
  end
  local shown = {}
  local up = false
  stub.onRun = function(argv)
    if type(argv) ~= "table" then
      return { exitCode = 0, stdout = "", stderr = "" }
    end
    if argv[1] == "awww-daemon" then
      up = true
    elseif argv[1] == "awww" and argv[2] == "query" then
      if not up then
        return { exitCode = 1, stdout = "", stderr = "" }
      end
      local list = {}
      for n, p in pairs(shown) do
        table.insert(list, { name = n, displaying = { image = p } })
      end
      return { exitCode = 0, stdout = noctalia.json.encode({ ns = list }), stderr = "" }
    elseif argv[1] == "awww" and argv[2] == "img" then
      shown[argv[6]] = argv[#argv]
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  local env = T.entry("core.luau")
  return env, env.wallpaperStation, shown
end

local function settle(env, ms)
  local t = 0
  while t < (ms or 2000) do
    stub.flush()
    env.update()
    stub.flush()
    stub.advance(50)
    t = t + 50
  end
end

T.test("gif apply shows the original first, then the per-monitor copy", function()
  local env, core, shown = boot({})
  env.onIpc("apply", LIB .. "/anim.gif DP-6")
  settle(env, 3000)
  T.eq(shown["DP-6"], LIB .. "/anim.gif", "original shown while the copy is prepared")
  local scaleJob
  for _, e in ipairs(stub.calls("run")) do
    if type(e.a) == "table" and e.a[1] == "sh" and util.contains(e.a, "-fps_mode") then
      scaleJob = e.a
    end
  end
  T.ok(scaleJob ~= nil, "gif scale job started through the pid wrapper")
  local job = nil
  for _, j in pairs(core.media.runner.jobs) do
    job = j
  end
  stub.fs[job.partFile] = { content = "scaled" }
  stub.fs[job.progressFile] = { content = "progress=end\n" }
  settle(env, 3000)
  T.ok(string.find(shown["DP-6"], "/gif-scaled/", 1, true) ~= nil, "prepared copy swapped in")
  T.ok(string.find(shown["DP-6"], "-2560x1440.gif", 1, true) ~= nil)
  T.eq(stub.surfaces["DP-6"], false)
  local swap
  for _, e in ipairs(stub.calls("run")) do
    if type(e.a) == "table" and e.a[2] == "img" and string.find(e.a[#e.a], "/gif-scaled/", 1, true) then
      swap = e.a
    end
  end
  T.eq(swap[12], "none", "the copy replaces the original without a second transition")
  T.eq(core.pruneRequested, false, "a finished copy triggers a prune on the next tick")
end)

T.test("a gif that already matches the monitor is used as is, with no copy", function()
  local env, core, shown = boot({})
  core.library.get(LIB .. "/anim.gif").width = 2560
  core.library.get(LIB .. "/anim.gif").height = 1440
  env.onIpc("apply", LIB .. "/anim.gif DP-6")
  settle(env, 3000)
  T.eq(shown["DP-6"], LIB .. "/anim.gif")
  T.eq(next(core.media.runner.jobs), nil, "no scale job")
  local waited = false
  core.prepareGifAll(LIB .. "/anim.gif", function()
    waited = true
  end)
  T.ok(next(core.media.runner.jobs) ~= nil, "DP-5 (1920x1080) still gets a copy")
  T.eq(waited, false)
end)

T.test("a gif of unknown size gets no copy, and per-monitor prefetch scales for its own output only", function()
  local env, core = boot({})
  local item = core.library.get(LIB .. "/anim.gif")
  item.width, item.height = nil, nil
  local done = false
  core.prepareGifAll(LIB .. "/anim.gif", function()
    done = true
  end)
  T.eq(next(core.media.runner.jobs), nil, "no copy before the size is known")
  T.ok(done)
  item.width, item.height = 3840, 2160
  core.prepareGifAll(LIB .. "/anim.gif", function() end, "DP-6")
  local outs = {}
  for _, j in pairs(core.media.runner.jobs) do
    table.insert(outs, j.output)
  end
  T.eq(#outs, 1, "one copy, for the queued output")
  T.ok(string.find(outs[1], "-2560x1440.gif", 1, true) ~= nil, outs[1])
end)

T.test("a gif smaller than the monitor gets no upscaled copy", function()
  local env, core, shown = boot({})
  env.onIpc("apply", LIB .. "/small.gif DP-6")
  settle(env, 2000)
  T.eq(shown["DP-6"], LIB .. "/small.gif")
  core.prepareGifAll(LIB .. "/small.gif", function() end)
  T.eq(next(core.media.runner.jobs), nil, "awww scales it; no copy for either monitor")
end)

T.test("a copy made for a queued gif is deleted when that entry leaves the queue unseen", function()
  local env, core = boot({})
  core.prepareGifAll(LIB .. "/anim.gif", function() end, "DP-6")
  local job
  for _, j in pairs(core.media.runner.jobs) do
    job = j
  end
  stub.fs[job.partFile] = { content = "scaled" }
  stub.fs[job.progressFile] = { content = "progress=end\n" }
  settle(env, 2000)
  local dest = job.output
  T.ok(stub.fs[dest] ~= nil, "copy made")
  core.sweepPrefetchCopies({ ["DP-6"] = { { path = LIB .. "/anim.gif", item = { path = LIB .. "/anim.gif" } } } })
  T.ok(stub.fs[dest] ~= nil, "kept while still queued")
  core.sweepPrefetchCopies({ ["DP-6"] = {} })
  T.eq(stub.fs[dest], nil, "deleted once dropped")
end)

T.test("converter start writes into the output folder and notifies with actions", function()
  local env, core = boot({})
  noctalia.state.set("cmd", { id = "g:1", sender = "grid", verb = "convert-start", args = { path = LIB .. "/clip.mp4", length = 4, fps = 12, size = "per_monitor" } })
  local n0 = stub.calls("notify")
  T.eq({ n0[#n0].a, n0[#n0].b }, { "notify.file_not_found_title", LIB .. "/clip.mp4" }, "T3: a missing input is not found, not 'no longer exists'")
  stub.fs[LIB .. "/clip.mp4"] = { content = "video" }
  noctalia.state.set("cmd", { id = "g:2", sender = "grid", verb = "convert-start", args = { path = LIB .. "/clip.mp4", length = 4, fps = 12, size = "per_monitor" } })
  local outs = {}
  for _, j in pairs(core.media.runner.jobs) do
    table.insert(outs, j.output)
  end
  table.sort(outs)
  T.eq(outs, { "/home/test/Pictures/Wallpapers/GIFs/clip-1920x1080.gif", "/home/test/Pictures/Wallpapers/GIFs/clip-2560x1440.gif" })
  for _, j in pairs(core.media.runner.jobs) do
    stub.fs[j.partFile] = { content = "gif" }
    stub.fs[j.progressFile] = { content = "progress=end\n" }
  end
  settle(env, 1500)
  local done = 0
  for _, n in ipairs(stub.notifications) do
    if n.title == "notify.convert_done" then
      done = done + 1
      T.eq(n.options.actions[1].id, "set")
    end
  end
  T.eq(done, 2)
  env.onConvertAction("set", "/home/test/Pictures/Wallpapers/GIFs/clip-2560x1440.gif")
  settle(env, 500)
  T.ok(stub.wallpapers["DP-6"] == "/home/test/Pictures/Wallpapers/GIFs/clip-2560x1440.gif")
end)

T.test("crop session: helper started, pointer moves the box, apply saves and sets", function()
  local env, core = boot({})
  noctalia.state.set("cmd", { id = "g:1", sender = "grid", verb = "crop-item", args = { card = { id = LIB .. "/tall.jpg", kind = "local", path = LIB .. "/tall.jpg", width = 1080, height = 1920 }, output = "DP-6" } })
  local crop = stub.state.crop
  T.eq(crop.active, true)
  local helper = nil
  for _, e in ipairs(stub.calls("run")) do
    if type(e.a) == "table" and e.a[1] == "python3" then
      helper = e.a
    end
  end
  T.ok(helper and string.find(helper[2], "scripts/crop_stream.py", 1, true) ~= nil)
  noctalia.state.set("cmd", { id = "g:2", sender = "grid", verb = "crop-move", args = { fx = 0.5, fy = 0.0 } })
  local st = noctalia.json.decode(stub.fs[string.gsub(crop.socket, "%.sock$", ".json")].content)
  T.eq(st.cy, 0)
  T.eq(st.monitorWidth, 2560)
  noctalia.state.set("cmd", { id = "g:3", sender = "grid", verb = "crop-apply", args = {} })
  local ff = nil
  for _, e in ipairs(stub.calls("run")) do
    if type(e.a) == "table" and e.a[1] == "ffmpeg" and util.contains(e.a, "-vf") then
      ff = e.a
    end
  end
  T.ok(ff ~= nil)
  T.ok(util.contains(ff, "crop=1080:607:0:0,scale=2560:1440:flags=lanczos"))
  stub.fs[ff[#ff]] = { content = "png" }
  settle(env, 500)
  T.eq(stub.wallpapers["DP-6"], "/home/test/Pictures/Wallpapers/Wallhaven/tall-crop-2560x1440.png")
  T.eq(stub.state.crop.active, false)
end)

T.test("review 1699: cropping the same picture again asks, then replaces or keeps both", function()
  local env = boot({})
  local card = { id = LIB .. "/tall.jpg", kind = "local", path = LIB .. "/tall.jpg", width = 1080, height = 1920 }
  local dest = "/home/test/Pictures/Wallpapers/Wallhaven/tall-crop-2560x1440.png"
  local seq = 0
  local function send(verb, args)
    seq = seq + 1
    noctalia.state.set("cmd", { id = "g:" .. seq, sender = "grid", verb = verb, args = args or {} })
  end
  local function lastCropOutput()
    local out
    for _, e in ipairs(stub.calls("run")) do
      if type(e.a) == "table" and e.a[1] == "ffmpeg" and util.contains(e.a, "-vf") then
        out = e.a[#e.a]
      end
    end
    return out
  end
  local function render(content)
    local out = lastCropOutput()
    stub.fs[out] = { content = content }
    settle(env, 500)
  end
  send("crop-item", { card = card, output = "DP-6" })
  send("crop-apply")
  render("first")
  T.eq(stub.fs[dest].content, "first")

  -- Same picture, same size: asks, renders nothing yet, and stays open.
  send("crop-item", { card = card, output = "DP-6" })
  local before = #stub.calls("run")
  send("crop-apply")
  T.eq(stub.state.crop.active, true, "the dialog stays")
  T.eq(stub.state.crop.existing, "tall-crop-2560x1440.png")
  local rendered = false
  for i = before + 1, #stub.calls("run") do
    local a = stub.calls("run")[i].a
    rendered = rendered or (type(a) == "table" and a[1] == "ffmpeg")
  end
  T.ok(not rendered, "nothing rendered before the answer")
  send("crop-keep-editing")
  T.eq(stub.state.crop.existing, nil, "back to editing")

  -- Replace: the new crop really replaces the file and is applied.
  send("crop-apply")
  send("crop-apply", { mode = "replace" })
  render("second")
  T.eq(stub.fs[dest].content, "second", "the new crop, not the old file")
  T.eq(stub.wallpapers["DP-6"], dest)
  T.eq(stub.state.crop.active, false)

  -- Keep both: a numbered copy, the old one untouched.
  send("crop-item", { card = card, output = "DP-6" })
  send("crop-apply")
  send("crop-apply", { mode = "keep" })
  render("third")
  local second = "/home/test/Pictures/Wallpapers/Wallhaven/tall-crop-2560x1440-2.png"
  T.eq(stub.fs[second].content, "third")
  T.eq(stub.fs[dest].content, "second")
  T.eq(stub.wallpapers["DP-6"], second)
end)

-- A crop session against a save folder that may already hold files. before(dir) runs after
-- the crop is rendered and before it is saved, to simulate a file appearing meanwhile.
local function cropOnce(env, args, before)
  local card = { id = LIB .. "/tall.jpg", kind = "local", path = LIB .. "/tall.jpg", width = 1080, height = 1920 }
  noctalia.state.set("cmd", { id = "c:" .. stub.clock .. ":1", sender = "grid", verb = "crop-item", args = { card = card, output = "DP-6" } })
  noctalia.state.set("cmd", { id = "c:" .. stub.clock .. ":2", sender = "grid", verb = "crop-apply", args = args })
  local out
  for _, e in ipairs(stub.calls("run")) do
    if type(e.a) == "table" and e.a[1] == "ffmpeg" and util.contains(e.a, "-vf") then
      out = e.a[#e.a]
    end
  end
  if before then
    before()
  end
  stub.fs[out] = { content = "new crop" }
  settle(env, 500)
end

T.test("Save as new copy takes the first free number and never overwrites", function()
  local dir = "/home/test/Pictures/Wallpapers/Wallhaven/"
  local base = dir .. "tall-crop-2560x1440"
  local env = boot({})
  for _, n in ipairs({ "", "-2", "-3", "-4" }) do
    stub.fs[base .. n .. ".png"] = { content = "old" .. n }
  end
  cropOnce(env, { mode = "keep" })
  T.eq(stub.fs[base .. "-5.png"].content, "new crop", "-2 to -4 taken: -5")
  T.eq(stub.wallpapers["DP-6"], base .. "-5.png")

  stub.fs[base .. "-6.png"] = { content = "theirs" }
  cropOnce(env, { mode = "keep" })
  T.eq(stub.fs[base .. "-6.png"].content, "theirs", "someone else's -6 is untouched")
  T.eq(stub.fs[base .. "-7.png"].content, "new crop", "the crop goes to -7")

  stub.fs[base .. "-3.png"] = nil
  cropOnce(env, { mode = "keep" })
  T.eq(stub.fs[base .. "-3.png"].content, "new crop", "a gap is filled")
  for _, n in ipairs({ "", "-2", "-4" }) do
    T.eq(stub.fs[base .. n .. ".png"].content, "old" .. n, "older crops untouched: " .. n)
  end
end)

T.test("a name taken while the crop renders does not drop the crop", function()
  local dir = "/home/test/Pictures/Wallpapers/Wallhaven/"
  local base = dir .. "tall-crop-2560x1440"
  local env = boot({})
  -- A plain Apply on a free name; another program takes it during the render.
  cropOnce(env, {}, function()
    stub.fs[base .. ".png"] = { content = "theirs" }
  end)
  T.eq(stub.fs[base .. ".png"].content, "theirs", "their file is untouched")
  T.eq(stub.fs[base .. "-2.png"].content, "new crop", "the crop is saved under the next free name")
  T.eq(stub.wallpapers["DP-6"], base .. "-2.png", "and that is what is applied")
  -- Save as new copy picked -3; it is taken during the render too.
  cropOnce(env, { mode = "keep" }, function()
    stub.fs[base .. "-3.png"] = { content = "theirs too" }
  end)
  T.eq(stub.fs[base .. "-3.png"].content, "theirs too")
  T.eq(stub.fs[base .. "-4.png"].content, "new crop")
end)

T.test("frame-to-image mapping undoes the letterbox", function()
  boot({})
  local media = T.plugin("lib/media.luau")
  local x, y = media.frameToImage(0.5, 0.5, 1080, 1920)
  T.eq({ x, y }, { 0.5, 0.5 })
  local lx = media.frameToImage(0.2, 0.5, 1080, 1920)
  T.eq(lx, 0, "click in the left letterbox clamps to the image edge")
end)

T.test("the converter's size estimate comes from a measured sample once it exists", function()
  local mediaView = T.plugin("lib/ui/media_view.luau")
  local outs = { { name = "DP-6", width = 2560, height = 1440 } }
  local c = { length = 3, fps = 15, size = "largest" }
  local guess = mediaView.estimates(c, outs, 3.0)
  T.eq(guess.measured, false)
  T.eq(guess.sizeWarn, false, "no warning from the unmeasured upper bound")
  T.near(convert.sampleBpp(960 * 540 * 15 * 0.06, 15), 0.06, 1e-9)
  local est = mediaView.estimates(c, outs, 3.0, 0.06)
  T.eq(est.measured, true)
  T.near(est.bytesLow, 2560 * 1440 * 45 * 0.06, 1)
  T.near(est.bytes, est.bytesLow * convert.SAMPLE_MARGIN, 1)
  -- Report 5: this clip came out at 11 MB; the sample-based range now contains it.
  T.ok(est.bytesLow <= 11e6 * 1.0 and est.bytes >= 9e6)
end)

T.test("probing a clip also measures a sample and publishes its bytes per pixel", function()
  local env, core = boot({})
  stub.fs[LIB .. "/clip.mp4"] = { content = "video" }
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "ffprobe" then
      return { exitCode = 0, stdout = '{"streams":[{"width":1280,"height":720,"r_frame_rate":"30/1"}],"format":{"duration":"3.0"}}', stderr = "" }
    elseif type(argv) == "table" and argv[1] == "ffmpeg" then
      stub.fs[argv[#argv]] = { content = "g", size = 960 * 540 * 15 * 0.1 }
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  noctalia.state.set("cmd", { id = "g:9", sender = "grid", verb = "convert-probe", args = { path = LIB .. "/clip.mp4" } })
  stub.flush()
  stub.flush()
  local p = stub.state.convert_probe
  T.eq(p.sampling, false)
  T.near(p.bpp, 0.1, 1e-9)
  T.eq(p.info.width, 1280)
  for path in pairs(stub.fs) do
    T.ok(string.find(path, "/sample-", 1, true) == nil, "sample removed")
  end
end)

T.test("F8: converting the same video again while the first runs gets a new name", function()
  local _, core = boot({})
  stub.fs[LIB .. "/long.mp4"] = { content = "video" }
  local args = { path = LIB .. "/long.mp4", length = 4, fps = 12, size = "largest" }
  noctalia.state.set("cmd", { id = "g:1", sender = "grid", verb = "convert-start", args = args })
  noctalia.state.set("cmd", { id = "g:2", sender = "grid", verb = "convert-start", args = args })
  local outs = {}
  for _, j in pairs(core.media.runner.jobs) do
    table.insert(outs, j.output)
  end
  table.sort(outs)
  T.eq(outs, { "/home/test/Pictures/Wallpapers/GIFs/long-2.gif", "/home/test/Pictures/Wallpapers/GIFs/long.gif" })
end)

-- Store review 1699, round 2: saves into the user's folders never replace a file there.
local function lastNotify(title)
  local found
  for _, n in ipairs(stub.notifications) do
    if n.title == title then
      found = n
    end
  end
  return found
end

local function lastSaveArgv()
  local found
  for _, e in ipairs(stub.calls("run")) do
    if type(e.a) == "table" and e.a[1] == "sh" and string.sub(tostring(e.a[2]), -15) == "scripts/save.sh" then
      found = e.a
    end
  end
  return found
end

T.test("crop: a name taken during the save gives -2, and the notification names that file", function()
  local base = "/home/test/Pictures/Wallpapers/Wallhaven/tall-crop-2560x1440"
  local env = boot({})
  stub.onSaveCopy = function()
    stub.fs[base .. ".png"] = { content = "theirs" }
  end
  cropOnce(env, {})
  T.eq(stub.fs[base .. ".png"].content, "theirs")
  T.eq(stub.fs[base .. "-2.png"].content, "new crop")
  T.eq(lastNotify("notify.crop_saved").body, "tall-crop-2560x1440-2.png")
  local argv = lastSaveArgv()
  T.eq({ argv[3], argv[6], argv[7], argv[8] }, { "new", "tall-crop-2560x1440", "png", "1" })
end)

T.test("crop: Save as new copy starts at -2; Replace replaces, but never a folder", function()
  local base = "/home/test/Pictures/Wallpapers/Wallhaven/tall-crop-2560x1440"
  local env = boot({})
  cropOnce(env, { mode = "keep" })
  T.eq(stub.fs[base .. "-2.png"].content, "new crop", "a new copy, even with the plain name free")
  T.eq(stub.fs[base .. ".png"], nil)
  T.eq(lastSaveArgv()[8], "2")
  stub.fs[base .. ".png"] = { content = "old" }
  cropOnce(env, { mode = "replace" })
  T.eq(lastSaveArgv()[3], "replace")
  T.eq(stub.fs[base .. ".png"].content, "new crop")
  stub.fs[base .. ".png"] = nil
  stub.dirs[base .. ".png"] = true
  local errors = #stub.calls("notifyError")
  cropOnce(env, { mode = "replace" })
  T.ok(stub.dirs[base .. ".png"], "the folder is still there")
  local e = stub.calls("notifyError")
  T.ok(#e > errors and e[#e].a == "notify.crop_failed", "the crop says it failed")
end)

T.test("crop: no free name left says so", function()
  local env = boot({})
  stub.saveExits = { 4 }
  cropOnce(env, {})
  local e = stub.calls("notifyError")
  T.eq({ e[#e].a, e[#e].b }, { "notify.crop_failed", "notify.no_free_name" })
end)

T.test("converter: ffmpeg writes only into the cache; the GIF is published without replacing a file", function()
  local _, core = boot({})
  stub.fs[LIB .. "/clip.mp4"] = { content = "video" }
  local folder = "/home/test/Pictures/Wallpapers/GIFs/"
  noctalia.state.set("cmd", { id = "g:1", sender = "grid", verb = "convert-start", args = { path = LIB .. "/clip.mp4", length = 4, fps = 12, size = "largest" } })
  local job
  for _, j in pairs(core.media.runner.jobs) do
    job = j
  end
  T.ok(string.sub(job.partFile, 1, #"/data/cache/convert-tmp/") == "/data/cache/convert-tmp/", "ffmpeg output in the cache: " .. job.partFile)
  for _, e in ipairs(stub.calls("run")) do
    if type(e.a) == "table" then
      for _, a in ipairs(e.a) do
        T.ok(not (type(a) == "string" and string.find(a, folder, 1, true) == 1 and string.find(a, "%.part$")),
          "nothing half-written in the output folder: " .. tostring(a))
      end
    end
  end
  -- Another program creates clip.gif while the conversion runs.
  stub.fs[folder .. "clip.gif"] = { content = "theirs" }
  stub.fs[job.partFile] = { content = "gif" }
  stub.fs[job.progressFile] = { content = "progress=end\n" }
  for _ = 1, 30 do
    stub.flush()
    core.timers.tick()
    stub.advance(50)
  end
  stub.flush()
  T.eq(stub.fs[folder .. "clip.gif"].content, "theirs", "their file is untouched")
  T.eq(stub.fs[folder .. "clip-2.gif"].content, "gif")
  T.eq(job.output, folder .. "clip-2.gif")
  T.eq(job.state, "done")
  T.eq(stub.fs[job.partFile], nil, "the cache copy is removed")
  T.eq(lastNotify("notify.convert_done").body, "clip-2.gif")
  T.eq(lastNotify("notify.convert_done").options.context, folder .. "clip-2.gif")
end)

T.test("converter: Cancel while the finished GIF is being saved does not drop it", function()
  local _, core = boot({})
  stub.fs[LIB .. "/clip.mp4"] = { content = "video" }
  noctalia.state.set("cmd", { id = "g:1", sender = "grid", verb = "convert-start", args = { path = LIB .. "/clip.mp4", length = 4, fps = 12, size = "largest" } })
  local job
  for _, j in pairs(core.media.runner.jobs) do
    job = j
  end
  stub.onSaveCopy = function()
    T.ok(job.saving, "saving while the copy runs")
    core.media.runner.cancel(job.id)
  end
  stub.fs[job.partFile] = { content = "gif" }
  stub.fs[job.progressFile] = { content = "progress=end\n" }
  for _ = 1, 30 do
    stub.flush()
    core.timers.tick()
    stub.advance(50)
  end
  stub.flush()
  T.eq(job.state, "done")
  T.ok(stub.fs["/home/test/Pictures/Wallpapers/GIFs/clip.gif"] ~= nil)
end)

T.test("a conversion still being written is protected from cache trimming; a leftover is not", function()
  local _, core = boot({})
  stub.fs[LIB .. "/clip.mp4"] = { content = "video" }
  noctalia.state.set("cmd", { id = "g:1", sender = "grid", verb = "convert-start", args = { path = LIB .. "/clip.mp4", length = 4, fps = 12, size = "largest" } })
  local job
  for _, j in pairs(core.media.runner.jobs) do
    job = j
  end
  T.ok(core.protectedPaths()[job.partFile], "running: protected")
  core.media.runner.cancel(job.id)
  T.eq(core.protectedPaths()[job.partFile], nil, "ended: not protected")
end)

T.test("cropping needs a save folder: nothing is saved next to the picture or anywhere else", function()
  local env = boot({ save_folder = "" })
  local card = { id = LIB .. "/tall.jpg", kind = "local", path = LIB .. "/tall.jpg", width = 1080, height = 1920 }
  local errors = #stub.calls("notifyError")
  noctalia.state.set("cmd", { id = "n:1", sender = "grid", verb = "crop-item", args = { card = card, output = "DP-6" } })
  local e = stub.calls("notifyError")
  T.eq({ #e - errors, e[#e].a, e[#e].b }, { 1, "action.crop", "notify.need_save_folder" })
  T.ok(not (stub.state.crop and stub.state.crop.active), "no crop started")
  -- The setting cleared while a crop is open: Apply says so and saves nothing.
  stub.config.save_folder = "/home/test/Pictures/Wallpapers/Wallhaven"
  noctalia.state.set("cmd", { id = "n:2", sender = "grid", verb = "crop-item", args = { card = card, output = "DP-6" } })
  T.eq(stub.state.crop.active, true)
  stub.config.save_folder = ""
  -- The same error within a minute is shown once; this one comes later.
  stub.advance(61000)
  local before = #stub.calls("notifyError")
  noctalia.state.set("cmd", { id = "n:3", sender = "grid", verb = "crop-apply", args = {} })
  settle(env, 500)
  local said = false
  e = stub.calls("notifyError")
  for i = before + 1, #e do
    said = said or (e[i].a == "action.crop" and e[i].b == "notify.need_save_folder")
  end
  T.ok(said, "Apply says a save folder is needed")
  T.eq(lastSaveArgv(), nil, "nothing saved")
  T.eq(stub.state.crop.active, true, "the crop stays open")
end)
