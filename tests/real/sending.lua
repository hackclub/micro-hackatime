VERSION = "7.8.9"

local microconfig = import("micro/config")
local gos = import("os")

local function note(text)
  local file = gos.OpenFile(gos.Getenv("TEST_NOTES"), gos.O_WRONLY + gos.O_CREATE + gos.O_APPEND, 384)
  file:WriteString(text .. "\n")
  file:Close()
end

local function push(entity)
  sender.push({
    entity = entity,
    time = system.now(),
    lineno = 3,
    cursorpos = 2,
    lines = 9,
    language = "lua",
    alternate_project = "a b",
    is_write = true,
    is_unsaved = true,
    human_line_changes = -2,
    line_additions = 4,
    line_deletions = 6,
  })
end

local last_added = false

local function leaving()
  local last = system.env("TEST_LAST")
  if last and not last_added then
    last_added = true
    outbox.add({ entity = last, time = system.now(), lineno = 1, is_write = false })
  end
  local started = system.ticks()
  sender.quit()
  note(string.format("quit %.3f", (system.ticks() - started) * 1000))
end

local function push_all(entities, gap)
  repeat
    if #entities == 0 then
      return note("pushed")
    end
    local entity = table.remove(entities, 1)
    push(entity)
    note("beat " .. entity)
  until gap > 0
  system.after(gap, function()
    push_all(entities, gap)
  end)
end

function init()
  config.load()
  cli.override = {
    path = gos.Getenv("TEST_PYTHON"),
    args = { "-I", gos.Getenv("TEST_FAKE") },
    flavor = "hackatime",
    managed = false,
  }
  sender.on_result = function(code)
    note("result " .. code)
  end
  microconfig.MakeCommand("beat", function(_, args)
    push(args[1])
  end, microconfig.NoComplete)
  microconfig.MakeCommand("quit", function(pane)
    leaving()
    pane:Quit()
  end, microconfig.NoComplete)
end

function postinit()
  sender.flush()
  local entities = {}
  for entity in (system.read(gos.Getenv("TEST_BEATS")) or ""):gmatch("[^\n]+") do
    entities[#entities + 1] = entity
  end
  note("ready")
  system.after(0.2, function()
    push_all(entities, tonumber(system.env("TEST_GAP") or "0"))
  end)
end

function preQuit()
  leaving()
  return true
end

function preQuitAll()
  leaving()
  return true
end
