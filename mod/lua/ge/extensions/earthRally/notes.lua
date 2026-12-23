-- Pacenotes from the shape of the road. Pure Lua (no game calls), tested in tests/test_notes.py.
-- It only measures (direction, diameter, length, angle, shape, gaps) in the units of BeamNG's structured pacenotes;
-- the words, voice and icons come from the game's own co-driver styles (codriver.lua).
local logic = nil          -- set by M.use (the game requires it by path, the tests load it)
local M = {}
function M.use(l) logic = l return M end

M.STEP_M = 4               -- the road is resampled at this spacing
M.SMOOTH_M = 6             -- and smoothed over about this much
M.CORNER_R = 170           -- a bend with a larger radius than this is straight on
M.MERGE_M = 14             -- bends to the same side closer than this are one corner
M.MIN_ANGLE = 11           -- degrees: less is not called
M.TIGHT_M = 16             -- the severity is that of the tightest stretch this long
M.CUT_M = 2                -- metres of road width the driving line uses on each corner
M.HAIRPIN_ANGLE, M.HAIRPIN_D, M.TIGHT_HAIRPIN_D = 140, 40, 17
M.SHAPE_RATIO, M.SHAPE_ANGLE = 1.6, 45

-- the line as metres east / north of its first point, every STEP_M, along a curve through its points (a map's road is
-- a chain of straight pieces: a bend drawn with three points is still a bend, not two kinks)
local function resample(pts)
  local n = #pts
  local x, y = {}, {}
  for i, p in ipairs(pts) do x[i], y[i] = logic.local2(pts[1][1], pts[1][2], p[1], p[2]) end
  local cum = logic.cumulative(pts)
  local X, Y, S = {}, {}, {}
  local total = cum[n]
  local steps = math.max(2, math.floor(total / M.STEP_M + 0.5))
  -- slopes at the points (non-uniform Catmull-Rom, shortest neighbour rules: no overshoot next to a long straight)
  local mx, my = {}, {}
  for i = 1, n do
    local a, b = math.max(1, i - 1), math.min(n, i + 1)
    if a == i or b == i then
      local d = math.max(cum[b] - cum[a], 0.01)
      mx[i], my[i] = (x[b] - x[a]) / d, (y[b] - y[a]) / d
    else
      local d0, d1 = math.max(cum[i] - cum[a], 0.01), math.max(cum[b] - cum[i], 0.01)
      local w0, w1 = d1 / (d0 + d1), d0 / (d0 + d1)
      mx[i] = (x[i] - x[a]) / d0 * w0 + (x[b] - x[i]) / d1 * w1
      my[i] = (y[i] - y[a]) / d0 * w0 + (y[b] - y[i]) / d1 * w1
    end
  end
  local i = 1
  for k = 0, steps do
    local s = total * k / steps
    while i < n - 1 and s > cum[i + 1] do i = i + 1 end
    local L = math.max(cum[i + 1] - cum[i], 0.01)
    local t = math.max(0, math.min(1, (s - cum[i]) / L))
    local h00, h10 = (1 + 2 * t) * (1 - t) ^ 2, t * (1 - t) ^ 2
    local h01, h11 = t * t * (3 - 2 * t), t * t * (t - 1)
    X[k + 1] = h00 * x[i] + h10 * L * mx[i] + h01 * x[i + 1] + h11 * L * mx[i + 1]
    Y[k + 1] = h00 * y[i] + h10 * L * my[i] + h01 * y[i + 1] + h11 * L * my[i + 1]
    S[k + 1] = s
  end
  return X, Y, S, total / steps
end

local function smooth(v, step)
  local r = math.ceil(M.SMOOTH_M * 2 / step)
  local w = {}
  for k = -r, r do w[k] = math.exp(-0.5 * (k * step / M.SMOOTH_M) ^ 2) end
  local out, n = {}, #v
  for i = 1, n do
    local m = math.min(r, i - 1, n - i)          -- (even on both sides: the ends stay where they are)
    local sum, tot = 0, 0
    for k = -m, m do sum, tot = sum + v[i + k] * w[k], tot + w[k] end
    out[i] = sum / tot
  end
  return out
end

