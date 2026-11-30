--!nonstrict
local util = require("./util.luau")
local store = require("./store.luau")

local M = {}

M.BATCH_LINES = 200
M.THUMB_JOBS = 2
M.INDEX_SCHEMA = 1
M.HUE_BUCKETS = 12

-- Pure: one ffmpeg pass writes the WebP thumbnail and, through showinfo on a 1x1 planar
-- copy, logs the average color as text on stderr.
function M.thumbArgv(src, dest, size)
  local box = math.floor(size)
  return {
    "ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "info", "-y",
    "-i", util.safeArgPath(src),
    "-filter_complex",
    string.format("[0:v]select=eq(n\\,0),split=2[a][b];[a]scale=%d:%d:force_original_aspect_ratio=decrease:flags=lanczos[t];[b]scale=1:1:flags=area,format=gbrp,showinfo[c]", box, box),
    "-map", "[t]", "-frames:v", "1", "-c:v", "libwebp", "-quality", "80", "-f", "webp", dest,
    "-map", "[c]", "-frames:v", "1", "-f", "null", "-",
  }
end

function M.parseFfmpegInfo(stderr)
  local info = {}
  if type(stderr) ~= "string" then
    return info
  end
  local w, h = string.match(stderr, "Stream #0:%d+[^\n]-: Video: [^\n]-, (%d+)x(%d+)")
  if w then
    info.width, info.height = tonumber(w), tonumber(h)
  end
  -- gbrp planes are ordered G, B, R.
  local g, b, r = string.match(stderr, "mean:%[(%d+) (%d+) (%d+)%]")
  if g then
    info.color = string.format("#%02x%02x%02x", tonumber(r), tonumber(g), tonumber(b))
  end
  return info
end

function M.parseScanLine(line)
  local mtime, size, path = string.match(line, "^([%d%.]+)\t(%d+)\t(/.+)$")
  if mtime == nil then
    return nil
  end
  return { path = path, mtime = math.floor(tonumber(mtime) or 0), size = tonumber(size) or 0 }
end

function M.hexToRgb(hex)
  local r, g, b = string.match(hex or "", "^#(%x%x)(%x%x)(%x%x)$")
  if r == nil then
    return nil
  end
  return tonumber(r, 16), tonumber(g, 16), tonumber(b, 16)
end

-- Hue bucket 1..HUE_BUCKETS, or 0 for low-saturation (gray/black/white) colors.
function M.hueBucket(hex)
  local r, g, b = M.hexToRgb(hex)
  if r == nil then
    return nil
  end
  r, g, b = r / 255, g / 255, b / 255
  local max, min = math.max(r, g, b), math.min(r, g, b)
  local delta = max - min
  if max < 0.12 or delta / math.max(max, 0.0001) < 0.18 then
    return 0
  end
  local hue
  if max == r then
    hue = ((g - b) / delta) % 6
  elseif max == g then
    hue = (b - r) / delta + 2
  else
    hue = (r - g) / delta + 4
  end
  hue = hue * 60
  return (math.floor((hue + 15) / (360 / M.HUE_BUCKETS)) % M.HUE_BUCKETS) + 1
end

function M.bucketColor(bucket)
  if bucket == 0 then
    return "#808080"
  end
  local hue = (bucket - 1) * (360 / M.HUE_BUCKETS)
  local c, x = 0.85, 0.85 * (1 - math.abs((hue / 60) % 2 - 1))
  local r, g, b
  if hue < 60 then
    r, g, b = c, x, 0
  elseif hue < 120 then
    r, g, b = x, c, 0
  elseif hue < 180 then
    r, g, b = 0, c, x
  elseif hue < 240 then
    r, g, b = 0, x, c
  elseif hue < 300 then
    r, g, b = x, 0, c
  else
    r, g, b = c, 0, x
  end
  local m = 0.1
  return string.format("#%02x%02x%02x", math.floor((r + m) * 255), math.floor((g + m) * 255), math.floor((b + m) * 255))
