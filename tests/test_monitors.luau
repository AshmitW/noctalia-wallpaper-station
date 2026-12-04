--!nonstrict
-- Monitor counts and names (report 6, M1-M6): 1, 2, 3 and 4 outputs, a portrait one, a
-- mixed-scale one and long connector names, rendered through the real core and grid.
local stub = T.stub
local outputs = T.plugin("lib/outputs.luau")
local LIB = "/home/test/Pictures/Wallpapers"

local LAYOUTS = {
  [1] = {
    { name = "DP-6", description = "MSI MAG 271QPX E2", width = 2560, height = 1440, x = 0, y = 0, scale = 1, focused = true },
  },
  [3] = {
    { name = "DP-5", description = "Acer VG240Y P", width = 1920, height = 1080, x = 0, y = 0, scale = 1, focused = false },
    { name = "DP-6", description = "MSI MAG 271QPX E2", width = 2560, height = 1440, x = 1920, y = 0, scale = 1, focused = true },
    { name = "HDMI-A-1", description = "Dell U2720Q", width = 1920, height = 1080, x = 4480, y = 0, scale = 2, focused = false },
  },
  [4] = {
    { name = "DP-5", description = "Acer VG240Y P", width = 1920, height = 1080, x = 0, y = 0, scale = 1, focused = false },
    { name = "DP-6", description = "MSI MAG 271QPX E2", width = 2560, height = 1440, x = 1920, y = 0, scale = 1, focused = true },
    { name = "HDMI-A-1", description = "Dell U2720Q", width = 1280, height = 720, x = 4480, y = 0, scale = 1.5, focused = false },
    { name = "HEADLESS-LONG-CONNECTOR-NAME-7", description = "", width = 1080, height = 1920, x = 6400, y = 0, scale = 1, focused = false },
  },
}

local function seed(n)
  local items = {}
  for i = 1, n do
    local p = string.format("%s/img%03d.jpg", LIB, i)
    table.insert(items, { path = p, mtime = i, size = 1000, width = 2560, height = 1440, thumb = "/data/cache/thumbs/" .. i .. ".webp" })
    stub.fs[p] = { content = "x" }
  end
  stub.fs["/data/library.json"] = { content = noctalia.json.encode({ schema = 1, scannedMs = 1, items = items }) }
  stub.dirs[LIB] = true
end

local function boot(count, config)
  stub.outputsList = LAYOUTS[count]
  seed(6)
  stub.commands = { find = true, ffmpeg = true, ffprobe = true }
  for k, v in pairs(config or {}) do
    stub.config[k] = v
  end
  local coreEnv = T.entry("core.luau")
  local core = coreEnv.wallpaperStation
  core.jobs.sliceSteps = math.huge
  core.jobs.deferWithinMs = -1
  core.jobs.drain()
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  local grid = T.entry("grid.luau", stub.entryGlobals("panel"))
  grid.onOpen("local")
  stub.flush()
  return core, grid, coreEnv
end

local function buttonsUnder(tree, key)
  local node = stub.byKey(tree, key)
  if node == nil then
    return nil
  end
  return stub.find(node, function(n)
    return n.type == "button" and type(n.props.key) == "string" and string.match(n.props.key, "^pa%-apply%-") ~= nil
  end)
end

local function texts(tree)
  local out = {}
  for _, n in ipairs(stub.find(tree, function(n) return n.props and type(n.props.text) == "string" end)) do
    table.insert(out, n.props.text)
  end
  return table.concat(out, "\\n")
end

T.test("monitor names come from position, settings and stay unique", function()
  local two = outputs.normalize({
    { name = "DP-6", width = 2560, height = 1440, x = 1920, y = 0, scale = 1 },
    { name = "DP-5", width = 1920, height = 1080, x = 0, y = 0, scale = 1 },
  })
  T.eq(outputs.label(two), { ["DP-5"] = "monitor.left", ["DP-6"] = "monitor.right" })
  local stack = outputs.normalize({
    { name = "A-1", width = 1920, height = 1080, x = 0, y = 1080, scale = 1 },
    { name = "B-1", width = 1920, height = 1080, x = 0, y = 0, scale = 1 },
  })
  T.eq(outputs.label(stack), { ["A-1"] = "monitor.bottom", ["B-1"] = "monitor.top" })
  local four = outputs.normalize(LAYOUTS[4])
  local names = outputs.label(four)
  T.eq(names["HEADLESS-LONG-CONNECTOR-NAME-7"], "monitor.number{n=4}", "four or more: Monitor N, left to right")
  local renamed = outputs.normalize(LAYOUTS[3])
  T.eq(outputs.label(renamed, outputs.parseNames({ "DP-6 = Desk", "HDMI-A-1=Desk" }))["HDMI-A-1"], "Desk (HDMI-A-1)", "duplicates stay unique")
  T.eq(outputs.resolve(four, "monitor.number{n=4}"), "HEADLESS-LONG-CONNECTOR-NAME-7")
  T.eq(outputs.resolve(four, "DP-5"), "DP-5")
  T.eq(outputs.resolve(four, "nope"), nil)
end)