-- the turn at each sample in radians (positive: right), and the samples' distances along the road
function M.turning(pts)
  local X, Y, S, step = resample(pts)
  X, Y = smooth(X, step), smooth(Y, step)
  local n, turn = #X, {}
  for i = 1, n do turn[i] = 0 end
  for i = 2, n - 1 do
    local ax, ay, bx, by = X[i] - X[i - 1], Y[i] - Y[i - 1], X[i + 1] - X[i], Y[i + 1] - Y[i]
    turn[i] = -math.atan2(ax * by - ay * bx, ax * bx + ay * by)
  end
  return turn, S, step
end

-- { { s0, s1, dir (1 right, -1 left), angle (deg), arcMeters, diameter, raw (diameter of the road itself), descriptor,
--     shape }... } in order
function M.corners(pts)
  if #pts < 3 then return {} end
  local turn, S, step = M.turning(pts)
  local n, limit = #turn, step / M.CORNER_R
  local runs, cur = {}, nil
  for i = 1, n do
    local sign = turn[i] > limit and 1 or (turn[i] < -limit and -1 or 0)
    if cur and sign == cur.dir then cur.b = i
    elseif sign ~= 0 then
      cur = { a = i, b = i, dir = sign }
      runs[#runs + 1] = cur
    else cur = nil end
  end
  local merged = {}
  for _, r in ipairs(runs) do
    local last = merged[#merged]
    if last and last.dir == r.dir and (r.a - last.b) * step <= M.MERGE_M then last.b = r.b
    else merged[#merged + 1] = r end
  end
  local out = {}
  for _, r in ipairs(merged) do
    local total = 0
    for i = r.a, r.b do total = total + turn[i] * r.dir end
    local angle = math.deg(total)
    if angle >= M.MIN_ANGLE then
      local w = math.max(1, math.min(math.floor(M.TIGHT_M / step + 0.5), r.b - r.a + 1))
      local best = 0
      for i = r.a, r.b - w + 1 do
        local s = 0
        for k = i, i + w - 1 do s = s + turn[k] * r.dir end
        best = math.max(best, s)
      end
      local raw = 2 * w * step / math.max(best, 1e-6)
      -- the driving line: a slight bend is nearly straightened by the road's width, a square corner hardly
      local eff = raw + 2 * M.CUT_M / math.max(1 - math.cos(math.min(total, math.pi) / 2), 1e-4)
      local c = { s0 = S[r.a], s1 = S[r.b], dir = r.dir, angle = angle, arcMeters = (r.b - r.a + 1) * step,
        diameter = eff, raw = raw }
      if angle >= M.HAIRPIN_ANGLE and raw <= M.HAIRPIN_D then
        c.descriptor = raw <= M.TIGHT_HAIRPIN_D and 'tightHairpin' or 'hairpin'
      elseif angle >= 75 and angle <= 110 and raw <= 34 then c.descriptor = 'square'
      elseif angle >= M.SHAPE_ANGLE and r.b - r.a >= 7 then
        local mid = math.floor((r.a + r.b) / 2)
        local t1, t2 = 0, 0
        for i = r.a, mid do t1 = t1 + turn[i] * r.dir end
        for i = mid + 1, r.b do t2 = t2 + turn[i] * r.dir end
        t1, t2 = t1 / (mid - r.a + 1), t2 / (r.b - mid)
        if t2 > t1 * M.SHAPE_RATIO then c.shape = 'tightens' elseif t1 > t2 * M.SHAPE_RATIO then c.shape = 'opens' end
      end
      out[#out + 1] = c
    end
  end
  return out
end

-- The stage's pacenotes: { { s (where it starts), s1, corner, before, after (metres to the corner before / after, nil
-- at the ends) }... }; the first has no corner (the distance off the line) when that is long enough to call, the last is
-- the finish.
function M.build(pts)
  local cum = logic.cumulative(pts)
  local L, list = cum[#cum], {}
  local cs = M.corners(pts)
  for _, c in ipairs(cs) do
    if c.s0 < L - 5 then list[#list + 1] = { s = c.s0, s1 = math.min(c.s1, L), corner = c } end
  end
  list[#list + 1] = { s = L, s1 = L, finish = true }
  if list[1].s >= 40 then table.insert(list, 1, { s = 0, s1 = 0 }) end
  for i, p in ipairs(list) do
    if list[i + 1] then p.after = math.max(0, list[i + 1].s - p.s1) end
    if i > 1 then p.before = list[i - 1].after end
  end
  return list
end

return M
