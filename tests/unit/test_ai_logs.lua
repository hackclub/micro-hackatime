local gos = import("os")

local FLAG = "--sync-ai-disabled"
local KEY = "ai_logs_last_parsed_at"
local DATED = "[internal]\nai_logs_last_parsed_at = 2026-01-02T03:04:05Z\n"

local UPLOADER = [[
import json, runpy
args = sys.argv[1:]
def setting(name):
    return os.environ.get("FAKE_WRITE_" + name, "")
if "--config-write" not in args:
    sys.argv = [%q] + args
    runpy.run_path(sys.argv[0], run_name="__main__")
note = os.path.join(os.environ["FAKE_CLI_LOG"], "%%d-%%d" %% (time.time_ns(), os.getpid()))
os.makedirs(os.path.dirname(note), exist_ok=True)
open(note + ".part", "w", encoding="utf-8", newline="").write("\n".join(args))
os.replace(note + ".part", note + ".config")
if setting("SLEEP"):
    for _ in range(int(float(setting("SLEEP")) / 0.02)):
        open(note + ".alive", "a").write("x")
        time.sleep(0.02)
print(setting("PRINTS"))
if setting("EXIT"):
    sys.exit(int(setting("EXIT")))
path = args[args.index("--config") + 1]
old = open(path, encoding="utf-8").read() if os.path.exists(path) else ""
os.makedirs(os.path.dirname(path), exist_ok=True)
with open(path, "w", encoding="utf-8") as target:
    target.write(old + "\n[" + args[args.index("--config-section") + 1] + "]\n" + args[-1].replace("=", " = ", 1) + "\n")
]]

local function ai_logs()
  return hackatime.ai_logs
end

local function sender()
  return hackatime.sender
end

local function system()
  return hackatime.system
end

local function config()
  return hackatime.config
end

local function wait(condition, seconds)
  local began = system().ticks()
  while not condition() do
    assert(system().ticks() - began < (seconds or 30), "it never happened")
    coroutine.yield(0.005)
  end
end

local function file()
  return config().internal_file()
end

local function start_date()
  return (config().internal(KEY))
end

local function is_now(date)
  local form = "!%Y-%m-%dT%H:%M:%SZ"
  assert(date and date >= os.date(form, os.time() - 60) and date <= os.date(form, os.time() + 1), "not now: " .. tostring(date))
end

local function fresh()
  local s = { log = scratch(), writes = {}, sent = {}, ai = {}, checks = 0, killed = 0 }
  setenv("WAKATIME_HOME", scratch())
  gos.MkdirAll(config().resources(), 448)
  setenv("FAKE_CLI_LOG", s.log)
  for _, name in ipairs({ "EXIT", "SLEEP", "HELP", "HELP_SLEEP", "HELP_EXIT" }) do
    setenv("FAKE_CLI_" .. name)
    setenv("FAKE_WRITE_" .. name)
  end
  setenv("FAKE_WRITE_PRINTS")
  config().options = { cli = "hackatime", ai_transcripts = true, check_updates = true }
  hackatime.cli.override = python(UPLOADER:format(FAKE))
  hackatime.cli.check_seconds = 30
  ai_logs().write_seconds, ai_logs().hung_seconds, ai_logs().retry_seconds = 30, 30, 600
  ai_logs().problem = nil
  sender().prepare = ai_logs().prepare
  sender().on_result, sender().on_problem = function() end, function() end
  return s
end

local function flow(body)
  return function()
    local kept = {}
    for _, name in ipairs({ "system", "cli", "ai_logs", "sender" }) do
      kept[name] = {}
      for key, value in pairs(hackatime[name]) do
        kept[name][key] = value
      end
    end
    local time = os.time
    local thread = coroutine.create(body)
    local function step()
      local ok, value = coroutine.resume(thread)
      if coroutine.status(thread) ~= "dead" then
        return value, step
      end
      os.time = time
      hackatime.cli.override = nil
      for name, values in pairs(kept) do
        for key, before in pairs(values) do
          hackatime[name][key] = before
        end
      end
      if not ok then
        error(value, 0)
      end
    end
    return step()
  end
end

local function index(list, wanted)
  for i, one in ipairs(list) do
    if one == wanted then
      return i
    end
  end
end

