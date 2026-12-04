--!nonstrict
local virtual = T.plugin("lib/ui/virtual.luau")
local views = T.plugin("lib/views.luau")
local stub = T.stub

T.test("virtual window renders visible rows plus one buffer row", function()
  -- 100 rows of 150 px, 600 px viewport.
  T.eq({ virtual.window(0, 600, 150, 100, 1) }, { 1, 5 })
  T.eq({ virtual.window(1500, 600, 150, 100, 1) }, { 10, 15 })
  T.eq({ virtual.window(14400, 600, 150, 100, 1) }, { 96, 100 })
  T.eq({ virtual.window(0, 600, 150, 0, 1) }, { 1, 0 })
  T.eq({ virtual.window(75, 600, 150, 3, 1) }, { 1, 3 })
end)

T.test("spacers and item ranges cover the whole list", function()
  local first, last = virtual.window(1500, 600, 150, 100, 1)
  local above, below = virtual.spacers(first, last, 100, 150)
  T.eq(above + (last - first + 1) * 150 + below, 100 * 150)
  T.eq({ virtual.itemRange(10, 15, 4, 398) }, { 37, 60 })
  T.eq({ virtual.itemRange(99, 100, 4, 398) }, { 393, 398 })
  T.eq(virtual.rowCount(398, 4), 100)
end)

T.test("columns and card width", function()
  T.eq(virtual.columns(756, 200, 10, 0), 3)
  T.eq(virtual.columns(756, 200, 10, 5), 5)
  T.eq(virtual.fitCardWidth(756, 3, 10), 245)
end)

T.test("keyboard moves stay inside the grid", function()
  T.eq(virtual.move(1, "left", 4, 10), 1)
  T.eq(virtual.move(1, "down", 4, 10), 5)
  T.eq(virtual.move(9, "down", 4, 10), 10)
  T.eq(virtual.move(5, "pagedown", 4, 100, 3), 17)
  T.eq(virtual.move(5, "end", 4, 100), 100)
  T.eq(virtual.move(50, "home", 4, 100), 1)
end)

T.test("coverflow transforms are symmetric and fade out", function()
  local tx0, s0, r0, o0 = virtual.coverflow(0, 300)
  T.eq({ tx0, s0, r0, o0 }, { 0, 1, 0, 1 })
  local txl, sl, rl = virtual.coverflow(-1, 300)
  local txr, sr, rr = virtual.coverflow(1, 300)
  T.eq(txl, -txr)
  T.eq(sl, sr)
  T.eq(rl, -rr)
  T.ok(sr < 1)
  local _, _, _, far = virtual.coverflow(5, 300)
  T.eq(far, 0)
  local a = virtual.coverflow(1.5, 300)
  local b = virtual.coverflow(2, 300)
  T.ok(b > a, "monotonic")
end)

T.test("ease converges and snaps when animations are off", function()
  T.eq({ virtual.ease(0, 1, 16, 0) }, { 1, true })
  local v, done = 0, false
  for _ = 1, 200 do
    v, done = virtual.ease(v, 1, 16, 1)
    if done then
      break
    end
  end
  T.ok(done)
  T.eq(v, 1)
end)

T.test("strip window", function()
  T.eq({ virtual.stripWindow(0, 6, 100, 2) }, { 1, 8 })
  T.eq({ virtual.stripWindow(50, 6, 100, 2) }, { 49, 58 })
end)

T.test("refFromCard validates what comes back from a UI", function()
  T.eq(views.refFromCard({ id = "wallhaven:abc", kind = "wallhaven", whId = "abc", url = "https://w.wallhaven.cc/full/ab/wallhaven-abc.jpg" }).kind, "wallhaven")
  T.eq(views.refFromCard({ id = "wallhaven:abc", kind = "wallhaven", whId = "abc", url = "https://evil.example/x.jpg" }), nil)
  T.eq(views.refFromCard({ id = "wallhaven:zzz", kind = "wallhaven", whId = "abc", url = "https://w.wallhaven.cc/full/ab/x.jpg" }), nil)
  T.eq(views.refFromCard({ id = "x", kind = "local", path = "relative.png" }), nil)
  T.eq(views.refFromCard({ id = "/w/a.png", kind = "local", path = "/w/a.png" }).path, "/w/a.png")
end)

-- Integration: the real core and the real grid share the stubbed state channel.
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

local function bootBoth(n, config)
  seed(n)
  stub.commands = { find = true, ffmpeg = true, ffprobe = true }
  for k, v in pairs(config or {}) do
    stub.config[k] = v
  end
  local coreEnv = T.entry("core.luau")
  -- Layout tests: let each query job finish in its first slice (test_budget covers slicing).
  coreEnv.wallpaperStation.jobs.sliceSteps = math.huge
  coreEnv.wallpaperStation.jobs.deferWithinMs = -1
  coreEnv.wallpaperStation.jobs.drain()
  local grid = T.entry("grid.luau", stub.entryGlobals("panel"))
  return coreEnv.wallpaperStation, grid, coreEnv
end

local function gridScroll(tree)
  return stub.find(tree, function(n)
    return n.props and type(n.props.key) == "string" and string.match(n.props.key, "^grid%-scroll%-%d+$") ~= nil
  end)[1]
end

local function countRows(tree)
  return #stub.find(tree, function(n)
    return n.props.key and string.match(n.props.key, "^row%-%d+$") ~= nil
  end)
end

