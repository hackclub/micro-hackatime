local gos = import("os")
local gtime = import("time")

local function sender()
  return hackatime.sender
end

local function system()
  return hackatime.system
end

local function beat(entity, fields)
  local made = {
    entity = entity,
    time = 1766750000.5,
    lineno = 1,
    cursorpos = 1,
    lines = 1,
    is_write = false,
    is_unsaved = false,
    human_line_changes = 0,
  }
  for key, value in pairs(fields or {}) do
    made[key] = value
  end
  return made
end

local log

local function notes(kind)
  local found = {}
  for _, name in ipairs(system().list(log)) do
    if name:find("." .. kind, 1, true) then
      found[#found + 1] = system().read(log .. "/" .. name)
    end
  end
  return found
end

local function entities(kind)
  local found = {}
  for _, text in ipairs(notes(kind or "run")) do
    found[#found + 1] = text:match('"%-%-entity", "(.-)"')
    local plain = text:gsub('\\"', '"')
    for entity in plain:gmatch('"entity":"(.-)"') do
      found[#found + 1] = entity
    end
  end
  return found
end

local function waiting()
  local found = {}
  for _, name in ipairs(system().list(hackatime.outbox.folder())) do
    if name:find("%.beat$") then
      found[#found + 1] = hackatime.records.read(system().read(hackatime.outbox.folder() .. "/" .. name)).entity
    end
  end
  return found
end

local function folders()
  local found = 0
  for _, name in ipairs(system().list(hackatime.outbox.folder())) do
    if name:find("sending", 1, true) then
      found = found + 1
    end
  end
  return found
end

local results, problems

local function fresh(code)
  log = scratch()
  setenv("FAKE_CLI_LOG", log)
  setenv("FAKE_CLI_EXIT", code and tostring(code) or "")
  hackatime.cli.override = { path = PYTHON, args = { "-I", FAKE }, flavor = "hackatime", managed = false }
  results, problems = {}, 0
  sender().last, sender().problem = nil, nil
  sender().on_result = function(result)
    results[#results + 1] = result
  end
  sender().on_problem = function()
    problems = problems + 1
  end
  sender().prepare = function(_, done)
    done()
  end
end

local function after_results(count, check)
  return eventually(function()
    return #results >= count
  end, function()
    return 0.15, function()
      expect(#results, count, "results")
      return check()
    end
  end)
end

local function command(folder, path, args, quitting)
  local before, root = system().windows, gos.Getenv("SystemRoot")
  system().windows = true
  setenv("SystemRoot", "C:\\Windows")
  local ok, program_, list, values = pcall(sender().command, folder, { path = path }, args, quitting)
  system().windows = before
  setenv("SystemRoot", root)
  assert(ok, program_)
  return program_, list, values
end

suite("sender", {
  ["sends a heartbeat at once and leaves nothing behind"] = function()
    fresh()
    sender().push(beat("/a"))
    return after_results(1, function()
      expect(results, { 0 })
      expect(entities(), { "/a" })
      expect(sender().last.code, 0)
      assert(math.abs(sender().last.time - system().now()) < 5)
      expect(system().list(hackatime.outbox.folder()), {})
      expect({ problems, sender().problem or "none" }, { 0, "none" })
      assert(notes("run")[1]:find('"stdin": ""', 1, true), notes("run")[1])
    end)
  end,

  ["heartbeats made meanwhile go out together right after"] = function()
    fresh()
    setenv("FAKE_CLI_SLEEP", "0.3")
    sender().push(beat("/a", { time = 1 }))
    return eventually(function()
      return #notes("started") == 1
    end, function()
      sender().push(beat("/b", { time = 2 }))
      sender().push(beat("/c", { time = 3 }))
      sender().flush()
      expect(#notes("started"), 1)
      return after_results(2, function()
        expect(#notes("run"), 2)
        expect(entities(), { "/a", "/b", "/c" })
        expect(system().list(hackatime.outbox.folder()), {})
      end)
    end)
  end,

  ["goes on until everything that waited is sent"] = function()
    fresh()
    for i = 1, 120 do
      hackatime.outbox.add(beat("/" .. i, { time = i }))
    end
    sender().flush()
    return after_results(3, function()
      expect(#entities(), 120)
      expect(waiting(), {})
      expect(folders(), 0)
    end)
  end,

  ["exit codes that mean the heartbeats are safe remove the files"] = function()
    local codes = { 0, 102, 104, 112 }
    local function try(i)
      if not codes[i] then
        return
      end
      fresh(codes[i])
      sender().push(beat("/a"))
      return after_results(1, function()
        expect(results, { codes[i] })
        expect(sender().last.code, codes[i])
        expect(waiting(), {})
        expect(folders(), 0)
        expect(#notes("run"), 1)
        return try(i + 1)
      end)
    end
    return try(1)
  end,

  ["every other exit code keeps them, and does not try again by itself"] = function()
    local codes = { 1, 103, 110, 2, 255 }
    local function try(i)
      if not codes[i] then
        return
      end
      fresh(codes[i])
      sender().push(beat("/a", { human_line_changes = 7 }))
      return after_results(1, function()
        expect(results, { codes[i] })
        expect(waiting(), { "/a" })
        expect(folders(), 0)
        expect(#notes("run"), 1)
        fresh()
        sender().flush()
        return after_results(1, function()
          expect(entities(), { "/a" })
          assert(notes("run")[1]:find('"--human-line-changes", "7"', 1, true), notes("run")[1])
          expect(waiting(), {})
          return try(i + 1)
        end)
      end)
    end
    return try(1)
  end,

  ["a failed upload goes again with the next heartbeat"] = function()
    fresh(1)
    sender().push(beat("/a"))
    return after_results(1, function()
      fresh()
      sender().push(beat("/b"))
      return after_results(2, function()
        local sent = entities()
        table.sort(sent)
        expect(sent, { "/a", "/b" })
        expect(waiting(), {})
      end)
    end)
  end,

  ["heartbeats made during a failed upload are tried once"] = function()
    fresh(1)
    setenv("FAKE_CLI_SLEEP", "0.2")
    sender().push(beat("/a"))
    return eventually(function()
      return #notes("started") == 1
    end, function()
      sender().push(beat("/b"))
      sender().push(beat("/c"))
      return after_results(2, function()
        expect(#waiting(), 3)
        expect(folders(), 0)
      end)
    end)
  end,

  ["one heartbeat the uploader cannot take does not hold up the others"] = function()
    fresh()
    hackatime.cli.override = python("sys.exit('--help' not in sys.argv and 'poison' in ' '.join(sys.argv) + sys.stdin.read())\n")
    for i = 1, 30 do
      hackatime.outbox.add(beat(i == 15 and "/poison" or "/" .. i, { time = i }))
    end
    local function again(count)
      if #waiting() == 1 and not hackatime.sender.busy() then
        expect(waiting(), { "/poison" })
        return
      end
      assert(count < 40, "still waiting: " .. #waiting())
      sender().flush()
      return eventually(function()
        return not hackatime.sender.busy()
      end, function()
        return again(count + 1)
      end)
    end
    return again(1)
  end,

  ["keeps the files when there is no uploader"] = function()
    fresh()
    hackatime.cli.override = nil
    setenv("PATH", scratch())
    sender().push(beat("/a"))
    sender().quit()
    expect(waiting(), { "/a" })
    fresh()
    sender().flush()
    return after_results(1, function()
      expect(entities(), { "/a" })
    end)
  end,

  ["keeps the files and says so when the uploader cannot start"] = function()
    fresh()
    local tries = { { path = scratch() .. "/none", flavor = "hackatime" } }
    if not WINDOWS then
      tries[2] = { path = scratch() .. "/bad", flavor = "hackatime" }
      put(tries[2].path, "#!/no/such/shell\n")
      gos.Chmod(tries[2].path, 448)
    end
    local function try(i)
      if not tries[i] then
        fresh()
        sender().problem = "old"
        sender().flush()
        return after_results(1, function()
          expect(entities(), { "/a" })
          expect({ problems, sender().problem or "none" }, { 0, "none" })
        end)
      end
      fresh()
      hackatime.cli.override = tries[i]
      if i == 1 then
        sender().push(beat("/a"))
      else
        sender().flush()
      end
      return eventually(function()
        return problems == 1
      end, function()
        assert(sender().problem:find("could not be started", 1, true), sender().problem)
        expect({ #results, sender().last or "none" }, { 0, "none" })
        expect(waiting(), { "/a" })
        expect(folders(), 0)
        return try(i + 1)
      end)
    end
    return try(1)
  end,

  ["keeps the files when the shell itself cannot start"] = function()
    fresh()
    local make = sender().command
    sender().command = function()
      return "/no/such/shell", {}
    end
    sender().push(beat("/a"))
    return eventually(function()
      return problems == 1
    end, function()
      sender().command = make
      expect(waiting(), { "/a" })
      expect(folders(), 0)
    end)
  end,

  ["heartbeats that cannot be written wait in memory"] = function()
    fresh()
    local blocked = hackatime.config.resources()
    put(blocked, "in the way")
    sender().push(beat("/a"))
    sender().push(beat("/b"))
    assert(sender().problem:find("could not be saved", 1, true), sender().problem)
    return 0.3, function()
      expect(#notes("started"), 0)
      gos.Remove(blocked)
      sender().push(beat("/c"))
      return after_results(1, function()
        local sent = entities()
        table.sort(sent)
        expect(sent, { "/a", "/b", "/c" })
      end)
    end
  end,

  ["an uploader that never reads and prints a lot does no harm"] = function()
    fresh()
    hackatime.cli.override = python("if '--help' in sys.argv: sys.exit(0)\nprint('x' * 3000000)\nprint('x' * 3000000, file=sys.stderr)\nsys.exit(7)\n")
    for i = 1, 50 do
      hackatime.outbox.add(beat("/some/longer/path/" .. ("x"):rep(3000) .. i))
    end
    sender().flush()
    return after_results(1, function()
      expect(results, { 7 })
      expect(#waiting(), 50)
    end)
  end,

  ["checks the flags before the first upload"] = function()
    fresh()
    setenv("FAKE_CLI_HELP_SLEEP", "0.2")
    hackatime.cli.override.args = { "-X", "test=" .. scratch(), "-I", FAKE }
    sender().push(beat("/a", { line_additions = 3, line_deletions = 2 }))
    sender().push(beat("/b"))
    expect(waiting(), { "/a", "/b" })
    return after_results(1, function()
      local text = notes("run")[1]
      assert(text:find('"--line-additions", "3", "--line-deletions", "2"', 1, true), text)
      expect({ #notes("help"), #notes("run") }, { 1, 1 })
      sender().push(beat("/c"))
      return after_results(2, function()
        expect(#notes("help"), 1)
      end)
    end)
  end,

  ["waits for prepare, and goes on when prepare breaks"] = function()
    fresh()
    local finish, given
    sender().prepare = function(found, done)
      given, finish = found, done
    end
    sender().push(beat("/a"))
    return 0.2, function()
      expect(#notes("started"), 0)
      expect(given, hackatime.cli.override)
      sender().flush()
      finish()
      finish()
      return after_results(1, function()
        expect(#notes("started"), 1)
        sender().prepare = function()
          error("boom in prepare")
        end
        sender().push(beat("/b"))
        return after_results(2, function()
          expect(entities(), { "/a", "/b" })
        end)
      end)
    end
  end,

  ["an uploader that hangs does not hold up the next ones for ever"] = function()
    fresh()
    local kept = sender().stuck_seconds
    expect(kept, 3600)
    setenv("FAKE_CLI_SLEEP", WINDOWS and "8" or "1.5")
    sender().push(beat("/a"))
    return eventually(function()
      return #notes("started") == 1
    end, function()
      setenv("FAKE_CLI_SLEEP", "")
      sender().stuck_seconds = 0
      sender().push(beat("/b"))
      sender().stuck_seconds = kept
      return after_results(2, function()
        expect(entities(), { "/b", "/a" })
        expect(waiting(), {})
        expect(folders(), 0)
      end)
    end)
  end,

  ["a slow upload keeps its folder fresh, so no other window takes it"] = function()
    fresh()
    local kept = sender().touch_seconds
    expect(kept, 60)
    sender().touch_seconds = 0.1
    setenv("FAKE_CLI_SLEEP", "1")
    sender().push(beat("/a"))
    return eventually(function()
      return #notes("started") == 1
    end, function()
      sender().touch_seconds = kept
      local folder = hackatime.outbox.folder()
      folder = folder .. "/" .. system().list(folder)[1]
      local old = gtime.Unix(1700000000, 0)
      gos.Chtimes(folder, old, old)
      return 0.4, function()
        assert(system().now() - system().stat(folder).modified < 5)
        expect(hackatime.outbox.claim(), nil)
        return after_results(1, function()
          expect(entities(), { "/a" })
        end)
      end
    end)
  end,

  ["an error while sending does not stop the next heartbeats"] = function()
    fresh()
    local claim = hackatime.outbox.claim
    hackatime.outbox.claim = function()
      error("boom in claim")
    end
    sender().push(beat("/a"))
    return eventually(function()
      return not sender().busy()
    end, function()
      hackatime.outbox.claim = claim
      sender().push(beat("/b"))
      return after_results(1, function()
        expect(#entities(), 2)
      end)
    end)
  end,

  ["quit hands over what waits"] = function()
    fresh()
    hackatime.outbox.add(beat("/a", { time = 1 }))
    hackatime.outbox.add(beat("/b", { time = 2 }))
    sender().quit()
    expect(waiting(), {})
    sender().quit()
    return eventually(function()
      return #notes("run") > 0
    end, function()
      return WINDOWS and 2 or 0.3, function()
        expect(#notes("started"), 1)
        expect(entities(), { "/a", "/b" })
        expect(system().list(hackatime.outbox.folder()), {})
        expect(#results, 0)
      end
    end)
  end,

  ["quit with nothing waiting starts nothing"] = function()
    fresh()
    sender().quit()
    return 0.2, function()
      expect(system().list(log), {})
      expect(system().stat(hackatime.outbox.folder()), nil)
    end
  end,

  ["quit leaves a running upload alone, and Micro can stay open after it"] = function()
    fresh()
    setenv("FAKE_CLI_SLEEP", "0.4")
    sender().push(beat("/a", { time = 1 }))
    return eventually(function()
      return #notes("started") == 1
    end, function()
      sender().push(beat("/b", { time = 2 }))
      sender().quit()
      sender().quit()
      return after_results(1, function()
        return eventually(function()
          return #notes("run") == 2 and folders() == 0
        end, function()
          sender().push(beat("/c", { time = 3 }))
          return after_results(2, function()
            local sent = entities()
            table.sort(sent)
            expect(sent, { "/a", "/b", "/c" })
            expect(system().list(hackatime.outbox.folder()), {})
          end)
        end)
      end)
    end)
  end,

  ["quit while the flags are being checked sends without the new flags, once"] = function()
    fresh()
    setenv("FAKE_CLI_HELP_SLEEP", "0.3")
    hackatime.cli.override.args = { "-X", "test=" .. scratch(), "-I", FAKE }
    sender().push(beat("/a", { time = 1, line_additions = 3, line_deletions = 1 }))
    sender().push(beat("/b", { time = 2, line_additions = 4, line_deletions = 1 }))
    sender().quit()
    return WINDOWS and 8 or 1, function()
      expect({ #notes("help"), #notes("run") }, { 1, 1 })
      local text = notes("run")[1]
      expect(text:find("--line-additions", 1, true), nil)
      assert(text:find('\\"line_additions\\":4', 1, true), text)
      expect(#results, 0)
      expect(sender().busy(), false)
    end
  end,

  ["quit gives the files back when it cannot start anything"] = function()
    fresh()
    hackatime.outbox.add(beat("/a"))
    local make = sender().command
    sender().command = function()
      return "/no/such/shell", {}
    end
    sender().quit()
    sender().command = make
    expect(waiting(), { "/a" })
    expect(folders(), 0)
  end,

  ["an upload handed over while quitting that fails is tried again later"] = function()
    fresh(1)
    hackatime.outbox.add(beat("/a"))
    sender().quit()
    return eventually(function()
      return #notes("run") == 1
    end, function()
      return WINDOWS and 2 or 0.2, function()
        expect({ #waiting(), folders() }, { 0, 1 })
        local folder = hackatime.outbox.folder()
        local old = gtime.Unix(1700000000, 0)
        gos.Chtimes(folder .. "/" .. system().list(folder)[1], old, old)
        fresh()
        sender().flush()
        return after_results(1, function()
          expect(entities(), { "/a" })
          expect(system().list(folder), {})
        end)
      end
    end)
  end,

  ["the step removes the files even when the PATH is empty"] = function()
    fresh()
    hackatime.outbox.add(beat("/a"))
    setenv("PATH", scratch())
    sender().quit()
    return eventually(function()
      return #notes("run") == 1 and folders() == 0
    end)
  end,

  ["the step keeps the files when the extra file is gone"] = function()
    fresh()
    hackatime.outbox.add(beat("/a"))
    local batch = hackatime.outbox.claim()
    local shell, args, values = sender().command(batch.folder, hackatime.cli.override, { "--entity", "/a" })
    for name, value in pairs(values or {}) do
      system().setenv(name, value)
    end
    local code
    system().run(shell, args, function(result)
      code = result
    end)
    return eventually(function()
      return code
    end, function()
      assert(code ~= 0, code)
      expect({ #notes("started"), #system().list(batch.folder) }, { 0, 1 })
      hackatime.outbox.drop(batch)
    end)
  end,

  ["on Windows the step is one line that takes everything from variables"] = function()
    local program_, list, values = command("C:\\Users\\a b/.wakatime/micro-hackatime/sending-1", "C:/Users/a b/.wakatime/hackatime-cli-windows-amd64.exe", { "--write" })
    expect(program_, "C:\\Windows\\System32\\cmd.exe")
    expect(list, { "/d", "/q", "/v:on", "/c", "%HACKATIME_STEP%" })
    expect(values, {
      HACKATIME_CLI = "C:\\Users\\a b\\.wakatime\\hackatime-cli-windows-amd64.exe",
      HACKATIME_FOLDER = "C:\\Users\\a b\\.wakatime\\micro-hackatime\\sending-1",
      HACKATIME_ARGS = "--write",
      HACKATIME_STEP = '(call) & "!HACKATIME_CLI!" !HACKATIME_ARGS! < "!HACKATIME_FOLDER!\\extra" > nul 2>&1'
        .. " & set HACKATIME_CODE=!errorlevel!"
        .. "& (for %c in (0 102 104 112) do if !HACKATIME_CODE!==%c"
        .. ' (del /q "!HACKATIME_FOLDER!\\*.beat" "!HACKATIME_FOLDER!\\extra" & rmdir "!HACKATIME_FOLDER!")) > nul 2>&1'
        .. " & call exit %HACKATIME_CODE%",
    })
  end,

  ["on Windows only the upload made while quitting leaves WSL alone"] = function()
    local _, _, values = command("C:\\f", "C:\\x.exe", {}, true)
    expect(values.WAKATIME_WSL, "off")
    _, _, values = command("C:\\f", "C:\\x.exe", {})
    expect(values.WAKATIME_WSL, nil)
  end,

  ["on Windows every argument is quoted the way programs read it"] = function()
    local cases = {
      { "--entity", "--entity" },
      { "1766750000.500", "1766750000.500" },
      { "-5", "-5" },
      { "C:\\Users\\zoe\\a.lua", "C:\\Users\\zoe\\a.lua" },
      { "C:\\100% & x^y !z! (1).lua", '"C:\\100% & x^y !z! (1).lua"' },
      { "C:\\%TEMP%.lua", '"C:\\%TEMP%.lua"' },
      { "C:\\é ñ 日本 🙂.lua", '"C:\\é ñ 日本 🙂.lua"' },
      { "C:\\é.lua", '"C:\\é.lua"' },
      { "it's;a,b=c.lua", '"it\'s;a,b=c.lua"' },
      { "C:\\my folder\\", '"C:\\my folder\\\\"' },
      { "C:\\a b\\\\", '"C:\\a b\\\\\\\\"' },
      { "C:\\folder\\", "C:\\folder\\" },
      { 'say "hi" now', '"say \\"hi\\" now"' },
      { 'back\\"slash', '"back\\\\\\"slash"' },
      { "", '""' },
      { "a>b|c<d", '"a>b|c<d"' },
    }
    for _, case in ipairs(cases) do
      local _, _, values = command("C:\\f", "C:\\x.exe", { "--entity", case[1], "--write" })
      expect(values.HACKATIME_ARGS, "--entity " .. case[2] .. " --write", case[1])
    end
  end,

  ["the arguments an uploader needs of its own come first"] = function()
    local before = system().windows
    system().windows = true
    local ok, _, _, values = pcall(sender().command, "C:\\f", { path = "C:\\py.exe", args = { "-I", "C:\\a b.py" } }, { "--write" })
    system().windows = before
    expect({ ok, values.HACKATIME_ARGS }, { true, '-I "C:\\a b.py" --write' })
  end,
})
