--!nonstrict
local theme = require("./theme.luau")
local util = require("../util.luau")

local M = {}

M.LABEL_HEIGHT = 22
M.PADDING = 4

function M.imageHeight(width)
  return math.floor(width * 9 / 16)
end

function M.height(width)
  return M.imageHeight(width) + M.LABEL_HEIGHT + M.PADDING * 3
end

function M.badges(card, showGif)
  local out = {}
  if card.gif and showGif ~= false then
    table.insert(out, ui.label({ text = "GIF", fontSize = theme.font.small, fontWeight = "bold", color = theme.accent() }))
  end
  if card.fav then
    table.insert(out, ui.glyph({ name = "heart-filled", size = 12, color = theme.accent() }))
  end
  if card.pick then
    table.insert(out, ui.glyph({ name = "pin", size = 12, color = theme.accent() }))
  end
  if card.purity == "sketchy" or card.purity == "nsfw" then
    table.insert(out, ui.label({ text = string.upper(card.purity), fontSize = theme.font.small, color = theme.colors.error }))
  end
  return out
end

-- The card's thumbnail path: the one the core found, or the one it is downloading
-- (`thumbWant`) once that file exists. Checked on every render (the grid re-renders each
-- second), so a thumbnail shows even if the core's republish for it is lost.
function M.thumbOf(card)
  if card == nil then
    return nil
  end
  local path = M.ready(card.thumb) or M.ready(card.thumbWant)
  -- A thumbnail deleted since it was published (a cache Clear) falls back to the placeholder.
  card.thumb = path
  return path
end

-- The only way an image path reaches ui.image: present and non-empty now, at render time.
-- Noctalia remembers a path that failed to load for the life of the shell, so a path that
-- is not ready yet must never be handed over, not even once.
function M.ready(path)
  if path == nil then
    return nil
  end
  if util.fileReady(path) then
    return path
  end
  if not M.skipped[path] then
    M.skipped[path] = true
    util.debug("render: not showing " .. tostring(path) .. " yet (missing or empty)")
  end
  return nil
end
M.skipped = {}

-- An image (or a placeholder while the thumbnail is being made) for a card.
function M.picture(card, width, height, radius, onClick, tooltip)
  if M.thumbOf(card) then
    return ui.image({
      key = "img-" .. card.id, path = card.thumb, width = width, height = height, radius = radius,
      fit = "cover", onClick = onClick, tooltip = tooltip,
    })
  end
  local fill = (card and card.color) or theme.colors.raised
  return ui.column({
    key = "ph-" .. ((card and card.id) or "none"), width = width, height = height, radius = radius,
    fill = fill, align = "center", justify = "center", onClick = onClick, tooltip = tooltip,
  }, {
    ui.glyph({ name = card and "photo" or "loader", size = 20, color = theme.colors.muted }),
  })
end

-- opts: width, selected, key, onClick, onMenu, showGif, compact
function M.card(card, opts)
  local width = opts.width
  local radius = theme.radius(10)
  local imgH = M.imageHeight(width - M.PADDING * 2)
  if card == nil then
    return ui.column({ key = opts.key, width = width, height = M.height(width), radius = radius, fill = theme.colors.card }, {})
  end
  local selected = opts.selected == true
  local children = {
    M.picture(card, width - M.PADDING * 2, imgH, math.max(0, radius - 4), opts.onClick, opts.tooltip),
  }
  if not opts.compact then
    local row = { ui.label({ text = card.name or util.displayName(card.path or card.id), fontSize = theme.font.small, color = theme.colors.text, maxLines = 1, flexGrow = 1 }) }
    for _, b in ipairs(M.badges(card, opts.showGif)) do
      table.insert(row, b)
    end
    if opts.onMenu then
      table.insert(row, ui.button({
        key = "menu-" .. card.id, glyph = "dots", glyphSize = 12, variant = "ghost", width = 22, height = 20,
        tooltip = util.tr("card.actions"), onClick = opts.onMenu, onRightClick = opts.onMenu,
      }))
    end
    table.insert(children, ui.row({ height = M.LABEL_HEIGHT, gap = 4, align = "center", paddingH = 2 }, row))
  end
  return ui.column({
    key = opts.key or ("card-" .. card.id),
    width = width,
    padding = M.PADDING,
    gap = M.PADDING,
    radius = radius,
    fill = selected and (theme.accent() .. "/0.22") or theme.colors.card,
    border = selected and theme.accent() or theme.colors.line,
    borderWidth = selected and 2 or 1,
    onHover = opts.onHover,
  }, children)
end

return M
