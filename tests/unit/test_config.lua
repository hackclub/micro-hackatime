local gos = import("os")
local gtime = import("time")
local microconfig = import("micro/config")

local text = "[settings]\n; note\napi_url = https://x.test/a?b=c\ndebug=TRUE\n[other]\ndebug = false\n"

local function config()
  return hackatime.config
end

local function cfg(contents)
  put(config().file(), contents)
end

local function env(name)
  return gos.Getenv(name)
end

local function fake_home()
  local home, xdg = scratch(), scratch()
  setenv("WAKATIME_HOME", "")
  setenv("HOME", home)
  setenv("USERPROFILE", home)
  setenv("XDG_CONFIG_HOME", xdg)
  return home, xdg
end

local function check_values()
  expect(config().get("api_url"), "https://x.test/a?b=c")
  expect(config().flag("debug", false), true)
  expect(config().flag("status_bar_enabled", true), true)
  expect(config().has_key(), false)
end

local function settle(values)
  for name in pairs({ cli = true, cli_path = true, ai_transcripts = true, check_updates = true }) do
    local value = values[name]
    if value == nil then
      value = ({ cli = "hackatime", cli_path = "", ai_transcripts = true, check_updates = true })[name]
    end
    config().load()
    microconfig.SetGlobalOptionNative("hackatime." .. name, value)
  end
  config().load()
end

