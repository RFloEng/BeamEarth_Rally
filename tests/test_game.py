"""Drives a whole rally through core.lua and props.lua in a simulated game: a flat world with a small road graph, no
BeamNG needed (only its lua/common/mathlib.lua, for vec3 and quat). python tests/test_game.py"""
import sys
from pathlib import Path

import test_logic as base

GAME = Path("D:/Steam/steamapps/common/BeamNG.drive")
lua = base.lua
lua.globals().SRC = str(base.SRC).replace("\\", "/")
lua.globals().GAMEDIR = str(GAME).replace("\\", "/")
lua.globals().KML = base.kml(base.stage("SS 1+2 - Uno", base.A))

lua.execute(r"""
package.path = GAMEDIR .. '/?.lua;' .. GAMEDIR .. '/lua/common/?.lua;' .. package.path
table.new = table.new or require('table.new')
table.clear = table.clear or require('table.clear')
rawset(_G, 'log', function(l, t, m) LOG[#LOG + 1] = l .. ' ' .. tostring(m) end)
LOG, FILES = {}, {}
nop = function() end
local ok, e = pcall(dofile, GAMEDIR .. '/lua/common/mathlib.lua')
if not ok then error(e) end
function clamp(x, a, b) return math.min(math.max(x, a), b) end
function lerp(a, b, t) return a + (b - a) * t end

for _, m in ipairs({ 'kml', 'logic', 'notes', 'props', 'network', 'roadbook', 'roadbookui', 'zones', 'scenario', 'creator' }) do
  package.preload['earthRally/' .. m] = function() return dofile(SRC .. '/' .. m .. '.lua') end
end
SAID = {}
package.preload['earthRally/codriver'] = function()
  local n = 0
  return { setNotes = function(l) n = #l return true end, count = function() return n end, name = nop, stop = nop, start = nop,
    update = nop, drive = nop, phrase = nop, say = function(w) SAID[#SAID + 1] = w return true end }
end
package.preload['/lua/ge/extensions/gameplay/rally/util'] = function()
  return { getVehFrontCenter = function() return CAR.pos + CAR.dir * 2 end } end
package.preload['scenario/race_marker'] = function()
  return { createRaceMarker = function() return { setToCheckpoint = nop, setMode = nop, update = nop, clearMarkers = nop } end } end
package.preload['beamngEarth/roads'] = function() return { markCollisionDirty = function() DIRTY = (DIRTY or 0) + 1 end } end

ui_imgui = setmetatable({ BoolPtr = function(v) return { [0] = v } end, IntPtr = function(v) return { [0] = v } end,
  FloatPtr = function(v) return { [0] = v } end, ImVec2 = nop, ImVec4 = nop,
  GetCursorScreenPos = function() return { x = 0, y = 0 } end, ImDrawList_AddRectFilled = function() TULIPS = (TULIPS or 0) + 1 end,
  GetMainViewport = function() return { Pos = { x = 0, y = 0 }, Size = { x = 1, y = 1 } } end, Begin = function() return true end,
  Button = function(t) SEEN[t] = true return false end, TextUnformatted = function(t) SEEN[t] = true end }, { __index = function(_, k) if k:find('^WindowFlags_') or k:find('^Cond_') or k:find('^Col_') then return 0 end return function() return false end end })
SEEN = {}

-- the world: 1 degree = 111320 m, flat; origin at the stage's start
local K = 111320
local C = math.cos(math.rad(43))
ORG = { 43, -4 }
CAR = { pos = vec3(500, 500, 0), dir = vec3(0, 1, 0), speed = 0 }
nodes = {}
local function chain(name, x0, y0, x1, y1, n)
  local prev
  for i = 0, n do
    local x, y = x0 + (x1 - x0) * i / n, y0 + (y1 - y0) * i / n
    local id = string.format('%d_%d', math.floor(x + 0.5), math.floor(y + 0.5))
    nodes[id] = nodes[id] or { pos = vec3(x, y, 0), radius = 3.5, links = {} }
    if prev and prev ~= id then nodes[prev].links[id] = {} end           -- (one way only, as the game)
    prev = id
  end
end
function world()
  nodes = {}
  local function c(...) chain('', ...) end
  c(0, -3000, 0, 6000, 180)            -- the stage's road, on past both ends
  c(0, 1000, 600, 1000, 12)            -- a side road
  c(-600, 2200, 600, 2200, 24)         -- a crossroads
  c(0, 4600, 300, 4600, 6)             -- one between the finish and the stop control
  c(0, -50, -300, -50, 6)              -- one between the time control and the start
  c(-5000, -3000, 0, -3000, 100)       -- to the town
  c(-5000, -3400, -5000, -2600, 16)
  for _, n in pairs(nodes) do n.pos = n.pos + vec3(OFF.x, OFF.y, 0) end
end
OFF = vec3(0, 0, 0)
world()
map = { getMap = function() return { nodes = nodes } end }
function map.findClosestRoad(p, r)
  local b, b1, b2 = math.huge
  for id, n in pairs(nodes) do for to in pairs(n.links) do
    local d = p:distanceToLineSegment(n.pos, nodes[to].pos)
    if d < b then b, b1, b2 = d, id, to end
  end end
  if b <= (r or 1e9) then return b1, b2, b end
end
beamngEarth_api = { has = function() return true end, inWorld = function() return true end, ready = function() return true end,
  rebasing = function() return false end, gps = nop, gpsClear = function() GPS = nil end,
  gpsSetRoute = function(p) GPS = p GPSN = (GPSN or 0) + 1 return true end,
  gpsRoute = function()            -- straight there, with a turn half way
    if not GPS then return end
    local to = GPS[#GPS]
    if not GPSFROM or GPSFOR ~= GPS then GPSFOR = GPS GPSFROM = { beamngEarth_api.toGeo(CAR.pos.x, CAR.pos.y) } end
    local a, pts = GPSFROM, {}
    for i = 0, 50 do pts[i + 1] = { a[1] + (to.lat - a[1]) * i / 50, a[2] + (to.lon - a[2]) * i / 50 } end
    local m = pts[26]
    return { dist = 8000, dur = 480, points = pts, steps = { { type = 'depart', offset = 0, name = 'A' },
      { type = 'turn', modifier = 'left', offset = 4000, name = 'B', bearingBefore = 0, bearingAfter = 270, location = { lat = m[1], lon = m[2] } }, { type = 'arrive', offset = 8000 } } }
  end,
  groundHeight = function() return 0, 'ground' end,
  toGame = function(la, lo) return (lo - ORG[2]) * K * C + OFF.x, (la - ORG[1]) * K + OFF.y, 0 end,
  toGeo = function(x, y) return ORG[1] + (y - OFF.y) / K, ORG[2] + (x - OFF.x) / (K * C), 0 end,
  loadedBuildings = function(x, y) return HOUSES end,
  towns = function(la, lo, o, f) ASKED = (ASKED or 0) + 1
    f({ towns = NOTOWN and {} or { { name = 'Villa', lat = 43 - 3000 / K, lon = -4 - 5000 / (K * C), class = 'town', dist = 5800 } } }) end,
}
beamngEarth_api.pose = function()
  local la, lo = beamngEarth_api.toGeo(CAR.pos.x, CAR.pos.y)
  return { lat = la, lon = lo, x = CAR.pos.x, y = CAR.pos.y, z = 0, speed = CAR.speed } end
beamngEarth_api.teleport = function(la, lo) CAR.pos = vec3(beamngEarth_api.toGame(la, lo)) TELEPORTS = (TELEPORTS or 0) + 1 return true end
castRayStatic = function(o, d, m) return m end
getPlayerVehicle = function() return { getId = function() return 1 end, getPosition = function() return CAR.pos end, getDirectionVector = function() return CAR.dir end } end
spawn = { safeTeleport = function(v, p, q) CAR.pos = vec3(p.x, p.y, 0) CAR.dir = q * vec3(0, 1, 0) CAR.speed = 0 end }
core_vehicleBridge = { executeAction = nop }
gameplay_rallyStartClock = nil
CLOCK = {}
HOUSES = { { x = -5000, y = -3000, sizeX = 60, sizeY = 60 } }      -- a big one on the town's crossing
extensions = { load = function(n) if n == 'gameplay_rallyStartClock' then
    gameplay_rallyStartClock = { onRallyDataUpdated = function(d) CLOCK[#CLOCK + 1] = d.startClockCountdownData.timeUntilLaunch end } end end,
  unload = function() gameplay_rallyStartClock = nil end, isExtensionLoaded = function() return false end }
Engine = { Audio = { playOnce = nop }, Platform = {} }
guihooks = { trigger = nop }
KMLS = { ['/earthRally/a.kml'] = KML }
FS = { findFiles = function(_, d, m)
    local o = {}
    if m == '*.kml' then for k in pairs(KMLS) do o[#o + 1] = k end
    else for k in pairs(FILES) do if k:sub(1, #d) == d then o[#o + 1] = k end end end
    return o
  end, directoryCreate = nop, directoryExists = function() return true end, fileExists = function(_, p) return KMLS[p] ~= nil or FILES[p] ~= nil end,
  removeFile = function(_, p) FILES[p] = nil end }
readFile = function(p) return KMLS[p] end
writeFile = function(p, d) KMLS[p] = d return true end
function tableSize(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
QUADS = {}
debugDrawer = { drawQuadSolid = function(_, a, b, c, d, col) assert(col.kind == 'F', 'ColorF expected') QUADS[#QUADS + 1] = { a, b, c, d, col } end, drawLine = function(_, a, b, c) assert(c.kind == 'F') end,
  drawTextAdvanced = function(_, p, t, c, bg, top, back) assert(c.kind == 'F' and back.kind == 'I') end }
ColorI = function(r, g, b, a) return { kind = 'I', r = r, g = g, b = b, a = a } end
ColorF = function(r, g, b, a) return { kind = 'F', r = r, g = g, b = b, a = a } end
String = function(s) return s end
jsonReadFile = function(f) return FILES[f] end
jsonWriteFile = function(f, d) FILES[f] = d end

-- the game's traffic: two cars, one on the stage's road
TCARS = { [71] = vec3(0, 700, 0), [72] = vec3(-900, -3000, 0) }
be = { getObjectActive = function(_, id) return ACTIVE > 0 end,
  getObjectByID = function(_, id) return { getPosition = function() return TCARS[id] end } end }
ACTIVE, MOVED, DRIV = 8, {}, {}
gameplay_traffic = { getState = function() return 'on' end, getTrafficVars = function() return { activeAmount = ACTIVE } end,
  setTrafficVars = nop, setActiveAmount = function(n) ACTIVE = n end, onTrafficStarted = nop, deleteVehicles = nop,
  getTrafficData = function() return { [71] = { isAi = true }, [72] = { isAi = true } } end,
  forceTeleport = function(id) MOVED[#MOVED + 1] = id TCARS[id] = vec3(-2000, -3000, 0) end }
local graph, graphOf
NEWGRAPH = function() graphOf = nil end
map.getGraphpath = function()
  if graphOf ~= nodes then
    graph, graphOf = {}, nodes
    for id, n in pairs(nodes) do for to in pairs(n.links) do
      local e = { drivability = 1 }
      graph[id], graph[to] = graph[id] or {}, graph[to] or {}
      graph[id][to], graph[to][id] = e, e
    end end
  end
  return { graph = graph }
end
map.updateDrivabilities = function(c) for i = 1, #c, 3 do graph[c[i]][c[i + 1]].drivability = c[i + 2] end end
function shutRoads()       -- the links closed to the traffic: how many on the stage's road, how many elsewhere
  local on, off, g = 0, 0, map.getGraphpath().graph
  for id, n in pairs(nodes) do for to, l in pairs(n.links) do
    if l.type == 'private' then
      assert(g[id][to].drivability < 0.001)
      local a, b = n.pos - OFF, nodes[to].pos - OFF
      if math.abs(a.x) < 1 and math.abs(b.x) < 1 and math.min(a.y, b.y) > -150 and math.max(a.y, b.y) < 4850 then on = on + 1 else off = off + 1 end
    else assert(g[id][to].drivability == 1) end
  end end
  return on, off
end

OBJ, NEXT = {}, 0
createObject = function(c)
  local o = { f = {} }
  function o:setField(k, _, v) self.f[k] = v end
  function o:registerObject(n) NEXT = NEXT + 1 self.id = NEXT OBJ[NEXT] = self end
  function o:getID() return self.id end
  function o:setPosRot(x, y, z, a, b, c, w) self.pos, self.q = vec3(x, y, z), quat(a, b, c, w) end
  function o:getPosition() return self.pos end
  function o:delete() OBJ[self.id] = nil end
  return o
end
scenetree = { MissionGroup = { addObject = nop }, findObjectById = function(i) return OBJ[i] end,
  findClassObjects = function() return {} end }

core = dofile(SRC .. '/core.lua')
core.onExtensionLoaded()
function tick(n, dt) for _ = 1, n or 1 do core.onUpdate(dt or 0.05, dt or 0.05) end end
-- the car driven to y (along the stage's road) at v m/s, or set down anywhere
function driveY(y, v)
  CAR.dir, CAR.speed = vec3(0, 1, 0), v
  while CAR.pos.y < y do CAR.pos = CAR.pos + vec3(0, v * 0.05, 0) tick() end
end
function put(x, y) CAR.pos = vec3(x + OFF.x, y + OFF.y, 0) CAR.speed = 0 end
function shapes(s)       -- where the props of a shape stand
  local out = {}
  for _, o in pairs(OBJ) do if o.f.shapeName:find(s, 1, true) then out[#out + 1] = o end end
  table.sort(out, function(a, b) if a.pos.y ~= b.pos.y then return a.pos.y < b.pos.y end return a.pos.x < b.pos.x end)
  return out
end
function problems()
  local out = {}
  for _, l in ipairs(LOG) do if l:sub(1, 1) ~= 'I' then out[#out + 1] = l end end
  if core.state().error then out[#out + 1] = tostring(core.state().error) end
  return table.concat(out, '\n')
end
""")
g = lua.globals()


