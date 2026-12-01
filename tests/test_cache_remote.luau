--!nonstrict
local cache = T.plugin("lib/cache.luau")
local remoteLib = T.plugin("lib/remote.luau")
local wallhaven = T.plugin("lib/wallhaven.luau")
local store = T.plugin("lib/store.luau")
local util = T.plugin("lib/util.luau")
local stub = T.stub

T.test("listing parse groups sizes by category", function()
  local out = "100.5\t10\t/c/thumbs/a.webp\n200\t20\t/c/wallhaven/full/x.jpg\n300\t5\t/c/odd.txt\n"
  local files, totals, total = cache.parseListing(out, "/c")
  T.eq(#files, 3)
  T.eq(totals.thumbs, 10)
  T.eq(totals.wallhaven, 20)
  T.eq(totals.other, 5)
  T.eq(total, 35)
  T.eq(files[1].atime, 100500)
end)

T.test("LRU prune evicts oldest first and never protected files", function()
  local files = {
    { path = "/c/a", size = 40, atime = 1, category = "thumbs" },
    { path = "/c/current", size = 40, atime = 0, category = "wallhaven" },
    { path = "/c/b", size = 40, atime = 2, category = "thumbs" },
    { path = "/c/c", size = 40, atime = 3, category = "thumbs" },
  }
  local victims, remaining = cache.pruneDecision(files, 100, { ["/c/current"] = true }, {})
  local paths = {}
  for _, v in ipairs(victims) do
    table.insert(paths, v.path)
  end
  T.eq(paths, { "/c/a", "/c/b" })
  T.eq(remaining, 80)
  local touched = cache.pruneDecision(files, 100, { ["/c/current"] = true }, { ["/c/a"] = 99 })
  T.eq(touched[1].path, "/c/b", "recent own access protects /c/a")
  T.eq(#cache.pruneDecision(files, 1000, {}, {}), 0, "under limit: nothing")
end)

T.test("protected-only cache over the limit deletes nothing", function()
  local files = { { path = "/c/q", size = 500, atime = 1, category = "thumbs" } }
  T.eq(#cache.pruneDecision(files, 100, { ["/c/q"] = true }), 0)
end)

T.test("cleanup argv targets part files and temp folders only", function()
  local argv = cache.cleanupArgv("/c")
  T.eq(argv[1], "find")
  T.ok(util.contains(argv, "*.part"))
  T.ok(util.contains(argv, "/c/crops-tmp/*"))
  T.eq(argv[#argv], "-delete")
end)

T.test("kept names", function()
  T.eq(cache.keptName({ kind = "wallhaven", whId = "abc", ext = "png" }), "wallhaven-abc.png")
  T.eq(cache.keptName({ kind = "local", path = "/x/y.jpg" }), "y.jpg")
end)

local function newRemote(config)
  local st = store.new("/data")
  st.load()
  local c = cache.new({ root = function()
    return "/home/test/.cache/wallpaper-station"
  end, timers = util.newTimers(function()
    return stub.clock
  end) })
  local client = wallhaven.newClient({ getKey = function()
    return config.api_key or ""
  end })
  local r = remoteLib.new({
    client = client, cache = c, store = st,
    cfg = function(k)
      if config[k] ~= nil then
        return config[k]
      end
      return stub.defaults[k]
    end,
    outputsList = function()
      return { { name = "DP-6", width = 2560, height = 1440 } }
    end,
  })
  return r, st, client
end

T.test("fetchItem downloads to a part file, renames, and reuses the cached copy", function()
  local r = newRemote({})
  local ref = wallhaven.parseSearch(T.fixture("wallhaven/search_random.json")).items[1]
  local got
  r.fetchItem(ref, function(path)
    got = path
  end)
  stub.flush()
  T.eq(got, r.fullPath(ref))
  local dl = stub.calls("download")
  T.eq(#dl, 1)
  T.ok(util.endsWith(dl[1].b, ".part"))
  r.fetchItem(ref, function(path)
    got = path
  end)
  T.eq(#stub.calls("download"), 1, "cached copy reused")
end)

T.test("fetchItem prefers a kept copy and refuses foreign urls", function()
  local r = newRemote({})
  local ref = wallhaven.parseSearch(T.fixture("wallhaven/search_random.json")).items[2]
  stub.fs["/home/test/Pictures/Wallpapers/Wallhaven/wallhaven-" .. ref.whId .. "." .. ref.ext] = { content = "x" }
  local got
  r.fetchItem(ref, function(path)
    got = path
  end)
  T.ok(util.startsWith(got, "/home/test/Pictures/Wallpapers/Wallhaven/"))
  local bad = util.copy(ref)
  bad.whId = "other1"
  bad.url = "https://example.com/x.jpg"
  local err
  r.fetchItem(bad, function(_, e)
    err = e
  end)
  T.eq(err, "untrusted_url")
end)

T.test("random search source carries the seed and filters by rotation purity", function()
  local r, st = newRemote({ rotation_purity = "sfw", min_resolution = "" })
  local src = { id = "search:1", kind = "wallhaven_search", enabled = true, search = { query = "", sorting = "random" } }
  stub.onHttp = function()
    return { ok = true, status = 200, body = T.fixture("wallhaven/search_random.json") }
  end
  r.fillSource(src)
  stub.flush()
  local first = stub.calls("http")[1].a.url
  T.ok(string.find(first, "purity=100", 1, true) ~= nil)
  T.ok(string.find(first, "sorting=random", 1, true) ~= nil)
  T.eq(st.data.seeds["search:1"].seed, "mSc4ks", "seed from the response is kept")
  T.ok(#r.pools["search:1"] > 0)
  r.fillSource(src)
  stub.flush()
  local second = stub.calls("http")[2].a.url
  T.ok(string.find(second, "seed=mSc4ks", 1, true) ~= nil)
  T.ok(string.find(second, "page=2", 1, true) ~= nil)
end)

T.test("maintain fetches only for sources below the low-water mark", function()
  local r = newRemote({ min_resolution = "" })
  stub.onHttp = function()
    return { ok = true, status = 200, body = T.fixture("wallhaven/search_toplist.json") }
  end
  local srcs = { { id = "s", kind = "wallhaven_search", enabled = true, search = { sorting = "toplist" } } }
  r.maintain(srcs)
  stub.flush()
  T.eq(#stub.calls("http"), 1)
  r.maintain(srcs)
  stub.flush()
  T.eq(#stub.calls("http"), 1, "pool is stocked")
end)

T.test("files outside the plugin's own cache folders are never pruned", function()
  local files, _, total = cache.parseListing("1\t900\t/home/u/Pictures/mine.jpg\n2\t10\t/home/u/Pictures/thumbs/a.webp\n", "/home/u/Pictures")
  local victims = cache.pruneDecision(files, 1, {}, {})
  T.eq(#victims, 1)
  T.eq(victims[1].path, "/home/u/Pictures/thumbs/a.webp")
  T.eq(total, 910)
end)

T.test("a thumbnail download refused by the host's request limit is retried, not dropped", function()
  local st = store.new("/data")
  st.load()
  local timers = util.newTimers(function()
    return stub.clock
  end)
  local c = cache.new({ root = function()
    return "/home/test/.cache/wallpaper-station"
  end, timers = timers })
  local r = remoteLib.new({
    timers = timers, client = wallhaven.newClient({ getKey = function() return "" end }), cache = c, store = st,
    cfg = function(k) return stub.defaults[k] end,
    outputsList = function() return { { name = "DP-6", width = 2560, height = 1440 } } end,
  })
  local ref = wallhaven.parseSearch(T.fixture("wallhaven/search_toplist.json")).items[1]
  local realDownload = noctalia.download
  local refusals = 2
  noctalia.download = function(url, dest, cb)
    if refusals > 0 then
      refusals = refusals - 1
      return false
    end
    return realDownload(url, dest, cb)
  end
  local got
  r.fetchThumb(ref, function(path)
    got = path
  end)
  for _ = 1, 10 do
    stub.flush()
    stub.advance(500)
    timers.tick()
  end
  noctalia.download = realDownload
  T.ok(got ~= nil, "the thumbnail arrived after the host accepted the retry")
  T.ok(stub.fs[got] ~= nil)
end)

T.test("Q2: a Wallhaven download is shown and saved as wallhaven-<id>, without the cache token", function()
  T.eq(util.displayName("/home/test/.cache/wallpaper-station/wallhaven/full/3qgg83-8eo7hoqw.jpg"), "wallhaven-3qgg83.jpg")
  T.eq(util.displayName("/home/test/.cache/wallpaper-station/wallhaven/thumbs/gwvl27-WJ5xu0e9.png"), "wallhaven-gwvl27.png")
  T.eq(util.stem(util.displayName("/home/test/.cache/wallpaper-station/wallhaven/full/9oe8yd-F1Pv8hJK.jpg")), "wallhaven-9oe8yd")
  T.eq(util.displayName("/home/test/Pictures/my-photo-2024.jpg"), "my-photo-2024.jpg", "local names are untouched")
end)
