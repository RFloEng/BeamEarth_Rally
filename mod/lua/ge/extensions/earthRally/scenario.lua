-- Each rally of the KML folder as a scenario of the game's Scenarios menu, on BeamNG.Earth's level. The menu reads
-- scenarios from files, so one is written for each KML (in the user folder, never in BeamNG.Earth's).
-- The scenario is only the way in: its flowgraph is empty, core.lua starts the level and the rally.
local M = {}
local DIR = '/levels/beamng_earth/scenarios/'
local PREFIX = 'earth_rally_'
local FLOW = '/lua/ge/extensions/earthRally/scenario.flow.json'

local function slug(file)
  return PREFIX .. (file:match('([^/]+)$'):gsub('%.[kK][mM][lL]$', ''):gsub('[^%w]+', '_'):lower())
end

-- pure: the text shown in the menu
function M.describe(r, items, logic)
  local lines, total, n = {}, 0, 0
  local len = {}
  for i, st in ipairs(r.stages) do
    local c = logic.cumulative(st.points)
    len[i] = c[#c]
  end
  for _, it in ipairs(items) do
    if it.kind == 'stage' then
      n, total = n + 1, total + len[it.stage]
      lines[#lines + 1] = string.format('SS%d %s, %.1f km', it.n, it.name, len[it.stage] / 1000)
    elseif it.kind == 'service' then lines[#lines + 1] = 'Service' end
  end
  return string.format('%d special stages, %.1f km, with the road sections between them in traffic. %s.', n, total / 1000,
    table.concat(lines, '. ')), n
end

-- rallies: { { file, name, text }... }. Writes the scenarios, drops those whose KML is gone.
function M.sync(rallies)
  local keep = {}
  for _, r in ipairs(rallies) do
    local name, k = slug(r.file), 1
    while keep[name] do k = k + 1 name = slug(r.file) .. '_' .. k end
    keep[name] = true
    local path = DIR .. name .. '.json'
    local old = FS:fileExists(path) and jsonReadFile(path)
    old = old and old[1]
    if not old or old.name ~= r.name or old.description ~= r.text or old.earthRally ~= r.file then
      jsonWriteFile(path, { { name = r.name, description = r.text, authors = 'Earth Rally', difficulty = 40,
        date = old and old.date or os.time(), flowgraph = FLOW, previews = { 'earth_rally.jpg' }, earthRally = r.file } }, true)
    end
  end
  for _, path in ipairs(FS:findFiles(DIR, PREFIX .. '*.json', 0, false, false)) do
    local name = path:match('([^/]+)%.json$')
    if name and not keep[name] then
      local d = jsonReadFile(path)
      if d and d[1] and d[1].earthRally then FS:removeFile(path) end        -- (only one of ours)
    end
  end
end

-- the KML of a started scenario, or nil when it is not ours
function M.fileOf(sc)
  if type(sc) ~= 'table' or sc.flowgraph ~= FLOW then return nil end
  if sc.earthRally then return sc.earthRally end
  local d = sc.sourceFile and jsonReadFile(sc.sourceFile)
  return d and d[1] and d[1].earthRally
end

return M
