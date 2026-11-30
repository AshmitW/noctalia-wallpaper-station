--!nonstrict
local util = require("./lib/util.luau")
local store = require("./lib/store.luau")
local ipc = require("./lib/ipc.luau")
local deps = require("./lib/deps.luau")

local state = store.new(noctalia.pluginDataDir(), "state.json")
state.load()

local timers = util.newTimers()
local handlers = {}

local function cfg(key)
  return noctalia.getConfig(key)
end

local function refreshDeps()
  local found = deps.detect()
  local features = deps.evaluate(found, {
    compositor = noctalia.compositor.name(),
    apiKey = cfg("api_key"),
    offline = noctalia.getSetting("shell.offline_mode") == true,
  })
  noctalia.state.set("deps", { found = found, features = features, renderer = deps.effectiveRenderer(cfg("renderer"), features) })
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
noctalia.state.watch("cmd", function(cmd)
  local parsed = ipc.parseCommand(cmd)
  if parsed == nil or parsed.id == nil or seenCommands[parsed.id] then
    return
  end
  seenCommands[parsed.id] = true
  runParsed(parsed)
end)

function update()
  timers.tick()
  state.flush()
end

function onConfigChanged()
  util.configureLog(cfg("debug_logging"), cfg("api_key"))
  refreshDeps()
end

function onExit(_signal, _reason)
  state.flush()
end

util.configureLog(cfg("debug_logging"), cfg("api_key"))
noctalia.setUpdateInterval(1000)
refreshDeps()
