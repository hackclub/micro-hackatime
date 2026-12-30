cli = {
  server = "https://hackatime.hackclub.com/api/hackatime/v1",
  override = nil,
  check_seconds = 5,
}

local LOOK_AGAIN = 5
local TIMED_OUT = 124

function cli.plugin()
  return "micro/" .. system.editor .. " micro-hackatime/" .. tostring(VERSION)
end

local function extension()
  return system.windows and ".exe" or ""
end

local function runnable(path)
  if not config.absolute(path) then
    return nil
  end
  if system.windows and path:sub(-4):lower() ~= ".exe" then
    return nil
  end
  if system.runnable(path) then
    return path
  end
end

local looked = {}

function cli.on_path(name)
  local path = system.env("PATH") or ""
  local last, now = looked[name], system.ticks()
  if last and last.path == path and now - last.time < LOOK_AGAIN then
    return last.found
  end
  local found
  for folder in path:gmatch(system.windows and "[^;]+" or "[^:]+") do
    if system.windows then
      folder = folder:gsub('"', "")
    end
    found = runnable(folder .. "/" .. name .. extension())
    if found then
      break
    end
  end
  looked[name] = { path = path, time = now, found = found }
  return found
end

local function chosen(flavor)
  local path = config.options.cli_path
  if not path then
    return nil
  end
  if path:match("^~[/\\]") and system.home() then
    path = system.home() .. path:sub(2)
  end
  if not runnable(path) then
    return nil
  end
  local name = path:match("[^/\\]+$"):lower()
  if name:find("wakatime", 1, true) then
    flavor = "wakatime"
  elseif name:find("hackatime", 1, true) then
    flavor = "hackatime"
  end
  return { path = path, flavor = flavor, managed = false }
end

function cli.wrong_path()
  if config.options.cli_path and not chosen("") then
    return "hackatime.cli_path cannot be run: " .. config.options.cli_path
  end
end

function cli.find()
  if cli.override then
    return cli.override
  end
  local flavor = config.options.cli
  local own = chosen(flavor)
  if own then
    return own
  end
  local os, arch = system.platform()
  local other = flavor == "hackatime" and "wakatime" or "hackatime"
  for _, kind in ipairs({ flavor, other }) do
    local path = cli.on_path(kind .. "-cli")
    if path then
      return { path = path, flavor = kind, managed = false }
    end
    path = runnable(config.resources() .. "/" .. kind .. "-cli-" .. os .. "-" .. arch .. extension())
    if path then
      return { path = path, flavor = kind, managed = true }
    end
  end
end

function cli.with_own(found, args)
  local list = {}
  for _, arg in ipairs(found.args or {}) do
    list[#list + 1] = arg
  end
  for _, arg in ipairs(args) do
    list[#list + 1] = arg
  end
  return list
end

function cli.run(found, args, seconds, done)
  local finished = false
  local function finish(code, output)
    if not finished then
      finished = true
      done(code, output)
    end
  end
  local stop = system.run(found.path, cli.with_own(found, args), finish)
  system.after(seconds, function()
    if not finished then
      stop()
      finish(TIMED_OUT, "")
    end
  end)
end

local answers = {}

local function identity(found)
  local info = system.stat(found.path)
  local parts = cli.with_own(found, { found.path })
  if info then
    parts[#parts + 1] = string.format("%.6f %d", info.modified, info.size)
  end
  return table.concat(parts, "\0")
end

local function lists(help, flag)
  return (help .. " "):find(flag:gsub("%-", "%%-") .. "[^%w-]") ~= nil
end

function cli.supports(found, flag)
  local help = answers[identity(found)]
  return help == nil or lists(help, flag)
end

function cli.surely_supports(found, flag)
  local help = answers[identity(found)]
  return help ~= nil and lists(help, flag)
end

function cli.check(found, done)
  local id = identity(found)
  if answers[id] then
    return done()
  end
  cli.run(found, { "--help" }, cli.check_seconds, function(code, help)
    if code == 0 and help ~= "" then
      answers[id] = help
    end
    done()
  end)
end

function cli.server_flags(found)
  if found.flavor == "wakatime" and not config.get("api_url") then
    return { "--api-url", cli.server }
  end
  return {}
end

local function count(value)
  if value ~= 0 then
    return value
  end
end

local function seconds(time)
  return string.format("%.3f", time)
end

local function extra(beat)
  return {
    entity = beat.entity,
    time = seconds(beat.time),
    lineno = beat.lineno,
    cursorpos = beat.cursorpos,
    lines = beat.lines,
    alternate_language = beat.language,
    alternate_project = beat.alternate_project,
    human_line_changes = count(beat.human_line_changes),
    line_additions = beat.line_additions,
    line_deletions = beat.line_deletions,
    is_write = beat.is_write == true,
    is_unsaved_entity = beat.is_unsaved == true,
  }
end

function cli.args(found, beats)
  local first, args = beats[1], {}
  local function add(flag, value)
    if type(value) == "number" then
      value = string.format("%.0f", value)
    end
    if value then
      args[#args + 1] = flag
      args[#args + 1] = value
    end
  end
  add("--entity", first.entity)
  add("--time", seconds(first.time))
  add("--plugin", first.plugin or cli.plugin())
  add("--lineno", first.lineno)
  add("--cursorpos", first.cursorpos)
  add("--lines-in-file", first.lines)
  add("--alternate-language", first.language)
  add("--alternate-project", first.alternate_project)
  add("--human-line-changes", count(first.human_line_changes))
  if cli.surely_supports(found, "--line-additions") then
    add("--line-additions", first.line_additions)
    add("--line-deletions", first.line_deletions)
  end
  if first.is_write then
    args[#args + 1] = "--write"
  end
  if first.is_unsaved then
    args[#args + 1] = "--is-unsaved-entity"
  end
  for _, flag in ipairs(cli.server_flags(found)) do
    args[#args + 1] = flag
  end
  local ready = ai_logs ~= nil and ai_logs.ready()
  if not ready and cli.supports(found, "--sync-ai-disabled") then
    args[#args + 1] = "--sync-ai-disabled"
  end
  if #beats == 1 then
    return args, nil
  end
  args[#args + 1] = "--extra-heartbeats"
  local others = {}
  for i = 2, #beats do
    others[i - 1] = extra(beats[i])
  end
  return args, records.json(others) .. "\n"
end
