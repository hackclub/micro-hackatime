rules = {}

local HEARTBEAT_GAP = 120
local SAME_SAVE = 600
local PRESENT = 120
local PRESENT_BY_KIND = { move = 2, text = 2 }
local TYPING = 1
local INHUMAN_GAP = 0.025
local MAX_STALL = 0.25
local LARGE_CHARS = 50
local LARGE_BREAKS = 2
local MAX_GROWTH = 50
local GROWTH_WINDOW = 60

local R = {}
R.__index = R

function rules.new()
  return setmetatable({ files = {}, saves = {} }, R)
end

local function since(time, now)
  if not time or time > now then
    return math.huge
  end
  return now - time
end

function R:input(now)
  self.last_input = now
end

function R:file_record(name)
  local file = self.files[name]
  if not file then
    file = { human = 0, touched = false, edited = lines.new() }
    self.files[name] = file
  end
  return file
end

local function is_large(change)
  return change.chars > LARGE_CHARS or change.breaks > LARGE_BREAKS
end

local function new_streak(file, now)
  local before = file.streak
  local streak = { began = now, touched = file.touched, chars = 0, breaks = 0, grown = 0, counted = 0 }
  if before and since(before.began, now) <= MAX_STALL then
    streak.began = before.began
    streak.touched = before.touched
  end
  file.streak = streak
  return streak
end

local function join_streak(file, now, change)
  local streak = file.streak
  local ahead = 0
  if streak then
    ahead = streak.ahead - since(streak.time, now)
  end
  if ahead <= 0 then
    ahead = 0
    streak = new_streak(file, now)
  end
  streak.time = now
  streak.ahead = math.min(ahead + (change.chars + change.breaks) * INHUMAN_GAP, MAX_STALL)
  streak.chars = streak.chars + change.chars
  streak.breaks = streak.breaks + change.breaks
  return streak
end

function R:change(now, name, change)
  local file = self:file_record(name)
  if is_large(change) then
    file.streak = nil
    return
  end
  local streak = join_streak(file, now, change)
  if is_large(streak) then
    file.touched = streak.touched
  elseif since(self.last_input, now) <= TYPING then
    file.touched = true
  end
end

local function count_in_streak(file, now, added)
  local streak = file.streak
  if not streak or streak.time ~= now then
    return added
  end
  streak.grown = streak.grown + added
  streak.counted = streak.counted + added
  if is_large(streak) and streak.grown > MAX_GROWTH then
    added = added - streak.counted
    streak.counted = 0
  end
  return added
end

local function lines_added(file, now, count)
  local added = count - (file.lines or count)
  if added > MAX_GROWTH and since(file.looked, now) <= GROWTH_WINDOW then
    return 0
  end
  return added
end

function R:edited(file, row, old, new)
  self:file_record(file).edited:replace(row, old, new)
end

function R:edited_in_places(file, row, span, count)
  self:file_record(file).edited:spread(row, span, count)
end

function R:rename(old, new)
  self.files[new] = self.files[old]
  self.files[old] = nil
end

function R:rebase(file, count, now)
  local seen = self:file_record(file)
  seen.lines, seen.looked = count, now
  seen.edited:forget()
end

function R:note(kind, now, file, count)
  local present = since(self.last_input, now) <= (PRESENT_BY_KIND[kind] or PRESENT)
  local seen = self:file_record(file)
  local added = lines_added(seen, now, count)
  seen.lines, seen.looked = count, now
  if present then
    seen.edited:keep()
    seen.human = seen.human + count_in_streak(seen, now, added)
    if kind == "save" then
      seen.touched = true
    end
  else
    seen.edited:drop()
  end
  return present
end

function R:record_save(now, snap)
  local before = self.saves[snap.entity]
  self.saves[snap.entity] = { time = now, lineno = snap.lineno, cursorpos = snap.cursorpos }
  return before ~= nil
    and before.lineno == snap.lineno
    and before.cursorpos == snap.cursorpos
    and since(before.time, now) < SAME_SAVE
end

function R:is_due(now, file)
  return file ~= self.last_file or since(self.last_time, now) > HEARTBEAT_GAP
end

function R:heartbeat(now, snap, is_save)
  local beat = {}
  for field, value in pairs(snap) do
    beat[field] = value
  end
  beat.time = now
  beat.is_write = is_save
  local file = self:file_record(snap.entity)
  beat.human_line_changes = file.touched and file.human or 0
  beat.line_additions, beat.line_deletions = file.edited:take()
  file.human, file.touched = 0, false
  if file.streak then
    file.streak.counted, file.streak.touched = 0, false
  end
  return beat
end

function R:has_lines(name)
  local file = self:file_record(name)
  if file.edited.added > 0 or file.edited.removed > 0 then
    return true
  end
  return file.touched and file.human ~= 0
end

function R:is_worth_leaving(now, name)
  return self:has_lines(name) or self:is_due(now, name)
end

function R:finish(now, snap)
  self.last_time = now
  self.last_file = snap.entity
  return self:heartbeat(now, snap, false)
end

function R:decide(now, snap, is_save)
  is_save = is_save == true
  if not is_save and not self:is_due(now, snap.entity) then
    return nil
  end
  local dropped = is_save and self:record_save(now, snap)
  self.last_time = now
  self.last_file = snap.entity
  if dropped then
    return nil
  end
  return self:heartbeat(now, snap, is_save)
end
