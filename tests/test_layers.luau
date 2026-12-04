--!nonstrict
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

local function boot(n, layout)
  seed(n)
  stub.commands = { find = true, ffmpeg = true, ffprobe = true }
  local coreEnv = T.entry("core.luau")
  -- Layout tests: let each query job finish in its first slice (test_budget covers slicing).
  coreEnv.wallpaperStation.jobs.sliceSteps = math.huge
  coreEnv.wallpaperStation.jobs.deferWithinMs = -1
  coreEnv.wallpaperStation.jobs.drain()
  coreEnv.wallpaperStation.publishStatus()
  local env = T.entry(layout .. ".luau", stub.entryGlobals("layer"))
  return coreEnv.wallpaperStation, env
end

local function layerSearch(tree)
  return stub.find(tree, function(n)
    return n.type == "input" and type(n.props.key) == "string" and string.sub(n.props.key, 1, 13) == "layer-search-"
  end)[1]
end

local function nodes(tree, prefix)
  return stub.find(tree, function(n)
    return n.props.key and string.sub(n.props.key, 1, #prefix) == prefix
  end)
end

T.test("deck shows a few cards with coverflow transforms and the selection on top", function()
  local _, deck = boot(50, "deck")
  local tree = stub.lastTree
  local cards = nodes(tree, "deck-" .. LIB)
  T.ok(#cards >= 3 and #cards <= 7, "cards: " .. #cards)
  local last = cards[#cards]
  T.ok(string.find(last.props.key, "img001", 1, true) ~= nil, "selected painted last")
  local side = cards[#cards - 1]
  T.ok(side.props.rotation ~= 0 and side.props.scale ~= nil, "side card transformed")
  T.ok(layerSearch(tree).props.focus == true, "search takes focus")
end)

T.test("deck navigation animates with frame ticks that stop when settled", function()
  local _, deck = boot(50, "deck")
  local scrub = stub.byKey(stub.lastTree, "scrubber")
  scrub.props.onChange("4")
  T.eq(stub.frameTick, true)
  for _ = 1, 400 do
    deck.onFrameTick("16")
    if stub.frameTick == false then
      break
    end
  end
  T.eq(stub.frameTick, false)
  local cards = nodes(stub.lastTree, "deck-" .. LIB)
  T.ok(string.find(cards[#cards].props.key, "img004", 1, true) ~= nil)
end)

T.test("deck: clicking the center card applies, Enter in search applies", function()
  local _, deck = boot(10, "deck")
  local cards = nodes(stub.lastTree, "deck-" .. LIB)
  local img = stub.find(cards[#cards], function(n)
    return n.type == "image"
  end)[1]
  img.props.onClick()
  T.eq(#stub.calls("setWallpaper"), 2)
  layerSearch(stub.lastTree).props.onSubmit("")
  T.eq(#stub.calls("setWallpaper"), 4)
end)

T.test("typing . or , into the empty layer search browses and clears the field", function()
  for _, layout in ipairs({ "deck", "gallery", "strip" }) do
    local _, env = boot(12, layout)
    local before = layerSearch(stub.lastTree).props.key
    layerSearch(stub.lastTree).props.onChange(".")
    if env.onFrameTick then
      for _ = 1, 60 do
        env.onFrameTick(16)
      end
    end
    local tree = stub.lastTree
    T.ok(layerSearch(tree).props.key ~= before, layout .. ": a fresh, empty, focused field")
    T.eq(layerSearch(tree).props.focus, true)
    layerSearch(tree).props.onChange(",")
    layerSearch(stub.lastTree).props.onChange(",")
    T.ok(layerSearch(stub.lastTree) ~= nil)
  end
  local _, deck = boot(12, "deck")
  layerSearch(stub.lastTree).props.onChange(".")
  layerSearch(stub.lastTree).props.onChange(".")
  for _ = 1, 120 do
    deck.onFrameTick(16)
  end
  local center = stub.find(stub.lastTree, function(n)
    return n.props.borderWidth == 3
  end)[1]
  T.ok(string.find(center.props.key, "img003", 1, true) ~= nil, "two steps right selects the third card: " .. tostring(center.props.key))
end)

T.test("deck backdrop sits under the content", function()
  boot(5, "deck")
  local content = stub.byKey(stub.lastTree, "deck-content")
  T.ok(content.props.translateY < 0)
  T.ok(stub.byKey(stub.lastTree, "backdrop") ~= nil)
end)

T.test("gallery renders a virtualized grid and a preview", function()
  local _, gallery = boot(300, "gallery")
  local tree = stub.lastTree
  local rows = nodes(tree, "grow-")
  T.ok(#rows > 0 and #rows < 15, "rows: " .. #rows)
  T.ok(stub.byKey(tree, "sp-below").props.height > 0)
  T.ok(#stub.find(tree, function(n)
    return n.props.key == "pa-apply"
  end) == 1, "preview actions present")
  stub.byKey(tree, "scrubber").props.onChange("250")
  local after = stub.lastTree
  local scroll = stub.byKey(after, "gallery-scroll")
  T.ok(stub.byKey(after, scroll.props.revealKey) ~= nil, "selected row rendered for reveal")
end)

T.test("gallery columns fit beside the preview and both layers have opaque backdrops", function()
  boot(300, "gallery")
  local tree = stub.lastTree
  local W = tree.props.width
  T.eq(string.find(tree.props.fill, "/", 1, true), nil, "gallery base is opaque")
  local scroll = stub.byKey(tree, "gallery-scroll")
  local row = nodes(tree, "grow-")[1]
  local used = 0
  for _, cell in ipairs(row.children) do
    used = used + cell.props.width
  end
  used = used + 12 * (#row.children - 1)
  local previewCol = stub.byKey(tree, "gallery-preview")
  T.ok(used + previewCol.props.width + 24 * 3 <= W, "columns + preview + padding fit the screen")
  T.eq(scroll.props.width, nil, "the grid takes the room the preview leaves")
  T.eq(scroll.props.flexGrow, 1)
  local body = stub.byKey(tree, "gallery-body")
  T.eq(#body.children, 2, "grid and preview only, no spacer taking the room")
  boot(5, "deck")
  T.eq(string.find(stub.lastTree.props.fill, "/", 1, true), nil, "deck base is opaque")
end)

T.test("strip pages to keep the selection visible", function()
  local _, strip = boot(100, "strip")
  local cards = nodes(stub.lastTree, "s-" .. LIB)
  T.ok(#cards >= 1)
  local visible = #cards
  stub.byKey(stub.lastTree, "scrubber").props.onChange("60")
  local after = nodes(stub.lastTree, "s-" .. LIB)
  T.eq(#after, visible)
  local found = false
  for _, c in ipairs(after) do
    if string.find(c.props.key, "img060", 1, true) then
      found = true
    end
  end
  T.ok(found, "selected card visible")
end)

T.test("the strip keeps the selected card in view while browsing", function()
  local _, strip = boot(40, "strip")
  for step = 1, 25 do
    layerSearch(stub.lastTree).props.onChange(".")
    local cards = nodes(stub.lastTree, "s-" .. LIB)
    local at
    for i, c in ipairs(cards) do
      if c.props.fill ~= nil then
        at = i
      end
    end
    T.ok(at ~= nil, "selected card framed after " .. step .. " steps")
    -- Centred once the selection is past the first half of the run, until the list ends.
    local sel = step + 1
    if sel > #cards and sel <= 40 - #cards then
      T.eq(at, math.floor((#cards - 1) / 2) + 1, "selection centred after " .. step .. " steps")
    end
  end
  T.ok(strip ~= nil)
end)

T.test("layer close button closes through core", function()
  local core = boot(5, "strip")
  core.openState.strip = true
  stub.byKey(stub.lastTree, "close").props.onClick()
  T.eq(stub.calls("layer.hide")[1].a, "strip")
end)

T.test("a layer opens with an empty field even when the grid has search text, and keeps the grid's text", function()
  seed(30)
  stub.commands = { find = true, ffmpeg = true, ffprobe = true }
  local coreEnv = T.entry("core.luau")
  local core = coreEnv.wallpaperStation
  core.jobs.sliceSteps = math.huge
  core.jobs.deferWithinMs = -1
  core.state.data.ui.query = { tab = "local", text = "img01", texts = { wallhaven = "lake" }, wh = {} }
  core.afterPublish()
  core.jobs.drain()
  core.publishStatus()
  T.entry("deck.luau", stub.entryGlobals("layer"))
  stub.flush()
  T.eq(layerSearch(stub.lastTree).props.value, "", "the field starts empty")
  T.eq(stub.state["result:deck:DP-6"] and stub.state["result:deck:DP-6"].total or stub.state["result:deck:DP-5"].total, 30, "unfiltered")
  local before = stub.byKey(stub.lastTree, "scrubber").props.value
  layerSearch(stub.lastTree).props.onChange(".")
  T.eq(stub.byKey(stub.lastTree, "scrubber").props.value, before + 1, ". browses right away")
  stub.byKey(stub.lastTree, "tab-favorites").props.onClick()
  stub.flush()
  T.eq(core.state.data.ui.query.tab, "favorites")
  T.eq(core.state.data.ui.query.text, "", "Favorites has no text of its own")
  T.eq(core.state.data.ui.query.texts["local"], "img01", "the grid's Local text is kept, not overwritten by the layer")
  T.eq(core.state.data.ui.query.texts.wallhaven, "lake")
end)

T.test("deck: the preview closes from the keyboard, and favorite and pick show their state", function()
  local core = boot(5, "deck")
  local function button(glyph)
    return stub.find(stub.lastTree, function(n)
      return n.type == "button" and n.props.glyph == glyph
    end)[1]
  end
  button("maximize").props.onClick()
  local field = stub.byKey(stub.lastTree, "peek-close")
  T.ok(field ~= nil and field.props.focus == true, "a focused field takes the keyboard in the preview")
  field.props.onSubmit("")
  T.eq(stub.byKey(stub.lastTree, "peek-close"), nil, "Enter closes the preview")
  button("pin").props.onClick()
  T.eq(button("pin").props.tooltip, "action.unpick")
  T.eq(button("pin").props.variant, "secondary")
  T.ok(core ~= nil)
end)

T.test("the strip's side column fits its height: four rows, the hint is the search placeholder", function()
  boot(10, "strip")
  local side = stub.find(stub.lastTree, function(n)
    return n.type == "column" and n.props.width == 260
  end)[1]
  T.eq(#side.children, 4)
  T.eq(layerSearch(stub.lastTree).props.placeholder, "layer.search_browse")
end)

T.test("P1: an exiting layer leaves no image paths behind", function()
  for _, layout in ipairs({ "deck", "gallery", "strip" }) do
    local _, env = boot(10, layout)
    T.ok(#stub.find(stub.lastTree, function(n) return n.type == "image" end) > 0, layout .. " shows images")
    env.onExit()
    T.eq(#stub.find(stub.lastTree, function(n) return n.type == "image" end), 0, layout .. " leaves none")
  end
end)

T.test("S21: the strip, gallery and deck sliders say what they scrub, and the search hint reads plainly", function()
  for _, layout in ipairs({ "strip", "gallery", "deck" }) do
    boot(12, layout)
    stub.flush()
    local tree = stub.lastTree
    local row = stub.byKey(tree, "scrubber-row")
    T.ok(row ~= nil, layout .. ": slider row")
    local labels = stub.find(row, function(n)
      return n.type == "label" and string.find(tostring(n.props.text), "layer.position", 1, true) == 1
    end)
    T.eq(#labels, 1, layout .. ": position label")
    local field = layerSearch(tree)
    if field then
      T.eq(field.props.placeholder, "layer.search_browse")
    end
  end
end)

T.test("T5: the layer search hint fits the strip's narrow field", function()
  local f = io.open(T.PLUGIN .. "/translations/en.json", "rb")
  local en = noctalia.json.decode(f:read("a"))
  f:close()
  T.ok(utf8.len(en.layer.search_browse) <= 24, "hint: " .. en.layer.search_browse)
end)

T.test("phase 2: the gallery header opens Settings in the grid", function()
  local core, _ = boot(5, "gallery")
  local b = stub.byKey(stub.lastTree, "b-gallery-settings")
  T.ok(b ~= nil, "a Settings button")
  b.props.onClick()
  for _ = 1, 5 do
    stub.flush()
    core.jobs.drain()
  end
  local req = stub.state.open_request
  T.ok(type(req) == "table" and req.tab == "settings", "the grid is asked for Settings: " .. tostring(req and req.tab))
end)
