--!nonstrict
local rotation = T.plugin("lib/rotation.luau")
local sources = T.plugin("lib/sources.luau")
local library = T.plugin("lib/library.luau")

local function lcg(seed)
  local s = seed
  local function float()
    s = (s * 1103515245 + 12345) % 2147483648
    return s / 2147483648
  end
  local function int(a, b)
    return a + math.floor(float() * (b - a + 1))
  end
  return float, int
end

T.test("weighted source picking follows weights", function()
  local float = lcg(42)
  local srcs = {
    { id = "a", kind = "folder", enabled = true, weight = 75 },
    { id = "b", kind = "wallhaven_search", enabled = true, weight = 25 },
    { id = "c", kind = "folder", enabled = false, weight = 100 },
  }
  local counts = { a = 0, b = 0, c = 0 }
  for _ = 1, 4000 do
    local id = rotation.pickSource(srcs, nil, float).id
    counts[id] = counts[id] + 1
  end
  T.near(counts.a / 4000, 0.75, 0.04, "a share")
  T.near(counts.b / 4000, 0.25, 0.04, "b share")
  T.eq(counts.c, 0)
end)

T.test("unavailable sources drop out and their weight is redistributed", function()
  local float = lcg(7)
  local srcs = {
    { id = "a", kind = "folder", enabled = true, weight = 50 },
    { id = "wh", kind = "wallhaven_search", enabled = true, weight = 50 },
  }
  for _ = 1, 200 do
    T.eq(rotation.pickSource(srcs, function(s)
      return s.id ~= "wh"
    end, float).id, "a")
  end
  T.eq(rotation.pickSource(srcs, function()
    return false
  end, float), nil)
end)

T.test("presets set switches and detection falls back to custom", function()
  local srcs = {
    { id = "f1", kind = "folder", enabled = true, weight = 50 },
    { id = "s1", kind = "wallhaven_search", enabled = true, weight = 50 },
    { id = "picks", kind = "picks", enabled = true, weight = 50 },
  }
  rotation.applyPreset(srcs, "local")
  T.eq({ srcs[1].enabled, srcs[2].enabled, srcs[3].enabled }, { true, false, true }, "S6: Picks stay on, filtered by kind")
  T.eq(rotation.picksKind("local"), "local")
  T.eq(rotation.picksKind("wallhaven"), "wallhaven")
  T.eq(rotation.picksKind("mixed"), nil)
  T.eq(rotation.detectPreset(srcs), "local")
  rotation.applyPreset(srcs, "wallhaven")
  T.eq({ srcs[1].enabled, srcs[2].enabled, srcs[3].enabled }, { false, true, true })
  T.eq(rotation.detectPreset(srcs), "wallhaven")
  rotation.applyPreset(srcs, "mixed")
  T.eq(rotation.detectPreset(srcs), "mixed")
  srcs[2].weight = 80
  T.eq(rotation.detectPreset(srcs), "custom")
  T.eq(rotation.nextPreset("local"), "wallhaven")
  T.eq(rotation.nextPreset("mixed"), "local")
  T.eq(rotation.nextPreset("custom"), "local")
end)

T.test("no-repeat memory excludes recent items while alternatives exist", function()
  local _, int = lcg(3)
  local mem = rotation.newMemory({}, 2)
  local cands = { { id = "x" }, { id = "y" }, { id = "z" } }
  mem.push("x")
  mem.push("y")
  for _ = 1, 20 do
    T.eq(rotation.pickItem(cands, { memory = mem, rng = int }).id, "z")
  end
  mem.push("z")
  T.ok(not mem.has("x"), "oldest evicted")
  local all = rotation.newMemory({ "a" }, 10)
  T.eq(rotation.pickItem({ { id = "a" } }, { memory = all, rng = int }).id, "a", "falls back when everything is recent")
end)