def ev(s):
    return lua.eval(s)


def at(shape):
    return [(round(o.pos.x - g.OFF.x, 1), round(o.pos.y - g.OFF.y, 1)) for o in ev(f"shapes('{shape}')").values()]


def item():
    s = g.core.state()
    return (s.item.kind + str(s.item.n or "")) if s.item else None


def test_rally():
    ok = g.core.openRally("/earthRally/a.kml")
    assert ok is True or ok[0], ok
    assert g.core.begin(False)
    g.tick(300)
    # the parc ferme: in the town, off the road, fenced, the car in it facing out
    assert item() == "start", (item(), g.problems())
    s = g.core.state()
    x, y = g.CAR.pos.x, g.CAR.pos.y
    assert s.parc.name == "Villa" and s.parc.dx, g.problems()
    assert abs(x + 5000) < 460 and abs(y + 3000) < 460, (x, y)
    n1, n2, d = ev("map.findClosestRoad(CAR.pos)")
    assert d > 9, d
    assert max(abs(x + 5000), abs(y + 3000)) > 36, "in the house"
    assert ev("map.findClosestRoad(CAR.pos + CAR.dir * 8)")[2] < d - 5, "faces the road"
    assert len(at("fence_branding")) >= 8 and len(at("gazebo")) == 2 and g.DIRTY
    assert ev("SEEN['Start the rally']")

    # the first road section: GPS on, the parc's props go once the car is away
    g.core.next()
    g.tick(40)
    assert item() == "liaison" and ev("GPS ~= nil")
    assert s.parc.lat == g.core.state().parc.lat
    lua.execute("beamngEarth_api.gps = function() return { waypoints = { { lat = 42.99, lon = -4.001 } } } end")   # (a point to pass, still ahead)
    g.put(0, -500)
    g.tick(60)
    assert at("fence_branding") == []
    on, off = ev("(function() return shutRoads() end)()")
    assert on > 85 and off == 0, (on, off)                  # the stage's road, no other
    assert list(g.MOVED.values()) == [71], "the car on the stage is put elsewhere, the other stays"
    # the road book of this section, drawn as tulips
    b = g.core.state().book
    kinds = [r.kind for r in b.book.rows.values()]
    assert kinds == ["start", "turn", "zone", "control"] and b.book.rows[2].text == "Turn left", kinds
    assert abs(b.book.rows[4].at - (b.book.cum[len(b.book.cum)] - 120)) < 1 and g.TULIPS, g.problems()
    g.put(0, -80)                                         # set down past the control, early: not clocked in by that
    g.tick(20)
    assert item() == "liaison", item()
    g.put(0, -500)
    g.tick(20)
    # a new graph in the very same table, as the game does it: closed there too
    lua.execute("local t = nodes world() for k in pairs(t) do t[k] = nil end for k, n in pairs(nodes) do t[k] = n end nodes = t NEWGRAPH() core.onNavgraphReloaded()")
    assert ev("(function() return shutRoads() end)()")[0] == 0
    g.tick(40)
    assert tuple(ev("(function() return shutRoads() end)()")) == (on, 0)
    tc = at("signboard_time_control.dae")
    assert len(tc) == 2 and all(abs(b + 120) < 8 and abs(abs(a) - 4) < 0.6 for a, b in tc), tc
    assert len(at("signboard_start")) == 2 and ev("#GPS") == 2 and ev("GPS[1].lat") == 42.99, "the GPS keeps the points still ahead"
    assert abs(ev("GPS[2].lat") - (43 - 120 / 111320)) < 1e-4
    lua.execute("beamngEarth_api.gps = nop")
    ev("(function() for _ = 1, 12000 do core.onUpdate(0.05, 0.05) end end)()")      # 10 min: on the due minute
    due = g.core.state().liaison.target
    ev("(function() local l = core.state().liaison l.t = l.target - 90 end)()")
    g.driveY(-122, 12)                                    # early: it waits at the boards
    g.CAR.speed = 0
    g.tick(20)
    assert item() == "liaison"
    # in the control zone: painted yellow from the yellow boards to the red ones, then green on the minute
    z = g.core.state().zones.control
    assert z.state == "wait" and z.text.startswith("TIME CONTROL  WAIT 0:5") and g.core.state().liaison.inZone, dict(z)
    lua.execute("QUADS = {} core.onUpdate(0.001, 0.001)")
    ys = [q[i].y for q in g.QUADS.values() for i in (1, 2, 3, 4)]
    xs = [q[i].x for q in g.QUADS.values() for i in (1, 2, 3, 4)]
    assert abs(min(ys) + 145) < 3 and abs(max(ys) + 119) < 3 and abs(max(xs) - 3.5) < 0.2 and abs(min(xs) + 3.5) < 0.2, (min(ys), max(ys), min(xs), max(xs))
    assert abs([q[5].g for q in g.QUADS.values()][0] - 200 / 255) < 0.01
    g.core.wait()
    g.tick(2)
    assert item() == "stage1" and g.core.state().penalty == 0 and due, (item(), g.core.state().penalty)

    # the stage: no GPS, boards, the side roads closed, the way in left open
    g.CAR.speed = 0
    g.tick(60)
    assert ev("GPS == nil") and g.ACTIVE == 0
    assert tuple(ev("(function() return shutRoads() end)()")) == (0, 0), "opened again"
    assert len(at("start_tree")) == 1 and at("start_tree")[0][0] > 3 and 5 < at("start_tree")[0][1] < 7
    boards = ev("shapes('signboard_start')")
    f = ev("function(o) return o.q * vec3(0, 1, 0) end")(boards[1])
    assert abs(f.y - 1) < 1e-3, "the board's back is on the stage's side"
    tapes = at("tape_road_closure")
    assert tapes == [], tapes                            # none within reach but the one before the start
    g.driveY(-4, 5)
    g.CAR.speed = 0
    g.tick(40)
    assert g.core.state().stage.phase == "countdown", g.core.state().stage.phase
    g.tick(230)
    assert g.core.state().stage.phase == "running" and "countdowngo" in list(g.SAID.values())
    assert min(g.CLOCK.values()) == 0 and max(g.CLOCK.values()) > 9
    assert ev("GPS == nil")
    g.driveY(900, 30)
    tapes = at("tape_road_closure")
    assert any(a > 3 and abs(b - 1000) < 5 for a, b in tapes), tapes
    g.driveY(2150, 30)
    tapes = at("tape_road_closure")
    assert len([1 for a, b in tapes if abs(b - 2200) < 5]) == 2, tapes
    solid = [o for o in g.OBJ.values() if "barrier" in o.f.shapeName]
    assert solid and all(o.f.collisionType == "Collision Mesh" for o in solid)
    assert all(abs(o.pos.x) > 5 for o in solid), "nothing on the stage's road"
    # the tape spans the side road (y 2196.5 .. 2203.5)
    for o in ev("shapes('tape_road_closure')").values():
        e = ev("function(o) return o.pos + o.q * vec3(0, -8, 0) end")(o)
        c = 1000 if abs(o.pos.y - 1000) < 20 else 2200
        lo, hi = sorted((o.pos.y, e.y))
        assert lo < c - 3 and hi > c + 3 and abs(e.x - o.pos.x) < 0.1, (lo, hi)

    # the world's origin moves: the props with it
    lua.execute("OFF = vec3(700, -300, 0) world() CAR.pos = CAR.pos + OFF core.onNavgraphReloaded() core.onBeamNGEarthRebased()")
    after = at("tape_road_closure")
    assert after == tapes, (tapes, after)

    fin = 4452.8
    g.driveY(fin - 200 - 300, 30)
    assert len(at("signboard_finish.dae")) == 2 and len(at("finish_entry")) == 2
    assert abs(at("finish_entry")[0][1] - (fin - 100)) < 2
    stop = at("signboard_stop")
    assert len(stop) == 2 and abs(stop[0][1] - fin - 250) < 3, (stop, g.problems())
    assert g.core.state().zones.stop.state == "stop" and not g.core.state().zones.control
    assert len(at("end_of_area")) == 2
    g.driveY(fin - 300 + 60, 30)
    assert any(abs(b - 4600) < 5 for a, b in at("tape_road_closure")), at("tape_road_closure")
    g.driveY(fin - 300 + 30, 30)
    assert g.core.state().stage.phase == "stop", g.core.state().stage.phase
    t = g.core.state().stage.t
    g.driveY(fin - 300 + 245, 15)
    assert g.core.state().stage.t == t and ev("GPS == nil")
    g.CAR.speed = 0
    g.tick(60)
    r = g.core.state().results
    assert item() == "service" or item() == "liaison", item()
    assert r[len(r)].time == t and r[len(r)].missed == 0 and r[len(r)].penalty == 0, dict(r[len(r)])
    assert ev("GPS ~= nil")

    # the second pass, skipping there; then back to the parc ferme
    g.core.skipLiaison()
    g.tick(150)
    assert item() == "stage2" and g.core.state().stage.placed, (item(), g.problems())
    assert abs(g.CAR.pos.y - g.OFF.y + 4) < 0.5
    g.core.ready()
    g.tick(300)
    assert g.core.state().stage.phase == "running"
    g.driveY(g.OFF.y + fin + 245, 30)
    g.CAR.speed = 0
    g.tick(60)
    assert item() == "liaison" and g.core.state().item.toName == "Closed Park", item()
    p = g.core.state().parc
    x, y, _ = g.beamngEarth_api.toGame(p.lat, p.lon)
    g.put(x - g.OFF.x + 100, y - g.OFF.y)
    g.tick(60)
    assert len(at("fence_branding")) >= 8
    g.put(x - g.OFF.x, y - g.OFF.y)
    g.tick(60)
    assert item() == "finish"
    g.core.stop()
    assert ev("next(OBJ) == nil"), "props left behind"
    assert tuple(ev("(function() return shutRoads() end)()")) == (0, 0)
    assert g.problems() == "", g.problems()


