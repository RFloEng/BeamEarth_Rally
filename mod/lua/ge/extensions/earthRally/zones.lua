-- The control zones, painted on the road between the boards: yellow = wait for your minute, green = go in, red = late or
-- stop here. Kept by latitude / longitude; their corners are worked out again about once a second and after the world's
-- origin moves.
local M = {}
local zones = {}             -- key -> { way = { { lat, lon }... }, half, color, text, quads }

local COLOR = { wait = { 250, 200, 0 }, go = { 40, 210, 70 }, stop = { 225, 40, 30 }, info = { 40, 120, 235 } }
local SEEN_M = 300

-- way: the middle of the road from the zone's beginning to its end; half: half its width
function M.set(key, way, half)
  local z = zones[key]
  if z and z.way == way then return end
  zones[key] = way and #way >= 2 and { way = way, half = half or 3.5, state = 'info' } or nil
end
function M.state(key, state, text)
  local z = zones[key]
  if z then z.state, z.text = state, text end
end
function M.has(key) return zones[key] ~= nil end
function M.clear() zones = {} end
function M.rebased() for _, z in pairs(zones) do z.quads = nil end end
function M.status()
  local out = {}
  for k, z in pairs(zones) do out[k] = { state = z.state, text = z.text, quads = z.quads and #z.quads or 0 } end
  return out
end

local function corners(z, a, p)
  local pts = {}
  for _, q in ipairs(z.way) do
    local x, y = a.toGame(q[1], q[2])
    if not x or (x - p.x) ^ 2 + (y - p.y) ^ 2 > SEEN_M ^ 2 then return nil end
    local last = pts[#pts]
    if not last or (last.x - x) ^ 2 + (last.y - y) ^ 2 > 0.25 then
      -- (a long piece in short ones: the ground under it is not flat)
      if last then
        local dx, dy = x - last.x, y - last.y
        local n = math.floor(math.sqrt(dx * dx + dy * dy) / 3)
        for i = 1, n do pts[#pts + 1] = vec3(last.x + dx * i / (n + 1), last.y + dy * i / (n + 1), 0) end
      end
      pts[#pts + 1] = vec3(x, y, 0)
    end
  end
  if #pts < 2 then return nil end
  local side = {}
  for i, q in ipairs(pts) do
    local d = pts[math.min(i + 1, #pts)] - pts[math.max(i - 1, 1)]
    d = d:normalized()
    local r = vec3(d.y, -d.x, 0) * z.half
    local e = { q - r, q + r }
    for _, c in ipairs(e) do
      local h = a.groundHeight(c.x, c.y)
      if not h then return nil end
      c.z = h + 0.12
    end
    side[i] = e
  end
  local quads = {}
  for i = 1, #side - 1 do quads[i] = { side[i][1], side[i][2], side[i + 1][2], side[i + 1][1] } end
  return quads, pts[#pts]
end

-- about once a second
function M.update(a)
  local p = a.pose()
  if not p then return end
  for _, z in pairs(zones) do
    local at
    z.quads, at = corners(z, a, p)
    if z.quads then z.sign = vec3(at.x, at.y, (a.groundHeight(at.x, at.y) or p.z) + 3) end
  end
end

-- every frame
function M.draw()
  for _, z in pairs(zones) do
    if z.quads then
      local c = COLOR[z.state] or COLOR.info
      local r, g, b = c[1] / 255, c[2] / 255, c[3] / 255
      local fill, edge = ColorF(r, g, b, 0.28), ColorF(r, g, b, 1)
      for i, q in ipairs(z.quads) do
        debugDrawer:drawQuadSolid(q[1], q[2], q[3], q[4], fill)
        debugDrawer:drawQuadSolid(q[4], q[3], q[2], q[1], fill)       -- (seen from both sides)
        debugDrawer:drawLine(q[1], q[4], edge)
        debugDrawer:drawLine(q[2], q[3], edge)
        if i == 1 then debugDrawer:drawLine(q[1], q[2], edge) end
        if i == #z.quads then debugDrawer:drawLine(q[3], q[4], edge) end
      end
      if z.text then debugDrawer:drawTextAdvanced(z.sign, String(z.text), ColorF(1, 1, 1, 1), true, false, ColorI(c[1] * 0.5, c[2] * 0.5, c[3] * 0.5, 230)) end
    end
  end
end

return M