local function without_programs(s)
  function s.write(path, date)
    put(path, "[internal]\n" .. KEY .. " = " .. date .. "\n")
    return 0
  end
  local args = hackatime.cli.args
  hackatime.cli.args = function(found, beats)
    local list, extra = args(found, beats)
    for _, beat in ipairs(beats) do
      s.sent[#s.sent + 1] = beat.entity
    end
    s.ai[#s.ai + 1] = index(list, FLAG) == nil
    return list, extra
  end
  hackatime.cli.check = function(_, done)
    s.checks = s.checks + 1
    system().after(0.001, done)
  end
  system().run = function(_, list, done)
    if s.cannot_start then
      system().after(0.001, function()
        done(nil, "")
      end)
      return function() end
    end
    local code, at = 0, index(list, "--config-write")
    if at then
      local write = {}
      for i = index(list, "--config"), #list do
        write[#write + 1] = list[i]
      end
      s.writes[#s.writes + 1] = write
      code = s.write(write[2], list[at + 1]:match("=(.*)"))
    end
    if code then
      system().after(0.001, function()
        done(code, "")
      end)
    end
    return function()
      s.killed = s.killed + 1
    end
  end
  return s
end

local function pretend()
  return without_programs(fresh())
end

local function push(entity)
  sender().push({ entity = entity, time = 1766750000.5, lineno = 1, cursorpos = 1, lines = 1, is_write = false, is_unsaved = false })
end

local function idle()
  wait(function()
    return not sender().busy()
  end)
end

local function upload(s)
  local before = #s.ai
  push("/a")
  wait(function()
    return #s.ai > before
  end)
  idle()
  expect(#s.ai, before + 1)
  return s.ai[#s.ai]
end

local function notes(s, kind)
  local found = {}
  for _, name in ipairs(system().list(s.log)) do
    if name:sub(-#kind - 1) == "." .. kind then
      found[#found + 1] = system().read(s.log .. "/" .. name)
    end
  end
  return found
end

local function really_upload(s)
  local before = #notes(s, "run")
  push("/a")
  wait(function()
    return #notes(s, "run") > before
  end)
  idle()
  local found = notes(s, "run")
  return not found[#found]:find(FLAG, 1, true)
end

local cases = {}

cases["leaves a date that is there alone and starts nothing for it"] = flow(function()
  for _, text in ipairs({
    DATED,
    "[internal]\nai_logs_last_parsed_at = 2025-02-24T00:00:00Z\n",
    "[internal]\nai_logs_last_parsed_at = 2099-01-01T00:00:00.123456789+05:30\n",
    "[internal]\nai_logs_last_parsed_at: 2026-01-02T03:04:05Z\n",
    "[internal]\nai_logs_last_parsed_at = not a date\n",
    "\239\187\191; note\r\n[other]\r\nx = 1\r\n[internal]\r\nbackoff_retries=2\r\nai_logs_last_parsed_at=2026-01-02T03:04:05Z ; note\r\n",
  }) do
    local s = fresh()
    local real = system().run
    without_programs(s)
    put(file(), text)
    expect({ text, upload(s) }, { text, true })
    expect({ #s.writes, ai_logs().problem or "none" }, { 0, "none" })
    expect(system().read(file()), text)
    system().run = real
  end
end)

cases["records the current time when there is no date the uploader can see"] = flow(function()
  for _, text in ipairs({
    "nothing",
    "",
    "[internal]\nbackoff_retries = 2\n",
    "[internal]\nai_logs_last_parsed_at =\n",
    "[internal]\n; ai_logs_last_parsed_at = 2026-01-02T03:04:05Z\n",
    "[settings]\nai_logs_last_parsed_at = 2026-01-02T03:04:05Z\n",
    "[Internal]\nai_logs_last_parsed_at = 2026-01-02T03:04:05Z\n",
    "[ internal ]\nai_logs_last_parsed_at = 2026-01-02T03:04:05Z\n",
    "[internal]\nbackoff_retries = 2\n  ai_logs_last_parsed_at = 2026-01-02T03:04:05Z\n",
    "[internal]\nbackoff_retries = 2 \\\nai_logs_last_parsed_at = 2026-01-02T03:04:05Z\n",
    "[internal]\n[other] ; note\nai_logs_last_parsed_at = 2026-01-02T03:04:05Z\n",
  }) do
    local s = pretend()
    if text ~= "nothing" then
      put(file(), text)
    end
    expect({ text, upload(s) }, { text, true })
    is_now(start_date())
    expect({ #s.writes, ai_logs().problem or "none" }, { 1, "none" })
    expect(upload(s), true)
    expect(#s.writes, 1)
  end
end)

cases["has the uploader write the date and keeps its other values"] = flow(function()
  local s = fresh()
  put(file(), "[internal]\nbackoff_retries = 2\n")
  expect(really_upload(s), true)
  is_now(start_date())
  expect((config().internal("backoff_retries")), "2")
  expect(notes(s, "config"), {
    table.concat({ "--config", file(), "--config-section", "internal", "--config-write", KEY .. "=" .. start_date() }, "\n"),
  })
end)

cases["finds the file with and without WAKATIME_HOME, whatever the folder is called"] = flow(function()
  local home = scratch() .. "/Zoë 日本's home"
  for _, waka in ipairs({ "", home .. "/my wäka" }) do
    local s = fresh()
    gos.MkdirAll(home, 448)
    setenv("HOME", home)
    setenv("USERPROFILE", home)
    setenv("WAKATIME_HOME", waka)
    local wanted = (waka == "" and home .. "/.wakatime" or waka) .. "/wakatime-internal.cfg"
    expect(really_upload(s), true)
    expect(notes(s, "config")[1]:match("^%-%-config\n([^\n]*)\n"), wanted)
    expect(system().lstat(wanted).file, true)
    is_now(start_date())
  end
end)

cases["writes nothing over a file it cannot read"] = flow(function()
  local s = pretend()
  gos.MkdirAll(file(), 448)
  expect(upload(s), false)
  expect({ #s.writes, ai_logs().problem }, { 0, "could not read the start date" })
  gos.Remove(file())
  expect(upload(s), true)
  expect(ai_logs().problem, nil)
end)

cases["trusts only the file after a write, and waits before the next one"] = flow(function()
  for code = 0, 1 do
    local s = pretend()
    local works = s.write
    s.write = function()
      return code
    end
    expect(upload(s), false)
    expect(ai_logs().problem, "could not record a start date")
    s.write = works
    expect(upload(s), false)
    expect(#s.writes, 1)
    ai_logs().retry_seconds = 0
    expect(upload(s), true)
    expect(#s.writes, 2)
    is_now(start_date())
    expect(ai_logs().problem, nil)
    expect(s.sent, { "/a", "/a", "/a" })
  end
end)

cases["does not mind an uploader that crashes or prints something else"] = flow(function()
  local s = fresh()
  setenv("FAKE_WRITE_EXIT", "3")
  setenv("FAKE_WRITE_PRINTS", "2026-01-02T03:04:05Z secret")
  expect(really_upload(s), false)
  expect(ai_logs().problem, "could not record a start date")
end)

cases["waits only for the same file and uploader, and not after a write that worked"] = flow(function()
  local s = pretend()
  local works = s.write
  s.write = function()
    return 1
  end
  expect(upload(s), false)
  hackatime.cli.override = { path = PYTHON, args = { "x", "y" }, flavor = "hackatime" }
  expect(upload(s), false)
  expect(#s.writes, 2)
  setenv("WAKATIME_HOME", scratch())
  s.write = works
  expect(upload(s), true)
  expect(#s.writes, 3)
  gos.Remove(file())
  expect(upload(s), true)
  expect(#s.writes, 4)
end)

cases["writes no date while the clock is wrong"] = flow(function()
  local s, time = pretend(), os.time
  os.time = function()
    return 1796083199
  end
  expect(upload(s), false)
  expect({ #s.writes, start_date() or "none" }, { 0, "none" })
  expect(ai_logs().problem, "the clock of this computer is wrong")
  os.time = time
  expect(upload(s), true)
  is_now(start_date())
  expect(ai_logs().problem, nil)
end)

cases["does not lose heartbeats when the uploader cannot start"] = flow(function()
  local s = pretend()
  s.cannot_start = true
  push("/a")
  idle()
  expect(ai_logs().problem, "could not record a start date")
  expect(hackatime.outbox.count(), 1)
  s.cannot_start = false
  push("/b")
  wait(function()
    return hackatime.outbox.count() == 0 and not sender().busy()
  end)
  table.sort(s.sent)
  expect(s.sent, { "/a", "/a", "/b" })
  expect(s.ai[#s.ai], false)
end)

cases["goes on when starting the write breaks"] = flow(function()
  local s = pretend()
  local run = system().run
  system().run = function(path, args, done)
    if index(args, "--config-write") then
      error("boom")
    end
    return run(path, args, done)
  end
  expect(upload(s), false)
  expect(ai_logs().problem, "could not record a start date")
end)

cases["sends without AI logs when the write takes too long, and accepts it later"] = flow(function()
  local s = pretend()
  local works = s.write
  ai_logs().write_seconds = 0.05
  s.write = function() end
  expect(upload(s), false)
  expect(ai_logs().problem, "could not record a start date")
  works(file(), "2026-12-26T00:00:00Z")
  expect(upload(s), true)
  expect({ #s.writes, ai_logs().problem or "none" }, { 1, "none" })
end)

cases["stops a write that hung before trying again"] = flow(function()
  local s = fresh()
  ai_logs().write_seconds, ai_logs().hung_seconds, ai_logs().retry_seconds = 0.05, 0.05, 0
  setenv("FAKE_WRITE_SLEEP", "20")
  local function prepare()
    local done = false
    ai_logs().prepare(hackatime.cli.find(), function()
      done = true
    end)
    wait(function()
      return done
    end)
    return ai_logs().ready()
  end
  expect(prepare(), false)
  wait(function()
    return #notes(s, "alive") == 1
  end)
  setenv("FAKE_WRITE_SLEEP")
  ai_logs().write_seconds = 30
  expect(prepare(), true)
  expect(#notes(s, "config"), 2)
  coroutine.yield(0.2)
  local size = #notes(s, "alive")[1]
  coroutine.yield(0.2)
  expect(#notes(s, "alive")[1], size, "the first one still runs")
end)

cases["quitting stops only a write that hung"] = flow(function()
  local s = pretend()
  s.write = function() end
  ai_logs().write_seconds = 0.05
  expect(upload(s), false)
  ai_logs().stop()
  expect(s.killed, 0)
  ai_logs().hung_seconds = 0
  ai_logs().stop()
  ai_logs().stop()
  expect(s.killed, 1)
end)

cases["keeps heartbeats made during the write in order, in one upload"] = flow(function()
  local s = pretend()
  local wanted = {}
  for i = 1, 5 do
    push("/" .. i)
    sender().flush()
    wanted[i] = "/" .. i
  end
  expect(s.sent, {})
  wait(function()
    return #s.ai > 0
  end)
  idle()
  expect({ s.sent, s.ai, #s.writes }, { wanted, { true }, 1 })
end)

cases["does nothing while AI logs are off, and checks once they are on"] = flow(function()
  for _, switch in ipairs({
    function(on)
      config().options.ai_transcripts = on
    end,
    function(on)
      put(config().file(), on and "" or "[settings]\nsync_ai_disabled = true\n")
    end,
  }) do
    local s = pretend()
    switch(false)
    expect(upload(s), false)
    expect({ #s.writes, start_date() or "none", ai_logs().problem or "none" }, { 0, "none", "none" })
    switch(true)
    expect(upload(s), true)
    expect(#s.writes, 1)
    is_now(start_date())
  end
end)

cases["does not change a date while another program is saving the file"] = flow(function()
  local s = pretend()
  put(file(), "")
  push("/a")
  put(file(), DATED)
  wait(function()
    return #s.ai > 0
  end)
  idle()
  expect({ s.sent, s.ai, #s.writes }, { { "/a" }, { true }, 0 })
  expect(system().read(file()), DATED)
end)

cases["quitting leaves AI logs off without a date, and on with one"] = flow(function()
  for _, there in ipairs({ false, true }) do
    local s = pretend()
    system().detach = function()
      return true
    end
    if there then
      put(file(), DATED)
    end
    hackatime.outbox.add({ entity = "/a", time = 1766750000.5 })
    sender().quit()
    expect({ s.sent, s.ai, #s.writes }, { { "/a" }, { there }, 0 })
  end
end)

suite("ai_logs", cases)
