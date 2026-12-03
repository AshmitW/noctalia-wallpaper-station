--!nonstrict
-- The panel's Settings screen, the manifest reader and the config-set writer.
local manifest = T.plugin("lib/manifest.luau")
local configWrite = T.plugin("lib/config_write.luau")
local settingsView = T.plugin("lib/ui/settings_view.luau")
local stub = T.stub

local function boot(config)
  stub.commands = { find = true, ffmpeg = true, ffprobe = true, noctalia = true }
  for k, v in pairs(config or {}) do
    stub.config[k] = v
  end
  local coreEnv = T.entry("core.luau")
  coreEnv.wallpaperStation.jobs.sliceSteps = math.huge
  coreEnv.wallpaperStation.jobs.deferWithinMs = -1
  coreEnv.wallpaperStation.jobs.drain()
  local core = coreEnv.wallpaperStation
  core.state.data.ui.firstRunDone = true
  core.publishStatus()
  local grid = T.entry("grid.luau", stub.entryGlobals("panel"))
  return core, grid, coreEnv
end

local function configSets()
  local out = {}
  for _, c in ipairs(stub.calls("run")) do
    if type(c.a) == "table" and c.a[1] == "noctalia" and c.a[3] == "config-set" then
      table.insert(out, { c.a[4], c.a[5] })
    end
  end
  return out
end

local function texts(tree)
  local out = {}
  for _, n in ipairs(stub.find(tree, function(n)
    return n.props and (type(n.props.text) == "string" or type(n.props.value) == "string" or type(n.props.tooltip) == "string")
  end)) do
    table.insert(out, tostring(n.props.text or "") .. "|" .. tostring(n.props.value or "") .. "|" .. tostring(n.props.tooltip or ""))
  end
  return table.concat(out, "\n")
end

local function rowInput(key)
  local row = stub.byKey(stub.lastTree, "set-" .. key)
  T.ok(row ~= nil, "row for " .. key)
  return stub.find(row, function(n)
    return n.type == "input"
  end)[1], row
end

local function openSettings(grid, tab)
  grid.onOpen("settings")
  if tab then
    stub.byKey(stub.lastTree, "st-" .. tab).props.onClick()
  end
end

