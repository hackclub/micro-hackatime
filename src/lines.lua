lines = {}

local MAX_RANGES = 1000

local L = {}
L.__index = L

local function clear(counter)
  counter.ranges, counter.pivot, counter.offset = {}, 1, 0
end

function lines.new()
  local counter = setmetatable({ added = 0, removed = 0, new_added = 0, new_removed = 0 }, L)
  clear(counter)
  return counter
end

local function shift(range, by)
  range[1], range[2] = range[1] + by, range[2] + by
end

local function move_pivot(counter, to)
  local ranges, offset = counter.ranges, counter.offset
  if offset ~= 0 then
    for i = counter.pivot, to - 1 do
      shift(ranges[i], offset)
    end
    for i = to, counter.pivot - 1 do
      shift(ranges[i], -offset)
    end
  end
  counter.pivot = to
end

local function first_near(counter, row)
  local ranges, pivot, offset = counter.ranges, counter.pivot, counter.offset
  local low, high = 1, #ranges + 1
  while low < high do
    local middle = math.floor((low + high) / 2)
    if ranges[middle][2] + (middle >= pivot and offset or 0) < row then
      low = middle + 1
    else
      high = middle
    end
  end
  return low
end

function L:mark(row, old, new)
  local ranges, moved = self.ranges, new - old
  local from = first_near(self, row)
  move_pivot(self, from)
  local offset = self.offset
  local to, first, last, known = from, row, row + new, 0
  while ranges[to] and ranges[to][1] + offset <= row + old do
    local low, high = ranges[to][1] + offset, ranges[to][2] + offset
    first = math.min(first, low)
    last = math.max(last, high > row + old and high + moved or 0)
    known = known + math.max(0, math.min(high, row + math.min(old, new)) - math.max(low, row))
    to = to + 1
  end
  local range = last > first and { first, last } or nil
  if range and to == from + 1 then
    ranges[from] = range
  else
    for _ = from, to - 1 do
      table.remove(ranges, from)
    end
    if range then
      table.insert(ranges, from, range)
    end
  end
  self.pivot = range and from + 1 or from
  self.offset = offset + moved
  if #ranges > MAX_RANGES then
    move_pivot(self, #ranges + 1)
    local whole = { ranges[1][1], ranges[#ranges][2] }
    clear(self)
    self.ranges[1], self.pivot = whole, 2
  end
  return known
end

function L:replace(row, old, new)
  local changed = math.min(old, new) - self:mark(row, old, new)
  self.new_added = self.new_added + changed + math.max(new - old, 0)
  self.new_removed = self.new_removed + changed + math.max(old - new, 0)
end

function L:spread(row, span, count)
  local changed = math.max(count - self:mark(row, span, span), 0)
  self.new_added = self.new_added + changed
  self.new_removed = self.new_removed + changed
end

function L:keep()
  self.added, self.removed = self.added + self.new_added, self.removed + self.new_removed
  self.new_added, self.new_removed = 0, 0
end

function L:drop()
  if self.new_added > 0 or self.new_removed > 0 then
    clear(self)
  end
  self.new_added, self.new_removed = 0, 0
end

function L:forget()
  self:drop()
  clear(self)
end

function L:take()
  local added, removed = self.added, self.removed
  self.added, self.removed = 0, 0
  clear(self)
  return added, removed
end
