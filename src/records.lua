records = {}

local HEAD, TAIL = "hackatime 1\n", "end\n"
local ESCAPES = { ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["="] = "\\e" }
local UNESCAPES = { ["\\"] = "\\", n = "\n", r = "\r", e = "=" }
local KINDS = { string = "s", number = "n", boolean = "b" }
local JSON = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function sorted(value)
  local keys = {}
  for key in pairs(value) do
    keys[#keys + 1] = key
  end
  table.sort(keys)
  return keys
end

local function escape(text)
  return (text:gsub("[\\\n\r=]", ESCAPES))
end

local function unescape(text)
  if not text:gsub("\\[\\nre]", ""):find("\\", 1, true) then
    return (text:gsub("\\(.)", UNESCAPES))
  end
end

function records.write(value)
  local parts = { HEAD }
  for _, key in ipairs(sorted(value)) do
    local item = value[key]
    local text
    if type(item) == "number" then
      text = string.format("%.17e", item)
    else
      text = escape(tostring(item))
    end
    parts[#parts + 1] = KINDS[type(item)] .. " " .. escape(key) .. "=" .. text .. "\n"
  end
  parts[#parts + 1] = TAIL
  return table.concat(parts)
end

local function parse(kind, text)
  if kind == "s" then
    return unescape(text)
  elseif kind == "n" then
    return tonumber(text)
  elseif text == "true" or text == "false" then
    return text == "true"
  end
end

function records.read(text)
  if type(text) ~= "string" or #text < #HEAD + #TAIL or text:sub(1, #HEAD) ~= HEAD or text:sub(-#TAIL) ~= TAIL then
    return nil
  end
  local body = text:sub(#HEAD + 1, -#TAIL - 1)
  if body ~= "" and body:sub(-1) ~= "\n" then
    return nil
  end
  local value = {}
  for line in body:gmatch("([^\n]*)\n") do
    local kind, key, item = line:match("^([snb]) ([^=]*)=([^=]*)$")
    if not kind then
      return nil
    end
    key, item = unescape(key), parse(kind, item)
    if key == nil or item == nil then
      return nil
    end
    value[key] = item
  end
  return value
end

local function quote(text)
  local escaped = text:gsub('[\0-\31"\\]', function(char)
    return JSON[char] or string.format("\\u%04x", char:byte())
  end)
  return '"' .. escaped .. '"'
end

local function encode(item)
  if type(item) == "string" then
    return quote(item)
  elseif type(item) == "boolean" then
    return tostring(item)
  elseif item ~= item or item == math.huge or item == -math.huge then
    return "null"
  elseif item == math.floor(item) and math.abs(item) < 1e15 then
    return string.format("%.0f", item)
  end
  return string.format("%.17g", item)
end

function records.json(list)
  local objects = {}
  for i, value in ipairs(list) do
    local fields = {}
    for _, key in ipairs(sorted(value)) do
      fields[#fields + 1] = quote(key) .. ":" .. encode(value[key])
    end
    objects[i] = "{" .. table.concat(fields, ",") .. "}"
  end
  return "[" .. table.concat(objects, ",") .. "]"
end
