--!nonstrict
-- Multi-select in the grid and the core's bulk actions.
local stub = T.stub
local LIB = "/home/test/Pictures/Wallpapers"

local function seed(n)
  local items = {}
  for i = 1, n do
    local p = string.format("%s/img%03d.jpg", LIB, i)
    table.insert(items, { path = p, mtime = i, size = 1000, width = 2560, height = 1440, thumb = "/data/cache/thumbs/" .. i .. ".webp" })
    stub.fs[p] = { content = "x" }
    stub.fs["/data/cache/thumbs/" .. i .. ".webp"] = { content = "t" }
  end
  stub.fs["/data/library.json"] = { content = noctalia.json.encode({ schema = 1, scannedMs = 1, items = items }) }
  stub.dirs[LIB] = true
end

local function boot(n, commands)
  seed(n)
  stub.commands = commands or { find = true, ffmpeg = true, ffprobe = true, gio = true }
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
  core.jobs.drain()
  return core, grid
end

local function path(i)
  return string.format("%s/img%03d.jpg", LIB, i)
end

local function image(i)
  return stub.byKey(stub.lastTree, "img-" .. path(i))
end

local function check(i)
  return stub.byKey(stub.lastTree, "ck-" .. path(i))
end

local function settle(core)
  stub.flush()
  core.jobs.drain()
  stub.flush()
  -- Results are republished on a short timer.
  stub.advance(300)
  core.timers.tick()
  core.jobs.drain()
  stub.flush()
end

T.test("hovering a card shows its select circle, and a click on it selects", function()
  local _, grid = boot(6)
  T.eq(check(2), nil, "no circle before hover")
  image(2).props.onHover("true", "")
  T.ok(check(2) ~= nil, "circle on hover")
  check(2).props.onClick()
  T.ok(stub.byKey(stub.lastTree, "sel-clear") ~= nil, "the selection pane replaces the preview")
  T.ok(check(5) ~= nil, "every card shows its circle while selecting")
  T.eq(check(2).props.glyph, "circle-check-filled")
end)

