-- Earth Rally: drive a KML's special stages and the road sections between them in BeamNG.Earth.
-- An add-on: it only uses BeamNG.Earth's modding API (beamngEarth_api) and the game's own systems.
-- Pure parts: kml.lua (reading), logic.lua (itinerary, geometry, rules), notes.lua (corners). codriver.lua reads the notes
-- with BeamNG's rally mode. This file: the game.
-- A stage goes as in that mode: time control, start line, flying finish, stop control.
local M = {}
M.dependencies = { 'ui_imgui' }
local TAG = 'earthRally'
local kml = require('earthRally/kml')
local logic = require('earthRally/logic')
local notes = require('earthRally/notes').use(logic)
local codriver = require('earthRally/codriver')
local props = require('earthRally/props')
local network = require('earthRally/network')
local roadbook = require('earthRally/roadbook').use(logic)
local roadbookui = require('earthRally/roadbookui')
local zones = require('earthRally/zones')
local scenario = require('earthRally/scenario')
local creator = require('earthRally/creator').use(kml, logic)
local im = ui_imgui

local DIR = '/earthRally/'                  -- in the game's user folder: the player's KML files
local PROGRESS = DIR .. 'progress/'
local SETTINGS = DIR .. 'settings.json'
local NEEDED = { 'pose', 'teleport', 'gpsRoute', 'routeGeometry', 'transform', 'towns', 'loadedBuildings' }

local CONTROL_M = 45                        -- this near the end of a road section is there (service, finish)
local TC_M, STOP_M = 120, 250               -- the time control before the start line, the stop control after the finish
local ZONE_M = 25                           -- a control zone: from its yellow board to its red one
local AT_CONTROL_M = 20                     -- this near the time control is clocked in
local LOOK_M = 600                          -- how near before the road there is loaded
local FINISH_ENTRY_M, END_OF_AREA_M = 100, 50
local PARC_X, PARC_Y = 6.5, 13              -- the parc ferme: half its width, its depth
local PARC_FREE_M = 11                      -- no house or tree this near its middle
local PARC_WAIT_S = 20                      -- longest wait for the houses of the town
local STOPPED = 0.3                         -- m/s
local PLAN_WAIT_S = 30                      -- longest wait for a planned route
local COUNTDOWN_S = 10
local BEHIND_LINE_M = 4                     -- the car's centre behind the start line

local opts = { checkpointM = 2000, margin = 1.15, service = true, traffic = true, notes = true, early = true, window = true, roadbook = true, zones = true }
local files, listError = {}, nil
local rally, items = nil, nil               -- the chosen KML and its itinerary
local run = nil                             -- the rally being driven
local job = nil                             -- placing the car: { at, dir, reset, done, sent }
local flash = nil                           -- the big text: { text, left, color }
local markers = {}
local trafficHeld, trafficOurs = nil, false
local winOpen, bookOpen = im.BoolPtr(true), im.BoolPtr(true)
local slow = 0
local zonesBroken = false
local creatorOn = false                     -- its page is open: our windows out of its way
local fromMenu = nil                        -- a scenario on its way: { file, wait, asked }

local function api()
  local a = rawget(_G, 'beamngEarth_api')
  return a and a.has and a or nil
end
local function player() return getPlayerVehicle(0) end
local function say(text, seconds, color) flash = { text = text, left = seconds or 3, color = color } end
local function sound(ev) pcall(function() Engine.Audio.playOnce('AudioGui', ev) end) end
local function warn(text) log('W', TAG, text) end

------------------------------------------------------------------------------------------
-- files

local function saveSettings() jsonWriteFile(SETTINGS, opts, true) end

local function progressFile(file) return PROGRESS .. file:match('([^/]+)$'):gsub('%.[kK][mM][lL]$', '') .. '.json' end

