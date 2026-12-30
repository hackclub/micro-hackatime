local H = hackatime

local function saved(latest)
  H.system.make_folder(H.outbox.folder())
  H.system.write(H.outbox.folder() .. "/updates", H.records.write({ latest = latest }))
end

suite("updates", {
  ["the newest version in the file is found"] = function()
    local text = '[{"Versions": [{"Version": "1.9.0"}, {"Version" : "1.10.0"}, {"Version": "1.2.3"}]}]'
    expect(H.updates.version_in(text), "1.10.0")
  end,

  ["a page that is not our file has no version"] = function()
    expect(H.updates.version_in("<html>404: Not Found</html>"), nil)
    expect(H.updates.version_in('"Version": "2.0.0; rm -rf"'), nil)
  end,

  ["only a newer version is an update"] = function()
    H.config.options.check_updates = true
    local before = H.VERSION
    H.VERSION = "1.0.0"
    local found = {}
    for latest, wanted in pairs({ ["1.0.1"] = "1.0.1", ["1.10.0"] = "1.10.0", ["1.0.0"] = false, ["0.9.9"] = false }) do
      saved(latest)
      found[latest] = { H.updates.available() or false, wanted }
    end
    H.VERSION = before
    for latest, pair in pairs(found) do
      expect(pair[1], pair[2], latest)
    end
  end,

  ["a damaged note is ignored"] = function()
    H.config.options.check_updates = true
    H.system.make_folder(H.outbox.folder())
    H.system.write(H.outbox.folder() .. "/updates", "nonsense")
    expect(H.updates.available(), nil)
  end,

  ["nothing is an update when the check is off"] = function()
    saved("9.0.0")
    H.config.options.check_updates = false
    expect(H.updates.available(), nil)
  end,
})
