--!nonstrict
local util = require("./util.luau")
local deps = require("./deps.luau")
local renderer = require("./renderer.luau")
local wallhaven = require("./wallhaven.luau")

local M = {}

-- Pure: report summary from a list of checks.
function M.summarize(checks)
  local ok, warn, fail = 0, 0, 0
  for _, c in ipairs(checks) do
    if c.ok then
      ok = ok + 1
    elseif c.warn then
      warn = warn + 1
    else
      fail = fail + 1
    end
  end
  return { ok = ok, warn = warn, fail = fail, total = #checks,
    summary = string.format("%d passed, %d warnings, %d failed", ok, warn, fail) }
end

-- Runs every check; network and awww checks are asynchronous. done(report).
function M.run(core, done)
  local checks = {}
  local pending = 0
  local finished = false
  local tr = util.tr

  local function add(name, ok, detail, warn)
    table.insert(checks, { name = name, ok = ok == true, warn = (not ok) and warn == true or nil, detail = detail })
  end

  local function maybeFinish()
    if pending > 0 or finished then
      return
    end
    finished = true
    local s = M.summarize(checks)
    local report = { checks = checks, summary = s.summary, at = util.nowMs(), failed = s.fail }
    core.selftestReport = report
    for _, c in ipairs(checks) do
      util.log(string.format("wallpaper-station selftest: %s %s %s", c.ok and "ok  " or (c.warn and "warn" or "FAIL"), c.name, c.detail or ""))
    end
    if s.fail > 0 then
      noctalia.notifyError(tr("notify.selftest_title"), s.summary)
    else
      noctalia.notify(tr("notify.selftest_title"), s.summary)
    end
    core.markDirty()
    if done then
      done(report)
    end
  end

  local found = deps.detect()
  local missing = {}
  for _, tool in ipairs(deps.TOOLS) do
    if not found[tool] then
      table.insert(missing, tool)
    end
  end
  add("dependencies", #missing == 0, #missing == 0 and "all found" or ("missing: " .. table.concat(missing, ", ")), found.find == true)

  local probe = util.joinPath(core.cacheDir(), ".selftest")
  noctalia.mkdirAll(core.cacheDir())
  local wrote = noctalia.writeFile(probe, "ok")
  if wrote then
    noctalia.removeFile(probe)
  end
  add("cache writable", wrote == true, core.cacheDir())

  local issue = core.state.loadIssue
  add("state file", issue == nil or issue == "empty", issue and ("load: " .. issue) or "valid", issue == "corrupt")

  local list = core.outputsList()
  local names = {}
  for _, o in ipairs(list) do
    table.insert(names, string.format("%s %dx%d", o.name, o.width, o.height))
  end
  add("outputs", #list > 0, table.concat(names, ", "))

  add("compositor events", core.compositor.subscribed == true, tostring(noctalia.compositor.name()), not core.compositor.supported)

  local conflict = noctalia.getSetting("wallpaper.automation.enabled") == true and core.cfg("rotation_enabled") == true
  add("noctalia rotation", not conflict, conflict and tr("notify.conflict_howto") or "no conflict", true)

  if core.rendererMode() ~= "noctalia" then
    pending = pending + 1
    noctalia.runAsync(renderer.queryArgv(), function(res)
      pending = pending - 1
      local state = core.renderer.daemon.state
      local up = res ~= nil and res.exitCode == 0
      add("awww namespace", up or state ~= "ready", up and "reachable" or ("not running (" .. tostring(state) .. ")"), not up)
      maybeFinish()
    end, 3000)
  else
    add("awww namespace", true, "renderer is noctalia")
  end

  if core.client.blockedReason() == "offline" then
    add("wallhaven", false, "offline mode", true)
  else
    pending = pending + 1
    local hasKey = core.client.key() ~= ""
    local url = hasKey and (wallhaven.BASE .. "/collections") or (wallhaven.BASE .. "/search?purity=100&categories=111&page=1")
    core.client.get(url, function(body, err)
      pending = pending - 1
      if body ~= nil then
        add("wallhaven", true, hasKey and "reachable, key accepted" or "reachable, no key")
      else
        add("wallhaven", false, tostring(err), err ~= "auth")
      end
      maybeFinish()
    end)
  end

  maybeFinish()
end

return M
