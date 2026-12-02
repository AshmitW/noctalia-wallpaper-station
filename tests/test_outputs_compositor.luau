--!nonstrict
local outputs = T.plugin("lib/outputs.luau")
local compositor = T.plugin("lib/compositor.luau")
local util = T.plugin("lib/util.luau")
local stub = T.stub

T.test("normalize computes pixel size from scale", function()
  local list = outputs.normalize({ { name = "eDP-1", width = 1440, height = 900, scale = 2, x = 0, y = 0 } })
  T.eq(list[1].width, 2880)
  T.eq(list[1].height, 1800)
end)

T.test("color source: setting wins when present, else largest", function()
  local list = outputs.current()
  T.eq(outputs.colorSource(list, ""), "DP-6")
  T.eq(outputs.colorSource(list, "DP-5"), "DP-5")
  T.eq(outputs.colorSource(list, "HDMI-A-9"), "DP-6")
end)

T.test("applyOrder moves the color source last", function()
  T.eq(outputs.applyOrder({ "DP-6", "DP-5", "HDMI-A-1" }, "DP-6"), { "DP-5", "HDMI-A-1", "DP-6" })
  T.eq(outputs.applyOrder({ "DP-5" }, "DP-6"), { "DP-5" })
end)

T.test("fitScore prefers matching ratio and resolution", function()
  local main = { width = 2560, height = 1440 }
  T.eq(outputs.fitScore({ width = 3840, height = 2160 }, main), 2)
  T.eq(outputs.fitScore({ width = 1920, height = 1080 }, main), 1)
  T.eq(outputs.fitScore({ width = 1080, height = 1920 }, main), 0)
  T.eq(outputs.fitScore({}, main), 0)
end)

T.test("ratioParam from outputs", function()
  T.eq(outputs.ratioParam(outputs.current()), "16x9")
  T.eq(outputs.ratioParam(outputs.normalize({ { name = "A", width = 3440, height = 1440, scale = 1 } })), "21x9")
  T.eq(outputs.standardRatio(1366, 768), "16x9")
  T.eq(outputs.standardRatio(1000, 1000), nil)
end)

local MONITORS = '[{"name":"DP-6","activeWorkspace":{"id":1,"name":"1"},"specialWorkspace":{"id":0,"name":""}},{"name":"DP-5","activeWorkspace":{"id":2,"name":"2"},"specialWorkspace":{"id":0,"name":""}}]'

T.test("parseHyprland marks outputs whose active workspace has a fullscreen window", function()
  local s = compositor.parseHyprland(MONITORS, '[{"id":1,"hasfullscreen":false},{"id":2,"hasfullscreen":true}]')
  T.eq(s.any, true)
  T.eq(s.perOutput, { ["DP-6"] = false, ["DP-5"] = true })
  local none = compositor.parseHyprland(MONITORS, '[{"id":1,"hasfullscreen":false},{"id":2,"hasfullscreen":false}]')
  T.eq(none.any, false)
  T.eq(compositor.parseHyprland("garbage", "[]"), nil)
end)

local function hyprResponder(fullscreenWs)
  stub.onRun = function(argv)
    if argv[1] == "hyprctl" and argv[3] == "monitors" then
      return { exitCode = 0, stdout = MONITORS, stderr = "" }
    elseif argv[1] == "hyprctl" and argv[3] == "workspaces" then
      return { exitCode = 0, stdout = string.format('[{"id":1,"hasfullscreen":%s},{"id":2,"hasfullscreen":false}]', tostring(fullscreenWs.value)), stderr = "" }
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
end