T.test("grid renders only the visible window of a large library", function()
  local core, grid = bootBoth(400, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  stub.flush()
  local tree = stub.lastTree
  T.ok(tree ~= nil, "rendered")
  local rows = countRows(tree)
  T.ok(rows > 0 and rows <= 8, "rendered rows: " .. rows)
  local images = stub.find(tree, function(n)
    return n.type == "image"
  end)
  T.ok(#images > 0 and #images <= 40, "image nodes: " .. #images)
  local above = stub.byKey(tree, "sp-above")
  local below = stub.byKey(tree, "sp-below")
  T.eq(above.props.height, 0)
  T.ok(below.props.height > 10000, "spacer stands in for the rest")
end)

T.test("the first render fills the whole panel height with rows", function()
  local core, grid = bootBoth(48, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  stub.flush()
  local tree = stub.lastTree
  T.eq(stub.byKey(tree, "sp-above").props.height, 0)
  local rowH = stub.byKey(tree, "row-1").props.height
  local rows = countRows(tree)
  T.ok(rows * rowH >= 648, "rows cover the panel: " .. rows .. " x " .. rowH)
  for r = 1, rows do
    T.ok(stub.byKey(tree, "row-" .. r) ~= nil, "row " .. r .. " built")
  end
end)

T.test("reopening or switching tabs starts the grid at the top again", function()
  local core, grid = bootBoth(400, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  local scroll = gridScroll(stub.lastTree)
  local rowH = stub.byKey(stub.lastTree, "row-1").props.height
  scroll.props.onScroll(tostring(rowH * 60), tostring(rowH * 400))
  stub.flush()
  T.ok(stub.byKey(stub.lastTree, "sp-gap-2").props.height > 0, "scrolled away from the selected first row")
  local firstKey = gridScroll(stub.lastTree).props.key
  grid.onClose()
  grid.onOpen(nil)
  stub.flush()
  T.eq(stub.byKey(stub.lastTree, "sp-above").props.height, 0, "no stale offset after reopen")
  T.ok(stub.byKey(stub.lastTree, "row-1") ~= nil)
  T.ok(gridScroll(stub.lastTree).props.key ~= firstKey, "a fresh scroll container")
  gridScroll(stub.lastTree).props.onScroll(tostring(rowH * 60), tostring(rowH * 400))
  stub.flush()
  grid.onKey("Tab", true)
  stub.flush()
  grid.onKey("shift+ISO_Left_Tab", true)
  stub.flush()
  T.eq(stub.byKey(stub.lastTree, "sp-above").props.height, 0, "no stale offset after a tab switch")
end)

T.test("a convert request sent before the grid opens shows the converter on open", function()
  local core, grid = bootBoth(3, {})
  stub.commands.ffmpeg = true
  core.state.data.ui.firstRunDone = true
  core.refreshDeps()
  core.publishStatus()
  stub.fs["/home/test/Videos/clip.mp4"] = { content = "v" }
  core.run({ verb = "convert", args = { path = "/home/test/Videos/clip.mp4" } })
  grid.onOpen(nil)
  stub.flush()
  T.eq(#stub.find(stub.lastTree, function(n)
    return n.type == "slider" and n.props.key == "conv-len"
  end), 1, "converter dialog shown")
  local pathField = stub.find(stub.lastTree, function(n)
    return n.type == "input" and string.sub(tostring(n.props.key), 1, 9) == "conv-path"
  end)[1]
  T.eq(pathField.props.value, "/home/test/Videos/clip.mp4", "with the path filled in")
  grid.onClose()
  stub.advance(20000)
  grid.onOpen(nil)
  stub.flush()
  T.eq(#stub.find(stub.lastTree, function(n)
    return n.type == "slider" and n.props.key == "conv-len"
  end), 0, "a handled request does not reopen the dialog")
end)

T.test("the preview image has its own key and loads the full image, not the grid thumbnail", function()
  local core, grid = bootBoth(30, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  stub.flush()
  local tree = stub.lastTree
  local pv = stub.find(tree, function(n)
    return n.type == "image" and type(n.props.key) == "string" and string.sub(n.props.key, 1, 7) == "pv-img-"
  end)[1]
  T.ok(pv ~= nil, "preview image present")
  T.eq(pv.props.path, "/home/test/Pictures/Wallpapers/img001.jpg")
  T.ok(stub.byKey(tree, "pv-frame").props.fill ~= nil, "placeholder fill behind it")
  local pane = stub.byKey(tree, "preview-pane")
  T.eq(pane.type, "column", "the fixed width sits on a column")
  T.ok(pv.props.width + 24 + 12 <= pane.props.width, "image leaves room for padding and the scroll bar")
  T.eq(stub.byKey(tree, "pv-frame").props.clip, true)
  local grid = gridScroll(tree)
  T.eq(grid.props.flexGrow, 1, "the grid grows into the rest of the row")
end)

-- Noctalia measures a scroll its parent does not stretch at a fixed 260 px and ignores its
-- width prop (ScrollView::doMeasure); that squeezed the grid and the preview in 0.6.0.
T.test("no scroll anywhere relies on its own width prop", function()
  local function check(tree, where)
    for _, n in ipairs(stub.find(tree, function(x)
      return x.type == "scroll"
    end)) do
      T.eq(n.props.width, nil, where .. ": scroll " .. tostring(n.props.key) .. " sets width")
    end
  end
  local core, grid = bootBoth(30, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  for _, tab in ipairs({ "local", "favorites", "picks", "history", "rotation", "status" }) do
    grid.onOpen(tab)
    stub.flush()
    check(stub.lastTree, tab)
    grid.onClose()
  end
end)

T.test("the grid's column estimate fits the panel size in plugin.toml", function()
  local manifest = T.readFile(T.PLUGIN .. "/plugin.toml")
  local block = string.match(manifest, "%[%[panel%]%](.-)\n%[%[")
  local w = tonumber(string.match(block, "\nwidth%s*=%s*(%d+)"))
  T.ok(w ~= nil, "panel width in plugin.toml")
  local core, grid = bootBoth(30, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  stub.flush()
  local row = stub.byKey(stub.lastTree, "row-1")
  local used = 0
  for _, cell in ipairs(row.children) do
    used = used + cell.props.width
  end
  used = used + 10 * (#row.children - 1)
  local pane = stub.byKey(stub.lastTree, "preview-pane").props.width
  T.ok(#row.children >= 2, "several columns")
  T.ok(used + 10 + pane <= w - 32, "cards " .. used .. " + preview " .. pane .. " fit inside a " .. w .. " px panel")
  T.ok(used + 10 + pane >= (w - 32) * 0.85, "and use most of it")
end)

T.test("an untimed convert request from an older version never opens the dialog, and handled ones are cleared", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  noctalia.state.set("convert_request", { path = "/home/test/Videos/old.mp4", seq = 1 })
  grid.onOpen(nil)
  stub.flush()
  T.eq(#stub.find(stub.lastTree, function(n)
    return n.type == "slider" and n.props.key == "conv-len"
  end), 0, "no dialog")
  T.eq(stub.state.convert_request, nil, "cleared once handled")
  grid.onClose()
  grid.onOpen(nil)
  stub.flush()
  T.eq(#stub.find(stub.lastTree, function(n)
    return n.type == "slider" and n.props.key == "conv-len"
  end), 0, "still no dialog on the next open")
end)

T.test("Return in the Wallhaven search runs the search instead of applying", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("wallhaven")
  stub.flush()
  local function field()
    return stub.find(stub.lastTree, function(n)
      return n.type == "input" and string.sub(tostring(n.props.key), 1, 17) == "search-wallhaven-"
    end)[1]
  end
  grid.onKey("slash", true)
  field().props.onChange("forest")
  local applied = #stub.calls("setWallpaper")
  grid.onKey("Return", true)
  stub.flush()
  T.eq(core.state.data.ui.query.text, "forest", "the search ran")
  T.eq(#stub.calls("setWallpaper"), applied, "nothing was applied")
  T.ok(stub.byKey(stub.lastTree, "search-go") ~= nil, "a visible Search button")
  field().props.onChange("forest lake")
  stub.byKey(stub.lastTree, "search-go").props.onClick()
  T.eq(core.state.data.ui.query.text, "forest lake")
end)

T.test("each tab keeps its own search text, and Save this search uses the typed text", function()
  local core, grid = bootBoth(9, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("local")
  stub.flush()
  local function field()
    return stub.find(stub.lastTree, function(n)
      return n.type == "input" and string.sub(tostring(n.props.key), 1, 7) == "search-"
    end)[1]
  end
  field().props.onChange("tall")
  T.eq(core.state.data.ui.query.text, "tall")
  grid.onKey("Tab", true)
  stub.flush()
  T.eq(core.state.data.ui.query.tab, "wallhaven")
  T.eq(core.state.data.ui.query.text, "", "Local text does not filter Wallhaven")
  T.eq(field().props.value, "", "and the field shows the Wallhaven text")
  field().props.onChange("mountain")
  stub.byKey(stub.lastTree, "save-search").props.onClick()
  local save = stub.find(stub.lastTree, function(n)
    return n.type == "button" and n.props.text == "save_search.add_to_rotation"
  end)[1]
  save.props.onClick()
  local srcs = core.state.data.rotation.sources
  local saved = srcs[#srcs]
  T.eq(saved.kind, "wallhaven_search")
  T.eq(saved.search.query, "mountain", "the typed text is saved")
  local n = stub.calls("notify")
  T.eq(n[#n].a, "notify.search_added_title")
  core.run({ verb = "save-search", args = { query = "mountain", wh = core.state.data.ui.query.wh } })
  T.eq(#core.state.data.rotation.sources, #srcs, "the same search is not added twice")
  n = stub.calls("notify")
  T.eq(n[#n].a, "notify.search_exists_title")
  grid.onKey("Escape", true)
  grid.onKey("shift+ISO_Left_Tab", true)
  stub.flush()
  T.eq(core.state.data.ui.query.text, "tall", "Local gets its own text back")
  T.eq(field().props.value, "tall")
end)

T.test("the action menu and the large preview say how to close them without Escape", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  grid.onKey("period", true)
  T.ok(stub.byKey(stub.lastTree, "menu-hint") ~= nil)
  grid.onKey("period", true)
  T.eq(stub.byKey(stub.lastTree, "menu-hint"), nil, ". closes the menu")
  grid.onKey("space", true)
  T.ok(stub.byKey(stub.lastTree, "peek-hint") ~= nil)
  grid.onKey("space", true)
  T.eq(stub.byKey(stub.lastTree, "peek-hint"), nil, "Space closes the preview")
end)

T.test("search is not focused on open, only right after slash", function()
  local core, grid = bootBoth(9, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  local function search()
    return stub.find(stub.lastTree, function(n)
      return n.type == "input" and type(n.props.key) == "string" and string.sub(n.props.key, 1, 7) == "search-"
    end)[1]
  end
  grid.onOpen(nil)
  T.eq(search().props.focus, false)
  grid.onKey("slash", true)
  T.eq(search().props.focus, true)
  grid.onKey("Right", true)
  T.eq(search().props.focus, false, "a later render does not ask again")
  grid.onClose()
  grid.onOpen(nil)
  T.eq(search().props.focus, false, "not focused on reopen")
end)

T.test("favoriting over IPC updates an open Favorites tab, which explains how to add one", function()
  local core, grid, coreEnv = bootBoth(6, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("favorites")
  stub.flush()
  T.eq(stub.state["result:grid"].empty, "no_favorites")
  local path = "/home/test/Pictures/Wallpapers/img002.jpg"
  core.state.data.current["DP-5"] = { id = path, kind = "local", path = path }
  coreEnv.onIpc("favorite", "DP-5")
  for _ = 1, 10 do
    stub.flush()
    coreEnv.update()
    stub.advance(100)
  end
  local result = stub.state["result:grid"]
  T.eq(result.total, 1, "the new favorite shows without reopening")
  T.eq(result.items[1].path, path)
end)

T.test("Wallhaven tags reach the preview of the selected card", function()
  bootBoth(3, {})
  stub.onHttp = function()
    return { ok = true, status = 200, body = T.fixture("wallhaven/wallpaper_detail.json") }
  end
  local modelLib = T.plugin("lib/ui/model.luau")
  local model = modelLib.new("test", function() end)
  local card = { id = "wallhaven:9oe8yd", kind = "wallhaven", whId = "9oe8yd" }
  model.loadDetails(card)
  stub.flush()
  local d = model.details[card.id]
  T.ok(d ~= nil and d.pending == nil, "the answer replaces the pending entry")
  T.eq(d.tags[1], "Léa Pinto")
  T.eq(d.uploader, "example_uploader")
end)

T.test("Wallhaven filter row: clear chips make Save this search and Fit compact", function()
  bootBoth(3, {})
  local toolbar = T.plugin("lib/ui/toolbar.luau")
  local modelLib = T.plugin("lib/ui/model.luau")
  local model = modelLib.new("test", function() end)
  model.query.tab = "wallhaven"
  local function row()
    return toolbar.wallhavenFilters(model, function() end)
  end
  T.eq(stub.byKey(row(), "save-search").props.text, "action.save_search")
  T.eq(stub.byKey(row(), "ratio-auto").props.text, "filter.fit_monitors")
  model.query.wh.colors = "0066cc"
  T.eq(stub.byKey(row(), "save-search").props.text, nil, "icon only next to one clear chip")
  T.eq(stub.byKey(row(), "save-search").props.tooltip, "action.save_search")
  T.eq(stub.byKey(row(), "ratio-auto").props.text, "filter.fit_monitors")
  model.query.wh.like = "k8rw5d"
  T.eq(stub.byKey(row(), "ratio-auto").props.text, "filter.fit_short", "short label next to two clear chips")
end)

T.test("a blocked Find similar search reads as a sentence and offers the website", function()
  bootBoth(3, {})
  stub.commands["xdg-open"] = true
  local dialogs = T.plugin("lib/ui/dialogs.luau")
  local modelLib = T.plugin("lib/ui/model.luau")
  local model = modelLib.new("test", function() end)
  model.findSimilar({ id = "wallhaven:k8rw5d", kind = "wallhaven", whId = "k8rw5d" })
  T.eq(model.similarUrl(), "https://wallhaven.cc/search?q=like:k8rw5d")
  local button = stub.find(dialogs.emptyFor(model, "http_403"), function(n)
    return n.type == "button"
  end)[1]
  T.eq(button.props.text, "empty.action.open_similar")
  button.props.onClick()
  local runs = stub.calls("run")
  T.eq(runs[#runs].a, { "xdg-open", "https://wallhaven.cc/search?q=like:k8rw5d" })
  noctalia.state.set("cmd", { id = "g:bad", sender = "grid", verb = "open-url", args = { url = "https://evil.example/x" } })
  T.eq(#stub.calls("run"), #runs, "other hosts are never opened")
  local label = stub.find(dialogs.empty("http_429"), function(n)
    return n.type == "label"
  end)[1]
  T.eq(label.props.text, "empty.error{code=http_429}", "an unknown code falls back to a sentence")
  model.setTab("local")
  T.eq(model.similarUrl(), nil)
end)

T.test("scrolling moves the window and keeps total height", function()
  local core, grid = bootBoth(400, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  local scroll = gridScroll(stub.lastTree)
  local function total(tree)
    local a = stub.byKey(tree, "sp-above").props.height
    local b = stub.byKey(tree, "sp-below").props.height
    local gap = stub.byKey(tree, "sp-gap-2")
    b = b + (gap and gap.props.height or 0)
    local rowH = stub.find(tree, function(n)
      return n.props.key and string.match(n.props.key, "^row%-%d+$") ~= nil
    end)[1].props.height
    return a + b + countRows(tree) * rowH, rowH
  end
  local before, rowH = total(stub.lastTree)
  scroll.props.onScroll(tostring(rowH * 40), tostring(before - 600))
  stub.flush()
  local tree = stub.lastTree
  T.ok(stub.byKey(tree, "row-41") ~= nil, "row 41 rendered after scroll")
  T.ok(stub.byKey(tree, "row-1") ~= nil, "the selected row stays built")
  T.eq(stub.byKey(tree, "row-20"), nil, "rows between the selection and the window are dropped")
  T.eq(total(tree), before)
  T.eq(gridScroll(tree).props.key, gridScroll(stub.lastTree).props.key)
end)

T.test("scrolling never comes from keyboard moves, and a small list builds every row", function()
  local core, grid = bootBoth(400, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  grid.onKey("End", true)
  local tree = stub.lastTree
  T.eq(stub.byKey(tree, "sp-above").props.height, 0, "no guessed offset: the window stays at the top")
  T.ok(stub.byKey(tree, gridScroll(tree).props.revealKey) ~= nil, "the selected last row is built for reveal")
  local core2, grid2 = bootBoth(48, {})
  core2.state.data.ui.firstRunDone = true
  core2.publishStatus()
  grid2.onOpen(nil)
  local rowH = stub.byKey(stub.lastTree, "row-1").props.height
  gridScroll(stub.lastTree).props.onScroll(tostring(rowH * 8), tostring(rowH * 10))
  stub.flush()
  T.eq(countRows(stub.lastTree), 16, "48 items at 3 columns: all 16 rows")
  T.eq(stub.byKey(stub.lastTree, "sp-above").props.height, 0)
end)

T.test("a reused header row never keeps a stale flexGrow", function()
  local core, grid = bootBoth(9, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("favorites")
  stub.flush()
  grid.onKey("Tab", true)
  stub.flush()
  local function check(node)
    T.ok(node.props.flexGrow ~= nil, "flexGrow set on " .. tostring(node.type) .. " " .. tostring(node.props.key))
    for _, c in ipairs(node.children or {}) do
      check(c)
    end
  end
  check(stub.lastTree)
end)

T.test("keyboard navigation, apply and actions go through core", function()
  local core, grid = bootBoth(30, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  grid.onKey("Right", true)
  grid.onKey("Right", false)
  grid.onKey("Down", true)
  grid.onKey("Return", true)
  stub.flush()
  local sets = stub.calls("setWallpaper")
  T.eq(#sets, 2)
  T.ok(string.find(sets[2].b, "img", 1, true) ~= nil)
  grid.onKey("f", true)
  T.ok(next(core.state.data.favorites) ~= nil, "favorite stored in core")
  grid.onKey("p", true)
  T.eq(#core.state.data.picks, 1)
  grid.onKey("Tab", true)
  T.eq(core.state.data.ui.query.tab, "wallhaven")
end)

T.test("rotation and status screens render", function()
  local core, grid = bootBoth(5, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("rotation")
  T.ok(stub.byKey(stub.lastTree, "preset-local") ~= nil, "preset chips on rotation screen")
  local toggle = stub.find(stub.byKey(stub.lastTree, "src-" .. core.state.data.rotation.sources[1].id), function(n)
    return n.type == "toggle"
  end)[1]
  toggle.props.onChange("false")
  T.eq(core.state.data.rotation.sources[1].enabled, false)
  T.eq(core.state.data.rotation.preset, "custom")
  grid.onOpen("status")
  T.ok(#stub.find(stub.lastTree, function(n)
    return n.type == "label" and n.props.text == "awww"
  end) == 1, "dependency rows")
end)

T.test("first run card shows until dismissed", function()
  local core, grid = bootBoth(5, {})
  grid.onOpen(nil)
  local done = stub.find(stub.lastTree, function(n)
    return n.type == "button" and n.props.text == "firstrun.done"
  end)[1]
  T.ok(done ~= nil)
  done.props.onClick()
  T.eq(core.state.data.ui.firstRunDone, true)
end)

T.test("welcome card Copy says Copied for two seconds", function()
  local _, grid = bootBoth(5, {})
  grid.onOpen(nil)
  stub.byKey(stub.lastTree, "fr-copy").props.onClick()
  T.eq(#stub.calls("copyToClipboard"), 1)
  grid.update()
  T.eq(stub.byKey(stub.lastTree, "fr-copy").props.text, "firstrun.copied")
  stub.advance(2100)
  grid.update()
  T.eq(stub.byKey(stub.lastTree, "fr-copy").props.text, "firstrun.copy")
end)

T.test("context menu falls back to an in-panel menu", function()
  local core, grid = bootBoth(5, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  local menu = stub.byKey(stub.lastTree, "menu-" .. LIB .. "/img001.jpg")
  T.ok(menu ~= nil, "menu button on card")
  menu.props.onRightClick()
  T.eq(#stub.calls("panel.openContextMenu"), 1)
  T.ok(stub.byKey(stub.lastTree, "m-apply") ~= nil, "fallback menu rendered")
  stub.byKey(stub.lastTree, "m-apply@DP-5").props.onClick()
  local sets = stub.calls("setWallpaper")
  T.eq(sets[#sets].a, "DP-5")
end)

T.test("open toggles the grid panel and passes the tab", function()
  local core = bootBoth(5, {})
  core.run({ verb = "open", args = { layout = "grid", tab = "wallhaven" } })
  T.eq(#stub.calls("togglePanel"), 1)
  T.eq(stub.state.open_request.tab, "wallhaven")
  core.run({ verb = "open", args = { layout = "grid" } })
  T.eq(#stub.calls("togglePanel"), 2, "second open closes")
  core.run({ verb = "open", args = { layout = "strip" } })
  local cfgCall = stub.calls("layer.configure")[1]
  T.eq(cfgCall.b.anchors, { "bottom", "left", "right" })
  T.eq(stub.calls("layer.show")[1].a, "strip")
end)

T.test("open with a tab switches tabs on an open grid, and a grid that stopped reporting counts as closed", function()
  local core, grid = bootBoth(5, {})
  core.state.data.ui.firstRunDone = true
  core.run({ verb = "open", args = { layout = "grid" } })
  T.eq(#stub.calls("togglePanel"), 1)
  grid.onOpen(nil)
  grid.update()
  core.run({ verb = "open", args = { layout = "grid", tab = "favorites" } })
  T.eq(#stub.calls("togglePanel"), 1, "not toggled shut")
  stub.flush()
  T.eq(stub.lastTree ~= nil and stub.state["result:grid"].tab, "favorites", "switched to the tab")
  -- The host closes the panel on a settings change without onClose: no more reports.
  stub.advance(5000)
  core.run({ verb = "open", args = { layout = "grid" } })
  T.eq(#stub.calls("togglePanel"), 2, "opened again instead of toggled shut")
  T.eq(core.openState.grid, true)
end)

T.test("bar widget tooltip and clicks; tile toggles pause", function()
  local core, _, coreEnv = bootBoth(5, { rotation_enabled = true })
  local w = T.entry("widget.luau", stub.entryGlobals("widget"))
  T.ok(type(stub.barTooltip) == "table")
  w.onRightClick()
  T.eq(#stub.calls("setWallpaper"), 2)
  local tile = T.entry("tile.luau", stub.entryGlobals("shortcut"))
  T.eq(stub.tileActive, true)
  tile.onClick()
  coreEnv.update()
  T.eq(core.state.data.rotation.paused, true)
  T.eq(stub.tileActive, false)
  tile.onRightClick()
  coreEnv.update()
  T.eq(core.state.data.rotation.preset, "wallhaven")
end)

T.test("with rotation off the tile stays usable: it says so, opens the Rotation screen and cycles presets", function()
  local core, _, coreEnv = bootBoth(5, { rotation_enabled = false })
  local tile = T.entry("tile.luau", stub.entryGlobals("shortcut"))
  T.eq(stub.tileEnabled, true)
  T.eq(stub.tileLabel, "tile.rotation_off")
  tile.onClick()
  coreEnv.update()
  T.eq(stub.state.open_request.tab, "rotation")
  T.eq(core.state.data.rotation.paused, false, "not paused by the click")
  tile.onRightClick()
  coreEnv.update()
  T.eq(core.state.data.rotation.preset, "wallhaven")
end)

T.test("the first pick turns the Picks source on; later picks leave it alone", function()
  local core = bootBoth(5, {})
  local function picksSource()
    for _, src in ipairs(core.state.data.rotation.sources) do
      if src.kind == "picks" then
        return src
      end
    end
  end
  -- Under a preset Picks are already on (S6); with switches set by hand they start off.
  T.eq(picksSource().enabled, true)
  picksSource().enabled = false
  core.state.data.rotation.preset = "custom"
  local function card(n)
    local p = string.format("/home/test/Pictures/Wallpapers/img%03d.jpg", n)
    return { id = p, kind = "local", path = p }
  end
  noctalia.state.set("cmd", { id = "g:1", sender = "grid", verb = "pick-item", args = { card = card(1) } })
  T.eq(picksSource().enabled, true)
  noctalia.state.set("cmd", { id = "g:2", sender = "grid", verb = "source-update", args = { id = "picks", enabled = false } })
  noctalia.state.set("cmd", { id = "g:3", sender = "grid", verb = "pick-item", args = { card = card(2) } })
  T.eq(picksSource().enabled, false, "switching it off sticks")
end)

T.test("the add folder field clears once the folder is added and keeps a rejected path", function()
  local core, grid, coreEnv = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("rotation")
  local function tick()
    for _ = 1, 3 do
      stub.flush()
      coreEnv.update()
      stub.advance(100)
    end
    grid.update()
  end
  local function field()
    return stub.find(stub.lastTree, function(n)
      return n.type == "input" and type(n.props.key) == "string" and string.sub(n.props.key, 1, 11) == "add-folder-"
    end)[1]
  end
  field().props.onSubmit("/nowhere/at/all")
  tick()
  T.eq(field().props.value, "/nowhere/at/all", "a rejected path stays for correcting")
  stub.dirs["/home/test/Art"] = true
  local before = field().props.key
  field().props.onSubmit("/home/test/Art")
  tick()
  T.ok(field().props.key ~= before, "a fresh field")
  T.eq(field().props.value, "")
end)

T.test("End jumps to the last item without rendering everything in between", function()
  local core, grid = bootBoth(400, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  grid.onKey("End", true)
  local tree = stub.lastTree
  T.ok(countRows(tree) <= 8, "rows rendered: " .. countRows(tree))
  local scroll = gridScroll(tree)
  T.ok(scroll.props.revealKey ~= nil and stub.byKey(tree, scroll.props.revealKey) ~= nil, "reveal target is rendered")
end)

T.test("every static translation key exists in en.json", function()
  local function readAll(p)
    local f = io.open(p, "rb")
    local s = f:read("a")
    f:close()
    return s
  end
  local en = noctalia.json.decode(readAll(T.PLUGIN .. "/translations/en.json"))
  local function resolve(key)
    local node = en
    for part in string.gmatch(key, "[^.]+") do
      if type(node) ~= "table" then
        return nil
      end
      node = node[part]
    end
    return node
  end
  local p = io.popen('find "' .. T.PLUGIN .. '" -name "*.luau"')
  local missing = {}
  for file in p:lines() do
    local src = readAll(file)
    for key in string.gmatch(src, 'tr%("([%w_.%-]+)"[,)]') do
      if type(resolve(key)) ~= "string" then
        table.insert(missing, key)
      end
    end
    -- S9: counts use the one/other forms.
    for key in string.gmatch(src, 'trn%("([%w_.%-]+)"[,)]') do
      local node = resolve(key)
      if type(node) ~= "table" or type(node.one) ~= "string" or type(node.other) ~= "string" then
        table.insert(missing, key .. " (one/other)")
      end
    end
    for key in string.gmatch(src, '"(reason%.[%w_]+)"') do
      if type(resolve(key)) ~= "string" then
        table.insert(missing, key)
      end
    end
  end
  p:close()
  T.eq(missing, {})
end)

T.test("converter and crop dialogs render in the grid", function()
  local core, grid = bootBoth(3, {})
  stub.commands.ffmpeg = true
  stub.commands.python3 = true
  core.state.data.ui.firstRunDone = true
  core.refreshDeps()
  core.publishStatus()
  grid.onOpen(nil)
  stub.fs["/home/test/Videos/clip.mp4"] = { content = "v" }
  core.run({ verb = "convert", args = { path = "/home/test/Videos/clip.mp4" } })
  local tree = stub.lastTree
  T.ok(#stub.find(tree, function(n)
    return n.type == "slider" and n.props.key == "conv-len"
  end) == 1, "converter dialog shown")
  local function labelsWith(text)
    return stub.find(stub.lastTree, function(n)
      return n.type == "label" and type(n.props.text) == "string" and string.find(n.props.text, text, 1, true) ~= nil
    end)
  end
  -- S22: no estimate for a video that has not been read yet.
  noctalia.state.set("convert_probe", { path = "/elsewhere.mp4" })
  stub.flush()
  grid.update()
  T.eq(#labelsWith("convert.ram"), 0, "no estimate before the video is read")
  T.eq(#labelsWith("convert.pick_first"), 1, "says to pick a video first")
  noctalia.state.set("convert_probe", { path = "/home/test/Videos/clip.mp4", info = { width = 1280, height = 720, fps = 24, duration = 3 } })
  stub.flush()
  grid.update()
  T.eq(#labelsWith("convert.ram"), 1, "RAM estimate shown")
  core.startCrop({ id = "/w/x.jpg", kind = "local", path = "/w/x.jpg", width = 1920, height = 1080 }, "DP-6")
  local ps = stub.find(stub.lastTree, function(n)
    return n.type == "pixelStream"
  end)[1]
  T.ok(ps ~= nil, "crop pixel stream shown")
  ps.props.onPointerDown("0.1", "0.5")
  T.ok(stub.state.crop.active)
end)

local function searchField()
  return stub.find(stub.lastTree, function(n)
    return n.type == "input" and string.sub(tostring(n.props.key), 1, 7) == "search-"
  end)[1]
end

T.test("open grid wallhaven over IPC gives Wallhaven its own text, also in a reloaded grid", function()
  local core, grid = bootBoth(9, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("local")
  stub.flush()
  grid.onKey("Tab", true)
  stub.flush()
  searchField().props.onChange("mountain lake")
  stub.byKey(stub.lastTree, "search-go").props.onClick()
  grid.onKey("shift+ISO_Left_Tab", true)
  stub.flush()
  searchField().props.onChange("jedj")
  grid.onClose()
  stub.flush()
  T.eq(core.state.data.ui.query.texts.wallhaven, "mountain lake", "per-tab texts are persisted")
  core.run({ verb = "open", args = { layout = "grid", tab = "wallhaven" } })
  -- The host may load the panel script again for this open.
  local fresh = T.entry("grid.luau", stub.entryGlobals("panel"))
  fresh.onOpen(nil)
  stub.flush()
  T.eq(core.state.data.ui.query.tab, "wallhaven")
  T.eq(core.state.data.ui.query.text, "mountain lake", "not the Local text")
  T.eq(searchField().props.value, "mountain lake")
  T.eq(core.state.data.ui.query.texts["local"], "jedj", "Local keeps its text")
end)

T.test("a leftover open request does not pick the tab of a later open", function()
  local core = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  stub.state.open_request = { layout = "grid", tab = "wallhaven", seq = 7, at = noctalia.nowMs() }
  stub.advance(60000)
  local grid = T.entry("grid.luau", stub.entryGlobals("panel"))
  grid.onOpen(nil)
  stub.flush()
  T.eq(stub.state["result:grid"].tab, "local", "a fresh install opens on Local")
end)

T.test("open with a tab closes the layout when that tab is already showing", function()
  local core, grid = bootBoth(5, {})
  core.state.data.ui.firstRunDone = true
  core.run({ verb = "open", args = { layout = "grid", tab = "wallhaven" } })
  grid.onOpen(nil)
  grid.update()
  T.eq(#stub.calls("togglePanel"), 1)
  core.run({ verb = "open", args = { layout = "grid", tab = "favorites" } })
  stub.flush()
  grid.update()
  T.eq(#stub.calls("togglePanel"), 1, "another tab switches")
  core.run({ verb = "open", args = { layout = "grid", tab = "favorites" } })
  T.eq(#stub.calls("togglePanel"), 2, "the same tab closes, like Super+Shift+W in Noctalia")
  core.run({ verb = "open", args = { layout = "deck", tab = "local" } })
  core.run({ verb = "open", args = { layout = "deck", tab = "local" } })
  T.eq(#stub.calls("layer.hide"), 1, "an open deck on that tab closes")
end)

-- A menu entry by action id, whatever generation suffix its key carries.
local function menuEntry(id)
  local n = stub.find(stub.lastTree, function(x)
    local k = x.type == "row" and x.props.key
    return type(k) == "string" and (k == "m-" .. id or string.sub(k, 1, #id + 3) == "m-" .. id .. "#")
  end)[1]
  if n then
    -- The highlighted entry is the filled one.
    n.props.selected = n.props.fill ~= nil
  end
  return n
end

T.test("the in-panel action menu shows and follows the keyboard selection", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  grid.onKey("period", true)
  T.eq(menuEntry("apply").props.selected, true, "first entry highlighted")
  grid.onKey("j", true)
  T.eq(menuEntry("apply").props.selected, false)
  T.eq(menuEntry("apply@DP-6").props.selected, true)
  grid.onKey("Down", true)
  T.eq(menuEntry("apply@DP-5").props.selected, true)
  local before = #stub.calls("setWallpaper")
  grid.onKey("Return", true)
  local sets = stub.calls("setWallpaper")
  T.ok(#sets > before)
  T.eq(sets[#sets].a, "DP-5", "Return runs the highlighted entry")
  T.eq(stub.byKey(stub.lastTree, "menu-hint"), nil, "and closes the menu")
end)

T.test("the crop box starts on the whole image and zooms down to monitor pixels", function()
  local core, grid = bootBoth(3, {})
  stub.commands.python3 = true
  core.state.data.ui.firstRunDone = true
  core.refreshDeps()
  core.publishStatus()
  grid.onOpen(nil)
  core.startCrop({ id = "/w/big.jpg", kind = "local", path = "/w/big.jpg", width = 7680, height = 4320 }, "DP-6")
  T.eq(stub.state.crop.size, 1)
  T.near(stub.state.crop.minSize, 1440 / 4320, 1e-9)
  local ps = stub.find(stub.lastTree, function(n)
    return n.type == "pixelStream"
  end)[1]
  ps.props.onScroll("0", "-3")
  T.near(stub.state.crop.size, 1.1 ^ -3, 1e-9, "scrolling up zooms in")
  ps.props.onScroll("0", "-40")
  T.near(stub.state.crop.size, 1440 / 4320, 1e-9, "stops at the monitor's pixel size")
  stub.byKey(stub.lastTree, "crop-zoom").props.onChange("0")
  T.eq(stub.state.crop.size, 1, "the slider goes back to the whole image")
  local header = stub.find(stub.lastTree, function(n)
    return n.type == "button" and n.props.text == "action.apply_crop"
  end)
  T.eq(#header, 1, "apply is shown")
  T.ok(stub.state.crop.height + 120 <= 648, "the dialog fits the panel")
  local cards = stub.find(stub.lastTree, function(n)
    return n.type == "column" and n.props.borderWidth == 1 and stub.find(n, function(m)
      return m.type == "pixelStream"
    end)[1] ~= nil
  end)
  T.eq(#cards, 1, "the crop sits on its own opaque card, like the other dialogs")
  T.ok(cards[1].props.fill ~= nil, "the card has a background")
end)

T.test("the converter's length stops at the end of the clip", function()
  local media = T.plugin("lib/ui/media_view.luau")
  local c = media.defaults()
  c.length, c.start, c.fps = 6, 0, 15
  T.eq(media.effectiveLength(c, 3.0), 3.0)
  T.eq(media.estimates(c, { { width = 2560, height = 1440 } }, 3.0).frames, 45)
  c.start = 2
  T.eq(media.effectiveLength(c, 3.0), 1.0)
  T.eq(media.effectiveLength(c, nil), 6, "unknown duration keeps the setting")
end)

T.test("restore moves a wallpaper out of the plugin cache before handing back", function()
  local core = bootBoth(3, { save_folder = "/home/test/Pictures/Wallhaven" })
  local cached = core.cacheDir() .. "/wallhaven/full/abc123.jpg"
  stub.fs[cached] = { content = "jpg" }
  core.state.data.current["DP-5"] = { id = "wallhaven:abc123", kind = "wallhaven", whId = "abc123", path = cached, ext = "jpg",
    url = "https://w.wallhaven.cc/full/ab/wallhaven-abc123.jpg" }
  noctalia.setWallpaper("DP-5", cached)
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "cp" then
      stub.fs[argv[5]] = { content = "jpg" }
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  local before = #stub.calls("setWallpaper")
  core.run({ verb = "restore", args = {} })
  stub.flush()
  local sets = stub.calls("setWallpaper")
  T.ok(#sets > before, "Noctalia was pointed somewhere else")
  T.eq(sets[#sets].a, "DP-5")
  T.ok(string.find(sets[#sets].b, "/home/test/Pictures/Wallhaven/", 1, true) == 1, "at the save folder copy: " .. tostring(sets[#sets].b))
end)

T.test("Never show can be undone: Hidden tab, x again, the menu, and the unhide verb", function()
  local core, grid, coreEnv = bootBoth(5, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  stub.flush()
  T.eq(stub.byKey(stub.lastTree, "tab-hidden"), nil, "no Hidden chip while nothing is hidden")
  local function tick()
    stub.flush()
    stub.advance(300)
    coreEnv.update()
    stub.flush()
  end
  grid.onKey("x", true)
  tick()
  T.eq(core.state.data.never[LIB .. "/img001.jpg"], true)
  T.eq(stub.state["result:grid"].total, 4)
  local chip = stub.byKey(stub.lastTree, "tab-hidden")
  T.ok(chip ~= nil, "Hidden chip appears")
  chip.props.onClick()
  tick()
  T.eq(stub.state["result:grid"].total, 1)
  T.eq(stub.state["result:grid"].items[1].path, LIB .. "/img001.jpg")
  grid.onKey("period", true)
  T.ok(stub.byKey(stub.lastTree, "m-unhide") ~= nil, "the menu offers Show again")
  grid.onKey("period", true)
  grid.onKey("x", true)
  tick()
  T.eq(core.state.data.never[LIB .. "/img001.jpg"], nil, "x on a hidden item shows it again")
  T.eq(stub.state["result:grid"].empty, "no_hidden")
  -- IPC: never on the current wallpaper says what it did and offers the way back.
  coreEnv.onIpc("apply", LIB .. "/img002.jpg")
  stub.flush()
  coreEnv.onIpc("never", "")
  local n = stub.calls("notify")
  T.eq(n[#n].a, "notify.hidden_title")
  T.eq(core.state.data.never[LIB .. "/img002.jpg"], true)
  coreEnv.onChangeNotificationAction("unhide", LIB .. "/img002.jpg")
  T.eq(core.state.data.never[LIB .. "/img002.jpg"], nil, "the notification's Show again works")
  coreEnv.onIpc("never", "")
  coreEnv.onIpc("unhide", "all")
  T.eq(next(core.state.data.never), nil, "unhide all")
  core.setHidden({ id = LIB .. "/img003.jpg", kind = "local", path = LIB .. "/img003.jpg" }, true)
  coreEnv.onIpc("unhide", LIB .. "/img003.jpg")
  T.eq(next(core.state.data.never), nil, "unhide <path>")
  coreEnv.onIpc("unhide", "all")
  local last = stub.calls("notify")
  T.eq(last[#last].b, "notify.none_hidden", "unhide all with nothing hidden says so")
end)

T.test("Return in the Rotation screen's Add folder field adds the folder", function()
  local core, grid = bootBoth(3, { library_folders = { LIB } })
  core.state.data.ui.firstRunDone = true
  stub.dirs["/home/test/More"] = true
  core.publishStatus()
  grid.onOpen("rotation")
  stub.flush()
  grid.onKey("Return", true)
  stub.flush()
  T.eq(#core.state.data.rotation.sources, 2, "Return with an untouched field adds nothing")
  stub.byKey(stub.lastTree, "add-folder-0").props.onChange("/home/test/More")
  grid.onKey("Return", true)
  stub.flush()
  local found = false
  for _, src in ipairs(core.state.data.rotation.sources) do
    found = found or src.path == "/home/test/More"
  end
  T.ok(found, "the typed folder is a source")
end)

T.test("rotation folders: added ones can be removed, configured ones point to settings, picks is locked", function()
  local core, grid = bootBoth(3, { library_folders = { LIB } })
  core.state.data.ui.firstRunDone = true
  stub.dirs["/home/test/More"] = true
  core.run({ verb = "source-add", args = { kind = "folder", path = "/home/test/More" } })
  core.publishStatus()
  grid.onOpen("rotation")
  stub.flush()
  local extra, configured
  for _, src in ipairs(core.state.data.rotation.sources) do
    if src.path == "/home/test/More" then
      extra = src
    elseif src.path == LIB then
      configured = src
    end
  end
  T.eq(stub.byKey(stub.lastTree, "rm-" .. configured.id).props.glyph, "settings")
  T.eq(stub.byKey(stub.lastTree, "rm-picks").props.opacity, 0.45, "F2: dimmed, and a click says why")
  stub.byKey(stub.lastTree, "rm-" .. extra.id).props.onClick()
  T.eq(#core.state.data.extraFolders, 1, "the first click only asks")
  stub.byKey(stub.lastTree, "rm-no-" .. extra.id).props.onClick()
  stub.byKey(stub.lastTree, "rm-" .. extra.id).props.onClick()
  stub.byKey(stub.lastTree, "rm-yes-" .. extra.id).props.onClick()
  for _, src in ipairs(core.state.data.rotation.sources) do
    T.ok(src.path ~= "/home/test/More", "the added folder is gone")
  end
  T.eq(#core.state.data.extraFolders, 0)
end)

T.test("History cards for files outside the library get a size and a thumbnail", function()
  local core, grid, coreEnv = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  local crop = "/home/test/Pictures/Wallhaven/big-crop-2560x1440.png"
  stub.fs[crop] = { content = "png" }
  local ref = core.localRef(crop)
  ref.width, ref.height = 2560, 1440
  core.station.applyItem(ref, "DP-6")
  stub.flush()
  grid.onOpen("history")
  stub.flush()
  stub.advance(300)
  coreEnv.update()
  stub.flush()
  local card = stub.state["result:grid"].items[1]
  T.eq(card.path, crop)
  T.eq({ card.width, card.height }, { 2560, 1440 })
  local thumbRun = false
  for _, e in ipairs(stub.calls("run")) do
    if type(e.a) == "table" and e.a[1] == "ffmpeg" and table.concat(e.a, " "):find(crop, 1, true) then
      thumbRun = true
    end
  end
  T.ok(thumbRun, "a thumbnail is made for it")
end)

T.test("a preset can be undone with Custom, and Previous says when there is nothing earlier", function()
  local core, grid, coreEnv = bootBoth(3, { rotation_enabled = true })
  core.state.data.ui.firstRunDone = true
  local srcs = core.state.data.rotation.sources
  for _, src in ipairs(srcs) do
    core.run({ verb = "source-update", args = { id = src.id, weight = 17, enabled = src.kind ~= "picks" } })
  end
  core.publishStatus()
  T.eq(core.state.data.rotation.preset, "custom")
  coreEnv.onIpc("preset", "mixed")
  T.eq(srcs[1].weight, 50, "Mixed resets weights")
  core.publishStatus()
  grid.onOpen("rotation")
  stub.flush()
  stub.byKey(stub.lastTree, "preset-custom").props.onClick()
  T.eq(srcs[1].weight, 17, "Custom brings the hand-set weight back")
  T.eq(core.state.data.rotation.preset, "custom")
  core.publishStatus()
  stub.flush()
  local prevBtn = stub.byKey(stub.lastTree, "rot-prev")
  T.eq(prevBtn.props.opacity, 0.45, "nothing earlier in History: dimmed")
  local beforeN = #stub.calls("notify")
  prevBtn.props.onClick()
  local nn = stub.calls("notify")
  T.ok(#nn > beforeN and nn[#nn].b == "notify.no_prev_body", "F2: the click says why")
  coreEnv.onIpc("prev", "")
  local n = stub.calls("notify")
  T.eq(n[#n].a, "notify.no_prev_title")
  coreEnv.onIpc("preset", "bogus")
  T.ok(true)
end)

T.test("IPC mistakes and no-op actions say so", function()
  local core, _, coreEnv = bootBoth(3, { default_layout = "deck", save_folder = "" })
  local errors = #stub.calls("notifyError")
  coreEnv.onIpc("bogusverb", "")
  local u = stub.calls("notify")
  T.eq(u[#u].a, "ipc.title")
  coreEnv.onIpc("preset", "nope")
  u = stub.calls("notify")
  T.eq(u[#u].b, "ipc.unknown_preset{name=nope}", "a different error is not swallowed by the first")
  T.eq(#stub.calls("notifyError"), errors, "S20: usage mistakes are normal notifications")
  local e
  coreEnv.onIpc("open", "rotation")
  T.eq(#stub.calls("togglePanel"), 1, "open rotation opens the grid even with the deck as default")
  T.eq(#stub.calls("layer.show"), 0)
  core.keep({ id = "wallhaven:abc123", kind = "wallhaven", whId = "abc123", path = "/tmp/x.jpg" })
  e = stub.calls("notifyError")
  T.eq(e[#e].b, "notify.need_save_folder")
  coreEnv.onIpc("save-cached", "")
  e = stub.calls("notifyError")
  T.eq(e[#e].a, "action.save_cached")
end)

T.test("Find similar keeps the tab's text, network errors offer Try again, and favorite/unhide/restore over IPC report back", function()
  local core, grid, coreEnv = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  grid.onOpen("local")
  stub.flush()
  searchField().props.onChange("img")
  local dialogs = T.plugin("lib/ui/dialogs.luau")
  local fakeModel = { similarUrl = function() return nil end, refresh = function() end, hasFilters = function() return false end }
  local node = dialogs.emptyFor(fakeModel, "network")
  local retry = stub.find(node, function(n)
    return n.type == "button" and n.props.text == "action.retry"
  end)[1]
  T.ok(retry ~= nil, "Try again on a network error")
  coreEnv.onIpc("apply", LIB .. "/img001.jpg")
  stub.flush()
  coreEnv.onIpc("favorite", "")
  local n = stub.calls("notify")
  T.eq(n[#n].a, "notify.favorited_title")
  coreEnv.onIpc("unhide", LIB .. "/img002.jpg")
  n = stub.calls("notify")
  T.eq(n[#n].a, "notify.not_hidden_title", "S20: no Shown again title on something not hidden")
  T.ok(string.find(n[#n].b, "notify.not_hidden", 1, true) == 1)
  coreEnv.onIpc("restore", "")
  stub.flush()
  n = stub.calls("notify")
  T.eq(n[#n].a, "notify.restored_title")
end)

T.test("on Wallhaven the ribbon color shows as selected and a second click clears it", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("wallhaven")
  stub.flush()
  stub.byKey(stub.lastTree, "hue-3").props.onClick()
  stub.flush()
  T.ok(core.state.data.ui.query.wh.colors ~= nil, "a color is set")
  T.eq(stub.byKey(stub.lastTree, "hue-3").props.borderWidth, 2, "and shown as selected")
  stub.byKey(stub.lastTree, "hue-3").props.onClick()
  stub.flush()
  T.eq(core.state.data.ui.query.wh.colors, nil, "a second click clears it")
end)

T.test("Wallhaven cards get their thumbnail once it is downloaded", function()
  local core, grid, coreEnv = bootBoth(3, { min_resolution = "", ratios = "" })
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  stub.onHttp = function()
    return { ok = true, status = 200, body = T.fixture("wallhaven/search_toplist.json") }
  end
  -- Live timing: query jobs are sliced over ticks and downloads finish one at a time.
  core.jobs.sliceSteps = 300
  core.jobs.deferWithinMs = 6
  grid.onOpen("wallhaven")
  local function tick(n)
    for _ = 1, n or 1 do
      stub.flush(1)
      stub.advance(50)
      coreEnv.update()
      grid.update()
    end
  end
  tick(400)
  local r = stub.state["result:grid"]
  T.ok(r.total > 0, "results arrived")
  local missing = {}
  for _, c in ipairs(r.items) do
    if c.thumb == nil then
      table.insert(missing, c.whId)
    end
  end
  T.eq(missing, {}, "every card carries its downloaded thumbnail")
end)

T.test("a Wallhaven card shows its thumbnail as soon as the file exists, even without a republish", function()
  local card = T.plugin("lib/ui/card.luau")
  local c = { id = "wallhaven:abc", kind = "wallhaven", name = "x", thumbWant = "/c/wallhaven/thumbs/abc.jpg" }
  local node = card.picture(c, 100, 56, 4)
  T.ok(node.type ~= "image", "placeholder while it downloads")
  stub.fs["/c/wallhaven/thumbs/abc.jpg"] = { content = "jpg" }
  node = card.picture(c, 100, 56, 4)
  T.eq(node.type, "image")
  T.eq(node.props.path, "/c/wallhaven/thumbs/abc.jpg")
end)

-- Layout: a label in a dialog card without a wrap width measures as one line and the card
-- ends up shorter than its content (report 6, L1).
local function cardLabelsFit(tree, cardWidth)
  local bad = {}
  for _, cardNode in ipairs(stub.find(tree, function(n)
    return n.type == "column" and n.props.width == cardWidth
  end)) do
    for _, l in ipairs(stub.find(cardNode, function(n)
      return n.type == "label"
    end)) do
      if l.props.maxWidth == nil and l.props.width == nil and l.props.flexGrow ~= 1 then
        table.insert(bad, tostring(l.props.text))
      end
    end
  end
  return bad
end

T.test("dialog cards size to their content: every label in them has a wrap width", function()
  local core, grid = bootBoth(3, { library_folders = { "/home/test/Pictures/Wallpapers", "/home/test/a/very/long/folder/name/that/wraps", "/mnt/storage/wallpapers/collection" } })
  core.publishStatus()
  grid.onOpen(nil)
  stub.flush()
  T.ok(stub.find(stub.lastTree, function(n) return n.type == "button" and n.props.text == "firstrun.done" end)[1] ~= nil, "welcome card shown")
  T.eq(cardLabelsFit(stub.lastTree, 560), {}, "welcome card")
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("wallhaven")
  stub.flush()
  stub.byKey(stub.lastTree, "save-search").props.onClick()
  T.eq(cardLabelsFit(stub.lastTree, 460), {}, "save this search")
  grid.onKey("Escape", true)
end)

T.test("every button in the grid, dialogs and screens has a stable key", function()
  local core, grid = bootBoth(3, {})
  core.publishStatus()
  local missing = {}
  local function scan(where)
    for _, b in ipairs(stub.find(stub.lastTree, function(n) return n.type == "button" end)) do
      if b.props.key == nil then
        table.insert(missing, where .. ": " .. tostring(b.props.text or b.props.glyph))
      end
    end
  end
  grid.onOpen(nil)
  stub.flush()
  scan("welcome")
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  for _, screen in ipairs({ "local", "wallhaven", "rotation", "status" }) do
    grid.onOpen(screen)
    stub.flush()
    scan(screen)
  end
  T.eq(missing, {})
end)

T.test("the Status screen re-measures the cache when it opens and while it shows", function()
  local core, grid, coreEnv = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  local root = core.cacheDir()
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "find" and argv[3] == "-type" and argv[5] == "-printf" then
      return { exitCode = 0, stdout = "1\t2800000\t" .. root .. "/thumbs/a.webp\n1\t936000\t" .. root .. "/wallhaven/thumbs/k8.jpg\n", stderr = "" }
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  stub.flush()
  grid.onOpen("status")
  stub.flush()
  T.eq(stub.state.cache_usage.totals.thumbs, 2800000)
  T.eq(stub.state.cache_usage.totals.wallhaven, 936000, "Wallhaven thumbnails count under Wallhaven")
  local finds = 0
  for _, e in ipairs(stub.calls("run")) do
    if type(e.a) == "table" and e.a[1] == "find" and e.a[5] == "-printf" then
      finds = finds + 1
    end
  end
  stub.advance(11000)
  grid.update()
  stub.flush()
  local after = 0
  for _, e in ipairs(stub.calls("run")) do
    if type(e.a) == "table" and e.a[1] == "find" and e.a[5] == "-printf" then
      after = after + 1
    end
  end
  T.ok(after > finds, "measured again while Status shows")
  T.ok(coreEnv ~= nil)
end)

T.test("widget tooltip rows and the tile label stay short enough not to truncate", function()
  local core, _, coreEnv = bootBoth(3, { rotation_enabled = true })
  T.entry("widget.luau", stub.entryGlobals("widget"))
  for _, r in ipairs(stub.barTooltip) do
    T.ok(#tostring(r[2]) <= 24, "tooltip value fits: " .. tostring(r[2]))
  end
  T.entry("tile.luau", stub.entryGlobals("shortcut"))
  coreEnv.onIpc("pause", "")
  coreEnv.update()
  T.eq(stub.tileLabel, "status.paused")
  T.ok(core ~= nil)
end)

T.test("labels never rely on their own width: fixed columns are containers", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  local bad = {}
  for _, screen in ipairs({ "local", "rotation", "status" }) do
    grid.onOpen(screen)
    stub.flush()
    for _, l in ipairs(stub.find(stub.lastTree, function(n) return n.type == "label" and n.props.width ~= nil end)) do
      table.insert(bad, screen .. ": " .. tostring(l.props.text))
    end
  end
  core.run({ verb = "convert", args = { path = "/home/test/clip.mp4" } })
  for _, l in ipairs(stub.find(stub.lastTree, function(n) return n.type == "label" and n.props.width ~= nil end)) do
    table.insert(bad, "converter: " .. tostring(l.props.text))
  end
  T.eq(bad, {})
end)

T.test("rotation source rows put every weight slider at the same position", function()
  local core, grid = bootBoth(3, { library_folders = { LIB } })
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("rotation")
  stub.flush()
  local rows = stub.find(stub.lastTree, function(n) return n.type == "row" and string.sub(tostring(n.props.key), 1, 4) == "src-" end)
  T.ok(#rows >= 2, "folder and picks rows")
  local shape
  for _, r in ipairs(rows) do
    local s = {}
    local after = false
    for _, ch in ipairs(r.children) do
      if ch.type == "slider" then
        after = true
      elseif after then
        table.insert(s, ch.type .. ":" .. tostring(ch.props.width))
      end
    end
    local sig = table.concat(s, ",")
    shape = shape or sig
    T.eq(sig, shape, "same fixed-width cells after the slider in every row")
  end
end)

T.test("Rotation and Status scroll inside a clipping column; Rotation's controls stay outside the scroll", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("rotation")
  stub.flush()
  T.eq(stub.byKey(stub.lastTree, "rotation-screen").props.clip, true)
  local scroll = stub.byKey(stub.lastTree, "rotation-scroll")
  T.eq(stub.find(scroll, function(n) return n.props.key == "preset-local" end)[1], nil, "presets are not scrolled away")
  grid.onOpen("status")
  stub.flush()
  T.eq(stub.byKey(stub.lastTree, "status-screen").props.clip, true)
end)

T.test("the action menu is painted over the grid on a scrim, and a click on the scrim closes it", function()
  local core, grid = bootBoth(5, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  stub.flush()
  grid.onKey("period", true)
  local overlay = stub.byKey(stub.lastTree, "overlay")
  T.ok(overlay ~= nil and overlay.props.translateY < 0, "menu painted over the view")
  T.ok(stub.byKey(stub.lastTree, "m-apply") ~= nil)
  T.ok(#stub.find(stub.lastTree, function(n) return string.sub(tostring(n.props.key), 1, 4) == "row-" end) > 0, "the grid stays rendered behind")
  overlay.props.onClick()
  T.eq(stub.byKey(stub.lastTree, "overlay"), nil, "scrim click closes the menu")
end)

T.test("an empty tab shows the empty state across the full width with no preview pane", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("picks")
  stub.flush()
  T.eq(stub.state["result:grid"].total, 0)
  T.eq(#stub.find(stub.lastTree, function(n) return n.type == "label" and n.props.text == "preview.empty" end), 0, "no empty preview card")
  grid.onOpen("local")
  stub.flush()
  T.ok(stub.byKey(stub.lastTree, "pa-apply") ~= nil, "the preview is back with results")
end)

T.test("N1: a thumbnail that appears empty first and complete later ends up shown", function()
  local card = T.plugin("lib/ui/card.luau")
  local c = { id = "wallhaven:n1", kind = "wallhaven", name = "n1", thumbWant = "/c/wallhaven/thumbs/n1-x.jpg" }
  stub.fs["/c/wallhaven/thumbs/n1-x.jpg"] = { content = "" }
  local node = card.picture(c, 100, 56, 4)
  T.ok(node.type ~= "image", "an empty file is never handed to an image node")
  T.eq(c.thumb, nil)
  stub.fs["/c/wallhaven/thumbs/n1-x.jpg"] = { content = "jpegdata" }
  node = card.picture(c, 100, 56, 4)
  T.eq(node.type, "image", "the complete file is shown")
  T.eq(node.props.path, "/c/wallhaven/thumbs/n1-x.jpg")
end)

T.test("N1: cache file names change after the cache is cleared or deleted, so Noctalia never reuses a failed path", function()
  local cacheLib = T.plugin("lib/cache.luau")
  local core = bootBoth(3, {})
  local ref = { kind = "wallhaven", whId = "abc123", thumbUrl = "https://th.wallhaven.cc/small/ab/abc123.jpg", ext = "jpg" }
  local before = core.remote.thumbPath(ref)
  local item = core.library.items[1]
  local libBefore = core.library.thumbPath(item)
  T.ok(string.find(before, "abc123-", 1, true) ~= nil, "the name carries the epoch")
  core.cache.clear("wallhaven", {}, function() end)
  stub.flush()
  stub.flush()
  T.ok(core.remote.thumbPath(ref) ~= before, "a cleared Wallhaven cache gets new names")
  T.ok(core.library.thumbPath(item) ~= libBefore, "and so do library thumbnails")
  -- A deleted cache folder (no epoch file) also starts a new epoch.
  local mid = core.remote.thumbPath(ref)
  for path in pairs(stub.fs) do
    if string.sub(path, -6) == "/epoch" then
      stub.fs[path] = nil
    end
  end
  cacheLib.checkEpoch(core.cacheDir())
  T.ok(core.remote.thumbPath(ref) ~= mid)
end)

T.test("N2/P3: the menu backdrop uses the theme scrim; one highlight that follows hover, and keys win over a resting pointer", function()
  local core, grid = bootBoth(5, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  stub.flush()
  grid.onKey("period", true)
  T.eq(stub.byKey(stub.lastTree, "overlay").props.fill, "scrim/0.55")
  menuEntry("favorite").props.onHover("true", "m-favorite")
  local function highlighted()
    return stub.find(stub.lastTree, function(n) return n.type == "row" and n.props.fill ~= nil and string.sub(tostring(n.props.key), 1, 2) == "m-" end)
  end
  T.eq(#highlighted(), 1, "exactly one highlighted entry")
  T.eq(menuEntry("favorite").props.selected, true)
  T.eq(#stub.find(stub.lastTree, function(n) return n.type == "button" and string.sub(tostring(n.props.key), 1, 2) == "m-" end), 0,
    "entries are painted rows: no button, so no second (hover) colour from Noctalia")
  local keyBefore = menuEntry("favorite").props.key
  grid.onKey("j", true)
  T.eq(#highlighted(), 1)
  T.ok(menuEntry("favorite").props.key ~= keyBefore, "fresh buttons after a key, so the old hover is gone")
  -- The rebuilt button under the resting pointer reports an enter: it must not take the
  -- highlight back.
  menuEntry("favorite").props.onHover("true", "")
  T.eq(menuEntry("favorite").props.selected, false, "keys win over a resting pointer")
  stub.advance(500)
  menuEntry("favorite").props.onHover("true", "")
  T.eq(menuEntry("favorite").props.selected, true, "a real pointer move takes it again")
end)

T.test("N7: rotation off shows as the switch, not as an error", function()
  local core, grid = bootBoth(3, { rotation_enabled = false })
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("rotation")
  stub.flush()
  T.eq(stub.byKey(stub.lastTree, "rot-enabled").props.checked, false)
  T.eq(#stub.find(stub.lastTree, function(n)
    return n.type == "label" and n.props.text == "rotation.off"
  end), 1, "says it is off")
  T.eq(stub.byKey(stub.lastTree, "conflict"), nil, "no error row")
end)

T.test("N8: converter sliders fill their column, dropdowns share one width, and cards stretch their rows", function()
  local core, grid = bootBoth(3, {})
  stub.commands.ffmpeg = true
  core.state.data.ui.firstRunDone = true
  core.refreshDeps()
  core.publishStatus()
  grid.onOpen(nil)
  stub.fs["/home/test/Videos/clip.mp4"] = { content = "v" }
  core.run({ verb = "convert", args = { path = "/home/test/Videos/clip.mp4" } })
  local sliders = stub.find(stub.lastTree, function(n) return n.type == "slider" and string.sub(tostring(n.props.key), 1, 5) == "conv-" end)
  T.ok(#sliders >= 3)
  for _, sl in ipairs(sliders) do
    T.eq(sl.props.flexGrow, 1, sl.props.key .. " fills the controls column")
  end
  local selects = stub.find(stub.lastTree, function(n) return n.type == "select" and string.sub(tostring(n.props.key), 1, 5) == "conv-" end)
  for _, se in ipairs(selects) do
    T.eq(se.props.width, selects[1].props.width, "one dropdown width")
  end
  local cardNode = stub.find(stub.lastTree, function(n) return n.type == "column" and n.props.width == 760 end)[1]
  T.eq(cardNode.props.align, "stretch")
end)

-- Every image node in a rendered tree must point at a file that exists and is not empty:
-- Noctalia remembers a failed path for the life of the shell (report 8, P1).
local function missingImages(tree)
  local bad = {}
  for _, n in ipairs(stub.find(tree, function(x) return x.type == "image" end)) do
    local f = stub.fs[n.props.path]
    if f == nil or (f.content or "") == "" then
      table.insert(bad, tostring(n.props.path))
    end
  end
  return bad
end

T.test("P1: after a cache Clear and an output change, no rendered image points at a missing file", function()
  local core, grid, coreEnv = bootBoth(3, { min_resolution = "", ratios = "" })
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  stub.onHttp = function()
    return { ok = true, status = 200, body = T.fixture("wallhaven/search_toplist.json") }
  end
  local function tick(n)
    for _ = 1, n do
      stub.flush()
      stub.advance(250)
      coreEnv.update()
      grid.update()
    end
  end
  grid.onOpen("wallhaven")
  tick(12)
  T.ok(#stub.find(stub.lastTree, function(x) return x.type == "image" end) > 0, "thumbnails shown")
  T.eq(missingImages(stub.lastTree), {})
  -- Clear: the files go, the cards that showed them stay in the panel's memory.
  local cacheRoot = core.cacheDir()
  for path in pairs(stub.fs) do
    if string.sub(path, 1, #cacheRoot) == cacheRoot then
      stub.fs[path] = nil
    end
  end
  core.run({ verb = "clear-cache", args = { category = "wallhaven" } })
  grid.update()
  T.eq(missingImages(stub.lastTree), {}, "right after the Clear")
  -- A monitor is added: every surface is rebuilt and the grid renders again.
  table.insert(stub.outputsList, { name = "WSTEST", description = "", width = 1920, height = 1080, x = 4480, y = 0, scale = 2, focused = false })
  coreEnv.onOutputsChanged()
  grid.update()
  T.eq(missingImages(stub.lastTree), {}, "after the output change")
  grid.onOpen("local")
  tick(4)
  T.eq(missingImages(stub.lastTree), {}, "on Local")
  grid.onOpen("wallhaven")
  tick(12)
  T.eq(missingImages(stub.lastTree), {}, "once thumbnails download again")
  T.ok(#stub.find(stub.lastTree, function(x) return x.type == "image" end) > 0, "and they show again")
end)

T.test("P1: a closed grid leaves no image paths in the tree Noctalia keeps", function()
  local core, grid = bootBoth(5, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  stub.flush()
  T.ok(#stub.find(stub.lastTree, function(n) return n.type == "image" end) > 0, "images while open")
  grid.onClose()
  T.eq(#stub.find(stub.lastTree, function(n) return n.type == "image" end), 0, "none after close")
end)

T.test("Q1: the converter's Convert button starts a job through the core", function()
  local core, grid = bootBoth(3, {})
  stub.commands.ffmpeg = true
  stub.commands.ffprobe = true
  core.state.data.ui.firstRunDone = true
  core.refreshDeps()
  core.publishStatus()
  grid.onOpen(nil)
  stub.fs["/home/test/Videos/clip.mp4"] = { content = "v" }
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "ffprobe" then
      return { exitCode = 0, stdout = '{"streams":[{"width":1280,"height":720,"r_frame_rate":"30/1"}],"format":{"duration":"3.0"}}', stderr = "" }
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  core.run({ verb = "convert", args = { path = "/home/test/Videos/clip.mp4" } })
  stub.flush()
  stub.flush()
  local start = stub.find(stub.lastTree, function(n) return n.type == "button" and n.props.text == "action.start" end)[1]
  T.ok(start ~= nil and start.props.enabled ~= false, "Convert is enabled")
  -- What the host does with a command: it must survive a JSON round trip.
  local realSet = noctalia.state.set
  local sent
  noctalia.state.set = function(k, v)
    if k == "cmd" then
      sent = v
      v = noctalia.json.decode(noctalia.json.encode(v))
    end
    return realSet(k, v)
  end
  start.props.onClick()
  noctalia.state.set = realSet
  T.ok(sent ~= nil and sent.verb == "convert-start", "the command was sent")
  local jobs = 0
  for _ in pairs(core.media.runner.jobs) do
    jobs = jobs + 1
  end
  T.ok(jobs > 0, "a conversion job started")
end)

T.test("Q1: a UI command lost on the way is sent again and runs once", function()
  local core, grid, coreEnv = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  stub.flush()
  -- Drop the next command write, as a full event queue would.
  local realSet = noctalia.state.set
  local dropped = 0
  noctalia.state.set = function(k, v)
    if k == "cmd" and v.verb == "pick-item" and dropped == 0 then
      dropped = 1
      return
    end
    return realSet(k, v)
  end
  grid.onKey("p", true)
  T.eq(dropped, 1)
  T.eq(#core.state.data.picks, 0, "lost")
  stub.advance(1600)
  grid.update()
  noctalia.state.set = realSet
  T.eq(#core.state.data.picks, 1, "re-sent and run")
  stub.advance(1600)
  grid.update()
  stub.advance(1600)
  grid.update()
  T.eq(#core.state.data.picks, 1, "acknowledged: not re-sent again")
  T.ok(coreEnv ~= nil)
end)

T.test("Q1: convert <file> start converts right away with the defaults, and says so", function()
  local core, _, coreEnv = bootBoth(3, {})
  stub.commands.ffmpeg = true
  core.refreshDeps()
  stub.fs["/home/test/Videos/clip.mp4"] = { content = "v" }
  coreEnv.onIpc("convert", "/home/test/Videos/clip.mp4 start")
  local jobs = 0
  for _ in pairs(core.media.runner.jobs) do
    jobs = jobs + 1
  end
  T.ok(jobs > 0, "a job started")
  local n = stub.calls("notify")
  T.eq(n[#n].a, "notify.converting_title")
  coreEnv.onIpc("convert", "/home/test/Videos/missing.mp4 start")
  n = stub.calls("notify")
  T.eq(n[#n].a, "notify.file_not_found_title", "a missing file says so")
end)

T.test("P1: a cache Clear retires every image path before its file is deleted, open or closed", function()
  local core, grid, coreEnv = bootBoth(3, { min_resolution = "", ratios = "" })
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  stub.onHttp = function()
    return { ok = true, status = 200, body = T.fixture("wallhaven/search_toplist.json") }
  end
  local function tick(n)
    for _ = 1, n do
      stub.flush()
      stub.advance(100)
      coreEnv.update()
      grid.update()
    end
  end
  grid.onOpen("wallhaven")
  tick(12)
  local shown = {}
  for _, n in ipairs(stub.find(stub.lastTree, function(x) return x.type == "image" end)) do
    shown[n.props.path] = true
  end
  T.ok(next(shown) ~= nil, "thumbnails shown")
  -- The cache listing the Clear works from: every cached file.
  local root = core.cacheDir()
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "find" and argv[5] == "-printf" then
      local lines = {}
      for path in pairs(stub.fs) do
        if string.sub(path, 1, #root + 1) == root .. "/" then
          table.insert(lines, "1\t10\t" .. path)
        end
      end
      return { exitCode = 0, stdout = table.concat(lines, "\n") .. "\n", stderr = "" }
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  core.run({ verb = "clear-cache", args = { category = "wallhaven" } })
  stub.flush()
  tick(3)
  for _, n in ipairs(stub.find(stub.lastTree, function(x) return x.type == "image" end)) do
    T.ok(not shown[n.props.path], "a path about to be deleted is still rendered: " .. n.props.path)
  end
  tick(12)
  T.eq(missingImages(stub.lastTree), {}, "after deletion")
  -- Closed panel: its tree is emptied on the next Clear.
  grid.onClose()
  grid.onOpen("wallhaven")
  tick(12)
  grid.onClose()
  core.run({ verb = "clear-cache", args = { category = "wallhaven" } })
  stub.flush()
  T.eq(#stub.find(stub.lastTree, function(x) return x.type == "image" end), 0, "closed grid keeps no images")
end)

T.test("Q3: Clear filters empties the search field and the saved text", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("local")
  stub.flush()
  local function field()
    return stub.find(stub.lastTree, function(n) return n.type == "input" and string.sub(tostring(n.props.key), 1, 7) == "search-" end)[1]
  end
  local before = field().props.key
  field().props.onChange("zzznomatch")
  for _ = 1, 5 do
    stub.flush()
    stub.advance(100)
    core.jobs.drain()
    grid.update()
  end
  T.eq(core.state.data.ui.query.texts["local"], "zzznomatch")
  -- Only a search is set, so the empty state names it and offers Clear search.
  local clear = stub.find(stub.lastTree, function(n) return n.type == "button" and n.props.key == "b-dialogs-5" end)[1]
  T.ok(clear ~= nil, "Clear search offered")
  T.eq(clear.props.text, "empty.action.clear_search")
  clear.props.onClick()
  stub.flush()
  T.eq(field().props.value, "")
  T.ok(field().props.key ~= before, "a new field, so the old text is gone from it")
  T.eq(core.state.data.ui.query.text, "")
  T.eq(core.state.data.ui.query.texts["local"], "", "saved per-tab text cleared")
  -- Emptying the field by hand clears the saved text too.
  field().props.onChange("sea")
  stub.flush()
  field().props.onChange("")
  stub.flush()
  T.eq(core.state.data.ui.query.texts["local"], "")
end)

T.test("Q4: shift+Return applies to the focused monitor although a panel has no focused output", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("local")
  stub.flush()
  local realFocused = noctalia.focusedOutputName
  noctalia.focusedOutputName = function()
    return nil
  end
  local got = "none"
  local realApply = core.station.applyItem
  core.station.applyItem = function(ref, output, done)
    got = output
  end
  local focused
  for _, o in ipairs(core.outputsList()) do
    if o.focused then
      focused = o.name
    end
  end
  T.ok(focused ~= nil, "the stub has a focused monitor")
  for _ = 1, 5 do
    stub.flush()
    stub.advance(100)
    core.jobs.drain()
    grid.update()
  end
  grid.onKey("shift+Return", true)
  stub.flush()
  noctalia.focusedOutputName = realFocused
  core.station.applyItem = realApply
  T.eq(got, focused)
end)

T.test("Q5: a query that fails answers with an error state and a Retry, not endless Loading", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  local realBuild = core.views.build
  core.views.build = function()
    error("boom")
  end
  grid.onOpen("local")
  for _ = 1, 5 do
    stub.flush()
    stub.advance(100)
    core.jobs.drain()
    grid.update()
  end
  core.views.build = realBuild
  local loading = stub.find(stub.lastTree, function(n) return n.type == "label" and n.props.text == "empty.loading" end)
  T.eq(#loading, 0, "not stuck on Loading")
  T.ok(#stub.find(stub.lastTree, function(n) return n.type == "button" and n.props.text == "action.retry" end) > 0, "Retry offered")
end)

T.test("Q9: Save this search and the converter open over the dimmed screen they came from", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("local")
  for _ = 1, 3 do
    stub.flush()
    core.jobs.drain()
    grid.update()
  end
  local open = stub.find(stub.lastTree, function(n) return n.type == "button" and n.props.key == "open-converter" end)[1]
  T.ok(open ~= nil, "converter button")
  open.props.onClick()
  stub.flush()
  local overlay = stub.find(stub.lastTree, function(n) return n.props and n.props.key == "overlay" end)[1]
  T.ok(overlay ~= nil, "the dialog is on the scrim")
  T.eq(overlay.props.fill, "scrim/0.55")
  T.ok(#stub.find(stub.lastTree, function(n) return n.type == "image" end) > 0, "the grid stays visible behind it")
end)

T.test("R1: Return in the converter's path field reads the file", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("local")
  for _ = 1, 3 do
    stub.flush()
    core.jobs.drain()
    grid.update()
  end
  local sent = {}
  local realSet = noctalia.state.set
  noctalia.state.set = function(k, v)
    if k == "cmd" then
      table.insert(sent, v)
    end
    return realSet(k, v)
  end
  stub.find(stub.lastTree, function(n) return n.type == "button" and n.props.key == "open-converter" end)[1].props.onClick()
  stub.flush()
  local field = stub.find(stub.lastTree, function(n) return n.type == "input" and string.sub(tostring(n.props.key), 1, 10) == "conv-path-" end)[1]
  T.ok(field ~= nil, "path field")
  field.props.onChange("/home/test/Videos/clip.mp4")
  grid.onKey("Return", true)
  local probe
  for _, c in ipairs(sent) do
    if c.verb == "convert-probe" then
      probe = c
    end
  end
  T.ok(probe ~= nil, "Return read the file")
  T.eq(probe.args.path, "/home/test/Videos/clip.mp4")
  noctalia.state.set = realSet
end)

T.test("R5: the Compositor row's value lines up with the tool rows above it", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("status")
  for _ = 1, 3 do
    stub.flush()
    grid.update()
  end
  -- The x where a row's value starts: widths of the fixed columns before it, plus gaps.
  local function valueX(row)
    local x = 0
    for _, ch in ipairs(row.children) do
      if ch.props.flexGrow == 1 then
        return x
      end
      x = x + (ch.props.width or ch.props.size or 0) + (row.props.gap or 0)
    end
  end
  local ffmpegRow, compRow
  for _, r in ipairs(stub.find(stub.lastTree, function(n) return n.type == "row" end)) do
    for _, l in ipairs(stub.find(r, function(n) return n.type == "label" end)) do
      if l.props.text == "ffmpeg" and #r.children == 3 then
        ffmpegRow = r
      elseif l.props.text == "status.compositor" then
        compRow = r
      end
    end
  end
  T.ok(ffmpegRow and compRow, "both rows found")
  T.eq(valueX(compRow), valueX(ffmpegRow))
end)

T.test("S7: the self-test summary keeps each count with its word, and a fresh run says just now", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.selftestReport = { checks = { { name = "a", ok = true }, { name = "b", warn = true } }, summary = "1 passed, 1 warning, 0 failed", at = noctalia.nowMs() }
  core.publishStatus()
  grid.onOpen("status")
  stub.flush()
  local labels = {}
  for _, n in ipairs(stub.find(stub.lastTree, function(n) return n.type == "label" end)) do
    labels[n.props.text] = true
  end
  T.ok(labels["1\u{00A0}passed, 1\u{00A0}warning, 0\u{00A0}failed"], "no-break spaces")
  T.ok(labels["status.selftest_just_now"], "just now")
end)

T.test("S8: every Cache row has its value in one column", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("status")
  stub.flush()
  noctalia.state.set("cache_usage", { total = 1000, totals = { thumbs = 10, wallhaven = 20, retired = 30, other = 40 } })
  stub.flush()
  grid.update()
  stub.flush()
  local widths = {}
  for _, col in ipairs(stub.find(stub.lastTree, function(n)
    return n.type == "column" and n.props.width ~= nil and n.children and n.children[1] and n.children[1].type == "label"
      and type(n.children[1].props.text) == "string"
      and (string.sub(n.children[1].props.text, 1, 6) == "cache." or n.children[1].props.text == "status.cache_total")
  end)) do
    widths[col.children[1].props.text] = col.props.width
  end
  T.ok(widths["cache.retired"] ~= nil and widths["cache.other"] ~= nil and widths["status.cache_total"] ~= nil, "rows shown")
  for k, w in pairs(widths) do
    T.eq(w, widths["cache.thumbs"], k)
  end
end)

T.test("S9: a source with one item says 1 item", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  table.insert(core.state.data.picks, { id = "/w/one.jpg", kind = "local", path = "/w/one.jpg" })
  core.publishStatus()
  grid.onOpen("rotation")
  for _ = 1, 5 do
    stub.flush()
    stub.advance(100)
    grid.update()
  end
  local found = stub.find(stub.lastTree, function(n)
    return n.type == "label" and type(n.props.text) == "string" and string.find(n.props.text, "rotation.items#1", 1, true) == 1
  end)
  T.ok(#found > 0, "the Picks row counts through Noctalia's plural lookup")
end)

T.test("S10: the body keeps one height with or without a menu or dialog, so the footer stays put", function()
  local core, grid = bootBoth(5, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  stub.flush()
  local function heights()
    local root = stub.lastTree
    local body = stub.byKey(root, "body")
    return { body and body.props.height, root.children[1].props.height }
  end
  local plain = heights()
  T.ok(plain[1] ~= nil and plain[2] ~= nil, "fixed body and header heights")
  grid.onKey("period", true)
  T.ok(stub.byKey(stub.lastTree, "overlay") ~= nil, "menu open")
  T.eq(heights(), plain, "the menu keeps them")
  grid.onKey("Escape", true)
  grid.onOpen("status")
  stub.flush()
  T.eq(heights(), plain, "another screen keeps them")
end)

T.test("S12: x takes the card off the grid before the core answers", function()
  local core, grid = bootBoth(5, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  for _ = 1, 3 do
    stub.flush()
    stub.advance(100)
    grid.update()
  end
  local before = stub.lastTree
  grid.onKey("x", true)
  -- No flush: the core has not answered yet.
  T.ok(stub.lastTree ~= before, "re-rendered at once")
  local labels = {}
  for _, n in ipairs(stub.find(stub.lastTree, function(n) return n.type == "label" end)) do
    labels[tostring(n.props.text)] = true
  end
  T.ok(not labels["img001.jpg"], "the hidden card's name is gone")
  T.ok(labels["img002.jpg"], "the next card is shown")
end)

T.test("S14: a local picture shows the same details in Local and Picks", function()
  local core, _, coreEnv = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  local path = LIB .. "/img001.jpg"
  local item = core.library.get(path)
  item.size, item.tags = 123456, { "sea" }
  table.insert(core.state.data.picks, { id = path, kind = "local", path = path })
  local function cardIn(tab)
    core.views.query({ tab = tab, offset = 0, limit = 10, reqId = 1 }, "probe")
    for _ = 1, 5 do
      stub.flush()
      coreEnv.update()
      stub.advance(100)
    end
    for _, c in ipairs((stub.state["result:probe"] or {}).items or {}) do
      if c.id == path then
        return c
      end
    end
    return nil
  end
  local a, b = cardIn("local"), cardIn("picks")
  T.ok(a ~= nil and b ~= nil, "found in both")
  T.eq({ b.size, b.width, b.tags }, { a.size, a.width, a.tags })
end)

T.test("S13: on a hidden picture Show again is the first action", function()
  local preview = T.plugin("lib/ui/preview.luau")
  local model = { feature = function() return { ok = true } end }
  local list = preview.actionList(model, { id = "/w/a.jpg", kind = "local", path = "/w/a.jpg", never = true })
  T.eq(list[1].id, "unhide")
  T.eq(list[1].primary, true)
  for i = 2, #list do
    T.ok(not list[i].primary, "one primary action")
  end
  T.eq(preview.actionList(model, { id = "/w/b.jpg", kind = "local", path = "/w/b.jpg" })[1].id, "apply")
end)

T.test("S15: Save this search keeps the whole header, dimmed", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  stub.flush()
  local function header()
    return stub.find(stub.lastTree, function(n)
      return n.type == "row" and stub.byKey(n, "tab-rotation") ~= nil and stub.byKey(n, "tab-local") ~= nil
    end)[1]
  end
  local function hasSearch()
    return #stub.find(header(), function(n)
      return n.type == "input" and string.sub(tostring(n.props.key), 1, 7) == "search-"
    end) == 1
  end
  grid.onKey("Tab", true)
  stub.flush()
  T.ok(header() ~= nil, "header found")
  T.ok(hasSearch(), "search field in the header")
  T.ok((header().props.opacity or 1) == 1, "not dimmed")
  stub.byKey(stub.lastTree, "save-search").props.onClick()
  T.ok(hasSearch(), "the search field stays")
  T.eq(header().props.opacity, 0.45, "dimmed")
end)

T.test("S16: a downloaded Wallhaven picture says Saved and shows its copy", function()
  local folder = "/home/test/Pictures/Wallhaven"
  local core, grid, coreEnv = bootBoth(3, { min_resolution = "", ratios = "", save_folder = folder })
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  stub.onHttp = function()
    return { ok = true, status = 200, body = T.fixture("wallhaven/search_toplist.json") }
  end
  grid.onOpen("wallhaven")
  local function tick(n)
    for _ = 1, n or 1 do
      stub.flush()
      stub.advance(50)
      coreEnv.update()
      grid.update()
    end
  end
  tick(60)
  local r = stub.state["result:grid"]
  local first = r.items[1]
  T.ok(first ~= nil and first.savedPath == nil, "not saved yet")
  local preview = T.plugin("lib/ui/preview.luau")
  local model = { feature = function() return { ok = true } end }
  local function ids(c)
    local out = {}
    for _, a in ipairs(preview.actionList(model, c)) do
      out[a.id] = true
    end
    return out
  end
  T.ok(ids(first).keep, "Download offered")
  stub.fs[folder .. "/wallhaven-" .. first.whId .. "." .. first.ext] = { content = "jpg" }
  core.views.republishAll()
  tick(20)
  r = stub.state["result:grid"]
  T.eq(r.items[1].savedPath, folder .. "/wallhaven-" .. first.whId .. "." .. first.ext)
  local a = ids(r.items[1])
  T.ok(a["show-saved"] and not a.keep, "Saved • Show in folder instead of Download")
end)

T.test("S17: a color filter with colors still unread says how many are known", function()
  local core, _, coreEnv = bootBoth(4, {})
  core.state.data.ui.firstRunDone = true
  core.library.items[1].color = "#204080"
  core.library.listVersion = core.library.listVersion + 1
  core.views.query({ tab = "local", offset = 0, limit = 10, reqId = 7, hue = 1 }, "probe")
  for _ = 1, 5 do
    stub.flush()
    coreEnv.update()
    stub.advance(100)
  end
  local r = stub.state["result:probe"]
  T.eq(r.total, 0)
  T.eq({ r.empty, r.colorsKnown, r.colorsTotal }, { "colors_pending", 1, 4 })
  local util = T.plugin("lib/util.luau")
  T.eq({ util.formatCount(3422), util.formatCount(128), util.formatCount(1234567) }, { "3,422", "128", "1,234,567" })
end)

T.test("S17: the color pass reads every picture's color", function()
  local core, _, coreEnv = bootBoth(5, {})
  stub.commands.ffmpeg = true
  core.refreshDeps()
  local runs = {}
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "sh" and string.find(argv[2], "scripts/colors.sh", 1, true) then
      local list = stub.fs[argv[3]] and stub.fs[argv[3]].content or ""
      table.insert(runs, list)
      local out = {}
      for path in string.gmatch(list, "[^\n]+") do
        table.insert(out, "#336699\t" .. path)
      end
      return { exitCode = 0, stdout = table.concat(out, "\n") .. "\n", stderr = "" }
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  for _ = 1, 10 do
    stub.flush()
    coreEnv.update()
    stub.advance(100)
  end
  -- The boot pass ran before colors.sh answered here: start over.
  T.eq(core.library.coloring, 0, "the boot pass finished")
  for _, it in ipairs(core.library.items) do
    it.color = nil
  end
  core.library.colorTried = {}
  core.library.colorCursor = 1
  core.library.startColors()
  for _ = 1, 10 do
    stub.flush()
    coreEnv.update()
    stub.advance(100)
  end
  T.ok(#runs >= 1, "colors.sh ran")
  for _, it in ipairs(core.library.items) do
    T.eq(it.color, "#336699", it.path)
  end
end)

T.test("S18: with a different picture per monitor the tooltip names each monitor", function()
  local core = bootBoth(5, { rotation_enabled = true, scope = "per-monitor" })
  core.state.data.current["DP-6"] = { id = LIB .. "/img001.jpg", kind = "local", path = LIB .. "/img001.jpg" }
  core.state.data.current["DP-5"] = { id = LIB .. "/img002.jpg", kind = "local", path = LIB .. "/img002.jpg" }
  core.publishStatus()
  stub.flush()
  T.entry("widget.luau", stub.entryGlobals("widget"))
  local rows = {}
  for _, r in ipairs(stub.barTooltip) do
    rows[r[2]] = r[1]
  end
  T.ok(rows["img001.jpg"] ~= nil and rows["img001.jpg"] ~= "widget.current", "img001 named by its monitor: " .. tostring(rows["img001.jpg"]))
  T.ok(rows["img002.jpg"] ~= nil and rows["img002.jpg"] ~= rows["img001.jpg"], "img002 on the other monitor")
end)

T.test("S19: a preset changed while paused shows on the tile, then Paused again", function()
  local core, _, coreEnv = bootBoth(3, { rotation_enabled = true })
  local tile = T.entry("tile.luau", stub.entryGlobals("shortcut"))
  coreEnv.onIpc("pause", "")
  coreEnv.update()
  T.eq(stub.tileLabel, "status.paused")
  tile.onRightClick()
  coreEnv.update()
  stub.flush()
  T.eq(stub.tileLabel, "preset." .. core.state.data.rotation.preset, "the new preset shows")
  stub.advance(3100)
  tile.update()
  T.eq(stub.tileLabel, "status.paused", "then Paused again")
end)

T.test("S22: a finished conversion offers Show in folder and Apply", function()
  local core, grid = bootBoth(3, {})
  stub.commands.ffmpeg = true
  core.state.data.ui.firstRunDone = true
  core.refreshDeps()
  core.publishStatus()
  grid.onOpen(nil)
  stub.fs["/home/test/Videos/clip.mp4"] = { content = "v" }
  core.run({ verb = "convert", args = { path = "/home/test/Videos/clip.mp4" } })
  local out = "/home/test/Pictures/Wallpapers/GIFs/clip.gif"
  stub.fs[out] = { content = "gif" }
  noctalia.state.set("convert_jobs", { { id = "j1", kind = "convert", label = "clip.gif", state = "done", progress = 1, output = out } })
  stub.flush()
  grid.update()
  T.ok(stub.byKey(stub.lastTree, "job-show-j1") ~= nil, "Show in folder")
  local apply = stub.byKey(stub.lastTree, "job-apply-j1")
  T.ok(apply ~= nil, "Apply")
  stub.fs[out] = { content = "gif" }
  apply.props.onClick()
  stub.flush()
  local sent = stub.state.cmd
  T.eq({ sent.verb, sent.args.card.path }, { "apply-item", out })
end)

T.test("S23: the card tooltip is short enough to show whole", function()
  local f = io.open(T.PLUGIN .. "/translations/en.json", "rb")
  local en = noctalia.json.decode(f:read("a"))
  f:close()
  local rest = string.gsub(en.card.tooltip, "{name}", "")
  local chars = utf8.len(rest)
  T.ok(chars <= 40, "tooltip without the name: " .. chars .. " characters")
end)

T.test("T2: no slider inside the Rotation screen's scroll area; weights step with minus and plus", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("rotation")
  stub.flush()
  local scroll = stub.byKey(stub.lastTree, "rotation-scroll")
  T.eq(#stub.find(scroll, function(n) return n.type == "slider" end), 0, "the wheel always scrolls the page")
  local src = core.state.data.rotation.sources[1]
  local w = src.weight or 50
  stub.byKey(stub.lastTree, "w-up-" .. src.id).props.onClick()
  stub.flush()
  T.eq(src.weight, w + 5)
  local rv = T.plugin("lib/ui/rotation_view.luau")
  T.eq({ rv.stepWeight(50, 1), rv.stepWeight(50, -1), rv.stepWeight(1, 1), rv.stepWeight(5, -1), rv.stepWeight(100, 1), rv.stepWeight(47, 1), rv.stepWeight(47, -1) },
    { 55, 45, 5, 1, 100, 50, 45 })
end)

T.test("T3: Convert waits for a readable video, old jobs stay with their video, each job has its actions", function()
  local core, grid = bootBoth(3, {})
  stub.commands.ffmpeg = true
  core.state.data.ui.firstRunDone = true
  core.refreshDeps()
  core.publishStatus()
  grid.onOpen(nil)
  local clip = "/home/test/Videos/clip.mp4"
  stub.fs[clip] = { content = "v" }
  core.run({ verb = "convert", args = { path = clip } })
  local function convertButton()
    return stub.byKey(stub.lastTree, "b-media_view-4")
  end
  local function refresh()
    stub.flush()
    grid.update()
  end
  refresh()
  noctalia.state.set("convert_probe", { path = clip, error = "missing" })
  grid.update()
  T.ok(string.find(table.concat((function()
    local out = {}
    for _, n in ipairs(stub.find(stub.lastTree, function(x) return x.type == "label" end)) do
      table.insert(out, tostring(n.props.text))
    end
    return out
  end)(), "|"), "convert.file_missing", 1, true) ~= nil, "a missing file says so")
  noctalia.state.set("convert_probe", { path = clip, error = "unreadable" })
  refresh()
  T.eq(convertButton().props.opacity, 0.45, "not for a file that could not be read")
  T.eq(convertButton().props.tooltip, "convert.need_read")
  local sent = stub.state.cmd
  convertButton().props.onClick()
  T.ok(stub.state.cmd == sent, "F2: a click does not convert, it says why")
  local cn = stub.calls("notify")
  T.eq(cn[#cn].b, "convert.need_read")
  noctalia.state.set("convert_probe", { path = clip, info = { width = 1280, height = 720, fps = 24, duration = 3 } })
  local out = "/home/test/Pictures/Wallpapers/GIFs/clip.gif"
  stub.fs[out] = { content = "gif" }
  noctalia.state.set("convert_jobs", { { id = "j1", kind = "convert", label = "clip.gif", state = "done", progress = 1, output = out, input = clip } })
  refresh()
  T.ok((convertButton().props.opacity or 1) == 1, "enabled once read")
  -- G3: each finished job has its own actions on its own row, no extra row below it.
  local row = stub.byKey(stub.lastTree, "job-j1")
  T.ok(row ~= nil and stub.byKey(row, "job-apply-j1") ~= nil and stub.byKey(row, "job-show-j1") ~= nil, "Show in folder and Apply on the job's row")
  T.eq(stub.byKey(row, "job-apply-j1").props.tooltip, "convert.apply_file{name=clip.gif}", "naming the file")
  -- Another video in the field: the finished row of clip.mp4 goes.
  local other = "/home/test/Videos/other.mp4"
  stub.fs[other] = { content = "v" }
  core.run({ verb = "convert", args = { path = other } })
  refresh()
  T.eq(stub.byKey(stub.lastTree, "job-j1"), nil, "the old finished job is not shown under a new path")
  T.eq(stub.byKey(stub.lastTree, "job-apply-j1"), nil)
end)

T.test("U3: convert right after close still opens the converter", function()
  local core, grid = bootBoth(3, {})
  stub.commands.ffmpeg = true
  core.state.data.ui.firstRunDone = true
  core.refreshDeps()
  core.publishStatus()
  grid.onOpen(nil)
  stub.flush()
  -- The request reaches the panel while it is still closing.
  core.run({ verb = "convert", args = { path = "/home/test/Videos/clip.mp4" } })
  stub.flush()
  grid.onClose()
  stub.advance(100)
  grid.onOpen(nil)
  stub.flush()
  T.ok(stub.byKey(stub.lastTree, "conv-len") ~= nil, "the converter shows on the next open")
  -- Closed after being seen: not brought back.
  stub.advance(3000)
  grid.onClose()
  grid.onOpen(nil)
  stub.flush()
  T.eq(stub.byKey(stub.lastTree, "conv-len"), nil, "a seen converter does not come back")
end)

T.test("U4: Favorites lists its few items at once in a large library", function()
  local core, _, coreEnv = bootBoth(600, {})
  core.jobs.sliceSteps = 300
  core.jobs.deferWithinMs = 6
  local path = LIB .. "/img001.jpg"
  core.state.data.favorites[path] = true
  core.views.query({ tab = "favorites", offset = 0, limit = 20, reqId = 3 }, "probe")
  stub.flush()
  coreEnv.update()
  stub.flush()
  local r = stub.state["result:probe"]
  T.ok(r ~= nil and r.total == 1 and not r.loading, "listed in the first tick: " .. tostring(r and r.total))
end)

T.test("V1: a disabled menu entry gives a short reason with one space", function()
  local preview = T.plugin("lib/ui/preview.luau")
  local model = { feature = function() return { ok = true } end, outputs = function() return {} end }
  local items = preview.menuItems(model, { id = "/w/a.gif", kind = "local", path = "/w/a.gif", gif = true, name = "a.gif" })
  local crop
  for _, it in ipairs(items) do
    if it.id == "crop" then
      crop = it
    end
  end
  T.eq(crop.label, "action.crop (reason_short.crop_gif)")
  T.eq(crop.enabled, false)
end)

T.test("W3: an empty Favorites tab says so at once, without Loading first", function()
  local core = bootBoth(600, {})
  core.jobs.sliceSteps = 300
  core.jobs.deferWithinMs = 6
  core.jobs.drain()
  core.views.query({ tab = "favorites", offset = 0, limit = 20, reqId = 9 }, "probe")
  local r = stub.state["result:probe"]
  T.ok(r ~= nil, "answered in the same call")
  T.eq({ r.total, r.empty, r.loading == true }, { 0, "no_favorites", false })
end)

T.test("W4: a just-saved search says Fetching until its first results arrive", function()
  local core, grid, coreEnv = bootBoth(3, { min_resolution = "", ratios = "" })
  core.state.data.ui.firstRunDone = true
  local held = {}
  local realHttp = noctalia.http
  noctalia.http = function(req, cb)
    table.insert(held, function()
      cb({ ok = true, status = 200, body = T.fixture("wallhaven/search_toplist.json") })
    end)
    return true
  end
  core.run({ verb = "save-search", args = { query = "mountain", wh = {} } })
  core.publishStatus()
  grid.onOpen("rotation")
  stub.flush()
  local function labelWith(text)
    return #stub.find(stub.lastTree, function(n)
      return n.type == "label" and type(n.props.text) == "string" and string.find(n.props.text, text, 1, true) == 1
    end) > 0
  end
  T.ok(labelWith("rotation.fetching"), "Fetching… while the first page loads")
  T.ok(#held > 0, "the first fetch started at once")
  noctalia.http = realHttp
  for _, f in ipairs(held) do
    f()
  end
  for _ = 1, 10 do
    stub.flush()
    stub.advance(200)
    coreEnv.update()
    grid.update()
  end
  T.ok(not labelWith("rotation.fetching"), "then the count")
  T.ok(labelWith("rotation.items#"), "items counted")
end)

T.test("X1: saving a search keeps every row's count and the new row says Fetching", function()
  local core, grid, coreEnv = bootBoth(600, { min_resolution = "", ratios = "" })
  core.jobs.drain()
  core.state.data.ui.firstRunDone = true
  local before = core.station.candidateCounts()
  local folderId
  for id in pairs(before) do
    if string.sub(id, 1, 7) == "folder:" then
      folderId = id
    end
  end
  T.ok(folderId ~= nil, "a folder is counted")
  -- A build finishes with nobody asking for counts (a never-list change), then the save
  -- starts another one.
  core.state.data.never["/nowhere.jpg"] = true
  core.station.candidates()
  core.jobs.drain()
  core.station.candidates()
  local realHttp = noctalia.http
  noctalia.http = function()
    return true
  end
  core.jobs.sliceSteps = 50
  core.jobs.deferWithinMs = 1000000
  core.run({ verb = "save-search", args = { query = "lake", wh = {} } })
  T.ok(core.station.candidates() == nil, "the lists are being rebuilt")
  local during = core.station.candidateCounts()
  T.eq(during[folderId], before[folderId], "the folder keeps its count while the lists are rebuilt")
  core.jobs.sliceSteps = math.huge
  core.jobs.deferWithinMs = -1
  core.publishStatus()
  grid.onOpen("rotation")
  stub.flush()
  T.ok(#stub.find(stub.lastTree, function(n)
    return n.type == "label" and n.props.text == "rotation.fetching"
  end) == 1, "the new search reads Fetching")
  noctalia.http = realHttp
  local _ = coreEnv
end)

T.test("X2: c on a GIF says GIFs can't be cropped", function()
  local core, grid, coreEnv = bootBoth(1, {})
  stub.commands.python3 = true
  core.refreshDeps()
  core.state.data.ui.firstRunDone = true
  local gif = LIB .. "/anim.gif"
  stub.fs[gif] = { content = "g" }
  table.insert(core.library.items, 1, { path = gif, gif = true, width = 640, height = 360, mtime = 0, size = 10 })
  core.library.byPath[gif] = core.library.items[1]
  core.library.listVersion = core.library.listVersion + 1
  core.library.itemsVersion = (core.library.itemsVersion or 0) + 1
  core.publishStatus()
  grid.onOpen(nil)
  for _ = 1, 4 do
    stub.flush()
    stub.advance(100)
    coreEnv.update()
    grid.update()
  end
  local before = #stub.calls("notify")
  grid.onKey("Home", true)
  grid.onKey("c", true)
  -- No flush: said by the grid itself, before any round trip to the core.
  local n = stub.calls("notify")
  T.ok(#n > before, "a notification at once")
  T.eq({ n[#n].a, n[#n].b }, { "action.crop", "reason_short.gifs_cant_crop" })
end)

T.test("Y1: every Status card puts its values at the same x", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.state.data.never[LIB .. "/img001.jpg"] = true
  core.selftestReport = { checks = { { name = "a", ok = true } }, summary = "1 passed, 0 warnings, 0 failed", at = noctalia.nowMs() }
  core.publishStatus()
  grid.onOpen("status")
  stub.flush()
  noctalia.state.set("cache_usage", { total = 1000, totals = { thumbs = 10, wallhaven = 20, retired = 30, other = 40 } })
  stub.flush()
  grid.update()
  stub.flush()
  local sv = T.plugin("lib/ui/status_view.luau")
  local want = sv.KEY_W + sv.GAP
  local xs, rows = {}, 0
  for _, row in ipairs(stub.find(stub.lastTree, function(n) return n.type == "row" end)) do
    -- A key row: fixed-width columns (icon slot, key cell) and then the value.
    local x, sawKey = 0, false
    for _, ch in ipairs(row.children or {}) do
      if ch.type == "column" and ch.props.width ~= nil and (ch.children[1] == nil or ch.children[1].type ~= "button") then
        x = x + ch.props.width + (row.props.gap or 0)
        if ch.children[1] and ch.children[1].type == "label" then
          sawKey = true
          break
        end
      else
        break
      end
    end
    if sawKey then
      rows = rows + 1
      xs[x] = (xs[x] or 0) + 1
    end
  end
  T.ok(rows >= 12, "key rows found: " .. rows)
  for x, n in pairs(xs) do
    T.eq(x, want, n .. " rows put their value at x=" .. x)
  end
end)

T.test("sweep: Up next state labels sit in one fixed column", function()
  local core, grid, coreEnv = bootBoth(6, { rotation_enabled = true, prefetch_count = 3 })
  core.state.data.ui.firstRunDone = true
  for _ = 1, 6 do
    stub.flush()
    stub.advance(200)
    coreEnv.update()
  end
  core.publishStatus()
  grid.onOpen("rotation")
  stub.flush()
  local widths = {}
  for _, row in ipairs(stub.find(stub.lastTree, function(n) return n.type == "row" and string.sub(tostring(n.props.key), 1, 2) == "q-" end)) do
    local state = row.children[2]
    table.insert(widths, state and state.type == "column" and state.props.width or "label")
  end
  T.ok(#widths >= 2, "queue rows: " .. #widths)
  for _, w in ipairs(widths) do
    T.eq(w, 110)
  end
end)

T.test("sweep: a converter job row's progress starts where the form's controls do", function()
  local core, grid = bootBoth(3, {})
  stub.commands.ffmpeg = true
  core.state.data.ui.firstRunDone = true
  core.refreshDeps()
  core.publishStatus()
  grid.onOpen(nil)
  local clip = "/home/test/Videos/clip.mp4"
  stub.fs[clip] = { content = "v" }
  core.run({ verb = "convert", args = { path = clip } })
  noctalia.state.set("convert_jobs", { { id = "j1", kind = "convert", label = "clip.gif", state = "running", progress = 0.5, input = clip } })
  stub.flush()
  grid.update()
  local media = T.plugin("lib/ui/media_view.luau")
  local row = stub.byKey(stub.lastTree, "job-j1")
  T.eq({ row.children[1].props.width, row.props.gap }, { media.LABEL_COL, 12 })
end)

T.test("Z1: a picture outside the library shows its size in History and Picks like a library one", function()
  local core, _, coreEnv = bootBoth(3, {})
  local crop = "/home/test/Pictures/Wallhaven/wallhaven-abc123-crop-2560x1440.png"
  stub.fs[crop] = { content = "png", size = 345678 }
  local ref = { id = crop, kind = "local", path = crop, width = 2560, height = 1440 }
  table.insert(core.state.data.history, 1, { at = 1, items = { ["DP-6"] = ref } })
  table.insert(core.state.data.picks, ref)
  local function cardIn(tab)
    core.views.query({ tab = tab, offset = 0, limit = 10, reqId = 5 }, "probe")
    for _ = 1, 3 do
      stub.flush()
      coreEnv.update()
      stub.advance(100)
    end
    for _, c in ipairs((stub.state["result:probe"] or {}).items or {}) do
      if c.path == crop then
        return c
      end
    end
  end
  for _, tab in ipairs({ "history", "picks" }) do
    local c = cardIn(tab)
    T.ok(c ~= nil, tab .. ": listed")
    T.eq(c.size, 345678, tab .. ": size read from the file")
  end
end)

T.test("F2: the last purity chip stays clickable and says why it cannot be turned off", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen("wallhaven")
  stub.flush()
  -- Only SFW on (the default): it is the last one.
  local chip = stub.byKey(stub.lastTree, "p-sfw")
  T.ok((chip.props.opacity or 1) == 1, "G1: the on chip keeps full contrast")
  T.eq(chip.props.variant, "primary", "and its on style")
  local before = #stub.calls("notify")
  chip.props.onClick()
  local n = stub.calls("notify")
  T.ok(#n > before and n[#n].b == "filter.keep_one_purity", "a click says why")
end)

T.test("F1: a folder added on the Rotation screen says Scanning, then its count once the scan ends", function()
  local core, grid, coreEnv = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  local art = "/home/test/Art"
  stub.dirs[art] = true
  stub.fs[art .. "/one.jpg"] = { content = "img" }
  local held = nil
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[1] == "sh" and string.find(argv[2] or "", "scan.sh", 1, true) then
      held = argv[3]
      local lines = { "1000.0\t5000\t" .. art .. "/one.jpg" }
      for i = 1, 3 do
        table.insert(lines, string.format("%d.0\t1000\t%s/img%03d.jpg", i, LIB, i))
      end
      stub.fs[argv[3]] = { content = table.concat(lines, "\n") .. "\n" }
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  core.run({ verb = "source-add", args = { kind = "folder", path = art } })
  core.publishStatus()
  grid.onOpen("rotation")
  stub.flush()
  local function rowText()
    local src
    for _, s in ipairs(core.state.data.rotation.sources) do
      if s.path == art then
        src = s
      end
    end
    local row = stub.byKey(stub.lastTree, "src-" .. src.id)
    local texts = {}
    for _, n in ipairs(stub.find(row, function(n) return n.type == "label" end)) do
      table.insert(texts, tostring(n.props.text))
    end
    return table.concat(texts, " | ")
  end
  T.ok(string.find(rowText(), "rotation.scanning", 1, true) ~= nil, "Scanning… right after adding: " .. rowText())
  -- A few seconds of ticks, far less than the minute maintenance.
  for _ = 1, 20 do
    stub.flush()
    stub.advance(200)
    coreEnv.update()
    grid.update()
  end
  T.ok(held ~= nil, "the scan ran")
  T.ok(string.find(rowText(), "rotation.items#1", 1, true) ~= nil, "the count once the scan ends: " .. rowText())
end)

T.test("F1: finished candidate lists publish the status at once", function()
  local core = bootBoth(3, {})
  local marks = 0
  local real = core.markDirty
  core.markDirty = function()
    marks = marks + 1
    return real()
  end
  core.station.onCandidatesReady()
  core.markDirty = real
  T.ok(marks > 0, "the new counts are published")
end)

T.test("G3: two finished jobs each have their own Show in folder and Apply", function()
  local core, grid = bootBoth(3, {})
  stub.commands.ffmpeg = true
  core.state.data.ui.firstRunDone = true
  core.refreshDeps()
  core.publishStatus()
  grid.onOpen(nil)
  local clip = "/home/test/Videos/long.mp4"
  stub.fs[clip] = { content = "v" }
  core.run({ verb = "convert", args = { path = clip } })
  local dir = "/home/test/Pictures/Wallpapers/GIFs/"
  stub.fs[dir .. "long.gif"] = { content = "gif" }
  stub.fs[dir .. "long-2.gif"] = { content = "gif" }
  noctalia.state.set("convert_jobs", {
    { id = "a", kind = "convert", label = "long.gif", state = "done", progress = 1, output = dir .. "long.gif", input = clip },
    { id = "b", kind = "convert", label = "long-2.gif", state = "done", progress = 1, output = dir .. "long-2.gif", input = clip },
  })
  stub.flush()
  grid.update()
  for _, id in ipairs({ "a", "b" }) do
    local row = stub.byKey(stub.lastTree, "job-" .. id)
    T.ok(stub.byKey(row, "job-apply-" .. id) ~= nil, id .. ": Apply on its row")
  end
  stub.fs[dir .. "long.gif"] = { content = "gif" }
  stub.byKey(stub.lastTree, "job-apply-a").props.onClick()
  stub.flush()
  T.eq(stub.state.cmd.args.card.path, dir .. "long.gif", "the first row applies the first GIF")
end)

T.test("H1: the grid's scroll keeps its place in the tree with the menu open and after", function()
  local core, grid = bootBoth(60, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  stub.flush()
  -- The chain of (type, key) from the root down to the grid's scroll: the host keeps a
  -- node (and a scroll's offset) only while that chain stays the same.
  local function pathToScroll(node, acc)
    acc = acc or {}
    table.insert(acc, tostring(node.type) .. ":" .. tostring(node.props and node.props.key))
    if node.type == "scroll" and string.sub(tostring(node.props.key), 1, 12) == "grid-scroll-" then
      return table.concat(acc, " > ")
    end
    for i, ch in ipairs(node.children or {}) do
      local copy = { table.unpack(acc) }
      table.insert(copy, "#" .. i)
      local found = pathToScroll(ch, copy)
      if found then
        return found
      end
    end
    return nil
  end
  local plain = pathToScroll(stub.lastTree)
  T.ok(plain ~= nil, "grid scroll found")
  grid.onKey("period", true)
  T.ok(stub.byKey(stub.lastTree, "overlay") ~= nil, "menu open")
  T.eq(pathToScroll(stub.lastTree), plain, "same place with the menu open")
  grid.onKey("period", true)
  T.eq(pathToScroll(stub.lastTree), plain, "and after it closes")
end)

T.test("H2: a new folder has no count, not 0 items, while the lists are rebuilt after its scan", function()
  local core = bootBoth(600, {})
  core.jobs.drain()
  local art = { id = "folder:art", kind = "folder", path = "/home/test/Art", recursive = true, enabled = true, weight = 50 }
  table.insert(core.state.data.rotation.sources, art)
  core.station.candidates()
  core.jobs.drain()
  local before = core.station.candidateCounts()
  T.eq(before[art.id], 0, "empty before its scan")
  local libId
  for id, n in pairs(before) do
    if id ~= art.id and n > 0 then
      libId = id
    end
  end
  -- The scan ends: the library changes and the lists are rebuilt over several ticks.
  core.library.listVersion = core.library.listVersion + 1
  core.jobs.sliceSteps = 50
  core.jobs.deferWithinMs = 1000000
  local during = core.station.candidateCounts()
  core.jobs.sliceSteps = math.huge
  core.jobs.deferWithinMs = -1
  T.eq(during[art.id], nil, "not known yet, so the row keeps Scanning…")
  T.eq(during[libId], before[libId], "other rows keep their counts")
end)

T.test("converter job rows: running ones, then the newest finished, two at most", function()
  local media = T.plugin("lib/ui/media_view.luau")
  local function job(id, state, input, out)
    return { id = id, kind = "convert", state = state, input = input or "/v/a.mp4", output = out or ("/g/" .. id .. ".gif") }
  end
  local gone = { ["/g/2.gif"] = true }
  local exists = function(p) return not gone[p] end
  local jobs = { job("1", "done"), job("2", "done"), job("3", "done"), job("4", "done"), job("5", "done"), job("6", "running") }
  local shown, older = media.visibleJobs(jobs, "/v/a.mp4", exists)
  local ids = {}
  for _, j in ipairs(shown) do
    table.insert(ids, j.id)
  end
  T.eq(ids, { "6", "5" }, "the running job first, then the newest finished")
  T.eq(older, 3, "1, 3 and 4 are left out; 2 is gone from disk")
  local other = media.visibleJobs({ job("7", "done", "/v/b.mp4"), job("8", "running", "/v/b.mp4") }, "/v/a.mp4", exists)
  T.eq(#other, 1, "another video's running job stays, its finished one does not")
  T.eq(other[1].id, "8")
end)

T.test("the converter keeps its length when the slider echoes a short clip's cap", function()
  local core, grid = bootBoth(3, {})
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  grid.onOpen(nil)
  local clip = "/home/test/Videos/short.mp4"
  stub.fs[clip] = { content = "v" }
  core.run({ verb = "convert", args = { path = clip } })
  stub.flush()
  grid.update()
  noctalia.state.set("convert_probe", { path = clip, info = { width = 1280, height = 720, fps = 30, duration = 3 } })
  grid.update()
  local slider = stub.byKey(stub.lastTree, "conv-len")
  T.eq(slider.props.value, 3, "capped at the clip's end")
  slider.props.onChange(3)
  noctalia.state.set("convert_probe", { path = clip, info = { width = 1280, height = 720, fps = 30, duration = 12 } })
  grid.update()
  T.eq(stub.byKey(stub.lastTree, "conv-len").props.value, 6, "a longer clip gets the default again")
  stub.byKey(stub.lastTree, "conv-len").props.onChange(9)
  grid.update()
  T.eq(stub.byKey(stub.lastTree, "conv-len").props.value, 9, "a real change is kept")
end)

T.test("open-source on a picture whose file is gone says so instead of opening a folder", function()
  local core, _, coreEnv = bootBoth(3, {})
  local gone = "/home/test/Pictures/gone.jpg"
  core.state.data.current["DP-5"] = { id = gone, kind = "local", path = gone }
  coreEnv.onIpc("open-source", "DP-5")
  stub.flush()
  T.eq(#stub.calls("revealPath"), 0, "no file manager")
  local said = false
  for _, kind in ipairs({ "notify", "notifyError" }) do
    for _, c in ipairs(stub.calls(kind)) do
      said = said or string.find(tostring(c.b), "notify.file_missing", 1, true) ~= nil
    end
  end
  T.ok(said, "says the file is gone")
  local here = LIB .. "/img001.jpg"
  core.state.data.current["DP-5"] = { id = here, kind = "local", path = here }
  coreEnv.onIpc("open-source", "DP-5")
  T.eq(#stub.calls("revealPath"), 1, "an existing file opens in the file manager")
end)

T.test("after Apply crop on a taken name, a question replaces the crop view", function()
  bootBoth(3, {})
  local media = T.plugin("lib/ui/media_view.luau")
  local sent = {}
  local model = { data = { crop = { active = true, seq = 1, socket = "/s", width = 800, height = 450, output = "DP-5", name = "tall.jpg",
      outW = 1920, outH = 1080, size = 1, minSize = 0.5, existing = "tall-crop-1920x1080.png" } },
    outputLabel = function(n) return n end,
    send = function(verb, args) table.insert(sent, { verb, args }) end }
  local tree = media.crop(model, {}, function() end)
  local texts = {}
  for _, n in ipairs(stub.find(tree, function(x) return x.type == "label" end)) do
    table.insert(texts, n.props.text)
  end
  T.eq(texts[1], "crop.exists_title")
  T.eq(texts[2], "tall-crop-1920x1080.png", "names the file")
  T.eq(#stub.find(tree, function(x) return x.type == "pixelStream" end), 0, "the crop view is gone while asking")
  stub.byKey(tree, "crop-replace").props.onClick()
  stub.byKey(tree, "crop-keep-both").props.onClick()
  stub.byKey(tree, "crop-back").props.onClick()
  T.eq(sent[1], { "crop-apply", { mode = "replace" } })
  T.eq(sent[2], { "crop-apply", { mode = "keep" } })
  T.eq(sent[3], { "crop-keep-editing", {} })
  model.data.crop.existing = nil
  tree = media.crop(model, {}, function() end)
  T.eq(#stub.find(tree, function(x) return x.type == "pixelStream" end), 1, "Back shows the crop again")
end)
