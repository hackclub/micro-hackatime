local function records()
  return hackatime.records
end

local function round(value)
  return records().read(records().write(value))
end

local BEAT = {
  entity = "/home/a b/100% $x & 'q' \"d\" é 🎉.lua",
  time = 1766750000.123456,
  lineno = 1,
  is_write = true,
  is_unsaved_entity = false,
}

suite("records", {
  ["keeps strings, numbers and booleans"] = function()
    expect(round(BEAT), BEAT)
    expect(round({}), {})
  end,

  ["keeps newlines, equals signs, percent signs, tabs, emoji and -0.5"] = function()
    local value = {
      text = "a\nb\r\nc=d %s %% \t \\n \\ 🎉",
      ["odd = key\n\\"] = "x",
      half = -0.5,
      tiny = 1e-9,
      huge = 1e20,
      big = 9007199254740991,
      zero = 0,
      empty = "",
      looks_true = "true",
      looks_number = "12",
    }
    expect(round(value), value)
  end,

  ["keeps every byte"] = function()
    local bytes = {}
    for i = 0, 255 do
      bytes[#bytes + 1] = string.char(i)
    end
    local all = table.concat(bytes)
    expect(round({ [all] = all }), { [all] = all })
  end,

  ["gives nil for damaged text"] = function()
    local text = records().write(BEAT)
    for length = 0, #text - 1 do
      expect(records().read(text:sub(1, length)), nil, "cut at " .. length)
    end
    for _, damaged in ipairs({
      "garbage",
      text .. "more\n",
      text .. text,
      (text:gsub("\nn", "\nz", 1)),
      (text:gsub("\n", "\nnonsense\n", 1)),
      (text:gsub("lineno=[^\n]*", "lineno=one")),
      (text:gsub("is_write=true", "is_write=yes")),
      (text:gsub("\n", "\r\n")),
      ("\0"):rep(20),
    }) do
      expect(records().read(damaged), nil, damaged)
    end
    expect(records().read(nil), nil)
  end,

  ["writes JSON"] = function()
    expect(records().json({}), "[]")
    expect(
      records().json({
        { entity = "a \"b\" \\ \n \r \t \1 \0 é 🎉", time = 1766750000.5, lineno = 3, is_write = true },
        { time = -0.5, lines = 1000000, is_write = false },
      }),
      '[{"entity":"a \\"b\\" \\\\ \\n \\r \\t \\u0001 \\u0000 é 🎉","is_write":true,"lineno":3,"time":1766750000.5},'
        .. '{"is_write":false,"lines":1000000,"time":-0.5}]'
    )
    expect(records().json({ {} }), "[{}]")
  end,
})
