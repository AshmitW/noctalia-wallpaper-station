--!nonstrict
local util = require("./lib/util.luau")
local ipc = require("./lib/ipc.luau")

local send = ipc.newSender("tile")

local enabled = false

-- Always clickable: with rotation off, left click opens the Rotation screen (whose banner
-- links to the setting) and right click still cycles the preset.
local function render()
  local st = noctalia.state.get("status") or {}
  enabled = st.enabled == true
  local running = enabled and st.paused ~= true
  local label
  if not enabled then
    label = util.tr("tile.rotation_off")
  elseif st.paused then
    -- The tile fits about ten characters; the inactive state already shows it is paused.
    label = util.tr("status.paused")
  else
    label = util.tr("preset." .. tostring(st.preset or "local"))
  end
  shortcut.setLabel(label)
  shortcut.setIcon("photo", "photo-off")
  shortcut.setActive(running)
  shortcut.setEnabled(true)
end

noctalia.state.watch("status", render)

function onClick()
  if enabled then
    send("toggle-pause", {})
  else
    send("open", { layout = "grid", tab = "rotation" })
  end
end

function onRightClick()
  send("cycle-preset", {})
end

render()
