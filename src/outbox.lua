outbox = { limit = 500, batch = 50, stale_seconds = 600 }

function outbox.folder()
  return config.resources() .. "/micro-hackatime"
end

local function waiting(root)
  local names = {}
  for _, name in ipairs(system.list(root)) do
    if name:find("%.beat$") then
      names[#names + 1] = name
    end
  end
  return names
end

local function tries(name)
  local count = name:match("%.(%d+)%.beat$")
  return tonumber(count or 0)
end

local function tried_again(name)
  return name:match("^[^.]*") .. "." .. tries(name) + 1 .. ".beat"
end

function outbox.count()
  return #waiting(outbox.folder())
end

function outbox.add(beat)
  local copy = {}
  for key, value in pairs(beat) do
    copy[key] = value
  end
  copy.plugin = copy.plugin or cli.plugin()
  local root = outbox.folder()
  system.make_folder(root)
  local name = string.format("%015.0f-%s.beat", math.floor(copy.time * 1000), system.unique())
  if not system.write(root .. "/" .. name, records.write(copy)) then
    return false
  end
  local names = waiting(root)
  for i = 1, #names - outbox.limit do
    system.remove(root .. "/" .. names[i])
  end
  return true
end

function outbox.give_back(batch, failed)
  local root = outbox.folder()
  for _, name in ipairs(system.list(batch.folder)) do
    local path = batch.folder .. "/" .. name
    if name:find("%.beat$") then
      if failed then
        name = tried_again(name)
      end
      system.rename(path, root .. "/" .. name)
    else
      system.remove(path)
    end
  end
  system.remove(batch.folder)
end

function outbox.drop(batch)
  for _, name in ipairs(system.list(batch.folder)) do
    system.remove(batch.folder .. "/" .. name)
  end
  system.remove(batch.folder)
end

local function rescue(root, name)
  local path = root .. "/" .. name
  local wanted = name:match("^(.*%.beat)%.tmp%-")
  if wanted and records.read(system.read(path)) then
    system.rename(path, root .. "/" .. wanted)
  else
    system.remove(path)
  end
end

local function clean_up(root, names, own, now)
  for _, name in ipairs(names) do
    local path = root .. "/" .. name
    local sending = name:find("^sending%-") ~= nil
    if name ~= own and (sending or name:find(".tmp-", 1, true)) then
      local info = system.stat(path)
      if info and math.abs(now - info.modified) > outbox.stale_seconds then
        if sending then
          outbox.give_back({ folder = path })
        else
          rescue(root, name)
        end
      end
    end
  end
end

local function next_names(root)
  local names, fewest = waiting(root), math.huge
  for _, name in ipairs(names) do
    fewest = math.min(fewest, tries(name))
  end
  local chosen = {}
  for _, name in ipairs(names) do
    if tries(name) == fewest then
      chosen[#chosen + 1] = name
    end
  end
  return chosen, math.max(1, math.floor(outbox.batch / 4 ^ fewest))
end

local function take(root, folder, name, plugin)
  local path = folder .. "/" .. name
  if not system.rename(root .. "/" .. name, path) then
    return nil
  end
  local text = system.read(path)
  if not text then
    system.rename(path, root .. "/" .. name)
    return nil
  end
  local beat = records.read(text)
  if not beat or not beat.entity or not beat.time then
    system.remove(path)
    return nil
  end
  if plugin and beat.plugin ~= plugin then
    system.rename(path, root .. "/" .. name)
    return nil
  end
  return beat
end

function outbox.claim()
  local root = outbox.folder()
  local present = system.list(root)
  if #present == 0 then
    return nil
  end
  local own = "sending-" .. system.unique()
  local folder = root .. "/" .. own
  if not system.make_folder(folder) then
    return nil
  end
  local info = system.stat(folder)
  if info then
    clean_up(root, present, own, info.modified)
  end
  local beats = {}
  local names, limit = next_names(root)
  for _, name in ipairs(names) do
    if #beats == limit then
      break
    end
    local first = beats[1]
    beats[#beats + 1] = take(root, folder, name, first and first.plugin)
  end
  if #beats == 0 then
    system.remove(folder)
    return nil
  end
  return { folder = folder, beats = beats }
end
