sender = {
  last = nil,
  problem = nil,
  stuck_seconds = 3600,
  touch_seconds = 60,
  on_result = function() end,
  on_problem = function() end,
  prepare = function(_, done)
    done()
  end,
}

local SAFE = { [0] = true, [102] = true, [104] = true, [112] = true }
local NOT_STARTED = { [126] = true, [127] = true, [9009] = true }

local STEP = "trap '' HUP; exec > /dev/null 2>&1; folder=$1; shift; "
  .. '"$@" < "$folder/extra"; code=$?; PATH="$PATH:/usr/bin:/bin"; '
  .. 'case $code in 0|102|104|112) rm -f "$folder"/*.beat "$folder/extra"; rmdir "$folder";; esac; exit $code'

local WINDOWS_STEP = '(call) & "!HACKATIME_CLI!" !HACKATIME_ARGS! < "!HACKATIME_FOLDER!\\extra" > nul 2>&1'
  .. " & set HACKATIME_CODE=!errorlevel!"
  .. "& (for %c in (0 102 104 112) do if !HACKATIME_CODE!==%c"
  .. ' (del /q "!HACKATIME_FOLDER!\\*.beat" "!HACKATIME_FOLDER!\\extra" & rmdir "!HACKATIME_FOLDER!")) > nul 2>&1'
  .. " & call exit %HACKATIME_CODE%"

local unsaved = {}
local current
local again = false

local function quote(value)
  if value:find("^[%w_.:/\\-]+$") and not value:find("[\128-\255]") then
    return value
  end
  value = value:gsub('(\\*)"', '%1%1\\"'):gsub("(\\+)$", "%1%1")
  return '"' .. value .. '"'
end

local function backslashes(path)
  return (path:gsub("/", "\\"))
end

local function windows_command(folder, found, args, quitting)
  local quoted = {}
  for i, arg in ipairs(args) do
    quoted[i] = quote(arg)
  end
  local values = {
    HACKATIME_CLI = backslashes(found.path),
    HACKATIME_ARGS = table.concat(quoted, " "),
    HACKATIME_FOLDER = backslashes(folder),
    HACKATIME_STEP = WINDOWS_STEP,
  }
  if quitting then
    values.WAKATIME_WSL = "off"
  end
  local root = system.env("SystemRoot") or "C:\\Windows"
  return root .. "\\System32\\cmd.exe", { "/d", "/q", "/v:on", "/c", "%HACKATIME_STEP%" }, values
end

function sender.command(folder, found, args, quitting)
  args = cli.with_own(found, args)
  if system.windows then
    return windows_command(folder, found, args, quitting)
  end
  local list = { "-c", STEP, "sh", folder, found.path }
  for _, arg in ipairs(args) do
    list[#list + 1] = arg
  end
  local shell = "/bin/sh"
  if not system.stat(shell) then
    shell = cli.on_path("sh") or shell
  end
  return shell, list
end

local function ready(batch, found, quitting)
  local args, extra = cli.args(found, batch.beats)
  if system.write(batch.folder .. "/extra", extra or "") then
    return sender.command(batch.folder, found, args, quitting)
  end
end

local function trouble(text)
  sender.problem = text
  sender.on_problem()
end

local function cannot_save()
  sender.problem = "Heartbeats could not be saved in " .. outbox.folder()
  sender.on_problem(true)
end

function sender.waiting()
  return outbox.count() + #unsaved
end

local function save()
  while unsaved[1] and outbox.add(unsaved[1]) do
    table.remove(unsaved, 1)
  end
  while #unsaved > outbox.limit do
    table.remove(unsaved, 1)
  end
  return #unsaved == 0
end

local function keep_fresh(run, batch)
  system.after(sender.touch_seconds, function()
    if batch.running and system.ticks() - run.started < sender.stuck_seconds then
      system.touch(batch.folder)
      keep_fresh(run, batch)
    end
  end)
end

local function finished(run, batch, found, code)
  batch.running = false
  local safe = SAFE[code or -1] == true
  if safe then
    outbox.drop(batch)
  else
    outbox.give_back(batch, true)
  end
  if current == run then
    current = nil
  end
  local started = code ~= nil and not NOT_STARTED[code] and system.stat(found.path) ~= nil
  if started then
    sender.last = { code = code, time = system.now() }
    sender.problem = nil
  end
  if again or (safe and outbox.count() > 0) then
    sender.flush()
  end
  if started then
    sender.on_result(code)
  else
    trouble("The uploader could not be started: " .. found.path)
  end
end

local function send(run, found)
  if current ~= run or run.sending then
    return
  end
  run.sending = true
  again = false
  save()
  local batch = outbox.claim()
  if not batch then
    current = nil
    return
  end
  local program, args, values = ready(batch, found)
  if not program then
    outbox.give_back(batch)
    current = nil
    return cannot_save()
  end
  for name, value in pairs(values or {}) do
    system.setenv(name, value)
  end
  batch.running = true
  keep_fresh(run, batch)
  system.run(program, args, function(code)
    finished(run, batch, found, code)
  end)
end

function sender.busy()
  return current ~= nil and system.ticks() - current.started < sender.stuck_seconds
end

function sender.flush()
  if sender.busy() then
    again = true
    return
  end
  current = nil
  local found = cli.find()
  if not found then
    return
  end
  local run = { started = system.ticks() }
  current = run
  local function check()
    if not run.checking then
      run.checking = true
      cli.check(found, function()
        local ok, problem = pcall(send, run, found)
        if not ok then
          current = nil
          error(problem, 0)
        end
      end)
    end
  end
  if not pcall(sender.prepare, found, check) then
    check()
  end
end

function sender.push(beat)
  unsaved[#unsaved + 1] = beat
  if not save() then
    cannot_save()
  end
  sender.flush()
end

function sender.quit()
  save()
  local found = cli.find()
  if not found then
    return
  end
  local batch = outbox.claim()
  if not batch then
    return
  end
  local program, args, values = ready(batch, found, true)
  if not program or not system.detach(program, args, values) then
    outbox.give_back(batch)
  end
end
