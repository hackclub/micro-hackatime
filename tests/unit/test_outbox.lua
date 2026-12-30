local gos = import("os")
local gtime = import("time")

local function outbox()
  return hackatime.outbox
end

local function system()
  return hackatime.system
end

local function beat(entity, fields)
  local made = { entity = entity, time = 1766750000.5, lineno = 1, is_write = false, plugin = "micro/1 micro-hackatime/1" }
  for key, value in pairs(fields or {}) do
    made[key] = value
  end
  return made
end

local function entities(batch)
  local found = {}
  for i, one in ipairs(batch and batch.beats or {}) do
    found[i] = one.entity
  end
  return found
end

local function age(path, seconds)
  local time = gtime.Unix(math.floor(system().now() - seconds), 0)
  assert(gos.Chtimes(path, time, time) == nil)
end

local function names(pattern)
  local found = {}
  for _, name in ipairs(system().list(outbox().folder())) do
    if name:find(pattern) then
      found[#found + 1] = name
    end
  end
  return found
end

suite("outbox", {
  ["is in the folder of the uploader"] = function()
    expect(outbox().folder(), hackatime.config.resources() .. "/micro-hackatime")
  end,

  ["keeps a heartbeat as it was, in a private file"] = function()
    local wanted = beat("/a b/é 🎉\n=.lua", { time = 1766750000.123456, human_line_changes = -5, is_write = true })
    expect(outbox().add(wanted), true)
    local file = names("%.beat$")[1]
    assert(file:match("^001766750000123%-[0-9%-]+%.beat$"), file)
    if not WINDOWS then
      expect(gos.Stat(outbox().folder() .. "/" .. file):Mode() % 512, 384)
    end
    expect(outbox().count(), 1)
    expect(outbox().claim().beats, { wanted })
    expect(outbox().count(), 0)
  end,

  ["notes the plugin that made the heartbeat, and leaves the given table alone"] = function()
    local made = beat("/a")
    made.plugin = nil
    outbox().add(made)
    expect(made.plugin, nil)
    expect(outbox().claim().beats[1].plugin, hackatime.cli.plugin())
  end,

  ["says when it cannot write"] = function()
    put(hackatime.config.resources(), "a file in the way")
    expect(outbox().add(beat("/a")), false)
    expect(outbox().count(), 0)
    expect(outbox().claim(), nil)
  end,

  ["claims the oldest first, at most 50 at a time"] = function()
    for i = 60, 1, -1 do
      outbox().add(beat("/" .. i, { time = 1766750000 + i }))
    end
    local first, second = outbox().claim(), outbox().claim()
    expect({ #first.beats, #second.beats }, { 50, 10 })
    expect({ first.beats[1].entity, first.beats[50].entity, second.beats[1].entity }, { "/1", "/50", "/51" })
  end,

  ["claims nothing and leaves nothing when nothing waits"] = function()
    expect(outbox().claim(), nil)
    system().make_folder(outbox().folder())
    expect(outbox().claim(), nil)
    expect(system().list(outbox().folder()), {})
  end,

  ["two claims never share a file"] = function()
    for i = 1, 70 do
      outbox().add(beat("/" .. i))
    end
    local seen, total = {}, 0
    for _ = 1, 3 do
      local batch = outbox().claim()
      for _, entity in ipairs(entities(batch)) do
        assert(not seen[entity], "twice: " .. entity)
        seen[entity], total = true, total + 1
      end
    end
    expect(total, 70)
  end,

  ["leaves the files another window takes first"] = function()
    for i = 1, 3 do
      outbox().add(beat("/" .. i, { time = i }))
    end
    local rename = system().rename
    system().rename = function(from, to)
      if from:find("0000002000-", 1, true) then
        system().remove(from)
      end
      return rename(from, to)
    end
    local ok, batch = pcall(outbox().claim)
    system().rename = rename
    assert(ok, batch)
    expect(entities(batch), { "/1", "/3" })
  end,

  ["leaves no folder when another window takes everything"] = function()
    outbox().add(beat("/a"))
    local rename = system().rename
    system().rename = function(from)
      system().remove(from)
      return false
    end
    local ok, batch = pcall(outbox().claim)
    system().rename = rename
    assert(ok, batch)
    expect(batch, nil)
    expect(system().list(outbox().folder()), {})
  end,

  ["deletes a damaged file and still gives the rest"] = function()
    outbox().add(beat("/a", { time = 1 }))
    outbox().add(beat("/b", { time = 3 }))
    put(outbox().folder() .. "/000000000002000-1-1-1.beat", "hackatime 1\ns entity=/dam")
    put(outbox().folder() .. "/000000000002001-1-1-1.beat", "")
    expect(entities(outbox().claim()), { "/a", "/b" })
    expect(outbox().count(), 0)
    expect(#names("%.beat"), 0)
  end,

  ["leaves nothing when every file is damaged"] = function()
    put(outbox().folder() .. "/000000000002000-1-1-1.beat", "nonsense")
    expect(outbox().claim(), nil)
    expect(system().list(outbox().folder()), {})
  end,

  ["keeps a file it cannot read for now"] = function()
    gos.MkdirAll(outbox().folder() .. "/000000000002000-1-1-1.beat", 448)
    outbox().add(beat("/a"))
    expect(entities(outbox().claim()), { "/a" })
    expect(names("%.beat$"), { "000000000002000-1-1-1.beat" })
  end,

  ["one batch holds heartbeats of one plugin version"] = function()
    outbox().add(beat("/a", { time = 1 }))
    outbox().add(beat("/b", { time = 2, plugin = "micro/2 micro-hackatime/2" }))
    outbox().add(beat("/c", { time = 3 }))
    expect(entities(outbox().claim()), { "/a", "/c" })
    expect(entities(outbox().claim()), { "/b" })
  end,

  ["give_back returns the same heartbeats"] = function()
    outbox().add(beat("/a", { time = 1 }))
    outbox().add(beat("/b", { time = 2 }))
    local batch = outbox().claim()
    system().write(batch.folder .. "/extra", "[]")
    outbox().give_back(batch)
    expect(names("sending"), {})
    expect(outbox().count(), 2)
    expect(outbox().claim().beats, batch.beats)
  end,

  ["heartbeats that failed wait behind new ones, in smaller and smaller batches"] = function()
    for i = 1, 50 do
      outbox().add(beat("/" .. i, { time = i }))
    end
    outbox().give_back(outbox().claim(), true)
    outbox().add(beat("/new", { time = 100 }))
    expect(entities(outbox().claim()), { "/new" })
    for _, size in ipairs({ 12, 12, 12, 12, 2, 3 }) do
      local batch = outbox().claim()
      expect(#batch.beats, size)
      outbox().give_back(batch, true)
    end
    local seen = {}
    for _, name in ipairs(names("%.beat$")) do
      local count = name:match("%.(%d+)%.beat$")
      seen[count] = (seen[count] or 0) + 1
    end
    expect(seen, { ["2"] = 47, ["3"] = 3 })
    expect(outbox().count(), 50)
  end,

  ["a heartbeat that failed many times is tried alone"] = function()
    put(outbox().folder() .. "/000000000002000-1-1-1.7.beat", hackatime.records.write(beat("/a")))
    put(outbox().folder() .. "/000000000003000-1-1-1.7.beat", hackatime.records.write(beat("/b")))
    local batch = outbox().claim()
    expect(entities(batch), { "/a" })
    outbox().give_back(batch, true)
    expect(names("%.beat$"), { "000000000002000-1-1-1.8.beat", "000000000003000-1-1-1.7.beat" })
  end,

  ["drop removes a batch that was sent"] = function()
    outbox().add(beat("/a"))
    outbox().add(beat("/b"))
    local batch = outbox().claim()
    system().write(batch.folder .. "/extra", "[]")
    outbox().add(beat("/c"))
    outbox().drop(batch)
    outbox().drop(batch)
    expect(names("sending"), {})
    expect(entities(outbox().claim()), { "/c" })
  end,

  ["brings back a batch left for over 10 minutes, also one from the future"] = function()
    for _, seconds in ipairs({ 660, -660, 1e8, -1e8 }) do
      outbox().add(beat("/a"))
      local batch = outbox().claim()
      system().write(batch.folder .. "/extra", "[]")
      expect(outbox().claim(), nil)
      age(batch.folder, seconds)
      local again = outbox().claim()
      expect(entities(again), { "/a" }, "after " .. seconds)
      expect(system().list(outbox().folder()), { again.folder:match("[^/]+$") })
      outbox().drop(again)
    end
  end,

  ["leaves a batch that was claimed less than 10 minutes ago"] = function()
    for _, seconds in ipairs({ 540, -540 }) do
      outbox().add(beat("/a"))
      local batch = outbox().claim()
      age(batch.folder, seconds)
      expect(outbox().claim(), nil)
      outbox().drop(batch)
    end
  end,

  ["measures the age of a batch by the clock of the disk"] = function()
    outbox().add(beat("/a"))
    outbox().claim()
    local now = system().now
    system().now = function()
      return now() + 5000
    end
    local ok, batch = pcall(outbox().claim)
    system().now = now
    assert(ok, batch)
    expect(batch, nil)
  end,

  ["clears away old empty folders and half-written files"] = function()
    local folder = outbox().folder()
    system().make_folder(folder .. "/sending-old")
    put(folder .. "/1-1.beat.tmp-1", "half")
    put(folder .. "/1-2.beat.tmp-2", "half")
    age(folder .. "/sending-old", 700)
    age(folder .. "/1-1.beat.tmp-1", 700)
    expect(outbox().claim(), nil)
    expect(system().list(folder), { "1-2.beat.tmp-2" })
  end,

  ["a file that was written but not yet named is still sent"] = function()
    local folder = outbox().folder()
    local name = "000000000001000-1-1-1.beat"
    put(folder .. "/" .. name .. ".tmp-1-1-2", hackatime.records.write(beat("/a")))
    expect(outbox().claim(), nil)
    age(folder .. "/" .. name .. ".tmp-1-1-2", 700)
    local batch = outbox().claim()
    expect(entities(batch), { "/a" })
    expect(system().list(batch.folder), { name })
    expect(#system().list(folder), 1)
  end,

  ["keeps the newest 500"] = function()
    for i = 1, 500 do
      put(outbox().folder() .. string.format("/%015d-1-1-%d.beat", i * 1000, i), "")
    end
    outbox().add(beat("/new"))
    local left = names("%.beat$")
    expect(#left, 500)
    expect(left[1], "000000000002000-1-1-2.beat")
    expect(outbox().count(), 500)
  end,
})
