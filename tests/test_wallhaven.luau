--!nonstrict
local wallhaven = T.plugin("lib/wallhaven.luau")
local util = T.plugin("lib/util.luau")
local stub = T.stub

local function query(url)
  local q = {}
  for k, v in string.gmatch(string.match(url, "%?(.*)$") or "", "([^&=]+)=([^&]*)") do
    q[k] = noctalia.string.urlDecode(v)
  end
  return q
end

T.test("search url always sends explicit purity and categories", function()
  local q = query(wallhaven.buildSearchUrl({ q = "  ", sorting = "date_added" }))
  T.eq(q.purity, "100")
  T.eq(q.categories, "111")
  T.eq(q.q, nil, "empty query omitted")
  T.eq(q.topRange, nil)
  T.eq(q.page, "1")
end)

T.test("toplist range only with toplist; seed only with random", function()
  local q = query(wallhaven.buildSearchUrl({ sorting = "toplist", topRange = "1w", seed = "abc123" }))
  T.eq(q.topRange, "1w")
  T.eq(q.seed, nil)
  q = query(wallhaven.buildSearchUrl({ sorting = "random", seed = "abc123", page = 3 }))
  T.eq(q.seed, "abc123")
  T.eq(q.page, "3")
  q = query(wallhaven.buildSearchUrl({ sorting = "random", seed = "bad seed!" }))
  T.eq(q.seed, nil, "invalid seed dropped")
end)

T.test("relevance with an empty query shifts the page", function()
  T.eq(query(wallhaven.buildSearchUrl({ sorting = "relevance", q = "", page = 1 })).page, "2")
  T.eq(query(wallhaven.buildSearchUrl({ sorting = "relevance", q = "cats", page = 1 })).page, "1")
end)

T.test("query text is url-encoded and filters validated", function()
  local url = wallhaven.buildSearchUrl({ q = "+anime -cats @user", atleast = "2560x1440", ratios = "16x9,21x9", colors = "#66cccc", resolutions = "x;rm" })
  T.ok(string.find(url, "q=%2Banime%20-cats%20%40user", 1, true) ~= nil, url)
  local q = query(url)
  T.eq(q.atleast, "2560x1440")
  T.eq(q.ratios, "16x9,21x9")
  T.eq(q.colors, nil, "colors must be bare hex")
  T.eq(q.resolutions, nil)
  T.eq(query(wallhaven.buildSearchUrl({ colors = "66CCCC" })).colors, "66cccc")
end)

T.test("purity bits drop NSFW without a key", function()
  T.eq(wallhaven.purityBits({ sfw = true, sketchy = true, nsfw = true }, false), "110")
  T.eq(wallhaven.purityBits({ sfw = true, sketchy = true, nsfw = true }, true), "111")
  T.eq(wallhaven.purityBits({}, true), "100")
  T.eq(wallhaven.purityBits(wallhaven.chipsFromSetting("sfw_sketchy"), true), "110")
end)

