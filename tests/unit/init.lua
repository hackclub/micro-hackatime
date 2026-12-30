local micro = import("micro")
local gos = import("os")
local gtime = import("time")
local ioutil = import("io/ioutil")
local filepath = import("path/filepath")

local RESULTS = gos.Getenv("HACKATIME_RESULTS")
local SCRATCH = gos.Getenv("HACKATIME_SCRATCH")
local VARIABLES = { "HOME", "USERPROFILE", "WAKATIME_HOME", "XDG_CONFIG_HOME", "WAKATIME_API_KEY" }
local KEPT = { "PATH", "FAKE_CLI_LOG", "FAKE_CLI_HELP", "FAKE_CLI_HELP_SLEEP", "FAKE_CLI_HELP_EXIT", "FAKE_CLI_SLEEP", "FAKE_CLI_EXIT" }

local suites, made = {}, 0

WINDOWS = import("runtime").GOOS == "windows"
PYTHON, FAKE = gos.Getenv("HACKATIME_PYTHON"), gos.Getenv("HACKATIME_FAKE")

function unix_only(case)
  if not WINDOWS then
    return case
  end
end

function suite(name, cases)
  suites[name] = cases
end

local function show(value)
  if type(value) == "string" then
    return string.format("%q", value)
  elseif type(value) ~= "table" then
    return tostring(value)
  end
  local keys, parts = {}, {}
  for key in pairs(value) do
    keys[#keys + 1] = key
  end
  table.sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)
  for _, key in ipairs(keys) do
    parts[#parts + 1] = "[" .. show(key) .. "]=" .. show(value[key])
  end
  return "{" .. table.concat(parts, ", ") .. "}"
end

local function same(a, b)
  if a == b then
    return true
  elseif type(a) ~= "table" or type(b) ~= "table" then
    return false
  end
  for key, value in pairs(a) do
    if not same(value, b[key]) then
      return false
    end
  end
  for key in pairs(b) do
    if a[key] == nil then
      return false
    end
  end
  return true
end

function expect(actual, wanted, label)
  if not same(actual, wanted) then
    error((label and label .. ": " or "") .. "expected " .. show(wanted) .. ", got " .. show(actual), 3)
  end
end

function scratch()
  made = made + 1
  local folder = SCRATCH .. "/" .. made
  gos.MkdirAll(folder, 448)
  return folder
end

function python(text)
  local path = scratch() .. "/uploader.py"
  put(path, "import os, sys, time\n" .. text)
  return { path = PYTHON, args = { "-I", path }, flavor = "hackatime", managed = false }
end

function put(path, text)
  gos.MkdirAll(filepath.Dir(path), 448)
  local err = ioutil.WriteFile(path, text, 420)
  assert(err == nil, "cannot write " .. path)
end

function setenv(name, value)
  gos.Setenv(name, value or "")
end

function eventually(condition, check, seconds)
  local started = gtime.Now()
  local function look()
    if condition() then
      if check then
        return check()
      end
      return
    end
    assert(tonumber(gtime.Since(started)) / 1e9 < (seconds or 30), "it never happened")
    return 0.01, look
  end
  return look()
end

local function write(line)
  local file = gos.OpenFile(RESULTS, gos.O_WRONLY + gos.O_CREATE + gos.O_APPEND, 384)
  file:WriteString(line .. "\n")
  file:Close()
end

local function flat(text)
  return (tostring(text):gsub("\t", " "):gsub("\r", " "):gsub("\n", "\\n"))
end

local function isolate()
  local before = {}
  for _, name in ipairs(VARIABLES) do
    before[name] = gos.Getenv(name)
    setenv(name, name ~= "WAKATIME_API_KEY" and scratch() or "")
  end
  for _, name in ipairs(KEPT) do
    before[name] = gos.Getenv(name)
  end
  local options = {}
  if hackatime and hackatime.config then
    for key, value in pairs(hackatime.config.options) do
      options[key] = value
    end
  end
  return function()
    for name, value in pairs(before) do
      setenv(name, value)
    end
    if hackatime and hackatime.config then
      hackatime.config.options = options
    end
  end
end

local function cases()
  local list, names = {}, {}
  for name in string.gmatch(gos.Getenv("HACKATIME_SUITES"), "[^,]+") do
    names[#names + 1] = name
  end
  for _, name in ipairs(names) do
    if not suites[name] then
      write("fail\t" .. name .. " (loading)\tthe test file did not load")
    else
      local own = {}
      for case in pairs(suites[name]) do
        own[#own + 1] = case
      end
      table.sort(own)
      for _, case in ipairs(own) do
        list[#list + 1] = { label = name .. ": " .. case, run = suites[name][case] }
      end
    end
  end
  return list
end

local function start(list, index)
  local case = list[index]
  if not case then
    write("done")
    gos.Exit(0)
    return
  end
  write("start\t" .. case.label)
  local restore

  local function finish(ok, problem)
    restore()
    write(ok and "ok\t" .. case.label or "fail\t" .. case.label .. "\t" .. flat(problem))
    micro.After(1000000, function()
      start(list, index + 1)
    end)
  end

  local function step(ok, wait, check)
    if ok and type(wait) == "number" then
      micro.After(wait * 1000000000, function()
        step(pcall(check))
      end)
    else
      finish(ok, wait)
    end
  end

  restore = function() end
  step(pcall(function()
    restore = isolate()
    return case.run()
  end))
end

function postinit()
  micro.After(200000000, function()
    start(cases(), 1)
  end)
end
