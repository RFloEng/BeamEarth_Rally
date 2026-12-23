-- The road book of a road section: the turns of the planned route with their distances, as a rally's tulip road book.
-- Pure Lua (no game calls), tested in tests/test_roadbook.py. The drawing is in roadbookui.lua.
local M = {}
local logic
function M.use(l) logic = l return M end

M.LOOK_M = 15                -- the directions into and out of a junction are taken this far from it
M.TC_ENTRY_M = 25            -- a control's yellow board before its red one

-- the router's words -> degrees clockwise, when the directions are not known
local MODIFIER = { straight = 0, ['slight right'] = 35, right = 90, ['sharp right'] = 140, ['slight left'] = -35, left = -90,
  ['sharp left'] = -140, uturn = 180 }
local ROUND = { roundabout = true, rotary = true, ['roundabout turn'] = true }
local OUT = { ['exit roundabout'] = true, ['exit rotary'] = true }

local function wrap(d) return (d + 180) % 360 - 180 end
M.wrap = wrap
local function bearing(dx, dy) return math.deg(math.atan2(dx, dy)) % 360 end
M.bearing = bearing

-- "Turn right", for a turn of `deg` clockwise
function M.words(deg)
  local a, side = math.abs(deg), deg > 0 and 'right' or 'left'
  if a < 15 then return 'Straight on' end
  if a < 50 then return 'Keep ' .. side end
  if a < 120 then return 'Turn ' .. side end
  if a < 165 then return 'Hard ' .. side end
  return 'Turn round'
end

local function ordinal(n) return n .. (n == 1 and 'st' or n == 2 and 'nd' or n == 3 and 'rd' or 'th') end

-- r: { points, dist, steps } (beamngEarth_api.gpsRoute); goal: { kind = 'control' | 'place', name, before = metres of the
-- control before the route's end }.
-- { points, cum, length, rows = { { at = metres from the start, part = metres from the row before, kind = 'start' | 'turn'
--   | 'round' | 'zone' | 'control' | 'place', turn = degrees clockwise, into = bearing driving in, exit, text, road,
--   lat, lon }... } }
function M.build(r, goal)
  local pts = r.points
  if not pts or #pts < 2 then return nil end
  local cum = logic.cumulative(pts)
  local L = cum[#cum]
  if L < 1 then return nil end
  local k = r.dist and r.dist > 0 and L / r.dist or 1       -- (the points are simplified: a little shorter)
  local rows, steps = {}, r.steps or {}
  local stop = L - (goal.before or 0)
  local function add(row) rows[#rows + 1] = row end
  local first = steps[1] or {}
  add({ at = 0, kind = 'start', turn = 0, text = 'Start', road = first.name ~= '' and first.name or nil })
  local i = 2
  while i <= #steps do
    local s = steps[i]
    local nxt = steps[i + 1]
    local at = math.max(0, math.min(L, (s.offset or 0) * k))
    if s.type ~= 'arrive' and s.type ~= 'depart' and not OUT[s.type] and at < stop - 10 then
      local round = ROUND[s.type]
      local dx, dy = logic.dirAt(pts, cum, math.max(0, at - M.LOOK_M), 8)
      local into = s.bearingBefore or bearing(dx, dy)
      local out, name = s.bearingAfter, s.name
      if round then            -- (what counts is where one leaves it)
        out = nil
        local e = nxt and OUT[nxt.type] and nxt or nil
        if e then
          out, name = e.bearingAfter, e.name
          dx, dy = logic.dirAt(pts, cum, math.min(L, (e.offset or 0) * k + M.LOOK_M), 8)
        else dx, dy = logic.dirAt(pts, cum, math.min(L, at + 60), 8) end
      else dx, dy = logic.dirAt(pts, cum, math.min(L, at + M.LOOK_M), 8) end
      local turn = wrap((out or bearing(dx, dy)) - into)
      if not out and not round and MODIFIER[s.modifier] and math.abs(wrap(turn - MODIFIER[s.modifier])) > 100 then
        turn = MODIFIER[s.modifier]
      end
      -- a road that only changes its name, or goes on, is not in a road book
      local passes = (s.type == 'new name' or s.type == 'continue' or s.type == 'notification') and math.abs(turn) < 25
      if not passes then
        local text = M.words(turn)
        if round then text = s.exit and 'Roundabout, ' .. ordinal(s.exit) .. ' exit' or 'Roundabout' end
        if s.type == 'merge' then text = 'Join the road' end
        local p = logic.pointAt(pts, cum, at)
        local loc = s.location
        add({ at = at, kind = round and 'round' or 'turn', turn = turn, into = into, exit = s.exit, text = text,
          road = name ~= '' and name or s.ref, to = s.destinations, lat = loc and loc.lat or p[1], lon = loc and loc.lon or p[2] })
      end
    end
    i = i + 1
  end
  if goal.kind == 'control' then
    local z = stop - M.TC_ENTRY_M
    if z > rows[#rows].at + 5 then add({ at = z, kind = 'zone', turn = 0, text = 'Yellow boards: the control zone begins' }) end
    add({ at = stop, kind = 'control', turn = 0, text = goal.name })
  else add({ at = stop, kind = 'place', turn = 0, text = goal.name }) end
  for j, row in ipairs(rows) do row.part = j > 1 and row.at - rows[j - 1].at or 0 end
  return { points = pts, cum = cum, length = stop, rows = rows }
end

-- Where the car is in the book: the metres driven, how far it is from the book's road, the next row's index. pos: the
-- metres at the last call.
function M.follow(b, pos, lat, lon)
  local at, off = logic.project(b.points, b.cum, lat, lon, math.max(0, pos - 100), pos + 500)
  if off > 60 then
    local at2, off2 = logic.project(b.points, b.cum, lat, lon)
    if off2 < 30 or off2 < off / 4 then at, off = at2, off2 end
  end
  if off > 60 then at = pos end
  return at, off, M.next(b, at)
end

function M.next(b, pos)
  for i, row in ipairs(b.rows) do if row.at > pos - 5 and row.kind ~= 'start' then return i end end
  return #b.rows
end

return M