def test_network():
    """A stage that comes back past itself: all its road is its own; a side road and a bridge over it are not."""
    r = lua.execute(r'''
      local N, nodes, adj = require('earthRally/network'), {}, {}
      local function road(k, pts)
        for i, p in ipairs(pts) do
          local id = p[3] or (k .. i)
          nodes[id] = nodes[id] or { pos = vec3(p[1], p[2], 0) }
          adj[id] = adj[id] or {}
          pts[i][3] = id
          if i > 1 then adj[id][pts[i - 1][3]], adj[pts[i - 1][3]][id] = true, true end
        end
      end
      local line, stage = {}, {}
      for y = 0, 1500, 50 do line[#line + 1] = { 0, y } end
      for x = 10, 30, 10 do line[#line + 1] = { x, 1500 } end
      for y = 1450, 0, -50 do line[#line + 1] = { 30, y } end        -- back again, 30 m beside
      for i, p in ipairs(line) do stage[i] = { p[1] + 2, p[2] } end    -- (the graph is 2 m off the line)
      road('s', stage)
      road('side', { { 2, 500, 's11' }, { -5, 500 }, { -60, 500 } })
      road('bridge', { { -80, 740 }, { -3, 742 }, { 80, 744 } })
      local on, own, isOwn = N.build({ N.line(line) }, nodes, adj)
      local n = 0
      for id in pairs(on) do if id:find('^s%d') then n = n + 1 end end
      return { stage = #stage, on = n, own = #own, first = on.side2 ~= nil, side = on.side3 ~= nil, bridge = on.bridge2 ~= nil }
    ''')
    assert r.on == r.stage and r.own == r.stage - 1, dict(r)
    assert r.first and not r.side and not r.bridge, dict(r)


