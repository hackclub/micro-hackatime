ai_logs = {
  write_seconds = 5,
  hung_seconds = 30,
  retry_seconds = 600,
  pause_seconds = 0.2,
  problem = nil,
}

local KEY = "ai_logs_last_parsed_at"
local RELEASED = 1796083200
local NOT_RECORDED = "could not record a start date"

local writing = {}
local tried

function ai_logs.enabled()
  return config.options.ai_transcripts and not config.flag("sync_ai_disabled", false)
end

function ai_logs.ready()
  return ai_logs.enabled() and config.internal(KEY) ~= nil
end

local function missing()
  local date, unreadable = config.internal(KEY)
  ai_logs.problem = nil
  if date then
    tried = nil
  elseif unreadable then
    ai_logs.problem = "could not read the start date"
  end
  return not date and not unreadable
end

function ai_logs.stop()
  local hung = {}
  for run in pairs(writing) do
    if system.ticks() - run.began >= ai_logs.hung_seconds then
      hung[#hung + 1] = run
    end
  end
  for _, run in ipairs(hung) do
    writing[run] = nil
    run.stop()
  end
end

local function target(found)
  return config.internal_file() .. "\0" .. table.concat(cli.with_own(found, { found.path }), "\0")
end

local function write(found, now, done)
  ai_logs.stop()
  tried = { target = target(found), time = system.ticks() }
  local run, finished = { began = system.ticks() }, false
  local function finish()
    if finished then
      return
    end
    finished = true
    if missing() then
      ai_logs.problem = NOT_RECORDED
    end
    done()
  end
  local args = cli.with_own(found, {
    "--config", config.internal_file(),
    "--config-section", "internal",
    "--config-write", KEY .. "=" .. os.date("!%Y-%m-%dT%H:%M:%SZ", now),
  })
  local started, stop = pcall(system.run, found.path, args, function()
    writing[run] = nil
    finish()
  end)
  if not started then
    return finish()
  end
  run.stop = stop
  writing[run] = true
  system.after(ai_logs.write_seconds, finish)
end

function ai_logs.prepare(found, done)
  if not ai_logs.enabled() then
    ai_logs.problem = nil
    return done()
  end
  if not missing() then
    return done()
  end
  if tried and tried.target == target(found) and system.ticks() - tried.time < ai_logs.retry_seconds then
    ai_logs.problem = NOT_RECORDED
    return done()
  end
  system.after(ai_logs.pause_seconds, function()
    if not missing() then
      return done()
    end
    local now = os.time()
    if now < RELEASED then
      ai_logs.problem = "the clock of this computer is wrong"
      return done()
    end
    write(found, now, done)
  end)
end
