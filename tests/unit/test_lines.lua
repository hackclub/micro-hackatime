local gtime = import("time")

local function counted(...)
  local l = hackatime.lines.new()
  for _, edit in ipairs({ ... }) do
    l:replace(unpack(edit))
    l:keep()
  end
  return { l:take() }
end

suite("lines", {
  ["whole lines count every time"] = function()
    expect(counted({ 4, 2, 0 }, { 4, 0, 3 }), { 3, 2 })
    expect(counted({ 0, 0, 40 }, { 0, 40, 0 }), { 40, 40 })
  end,

  ["a changed line counts once"] = function()
    expect(counted({ 5, 1, 1 }, { 5, 1, 1 }, { 5, 1, 1 }), { 1, 1 })
    expect(counted({ 5, 1, 1 }, { 7, 1, 1 }, { 6, 1, 1 }, { 5, 3, 3 }), { 3, 3 })
  end,

  ["typing in a new line adds nothing more"] = function()
    expect(counted({ 5, 0, 2 }, { 5, 1, 1 }, { 6, 1, 1 }), { 2, 0 })
  end,

  ["a block replaced by another counts the lines it had and the rest"] = function()
    expect(counted({ 5, 2, 3 }), { 3, 2 })
    expect(counted({ 5, 3, 2 }), { 2, 3 })
  end,

  ["counted lines are followed when lines move"] = function()
    expect(counted({ 5, 1, 1 }, { 0, 0, 2 }, { 7, 1, 1 }), { 3, 1 })
    expect(counted({ 5, 1, 1 }, { 0, 0, 2 }, { 5, 1, 1 }), { 4, 2 })
    expect(counted({ 5, 1, 1 }, { 0, 2, 0 }, { 3, 1, 1 }), { 1, 3 })
    expect(counted({ 5, 1, 1 }, { 0, 2, 0 }, { 5, 1, 1 }), { 2, 4 })
  end,

  ["a line below a deleted one is not taken for it"] = function()
    expect(counted({ 5, 1, 1 }, { 5, 1, 0 }, { 5, 1, 1 }), { 2, 3 })
  end,

  ["every heartbeat starts again"] = function()
    local l = hackatime.lines.new()
    for _ = 1, 2 do
      l:replace(5, 1, 1)
      l:keep()
      expect({ l:take() }, { 1, 1 })
    end
    expect({ l:take() }, { 0, 0 })
  end,

  ["only kept lines are sent"] = function()
    local l = hackatime.lines.new()
    l:replace(5, 1, 1)
    expect({ l:take() }, { 0, 0 })
    l:keep()
    expect({ l:take() }, { 1, 1 })
    l:replace(8, 1, 1)
    l:drop()
    l:keep()
    expect({ l:take() }, { 0, 0 })
    l:replace(8, 1, 1)
    l:keep()
    expect({ l:take() }, { 1, 1 })
  end,

  ["matches a slow and simple count"] = function()
    local seed = 7
    local function random(limit)
      seed = (seed * 16807) % 2147483647
      return seed % limit
    end
    for _ = 1, 200 do
      local l, marks, added, removed = hackatime.lines.new(), {}, 0, 0
      for i = 1, 60 do
        marks[i] = false
      end
      for _ = 1, 40 do
        local row = random(#marks + 1)
        local old, new = math.min(random(5), #marks - row), random(5)
        for i = 1, math.max(old, new) do
          if i > new or (i <= old and not marks[row + i]) then
            removed = removed + 1
          end
          if i > old or (i <= new and not marks[row + i]) then
            added = added + 1
          end
        end
        for _ = 1, old do
          table.remove(marks, row + 1)
        end
        for _ = 1, new do
          table.insert(marks, row + 1, true)
        end
        l:replace(row, old, new)
        l:keep()
      end
      expect({ l:take() }, { added, removed })
    end
  end,

  ["matches a slow and simple count with many changes apart"] = function()
    local seed = 11
    local function random(limit)
      seed = (seed * 16807) % 2147483647
      return seed % limit
    end
    local l, marks, added, removed = hackatime.lines.new(), {}, 0, 0
    for i = 1, 4000 do
      marks[i] = false
    end
    for _ = 1, 700 do
      local row = random(#marks + 1)
      local old, new = math.min(random(5), #marks - row), random(5)
      for i = 1, math.max(old, new) do
        if i > new or (i <= old and not marks[row + i]) then
          removed = removed + 1
        end
        if i > old or (i <= new and not marks[row + i]) then
          added = added + 1
        end
      end
      for _ = 1, old do
        table.remove(marks, row + 1)
      end
      for _ = 1, new do
        table.insert(marks, row + 1, true)
      end
      l:replace(row, old, new)
      l:keep()
    end
    expect({ l:take() }, { added, removed })
  end,

  ["changes spread over a stretch count once each"] = function()
    local l = hackatime.lines.new()
    l:spread(10, 100, 40)
    l:keep()
    l:spread(10, 100, 40)
    l:keep()
    expect({ l:take() }, { 40, 40 })
  end,

  ["lines already counted are left out of a stretch"] = function()
    local l = hackatime.lines.new()
    l:replace(20, 1, 1)
    l:replace(21, 1, 1)
    l:spread(10, 100, 40)
    l:replace(5, 1, 1)
    l:keep()
    expect({ l:take() }, { 41, 41 })
  end,

  ["changes in a stretch that were not kept are gone"] = function()
    local l = hackatime.lines.new()
    l:spread(0, 100, 40)
    l:drop()
    l:replace(3, 1, 1)
    l:keep()
    expect({ l:take() }, { 1, 1 })
  end,

  ["very many separate changes stay quick"] = function()
    local l, began = hackatime.lines.new(), gtime.Now()
    for row = 0, 99998, 2 do
      l:replace(row, 1, 1)
    end
    for row = 0, 99998, 2 do
      l:replace(row, 0, 1)
    end
    l:keep()
    expect({ l:take() }, { 100000, 50000 })
    local ms = tonumber(gtime.Since(began)) / 1000000
    assert(ms < 10000, "took " .. ms .. " ms")
  end,
})
