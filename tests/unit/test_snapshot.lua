local microbuffer = import("micro/buffer")

local function open(path)
  local buffer, err = microbuffer.NewBufferFromFile(path)
  assert(err == nil, tostring(err))
  return buffer
end

local function with(text, name)
  local path = scratch() .. "/" .. (name or "a.txt")
  put(path, text)
  return open(path), path
end

local function at(buffer, x, y)
  buffer:GetCursor(0):GotoLoc(microbuffer.Loc(x, y))
  local snap = hackatime.snapshot.of(buffer)
  return { snap.lineno, snap.cursorpos }
end

local function project(cwd, path, home)
  local system = hackatime.system
  local real_cwd = system.cwd
  if home then
    setenv("HOME", home)
    setenv("USERPROFILE", home)
  end
  system.cwd = function()
    return cwd
  end
  local ok, snap = pcall(function()
    return hackatime.snapshot.of(open(path))
  end)
  system.cwd = real_cwd
  assert(ok, tostring(snap))
  return snap.alternate_project
end

local function inside(folder, home)
  put(folder .. "/deep/a.txt", "x\n")
  return project(folder, folder .. "/deep/a.txt", home)
end

suite("snapshot", {
  ["reads every field"] = function()
    local buffer, path = with("one\ntwo\nthree", "a.lua")
    local snap = hackatime.snapshot.of(buffer)
    snap.alternate_project = nil
    expect(snap, { entity = buffer.AbsPath, lineno = 1, cursorpos = 1, lines = 3, is_unsaved = false, language = "lua" })
    expect(buffer.AbsPath:gsub("\\", "/"):sub(-6), path:sub(-6))
  end,

  ["has no language without a file type"] = function()
    expect(hackatime.snapshot.of((with("x\n", "plain"))).language, nil)
  end,

  ["counts the column in UTF-16 units"] = function()
    local buffer = with("héllo 🎉x\n\té日本\n")
    expect(at(buffer, 0, 0), { 1, 1 })
    expect(at(buffer, 2, 0), { 1, 3 })
    expect(at(buffer, 6, 0), { 1, 7 })
    expect(at(buffer, 7, 0), { 1, 9 })
    expect(at(buffer, 8, 0), { 1, 10 })
    expect(at(buffer, 4, 1), { 2, 5 })
    expect(at(buffer, 0, 2), { 3, 1 })
  end,

  ["a selection counts from its start in both directions"] = function()
    local buffer = with("one\ntwo\nthree\n")
    local cursor = buffer:GetCursor(0)
    for _, pair in ipairs({ { { 1, 0 }, { 2, 1 } }, { { 2, 1 }, { 1, 0 } } }) do
      cursor:SetSelectionStart(microbuffer.Loc(pair[1][1], pair[1][2]))
      cursor:SetSelectionEnd(microbuffer.Loc(pair[2][1], pair[2][2]))
      local snap = hackatime.snapshot.of(buffer)
      expect({ snap.lineno, snap.cursorpos }, { 1, 2 })
    end
  end,

  ["a named file that is not on disk is not saved yet"] = function()
    expect(hackatime.snapshot.of(open(scratch() .. "/new.txt")).is_unsaved, true)
  end,

  ["ignores unnamed files, help, logs and folders"] = function()
    local function path(kind, scratch_kind)
      return hackatime.snapshot.path({ Type = { Kind = kind, Scratch = scratch_kind }, Path = "x.txt", AbsPath = "/x.txt" })
    end
    expect(path(0, false), "/x.txt")
    for kind = 1, 6 do
      expect(path(kind, false), nil)
    end
    expect(path(0, true), nil)
    expect(hackatime.snapshot.of(microbuffer.NewBuffer("text", "")), nil)
    expect(hackatime.snapshot.of(microbuffer.NewBuffer("text", scratch())), nil)
    expect(hackatime.snapshot.take(nil), nil)
  end,

  ["the project is the current folder"] = function()
    local base = scratch()
    expect(inside(base .. "/My Project é"), "My Project é")
  end,

  ["a file outside the current folder has no project"] = function()
    local base = scratch()
    put(base .. "/proj-two/a.txt", "x\n")
    put(base .. "/proj/b.txt", "x\n")
    expect(project(base .. "/proj", base .. "/proj-two/a.txt"), nil)
    expect(project(base .. "/proj", base .. "/proj/b.txt"), "proj")
  end,

  ["home and its common folders are no project"] = function()
    local home = scratch() .. "/person"
    for _, name in ipairs({ "", "/Desktop", "/Documents", "/Downloads", "/OneDrive/Desktop", "/OneDrive - School/Documents" }) do
      put(home .. "/OneDrive/x", "")
      put(home .. "/OneDrive - School/x", "")
      expect(inside(home .. name, home), nil, name)
    end
    expect(inside(home .. "/Documents/thing", home), "thing")
  end,

  ["a root is no project"] = function()
    local path = scratch() .. "/a.txt"
    put(path, "x\n")
    expect(project(WINDOWS and path:sub(1, 3) or "/", path), nil)
  end,
})
