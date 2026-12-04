--!nonstrict
-- Test runner. Executed with Lua 5.4+ (`lua tests/run.luau [filter]`); plugin code sticks to the
-- syntax Luau and Lua share, and this runner supplies the host globals through tests/stub.
local scriptPath = arg and arg[0] or "tests/run.luau"
local ROOT = string.match(scriptPath, "^(.*)/tests/[^/]+$") or "."
local PLUGIN = ROOT .. "/wallpaper-station"

local function readAll(path)
  local f = io.open(path, "rb")
  if f == nil then
    return nil
  end
  local s = f:read("a")
  f:close()
  return s
end

local function dirOf(path)
  return string.match(path, "^(.*)/[^/]+$") or "."
end

local function normalize(path)
  local parts = {}
  for part in string.gmatch(path, "[^/]+") do
    if part == ".." then
      table.remove(parts)
    elseif part ~= "." then
      table.insert(parts, part)
    end
  end
  local prefix = string.sub(path, 1, 1) == "/" and "/" or ""
  return prefix .. table.concat(parts, "/")
end

local cache = {}
local loadModule

local function makeEnv(dir, extra)
  local env = setmetatable({}, { __index = _G })
  env.require = function(rel)
    assert(type(rel) == "string" and (string.sub(rel, 1, 2) == "./" or string.sub(rel, 1, 3) == "../"),
      "require path must be relative: " .. tostring(rel))
    assert(string.sub(rel, -5) == ".luau", "require path must end in .luau: " .. rel)
    return loadModule(normalize(dir .. "/" .. rel))
  end
  for k, v in pairs(extra or {}) do
    env[k] = v
  end
  return env
end

loadModule = function(path, fresh)
  if not fresh and cache[path] ~= nil then
    return cache[path]
  end
  local src = readAll(path)
  assert(src ~= nil, "cannot read " .. path)
  local chunk, err = load(src, "@" .. path, "t", makeEnv(dirOf(path)))
  assert(chunk, err)
  local value = chunk()
  assert(value ~= nil, path .. " returned nil")
  if not fresh then
    cache[path] = value
  end
  return value
end

-- Loads an entry script (core.luau etc.) into its own global environment, like the host does.
local function loadEntry(path, extraGlobals)
  local src = readAll(path)
  assert(src ~= nil, "cannot read " .. path)
  local env = makeEnv(dirOf(path), extraGlobals)
  local chunk, err = load(src, "@" .. path, "t", env)
  assert(chunk, err)
  chunk()
  return env
end

local stub = loadModule(normalize(ROOT .. "/tests/stub/noctalia.luau"))
_G.noctalia = stub.noctalia
_G.ui = stub.ui

local function parseDefaults(toml)
  local defaults = {}
  local blocks = {}
  local text = "\n" .. toml .. "\n[["
  local pos = 1
  while true do
    local s, e = string.find(text, "\n%[%[setting%]%]", pos)
    if s == nil then
      break
    end
    local nextStart = string.find(text, "\n%[", e + 1)
    table.insert(blocks, string.sub(text, e + 1, (nextStart or #text) - 1))
    pos = e + 1
  end
  for _, block in ipairs(blocks) do
    local key = string.match(block, '\nkey%s*=%s*"([^"]+)"')
    local raw = string.match(block, "\ndefault%s*=%s*([^\n]+)")
    if key and raw then
      local value
      if string.match(raw, '^"') then
        value = string.match(raw, '^"(.-)"')
      elseif raw == "true" or raw == "false" then
        value = raw == "true"
      elseif string.match(raw, "^%[") then
        value = {}
        for s in string.gmatch(raw, '"([^"]*)"') do
          table.insert(value, s)
        end
      else
        value = tonumber(raw)
      end
      defaults[key] = value
    end
  end
  return defaults
end

stub.defaults = parseDefaults(readAll(PLUGIN .. "/plugin.toml"))
stub.pluginDir = PLUGIN
stub.pluginFiles = { ["plugin.toml"] = readAll(PLUGIN .. "/plugin.toml") }

local T = { passed = 0, failed = 0, failures = {}, current = "" }

local function fmt(v)
  if type(v) == "table" then
    return stub.noctalia.json.encode(v) or tostring(v)
  end
  return tostring(v)
end

local function deepEq(a, b)
  if type(a) ~= type(b) then
    return false
  end
  if type(a) ~= "table" then
    return a == b
  end
  for k, v in pairs(a) do
    if not deepEq(v, b[k]) then
      return false
    end
  end
  for k in pairs(b) do
    if a[k] == nil then
      return false
    end
  end
  return true
end

function T.eq(actual, expected, msg)
  if not deepEq(actual, expected) then
    error((msg or "values differ") .. "\n    expected: " .. fmt(expected) .. "\n    actual:   " .. fmt(actual), 2)
  end
end

function T.ok(cond, msg)
  if not cond then
    error(msg or "expected truthy", 2)
  end
end

function T.near(actual, expected, tolerance, msg)
  if math.abs(actual - expected) > tolerance then
    error((msg or "not near") .. ": " .. tostring(actual) .. " vs " .. tostring(expected), 2)
  end
end

local filter = arg and arg[1]

function T.test(name, fn)
  local full = T.current .. ": " .. name
  if filter and not string.find(full, filter, 1, true) then
    return
  end
  stub.reset()
  local ok, err = xpcall(fn, debug.traceback)
  if ok then
    T.passed = T.passed + 1
  else
    T.failed = T.failed + 1
    table.insert(T.failures, full .. "\n  " .. tostring(err))
  end
end

T.stub = stub
T.plugin = function(rel)
  return loadModule(normalize(PLUGIN .. "/" .. rel))
end
T.fresh = function(rel)
  return loadModule(normalize(PLUGIN .. "/" .. rel), true)
end
-- Forgets every loaded plugin module, so the next entry loads them again, as a new host VM
-- would (module-level values such as the cache root are worked out again).
T.unloadPlugin = function()
  local prefix = normalize(PLUGIN) .. "/"
  for path in pairs(cache) do
    if string.sub(path, 1, #prefix) == prefix then
      cache[path] = nil
    end
  end
end
T.pluginDir = function()
  return normalize(PLUGIN)
end
T.entry = function(rel, globals)
  return loadEntry(normalize(PLUGIN .. "/" .. rel), globals)
end
T.fixture = function(rel)
  return readAll(ROOT .. "/tests/fixtures/" .. rel)
end
T.readFile = readAll
T.ROOT = ROOT
T.PLUGIN = PLUGIN

local listing = io.popen('ls "' .. ROOT .. '/tests"')
local files = {}
for line in listing:lines() do
  if string.match(line, "^test_.*%.luau$") then
    table.insert(files, line)
  end
end
listing:close()
table.sort(files)

for _, file in ipairs(files) do
  T.current = file
  local env = makeEnv(ROOT .. "/tests", { T = T })
  local src = readAll(ROOT .. "/tests/" .. file)
  local chunk, err = load(src, "@tests/" .. file, "t", env)
  if not chunk then
    T.failed = T.failed + 1
    table.insert(T.failures, file .. ": " .. err)
  else
    local ok, runErr = xpcall(chunk, debug.traceback)
    if not ok then
      T.failed = T.failed + 1
      table.insert(T.failures, file .. " (load): " .. tostring(runErr))
    end
  end
end

for _, f in ipairs(T.failures) do
  print("FAIL " .. f)
end
print(string.format("%d passed, %d failed", T.passed, T.failed))
os.exit(T.failed == 0 and 0 or 1)
