--!nonstrict
-- Recording stand-in for the host globals. Every side effect lands in `stub.log` in order so
-- tests can assert call sequences; async work is queued and released with `stub.flush()`.
local json = require("./json.luau")

local stub = {}

function stub.reset(opts)
  opts = opts or {}
  stub.log = {}
  stub.queue = {}
  stub.fs = {}
  stub.dirs = {}
  stub.onSaveCopy = nil
  stub.saveExits = nil
  stub.clock = opts.clock or 1000000
  stub.config = {}
  stub.env = {}
  stub.defaults = opts.defaults or stub.defaults or {}
  stub.settings = {}
  stub.commands = {}
  stub.outputsList = opts.outputs or {
    { name = "DP-6", description = "main", width = 2560, height = 1440, x = 0, y = 0, scale = 1, focused = true },
    { name = "DP-5", description = "side", width = 1920, height = 1080, x = 2560, y = 0, scale = 1, focused = false },
  }
  stub.state = {}
  stub.watchers = {}
  stub.notifications = {}
  stub.wallpapers = {}
  stub.surfaces = {}
  stub.compositorName = "hyprland"
  stub.subscriptions = {}
  stub.onRun = function(_argv)
    return { exitCode = 0, stdout = "", stderr = "", timedOut = false }
  end
  stub.onHttp = function(_req)
    return { ok = true, status = 200, body = "{}" }
  end
  stub.onDownload = function(_url, _dest)
    return true
  end
  stub.onImageHttp = nil
  stub.holdImages = nil
  stub.refuseImages = 0
end

local function record(kind, a, b, c)
  table.insert(stub.log, { kind = kind, a = a, b = b, c = c })
end

function stub.calls(kind)
  local out = {}
  for _, e in ipairs(stub.log) do
    if kind == nil or e.kind == kind then
      table.insert(out, e)
    end
  end
  return out
end

-- Flushes queued async callbacks, including ones queued while flushing, up to a limit.
function stub.flush(limit)
  limit = limit or 1000
  local n = 0
  while #stub.queue > 0 and n < limit do
    local item = table.remove(stub.queue, 1)
    item()
    n = n + 1
  end
  return n
end

function stub.advance(ms)
  stub.clock = stub.clock + ms
end

local function argvString(cmd)
  if type(cmd) == "table" then
    return table.concat(cmd, " ")
  end
  return cmd
end

stub.argvString = argvString

local function fileOf(path)
  return stub.fs[path]
end

local noctalia = {}

noctalia.json = { encode = json.encode, decode = json.decode }
noctalia.string = {
  trim = function(s)
    return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
  end,
  urlEncode = function(s)
    return (string.gsub(s, "[^%w%-_%.~]", function(c)
      return string.format("%%%02X", string.byte(c))
    end))
  end,
  urlDecode = function(s)
    return (string.gsub(s, "%%(%x%x)", function(h)
      return string.char(tonumber(h, 16))
    end))
  end,
}

function noctalia.log(msg)
  record("log", msg)
end
function noctalia.getConfig(key)
  local v = stub.config[key]
  if v == nil then
    v = stub.defaults[key]
  end
  return v
end
function noctalia.getSetting(path)
  return stub.settings[path]
end
function noctalia.getColor(role)
  return "#336699"
end
function noctalia.nowMs()
  return stub.clock
end
function noctalia.setUpdateInterval(ms)
  stub.updateInterval = ms
end
function noctalia.commandExists(name)
  return stub.commands[name] == true
end
function noctalia.expandPath(p)
  if string.sub(p, 1, 2) == "~/" then
    return "/home/test" .. string.sub(p, 2)
  elseif p == "~" then
    return "/home/test"
  end
  return p
end
function noctalia.getenv(name)
  return stub.env and stub.env[name] or nil
end
function noctalia.outputs()
  return stub.outputsList
end
function noctalia.focusedOutputName()
  for _, o in ipairs(stub.outputsList) do
    if o.focused then
      return o.name
    end
  end
  return nil