T.test("a portrait image never lands on a landscape output while landscape ones exist", function()
  local outputs = T.plugin("lib/outputs.luau")
  local _, int = lcg(7)
  local out = { width = 1920, height = 1080 }
  local cands = { { id = "land", width = 1920, height = 1080 }, { id = "portrait", width = 1080, height = 1920 } }
  local recent = rotation.newMemory({ "land" }, 10)
  for _ = 1, 20 do
    local it = rotation.pickItem(cands, { memory = recent, rng = int, fit = function(i)
      return outputs.orientedFit(i, out)
    end })
    T.eq(it.id, "land", "the recently shown landscape image beats the fresh portrait one")
  end
  T.eq(outputs.orientedFit({ width = 1080, height = 1920 }, out), -1)
  T.eq(outputs.orientedFit({ width = 1000, height = 1000 }, out), outputs.SQUARE_FIT, "square on a 16:9 screen ranks after real fits")
  T.eq(outputs.orientedFit({ width = 1000, height = 1000 }, { width = 1280, height = 1024 }), 0, "square on a 5:4 screen is a fit")
  T.eq(outputs.orientedFit({ width = 1000, height = 1000 }, { width = 1080, height = 1920 }), outputs.SQUARE_FIT, "and on a portrait screen it is not")
  T.eq(outputs.orientedFit({}, out), outputs.UNKNOWN_FIT, "unknown size ranks between a fit and a wrong orientation")
  local mixed = { { id = "new" }, { id = "wrong", width = 1080, height = 1920 }, { id = "ok", width = 2560, height = 1440 } }
  local fit = function(i)
    return outputs.orientedFit(i, out)
  end
  for _ = 1, 10 do
    T.eq(rotation.pickItem(mixed, { rng = int, fit = fit }).id, "ok", "a measured fit beats an unmeasured image")
    T.eq(rotation.pickItem({ mixed[1], mixed[2] }, { rng = int, fit = fit }).id, "new", "an unmeasured image beats a known wrong one")
  end
  T.eq(rotation.pickItem({ cands[2] }, { memory = recent, rng = int, fit = function(i)
    return outputs.orientedFit(i, out)
  end }).id, "portrait", "used when nothing else is left")
end)

T.test("saved searches are labelled by what they search", function()
  T.eq(sources.describeSearch({ query = "mountain", sorting = "toplist", topRange = "1M", categories = "111" }), "mountain · whsort.toplist 1M")
  T.eq(sources.describeSearch({ query = "", sorting = "date_added", categories = "010", ratios = "21x9" }), "whsort.date_added · category.anime · 21x9")
  T.eq(sources.describeSearch({ sorting = "toplist", topRange = "1w", colors = "660000" }), "whsort.toplist 1w · #660000")
  T.eq(sources.newSearch({ query = "", sorting = "toplist", topRange = "1M" }).name, "whsort.toplist 1M")
  T.eq(sources.newSearch({ name = "Night skies", query = "stars" }).name, "Night skies")
end)

T.test("pickItem prefers better fit and honors exclude", function()
  local _, int = lcg(9)
  local cands = { { id = "p", fitv = 0 }, { id = "q", fitv = 2 }, { id = "r", fitv = 2 } }
  for _ = 1, 20 do
    local it = rotation.pickItem(cands, { rng = int, exclude = { r = true }, fit = function(i)
      return i.fitv
    end })
    T.eq(it.id, "q")
  end
end)

