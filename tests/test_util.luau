--!nonstrict
local util = T.plugin("lib/util.luau")

-- Runs the quoted string through a real /bin/sh and checks it comes back unchanged.
local function shRoundTrip(value)
  local p = io.popen("printf '%s' " .. util.shellQuote(value))
  local out = p:read("a")
  p:close()
  return out
end

T.test("shellQuote survives spaces, quotes, dollar, newlines, leading dash", function()
  local cases = { "a b", "it's", 'say "hi"', "$HOME", "`id`", "line1\nline2", "-rf", "back\\slash", "" }
  for _, c in ipairs(cases) do
    T.eq(shRoundTrip(c), c, "round trip for " .. c)
  end
end)

T.test("isValidId accepts wallhaven ids and rejects path tricks", function()
  T.ok(util.isValidId("e7jj6r"))
  T.ok(util.isValidId("abc_DEF-1"))
  T.ok(not util.isValidId("../x"))
  T.ok(not util.isValidId("a b"))
  T.ok(not util.isValidId(""))
  T.ok(not util.isValidId("a/b"))
  T.ok(not util.isValidId(string.rep("a", 65)))
  T.ok(not util.isValidId(nil))
end)

T.test("isValidConnector", function()
  T.ok(util.isValidConnector("DP-6"))
  T.ok(util.isValidConnector("HDMI-A-1"))
  T.ok(not util.isValidConnector("DP 6"))
  T.ok(not util.isValidConnector("$(x)"))
end)

T.test("hash is stable and distinct", function()
  T.eq(util.hash("abc"), util.hash("abc"))
  T.ok(util.hash("abc") ~= util.hash("abd"))
  T.eq(#util.hash("/some/long/path/to/a/wallpaper.png"), 16)
end)

T.test("path helpers", function()
  T.eq(util.basename("/a/b/c.JPG"), "c.JPG")
  T.eq(util.extension("/a/b/c.JPG"), "jpg")
  T.eq(util.extension("/a/b/noext"), "")
  T.eq(util.dirname("/a/b/c.jpg"), "/a/b")
  T.eq(util.dirname("/c.jpg"), "/")
  T.eq(util.stem("/a/b/c.tar.gz"), "c.tar")
  T.eq(util.joinPath("/a/", "b"), "/a/b")
  T.eq(util.safeArgPath("-x.png"), "./-x.png")
  T.ok(util.isGif("/x/y.GIF"))
end)

T.test("split and trim", function()
  T.eq(util.split("a,b,,c", ","), { "a", "b", "", "c" })
  T.eq(util.split("", ","), {})
  T.eq(util.trim("  x y \n"), "x y")
end)

T.test("redact hides the secret", function()
  T.eq(util.redact("key=abc123XYZ end", "abc123XYZ"), "key=[redacted] end")
  T.eq(util.redact("key=a.b+c", "a.b+c"), "key=[redacted]")
end)

T.test("formatCountdown and humanBytes", function()
  T.eq(util.formatCountdown(65), "1:05")
  T.eq(util.formatCountdown(3725), "1:02:05")
  T.eq(util.humanBytes(2048), "2 KB")
  T.eq(util.humanBytes(3 * 1024 * 1024), "3 MB")
end)

T.test("ratioMatches within 5 percent", function()
  T.ok(util.ratioMatches(3840, 2160, 2560, 1440))
  T.ok(not util.ratioMatches(1080, 1920, 2560, 1440))
  T.ok(util.ratioMatches(2560, 1080, 2560, 1080))
end)

T.test("timers run in due order and support cancel", function()
  local now = 0
  local timers = util.newTimers(function()
    return now
  end)
  local seen = {}
  timers.after(200, function()
    table.insert(seen, "b")
  end)
  local id = timers.after(100, function()
    table.insert(seen, "x")
  end)
  timers.after(100, function()
    table.insert(seen, "a")
  end, "tag")
  timers.cancel(id)
  now = 150
  timers.tick()
  T.eq(seen, { "a" })
  now = 250
  timers.tick()
  T.eq(seen, { "a", "b" })
  T.eq(timers.pending(), 0)
end)
