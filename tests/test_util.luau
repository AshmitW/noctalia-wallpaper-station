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

T.test("jobs run in slices, one per tick, and report failures", function()
  local stub = T.stub
  local timers = util.newTimers(function()
    return stub.clock
  end)
  local jobs = util.newJobs(timers, { sliceSteps = 100 })
  local done, seen = nil, 0
  jobs.start("count", function()
    for _ = 1, 1000 do
      seen = seen + 1
      jobs.step(1)
    end
  end, function(ok)
    done = ok
  end)
  T.eq(seen, 100, "the first slice runs right away and stops at the step allowance")
  local ticks = 0
  while done == nil and ticks < 50 do
    stub.advance(50)
    timers.tick()
    ticks = ticks + 1
  end
  stub.advance(50)
  T.eq(done, true)
  T.eq(seen, 1000)
  T.eq(ticks, 10, "one slice per tick")
  local failed
  jobs.start("broken", function()
    error("boom")
  end, function(ok, err)
    failed = { ok, err }
  end)
  T.eq(failed[1], false, "runs right away when no slice ran this tick")
  T.ok(string.find(tostring(failed[2]), "boom", 1, true) ~= nil)
  stub.advance(50)
  local first, second = 0, 0
  jobs.start("q", function()
    for _ = 1, 1000 do
      first = first + 1
      jobs.step(1)
    end
  end)
  jobs.start("q", function()
    second = 1
  end)
  jobs.drain()
  T.eq(first, 100, "a job with the same key replaces the running one")
  T.eq(second, 1)
  jobs.step(1)
  stub.advance(50)
  local order = {}
  jobs.start("a", function()
    table.insert(order, "a")
  end, function()
    jobs.start("b", function()
      table.insert(order, "b")
    end)
  end)
  T.eq(order, { "a" }, "a job started from another's done waits for the next tick")
  stub.advance(50)
  timers.tick()
  T.eq(order, { "a", "b" })
end)

T.test("Q5: Color sort works for items loaded without a cached hue and puts colourless items last", function()
  local library = T.plugin("lib/library.luau")
  local items = {
    { path = "/p/a.jpg", color = nil },
    { path = "/p/b.jpg", color = "#ff0000" },
    { path = "/p/c.jpg", color = nil, hueFor = nil, hue = nil },
    { path = "/p/d.jpg", color = "#0000ff" },
  }
  local out = library.query(items, { sort = "color" })
  T.eq(#out, 4)
  T.ok(out[1].color ~= nil and out[2].color ~= nil, "coloured first")
  T.eq(out[3].color, nil)
  T.eq(out[4].color, nil)
end)

T.test("R5: one warning reads '1 warning'", function()
  local selftest = T.plugin("lib/selftest.luau")
  T.eq(selftest.summarize({ { ok = true }, { warn = true } }).summary, "1 passed, 1 warning, 0 failed")
  T.eq(selftest.summarize({ { warn = true }, { warn = true } }).summary, "0 passed, 2 warnings, 0 failed")
end)
