--!nonstrict
local theme = require("./theme.luau")
local toolbar = require("./toolbar.luau")
local util = require("../util.luau")
local uiTree = require("./tree.luau")
local sources = require("../sources.luau")

local M = {}

M.WEIGHT_MIN, M.WEIGHT_MAX, M.WEIGHT_STEP = 1, 100, 5
M.WEIGHT_COL = 160

-- 50 -> 55 or 45; from 1 the first step up lands on 5, and the ends are 1 and 100.
function M.stepWeight(w, dir)
  w = math.floor(tonumber(w) or 50)
  local nextW
  if dir > 0 then
    nextW = (math.floor(w / M.WEIGHT_STEP) + 1) * M.WEIGHT_STEP
  else
    nextW = (math.ceil(w / M.WEIGHT_STEP) - 1) * M.WEIGHT_STEP
  end
  return math.max(M.WEIGHT_MIN, math.min(M.WEIGHT_MAX, nextW))
end
local tr = util.tr

M.SUBFOLDER_COL = 112
M.ACTION_COL = 170
M.QUEUE_STATE_COL = 110
-- Source id whose Remove waits for its confirming click, or false.
M.confirmRemove = false
M.rerender = function() end

local KIND_GLYPH = { folder = "folder", wallhaven_search = "search", wallhaven_collection = "bookmarks", picks = "pin" }

local function section(title, children)
  local list = { ui.label({ text = title, fontSize = theme.font.title, fontWeight = "bold" }) }
  for _, c in ipairs(children) do
    table.insert(list, c)
  end
  -- Stretch: rows span the card, so a source row's path column takes the spare width.
  return ui.column({ gap = 8, padding = 12, radius = theme.radius(12), fill = theme.colors.panel, align = "stretch" }, list)
end

local function sourceLabel(src)
  if src.kind == "folder" then
    return util.basename(src.path or "") .. "  ·  " .. (src.path or "")
  end
  -- Searches saved by 0.5.0 and earlier were all named "Wallhaven".
  if src.kind == "wallhaven_search" and (src.name == nil or src.name == "Wallhaven") then
    return sources.describeSearch(src.search)
  end
  return src.name or src.id
end