suite("config", {
  ["reads settings"] = function()
    cfg(text)
    check_values()
  end,

  ["reads Windows line endings and a byte-order mark"] = function()
    cfg("\239\187\191" .. text:gsub("\n", "\r\n"))
    check_values()
  end,

  ["trims, skips comments and matches any letter case"] = function()
    cfg("  [Settings]  \n\n  # api_url = no\n ; debug = true\n  API_URL =  https://y.test  \nDebug = False\nproxy =\n")
    expect(config().get("api_url"), "https://y.test")
    expect(config().get("Api_Url"), "https://y.test")
    expect(config().flag("debug", true), false)
    expect(config().get("proxy"), nil)
  end,

  ["keeps accented letters at the ends of a value"] = function()
    cfg("[settings]\n  a = voilà  \nb = Å\n")
    expect(config().get("a"), "voilà")
    expect(config().get("b"), "Å")
  end,

  ["ignores keys outside settings"] = function()
    cfg("api_key = a\n[other]\napi_key = b\n")
    expect(config().get("api_key"), nil)
    expect(config().has_key(), false)
  end,

  ["uses the default for a flag it cannot read"] = function()
    cfg("[settings]\ndebug = maybe\n")
    expect(config().flag("debug", true), true)
    expect(config().flag("debug", false), false)
  end,

  ["missing file gives nothing and is not created"] = function()
    expect(config().get("api_url"), nil)
    expect(config().has_key(), false)
    local info = gos.Stat(config().file())
    expect(info, nil)
  end,

  ["notices a rewritten or removed file"] = function()
    cfg("[settings]\napi_url = one\n")
    expect(config().get("api_url"), "one")
    cfg("[settings]\napi_url = three\n")
    expect(config().get("api_url"), "three")
    gos.Remove(config().file())
    expect(config().get("api_url"), nil)
  end,

  ["re-reads only when the modified time or size changes"] = function()
    local function write(value, seconds, nanoseconds)
      cfg("[settings]\napi_url = " .. value .. "\n")
      local time = gtime.Unix(seconds, nanoseconds)
      gos.Chtimes(config().file(), time, time)
    end
    write("aaa", 1700000000, 0)
    expect(config().get("api_url"), "aaa")
    write("bbb", 1700000000, 0)
    expect(config().get("api_url"), "aaa")
    write("ccc", 1700000000, 500000000)
    expect(config().get("api_url"), "ccc")
    write("dddd", 1700000000, 500000000)
    expect(config().get("api_url"), "dddd")
  end,

  ["strips surrounding quotes"] = function()
    cfg([==[
[settings]
a = "https://x.test/a"
b = 'two words'
c = ""'mixed'
d = it's "here" now
e = ""
debug = "true"
]==])
    expect(config().get("a"), "https://x.test/a")
    expect(config().get("b"), "two words")
    expect(config().get("c"), "mixed")
    expect(config().get("d"), [[it's "here" now]])
    expect(config().get("e"), nil)
    expect(config().flag("debug", false), true)
  end,

  ["cuts a value at # or ; like the uploader"] = function()
    cfg([==[
[settings]
a = plain # note
b = plain ; note
c = https://x.test/a#part
d = https://x.test/a?b=1;c=2
e = "quoted # inside"
f = # only a note
debug = true # note
]==])
    expect(config().get("a"), "plain")
    expect(config().get("b"), "plain")
    expect(config().get("c"), "https://x.test/a")
    expect(config().get("d"), "https://x.test/a?b=1")
    expect(config().get("e"), "quoted")
    expect(config().get("f"), nil)
    expect(config().flag("debug", false), true)
  end,

  ["keeps # and ; in backtick and triple-quoted values"] = function()
    cfg([==[
[settings]
a = `http://u:p#w@h:1`
b = """http://u:p#w@h:1"""
c = `plain`
d = `x;y` # note
e = `"quoted#"`
]==])
    expect(config().get("a"), "http://u:p#w@h:1")
    expect(config().get("b"), "http://u:p#w@h:1")
    expect(config().get("c"), "plain")
    expect(config().get("d"), "x;y")
    expect(config().get("e"), "quoted#")
  end,

  ["reads an unclosed backtick or triple quote as nothing"] = function()
    cfg([==[
[settings]
a = `http://u:p#w@h:1
b = """half
c = after
]==])
    expect(config().get("a"), nil)
    expect(config().get("b"), nil)
    expect(config().get("c"), "after")
  end,

  ["has_key accepts a key, a vault command or the environment"] = function()
    cfg("[settings]\napi_key = abc\n")
    expect(config().has_key(), true)
    cfg("[settings]\napi_key_vault_cmd = pass show x\n")
    expect(config().has_key(), true)
    cfg("[settings]\napi_key =\n")
    expect(config().has_key(), false)
    setenv("WAKATIME_API_KEY", "abc")
    expect(config().has_key(), true)
  end,

  ["has_key accepts the apikey spelling"] = function()
    cfg("[settings]\napikey = abc\n")
    expect(config().has_key(), true)
  end,

  ["home and resources follow WAKATIME_HOME"] = function()
    local folder = env("WAKATIME_HOME")
    expect(config().home(), folder)
    expect(config().resources(), folder .. "/.wakatime")
    local home = fake_home()
    expect(config().home(), home)
    expect(config().resources(), home .. "/.wakatime")
  end,

  ["expands a leading ~ in WAKATIME_HOME"] = function()
    local home = fake_home()
    for value, expected in pairs({
      ["~"] = home,
      ["~/waka"] = home .. "/waka",
      ["~\\waka/"] = home .. "\\waka",
    }) do
      setenv("WAKATIME_HOME", value)
      expect(config().home(), expected)
      expect(config().resources(), expected .. "/.wakatime")
      expect(config().file(), expected .. "/.wakatime.cfg")
    end
  end,

  ["treats ~name in WAKATIME_HOME as unset, like the uploader"] = function()
    local home, xdg = fake_home()
    put(xdg .. "/wakatime/wakatime.cfg", "")
    setenv("WAKATIME_HOME", "~someone/waka")
    expect(config().home(), home)
    expect(config().file(), xdg .. "/wakatime/wakatime.cfg")
  end,

  ["file is in WAKATIME_HOME even if it does not exist"] = function()
    local folder = env("WAKATIME_HOME")
    local home = fake_home()
    put(home .. "/.wakatime.cfg", "")
    setenv("WAKATIME_HOME", folder)
    expect(config().file(), folder .. "/.wakatime.cfg")
  end,

  ["file prefers an existing one in the home folder"] = function()
    local home, xdg = fake_home()
    put(home .. "/.wakatime.cfg", "")
    put(xdg .. "/wakatime/wakatime.cfg", "")
    expect(config().file(), home .. "/.wakatime.cfg")
  end,

  ["file falls back to XDG_CONFIG_HOME"] = function()
    local _, xdg = fake_home()
    put(xdg .. "/wakatime/wakatime.cfg", "[settings]\napi_url = xdg\n")
    expect(config().file(), xdg .. "/wakatime/wakatime.cfg")
    expect(config().get("api_url"), "xdg")
  end,

  ["file looks in .config when XDG_CONFIG_HOME is unset or relative"] = function()
    local home = fake_home()
    local path = home .. "/.config/wakatime/wakatime.cfg"
    put(path, "")
    setenv("XDG_CONFIG_HOME", "")
    expect(config().file(), path)
    setenv("XDG_CONFIG_HOME", "relative")
    expect(config().file(), path)
  end,

  ["file is in the home folder when there is none"] = function()
    local home = fake_home()
    expect(config().file(), home .. "/.wakatime.cfg")
  end,

  ["internal_file is in .wakatime, but not when WAKATIME_HOME is set"] = function()
    expect(config().internal_file(), env("WAKATIME_HOME") .. "/wakatime-internal.cfg")
    local home = fake_home()
    expect(config().internal_file(), home .. "/.wakatime/wakatime-internal.cfg")
    setenv("WAKATIME_HOME", "~/Zoë's files")
    expect(config().internal_file(), home .. "/Zoë's files/wakatime-internal.cfg")
  end,

  ["WAKATIME_HOME with ~ uses HOME before USERPROFILE, like the uploader"] = function()
    local home = scratch()
    setenv("HOME", home)
    setenv("USERPROFILE", scratch())
    setenv("WAKATIME_HOME", "~/files")
    expect(config().internal_file(), home .. "/files/wakatime-internal.cfg")
    expect(config().file(), home .. "/files/.wakatime.cfg")
  end,

  ["internal finds what the uploader finds"] = function()
    for text, expected in pairs({
      ["[internal]\ndate = 1"] = "1",
      ["[internal]\ndate: 2026-01-02T03:04:05Z\n"] = "2026-01-02T03:04:05Z",
      ["\239\187\191; note\r\n[other]\r\ndate = 1\r\n[internal] ; note\r\nx=2\r\nDATE=2\r\ndate=3 ; note\r\n"] = "3",
      ["[internal]\n  date = 1\n"] = "1",
      ["[internal]\nx = 1\n\n  date = 2\n"] = "2",
      ["[internal]\nx = 1\n  ; note\ndate = 2\n"] = "2",
      ["[internal]\nno value\n= 1\ndate = 2\n"] = "2",
      ["[internal]\nx = 1 \\\n[other]\ndate = 2\n"] = "2",
      ["[internal]\nx = \"\"\"1\n  date = 2\n[other]\n\"\"\"\ndate = 3\n"] = "3",
      ["[internal]\nx = `1\n[other]\n` ; note\ndate = 3\n"] = "3",
      ["[internal]\nx = `[other]`\ndate = '3'\n"] = "3",
      ["[internal]\ndate = `3`\n"] = "3",
      ["[internal]\ndate = 1\n[internal]\ndate = 2\n"] = "2",
      ["[Internal]\ndate =\n[internal]\ndate = 2\n"] = "2",
    }) do
      put(config().internal_file(), text)
      local found, unreadable = config().internal("date")
      expect({ found, unreadable }, { expected, false }, text)
    end
  end,

  ["internal finds nothing the uploader would not find"] = function()
    for _, text in ipairs({
      "date = 1\n",
      "[settings]\ndate = 1\n",
      "[internal]\n",
      "[internal]\ndate\n",
      "[internal]\ndate =\n",
      "[internal]\ndate = ; 1\n",
      "[internal]\ndate = \"\"\n",
      "[internal]\ndate = \"\n",
      "[internal]\ndate = ``\n",
      "[internal]\ndate = \194\160\n",
      "[internal]\ndate = %(x)s\n",
      "[internal]\nx =\ndate = 1%(x)s\n",
      "[internal]\nx = \194\160`1\ndate = 1\n`\n",
      "[internal]\nx = \194\160\"\"\"1\ndate = 1\n\"\"\"\n",
      "[internal]\n; date = 1\n",
      "[ internal ]\ndate = 1\n",
      "[internal] ; see [1]\ndate = 1\n",
      "[internal]\nx = 1\n  date = 1\n",
      "[internal]\nx =\n\tdate = 1\n",
      "[internal]\nx = 1\n \n  date = 1\n",
      "[internal]\nx = 1\n  ; note\n  date = 1\n",
      "[internal]\nx = 1 \\\ndate = 1\n",
      "[internal]\r\nx = 1 \\ \r\ndate = 1\r\n",
      "[internal]\nx = 1 ; note \\\ndate = 1\n",
      "[internal]\nx = 1 \\\ny \\\ndate = 1\n",
      "[internal]\nx = 1 \\\194\160\ndate = 1\n",
      "[internal]\nx = \"\"\"1\ndate = 1\n\"\"\"\n",
      "[internal]\nx = `1\ndate = 1\n`\n",
      "[internal]\nx = `1\n` \\\ndate = 1\n`\n",
      "[internal]\n[other] ; note\ndate = 1\n",
      "[internal]\n[other] x\ndate = 1\n",
      "[internal]\n\194\160[other]\ndate = 1\n",
      "[internal]\n[other\ndate = 1\n",
      "[other]\n\"x\" = 1 \\\n[internal]\ndate = 1\n",
      "[internal]\n\"date\" = 1\n",
      "[internal]\ndate = 1\ndate =\n",
      "[Internal]\ndate = 1\n[internal]\ndate =\n",
      "[INTERNAL]\nx = 1\n[internal]\nDATE = 1\n",
      "[INTERNAL]\r\n\\\r\nx = 1 \\ \r\n[other\r\ndate = 1\r\n",
      "[Internal]\ndate = 1\n",
      "[internal]\nDATE = 1\n",
      "[Internal]\ndate = 1\n[internal]\nx = 1\n",
      "\255\254[\0i\0n\0t\0",
    }) do
      put(config().internal_file(), text)
      local found, unreadable = config().internal("date")
      expect({ found, unreadable }, { nil, false }, text)
    end
  end,

  ["internal tells a missing file from one it cannot read"] = function()
    local found, unreadable = config().internal("date")
    expect({ found, unreadable }, { nil, false })
    put(config().internal_file(), "")
    found, unreadable = config().internal("date")
    expect({ found, unreadable }, { nil, false })
    gos.Remove(config().internal_file())
    gos.Mkdir(config().internal_file(), 448)
    found, unreadable = config().internal("date")
    expect({ found, unreadable }, { nil, true })
  end,

  ["options start with the defaults"] = function()
    expect(config().options, { cli = "hackatime", ai_transcripts = true, check_updates = true })
  end,

  ["load takes the options from Micro's settings"] = function()
    settle({ cli = "wakatime", cli_path = "/bin/x y", ai_transcripts = false, check_updates = false })
    expect(config().options, { cli = "wakatime", cli_path = "/bin/x y", ai_transcripts = false, check_updates = false })
    settle({})
    expect(config().options, { cli = "hackatime", ai_transcripts = true, check_updates = true })
  end,

  ["load does not trust a setting of the wrong kind"] = function()
    settle({ cli = "other", cli_path = 3, check_updates = "no" })
    expect(config().options, { cli = "hackatime", ai_transcripts = true, check_updates = true })
    settle({})
  end,

  ["a mistake never loses the choice to turn AI logs off"] = function()
    for _, value in ipairs({ "false", "no", 0 }) do
      settle({ ai_transcripts = value })
      expect(config().options.ai_transcripts, false, tostring(value))
    end
    settle({})
    expect(config().options.ai_transcripts, true)
  end,
})