end

function M.orientation(item)
  if not item.width or not item.height then
    return nil
  end
  local r = item.width / item.height
  if r > 1.05 then
    return "landscape"
  elseif r < 0.95 then
    return "portrait"
  end
  return "square"
end

-- Tags are the folder names between the library root and the file.
function M.tagsFor(path, roots)
  for _, root in ipairs(roots) do
    local prefix = util.endsWith(root, "/") and root or (root .. "/")
    if util.startsWith(path, prefix) then
      local rel = string.sub(path, #prefix + 1)
      local parts = util.split(rel, "/")
      table.remove(parts)
      return parts, root
    end
  end
  return {}, nil
end

local function lowerName(item)
  item.lname = item.lname or string.lower(util.basename(item.path))
  return item.lname
end

-- Hue buckets and random keys are cached on the item; comparators run thousands of times.
local function hueOf(item)
  if item.hueFor ~= item.color then
    item.hueFor = item.color
    item.hue = M.hueBucket(item.color) or 99
  end
  return item.hue
end

local function randomKey(item, seed)
  if item.rseed ~= seed then
    item.rseed = seed
    item.rkey = util.hash(seed .. item.path)
  end
  return item.rkey
end

-- Pure query over index items. opts: type ("still"|"gif"), includeGifs, orientation,
-- folder, favoritesOnly + favorites set, never set, text, hue, sort, seed, lastUsed.
function M.query(items, opts)
  opts = opts or {}
  local text = opts.text and string.lower(util.trim(opts.text)) or ""
  local out = {}
  for _, it in ipairs(items) do
    local keep = true
    if opts.never and opts.never[it.path] and not opts.showNever then
      keep = false
    elseif opts.includeGifs == false and it.gif then
      keep = false
    elseif opts.type == "still" and it.gif then
      keep = false
    elseif opts.type == "gif" and not it.gif then
      keep = false
    elseif opts.favoritesOnly and not (opts.favorites and opts.favorites[it.path]) then
      keep = false
    elseif opts.folder and opts.folder ~= "" and not util.startsWith(it.path, opts.folder .. "/") then
      keep = false
    elseif opts.orientation and opts.orientation ~= "" and M.orientation(it) ~= opts.orientation then
      keep = false
    elseif opts.hue ~= nil and hueOf(it) ~= opts.hue then
      keep = false
    elseif text ~= "" then
      local hay = lowerName(it) .. " " .. string.lower(table.concat(it.tags or {}, " "))
      keep = string.find(hay, text, 1, true) ~= nil
    end
    if keep then
      table.insert(out, it)
    end
  end
  local sort = opts.sort or "name"
  if sort == "name" then
    table.sort(out, function(a, b)
      return lowerName(a) < lowerName(b)
    end)
  elseif sort == "date" then
    table.sort(out, function(a, b)
      if a.mtime == b.mtime then
        return a.path < b.path
      end
      return a.mtime > b.mtime
    end)
  elseif sort == "recent" then
    local used = opts.lastUsed or {}
    table.sort(out, function(a, b)
      local ua, ub = used[a.path] or 0, used[b.path] or 0
      if ua == ub then
        return a.path < b.path
      end
      return ua > ub
    end)
  elseif sort == "color" then
    for _, it in ipairs(out) do
      hueOf(it)
    end
    table.sort(out, function(a, b)
      local ha, hb = a.hue, b.hue
      if ha == hb then
        return a.path < b.path
      end
      return ha < hb
    end)
  elseif sort == "random" then
    local seed = opts.seed or ""
    for _, it in ipairs(out) do
      randomKey(it, seed)
    end
    table.sort(out, function(a, b)
      return a.rkey < b.rkey
    end)
  end
  return out
end

function M.new(opts)
  local self = {
    items = {},
    byPath = {},
    roots = {},
    scanning = false,
    scanError = nil,
    lastScanMs = 0,
    thumbQueue = {},
    thumbQueued = {},
    thumbRunning = 0,
    onChange = opts.onChange,
    timers = opts.timers,
    cacheDir = opts.cacheDir,
    dataDir = opts.dataDir,
    thumbSize = opts.thumbSize or 400,
    canThumb = opts.canThumb,
    version = 0,
    -- Changes only when the item list changes (load, scan) or when the periodic index save
    -- folds in new colors and sizes; thumbnail progress alone does not invalidate queries.
    listVersion = 0,
  }

  local function indexPath()
    return util.joinPath(self.dataDir, "library.json")
  end

  function self.thumbPath(item)
    return util.joinPath(self.cacheDir(), "thumbs/" .. util.hash(item.path .. "|" .. tostring(item.mtime) .. "|" .. tostring(self.thumbSize)) .. ".webp")
  end

  local function touch()
    self.version = self.version + 1
    if self.onChange then
      self.onChange()
    end
  end

  function self.load()
    local data = store.readJson(indexPath())
    if type(data) == "table" and data.schema == M.INDEX_SCHEMA and type(data.items) == "table" then
      self.items = {}
      self.byPath = {}
      for _, it in ipairs(data.items) do
        if type(it) == "table" and type(it.path) == "string" then
          table.insert(self.items, it)
          self.byPath[it.path] = it
        end
      end
      self.lastScanMs = tonumber(data.scannedMs) or 0
    end
    self.listVersion = self.listVersion + 1
    touch()
  end

  function self.save()
    local compact = {}
    for _, it in ipairs(self.items) do
      table.insert(compact, {
        path = it.path, mtime = it.mtime, size = it.size, gif = it.gif, width = it.width,
        height = it.height, color = it.color, tags = it.tags, thumb = it.thumb,
      })
    end
    return store.writeJson(indexPath(), { schema = M.INDEX_SCHEMA, scannedMs = self.lastScanMs, items = compact })
  end

  function self.setRoots(roots)
    self.roots = roots
  end

  local function finishScan(parsed)
    local fresh, byPath = {}, {}
    for _, rec in ipairs(parsed) do
      local old = self.byPath[rec.path]
      local it
      if old and old.mtime == rec.mtime and old.size == rec.size then
        it = old
      else
        it = { path = rec.path, mtime = rec.mtime, size = rec.size }
      end
      it.gif = util.isGif(rec.path)
      it.tags = M.tagsFor(rec.path, self.roots)
      if not byPath[it.path] then
        byPath[it.path] = it
        table.insert(fresh, it)
      end
    end
    self.items = fresh
    self.byPath = byPath
    self.scanning = false
    self.lastScanMs = util.nowMs()
    self.save()
    self.listVersion = self.listVersion + 1
    touch()
  end

  -- Parses the scan file a batch of lines per timer tick to stay inside the callback budget.
  local function parseIncrementally(text, done)
    local iter = string.gmatch(text, "[^\n]+")
    local parsed = {}
    local function step()
      for _ = 1, M.BATCH_LINES do
        local line = iter()
        if line == nil then
          done(parsed)
          return
        end
        local rec = M.parseScanLine(line)
        if rec then
          table.insert(parsed, rec)
        end
      end
      self.timers.after(0, step, "scan-parse")
    end
    step()
  end

  function self.scan(params, done)
    done = done or function() end
    if self.scanning then
      done(false, "busy")
      return
    end
    local folders = {}
    for _, f in ipairs(params.folders or {}) do
      if util.isAbsolute(f) then
        table.insert(folders, f)
      end
    end
    self.setRoots(folders)
    if #folders == 0 then
      self.items, self.byPath = {}, {}
      touch()
      done(true)
      return
    end
    self.scanning = true
    self.scanError = nil
    touch()
    local out = util.joinPath(self.cacheDir(), "library-scan.tsv")
    noctalia.mkdirAll(self.cacheDir())
    local argv = { "sh", util.joinPath(noctalia.pluginDir() or ".", "scripts/scan.sh"), out, params.recursive and "1" or "0", table.concat(params.formats or {}, ",") }
    for _, f in ipairs(folders) do
      table.insert(argv, f)
    end
    util.run(argv, function(res)
      if res == nil or res.exitCode ~= 0 then
        self.scanning = false
        self.scanError = res and util.trim(res.stderr or "") or "scan failed"
        touch()
        done(false, self.scanError)
        return
      end
      local accepted = noctalia.readFileAsync(out, function(text, err)
        if text == nil then
          self.scanning = false
          self.scanError = err or "cannot read scan output"
          touch()
          done(false, self.scanError)
          return
        end
        parseIncrementally(text, function(parsed)
          finishScan(parsed)
          done(true)
        end)
      end)
      if not accepted then
        self.scanning = false
        self.scanError = "read queue full"
        touch()
        done(false, self.scanError)
      end
    end, 60000)
  end

  local pumpThumbs

  local function runThumb(item)
    local dest = self.thumbPath(item)
    local tmp = dest .. ".part"
    self.thumbRunning = self.thumbRunning + 1
    util.run(M.thumbArgv(item.path, tmp, self.thumbSize), function(res)
      self.thumbRunning = self.thumbRunning - 1
      self.thumbQueued[item.path] = nil
      if res ~= nil and res.exitCode == 0 and noctalia.fileExists(tmp) then
        noctalia.renameFile(tmp, dest)
        local info = M.parseFfmpegInfo(res.stderr)
        item.thumb = dest
        item.width = info.width or item.width
        item.height = info.height or item.height
        item.color = info.color or item.color
      else
        item.thumbFailed = true
        if noctalia.fileExists(tmp) then
          noctalia.removeFile(tmp)
        end
      end
      self.dirtyIndex = true
      touch()
      pumpThumbs()
    end, 60000)
  end

  pumpThumbs = function()
    while self.thumbRunning < M.THUMB_JOBS and #self.thumbQueue > 0 do
      local item = table.remove(self.thumbQueue, 1)
      if item.thumb == nil or not noctalia.fileExists(item.thumb) then
        runThumb(item)
      else
        self.thumbQueued[item.path] = nil
      end
    end
  end

  -- Visible items go to the front of the queue; background work appends.
  function self.requestThumb(item, urgent)
    if item == nil or item.thumbFailed or self.thumbQueued[item.path] then
      return
    end
    if self.canThumb ~= nil and not self.canThumb() then
      return
    end
    if item.thumb ~= nil and noctalia.fileExists(item.thumb) then
      return
    end
    self.thumbQueued[item.path] = true
    noctalia.mkdirAll(util.joinPath(self.cacheDir(), "thumbs"))
    if urgent then
      table.insert(self.thumbQueue, 1, item)
    else
      table.insert(self.thumbQueue, item)
    end
    pumpThumbs()
  end

  function self.backfill(limit)
    local n = 0
    for _, it in ipairs(self.items) do
      if n >= (limit or 50) then
        break
      end
      if it.thumb == nil and not it.thumbFailed and not self.thumbQueued[it.path] then
        self.requestThumb(it, false)
        n = n + 1
      end
    end
    return n
  end

  -- Thumbnail results arrive one by one; saving the whole index each time would cost a
  -- full encode per thumbnail, so saves are spaced out unless forced.
  function self.flushIndex(force)
    if self.dirtyIndex and (force or util.nowMs() - (self.lastSaveMs or 0) > 30000) then
      self.dirtyIndex = false
      self.lastSaveMs = util.nowMs()
      self.save()
      self.listVersion = self.listVersion + 1
    end
  end

  function self.get(path)
    return self.byPath[path]
  end

  return self
end

return M
