--!nonstrict
local util = require("./util.luau")
local rotation = require("./rotation.luau")

local M = {}

-- New source kinds (Unsplash, Reddit, daily images) plug in here: an id scheme, a label,
-- and a candidates() that returns item refs from a local index or a fetched pool.
M.KINDS = { "folder", "wallhaven_search", "wallhaven_collection", "picks" }

function M.folderId(path)
  return "folder:" .. util.hash(path)
end

function M.newFolder(path, recursive)
  return { id = M.folderId(path), kind = "folder", path = path, recursive = recursive ~= false, enabled = true, weight = 50 }
end

function M.newSearch(search)
  return {
    id = "search:" .. util.hash((search.name or "") .. "|" .. (search.query or "") .. "|" .. tostring(util.nowMs())),
    kind = "wallhaven_search", name = search.name or search.query or "Search", search = search,
    enabled = true, weight = 50,
  }
end

function M.newCollection(user, collectionId, label)
  return {
    id = "collection:" .. tostring(user) .. ":" .. tostring(collectionId), kind = "wallhaven_collection",
    user = user, collectionId = collectionId, name = label or tostring(collectionId), enabled = true, weight = 50,
  }
end

function M.newPicks()
  return { id = "picks", kind = "picks", name = "Picks", enabled = false, weight = 50 }
end

-- Keeps exactly one folder source per configured library folder (switches preserved) and a
-- single Picks source; other kinds are left alone.
function M.sync(sources, folders, recursive)
  local wanted = {}
  for _, f in ipairs(folders) do
    wanted[M.folderId(f)] = f
  end
  local out, have, hasPicks = {}, {}, false
  for _, s in ipairs(sources or {}) do
    if s.kind == "folder" then
      if wanted[s.id] and not have[s.id] then
        have[s.id] = true
        table.insert(out, s)
      end
    elseif s.kind == "picks" then
      if not hasPicks then
        hasPicks = true
        table.insert(out, s)
      end
    else
      table.insert(out, s)
    end
  end
  for _, f in ipairs(folders) do
    local id = M.folderId(f)
    if not have[id] then
      table.insert(out, M.newFolder(f, recursive))
    end
  end
  if not hasPicks then
    table.insert(out, M.newPicks())
  end
  return out
end

function M.find(sources, id)
  for i, s in ipairs(sources) do
    if s.id == id then
      return s, i
    end
  end
  return nil
end

function M.label(src)
  if src.kind == "folder" then
    return util.basename(src.path)
  end
  return src.name or src.id
end

function M.itemFromLocal(it)
  return {
    id = it.path, kind = "local", path = it.path, width = it.width, height = it.height,
    gif = it.gif == true, color = it.color, thumb = it.thumb, size = it.size, mtime = it.mtime,
  }
end

local function inFolder(path, folder, recursive)
  if recursive then
    return util.startsWith(path, folder .. "/")
  end
  return util.dirname(path) == folder
end

-- ctx: library (items), never (set), includeGifs, purity (rotation purity setting),
-- pools (source id -> list of wallhaven item refs), picks (list of item refs).
function M.candidates(src, ctx)
  local out = {}
  if src.kind == "folder" then
    for _, it in ipairs(ctx.libraryItems or {}) do
      if inFolder(it.path, src.path, src.recursive) and not (ctx.never and ctx.never[it.path])
        and (ctx.includeGifs ~= false or not it.gif) then
        table.insert(out, M.itemFromLocal(it))
      end
    end
  elseif src.kind == "picks" then
    for _, ref in ipairs(ctx.picks or {}) do
      if not (ctx.never and ctx.never[ref.id]) and (ctx.includeGifs ~= false or not ref.gif)
        and rotation.purityAllowed(ctx.purity, ref.purity) then
        table.insert(out, ref)
      end
    end
  else
    for _, ref in ipairs((ctx.pools or {})[src.id] or {}) do
      if not (ctx.never and ctx.never[ref.id]) and (ctx.includeGifs ~= false or not ref.gif)
        and rotation.purityAllowed(ctx.purity, ref.purity) then
        table.insert(out, ref)
      end
    end
  end
  return out
end

function M.needsNetwork(src)
  return src.kind == "wallhaven_search" or src.kind == "wallhaven_collection"
end

return M
