-- The game's own rally props (art/shapes/race/rally) at the controls, on closed roads and round the parc ferme, laid out
-- as in BeamNG's rally stages. Groups are kept by latitude / longitude: made when the car is near and the ground there is
-- loaded, moved with the world's origin, removed when far.
local M = {}
local TAG = 'earthRally'
local NEAR_M, FAR_M, RETIRED_M = 700, 1000, 150
local PER_TICK = 40          -- props made at most per update (a stage's start is ~20)

local R = '/art/shapes/race/rally/rally_assets/'
local BOARD = R .. 's_rally_signboard_'
local G = '/art/shapes/garage_and_dealership/'
local SHAPE = {
  start = BOARD .. 'start.dae', finishEntry = BOARD .. 'finish_entry.dae', finish = BOARD .. 'finish.dae',
  stop = BOARD .. 'stop.dae', tc = BOARD .. 'time_control.dae', tcEntry = BOARD .. 'time_control_entry.dae',
  endOfArea = BOARD .. 'end_of_area.dae', tree = R .. 's_rally_start_tree.dae', sensor = R .. 's_rally_start_sensor.dae',
  chair = R .. 's_rally_fold_chair_01.dae', table = R .. 's_rally_fold_table_01.dae',
  tape6 = R .. 's_tape_road_closure_6m.dae', tape8 = R .. 's_tape_road_closure_8m.dae', tape10 = R .. 's_tape_road_closure_10m.dae',
  fence = R .. 's_metal_fence_branding_ngrc.dae', fenceBase = '/art/shapes/objects/s_metal_fence.dae',
  gazebo = R .. 's_rally_gazebo_mod_frame_3x3.dae', gazeboTop = R .. 's_rally_gazebo_mod_cover_ngrc_3x3.dae',
  barrier = G .. 'Clutter/hr_plasticbarrier_red.DAE', flag = G .. 's_flag_floor_teardrop_02.dae',
  extinguisher = G .. 'Clutter/clutter_workshop_fire_extinguisher.dae', laptop = G .. 'garage/s_laptop.dae',
  cone = '/art/shapes/race/cone.dae',
}
local BOARD_Z = 1.0          -- the boards' origin is this high on their posts

-- A layout: { shape, x, y, z = height, yaw = degrees, side = -1 | 1, solid }: x metres to the right, y onwards from the
-- place; with side, x is metres out from that edge of the road.
local function both(list, shape, x, y, z)
  list[#list + 1] = { shape, x, y, z = z, side = -1 }
  list[#list + 1] = { shape, x, y, z = z, side = 1 }
end
local function officials(list, y)
  for _, p in ipairs({ { 'table', 1.5, 0 }, { 'laptop', 1.5, 0, z = 0.75, yaw = 90 }, { 'chair', 2.3, 0, yaw = 90 },
    { 'table', 1.5, -1.3 }, { 'chair', 2.3, -1.3, yaw = 90 }, { 'extinguisher', 1.4, 1.0 } }) do
    list[#list + 1] = { p[1], p[2], p[3] + y, z = p.z, yaw = p.yaw, side = 1 }
  end
end
M.LAYOUT = { start = {}, timeControl = {}, finishEntry = {}, finish = {}, stop = {}, endOfArea = {} }
do
  local L = M.LAYOUT
  both(L.start, 'start', 0.5, 0, BOARD_Z)
  L.start[#L.start + 1] = { 'sensor', 0.2, 0, side = -1, yaw = 90 }
  L.start[#L.start + 1] = { 'sensor', 0.2, 0, side = 1, yaw = -90 }
  L.start[#L.start + 1] = { 'tree', 0.7, 6, side = 1, yaw = -20 }
  both(L.timeControl, 'tcEntry', 0.5, -25, BOARD_Z)
  both(L.timeControl, 'tc', 0.5, 0, BOARD_Z)
  officials(L.timeControl, 1.5)
  for i = 0, 3 do L.timeControl[#L.timeControl + 1] = { 'cone', 0.1, -9 + 4 * i, side = 1 } end
  both(L.finishEntry, 'finishEntry', 0.5, 0, BOARD_Z)
  both(L.finish, 'finish', 0.5, 0, BOARD_Z)
  L.finish[#L.finish + 1] = { 'sensor', 0.2, 0, side = -1, yaw = 90 }
  L.finish[#L.finish + 1] = { 'sensor', 0.2, 0, side = 1, yaw = -90 }
  both(L.stop, 'stop', 0.5, 0, BOARD_Z)
  L.stop[#L.stop + 1] = { 'tc', 0.5, 4, z = BOARD_Z, side = 1 }
  officials(L.stop, 2)
  both(L.endOfArea, 'endOfArea', 0.5, 0, BOARD_Z)
end

-- a road `width` wide, closed: tape towards the stage, red barriers (solid) behind it
function M.closure(width)
  local L = width <= 6.5 and 6 or (width <= 8.5 and 8 or 10)
  local list = { { 'tape' .. L, L / 2, 0, yaw = -90 } }        -- (the tape runs from its origin to its -y)
  local n = math.max(2, math.ceil(width / 1.9))
  for i = 1, n do list[#list + 1] = { 'barrier', (i - (n + 1) / 2) * 1.75, 1.2, solid = true } end
  return list, math.max(L, n * 1.75) / 2          -- (and half its width)
end

-- the parc ferme: fenced on three sides (halfX to each side, depth back from the exit), the exit ahead of the car
function M.parc(halfX, depth)
  local list = {}
  local function fence(x, y, yaw)
    list[#list + 1] = { 'fenceBase', x, y, yaw = yaw, solid = true }
    list[#list + 1] = { 'fence', x, y, yaw = yaw }
  end
  local F = 2.62
  for i = 0, math.floor(depth / F) - 1 do
    fence(-halfX, 1 - F * i, 0)
    fence(halfX, 1 - F * i, 180)
  end
  local back = 1 - F * (math.floor(depth / F) - 0.5)
  for i = 0, math.floor(2 * halfX / F) - 1 do fence(-halfX + F * (i + 0.5), back, 90) end
  for _, p in ipairs({ { 'tc', 2.6, 3, z = BOARD_Z }, { 'flag', -2.6, 3 }, { 'flag', halfX, 3 }, { 'flag', -halfX, 3 },
    { 'gazebo', halfX - 2, -1.5 }, { 'gazeboTop', halfX - 2, -1.5 }, { 'table', halfX - 2, -1.5 }, { 'laptop', halfX - 2, -1.5, z = 0.75, yaw = 90 },
    { 'chair', halfX - 1.3, -1.5, yaw = 90 }, { 'extinguisher', halfX - 2, -0.4 } }) do list[#list + 1] = p end
  return list
end

------------------------------------------------------------------------------------------

local groups = {}            -- key -> { at = { lat, lon, dx, dy }, list, w (half road width or nil: the road's own), objs, made, retired }
local count = 0
local place                  -- function(at) -> pos, forward direction, half road width (core.lua: needs the road there)
local function api() return rawget(_G, 'beamngEarth_api') end

function M.init(f) place = f end

local function dirty(p)
  local ok, roads = pcall(require, 'beamngEarth/roads')
  if ok and roads.markCollisionDirty then pcall(roads.markCollisionDirty, p.x, p.y) end
end

local function remove(g)
  local solid = nil
  for _, o in ipairs(g.objs) do
    local obj = scenetree.findObjectById(o.id)
    if obj then
      if o.p.solid then solid = vec3(obj:getPosition()) end
      obj:delete()
    end
  end
  g.objs, g.made = {}, false
  if solid then dirty(solid) end
end

local function rotated(dir, deg)
  local a = math.rad(deg)
  local c, s = math.cos(a), math.sin(a)
  return vec3(dir.x * c - dir.y * s, dir.x * s + dir.y * c, 0)
end

-- where a prop of the group stands now; nil while its ground is not loaded
local function spot(g, p, pos, dir, half)
  local right = vec3(dir.y, -dir.x, 0)
  local x = p[2]
  if p.side then x = p.side * (half + p[2]) end
  local at = pos + right * x + dir * p[3]
  local z = api().groundHeight(at.x, at.y)
  if not z then return nil end
  at.z = z + (p.z or 0)
  return at, quatFromDir(rotated(dir, p.yaw or 0), vec3(0, 0, 1))
end

local function make(g, pos, dir, half)
  local spots = {}
  for i, p in ipairs(g.list) do
    local at, q = spot(g, p, pos, dir, half)
    if not at then return false end
    spots[i] = { at, q }
  end
  local solid = nil
  for i, p in ipairs(g.list) do
    local at, q = spots[i][1], spots[i][2]
    local o = createObject('TSStatic')
    o:setField('shapeName', 0, SHAPE[p[1]])
    o:setField('collisionType', 0, p.solid and 'Collision Mesh' or 'None')
    o:setField('decalType', 0, 'None')
    o.canSave = false
    o.useInstanceRenderData = true
    count = count + 1
    o:registerObject('earthRally_prop_' .. count)
    scenetree.MissionGroup:addObject(o)
    o:setPosRot(at.x, at.y, at.z, q.x, q.y, q.z, q.w)
    g.objs[i] = { id = o:getID(), p = p }
    if p.solid then solid = at end
  end
  if solid then dirty(solid) end
  g.made = true
  return true
end

local function same(a, b)
  return math.abs(a.lat - b.lat) < 5e-6 and math.abs(a.lon - b.lon) < 5e-6
end

-- at: { lat, lon, dx, dy } (true north direction of travel); half: the road's half width when known
function M.set(key, at, list, half)
  local g = groups[key]
  if g then
    if same(g.at, at) then return end
    remove(g)
  end
  groups[key] = { at = at, list = list, half = half, objs = {} }
end

-- no longer part of the rally: these go once the car is away from them
function M.retire()
  local out = {}
  for key, g in pairs(groups) do
    if g.made then
      g.retired = true
      count = count + 1
      out[key:match('^old') and key or ('old' .. count .. key)] = g
    end
  end
  groups = out
end

function M.clear()
  for _, g in pairs(groups) do remove(g) end
  groups = {}
end

function M.has(key) return groups[key] ~= nil end

function M.status()
  local n, made, objs = 0, 0, 0
  for _, g in pairs(groups) do
    n = n + 1
    if g.made then made = made + 1 objs = objs + #g.objs end
  end
  return { groups = n, made = made, props = objs }
end

-- the world's origin moved
function M.rebased()
  for _, g in pairs(groups) do
    if g.made then
      local pos, dir, half = place(g.at)
      if not pos or not dir then remove(g)
      else
        half = g.half or half
        for _, o in ipairs(g.objs) do
          local obj = scenetree.findObjectById(o.id)
          local at, q = spot(g, o.p, pos, dir, half)
          if obj and at then obj:setPosRot(at.x, at.y, at.z, q.x, q.y, q.z, q.w) end
        end
      end
    end
  end
end

-- about once a second; dist(at) = metres from the car
function M.update(dist)
  local left = PER_TICK
  for key, g in pairs(groups) do
    local d = dist(g.at)
    if g.made then
      if d > (g.retired and RETIRED_M or FAR_M) then
        remove(g)
        if g.retired then groups[key] = nil end
      end
    elseif g.retired then groups[key] = nil
    elseif d < NEAR_M and left > 0 then
      local pos, dir, half = place(g.at)
      if pos and dir then
        local ok, err = pcall(make, g, pos, dir, g.half or half or 3)
        if not ok then log('E', TAG, 'props ' .. key .. ': ' .. tostring(err)) remove(g) groups[key] = nil end
        left = left - #g.list
      end
    end
  end
end

return M
