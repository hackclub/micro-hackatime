local gos = import("os")

local function note(text)
  local file = gos.OpenFile(gos.Getenv("TEST_NOTES"), gos.O_WRONLY + gos.O_CREATE + gos.O_APPEND, 384)
  file:WriteString(text .. "\n")
  file:Close()
end

local real_guard = system.guard
local longest = 0

local function noted(began, before, ...)
  local took = (system.ticks() - began) * 1000
  if took > longest and system.env("TEST_TIMES") then
    longest = took
    note(string.format("block %.2f", took))
  end
  if system.last_error then
    note("error " .. system.last_error)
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
    return noted(system.ticks(), before, safe(...))
  end
end

local real_now, later = system.now, tonumber(system.env("TEST_LATER") or "0")

function system.now()
  return real_now() + later
end

install.base_url = gos.Getenv("TEST_RELEASE"):gsub("^http:", "https:")
install.lock_wait = 0.3

local real_command = install.download_command

function install.download_command(...)
  local cmd, opts = real_command(...)
  for i, arg in ipairs(cmd) do
    cmd[i] = arg:gsub("^https://127%.0%.0%.1", "http://127.0.0.1"):gsub("^=https$", "=http")
  end
  return cmd, opts
end

local real_ensure = install.ensure

function install.ensure(callback)
  note("ensure")
  real_ensure(function(ok, problem, seconds)
    note(ok and "ready" or "problem " .. problem)
    callback(ok, problem, seconds)
  end)
end

local real_init = init

function init()
  real_init()
  note("started")
end
