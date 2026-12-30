VERSION = "1.0.0"

local globals, plugin = _G, _M

local function load_parts()
  local microconfig = import("micro/config")
  local gos = import("os")
  local ioutil = import("io/ioutil")
  local filepath = import("path/filepath")
  local util = import("micro/util")

  local function has(...)
    local _, missing = gos.Stat(filepath.Join(...))
    return not missing
  end

  local plug = filepath.Join(microconfig.ConfigDir, "plug")
  local folders = ioutil.ReadDir(plug)
  for i = 1, #folders do
    local folder = filepath.Join(plug, folders[i]:Name())
    local parts = filepath.Join(folder, "src")
    if has(folder, "hackatime.lua") and has(parts, "system.lua") then
      local files = ioutil.ReadDir(parts)
      for j = 1, #files do
        local name = files[j]:Name():match("^(.+)%.lua$")
        if name then
          local data, unreadable = ioutil.ReadFile(filepath.Join(parts, name .. ".lua"))
          assert(not unreadable, name .. ".lua could not be read")
          setfenv(assert(loadstring(util.String(data), name)), plugin)()
        end
      end
      return
    end
  end
  error("the src folder is missing, install the plugin again")
end

load_parts()

local running, can_run = false, false

local function safely(fn)
  return function(...)
    if running then
      system.guard(fn)(...)
    end
    return true
  end
end

local pressed = safely(function()
  events.input()
end)

local function find_global(_, name)
  local value = globals[name]
  if value ~= nil then
    return value
  elseif type(name) == "string" and (name .. "A"):find("^pre%u") then
    return pressed
  end
end

local function leave(is_last)
  events.leaving(is_last)
  if is_last then
    sender.quit()
    ui.leaving()
  end
end

local leave_typed = safely(function()
  leave(system.only_pane())
end)

local function quit(pane)
  leave_typed()
  pane:Quit()
end

local function command(fn)
  return function()
    if can_run then
      system.guard(fn)()
    else
      ui.cannot_run()
    end
  end
end

local function begin()
  if running or not can_run or not system.is_on("hackatime") then
    return
  end
  running = true
  ui.start()
  events.start(rules.new())
  sender.flush()
end

init = function()
  system.guard(function()
    system.command("hackatime.today", command(today.show))
    system.command("hackatime.info", command(ui.show_info))
    system.add_help("hackatime", "help/hackatime.md")
    can_run = system.supported and config.home() ~= nil
    if can_run then
      setmetatable(plugin, { __index = find_global })
      system.command("quit", quit)
      system.in_status_line("hackatime.status")
      config.load()
      sender.prepare = ai_logs.prepare
    end
  end)()
  return true
end

postinit = function()
  system.guard(function()
    begin()
    if not can_run then
      ui.cannot_run()
    end
  end)()
  return true
end

deinit = safely(function()
  events.leaving(true)
  sender.flush()
  ui.stop()
  running = false
end)

function status()
  if running then
    return system.guard(today.status)() or ""
  end
  return ""
end

onBeforeTextEvent = safely(function(buffer, event)
  events.edit(buffer, event)
end)

local look = safely(function()
  events.look()
end)

onAnyEvent = function()
  if not running then
    system.guard(begin)()
  end
  return look()
end

preUndo = safely(function()
  events.before_undo("Undo")
end)

onUndo = safely(function()
  events.after_undo("Undo")
end)

preRedo = safely(function()
  events.before_undo("Redo")
end)

onRedo = safely(function()
  events.after_undo("Redo")
end)

prePlayMacro = safely(function()
  events.macro(true)
end)

onPlayMacro = safely(function()
  events.macro(false)
end)

onSave = safely(function()
  events.saved()
end)

onSaveAs = onSave
onSaveAll = onSave

preQuit = safely(function()
  events.input()
  leave(system.only_pane())
end)

preForceQuit = preQuit

preQuitAll = safely(function()
  events.input()
  leave(true)
end)
