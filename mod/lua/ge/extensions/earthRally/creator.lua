-- The game's side of the rally creator (ui/ui-vue/mods/earthRally: a full-screen map): it reads and saves the KML files,
-- and asks BeamNG.Earth's router for the road between two points without touching the GPS.
local M = {}
local kml, logic
function M.use(k, l) kml, logic = k, l return M end

M.ROUTE = 'earthRallyCreator'          -- index.js registers the page under this name
local MAX_STAGES, MAX_POINTS = 60, 20000

local function xy(p)
  local la, lo = p and tonumber(p[1]), p and tonumber(p[2])
  if not la or not lo or la ~= la or lo ~= lo or math.abs(la) > 90 or math.abs(lo) > 180 then return nil end
  return { la, lo }
end
local function line(l)
  local out = {}
  for i, p in ipairs(type(l) == 'table' and l or {}) do
    if i > MAX_POINTS then break end
    local q = xy(p)
    local last = out[#out]
    if q and not (last and last[1] == q[1] and last[2] == q[2]) then out[#out + 1] = q end
  end
  return out
end

-- a KML as the page wants it: { name, file, ours, parc, start, service, finish, links, stages = { { name, numbers,
-- points, vias, snap, marks }... } }, or nil and why
function M.load(file, text)
  local doc, why = kml.parse(text)
  local r = nil
  if doc then r, why = logic.read(doc) end
  if not r then return nil, why end
  local function at(p) return p and { p.lat, p.lon } or nil end
  local out = { name = r.name, file = file, ours = text:find(kml.CREATOR, 1, true) ~= nil, parc = at(r.parc), start = at(r.start),
    service = at(r.service), finish = at(r.finish), links = {}, stages = {} }
  -- the road sections that pass by given points: { from, points..., to }
  for _, it in ipairs(logic.itinerary(r, {})) do if it.via and #it.via > 2 then out.links[#out.links + 1] = it.via end end
  for i, st in ipairs(r.stages) do
    local d = st.data or {}
    local vias = d.earthRallyPoints and kml.coords(d.earthRallyPoints) or nil
    out.stages[i] = { name = logic.shortName(st.name), numbers = st.numbers, points = st.points, sparse = st.sparse, vias = vias,
      snap = d.earthRallySnap ~= '0', marks = { startAt = st.startAt, finishAt = st.finishAt, stopAt = st.stopAt, tcAt = st.tcAt, own = st.own } }
  end
  return out
end

-- the page's rally, checked: the text of its KML, or nil and why
function M.text(d)
  if type(d) ~= 'table' or type(d.stages) ~= 'table' or #d.stages == 0 then return nil, 'Draw at least one stage first.' end
  if #d.stages > MAX_STAGES then return nil, 'Too many stages.' end
  local r = { name = tostring(d.name or 'My rally'):sub(1, 80), parc = xy(d.parc), start = xy(d.start), service = xy(d.service),
    finish = xy(d.finish), liaisons = {}, stages = {} }
  for i, s in ipairs(d.stages) do
    local pts, name = line(s.points), tostring(s.name or '')
    if #pts < 2 then return nil, name .. ': a stage needs a start and a finish.' end
    local m, own = s.marks or {}, {}
    for _, p in ipairs(type(m.own) == 'table' and m.own or {}) do own[#own + 1] = xy(p) end
    r.stages[i] = { name = name, points = pts, vias = line(s.vias), snap = s.snap,
      marks = { startAt = xy(m.startAt), finishAt = xy(m.finishAt), stopAt = xy(m.stopAt), tcAt = xy(m.tcAt), own = own } }
  end
  for _, l in ipairs(type(d.links) == 'table' and d.links or {}) do
    local pts, vias = line(l.points), line(l.vias)
    if #pts >= 2 and #vias >= 2 then r.liaisons[#r.liaisons + 1] = { points = pts, vias = vias } end
  end
  return kml.write(r)
end

-- the file to save under: d.file when this very rally came from a file of the creator's, else a new one from its name.
-- A KML that is not the creator's is never written over. exists(path), read(path)
function M.fileFor(d, dir, exists, read)
  local function ours(p) local t = read(p) return t and t:find(kml.CREATOR, 1, true) ~= nil end
  local f = type(d.file) == 'string' and d.file or nil
  if f and f:sub(1, #dir) == dir and not f:find('..', 1, true) and f:lower():match('%.kml$') and exists(f) and ours(f) then return f end
  local base = tostring(d.name or ''):gsub('[%c/\\:*?"<>|%.]+', ' '):gsub('%s+', ' '):gsub('^ ', ''):gsub(' $', ''):sub(1, 60)
  if base == '' then base = 'My rally' end
  local p, n = dir .. base .. '.kml', 1
  while exists(p) do n = n + 1 p = dir .. base .. ' ' .. n .. '.kml' end
  return p
end

------------------------------------------------------------------------------------------
-- roads

local FIRST_ID = 7300000               -- (BeamNG.Earth's GPS counts its own from 1)
local id = FIRST_ID

function M.route(la0, lo0, la1, lo1)
  local core = rawget(_G, 'beamngEarth_core')
  if not (core and core.requestRoute and core.takeRoute) then return { error = 'BeamNG.Earth is not loaded' } end
  id = id + 1
  if not core.requestRoute(id, tonumber(la0), tonumber(lo0), tonumber(la1), tonumber(lo1), nil, nil) then
    return { error = 'Not connected to the BeamNG.Earth app' }
  end
  return { id = id }
end

-- nil while waiting
function M.routeResult(n)
  local core = rawget(_G, 'beamngEarth_core')
  local r = core and core.takeRoute and core.takeRoute(tonumber(n))
  if not r then return nil end
  if r.error or not r.points or #r.points < 2 then return { error = r.error or 'no road' } end
  return { points = r.points, dist = r.dist, dur = r.dur }
end

return M
