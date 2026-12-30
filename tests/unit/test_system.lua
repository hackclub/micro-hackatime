local gos = import("os")
local gtime = import("time")
local ioutil = import("io/ioutil")
local config = import("micro/config")
local util = import("micro/util")

local function system()
  return hackatime.system
end

local function contents(path)
  local data = ioutil.ReadFile(path)
  return data and util.String(data)
end

suite("system", {
  ["now is the real time with fractions"] = function()
    local before = gtime.Now():Unix()
    local now = system().now()
    assert(now >= before and now < before + 3, "not the current time: " .. tostring(now))
    local fraction = false
    for _ = 1, 5 do
      fraction = fraction or system().now() % 1 ~= 0
      gtime.Sleep(1000000)
    end
    assert(fraction, "no fractions of a second")
  end,

  ["ticks go forward in seconds"] = function()
    local first = system().ticks()
    gtime.Sleep(20000000)
    local passed = system().ticks() - first
    assert(passed >= 0.019 and passed < 2, "passed " .. tostring(passed))
  end,

  ["unique never repeats and is safe in a file name"] = function()
    local seen = {}
    for _ = 1, 2000 do
      local name = system().unique()
      assert(not seen[name], "repeated " .. name)
      assert(name:match("^[0-9a-z%-]+$"), "unsafe " .. name)
      seen[name] = true
    end
  end,

  ["after calls the function later"] = function()
    local called = false
    system().after(0.05, function()
      called = true
    end)
    expect(called, false, "at once")
    return 0.3, function()
      expect(called, true, "later")
    end
  end,

  ["an error in a timer does not close Micro"] = function()
    system().last_error = nil
    system().after(0.01, function()
      error("boom in a timer")
    end)
    return 0.2, function()
      assert(system().last_error:find("boom in a timer", 1, true), system().last_error)
    end
  end,

  ["guard passes arguments and results through"] = function()
    local add = system().guard(function(a, b)
      return a + b, a
    end)
    local sum, first = add(2, 3)
    expect({ sum, first }, { 5, 2 })
  end,

  ["guard keeps an error and returns nothing"] = function()
    system().last_error = nil
    local result = system().guard(function()
      error("boom")
    end)()
    expect(result, nil)
    assert(system().last_error:find("boom", 1, true), system().last_error)
    system().guard(function()
      error({})
    end)()
    assert(system().last_error:find("table", 1, true), system().last_error)
    system().guard(function()
      local nothing
      return nothing.field
    end)()
    assert(system().last_error:find("field", 1, true), system().last_error)
  end,

  ["env gives nil for an empty or missing variable"] = function()
    setenv("WAKATIME_API_KEY", "abc")
    expect(system().env("WAKATIME_API_KEY"), "abc")
    setenv("WAKATIME_API_KEY", "")
    expect(system().env("WAKATIME_API_KEY"), nil)
    expect(system().env("HACKATIME_NO_SUCH_VARIABLE"), nil)
  end,

  ["home and cwd"] = function()
    expect(system().home(), gos.Getenv(system().windows and "USERPROFILE" or "HOME"))
    local folder = gos.Getwd()
    expect(system().cwd(), folder)
  end,

  ["platform"] = function()
    local os, arch = system().platform()
    assert(os == "linux" or os == "darwin" or os == "windows", os)
    assert(arch == "amd64" or arch == "arm64", arch)
    expect(system().windows, os == "windows")
  end,

  ["write then read keeps every byte"] = function()
    local bytes = {}
    for i = 0, 255 do
      bytes[#bytes + 1] = string.char(i)
    end
    local text = table.concat(bytes) .. "\r\n"
    local path = scratch() .. "/a b 'é $x"
    expect(system().write(path, text), true)
    expect(system().read(path), text)
    expect(system().write(path, ""), true)
    expect(system().read(path), "")
  end,

  ["write is private, replaces the old file and leaves nothing else"] = function()
    local folder = scratch()
    put(folder .. "/file", "old")
    gos.Chmod(folder .. "/file", 420)
    expect(system().write(folder .. "/file", "new"), true)
    expect(contents(folder .. "/file"), "new")
    if not system().windows then
      expect(gos.Stat(folder .. "/file"):Mode() % 512, 384)
    end
    expect(system().list(folder), { "file" })
  end,

  ["write leaves no half-written file when it fails"] = function()
    local folder = scratch()
    gos.MkdirAll(folder .. "/taken/inside", 448)
    expect(system().write(folder .. "/taken", "text"), false)
    expect(system().list(folder), { "taken" })
    expect(system().write(folder .. "/no/such/file", "text"), false)
    expect(system().list(folder), { "taken" })
  end,

  ["read tells a missing file from one it cannot read"] = function()
    local folder = scratch()
    local text, missing = system().read(folder .. "/none")
    expect({ text, missing }, { nil, true })
    text, missing = system().read(folder)
    expect({ text, missing }, { nil, false })
  end,

  ["read does not wait on a pipe"] = unix_only(function()
    local folder = scratch()
    local pipe = folder .. "/pipe"
    local shell = import("micro/shell")
    shell.ExecCommand("mkfifo", pipe)
    expect(system().stat(pipe) ~= nil, true)
    local text, missing = system().read(pipe)
    expect({ text, missing }, { nil, false })
  end),

  ["stat"] = function()
    local folder = scratch()
    put(folder .. "/file", "12345")
    gos.Chtimes(folder .. "/file", gtime.Unix(1700000000, 500000000), gtime.Unix(1700000000, 500000000))
    expect(system().stat(folder .. "/file"), { size = 5, modified = 1700000000.5, folder = false })
    expect(system().stat(folder).folder, true)
    local info, missing = system().stat(folder .. "/none")
    expect({ info, missing }, { nil, true })
  end,

  ["list gives the names in order"] = function()
    local folder = scratch()
    expect(system().list(folder), {})
    put(folder .. "/b", "")
    put(folder .. "/a", "")
    gos.Mkdir(folder .. "/c", 448)
    expect(system().list(folder), { "a", "b", "c" })
    expect(system().list(folder .. "/none"), {})
    expect(system().list(folder .. "/a"), {})
  end,

  ["make_folder makes the folders above too"] = function()
    local folder = scratch() .. "/one/two"
    expect(system().make_folder(folder), true)
    expect(system().make_folder(folder), true)
    expect(system().stat(folder).folder, true)
    put(folder .. "/file", "")
    expect(system().make_folder(folder .. "/file"), false)
  end,

  ["rename and remove say whether they worked"] = function()
    local folder = scratch()
    put(folder .. "/a", "1")
    expect(system().rename(folder .. "/a", folder .. "/b"), true)
    expect(system().rename(folder .. "/a", folder .. "/c"), false)
    expect(system().list(folder), { "b" })
    expect(system().remove(folder .. "/b"), true)
    expect(system().remove(folder .. "/b"), false)
    expect(system().list(folder), {})
  end,

  ["option registers its default and returns what was set"] = function()
    expect(system().option("sample_option", "first"), "first")
    expect(config.GetGlobalOption("hackatime.sample_option"), "first")
    config.SetGlobalOptionNative("hackatime.sample_option", "second")
    expect(system().option("sample_option", "first"), "second")
  end,

  ["list does not fail when files come and go"] = function()
    local folder = scratch()
    for i = 1, 40 do
      put(folder .. "/stays-" .. i, "")
    end
    local script = 'i=0; while [ $i -lt 3000 ]; do : > "$1/x$i"; rm "$1/x$i"; i=$((i+1)); done'
    local finished = false
    system().run("/bin/sh", { "-c", 'rm() { command rm "$@"; }; ' .. script, "sh", folder }, function()
      finished = true
    end)
    local function look()
      for _ = 1, 20 do
        local stays = 0
        for _, name in ipairs(system().list(folder)) do
          if name:find("stays", 1, true) then
            stays = stays + 1
          end
        end
        expect(stays, 40)
      end
      return finished
    end
    return eventually(look, nil, 60)
  end,

  ["touch gives a file the present time"] = function()
    local path = scratch() .. "/file"
    put(path, "")
    gos.Chtimes(path, gtime.Unix(1700000000, 0), gtime.Unix(1700000000, 0))
    expect(system().touch(path), true)
    assert(math.abs(system().stat(path).modified - system().now()) < 5)
    expect(system().touch(path .. "x"), false)
  end,

  ["runnable needs a file with the right to run"] = unix_only(function()
    local folder = scratch()
    put(folder .. "/file", "")
    expect(system().runnable(folder .. "/file"), false)
    gos.Chmod(folder .. "/file", 448)
    expect(system().runnable(folder .. "/file"), true)
    expect(system().runnable(folder), false)
    expect(system().runnable(folder .. "/none"), false)
  end),

  ["run gives the exit code and what was printed"] = function()
    local got = {}
    for _, code in ipairs({ 0, 1, 103, 251 }) do
      local script = "import sys; sys.stdout.buffer.write((' '.join(sys.argv[1:]) + chr(10)).encode()); sys.stdout.flush()"
        .. "; sys.stderr.buffer.write(b'oops' + bytes([10])); sys.stderr.flush(); sys.exit(int(sys.argv[1]))"
      system().run(PYTHON, { "-I", "-c", script, tostring(code), "é 'x' $y" }, function(...)
        got[code] = { ... }
      end)
    end
    return eventually(function()
      return got[0] and got[1] and got[103] and got[251]
    end, function()
      for code, answer in pairs(got) do
        expect(answer, { code, code .. " é 'x' $y\noops\n" })
      end
    end)
  end,

  ["run gives no exit code for a program that never started"] = function()
    local answer
    system().run(scratch() .. "/none", {}, function(code, output)
      answer = { code = code, output = output }
    end)
    return eventually(function()
      return answer
    end, function()
      expect(answer, { output = "" })
    end)
  end,

  ["run can be stopped, and stopping twice or too late is harmless"] = function()
    local code
    local started = system().ticks()
    local stop = system().run(PYTHON, { "-I", "-c", "import time; time.sleep(40)" }, function(result)
      code = result
    end)
    stop()
    return 0.1, function()
      stop()
      stop()
      return eventually(function()
        return code
      end, function()
        expect(code, WINDOWS and 1 or -1)
        assert(system().ticks() - started < 20)
        stop()
        system().run(scratch() .. "/none", {}, function() end)()
      end)
    end
  end,

  ["an error in the function that gets the result does not close Micro"] = function()
    system().last_error = nil
    system().run(PYTHON, { "-I", "-c", "" }, function()
      error("boom in a job")
    end)
    return eventually(function()
      return system().last_error
    end, function()
      assert(system().last_error:find("boom in a job", 1, true), system().last_error)
    end)
  end,

  ["detach starts a program in its own session, with extra variables"] = unix_only(function()
    local folder = scratch()
    setenv("HACKATIME_OLD", "old")
    setenv("HACKATIME_KEPT", "kept é")
    local script = 'read x; echo "[$x] $HACKATIME_OLD $HACKATIME_KEPT $HACKATIME_NEW $("$2" -I -c "import os; print(os.getsid(0))") $$" > "$1/part"; mv "$1/part" "$1/out"'
    local values = { HACKATIME_OLD = "new", HACKATIME_NEW = "a=b 🎉" }
    expect(system().detach("/bin/sh", { "-c", script, "sh", folder, PYTHON }, values), true)
    expect(gos.Getenv("HACKATIME_OLD"), "old")
    return eventually(function()
      return contents(folder .. "/out")
    end, function()
      local text, session, process = contents(folder .. "/out"):match("^(.*) (%d+) (%d+)\n$")
      expect(text, "[] new kept é a=b 🎉")
      expect(session, process)
    end)
  end),

  ["detach without extra variables keeps the present ones"] = function()
    local folder = scratch()
    setenv("HACKATIME_KEPT", "kept")
    local script = "import os, sys; out = sys.argv[1] + '/out'; open(out + '.part', 'wb').write(os.environ['HACKATIME_KEPT'].encode())"
      .. "; os.replace(out + '.part', out)"
    expect(system().detach(PYTHON, { "-I", "-c", script, folder }), true)
    return eventually(function()
      return contents(folder .. "/out")
    end, function()
      expect(contents(folder .. "/out"), "kept")
    end)
  end,

  ["detach says when a program cannot start"] = function()
    expect(system().detach(scratch() .. "/none", {}), false)
  end,

  ["environment replaces a variable whatever its case on Windows"] = function()
    setenv("HACKATIME_OLD", "old")
    local function count(list, wanted)
      local found = 0
      for _, entry in ipairs(list) do
        if entry == wanted then
          found = found + 1
        end
      end
      return found
    end
    system().windows = false
    local list = system().environment({ hackatime_old = "new" })
    expect({ count(list, "HACKATIME_OLD=old"), count(list, "hackatime_old=new") }, { 1, 1 })
    system().windows = true
    local ok, problem = pcall(function()
      list = system().environment({ hackatime_old = "new" })
    end)
    system().windows = WINDOWS
    assert(ok, problem)
    expect({ count(list, "HACKATIME_OLD=old"), count(list, "hackatime_old=new") }, { 0, 1 })
  end,

  ["setenv"] = function()
    system().setenv("HACKATIME_OLD", "a b")
    expect(system().env("HACKATIME_OLD"), "a b")
  end,
})
