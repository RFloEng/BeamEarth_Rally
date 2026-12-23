-- The rally's rules and geometry. Pure Lua (no game calls), tested in tests/test_logic.py.
-- All geometry is in latitude / longitude: BeamNG.Earth moves the game's origin while you drive, degrees never move.
local M = {}

M.M_PER_DEG = 111320
M.SPARSE_GAP_M = 250         -- a stage line with a longer gap than this is a list of via points, not the road
M.MAX_STOPS = 11             -- beamngEarth_api.gpsSetRoute's limit
M.GATE_HALF_M = 25           -- a gate counts this far either side of its point (KML lines are some metres off)
M.GATE_DEPTH_M = 80          -- ... and only when the car was this near it along the road (not after a teleport)
M.CONTROL_S_PER_MIN = 10     -- BeamNG's own rally mode: 10 s for every minute late or early at a time control
M.FALSE_START_S = 10         -- ... and for a false start
M.MISSED_S = 30              -- the plugin's own: a checkpoint not driven through

-- metres east, north of (lat0, lon0)
function M.local2(lat0, lon0, lat, lon)
  local dLon = (lon - lon0 + 540) % 360 - 180
  return dLon * math.cos(math.rad(lat0)) * M.M_PER_DEG, (lat - lat0) * M.M_PER_DEG
end

function M.dist(a, b)
  local x, y = M.local2(a[1], a[2], b[1], b[2])
  return math.sqrt(x * x + y * y)
end

function M.cumulative(pts)
  local cum = { 0 }
  for i = 2, #pts do cum[i] = cum[i - 1] + M.dist(pts[i - 1], pts[i]) end
  return cum
end

function M.maxGap(pts)
  local g = 0
  for i = 2, #pts do g = math.max(g, M.dist(pts[i - 1], pts[i])) end
  return g
end

function M.reversed(pts)
  local out = {}
  for i = #pts, 1, -1 do out[#out + 1] = pts[i] end
  return out
end

-- the point at s metres along, its segment's index
function M.pointAt(pts, cum, s)
  local n = #pts
  s = math.max(0, math.min(s, cum[n]))
  for i = 1, n - 1 do
    if s <= cum[i + 1] or i == n - 1 then
      local L = cum[i + 1] - cum[i]
      local t = L > 0 and (s - cum[i]) / L or 0
      return { pts[i][1] + (pts[i + 1][1] - pts[i][1]) * t, pts[i][2] + (pts[i + 1][2] - pts[i][2]) * t }, i
    end
  end
end

-- the direction of travel at s (unit east, north), over a few metres so a kink in the drawing does not turn it
function M.dirAt(pts, cum, s, span)
  span = span or 12
  local a = M.pointAt(pts, cum, s - span)
  local b = M.pointAt(pts, cum, s + span)
  local x, y = M.local2(a[1], a[2], b[1], b[2])
  local L = math.sqrt(x * x + y * y)
  if L < 0.01 then return 0, 1 end
  return x / L, y / L
end

-- The nearest place on the line between s0 and s1 (default all of it): s, metres off it.
function M.project(pts, cum, lat, lon, s0, s1)
  local best, bestS = math.huge, 0
  for i = 1, #pts - 1 do
    if (not s0 or cum[i + 1] >= s0) and (not s1 or cum[i] <= s1) then
      local ax, ay = M.local2(lat, lon, pts[i][1], pts[i][2])
      local bx, by = M.local2(lat, lon, pts[i + 1][1], pts[i + 1][2])
      local dx, dy = bx - ax, by - ay
      local L2 = dx * dx + dy * dy
      local t = L2 > 0 and math.max(0, math.min(1, -(ax * dx + ay * dy) / L2)) or 0
      local px, py = ax + dx * t, ay + dy * t
      local d = math.sqrt(px * px + py * py)
      if d < best then best, bestS = d, cum[i] + math.sqrt(L2) * t end
    end
  end
  return bestS, best
end

