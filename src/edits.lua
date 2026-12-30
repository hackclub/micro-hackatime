edits = {}

local READ_LIMIT = 4096
local MANY = 100
local BLOCK = 2000
local MAX_RUNS = 1000
local INSERT, REMOVE = 1, -1

local rules
local files = {}

function edits.start(R)
  rules = R
  files = {}
end

function edits.start_again()
  for _, file in pairs(files) do
    file.stale = true
  end
end

function edits.distrust(buffer)
  local file = files[snapshot.path(buffer) or ""]
  if file then
    file.stale = true
  end
end

local function renamed(path, shared)
  for old, file in pairs(files) do
    if file.shared == shared and old ~= path then
      files[old] = nil
      files[path] = file
      file.path = path
      rules:rename(old, path)
      return
    end
  end
end

local function track(buffer)
  local path = snapshot.path(buffer)
  if not path then
    return nil
  elseif snapshot.is_off(buffer) then
    edits.distrust(buffer)
    return nil
  end
  if not files[path] then
    renamed(path, buffer.SharedBuffer)
  end
  local file = files[path]
  if file and not file.stale and file.shared == buffer.SharedBuffer then
    file.buffer = buffer
    return file
  end
  local count = buffer:LinesNum()
  file = { path = path, buffer = buffer, shared = buffer.SharedBuffer, count = count, stale = false }
  files[path] = file
  rules:rebase(path, count, system.now())
  return file
end

function edits.restart(buffer)
  edits.distrust(buffer)
  track(buffer)
end

local function edited(file, row, old, new)
  rules:edited(file.path, row, old, new)
  file.count = file.count + new - old
end

local function sized(file, chars, breaks)
  local change = file.change or { chars = 0, breaks = 0 }
  file.change = { chars = math.max(change.chars, chars), breaks = math.max(change.breaks, breaks) }
end