def test_again_and_no_town():
    """Started again: the same parc ferme, no search. A map without towns: by the first stage."""
    g.ASKED = 0
    g.core.openRally("/earthRally/a.kml")
    g.core.begin(False)
    g.tick(100)
    assert item() == "start" and g.ASKED == 0 and abs(g.CAR.pos.x - g.OFF.x + 5000) < 460
    g.core.stop()
    lua.execute("FILES, NOTOWN = {}, true")
    g.core.openRally("/earthRally/a.kml")
    g.core.begin(False)
    g.tick(1400)
    assert item() == "start" and abs(g.CAR.pos.x - g.OFF.x) < 460, (item(), g.CAR.pos.x)
    g.core.stop()
    assert ev("next(OBJ) == nil")


def test_scenario():
    """Started from the game's Scenarios menu: the level, then the rally; one begun before waits for the choice."""
    lua.execute("""FILES, NOTOWN, STARTED = {}, false, nil
      core.listFiles()
      freeroam_freeroam = { startFreeroamByName = function(n) STARTED = n return true end }""")
    path = "/levels/beamng_earth/scenarios/earth_rally_a.json"
    sc = g.FILES[path][1]
    assert sc.name == "Rally & Test" and "2 special stages" in sc.description, dict(sc)
    g.core.onFlowgraphScenarioStarted(lua.eval("{ flowgraph = 'other.flow.json' }"))
    g.tick(20)
    assert g.STARTED is None
    lua.execute("INWORLD = false beamngEarth_api.inWorld = function() return INWORLD end")
    g.core.onFlowgraphScenarioStarted(sc)
    g.tick(20)
    assert g.STARTED == "beamng_earth" and item() is None
    lua.execute("INWORLD = true")
    g.tick(300)
    assert item() == "start" and not g.core.state().fromMenu, g.problems()
    g.core.next()
    g.tick(10)
    g.core.stop()
    g.core.onFlowgraphScenarioStarted(sc)
    g.tick(100)
    assert item() is None and g.core.state().rally == "Rally & Test" and ev("SEEN['Resume the rally']")


