--!nonstrict
local stub = T.stub
local LIB = "/home/test/Pictures/Wallpapers"

local function seed(n)
  local items = {}
  for i = 1, n do
    local p = string.format("%s/img%03d.jpg", LIB, i)
    table.insert(items, { path = p, mtime = i, size = 1000, width = 2560, height = 1440, thumb = "/thumbs/" .. i .. ".webp" })
    stub.fs[p] = { content = "x" }
    stub.fs["/thumbs/" .. i .. ".webp"] = { content = "t" }
  end
  stub.fs["/data/library.json"] = { content = noctalia.json.encode({ schema = 1, scannedMs = 1, items = items }) }
  stub.dirs[LIB] = true
end

local function boot(n, layout)
  seed(n)
  stub.commands = { find = true, ffmpeg = true, ffprobe = true }
  local coreEnv = T.entry("core.luau")
  coreEnv.wallpaperStation.publishStatus()
  local env = T.entry(layout .. ".luau", stub.entryGlobals("layer"))
  return coreEnv.wallpaperStation, env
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
  T.ok(stub.byKey(tree, "layer-search").props.focus == true, "search takes focus")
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
  stub.byKey(stub.lastTree, "layer-search").props.onSubmit("")
  T.eq(#stub.calls("setWallpaper"), 4)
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

T.test("layer close button closes through core", function()
  local core = boot(5, "strip")
  core.openState.strip = true
  stub.byKey(stub.lastTree, "close").props.onClick()
  T.eq(stub.calls("layer.hide")[1].a, "strip")
end)
