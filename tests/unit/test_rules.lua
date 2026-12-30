local KINDS = { "move", "text", "enter", "save" }
local TYPED = { chars = 1, breaks = 0 }
local DELETED = { chars = 0, breaks = 0 }
local LARGE = { chars = 51, breaks = 0 }

local function new()
  return hackatime.rules.new()
end

local function snap(over)
  local s = {
    entity = "a.lua",
    lineno = 3,
    cursorpos = 7,
    lines = 10,
    is_unsaved = false,
    language = "lua",
    alternate_project = "proj",
  }
  for name, value in pairs(over or {}) do
    s[name] = value
  end
  return s
end

local function beater(r)
  return function(kind, t, over)
    local s = snap(over)
    r:input(t)
    if not r:note(kind, t, s.entity, s.lines) then
      error("expected a person to be there", 2)
    end
    return r:decide(t, s, kind == "save")
  end
end

local function made(beat)
  if not beat then
    error("expected a heartbeat, got none", 2)
  end
  return beat
end

local function none(beat)
  expect(beat, nil, "expected no heartbeat")
end

local function opened(r, t, file, lines)
  r:note("enter", t, file, lines)
end

local function typed(r, t, file, lines, change)
  r:input(t)
  r:change(t, file, change or TYPED)
  r:note("text", t, file, lines)
end

local function burst(r, t, keys, gap, before, after)
  for i = 1, keys do
    typed(r, t + i * gap, "a.lua", i == keys and after or before)
  end
  return t + keys * gap
end

local function decide(r, t, file, is_save)
  return r:decide(t, { entity = file, lineno = 1, cursorpos = 1, lines = 10 }, is_save)
end

local function sent(r, t, file, is_save)
  local beat = decide(r, t, file, is_save)
  if not beat then
    error("expected a heartbeat, got none", 2)
  end
  return beat.human_line_changes
end

local function counted(r, t, file)
  local beat = made(decide(r, t, file))
  return { beat.line_additions, beat.line_deletions }
end

