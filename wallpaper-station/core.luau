--!nonstrict
local util = require("./lib/util.luau")
local store = require("./lib/store.luau")
local ipc = require("./lib/ipc.luau")
local deps = require("./lib/deps.luau")
local outputs = require("./lib/outputs.luau")
local compositorLib = require("./lib/compositor.luau")
local rendererLib = require("./lib/renderer.luau")
local libraryLib = require("./lib/library.luau")
local stationLib = require("./lib/station.luau")
local sourcesLib = require("./lib/sources.luau")

local SETTING_KEYS = {
  "default_layout", "renderer", "include_gifs", "awww_transition", "awww_transition_duration",
  "awww_transition_fps", "awww_filter", "optimize_gifs", "pause_gifs_fullscreen", "rotation_enabled",
  "interval_minutes", "scope", "color_source_output", "pause_fullscreen", "no_repeat_size",
  "rotation_purity", "library_folders", "recursive", "rescan_hours", "formats", "api_key", "cache_dir",
  "cache_max_mb", "prefetch_count", "history_size", "auto_save", "save_folder", "debug_logging",
  "dry_run", "card_size", "strip_position",
}

local function cfg(key)
  return noctalia.getConfig(key)
end

local function snapshot()
  local s = {}
  for _, k in ipairs(SETTING_KEYS) do
    local v = cfg(k)
    s[k] = type(v) == "table" and noctalia.json.encode(v) or v
  end
  return s
end

local settings = snapshot()
local state = store.new(noctalia.pluginDataDir(), "state.json")
state.load()
if state.loadIssue == "corrupt" or state.loadIssue == "newer" then
  util.log("wallpaper-station: state file " .. state.loadIssue .. ", starting fresh")
end

local timers = util.newTimers()
local features = {}
local core = {}

local function cacheDir()
  return util.expand(cfg("cache_dir") or "~/.cache/wallpaper-station")
end

local function outputsList()
  return outputs.current()
end

local function rendererMode()
  return deps.effectiveRenderer(cfg("renderer"), features)
end

local function publish(key, value)
  noctalia.state.set(key, value)
end

local function refreshDeps()
  local found = deps.detect()
  features = deps.evaluate(found, {
    compositor = noctalia.compositor.name(),
    apiKey = cfg("api_key"),
    offline = noctalia.getSetting("shell.offline_mode") == true,
  })
  publish("deps", { found = found, features = features, renderer = rendererMode(), compositor = noctalia.compositor.name() })
end

refreshDeps()
util.configureLog(cfg("debug_logging"), cfg("api_key"))

local library = libraryLib.new({
  timers = timers,
  cacheDir = cacheDir,
  dataDir = noctalia.pluginDataDir(),
  thumbSize = math.floor((cfg("card_size") or 200) * 2),
  canThumb = function()
    return features.thumbnails ~= nil and features.thumbnails.ok
  end,
  onChange = function()
    core.libraryChanged = true
  end,
})
library.load()

local renderer = rendererLib.new({
  host = noctalia,
  timers = timers,
  config = function()
    return {
      mode = rendererMode(),
      filter = cfg("awww_filter"),
      transition = cfg("awww_transition"),
      duration = cfg("awww_transition_duration"),
      fps = cfg("awww_transition_fps"),
    }
  end,
  dryRun = function()
    return cfg("dry_run") == true
  end,
  outputs = function()
    return outputs.names(outputsList())
  end,
  prepare = function(output, file, cb)
    if core.prepareGifFor then
      core.prepareGifFor(output, file, cb)
    else
      cb(file)
    end
  end,
  notifyError = function(title, body)
    core.notifyError(title, body)
  end,
  onChange = function()
    core.publishStatus()
  end,
})

local compositor = compositorLib.new({
  timers = timers,
  canQuery = noctalia.commandExists("hyprctl"),
  onChange = function(any)
    renderer.setGifPaused(any and cfg("pause_gifs_fullscreen") == true)
    core.publishStatus()
  end,
})

