-- Which of the road graph's nodes and links are the rally's own road: the whole of the stage's line is compared, not
-- only the part near the car (a stage that comes back past itself must not be closed there). Plain numbers in the
-- game's frame: x, y in metres.
local M = {}

M.ON_M = 8            -- a node this near the line is on it (the line comes from the route planner, the graph has its own)

-- a line { { x, y }... } ready to be asked about
function M.line(pts)
  local l = { pts = pts, cum = { 0 }, x0 = math.huge, y0 = math.huge, x1 = -math.huge, y1 = -math.huge }
  for i, p in ipairs(pts) do
    if i > 1 then
      local dx, dy = p[1] - pts[i - 1][1], p[2] - pts[i - 1][2]
      l.cum[i] = l.cum[i - 1] + math.sqrt(dx * dx + dy * dy)
    end
    l.x0, l.x1 = math.min(l.x0, p[1]), math.max(l.x1, p[1])
    l.y0, l.y1 = math.min(l.y0, p[2]), math.max(l.y1, p[2])
  end
  l.length = l.cum[#pts] or 0
  return l
end

-- metres from the line, metres along it, its direction there; nil when further than `within`. With (ux, uy): the
-- nearest of the pieces that run that way (either way along), for a stage that crosses itself
function M.near(l, x, y, within, ux, uy)
  within = within or math.huge
  if x < l.x0 - within or x > l.x1 + within or y < l.y0 - within or y > l.y1 + within then return nil end
  local best, s, dx1, dy1 = within * within, nil, nil, nil
  local pts, cum = l.pts, l.cum
  for i = 1, #pts - 1 do
    local ax, ay = pts[i][1], pts[i][2]
    local dx, dy = pts[i + 1][1] - ax, pts[i + 1][2] - ay
    local L2 = dx * dx + dy * dy
    if L2 > 0 then
      local t = ((x - ax) * dx + (y - ay) * dy) / L2
      t = t < 0 and 0 or (t > 1 and 1 or t)
      local ex, ey = x - ax - dx * t, y - ay - dy * t
      local d2 = ex * ex + ey * ey
      if d2 <= best then
        local L = math.sqrt(L2)
        if not ux or math.abs(ux * dx + uy * dy) > 0.8 * L then best, s, dx1, dy1 = d2, cum[i] + L * t, dx / L, dy / L end
      end
    end
  end
  if not s then return nil end
  return math.sqrt(best), s, dx1, dy1
end

local function nearAny(lines, x, y, within, ux, uy)
  local d, s, k
  for i, l in ipairs(lines) do
    local di, si = M.near(l, x, y, d or within, ux, uy)
    if di then d, s, k = di, si, i end
  end
  return d, s, k
end
M.nearAny = nearAny

-- on: the nodes on the lines (id -> metres along); own: the links that are the lines' road ({ from, to }...).
-- adj[id][to]: the graph's links, both ways. A road on a bridge over the stage has no link to it: not on it.
function M.build(lines, nodes, adj)
  local by, on, own, isOwn = {}, {}, {}, {}
  for id, n in pairs(nodes) do
    local d, s = nearAny(lines, n.pos.x, n.pos.y, M.ON_M)
    if d then by[id] = s end
  end
  for id in pairs(by) do
    local a = nodes[id].pos
    for to in pairs(adj[id] or {}) do
      if by[to] and id < to then
        local b = nodes[to].pos
        local dx, dy = b.x - a.x, b.y - a.y
        local L = math.sqrt(dx * dx + dy * dy)
        if L > 0.05 and nearAny(lines, (a.x + b.x) / 2, (a.y + b.y) / 2, M.ON_M, dx / L, dy / L) then
          own[#own + 1] = { id, to }
          isOwn[id .. '|' .. to] = true
          on[id], on[to] = by[id], by[to]
        end
      end
    end
  end
  local list = {}
  for id in pairs(on) do list[#list + 1] = id end
  while #list > 0 do          -- the first metres of the roads that join it
    local id = table.remove(list)
    for to in pairs(adj[id] or {}) do
      if by[to] and not on[to] then
        on[to] = by[to]
        list[#list + 1] = to
      end
    end
  end
  return on, own, isOwn
end

return M
