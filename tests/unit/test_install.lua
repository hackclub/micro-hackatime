local gos = import("os")
local gtime = import("time")
local ioutil = import("io/ioutil")
local shell = import("micro/shell")

local EXE = WINDOWS and ".exe" or ""
local HOUR = 3600
local PROXIES = { "https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY" }

local function install()
  return hackatime.install
end

local function system()
  return hackatime.system
end

local function cli()
  return hackatime.cli
end

local function config()
  return hackatime.config
end

local function wait(condition, seconds)
  local began = system().ticks()
  while not condition() do
    assert(system().ticks() - began < (seconds or 60), "it never happened")
    coroutine.yield(0.005)
  end
end

local function originals()
  local kept = {}
  for _, name in ipairs({ "system", "cli", "config", "outbox", "install" }) do
    kept[name] = {}
    for key, value in pairs(hackatime[name]) do
      kept[name][key] = value
    end
  end
  return function()
    for name, values in pairs(kept) do
      for key in pairs(hackatime[name]) do
        hackatime[name][key] = values[key]
      end
      for key, value in pairs(values) do
        hackatime[name][key] = value
      end
    end
  end
end

local function flow(body)
  return function()
    local restore, folder, proxies = originals(), gos.Getwd(), {}
    for _, name in ipairs(PROXIES) do
      proxies[name] = gos.Getenv(name)
      setenv(name, "")
    end
    local thread = coroutine.create(body)
    local function step()
      local ok, value = coroutine.resume(thread)
      if coroutine.status(thread) ~= "dead" then
        return value, step
      end
      restore()
      gos.Chdir(folder)
      for name, before in pairs(proxies) do
        setenv(name, before)
      end
      if not ok then
        error(value, 0)
      end
    end
    return step()
  end
end

local function read(path)
  local data, err = ioutil.ReadFile(path)
  if not err then
    return system().text(data)
  end
end

local function exists(path)
  return system().lstat(path) ~= nil
end

local function program(path, text)
  put(path .. EXE, text or "")
  gos.Chmod(path .. EXE, 493)
end

local function age(path, seconds)
  local time = gtime.Unix(math.floor(system().now()) - seconds, 0)
  assert(gos.Chtimes(path, time, time) == nil, "cannot change the time of " .. path)
end

local function has(text, part)
  assert(type(text) == "string" and text:find(part, 1, true), "no '" .. part .. "' in " .. tostring(text))
end

local function lacks(text, part)
  assert(not text:find(part, 1, true), "'" .. part .. "' in " .. text)
end

local function empty_path()
  local folder = scratch()
  if not WINDOWS then
    for _, name in ipairs({ "curl", "sha256sum", "shasum", "perl" }) do
      local path = cli().on_path(name)
      if path then
        gos.Symlink(path, folder .. "/" .. name)
      end
    end
  end
  setenv("PATH", folder)
  return folder
end

local MAKE_ZIP = [[
import hashlib, sys, warnings, zipfile
warnings.simplefilter("ignore")
path, files = sys.argv[1], sys.argv[2:]
if files[:1] == ["raw"]:
    open(path, "wb").write(files[1].encode())
else:
    with zipfile.ZipFile(path, "w") as target:
        for name, text, mode in zip(files[::3], files[1::3], files[2::3]):
            info = zipfile.ZipInfo("x")
            info.filename, info.create_system, info.external_attr = name, 3, int(mode) << 16
            target.writestr(info, text)
print(hashlib.sha256(open(path, "rb").read()).hexdigest())
]]

