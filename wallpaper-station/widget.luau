--!nonstrict
local util = require("./lib/util.luau")
local ipc = require("./lib/ipc.luau")

local send = ipc.newSender("widget:" .. tostring(barWidget.outputName() or "bar"))
local tr = util.tr

local PRESET_GLYPH = { ["local"] = "folder", wallhaven = "world", mixed = "arrows-shuffle", custom = "adjustments" }

local function render()
  local st = noctalia.state.get("status") or {}
  local current = noctalia.state.get("current") or {}
  local glyph = PRESET_GLYPH[st.preset or "local"] or "photo"
  -- Off and paused look different: off is a setting, paused is one click away.
  if st.enabled == false then
    glyph = "photo-off"
  elseif st.paused then
    glyph = "player-pause"
  end
  barWidget.setGlyph(glyph)
  barWidget.setText("")
  local rows = {}
  local ref = current[st.colorSource or ""] or nil
  if ref == nil then
    for _, r in pairs(current) do
      ref = r
      break
    end
  end
  if ref then
    table.insert(rows, { tr("widget.current"), ref.kind == "wallhaven" and ("Wallhaven " .. tostring(ref.whId)) or util.basename(ref.path or "") })
    if ref.width and ref.height then
      table.insert(rows, { tr("widget.resolution"), string.format("%dx%d", ref.width, ref.height) })
    end
  end
  table.insert(rows, { tr("widget.preset"), tr("preset." .. tostring(st.preset or "local")) })
  if st.enabled and not st.paused and st.nextChangeMs then
    table.insert(rows, { tr("widget.next"), util.formatCountdown(math.max(0, (st.nextChangeMs - util.nowMs()) / 1000)) })
  elseif st.paused then
    table.insert(rows, { tr("widget.next"), tr("status.paused") })
  end
  -- One short row per gesture: a single long row was cut off in the tooltip.
  table.insert(rows, { tr("widget.click"), tr("widget.click_value") })
  table.insert(rows, { tr("widget.right_click"), tr("widget.right_click_value") })
  table.insert(rows, { tr("widget.scroll"), tr("widget.scroll_value") })
  barWidget.setTooltip(rows)
end

noctalia.state.watch("status", render)
noctalia.state.watch("current", render)

function update()
  render()
end

function onClick()
  send("open", {})
end

function onRightClick()
  send("next", {})
end

function onScroll(axis, steps, startsGesture)
  if axis ~= "vertical" or not startsGesture then
    return
  end
  send(steps > 0 and "next" or "prev", {})
end

noctalia.setUpdateInterval(1000)
render()
