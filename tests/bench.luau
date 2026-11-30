--!nonstrict
-- Rough timings of the heaviest single calls on a 5000-item library, to compare with the
-- host's 25 ms per-call budget. Lua 5.5 timings; Luau is usually in the same range.
-- Usage: lua tests/run.luau bench   (runs as part of the suite when named test_*; here it is
-- loaded directly) or: lua tests/bench.luau
local scriptPath = arg and arg[0] or "tests/bench.luau"
local ROOT = string.match(scriptPath, "^(.*)/tests/[^/]+$") or "."

local function readAll(p)
  local f = assert(io.open(p, "rb"))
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
    return loadModule("/" .. table.concat(parts, "/"))
  end
  cache[path] = assert(load(readAll(path), "@" .. path, "t", env))()
  return cache[path]
end

local abs = io.popen("cd '" .. ROOT .. "' && pwd"):read("l")
local stub = loadModule(abs .. "/tests/stub/noctalia.luau")
_G.noctalia = stub.noctalia
_G.ui = stub.ui
local library = loadModule(abs .. "/wallpaper-station/lib/library.luau")
local rotation = loadModule(abs .. "/wallpaper-station/lib/rotation.luau")
local sources = loadModule(abs .. "/wallpaper-station/lib/sources.luau")

local N = 5000
local items = {}
for i = 1, N do
  table.insert(items, {
    path = string.format("/home/u/Pictures/Wallpapers/%s/img%05d.jpg", i % 7 == 0 and "Wuwa" or "Misc", i),
    mtime = i * 37 % 10007, size = 1000, width = 2560, height = 1440,
    color = string.format("#%02x%02x%02x", i % 256, (i * 7) % 256, (i * 13) % 256), tags = { "Misc" },
  })
end

local function time(label, fn, reps)
  reps = reps or 5
  local best = math.huge
  for _ = 1, reps do
    local t = os.clock()
    fn()
    best = math.min(best, os.clock() - t)
  end
  print(string.format("%-40s %7.2f ms", label, best * 1000))
end

time("library.query sort=name (5000)", function()
  for _, it in ipairs(items) do
    it.lname = nil
  end
  library.query(items, { sort = "name" })
end)
time("library.query sort=name, cached names", function()
  library.query(items, { sort = "name" })
end)
time("library.query sort=date", function()
  library.query(items, { sort = "date" })
end)
time("library.query sort=color", function()
  library.query(items, { sort = "color" })
end)
time("library.query text filter", function()
  library.query(items, { text = "wuwa" })
end)
time("library.query sort=random", function()
  library.query(items, { sort = "random", seed = "abc" })
end)
local src = sources.newFolder("/home/u/Pictures/Wallpapers", true)
time("sources.candidates folder (5000)", function()
  sources.candidates(src, { libraryItems = items })
end)
local mem = rotation.newMemory({}, 500)
for i = 1, 500 do
  mem.push(items[i].path)
end
local cands = sources.candidates(src, { libraryItems = items })
time("rotation.pickItem with fit + memory", function()
  rotation.pickItem(cands, { memory = mem, fit = function()
    return 2
  end })
end)
local lines = {}
for i = 1, 200 do
  lines[i] = "1700000000.1\t12345\t" .. items[i].path
end
local text = table.concat(lines, "\n")
time("scan parse batch (200 lines)", function()
  for line in string.gmatch(text, "[^\n]+") do
    library.parseScanLine(line)
  end
end)
