config = {}

config.options = { cli = "hackatime", cli_path = nil, ai_transcripts = true, check_updates = true }

local CLIS = { hackatime = true, wakatime = true }
local SPACE = "[ \t\r\n\f\v]"

local function trim(text)
  return (text:gsub("^" .. SPACE .. "+", ""):gsub(SPACE .. "+$", ""))
end

function config.load()
  local cli = system.option("cli", "hackatime")
  local path = system.option("cli_path", "")
  local transcripts = system.option("ai_transcripts", true)
  local updates = system.option("check_updates", true)
  config.options = {
    cli = CLIS[cli] and cli or "hackatime",
    cli_path = type(path) == "string" and path ~= "" and path or nil,
    ai_transcripts = transcripts == true,
    check_updates = updates ~= false,
  }
end

local function waka_home()
  local path = system.env("WAKATIME_HOME")
  if not path or path:sub(1, 1) ~= "~" then
    return path
  end
  if path == "~" or path:match("^~[/\\]") then
    return ((system.env("HOME") or system.home()) .. path:sub(2):gsub("[/\\]+$", ""))
  end
end

function config.home()
  return waka_home() or system.home()
end

function config.resources()
  return config.home() .. "/.wakatime"
end

function config.internal_file()
  return (waka_home() or config.resources()) .. "/wakatime-internal.cfg"
end

function config.absolute(path)
  if system.windows then
    return path:match("^[a-zA-Z]:[/\\]") ~= nil or path:match("^[/\\][/\\]") ~= nil
  end
  return path:sub(1, 1) == "/"
end

function config.file()
  local own = config.home() .. "/.wakatime.cfg"
  if waka_home() then
    return own
  end
  local _, missing = system.stat(own)
  if not missing then
    return own
  end
  local xdg = system.env("XDG_CONFIG_HOME")
  if not (xdg and config.absolute(xdg)) then
    xdg = config.home() .. "/.config"
  end
  local other = xdg .. "/wakatime/wakatime.cfg"
  return system.stat(other) and other or own
end

local function clean(value)
  value = trim(value)
  local quote = value:sub(1, 1) == "`" and "`" or #value > 3 and value:sub(1, 3) == '"""' and '"""'
  if quote then
    value = value:sub(#quote + 1):match("^(.*)" .. quote) or ""
  else
    value = trim((value:gsub("[#;].*", "")))
  end
  return (value:gsub("^[\"']+", ""):gsub("[\"']+$", ""))
end

local function parse(text)
  local settings, section = {}, nil
  for line in text:gsub("^\239\187\191", ""):gmatch("[^\n]+") do
    line = trim(line)
    local name = line:match("^%[(.-)%]$")
    if name then
      section = trim(name):lower()
    elseif section == "settings" and not line:match("^[;#]") then
      local key, value = line:match("^([^=]+)=(.*)$")
      if key then
        settings[trim(key):lower()] = clean(value)
      end
    end
  end
  return settings
end

local cache = { settings = {} }

local function settings()
  local path = config.file()
  local info = system.stat(path)
  local stamp = info and table.concat({ path, info.modified, info.size }, "\0")
  if stamp ~= cache.stamp then
    local text = info and system.read(path)
    cache = { stamp = text and stamp, settings = parse(text or "") }
  end
  return cache.settings
end

function config.get(key)
  local value = settings()[key:lower()]
  if value ~= "" then
    return value
  end
end

local function lookup(text, wanted)
  if text:find("\0", 1, true) or text:find("\\[ \t\r\n\f\v\128-\255]*[\128-\255]" .. SPACE .. "*\n") then
    return nil
  end
  local section, found
  local mark
  local joined, value_above = false, false
  local whole = text:gsub("^\239\187\191", "") .. "\n"
  for line in whole:gmatch("([^\n]*)\n") do
    local rest, indented = trim(line), line:find("^" .. SPACE) ~= nil
    local name, value = rest:match("^([^=:]+)[=:](.*)$")
    if mark then
      local after = rest:match("^.*" .. mark .. "(.*)$")
      if after and after:sub(-1) ~= "\\" then
        mark = nil
      end
    elseif joined then
      joined = rest:sub(-1) == "\\"
    elseif rest == "" or rest:find("^[#;]") then
      if not indented then
        value_above = false
      end
    elseif (value_above and indented) or rest:find("^[^!-~]") or rest:find('^["`]') then
      return nil
    elseif rest:sub(1, 1) == "[" then
      section, value_above = rest:match("^%[(.*)%]"), false
      if not section then
        return nil
      end
    else
      value_above = name ~= nil
      if name then
        value = trim(value)
        if value:find("^[\128-\255]") then
          return nil
        end
        mark = value:match('^"""')
        if not mark then
          mark = value:match("^`")
        end
        joined = false
        if not mark then
          joined = value:sub(-1) == "\\"
        elseif value:find(mark, #mark + 1, true) then
          mark = nil
        end
        if mark or joined then
          value = ""
        else
          value = clean(value)
        end
        if not value:find("[a-zA-Z0-9]") or value:find("%(", 1, true) then
          value = ""
        end
        if section == "internal" and trim(name) == wanted then
          found = value
        end
      end
    end
  end
  if found ~= "" then
    return found
  end
end

function config.internal(key)
  local text, missing = system.read(config.internal_file())
  local unreadable = false
  if not text then
    unreadable = not missing
  end
  local found = lookup(text or "", key)
  return found, unreadable
end

local BOOLEANS = { ["true"] = true, t = true, ["1"] = true, ["false"] = false, f = false, ["0"] = false }

function config.flag(key, default)
  local value = BOOLEANS[(config.get(key) or ""):lower()]
  if value == nil then
    return default
  end
  return value
end

function config.has_key()
  local key = config.get("api_key") or config.get("apikey") or config.get("api_key_vault_cmd")
  return (key or system.env("WAKATIME_API_KEY")) ~= nil
end
