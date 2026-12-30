local H = hackatime

local function gives(printed, wanted)
  return function()
    local result
    H.today.ask(python("sys.stdout.buffer.write(" .. printed .. ")\n"), {}, 20, function(code, text)
      result = { code, text }
    end)
    return eventually(function()
      return result
    end, function()
      expect(result, { 0, wanted })
    end)
  end
end

suite("today", {
  ["only the last line counts"] = gives("b'a warning\\n1 hr 2 mins\\n'", "1 hr 2 mins"),
  ["control characters are left out"] = gives("b'\\x1b[31m1 hr\\x07\\n'", "[31m1 hr"),
  ["accents are kept whole"] = gives("('\\u00e9' * 80).encode()", ("é"):rep(60)),
  ["nothing printed is nothing"] = gives("b'\\n'", ""),
})