T.test("one monitor: no per-monitor buttons, menu entries, headings, scope wording or monitor prefixes", function()
  local core, grid = boot(1, { rotation_enabled = true, scope = "per-monitor" })
  T.eq(stub.byKey(stub.lastTree, "pa-apply-to"), nil, "a single Apply")
  grid.onKey("period", true)
  T.eq(#stub.find(stub.lastTree, function(n) return type(n.props.key) == "string" and string.find(n.props.key, "m-apply@", 1, true) == 1 end), 0)
  grid.onKey("period", true)
  T.ok(string.find(texts(stub.lastTree), "preview.fit", 1, true) ~= nil, "the fit line has no monitor name")
  core.station.refill()
  core.publishStatus()
  grid.onOpen("rotation")
  stub.flush()
  local t = texts(stub.lastTree)
  T.eq(stub.byKey(stub.lastTree, "rot-scope"), nil, "no scope control")
  T.eq(stub.byKey(stub.lastTree, "color-source"), nil, "no color-source line")
  T.ok(stub.byKey(stub.lastTree, "rot-interval") ~= nil, "the interval is there")
  T.eq(stub.byKey(stub.lastTree, "qh-DP-6"), nil, "no monitor heading in Up next")
  T.ok(string.find(t, "DP-6", 1, true) == nil, "no connector name anywhere on the Rotation screen")
end)

for _, count in ipairs({ 3, 4 }) do
  T.test(count .. " monitors: Apply-to stays one row with friendly names, and Up next is grouped in screen order", function()
    local core, grid, coreEnv = boot(count, { rotation_enabled = true, scope = "per-monitor" })
    local tree = stub.lastTree
    local group = stub.byKey(tree, "pa-apply-to")
    T.ok(group ~= nil, "Apply to group")
    if count <= 3 then
      local buttons = buttonsUnder(tree, "pa-apply-to")
      T.eq(#buttons, count, "one button per monitor")
      local row = stub.byKey(tree, "pa-apply-row")
      T.eq(#stub.find(row, function(n) return n.type == "button" end), count, "all on one row")
      for _, b in ipairs(buttons) do
        T.eq(b.props.width, buttons[1].props.width, "equal widths")
        T.ok(string.find(b.props.text, "monitor.", 1, true) == 1, "friendly name, not a connector: " .. tostring(b.props.text))
      end
    else
      local sel = stub.byKey(tree, "pa-apply-select")
      T.ok(sel ~= nil, "four or more: a monitor dropdown")
      T.eq(#sel.props.options, count)
      for _, o in ipairs(sel.props.options) do
        T.ok(string.find(o, "monitor.", 1, true) == 1, "friendly name: " .. o)
      end
      T.eq(stub.byKey(tree, "pa-apply-chosen").props.text, "preview.apply_here", "not a second Apply")
      sel.props.onChange("3")
      stub.byKey(tree, "pa-apply-chosen").props.onClick()
      local sets = stub.calls("setWallpaper")
      T.eq(sets[#sets].a, "HEADLESS-LONG-CONNECTOR-NAME-7", "the chosen monitor gets it")
    end
    -- Actions come before the per-monitor fit lines, so more monitors never push them down.
    local order = {}
    for i, n in ipairs(stub.find(tree, function(n) return n.props and (n.props.key == "pa-apply" or n.props.key == "pa-favorite" or n.props.text == "preview.fit") end)) do
      order[n.props.key or n.props.text] = i
    end
    T.ok(order["pa-favorite"] ~= nil, "Favorite is rendered")
    core.station.refill()
    for _ = 1, 40 do
      stub.flush()
      stub.advance(100)
      coreEnv.update()
    end
    core.publishStatus()
    grid.onOpen("rotation")
    stub.flush()
    local headings = stub.find(stub.lastTree, function(n) return type(n.props.key) == "string" and string.sub(n.props.key, 1, 3) == "qh-" end)
    T.eq(#headings, count, "one Up next heading per monitor")
    local prevX = -1
    for _, h in ipairs(headings) do
      local conn = string.sub(h.props.key, 4)
      local o = outputs.byName(outputs.normalize(LAYOUTS[count]), conn)
      T.ok(o.x > prevX, "headings in left-to-right order")
      prevX = o.x
      T.ok(string.find(h.props.text, "monitor.", 1, true) == 1)
    end
    T.ok(string.find(texts(stub.lastTree), "HEADLESS-LONG", 1, true) == nil, "no long connector names on screen")
  end)
end

T.test("commands accept a monitor name as well as a connector", function()
  local core, _, coreEnv = boot(3, { monitor_names = { "DP-5=Side Screen" } })
  coreEnv.onIpc("apply", LIB .. "/img002.jpg sidescreen")
  local sets = stub.calls("setWallpaper")
  T.eq(sets[#sets].a, "DP-5", "a renamed monitor, spaces and case ignored")
  coreEnv.onIpc("apply", LIB .. "/img003.jpg HDMI-A-1")
  sets = stub.calls("setWallpaper")
  T.eq(sets[#sets].a, "HDMI-A-1", "connectors still work")
  local errors = #stub.calls("notifyError")
  coreEnv.onIpc("next", "nowhere")
  local n = stub.calls("notify")
  T.eq(n[#n].a, "ipc.title", "T4: a plain title, the sentence is the body")
  T.ok(string.find(n[#n].b, "notify.no_such_monitor{", 1, true) == 1 and string.find(n[#n].b, "name=nowhere", 1, true) ~= nil)
  T.eq(#stub.calls("notifyError"), errors, "S20: a typo is not a critical notification")
  T.ok(core ~= nil)
end)

T.test("N3: a portrait monitor's queue gets portrait images, with GIFs in the library", function()
  stub.outputsList = {
    { name = "DP-6", description = "MSI", width = 2560, height = 1440, x = 0, y = 0, scale = 1, focused = true },
    { name = "HEADLESS-LONG-CONNECTOR-NAME-X", description = "", width = 1080, height = 1920, x = 2560, y = 0, scale = 1, focused = false },
  }
  local items = {}
  local function add(name, w, h, gif)
    local p = LIB .. "/" .. name
    table.insert(items, { path = p, mtime = #items + 1, size = 1000, width = w, height = h, gif = gif or nil, thumb = "/data/cache/thumbs/" .. name .. ".webp" })
    stub.fs[p] = { content = "x" }
  end
  for i = 1, 6 do
    add(string.format("tall-%02d.jpg", i), 1080, 1920)
    add(string.format("wide-%02d.jpg", i), 2560, 1440)
  end
  add("square.gif", 1200, 1200, true)
  add("landscape.gif", 960, 540, true)
  add("wide.gif", 2560, 1440, true)
  stub.fs["/data/library.json"] = { content = noctalia.json.encode({ schema = 1, scannedMs = 1, items = items }) }
  stub.dirs[LIB] = true
  stub.commands = { find = true, ffmpeg = true, ffprobe = true }
  stub.config.rotation_enabled = true
  stub.config.scope = "per-monitor"
  stub.config.prefetch_count = 3
  local coreEnv = T.entry("core.luau")
  local core = coreEnv.wallpaperStation
  core.jobs.sliceSteps = math.huge
  core.jobs.deferWithinMs = -1
  for _ = 1, 30 do
    stub.flush()
    stub.advance(100)
    coreEnv.update()
  end
  local slot = "HEADLESS-LONG-CONNECTOR-NAME-X"
  for round = 1, 8 do
    coreEnv.onIpc("next", "")
    for _ = 1, 10 do
      stub.flush()
      stub.advance(100)
      coreEnv.update()
    end
    for _, e in ipairs(core.station.queues[slot] or {}) do
      local p = e.item.path or ""
      T.ok(string.find(p, "/tall-", 1, true) ~= nil, "round " .. round .. ": portrait monitor queued " .. p)
    end
    local cur = core.state.data.current[slot]
    T.ok(cur and string.find(cur.path or "", "/tall-", 1, true) ~= nil, "round " .. round .. ": portrait monitor shows " .. tostring(cur and cur.path))
  end
end)

T.test("N6: monitor model names drop the serial and the repeated connector", function()
  T.eq(outputs.modelName("Acer Technologies VG240Y P 0x9510B47F (DP-5)", "DP-5"), "Acer VG240Y P")
  T.eq(outputs.modelName("Microstep MAG 271QPX E2  (DP-6)", "DP-6"), "MSI MAG 271QPX E2")
  T.eq(outputs.modelName("Dell Inc. DELL U2720Q 1234567 (HDMI-A-1)", "HDMI-A-1"), "Dell DELL U2720Q")
  T.eq(outputs.modelName("", "X-1"), "")
end)

T.test("P2: a portrait monitor gets portrait pictures from 3,000 items with under 1% portrait", function()
  stub.outputsList = {
    { name = "DP-6", description = "MSI", width = 2560, height = 1440, x = 0, y = 0, scale = 1, focused = true },
    { name = "WSTEST", description = "", width = 1080, height = 1920, x = 2560, y = 0, scale = 1, focused = false },
  }
  local items = {}
  -- Like the tester's library: 25 known portraits (0.8%), the rest not measured yet (they
  -- measure as landscape), and a second source with only landscape pictures.
  for i = 1, 3000 do
    local tall = i % 120 == 0
    local p = string.format("%s/%s-%04d.jpg", LIB, tall and "tall" or "wide", i)
    table.insert(items, { path = p, mtime = i, size = 1000, width = tall and 1080 or nil, height = tall and 1920 or nil })
    stub.fs[p] = { content = "x" }
  end
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "ffmpeg" then
      local dest
      for i, a in ipairs(argv) do
        if a == "webp" and argv[i - 1] == "-f" then
          dest = argv[i + 1]
        end
      end
      if dest then
        stub.fs[dest] = { content = "thumb" }
        return { exitCode = 0, stdout = "", stderr = "Stream #0:0: Video: mjpeg, yuvj420p, 2560x1440, 1 fps\n" }
      end
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  stub.fs["/data/library.json"] = { content = noctalia.json.encode({ schema = 1, scannedMs = 1, items = items }) }
  stub.dirs[LIB] = true
  stub.commands = { find = true, ffmpeg = true, ffprobe = true }
  stub.config.rotation_enabled = true
  stub.config.scope = "per-monitor"
  local coreEnv = T.entry("core.luau")
  local core = coreEnv.wallpaperStation
  core.jobs.sliceSteps = math.huge
  core.jobs.deferWithinMs = -1
  local function settle(n)
    for _ = 1, n do
      stub.flush()
      stub.advance(100)
      coreEnv.update()
    end
  end
  -- Mixed preset: a Picks source holding only landscape Wallhaven pictures.
  for i = 1, 6 do
    table.insert(core.state.data.picks, { id = "wallhaven:land" .. i, kind = "wallhaven", whId = "land" .. i, width = 2560, height = 1440,
      url = "https://w.wallhaven.cc/full/la/wallhaven-land" .. i .. ".jpg", ext = "jpg" })
  end
  core.station.setPreset("mixed")
  settle(30)
  local tall, wide = 0, 0
  for _ = 1, 12 do
    coreEnv.onIpc("next", "WSTEST")
    settle(8)
    local cur = core.state.data.current["WSTEST"]
    if cur and string.find(cur.path or "", "/tall-", 1, true) then
      tall = tall + 1
    else
      wide = wide + 1
    end
  end
  T.eq(wide, 0, "portrait picks: " .. tall .. ", landscape: " .. wide)
end)

T.test("P2 live: a monitor that turns portrait after its queue filled does not get the queued landscape pictures", function()
  stub.outputsList = {
    { name = "DP-6", description = "MSI", width = 2560, height = 1440, x = 0, y = 0, scale = 1, focused = true },
    { name = "WSTEST", description = "", width = 1920, height = 1080, x = 2560, y = 0, scale = 1, focused = false },
  }
  local items = {}
  for i = 1, 600 do
    local tall = i % 40 == 0
    local p = string.format("%s/%s-%04d.jpg", LIB, tall and "tall" or "wide", i)
    table.insert(items, { path = p, mtime = i, size = 1000, width = tall and 1080 or 2560, height = tall and 1920 or 1440 })
    stub.fs[p] = { content = "x" }
  end
  stub.fs["/data/library.json"] = { content = noctalia.json.encode({ schema = 1, scannedMs = 1, items = items }) }
  stub.dirs[LIB] = true
  stub.commands = { find = true, ffmpeg = true, ffprobe = true }
  stub.config.rotation_enabled = true
  stub.config.scope = "per-monitor"
  stub.config.prefetch_count = 3
  local coreEnv = T.entry("core.luau")
  local core = coreEnv.wallpaperStation
  core.jobs.sliceSteps = math.huge
  core.jobs.deferWithinMs = -1
  local function settle(n)
    for _ = 1, n do
      stub.flush()
      stub.advance(100)
      coreEnv.update()
    end
  end
  settle(30)
  T.ok(#(core.station.queues.WSTEST or {}) > 0, "landscape picks queued while the monitor was landscape")
  -- The monitor is turned portrait (transform), with its queue full of landscape pictures.
  -- Noctalia does not necessarily report a transform as an output change: no callback here.
  stub.outputsList[2] = { name = "WSTEST", description = "", width = 1080, height = 1920, x = 2560, y = 0, scale = 1, focused = false }
  settle(20)
  local wide = {}
  for _ = 1, 8 do
    coreEnv.onIpc("next", "WSTEST")
    settle(8)
    local cur = core.state.data.current.WSTEST
    if not (cur and string.find(cur.path or "", "/tall-", 1, true)) then
      table.insert(wide, tostring(cur and cur.path))
    end
  end
  T.eq(wide, {}, "every change after the turn is portrait")
end)

T.test("Q8: a monitor that goes away (without an output event) leaves Up next and the schedule text", function()
  stub.outputsList = {
    { name = "DP-5", description = "", width = 2560, height = 1440, x = 0, y = 0, scale = 1, focused = false },
    { name = "DP-6", description = "", width = 2560, height = 1440, x = 2560, y = 0, scale = 1, focused = true },
  }
  local items = {}
  for i = 1, 40 do
    local p = string.format("%s/w-%03d.jpg", LIB, i)
    table.insert(items, { path = p, mtime = i, size = 1000, width = 2560, height = 1440 })
    stub.fs[p] = { content = "x" }
  end
  stub.fs["/data/library.json"] = { content = noctalia.json.encode({ schema = 1, scannedMs = 1, items = items }) }
  stub.dirs[LIB] = true
  stub.commands = { find = true, ffmpeg = true, ffprobe = true }
  stub.config.rotation_enabled = true
  stub.config.scope = "per-monitor"
  local coreEnv = T.entry("core.luau")
  local core = coreEnv.wallpaperStation
  core.jobs.sliceSteps = math.huge
  core.jobs.deferWithinMs = -1
  local grid = T.entry("grid.luau", stub.entryGlobals("panel"))
  core.state.data.ui.firstRunDone = true
  local function settle(n)
    for _ = 1, n do
      stub.flush()
      stub.advance(200)
      coreEnv.update()
      grid.update()
    end
  end
  settle(20)
  grid.onOpen("rotation")
  settle(5)
  T.ok(#stub.find(stub.lastTree, function(n) return n.props and n.props.key == "qh-DP-5" end) > 0, "both monitors listed first")
  table.remove(stub.outputsList, 1)
  settle(20)
  T.eq(#stub.find(stub.lastTree, function(n) return n.props and n.props.key == "qh-DP-5" end), 0, "no Up next group for the gone monitor")
  T.eq(#stub.find(stub.lastTree, function(n) return n.type == "label" and string.find(tostring(n.props.text), "rotation.summary", 1, true) == 1
    and string.find(tostring(n.props.text), "rotation.summary_one", 1, true) == nil end), 0, "one-monitor schedule text")
end)

T.test("R4: with no size known (3,422 items, 39 tall), the size pass gives a portrait monitor 10 portrait picks", function()
  stub.outputsList = {
    { name = "DP-6", description = "MSI", width = 2560, height = 1440, x = 0, y = 0, scale = 1, focused = true },
    { name = "WSTEST", description = "", width = 1080, height = 1920, x = 2560, y = 0, scale = 1, focused = false },
  }
  -- The tester's library: no item measured, 39 of 3,422 portrait. Thumbnails would measure
  -- everything as landscape, so only the header reader can find the tall ones.
  local items, real = {}, {}
  for i = 1, 3422 do
    local tall = i % 87 == 0 and #items < 3422
    local p = string.format("%s/%s-%04d.jpg", LIB, tall and "tall" or "wide", i)
    table.insert(items, { path = p, mtime = i, size = 1000 })
    real[p] = tall and "1080\t1920" or "2560\t1440"
    stub.fs[p] = { content = "x" }
  end
  local sizeRuns = 0
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "python3" and string.find(argv[2], "sizes.py", 1, true) then
      sizeRuns = sizeRuns + 1
      local out = {}
      for path in string.gmatch(stub.fs[argv[3]].content, "[^\n]+") do
        table.insert(out, (real[path] or "-\t-") .. "\t" .. path)
      end
      return { exitCode = 0, stdout = table.concat(out, "\n") .. "\n", stderr = "" }
    end
    if type(argv) == "table" and argv[1] == "ffmpeg" then
      local dest
      for i, a in ipairs(argv) do
        if a == "webp" and argv[i - 1] == "-f" then
          dest = argv[i + 1]
        end
      end
      if dest then
        stub.fs[dest] = { content = "thumb" }
        return { exitCode = 0, stdout = "", stderr = "Stream #0:0: Video: mjpeg, yuvj420p, 2560x1440, 1 fps\n" }
      end
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  stub.fs["/data/library.json"] = { content = noctalia.json.encode({ schema = 1, scannedMs = 1, items = items }) }
  stub.dirs[LIB] = true
  stub.commands = { find = true, ffmpeg = true, ffprobe = true, python3 = true }
  stub.config.rotation_enabled = true
  stub.config.scope = "per-monitor"
  local coreEnv = T.entry("core.luau")
  local core = coreEnv.wallpaperStation
  core.jobs.sliceSteps = math.huge
  core.jobs.deferWithinMs = -1
  local function settle(n)
    for _ = 1, n do
      stub.flush()
      stub.advance(100)
      coreEnv.update()
    end
  end
  for i = 1, 6 do
    table.insert(core.state.data.picks, { id = "wallhaven:land" .. i, kind = "wallhaven", whId = "land" .. i, width = 2560, height = 1440,
      url = "https://w.wallhaven.cc/full/la/wallhaven-land" .. i .. ".jpg", ext = "jpg" })
  end
  core.station.setPreset("mixed")
  -- Right away, while sizes are still being read: the first change waits for them, and
  -- says so, instead of showing a landscape picture.
  local tall, wide = 0, {}
  for i = 1, 10 do
    coreEnv.onIpc("next", "WSTEST")
    if i == 1 then
      stub.flush()
      coreEnv.update()
      T.ok(core.library.sizing, "sizes are still being read")
      local w = core.station.statusView().waiting
      T.ok(w == "preparing" or w == "library", "the footer says it is waiting: " .. tostring(w))
      settle(60)
    end
    settle(8)
    local cur = core.state.data.current["WSTEST"]
    if cur and string.find(cur.path or "", "/tall-", 1, true) then
      tall = tall + 1
    else
      table.insert(wide, tostring(cur and (cur.path or cur.id)))
    end
  end
  T.eq(wide, {}, "portrait picks: " .. tall)
  T.ok(sizeRuns >= 9, "the whole library was read in batches of 400: " .. sizeRuns)
  local measured = 0
  for _, it in ipairs(core.library.items) do
    if it.width then
      measured = measured + 1
    end
  end
  T.eq(measured, 3422, "every size known and kept")
end)

T.test("R4 live: rotation off (each next picks on the spot), 10 portrait picks", function()
  stub.outputsList = {
    { name = "DP-6", description = "MSI", width = 2560, height = 1440, x = 0, y = 0, scale = 1, focused = true },
    { name = "WSTEST", description = "", width = 1080, height = 1920, x = 2560, y = 0, scale = 1, focused = false },
  }
  -- The tester's library: no item measured, 39 of 3,422 portrait. Thumbnails would measure
  -- everything as landscape, so only the header reader can find the tall ones.
  local items, real = {}, {}
  for i = 1, 3422 do
    local tall = i % 87 == 0 and #items < 3422
    local p = string.format("%s/%s-%04d.jpg", LIB, tall and "tall" or "wide", i)
    table.insert(items, { path = p, mtime = i, size = 1000 })
    real[p] = tall and "1080\t1920" or "2560\t1440"
    stub.fs[p] = { content = "x" }
  end
  local sizeRuns = 0
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "python3" and string.find(argv[2], "sizes.py", 1, true) then
      sizeRuns = sizeRuns + 1
      local out = {}
      for path in string.gmatch(stub.fs[argv[3]].content, "[^\n]+") do
        table.insert(out, (real[path] or "-\t-") .. "\t" .. path)
      end
      return { exitCode = 0, stdout = table.concat(out, "\n") .. "\n", stderr = "" }
    end
    if type(argv) == "table" and argv[1] == "ffmpeg" then
      local dest
      for i, a in ipairs(argv) do
        if a == "webp" and argv[i - 1] == "-f" then
          dest = argv[i + 1]
        end
      end
      if dest then
        stub.fs[dest] = { content = "thumb" }
        return { exitCode = 0, stdout = "", stderr = "Stream #0:0: Video: mjpeg, yuvj420p, 2560x1440, 1 fps\n" }
      end
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  stub.fs["/data/library.json"] = { content = noctalia.json.encode({ schema = 1, scannedMs = 1, items = items }) }
  stub.dirs[LIB] = true
  stub.commands = { find = true, ffmpeg = true, ffprobe = true, python3 = true }
  stub.config.rotation_enabled = false
  stub.config.scope = "per-monitor"
  local coreEnv = T.entry("core.luau")
  local core = coreEnv.wallpaperStation
  core.jobs.sliceSteps = math.huge
  core.jobs.deferWithinMs = -1
  local function settle(n)
    for _ = 1, n do
      stub.flush()
      stub.advance(100)
      coreEnv.update()
    end
  end
  for i = 1, 6 do
    table.insert(core.state.data.picks, { id = "wallhaven:land" .. i, kind = "wallhaven", whId = "land" .. i, width = 2560, height = 1440,
      url = "https://w.wallhaven.cc/full/la/wallhaven-land" .. i .. ".jpg", ext = "jpg" })
  end
  core.station.setPreset("mixed")
  -- Right away, while sizes are still being read: the first change waits for them, and
  -- says so, instead of showing a landscape picture.
  local tall, wide = 0, {}
  for i = 1, 10 do
    coreEnv.onIpc("next", "WSTEST")
    if i == 1 then
      stub.flush()
      coreEnv.update()
      T.ok(core.library.sizing, "sizes are still being read")
      local w = core.station.statusView().waiting
      T.ok(w == "preparing" or w == "library", "the footer says it is waiting: " .. tostring(w))
      settle(60)
    end
    settle(8)
    local cur = core.state.data.current["WSTEST"]
    if cur and string.find(cur.path or "", "/tall-", 1, true) then
      tall = tall + 1
    else
      table.insert(wide, tostring(cur and (cur.path or cur.id)))
    end
  end
  T.eq(wide, {}, "portrait picks: " .. tall)
  T.ok(sizeRuns >= 9, "the whole library was read in batches of 400: " .. sizeRuns)
  local measured = 0
  for _, it in ipairs(core.library.items) do
    if it.width then
      measured = measured + 1
    end
  end
  T.eq(measured, 3422, "every size known and kept")
end)

T.test("R4 live: a transform-1 output whose reported size flips to landscape still gets 10 portrait picks", function()
  stub.outputsList = {
    { name = "DP-6", description = "MSI", width = 2560, height = 1440, x = 0, y = 0, scale = 1, focused = true },
    { name = "WSTEST", description = "", width = 1080, height = 1920, x = 2560, y = 0, scale = 1, focused = false },
  }
  -- The tester's library: no item measured, 39 of 3,422 portrait. Thumbnails would measure
  -- everything as landscape, so only the header reader can find the tall ones.
  local items, real = {}, {}
  for i = 1, 3422 do
    local tall = i % 87 == 0 and #items < 3422
    local p = string.format("%s/%s-%04d.jpg", LIB, tall and "tall" or "wide", i)
    table.insert(items, { path = p, mtime = i, size = 1000 })
    real[p] = tall and "1080\t1920" or "2560\t1440"
    stub.fs[p] = { content = "x" }
  end
  local sizeRuns = 0
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "hyprctl" and argv[3] == "monitors" then
      return { exitCode = 0, stdout = '[{"name":"DP-6","width":2560,"height":1440,"transform":0},{"name":"WSTEST","width":1920,"height":1080,"transform":1}]', stderr = "" }
    end
    if type(argv) == "table" and argv[1] == "python3" and string.find(argv[2], "sizes.py", 1, true) then
      sizeRuns = sizeRuns + 1
      local out = {}
      for path in string.gmatch(stub.fs[argv[3]].content, "[^\n]+") do
        table.insert(out, (real[path] or "-\t-") .. "\t" .. path)
      end
      return { exitCode = 0, stdout = table.concat(out, "\n") .. "\n", stderr = "" }
    end
    if type(argv) == "table" and argv[1] == "ffmpeg" then
      local dest
      for i, a in ipairs(argv) do
        if a == "webp" and argv[i - 1] == "-f" then
          dest = argv[i + 1]
        end
      end
      if dest then
        stub.fs[dest] = { content = "thumb" }
        return { exitCode = 0, stdout = "", stderr = "Stream #0:0: Video: mjpeg, yuvj420p, 2560x1440, 1 fps\n" }
      end
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  stub.fs["/data/library.json"] = { content = noctalia.json.encode({ schema = 1, scannedMs = 1, items = items }) }
  stub.dirs[LIB] = true
  stub.commands = { find = true, ffmpeg = true, ffprobe = true, python3 = true, hyprctl = true }
  stub.config.rotation_enabled = false
  stub.config.scope = "per-monitor"
  local coreEnv = T.entry("core.luau")
  local core = coreEnv.wallpaperStation
  core.jobs.sliceSteps = math.huge
  core.jobs.deferWithinMs = -1
  local function settle(n)
    for _ = 1, n do
      stub.flush()
      stub.advance(100)
      coreEnv.update()
    end
  end
  for i = 1, 6 do
    table.insert(core.state.data.picks, { id = "wallhaven:land" .. i, kind = "wallhaven", whId = "land" .. i, width = 2560, height = 1440,
      url = "https://w.wallhaven.cc/full/la/wallhaven-land" .. i .. ".jpg", ext = "jpg" })
  end
  core.station.setPreset("mixed")
  -- Right away, while sizes are still being read: the first change waits for them, and
  -- says so, instead of showing a landscape picture.
  local tall, wide = 0, {}
  for i = 1, 10 do
    coreEnv.onIpc("next", "WSTEST")
    -- After the first wallpaper Noctalia reports the unrotated mode, as seen live.
    if i == 2 then
      stub.outputsList[2] = { name = "WSTEST", description = "", width = 1920, height = 1080, x = 2560, y = 0, scale = 1, focused = false }
    end
    if i == 1 then
      stub.flush()
      coreEnv.update()
      T.ok(core.library.sizing, "sizes are still being read")
      local w = core.station.statusView().waiting
      T.ok(w == "preparing" or w == "library", "the footer says it is waiting: " .. tostring(w))
      settle(60)
    end
    settle(8)
    local cur = core.state.data.current["WSTEST"]
    if cur and string.find(cur.path or "", "/tall-", 1, true) then
      tall = tall + 1
    else
      table.insert(wide, tostring(cur and (cur.path or cur.id)))
    end
  end
  T.eq(wide, {}, "portrait picks: " .. tall)
  T.ok(sizeRuns >= 9, "the whole library was read in batches of 400: " .. sizeRuns)
  local measured = 0
  for _, it in ipairs(core.library.items) do
    if it.width then
      measured = measured + 1
    end
  end
  T.eq(measured, 3422, "every size known and kept")
end)

T.test("W2: a hyprctl read older than a monitor's new size does not turn it back", function()
  stub.outputsList = {
    { name = "DP-6", description = "main", width = 2560, height = 1440, x = 0, y = 0, scale = 1, focused = true },
    { name = "WSTEST", description = "", width = 1920, height = 1080, x = 2560, y = 0, scale = 1, focused = false },
  }
  local transform = 0
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "hyprctl" and argv[3] == "monitors" then
      return { exitCode = 0, stdout = string.format('[{"name":"DP-6","width":2560,"height":1440,"transform":0},{"name":"WSTEST","width":1920,"height":1080,"transform":%d}]', transform), stderr = "" }
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  stub.commands = { find = true, ffmpeg = true, ffprobe = true, hyprctl = true }
  local coreEnv = T.entry("core.luau")
  local core = coreEnv.wallpaperStation
  for _ = 1, 5 do
    stub.flush()
    stub.advance(400)
    coreEnv.update()
  end
  local function size()
    for _, o in ipairs(core.outputsList()) do
      if o.name == "WSTEST" then
        return o.width .. "x" .. o.height
      end
    end
  end
  T.eq(size(), "1920x1080", "landscape at first")
  -- The output is turned; Noctalia reports it at once, hyprctl's cached answer is still t0.
  transform = 1
  stub.outputsList[2] = { name = "WSTEST", description = "", width = 1080, height = 1920, x = 2560, y = 0, scale = 1, focused = false }
  stub.advance(1100)
  T.eq(size(), "1080x1920", "the new portrait size is kept, not turned back by the old read")
  for _ = 1, 3 do
    stub.flush()
    stub.advance(1100)
    coreEnv.update()
  end
  T.eq(size(), "1080x1920", "and after a fresh read")
end)

T.test("F6: an ambiguous monitor name in a command lists the matches; long labels use the dropdown", function()
  local _, _, coreEnv = boot(3, { monitor_names = { "DP-6=Desk", "DP-5=Desk" } })
  T.ok(stub.byKey(stub.lastTree, "pa-apply-select") ~= nil, "Desk (DP-6) and Desk (DP-5) would not fit three equal buttons")
  local sets = #stub.calls("setWallpaper")
  coreEnv.onIpc("next", "desk")
  local n = stub.calls("notify")
  T.ok(string.find(n[#n].b, "notify.ambiguous_monitor{", 1, true) == 1 and string.find(n[#n].b, "DP-5, DP-6", 1, true) ~= nil, tostring(n[#n].b))
  T.eq(#stub.calls("setWallpaper"), sets, "nothing changed")
end)

T.test("phase 2: next never shows the picture already on screen when another fits", function()
  local core, _, coreEnv = boot(1, { rotation_enabled = true })
  for _ = 1, 20 do
    stub.flush()
    stub.advance(100)
    coreEnv.update()
  end
  local last = nil
  for round = 1, 12 do
    coreEnv.onIpc("next", "")
    for _ = 1, 20 do
      stub.flush()
      stub.advance(100)
      coreEnv.update()
    end
    local cur = core.state.data.current["DP-6"]
    T.ok(cur ~= nil, "round " .. round .. " shows something")
    T.ok(cur.id ~= last, "round " .. round .. " changed the picture: " .. tostring(cur.id))
    last = cur.id
  end
end)
