--!nonstrict
local M = {}

-- The host reuses an unkeyed node of the same type in place and only applies the props a
-- render sets, so a reused row keeps a flexGrow (or opacity) it no longer has; that spread
-- the grid's header rows down the panel. Setting both on every node makes each render
-- complete.
function M.normalize(node)
  if type(node) ~= "table" then
    return node
  end
  local p = node.props
  if type(p) == "table" then
    if p.flexGrow == nil then
      p.flexGrow = 0
    end
    if p.opacity == nil then
      p.opacity = 1
    end
  end
  for _, child in ipairs(node.children or {}) do
    M.normalize(child)
  end
  return node
end

return M
