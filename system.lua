local micro = import("micro")
local microconfig = import("micro/config")
local microbuffer = import("micro/buffer")
local util = import("micro/util")
local shell = import("micro/shell")
local gos = import("os")
local gtime = import("time")
local ioutil = import("io/ioutil")
local goruntime = import("runtime")
local gstrings = import("strings")
local gutf8 = import("unicode/utf8")
local filepath = import("path/filepath")
local gio = import("io")
local gzip = import("archive/zip")

system = {}
system.windows = goruntime.GOOS == "windows"
system.editor = util.Version
system.supported = micro.After ~= nil

local started = gtime.Now()
local names = 0

function system.platform()
  return goruntime.GOOS, goruntime.GOARCH
end

function system.now()
  return gtime.Now():UnixNano() / 1e9
end

function system.date(time)
  return gtime.Unix(math.floor(time), 0):Format("2006-01-02 15:04")
end

function system.ticks()
  return tonumber(gtime.Since(started)) / 1e9
end

function system.unique()
  names = names + 1
  return string.format("%d-%d-%d", gos.Getpid(), math.floor(gtime.Now():UnixNano() / 1000), names)
end

local function caught(ok, ...)
  if ok then
    return ...
  end
  system.last_error = tostring((...))
  pcall(micro.Log, "hackatime: " .. system.last_error)
end

function system.guard(fn)
  return function(...)
    return caught(pcall(fn, ...))
  end
end

function system.after(seconds, fn)
  local safe = system.guard(fn)
  micro.After(math.floor(seconds * 1e9), function()
    safe()
  end)
end

function system.option(name, default)
  microconfig.RegisterGlobalOption("hackatime", name, default)
  return microconfig.GetGlobalOption("hackatime." .. name)
end

function system.env(name)
  local value = gos.Getenv(name)
  if value ~= "" then
    return value
  end
end

function system.setenv(name, value)
  gos.Setenv(name, value)
end