function M.sourceRow(model, src, counts)
  local st = model.status()
  local err = st.poolErrors and st.poolErrors[src.id]
  local count = counts and counts[src.id]
  -- A Wallhaven source with no count and no error has not had results yet.
  local network = src.kind == "wallhaven_search" or src.kind == "wallhaven_collection"
  -- A folder whose pictures the running scan has not delivered yet.
  local scanning = src.kind == "folder" and src.enabled ~= false and ((st.scanning == true and (count == nil or count == 0)) or count == nil)
  local fetching = (count == nil or count == 0) and err == nil and src.enabled ~= false
    and ((st.poolFetching ~= nil and st.poolFetching[src.id] == true) or (network and count == nil))
  local right = {}
  -- The Subfolders slot is always there (empty on rows without it), and the action slot
  -- has a fixed width, so every row's weight slider starts at the same x.
  local subfolders = {}
  if src.kind == "folder" then
    table.insert(subfolders, toolbar.chip(tr("rotation.subfolders"), src.recursive ~= false, function()
      model.send("source-update", { id = src.id, recursive = src.recursive == false })
    end, { key = "rec-" .. src.id }))
  end
  if src.kind == "picks" then
    -- Built in: switching it off is how to stop using it; picks are removed per item.
    table.insert(right, ui.button(uiTree.blocked({ key = "rm-" .. src.id, glyph = "lock", variant = "ghost", controlSize = "sm" },
      tr("rotation.picks_locked"), tr("tab.picks"))))
  elseif src.fromSettings then
    table.insert(right, ui.button({ key = "rm-" .. src.id, glyph = "settings", variant = "ghost", controlSize = "sm",
      tooltip = tr("rotation.folder_in_settings"), onClick = function()
        noctalia.openSettings()
      end }))
  elseif M.confirmRemove == src.id then
    -- Removing loses the source's settings, so it takes a second click.
    table.insert(right, ui.button({ key = "rm-yes-" .. src.id, text = tr("action.remove"), glyph = "trash", variant = "destructive", controlSize = "sm",
      onClick = function()
        M.confirmRemove = false
        model.send("source-remove", { id = src.id })
      end }))
    table.insert(right, ui.button({ key = "rm-no-" .. src.id, text = tr("action.cancel"), variant = "ghost", controlSize = "sm",
      onClick = function()
        M.confirmRemove = false
        M.rerender()
      end }))
  else
    table.insert(right, ui.button({ key = "rm-" .. src.id, glyph = "trash", variant = "ghost", controlSize = "sm", tooltip = tr("action.remove"),
      onClick = function()
        M.confirmRemove = src.id
        M.rerender()
      end }))
  end
  return ui.row({ key = "src-" .. src.id, gap = 10, align = "center" }, {
    ui.toggle({ checked = src.enabled == true, onChange = function(v)
      model.send("source-update", { id = src.id, enabled = v == "true" })
    end }),
    ui.glyph({ name = KIND_GLYPH[src.kind] or "photo", size = 16, color = theme.colors.muted }),
    ui.column({ flexGrow = 1, gap = 2 }, {
      ui.label({ text = sourceLabel(src), maxLines = 1, fontSize = theme.font.body }),
      ui.label({
        text = (fetching and tr("rotation.fetching") or (scanning and tr("rotation.scanning")) or (count ~= nil and util.trn("rotation.items", count) or "")) .. (err and ("  ·  " .. tr("error." .. tostring(err))) or ""),
        fontSize = theme.font.small, color = err and theme.colors.error or theme.colors.muted,
      }),
    }),
    -- Minus and plus instead of a slider: the page scrolls under the pointer, and a slider
    -- there took the wheel and changed the weight (report 12, T2). Usable while the source
    -- is off too, so its share can be set before switching it on.
    ui.row({ key = "w-" .. src.id, width = M.WEIGHT_COL, gap = 4, align = "center" }, {
      ui.button({ key = "w-down-" .. src.id, glyph = "minus", controlSize = "sm", variant = "ghost", tooltip = tr("rotation.weight_down"),
        enabled = (src.weight or 50) > M.WEIGHT_MIN,
        onClick = function()
          model.send("source-update", { id = src.id, weight = M.stepWeight(src.weight or 50, -1) })
        end }),
      uiTree.cell(36, { text = tostring(src.weight or 50), fontSize = theme.font.body, textAlign = "center" }),
      ui.button({ key = "w-up-" .. src.id, glyph = "plus", controlSize = "sm", variant = "ghost", tooltip = tr("rotation.weight_up"),
        enabled = (src.weight or 50) < M.WEIGHT_MAX,
        onClick = function()
          model.send("source-update", { id = src.id, weight = M.stepWeight(src.weight or 50, 1) })
        end }),
    }),
    ui.column({ key = "sub-" .. src.id, width = M.SUBFOLDER_COL }, subfolders),
    ui.column({ key = "act-" .. src.id, width = M.ACTION_COL }, { ui.row({ gap = 4 }, right) }),
  })
end

-- Up next, grouped under one heading per monitor in screen order (left to right). With one
-- monitor, or one shared queue, there are no headings.
function M.queueList(model)
  local queue = model.data.queue or {}
  local rows = {}
  local slots = {}
  for _, o in ipairs(model.outputs()) do
    if queue[o.name] then
      table.insert(slots, o.name)
    end
  end
  -- A queue for a monitor that is gone (unplugged or disabled) is not shown; "*" is the
  -- shared queue, and with no monitor list yet everything is shown.
  local known = #model.outputs() > 0
  for _, slot in ipairs(util.keys(queue)) do
    if not util.contains(slots, slot) and (slot == "*" or not known) then
      table.insert(slots, slot)
    end
  end
  local headings = #slots > 1 or (model.multiMonitor() and slots[1] ~= "*")
  for _, slot in ipairs(slots) do
    if headings and #queue[slot] > 0 then
      table.insert(rows, ui.label({ key = "qh-" .. slot, text = slot == "*" and tr("rotation.all_outputs") or model.outputLabel(slot),
        fontSize = theme.font.body, fontWeight = "bold", color = theme.colors.muted }))
    end
    for i, e in ipairs(queue[slot]) do
      table.insert(rows, ui.row({ key = "q-" .. slot .. i, gap = 8, align = "center" }, {
        ui.label({ text = util.displayName(e.path or e.id or ""), flexGrow = 1, maxLines = 1, fontSize = theme.font.body }),
        -- A fixed state column, so "ready", "preparing" and "failed" line up row to row.
        uiTree.cell(M.QUEUE_STATE_COL, { text = tr("queue." .. tostring(e.state)), fontSize = theme.font.small, color = e.state == "failed" and theme.colors.error or theme.colors.muted }),
        ui.button({ key = "b-rotation_view-1", text = tr("action.skip"), controlSize = "sm", variant = "ghost", tooltip = tr("rotation.skip_tip"), onClick = function()
          model.send("skip-queued", { slot = slot, id = e.id })
        end }),
      }))
    end
  end
  if #rows == 0 then
    table.insert(rows, ui.label({ text = tr("rotation.queue_empty"), fontSize = theme.font.small, color = theme.colors.muted }))
  end
  return rows