local station = stationLib.new({
  cfg = cfg,
  store = state,
  library = library,
  renderer = renderer,
  compositor = compositor,
  timers = timers,
  publish = publish,
  outputsList = outputsList,
  rendererMode = rendererMode,
  pools = {},
  onPublish = function()
    core.publishStatus()
  end,
})
core.station = station
core.library = library
core.renderer = renderer
core.compositor = compositor
core.state = state
core.timers = timers
core.cacheDir = cacheDir

local lastErrorNotifyMs = 0
function core.notifyError(title, body)
  if util.nowMs() - lastErrorNotifyMs < 60000 then
    util.log("wallpaper-station: " .. tostring(title) .. ": " .. tostring(body))
    return
  end
  lastErrorNotifyMs = util.nowMs()
  noctalia.notifyError(title, body)
end

function core.publishStatus()
  local st = station.statusView()
  st.renderer = rendererMode()
  st.rendererSetting = cfg("renderer")
  st.awww = renderer.status()
  st.fullscreen = compositor.isFullscreen()
  st.compositorSupported = compositor.supported
  st.scanning = library.scanning
  st.scanError = library.scanError
  st.libraryCount = #library.items
  st.drawnBy = {}
  for _, o in ipairs(outputsList()) do
    st.drawnBy[o.name] = renderer.drawnBy(o.name)
  end
  publish("status", st)
  local current = {}
  for name, ref in pairs(state.data.current) do
    current[name] = ref
  end
  publish("current", current)
  publish("history", state.data.history)
end

function core.rescan(done)
  local folders = {}
  for _, f in ipairs(cfg("library_folders") or {}) do
    table.insert(folders, util.expand(f))
  end
  library.scan({ folders = folders, recursive = cfg("recursive"), formats = cfg("formats") }, function(ok, err)
    if ok then
      state.data.lastRescanMs = util.nowMs()
      state.markDirty()
      station.refill()
    else
      util.log("wallpaper-station: scan failed: " .. tostring(err))
    end
    core.publishStatus()
    if done then
      done(ok, err)
    end
  end)
  core.publishStatus()
end

-- Rescan at startup only when a library folder's mtime changed since the last scan.
local function foldersChanged()
  local changed = false
  local mt = state.data.folderMtimes or {}
  for _, f in ipairs(cfg("library_folders") or {}) do
    local path = util.expand(f)
    local info = noctalia.fileInfo(path)
    local m = info and info.mtime or 0
    if mt[path] ~= m then
      changed = true
      mt[path] = m
    end
  end
  state.data.folderMtimes = mt
  state.markDirty()
  return changed
end

local handlers = {}
core.handlers = handlers

local function currentRef(output)
  local name = output or outputs.colorSource(outputsList(), cfg("color_source_output"))
  return state.data.current[name], name
end

handlers.next = function(args)
  station.next(args.output)
end
handlers.prev = function(args)
  station.prev(args.output)
end
handlers.pause = function()
  station.setPaused(true)
end
handlers.resume = function()
  station.setPaused(false)
end
handlers["toggle-pause"] = function()
  station.setPaused(not state.data.rotation.paused)
end
handlers.preset = function(args)
  station.setPreset(args.preset)
end
handlers["cycle-preset"] = function()
  station.cyclePreset()
end
handlers.rescan = function()
  core.rescan()
end
handlers.favorite = function(args)
  local ref = currentRef(args.output)
  if ref then
    state.data.favorites[ref.id] = not state.data.favorites[ref.id] or nil
    state.markDirty()
    core.publishStatus()
  end
end
handlers.never = function(args)
  local ref = currentRef(args.output)
  if ref then
    state.data.never[ref.id] = true
    state.markDirty()
    station.next(args.output)
  end
end
handlers.apply = function(args)
  if args.kind == "file" then
    local path = util.expand(args.path)
    local item = library.get(path)
    local ref = item and sourcesLib.itemFromLocal(item) or { id = path, kind = "local", path = path, gif = util.isGif(path) }
    station.applyItem(ref, args.output)
  elseif core.applyRemote then
    core.applyRemote(args.id, args.output)
  end
end

local function runParsed(parsed)
  if not ipc.dispatch(handlers, parsed) then
    util.log("wallpaper-station: verb not handled: " .. tostring(parsed.verb))
  end
