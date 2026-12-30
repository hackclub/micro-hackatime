events = {
  blocked = function() end,
}

local COMMAND_BAR = 5
local PASTED = "Pasted clipboard"
local RELOAD_PROMPT = "The file on disk has changed"
local REOPEN_PROMPT = "Save file before reopen"

local rules
local last = {}
local pass = {}
local was_blocked = false

local function allowed()
  if events.blocked() then
    was_blocked = true
    return false
  end
  if was_blocked then
    was_blocked = false
    edits.start_again()
  end
  return true
end

local function starts_with(text, start)
  return text ~= nil and text:sub(1, #start) == start
end

local function someone()
  rules:input(system.now())
end

local function end_reload()
  if pass.reloading then
    pass.reloading = false
    pass.reloaded = true
    edits.restart(system.pane().Buf)
  end
end

function events.input()
  if pass.macro then
    return
  end
  end_reload()
  pass.key = true
  someone()
end

local function is_reload(buffer, bar)
  if bar.HasPrompt then
    return false
  elseif last.prompt and starts_with(last.message, REOPEN_PROMPT) then
    return true
  end
  return not buffer.ReloadDisabled and buffer:ExternallyModified()
end

local function unannounced(buffer)
  local bar = system.bar()
  if is_reload(buffer, bar) then
    pass.reloading = true
    return false
  end
  end_reload()
  if last.prompt and not bar.HasPrompt then
    someone()
  elseif bar.Msg == PASTED then
    bar:Message("")
  end
  return true
end

function events.edit(shared, event)
  if shared.Type.Kind == COMMAND_BAR then
    if last.prompt then
      someone()
    end
    return
  end
  local pane = system.pane()
  local is_current = pane ~= nil and pane.Buf.SharedBuffer == shared
  if not is_current or pass.macro or not allowed() then
    if pass.macro then
      pass.text = true
    end
    return edits.distrust(shared)
  end
  if pass.key or unannounced(pane.Buf) then
    pass.text = true
    edits.before(pane.Buf, event)
  end
end

local function on_current(fn, name)
  local pane = system.pane()
  if pane and not pass.macro and allowed() then
    fn(pane.Buf, name)
    return true
  end
end

function events.before_undo(name)
  events.input()
  on_current(edits.before_undo, name)
end

function events.after_undo(name)
  pass.text = on_current(edits.after_undo, name) or pass.text
end

function events.macro(is_playing)
  if is_playing then
    events.input()
  end
  pass.macro = is_playing
end

function events.saved()
  pass.saved = true
end

local function observe()
  local bar, pane = system.bar(), system.pane()
  local seen = { prompt = bar.HasPrompt, message = bar.Msg }
  if pane then
    local buffer = pane.Buf
    local cursor = buffer:GetCursor(0)
    seen.buffer, seen.shared = buffer, buffer.SharedBuffer
    seen.x, seen.y = cursor.X, cursor.Y
    seen.modified, seen.on_disk = buffer:Modified(), buffer.ModTime:UnixNano()
  end
  return seen
end

local function was_saved(before, buffer, message, this)
  if this.reloaded or buffer:Modified() or buffer.ModTime:UnixNano() == before.on_disk then
    return false
  elseif this.saved then
    return true
  end
  local says_so = starts_with(message, "Saved ")
  if says_so and before.prompt then
    return true
  elseif not before.modified then
    return false
  elseif before.prompt then
    return not starts_with(before.message, RELOAD_PROMPT)
  elseif this.key then
    return says_so
  end
  return true
end

local function is_paste(this, seen)
  if this.key or not this.text then
    return false
  end
  return seen.message == PASTED or starts_with(seen.message, RELOAD_PROMPT)
end

local function note(kind, buffer, now)
  local path, count = edits.report(buffer, now)
  if not path then
    return nil
  end
  local present = rules:note(kind, now, path, count)
  edits.catch_up(buffer)
  return present and path
end

local function record(kind, buffer)
  local now = system.now()
  local path = note(kind, buffer, now)
  local is_save = kind == "save"
  if not path then
    return
  end
  if is_save or rules:is_due(now, path) then
    local snap = snapshot.of(buffer)
    local beat = snap and rules:decide(now, snap, is_save)
    if beat then
      sender.push(beat)
    end
  end
end

local function left(before, message, this)
  if this.text then
    note("text", before.buffer, system.now())
  end
  if was_saved(before, before.buffer, message, this) then
    record("save", before.buffer)
  end
end

function events.look(kind)
  end_reload()
  local this, before = pass, last
  pass = {}
  local seen = observe()
  last = seen
  local same, moved = false, false
  if before.buffer and seen.buffer then
    same = before.shared == seen.shared
  end
  if same then
    moved = before.x ~= seen.x or before.y ~= seen.y
  end
  if before.prompt and (moved or not seen.prompt) then
    someone()
  elseif is_paste(this, seen) then
    someone()
  end
  if not allowed() then
    return
  end
  if before.buffer and not same then
    left(before, seen.message, this)
  end
  if not seen.buffer then
    return
  end
  if same and was_saved(before, seen.buffer, seen.message, this) then
    if this.text then
      note("text", seen.buffer, system.now())
    end
    return record("save", seen.buffer)
  elseif this.text and same then
    kind = "text"
  elseif not same then
    kind = "enter"
  elseif moved then
    kind = "move"
  end
  if kind then
    record(kind, seen.buffer)
  end
end

local function deliver(beat, is_last)
  if not (is_last and outbox.add(beat)) then
    sender.push(beat)
  end
end

local function send_lines_left(now)
  for _, buffer in ipairs(edits.with_lines()) do
    local snap = snapshot.of(buffer)
    if snap and rules:has_lines(snap.entity) then
      deliver(rules:heartbeat(now, snap, false), true)
    end
  end
end

local function leave_current(buffer, now, is_last)
  local path = note("enter", buffer, now)
  if path and rules:is_worth_leaving(now, path) then
    local snap = snapshot.of(buffer)
    if snap then
      deliver(rules:finish(now, snap), is_last)
    end
  end
end

function events.leaving(is_last)
  events.look()
  if not allowed() then
    return
  end
  local now = system.now()
  if last.buffer then
    leave_current(last.buffer, now, is_last)
  end
  if is_last then
    send_lines_left(now)
  end
end

function events.start(R)
  rules, last, pass = R, {}, {}
  edits.start(R)
  someone()
  events.look("enter")
end