T.test("the manifest reader gives every setting with its type, options and visibility", function()
  manifest.reset()
  local list = manifest.settings()
  T.eq(#list, 56)
  T.eq(list[1].key, "rotation_enabled", "rotation first on Noctalia's page")
  local by = manifest.byKey()
  T.eq(by.interval_minutes.type, "int")
  T.eq({ by.interval_minutes.min, by.interval_minutes.max, by.interval_minutes.default }, { 1, 1440, 10 })
  T.eq(by.interval_minutes.visibleWhen, { key = "rotation_enabled", values = { "true" } })
  T.eq(by.awww_transition.visibleWhen, { key = "renderer", values = { "hybrid", "awww" } })
  T.eq(#by.renderer.options, 3)
  T.eq(by.renderer.options[2].value, "awww")
  T.eq(by.formats.default[1], "jpg")
  T.eq(by.api_key.secret, true)
  T.eq(by.dry_run.advanced, true)
  T.eq(by.animation_speed.type, "double")
  T.eq(by.animation_speed.step, 0.25)
end)

T.test("every setting sits in exactly one Settings tab", function()
  local seen = {}
  for _, tab in ipairs(settingsView.TABS) do
    for _, key in ipairs(settingsView.TAB_KEYS[tab]) do
      T.ok(seen[key] == nil, key .. " is in two tabs")
      seen[key] = tab
      T.ok(manifest.byKey()[key] ~= nil, key .. " is a setting")
    end
  end
  for _, s in ipairs(manifest.settings()) do
    T.ok(seen[s.key] ~= nil, s.key .. " has no tab")
  end
end)

T.test("values are encoded as TOML and only changed keys are written", function()
  local by = manifest.byKey()
  T.eq(configWrite.encode(by.rotation_enabled, true), "true")
  T.eq(configWrite.encode(by.interval_minutes, 5), "5")
  T.eq(configWrite.encode(by.animation_speed, 1), "1.0")
  T.eq(configWrite.encode(by.animation_speed, 0.25), "0.25")
  T.eq(configWrite.encode(by.save_folder, 'a "b"\\c\n'), '"a \\"b\\"\\\\c\\n"')
  T.eq(configWrite.encode(by.formats, { "jpg", "png" }), '["jpg", "png"]')
  local current = { interval_minutes = 10, scope = "all" }
  local delta, checked, refused = configWrite.delta({ interval_minutes = 5, scope = "all" }, function(k)
    return current[k]
  end)
  T.eq(delta, "{ interval_minutes = 5 }")
  T.eq(checked, { interval_minutes = 5 })
  T.eq(#refused, 0)
  T.eq((configWrite.delta({ interval_minutes = 10 }, function(k)
    return current[k]
  end)), nil, "nothing changes")
  local _, _, bad = configWrite.delta({ interval_minutes = 0, scope = "sideways", nope = 1, recursive = "yes" }, function()
    return nil
  end)
  T.eq(#bad, 4, "out of range, unknown option, unknown key and wrong type are refused")
end)

T.test("Save writes every staged setting in one config-set and reopens on the same tab", function()
  local _, grid, coreEnv = boot({ rotation_enabled = true })
  openSettings(grid, "rotation")
  local input = rowInput("interval_minutes")
  input.props.onChange("5")
  local _, row = rowInput("interval_minutes")
  T.ok(string.find(texts(row), "settings_ui.changed", 1, true) ~= nil, "the row is marked")
  stub.byKey(stub.lastTree, "tg-change_on_login").props.onChange("true")
  T.ok(string.find(texts(stub.lastTree), "settings_ui.unsaved#2", 1, true) ~= nil, "the bar counts two changes")
  T.eq(#configSets(), 0, "nothing written before Save")
  stub.byKey(stub.lastTree, "settings-save").props.onClick()
  stub.flush()
  T.eq(configSets(), { { configWrite.PATH, "{ change_on_login = true, interval_minutes = 5 }" } })
  local toggles = #stub.calls("togglePanel")
  stub.advance(300)
  coreEnv.update()
  T.eq(#stub.calls("togglePanel"), toggles + 1, "the panel is opened again")
  T.eq(stub.state.open_request.tab, "settings")
  T.eq(stub.state.open_request.settings.tab, "rotation")
  T.ok(stub.state.open_request.settings.reveal ~= nil, "scrolls back to the last change")
end)

T.test("a reopened panel lands on the Settings tab it was saved from", function()
  local _, _ = boot({})
  local grid = T.entry("grid.luau", stub.entryGlobals("panel"))
  noctalia.state.set("open_request", { layout = "grid", tab = "settings", seq = 99, at = noctalia.nowMs(),
    settings = { tab = "converter", reveal = "set-convert_default_fps" } })
  grid.onOpen(nil)
  T.eq(stub.byKey(stub.lastTree, "st-converter").props.selected, true)
  T.ok(stub.byKey(stub.lastTree, "set-convert_default_fps") ~= nil)
  T.ok(string.find(texts(stub.lastTree), "settings_ui.saved", 1, true) ~= nil, "says it saved")
end)

T.test("a failed save keeps the staged values and says why", function()
  local _, grid = boot({})
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[3] == "config-set" then
      return { exitCode = 1, stdout = "error: plugin_settings: bad value\n", stderr = "", timedOut = false }
    end
    return { exitCode = 0, stdout = "", stderr = "", timedOut = false }
  end
  openSettings(grid, "general")
  rowInput("card_size").props.onChange("250")
  stub.byKey(stub.lastTree, "settings-save").props.onClick()
  stub.flush()
  local t = texts(stub.lastTree)
  T.ok(string.find(t, "settings_ui.save_failed", 1, true) ~= nil, "the bar shows the failure")
  T.ok(stub.byKey(stub.lastTree, "settings-save") ~= nil, "Save is there to try again")
end)

T.test("a number out of range is marked and not staged", function()
  local _, grid = boot({ rotation_enabled = true })
  openSettings(grid, "rotation")
  rowInput("interval_minutes").props.onChange("0")
  local t = texts(stub.lastTree)
  T.ok(string.find(t, "settings_ui.error.whole", 1, true) ~= nil, "explains the range")
  T.eq(stub.byKey(stub.lastTree, "settings-save"), nil, "nothing to save")
  rowInput("interval_minutes").props.onChange("abc")
  T.ok(string.find(texts(stub.lastTree), "settings_ui.error.whole", 1, true) ~= nil)
end)

T.test("dependent settings appear as soon as what they depend on is staged", function()
  local _, grid = boot({ renderer = "noctalia" })
  openSettings(grid, "display")
  T.eq(stub.byKey(stub.lastTree, "set-awww_transition"), nil, "hidden with the Noctalia renderer")
  stub.byKey(stub.lastTree, "sel-renderer").props.onChange("0")
  T.ok(stub.byKey(stub.lastTree, "set-awww_transition") ~= nil, "shown once Hybrid is staged")
end)

T.test("search finds settings in every tab", function()
  local _, grid = boot({ rotation_enabled = true })
  openSettings(grid, nil)
  local search = stub.find(stub.lastTree, function(n)
    return n.type == "input" and string.find(tostring(n.props.key), "settings-search", 1, true) == 1
  end)[1]
  search.props.onChange("folder")
  T.ok(stub.byKey(stub.lastTree, "set-library_folders") ~= nil, "Library")
  T.ok(stub.byKey(stub.lastTree, "set-convert_output_folder") ~= nil, "Converter")
  T.ok(stub.byKey(stub.lastTree, "h-library") ~= nil, "under tab headings")
  T.eq(stub.byKey(stub.lastTree, "set-renderer"), nil, "non-matches are left out")
  search.props.onChange("zzzz")
  T.ok(stub.byKey(stub.lastTree, "no-match") ~= nil, "an empty result says so")
end)

T.test("the API key is never put into the panel", function()
  local _, grid = boot({ api_key = "SECRETKEY12345" })
  openSettings(grid, "sources")
  T.ok(string.find(texts(stub.lastTree), "SECRETKEY", 1, true) == nil, "not shown")
  T.ok(string.find(texts(stub.lastTree), "settings_ui.key_saved", 1, true) ~= nil, "says one is saved")
  stub.byKey(stub.lastTree, "key-change").props.onClick()
  local field = stub.find(stub.byKey(stub.lastTree, "set-api_key"), function(n)
    return n.type == "input"
  end)[1]
  T.eq(field.props.password, true)
  T.eq(field.props.value, "")
  field.props.onChange("NEWKEY987654")
  T.ok(string.find(texts(stub.lastTree), "NEWKEY", 1, true) == nil, "the typed key is not echoed")
  stub.byKey(stub.lastTree, "settings-save").props.onClick()
  stub.flush()
  T.eq(configSets()[1][2], '{ api_key = "NEWKEY987654" }')
  for _, c in ipairs(stub.calls("log")) do
    T.ok(string.find(tostring(c.a), "NEWKEY", 1, true) == nil, "not logged: " .. tostring(c.a))
  end
end)

T.test("leaving Settings with unsaved changes asks first", function()
  local _, grid = boot({})
  openSettings(grid, "general")
  rowInput("card_size").props.onChange("250")
  stub.byKey(stub.lastTree, "tab-rotation").props.onClick()
  T.ok(stub.byKey(stub.lastTree, "leave-save") ~= nil, "the question is shown")
  stub.byKey(stub.lastTree, "leave-keep").props.onClick()
  T.ok(stub.byKey(stub.lastTree, "settings-bar") ~= nil, "still on Settings with the change")
  stub.byKey(stub.lastTree, "tab-rotation").props.onClick()
  stub.byKey(stub.lastTree, "leave-discard").props.onClick()
  T.ok(stub.byKey(stub.lastTree, "rot-enabled") ~= nil, "on the Rotation screen")
  T.eq(stub.byKey(stub.lastTree, "tab-settings").props.text, "tab.settings", "nothing unsaved any more")
end)

T.test("closing with unsaved changes reopens on Settings with them", function()
  local _, grid = boot({})
  openSettings(grid, "general")
  rowInput("card_size").props.onChange("250")
  grid.onClose()
  grid.onOpen(nil)
  T.ok(stub.byKey(stub.lastTree, "settings-bar") ~= nil, "the draft is still there")
  T.ok(string.find(texts(stub.lastTree), "settings_ui.unsaved#1", 1, true) ~= nil)
end)

T.test("turning rotation on also turns Noctalia's rotation off, in one step", function()
  local core, grid, coreEnv = boot({ rotation_enabled = false })
  stub.settings["wallpaper.automation.enabled"] = true
  grid.onOpen("rotation")
  stub.byKey(stub.lastTree, "rot-enabled").props.onChange("true")
  T.eq(stub.byKey(stub.lastTree, "rot-enabled").props.checked, true, "shows on while it is written")
  stub.flush()
  T.eq(configSets(), {
    { "wallpaper.automation.enabled", "false" },
    { configWrite.PATH, "{ rotation_enabled = true }" },
  })
  T.ok(core.conflictFixedAt ~= nil)
  stub.advance(300)
  coreEnv.update()
  T.eq(stub.state.open_request.tab, "rotation", "reopens on the Rotation screen")
  core.publishStatus()
  grid.onOpen("rotation")
  T.ok(stub.byKey(stub.lastTree, "conflict-fixed") ~= nil, "says what it did")
  T.ok(stub.byKey(stub.lastTree, "conflict-undo") ~= nil, "and offers Undo")
end)

T.test("the interval control writes at once and keeps other staged settings", function()
  local _, grid = boot({ rotation_enabled = true })
  openSettings(grid, "general")
  rowInput("card_size").props.onChange("250")
  stub.byKey(stub.lastTree, "tab-rotation").props.onClick()
  stub.byKey(stub.lastTree, "leave-keep").props.onClick()
  grid.onOpen("rotation")
  local select = stub.byKey(stub.lastTree, "rot-interval")
  -- 1, 5, 10, ...: index 1 is 5 minutes.
  select.props.onChange("1")
  stub.flush()
  T.eq(configSets(), { { configWrite.PATH, "{ card_size = 250, interval_minutes = 5 }" } })
end)

T.test("the first start says once how to open the plugin, with an Open button", function()
  stub.commands = { find = true }
  local coreEnv = T.entry("core.luau")
  local sent = stub.calls("notify")
  T.eq(#sent, 1)
  T.eq(sent[1].a, "firstrun.notice_title")
  T.eq(sent[1].c.onAction, "onReadyNoticeAction")
  coreEnv.onReadyNoticeAction("open", nil)
  T.ok(#stub.calls("togglePanel") == 1, "Open opens the panel")
  coreEnv.wallpaperStation.state.flush()
  T.entry("core.luau")
  T.eq(#stub.calls("notify"), 1, "not again on the next start")
end)

T.test("the welcome card walks through folder, presets, rotation and how to open it", function()
  stub.commands = { find = true }
  local coreEnv = T.entry("core.luau")
  coreEnv.wallpaperStation.publishStatus()
  local grid = T.entry("grid.luau", stub.entryGlobals("panel"))
  grid.onOpen(nil)
  for n = 1, 4 do
    T.ok(stub.byKey(stub.lastTree, "fr-step-" .. n) ~= nil, "step " .. n)
  end
  T.ok(stub.byKey(stub.lastTree, "rot-enabled") ~= nil, "the rotation switch is right there")
  stub.byKey(stub.lastTree, "fr-copy").props.onClick()
  T.eq(stub.calls("copyToClipboard")[1].a, "noctalia msg panel-toggle ashmitw/wallpaper-station:grid")
  stub.byKey(stub.lastTree, "fr-folder").props.onClick()
  T.ok(stub.byKey(stub.lastTree, "set-library_folders") ~= nil, "Change folder opens Settings at the folders")
end)

local function failConfigSet(stdout)
  stub.onRun = function(argv)
    if type(argv) == "table" and argv[3] == "config-set" then
      return { exitCode = 1, stdout = stdout, stderr = "", timedOut = false }
    end
    return { exitCode = 0, stdout = "", stderr = "", timedOut = false }
  end
end

T.test("review: a value made invalid after a valid one is not saved", function()
  local _, grid = boot({})
  openSettings(grid, "general")
  rowInput("card_size").props.onChange("150")
  rowInput("card_size").props.onChange("1500")
  T.eq(stub.byKey(stub.lastTree, "settings-save"), nil, "nothing staged while the field is invalid")
end)

T.test("review: values the core refuses are marked on their rows", function()
  local st = settingsView.state({})
  settingsView.onSaveResult(st, { seq = 5, ok = false, error = "invalid", refused = { { key = "card_size", error = "settings.error.range" } } })
  T.eq(st.errors.card_size, "settings_ui.cant_save")
end)

T.test("review: a refused save with a new key never shows the key", function()
  local _, grid = boot({})
  failConfigSet('error: invalid TOML value: plugin_settings."x"={ api_key = "NEWKEY987654" }\n')
  openSettings(grid, "sources")
  stub.byKey(stub.lastTree, "key-change").props.onClick()
  stub.find(stub.byKey(stub.lastTree, "set-api_key"), function(n)
    return n.type == "input"
  end)[1].props.onChange("NEWKEY987654")
  stub.byKey(stub.lastTree, "settings-save").props.onClick()
  stub.flush()
  T.ok(string.find(texts(stub.lastTree), "settings_ui.save_failed", 1, true) ~= nil)
  T.ok(string.find(texts(stub.lastTree), "NEWKEY", 1, true) == nil, "not in the panel")
  T.ok(string.find(noctalia.json.encode(stub.state.settings_save), "NEWKEY", 1, true) == nil, "not in state")
end)

T.test("review: a failed switch on the Rotation screen goes back and says so", function()
  local _, grid = boot({ rotation_enabled = false })
  failConfigSet("error: nope\n")
  grid.onOpen("rotation")
  stub.byKey(stub.lastTree, "rot-enabled").props.onChange("true")
  stub.flush()
  T.eq(stub.byKey(stub.lastTree, "rot-enabled").props.checked, false, "the switch shows what is saved")
  T.ok(stub.byKey(stub.lastTree, "rotation-save-error") ~= nil, "the error is on this screen")
end)

T.test("review: if Noctalia's rotation can't be turned off, ours stays off", function()
  local _, grid = boot({ rotation_enabled = false })
  stub.settings["wallpaper.automation.enabled"] = true
  failConfigSet("error: nope\n")
  grid.onOpen("rotation")
  stub.byKey(stub.lastTree, "rot-enabled").props.onChange("true")
  stub.flush()
  T.eq(#configSets(), 1, "only the attempt on Noctalia's setting")
  T.ok(stub.byKey(stub.lastTree, "rotation-save-error") ~= nil)
end)

T.test("review: Save reopens even if the old panel reported in after the write", function()
  local core, grid, coreEnv = boot({})
  openSettings(grid, "general")
  rowInput("card_size").props.onChange("250")
  stub.byKey(stub.lastTree, "settings-save").props.onClick()
  stub.flush()
  core.run({ verb = "ui-alive", args = { layout = "grid", view = "settings" }, sender = "grid" })
  local n = #stub.calls("togglePanel")
  stub.advance(300)
  coreEnv.update()
  T.eq(#stub.calls("togglePanel"), n + 1)
end)

T.test("review: an open that asks for a tab is not overridden by unsaved settings", function()
  local core, grid = boot({})
  openSettings(grid, "general")
  rowInput("card_size").props.onChange("250")
  grid.onClose()
  core.run({ verb = "open", args = { layout = "grid", tab = "wallhaven" } })
  grid.onOpen(nil)
  T.eq(stub.byKey(stub.lastTree, "tab-wallhaven").props.selected, true)
end)

T.test("phase 2: a refused number keeps its text after a tab change, and the bar names the tab", function()
  local _, grid = boot({ rotation_enabled = true })
  openSettings(grid, "rotation")
  rowInput("interval_minutes").props.onChange("0")
  stub.byKey(stub.lastTree, "st-library").props.onClick()
  stub.byKey(stub.lastTree, "st-rotation").props.onClick()
  T.eq(rowInput("interval_minutes").props.value, "0", "the field still shows what was typed")
  T.ok(string.find(texts(stub.lastTree), "settings_ui.fix_errors", 1, true) ~= nil)
  local bar = stub.byKey(stub.lastTree, "settings-bar")
  T.eq(stub.find(bar, function(n)
    return n.type == "glyph"
  end)[1].props.name, "alert-triangle")
end)

T.test("phase 2: Browse categories are three chips, and all off is refused", function()
  local _, grid = boot({})
  openSettings(grid, "sources")
  stub.byKey(stub.lastTree, "cat-anime").props.onClick()
  T.ok(stub.byKey(stub.lastTree, "settings-save") ~= nil, "a change is staged")
  stub.byKey(stub.lastTree, "cat-general").props.onClick()
  stub.byKey(stub.lastTree, "cat-people").props.onClick()
  T.ok(string.find(texts(stub.lastTree), "filter.keep_one_category", 1, true) ~= nil, "none left is refused")
  stub.byKey(stub.lastTree, "settings-save").props.onClick()
  local set = configSets()
  T.ok(string.find(set[#set][2], 'categories_default = "001"', 1, true) ~= nil, "saves People only")
end)

T.test("phase 2: Color source monitor is a choice of the connected monitors", function()
  stub.outputsList = {
    { name = "DP-5", width = 1920, height = 1080, x = 0, y = 0, scale = 1 },
    { name = "DP-6", width = 2560, height = 1440, x = 1920, y = 0, scale = 1 },
  }
  local _, grid = boot({ color_source_output = "HDMI-A-1" })
  openSettings(grid, "display")
  local sel = stub.byKey(stub.lastTree, "sel-color_source_output")
  T.eq(#sel.props.options, 4, "largest, two monitors and the saved one")
  T.eq(sel.props.selectedIndex, 3)
  sel.props.onChange("2")
  stub.byKey(stub.lastTree, "settings-save").props.onClick()
  local set = configSets()
  T.ok(string.find(set[#set][2], 'color_source_output = "DP-6"', 1, true) ~= nil)
end)

T.test("phase 2: special number values are named next to the field", function()
  local _, grid = boot({ grid_columns = 0, card_rounding = 8 })
  openSettings(grid, "general")
  T.eq(stub.byKey(stub.lastTree, "sp-grid_columns").props.text, "settings_ui.special.auto")
  T.eq(stub.byKey(stub.lastTree, "sp-card_rounding"), nil, "8 is a plain value")
end)

T.test("phase 2: a folder source whose folder is gone says so", function()
  local _, grid = boot({ library_folders = { "/home/test/gone" } })
  grid.onOpen("rotation")
  stub.flush()
  T.ok(string.find(texts(stub.lastTree), "rotation.folder_missing", 1, true) ~= nil)
end)

T.test("phase 2: with every source off the footer says there is nothing to pick", function()
  local core, grid = boot({ rotation_enabled = true })
  for _, s in ipairs(core.state.data.rotation.sources) do
    s.enabled = false
  end
  core.publishStatus()
  grid.onOpen("rotation")
  stub.flush()
  stub.advance(300)
  core.timers.tick()
  stub.flush()
  local t = texts(stub.lastTree)
  T.ok(string.find(t, "status.nothing_on", 1, true) ~= nil)
  T.eq(string.find(t, "status.next_in", 1, true), nil)
end)

T.test("phase 2: turning a source back on drops the old nothing-available error", function()
  local core = boot({ rotation_enabled = true })
  core.station.lastError = "status.nothing_available"
  local id = core.state.data.rotation.sources[1].id
  core.station.updateSource(id, { enabled = true })
  T.eq(core.station.lastError, nil)
end)

T.test("phase 2: an open request after a core restart (numbers start again) still applies", function()
  local _, grid = boot({})
  grid.onOpen("local")
  stub.flush()
  noctalia.state.set("open_request", { layout = "grid", tab = "status", seq = 9, at = noctalia.nowMs() })
  stub.flush()
  T.ok(stub.byKey(stub.lastTree, "status-screen") ~= nil or string.find(texts(stub.lastTree), "status.", 1, true) ~= nil, "on Status")
  stub.advance(1000)
  noctalia.state.set("open_request", { layout = "grid", tab = "rotation", seq = 1, at = noctalia.nowMs() })
  stub.flush()
  T.ok(stub.byKey(stub.lastTree, "rot-enabled") ~= nil, "on Rotation after the restarted core's first request")
end)

T.test("phase 2: short list entries are chips, and removing one keeps the rest", function()
  local _, grid = boot({})
  openSettings(grid, "advanced")
  T.ok(stub.byKey(stub.lastTree, "li-row-formats-1") ~= nil, "chips in rows")
  stub.byKey(stub.lastTree, "li-rm-formats-2").props.onClick()
  stub.byKey(stub.lastTree, "settings-save").props.onClick()
  local set = configSets()
  T.ok(string.find(set[#set][2], 'formats = ["jpg", "png", "webp", "gif", "bmp", "jxl", "avif"]', 1, true) ~= nil, set[#set][2])
end)

T.test("phase 2: minus at the lowest value says so instead of staging", function()
  local _, grid = boot({ grid_columns = 0 })
  openSettings(grid, "general")
  local dn = stub.byKey(stub.lastTree, "dn-grid_columns")
  T.eq(dn.props.tooltip, "settings_ui.at_min{value=0}")
  local before = #stub.calls("notify")
  dn.props.onClick()
  T.eq(#stub.calls("notify"), before + 1, "explains")
  T.eq(stub.byKey(stub.lastTree, "settings-save"), nil, "nothing staged")
  T.eq(stub.byKey(stub.lastTree, "dn-card_size").props.tooltip, "settings_ui.less")
end)

T.test("phase 2: the converter's Convert sits on the title row", function()
  local _, grid = boot({})
  grid.onOpen("local")
  noctalia.state.set("convert_request", { path = "/home/test/a.mp4", seq = 1, at = noctalia.nowMs() })
  stub.flush()
  local b = stub.byKey(stub.lastTree, "b-media_view-4")
  T.ok(b ~= nil, "Convert shown")
end)

T.test("panel descriptions never point to the panel itself", function()
  local en = noctalia.json.decode(T.readFile(T.PLUGIN .. "/translations/en.json"))
  local function lookup(key)
    local node = en
    for part in string.gmatch(key, "[^.]+") do
      node = node and node[part]
    end
    return node
  end
  local view = T.plugin("lib/ui/settings_view.luau")
  local checked = 0
  for key, spec in pairs(view.specs()) do
    local text = lookup(view.PANEL_DESC[key] or spec.description_key)
    T.ok(type(text) == "string", key .. " has a description")
    T.ok(string.find(text, "in the panel", 1, true) == nil, key .. ": " .. tostring(text))
    checked = checked + 1
  end
  T.ok(checked > 50, "every setting checked")
end)

T.test("a scroll target survives the renders before the host's layout pass, then lets go", function()
  local _, _ = boot({})
  local grid = T.entry("grid.luau", stub.entryGlobals("panel"))
  noctalia.state.set("open_request", { layout = "grid", tab = "settings", seq = 99, at = noctalia.nowMs(),
    settings = { tab = "display", reveal = "set-color_source_output" } })
  grid.onOpen(nil)
  local function revealKey()
    return stub.byKey(stub.lastTree, "settings-scroll-display").props.revealKey
  end
  T.eq(revealKey(), "set-color_source_output")
  stub.advance(200)
  grid.update()
  T.eq(revealKey(), "set-color_source_output", "kept on the next render")
  stub.advance(2000)
  grid.update()
  T.eq(revealKey(), nil, "dropped after a moment")
end)
