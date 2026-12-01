--!nonstrict
local util = require("./lib/util.luau")
local modelLib = require("./lib/ui/model.luau")
local theme = require("./lib/ui/theme.luau")
local virtual = require("./lib/ui/virtual.luau")
local cardUi = require("./lib/ui/card.luau")
local common = require("./lib/ui/layer_common.luau")
local uiTree = require("./lib/ui/tree.luau")

local function show(tree)
  layer.render(uiTree.normalize(tree))
end

local tr = util.tr
local OUTPUT = common.outputName(layer)
local HEIGHT = 220
local PAD = 12
local GAP = 10
local SIDE_W = 260

local st = { selected = 1, start = 1 }
local model
local render

model = modelLib.new("strip:" .. OUTPUT, function(key)
  if key == "reset" then
    st.selected, st.start = 1, 1
  end
  render()
end)

local function geometry()
  local W = common.screenSize(model, OUTPUT, 1920, 1080)
  local imgH = HEIGHT - PAD * 2 - 8
  local cardW = math.floor(imgH * 16 / 9)
  local fit = math.floor((W - SIDE_W - PAD * 3 + GAP) / (cardW + GAP))
  -- One card short of the computed fit: the side column can end up wider than SIDE_W, and
  -- the card that no longer fits is clipped, which hid the selection when it was last.
  local visible = math.max(1, fit > 2 and fit - 1 or fit)
  return W, cardW, imgH, visible
end

local function selectedCard()
  return model.cardAt(st.selected)
end

-- Moves the visible run of cards so it contains the selection.
local function follow(visible)
  if st.selected < st.start then
    st.start = st.selected
  elseif st.selected >= st.start + visible then
    st.start = st.selected - visible + 1
  end
  st.start = util.clamp(st.start, 1, math.max(1, model.total - visible + 1))
end

local function select(i)
  if model.total == 0 then
    return
  end
  st.selected = util.clamp(i, 1, model.total)
  render()
end

-- Results can arrive while a render is building its tree; finish the current pass, then
-- render again instead of nesting.
local rendering, renderAgain = false, false
local function guarded(fn)
  return function()
    if rendering then
      renderAgain = true
      return
    end
    rendering = true
    repeat
      renderAgain = false
      fn()
    until not renderAgain
    rendering = false
  end
end

render = guarded(function()
  local W, cardW, imgH, visible = geometry()
  -- Checked on every render, so the selection stays in view whatever moved it.
  follow(visible)
  local first, last = virtual.stripWindow(st.start - 1, visible, model.total, 0)
  model.request(math.max(0, first - 1 - visible), visible * 3)
  local cells = {}
  local message = common.status(model)
  if message then
    table.insert(cells, ui.label({ text = message, color = theme.colors.muted, flexGrow = 1, textAlign = "center" }))
  else
    for i = first, last do
      local c = model.cardAt(i)
      local index = i
      local sel = index == st.selected
      table.insert(cells, ui.column({
        key = "s-" .. (c and c.id or tostring(i)), width = cardW, height = imgH, radius = theme.radius(10),
        border = sel and theme.accent() or nil, borderWidth = sel and 3 or 0,
      }, {
        cardUi.picture(c, cardW, imgH, theme.radius(10), function()
          if sel and c then
            model.apply(c)
          else
            select(index)
          end
        end, c and c.name or nil),
      }))
    end
  end
  local c = selectedCard()
  local side = ui.column({ width = SIDE_W, gap = 8 }, {
    ui.row({ gap = 6, align = "center" }, {
      common.search(model, selectedCard, SIDE_W - 40, function(dir)
        select(st.selected + dir)
      end),
      common.closeButton(model, "strip"),
    }),
    ui.label({ text = c and c.name or "", fontSize = theme.font.small, maxLines = 1 }),
    ui.row({ gap = 4 }, {
      ui.button({ glyph = "chevron-left", variant = "ghost", controlSize = "sm", tooltip = tr("action.prev"), onClick = function()
        select(st.selected - 1)
      end }),
      ui.button({ glyph = "check", variant = "primary", controlSize = "sm", tooltip = tr("action.apply"), enabled = c ~= nil, onClick = function()
        model.apply(c)
      end }),
      ui.button({ glyph = "chevron-right", variant = "ghost", controlSize = "sm", tooltip = tr("action.next"), onClick = function()
        select(st.selected + 1)
      end }),
      ui.button({ glyph = "layout-grid", variant = "ghost", controlSize = "sm", tooltip = tr("layer.next_tab"), onClick = function()
        model.cycleTab(1)
      end }),
    }),
    common.scrubber(model, st.selected, function(v)
      if v ~= st.selected then
        select(v)
      end
    end, SIDE_W),
  })
  show(ui.row({ width = W, height = HEIGHT, padding = PAD, gap = PAD, align = "center", fill = theme.colors.surface .. "/0.94" }, {
    side,
    ui.row({ gap = GAP, flexGrow = 1, align = "center", clip = true }, cells),
  }))
end)

function onExit()
  model.send("ui-closed", { layout = "strip" })
end

render()
