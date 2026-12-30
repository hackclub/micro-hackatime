install = {
  base_url = "https://github.com/hackclub/hackatime-cli/releases/latest/download",
  last_error = nil,
  problem = nil,
  downloading = false,
  unusable = false,
  lock_wait = 60,
  failure_wait = 10 * 60 + 5,
}

local LIST_NAME = "checksums_sha256.txt"
local MEMORY_FIELDS = { checksum = "string", size = "number", checked = "number", failed = "number", message = "string" }
local PROXY_NAMES = { "https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY" }
local NOT_STARTED = { [126] = true, [127] = true, [9009] = true }
local TIMED_OUT = 124
local CHECK_SECONDS = 4 * 60 * 60
local RETRY_SECONDS = 10 * 60
local STALE_SECONDS = 10 * 60
local SLICE_SECONDS = 0.004
local SLICE_PAUSE = 0.005

local STEP = 'cd "$1" || exit 1; input=$2; shift 2; exec "$@" < "$input" 2> /dev/null'
local READ_PROXY = 'IFS= read -r https_proxy; export https_proxy; exec "$@"'

local function extension()
  return system.windows and ".exe" or ""
end

local function fail(step, detail)
  error({ message = string.format("Could not install hackatime-cli, the %s step failed: %s.", step, detail) }, 0)
end

local function base_name(path)
  return path:match("[^/\\]+$") or path
end

local function shell()
  if system.stat("/bin/sh") then
    return "/bin/sh"
  end
  return cli.on_path("sh") or "/bin/sh"
end

local function quote(arg)
  if arg:find("^[%w_.:/\\=+-]+$") then
    return arg
  end
  return '"' .. arg .. '"'
end

local function system_folder()
  return (system.env("SystemRoot") or "C:\\Windows") .. "\\System32"
end

local slot = 0

local function windows_command(folder, cmd, input)
  slot = slot % 8 + 1
  local name, quoted = "HACKATIME_RUN_" .. slot, {}
  for i, arg in ipairs(cmd) do
    quoted[i] = quote(arg)
  end
  local step = 'cd /d "!' .. name .. '_FOLDER!" && ' .. table.concat(quoted, " ") .. " < " .. (input or "nul") .. " 2> nul"
  local values = { [name] = step, [name .. "_FOLDER"] = folder:gsub("/", "\\") }
  return system_folder() .. "\\cmd.exe", { "/d", "/q", "/v:on", "/c", "%" .. name .. "%" }, values
end

