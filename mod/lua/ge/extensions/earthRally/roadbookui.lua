-- Draws the road book (roadbook.lua): the next turns as tulips, with the total and the partial distance.
local M = {}
local im = ui_imgui

local function u32(r, g, b, a) return im.GetColorU322(im.ImVec4(r, g, b, a or 1)) end

local function arrow(dl, x0, y0, x1, y1, col, w)
  local dx, dy = x1 - x0, y1 - y0
  local L = math.max(math.sqrt(dx * dx + dy * dy), 0.01)
  dx, dy = dx / L, dy / L
  local h = w * 2.2
  im.ImDrawList_AddLine(dl, im.ImVec2(x0, y0), im.ImVec2(x1 - dx * h, y1 - dy * h), col, w)
  im.ImDrawList_AddTriangleFilled(dl, im.ImVec2(x1, y1), im.ImVec2(x1 - dx * h - dy * h * 0.8, y1 - dy * h + dx * h * 0.8),
    im.ImVec2(x1 - dx * h + dy * h * 0.8, y1 - dy * h - dx * h * 0.8), col)
end

-- the tulip of a row in a box of side s at x, y: from the dot at the bottom, the way on with an arrow, the other roads thin
function M.tulip(dl, row, x, y, s)
  local ink, thin = u32(0.05, 0.05, 0.05), u32(0.45, 0.45, 0.45)
  im.ImDrawList_AddRectFilled(dl, im.ImVec2(x, y), im.ImVec2(x + s, y + s), u32(0.96, 0.95, 0.9), 3)
  local cx, cy, R, w = x + s / 2, y + s * 0.52, s * 0.38, s * 0.07
  if row.kind == 'zone' or row.kind == 'control' or row.kind == 'place' then
    local c = row.kind == 'zone' and u32(0.98, 0.8, 0.05) or row.kind == 'control' and u32(0.85, 0.1, 0.1) or u32(0.1, 0.4, 0.8)
    im.ImDrawList_AddCircleFilled(dl, im.ImVec2(cx, y + s / 2), s * 0.36, c, 32)
    if row.kind ~= 'place' then         -- the clock of the boards
      local white = u32(1, 1, 1)
      im.ImDrawList_AddCircle(dl, im.ImVec2(cx, y + s / 2), s * 0.22, white, 32, w * 0.7)
      im.ImDrawList_AddLine(dl, im.ImVec2(cx, y + s / 2), im.ImVec2(cx, y + s * 0.34), white, w * 0.7)
      im.ImDrawList_AddLine(dl, im.ImVec2(cx, y + s / 2), im.ImVec2(cx + s * 0.11, y + s / 2), white, w * 0.7)
    end
    return
  end
  local function spoke(deg, r) local a = math.rad(deg) return cx + math.sin(a) * r, cy - math.cos(a) * r end
  local round = row.kind == 'round'
  local r0 = round and s * 0.13 or 0
  for _, a in ipairs(row.arms or {}) do
    local x0, y0 = spoke(a, r0)
    local x1, y1 = spoke(a, R)
    im.ImDrawList_AddLine(dl, im.ImVec2(x0, y0), im.ImVec2(x1, y1), thin, w * 0.6)
  end
  im.ImDrawList_AddCircleFilled(dl, im.ImVec2(cx, cy + R), w * 1.1, ink, 16)
  im.ImDrawList_AddLine(dl, im.ImVec2(cx, cy + R), im.ImVec2(cx, cy + r0), ink, w)
  if round then im.ImDrawList_AddCircle(dl, im.ImVec2(cx, cy), r0, ink, 24, w * 0.8) end
  local x0, y0 = spoke(row.turn, r0)
  local x1, y1 = spoke(row.turn, R)
  if math.abs(row.turn) > 170 then x0, x1 = x0 - w * 2, x1 - w * 2 end        -- (back beside the way in)
  arrow(dl, x0, y0, x1, y1, ink, w)
end

local function km(m) return string.format('%.2f', m / 1000) end

-- st: { book, pos, off, next, title, target = seconds or nil }; text: core.lua's text function; ROWS rows are shown
local ROWS = 4
function M.draw(st, text, grey, warnColor)
  local b = st.book
  text(string.format('%s   %s km%s', st.title, km(b.length), st.target and string.format('   %d min   %.0f km/h', st.target / 60,
    b.length / st.target * 3.6) or ''), grey)
  if st.off > 100 then text(string.format('Off the road book: %.0f m from its road. The GPS leads you back.', st.off), warnColor) end
  im.Separator()
  local dl, S = im.GetWindowDrawList(), 58
  for i = st.next, math.min(#b.rows, st.next + ROWS - 1) do
    local row = b.rows[i]
    local p = im.GetCursorScreenPos()
    M.tulip(dl, row, p.x, p.y, S)
    im.Dummy(im.ImVec2(S + 4, S))
    im.SameLine()
    im.BeginGroup()
    local left = math.max(0, row.at - st.pos)
    if i == st.next then text(left < 1000 and string.format('in %d m', math.floor(left / 10) * 10) or string.format('in %.1f km', left / 1000))
    else text(km(row.at) .. '   +' .. km(row.part), grey) end
    text(row.text)
    if row.road then text(row.road .. (row.to and '  > ' .. row.to or ''), grey) end
    im.EndGroup()
  end
end

return M