local function measured(file, text)
  if #text > READ_LIMIT then
    return sized(file, #text, system.count(text, "\n"))
  end
  local first = text:find("[^ \t\r\n]")
  if first then
    text = text:sub(first, -text:reverse():find("[^ \t\r\n]"))
  else
    text = ""
  end
  sized(file, system.runes(text), system.count(text, "\n"))
end

local function ends_at(buffer, y, x)
  return y < buffer:LinesNum() and system.characters(system.text(buffer:LineBytes(y))) == x
end

local function inserted(buffer, file, delta, is_done)
  local text = system.text(delta.Text)
  measured(file, text)
  local breaks, x, y = system.count(text, "\n"), delta.Start.X, delta.Start.Y
  if breaks == 0 then
    return edited(file, y, 1, 1)
  elseif x == 0 and text:sub(-1) == "\n" then
    return edited(file, y, 0, breaks)
  end
  local at = delta.Start
  if is_done then
    at = delta.End
  end
  if text:sub(1, 1) == "\n" and ends_at(buffer, at.Y, at.X) then
    return edited(file, y + 1, 0, breaks)
  end
  edited(file, y, 1, breaks + 1)
end

local function removed(buffer, file, delta, is_done)
  sized(file, 0, 0)
  local x, y, end_x, end_y = delta.Start.X, delta.Start.Y, delta.End.X, delta.End.Y
  local breaks = end_y - y
  if breaks == 0 then
    return edited(file, y, 1, 1)
  elseif x == 0 and end_x == 0 then
    return edited(file, y, breaks, 0)
  end
  local only_rows
  if is_done then
    only_rows = system.text(delta.Text):sub(1, 1) == "\n" and ends_at(buffer, y, x)
  else
    only_rows = ends_at(buffer, y, x) and ends_at(buffer, end_y, end_x)
  end
  if only_rows then
    return edited(file, y + 1, breaks, 0)
  end
  edited(file, y, breaks + 1, 1)
end

local function replaced(buffer, file, delta)
  sized(file, 0, 0)
  local row = delta.Start.Y
  local from, to = system.location(delta.Start.X, row), system.location(delta.End.X, delta.End.Y)
  if system.text(delta.Text) ~= system.text(buffer:Substr(from, to)) then
    edited(file, row, 1, 1)
  end
end

local function each_changed_run(before, after, found)
  local find, sub = string.find, string.sub
  local size, new_size = #before, #after
  local i, j, row = 1, 1, 0
  local first
  while i <= size do
    local stop = size
    if i + BLOCK <= size then
      stop = find(before, "\n", i + BLOCK, true) or size
    end
    if sub(before, i, stop) == sub(after, j, j + stop - i) then
      if first then
        found(first, row - first)
        first = nil
      end
      row = row + system.count(sub(before, i, stop), "\n")
      j = j + stop - i + 1
      i = stop + 1
    else
      while i <= stop do
        local old_end, new_end = find(before, "\n", i, true) or size, new_size
        if j <= new_size then
          new_end = find(after, "\n", j, true) or new_size
        end
        local same = old_end - i == new_end - j and sub(before, i, old_end) == sub(after, j, new_end)
        if not same then
          first = first or row
        elseif first then
          found(first, row - first)
          first = nil
        end
        row = row + 1
        i = old_end + 1
        j = new_end + 1
      end
    end
  end
  if first then
    found(first, row - first)
  end
end

local function whole_text(buffer)
  return system.text(buffer:Bytes()) .. "\n"
end

local function settle(buffer, file)
  local before = file.whole
  if not before then
    return
  end
  file.whole = nil
  if buffer:LinesNum() ~= file.count then
    return edits.restart(buffer)
  end
  local rows, counts, runs, total, last = {}, {}, 0, 0, 0
  each_changed_run(before, whole_text(buffer), function(row, count)
    runs = runs + 1
    total = total + count
    last = row + count
    if runs <= MAX_RUNS then
      rows[runs] = row
      counts[runs] = count
    end
  end)
  if runs > MAX_RUNS then
    return rules:edited_in_places(file.path, rows[1], last - rows[1], total)
  end
  for i = 1, runs do
    edited(file, rows[i], counts[i], counts[i])
  end
end

local function many(event)
  return event.EventType ~= INSERT and event.EventType ~= REMOVE and #event.Deltas > MANY
end

local function apply(buffer, file, event, is_done)
  local kind, deltas = event.EventType, event.Deltas
  local change = replaced
  if kind == INSERT then
    change = inserted
  elseif kind == REMOVE then
    change = removed
  end
  for i = 1, #deltas do
    change(buffer, file, deltas[i], is_done)
  end
end

function edits.before(buffer, event)
  local file = track(buffer)
  if not file then
    return
  end
  settle(buffer, file)
  if many(event) then
    sized(file, 0, 0)
    file.whole = whole_text(buffer)
  else
    apply(buffer, file, event, false)
  end
end

local function stacks(buffer, name)
  if name == "Undo" then
    return buffer.UndoStack, buffer.RedoStack
  end
  return buffer.RedoStack, buffer.UndoStack
end

function edits.before_undo(buffer, name)
  local file = track(buffer)
  if not file then
    return
  end
  settle(buffer, file)
  local from, to = stacks(buffer, name)
  file.undo = { size = to:Len() }
  if from:Len() > 0 and many(from:Peek()) then
    file.undo.whole = whole_text(buffer)
  end
end

function edits.after_undo(buffer, name)
  local file = track(buffer)
  local undo = file and file.undo
  if not undo then
    return
  end
  file.undo = nil
  local _, to = stacks(buffer, name)
  local events, item = {}, to.Top
  for i = 1, to:Len() - undo.size do
    events[i] = item.Value
    item = item.Next
  end
  if undo.whole and #events == 1 then
    sized(file, 0, 0)
    file.whole = undo.whole
    return settle(buffer, file)
  end
  for i = #events, 1, -1 do
    apply(buffer, file, events[i], true)
  end
end

function edits.report(buffer, now)
  local file = track(buffer)
  if not file then
    return nil
  end
  settle(buffer, file)
  file = track(buffer)
  file.undo = nil
  if file.change then
    rules:change(now, file.path, file.change)
    file.change = nil
  end
  return file.path, file.count
end

function edits.with_lines()
  local paths, found = {}, {}
  for path in pairs(files) do
    if rules:has_lines(path) then
      paths[#paths + 1] = path
    end
  end
  table.sort(paths)
  for i, path in ipairs(paths) do
    found[i] = files[path].buffer
  end
  return found
end

function edits.catch_up(buffer)
  local file = track(buffer)
  if file and file.count ~= buffer:LinesNum() then
    edits.restart(buffer)
  end
end