end

function onIpc(event, payload)
  local parsed, err = ipc.parse(event, payload)
  if parsed == nil then
    util.log("wallpaper-station: ignored IPC: " .. tostring(err))
    return
  end
  runParsed(parsed)
end

local seenCommands = {}
local seenOrder = {}
noctalia.state.watch("cmd", function(cmd)
  local parsed = ipc.parseCommand(cmd)
  if parsed == nil or parsed.id == nil or seenCommands[parsed.id] then
    return
  end
  seenCommands[parsed.id] = true
  table.insert(seenOrder, parsed.id)
  if #seenOrder > 200 then
    seenCommands[table.remove(seenOrder, 1)] = nil
  end
  runParsed(parsed)
end)

function onChangeNotificationAction(id, refId)
  if id == "keep" and handlers.keep then
    handlers.keep({})
  elseif id == "skip" then
    station.next(nil)
  elseif id == "open" then
    for _, ref in pairs(state.data.current) do
      if ref.id == refId and ref.path then
        noctalia.revealPath(ref.path)
        return
      end
    end
  end
end

function onConflictAction(id)
  if id == "howto" then
    noctalia.notify(util.tr("notify.conflict_title"), util.tr("notify.conflict_howto"))
  elseif id == "settings" then
    noctalia.openSettings()
  end
end

local lastRescanCheck = 0
local FAST_MS, SLOW_MS = 50, 1000
local currentInterval = SLOW_MS

function update()
  timers.tick()
  station.tick()
  local now = util.nowMs()
  if now - lastRescanCheck > 60000 then
    lastRescanCheck = now
    local hours = cfg("rescan_hours") or 0
    if hours > 0 and now - (state.data.lastRescanMs or 0) > hours * 3600000 and not library.scanning then
      core.rescan()
    end
    station.checkConflict()
  end
  if core.libraryChanged then
    core.libraryChanged = false
    if core.onLibraryChanged then
      core.onLibraryChanged()
    end
  end
  library.flushIndex()
  state.flush()
  local want = (timers.pending() > 0 and timers.nextDue() ~= nil and timers.nextDue() - now < SLOW_MS) and FAST_MS or SLOW_MS
  if want ~= currentInterval then
    currentInterval = want
    noctalia.setUpdateInterval(want)
  end
end

function onConfigChanged()
  local fresh = snapshot()
  local changed = {}
  for _, k in ipairs(SETTING_KEYS) do
    if fresh[k] ~= settings[k] then
      changed[k] = true
    end
  end
  settings = fresh
  util.configureLog(cfg("debug_logging"), cfg("api_key"))
  refreshDeps()
  if changed.card_size then
    library.thumbSize = math.floor((cfg("card_size") or 200) * 2)
  end
  station.onConfigChanged(changed)
  if changed.library_folders or changed.recursive or changed.formats then
    core.rescan()
  end
  if changed.renderer then
    renderer.reconcile(core.configuredWallpapers())
  end
  if changed.pause_gifs_fullscreen then
    renderer.setGifPaused(compositor.isFullscreen() and cfg("pause_gifs_fullscreen") == true)
  end
  if core.onConfigChanged then
    core.onConfigChanged(changed)
  end
  core.publishStatus()
end

function onOutputsChanged()
  station.queues = {}
  station.refill()
  core.publishStatus()
end

function onSuspend()
  station.onSuspend()
  state.flush()
end

function onResume()
  local action = station.onResume()
  util.debug("resume: " .. action)
  compositor.requery()
end

function onExit(_signal, reason)
  renderer.shutdown(reason)
  library.flushIndex()
  state.flush()
end

function core.configuredWallpapers()
  local current = {}
  for _, o in ipairs(outputsList()) do
    current[o.name] = noctalia.wallpaperPath(o.name)
  end
  return current
end

noctalia.setUpdateInterval(SLOW_MS)
station.start()
compositor.start()
renderer.reconcile(core.configuredWallpapers())
if #library.items == 0 or foldersChanged() then
  core.rescan()
end
core.publishStatus()

-- Exposed for tests; the host ignores extra globals.
wallpaperStation = core