function install.command(folder, cmd, input)
  if system.windows then
    return windows_command(folder, cmd, input)
  end
  local args = { "-c", STEP, "sh", folder, input or "/dev/null" }
  for _, arg in ipairs(cmd) do
    args[#args + 1] = arg
  end
  return shell(), args
end

function install.run(folder, cmd, opts, done)
  local finished, input = false, nil
  local function finish(result)
    if finished then
      return
    end
    finished = true
    if input then
      system.remove(folder .. "/" .. input)
    end
    if result then
      done(result)
    end
  end
  if opts.stdin then
    input = "input.tmp-" .. system.unique()
    if not system.write(folder .. "/" .. input, opts.stdin) then
      error("cannot write in " .. folder)
    end
  end
  local program, args, values = install.command(folder, cmd, input)
  for name, value in pairs(values or {}) do
    system.setenv(name, value)
  end
  local kill = system.run(program, args, function(code, output)
    finish({ code = code, stdout = output })
  end)
  local function stop(result)
    if not finished then
      kill()
      finish(result)
    end
  end
  system.after(opts.timeout, function()
    stop({ code = TIMED_OUT })
  end)
  return function()
    stop()
  end
end

local function start(work, done)
  local thread = coroutine.create(work)
  local stop, cancelled
  local function continue(result)
    stop = nil
    if cancelled then
      return
    end
    local ok, value = coroutine.resume(thread, result)
    if coroutine.status(thread) == "dead" then
      done(ok, value)
    elseif type(value) == "number" then
      system.after(value, continue)
    else
      local started, handle = pcall(install.run, value.folder, value.cmd, value.opts, continue)
      if started then
        stop = handle
      else
        system.after(0.01, function()
          continue({})
        end)
      end
    end
  end
  continue()
  return function()
    cancelled = true
    if stop then
      stop()
    end
  end
end

local function run(folder, cmd, opts)
  opts = opts or { timeout = 60 }
  local result = coroutine.yield({ folder = folder, cmd = cmd, opts = opts })
  local code, name = result.code, base_name(cmd[1])
  if code == 0 then
    return result.stdout or ""
  elseif not code or NOT_STARTED[code] then
    return nil, name .. " could not be started"
  elseif code == TIMED_OUT or code == -1 then
    return nil, name .. " took too long or was stopped"
  end
  return nil, string.format("%s ended with code %.0f", name, code)
end

function install.find_tool(names, folder)
  for _, name in ipairs(names) do
    local path
    if folder then
      path = folder .. "\\" .. name .. ".exe"
      if not system.stat(path) then
        path = nil
      end
    else
      path = cli.on_path(name)
    end
    if path then
      return path, name
    end
  end
end

local function tool(names)
  return install.find_tool(names, system.windows and system_folder() or nil)
end

local function add(list, more)
  for _, item in ipairs(more) do
    list[#list + 1] = item
  end
  return list
end

function install.download_command(program, url, file, seconds, proxy)
  local opts = { timeout = seconds + 5 }
  if base_name(program):find("wget", 1, true) then
    local cmd = {}
    if proxy then
      opts.stdin = proxy .. "\n"
      cmd = { shell(), "-c", READ_PROXY, "sh" }
    end
    add(cmd, { program, "--no-config", "--no-netrc", "--quiet", "--tries=2", "--timeout=20" })
    return add(cmd, { "--output-document=" .. file, url }), opts
  end
  local protocol = url:find("^file://") and "=file" or "=https"
  local cmd = { program, "-q", "--silent", "--fail", "--location" }
  add(cmd, { "--proto", protocol, "--proto-redir", protocol })
  add(cmd, { "--connect-timeout", "20", "--max-time", tostring(seconds) })
  if proxy then
    opts.stdin = 'proxy = "' .. proxy:gsub('[\\"]', "\\%0") .. '"\n'
    add(cmd, { "--config", "-" })
  end
  return add(cmd, { "--output", file, url }), opts
end

local function downloader()
  return tool(system.windows and { "curl" } or { "curl", "wget" })
end

local function proxy_setting()
  local proxy = config.get("proxy")
  if proxy and proxy:find("\\", 1, true) and not proxy:find("://", 1, true) then
    return nil
  end
  return proxy
end

function install.fetch(url, done)
  local program = downloader()
  if not program then
    return nil
  end
  local folder = outbox.folder()
  system.make_folder(folder)
  local cmd, opts = install.download_command(program, url, "-", 30, proxy_setting())
  local started, stop = pcall(install.run, folder, cmd, opts, function(result)
    done(result.code == 0 and result.stdout or nil)
  end)
  return started and stop or nil
end

local function download(name, dir, seconds)
  local base = install.base_url
  if not base:find("^https://") and not base:find("^file://") then
    fail("download", "the address is not https")
  end
  local program = downloader()
  if not program then
    fail("download", system.windows and "Windows' own curl.exe is missing" or "it needs curl or wget")
  end
  local cmd, opts = install.download_command(program, base .. "/" .. name, name, seconds, proxy_setting())
  local ok, problem = run(dir, cmd, opts)
  if not ok then
    fail("download", problem)
  end
end

local function listed_checksum(path, name)
  local text = system.read(path) or ""
  for line in text:gmatch("[^\r\n]+") do
    local checksum, file = line:match("^(%x+)%s+(%S+)%s*$")
    if checksum and #checksum == 64 and file == name then
      return checksum:lower()
    end
  end
  fail("checksum", "the release does not list " .. name)
end

local function file_checksum(name, dir)
  local program, kind = tool(system.windows and { "certutil" } or { "sha256sum", "shasum" })
  if not program then
    fail("checksum", system.windows and "certutil.exe is missing" or "it needs sha256sum or shasum")
  end
  local cmd = ({
    certutil = { program, "-hashfile", name, "SHA256" },
    sha256sum = { program, name },
    shasum = { program, "-a", "256", name },
  })[kind]
  local text, problem = run(dir, cmd)
  if not text then
    fail("checksum", problem)
  end
  for line in text:gmatch("[^\r\n]+") do
    local checksum = line:match("^%x+")
    if system.windows then
      checksum = line:gsub("%s", "")
    end
    if checksum and #checksum == 64 and checksum:find("^%x+$") then
      return checksum:lower()
    end
  end
  fail("checksum", kind .. " gave no checksum")
end

function install.uses_tar()
  return system.windows
end

local function unpack_with_tar(zip, name, dir, folder)
  local program = tool({ "tar" })
  if not program then
    fail("unpack", "Windows' own tar.exe is missing")
  end
  local list, problem = run(dir, { program, "-tf", zip })
  if not list then
    fail("unpack", problem)
  end
  local names = {}
  for line in list:gmatch("[^\r\n]+") do
    names[#names + 1] = line
  end
  if #names ~= 1 or names[1] ~= name then
    fail("unpack", "the zip does not hold just " .. name)
  end
  local ok
  ok, problem = run(folder, { program, "-xf", "../" .. zip, name })
  if not ok then
    fail("unpack", problem)
  end
end

local function unpack_here(zip, name, dir, folder)
  local archive = system.open_zip(dir .. "/" .. zip)
  if not archive then
    fail("unpack", "the zip cannot be read")
  end
  local first = archive.entries[1]
  if #archive.entries ~= 1 or first.name ~= name then
    archive.close()
    fail("unpack", "the zip does not hold just " .. name)
  end
  local copy = first.file and archive.unpack(1, folder .. "/" .. name)
  local ended, complete = not copy, false
  while not ended do
    ended, complete = copy(SLICE_SECONDS)
    if not ended then
      coroutine.yield(SLICE_PAUSE)
    end
  end
  archive.close()
  if not complete then
    fail("unpack", name .. " cannot be read from the zip")
  end
end

local function unpack_file(zip, name, dir)
  local folder = dir .. "/new"
  if not system.new_folder(folder) then
    fail("unpack", "no folder can be made in " .. dir)
  end
  if install.uses_tar() then
    unpack_with_tar(zip, name, dir, folder)
  else
    unpack_here(zip, name, dir, folder)
  end
  local path = folder .. "/" .. name
  local info = system.lstat(path)
  if not info or not info.file or info.size == 0 then
    fail("unpack", name .. " is not a proper file")
  end
  return path, info.size
end

local function put_back(dir, target)
  local old = dir .. "/old" .. extension()
  if system.lstat(old) and not system.lstat(target) then
    return system.rename(old, target)
  end
  return true
end

local function patiently(try)
  for _ = 1, system.windows and 20 or 1 do
    if try() then
      return true
    end
    coroutine.yield(0.1)
  end
  return false
end

local function put_in_place(new, target, dir)
  if not system.windows and not system.make_runnable(new) then
    fail("install", "the new file cannot be made runnable")
  end
  local placed = patiently(function()
    if system.rename(new, target) then
      return true
    end
    local info = system.lstat(target)
    if system.windows and info and info.file and system.rename(target, dir .. "/old" .. extension()) then
      if system.rename(new, target) then
        return true
      end
      put_back(dir, target)
    end
    return false
  end)
  if not placed then
    patiently(function()
      return put_back(dir, target)
    end)
    fail("install", "the new file cannot be put in " .. config.resources())
  end
end

local function within(time, seconds)
  local passed = system.now() - time
  return passed >= 0 and passed < seconds
end

local function stale(info)
  return math.abs(system.now() - info.modified) > STALE_SECONDS
end

local function have_folder(path)
  system.make_folder(path)
  local info = system.stat(path)
  return info ~= nil and info.folder
end

local function memory_file()
  return outbox.folder() .. "/install"
end

local function recall()
  local saved, memory = records.read(system.read(memory_file())) or {}, {}
  for field, kind in pairs(MEMORY_FIELDS) do
    if type(saved[field]) == kind then
      memory[field] = saved[field]
    end
  end
  return memory
end

local function remember(memory)
  local ok, written = pcall(function()
    system.make_folder(outbox.folder())
    return system.write(memory_file(), records.write(memory))
  end)
  return ok and written
end

local function installed(memory, target)
  local info = system.stat(target)
  return info ~= nil and not info.folder and info.size == memory.size
end

local function too_early(memory, target)
  if memory.failed and memory.message and within(memory.failed, RETRY_SECONDS) then
    return true, memory.message
  end
  return memory.checked ~= nil and within(memory.checked, CHECK_SECONDS) and installed(memory, target)
end

local function make_folder(path)
  local ok, exists
  for _ = 1, 20 do
    ok, exists = system.new_folder(path)
    if not system.windows or ok or exists then
      break
    end
    coroutine.yield(0.05)
  end
  return ok, exists
end

local function take_lock(path)
  local ok, exists = make_folder(path)
  if exists then
    local info = system.lstat(path)
    if info and not stale(info) then
      return nil
    end
    if info then
      system.remove(path)
    end
    ok, exists = make_folder(path)
    info = not ok and system.lstat(path) or nil
    if info and stale(info) then
      fail("install", "an old lock is in the way, delete " .. path)
    end
  end
  if ok then
    return system.lstat(path)
  elseif not exists then
    fail("install", "no folder can be made in " .. config.resources())
  end
end

local function drop_lock(path, lock)
  if system.same(lock, system.lstat(path)) then
    system.remove(path)
  end
end

local function clean_up(home, target)
  local missing = system.lstat(target) == nil
  for _, name in ipairs(system.list(home)) do
    if name:find("^hackatime%-micro%-tmp%-%d+%-%d+%-%d+$") then
      local path = home .. "/" .. name
      local info = system.lstat(path)
      if info and info.folder and put_back(path, target) and stale(info) then
        system.remove_all(path)
      end
    end
  end
  return missing and system.lstat(target) ~= nil
end

local function update(name, target, dir, memory)
  local zip = name .. ".zip"
  download(LIST_NAME, dir, 45)
  local wanted = listed_checksum(dir .. "/" .. LIST_NAME, zip)
  if wanted == memory.checksum and installed(memory, target) then
    return { checksum = wanted, size = memory.size, checked = system.now() }
  end
  download(zip, dir, 300)
  if file_checksum(zip, dir) ~= wanted then
    fail("checksum", "the download is not the file the release lists")
  end
  local new, size = unpack_file(zip, name .. extension(), dir)
  put_in_place(new, target, dir)
  return { checksum = wanted, size = size, checked = system.now() }
end

local function has_proxy()
  if config.get("proxy") then
    return true
  end
  for _, name in ipairs(PROXY_NAMES) do
    if system.env(name) then
      return true
    end
  end
  return false
end

local function safe_text(problem)
  local text = tostring(problem)
  if not has_proxy() then
    return text
  end
  local place = text:match("^([%l_]+:%d+): ")
  return (place and place .. ": " or "") .. "the rest is not shown because a proxy is set"
end

local abandon

local function check(callback)
  local home = config.resources()
  if not config.absolute(home) then
    if cli.find() then
      return callback(true)
    end
    local example = system.windows and "C:\\Users\\me" or "/home/me"
    local message = "Could not install hackatime-cli: WAKATIME_HOME has to be a full path, like " .. example .. "."
    return callback(false, message, install.failure_wait)
  end
  local lock_path = home .. "/hackatime-micro.lock"
  local os, arch = system.platform()
  local name = "hackatime-cli-" .. os .. "-" .. arch
  local target = home .. "/" .. name .. extension()
  local lock, dir, memory, held, cancel
  install.last_error = nil

  local function tidy_up()
    install.downloading = false
    abandon = nil
    if dir then
      pcall(function()
        if put_back(dir, target) then
          system.remove_all(dir)
        end
      end)
    end
    if lock then
      pcall(drop_lock, lock_path, lock)
    end
  end

  abandon = function()
    if cancel then
      cancel()
    end
    tidy_up()
  end

  cancel = start(function()
    memory = recall()
    if not cli.find() then
      if installed(memory, target) then
        system.make_runnable(target)
      end
      if install.unusable and not cli.find() then
        return
      end
    end
    local early, problem = too_early(memory, target)
    if early then
      return problem
    end
    if not have_folder(home) then
      fail("install", "the folder cannot be made: " .. home)
    end
    lock = take_lock(lock_path)
    if not lock then
      held = true
      return
    end
    install.downloading = true
    memory = recall()
    early, problem = too_early(memory, target)
    if early then
      return problem
    end
    if system.stat(target) and not remember(memory) then
      return
    end
    if clean_up(home, target) then
      memory = {}
      remember(memory)
    end
    local folder = home .. "/hackatime-micro-tmp-" .. system.unique()
    if not system.new_folder(folder) then
      fail("install", "no folder can be made in " .. home)
    end
    dir = folder
    remember(update(name, target, dir, memory))
  end, function(ok, problem)
    if not ok and type(problem) == "table" then
      problem = problem.message
    elseif not ok then
      local clean, text = pcall(safe_text, problem)
      install.last_error = clean and text or "An error that cannot be shown"
      problem = "Could not install hackatime-cli, something unexpected went wrong."
    end
    if not ok and lock then
      memory.failed, memory.message = system.now(), problem
      remember(memory)
    end
    tidy_up()
    local looked, found = pcall(cli.find)
    if looked and not found and held then
      problem = "another Micro seems to be installing the uploader. Trying again in a minute."
    elseif looked and not found and not problem then
      install.unusable = true
      problem = "hackatime-cli was installed, but it cannot be run from " .. messages.short(home) .. "."
    end
    if problem and not (looked and found) then
      callback(false, problem, held and install.lock_wait or install.failure_wait)
    else
      callback(true)
    end
  end)
end

local function choose(callback)
  if config.options.cli_path then
    local problem = cli.wrong_path()
    return callback(problem == nil, problem, install.failure_wait)
  end
  local found = cli.find()
  if config.options.cli == "wakatime" then
    if found then
      return callback(true)
    end
    local message = "wakatime-cli was not found. It is not downloaded for you, please install it yourself."
    return callback(false, message, install.failure_wait)
  end
  if found and not found.managed and found.flavor == "hackatime" then
    return callback(true)
  end
  check(callback)
end

local waiting

function install.ensure(callback)
  local request = {}
  waiting = request
  system.after(0.01, function()
    if waiting ~= request then
      return
    end
    choose(function(ok, problem, seconds)
      waiting = nil
      callback(ok, problem, seconds)
    end)
  end)
end

function install.stop()
  local stopped = waiting ~= nil
  waiting = nil
  if abandon then
    abandon()
  end
  return stopped
end
