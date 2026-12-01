--!nonstrict
local util = require("./util.luau")

local M = {}

M.RATIO_TOLERANCE = 0.05

-- API 56 has no pixelWidth/pixelHeight, so pixel size is the logical size times the
-- integer wl_output scale.
function M.normalize(raw)
  local list = {}
  for _, o in ipairs(raw or {}) do
    if type(o) == "table" and util.isValidConnector(o.name) then
      local scale = tonumber(o.scale) or 1
      local w = math.floor((tonumber(o.width) or 0) * scale + 0.5)
      local h = math.floor((tonumber(o.height) or 0) * scale + 0.5)
      table.insert(list, {
        name = o.name,
        description = o.description or "",
        width = w,
        height = h,
        logicalWidth = tonumber(o.width) or 0,
        logicalHeight = tonumber(o.height) or 0,
        scale = scale,
        focused = o.focused == true,
        x = tonumber(o.x) or 0,
        y = tonumber(o.y) or 0,
      })
    end
  end
  table.sort(list, function(a, b)
    if a.x == b.x then
      return a.name < b.name
    end
    return a.x < b.x
  end)
  return list
end

function M.current()
  return M.normalize(noctalia.outputs())
end

function M.byName(list, name)
  for _, o in ipairs(list) do
    if o.name == name then
      return o
    end
  end
  return nil
end

function M.largest(list)
  local best = nil
  for _, o in ipairs(list) do
    if best == nil or o.width * o.height > best.width * best.height then
      best = o
    end
  end
  return best
end

function M.colorSource(list, setting)
  if type(setting) == "string" and setting ~= "" and M.byName(list, setting) ~= nil then
    return setting
  end
  local big = M.largest(list)
  return big and big.name or nil
end

-- Palette generation follows the last applied wallpaper, so the color source goes last.
function M.applyOrder(names, colorSource)
  local out = {}
  local hasSource = false
  for _, n in ipairs(names) do
    if n == colorSource then
      hasSource = true
    else
      table.insert(out, n)
    end
  end
  if hasSource then
    table.insert(out, colorSource)
  end
  return out
end

function M.names(list)
  local out = {}
  for _, o in ipairs(list) do
    table.insert(out, o.name)
  end
  return out
end

function M.fits(item, output, tolerance)
  if item == nil or output == nil or not item.width or not item.height then
    return false
  end
  return util.ratioMatches(item.width, item.height, output.width, output.height, tolerance or M.RATIO_TOLERANCE)
end

-- 2 = ratio within tolerance and at least the output's resolution, 1 = ratio only,
-- 0 = unknown size or different ratio (still usable with crop fill).
function M.fitScore(item, output)
  if not M.fits(item, output) then
    return 0
  end
  if item.width >= output.width and item.height >= output.height then
    return 2
  end
  return 1
end

-- Unknown size (a file the scan found but nothing has measured yet): could be either
-- orientation, so it ranks after every known fit but before a known wrong orientation.
M.UNKNOWN_FIT = -0.5

-- fitScore, with -1 for the opposite orientation (portrait on a landscape output), so
-- rotation can leave those for last.
function M.orientedFit(item, output)
  if item ~= nil and output ~= nil and output.width and (tonumber(item.width) == nil or tonumber(item.height) == nil) then
    return M.UNKNOWN_FIT
  end
  local score = M.fitScore(item, output)
  if score > 0 or item == nil or output == nil or not item.width or not item.height or not output.width then
    return score
  end
  local itemPortrait = item.height > item.width
  local outPortrait = output.height > output.width
  if itemPortrait ~= outPortrait and item.width ~= item.height then
    return -1
  end
  return 0
end

M.STANDARD_RATIOS = { { 16, 9 }, { 16, 10 }, { 21, 9 }, { 32, 9 }, { 48, 9 }, { 4, 3 }, { 5, 4 }, { 3, 2 }, { 9, 16 }, { 10, 16 }, { 9, 18 } }

-- Wallhaven only knows common ratios; 1366x768 or 3440x1440 map to the closest one.
function M.standardRatio(w, h)
  if not w or not h or h == 0 then
    return nil
  end
  local r = w / h
  local best, bestD = nil, math.huge
  for _, s in ipairs(M.STANDARD_RATIOS) do
    local d = math.abs(r - s[1] / s[2]) / (s[1] / s[2])
    if d < bestD then
      best, bestD = s, d
    end
  end
  if bestD > 0.05 then
    return nil
  end
  return string.format("%dx%d", best[1], best[2])
end

function M.ratioParam(list)
  local seen, out = {}, {}
  for _, o in ipairs(list) do
    local key = M.standardRatio(o.width, o.height)
    if key then
      if not seen[key] then
        seen[key] = true
        table.insert(out, key)
      end
    end
  end
  return table.concat(out, ",")
end

function M.gcd(a, b)
  a, b = math.floor(a or 0), math.floor(b or 0)
  while b ~= 0 do
    a, b = b, a % b
  end
  return a
end

function M.resolutionLabel(o)
  return string.format("%dx%d", o.width, o.height)
end

return M
