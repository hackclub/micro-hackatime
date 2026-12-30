messages = {
  message_seconds = 8,
  reread_seconds = 1,
  prompt_seconds = 0.5,
  log_size = 1024 * 1024,
  old_plugin = "Hackatime: not recording. Run: micro -plugin remove wakatime, then restart it.",
  no_key = "Hackatime: API key missing or wrong. See https://hackatime.hackclub.com/setup",
}

local SECRET_SETTINGS = { "api_key", "apikey", "proxy" }
local SECRET_VARIABLES = {
  "WAKATIME_API_KEY",
  "https_proxy",
  "HTTPS_PROXY",
  "http_proxy",
  "HTTP_PROXY",
  "all_proxy",
  "ALL_PROXY",
}
local HEX = "[0-9a-fA-F]"
local KEY = HEX:rep(8) .. ("%-" .. HEX:rep(4)):rep(3) .. "%-" .. HEX .. "+"

local cache
local said, queue, showing = {}, {}, false
local stopped = false

function messages.settings()
  local now = system.ticks()
  if not cache or now - cache.time >= messages.reread_seconds then
    config.load()
    cache = {
      time = now,
      disabled = config.flag("disabled", false),
      debug = config.flag("debug", false),
      status_bar = config.flag("status_bar_enabled", true),
    }
  end
  return cache
end

function messages.short(path)
  local home = system.home()
  if home and path:sub(1, #home) == home and path:sub(#home + 1, #home + 1):find("^[/\\]") then
    return "~" .. path:sub(#home + 1)
  end
  return path
end

function messages.reason()
  if messages.settings().disabled then
    return "disabled = true is set in " .. messages.short(config.file()), false
  elseif system.has_plugin("wakatime") then
    return "the wakatime plugin is also installed", true
  end
end

local function add_secret(list, secret)
  local address = secret:gsub("^%a+[%w+.-]*://", "")
  local login = address:match("^(.*)@") or ""
  if login == "" and address:find("\\", 1, true) then
    login = address
  end
  for _, part in ipairs({ secret, login, login:match(":(.*)$") or "" }) do
    if #part > 3 then
      list[#list + 1] = part
    end
  end
end

local function escape(text)
  return (text:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"))
end

function messages.clean(text)
  text = tostring(text):gsub("[ \t\r\n]*[\r\n]+[ \t\r\n]*", " ")
  local secrets = {}
  for _, name in ipairs(SECRET_SETTINGS) do
    add_secret(secrets, config.get(name) or "")
  end
  for _, name in ipairs(SECRET_VARIABLES) do
    add_secret(secrets, system.env(name) or "")
  end
  for _, secret in ipairs(secrets) do
    text = text:gsub(escape(secret), "***")
  end
  return (text:gsub("://[^/ ]*@", "://***@"):gsub(KEY, "***"))
end

function messages.log(text)
  if messages.settings().debug then
    system.make_folder(outbox.folder())
    system.append(outbox.folder() .. "/hackatime.log", messages.clean(text), messages.log_size)
  end
end

function messages.unreadable()
  return "Hackatime: could not read " .. messages.short(config.file())
end

function messages.key_problem()
  local text, missing = system.read(config.file())
  if not text and not missing then
    return messages.unreadable(), "config"
  end
  return messages.no_key, "key"
end

local function clear(text, done)
  system.after(messages.message_seconds, function()
    local bar = system.bar()
    if not bar.HasPrompt and bar.Msg == text then
      bar:Message("")
    end
    if done then
      done()
    end
  end)
end

function messages.show(text, is_problem, done, shown)
  if stopped then
    return
  end
  local bar = system.bar()
  if bar.HasPrompt then
    return system.after(messages.prompt_seconds, function()
      messages.show(text, is_problem, done, shown)
    end)
  end
  text = messages.clean(text)
  messages.log("message: " .. text)
  if is_problem then
    bar:Error(text)
  else
    bar:Message(text)
  end
  if shown then
    shown()
  end
  clear(text, done)
end

local function show_next()
  local message = table.remove(queue, 1)
  showing = message ~= nil
  if message then
    messages.show(message.text, message.is_problem, show_next, message.shown)
  end
end

function messages.once(id, text, is_problem, shown)
  if said[id] then
    return
  end
  said[id] = true
  queue[#queue + 1] = { text = text, is_problem = is_problem, shown = shown }
  if not showing then
    showing = true
    system.after(0.2, show_next)
  end
end

function messages.start()
  stopped = false
end

function messages.stop()
  stopped, showing, queue = true, false, {}
end
