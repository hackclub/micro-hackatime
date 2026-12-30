snapshot = {}

local DEFAULT = 0
local NO_LANGUAGE = { [""] = true, unknown = true, off = true }

function snapshot.path(buffer)
  local kind = buffer.Type
  if kind.Kind ~= DEFAULT or kind.Scratch then
    return nil
  end
  local name = buffer.Path
  if name == "" then
    return nil
  end
  if name:find("^~[/\\]") and system.home() then
    return system.home() .. name:sub(2)
  end
  return buffer.AbsPath
end

function snapshot.is_off(buffer)
  local settings = buffer.Settings
  return settings ~= nil and settings["hackatime"] == false
end

local function before(a, b)
  if a.Y == b.Y then
    return a.X < b.X
  end
  return a.Y < b.Y
end

local function position(buffer)
  local cursor = buffer:GetCursor(0)
  local at = cursor.Loc
  if cursor:HasSelection() then
    local from, to = cursor.CurSelection[1], cursor.CurSelection[2]
    at = from
    if before(to, from) then
      at = to
    end
  end
  return at.X, math.min(at.Y, buffer:LinesNum() - 1)
end

local function utf16_length(text)
  local length = system.runes(text)
  if length < #text then
    length = length + #text:gsub("[^\240-\247]+", "")
  end
  return length
end

local function tidy(path)
  if system.windows then
    path = path:gsub("\\", "/")
  end
  return path:sub(1, 1) .. path:sub(2):gsub("//+", "/"):gsub("/$", "")
end

local function comparable(path)
  path = tidy(path)
  if path == "/" then
    path = ""
  end
  if system.windows then
    return system.lower(path)
  end
  return path
end

local function common_names(home)
  local tops = { "" }
  for _, name in ipairs(system.list(home)) do
    local plain, wanted = name .. " ", "^OneDrive "
    if system.windows then
      plain, wanted = plain:lower(), wanted:lower()
    end
    if plain:find(wanted) then
      tops[#tops + 1] = "/" .. name
    end
  end
  local names = {}
  for _, top in ipairs(tops) do
    for _, name in ipairs({ "", "/Desktop", "/Documents", "/Downloads" }) do
      names[#names + 1] = top .. name
    end
  end
  return names
end

local function find_common_folders(home)
  local folders = {}
  local real_home = system.real(home) or home
  for _, name in ipairs(common_names(home)) do
    folders[comparable(home .. name)] = true
    folders[comparable(real_home .. name)] = true
    folders[comparable(system.real(home .. name) or home)] = true
  end
  return folders
end

local cache = {}

local function common_folders()
  local home = system.home()
  if not home then
    return {}
  end
  if cache.home ~= home then
    cache = { home = home, folders = find_common_folders(home) }
  end
  return cache.folders
end

local function is_root(folder)
  if folder == "" or folder:find("^%a:$") then
    return true
  end
  return system.windows and folder:find("^//[^/]+/[^/]+$") ~= nil
end

local function project(path)
  local cwd = system.cwd()
  if not cwd then
    return nil
  end
  local folder = comparable(cwd)
  if is_root(folder) or common_folders()[folder] then
    return nil
  end
  if comparable(path):sub(1, #folder + 1) ~= folder .. "/" then
    return nil
  end
  return tidy(cwd):match("[^/]+$")
end

function snapshot.of(buffer)
  local path = snapshot.path(buffer)
  if not path or snapshot.is_off(buffer) then
    return nil
  end
  local info, missing = system.stat(path)
  if info and info.folder then
    return nil
  end
  local x, y = position(buffer)
  local before_cursor = system.text(buffer:Substr(system.location(0, y), system.location(x, y)))
  local language = buffer:FileType()
  if NO_LANGUAGE[language] then
    language = nil
  end
  return {
    entity = path,
    lineno = y + 1,
    cursorpos = utf16_length(before_cursor) + 1,
    lines = buffer:LinesNum(),
    is_unsaved = info == nil and missing == true,
    language = language,
    alternate_project = project(path),
  }
end

function snapshot.take(pane)
  if pane then
    return snapshot.of(pane.Buf)
  end
end