local function make_zip(path, ...)
  local output, err = shell.ExecCommand(PYTHON, "-I", "-c", MAKE_ZIP, path, ...)
  local checksum = output:match("^(%x+)%s*$")
  assert(not err and checksum and #checksum == 64, output)
  return checksum
end

local function url_of(path)
  path = path:gsub("\\", "/"):gsub("[^%w/:._~-]", function(char)
    return string.format("%%%02X", char:byte())
  end)
  return "file://" .. (path:sub(1, 1) == "/" and "" or "/") .. path
end

local Release = {}
Release.__index = Release

function Release:list(text)
  put(self.folder .. "/checksums_sha256.txt", text)
end

function Release:finish(checksum)
  self:list(string.format("%s  other.zip\n%s  %s.zip\n", ("0"):rep(64), checksum or self.checksum, self.name))
end

function Release:raw(text, checksum)
  self.checksum = make_zip(self.zip, "raw", text)
  self:finish(checksum)
end

function Release:files(files)
  local list = {}
  for _, file in ipairs(files) do
    list[#list + 1] = file[1]
    list[#list + 1] = file[2]
    list[#list + 1] = tostring(file[3] or 33261)
  end
  self.checksum = make_zip(self.zip, unpack(list))
  self:finish()
end

function Release:put(text, checksum)
  self.checksum = make_zip(self.zip, self.name .. EXE, text, "33261")
  self:finish(checksum)
end

local function setup()
  local s = {}
  s.path = empty_path()
  cli().override = nil
  config().options = { cli = "hackatime", ai_transcripts = true, check_updates = true }
  install().unusable, install().last_error = false, nil
  s.name = "hackatime-cli-" .. table.concat({ system().platform() }, "-")
  s.home = config().resources()
  s.target = s.home .. "/" .. s.name .. EXE
  s.lock = s.home .. "/hackatime-micro.lock"
  s.memory = hackatime.outbox.folder() .. "/install"
  s.release = setmetatable({ folder = scratch(), name = s.name }, Release)
  s.release.zip = s.release.folder .. "/" .. s.name .. ".zip"
  install().base_url = url_of(s.release.folder)
  function s.later(seconds)
    local now = system().now
    system().now = function()
      return now() + seconds
    end
  end
  function s.saved()
    return assert(hackatime.records.read(read(s.memory)), "nothing was remembered")
  end
  function s.left()
    local names = {}
    for _, name in ipairs(system().list(s.home)) do
      if name ~= "micro-hackatime" then
        names[#names + 1] = name
      end
    end
    return names
  end
  return s
end

local function ensure(_, instead)
  local answers, ran, real = {}, {}, install().run
  install().run = function(folder, cmd, opts, done)
    ran[#ran + 1] = { folder = folder, cmd = cmd, opts = opts }
    local result = instead and instead(cmd, opts)
    if not result then
      return real(folder, cmd, opts, done)
    end
    system().after(0.001, function()
      done(result)
    end)
    return function() end
  end
  install().ensure(function(ok, message, seconds)
    answers[#answers + 1] = { ok, message, seconds }
  end)
  expect(#answers, 0)
  wait(function()
    return #answers > 0
  end)
  coroutine.yield(0.02)
  install().run = real
  expect(#answers, 1)
  return answers[1][1], answers[1][2], ran, answers[1][3]
end

local function works(s, instead)
  local ok, message, ran = ensure(s, instead)
  expect({ ok, message or "none" }, { true, "none" })
  return ran
end

local function fails(s, part, instead)
  local ok, message, ran, seconds = ensure(s, instead)
  expect(ok, false)
  has(message, part)
  return message, ran, seconds
end

local function fetched(ran, name)
  local count = 0
  for _, run in ipairs(ran) do
    if run.cmd[#run.cmd]:sub(-#name - 1) == "/" .. name then
      count = count + 1
    end
  end
  return count
end

local function remove(path)
  assert(gos.Remove(path) == nil, "cannot remove " .. path)
end

local cases = {}

cases["downloads from Hack Club's releases"] = function()
  expect(install().base_url, "https://github.com/hackclub/hackatime-cli/releases/latest/download")
end

cases["installs into an empty folder"] = flow(function()
  local s = setup()
  s.release:put("one")
  expect(cli().find(), nil)
  local ran = works(s)
  expect(read(s.target), "one")
  expect(s.left(), { s.name .. EXE })
  local found = cli().find()
  expect({ found.managed, found.flavor }, { true, "hackatime" })
  expect({ s.saved().checksum, s.saved().size }, { s.release.checksum, 3 })
  if not WINDOWS then
    expect(gos.Stat(s.target):Mode() % 512, 493)
  end
  for _, run in ipairs(ran) do
    assert(run.opts.timeout <= 310, "a program without a limit")
    if WINDOWS then
      has(run.cmd[1]:lower(), "\\system32\\")
    end
  end
end)

cases["works in a folder with spaces and accents"] = flow(function()
  setenv("WAKATIME_HOME", scratch() .. "/une clé [é] 日本 & $x 'y'")
  local s = setup()
  s.release:put("one")
  works(s)
  expect(read(s.target), "one")
  expect(s.left(), { s.name .. EXE })
end)

cases["refuses a download with the wrong checksum"] = flow(function()
  local s = setup()
  s.release:put("one", ("a"):rep(64))
  local real, unpacked = system().open_zip, false
  system().open_zip = function(path)
    unpacked = true
    return real(path)
  end
  local _, ran = fails(s, "the checksum step failed")
  expect(s.left(), {})
  expect(unpacked, false)
  for _, run in ipairs(ran) do
    lacks(run.cmd[1], "tar")
  end
end)

cases["reads the checksum list strictly"] = flow(function()
  for label, make in pairs({
    ["no such file"] = function(checksum)
      return checksum .. "  other.zip"
    end,
    ["name with more"] = function(checksum, name)
      return checksum .. "  " .. name .. ".zip.sig"
    end,
    ["short checksum"] = function(_, name)
      return "abc  " .. name .. ".zip"
    end,
    ["a web page"] = function(_, name)
      return "<html>" .. name .. ".zip</html>"
    end,
  }) do
    setenv("WAKATIME_HOME", scratch())
    local s = setup()
    s.release:put("one")
    s.release:list(make(s.release.checksum, s.name) .. "\n")
    local ok, message, ran = ensure(s)
    expect({ label, ok }, { label, false })
    has(message, "checksum")
    expect(fetched(ran, s.name .. ".zip"), 0)
    expect(s.left(), {})
  end
end)

cases["ignores letter case, extra spaces and Windows line ends in the list"] = flow(function()
  local s = setup()
  s.release:put("one")
  s.release:list(s.release.checksum:upper() .. "     " .. s.name .. ".zip\r\n")
  works(s)
  expect(read(s.target), "one")
  s.release:list(s.release.checksum .. " " .. s.name .. ".zip")
  s.later(4 * HOUR + 1)
  expect(fetched(works(s), s.name .. ".zip"), 0)
end)

local function refuses(s, wrong)
  for label, files in pairs(wrong) do
    s.release:files(files)
    local ok, message = ensure(s)
    expect({ label, ok }, { label, false })
    has(message, "the unpack step failed")
    expect({ label, s.left() }, { label, {} })
    s.later(601)
  end
end

cases["refuses a zip that holds anything else"] = flow(function()
  local s = setup()
  local name = s.name .. EXE
  refuses(s, {
    ["two files"] = { { name, "one" }, { "extra.txt", "x" } },
    ["the same file twice"] = { { name, "one" }, { name, "two" } },
    ["another name"] = { { "hackatime-cli", "one" } },
    ["a folder"] = { { "bin/" .. name, "one" } },
    ["a path that leads out"] = { { "../../" .. name, "one" } },
    ["a full path"] = { { "/" .. name, "one" } },
    ["a link"] = { { name, "somewhere", 41471 } },
    ["an empty file"] = { { name, "" } },
    ["nothing"] = {},
  })
end)

cases["reports a zip that cannot be unpacked"] = flow(function()
  local s = setup()
  s.release:raw("this is not a zip")
  fails(s, "the unpack step failed")
  expect(s.left(), {})
end)

local TAR = "#!%s -I\nimport sys, zipfile\nsource = zipfile.ZipFile(sys.argv[2])\n"
  .. "print('\\n'.join(source.namelist())) if sys.argv[1] == '-tf' else source.extract(sys.argv[3])\n"

cases["unpacks with tar the way Windows does"] = unix_only(flow(function()
  local s = setup()
  local real = install().find_tool
  local tar = s.path .. "/tar"
  program(tar, TAR:format(PYTHON))
  install().uses_tar = function()
    return true
  end
  install().find_tool = function(names, folder)
    if names[1] == "tar" then
      return tar, "tar"
    end
    return real(names, folder)
  end
  refuses(s, {
    ["two files"] = { { s.name, "one" }, { "extra.txt", "x" } },
    ["another name"] = { { "hackatime-cli", "one" } },
    ["an empty file"] = { { s.name, "" } },
  })
  s.release:raw("this is not a zip")
  fails(s, "the unpack step failed")
  s.later(601)
  s.release:put("one")
  works(s)
  expect(read(s.target), "one")
end))

cases["unpacks a big program in slices"] = flow(function()
  local s = setup()
  local big = ("0123456789abcdef"):rep(4096)
  s.release:put("x")
  local output, err = shell.ExecCommand(PYTHON, "-I", "-c", [[
import hashlib, sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_DEFLATED) as target:
    target.writestr(sys.argv[2], "0123456789abcdef" * 4096 * 400)
print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())
]], s.release.zip, s.name .. EXE)
  assert(not err, output)
  s.release:finish(output:match("%x+"))
  works(s)
  expect(system().stat(s.target).size, #big * 400)
  expect(s.left(), { s.name .. EXE })
end)

cases["reports a failed download"] = flow(function()
  local s = setup()
  fails(s, "the download step failed: curl")
  expect(s.left(), {})
end)

cases["reports a program that took too long or cannot start"] = flow(function()
  for _, result in ipairs({ { code = 124 }, { code = -1, stdout = "" } }) do
    setenv("WAKATIME_HOME", scratch())
    local s = setup()
    s.release:put("one")
    has(fails(s, "the download step failed", function()
      return result
    end), "took too long or was stopped")
    expect(s.left(), {})
  end
  for _, broken in ipairs({
    function()
      return {}
    end,
    function()
      error("ENOENT")
    end,
  }) do
    setenv("WAKATIME_HOME", scratch())
    local s = setup()
    has(fails(s, "the download step failed: curl", broken), "could not be started")
    expect(s.left(), {})
  end
end)

cases["stops a program that takes too long"] = flow(function()
  local s = setup()
  local began, result = system().ticks(), nil
  install().run(scratch(), { PYTHON, "-I", "-c", "import time; time.sleep(5)" }, { timeout = 0.3 }, function(answer)
    assert(not result, "answered twice")
    result = answer
  end)
  wait(function()
    return result
  end)
  expect(result.code, 124)
  assert(system().ticks() - began < 3, "it waited for the program")
  expect(#s.left(), 0)
end)

cases["runs a program in a folder, with what it has to read, and leaves nothing"] = flow(function()
  setup()
  local folder = scratch() .. "/a b & 'c' %PATH% !x! é日本"
  gos.MkdirAll(folder, 448)
  local result
  local script = "import os, sys; print(os.path.basename(os.getcwd()).encode(), sys.argv[1:], sys.stdin.read()); print('noise', file=sys.stderr); sys.exit(7)"
  install().run(folder, { PYTHON, "-I", "-c", script, "--x", "=https", "http://a/b?c=d" }, { timeout = 30, stdin = "secret\n" }, function(answer)
    result = answer
  end)
  wait(function()
    return result
  end)
  expect(result.code, 7)
  has(result.stdout, "b\"a b & 'c' %PATH% !x! \\xc3\\xa9\\xe6\\x97\\xa5\\xe6\\x9c\\xac\"")
  has(result.stdout, "['--x', '=https', 'http://a/b?c=d'] secret")
  lacks(result.stdout, "noise")
  expect(system().list(folder), {})
end)

cases["reports a file that cannot be put in place"] = flow(function()
  local s = setup()
  s.release:put("one")
  put(s.target .. "/keep.txt", "mine")
  fails(s, "the install step failed")
  expect(read(s.target .. "/keep.txt"), "mine")
  expect(s.left(), { s.name .. EXE })
end)

cases["checks again after 4 hours, and leaves an unchanged uploader alone"] = flow(function()
  local s = setup()
  s.release:put("one")
  works(s)
  s.later(4 * HOUR - 60)
  expect(#works(s), 0)
  s.later(120)
  local ran = works(s)
  expect({ #ran, fetched(ran, "checksums_sha256.txt") }, { 1, 1 })
  s.later(HOUR)
  expect(#works(s), 0)
end)

cases["checks again when the clock was moved back"] = flow(function()
  local s = setup()
  s.release:put("one")
  works(s)
  s.later(-24 * HOUR)
  expect(#works(s), 1)
end)

cases["installs again when the file is gone"] = flow(function()
  local s = setup()
  s.release:put("one")
  works(s)
  remove(s.target)
  works(s)
  expect(read(s.target), "one")
end)

cases["checks again when its memory is missing or broken"] = flow(function()
  local s = setup()
  s.release:put("one")
  works(s)
  local wrong = hackatime.records.write({ checksum = 3, checked = "x", failed = true, message = 1 })
  for _, text in ipairs({ "", "{", "hackatime 1\n", wrong }) do
    put(s.memory, text)
    expect({ text, fetched(works(s), "checksums_sha256.txt") }, { text, 1 })
  end
  remove(s.memory)
  expect(fetched(works(s), s.name .. ".zip"), 1)
  expect(s.left(), { s.name .. EXE })
end)

cases["checks again after a failure that left no message"] = flow(function()
  local s = setup()
  s.release:put("one")
  put(s.memory, hackatime.records.write({ failed = system().now() }))
  works(s)
  expect(read(s.target), "one")
end)

cases["installs again when the file has another size"] = flow(function()
  local s = setup()
  s.release:put("one")
  works(s)
  put(s.target, "half of it")
  works(s)
  expect(read(s.target), "one")
  local saved = s.saved()
  saved.size = nil
  put(s.memory, hackatime.records.write(saved))
  expect(fetched(works(s), "checksums_sha256.txt"), 1)
  expect(s.saved().size, 3)
end)

cases["replaces the file when the checksum is new"] = flow(function()
  local s = setup()
  s.release:put("one")
  works(s)
  s.release:put("two")
  s.later(5 * HOUR)
  works(s)
  expect(read(s.target), "two")
  expect(s.saved().checksum, s.release.checksum)
  expect(s.left(), { s.name .. EXE })
end)

cases["a failed update keeps the old file and says nothing"] = flow(function()
  local s = setup()
  s.release:put("one")
  works(s)
  local checksum = s.release.checksum
  local function goes_wrong()
    s.later(5 * HOUR)
    works(s)
    expect(read(s.target), "one")
    expect(s.saved().checksum, checksum)
    expect(s.left(), { s.name .. EXE })
  end
  s.release:put("two", ("b"):rep(64))
  goes_wrong()
  s.release:raw("not a zip")
  goes_wrong()
  s.release:put("two")
  remove(s.release.zip)
  goes_wrong()
  remove(s.release.folder .. "/checksums_sha256.txt")
  goes_wrong()
end)

cases["waits 10 minutes after a failure"] = flow(function()
  local s = setup()
  local first = fails(s, "download")
  s.release:put("one")
  s.later(590)
  local again, ran = fails(s, "download")
  expect({ again, #ran }, { first, 0 })
  s.later(20)
  works(s)
  expect(read(s.target), "one")
  remove(s.release.folder .. "/checksums_sha256.txt")
  s.later(5 * HOUR)
  works(s)
  expect(#works(s), 0)
end)

cases["leaves it to another Micro that holds the lock"] = flow(function()
  local s = setup()
  s.release:put("one")
  gos.MkdirAll(s.lock, 448)
  local _, ran, seconds = fails(s, "another Micro seems to be installing the uploader")
  expect({ #ran, seconds }, { 0, 60 })
  expect(s.left(), { "hackatime-micro.lock" })
  expect(exists(s.memory), false)
  remove(s.lock)
  works(s)
  expect(read(s.target), "one")
  gos.MkdirAll(s.lock, 448)
  s.later(5 * HOUR)
  age(s.lock, 0)
  expect(#works(s), 0)
end)

cases["installs in the same session once a lock left by nobody is old"] = flow(function()
  local s = setup()
  s.release:put("one")
  gos.MkdirAll(s.lock, 448)
  fails(s, "another Micro")
  s.later(11 * 60)
  works(s)
  expect(read(s.target), "one")
  expect(s.left(), { s.name .. EXE })
end)

cases["says so when the uploader cannot be run, and does not install it again"] = flow(function()
  local s = setup()
  s.release:put("one")
  cli().find = function() end
  local message, ran, seconds = fails(s, "hackatime-cli was installed, but it cannot be run from ")
  expect({ fetched(ran, s.name .. ".zip"), seconds }, { 1, 605 })
  local function try(runs)
    local again, now = fails(s, "cannot be run")
    expect({ again, #now, fetched(now, s.name .. ".zip") }, { message, runs, 0 })
  end
  install().unusable = false
  try(0)
  s.later(5 * HOUR)
  install().unusable = false
  try(1)
  remove(s.target)
  s.later(5 * HOUR)
  try(0)
end)

cases["a file that lost its permission to run gets it back"] = unix_only(flow(function()
  local s = setup()
  s.release:put("one")
  works(s)
  gos.Chmod(s.target, 420)
  expect(cli().find(), nil)
  expect(#works(s), 0)
  assert(cli().find(), "still not runnable")
end))

local function stop_halfway(s, more)
  local ticks = scratch() .. "/ticks"
  local script = scratch() .. "/sleep.py"
  put(script, "import sys, time\nfor _ in range(300):\n    open(sys.argv[1], 'a').write('x')\n    time.sleep(0.02)\n")
  local real, answered, during = install().run, false, nil
  install().run = function(folder, cmd, opts, done)
    if cmd[#cmd]:sub(-4) ~= ".zip" then
      return real(folder, cmd, opts, done)
    end
    during = { install().downloading, s.left() }
    return real(folder, { PYTHON, "-I", script, ticks }, opts, done)
  end
  local function answer()
    answered = true
  end
  install().ensure(answer)
  wait(function()
    return exists(ticks)
  end)
  expect(during[1], true)
  expect({ #during[2], during[2][2] }, { 2, "hackatime-micro.lock" })
  if more then
    more()
  end
  expect(install().stop(), true)
  expect({ install().downloading, install().stop() }, { false, false })
  if not WINDOWS then
    coroutine.yield(0.2)
    local size = system().stat(ticks).size
    coroutine.yield(0.2)
    expect(system().stat(ticks).size, size, "the download goes on")
  end
  install().ensure(answer)
  expect(install().stop(), true)
  coroutine.yield(0.2)
  expect(answered, false)
  install().run = real
end

cases["quitting halfway leaves nothing in the way of the next Micro"] = flow(function()
  local s = setup()
  s.release:put("one")
  stop_halfway(s)
  expect({ exists(s.lock), exists(s.memory) }, { false, false })
  if not WINDOWS then
    expect(s.left(), {})
  end
  works(s)
  expect(read(s.target), "one")
end)

cases["quitting halfway leaves the lock of another Micro alone"] = flow(function()
  local s = setup()
  s.release:put("one")
  local other = s.home .. "/hackatime-micro-tmp-1-2-3"
  stop_halfway(s, function()
    remove(s.lock)
    coroutine.yield(0.03)
    gos.Mkdir(s.lock, 448)
    gos.Mkdir(other, 448)
  end)
  expect({ exists(s.lock), exists(other) }, { true, true })
end)

cases["is downloading only while it installs"] = flow(function()
  local s = setup()
  s.release:put("one")
  local seen = {}
  expect(install().downloading, false)
  works(s, function()
    seen[#seen + 1] = install().downloading
  end)
  assert(#seen > 2, "too few steps")
  for _, one in ipairs(seen) do
    expect(one, true)
  end
  expect(install().downloading, false)
end)

cases["takes over a lock that is 11 minutes old"] = flow(function()
  local s = setup()
  s.release:put("one")
  for _, seconds in ipairs({ 11 * 60, -11 * 60 }) do
    gos.MkdirAll(s.lock, 448)
    age(s.lock, seconds)
    works(s)
    expect(read(s.target), "one")
    expect(s.left(), { s.name .. EXE })
    s.later(5 * HOUR)
  end
end)

cases["says so when an old lock cannot be removed"] = flow(function()
  local s = setup()
  s.release:put("one")
  put(s.lock .. "/something", "x")
  age(s.lock, 11 * 60)
  has(fails(s, "the install step failed"), s.lock)
  expect(read(s.lock .. "/something"), "x")
end)

cases["does not remove a lock another Micro took over"] = flow(function()
  local s = setup()
  s.release:put("one")
  local swapped = false
  works(s, function()
    if not swapped then
      swapped = true
      remove(s.lock)
      gtime.Sleep(30000000)
      gos.Mkdir(s.lock, 448)
    end
  end)
  expect(s.left(), { s.name .. EXE, "hackatime-micro.lock" })
end)

cases["cleans up only its own old folders"] = flow(function()
  local s = setup()
  s.release:put("one")
  local function folder(name, seconds)
    put(s.home .. "/" .. name .. "/cli.zip", "half")
    age(s.home .. "/" .. name, seconds)
  end
  folder("hackatime-micro-tmp-11-22-33", 11 * 60)
  folder("hackatime-micro-tmp-11-22-44", 60)
  folder("hackatime-micro-tmp-11-22-33-more", 11 * 60)
  folder("hackatime-micro-backup", 11 * 60)
  folder("hackatime-nvim-tmp-aB3dE6", 11 * 60)
  folder("something", 11 * 60)
  put(s.home .. "/hackatime-micro-tmp-1-1-1", "mine")
  age(s.home .. "/hackatime-micro-tmp-1-1-1", 11 * 60)
  works(s)
  local expected = {
    s.name .. EXE,
    "hackatime-micro-backup",
    "hackatime-micro-tmp-1-1-1",
    "hackatime-micro-tmp-11-22-33-more",
    "hackatime-micro-tmp-11-22-44",
    "hackatime-nvim-tmp-aB3dE6",
    "something",
  }
  table.sort(expected)
  expect(s.left(), expected)
end)

cases["replaces an uploader that is running"] = flow(function()
  local waits, args = "/bin/sh", { "-c", "read x" }
  if WINDOWS then
    waits, args = gos.Getenv("SystemRoot") .. "/System32/ping.exe", { "-n", "60", "127.0.0.1" }
  end
  local s = setup()
  gos.MkdirAll(s.home, 448)
  ioutil.WriteFile(s.target, (ioutil.ReadFile(waits)), 493)
  gos.Chmod(s.target, 493)
  local ended = false
  local stop = system().run(s.target, args, function()
    ended = true
  end)
  coroutine.yield(0.3)
  expect(ended, false, "it did not start")
  s.release:put("two")
  works(s)
  expect(read(s.target), "two")
  expect(ended, false, "the old one was stopped")
  expect(#s.left(), WINDOWS and 2 or 1)
  stop()
  wait(function()
    return ended
  end)
  for _, name in ipairs(s.left()) do
    if name ~= s.name .. EXE then
      age(s.home .. "/" .. name, 11 * 60)
    end
  end
  s.later(5 * HOUR)
  works(s)
  expect(s.left(), { s.name .. EXE })
end)

local function refuse_renames(refused)
  local rename = system().rename
  system().rename = function(from, to)
    return not refused(from, to) and rename(from, to)
  end
  return function()
    system().rename = rename
  end
end

local function on_windows()
  local windows = system().windows
  system().windows = true
  return function()
    system().windows = windows
  end
end

cases["puts the old file back when the new one cannot take its place"] = flow(function()
  local s = setup()
  put(s.target, "one")
  gos.Chmod(s.target, 493)
  s.release:put("two")
  refuse_renames(function(from, to)
    return to == s.target and read(from) == "two"
  end)
  works(s)
  expect(read(s.target), "one")
  expect(s.left(), { s.name .. EXE })
end)

cases["tries again while a virus scanner holds the new file"] = flow(function()
  if not WINDOWS then
    return
  end
  local s = setup()
  put(s.target, "one")
  s.release:put("two")
  local first, ticks, missing = nil, 0, false
  local function tick()
    ticks = ticks + 1
    missing = missing or not exists(s.target)
    if read(s.target) ~= "two" then
      system().after(0.01, tick)
    end
  end
  refuse_renames(function(from)
    if not from:find("/new/", 1, true) then
      return false
    end
    if not first then
      first = system().ticks()
      tick()
    end
    return system().ticks() - first < 0.4
  end)
  works(s)
  expect(read(s.target), "two")
  assert(ticks > 5, "Micro was held up")
  expect(missing, false)
  expect(s.left(), { s.name .. EXE })
end)

cases["keeps the old uploader when it cannot be put back, and does that later"] = flow(function()
  if not WINDOWS then
    return
  end
  local s = setup()
  put(s.target, "one")
  s.release:put("two")
  local allow = refuse_renames(function(_, to)
    return to == s.target
  end)
  fails(s, "the install step failed")
  allow()
  expect({ exists(s.target), #s.left() }, { false, 1 })
  local kept = s.home .. "/" .. s.left()[1] .. "/old" .. EXE
  expect(read(kept), "one")
  remove(s.release.folder .. "/checksums_sha256.txt")
  s.later(601)
  allow = refuse_renames(function(_, to)
    return to == s.target
  end)
  fails(s, "step failed")
  allow()
  expect(read(kept), "one")
  s.later(601)
  works(s)
  expect(read(s.target), "one")
  expect(s.left(), { s.name .. EXE })
end)

cases["asks for a full path when WAKATIME_HOME is not one"] = flow(function()
  local folder = scratch()
  local relative = { "waka", "./waka", "../waka" }
  if WINDOWS then
    relative[4], relative[5] = "waka\\home", "C:waka"
  end
  gos.Chdir(folder)
  for _, home in ipairs(relative) do
    setenv("WAKATIME_HOME", home)
    local s = setup()
    s.release:put("one")
    for _ = 1, 2 do
      local message, ran = fails(s, "WAKATIME_HOME")
      has(message, "full path")
      expect(#ran, 0)
      expect(system().list(folder), {})
    end
  end
  local other = setup()
  program(other.path .. "/wakatime-cli")
  expect(#works(other), 0)
  expect(system().list(folder), {})
  local s = setup()
  program(s.path .. "/hackatime-cli")
  works(s)
end)

cases["only uses tools from full paths on the PATH"] = flow(function()
  setup()
  local folder, good = scratch(), scratch()
  program(folder .. "/sha256sum")
  program(folder .. "/bin/sha256sum")
  program(good .. "/shasum")
  local separator = WINDOWS and ";" or ":"
  gos.Chdir(folder)
  setenv("PATH", table.concat({ ".", "", "bin", "./bin" }, separator))
  expect(install().find_tool({ "sha256sum", "shasum" }), nil)
  setenv("PATH", table.concat({ ".", "bin", good }, separator))
  local path, name = install().find_tool({ "sha256sum", "shasum" })
  expect({ path, name }, { good .. "/shasum" .. EXE, "shasum" })
end)

cases["says what is missing without curl or a checksum program"] = unix_only(flow(function()
  local s = setup()
  s.release:put("one")
  local only_curl = scratch()
  gos.Symlink(s.path .. "/curl", only_curl .. "/curl")
  setenv("PATH", only_curl)
  fails(s, "the checksum step failed: it needs sha256sum or shasum")
  expect(s.left(), {})
  s.later(601)
  setenv("PATH", scratch())
  local message, ran = fails(s, "the download step failed: it needs curl or wget")
  expect({ #ran, #s.left() }, { 0, 0 })
  assert(message:find("^Could not install hackatime%-cli, "), message)
  expect(install().fetch("https://example.invalid/x", error), nil)
end))

cases["takes a lock that is let go at that moment"] = flow(function()
  local s = setup()
  s.release:put("one")
  gos.MkdirAll(s.lock, 448)
  local lstat, remove_path, removed, gone = system().lstat, system().remove, 0, false
  system().lstat = function(path)
    if path == s.lock and not gone then
      gone = true
      remove_path(path)
    end
    return lstat(path)
  end
  system().remove = function(path)
    removed = removed + (path == s.lock and 1 or 0)
    return remove_path(path)
  end
  works(s)
  expect(read(s.target), "one")
  expect(removed, 1)
  expect(s.left(), { s.name .. EXE })
end)

local function with_temporary_folder(fn, run)
  local new_folder = system().new_folder
  system().new_folder = function(path)
    if path:find("hackatime-micro-tmp-", 1, true) and not path:find("/new$") then
      return fn(new_folder, path)
    end
    return new_folder(path)
  end
  run()
  system().new_folder = new_folder
end

local function error_kept(s, text)
  with_temporary_folder(function()
    error(text)
  end, function()
    local message = fails(s, "hackatime-cli")
    lacks(message, "step")
    lacks(message, "boom")
    lacks(read(s.memory), "boom")
    expect(s.left(), {})
  end)
  s.later(601)
  return install().last_error
end

cases["keeps the text of an unexpected error"] = flow(function()
  local s = setup()
  expect(install().last_error, nil)
  has(error_kept(s, "boom proxy.example:8080"), "boom proxy.example:8080")
  fails(s, "download")
  expect(install().last_error, nil)
end)

cases["keeps only the place of an unexpected error when there is a proxy"] = flow(function()
  local function only_place(text)
    setenv("WAKATIME_HOME", scratch())
    local s = setup()
    if text.proxy then
      put(config().file(), "[settings]\nproxy = " .. text.proxy .. "\n")
    end
    local kept = error_kept(s, text[1])
    assert(kept:find("^test_install:%d+: "), kept)
    for _, part in ipairs({ "boom", "someone", "s3cret", "proxy.example", "8080", "/", "\\" }) do
      lacks(kept, part)
    end
  end
  for _, proxy in ipairs({ "http://someone:s3cret@proxy.example:8080", "http://proxy.example:8080" }) do
    only_place({ "boom proxy.example:8080", proxy = proxy })
    only_place({ "boom user someone", proxy = proxy })
    only_place({ "boom " .. proxy, proxy = proxy })
  end
  for _, name in ipairs(PROXIES) do
    setenv(name, "http://someone:s3cret@proxy.example:8080")
    only_place({ "boom proxy.example:8080" })
    setenv(name, "")
  end
end)

cases["downloads the newest again after putting an old uploader back"] = flow(function()
  local s = setup()
  s.release:put("two")
  local folder = s.home .. "/hackatime-micro-tmp-7-7-7"
  local function lose()
    remove(s.target)
    program(folder .. "/old", "one")
    age(folder, 11 * 60)
  end
  works(s)
  lose()
  expect(fetched(works(s), s.name .. ".zip"), 1)
  expect(read(s.target), "two")
  expect(s.left(), { s.name .. EXE })
  lose()
  local list = s.release.folder .. "/checksums_sha256.txt"
  gos.Rename(list, list .. ".away")
  works(s)
  expect(read(s.target), "one")
  gos.Rename(list .. ".away", list)
  s.later(601)
  works(s)
  expect(read(s.target), "two")
end)

cases["answers and lets the lock go whatever breaks at the end"] = flow(function()
  for _, name in ipairs({ "remove_all", "write", "folder", "find" }) do
    for _, good in ipairs({ true, false }) do
      setenv("WAKATIME_HOME", scratch())
      local s = setup()
      s.release:put("one", not good and ("a"):rep(64) or nil)
      local place = ({ folder = hackatime.outbox, find = cli() })[name] or system()
      local original = place[name]
      with_temporary_folder(function(new_folder, path)
        place[name] = function()
          error("boom")
        end
        return new_folder(path)
      end, function()
        local answer, message = ensure(s)
        place[name] = original
        expect({ name, answer, message == nil }, { name, good, good })
      end)
      expect(exists(s.lock), false)
    end
  end
end)

cases["leaves an uploader on the PATH alone"] = flow(function()
  local s = setup()
  program(s.path .. "/hackatime-cli")
  expect(#works(s), 0)
  expect(exists(s.home), false)
end)

cases["does nothing when cli_path is set"] = flow(function()
  local s = setup()
  program(s.path .. "/my-cli")
  config().options.cli_path = s.path .. "/my-cli" .. EXE
  expect(#works(s), 0)
  expect(exists(s.home), false)
end)

cases["says so when cli_path is wrong, and downloads nothing"] = flow(function()
  local s = setup()
  config().options.cli_path = "/somewhere/cli"
  local _, ran = fails(s, "hackatime.cli_path cannot be run: /somewhere/cli")
  expect(#ran, 0)
  expect(exists(s.home), false)
end)

cases["never downloads wakatime-cli"] = flow(function()
  local s = setup()
  s.release:put("one")
  config().options.cli = "wakatime"
  local _, ran = fails(s, "install it yourself")
  expect(#ran, 0)
  local copy = s.home .. "/" .. s.name:gsub("^hackatime", "wakatime")
  program(copy, "old")
  expect(#works(s), 0)
end)

cases["prefers hackatime-cli, but gets by with wakatime-cli"] = flow(function()
  local s = setup()
  program(s.path .. "/wakatime-cli")
  expect(#works(s), 1)
  s.release:put("one")
  s.later(601)
  works(s)
  expect(cli().find().flavor, "hackatime")
end)

cases["only downloads over https"] = flow(function()
  for _, url in ipairs({ "http://127.0.0.1:1/x", "ftp://127.0.0.1/x", "HTTP://127.0.0.1:1/x", "-K/etc/x" }) do
    setenv("WAKATIME_HOME", scratch())
    local s = setup()
    install().base_url = url
    local _, ran = fails(s, "download")
    expect(#ran, 0)
  end
end)

local function joined(cmd)
  return " " .. table.concat(cmd, " ") .. " "
end

cases["builds the curl command"] = function()
  local url = "https://example.invalid/a.zip"
  local cmd, opts = install().download_command("/usr/bin/curl", url, "a.zip", 60)
  expect({ cmd[1], cmd[2], cmd[#cmd] }, { "/usr/bin/curl", "-q", url })
  has(joined(cmd), " --proto =https ")
  has(joined(cmd), " --proto-redir =https ")
  lacks(joined(cmd), " -k ")
  lacks(joined(cmd), "insecure")
  expect({ opts.stdin or "none", opts.timeout }, { "none", 65 })
  local password = [[http://me:p"a\ss@proxy:80]]
  cmd, opts = install().download_command("C:\\Windows\\System32\\curl.exe", url, "a.zip", 60, password)
  has(joined(cmd), " --config - ")
  lacks(joined(cmd), "me:")
  expect(opts.stdin, [[proxy = "http://me:p\"a\\ss@proxy:80"]] .. "\n")
end

cases["builds the wget command"] = function()
  local url = "https://example.invalid/a.zip"
  local cmd, opts = install().download_command("/usr/bin/wget", url, "a.zip", 60)
  expect({ cmd[1], cmd[#cmd] }, { "/usr/bin/wget", url })
  has(joined(cmd), " --no-config ")
  has(joined(cmd), " --no-netrc ")
  lacks(joined(cmd), "no-check-certificate")
  expect(opts.stdin, nil)
  cmd, opts = install().download_command("/usr/bin/wget", url, "a.zip", 60, "http://me:pass@proxy:80")
  has(joined(cmd), " /usr/bin/wget ")
  lacks(joined(cmd), "me:")
  expect(opts.stdin, "http://me:pass@proxy:80\n")
end

cases["gives wget the proxy through its environment"] = unix_only(flow(function()
  local s = setup()
  program(s.path .. "/wget", "#!" .. PYTHON .. " -I\nimport os, sys\nprint(os.environ.get('https_proxy'), sys.argv[-1])\n")
  local proxy = "http://me:p$a'\"s\\s@proxy:80"
  for _, given in ipairs({ proxy, false }) do
    local cmd, opts = install().download_command(s.path .. "/wget", "https://example.invalid/x", "-", 30, given or nil)
    local result
    install().run(scratch(), cmd, opts, function(answer)
      result = answer
    end)
    wait(function()
      return result
    end)
    expect(result, { code = 0, stdout = (given or "") .. " https://example.invalid/x\n" })
  end
end))

local PROXY = [[
import socket, sys
server = socket.create_server(("127.0.0.1", 0))
open(sys.argv[1] + ".part", "w").write(str(server.getsockname()[1]))
import os
os.replace(sys.argv[1] + ".part", sys.argv[1])
client = server.accept()[0]
data = b""
while b"\r\n\r\n" not in data:
    data += client.recv(4096)
open(sys.argv[2], "wb").write(data)
client.sendall(b"HTTP/1.1 502 No\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
client.close()
]]

cases["downloads through the proxy and keeps its password quiet"] = flow(function()
  local s = setup()
  local folder = scratch()
  put(folder .. "/proxy.py", PROXY)
  local stop = system().run(PYTHON, { "-I", folder .. "/proxy.py", folder .. "/port", folder .. "/request" }, function() end)
  wait(function()
    return exists(folder .. "/port")
  end)
  local proxy = "http://someone:s3cret@127.0.0.1:" .. read(folder .. "/port")
  put(config().file(), "[settings]\nproxy = " .. proxy .. "\nno_ssl_verify = true\n")
  install().base_url = "https://hackatime.invalid/files"
  local program_, given = nil, nil
  local command = install().command
  install().command = function(...)
    local shell_, args, values = command(...)
    program_, given = shell_, joined(args)
    for _, value in pairs(values or {}) do
      given = given .. value
    end
    return shell_, args, values
  end
  local message, ran = fails(s, "download")
  stop()
  local request = read(folder .. "/request")
  has(request, "CONNECT hackatime.invalid:443")
  has(request, "c29tZW9uZTpzM2NyZXQ=")
  for _, text in ipairs({ message, joined(ran[1].cmd), program_, given, read(s.memory) }) do
    lacks(text, "s3cret")
    lacks(text, "someone")
    lacks(text, "insecure")
  end
  expect(s.left(), {})
end)

cases["ignores a Windows login in the proxy setting"] = flow(function()
  local s = setup()
  s.release:put("one")
  put(config().file(), "[settings]\nproxy = domain\\someone:s3cret\n")
  for _, run in ipairs(works(s)) do
    lacks(joined(run.cmd) .. (run.opts.stdin or ""), "s3cret")
  end
end)

cases["does not download again and again when nothing can be remembered"] = flow(function()
  local s = setup()
  s.release:put("one")
  gos.MkdirAll(s.memory .. "/in the way", 448)
  expect(fetched(works(s), s.name .. ".zip"), 1)
  expect(read(s.target), "one")
  s.later(24 * HOUR)
  expect(#works(s), 0)
end)

cases["fetch gives the text, or nothing"] = flow(function()
  local s = setup()
  put(s.release.folder .. "/latest", "v1.2.3\n")
  local answers = {}
  for _, name in ipairs({ "latest", "none" }) do
    local stop = install().fetch(install().base_url .. "/" .. name, function(text)
      answers[#answers + 1] = text or "nothing"
    end)
    expect(type(stop), "function")
    wait(function()
      return answers[#answers] and (name == "latest" or #answers == 2)
    end)
  end
  expect(answers, { "v1.2.3\n", "nothing" })
  local stop = install().fetch(install().base_url .. "/latest", function()
    answers[3] = "stopped"
  end)
  stop()
  coroutine.yield(0.2)
  expect(#answers, 2)
  expect(system().list(hackatime.outbox.folder()), {})
end)

cases["on Windows a program starts in its folder through one line of cmd"] = function()
  local restore, root = on_windows(), gos.Getenv("SystemRoot")
  setenv("SystemRoot", "C:\\Windows")
  local cmd = { "C:\\Windows\\System32\\curl.exe", "--proto", "=https", "--output", "a.zip", "https://a.b/c?d=e&f" }
  local ok, program_, args, values = pcall(install().command, "C:\\Users\\a b/.wakatime", cmd, "input.tmp-1-2-3")
  restore()
  setenv("SystemRoot", root)
  assert(ok, program_)
  expect(program_, "C:\\Windows\\System32\\cmd.exe")
  local name = args[5]:match("^%%(HACKATIME_RUN_%d)%%$")
  expect(args, { "/d", "/q", "/v:on", "/c", "%" .. name .. "%" })
  expect(values, {
    [name .. "_FOLDER"] = "C:\\Users\\a b\\.wakatime",
    [name] = 'cd /d "!' .. name .. '_FOLDER!" && C:\\Windows\\System32\\curl.exe --proto =https --output a.zip'
      .. ' "https://a.b/c?d=e&f" < input.tmp-1-2-3 2> nul',
  })
end

suite("install", cases)
