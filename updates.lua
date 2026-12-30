updates = {
  url = "https://raw.githubusercontent.com/hackclub/micro-hackatime/main/repo.json",
  page = "github.com/hackclub/micro-hackatime#updating",
}

local HOUR = 60 * 60
local DAY = 24 * HOUR
local NUMBER = "^(%d+)%.(%d+)%.(%d+)$"

local running
local fetching = false

local function file()
  return outbox.folder() .. "/updates"
end

local function read()
  local saved = records.read(system.read(file())) or {}
  local kept = {}
  for name, kind in pairs({ latest = "string", told = "string", next_check = "number" }) do
    if type(saved[name]) == kind then
      kept[name] = saved[name]
    end
  end
  return kept
end

local function write(saved)
  system.make_folder(outbox.folder())
  return system.write(file(), records.write(saved))
end

local function is_newer(one, other)
  local a = { one:match(NUMBER) }
  local b = { other:match(NUMBER) }
  for i = 1, 3 do
    local x, y = tonumber(a[i] or -1), tonumber(b[i] or -1)
    if x ~= y then
      return x > y
    end
  end
  return false
end

function updates.version_in(text)
  local newest
  for version in text:gmatch('"Version"[ \t\r\n]*:[ \t\r\n]*"(%d+%.%d+%.%d+)"') do
    if not newest or is_newer(version, newest) then
      newest = version
    end
  end
  return newest
end

function updates.available()
  if not config.options.check_updates then
    return nil
  end
  local latest = read().latest
  if latest and is_newer(latest, VERSION) then
    return latest
  end
end

function updates.how()
  if system.knows_repo("micro-hackatime") then
    return "Run: micro -plugin update hackatime"
  end
  return "See " .. updates.page
end

function updates.text(latest)
  local mine = ""
  if system.knows_repo("micro-hackatime") then
    mine = ", you have " .. VERSION
  end
  return "Hackatime " .. latest .. " is out" .. mine .. ". " .. updates.how()
end

local function tell()
  local latest = updates.available()
  if not latest or read().told == latest then
    return
  end
  messages.once("update " .. latest, updates.text(latest), false, function()
    local saved = read()
    saved.told = latest
    write(saved)
  end)
end

local function arrived(this, text)
  fetching = false
  local latest = text and updates.version_in(text)
  messages.log("newest version: " .. (latest or "could not be checked"))
  if running ~= this or not latest then
    return
  end
  local saved = read()
  saved.latest = latest
  saved.next_check = system.now() + DAY
  write(saved)
  tell()
end

function updates.check()
  local this = running
  if not this or fetching or not config.options.check_updates or messages.reason() then
    return
  end
  tell()
  local saved, now = read(), system.now()
  local wait = (saved.next_check or 0) - now
  if wait > 0 and wait <= DAY then
    return
  end
  saved.next_check = now + HOUR
  if not write(saved) then
    return
  end
  fetching = install.fetch(updates.url, function(text)
    arrived(this, text)
  end) ~= nil
end

local function again(this)
  if running == this then
    updates.check()
    system.after(HOUR, function()
      again(this)
    end)
  end
end

function updates.start()
  local this = {}
  running = this
  again(this)
end

function updates.stop()
  running = nil
end