local function listFiles()
  files = {}
  if not FS:directoryExists(DIR) then FS:directoryCreate(DIR) end
  for _, f in ipairs(FS:findFiles(DIR, '*.kml', -1, false, false)) do files[#files + 1] = f end
  table.sort(files)
  local list = {}
  for _, f in ipairs(files) do
    local ok, doc = pcall(kml.parse, readFile(f) or '')
    local r = ok and doc and logic.read(doc)
    if r then
      local its = logic.itinerary(r, { service = opts.service })
      list[#list + 1] = { file = f, name = r.name, text = scenario.describe(r, its, logic) }
    end
  end
  local ok, err = pcall(scenario.sync, list)
  if not ok then warn('scenarios: ' .. tostring(err)) end
end

local function openRally(file)
  rally, items, listError = nil, nil, nil
  local doc, why = kml.parse(readFile(file))
  local r = nil
  if doc then r, why = logic.read(doc) end
  if not r then
    listError = file:match('([^/]+)$') .. ': ' .. tostring(why)
    return false, listError
  end
  r.file = file
  local saved = jsonReadFile(progressFile(file)) or {}
  r.best = saved.best or {}
  r.saved = saved.run
  r.parc = r.parc or saved.parc
  rally, items = r, logic.itinerary(r, { service = opts.service })
  return true
end

local function save()
  if not rally then return end
  local s = nil
  if run then s = { idx = run.idx, count = #items, service = opts.service, results = run.results, penalty = run.penalty, stageTime = run.stageTime } end
  jsonWriteFile(progressFile(rally.file), { best = rally.best, run = s, parc = rally.parc }, true)
  rally.saved = s
end

------------------------------------------------------------------------------------------
-- places in the game

-- The road at a latitude / longitude: position, direction (unit, along the edge), radius. Without a road within 30 m:
-- the ground there, and no direction. nil when neither is loaded.
local function roadAt(lat, lon)
  local a = api()
  local x, y = a.toGame(lat, lon)
  if not x then return nil end
  local z = a.groundHeight and a.groundHeight(x, y)
  if not z then
    local p = a.pose()
    if not p or (p.x - x) ^ 2 + (p.y - y) ^ 2 > 200 ^ 2 then return nil end
    z = p.z
  end
  local pos = vec3(x, y, z)
  local ok, n1, n2, dist = pcall(map.findClosestRoad, pos, 40)
  if ok and n1 and dist and dist < 30 then
    local nodes = map.getMap().nodes
    local p1, p2 = nodes[n1].pos, nodes[n2].pos
    local t = clamp(pos:xnormOnLine(p1, p2), 0, 1)
    local dir = p2 - p1
    if dir:length() > 0.1 then
      return p1 + dir * t, dir:normalized(), lerp(nodes[n1].radius, nodes[n2].radius, t)
    end
  end
  return pos
end

-- a true-north direction (unit east, north) at a place, in the game's frame
local function gameDir(lat, lon, dx, dy)
  local a = api()
  local k = logic.M_PER_DEG
  local x0, y0 = a.toGame(lat, lon)
  local x1, y1 = a.toGame(lat + dy * 10 / k, lon + dx * 10 / (k * math.cos(math.rad(lat))))
  if not x0 or not x1 then return nil end
  return vec3(x1 - x0, y1 - y0, 0):normalized()
end

-- a game position and direction as a gate (latitude, longitude, true-north direction)
local function toGate(pos, dir)
  local a = api()
  local la, lo = a.toGeo(pos.x, pos.y, pos.z)
  local lb, lp = a.toGeo(pos.x + dir.x * 10, pos.y + dir.y * 10, pos.z)
  if not la or not lb then return nil end
  local x, y = logic.local2(la, lo, lb, lp)
  local L = math.sqrt(x * x + y * y)
  return { lat = la, lon = lo, dx = x / L, dy = y / L, s = 0 }
end

-- the road graph's neighbours of each node, both ways (the game stores a link at one end only)
local adjacency, adjacencyOf = nil, nil
local graphs = 0            -- the road graphs so far: a new one may come in the very same table
local function neighbours()
  local nodes = map.getMap().nodes
  if adjacencyOf ~= nodes or not adjacency then
    adjacency, adjacencyOf = {}, nodes
    for id, n in pairs(nodes) do
      for to in pairs(n.links) do
        if nodes[to] then
          adjacency[id] = adjacency[id] or {}
          adjacency[to] = adjacency[to] or {}
          adjacency[id][to], adjacency[to][id] = true, true
        end
      end
    end
  end
  return adjacency, nodes
end

props.init(function(at)            -- the place of a group of props, its direction, the road's half width
  local pos, _, radius = roadAt(at.lat, at.lon)
  if not pos then return nil end
  if at.s == 0 and not at.on then      -- (a place found on the graph, or off the roads: exactly there)
    local x, y = api().toGame(at.lat, at.lon)
    pos = vec3(x, y, pos.z)
  end
  return pos, gameDir(at.lat, at.lon, at.dx, at.dy), radius
end)

-- on from node `to`, come from node `from` at pos going `along`, `dist` metres, straight on at the junctions: the
-- place, the direction, the metres walked and the places passed
local function onwards(from, to, pos, along, dist)
  local adj, nodes = neighbours()
  local walked, path = 0, {}
  for _ = 1, 400 do
    local step = nodes[to].pos - pos
    local L = step:length()
    if L > 0.05 then along = step / L end
    if walked + L >= dist then return pos + along * (dist - walked), along, dist, path end
    walked, pos = walked + L, vec3(nodes[to].pos)
    path[#path + 1] = pos
    local best, bestDot = nil, 0.2
    for id in pairs(adj[to] or {}) do
      if id ~= from then
        local d = nodes[id].pos - pos
        local dot = d:length() > 0.05 and d:normalized():dot(along) or 0
        if dot > bestDot then best, bestDot = id, dot end
      end
    end
    if not best then break end
    from, to = to, best
  end
  return pos, along, walked, path
end

-- The place `dist` metres on along the road from { lat, lon } towards (dx, dy) from true north; shorter when the road
-- ends. A gate, the metres walked and the way there as { lat, lon } points, or nil while the road there is not loaded.
local function walk(at, dx, dy, dist)
  local pos, along = roadAt(at[1], at[2])
  local want = gameDir(at[1], at[2], dx, dy)
  if not (pos and along and want) then return nil end
  local nodes = map.getMap().nodes
  local n1, n2 = map.findClosestRoad(pos, 10)
  if not n1 or not nodes[n1] or not nodes[n2] then return nil end
  local from, to = n1, n2
  if along:dot(want) < 0 then along = -along end
  if (nodes[n2].pos - nodes[n1].pos):dot(along) < 0 then from, to = n2, n1 end
  local p, d, walked, path = onwards(from, to, pos, along, dist)
  local g, way = toGate(p, d), {}
  for _, q in ipairs(path) do
    local la, lo = api().toGeo(q.x, q.y, q.z)
    if la then way[#way + 1] = { la, lo } end
  end
  if g then way[#way + 1] = { g.lat, g.lon } end
  return g, walked, way
end

-- the front of the car (what crosses the lines): latitude, longitude
local function front()
  local veh = player()
  if not veh then return nil end
  local ok, p = pcall(require('/lua/ge/extensions/gameplay/rally/util').getVehFrontCenter, veh:getId())
  if not ok or not p then p = veh:getPosition() end
  return api().toGeo(p.x, p.y, p.z)
end

local function freeze(on)
  local veh = player()
  if veh then core_vehicleBridge.executeAction(veh, 'setFreeze', on) end
end

-- Puts the car at { lat, lon } on the road, facing dir ({ dx, dy } from true north; nil: along the road). Teleports the
-- world there first when it is far. reset: repaired too. exact: at that very place, not on the nearest road. done() runs once it stands there.
local function place(at, dir, reset, done, exact)
  job = { at = at, dir = dir, reset = reset, done = done, exact = exact, wait = 0 }
end

local function updateJob(dt)
  local a = api()
  local p = a.pose()
  job.wait = job.wait + dt
  if job.placed then
    if job.wait > 1 then
      local done = job.done
      job = nil
      if done then done() end
    end
    return
  end
  if not a.ready() or not p then return end
  if logic.dist({ p.lat, p.lon }, job.at) > 400 then
    if job.sent and job.wait < 60 then return end
    local ok, why = a.teleport(job.at[1], job.at[2], rally and rally.name)
    if ok then job.sent, job.wait = true, 0
    else
      say(tostring(why), 5)
      job = nil
      if run then run.idle = true end
    end
    return
  end
  if job.sent and job.wait < 2 then return end        -- BeamNG.Earth's own set-down first
  local veh = player()
  if not veh then return end
  local pos, along
  if job.exact then            -- there, on a road or not
    local x, y = a.toGame(job.at[1], job.at[2])
    local z = x and a.groundHeight(x, y)
    if z then pos, along = vec3(x, y, z), gameDir(job.at[1], job.at[2], job.dir[1], job.dir[2]) end
  else pos, along = roadAt(job.at[1], job.at[2]) end
  if not (pos and along) and job.wait < 15 then return end       -- the road graph comes a little after the ground
  if not pos then pos = vec3(p.x, p.y, p.z) end
  local dir = job.dir and gameDir(job.at[1], job.at[2], job.dir[1], job.dir[2]) or along
  if along and dir then dir = along:dot(dir) < 0 and -along or along end
  dir = dir or veh:getDirectionVector()
  spawn.safeTeleport(veh, pos + vec3(0, 0, 0.3), quatFromDir(dir, vec3(0, 0, 1)), nil, nil, nil, nil, job.reset == true)
  job.placed, job.wait = true, 0
end

------------------------------------------------------------------------------------------
-- markers: always recomputed from latitude and longitude, the game's origin moves

local function clearMarkers()
  for _, m in pairs(markers) do pcall(m.obj.clearMarkers, m.obj) end
  markers = {}
end

local function setMarker(slot, g, mode)
  local m = markers[slot]
  if not g then
    if m then pcall(m.obj.clearMarkers, m.obj) markers[slot] = nil end
    return
  end
  local pos, _, radius = roadAt(g.lat, g.lon)
  if not pos then return end
  local normal = g.dx and gameDir(g.lat, g.lon, g.dx, g.dy) or nil
  if not m then
    m = { obj = require('scenario/race_marker').createRaceMarker(true) }
    markers[slot] = m
  end
  m.obj:setToCheckpoint({ pos = pos, radius = math.max(3.5, (radius or 4) + 0.5), normal = normal })
  if m.mode ~= mode or m.gate ~= g then m.obj:setMode(mode) end
  m.mode, m.gate = mode, g
end

local function refreshMarkers()
  local st = run and run.stage
  local it = run and items[run.idx]
  local g1, m1, g2, m2 = nil, nil, nil, nil          -- (the start, the finish and the controls have their boards)
  if st and st.phase == 'running' then
    if st.next < #st.gates then g1, m1 = st.gates[st.next], 'default' end
    if st.next + 1 < #st.gates then g2, m2 = st.gates[st.next + 1], 'next' end
  elseif it and it.kind == 'liaison' then
    run.finishAt = run.finishAt or { lat = it.to[1], lon = it.to[2] }
    if not run.control and items[run.idx + 1].kind ~= 'stage' then g1, m1 = run.finishAt, 'lap' end
  end
  setMarker(1, g1, m1)
  setMarker(2, g2, m2)
end

------------------------------------------------------------------------------------------
-- traffic: on the road sections, none on the closed roads of a stage

local function trafficOn()
  local gt = gameplay_traffic
  if not opts.traffic or not gt then return end
  if gt.getState() == 'off' then
    trafficOurs = true
    pcall(gt.setupTraffic, -1, {})
  end
end

-- The game's traffic keeps the road graph's table from when it started or last moved a car. BeamNG.Earth brings a new
-- graph as one drives, and with no car on the road (a stage) the old one stays: an error on every frame. So the traffic
-- is handed the new graph each time, and does not look at the graph at all during a stage.
function M.onNavgraphReloaded()
  adjacency = nil
  graphs = graphs + 1
  local gt = gameplay_traffic
  if run and gt and gt.getState() == 'on' and gt.onTrafficStarted then pcall(gt.onTrafficStarted) end
end

local function updateTraffic()
  local gt = gameplay_traffic
  if not gt or gt.getState() ~= 'on' then return end
  local it = run and items[run.idx]
  local closed = it and it.kind == 'stage'
  local now = gt.getTrafficVars().activeAmount
  if closed and now ~= 0 then
    trafficHeld = now
    gt.setTrafficVars({ enableDynamicValues = false })
    gt.setActiveAmount(0)
  elseif not closed and trafficHeld then
    if gt.onTrafficStarted then pcall(gt.onTrafficStarted) end
    gt.setTrafficVars({ enableDynamicValues = true })
    gt.setActiveAmount(trafficHeld)
    trafficHeld = nil
  end
end

local function trafficOff()
  if trafficOurs and gameplay_traffic then pcall(gameplay_traffic.deleteVehicles) end
  trafficOurs = false
end

------------------------------------------------------------------------------------------
-- the rally

local enter

local function firstPoint(it)
  if it.kind == 'stage' then
    local st = rally.stages[it.stage]
    local p = st.road or st.points
    return p[1], { logic.dirAt(p, logic.cumulative(p), 0) }
  end
  return { it.lat, it.lon }
end

local function lastPoint(it)
  if it.kind == 'stage' then
    local st = rally.stages[it.stage]
    local p = st.road or st.points
    local cum = logic.cumulative(p)
    return p[#p], { logic.dirAt(p, cum, cum[#cum]) }
  end
  return { it.lat, it.lon }
end

local function advance()
  run.idx = run.idx + 1
  save()
  enter()
end

-- through these points, the first left out (the car is there)
local function routeThrough(pts, name)
  local q = logic.pick(pts, logic.MAX_STOPS + 1)
  table.remove(q, 1)
  local list = {}
  for i, p in ipairs(q) do list[i] = { lat = p[1], lon = p[2] } end
  list[#list].name = name
  local ok, why = api().gpsSetRoute(list)
  if not ok then warn('GPS: ' .. tostring(why)) end
  return ok
end

local function planLiaison(it)
  if it.via then routeThrough(it.via, it.toName)
  else api().gpsSetRoute({ { lat = it.to[1], lon = it.to[2], name = it.toName } }) end
end

local function planStage(st)
  local list = {}
  for i, p in ipairs(logic.pick(st.points, logic.MAX_STOPS)) do list[i] = { lat = p[1], lon = p[2] } end
  return api().gpsSetRoute(list)
end

-- the next stage's road first, when the KML only sketches it: the traffic is kept off it on the way there
local function startLiaison(it)
  local nxt = items[run.idx + 1]
  local st = nxt and nxt.kind == 'stage' and rally.stages[nxt.stage]
  run.liaison = { phase = 'planning', wait = 0, t = 0 }
  if st and st.sparse and not st.road and planStage(st) then run.liaison.first = st
  else planLiaison(it) end
end

function enter()
  run.stage, run.liaison, run.control, run.finishAt, run.idle = nil, nil, nil, nil, nil
  local it = items[run.idx]
  zones.clear()
  if it.kind ~= 'stage' then props.retire() end
  if it.kind == 'liaison' then startLiaison(it)
  elseif it.kind == 'finish' then
    run.finished = true
    api().gpsClear()
    say('RALLY FINISHED', 6)
    rally.saved = nil
    jsonWriteFile(progressFile(rally.file), { best = rally.best, parc = rally.parc }, true)
  elseif it.kind == 'stage' then
    say('SS' .. it.n .. '  ' .. it.name, 4)
    M.prepareStage()
  end
  refreshMarkers()
end

-- the gates of a stage: start line, checkpoints, flying finish
local function buildGates(st)
  local pts = st.road or st.points
  local cum = logic.cumulative(pts)
  local gates = { logic.gate(pts, cum, 0) }
  for _, s in ipairs(logic.checkpoints(pts, cum, opts.checkpointM, st.own)) do gates[#gates + 1] = logic.gate(pts, cum, s) end
  gates[#gates + 1] = logic.gate(pts, cum, cum[#cum])
  return gates, cum[#cum]
end

local function resetStage(s)
  s.next, s.splits, s.missed, s.t, s.last, s.split = 1, {}, 0, 0, nil, nil
  s.pos, s.still, s.falseStart, s.stop = 0, 0, false, nil
end

-- the road is known: gates, pacenotes, and the way there on the GPS
local function stageReady(s, st)
  s.pts = st.road or st.points
  s.cum = logic.cumulative(s.pts)
  s.gates, s.length = buildGates(st)
  resetStage(s)
  if opts.notes then
    st.notes = st.notes or notes.build(s.pts)
    if not codriver.setNotes(st.notes) then s.note = 'No co-driver: ' .. tostring(codriver.error) end
  end
  s.phase = 'toStart'
  api().gpsClear()             -- a stage is driven by its pacenotes
  local L = props.LAYOUT
  props.set('start', s.gates[1], L.start)
  props.set('finishEntry', logic.gate(s.pts, s.cum, math.max(0, s.length - FINISH_ENTRY_M)), L.finishEntry)
  props.set('finish', s.gates[#s.gates], L.finish)
  s.closed, s.closedAt, s.wayIn, s.wayOut = {}, nil, nil, nil
  refreshMarkers()
end

-- At the time control (or put on the start line). A stage the KML only sketches gets its road from the route planner.
function M.prepareStage(placed)
  local it = items[run.idx]
  local st = rally.stages[it.stage]
  local s = { phase = 'road', t = 0, wait = 0, placed = placed or run.placed }
  run.placed = nil
  run.stage = s
  if st.sparse and not st.road then
    planStage(st)
  else stageReady(s, st) end
end

local function updateRoad(s, dt)
  s.wait = s.wait + dt
  local st = rally.stages[items[run.idx].stage]
  local r = api().gpsRoute()
  if r then
    local road, why = logic.fitRoute(r.points, st.points)
    if road then
      st.road = road
      stageReady(s, st)
      if s.placed then M.startStage() end        -- the road's start line, not the sketch's
      return
    end
    warn(st.name .. ': ' .. tostring(why))
    s.wait = PLAN_WAIT_S
  end
  if s.wait >= PLAN_WAIT_S then
    st.sparse = false
    s.note = 'No road found for this stage: using the straight lines of the KML.'
    stageReady(s, st)
  end
end

-- put on the start line (also: again, from anywhere on the stage)
function M.startStage()
  local s = run and run.stage
  if not (s and s.gates) or job then return end
  local g = s.gates[1]
  local k = logic.M_PER_DEG
  local at = { g.lat - g.dy * BEHIND_LINE_M / k, g.lon - g.dx * BEHIND_LINE_M / (k * math.cos(math.rad(g.lat))) }
  place(at, { g.dx, g.dy }, false, function() M.prepareStage(true) end)
end

function M.ready()         -- "start the countdown", when the car was put on the line
  local s = run and run.stage
  if s and s.phase == 'toStart' then s.placed = false end
end

local function finishStage(it, s)
  local st = rally.stages[it.stage]
  local pen = s.missed * logic.MISSED_S + (s.falseStart and logic.FALSE_START_S or 0)
  run.stageTime = run.stageTime + s.t
  run.penalty = run.penalty + pen
  local best = rally.best[st.name]
  run.results[#run.results + 1] = { kind = 'stage', n = it.n, name = it.name, time = s.t, missed = s.missed, penalty = pen,
    falseStart = s.falseStart, diff = best and s.t - best.time or nil }
  if s.missed == 0 and (not best or s.t < best.time) then rally.best[st.name] = { time = s.t, splits = s.splits } end
  codriver.stop()
  say('SS' .. it.n .. '  ' .. logic.fmt(s.t, true), 5)
  advance()
end

-- the clock on the start tree (the game's own: gameplay_rallyStartClock)
local function startClock(state, left)
  if not gameplay_rallyStartClock then extensions.load('gameplay_rallyStartClock') end
  local c = gameplay_rallyStartClock
  if c and c.onRallyDataUpdated then
    pcall(c.onRallyDataUpdated, { activeState = state, startClockCountdownData = { timeUntilLaunch = left, state = left <= 0 and 'launched' or 'countdown' } })
  end
end

local function voiceOr(name, ev) if not (opts.notes and codriver.say(name)) then sound(ev) end end

-- the car's front relative to the start line, its speed
local function updateToStart(s, dt, lat, lon, speed)
  local along, side = logic.relative(s.gates[1], lat, lon)
  s.along = along
  s.staged = along > -3.5 and along < 0.5 and math.abs(side) < 10
  s.still = s.staged and speed < STOPPED and s.still + dt or 0
  if s.still > 1.5 and not s.placed then
    s.phase, s.left, s.along0 = 'countdown', COUNTDOWN_S, along
    codriver.start()
    if opts.notes then codriver.say('warningSeconds10') end
  end
end

local function updateCountdown(s, dt, lat, lon)
  local before = math.ceil(s.left)
  s.left = s.left - dt
  startClock('countdown', math.max(0, s.left))
  local n = math.ceil(s.left)
  if not s.falseStart and s.left > 0 and logic.relative(s.gates[1], lat, lon) - s.along0 > 1 then
    s.falseStart = true
    if opts.notes then codriver.say('falseStart') end
    say('FALSE START  +' .. logic.FALSE_START_S .. ' s', 3)
  end
  if n <= 0 then
    s.phase, s.t, s.next = 'running', 0, 2
    voiceOr('countdowngo', 'event:UI_CountdownGo')
    say('GO', 1.5)
    refreshMarkers()
  elseif n ~= before and n <= 5 then
    voiceOr('countdown' .. n, 'event:UI_Countdown1')
    say(tostring(n), 1.2)
  end
end

-- where the car is along the stage: near where it was, else anywhere (put back on the road)
local function follow(s, lat, lon)
  local at, off = logic.project(s.pts, s.cum, lat, lon, s.pos - 60, s.pos + 250)
  if off > 60 then
    local at2, off2 = logic.project(s.pts, s.cum, lat, lon)
    if off2 < 30 then at, off = at2, off2 end
  end
  if off <= 60 then s.pos = at end
  s.off = off
end

local function updateRunning(it, s, dt, lat, lon, speed)
  s.t = s.t + dt
  follow(s, lat, lon)
  codriver.drive(s.pos, speed)
  local q = s.last
  s.last = { lat, lon }
  if not q or (q[1] == lat and q[2] == lon) then return end
  -- one gate may be missed (a penalty), not two in a row: that is a short cut, or another part of the stage close by
  for k = s.next, math.min(#s.gates, s.next + 1) do
    local f = logic.crossed(s.gates[k], q[1], q[2], lat, lon)
    if f then
      local t = s.t - dt * (1 - f)
      s.missed = s.missed + (k - s.next)
      local key = tostring(math.floor(s.gates[k].s))      -- (by distance: the spacing is a setting)
      s.splits[key] = t
      local best = rally.best[rally.stages[it.stage].name]
      local b = best and best.splits and best.splits[key]
      sound('event:UI_Checkpoint')
      s.next = k + 1
      if k == #s.gates then
        s.t, s.phase, s.still = t, 'stop', 0
        say('FINISH  ' .. logic.fmt(t, true), 5)
        if opts.notes then codriver.phrase('toStop') end
      else
        s.split = { k = k - 1, t = t, diff = b and t - b or nil }
        say(logic.fmt(t, true) .. (b and string.format('  %+.1f', t - b) or ''), 3)
      end
      refreshMarkers()
      return
    end
  end
end

-- after the flying finish: the time is given at the stop control, to a car that has stopped there (or after it)
local function updateStop(it, s, dt, lat, lon, speed)
  local after = logic.relative(s.gates[#s.gates], lat, lon)
  local at = true
  if s.stop then
    local along = logic.relative(s.stop, lat, lon)
    s.toStop = logic.dist({ lat, lon }, { s.stop.lat, s.stop.lon })
    at = s.toStop < 12 or (along > 0 and s.toStop < 150)
  else at = math.abs(after) > 20 end
  s.still = at and speed < STOPPED and s.still + dt or 0
  if s.still > 1.5 then finishStage(it, s) end
end

local function updateStage(it, s, dt)
  if s.phase == 'road' then return updateRoad(s, dt) end
  local lat, lon = front()
  local p = api().pose()
  if not (lat and p) then return end
  if s.phase == 'toStart' then updateToStart(s, dt, lat, lon, p.speed)
  elseif s.phase == 'countdown' then updateCountdown(s, dt, lat, lon)
  elseif s.phase == 'running' then updateRunning(it, s, dt, lat, lon, p.speed)
  elseif s.phase == 'stop' then updateStop(it, s, dt, lat, lon, p.speed) end
end

-- Once a second: the controls, when the road round them is loaded. The time control goes before the start line, the
-- stop control after the finish (the KML's own points when it has them). The GPS leads to them, not to the line: a car
-- that brakes for its destination must not stop on the finish line.
local function findControls()
  local it, a = items[run.idx], api()
  local p = a.pose()
  if not p then return end
  local here = { p.lat, p.lon }
  local l, s = run.liaison, run.stage
  local after = items[run.idx + 1]
  if l and after and after.kind == 'finish' and rally.parc and rally.parc.dx and after.lat == rally.parc.lat
    and logic.dist(here, { after.lat, after.lon }) < LOOK_M then
    props.set('parc', rally.parc, props.parc(PARC_X, PARC_Y), PARC_X)
  end
  if l and not run.control and items[run.idx + 1] and items[run.idx + 1].kind == 'stage' then
    local st = rally.stages[items[run.idx + 1].stage]
    local pts = st.road or st.points
    if st.tcAt then run.control = { lat = st.tcAt[1], lon = st.tcAt[2] }
    elseif logic.dist(here, pts[1]) < LOOK_M then
      local dx, dy = logic.dirAt(pts, logic.cumulative(pts), 0)
      local g, walked = walk(pts[1], -dx, -dy, TC_M)
      if g and walked >= 40 then run.control = { lat = g.lat, lon = g.lon, dx = -g.dx, dy = -g.dy } end
    end
    if run.control then             -- (on every look: the boards are there once)
      local dx, dy = logic.dirAt(pts, logic.cumulative(pts), 0)
      if not run.control.dx then run.control.dx, run.control.dy = dx, dy end
      props.set('timeControl', run.control, props.LAYOUT.timeControl)
      props.set('start', { lat = pts[1][1], lon = pts[1][2], dx = dx, dy = dy }, props.LAYOUT.start)
    end
    if run.control and l.phase == 'driving' and logic.dist(here, { run.control.lat, run.control.lon }) > 60 then
      -- (by the points still ahead: without them the GPS might take the stage's own road)
      local g, list = a.gps(), {}
      for i, w in ipairs(g and g.waypoints or {}) do list[i] = { lat = w.lat, lon = w.lon, name = w.name } end
      list[#list + 1] = { lat = run.control.lat, lon = run.control.lon, name = 'Time control' }
      a.gpsSetRoute(list)
    end
  elseif s and not s.stop and (s.phase == 'running' or s.phase == 'stop') then
    local st = rally.stages[it.stage]
    local fin = s.gates[#s.gates]
    if st.stopAt then
      local dx, dy = logic.local2(fin.lat, fin.lon, st.stopAt[1], st.stopAt[2])
      local L = math.max(math.sqrt(dx * dx + dy * dy), 1)
      s.stop = { lat = st.stopAt[1], lon = st.stopAt[2], dx = dx / L, dy = dy / L }
    elseif s.length - s.pos < LOOK_M then
      local g, walked, way = walk({ fin.lat, fin.lon }, fin.dx, fin.dy, STOP_M)
      if g and walked >= 40 then s.stop, s.tail = g, way end
    end
    if s.stop then
      props.set('stop', s.stop, props.LAYOUT.stop)
      local e = walk({ s.stop.lat, s.stop.lon }, s.stop.dx, s.stop.dy, END_OF_AREA_M)
      if e then props.set('endOfArea', e, props.LAYOUT.endOfArea) end
    end
  end
end

-- { { lat, lon }... } as a line in the game's frame now
local function gameLine(pts)
  local out, a = {}, api()
  for _, p in ipairs(pts or {}) do
    local x, y = a.toGame(p[1], p[2])
    if x then out[#out + 1] = { x, y } end
  end
  return network.line(out)
end

-- Closes the roads that join the stage near the car: at each junction on it, the ways that leave its road, where the
-- tape and the barriers are clear of all of it. Those on from the finish wait until the way to the stop control is
-- known; the way in from the time control and the way out after the stop control stay open.
local function closeRoads()
  local s = run.stage
  if not (s and s.gates and s.phase ~= 'stop') then return end
  local a = api()
  local p = a.pose()
  if not p then return end
  local adj, nodes = neighbours()
  local here = { p.lat, p.lon }
  local moved = not s.closedAt or logic.dist(here, s.closedAt) > 80
  if not moved and s.closedGraph == graphs and s.closedTail == s.tail then return end
  local start, fin = s.gates[1], s.gates[#s.gates]
  if not s.wayIn and logic.dist(here, { start.lat, start.lon }) < 300 then
    local g, _, way = walk({ start.lat, start.lon }, -start.dx, -start.dy, TC_M)
    if not g then return end                             -- (the road there is not loaded yet)
    s.wayIn = way
    table.insert(s.wayIn, 1, { start.lat, start.lon })
  end
  if s.tail and not s.wayOut then
    local g, _, way = walk({ s.stop.lat, s.stop.lon }, s.stop.dx, s.stop.dy, 2 * END_OF_AREA_M)
    if g then
      s.wayOut = way
      table.insert(s.wayOut, 1, { s.stop.lat, s.stop.lon })
    end
  end
  s.closedAt, s.closedGraph, s.closedTail = here, graphs, s.tail
  local pts = {}
  for i, q in ipairs(s.pts) do pts[i] = q end
  for _, q in ipairs(s.tail or {}) do pts[#pts + 1] = q end
  local stage, open = gameLine(pts), { gameLine(s.wayIn), gameLine(s.wayOut) }
  local all = { stage, open[1], open[2] }
  local on, _, own = network.build({ stage }, nodes, adj)
  local fx, fy = a.toGame(fin.lat, fin.lon)
  for id, at in pairs(on) do
    local n = nodes[id]
    local dx, dy = n.pos.x - p.x, n.pos.y - p.y
    local ends = s.tail and at > stage.length - 3
      or not s.tail and (n.pos.x - fx) ^ 2 + (n.pos.y - fy) ^ 2 < 30 * 30
    if dx * dx + dy * dy < 600 * 600 and not ends then
      for to in pairs(adj[id]) do
        local v = nodes[to].pos - n.pos
        local len = v:length()
        if len > 0.05 and not on[to] and not own[id .. '|' .. to] and not own[to .. '|' .. id] then
          v = v / len
          local look = onwards(id, to, vec3(n.pos), v, 15)
          if not network.nearAny(open, look.x, look.y, 5) then
            local r = clamp(nodes[to].radius, 2, 5.5)
            local list, half = props.closure(2 * r + 1)
            for m = 3, 48, 1.5 do
              local q, dir, walked = onwards(id, to, vec3(n.pos), v, m)
              if walked < m then break end                   -- (a dead end)
              local flat = vec3(dir.x, dir.y, 0):normalized()
              local clear = true
              for _, x in ipairs({ -half, -half / 2, 0, half / 2, half }) do
                for _, y in ipairs({ 0, 1.8 }) do
                  local cx, cy = q.x + flat.y * x + flat.x * y, q.y - flat.x * x + flat.y * y
                  if network.nearAny(all, cx, cy, n.radius + 1.5) then clear = false end
                end
              end
              if clear then
                local g = toGate(q, dir)
                for _, c in ipairs(g and s.closed or {}) do      -- (that road is closed there already)
                  local d = logic.dist({ c.lat, c.lon }, { g.lat, g.lon })
                  if d < 5 or d < 14 and c.dx * g.dx + c.dy * g.dy > 0.5 then g = nil break end
                end
                if g then
                  s.closed[#s.closed + 1] = g
                  props.set('closed ' .. #s.closed, g, list, r)
                end
                break
              end
            end
          end
        end
      end
    end
  end
end

-- The next stage is closed to the traffic while one drives to it, and the last one while one leaves it: the AI and the
-- places where cars appear avoid its road, and a car that is on it anyway is put elsewhere.
local shut = nil          -- { graph, idx, at, lines, links = { { link, its type }... }, back = the graph's own values }

local function reopen()
  if not shut then return end
  for _, l in ipairs(shut.links) do l[1].type = l[2] end
  if shut.graph == graphs and #shut.back > 0 and map.updateDrivabilities then map.updateDrivabilities(shut.back) end
  shut = nil
end

local function shutLines()
  local lines = {}
  local function add(it)
    local st = it and it.kind == 'stage' and rally.stages[it.stage]
    local pts = st and (st.road or not st.sparse and st.points)
    if not pts then return end
    local line = {}
    for i, q in ipairs(pts) do line[i] = q end
    local cum = logic.cumulative(pts)
    local dx, dy = logic.dirAt(pts, cum, 0)
    local _, _, way = walk(pts[1], -dx, -dy, TC_M)
    for _, q in ipairs(way or {}) do table.insert(line, 1, q) end
    dx, dy = logic.dirAt(pts, cum, cum[#cum])
    _, _, way = walk(pts[#pts], dx, dy, STOP_M)
    for _, q in ipairs(way or {}) do line[#line + 1] = q end
    lines[#lines + 1] = gameLine(line)
  end
  add(items[run.idx + 1])
  add(items[run.idx - 1])
  return lines
end

local function shutStages()
  local gt = gameplay_traffic
  local it = run and items[run.idx]
  if not (it and it.kind == 'liaison' and gt and gt.getState() == 'on') then return reopen() end
  local p = api().pose()
  if not p then return end
  local adj, nodes = neighbours()
  local nxt = items[run.idx + 1]
  local road = nxt and nxt.kind == 'stage' and rally.stages[nxt.stage].road
  if not shut or shut.graph ~= graphs or shut.idx ~= run.idx or shut.road ~= road or logic.dist({ p.lat, p.lon }, shut.at) > 200 then
    reopen()
    shut = { graph = graphs, idx = run.idx, road = road, at = { p.lat, p.lon }, lines = shutLines(), links = {}, back = {}, moved = {} }
    local _, own = network.build(shut.lines, nodes, adj)
    local graph, change = map.getGraphpath and map.getGraphpath().graph or {}, {}
    for _, e in ipairs(own) do
      local link = nodes[e[1]].links[e[2]] or nodes[e[2]].links[e[1]]
      shut.links[#shut.links + 1] = { link, link.type }
      link.type = 'private'                              -- no car is put here
      local edge = graph[e[1]] and graph[e[1]][e[2]]
      if edge then                                       -- nor chooses to drive here
        for _, v in ipairs({ e[1], e[2], edge.drivability }) do shut.back[#shut.back + 1] = v end
        for _, v in ipairs({ e[1], e[2], 1e-6 }) do change[#change + 1] = v end
      end
    end
    if #change > 0 and map.updateDrivabilities then map.updateDrivabilities(change) end
  end
  if #shut.lines == 0 then return end
  local now = os.clock()
  for id, veh in pairs(gt.getTrafficData()) do
    if veh.isAi and be:getObjectActive(id) and now - (shut.moved[id] or -10) > 5 then
      local o = be:getObjectByID(id)
      local q = o and o:getPosition()
      if q and network.nearAny(shut.lines, q.x, q.y, 6) then
        shut.moved[id] = now
        pcall(gt.forceTeleport, id)
      end
    end
  end
end

local function clockIn(it, l)
  local pen, minutes = logic.controlPenalty(l.t, l.target, opts.early)
  run.penalty = run.penalty + pen
  run.results[#run.results + 1] = { kind = 'liaison', name = it.toName, time = l.t, target = l.target, penalty = pen, minutes = minutes }
  sound('event:UI_Checkpoint')
  say(pen == 0 and 'ON TIME' or string.format('%d min %s  +%d s', math.abs(minutes), minutes > 0 and 'LATE' or 'EARLY', pen), 4)
  advance()
end

-- waiting out the rest of the time before the time control
function M.wait()
  local l = run and run.liaison
  if l and l.near and l.t < l.target then l.t = l.target end
end

-- the road book of this road section: made once, from the first plan, as a printed one; the GPS may plan again
function M.openRoadbook(it, l, r)
  local nxt = items[run.idx + 1]
  local goal = { kind = 'place', name = it.toName }
  if nxt and nxt.kind == 'stage' then
    local st = rally.stages[nxt.stage]
    goal = { kind = 'control', name = 'Time control SS' .. nxt.n, before = TC_M }
    if st.tcAt and #r.points >= 2 then
      local cum = logic.cumulative(r.points)
      local s, off = logic.project(r.points, cum, st.tcAt[1], st.tcAt[2])
      if off < 60 then goal.before = cum[#cum] - s end
    end
  end
  local ok, b = pcall(roadbook.build, r, goal)
  if not ok then warn('road book: ' .. tostring(b)) end
  l.book = ok and b and { book = b, pos = 0, off = 0, next = roadbook.next(b, 0), title = 'Road section to ' .. it.toName, target = l.target } or nil
end

-- the other roads of the junctions just ahead, once the road graph there is loaded: thin lines in the tulip
local function findArms(b)
  local a = api()
  for i = b.next, math.min(#b.book.rows, b.next + 1) do
    local row = b.book.rows[i]
    if (row.kind == 'turn') and not row.arms and row.at - b.pos < 350 and row.armsGraph ~= graphs then
      row.armsGraph = graphs
      local x, y = a.toGame(row.lat, row.lon)
      local adj, nodes = neighbours()
      local best, bestD = nil, 15 * 15
      for id, n in pairs(x and nodes or {}) do
        local d = (n.pos.x - x) ^ 2 + (n.pos.y - y) ^ 2
        if d < bestD and adj[id] and tableSize(adj[id]) >= 3 then best, bestD = id, d end
      end
      if best then
        row.arms = {}
        for to in pairs(adj[best]) do
          local v = nodes[to].pos - nodes[best].pos
          local g = v:length() > 0.1 and toGate(nodes[best].pos, v:normalized())
          local deg = g and roadbook.wrap(roadbook.bearing(g.dx, g.dy) - row.into)
          -- (not the way in, nor the way out)
          if deg and math.abs(deg) < 155 and math.abs(roadbook.wrap(deg - row.turn)) > 22 then row.arms[#row.arms + 1] = deg end
        end
      end
    end
  end
end

local function updateRoadbook(l, dt)
  local b = l.book
  if not b then return end
  b.wait = (b.wait or 0) - dt
  if b.wait > 0 then return end
  b.wait = 0.2
  local p = api().pose()
  if not p then return end
  b.pos, b.off, b.next = roadbook.follow(b.book, b.pos, p.lat, p.lon)
  findArms(b)
end

-- The control zones on the road: from the yellow boards to the red ones before a stage, round the stop control after it,
-- and where a road section to the service or to the end arrives.
local function wayRound(g, back, on)
  local _, _, b = walk({ g.lat, g.lon }, -g.dx, -g.dy, back)
  local _, _, f = walk({ g.lat, g.lon }, g.dx, g.dy, on)
  if not b or not f then return nil end
  local way = {}
  for i = #b, 1, -1 do way[#way + 1] = b[i] end
  way[#way + 1] = { g.lat, g.lon }
  for _, q in ipairs(f) do way[#way + 1] = q end
  return way
end

local function halfWidth(g)
  local _, _, r = roadAt(g.lat, g.lon)
  return clamp(r or 3.5, 2.5, 8)
end

local function updateZones()
  if not opts.zones then return zones.clear() end
  local l, s = run.liaison, run.stage
  local nxt = items[run.idx + 1]
  local c = l and run.control
  if c and not zones.has('control') then
    local way = wayRound(c, ZONE_M, 1)
    if way then zones.set('control', way, halfWidth(c)) end
  elseif not c then zones.set('control', nil) end
  if s and s.stop then
    if not zones.has('stop') then
      local way = wayRound(s.stop, 12, 12)
      if way then zones.set('stop', way, halfWidth(s.stop)) end
    end
    zones.state('stop', 'stop', 'STOP')
  else zones.set('stop', nil) end
  local to = l and nxt and nxt.kind ~= 'stage' and run.finishAt
  if to and not zones.has('arrive') then
    local pos, dir = roadAt(to.lat, to.lon)
    local g = pos and dir and toGate(pos, dir)
    local way = g and wayRound(g, 15, 15)
    if way then zones.set('arrive', way, halfWidth(g)) end
    zones.state('arrive', 'info', l and nxt.name:upper() or nil)
  elseif not to then zones.set('arrive', nil) end
  zones.update(api())
end

local function updateLiaison(it, l, dt)
  if l.phase == 'planning' then
    l.wait = l.wait + dt
    local r = api().gpsRoute()
    if l.first then
      if not r and l.wait < PLAN_WAIT_S then return end
      l.first.road = r and logic.fitRoute(r.points, l.first.points) or nil     -- (nil: tried again at the stage)
      l.first, l.wait = nil, 0
      return planLiaison(it)
    end
    if r and r.dur and r.dur > 0 then l.dist, l.dur = r.dist, r.dur
    elseif l.wait >= PLAN_WAIT_S then l.dist, l.dur, l.guess = it.guessDist, it.guessDur, true
    else return end
    l.target = logic.targetTime(l.dur, opts.margin, 60)
    l.phase = 'driving'
    if r then M.openRoadbook(it, l, r) end
    say(string.format('%s: %.1f km in %s', it.toName, l.dist / 1000, logic.fmt(l.target)), 5)
    return
  end
  l.t = l.t + dt
  updateRoadbook(l, dt)
  local p = api().pose()
  if not p then return end
  local c = run.control
  local d = logic.dist({ p.lat, p.lon }, c and { c.lat, c.lon } or it.to)
  l.near = d < 300 and p.speed < 1
  if not c then
    if d < CONTROL_M then clockIn(it, l) end
    return
  end
  -- At the boards of a time control: too early, one may wait there for the minute; driving on past them clocks in.
  local past = c.dx and logic.relative(c, p.lat, p.lon) or 0
  local early = opts.early and l.t < l.target
  if past < -2 and d < 150 then l.came = true end          -- (a stop control may lie just past the next time control)
  l.inZone = l.came and past > -ZONE_M - 2 and d < 60
  local left = l.target - l.t
  zones.state('control', early and 'wait' or left > -60 and 'go' or 'stop', early and 'TIME CONTROL  WAIT ' .. logic.fmt(math.ceil(left))
    or left > -60 and 'TIME CONTROL  GO IN' or 'TIME CONTROL  LATE ' .. logic.fmt(-left))
  if l.inZone and not l.told then
    l.told = true
    if early then say('CONTROL ZONE  early: stop at the red boards', 4) else say('CONTROL ZONE', 2) end
  end
  if not early and d < (l.came and AT_CONTROL_M or 60) then clockIn(it, l)
  elseif l.came and past > 8 and past < 60 and d < 60 then clockIn(it, l) end
end

-- Room for the parc ferme by a road near the car: flat, open ground, its exit towards the road. The nearest such
-- place, as a gate (its exit), or nil.
local function parcSpot()
  local a = api()
  local p = a.pose()
  if not p then return nil end
  local adj, nodes = neighbours()
  local here, tries = vec3(p.x, p.y, 0), {}
  for id, n in pairs(nodes) do
    for to in pairs(adj[id] or {}) do
      local v = nodes[to].pos - n.pos
      local L = v:length()
      if id < to and L > 12 and L < 400 then
        for m = 6, L - 6, 12 do
          local c = n.pos + v * (m / L)
          local d = (vec3(c.x, c.y, 0) - here):length()
          if d < 450 then tries[#tries + 1] = { d = d, c = c, v = v / L, r = math.max(n.radius, nodes[to].radius) } end
        end
      end
    end
  end
  table.sort(tries, function(x, y) return x.d < y.d end)
  -- what stands there: the houses' boxes (their collision may come much later) and the trees, not the bushes
  local houses = a.loadedBuildings(p.x, p.y, 600, 2000) or {}
  local trees = {}
  for _, name in ipairs(scenetree.findClassObjects('Forest') or {}) do       -- (BeamNG.Earth has one for each tile)
    local f = scenetree.findObject(name)
    for _, it in ipairs(f and f:getData():getItemsCircle(vec3(p.x, p.y, p.z), 480) or {}) do
      if it:getSize().z > 3 then
        local q = it:getPosition()
        trees[#trees + 1] = { q.x, q.y }
      end
    end
  end
  local function free(c)
    for _, b in ipairs(houses) do
      local dx, dy = math.abs(c.x - b.x) - b.sizeX / 2, math.abs(c.y - b.y) - b.sizeY / 2
      if math.max(dx, dy) < PARC_FREE_M then return false end
    end
    for _, q in ipairs(trees) do
      if (c.x - q[1]) ^ 2 + (c.y - q[2]) ^ 2 < PARC_FREE_M ^ 2 then return false end
    end
    return true
  end
  for i = 1, math.min(#tries, 500) do
    local t = tries[i]
    for _, side in ipairs({ 1, -1 }) do
      local out = vec3(t.v.y, -t.v.x, 0):normalized() * side        -- away from the road
      local across = vec3(-out.y, out.x, 0)
      local exit = t.c + out * (t.r + 6)
      local lo, hi, ok = math.huge, -math.huge, free(exit + out * (PARC_Y / 2 - 1))
      for y = ok and -4 or 99, PARC_Y + 1, 3 do
        for x = -PARC_X - 1, PARC_X + 1, 2.5 do
          local q = exit + out * y + across * x
          local z, kind = a.groundHeight(q.x, q.y)
          if not z then ok = false break end
          lo, hi = math.min(lo, z), math.max(hi, z)
          if hi - lo > 1.0 or tostring(kind):find('water') then ok = false break end
          local hit = castRayStatic(vec3(q.x, q.y, z + 25), vec3(0, 0, -1), 24.4)      -- a house, a tree, a wall
          if hit < 24.4 then ok = false break end
        end
        if not ok then break end
      end
      if ok then
        local _, _, roadD = map.findClosestRoad(exit + out * (PARC_Y / 2), 40)
        if not roadD or roadD > PARC_Y / 2 + 3 then return toGate(exit, -out) end
      end
    end
  end
  return nil
end

local function showParc() props.set('parc', rally.parc, props.parc(PARC_X, PARC_Y), PARC_X) end

-- the car into the parc ferme, its place known
local function intoParc()
  local g = rally.parc
  local k = logic.M_PER_DEG
  showParc()
  place({ g.lat - g.dy * 5 / k, g.lon - g.dx * 5 / (k * math.cos(math.rad(g.lat))) }, { g.dx, g.dy }, false, nil, true)
end

-- in the town (or at the KML's point): room for the parc ferme is looked for once, then kept with the progress
local function enterParc()
  if rally.parc and rally.parc.dx then return intoParc() end
  run.parc = { wait = 0, still = 0, houses = -1 }
end

-- once the town's houses are there (their number is still for a few seconds)
local function updateParc(dt)
  local w, p = run.parc, api().pose()
  local before = math.floor(w.wait)
  w.wait = w.wait + dt
  if not p or math.floor(w.wait) == before then return end
  local n = #(api().loadedBuildings(p.x, p.y, 300, 2000) or {})
  if n == w.houses then w.still = w.still + 1 else w.houses, w.still = n, 0 end
  if w.wait < PARC_WAIT_S and (w.still < 4 or n == 0) then return end
  run.parc = nil
  local g = parcSpot()
  if not g then return warn('no room for the closed park: the car is on the road') end
  g.name = items[1].place
  g.at = rally.parc and (rally.parc.at or { rally.parc.lat, rally.parc.lon })      -- (where the KML has it: its road sections are known by that)
  rally.parc = g
  items = logic.itinerary(rally, { service = opts.service })
  save()
  intoParc()
end

-- from item idx on: the car goes to where it begins
local function goTo(idx)
  run.idx = idx
  run.stage, run.liaison, run.control, run.finishAt, run.parc = nil, nil, nil, nil, nil
  codriver.stop()
  props.clear()
  zones.clear()
  local it = items[idx]
  local at, dir
  if it.kind == 'liaison' then at, dir = lastPoint(items[idx - 1]) else at, dir = firstPoint(it) end
  place(at, dir, false, function()
    run.placed = it.kind == 'stage'
    enter()
    if it.kind == 'start' then enterParc()
    elseif run.placed == nil and run.stage and run.stage.gates then M.startStage() end    -- on the line, not on it with the wheels
  end)
end

-- A rally whose KML names no start: its parc ferme is in a town near the first stage. The app knows the towns of the
-- regions it has, so the car may have to go to the stage first. Then done().
local finding = nil
local function findParc(done)
  finding = { wait = 0, done = done }
end

local function parcFound(t)
  local f = finding
  finding = nil
  local first = rally.stages[1]
  for _, it in ipairs(items) do if it.kind == 'stage' then first = rally.stages[it.stage] break end end
  rally.parc = t and { name = t.name, lat = t.lat, lon = t.lon } or { name = first.name, lat = first.points[1][1], lon = first.points[1][2] }
  items = logic.itinerary(rally, { service = opts.service })
  f.done()
end

local function updateFinding(dt)
  local f, a = finding, api()
  f.wait = f.wait + dt
  if f.asked and f.wait < 5 then return end
  if f.asked and f.went and f.wait0 and f.wait0 > 4 then
    warn('no town found for the closed park: it is by the first stage')
    return parcFound(nil)
  end
  local first = items[1].kind == 'stage' and rally.stages[items[1].stage] or rally.stages[1]
  local at = first.points[1]
  if f.asked and not f.went then         -- no answer with a town: go there, the app then has the region
    f.went = true
    f.wait0 = 0
    return place(at, nil, false, function() f.asked, f.wait = nil, 0 end)
  end
  f.asked, f.wait, f.wait0 = true, 0, (f.wait0 or 0) + 1
  a.towns(at[1], at[2], { radius = 20000, limit = 100 }, function(res)
    if finding ~= f then return end
    local t = logic.parcTown(res.towns)
    if t then parcFound(t) end
  end)
end

function M.begin(resume)
  local a = api()
  if not (a and rally) or job or finding then return false end
  if items[1].kind ~= 'start' then
    findParc(function() M.begin(resume) end)
    return true
  end
  local s = resume and rally.saved
  if s then
    if s.service ~= opts.service then
      opts.service = s.service
      items = logic.itinerary(rally, { service = opts.service })
    end
    if s.count ~= #items then s = nil end
  end
  s = s or { idx = 1, results = {}, penalty = 0, stageTime = 0 }
  run = { idx = s.idx, results = s.results or {}, penalty = s.penalty or 0, stageTime = s.stageTime or 0 }
  trafficOn()
  goTo(run.idx)
  return true
end

function M.next()           -- leave the start or the service park
  if not run or job or run.parc then return end
  local k = items[run.idx].kind
  if k == 'start' or k == 'service' then advance() end
end

function M.repair()
  if not run or job or items[run.idx].kind ~= 'service' then return end
  local p = api().pose()
  if p then place({ p.lat, p.lon }, nil, true) end
end

function M.skipLiaison()
  if not run or job or not run.liaison then return end
  local it = items[run.idx]
  run.results[#run.results + 1] = { kind = 'liaison', name = it.toName, skipped = true, penalty = 0 }
  api().gpsClear()
  run.idx = run.idx + 1
  save()
  goTo(run.idx)
end

function M.stop()
  codriver.stop()
  if run and not run.finished then save() end
  freeze(false)
  reopen()
  run, job, finding = nil, nil, nil
  clearMarkers()
  props.clear()
  zones.clear()
  if gameplay_rallyStartClock then extensions.unload('gameplay_rallyStartClock') end
  updateTraffic()
  trafficOff()
  local a = api()
  if a then a.gpsClear() end
end

------------------------------------------------------------------------------------------
-- the window

local GREY, GOOD, BAD, BIG = im.ImVec4(0.7, 0.7, 0.7, 1), im.ImVec4(0.4, 1, 0.4, 1), im.ImVec4(1, 0.45, 0.35, 1), im.ImVec4(1, 0.85, 0.3, 1)
local function text(s, color)
  if color then im.PushStyleColor2(im.Col_Text, color) end
  im.PushTextWrapPos(0)
  im.TextUnformatted(s)
  im.PopTextWrapPos()
  if color then im.PopStyleColor() end
end
local function big(s, color)
  im.SetWindowFontScale(2)
  text(s, color)
  im.SetWindowFontScale(1)
end
local function button(label) return im.Button(label, im.ImVec2(-1, 0)) end

local function label(it)
  if it.kind == 'stage' then return string.format('SS%d  %s', it.n, it.name) end
  if it.kind == 'liaison' then return string.format('   road to %s', it.toName) end
  return it.name ~= '' and it.name or it.kind
end

local function drawResults()
  text(string.format('Stages %s   Penalties %s   Total %s', logic.fmt(run.stageTime, true), logic.fmt(run.penalty),
    logic.fmt(run.stageTime + run.penalty, true)))
  if im.CollapsingHeader1('Results') then
    for _, r in ipairs(run.results) do
      if r.kind == 'stage' then
        text(string.format('SS%d %s  %s%s%s', r.n, r.name, logic.fmt(r.time, true), r.diff and string.format('  (%+.1f)', r.diff) or '',
          r.penalty > 0 and '  +' .. logic.fmt(r.penalty) or ''), r.penalty > 0 and BAD or nil)
      elseif r.skipped then text('   to ' .. r.name .. ': skipped', GREY)
      else
        text(string.format('   to %s  %s / %s%s', r.name, logic.fmt(r.time), logic.fmt(r.target),
          r.penalty > 0 and '  +' .. logic.fmt(r.penalty) or ''), r.penalty > 0 and BAD or GREY)
      end
    end
  end
end

local function drawRun()
  local it = items[run.idx]
  text(rally.name, GREY)
  big(it.kind == 'liaison' and 'To ' .. it.toName or label(it))
  if job or run.parc then text(run.parc and 'Looking for a place for the closed park...' or 'Placing the car...') return end
  if run.idle then
    text('The car could not be taken there.', BAD)
    if button('Try again') then run.idle = nil goTo(run.idx) end
    return
  end
  if it.kind == 'start' then
    if it.place and it.place ~= '' then text(it.place, GREY) end
    text('The clock of the first road section starts when you leave.')
    if button('Start the rally') then M.next() end
  elseif it.kind == 'service' then
    if button('Repair the car') then M.repair() end
    if button('Leave service') then M.next() end
  elseif it.kind == 'liaison' then
    local l = run.liaison
    if l.phase == 'planning' then text('Planning the route...')
    else
      local left = l.target - l.t
      -- (the minute it is due in counts whole: logic.lua's penalty)
      if left >= 0 then big('Due in ' .. logic.fmt(left), GOOD)
      elseif left > -60 then big('Your minute: clock in, ' .. logic.fmt(60 + left), GOOD)
      else big('Late ' .. logic.fmt(-left), BAD) end
      local g = api().gps()
      local b = l.book
      local rest = g and g.remaining or b and b.book.length - b.pos or l.dist      -- (the GPS ends a little before the control)
      text(string.format('%.1f km of %.1f km left   time allowed %s   traffic open', math.max(0, rest) / 1000, l.dist / 1000, logic.fmt(l.target)))
      if l.inZone then text('You are in the control zone.', left > 0 and opts.early and BIG or GOOD) end
      if l.near and left > 0 and opts.early then
        text('You are early. Driving on past the red boards before your minute costs 10 s a minute.')
        if button('Wait here until my minute') then M.wait() end
      end
      if l.guess then text('The route planner did not answer: the time is an estimate.', GREY) end
    end
    if l.book and not opts.roadbook and button('Show the road book') then
      opts.roadbook = true
      saveSettings()
    end
    if button('Skip this road section') then M.skipLiaison() end
  elseif it.kind == 'stage' then
    local s = run.stage
    if s.phase == 'road' then text('Finding the road of the stage...')
    elseif s.phase == 'toStart' then
      if s.placed then
        text('You are at the start line. The car must stand still for the countdown.')
        if button('Start the countdown') then M.ready() end
      else
        text(s.staged and 'Hold it there...' or string.format('Road closed. Stop with the nose at the start line: %.0f m', math.max(0, -(s.along or 0))))
        if button('Put me on the start line') then M.startStage() end
      end
    elseif s.phase == 'countdown' then big(tostring(math.max(1, math.ceil(s.left))), BIG)
    elseif s.phase == 'running' then
      big(logic.fmt(s.t, true), BIG)
      if s.next == #s.gates then text(string.format('Next: flying finish in %.1f km', (s.length - s.pos) / 1000))
      else text(string.format('Next: checkpoint %d of %d in %.1f km', s.next - 1, #s.gates - 2, math.max(0, s.gates[s.next].s - s.pos) / 1000)) end
      if s.split then
        text(string.format('Checkpoint %d  %s%s', s.split.k, logic.fmt(s.split.t, true),
          s.split.diff and string.format('  %+.1f', s.split.diff) or ''), (s.split.diff or 0) > 0 and BAD or GOOD)
      end
      if s.missed > 0 then text(string.format('%d checkpoint(s) missed: +%d s each', s.missed, logic.MISSED_S), BAD) end
      if opts.notes and codriver.last then text(codriver.last) end
    elseif s.phase == 'stop' then
      big(logic.fmt(s.t, true), BIG)
      text('Drive on and stop at the stop control' .. (s.toStop and string.format(': %.0f m', s.toStop) or ''))
    end
    if s.falseStart then text('False start: +' .. logic.FALSE_START_S .. ' s', BAD) end
    if (s.phase == 'running' or s.phase == 'countdown') and button('Restart the stage') then M.startStage() end
    if s.length then text(string.format('%.2f km, %d pacenotes', s.length / 1000, codriver.count()), GREY) end
    if s.note then text(s.note, GREY) end
  elseif it.kind == 'finish' then big('Total ' .. logic.fmt(run.stageTime + run.penalty, true), BIG) end
  im.Separator()
  drawResults()
  if button(run and run.finished and 'Close the rally' or 'Stop (your progress is kept)') then M.stop() end
end

local function drawPick()
  if finding then text('Looking for a town for the closed park...') return end
  if button('Rally creator: draw a rally on the map') then M.openCreator() end
  if rally and button('Edit this rally in the creator') then M.openCreator(rally.file) end
  if button('Open the KML folder') then Engine.Platform.exploreFolder(DIR) end
  if button('Look again') then listFiles() end
  if #files == 0 then text('Put the KML of a rally in the folder: one line per stage, named "SS 1 - Name".') end
  for _, f in ipairs(files) do
    if im.Selectable1(f:sub(#DIR + 1), rally ~= nil and rally.file == f) then openRally(f) end
  end
  if listError then text(listError, BAD) end
  if rally then
    im.Separator()
    big(rally.name)
    local s = rally.saved
    if s and s.idx > 1 and button('Resume the rally') then return M.begin(true) end
    if button(s and s.idx > 1 and 'Start again from the beginning' or 'Go to the start') then return M.begin(false) end
  end
  im.Separator()
  local changed = false
  local v = im.IntPtr(opts.checkpointM)
  if im.SliderInt('m between checkpoints', v, 500, 5000) then opts.checkpointM = v[0] changed = true end
  v = im.FloatPtr(opts.margin)
  if im.SliderFloat('road time margin', v, 1, 2, '%.2f') then opts.margin = v[0] changed = true end
  v = im.BoolPtr(opts.traffic)
  if im.Checkbox('Traffic on the road sections', v) then opts.traffic = v[0] changed = true end
  v = im.BoolPtr(opts.notes)
  if im.Checkbox('Pacenotes (co-driver: Options > Gameplay > Rally)', v) then opts.notes = v[0] changed = true end
  v = im.BoolPtr(opts.roadbook)
  if im.Checkbox('Road book on the road sections', v) then opts.roadbook = v[0] changed = true end
  v = im.BoolPtr(opts.zones)
  if im.Checkbox('Control zones painted on the road', v) then opts.zones = v[0] changed = true end
  v = im.BoolPtr(opts.early)
  if im.Checkbox('Penalty for being early at a time control', v) then opts.early = v[0] changed = true end
  v = im.BoolPtr(opts.service)
  if im.Checkbox('Service when stages repeat', v) then
    opts.service = v[0]
    changed = true
    if rally then items = logic.itinerary(rally, { service = opts.service }) end
  end
  if changed then saveSettings() end
  if not rally then return end
  im.Separator()
  for _, it in ipairs(items) do text(label(it), it.kind == 'liaison' and GREY or nil) end
  if #rally.skipped > 0 then text('Not used: ' .. table.concat(rally.skipped, ', '), GREY) end
end

local function draw()
  if creatorOn then return end
  local vp = im.GetMainViewport()          -- (positions are the desktop's: the game may be on another monitor)
  if flash then
    im.SetNextWindowPos(im.ImVec2(vp.Pos.x + vp.Size.x / 2, vp.Pos.y + vp.Size.y * 0.28), im.Cond_Always, im.ImVec2(0.5, 0.5))
    if im.Begin('##earthRallyFlash', nil, im.WindowFlags_NoTitleBar + im.WindowFlags_NoInputs + im.WindowFlags_AlwaysAutoResize) then
      im.SetWindowFontScale(4)
      im.TextUnformatted(flash.text)
      im.SetWindowFontScale(1)
    end
    im.End()
  end
  local book = opts.roadbook and run and run.liaison and run.liaison.book
  if book then
    im.SetNextWindowSize(im.ImVec2(340, 400), im.Cond_FirstUseEver)
    im.SetNextWindowPos(im.ImVec2(vp.Pos.x + 20, vp.Pos.y + 200), im.Cond_FirstUseEver)
    if im.Begin('Road book##earthRally2', bookOpen) then
      local ok, err = pcall(roadbookui.draw, book, text, GREY, BAD)
      if not ok and M.drawError ~= err then
        M.drawError = err
        log('E', TAG, tostring(err))
      end
    end
    im.End()
    if not bookOpen[0] then
      bookOpen[0], opts.roadbook = true, false
      saveSettings()
    end
  end
  if not opts.window then return end
  winOpen[0] = true
  im.SetNextWindowSize(im.ImVec2(380, 460), im.Cond_FirstUseEver)
  im.SetNextWindowPos(im.ImVec2(vp.Pos.x + vp.Size.x - 400, vp.Pos.y + 110), im.Cond_FirstUseEver)
  if im.Begin('Earth Rally', winOpen) then
    local ok, err = pcall(run and drawRun or drawPick)
    if not ok and M.drawError ~= err then
      M.drawError = err
      log('E', TAG, tostring(err))
    end
  end
  im.End()
  if not winOpen[0] then
    opts.window = false
    saveSettings()
  end
end

function M.toggleWindow()
  opts.window = not opts.window
  if opts.window and not run then listFiles() end
  saveSettings()
end

------------------------------------------------------------------------------------------
-- the rally creator (creator.lua; the page: ui/ui-vue/mods/earthRally). Its calls:

local creatorFile = nil
function M.creatorShown(on) creatorOn = on end
function M.openCreator(file)
  creatorFile = file
  local ok = ui_router and ui_router.navigate and pcall(ui_router.navigate, creator.ROUTE)
  if not ok then guihooks.trigger('ChangeState', { state = creator.ROUTE }) end
end

function M.creatorInit()
  listFiles()
  local a, list = api(), {}
  for i, f in ipairs(files) do list[i] = { file = f, name = f:match('([^/]+)%.[kK][mM][lL]$') } end
  local p = a and a.inWorld() and a.pose()
  local open = creatorFile
  creatorFile = nil
  return { files = list, open = open, margin = opts.margin, at = p and { p.lat, p.lon } or nil }
end

function M.creatorLoad(file)
  local known = false
  for _, f in ipairs(files) do known = known or f == file end
  if not known then return { error = 'That file is not in the folder.' } end
  local r, why = creator.load(file, readFile(file) or '')
  return r or { error = tostring(why) }
end

function M.creatorSave(d)
  local str, why = creator.text(d)
  if not str then return { error = why } end
  if not FS:directoryExists(DIR) then FS:directoryCreate(DIR) end
  local file = creator.fileFor(d, DIR, function(p) return FS:fileExists(p) end, readFile)
  if run and rally and rally.file == file then return { error = 'You are driving this rally: stop it first.' } end
  if not writeFile(file, str) then return { error = 'The file could not be written.' } end
  -- (the stages may be others now: the progress and the best times of the old ones do not count)
  if FS:fileExists(progressFile(file)) then jsonWriteFile(progressFile(file), {}, true) end
  listFiles()
  if not run then openRally(file) end
  return { file = file, name = file:match('([^/]+)$') }
end

M.creatorRoute = creator.route
M.creatorRouteResult = creator.routeResult
function M.creatorDrive()            -- "Save and drive": back to the game with the rally chosen
  opts.window = true
  saveSettings()
end

------------------------------------------------------------------------------------------
-- hooks

-- A scenario of ours was started from the game's menu: the level as in freeroam (BeamNG.Earth places the car), then the
-- rally. One begun before waits for the choice in the window.
function M.onFlowgraphScenarioStarted(sc)
  local file = scenario.fileOf(sc)
  if file then fromMenu = { file = file, wait = 0 } end
end

local SCENARIO_WAIT_S = 300
local function updateFromMenu(dt)
  local f = fromMenu
  f.wait = f.wait + dt
  if not f.asked then
    if f.wait < 0.2 then return end                    -- (the empty flowgraph first)
    f.asked, f.wait = true, 0
    if not freeroam_freeroam then extensions.load('freeroam_freeroam') end
    if not freeroam_freeroam or not freeroam_freeroam.startFreeroamByName('beamng_earth') then
      fromMenu = nil
      log('E', TAG, 'the BeamNG.Earth level is not there: is that mod installed and active?')
      guihooks.trigger('toastrMsg', { type = 'error', title = 'Earth Rally', msg = 'This rally needs the BeamNG.Earth mod.' })
    end
    return
  end
  local a = api()
  if a and a.inWorld() and a.ready() and not a.rebasing() and player() then
    fromMenu = nil
    if ui_router and ui_router.navigate then pcall(ui_router.navigate, 'play') end      -- (the menu may still be over it)
    opts.window = true
    if openRally(f.file) and not (rally.saved and rally.saved.idx > 1) then M.begin(false) end
  elseif f.wait > SCENARIO_WAIT_S then fromMenu = nil end
end

local function onUpdate(dtReal, dtSim)
  if fromMenu then updateFromMenu(dtReal) end
  local a = api()
  if not a or not a.inWorld() then return end
  if flash then
    flash.left = flash.left - dtReal
    if flash.left <= 0 then flash = nil end
  end
  codriver.update(dtReal)
  if not a.rebasing() then
    if job then updateJob(dtReal)
    elseif finding then updateFinding(dtReal)
    elseif run and not run.idle and not run.finished then
      local it = items[run.idx]
      if run.stage then updateStage(it, run.stage, run.stage.phase == 'road' and dtReal or dtSim)
      elseif run.parc then updateParc(dtReal)
      elseif run.liaison then updateLiaison(it, run.liaison, run.liaison.phase == 'planning' and dtReal or dtSim) end
    end
    slow = slow + dtReal
    if slow >= 1 then
      slow = 0
      if run then
        updateTraffic()
        if not job and not run.finished and not run.idle then
          findControls()
          closeRoads()
          shutStages()
          refreshMarkers()
          updateZones()
        end
      end
      local p = a.pose()
      if p then props.update(function(g) return logic.dist({ p.lat, p.lon }, { g.lat, g.lon }) end)
      end
    end
    for _, m in pairs(markers) do m.obj:update(dtReal, dtSim) end
    if opts.zones and not zonesBroken then
      local ok, err = pcall(zones.draw)                -- (an error here would stop the game's own update, every frame)
      if not ok then
        zonesBroken = true
        log('E', TAG, 'control zones: ' .. tostring(err))
      end
    end
  end
  draw()
end

local function onExtensionLoaded()
  local s = jsonReadFile(SETTINGS)
  if type(s) == 'table' then
    for k, v in pairs(opts) do if type(s[k]) == type(v) then opts[k] = s[k] end end
  end
  listFiles()
  if extensions.isExtensionLoaded('core_quickAccess') then M.onQuickAccessLoaded() end
end

function M.onQuickAccessLoaded()
  local qa = rawget(_G, 'core_quickAccess')
  if not (qa and qa.addEntry) then return end
  qa.addEntry({ level = '/root/sandbox/other/', uniqueID = 'earthRally', generator = function(entries)
    local a = api()
    if not (a and a.inWorld()) then return end
    entries[#entries + 1] = { title = 'Earth Rally', icon = 'raceFlag', uniqueID = 'earthRallyWindow',
      onSelect = function() M.toggleWindow() return { 'hide' } end }
  end })
end

function M.onBeamNGEarthWorldReady()
  local a = api()
  for _, f in ipairs(NEEDED) do
    if not a.has(f) then
      listError = 'Update BeamNG.Earth: this add-on needs its "' .. f .. '" feature.'
      return
    end
  end
end

function M.onBeamNGEarthRebased()
  props.rebased()
  zones.rebased()
  if run and not job then refreshMarkers() end
end

local function onClientEndMission()
  if run and not run.finished then save() end
  run, job, finding, flash, trafficHeld, trafficOurs, shut = nil, nil, nil, nil, nil, false, nil
  codriver.stop()
  clearMarkers()
  props.clear()
  zones.clear()
end

M.onUpdate = onUpdate
M.onExtensionLoaded = onExtensionLoaded
M.onExtensionUnloaded = function() M.stop() end
M.onClientEndMission = onClientEndMission
M.listFiles = listFiles
M.openRally = openRally
-- for tests and the console
M.state = function()
  return { rally = rally and rally.name, item = run and items[run.idx], stage = run and run.stage, liaison = run and run.liaison,
    results = run and run.results, penalty = run and run.penalty, stageTime = run and run.stageTime, placing = job ~= nil or (run and run.parc ~= nil),
    idle = run and run.idle, control = run and run.control, note = codriver.last, called = codriver.called, notes = codriver.count(), voice = codriver.name(),
    noVoice = codriver.missing, codriverError = codriver.error, error = listError or M.drawError, trafficHeld = trafficHeld, props = props.status(), parc = rally and rally.parc, finding = finding ~= nil,
    shut = shut and #shut.links or 0, zones = zones.status(), book = run and run.liaison and run.liaison.book, fromMenu = fromMenu ~= nil }
end

return M
