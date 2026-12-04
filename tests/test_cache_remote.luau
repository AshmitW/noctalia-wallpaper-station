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

T.test("review 1699: cleanup searches only the plugin's own subfolders, never the cache folder itself", function()
  local argv = cache.cleanupArgv("/home/u/Downloads/")
  T.eq(argv[1], "find")
  T.eq(argv[2], "-P", "symlinks are not followed")
  local starts = {}
  local i = 3
  while string.sub(argv[i], 1, 1) == "/" do
    table.insert(starts, argv[i])
    i = i + 1
  end
  T.eq(starts, { "/home/u/Downloads/thumbs", "/home/u/Downloads/wallhaven", "/home/u/Downloads/gif-scaled",
    "/home/u/Downloads/crops-tmp", "/home/u/Downloads/convert-tmp", "/home/u/Downloads/work" })
  T.ok(not util.contains(argv, "/home/u/Downloads") and not util.contains(argv, "/home/u/Downloads/"), "never the folder itself")
  T.ok(util.contains(argv, "*.part"))
  T.eq(argv[#argv], "-delete")
end)

T.test("review 1699: only files inside the plugin's subfolders count as its own", function()
  T.ok(cache.owned("/c", "/c/thumbs/a.webp"))
  T.ok(cache.owned("/c/", "/c/wallhaven/full/x.jpg"))
  T.ok(not cache.owned("/c", "/c/other.part"), "a file directly in the cache folder")
  T.ok(not cache.owned("/c", "/c/epoch"))
  T.ok(not cache.owned("/c", "/c/thumbs/../../etc/passwd"), "..")
  T.ok(not cache.owned("/c", "/c/thumbs/./x"), ".")
  T.ok(not cache.owned("/c", "/c/thumbs/"), "the folder itself")
  T.ok(not cache.owned("/c", "/c/thumbsX/a"), "a look-alike folder")
  T.ok(not cache.owned("/c", "/elsewhere/thumbs/a"))
  T.ok(not cache.owned("", "/thumbs/a"), "no cache folder")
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
  T.eq(dl[1].a, ref.url)
  local part = false
  for _, w in ipairs(stub.calls("writeFile")) do
    part = part or w.a == r.fullPath(ref) .. ".part"
  end
  T.ok(part, "written to a part file first")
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
  stub.refuseImages = 2
  local got
  r.fetchThumb(ref, function(path)
    got = path
  end)
  for _ = 1, 10 do
    stub.flush()
    stub.advance(500)
    timers.tick()
  end
  T.eq(stub.refuseImages, 0, "both refusals were hit")
  T.ok(got ~= nil, "the thumbnail arrived after the host accepted the retry")
  T.ok(stub.fs[got] ~= nil)
end)

T.test("Q2: a Wallhaven download is shown and saved as wallhaven-<id>, without the cache token", function()
  T.eq(util.displayName("/data/cache/wallhaven/full/3qgg83-8eo7hoqw.jpg"), "wallhaven-3qgg83.jpg")
  T.eq(util.displayName("/data/cache/wallhaven/thumbs/gwvl27-WJ5xu0e9.png"), "wallhaven-gwvl27.png")
  T.eq(util.stem(util.displayName("/data/cache/wallhaven/full/9oe8yd-F1Pv8hJK.jpg")), "wallhaven-9oe8yd")
  T.eq(util.displayName("/home/test/Pictures/my-photo-2024.jpg"), "my-photo-2024.jpg", "local names are untouched")
end)

T.test("the cache is the plugin's data folder, and only files inside it are named as Wallhaven downloads", function()
  stub.reset({})
  T.eq(util.cacheRoot(), "/data/cache")
  T.eq(util.displayName("/home/test/Pictures/wallhaven/full/trip-2024.jpg"), "trip-2024.jpg", "a folder that only looks like the cache is untouched")
  T.eq(util.displayName("/home/test/.cache/wallpaper-station/wallhaven/full/6l7zwl-tU34tLWi.jpg"), "6l7zwl-tU34tLWi.jpg",
    "an older version's cache folder is not the cache")
  T.eq(util.displayName("/data/cache/wallhaven/../../x/wallhaven/full/6l7zwl-tU34tLWi.jpg"), "6l7zwl-tU34tLWi.jpg")
  T.ok(util.inCache("/data/cache/thumbs/a.webp") and util.inCache("/data/cache/thumbs/a.webp", "thumbs"))
  T.ok(not util.inCache("/data/cache/thumbs/a.webp", "wallhaven"))
  T.ok(not util.inCache("/data/cachex/a.webp") and not util.inCache("/data/cache") and not util.inCache(nil))
end)

T.test("R3: Clear retires image files instead of deleting them, and a new shell deletes them", function()
  local root = "/home/test/.cache/wallpaper-station"
  local shell = "100:5000"
  local function listing()
    local lines = {}
    for path, f in pairs(stub.fs) do
      if string.sub(path, 1, #root + 1) == root .. "/" then
        table.insert(lines, "1\t" .. #(f.content or "") .. "\t" .. path)
      end
    end
    return table.concat(lines, "\n") .. "\n"
  end
  stub.onRun = function(argv)
    if argv[1] == "find" and argv[5] == "-printf" then
      return { exitCode = 0, stdout = listing(), stderr = "" }
    end
    if argv[1] == "sh" and argv[2] == "-c" and string.find(argv[3], "/proc/$PPID/stat", 1, true) then
      return { exitCode = 0, stdout = shell .. "\n", stderr = "" }
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  local timers = util.newTimers(function()
    return stub.clock
  end)
  local function newCache()
    return cache.new({ root = function() return root end, timers = timers })
  end
  local thumb = root .. "/thumbs/a-old.webp"
  local full = root .. "/wallhaven/full/abc123-old.jpg"
  local tmp = root .. "/convert-tmp/x.part2"
  stub.fs[thumb] = { content = "thumb" }
  stub.fs[full] = { content = "fullimage" }
  stub.fs[tmp] = { content = "t" }
  local c = newCache()
  c.startRetired()
  stub.flush()
  local n
  local retiredCalled = false
  c.clear(nil, {}, function(count)
    n = count
  end, function()
    retiredCalled = true
  end)
  for _ = 1, 5 do
    stub.flush()
    timers.tick()
  end
  T.eq(n, 3)
  T.ok(retiredCalled)
  T.ok(stub.fs[thumb] ~= nil and stub.fs[full] ~= nil, "image files stay on disk, at the same path")
  T.eq(stub.fs[tmp], nil, "temp files go at once")
  c.refresh()
  stub.flush()
  T.eq(c.total, c.totals.other, "retired files are not counted as cache (only the epoch file is left)")
  T.eq(c.totals.retired, #"thumb" + #"fullimage")
  -- Plugin reloaded in the same shell: still kept.
  local again = newCache()
  again.startRetired()
  stub.flush()
  for _ = 1, 3 do timers.tick() end
  T.ok(stub.fs[thumb] ~= nil, "same shell: kept")
  -- Noctalia restarted: a new shell id, so they go.
  shell = "200:9000"
  local fresh = newCache()
  local swept
  fresh.startRetired(function(k)
    swept = k
  end)
  for _ = 1, 5 do
    stub.flush()
    timers.tick()
  end
  T.eq(swept, 2)
  T.eq(stub.fs[thumb], nil)
  T.eq(stub.fs[full], nil)

  -- At start the plugin lists the cache, and the sweep asks for a listing while that one
  -- still runs: it must wait for it, not give up until the next start (it then never ran).
  stub.fs[thumb] = { content = "thumb" }
  local busy = newCache()
  busy.startRetired()
  stub.flush()
  busy.clear("thumbs", {}, function() end)
  for _ = 1, 5 do
    stub.flush()
    timers.tick()
  end
  T.ok(stub.fs[thumb] ~= nil, "retired, still on disk")
  shell = "300:9100"
  local starting = newCache()
  local swept2
  -- The shell id answers before the startup listing is done, as it does live.
  starting.startRetired(function(k)
    swept2 = k
  end)
  starting.refresh()
  for _ = 1, 5 do
    stub.flush()
    timers.tick()
  end
  T.eq(swept2, 1, "swept although a listing was already running")
  T.eq(stub.fs[thumb], nil)
end)

T.test("review 1699: the retired sweep deletes only listed files inside the plugin's subfolders", function()
  local root = "/home/u/Downloads"
  local mine = root .. "/thumbs/a-old.webp"
  local foreign = root .. "/movie.mkv.part"
  local escape = root .. "/thumbs/../../.ssh/id_ed25519"
  local unlisted = root .. "/wallhaven/full/gone.jpg"
  for _, p in ipairs({ mine, foreign, root .. "/.ssh/id_ed25519", unlisted }) do
    stub.fs[p] = { content = "x" }
  end
  stub.fs[root .. "/retired.json"] = { content = noctalia.json.encode({ shell = "1:1", at = 0, paths = { mine, foreign, escape, unlisted } }) }
  stub.onRun = function(argv)
    if argv[1] == "find" and argv[5] == "-printf" then
      return { exitCode = 0, stdout = "1\t1\t" .. mine .. "\n1\t1\t" .. foreign .. "\n", stderr = "" }
    end
    if argv[1] == "sh" then
      return { exitCode = 0, stdout = "2:2\n", stderr = "" }
    end
    return { exitCode = 0, stdout = "", stderr = "" }
  end
  local timers = util.newTimers(function()
    return stub.clock
  end)
  local c = cache.new({ root = function() return root end, timers = timers })
  local swept
  c.startRetired(function(n)
    swept = n
  end)
  for _ = 1, 5 do
    stub.flush()
    timers.tick()
  end
  T.eq(swept, 1)
  T.eq(stub.fs[mine], nil, "the plugin's own retired file goes")
  T.ok(stub.fs[foreign] ~= nil, "a file directly in the folder stays")
  T.ok(stub.fs[root .. "/.ssh/id_ed25519"] ~= nil, "a path with .. stays")
  T.ok(stub.fs[unlisted] ~= nil, "a file the listing did not see stays")
end)

T.test("review 1699: the library's working files live in the work subfolder, not loose in the cache folder", function()
  local lib = T.plugin("lib/library.luau")
  local l = lib.new({ cacheDir = function() return "/home/u/Downloads" end, dataDir = "/data", timers = util.newTimers(function() return stub.clock end) })
  T.eq(l.workDir(), "/home/u/Downloads/work")
end)

T.test("review 1699: images are downloaded without following redirects", function()
  local r = newRemote({})
  local ref = wallhaven.parseSearch(T.fixture("wallhaven/search_random.json")).items[1]
  local seen
  stub.onImageHttp = function(req)
    seen = req
    return { ok = true, status = 302, body = "" }
  end
  local got, err = "unset", nil
  r.fetchItem(ref, function(path, e)
    got, err = path, e
  end)
  stub.flush()
  T.eq(seen.follow_redirects, false, "the request does not follow redirects")
  T.eq(got, nil, "a redirect is a failed download")
  T.eq(err, "download_failed")
  T.eq(stub.fs[r.fullPath(ref)], nil, "no file")
  T.eq(stub.fs[r.fullPath(ref) .. ".part"], nil, "no part file left")
end)

T.test("review 1699: an image is written exactly as received", function()
  local r = newRemote({})
  local ref = wallhaven.parseSearch(T.fixture("wallhaven/search_random.json")).items[1]
  local bytes = "\137PNG\r\n\26\n\0\1\2\255 binary"
  stub.onImageHttp = function()
    return { ok = true, status = 200, body = bytes }
  end
  local got
  r.fetchItem(ref, function(path)
    got = path
  end)
  stub.flush()
  T.eq(got, r.fullPath(ref))
  T.eq(stub.fs[got].content, bytes)
end)

T.test("review 1699: a host the source does not allow is refused before any request", function()
  newRemote({})
  local requests = #stub.calls("http") + #stub.calls("download")
  local status = remoteLib.fetchFile("https://evil.example/x.jpg", "/tmp/x.part", wallhaven.isAllowedUrl, function() end)
  T.eq(status, "refused")
  T.eq(#stub.calls("http") + #stub.calls("download"), requests, "no request made")
  T.eq(remoteLib.fetchFile("https://w.wallhaven.cc/full/ab/wallhaven-abc123.jpg", "/tmp/y.part", wallhaven.isAllowedUrl, function() end), "started")
end)

-- Store review 1699, round 2: saving into a folder the user owns never replaces a file there.
local function saveCache()
  return cache.new({ root = function() return "/data/cache" end, timers = util.newTimers(function()
    return stub.clock
  end) })
end

local function saves()
  local out = {}
  for _, e in ipairs(stub.calls("run")) do
    if type(e.a) == "table" and e.a[1] == "sh" and string.sub(tostring(e.a[2]), -15) == "scripts/save.sh" then
      table.insert(out, e.a)
    end
  end
  return out
end

T.test("save step: argument list, name split and the name for each counter", function()
  local argv = cache.saveArgv("new", "/s/a b.png", "/f", "a b", "png", "/f/.wallpaper-station-x.tmp", 2)
  T.eq({ argv[1], argv[3], argv[4], argv[5], argv[6], argv[7], argv[8], argv[9] },
    { "sh", "new", "/s/a b.png", "/f", "a b", "png", "/f/.wallpaper-station-x.tmp", "2" })
  T.ok(string.sub(argv[2], -15) == "scripts/save.sh")
  T.eq({ cache.splitName("wallhaven-abc.jpg") }, { "wallhaven-abc", "jpg" })
  T.eq({ cache.splitName("a.b.png") }, { "a.b", "png" })
  T.eq({ cache.splitName("noext") }, { "noext", "" })
  T.eq(cache.savedName("pic", "png", 1), "pic.png")
  T.eq(cache.savedName("pic", "png", 3), "pic-3.png")
  T.eq(cache.savedName("pic", "", 2), "pic-2")
end)

T.test("Keep: a file already saved under the name is returned as is, nothing copied", function()
  stub.reset({})
  local c = saveCache()
  stub.fs["/data/cache/wallhaven/full/abc-x.jpg"] = { content = "new" }
  stub.fs["/save/wallhaven-abc.jpg"] = { content = "saved earlier" }
  local got, existed
  c.copyTo("/data/cache/wallhaven/full/abc-x.jpg", "/save", "wallhaven-abc.jpg", function(p, e)
    got, existed = p, e
  end)
  stub.flush()
  T.eq({ got, existed }, { "/save/wallhaven-abc.jpg", true })
  T.eq(#saves(), 0)
  T.eq(stub.fs["/save/wallhaven-abc.jpg"].content, "saved earlier")
end)

T.test("Keep: a folder with the picture's name is not taken as the saved picture", function()
  stub.reset({})
  local c = saveCache()
  stub.fs["/data/cache/wallhaven/full/abc-x.jpg"] = { content = "new" }
  stub.dirs["/save/wallhaven-abc.jpg"] = true
  local got, existed
  c.copyTo("/data/cache/wallhaven/full/abc-x.jpg", "/save", "wallhaven-abc.jpg", function(p, e)
    got, existed = p, e
  end)
  stub.flush()
  T.eq({ got, existed }, { "/save/wallhaven-abc-2.jpg", false })
  T.eq(stub.fs["/save/wallhaven-abc-2.jpg"].content, "new")
end)

T.test("Keep: a file that appears under the name while copying is kept; the copy goes to -2", function()
  stub.reset({})
  local c = saveCache()
  stub.fs["/data/cache/wallhaven/full/abc-x.jpg"] = { content = "new" }
  stub.onSaveCopy = function()
    stub.fs["/save/wallhaven-abc.jpg"] = { content = "theirs" }
  end
  local got
  c.copyTo("/data/cache/wallhaven/full/abc-x.jpg", "/save", "wallhaven-abc.jpg", function(p)
    got = p
  end)
  stub.flush()
  T.eq(got, "/save/wallhaven-abc-2.jpg")
  T.eq(stub.fs["/save/wallhaven-abc.jpg"].content, "theirs")
  T.eq(stub.fs["/save/wallhaven-abc-2.jpg"].content, "new")
  local argv = saves()[1]
  T.eq({ argv[3], argv[5], argv[6], argv[7], argv[9] }, { "new", "/save", "wallhaven-abc", "jpg", "1" })
  T.ok(string.match(argv[8], "^/save/%.wallpaper%-station%-%x+%.tmp$") ~= nil, "a hidden staging file in the folder: " .. argv[8])
end)

T.test("save: a taken staging name is retried once with another; failures are reported", function()
  stub.reset({})
  local c = saveCache()
  stub.fs["/src.png"] = { content = "x" }
  local got, err
  local function save()
    got, err = "unset", nil
    c.save("/src.png", "/save", "pic", "png", nil, function(p, e)
      got, err = p, e
    end)
    stub.flush()
    stub.flush()
  end
  stub.saveExits = { 3 }
  save()
  T.eq(got, "/save/pic.png", "second staging name worked")
  local list = saves()
  T.ok(list[1][8] ~= list[2][8], "a different staging name the second time")
  stub.saveExits = { 3, 3 }
  save()
  T.eq({ got, err }, { nil, "failed" }, "retried only once")
  stub.saveExits = { 4 }
  save()
  T.eq({ got, err }, { nil, "no_name" })
  save()
  T.eq(got, "/save/pic-2.png")
  T.eq(stub.fs["/save/pic.png"].content, "x")
end)