T.test("queue state machine", function()
  local q = {}
  T.eq(rotation.queueNeeds(q, 2), 2)
  rotation.queuePush(q, { id = "a" })
  rotation.queuePush(q, { id = "b" })
  T.eq(rotation.queueNeeds(q, 2), 0)
  T.eq(rotation.queueTake(q), nil, "nothing ready yet")
  rotation.queueMark(q, "b", "ready", "/b.jpg")
  rotation.queueMark(q, "a", "failed", nil, "404")
  T.eq(rotation.queueNeeds(q, 2), 1, "failed entries do not count")
  local e = rotation.queueTake(q)
  T.eq(e.item.id, "b")
  T.eq(e.path, "/b.jpg")
  T.eq(#q, 0, "failed entry in front was dropped")
  rotation.queuePush(q, { id = "c" })
  T.ok(rotation.queueHasPending(q))
end)

T.test("history push trims and prev/next steps", function()
  local h = {}
  for i = 1, 5 do
    rotation.pushHistory(h, { at = i, items = { ["*"] = { id = "i" .. i } } }, 3)
  end
  T.eq(#h, 3)
  T.eq(h[1].at, 5)
  local c, e = rotation.historyStep(h, 1, 1)
  T.eq(c, 2)
  T.eq(e.at, 4)
  c, e = rotation.historyStep(h, c, 1)
  T.eq(e.at, 3)
  T.eq(rotation.historyStep(h, c, 1), nil, "no older entry")
  c, e = rotation.historyStep(h, c, -1)
  T.eq(e.at, 4)
end)

T.test("defer reasons", function()
  T.eq(rotation.deferReason({ enabled = true }), nil)
  T.eq(rotation.deferReason({ enabled = false }), "disabled")
  T.eq(rotation.deferReason({ enabled = true, paused = true, fullscreen = true, pauseFullscreen = true }), "paused")
  T.eq(rotation.deferReason({ enabled = true, fullscreen = true, pauseFullscreen = true }), "fullscreen")
  T.eq(rotation.deferReason({ enabled = true, fullscreen = true, pauseFullscreen = false }), nil)
end)

T.test("resume action and initial schedule", function()
  local rot = { nextChangeMs = 1000 }
  T.eq(rotation.resumeAction(rot, 500, false), "none")
  T.eq(rotation.resumeAction(rot, 1500, false), "change")
  T.eq(rotation.resumeAction(rot, 1500, true), "wait-network")
  T.eq(rotation.initialSchedule({ nextChangeMs = 9000 }, 1000, 10, false), 9000, "keeps persisted future time")
  T.eq(rotation.initialSchedule({ nextChangeMs = 500 }, 1000, 10, false), 1000 + 600000, "restarts overdue interval")
  T.eq(rotation.initialSchedule({ nextChangeMs = 9000 }, 1000, 10, true), 1000, "change on login is due now")
  T.eq(rotation.intervalMs(0), 60000, "minimum one minute")
end)

T.test("purity gate", function()
  T.ok(rotation.purityAllowed("sfw", "sfw"))
  T.ok(not rotation.purityAllowed("sfw", "sketchy"))
  T.ok(rotation.purityAllowed("sfw_sketchy", "sketchy"))
  T.ok(not rotation.purityAllowed("sfw_sketchy", "nsfw"))
  T.ok(rotation.purityAllowed("all", "nsfw"))
end)

T.test("sources.sync keeps one source per folder and a picks source", function()
  local s = sources.sync({}, { "/w/a", "/w/b" }, true)
  T.eq(#s, 3)
  s[1].enabled = false
  table.insert(s, { id = "search:1", kind = "wallhaven_search" })
  local again = sources.sync(s, { "/w/a" }, true)
  T.eq(#again, 3, "folder b removed, search and picks kept")
  T.eq(again[1].enabled, false, "switch preserved")
end)

T.test("folder candidates respect recursion, never and gifs", function()
  local items = {
    { path = "/w/a/1.jpg" }, { path = "/w/a/sub/2.png" }, { path = "/w/a/3.gif", gif = true }, { path = "/w/b/4.jpg" },
  }
  local src = sources.newFolder("/w/a", true)
  T.eq(#sources.candidates(src, { libraryItems = items }), 3)
  src.recursive = false
  T.eq(#sources.candidates(src, { libraryItems = items }), 2)
  T.eq(#sources.candidates(src, { libraryItems = items, includeGifs = false }), 1)
  T.eq(#sources.candidates(src, { libraryItems = items, includeGifs = false, never = { ["/w/a/1.jpg"] = true } }), 0)
end)

T.test("library query filters and sorts", function()
  local items = {
    { path = "/w/Wuwa/b.jpg", mtime = 3, width = 1920, height = 1080, color = "#ff0000", tags = { "Wuwa" } },
    { path = "/w/a.gif", mtime = 5, gif = true, width = 640, height = 360, color = "#0000ff", tags = {} },
    { path = "/w/c.png", mtime = 1, width = 1080, height = 1920, color = "#808080", tags = {} },
  }
  local names = function(list)
    local out = {}
    for _, it in ipairs(list) do
      table.insert(out, it.path)
    end
    return out
  end
  T.eq(names(library.query(items, { sort = "name" })), { "/w/a.gif", "/w/Wuwa/b.jpg", "/w/c.png" })
  T.eq(names(library.query(items, { sort = "date" })), { "/w/a.gif", "/w/Wuwa/b.jpg", "/w/c.png" })
  T.eq(names(library.query(items, { type = "still", sort = "date" })), { "/w/Wuwa/b.jpg", "/w/c.png" })
  T.eq(names(library.query(items, { orientation = "portrait" })), { "/w/c.png" })
  T.eq(names(library.query(items, { text = "wuwa" })), { "/w/Wuwa/b.jpg" })
  T.eq(names(library.query(items, { favoritesOnly = true, favorites = { ["/w/c.png"] = true } })), { "/w/c.png" })
  T.eq(names(library.query(items, { hue = library.hueBucket("#ff0000") })), { "/w/Wuwa/b.jpg" })
  T.eq(library.hueBucket("#808080"), 0)
  local r1 = names(library.query(items, { sort = "random", seed = "x" }))
  T.eq(names(library.query(items, { sort = "random", seed = "x" })), r1, "random sort is stable per seed")
end)

T.test("library scan line and tags", function()
  local rec = library.parseScanLine("1700000000.5\t12345\t/home/u/Pictures/Wallpapers/Wuwa/a b.png")
  T.eq(rec.path, "/home/u/Pictures/Wallpapers/Wuwa/a b.png")
  T.eq(rec.size, 12345)
  T.eq(rec.mtime, 1700000000)
  T.eq(library.parseScanLine("garbage"), nil)
  T.eq(library.tagsFor("/w/Wuwa/x/a.png", { "/w" }), { "Wuwa", "x" })
end)

T.test("ffmpeg info parsing", function()
  local stderr = "Input #0, png_pipe\n  Stream #0:0: Video: png, rgb24(pc), 3840x2160, 25 fps\n[Parsed_showinfo_4 @ 0x1] n:   0 pts:0 mean:[120 60 200] stdev:[0.0 0.0 0.0]\n"
  local info = library.parseFfmpegInfo(stderr)
  T.eq(info.width, 3840)
  T.eq(info.height, 2160)
  T.eq(info.color, "#c8783c")
end)

T.test("S6: the Picks source gives the picks of the preset's kind", function()
  local picks = {
    { id = "/w/a/1.jpg", kind = "local", path = "/w/a/1.jpg" },
    { id = "wallhaven:abc123", kind = "wallhaven", whId = "abc123" },
  }
  local src = { id = "picks", kind = "picks", enabled = true }
  local function ids(kind)
    local out = {}
    for _, r in ipairs(sources.candidates(src, { picks = picks, picksKind = kind })) do
      table.insert(out, r.id)
    end
    return out
  end
  T.eq(ids(rotation.picksKind("local")), { "/w/a/1.jpg" })
  T.eq(ids(rotation.picksKind("wallhaven")), { "wallhaven:abc123" })
  T.eq(ids(rotation.picksKind("mixed")), { "/w/a/1.jpg", "wallhaven:abc123" })
  local only = { { id = "picks", kind = "picks", enabled = true }, { id = "f", kind = "folder", enabled = false } }
  T.eq(rotation.detectPreset(only), "picks", "only Picks on is the Picks only preset")
  T.eq(rotation.picksKind("picks"), nil, "Picks only uses every pick")
  local srcs = { { id = "picks", kind = "picks", enabled = false }, { id = "f", kind = "folder", enabled = true } }
  rotation.applyPreset(srcs, "picks")
  T.eq({ srcs[1].enabled, srcs[2].enabled }, { true, false })
end)

T.test("G2: a weight change under Mixed reads as Custom, and back to 50 as Mixed again", function()
  local srcs = {
    { id = "f1", kind = "folder", enabled = true, weight = 50 },
    { id = "picks", kind = "picks", enabled = true, weight = 50 },
  }
  T.eq(rotation.detectPreset(srcs, "mixed"), "mixed", "still Mixed")
  srcs[1].weight = 55
  local p = rotation.detectPreset(srcs, "mixed")
  T.eq(p, "custom", "not Local, though no Wallhaven source exists")
  srcs[1].weight = 50
  T.eq(rotation.detectPreset(srcs, p), "mixed", "back to Mixed")
  T.eq(rotation.detectPreset(srcs, "local"), "local", "Local stays Local while it matches")
end)