def test_creator():
    """What the page saves: a KML in the folder, a scenario, the rally chosen; never over another's file."""
    lua.execute("""LOG, ROUTES = {}, {} beamngEarth_core = { requestRoute = function(id, a, b, c, d) ROUTES[id] = { points = { { a, b }, { c, d } }, dist = 5, dur = 1 } return true end,
      takeRoute = function(id) local r = ROUTES[id] ROUTES[id] = nil return r end }
      WENT = nil ui_router = { navigate = function(n) WENT = n end }
      D = { name = 'Nuevo', file = '/earthRally/a.kml', stages = { { name = 'SS 1 - Uno', snap = true, points = { { 43, -4 }, { 43.001, -4 }, { 43.002, -4 } }, vias = { { 43, -4 }, { 43.002, -4 } } } } }""")
    g.core.openCreator("/earthRally/a.kml")
    i = g.core.creatorInit()
    assert g.WENT == "earthRallyCreator" and i.open == "/earthRally/a.kml" and len(i.files) == 1 and g.core.creatorInit().open is None
    assert g.core.creatorLoad("/earthRally/a.kml").stages[1].name == "Uno" and g.core.creatorLoad("/x.kml").error
    before = g.KMLS["/earthRally/a.kml"]
    r = g.core.creatorSave(g.D)
    assert r.file == "/earthRally/Nuevo.kml" and g.KMLS["/earthRally/a.kml"] == before, dict(r)
    assert g.core.state().rally == "Nuevo" and g.FILES["/levels/beamng_earth/scenarios/earth_rally_nuevo.json"]
    lua.execute("D.file = '/earthRally/Nuevo.kml' FILES['/earthRally/progress/Nuevo.json'] = { run = { idx = 3 } }")
    assert g.core.creatorSave(g.D).file == "/earthRally/Nuevo.kml" and ev("next(FILES['/earthRally/progress/Nuevo.json']) == nil")
    assert g.core.begin(False)
    g.tick(5)
    assert "driving" in g.core.creatorSave(g.D).error
    g.core.stop()
    q = g.core.creatorRoute(43, -4, 43.1, -4)
    assert len(g.core.creatorRouteResult(q.id).points) == 2 and g.core.creatorRouteResult(q.id) is None
    assert g.problems() == "", g.problems()


if __name__ == "__main__":
    import traceback
    bad = 0
    for n, fn in list(globals().items()):
        if n.startswith("test_") and callable(fn):
            try:
                fn()
                print("ok  ", n)
            except Exception:
                bad += 1
                print("FAIL", n)
                traceback.print_exc(limit=2)
                print(g.problems())
    sys.exit(bad)
