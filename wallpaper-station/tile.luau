--!nonstrict
local util = require("./lib/util.luau")
local ipc = require("./lib/ipc.luau")

local send = ipc.newSender("tile")

local function render()
  local st = noctalia.state.get("status") or {}
  local running = st.enabled == true and st.paused ~= true
  shortcut.setLabel(util.tr("preset." .. tostring(st.preset or "local")))
  shortcut.setIcon("photo", "photo-off")
  shortcut.setActive(running)
  shortcut.setEnabled(st.enabled == true)
end

noctalia.state.watch("status", render)

function onClick()
  send("toggle-pause", {})
end

function onRightClick()
  send("cycle-preset", {})
end

render()
