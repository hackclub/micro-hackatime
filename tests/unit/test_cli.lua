local gos = import("os")
local util = import("micro/util")

local EXE, SEPARATOR = WINDOWS and ".exe" or "", WINDOWS and ";" or ":"

local function cli()
  return hackatime.cli
end

local function config()
  return hackatime.config
end

local function program(path, text)
  put(path, text or "")
  gos.Chmod(path, 448)
  return path
end

local function fake()
  return { path = PYTHON, args = { "-X", "test=" .. scratch(), "-I", FAKE }, flavor = "hackatime" }
end

local function heartbeat(fields)
  local made = {
    entity = "/tmp/a.lua",
    time = 1766750000.5,
    lineno = 3,
    cursorpos = 7,
    lines = 40,
    is_write = false,
    is_unsaved = false,
    human_line_changes = 0,
    plugin = "micro/1 micro-hackatime/1",
  }
  for key, value in pairs(fields or {}) do
    made[key] = value
  end
  return made
end

local function index(args, flag)
  for i, arg in ipairs(args) do
    if arg == flag then
      return i
    end
  end
end

local function value(args, flag)
  local i = index(args, flag)
  if i then
    return args[i + 1]
  end
end

local HACKATIME = { path = "/x", flavor = "hackatime", managed = false }
local WAKATIME = { path = "/x", flavor = "wakatime", managed = false }

local function with_ai_logs(ready, run)
  local before = hackatime.ai_logs
  hackatime.ai_logs = { ready = function()
    return ready
  end }
  local ok, problem = pcall(run)
  hackatime.ai_logs = before
  assert(ok, problem)
end

