today = {
  today_seconds = 60,
  look_seconds = 5,
  limit_seconds = 30,
  problem = nil,
}

local INFO = "See > hackatime.info"

local latest = {}
local asked, looked, waiting

local function last_line(output)
  local line = output:gsub("[ \t\r\n]+$", ""):match("[^\r\n]*$")
  line = line:gsub("[%z\1-\31\127%%]", "")
  local characters = {}
  for character in line:gmatch("[^\128-\191][\128-\191]*") do
    characters[#characters + 1] = character
    if #characters == 60 then
      break
    end
  end
  return (table.concat(characters):gsub("^ +", ""))
end

function today.ask(found, args, seconds, done)
  cli.run(found, args, seconds, function(code, output)
    done(code, last_line(output or ""))
  end)
end

local function describe(code)
  if not code then
    return "The uploader could not be started."
  end
  return "Could not get today's time (code " .. code .. ")."
end

local function answered(code, text)
  local answers = waiting
  waiting = nil
  today.problem = nil
  if code == 0 then
    messages.log("today's time: " .. text)
    if text ~= "" then
      latest = { text = text, time = system.ticks() }
    end
  else
    today.problem = describe(code)
    messages.log(today.problem)
  end
  for _, answer in ipairs(answers) do
    answer(code, text)
  end
end

local function look_up(done)
  if waiting then
    waiting[#waiting + 1] = done
    return true
  end
  local found = cli.find()
  if not found then
    return false
  end
  local args = { "--today", "--plugin", cli.plugin() }
  for _, flag in ipairs(cli.server_flags(found)) do
    args[#args + 1] = flag
  end
  waiting = { done }
  asked = system.ticks()
  today.ask(found, args, today.limit_seconds, answered)
  return true
end

local function refresh()
  if not messages.reason() and not (asked and system.ticks() - asked < today.today_seconds) then
    look_up(function() end)
  end
end

function today.status()
  if not messages.settings().status_bar or messages.reason() then
    return ""
  end
  if not looked or system.ticks() - looked >= today.look_seconds then
    looked = system.ticks()
    system.after(0.2, refresh)
  end
  return latest.text or ""
end

local function show_answer(code, text)
  if code == 0 and text ~= "" then
    messages.show("Hackatime today: " .. text)
  elseif code == 0 then
    messages.show("Hackatime: no time recorded today yet.")
  elseif code == 104 then
    messages.show((messages.key_problem()), true)
  elseif code == 102 or code == 112 then
    messages.show("Hackatime cannot be reached right now, so today's time is not known.", true)
  elseif code then
    messages.show("Hackatime: could not get today's time (code " .. code .. "). " .. INFO, true)
  else
    messages.show("Hackatime: could not run its uploader. " .. INFO, true)
  end
end

function today.show()
  local why, is_old_plugin = messages.reason()
  if is_old_plugin then
    return messages.show(messages.old_plugin, true)
  elseif why then
    return messages.show("Hackatime: not recording, because " .. why, true)
  end
  if latest.time and system.ticks() - latest.time < today.today_seconds then
    return messages.show("Hackatime today: " .. latest.text)
  end
  if look_up(show_answer) then
    return
  elseif install.downloading then
    messages.show("Hackatime: its uploader is still being downloaded. Try again in a minute.", true)
  else
    messages.show("Hackatime: its uploader was not found. " .. INFO, true)
  end
end