T.test("while selecting, a click on a card toggles it and never applies", function()
  local _, grid = boot(6)
  grid.onKey("s", true)
  image(3).props.onClick()
  image(3).props.onClick()
  image(4).props.onClick()
  T.eq(#stub.calls("setWallpaper"), 0, "nothing applied")
  local pane = stub.byKey(stub.lastTree, "preview-pane")
  local title = stub.find(pane, function(n)
    return n.type == "label" and string.find(tostring(n.props.text), "bulk.selected", 1, true) == 1
  end)[1]
  T.eq(title.props.text, "bulk.selected#2", "card 1 and card 4")
end)

T.test("bulk Add to Picks adds every selected card and turns the Picks source on", function()
  local core, grid = boot(6)
  grid.onKey("s", true)
  grid.onKey("shift+Right", true)
  grid.onKey("shift+Right", true)
  stub.byKey(stub.lastTree, "bulk-pick-add").props.onClick()
  settle(core)
  T.eq(#core.state.data.picks, 3)
  local src
  for _, s in ipairs(core.state.data.rotation.sources) do
    if s.kind == "picks" then
      src = s
    end
  end
  T.eq(src.enabled, true)
  T.ok(stub.byKey(stub.lastTree, "bulk-result") ~= nil, "says what it did")
end)

T.test("a covers cards that were never loaded, and f favorites all of them", function()
  local core, grid = boot(300)
  grid.onKey("a", true)
  grid.onKey("f", true)
  settle(core)
  local n = 0
  for _ in pairs(core.state.data.favorites) do
    n = n + 1
  end
  T.eq(n, 300)
  grid.onKey("a", true)
  T.eq(stub.byKey(stub.lastTree, "sel-clear"), nil, "a again clears")
end)

T.test("Select all except a few: the core leaves those out", function()
  local core, grid = boot(10)
  grid.onKey("a", true)
  image(2).props.onClick()
  grid.onKey("p", true)
  settle(core)
  T.eq(#core.state.data.picks, 9)
  for _, p in ipairs(core.state.data.picks) do
    T.ok(p.id ~= path(2), "the unselected card is left out")
  end
end)

T.test("x hides the selection and clears it", function()
  local core, grid = boot(6)
  grid.onKey("s", true)
  grid.onKey("shift+Right", true)
  grid.onKey("x", true)
  settle(core)
  T.eq(core.state.data.never[path(1)], true)
  T.eq(core.state.data.never[path(2)], true)
  T.eq(stub.byKey(stub.lastTree, "sel-clear"), nil, "the selection is gone")
end)

T.test("Move to Trash asks first and runs gio trash on the files", function()
  local core, grid = boot(6)
  grid.onKey("s", true)
  grid.onKey("shift+Right", true)
  stub.byKey(stub.lastTree, "bulk-trash").props.onClick()
  T.ok(stub.byKey(stub.lastTree, "trash-yes") ~= nil, "asks")
  local runs = #stub.calls("run")
  stub.byKey(stub.lastTree, "trash-cancel").props.onClick()
  T.eq(#stub.calls("run"), runs, "Cancel runs nothing")
  stub.byKey(stub.lastTree, "bulk-trash").props.onClick()
  stub.byKey(stub.lastTree, "trash-yes").props.onClick()
  settle(core)
  local trashed
  for _, c in ipairs(stub.calls("run")) do
    if type(c.a) == "table" and c.a[1] == "gio" then
      trashed = c.a
    end
  end
  T.ok(trashed ~= nil, "gio ran")
  T.eq({ trashed[2], trashed[3] }, { "trash", "--" })
  T.eq(#trashed, 5)
end)

T.test("without gio, Move to Trash is dimmed and says why", function()
  local _, grid = boot(4, { find = true, ffmpeg = true, ffprobe = true })
  grid.onKey("s", true)
  local b = stub.byKey(stub.lastTree, "bulk-trash")
  T.eq(b.props.opacity, 0.45)
  T.eq(b.props.tooltip, "reason.no_gio")
end)

T.test("changing tab clears the selection", function()
  local _, grid = boot(6)
  grid.onKey("s", true)
  T.ok(stub.byKey(stub.lastTree, "sel-clear") ~= nil)
  stub.byKey(stub.lastTree, "tab-favorites").props.onClick()
  stub.byKey(stub.lastTree, "tab-local").props.onClick()
  T.eq(stub.byKey(stub.lastTree, "sel-clear"), nil)
end)

T.test("the action menu on a selection offers the bulk actions and Select up to here", function()
  local _, grid = boot(8)
  grid.onKey("s", true)
  grid.onKey("Right", true)
  grid.onKey("Right", true)
  grid.onKey("Right", true)
  grid.onKey("period", true)
  T.ok(stub.byKey(stub.lastTree, "m-bulk:pick-add") ~= nil, "bulk entries")
  stub.byKey(stub.lastTree, "m-sel:range").props.onClick()
  local pane = stub.byKey(stub.lastTree, "preview-pane")
  T.ok(#stub.find(pane, function(n)
    return n.type == "label" and n.props.text == "bulk.selected#4"
  end) == 1, "cards 1 to 4 selected")
end)

T.test("review: after f the selection offers Remove from favorites", function()
  local core, grid = boot(6)
  grid.onKey("s", true)
  grid.onKey("shift+Right", true)
  grid.onKey("f", true)
  settle(core)
  T.ok(stub.byKey(stub.lastTree, "bulk-favorite-remove") ~= nil, "remove is offered")
  T.eq(stub.byKey(stub.lastTree, "bulk-favorite-add"), nil, "add is not")
  grid.onKey("f", true)
  settle(core)
  T.eq(core.state.data.favorites[path(1)], nil, "a second f removes")
end)

T.test("review: removing from favorites on the Favorites tab clears the selection", function()
  local core, grid = boot(6)
  core.state.data.favorites[path(1)] = true
  core.state.data.favorites[path(2)] = true
  core.state.data.favorites[path(3)] = true
  core.views.invalidate()
  stub.byKey(stub.lastTree, "tab-favorites").props.onClick()
  settle(core)
  grid.onKey("s", true)
  grid.onKey("shift+Right", true)
  stub.byKey(stub.lastTree, "bulk-favorite-remove").props.onClick()
  settle(core)
  T.eq(stub.byKey(stub.lastTree, "sel-clear"), nil)
end)

T.test("review: a partly failed trash cleans up the files that did go and says so", function()
  local core, grid = boot(4)
  core.state.data.favorites[path(1)] = true
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "gio" then
      stub.fs[path(1)] = nil
      return { exitCode = 1, stdout = "", stderr = "gio: no permission", timedOut = false }
    end
    return { exitCode = 0, stdout = "", stderr = "", timedOut = false }
  end
  grid.onKey("s", true)
  grid.onKey("shift+Right", true)
  stub.byKey(stub.lastTree, "bulk-trash").props.onClick()
  stub.byKey(stub.lastTree, "trash-yes").props.onClick()
  settle(core)
  T.eq(core.state.data.favorites[path(1)], nil, "the trashed file left favorites")
  T.eq(stub.state.bulk_result.count, 1)
  T.eq(stub.state.bulk_result.error, "trash_failed")
  T.eq(stub.state.bulk_result.reason, "no permission")
  local shown = stub.byKey(stub.lastTree, "bulk-result")
  T.ok(shown ~= nil and string.find(tostring(stub.find(shown, function(n)
    return n.type == "label"
  end)[1].props.text), "trash_failed_reason", 1, true) ~= nil, "the panel shows the reason")
  local logged = false
  for _, c in ipairs(stub.calls("log")) do
    logged = logged or string.find(tostring(c.a), "gio trash failed", 1, true) ~= nil
  end
  T.ok(logged, "the failure is logged")
end)

T.test("review: a single Move to Trash result shows in the preview", function()
  local core, grid = boot(3, { find = true, ffmpeg = true, ffprobe = true })
  noctalia.state.set("bulk_result", { seq = 50, action = "trash", count = 0, skipped = 0, error = "no_gio" })
  T.ok(stub.byKey(stub.lastTree, "bulk-result") ~= nil)
end)

T.test("phase 2: gio's trash reason drops the file name", function()
  local h = T.plugin("lib/ui_handlers.luau")
  T.eq(h.trashReason({ stderr = "gio: file:///tmp/a/b.jpg: Moving to wastebasket on system internal mounts is not supported\n" }),
    "Moving to wastebasket on system internal mounts is not supported")
  T.eq(h.trashReason({ stderr = "" }), nil)
  T.eq(h.trashReason(nil), nil)
  T.eq(h.trashReason({ stderr = "gio: /home/x/y.jpg cannot" }), nil, "anything with a path is left out")
end)

T.test("phase 2: a bulk save notifies once, at the end, and says how many", function()
  local core = boot(2)
  stub.config.save_folder = "/home/test/saved"
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "cp" then
      stub.fs[argv[#argv]] = { content = "x" }
    end
    return { exitCode = 0, stdout = "", stderr = "", timedOut = false }
  end
  local cards = {}
  for _, id in ipairs({ "aaaaaa", "bbbbbb", "cccccc" }) do
    local p = "/cache/wallhaven/" .. id .. ".jpg"
    stub.fs[p] = { content = "x" }
    table.insert(cards, { id = "wallhaven:" .. id, kind = "wallhaven", whId = id, path = p, ext = "jpg", url = "https://w.wallhaven.cc/full/" .. string.sub(id, 1, 2) .. "/wallhaven-" .. id .. ".jpg" })
  end
  local notifiesBefore = #stub.calls("notify")
  core.handlers.bulk({ action = "download", cards = cards })
  settle(core)
  local got = {}
  for i = notifiesBefore + 1, #stub.calls("notify") do
    table.insert(got, tostring(stub.calls("notify")[i].a))
  end
  T.eq(got, { "notify.bulk_saved_title#3" }, "one notification for the batch")
  T.eq(stub.state.bulk_result.action, "download-done")
  T.eq(stub.state.bulk_result.count, 3)
end)

T.test("phase 2: Ctrl+A is not captured, so text fields keep select-all", function()
  local text = stub.pluginFiles["plugin.toml"]
  T.eq(string.find(text, '"ctrl+a"', 1, true), nil)
end)

T.test("phase 2: select all on a fully loaded view offers only the actions that apply", function()
  local core, grid = boot(4)
  core.state.data.favorites[path(1)] = true
  core.state.data.favorites[path(2)] = true
  core.state.data.favorites[path(3)] = true
  core.state.data.favorites[path(4)] = true
  core.views.invalidate()
  core.views.republishAll()
  settle(core)
  grid.update()
  stub.flush()
  grid.onKey("a", true)
  local keys = {}
  for _, n in ipairs(stub.find(stub.lastTree, function(n) return type(n.props.key) == "string" and string.sub(n.props.key, 1, 5) == "bulk-" end)) do
    table.insert(keys, n.props.key)
  end
  T.ok(stub.byKey(stub.lastTree, "bulk-favorite-remove") ~= nil, table.concat(keys, ","))
  T.eq(stub.byKey(stub.lastTree, "bulk-favorite-add"), nil, "all four are favorites already")
end)

T.test("the bulk result sits under the selection title, before the actions", function()
  local _, grid = boot(3)
  local preview = T.plugin("lib/ui/preview.luau")
  local modelLib = T.plugin("lib/ui/model.luau")
  local model = modelLib.new("test", function() end)
  local pane = preview.selectionPane(model, {
    width = 260, count = 2, cards = {}, onAction = function() end, onClear = function() end,
    actions = { { id = "favorite-add", glyph = "heart" }, { id = "trash", glyph = "trash" } },
    result = { text = "Couldn't move 2 of 2", error = true },
  })
  local order = {}
  for _, n in ipairs(stub.find(pane, function(x)
    return x.props and (x.props.key == "bulk-result" or x.props.key == "bulk-favorite-add" or x.props.key == "sel-clear")
  end)) do
    table.insert(order, n.props.key)
  end
  T.eq(order, { "sel-clear", "bulk-result", "bulk-favorite-add" })
  T.ok(grid ~= nil)
end)
