--!nonstrict
local util = require("./util.luau")

local M = {}

M.CATEGORIES = { "thumbs", "wallhaven", "gif-scaled", "crops-tmp", "convert-tmp" }
M.DELETE_BATCH = 25

function M.listArgv(root)
  return { "find", root, "-type", "f", "-printf", "%A@\t%s\t%p\n" }
end

-- Startup cleanup: partial downloads anywhere, and anything left in the temp folders.
function M.cleanupArgv(root)
  return {
    "find", root, "-type", "f", "(",
    "-name", "*.part",
    "-o", "-path", root .. "/crops-tmp/*",
    "-o", "-path", root .. "/convert-tmp/*",
    ")", "-delete",
  }
end

function M.categoryOf(root, path)
  local prefix = util.endsWith(root, "/") and root or (root .. "/")
  if not util.startsWith(path, prefix) then
    return nil
  end
  local first = string.match(string.sub(path, #prefix + 1), "^([^/]+)/")
  if first == nil then
    return "other"
  end
  if util.contains(M.CATEGORIES, first) then
    return first
  end
  return "other"
end

function M.parseListing(stdout, root)
  local files, totals, total = {}, {}, 0
  for _, c in ipairs(M.CATEGORIES) do
    totals[c] = 0
  end
  totals.other = 0
  for line in string.gmatch(stdout or "", "[^\n]+") do
    local atime, size, path = string.match(line, "^([%d%.]+)\t(%d+)\t(/.+)$")
    if path then
      local cat = M.categoryOf(root, path) or "other"
      local bytes = tonumber(size) or 0
      table.insert(files, { path = path, size = bytes, atime = math.floor((tonumber(atime) or 0) * 1000), category = cat })
      totals[cat] = (totals[cat] or 0) + bytes
      total = total + bytes
    end
  end
  return files, totals, total
end

-- Pure LRU decision: oldest access first until the total fits the limit. Protected paths
-- (current, queued, lock screen and their prepared copies) are never chosen.
function M.pruneDecision(files, limitBytes, protected, lastAccess)
  local total = 0
  for _, f in ipairs(files) do
    total = total + f.size
  end
  if total <= limitBytes then
    return {}, total
  end
  local candidates = {}
  for _, f in ipairs(files) do
    -- Only files in the plugin's own subfolders are ever deleted, whatever cache_dir points at.
    if f.category ~= "other" and f.category ~= nil and not (protected and protected[f.path]) then
      table.insert(candidates, f)
    end
  end
  local function accessed(f)
    local own = lastAccess and lastAccess[f.path] or 0
    return math.max(own, f.atime or 0)
  end
  table.sort(candidates, function(a, b)
    local ta, tb = accessed(a), accessed(b)
    if ta == tb then
      return a.path < b.path
    end
    return ta < tb
  end)
  local victims = {}
  for _, f in ipairs(candidates) do
    if total <= limitBytes then
      break
    end
    table.insert(victims, f)
    total = total - f.size
  end
  return victims, total
end

-- Noctalia's texture cache lives as long as the shell and remembers a failed (path, size)
-- for good. Thumbnail and download names would be the same in every session (they hash the
-- source), so a path that was ever asked for while missing (after a cache clear, a deleted
-- cache folder, a test restore) stayed blank on later runs. Names carry this epoch token
-- instead: a new cache folder or a cleared one gets a new token, so new files get new
-- paths Noctalia has never seen.
local epochs = {}

function M.epoch(root)
  local e = epochs[root]
  if e then
    return e
  end
  local file = util.joinPath(root, "epoch")
  local text = noctalia.fileExists(file) and noctalia.readFile(file) or nil
  e = type(text) == "string" and string.match(text, "^(%w+)") or nil
  if e == nil then
    e = util.randomToken(8)
    noctalia.mkdirAll(root)
    noctalia.writeFile(file, e)
  end
  epochs[root] = e
  return e
end

function M.renewEpoch(root)
  epochs[root] = nil
  local file = util.joinPath(root, "epoch")
  if noctalia.fileExists(file) then
    noctalia.removeFile(file)
  end
  return M.epoch(root)
end

-- The epoch file disappears with a deleted cache folder; the next name gets a new token.
function M.checkEpoch(root)
  if epochs[root] and not noctalia.fileExists(util.joinPath(root, "epoch")) then
    epochs[root] = nil
  end
end

function M.keptName(ref)
  if ref.kind == "wallhaven" and util.isValidId(ref.whId) then
    return "wallhaven-" .. ref.whId .. "." .. (ref.ext or util.extension(ref.path or "") or "jpg")
  end
  return util.basename(ref.path or "")
end

-- opts: root(), timers, onChange()
function M.new(opts)
  local self = {
    totals = {},
    total = 0,
    files = {},
    lastAccess = {},
    refreshing = false,
    lastRefreshMs = 0,
  }

  local function root()
    return opts.root()
  end

  function self.dir(category)
    return util.joinPath(root(), category)
  end

  function self.epoch()
    return M.epoch(root())
  end

  function self.ensureDirs()
    noctalia.mkdirAll(root())
    for _, c in ipairs(M.CATEGORIES) do
      noctalia.mkdirAll(self.dir(c))
    end
    -- New dirs follow the umask; only the plugin's own subfolders are made private, so a
    -- cache_dir pointed at a shared folder keeps its permissions.
    local argv = { "chmod", "700" }
    for _, c in ipairs(M.CATEGORIES) do
      table.insert(argv, self.dir(c))
    end
    noctalia.runAsync(argv)
  end

  function self.touch(path)
    if type(path) == "string" then
      self.lastAccess[path] = util.nowMs()
    end
  end

  function self.refresh(cb)
    if self.refreshing then
      if cb then
        cb(false)
      end
      return
    end
    self.refreshing = true
    util.run(M.listArgv(root()), function(res)
      self.refreshing = false
      if res == nil or res.exitCode ~= 0 then
        if cb then
          cb(false)
        end
        return
      end
      M.checkEpoch(root())
      self.files, self.totals, self.total = M.parseListing(res.stdout, root())
      self.lastRefreshMs = util.nowMs()
      if opts.onChange then
        opts.onChange()
      end
      if cb then
        cb(true)
      end
    end, 30000)
  end

  local function deleteInBatches(paths, done)
    local i = 1
    local function step()
      local last = math.min(#paths, i + M.DELETE_BATCH - 1)
      for k = i, last do
        noctalia.removeFile(paths[k])
        self.lastAccess[paths[k]] = nil
      end
      i = last + 1
      if i <= #paths then
        opts.timers.after(0, step, "cache-delete")
      elseif done then
        done()
      end
    end
    if #paths == 0 then
      if done then
        done()
      end
      return
    end
    step()
  end

  function self.prune(limitMb, protected, done)
    self.refresh(function(ok)
      if not ok then
        if done then
          done(0)
        end
        return
      end
      local victims = M.pruneDecision(self.files, (limitMb or 2048) * 1024 * 1024, protected, self.lastAccess)
      local paths = {}
      for _, v in ipairs(victims) do
        table.insert(paths, v.path)
      end
      deleteInBatches(paths, function()
        if #paths > 0 then
          self.refresh()
        end
        if done then
          done(#paths)
        end
      end)
    end)
  end

  -- Image files must not vanish while a UI tree still names them: Noctalia may load a tree
  -- again later (an output change) and then remembers the failure for good. So the epoch is
  -- renewed and onRetire (the UIs drop and re-query their cards) runs first, and the files
  -- go RETIRE_MS later.
  M.RETIRE_MS = 1000
  function self.clear(category, protected, done, onRetire)
    self.refresh(function()
      local paths = {}
      for _, f in ipairs(self.files) do
        if f.category ~= "other" and (category == nil or f.category == category) and not (protected and protected[f.path]) then
          table.insert(paths, f.path)
        end
      end
      local images = category == nil or category == "thumbs" or category == "wallhaven" or category == "gif-scaled"
      if images then
        M.renewEpoch(root())
        if onRetire then
          onRetire()
        end
      end
      local function delete()
        deleteInBatches(paths, function()
          self.refresh()
          if done then
            done(#paths)
          end
        end)
      end
      if images then
        opts.timers.after(M.RETIRE_MS, delete, "cache-retire")
      else
        delete()
      end
    end)
  end

  -- Copies a file into the save folder; cache and library may sit on different filesystems.
  function self.copyTo(src, folder, name, cb)
    noctalia.mkdirAll(folder)
    local dest = util.joinPath(folder, name)
    if noctalia.fileExists(dest) then
      cb(dest, true)
      return
    end
    util.run({ "cp", "-f", "--", src, dest .. ".part" }, function(res)
      if res ~= nil and res.exitCode == 0 and noctalia.renameFile(dest .. ".part", dest) then
        cb(dest, false)
      else
        cb(nil, false)
      end
    end, 60000)
  end

  function self.cleanup()
    noctalia.runAsync(M.cleanupArgv(root()))
  end

  function self.usage()
    return { totals = self.totals, total = self.total, refreshedMs = self.lastRefreshMs }
  end

  return self
end

return M