-- At most n of the line's points, both ends kept: the ones that say most about its shape (Douglas-Peucker order).
function M.pick(pts, n)
  if #pts <= n then
    local out = {}
    for i, p in ipairs(pts) do out[i] = p end
    return out
  end
  local keep, spans = { [1] = true, [#pts] = true }, {}
  local function farthest(i, j)
    local a, b = pts[i], pts[j]
    local bx, by = M.local2(a[1], a[2], b[1], b[2])
    local L2 = bx * bx + by * by
    local best, at = -1, nil
    for k = i + 1, j - 1 do
      local x, y = M.local2(a[1], a[2], pts[k][1], pts[k][2])
      local t = L2 > 0 and math.max(0, math.min(1, (x * bx + y * by) / L2)) or 0
      local d = (x - bx * t) ^ 2 + (y - by * t) ^ 2
      if d > best then best, at = d, k end
    end
    if at then spans[#spans + 1] = { i = i, j = j, k = at, d = best } end
  end
  farthest(1, #pts)
  for _ = 1, n - 2 do
    local bi = nil
    for i, s in ipairs(spans) do if not bi or s.d > spans[bi].d then bi = i end end
    if not bi then break end
    local s = table.remove(spans, bi)
    keep[s.k] = true
    farthest(s.i, s.k)
    farthest(s.k, s.j)
  end
  local out = {}
  for i = 1, #pts do if keep[i] then out[#out + 1] = pts[i] end end
  return out
end

-- The stage's road from a route the router planned through its via points, starting at the car: cut where it last
-- leaves the stage start before the second via point (a car facing the wrong way is first sent round the block).
-- nil and why when the route cannot be this stage.
function M.fitRoute(route, vias)
  if #route < 2 or #vias < 2 then return nil, 'no route' end
  local cum = M.cumulative(route)
  local total = cum[#cum]
  local start, second, finish = vias[1], vias[2], vias[#vias]
  if M.dist(route[#route], finish) > 80 then return nil, 'the route ends elsewhere' end
  local s2 = #vias > 2 and M.project(route, cum, second[1], second[2]) or total
  local _, off = M.project(route, cum, start[1], start[2], 0, s2)
  if off > 80 then return nil, 'the route starts elsewhere' end
  local s0 = 0
  for i = 1, #route - 1 do
    if cum[i] <= s2 then
      local s, d = M.project({ route[i], route[i + 1] }, { cum[i], cum[i + 1] }, start[1], start[2])
      if d <= off + 5 and s < total - 100 and s <= s2 then s0 = s end
    end
  end
  local out = { (M.pointAt(route, cum, s0)) }
  for i = 1, #route do
    if cum[i] > s0 + 0.5 then out[#out + 1] = route[i] end
  end
  local L, drawn = total - s0, 0
  for i = 2, #vias do drawn = drawn + M.dist(vias[i - 1], vias[i]) end
  if L < drawn * 0.85 or L > drawn * 4 + 500 then return nil, 'the route is not this stage' end
  return out
end

------------------------------------------------------------------------------------------
-- gates

function M.gate(pts, cum, s)
  local p = M.pointAt(pts, cum, s)
  local dx, dy = M.dirAt(pts, cum, s)
  return { lat = p[1], lon = p[2], dx = dx, dy = dy, s = s }
end

-- a place relative to a gate: metres past it (negative: before it), metres to its right
function M.relative(g, lat, lon)
  local x, y = M.local2(g.lat, g.lon, lat, lon)
  return x * g.dx + y * g.dy, x * g.dy - y * g.dx
end

-- Did the car cross the gate forwards between two frames? The share of the step at the crossing (0..1), or nil.
function M.crossed(g, lat0, lon0, lat1, lon1)
  local a0, r0 = M.relative(g, lat0, lon0)
  local a1, r1 = M.relative(g, lat1, lon1)
  if a0 >= 0 or a1 < 0 or a0 < -M.GATE_DEPTH_M or a1 > M.GATE_DEPTH_M then return nil end
  local f = a0 / (a0 - a1)
  if math.abs(r0 + (r1 - r0) * f) > M.GATE_HALF_M then return nil end
  return f
end

-- Where the checkpoints go: the KML's own when it has them, else evenly spaced about every `every` metres, at least one.
function M.checkpoints(pts, cum, every, own)
  local L, out = cum[#cum], {}
  if own and #own > 0 then
    for _, p in ipairs(own) do
      local s, off = M.project(pts, cum, p[1], p[2])
      if off < 200 and s > 50 and s < L - 50 then out[#out + 1] = s end
    end
    table.sort(out)
  end
  if #out == 0 then
    local n = math.max(1, math.floor(L / math.max(every, 300) + 0.5) - 1)
    for i = 1, n do out[i] = L * i / (n + 1) end
  end
  return out
end

------------------------------------------------------------------------------------------
-- times

-- The time allowed for a road section, in whole minutes as a road book gives it. dur is the router's free-flowing
-- driving time; factor leaves room for the traffic; extra is time at the controls.
function M.targetTime(dur, factor, extra)
  return math.max(60, math.ceil((dur * factor + (extra or 0)) / 60 - 1e-6) * 60)
end

-- a guess before the route is planned: roads are longer than the straight line
function M.guessRoad(a, b)
  local d = M.dist(a, b) * 1.4
  return d, d / (48 / 3.6)
end

-- Clocking in at t seconds into a section due at `target` (whole minutes): the penalty in seconds and the minutes late
-- (negative: early). On time is the whole due minute, as at a real time control.
function M.controlPenalty(t, target, early)
  local m = math.floor(t / 60) - math.floor(target / 60)
  if m < 0 and early == false then m = 0 end
  return math.abs(m) * M.CONTROL_S_PER_MIN, m
end

function M.fmt(t, tenths)
  if not t then return '--:--' end
  local neg = t < 0
  t = math.abs(t)
  local str
  if tenths then
    local x = math.floor(t * 10 + 0.5)
    local m = math.floor(x / 600)
    str = string.format('%d:%02d.%d', m, math.floor((x % 600) / 10), x % 10)
  else
    local x = math.floor(t + 0.5)
    str = string.format('%d:%02d', math.floor(x / 60), x % 60)
  end
  return (neg and '-' or '') .. str
end

------------------------------------------------------------------------------------------
-- the KML as a rally

local ACCENTS = { ['á'] = 'A', ['é'] = 'E', ['í'] = 'I', ['ó'] = 'O', ['ú'] = 'U', ['Á'] = 'A', ['É'] = 'E', ['Í'] = 'I',
  ['Ó'] = 'O', ['Ú'] = 'U', ['ñ'] = 'N', ['Ñ'] = 'N', ['è'] = 'E', ['à'] = 'A', ['È'] = 'E', ['À'] = 'A', ['ç'] = 'C' }
local function upper(s)
  s = s or ''
  for k, v in pairs(ACCENTS) do s = s:gsub(k, v) end
  return s:upper()
end
M.upper = upper

local function has(u, list)
  for _, w in ipairs(list) do if u:find(w, 1, true) then return true end end
  return false
end

local LIAISON = { 'LIAISON', 'ENLACE', 'ROAD SECTION', 'LINK', 'CARRETERA', 'TRANSPORT', 'ASSISTANCE ROUTE' }
local PREFIX = { 'SS', 'ES', 'TC', 'PE', 'PS', 'TRAMO', 'STAGE', 'ETAPA', 'ESPECIAL' }

-- "SS 1+3+5 - Ordino" -> { 1, 3, 5 }; nil when the name has no stage number
function M.stageNumbers(name)
  local u = upper(name)
  for _, p in ipairs(PREFIX) do
    local list = u:match('^%s*' .. p .. '[%s%.#%-_:]*(%d[%d%s%+/,&]*)')
    if list then
      local out = {}
      for n in list:gmatch('%d+') do out[#out + 1] = tonumber(n) end
      if #out > 0 then return out end
    end
  end
  return nil
end

-- "SS 1+3+5 - TC-A - Saro - Selaya" -> "TC-A - Saro - Selaya"
function M.shortName(name)
  local rest = name:match('^%s*%a+[%s%.#%-_:]*%d[%d%s%+/,&]*[%-:]%s*(.+)$')
  return rest or name
end

local function near(a, b, m) return a and b and M.dist(a, b) <= m end

-- { name, stages = { { name, numbers, points, sparse, own (checkpoints) }... }, liaisons = { points... },
--   start, finish, service = { name, lat, lon } }, or nil and why
function M.read(doc)
  local r = { name = doc.name or 'Rally', stages = {}, liaisons = {}, skipped = {} }
  local lineFolders = {}
  for _, p in ipairs(doc.placemarks) do
    if #p.lines > 0 and p.folderId ~= 0 then lineFolders[p.folderId] = (lineFolders[p.folderId] or 0) + 1 end
  end
  for _, p in ipairs(doc.placemarks) do
    for _, line in ipairs(p.lines) do
      local name = p.name ~= '' and p.name or p.folder or ('Stage ' .. (#r.stages + 1))
      local u = upper(name .. ' ' .. (p.folder or ''))
      if has(u, LIAISON) then
        r.liaisons[#r.liaisons + 1] = line
        line.vias = p.vias                        -- (the rally creator's: from, the points to pass, to)
      elseif has(u, { 'SHAKEDOWN' }) then r.skipped[#r.skipped + 1] = name
      else
        local st = { name = name, numbers = M.stageNumbers(name) or M.stageNumbers(p.folder), points = line, own = {},
          data = p.data }            -- (the rally creator's own notes: creator.lua)
        -- the stage's own markers: those of its folder, when the folder is this stage's alone
        if p.folderId ~= 0 and lineFolders[p.folderId] == 1 then
          for _, q in ipairs(doc.placemarks) do
            if q.folderId == p.folderId and #q.points > 0 then
              local uq, style = upper(q.name), q.style or ''
              if style:find('stageStart') or uq:find('^SALIDA') or uq:find('^START') then st.startAt = q.points[1]
              elseif style:find('stageFinish') or uq:find('^LLEGADA') or uq:find('^META') or uq:find('^FINISH') then
                st.finishAt = q.points[1]
              elseif uq:find('^STOP') or uq:find('CONTROL STOP', 1, true) then st.stopAt = q.points[1]
              elseif uq:find('^TC%s*%d*%s*$') or uq:find('^CH%s*%d*%s*$') or has(uq, { 'TIME CONTROL', 'CONTROL HORARIO' }) then
                st.tcAt = q.points[1]
              elseif uq:find('^CP') or has(uq, { 'CHECKPOINT', 'SPLIT', 'INTERMEDIO', 'PARCIAL' }) then
                st.own[#st.own + 1] = q.points[1]
              end
            end
          end
        end
        local a, b = line[1], line[#line]
        if st.startAt and M.dist(st.startAt, b) < M.dist(st.startAt, a)
          and not (st.finishAt and M.dist(st.finishAt, b) < M.dist(st.finishAt, a)) then
          st.points = M.reversed(line)        -- drawn finish to start
        end
        st.sparse = M.maxGap(st.points) > M.SPARSE_GAP_M
        r.stages[#r.stages + 1] = st
      end
    end
    if #p.points > 0 and not (p.folderId ~= 0 and lineFolders[p.folderId]) then
      local u = upper(p.name .. ' ' .. (p.folder or ''))
      local at = { name = p.name, lat = p.points[1][1], lon = p.points[1][2] }
      if has(u, { 'SERVICE', 'ASISTENCIA', 'ASSISTANCE' }) then r.service = r.service or at
      elseif has(u, { 'CEREMONIAL FINISH', 'PODIUM', 'PODIO', 'LLEGADA', 'FINISH', 'FERME IN' }) then r.finish = r.finish or at
      elseif has(u, { 'CLOSED PARK', 'PARC FERM', 'PARK FERM', 'PARQUE CERRADO' }) then r.parc = r.parc or at
      elseif has(u, { 'CEREMONIAL START', 'SALIDA', 'START' }) then r.start = r.start or at
      end
    end
  end
  if #r.stages == 0 then return nil, 'no stage lines in the KML' end
  return r
end

-- The town for the parc ferme of a rally that names none: the nearest real one a fair road section away from the first
-- stage. towns: { { name, lat, lon, class, dist }... } round it.
local TOWN_M = { megacity = 4000, city = 3000, town = 0, village = 3000, hamlet = 9000 }   -- (as if this much farther)
function M.parcTown(towns, minM)
  local best, bestD = nil, nil
  for _, t in ipairs(towns) do
    local extra = TOWN_M[t.class]
    if extra and t.dist and t.dist >= (minM or 2500) then
      local d = t.dist + extra
      if not best or d < bestD then best, bestD = t, d end
    end
  end
  return best
end

-- the name of a town or a place; nil when it only says what the point is, in whatever language
local function placeName(s)
  local u = upper(s)
  if u == '' or has(u, { 'PARK', 'PARC', 'PARQUE', 'START', 'SALIDA', 'SERVICE', 'ASISTENCIA', 'ASSISTANCE' }) then return nil end
  return s
end

-- The rally in driving order: { { kind = 'start' | 'liaison' | 'stage' | 'service' | 'finish' }... }.
-- opts.service: a service each time the stages start to repeat.
function M.itinerary(r, opts)
  opts = opts or {}
  local runs = {}
  for i, st in ipairs(r.stages) do
    if st.numbers then
      for k, n in ipairs(st.numbers) do runs[#runs + 1] = { n = n, stage = i, pass = k, order = i } end
    end
  end
  table.sort(runs, function(a, b) if a.n ~= b.n then return a.n < b.n end return a.order < b.order end)
  local last = #runs > 0 and runs[#runs].n or 0
  for i, st in ipairs(r.stages) do      -- lines with no number: after the numbered ones, in the file's order
    if not st.numbers then
      last = last + 1
      runs[#runs + 1] = { n = last, stage = i, pass = 1, order = i }
    end
  end
  local items, at = {}, nil
  local drawn = {}                               -- a closed park the game moved to free ground: where the KML has it
  if r.parc and r.parc.at then drawn[r.parc.lat .. ',' .. r.parc.lon] = r.parc.at end
  local function inKml(p) return drawn[p[1] .. ',' .. p[2]] or p end
  local function add(it) items[#items + 1] = it end
  local function link(to, name)
    local from, d, t = at, M.guessRoad(at, to)
    local it = { kind = 'liaison', to = to, toName = name, guessDist = d, guessDur = t }
    -- the KML's line for it: the one whose ends are nearest, rather drawn this way than back. The creator's belong to
    -- one road section, one way.
    local best, own = 1 / 0, false
    local at, to = inKml(at), inKml(to)
    for _, l in ipairs(r.liaisons) do
      local v = l.vias or l
      local a, b = v[1], v[#v]
      local reach = l.vias and 60 or 1500
      if near(a, at, reach) and near(b, to, reach) then
        local d = M.dist(a, at) + M.dist(b, to) - (l.vias and 1e5 or 0)
        if d < best then best, it.via, own = d, v, l.vias ~= nil end
      elseif not l.vias and near(b, at, reach) and near(a, to, reach) then
        local d = M.dist(b, at) + M.dist(a, to) + 3000
        if d < best then best, it.via, own = d, M.reversed(l), false end
      end
    end
    if it.via then it.via = M.pick(it.via, M.MAX_STOPS + 1) end
    if own then                    -- (to where it really ends)
      local v = { unpack(it.via) }
      v[1], v[#v] = from, it.to
      it.via = v
    end
    add(it)
  end
  local s0 = r.parc or r.start or r.service      -- (the parc ferme: core.lua finds one when the KML has none of these)
  if s0 then
    at = { s0.lat, s0.lon }
    add({ kind = 'start', name = 'Closed Park', place = placeName(s0.name), lat = s0.lat, lon = s0.lon })
  end
  local seen = {}
  for _, run in ipairs(runs) do
    local st = r.stages[run.stage]
    if seen[run.stage] and r.service and opts.service ~= false then
      local c = { r.service.lat, r.service.lon }
      link(c, 'Service')
      add({ kind = 'service', name = 'Service', lat = c[1], lon = c[2] })
      at, seen = c, {}
    end
    seen[run.stage] = true
    if at then link(st.points[1], 'SS' .. run.n .. ' ' .. M.shortName(st.name)) end
    add({ kind = 'stage', n = run.n, stage = run.stage, pass = run.pass, name = M.shortName(st.name) })
    at = st.points[#st.points]
  end
  local f = r.finish or r.parc or r.start or r.service
  if f then
    if f == r.parc then f = { name = 'Closed Park', lat = f.lat, lon = f.lon }
    else f = { name = 'Finish', lat = f.lat, lon = f.lon } end
    link({ f.lat, f.lon }, f.name)
    add({ kind = 'finish', name = f.name, lat = f.lat, lon = f.lon })
  end
  return items
end

return M