T.test("the key only travels in the X-API-Key header", function()
  local secret = "SeCrEtKeY123456"
  local client = wallhaven.newClient({ getKey = function()
    return secret
  end })
  stub.onHttp = function()
    return { ok = true, status = 200, body = T.fixture("wallhaven/search_random.json") }
  end
  client.search({ sorting = "random", seed = "abc123" }, function() end)
  client.details("2elqv9", function() end)
  client.collections(function() end)
  client.collection("someone", 1000, 1, "100", function() end)
  stub.flush()
  local reqs = stub.calls("http")
  T.eq(#reqs, 4)
  for _, r in ipairs(reqs) do
    T.ok(not string.find(r.a.url, secret, 1, true), "key not in url")
    T.ok(util.contains(r.a.headers, "X-API-Key: " .. secret), "key header present")
    T.ok(string.find(r.a.url, "^https://wallhaven%.cc/api/v1/") ~= nil)
  end
  for _, e in ipairs(stub.calls("log")) do
    T.ok(not string.find(tostring(e.a), secret, 1, true), "key not logged")
  end
end)

T.test("no key means no header and no collections request", function()
  local client = wallhaven.newClient({ getKey = function()
    return ""
  end })
  local err
  client.collections(function(_, e)
    err = e
  end)
  T.eq(err, "no_key")
  client.search({}, function() end)
  stub.flush()
  T.eq(stub.calls("http")[1].a.headers, { "Accept: application/json" })
end)

T.test("parses captured search responses and keeps the returned seed", function()
  local parsed = wallhaven.parseSearch(T.fixture("wallhaven/search_random.json"))
  T.eq(#parsed.items, 24)
  T.eq(parsed.seed, "mSc4ks")
  T.ok(parsed.lastPage > 1)
  local it = parsed.items[1]
  T.eq(it.id, "wallhaven:2elqv9")
  T.eq(it.ext, "jpg")
  T.eq(it.width, 1663)
  T.ok(wallhaven.isAllowedUrl(it.url))
  T.ok(wallhaven.isAllowedUrl(it.thumbUrl))
  local top = wallhaven.parseSearch(T.fixture("wallhaven/search_toplist.json"))
  T.eq(top.seed, nil)
  T.eq(top.page, 1)
end)

T.test("rejects bad ids, foreign hosts and odd extensions", function()
  T.eq(wallhaven.itemFromApi({ id = "../x", path = "https://w.wallhaven.cc/full/aa/x.jpg", file_type = "image/jpeg" }), nil)
  T.eq(wallhaven.itemFromApi({ id = "abc", path = "https://evil.example/full/x.jpg", file_type = "image/jpeg" }), nil)
  T.eq(wallhaven.itemFromApi({ id = "abc", path = "http://w.wallhaven.cc/full/x.jpg", file_type = "image/jpeg" }), nil)
  T.eq(wallhaven.itemFromApi({ id = "abc", path = "https://w.wallhaven.cc/full/x.sh", file_type = "text/x-sh" }), nil)
  local odd = wallhaven.itemFromApi({ id = "abc", path = "https://w.wallhaven.cc/full/aa/wallhaven-abc.png", file_type = "image/png", purity = "weird" })
  T.eq(odd.purity, "nsfw", "unknown purity treated as the strictest")
  T.ok(not wallhaven.isAllowedUrl("https://w.wallhaven.cc.evil.com/x"))
end)

T.test("details and collections parsing", function()
  local d = wallhaven.parseDetails(T.fixture("wallhaven/wallpaper_detail.json"))
  T.ok(#d.tags > 0)
  T.eq(d.uploader, "example_uploader")
  T.ok(d.item ~= nil)
  local cols = wallhaven.parseCollections(T.fixture("wallhaven/collections.json"))
  T.eq(#cols, 2)
  T.eq(cols[1].label, "Collection A")
end)

T.test("client-side purity, ratio and resolution filtering", function()
  local items = {
    { id = "a", purity = "sfw", width = 3840, height = 2160 },
    { id = "b", purity = "sketchy", width = 3840, height = 2160 },
    { id = "c", purity = "sfw", width = 1920, height = 1080 },
    { id = "d", purity = "sfw", width = 2560, height = 1080 },
    { id = "e", purity = "sfw", width = 3840, height = 2160, gif = true },
  }
  local out = wallhaven.filterItems(items, {
    purities = wallhaven.allowedPurities("100"), minWidth = 2560, minHeight = 1440,
    ratios = wallhaven.parseRatios("16x9"), includeGifs = false,
  })
  T.eq(#out, 1)
  T.eq(out[1].id, "a")
end)

T.test("429 backs off doubling to ten minutes; 401 pauses until the key changes", function()
  local key = "k1"
  local authErrors = 0
  local client = wallhaven.newClient({
    getKey = function()
      return key
    end,
    onAuthError = function()
      authErrors = authErrors + 1
    end,
  })
  stub.onHttp = function()
    return { ok = true, status = 429, body = "" }
  end
  client.search({}, function() end)
  stub.flush()
  T.eq(client.backoffMs, 30000)
  T.eq(client.blockedReason(), "rate_limited")
  T.eq(wallhaven.nextBackoff(30000), 60000)
  T.eq(wallhaven.nextBackoff(500000), 600000)
  stub.advance(31000)
  stub.onHttp = function()
    return { ok = true, status = 401, body = "" }
  end
  client.search({}, function() end)
  stub.flush()
  T.eq(client.blockedReason(), "auth")
  local err
  client.search({}, function(_, e)
    err = e
  end)
  T.eq(err, "auth", "no request while the key is rejected")
  T.eq(authErrors, 1)
  key = "k2"
  T.eq(client.blockedReason(), nil, "new key unblocks")
end)

T.test("offline mode makes no requests", function()
  local client = wallhaven.newClient({ offline = function()
    return true
  end })
  local err
  client.search({}, function(_, e)
    err = e
  end)
  T.eq(err, "offline")
  T.eq(#stub.calls("http"), 0)
end)

T.test("rate limiter holds requests above 30 per minute", function()
  local lim = wallhaven.newLimiter(30)
  for i = 1, 30 do
    T.ok(lim.take(1000 + i))
  end
  T.ok(not lim.take(2000))
  T.ok(lim.waitMs(2000) > 0)
  T.ok(lim.take(61002))
  local timers = util.newTimers(function()
    return stub.clock
  end)
  local client = wallhaven.newClient({ timers = timers })
  stub.onHttp = function()
    return { ok = true, status = 200, body = '{"data":[],"meta":{}}' }
  end
  for _ = 1, 35 do
    client.search({}, function() end)
  end
  T.eq(#stub.calls("http"), 30)
  stub.advance(61000)
  timers.tick()
  T.eq(#stub.calls("http"), 35)
end)

T.test("details are cached in memory", function()
  local client = wallhaven.newClient({})
  stub.onHttp = function()
    return { ok = true, status = 200, body = T.fixture("wallhaven/wallpaper_detail.json") }
  end
  client.details("abc", function() end)
  stub.flush()
  client.details("abc", function() end)
  stub.flush()
  T.eq(#stub.calls("http"), 1)
end)

T.test("nearest palette color", function()
  T.eq(wallhaven.nearestColor("#65cbcb"), "66cccc")
  T.eq(wallhaven.nearestColor("#010101"), "000000")
  T.eq(#wallhaven.COLORS, 29)
end)
