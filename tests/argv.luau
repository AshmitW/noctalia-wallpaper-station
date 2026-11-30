--!nonstrict
-- Prints the argv a plugin builder produces, one argument per line followed by a NUL-free
-- end marker, so tests/media.sh can execute exactly what the plugin would run.
-- Usage: lua tests/argv.luau <builder> <args...>
local scriptPath = arg and arg[0] or "tests/argv.luau"
local ROOT = string.match(scriptPath, "^(.*)/tests/[^/]+$") or "."

local function readAll(path)
  local f = assert(io.open(path, "rb"))
  local s = f:read("a")
  f:close()
  return s
end

local cache = {}
local function loadModule(path)
  if cache[path] then
    return cache[path]
  end
  local dir = string.match(path, "^(.*)/[^/]+$")
  local env = setmetatable({}, { __index = _G })
  env.require = function(rel)
    local parts = {}
    for part in string.gmatch(dir .. "/" .. rel, "[^/]+") do
      if part == ".." then
        table.remove(parts)
      elseif part ~= "." then
        table.insert(parts, part)
      end
    end
    local prefix = string.sub(dir, 1, 1) == "/" and "/" or ""
    return loadModule(prefix .. table.concat(parts, "/"))
  end
  local chunk = assert(load(readAll(path), "@" .. path, "t", env))
  cache[path] = chunk()
  return cache[path]
end

local stub = loadModule(ROOT .. "/tests/stub/noctalia.luau")
_G.noctalia = stub.noctalia

local builders = {
  thumb = function(a)
    return loadModule(ROOT .. "/wallpaper-station/lib/library.luau").thumbArgv(a[1], a[2], tonumber(a[3]))
  end,
  gifscale = function(a)
    return loadModule(ROOT .. "/wallpaper-station/lib/convert.luau").gifScaleArgv(a[1], a[2], tonumber(a[3]), tonumber(a[4]))
  end,
  convert = function(a)
    return loadModule(ROOT .. "/wallpaper-station/lib/convert.luau").convertArgv({
      input = a[1], output = a[2], start = tonumber(a[3]), length = tonumber(a[4]), fps = tonumber(a[5]),
      width = tonumber(a[6]), height = tonumber(a[7]), progress = a[8], dither = a[9], loopSmooth = a[10] == "1",
    })
  end,
  crop = function(a)
    return loadModule(ROOT .. "/wallpaper-station/lib/convert.luau").cropArgv(a[1], a[2], {
      x = tonumber(a[3]), y = tonumber(a[4]), w = tonumber(a[5]), h = tonumber(a[6]),
    }, tonumber(a[7]), tonumber(a[8]))
  end,
  probe = function(a)
    return loadModule(ROOT .. "/wallpaper-station/lib/convert.luau").probeArgv(a[1])
  end,
}

local name = arg[1]
local rest = {}
for i = 2, #arg do
  rest[i - 1] = arg[i]
end
local argv = builders[name](rest)
for _, v in ipairs(argv) do
  io.write(v, "\n")
end