end

-- local UI state lives in `view` (owned by the layout): addFolderText, showCollections.
function M.render(model, view)
  M.rerender = view.rerender or function() end
  local st = model.status()
  local presets = {}
  for _, p in ipairs({ "local", "wallhaven", "mixed" }) do
    table.insert(presets, toolbar.chip(tr("preset." .. p), st.preset == p, function()
      model.send("preset", { preset = p })
    end, { key = "preset-" .. p }))
  end
  -- Custom is the hand-set state: shown while active, or after a preset replaced it, when a
  -- click brings the hand-set switches and weights back.
  if st.preset == "custom" or st.hasCustom then
    table.insert(presets, toolbar.chip(tr("preset.custom"), st.preset == "custom", function()
      if st.preset ~= "custom" then
        model.send("preset", { preset = "custom" })
      end
    end, { key = "preset-custom", tooltip = st.preset ~= "custom" and tr("rotation.restore_custom") or nil }))
  end
  table.insert(presets, ui.spacer({ flexGrow = 1 }))
  table.insert(presets, ui.button(uiTree.blocked({ key = "rot-pause", text = st.paused and tr("action.resume") or tr("action.pause"), glyph = st.paused and "player-play" or "player-pause",
    controlSize = "sm", variant = "outline", onClick = function()
      model.send("toggle-pause", {})
    end }, st.enabled == false and tr("rotation.disabled_hint") or nil)))
  table.insert(presets, ui.button(uiTree.blocked({ key = "rot-prev", text = tr("action.prev"), glyph = "player-skip-back", controlSize = "sm", variant = "outline",
    onClick = function()
      model.send("prev", {})
    end }, st.canPrev == false and tr("notify.no_prev_body") or nil, tr("notify.no_prev_title"))))
  table.insert(presets, ui.button({ key = "b-rotation_view-2", text = tr("action.next"), glyph = "player-skip-forward", controlSize = "sm", variant = "primary", onClick = function()
    model.send("next", {})
  end }))

  -- The panel footer already shows the status line.
  local top = { ui.row({ gap = 6, align = "center" }, presets) }
  if not st.enabled then
    -- Off is the default, not a failure: an info row in the neutral container style.
    table.insert(top, ui.row({ key = "rotation-off", gap = 10, align = "center", padding = 10, radius = theme.radius(8), fill = theme.colors.raised, border = theme.colors.line, borderWidth = 1 }, {
      ui.glyph({ name = "info-circle", size = 16, color = theme.colors.muted }),
      ui.label({ text = tr("rotation.disabled_hint"), color = theme.colors.text, flexGrow = 1, fontSize = theme.font.body, maxLines = 2 }),
      ui.button({ key = "rotation-off-settings", text = tr("action.open_settings"), glyph = "settings", controlSize = "sm", variant = "outline", onClick = function()
        noctalia.openSettings()
      end }),
    }))
  end
  if st.conflict then
    table.insert(top, ui.row({ gap = 8, align = "center" }, {
      ui.label({ text = tr("notify.conflict_howto"), color = theme.colors.error, fontSize = theme.font.small, maxLines = 3, flexGrow = 1 }),
      ui.button({ key = "fix-conflict", text = tr("action.turn_off_noctalia_rotation"), controlSize = "sm", variant = "outline", onClick = function()
        model.send("fix-conflict", {})
      end }),
    }))
  end

  -- The path field is uncontrolled: once the folder it asked for shows up as a source, a new
  -- key gives an empty field. A rejected path keeps its text for correcting.
  if view.pendingFolder then
    for _, src in ipairs(model.data.rotation_sources or {}) do
      if src.kind == "folder" and src.path == view.pendingFolder then
        view.pendingFolder = nil
        view.addFolderText = ""
        view.addFolderSeq = (view.addFolderSeq or 0) + 1
      end
    end
  end

  local function addFolder(text)
    view.addFolderText = text
    view.pendingFolder = util.expand(util.trim(text or ""))
    model.send("source-add", { kind = "folder", path = text })
  end

  local srcRows = {}
  for _, src in ipairs(model.data.rotation_sources or {}) do
    table.insert(srcRows, M.sourceRow(model, src, st.sourceCounts))
  end
  if #srcRows == 0 then
    table.insert(srcRows, ui.label({ text = tr("empty.no_folders"), color = theme.colors.muted }))
  end

  local addRow = {
    ui.input({ key = "add-folder-" .. tostring(view.addFolderSeq or 0), value = view.addFolderText or "", placeholder = tr("rotation.folder_path"), controlSize = "sm", flexGrow = 1,
      onChange = function(t)
        view.addFolderText = t
      end,
      onSubmit = function(t)
        addFolder(t)
      end }),
    ui.button({ key = "b-rotation_view-4", text = tr("rotation.add_folder"), glyph = "folder-plus", controlSize = "sm", onClick = function()
      addFolder(view.addFolderText or "")
    end }),
    ui.button({ key = "b-rotation_view-5", text = tr("rotation.add_search"), glyph = "search", controlSize = "sm", tooltip = tr("rotation.add_search_tip"), onClick = function()
      -- The Wallhaven tab's own text, whichever tab is showing now.
    local text = model.query.tab == "wallhaven" and model.searchText() or ((model.query.texts or {}).wallhaven or "")
    model.send("source-add", { kind = "search", query = text, wh = model.query.wh })
    end }),
    ui.button(uiTree.blocked({ key = "b-rotation_view-6", text = tr("rotation.add_collection"), glyph = "bookmarks", controlSize = "sm",
      onClick = function()
        view.showCollections = not view.showCollections
        if view.showCollections then
          model.send("collections", {})
        end
      end }, (not model.feature("collections").ok) and tr(model.feature("collections").reason or "") or nil)),
  }
  table.insert(srcRows, ui.separator({}))
  table.insert(srcRows, ui.row({ gap = 6, align = "center" }, addRow))
  if view.showCollections then
    local cols = model.data.collections
    if type(cols) == "table" and type(cols.list) == "table" then
      if #cols.list == 0 and not cols.error then
        table.insert(srcRows, ui.label({ text = tr("rotation.no_collections"), color = theme.colors.muted, fontSize = theme.font.small }))
      end
      for _, c in ipairs(cols.list) do
        table.insert(srcRows, ui.row({ key = "col-" .. c.id, gap = 8, align = "center" }, {
          ui.label({ text = c.label .. "  (" .. tostring(c.count) .. ")", flexGrow = 1, fontSize = theme.font.small }),
          ui.button({ key = "b-rotation_view-7", text = tr("action.add"), controlSize = "sm", onClick = function()
            model.send("source-add", { kind = "collection", id = c.id, label = c.label })
          end }),
        }))
      end
      if cols.error then
        table.insert(srcRows, ui.label({ text = tr("error." .. tostring(cols.error)), color = theme.colors.error, fontSize = theme.font.small }))
      end
    else
      table.insert(srcRows, ui.label({ text = tr("status.loading"), color = theme.colors.muted, fontSize = theme.font.small }))
    end
  end

  -- Scope and the color-source monitor only mean something with more than one monitor.
  local summary
  if model.multiMonitor() then
    summary = tr("rotation.summary", {
      interval = tostring(noctalia.getConfig("interval_minutes")),
      scope = tr("settings.scope.options." .. tostring(noctalia.getConfig("scope"))),
      monitor = model.outputLabel(st.colorSource or "-"),
    })
  else
    summary = tr("rotation.summary_one", { interval = tostring(noctalia.getConfig("interval_minutes")) })
  end
  local cfgRows = {
    ui.label({ text = summary, fontSize = theme.font.body, color = theme.colors.muted, maxLines = 3 }),
    ui.row({ gap = 6 }, {
      ui.button({ key = "b-rotation_view-8", text = tr("action.open_settings"), glyph = "settings", controlSize = "sm", variant = "outline", onClick = function()
        noctalia.openSettings()
      end }),
    }),
  }

  -- Presets and Pause/Previous/Next stay put; only the sections scroll, inside a clipping
  -- column so scrolled content never shows between the header and the first card.
  return ui.column({ key = "rotation-screen", flexGrow = 1, gap = 12, clip = true }, {
    ui.column({ gap = 8 }, top),
    ui.scroll({ key = "rotation-scroll", flexGrow = 1, gap = 12 }, {
      section(tr("rotation.sources"), srcRows),
      section(tr("rotation.queue"), M.queueList(model)),
      section(tr("rotation.schedule"), cfgRows),
    }),
  })
end

return M
