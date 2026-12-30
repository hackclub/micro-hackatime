local micro = import("micro")
local microconfig = import("micro/config")
local microbuffer = import("micro/buffer")
local gos = import("os")

local function append(name, text)
  local file = gos.OpenFile(gos.Getenv(name), gos.O_WRONLY + gos.O_CREATE + gos.O_APPEND, 384)
  file:WriteString(text .. "\n")
  file:Close()
end

local real_now = system.now
local even_time

local function clock()
  return system.read(gos.Getenv("TEST_CLOCK")) or "0"
end

function system.now()
  local offset, is_even = clock():match("^(%-?%d+)(.*)$")
  if is_even ~= "" then
    even_time = (even_time or real_now() + tonumber(offset)) + 0.002
    return even_time
  end
  even_time = nil
  return real_now() + tonumber(offset)
end

local real_guard = system.guard

local function noted(before, ...)
  if system.last_error then
    append("TEST_ERRORS", system.last_error)
  else
    system.last_error = before
  end
  return ...
end

function system.guard(fn)
  local safe = real_guard(fn)
  return function(...)
    local before = system.last_error
    system.last_error = nil
    return noted(before, safe(...))
  end
end

local real_add = outbox.add

function outbox.add(beat)
  append("TEST_HEARTBEATS", (records.json({ beat }):gsub("^%[", ""):gsub("%]$", "")))
  return system.env("TEST_UPLOAD") == nil or real_add(beat)
end

if system.env("TEST_UPLOAD") then
  cli.override = {
    path = gos.Getenv("TEST_PYTHON"),
    args = { "-I", gos.Getenv("TEST_FAKE") },
    flavor = "hackatime",
    managed = false,
  }
else
  function sender.flush() end
  function sender.quit() end
end

local real_ensure = install.ensure

function install.ensure(done)
  if system.env("TEST_REAL_ENSURE") then
    return real_ensure(done)
  end
  local problem = system.env("TEST_INSTALL")
  if problem then
    return done(false, problem, 3600)
  end
  done(true)
end

function install.fetch(_, done)
  append("TEST_NOTES", "looked for a new version")
  done(system.env("TEST_REPO"))
end

function ai_logs.prepare(_, done)
  done()
end

if system.env("TEST_NO_UPLOADER") then
  function cli.find() end
end

messages.message_seconds = tonumber(system.env("TEST_MESSAGE_SECONDS") or "8")

local others = {
  move = function(pane)
    pane.Cursor:GotoLoc(microbuffer.Loc(0, pane.Cursor.Y + 1))
  end,
  edit = function(pane)
    pane.Buf:Insert(microbuffer.Loc(0, 0), "other\nother\n")
  end,
  save = function(pane)
    pane.Buf:Save()
  end,
  switch = function(pane)
    pane:NextSplit()
  end,
  ask = function(pane)
    micro.InfoBar():YNPrompt("A question", function() end)
    pane.Buf:Insert(microbuffer.Loc(0, 0), "other\n")
  end,
}

local real_of = snapshot.of
local ready = false

local commands = {
  other = function(_, args)
    local what = others[args[1]]
    local before = clock()
    local function act()
      if clock() == before then
        return micro.After(5e7, act)
      end
      what(micro.CurPane())
      append("TEST_NOTES", args[1])
    end
    micro.After(tonumber(args[2]) * 1e9, act)
  end,
  block = function(_, args)
    events.blocked = function()
      return args[1] == "on" and "a test" or nil
    end
  end,
  trouble = function(_, args)
    snapshot.of = args[1] == "on" and function()
      error("trouble")
    end or real_of
  end,
}

local real_init = init

function init()
  real_init()
  for name, run in pairs(commands) do
    microconfig.MakeCommand("test" .. name, function(pane, args)
      run(pane, args)
      append("TEST_NOTES", name)
    end, microconfig.NoComplete)
  end
end

local real_look = events.look

function events.look(kind)
  real_look(kind)
  if not ready then
    ready = true
    append("TEST_NOTES", "ready")
  end
end