suite("rules", {
  ["the first event makes a heartbeat"] = function()
    made(beater(new())("move", 100))
  end,

  ["the same file waits more than 120 s"] = function()
    local beat = beater(new())
    made(beat("move", 100))
    none(beat("move", 100.5))
    none(beat("text", 220))
    made(beat("move", 220.1))
  end,

  ["only a heartbeat restarts the 120 s, not every look"] = function()
    local beat = beater(new())
    made(beat("move", 100))
    for t = 101, 220 do
      none(beat("text", t))
    end
    made(beat("text", 221))
    none(beat("text", 341))
    made(beat("text", 341.5))
  end,

  ["a different file makes a heartbeat at once"] = function()
    local beat = beater(new())
    made(beat("move", 100))
    expect(made(beat("enter", 100.1, { entity = "b.lua" })).entity, "b.lua")
    none(beat("move", 100.2, { entity = "b.lua" }))
    expect(made(beat("enter", 100.3)).entity, "a.lua")
  end,

  ["a heartbeat carries every field and no category or AI lines"] = function()
    local r = new()
    r:input(100.25)
    local beat = made(r:decide(100.25, snap({ is_unsaved = true }), false))
    local expected = snap({ is_unsaved = true })
    expected.time = 100.25
    expected.is_write = false
    expected.human_line_changes = 0
    expected.line_additions = 0
    expected.line_deletions = 0
    expect(beat, expected)
  end,

  ["the snapshot is left alone"] = function()
    local s = snap()
    local beat = made(new():decide(100, s, true))
    expect(beat == s, false)
    expect(s, snap())
  end,

  ["is_write is false when is_save is left out"] = function()
    expect(made(new():decide(100, snap())).is_write, false)
  end,

  ["a save makes a heartbeat at any time"] = function()
    local beat = beater(new())
    expect(made(beat("move", 100)).is_write, false)
    expect(made(beat("save", 100.1)).is_write, true)
  end,

  ["a save restarts the 120 s"] = function()
    local beat = beater(new())
    made(beat("move", 100))
    made(beat("save", 200))
    none(beat("move", 320))
    made(beat("move", 320.1))
  end,

  ["repeated saves in place are dropped, and each try counts"] = function()
    local beat = beater(new())
    made(beat("save", 1000))
    none(beat("save", 1599))
    none(beat("save", 2198))
    made(beat("save", 2798))
  end,

  ["a save in place 600 s later makes a heartbeat"] = function()
    local beat = beater(new())
    made(beat("save", 1000))
    made(beat("save", 1600))
  end,

  ["a save after the cursor moved makes a heartbeat"] = function()
    local beat = beater(new())
    made(beat("save", 1000))
    made(beat("save", 1001, { cursorpos = 8 }))
    made(beat("save", 1002, { cursorpos = 8, lineno = 4 }))
    none(beat("save", 1003, { cursorpos = 8, lineno = 4 }))
  end,

  ["only the latest save position counts"] = function()
    local beat = beater(new())
    made(beat("save", 1000))
    made(beat("save", 1001, { lineno = 4 }))
    made(beat("save", 1002))
  end,

  ["other events do not touch the save position"] = function()
    local beat = beater(new())
    made(beat("save", 1000))
    made(beat("move", 1200, { lineno = 9 }))
    none(beat("save", 1201))
  end,

  ["each file has its own save position"] = function()
    local beat = beater(new())
    made(beat("save", 1000))
    made(beat("save", 1001, { entity = "b.lua" }))
    none(beat("save", 1002))
    none(beat("save", 1003, { entity = "b.lua" }))
  end,

  ["a dropped save restarts the 120 s"] = function()
    local beat = beater(new())
    made(beat("save", 1000))
    none(beat("save", 1100))
    none(beat("move", 1200))
    none(beat("move", 1220))
    made(beat("move", 1220.1))
  end,

  ["a dropped save sets the last file"] = function()
    local beat = beater(new())
    made(beat("save", 1000))
    made(beat("enter", 1001, { entity = "b.lua" }))
    none(beat("save", 1002))
    none(beat("move", 1003))
    made(beat("enter", 1004, { entity = "b.lua" }))
  end,

  ["moves and edits need a person within 2 s"] = function()
    for _, kind in ipairs({ "move", "text" }) do
      local r = new()
      r:input(100)
      expect(r:note(kind, 100, "a.lua", 10), true)
      expect(r:note(kind, 102.1, "a.lua", 10), false)
      expect(r:note(kind, 102.0, "a.lua", 10), true)
    end
  end,

  ["everything else needs a person within 120 s"] = function()
    for _, kind in ipairs({ "enter", "save" }) do
      local r = new()
      r:input(100)
      expect(r:note(kind, 220.0, "a.lua", 10), true)
      expect(r:note(kind, 220.1, "a.lua", 10), false)
    end
  end,

  ["nobody is there before the first input"] = function()
    local r = new()
    for _, kind in ipairs(KINDS) do
      expect(r:note(kind, 100, "a.lua", 10), false, kind)
    end
  end,

  ["an event is not a person"] = function()
    local r = new()
    r:input(100)
    expect(r:note("move", 101.5, "a.lua", 10), true)
    expect(r:note("move", 103, "a.lua", 10), false)
  end,

  ["recording goes on after the clock goes back an hour"] = function()
    local beat = beater(new())
    made(beat("move", 10000))
    made(beat("move", 6400))
    none(beat("move", 6500))
    made(beat("move", 6520.1))
  end,

  ["input from before the clock went back has expired"] = function()
    local r = new()
    r:input(10000)
    for _, kind in ipairs(KINDS) do
      expect(r:note(kind, 9999.9, "a.lua", 10), false, kind)
    end
    r:input(6400)
    expect(r:note("move", 6400, "a.lua", 10), true)
  end,

  ["a save from before the clock went back has expired"] = function()
    local beat = beater(new())
    made(beat("save", 10000))
    made(beat("save", 6400))
    none(beat("save", 6401))
  end,

  ["typed lines are sent once"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    typed(r, 101, "a.lua", 13)
    expect(sent(r, 101, "a.lua"), 3)
    typed(r, 222, "a.lua", 13)
    expect(sent(r, 222, "a.lua"), 0)
  end,

  ["lines added and deleted are sent once"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    r:edited("a.lua", 4, 2, 0)
    typed(r, 101, "a.lua", 8, DELETED)
    r:edited("a.lua", 4, 0, 3)
    typed(r, 102, "a.lua", 11)
    expect(counted(r, 102, "a.lua"), { 3, 2 })
    expect(counted(r, 223, "a.lua"), { 0, 0 })
  end,

  ["a large paste is counted in full"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    r:input(101)
    r:edited("a.lua", 4, 0, 300)
    r:change(101, "a.lua", LARGE)
    r:note("text", 101, "a.lua", 310)
    expect(counted(r, 101, "a.lua"), { 300, 0 })
  end,

  ["lines changed while nobody is there are not counted"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    r:edited("a.lua", 4, 1, 3)
    r:note("text", 101, "a.lua", 12)
    r:edited("a.lua", 4, 1, 1)
    typed(r, 102, "a.lua", 12)
    expect(counted(r, 102, "a.lua"), { 1, 1 })
  end,

  ["lines of each file are counted apart"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    r:edited("a.lua", 4, 0, 2)
    typed(r, 101, "a.lua", 12)
    opened(r, 102, "b.lua", 10)
    r:edited("b.lua", 4, 1, 0)
    typed(r, 103, "b.lua", 9, DELETED)
    expect(counted(r, 103, "b.lua"), { 0, 1 })
    expect(counted(r, 104, "a.lua"), { 2, 0 })
  end,

  ["a file read again forgets lines nobody claimed"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    r:edited("a.lua", 4, 0, 2)
    typed(r, 101, "a.lua", 12)
    r:edited("a.lua", 0, 12, 30)
    r:rebase("a.lua", 30, 101)
    typed(r, 102, "a.lua", 30)
    expect(counted(r, 102, "a.lua"), { 2, 0 })
  end,

  ["lines add up between heartbeats"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    typed(r, 101, "a.lua", 12)
    typed(r, 102, "a.lua", 15)
    typed(r, 103, "a.lua", 14)
    expect(sent(r, 103, "a.lua"), 4)
  end,

  ["removed lines count as negative"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    typed(r, 101, "a.lua", 7, DELETED)
    expect(sent(r, 101, "a.lua"), -3)
  end,

  ["the first look at a file only stores the count"] = function()
    local r = new()
    typed(r, 100, "a.lua", 40)
    expect(sent(r, 100, "a.lua"), 0)
  end,

  ["growth over 50 lines within 60 s counts as 0"] = function()
    for _, case in ipairs({
      { lines = 60, after = 10, human = 50 },
      { lines = 61, after = 10, human = 0 },
      { lines = 61, after = 60, human = 0 },
      { lines = 61, after = 61, human = 51 },
    }) do
      local r = new()
      opened(r, 100, "a.lua", 10)
      typed(r, 100 + case.after, "a.lua", case.lines)
      expect(sent(r, 100 + case.after, "a.lua"), case.human)
    end
  end,

  ["the next line after a capped growth counts"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    typed(r, 101, "a.lua", 90)
    typed(r, 102, "a.lua", 91)
    expect(sent(r, 102, "a.lua"), 1)
  end,

  ["any look restarts the 60 s"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    opened(r, 150, "a.lua", 10)
    typed(r, 170, "a.lua", 61)
    expect(sent(r, 170, "a.lua"), 0)
  end,

  ["removing many lines is not capped"] = function()
    local r = new()
    opened(r, 100, "a.lua", 200)
    typed(r, 101, "a.lua", 100, DELETED)
    expect(sent(r, 101, "a.lua"), -100)
  end,

  ["a look from before the clock went back has expired"] = function()
    local r = new()
    opened(r, 10000, "a.lua", 10)
    typed(r, 6400, "a.lua", 61)
    expect(sent(r, 6400, "a.lua"), 51)
  end,

  ["lines without typing or a save are not sent"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    r:input(101)
    expect(r:note("text", 101, "a.lua", 15), true)
    expect(sent(r, 101, "a.lua"), 0)
    typed(r, 222, "a.lua", 16)
    expect(sent(r, 222, "a.lua"), 1)
  end,

  ["a save sends lines without typing"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    r:input(101)
    r:note("text", 101, "a.lua", 15)
    r:note("save", 102, "a.lua", 15)
    expect(sent(r, 102, "a.lua", true), 5)
  end,

  ["a save with nobody there does not count as a save"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    r:input(101)
    r:note("text", 101, "a.lua", 15)
    expect(r:note("save", 300, "a.lua", 15), false)
    r:input(301)
    r:note("move", 301, "a.lua", 15)
    expect(sent(r, 301, "a.lua"), 0)
  end,

  ["typing is only needed since the file's last heartbeat"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    typed(r, 101, "a.lua", 11)
    expect(sent(r, 101, "a.lua"), 1)
    r:input(222)
    r:note("text", 222, "a.lua", 14)
    expect(sent(r, 222, "a.lua"), 0)
  end,

  ["typing counts within 1 s of input"] = function()
    for _, case in ipairs({ { after = 1, human = 2 }, { after = 1.1, human = 0 } }) do
      local r = new()
      opened(r, 100, "a.lua", 10)
      r:input(101)
      r:change(101 + case.after, "a.lua", TYPED)
      r:note("text", 101 + case.after, "a.lua", 12)
      expect(sent(r, 101 + case.after, "a.lua"), case.human)
    end
  end,

  ["input from before the clock went back is not typing"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    r:input(10000)
    r:change(6400, "a.lua", TYPED)
    r:input(6401)
    r:note("text", 6401, "a.lua", 12)
    expect(sent(r, 6401, "a.lua"), 0)
  end,

  ["a large insert is not typing, even right after a key"] = function()
    for _, case in ipairs({
      { change = { chars = 50, breaks = 2 }, human = 2 },
      { change = { chars = 51, breaks = 0 }, human = 0 },
      { change = { chars = 3, breaks = 3 }, human = 0 },
    }) do
      local r = new()
      opened(r, 100, "a.lua", 10)
      r:input(101)
      r:change(101.1, "a.lua", case.change)
      r:note("text", 101.1, "a.lua", 12)
      expect(sent(r, 101.1, "a.lua"), case.human)
    end
  end,

  ["each file keeps its own lines"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    opened(r, 100, "b.lua", 50)
    opened(r, 100, "a.lua", 10)
    expect(sent(r, 100, "a.lua"), 0)
    typed(r, 101, "a.lua", 12)
    none(decide(r, 101, "a.lua"))
    typed(r, 102, "b.lua", 53)
    expect(sent(r, 102, "b.lua"), 3)
    r:note("enter", 103, "a.lua", 12)
    expect(sent(r, 103, "a.lua"), 2)
  end,

  ["typing in one file does not count for another"] = function()
    local r = new()
    opened(r, 100, "b.lua", 50)
    opened(r, 100, "a.lua", 10)
    typed(r, 101, "a.lua", 11)
    r:note("text", 101, "b.lua", 55)
    expect(sent(r, 101, "b.lua"), 0)
    expect(sent(r, 102, "a.lua"), 1)
  end,

  ["lines changed with nobody there are nobody's"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    typed(r, 101, "a.lua", 10)
    expect(r:note("text", 111, "a.lua", 15), false)
    typed(r, 112, "a.lua", 16)
    expect(sent(r, 112, "a.lua"), 1)
  end,

  ["a new line count can be accepted with no credit"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    r:rebase("a.lua", 40, 101)
    typed(r, 102, "a.lua", 41)
    expect(sent(r, 102, "a.lua"), 1)
  end,

  ["accepting a count keeps the lines already typed"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    typed(r, 101, "a.lua", 12)
    r:rebase("a.lua", 40, 102)
    typed(r, 103, "a.lua", 41)
    expect(sent(r, 103, "a.lua"), 3)
  end,

  ["accepting a count works for a file not seen before"] = function()
    local r = new()
    r:rebase("a.lua", 40, 101)
    typed(r, 102, "a.lua", 41)
    expect(sent(r, 102, "a.lua"), 1)
  end,

  ["growth over 50 lines within 60 s of accepting a count counts as 0"] = function()
    for _, case in ipairs({ { after = 10, human = 0 }, { after = 60, human = 0 }, { after = 61, human = 51 } }) do
      local r = new()
      opened(r, 100, "a.lua", 10)
      r:rebase("a.lua", 40, 190)
      typed(r, 190 + case.after, "a.lua", 91)
      expect(sent(r, 190 + case.after, "a.lua"), case.human)
    end
  end,

  ["letters that arrive faster than anyone types are a paste"] = function()
    for _, case in ipairs({
      { keys = 50, gap = 0.004, human = 1 },
      { keys = 51, gap = 0.004, human = 0 },
      { keys = 51, gap = 0.02, human = 0 },
      { keys = 200, gap = 0.03, human = 1 },
    }) do
      local r = new()
      opened(r, 100, "a.lua", 10)
      local last = burst(r, 101, case.keys, case.gap, 10, 11)
      expect(sent(r, last, "a.lua"), case.human, case.keys .. " keys, " .. case.gap .. " s apart")
    end
  end,

  ["a short stall does not end a paste made of letters"] = function()
    for _, case in ipairs({ { stall = 0.2, human = 0 }, { stall = 0.3, human = 3 } }) do
      local r = new()
      opened(r, 100, "a.lua", 10)
      local last = burst(r, 101, 60, 0.004, 10, 12)
      last = burst(r, last + case.stall, 20, 0.004, 12, 13)
      expect(sent(r, last, "a.lua"), case.human, "a stall of " .. case.stall .. " s")
    end
  end,

  ["a stall in the first letters does not hide a paste"] = function()
    for _, case in ipairs({ { before = 0.2, human = 0 }, { before = 0.3, human = 2 } }) do
      local r = new()
      opened(r, 100, "a.lua", 10)
      typed(r, 101, "a.lua", 10)
      typed(r, 101 + case.before / 2, "a.lua", 10)
      local last = burst(r, 101 + case.before, 60, 0.004, 10, 12)
      expect(sent(r, last, "a.lua"), case.human, "first letter " .. case.before .. " s before")
    end
  end,

  ["typing soon after a paste made of letters counts"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    local last = burst(r, 101, 500, 0.004, 10, 12)
    last = burst(r, last, 5, 0.12, 12, 12)
    expect(sent(r, last, "a.lua"), 2)
  end,

  ["line breaks that arrive faster than anyone types are a paste"] = function()
    for _, case in ipairs({ { breaks = 2, human = 2 }, { breaks = 3, human = 0 } }) do
      local r = new()
      opened(r, 100, "a.lua", 10)
      for i = 1, case.breaks do
        typed(r, 101 + i * 0.004, "a.lua", 10 + i, { chars = 0, breaks = 1 })
      end
      expect(sent(r, 101 + case.breaks * 0.004, "a.lua"), case.human)
    end
  end,

  ["typing before or after a paste made of letters still counts"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    typed(r, 101, "a.lua", 11)
    burst(r, 102, 100, 0.004, 11, 14)
    expect(sent(r, 103, "a.lua"), 4)
    burst(r, 104, 100, 0.004, 14, 16)
    typed(r, 105, "a.lua", 16)
    expect(sent(r, 230, "a.lua"), 2)
  end,

  ["a heartbeat in the middle of a paste made of letters starts afresh"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    typed(r, 101, "a.lua", 11)
    typed(r, 101.004, "a.lua", 12)
    expect(sent(r, 101.004, "a.lua"), 2)
    local last = burst(r, 101.008, 100, 0.004, 12, 15)
    r:input(230)
    expect(sent(r, last + 125, "a.lua"), 0)
  end,

  ["a paste of more than 50 lines made of letters counts as 0 after typing too"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    typed(r, 101, "a.lua", 11)
    for i = 1, 60 do
      typed(r, 102 + i * 0.004, "a.lua", 11 + i, { chars = 0, breaks = 1 })
    end
    expect(sent(r, 103, "a.lua"), 1)
  end,

  ["lines and typing move along to a new name"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    typed(r, 101, "a.lua", 12)
    r:rename("a.lua", "b.lua")
    expect(r:has_lines("a.lua"), false)
    expect(sent(r, 102, "b.lua", true), 2)
    expect(r:has_lines("b.lua"), false)
  end,

  ["typing right after a large change counts"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    typed(r, 101, "a.lua", 12, LARGE)
    typed(r, 101.001, "a.lua", 12)
    expect(sent(r, 101.001, "a.lua"), 2)
  end,

  ["a dropped save keeps the lines and the typing"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    r:input(100)
    r:note("save", 100, "a.lua", 10)
    sent(r, 100, "a.lua", true)
    typed(r, 101, "a.lua", 12)
    r:note("save", 102, "a.lua", 12)
    none(decide(r, 102, "a.lua", true))
    r:input(223)
    r:note("move", 223, "a.lua", 12)
    expect(sent(r, 223, "a.lua"), 2)
  end,

  ["a dropped save counts as a save"] = function()
    local r = new()
    opened(r, 100, "a.lua", 10)
    r:input(100)
    r:note("save", 100, "a.lua", 10)
    sent(r, 100, "a.lua", true)
    r:note("text", 101, "a.lua", 15)
    r:note("save", 102, "a.lua", 15)
    none(decide(r, 102, "a.lua", true))
    r:input(223)
    r:note("move", 223, "a.lua", 15)
    expect(sent(r, 223, "a.lua"), 5)
  end,
})