suite("cli", {
  ["names Micro and this plugin with their versions"] = function()
    local before = hackatime.VERSION
    hackatime.VERSION = "1.2.3"
    local name = cli().plugin()
    hackatime.VERSION = before
    expect(name, "micro/" .. util.Version .. " micro-hackatime/1.2.3")
    assert(name:match("^micro/2%.%d+%.%d+[^ ]* micro%-hackatime/1%.2%.3$"), name)
  end,

  ["puts one heartbeat in the flags"] = function()
    with_ai_logs(true, function()
      local args, extra = cli().args(HACKATIME, {
        heartbeat({
          language = "lua",
          alternate_project = "my project",
          human_line_changes = -5,
          is_write = true,
          is_unsaved = true,
        }),
      })
      expect(args, {
        "--entity", "/tmp/a.lua",
        "--time", "1766750000.500",
        "--plugin", "micro/1 micro-hackatime/1",
        "--lineno", "3",
        "--cursorpos", "7",
        "--lines-in-file", "40",
        "--alternate-language", "lua",
        "--alternate-project", "my project",
        "--human-line-changes", "-5",
        "--write",
        "--is-unsaved-entity",
      })
      expect(extra, nil)
    end)
  end,

  ["leaves out what is empty, zero or false"] = function()
    with_ai_logs(true, function()
      expect((cli().args(HACKATIME, { heartbeat() })), {
        "--entity", "/tmp/a.lua",
        "--time", "1766750000.500",
        "--plugin", "micro/1 micro-hackatime/1",
        "--lineno", "3",
        "--cursorpos", "7",
        "--lines-in-file", "40",
      })
    end)
  end,

  ["writes whole numbers without a fraction or an exponent"] = function()
    local args = cli().args(HACKATIME, { heartbeat({ lineno = 1e6, lines = 123456789, human_line_changes = -1e6 }) })
    expect({ value(args, "--lineno"), value(args, "--lines-in-file"), value(args, "--human-line-changes") },
      { "1000000", "123456789", "-1000000" })
  end,

  ["sends lines added and deleted only to an uploader that has the flags"] = function()
    local beat = heartbeat({ line_additions = 3, line_deletions = 0 })
    local function sent(found)
      local args = cli().args(found, { beat })
      return { value(args, "--line-additions") or "no", value(args, "--line-deletions") or "no" }
    end
    expect(sent(HACKATIME), { "no", "no" })
    local with, without = fake(), fake()
    local done = 0
    setenv("FAKE_CLI_HELP", "  --line-additions int\n  --line-deletions int\n")
    cli().check(with, function()
      expect(sent(with), { "3", "0" })
      setenv("FAKE_CLI_HELP", "  --line-additions-other\n  --entity\n")
      cli().check(without, function()
        expect(sent(without), { "no", "no" })
        done = done + 1
      end)
    end)
    return eventually(function()
      return done == 1
    end)
  end,

  ["puts the other heartbeats in the extra text, each with its own details"] = function()
    with_ai_logs(true, function()
      local args, extra = cli().args(HACKATIME, {
        heartbeat({ entity = "/one", human_line_changes = 1 }),
        heartbeat({
          entity = '/two "é" 🎉\n',
          time = 1766750001,
          lineno = 9,
          cursorpos = 2,
          lines = 50,
          language = "lua",
          alternate_project = "p",
          human_line_changes = -2,
          line_additions = 0,
          line_deletions = 4,
          is_write = true,
          is_unsaved = true,
        }),
        heartbeat({ entity = "/three", time = 1766750002.25 }),
      })
      expect(value(args, "--entity"), "/one")
      expect(value(args, "--human-line-changes"), "1")
      expect(args[#args], "--extra-heartbeats")
      expect(extra, '[{"alternate_language":"lua","alternate_project":"p","cursorpos":2,"entity":"/two \\"é\\" 🎉\\n",'
        .. '"human_line_changes":-2,"is_unsaved_entity":true,"is_write":true,"line_additions":0,"line_deletions":4,'
        .. '"lineno":9,"lines":50,"time":"1766750001.000"},'
        .. '{"cursorpos":7,"entity":"/three","is_unsaved_entity":false,"is_write":false,"lineno":3,"lines":40,'
        .. '"time":"1766750002.250"}]\n')
    end)
  end,

  ["gives wakatime-cli the server address unless the config has one"] = function()
    local url = "https://hackatime.hackclub.com/api/hackatime/v1"
    expect(cli().server, url)
    expect(value(cli().args(WAKATIME, { heartbeat() }), "--api-url"), url)
    expect(value(cli().args(HACKATIME, { heartbeat() }), "--api-url"), nil)
    expect(cli().server_flags(WAKATIME), { "--api-url", url })
    expect(cli().server_flags(HACKATIME), {})
    put(config().home() .. "/.wakatime.cfg", "[settings]\napi_url = https://example.test/api\n")
    expect(value(cli().args(WAKATIME, { heartbeat() }), "--api-url"), nil)
    expect(cli().server_flags(WAKATIME), {})
  end,

  ["never passes the API key"] = function()
    put(config().home() .. "/.wakatime.cfg", "[settings]\napi_key = not-a-real-key\n")
    for _, found in ipairs({ HACKATIME, WAKATIME }) do
      local args, extra = cli().args(found, { heartbeat(), heartbeat() })
      expect(index(args, "--key"), nil)
      expect((table.concat(args, " ") .. extra):find("not-a-real-key", 1, true), nil)
    end
  end,

  ["asks for AI logs to be skipped until they are ready"] = function()
    local function skipped()
      return index(cli().args(HACKATIME, { heartbeat() }), "--sync-ai-disabled") ~= nil
    end
    local before = hackatime.ai_logs
    hackatime.ai_logs = nil
    local without = skipped()
    hackatime.ai_logs = before
    expect(without, true)
    with_ai_logs(false, function()
      expect(skipped(), true)
    end)
    with_ai_logs(true, function()
      expect(skipped(), false)
    end)
  end,

  ["does not ask an uploader without the option to skip AI logs"] = function()
    local found = fake()
    local done
    setenv("FAKE_CLI_HELP", "      --sync-ai-disabled-later   something else")
    cli().check(found, function()
      done = true
    end)
    expect(done, nil)
    return eventually(function()
      return done
    end, function()
      expect(cli().supports(found, "--sync-ai-disabled"), false)
      with_ai_logs(false, function()
        expect(index(cli().args(found, { heartbeat() }), "--sync-ai-disabled"), nil)
      end)
    end)
  end,

  ["remembers a clean answer"] = function()
    local found, done = fake(), 0
    local function finish()
      done = done + 1
    end
    setenv("FAKE_CLI_HELP", "Flags:\n      --sync-ai-disabled   Disable")
    cli().check(found, finish)
    return eventually(function()
      return done == 1
    end, function()
      expect(cli().supports(found, "--sync-ai-disabled"), true)
      expect(cli().supports(found, "--sync-ai"), false)
      setenv("FAKE_CLI_HELP", "Flags:")
      cli().check(found, finish)
      expect(done, 2)
      expect(cli().surely_supports(found, "--sync-ai-disabled"), true)
    end)
  end,

  ["asks again after the uploader is replaced"] = unix_only(function()
    local path = program(scratch() .. "/uploader", '#!/bin/sh\nexec "' .. PYTHON .. '" -I "' .. FAKE .. '" "$@"\n')
    local found, done = { path = path, flavor = "hackatime" }, 0
    local function finish()
      done = done + 1
    end
    setenv("FAKE_CLI_HELP", "Flags:")
    cli().check(found, finish)
    return eventually(function()
      return done == 1
    end, function()
      expect(cli().supports(found, "--sync-ai-disabled"), false)
      program(found.path, hackatime.system.read(found.path) .. "\n\n")
      expect(cli().supports(found, "--sync-ai-disabled"), true)
      expect(cli().surely_supports(found, "--sync-ai-disabled"), false)
      setenv("FAKE_CLI_HELP", "Flags:\n --sync-ai-disabled")
      cli().check(found, finish)
      return eventually(function()
        return done == 2
      end, function()
        expect(cli().surely_supports(found, "--sync-ai-disabled"), true)
        expect(cli().supports(found, "--no-such-flag"), false)
      end)
    end)
  end),

  ["reads a long help text to the end"] = function()
    local found = python("print('x' * 3000000)\nprint('  --sync-ai-disabled')\n")
    local done
    cli().check(found, function()
      done = true
    end)
    return eventually(function()
      return done
    end, function()
      expect(cli().surely_supports(found, "--sync-ai-disabled"), true)
      expect(cli().supports(found, "--no-such-flag"), false)
    end)
  end,

  ["a failed check means yes to supports, no to surely_supports, and is not remembered"] = function()
    local missing = { path = scratch() .. "/nothing", flavor = "hackatime" }
    local broken = python("print('--line-additions')\nsys.exit(3)\n")
    local done = 0
    local function finish()
      done = done + 1
    end
    cli().check(missing, finish)
    cli().check(broken, finish)
    return eventually(function()
      return done == 2
    end, function()
      for _, found in ipairs({ missing, broken }) do
        expect(cli().supports(found, "--line-additions"), true)
        expect(cli().surely_supports(found, "--line-additions"), false)
      end
    end)
  end,

  ["gives up on a check that hangs, and answers once"] = function()
    expect(cli().check_seconds, 5)
    cli().check_seconds = 0.2
    local found = python("print('--line-additions', flush=True)\ntime.sleep(40)\n")
    local done, started = 0, hackatime.system.ticks()
    cli().check(found, function()
      done = done + 1
    end)
    cli().check_seconds = 5
    return eventually(function()
      return done > 0
    end, function()
      assert(hackatime.system.ticks() - started < 2.5, "took too long")
      expect(cli().surely_supports(found, "--line-additions"), false)
      return 0.3, function()
        expect(done, 1)
      end
    end)
  end,

  ["passes its own arguments before the others"] = function()
    local found = python("sys.stdout.buffer.write(' '.join(sys.argv[1:]).encode())\n")
    found.args[#found.args + 1] = "é b"
    local text
    cli().run(found, { "--one", "two  three" }, 5, function(code, output)
      text = code .. " " .. output
    end)
    return eventually(function()
      return text
    end, function()
      expect(text, "0 é b --one two  three")
    end)
  end,

  ["looks in the right order"] = function()
    local path = scratch()
    local system, arch = hackatime.system.platform()
    local function managed(flavor)
      return config().resources() .. "/" .. flavor .. "-cli-" .. system .. "-" .. arch .. EXE
    end
    local function check(file, flavor, is_managed)
      setenv("PATH", gos.Getenv("PATH") .. SEPARATOR)
      expect(cli().find(), { path = file, flavor = flavor, managed = is_managed })
    end
    setenv("PATH", path)
    config().options = { cli = "hackatime" }
    expect(cli().find(), nil)
    check(program(managed("wakatime")), "wakatime", true)
    check(program(path .. "/wakatime-cli" .. EXE), "wakatime", false)
    check(program(managed("hackatime")), "hackatime", true)
    check(program(path .. "/hackatime-cli" .. EXE), "hackatime", false)
    config().options = { cli = "wakatime" }
    check(path .. "/wakatime-cli" .. EXE, "wakatime", false)
    local own = program(scratch() .. "/my HackaTime-cli" .. EXE)
    config().options = { cli = "wakatime", cli_path = own }
    check(own, "hackatime", false)
    config().options = { cli = "wakatime", cli_path = own .. ".missing" .. EXE }
    check(path .. "/wakatime-cli" .. EXE, "wakatime", false)
  end,

  ["notices a downloaded uploader straight away"] = function()
    setenv("PATH", scratch())
    expect(cli().find(), nil)
    local system, arch = hackatime.system.platform()
    program(config().resources() .. "/hackatime-cli-" .. system .. "-" .. arch .. EXE)
    expect(cli().find().managed, true)
  end,

  ["skips files that cannot run"] = function()
    local path = scratch()
    if not WINDOWS then
      put(path .. "/hackatime-cli", "")
    end
    gos.MkdirAll(path .. "/wakatime-cli" .. EXE, 448)
    setenv("PATH", path)
    expect(cli().find(), nil)
  end,

  ["never uses a program that depends on the current folder"] = function()
    local before, folder = gos.Getwd(), scratch()
    program(folder .. "/hackatime-cli" .. EXE)
    program(folder .. "/bin/hackatime-cli" .. EXE)
    local empty = scratch()
    gos.Chdir(folder)
    local ok, problem = pcall(function()
      local none = SEPARATOR
      for _, entry in ipairs({ ".", "bin", "./bin", empty .. none .. none .. empty, none, none .. empty, empty .. none }) do
        setenv("PATH", entry)
        assert(cli().find() == nil, "used the PATH entry " .. entry)
      end
      for _, path in ipairs({ "hackatime-cli", "./hackatime-cli", "bin/hackatime-cli" }) do
        config().options = { cli = "hackatime", cli_path = path .. EXE }
        assert(cli().find() == nil, "used the cli_path " .. path)
      end
      config().options = { cli = "hackatime" }
      setenv("PATH", "." .. none .. none .. folder .. "/bin")
      expect(cli().find().path, folder .. "/bin/hackatime-cli" .. EXE)
    end)
    gos.Chdir(before)
    assert(ok, problem)
  end,

  ["accepts a cli_path in the home folder written with ~"] = function()
    setenv("PATH", scratch())
    program(hackatime.system.home() .. "/up/hackatime-cli" .. EXE)
    config().options = { cli = "hackatime", cli_path = "~/up/hackatime-cli" .. EXE }
    expect(cli().find().path, hackatime.system.home() .. "/up/hackatime-cli" .. EXE)
  end,

  ["on Windows it needs an .exe and takes quoted folders from the PATH"] = function()
    local folder = scratch()
    program(folder .. "/hackatime-cli.exe")
    program(folder .. "/other")
    local absolute = config().absolute
    hackatime.system.windows = true
    config().absolute = function()
      return true
    end
    local ok, problem = pcall(function()
      setenv("PATH", '"' .. folder .. '";;')
      expect(cli().find().path, folder .. "/hackatime-cli.exe")
      setenv("PATH", "")
      config().options = { cli = "hackatime", cli_path = folder .. "/other" }
      expect(cli().find(), nil)
      config().options = { cli = "hackatime", cli_path = folder .. "/hackatime-cli.exe" }
      expect(cli().find().path, folder .. "/hackatime-cli.exe")
    end)
    hackatime.system.windows = WINDOWS
    config().absolute = absolute
    assert(ok, problem)
  end,

  ["looking again through 40 folders takes under 2 ms"] = function()
    local folders = {}
    for i = 1, 40 do
      folders[i] = scratch()
    end
    setenv("PATH", table.concat(folders, ":"))
    cli().find()
    local best = math.huge
    for _ = 1, 50 do
      local started = hackatime.system.ticks()
      cli().find()
      best = math.min(best, hackatime.system.ticks() - started)
    end
    assert(best < 0.002, best)
  end,
})