end
function noctalia.setWallpaper(a, b)
  if b == nil then
    record("setWallpaper", "*", a)
    for _, o in ipairs(stub.outputsList) do
      stub.wallpapers[o.name] = a
    end
  else
    record("setWallpaper", a, b)
    stub.wallpapers[a] = b
  end
end
function noctalia.setWallpaperEnabled(out, enabled)
  record("setWallpaperEnabled", out, enabled)
  stub.surfaces[out] = enabled
end
function noctalia.wallpaperPath(out)
  return stub.wallpapers[out]
end
function noctalia.wallpaperDirectory()
  return "/home/test/Pictures/Wallpapers"
end
function noctalia.notify(title, body, options)
  record("notify", title, body, options)
  table.insert(stub.notifications, { title = title, body = body, options = options })
end
function noctalia.notifyError(title, body, options)
  record("notifyError", title, body, options)
  table.insert(stub.notifications, { title = title, body = body, options = options, error = true })
end
function noctalia.openPath(p)
  record("openPath", p)
end
function noctalia.revealPath(p)
  record("revealPath", p)
end
function noctalia.copyToClipboard(text, mime)
  record("copyToClipboard", text, mime)
  return true
end
function noctalia.openSettings()
  record("openSettings")
end
function noctalia.togglePanel(id)
  record("togglePanel", id)
end
function noctalia.tr(key, subst)
  if subst then
    local parts = {}
    for k, v in pairs(subst) do
      table.insert(parts, k .. "=" .. tostring(v))
    end
    table.sort(parts)
    return key .. "{" .. table.concat(parts, ",") .. "}"
  end
  return key
end
function noctalia.trp(key, count, subst)
  return key .. "#" .. tostring(count)
end
function noctalia.pluginDataDir()
  return "/data"
end
function noctalia.pluginDir()
  return stub.pluginDir or "/plugin"
end

-- scripts/save.sh, with the script's rules (tests/save_test.sh checks the real one):
-- exclusive staging, copy, then the first name nothing has from the start counter, never
-- replacing; replace mode replaces a file but never a folder. stub.onSaveCopy(argv) runs
-- between the copy and the publish, where another program could create the name.
function stub.runSave(argv)
  local mode, src, dir, stem, ext, staging, start = argv[3], argv[4], argv[5], argv[6], argv[7], argv[8], argv[9]
  -- stub.saveExits: exit codes to answer with first, one per call (3 staging taken, 4 no name).
  if stub.saveExits and #stub.saveExits > 0 then
    return { exitCode = table.remove(stub.saveExits, 1), stdout = "", stderr = "" }
  end
  local function taken(p)
    return stub.fs[p] ~= nil or stub.dirs[p] == true
  end
  if taken(staging) then
    return { exitCode = 3, stdout = "", stderr = "" }
  end
  local f = stub.fs[src]
  if f == nil then
    return { exitCode = 1, stdout = "", stderr = "cat: " .. tostring(src) .. ": No such file or directory" }
  end
  if stub.onSaveCopy then
    stub.onSaveCopy(argv)
  end
  local dot = (ext ~= nil and ext ~= "") and ("." .. ext) or ""
  local function copy()
    return { content = f.content, size = f.size, mtime = stub.clock / 1000 }
  end
  if mode == "replace" then
    local target = dir .. "/" .. stem .. dot
    if stub.dirs[target] then
      return { exitCode = 1, stdout = "", stderr = "mv: cannot overwrite directory" }
    end
    stub.fs[target] = copy()
    return { exitCode = 0, stdout = "1\n", stderr = "" }
  end
  for n = tonumber(start) or 1, 1000 do
    local name = dir .. "/" .. stem .. (n == 1 and "" or ("-" .. n)) .. dot
    if not taken(name) then
      stub.fs[name] = copy()
      return { exitCode = 0, stdout = tostring(n) .. "\n", stderr = "" }
    end
  end
  return { exitCode = 4, stdout = "", stderr = "" }
end

local function isSave(cmd)
  return type(cmd) == "table" and cmd[1] == "sh" and type(cmd[2]) == "string" and string.sub(cmd[2], -15) == "scripts/save.sh"
