ui = {}

local RESULTS = {
  [0] = "ok",
  [102] = "saved for later, could not reach Hackatime",
  [103] = "not sent, could not read the config file",
  [104] = "saved for later, no working API key",
  [112] = "saved for later, Hackatime asked to wait a bit",
}
local NEEDS_NEWER = "Hackatime needs Micro 2.0.14 or newer. Get it at micro-editor.github.io"
local NEEDS_HOME = "Hackatime: not recording, because it could not find your home folder."

local running
local begun = false
local last_reason = false
local logged_error

local function tell_key()
  local text, id = messages.key_problem()
  messages.once(id, text, true)
end

local get_uploader
local turn = 0

local function get_uploader_later(this, seconds)
  turn = turn + 1
  local mine = turn
  system.after(seconds, function()
    if running ~= this or turn ~= mine then
      return
    elseif messages.reason() or system.bar().HasPrompt then
      get_uploader_later(this, math.max(seconds, 2))
    else
      get_uploader(this)
    end
  end)
end

local function tell_install(problem)
  if cli.wrong_path() then
    problem = "hackatime.cli_path cannot be run. See > hackatime.info"
  end
  local step = problem:match("the (%a+) step failed")
  local text = "Hackatime: " .. problem
  if step then
    text = "Hackatime: could not install its uploader (" .. step .. "). See > hackatime.info"
  elseif #text > 79 then
    text = "Hackatime: could not get its uploader. See > hackatime.info"
  end
  messages.once(text, text, true)
end

function get_uploader(this)
  local before = cli.find()
  install.ensure(function(ok, problem, seconds)
    install.problem = problem
    if not ok then
      messages.log(problem)
      if seconds ~= install.lock_wait then
        tell_install(problem)
      end
      get_uploader_later(this, seconds)
    else
      messages.log("the uploader is ready")
      if not before then
        sender.flush()
      end
    end
  end)
end

local function begin(this)
  if running ~= this or begun then
    return
  end
  begun = true
  if not config.has_key() and not config.get("import_cfg") then
    tell_key()
  end
  get_uploader(this)
  updates.start()
end

function ui.blocked()
  local why, is_old_plugin = messages.reason()
  if why ~= last_reason then
    last_reason = why
    if why then
      messages.log("not recording: " .. why)
    else
      messages.log("recording")
    end
  end
  if is_old_plugin then
    messages.once("old plugin", messages.old_plugin, true)
  end
  local this = running
  if not why and this and not this.asked then
    this.asked = true
    system.after(0.2, function()
      begin(this)
    end)
  end
  return why
end

local function describe(code)
  local text = RESULTS[code] or "failed"
  if code == 0 then
    return text
  end
  return text .. " (code " .. code .. ")"
end

local function uploaded(code)
  messages.log("upload: " .. describe(code))
  if system.last_error and system.last_error ~= logged_error then
    logged_error = system.last_error
    messages.log("problem: " .. logged_error)
  end
  if code == 103 then
    messages.once("config", messages.unreadable(), true)
  elseif code == 104 then
    tell_key()
  end
end

local function tell_problem(is_saving)
  if is_saving then
    return messages.once("save", "Hackatime: could not save your time. See > hackatime.info", true)
  end
  messages.once("start", "Hackatime: could not start its uploader. See > hackatime.info", true)
end

local function ai_logs_state()
  if not ai_logs.enabled() then
    return "off"
  elseif ai_logs.problem then
    return "off for now, " .. ai_logs.problem
  end
  return "on"
end

local function key_state()
  if config.has_key() then
    return "yes"
  elseif config.get("import_cfg") then
    return "not here, but import_cfg is set"
  end
  return "no"
end

local function recording_state(found)
  local why, pane = messages.reason(), system.pane()
  if why then
    return "no, because " .. why
  elseif not system.is_on("hackatime") then
    return "no, because it is turned off. Run: set hackatime on"
  elseif pane and snapshot.is_off(pane.Buf) then
    return "not this file, because hackatime is turned off for it"
  elseif not found then
    return "yes, but nothing can be sent without the uploader"
  end
  return "yes"
end

local function uploader_state(found, version)
  if found then
    return found.flavor .. "-cli " .. version
  elseif install.downloading then
    return "still being downloaded"
  end
  return "not found"
end

function ui.info(version)
  local lines = {}
  local function add(label, value)
    lines[#lines + 1] = messages.clean(string.format("%-14s %s", label .. ":", value))
  end
  local found, last = cli.find(), sender.last
  add("Recording", recording_state(found))
  if last then
    add("Last upload", system.date(last.time) .. ", " .. describe(last.code))
  else
    add("Last upload", "nothing yet")
  end
  add("Waiting", sender.waiting() .. " to send")
  local problems = {}
  if not found and not install.downloading then
    problems[#problems + 1] = install.problem
  end
  problems[#problems + 1] = cli.wrong_path()
  problems[#problems + 1] = sender.problem
  problems[#problems + 1] = today.problem
  problems[#problems + 1] = install.last_error
  problems[#problems + 1] = system.last_error
  local listed = {}
  for _, problem in ipairs(problems) do
    if not listed[problem] then
      add("Problem", problem)
    end
    listed[problem] = true
  end
  lines[#lines + 1] = ""
  add("Plugin", VERSION)
  local newest = updates.available()
  if newest then
    add("Update", newest .. " is out. " .. updates.how())
  end
  add("Micro", system.editor)
  add("Uploader", uploader_state(found, version))
  if found then
    add("Uploader path", messages.short(found.path))
  end
  local file, missing = messages.short(config.file()), ""
  if not system.stat(config.file()) then
    missing = " (does not exist)"
  end
  add("Config file", file .. missing)
  add("API key found", key_state())
  add("AI chat logs", ai_logs_state())
  return lines
end

local function show_info(version)
  system.show_page("Hackatime, press Ctrl-q to close", table.concat(ui.info(version), "\n"))
end

function ui.show_info()
  local found = cli.find()
  if not found then
    return show_info("")
  end
  today.ask(found, { "--version" }, 3, function(code, text)
    local version = code == 0 and text:match("%d+%.%d+[0-9a-zA-Z.+-]*")
    show_info(version or "(version unknown)")
  end)
end

function ui.start()
  running, begun, last_reason = {}, false, false
  messages.start()
  events.blocked = ui.blocked
  sender.on_result = uploaded
  sender.on_problem = tell_problem
  messages.log("started, " .. cli.plugin())
end

function ui.leaving()
  ai_logs.stop()
  if install.stop() then
    get_uploader_later(running, 2)
  end
end

function ui.stop()
  running = nil
  messages.stop()
  updates.stop()
  install.stop()
end

function ui.cannot_run()
  system.bar():Error(system.supported and NEEDS_HOME or NEEDS_NEWER)
end