function system.environment(values)
  local function plain(name)
    return system.windows and name:upper() or name
  end
  local replaced, list = {}, {}
  for name in pairs(values) do
    replaced[plain(name)] = true
  end
  local entries = gos.Environ()
  for i = 1, #entries do
    if not replaced[plain(entries[i]:match("^=?[^=]*"))] then
      list[#list + 1] = entries[i]
    end
  end
  for name, value in pairs(values) do
    list[#list + 1] = name .. "=" .. value
  end
  return list
end

function system.home()
  local path, err = gos.UserHomeDir()
  if not err then
    return path
  end
end

function system.cwd()
  local path, err = gos.Getwd()
  if not err then
    return path
  end
end

function system.stat(path)
  local info, err = gos.Stat(path)
  if err then
    return nil, gos.IsNotExist(err)
  end
  return { size = info:Size(), modified = info:ModTime():UnixNano() / 1e9, folder = info:IsDir() }
end

local function endless(mode)
  for _, bit in ipairs({ gos.ModeNamedPipe, gos.ModeSocket, gos.ModeDevice }) do
    if math.floor(mode / bit) % 2 == 1 then
      return true
    end
  end
  return false
end

function system.lstat(path)
  local info, err = gos.Lstat(path)
  if err then
    return nil
  end
  local mode = info:Mode()
  local link = math.floor(mode / gos.ModeSymlink) % 2 == 1
  local folder = info:IsDir()
  return {
    size = info:Size(),
    modified = info:ModTime():UnixNano() / 1e9,
    folder = folder,
    file = not (folder or link or endless(mode)),
    info = info,
  }
end

function system.same(a, b)
  if not a or not b then
    return false
  end
  return a.modified == b.modified and gos.SameFile(a.info, b.info)
end

function system.read(path)
  local info, err = gos.Stat(path)
  if err then
    return nil, gos.IsNotExist(err)
  end
  if info:IsDir() or endless(info:Mode()) then
    return nil, false
  end
  local data, failed = ioutil.ReadFile(path)
  if failed then
    return nil, gos.IsNotExist(failed)
  end
  return util.String(data)
end

function system.write(path, text)
  local temporary = path .. ".tmp-" .. system.unique()
  local file, err = gos.OpenFile(temporary, gos.O_WRONLY + gos.O_CREATE + gos.O_EXCL, 384)
  if err then
    return false
  end
  local _, unwritten = file:WriteString(text)
  local unclosed = file:Close()
  if unwritten or unclosed or gos.Rename(temporary, path) then
    gos.Remove(temporary)
    return false
  end
  return true
end

function system.append(path, line, limit)
  local info = system.stat(path)
  local mode = gos.O_WRONLY + gos.O_CREATE
  if info and info.size > limit then
    mode = mode + gos.O_TRUNC
  else
    mode = mode + gos.O_APPEND
  end
  local file, err = gos.OpenFile(path, mode, 384)
  if err then
    return false
  end
  file:WriteString(gtime.Now():Format("2006-01-02 15:04:05 ") .. line .. "\n")
  file:Close()
  return true
end

function system.list(folder)
  local found = {}
  local handle, err = gos.Open(folder)
  if err then
    return found
  end
  local entries = handle:Readdirnames(-1)
  handle:Close()
  for i = 1, entries and #entries or 0 do
    found[i] = entries[i]
  end
  table.sort(found)
  return found
end

function system.make_folder(path)
  return gos.MkdirAll(path, 448) == nil
end

function system.new_folder(path)
  local err = gos.Mkdir(path, 448)
  if err then
    return false, gos.IsExist(err)
  end
  return true
end

function system.rename(from, to)
  return gos.Rename(from, to) == nil
end

function system.remove(path)
  return gos.Remove(path) == nil
end

function system.remove_all(path)
  return gos.RemoveAll(path) == nil
end

function system.make_runnable(path)
  return gos.Chmod(path, 493) == nil
end

function system.touch(path)
  local now = gtime.Now()
  return gos.Chtimes(path, now, now) == nil
end

function system.runnable(path)
  local info, err = gos.Stat(path)
  if err or info:IsDir() then
    return false
  end
  if system.windows then
    return true
  end
  for _, bit in ipairs({ 1, 8, 64 }) do
    if math.floor(info:Mode() / bit) % 2 == 1 then
      return true
    end
  end
  return false
end

function system.run(program, args, done)
  local job
  local ended = system.guard(function(output)
    local state, code = job.ProcessState, nil
    if state then
      code = state:ExitCode()
    end
    done(code, output)
  end)
  job = shell.JobSpawn(program, args, nil, nil, ended)
  return function()
    if job.Process and not job.ProcessState then
      shell.JobStop(job)
    end
  end
end

function system.detach(program, args, values)
  local null, err = gos.OpenFile(gos.DevNull, gos.O_RDWR, 0)
  if err then
    return false
  end
  local list = { program }
  for _, arg in ipairs(args) do
    list[#list + 1] = arg
  end
  local attributes = { Files = { null, null, null }, Sys = { Setsid = true } }
  if system.windows then
    attributes.Sys = { HideWindow = true, CreationFlags = 134217728 }
    attributes.Dir = system.env("SystemRoot")
  end
  if values then
    attributes.Env = system.environment(values)
  end
  local ok, process, problem = pcall(gos.StartProcess, program, list, attributes)
  null:Close()
  if not ok or problem then
    return false
  end
  process:Release()
  return true
end

local function unpacker(entry, path)
  local source, unreadable = entry:Open()
  if unreadable then
    return nil
  end
  local target, unwritable = gos.OpenFile(path, gos.O_WRONLY + gos.O_CREATE + gos.O_EXCL, 448)
  if unwritable then
    source:Close()
    return nil
  end
  local function close()
    source:Close()
    return target:Close() == nil
  end
  local function copy(seconds)
    local began = system.ticks()
    repeat
      local _, err = gio.CopyN(target, source, 65536)
      if err then
        local complete = err == gio.EOF
        return true, close() and complete
      end
    until system.ticks() - began > seconds
    return false
  end
  return copy, close
end

function system.open_zip(path)
  local archive, err = gzip.OpenReader(path)
  if err then
    return nil
  end
  local entries = {}
  for i = 1, #archive.File do
    local entry = archive.File[i]
    local kind = math.floor(entry:Mode() / 512)
    entries[i] = { name = entry.Name, file = kind == 0, size = entry.UncompressedSize64 }
  end
  return {
    entries = entries,
    unpack = function(index, target)
      return unpacker(archive.File[index], target)
    end,
    close = function()
      archive:Close()
    end,
  }
end

function system.real(path)
  local real, err = filepath.EvalSymlinks(path)
  if not err then
    return real
  end
end

function system.pane()
  return micro.CurPane()
end

function system.bar()
  return micro.InfoBar()
end

function system.command(name, fn)
  microconfig.MakeCommand(name, fn, microconfig.NoComplete)
end

function system.add_help(plugin, path)
  microconfig.AddRuntimeFile(plugin, microconfig.RTHelp, path)
end

function system.in_status_line(name)
  micro.SetStatusInfoFn(name)
end

function system.is_on(plugin)
  return microconfig.GetGlobalOption(plugin) ~= false
end

function system.has_plugin(name)
  return type(_G[name]) == "table" and system.is_on(name)
end

function system.knows_repo(name)
  local repos = microconfig.GetGlobalOption("pluginrepos")
  for i = 1, repos and #repos or 0 do
    if tostring(repos[i]):find(name, 1, true) then
      return true
    end
  end
  return false
end

local shown

local function shown_pane()
  local panes = micro.CurTab().Panes
  for i = 1, #panes do
    local ok, buffer = pcall(function()
      return panes[i].Buf
    end)
    if ok and shown and buffer == shown then
      return panes[i]
    end
  end
end

function system.show_page(name, text)
  local buffer = microbuffer.NewBuffer(text, "")
  buffer:SetName(name)
  buffer.Type.Scratch = true
  buffer.Type.Readonly = true
  buffer:SetOptionNative("softwrap", true)
  buffer:SetOptionNative("wordwrap", true)
  buffer:SetOptionNative("ruler", false)
  buffer:SetOptionNative("statusformatl", "$(filename)")
  buffer:SetOptionNative("statusformatr", "")
  local pane, old = micro.CurPane(), shown_pane()
  shown = buffer
  if old then
    old:OpenBuffer(buffer)
  elseif pane then
    pane:HSplitBuf(buffer)
  end
end

function system.only_pane()
  return #micro.Tabs().List <= 1 and #micro.CurTab().Panes <= 1
end

function system.location(x, y)
  return microbuffer.Loc(x, y)
end

function system.text(bytes)
  return util.String(bytes)
end

function system.lower(text)
  return gstrings.ToLower(text)
end

function system.count(text, piece)
  return gstrings.Count(text, piece)
end

function system.runes(text)
  return gutf8.RuneCountInString(text)
end

function system.characters(text)
  return util.CharacterCountInString(text)
end