end

function noctalia.runAsync(cmd, cb, timeout)
  record("run", cmd, timeout)
  local result
  if isSave(cmd) then
    result = stub.runSave(cmd)
  else
    result = stub.onRun(cmd)
  end
  if cb == nil then
    return true
  end
  if result ~= nil then
    table.insert(stub.queue, function()
      cb(result)
    end)
  else
    stub.pending = stub.pending or {}
    table.insert(stub.pending, { cmd = cmd, cb = cb })
  end
  return true
end
function noctalia.runStream(cmd, onLine)
  record("runStream", cmd)
  return true
end
function noctalia.processMatches(cb, ...)
  table.insert(stub.queue, function()
    cb(false)
  end)
  return true
end

function noctalia.http(req, cb)
  -- Image downloads (Wallhaven's image hosts) are fetched with http by the plugin; here they
  -- behave like the download stub: stub.onDownload decides, the body is "downloaded".
  local host = type(req) == "table" and string.match(tostring(req.url), "^https://([^/]+)/")
  if host == "w.wallhaven.cc" or host == "th.wallhaven.cc" then
    record("download", req.url, req)
    -- A test can make the host refuse the next n image requests (at its request limit).
    if (stub.refuseImages or 0) > 0 then
      stub.refuseImages = stub.refuseImages - 1
      return false
    end
    -- A test can hold image downloads open: each held entry is finished with f(true or false).
    if stub.holdImages then
      table.insert(stub.holdImages, function(ok)
        cb(ok and { ok = true, status = 200, body = "jpg" } or { ok = false, status = 0, body = "" })
      end)
      return true
    end
    local res = stub.onImageHttp and stub.onImageHttp(req) or nil
    if res == nil then
      local ok = stub.onDownload(req.url, nil)
      res = ok and { ok = true, status = 200, body = "downloaded" } or { ok = false, status = 0, body = "" }
    end
    table.insert(stub.queue, function()
      cb(res)
    end)
    return true
  end
  record("http", req)
  local res = stub.onHttp(req)
  table.insert(stub.queue, function()
    cb(res)
  end)
  return true
end
function noctalia.download(url, dest, cb)
  record("download", url, dest)
  local ok = stub.onDownload(url, dest)
  table.insert(stub.queue, function()
    if ok then
      stub.fs[dest] = { content = "downloaded", mtime = stub.clock / 1000 }
    end
    cb(ok)
  end)
  return true
end

function noctalia.readFile(path)
  local f = fileOf(path)
  -- Plugin-relative paths (plugin.toml) read the real plugin files.
  if f == nil and type(path) == "string" and string.sub(path, 1, 1) ~= "/" and stub.pluginFiles and stub.pluginFiles[path] then
    return stub.pluginFiles[path]
  end
  if f == nil then
    return nil, "not found"
  end
  return f.content
end
function noctalia.readFileAsync(path, cb)
  local f = fileOf(path)
  table.insert(stub.queue, function()
    if f then
      cb(f.content, nil)
    else
      cb(nil, "not found")
    end
  end)
  return true
end
function noctalia.writeFile(path, content)
  record("writeFile", path)
  stub.fs[path] = { content = content, mtime = stub.clock / 1000 }
  return true
end
function noctalia.mkdirAll(path)
  record("mkdirAll", path)
  stub.dirs[path] = true
  return true
end
function noctalia.removeFile(path)
  record("removeFile", path)
  stub.fs[path] = nil
  return true
end
function noctalia.renameFile(from, to)
  record("renameFile", from, to)
  if stub.fs[from] == nil then
    return false, "missing"
  end
  stub.fs[to] = stub.fs[from]
  stub.fs[from] = nil
  return true
end
function noctalia.fileExists(path)
  return stub.fs[path] ~= nil or stub.dirs[path] == true
end
function noctalia.fileInfo(path)
  local f = stub.fs[path]
  if f then
    return { size = f.size or #(f.content or ""), mtime = f.mtime or 0, isDir = false }
  end
  if stub.dirs[path] then
    return { size = 0, mtime = 0, isDir = true }
  end
  return nil, "not found"
end
function noctalia.listDir(path)
  local out = {}
  local prefix = path .. "/"
  for p in pairs(stub.fs) do
    if string.sub(p, 1, #prefix) == prefix and not string.find(string.sub(p, #prefix + 1), "/", 1, true) then
      table.insert(out, string.sub(p, #prefix + 1))
    end
  end
  table.sort(out)
  return out
end

noctalia.state = {
  set = function(key, value)
    local copy = json.decode(json.encode(value) or "null")
    stub.state[key] = copy
    for _, fn in ipairs(stub.watchers[key] or {}) do
      fn(copy)
    end
  end,
  get = function(key)
    return stub.state[key]
  end,
  watch = function(key, fn)
    stub.watchers[key] = stub.watchers[key] or {}
    table.insert(stub.watchers[key], fn)
  end,
}

noctalia.compositor = {
  name = function()
    return stub.compositorName
  end,
  subscribe = function(options, cb)
    if stub.compositorName ~= "hyprland" and stub.compositorName ~= "niri" then
      return nil
    end
    table.insert(stub.subscriptions, cb)
    return #stub.subscriptions
  end,
  unsubscribe = function(id)
    stub.subscriptions[id] = nil
    return true
  end,
}

noctalia.layer = {
  show = function(id)
    record("layer.show", id)
  end,
  hide = function(id)
    record("layer.hide", id)
  end,
  configure = function(id, props)
    record("layer.configure", id, props)
  end,
}

function stub.emit(event, data)
  for _, cb in pairs(stub.subscriptions) do
    cb(event, data)
  end
end

local function node(kind)
  return function(props, children)
    return { type = kind, props = props or {}, children = children or {} }
  end
end

local ui = {}
for _, k in ipairs({ "column", "row", "scroll", "dragSource", "dropZone", "box", "label", "fillLabel", "markdown",
  "glyph", "image", "pixelStream", "colorPicker", "separator", "spacer", "progress", "ring", "button", "graph",
  "input", "select", "slider", "toggle" }) do
  ui[k] = node(k)
end

-- Entry-kind globals. Each records into the log; panel/layer keep the last rendered tree.
function stub.entryGlobals(kind)
  local g = {}
  g.panel = {
    render = function(tree)
      stub.lastTree = tree
      stub.renders = (stub.renders or 0) + 1
    end,
    close = function()
      record("panel.close")
    end,
    openContextMenu = function(req)
      record("panel.openContextMenu", req)
      return stub.contextMenuOk == true
    end,
    setWantsSecondTicks = function() end,
    setNeedsFrameTick = function(v)
      stub.frameTick = v
    end,
  }
  g.layer = {
    render = function(tree)
      stub.lastTree = tree
      stub.renders = (stub.renders or 0) + 1
    end,
    setNeedsFrameTick = function(v)
      stub.frameTick = v
    end,
    outputName = function()
      return "DP-6"
    end,
  }
  g.barWidget = {
    setText = function(t)
      stub.barText = t
    end,
    setGlyph = function(n)
      stub.barGlyph = n
    end,
    setTooltip = function(t)
      stub.barTooltip = t
    end,
    outputName = function()
      return "DP-6"
    end,
    isVertical = function()
      return false
    end,
  }
  g.shortcut = {
    setLabel = function(l)
      stub.tileLabel = l
    end,
    setIcon = function() end,
    setActive = function(a)
      stub.tileActive = a
    end,
    setEnabled = function(e)
      stub.tileEnabled = e
    end,
  }
  return g
end

-- Depth-first search of a rendered tree.
function stub.find(tree, pred, out)
  out = out or {}
  if type(tree) ~= "table" then
    return out
  end
  if pred(tree) then
    table.insert(out, tree)
  end
  for _, c in ipairs(tree.children or {}) do
    stub.find(c, pred, out)
  end
  return out
end

function stub.byKey(tree, key)
  return stub.find(tree, function(n)
    return n.props and n.props.key == key
  end)[1]
end

stub.noctalia = noctalia
stub.ui = ui
stub.reset()

return stub
