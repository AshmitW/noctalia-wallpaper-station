--!nonstrict
local theme = require("./theme.luau")
local toolbar = require("./toolbar.luau")
local util = require("../util.luau")
local uiTree = require("./tree.luau")
local nav = require("./nav.luau")

local M = {}
local tr = util.tr

M.CARD_PAD = 18

-- Dialog card: fixed width, height from its content (see tree.fitText).
local function card(children, width)
  width = width or 560
  return ui.column({ width = width, gap = 10, padding = M.CARD_PAD, radius = theme.radius(14), fill = theme.colors.raised, border = theme.colors.line, borderWidth = 1, align = "stretch" },
    uiTree.fitText(children, width - M.CARD_PAD * 2))
end
M.card = card

local function centered(node)
  return ui.column({ flexGrow = 1, align = "center", justify = "center" }, { node })
end

function M.firstRun(model)
  local deps = model.data.deps or {}
  local found = deps.found or {}
  local folders = noctalia.getConfig("library_folders") or {}
  local tools = {}
  for _, t in ipairs({ "awww", "ffmpeg", "python3", "hyprctl" }) do
    table.insert(tools, (found[t] and "✓ " or "✗ ") .. t)
  end
  local wallDir = noctalia.wallpaperDirectory()
  local presetRow = {}
  local st = model.status()
  for _, p in ipairs({ "local", "wallhaven", "mixed" }) do
    table.insert(presetRow, toolbar.chip(tr("preset." .. p), st.preset == p, function()
      model.send("preset", { preset = p })
    end, { key = "fr-" .. p }))
  end
  return centered(card({
    ui.label({ text = tr("firstrun.title"), fontSize = theme.font.big, fontWeight = "bold" }),
    ui.label({ text = tr("firstrun.body"), color = theme.colors.muted, maxLines = 4 }),
    ui.label({ text = tr("firstrun.folders", { folders = table.concat(folders, ", ") }), fontSize = theme.font.small, maxLines = 3 }),
    wallDir and ui.label({ text = tr("firstrun.noctalia_dir", { dir = wallDir }), fontSize = theme.font.small, color = theme.colors.muted, maxLines = 2 }) or ui.spacer({ height = 0 }),
    ui.label({ text = tr("firstrun.tools", { tools = table.concat(tools, "   ") }), fontSize = theme.font.small }),
    ui.label({ text = tr("firstrun.key"), fontSize = theme.font.small, color = theme.colors.muted, maxLines = 3 }),
    ui.row({ gap = 6, align = "center" }, presetRow),
    ui.row({ gap = 8 }, {
      ui.button({ key = "b-dialogs-1", text = tr("action.open_settings"), glyph = "settings", variant = "outline", onClick = function()
        noctalia.openSettings()
      end }),
      ui.spacer({ flexGrow = 1 }),
      ui.button({ key = "b-dialogs-2", text = tr("firstrun.done"), variant = "primary", onClick = function()
        model.send("first-run-done", {})
      end }),
    }),
  }))
end

-- state: { name } owned by the layout; onClose() hides the dialog.
-- Return in the name field (a captured key in the panel, so the field never sees it) runs
-- this through the grid's onKey.
function M.saveSearchSubmit(model, state, onClose)
  local text = model.searchText()
  model.send("save-search", { name = (state.name or "") ~= "" and state.name or nil, query = text, wh = model.query.wh })
  onClose()
end

function M.saveSearch(model, state, onClose)
  return centered(card({
    ui.label({ text = tr("save_search.title"), fontSize = theme.font.title, fontWeight = "bold" }),
    ui.label({ text = tr("save_search.body"), fontSize = theme.font.small, color = theme.colors.muted, maxLines = 3 }),
    ui.input({ key = "save-search-name", value = state.name or model.searchText(), placeholder = tr("save_search.name"), focus = true,
      onChange = function(t)
        state.name = t
      end,
      onSubmit = function(t)
        state.name = t
      end }),
    ui.row({ gap = 8 }, {
      ui.spacer({ flexGrow = 1 }),
      ui.button({ key = "b-dialogs-3", text = tr("action.cancel"), variant = "ghost", onClick = onClose }),
      ui.button({ key = "b-dialogs-4", text = tr("save_search.add_to_rotation"), variant = "primary", onClick = function()
        M.saveSearchSubmit(model, state, onClose)
      end }),
    }),
  }, 460))
end

function M.message(title, body, buttons)
  local row = { ui.spacer({ flexGrow = 1 }) }
  for _, b in ipairs(buttons or {}) do
    table.insert(row, ui.button(b))
  end
  return centered(card({
    ui.label({ text = title, fontSize = theme.font.title, fontWeight = "bold" }),
    ui.label({ text = body, color = theme.colors.muted, maxLines = 6 }),
    ui.row({ gap = 8 }, row),
  }, 460))
end

-- opts.actionLabel overrides the button text for onAction.
function M.empty(kind, onAction, opts)
  opts = opts or {}
  local key = "empty." .. tostring(kind)
  local text = opts.text or tr(key)
  -- Any error code without its own text (http_429, http_503, ...) still reads as a sentence.
  if text == key then
    text = tr("empty.error", { code = tostring(kind) })
  end
  local button = nil
  if opts.actionLabel and onAction then
    button = ui.button({ key = "b-dialogs-5", text = opts.actionLabel, variant = "outline", onClick = onAction })
  elseif kind == "no_folders" or kind == "no_key" or kind == "auth" then
    button = ui.button({ key = "b-dialogs-6", text = tr("action.open_settings"), variant = "primary", onClick = function()
      nav.openSettings(nil, kind == "no_folders" and "library_folders" or "api_key")
    end })
  elseif onAction then
    button = ui.button({ key = "b-dialogs-7", text = tr("empty.action." .. tostring(kind)), variant = "outline", onClick = onAction })
  end
  local children = {
    ui.glyph({ name = (kind == "offline" or kind == "network") and "wifi-off" or "photo-off", size = 36, color = theme.colors.muted }),
    ui.label({ text = text, color = theme.colors.muted, textAlign = "center", maxLines = 3 }),
  }
  if button then
    table.insert(children, button)
  end
  return ui.column({ flexGrow = 1, gap = 10, align = "center", justify = "center" }, children)
end

-- Empty state for a results view: a failed Find similar offers the website instead.
function M.emptyFor(model, kind)
  local url = kind ~= "no_results" and kind ~= "loading" and model.similarUrl() or nil
  if url then
    return M.empty(kind, function()
      model.send("open-url", { url = url })
    end, { actionLabel = tr("empty.action.open_similar") })
  end
  -- Network trouble: try the same query again.
  if kind == "offline" or kind == "network" or kind == "rate_limited" or kind == "query_failed" or string.match(tostring(kind), "^http_") then
    return M.empty(kind, function()
      model.refresh()
    end, { actionLabel = tr("action.retry") })
  end
  if kind == "colors_pending" then
    local text = tr("empty.colors_pending", { known = util.formatCount(model.colorsKnown or 0), total = util.formatCount(model.colorsTotal or 0) })
    return M.empty(kind, function()
      model.clearFilters()
    end, { text = text, actionLabel = tr("empty.action.no_results") })
  end
  if kind == "no_results" and model.hasFilters and model.hasFilters() then
    return M.empty(kind, function()
      model.clearFilters()
    end)
  end
  return M.empty(kind)
end

return M
