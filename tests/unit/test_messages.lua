local H = hackatime
local KEY = "12345678-1234-4234-8234-123456789abc"

local function configured(text)
  put(H.config.file(), "[settings]\n" .. text .. "\n")
  H.config.load()
end

suite("messages", {
  ["the key never appears"] = function()
    configured("api_key = " .. KEY)
    expect(H.messages.clean("a " .. KEY .. " b"), "a *** b")
  end,

  ["a key that is not in the config is hidden too"] = function()
    configured("debug = true")
    expect(H.messages.clean("key " .. KEY:upper() .. "!"), "key ***!")
  end,

  ["a key without the usual shape is hidden when it is the one in use"] = function()
    configured("api_key = odd.key+(1)%d")
    expect(H.messages.clean("using odd.key+(1)%d now"), "using *** now")
  end,

  ["the key from the environment is hidden"] = function()
    setenv("WAKATIME_API_KEY", "from-the-environment")
    configured("debug = true")
    expect(H.messages.clean("x from-the-environment y"), "x *** y")
  end,

  ["the login of a proxy is hidden"] = function()
    configured("proxy = http://someone:pass.word@proxy.example:8080")
    expect(H.messages.clean("pass.word"), "***")
    expect(H.messages.clean("via https://other:thing@host.example/x"), "via https://***@host.example/x")
  end,

  ["a message is one line"] = function()
    expect(H.messages.clean("one \n\t two\r\n\r\nthree"), "one two three")
  end,

  ["ordinary text stays as it is"] = function()
    configured("api_key = " .. KEY)
    expect(H.messages.clean("100% of 2 hrs, Zoë (1)"), "100% of 2 hrs, Zoë (1)")
  end,

  ["the home folder is shortened"] = function()
    local home = H.system.home()
    expect(H.messages.short(home .. "/a/b"), "~/a/b")
    expect(H.messages.short(home .. "x/a"), home .. "x/a")
    expect(H.messages.short("/elsewhere/a"), "/elsewhere/a")
  end,

  ["the log is kept small"] = function()
    configured("debug = true")
    H.messages.reread_seconds = 0
    local size = H.messages.log_size
    H.messages.log_size = 100
    for i = 1, 20 do
      H.messages.log("line " .. i)
    end
    H.messages.log_size, H.messages.reread_seconds = size, 1
    local text = H.system.read(H.outbox.folder() .. "/hackatime.log")
    assert(#text < 200, "the log has " .. #text .. " bytes")
    assert(text:find("line 20\n", 1, true), text)
  end,
})
