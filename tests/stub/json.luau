--!nonstrict
-- Minimal JSON codec standing in for noctalia.json in tests.
local M = {}

local function isArray(t)
  local n = 0
  for k in pairs(t) do
    if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
      return false
    end
    n = n + 1
  end
  for i = 1, n do
    if t[i] == nil then
      return false
    end
  end
  return true
end

local escapes = { ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function encodeString(s)
  return '"' .. string.gsub(s, '[%c"\\]', function(c)
    return escapes[c] or string.format("\\u%04x", string.byte(c))
  end) .. '"'
end

local function encode(v)
  local t = type(v)
  if t == "nil" then
    return "null"
  elseif t == "boolean" then
    return v and "true" or "false"
  elseif t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then
      return "null"
    end
    if math.floor(v) == v and math.abs(v) < 1e15 then
      return string.format("%d", v)
    end
    return string.format("%.14g", v)
  elseif t == "string" then
    return encodeString(v)
  elseif t == "table" then
    if next(v) == nil then
      return "[]"
    end
    local parts = {}
    if isArray(v) then
      for i = 1, #v do
        parts[i] = encode(v[i])
      end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do
      table.insert(keys, tostring(k))
    end
    table.sort(keys)
    for _, k in ipairs(keys) do
      local val = v[k]
      if val == nil then
        val = v[tonumber(k)]
      end
      table.insert(parts, encodeString(k) .. ":" .. encode(val))
    end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  error("cannot encode " .. t)
end

function M.encode(v)
  local ok, out = pcall(encode, v)
  if ok then
    return out
  end
  return nil, out
end

local decodeValue

local function skip(s, i)
  local _, e = string.find(s, "^[ \t\r\n]*", i)
  return e + 1
end

local function decodeString(s, i)
  local buf = {}
  local j = i + 1
  while true do
    local c = string.sub(s, j, j)
    if c == "" then
      error("unterminated string")
    elseif c == '"' then
      return table.concat(buf), j + 1
    elseif c == "\\" then
      local d = string.sub(s, j + 1, j + 1)
      if d == "u" then
        local code = tonumber(string.sub(s, j + 2, j + 5), 16)
        table.insert(buf, utf8.char(code))
        j = j + 6
      else
        local map = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
        table.insert(buf, map[d] or d)
        j = j + 2
      end
    else
      table.insert(buf, c)
      j = j + 1
    end
  end
end

decodeValue = function(s, i)
  i = skip(s, i)
  local c = string.sub(s, i, i)
  if c == "{" then
    local obj = {}
    i = skip(s, i + 1)
    if string.sub(s, i, i) == "}" then
      return obj, i + 1
    end
    while true do
      local key
      key, i = decodeString(s, skip(s, i))
      i = skip(s, i)
      if string.sub(s, i, i) ~= ":" then
        error("expected colon at " .. i)
      end
      local val
      val, i = decodeValue(s, i + 1)
      obj[key] = val
      i = skip(s, i)
      local d = string.sub(s, i, i)
      if d == "}" then
        return obj, i + 1
      elseif d ~= "," then
        error("expected comma at " .. i)
      end
      i = i + 1
    end
  elseif c == "[" then
    local arr = {}
    i = skip(s, i + 1)
    if string.sub(s, i, i) == "]" then
      return arr, i + 1
    end
    while true do
      local val
      val, i = decodeValue(s, i)
      table.insert(arr, val)
      i = skip(s, i)
      local d = string.sub(s, i, i)
      if d == "]" then
        return arr, i + 1
      elseif d ~= "," then
        error("expected comma in array at " .. i)
      end
      i = i + 1
    end
  elseif c == '"' then
    return decodeString(s, i)
  elseif string.sub(s, i, i + 3) == "true" then
    return true, i + 4
  elseif string.sub(s, i, i + 4) == "false" then
    return false, i + 5
  elseif string.sub(s, i, i + 3) == "null" then
    return nil, i + 4
  end
  local num = string.match(s, "^-?%d+%.?%d*[eE]?[-+]?%d*", i)
  if num == nil or num == "" then
    error("unexpected character at " .. i)
  end
  return tonumber(num), i + #num
end

function M.decode(s)
  local ok, v = pcall(decodeValue, s, 1)
  if ok then
    return v
  end
  return nil, v
end

return M