T.test("event stream drives fullscreen changes and reset re-queries", function()
  local fs = { value = false }
  hyprResponder(fs)
  local timers = util.newTimers(function()
    return stub.clock
  end)
  local changes = {}
  -- onChange also fires when only the per-output picture changes; record transitions of `any`.
  local c = compositor.new({ timers = timers, onChange = function(any)
    if changes[#changes] ~= any and not (#changes == 0 and any == false) then
      table.insert(changes, any)
    end
  end })
  T.ok(c.start())
  local function settle()
    for _ = 1, 10 do
      stub.flush()
      stub.advance(300)
      timers.tick()
    end
  end
  settle()
  fs.value = true
  stub.emit("fullscreen", "1")
  settle()
  T.eq(c.isFullscreen(), true)
  fs.value = false
  stub.emit("fullscreen", "0")
  settle()
  T.eq(c.isFullscreen(), false)
  T.eq(changes, { true, false })
  fs.value = true
  stub.emit("reset", nil)
  settle()
  T.eq(c.isFullscreen(), true)
end)

T.test("checkNow runs a one-off query", function()
  hyprResponder({ value = true })
  local c = compositor.new({})
  local got
  c.checkNow(function(any)
    got = any
  end)
  stub.flush()
  stub.flush()
  T.eq(got, true)
end)

T.test("unsupported compositor reports no backend", function()
  stub.compositorName = "sway"
  local c = compositor.new({})
  T.eq(c.supported, false)
  T.eq(c.start(), false)
  local got
  c.checkNow(function(any)
    got = any
  end)
  T.eq(got, false)
end)

T.test("R4: Hyprland's transform keeps a rotated output portrait when its reported size flips", function()
  local outputs = T.plugin("lib/outputs.luau")
  local hypr = outputs.parseHyprMonitors('[{"name":"HEADLESS-5","width":1920,"height":1080,"transform":1},{"name":"DP-6","width":2560,"height":1440,"transform":0},{"name":"DP-7","width":1080,"height":1920,"transform":0}]')
  local list = {
    { name = "HEADLESS-5", width = 1920, height = 1080, logicalWidth = 1920, logicalHeight = 1080 },
    { name = "DP-6", width = 2560, height = 1440, logicalWidth = 2560, logicalHeight = 1440 },
    { name = "DP-7", width = 1080, height = 1920, logicalWidth = 1080, logicalHeight = 1920 },
    { name = "DP-8", width = 1920, height = 1080 },
  }
  local swaps = {}
  outputs.orient(list, hypr, function(o, w, h)
    table.insert(swaps, string.format("%s %dx%d->%dx%d", o.name, w, h, o.width, o.height))
  end)
  T.eq(swaps, { "HEADLESS-5 1920x1080->1080x1920" }, "each swap is reported once")
  T.eq({ list[1].width, list[1].height, list[1].logicalWidth }, { 1080, 1920, 1080 }, "transform 1 turns it")
  T.eq({ list[2].width, list[2].height }, { 2560, 1440 }, "unturned stays")
  T.eq({ list[3].width, list[3].height }, { 1080, 1920 }, "a portrait mode stays portrait")
  T.eq({ list[4].width, list[4].height }, { 1920, 1080 }, "unknown to Hyprland: as reported")
  local already = { { name = "HEADLESS-5", width = 1080, height = 1920 } }
  outputs.orient(already, hypr)
  T.eq({ already[1].width, already[1].height }, { 1080, 1920 }, "already right: unchanged")
end)

T.test("F6: every monitor sharing a name gets its connector, and a shared name matches both", function()
  local outputs = T.plugin("lib/outputs.luau")
  local list = {
    { name = "DP-6", width = 2560, height = 1440, x = 0, y = 0 },
    { name = "DP-5", width = 1920, height = 1080, x = 2560, y = 0 },
  }
  outputs.label(list, { ["DP-6"] = "Desk", ["DP-5"] = "Desk" })
  T.eq({ list[1].label, list[2].label }, { "Desk (DP-6)", "Desk (DP-5)" })
  T.eq(outputs.resolve(list, "desk"), nil, "not picked silently")
  local m = outputs.matches(list, "Desk")
  table.sort(m)
  T.eq(m, { "DP-5", "DP-6" })
  T.eq(outputs.resolve(list, "Desk (DP-5)"), "DP-5", "the full label still works")
end)
