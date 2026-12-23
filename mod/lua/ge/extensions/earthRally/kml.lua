-- Reads a KML into plain tables. Pure Lua (no game calls), tested in tests/test_logic.py.
local M = {}

local ENT = { amp = '&', lt = '<', gt = '>', quot = '"', apos = "'" }

local function utf8char(n)
  if not n or n < 0 or n > 0x10FFFF then return '' end
  if n < 0x80 then return string.char(n) end
  if n < 0x800 then return string.char(0xC0 + math.floor(n / 64), 0x80 + n % 64) end
  if n < 0x10000 then
    return string.char(0xE0 + math.floor(n / 4096), 0x80 + math.floor(n / 64) % 64, 0x80 + n % 64)
  end
  return string.char(0xF0 + math.floor(n / 262144), 0x80 + math.floor(n / 4096) % 64,
    0x80 + math.floor(n / 64) % 64, 0x80 + n % 64)
end

local function unescape(s)
  s = s:gsub('&#[xX](%x+);', function(h) return utf8char(tonumber(h, 16)) end)
  s = s:gsub('&#(%d+);', function(d) return utf8char(tonumber(d)) end)
  return (s:gsub('&(%a+);', ENT))
end

local function trim(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end

-- "lon,lat[,alt] lon,lat ..." -> { { lat, lon }... }, repeated points dropped
local function coords(text)
  local out = {}
  for tok in text:gmatch('%S+') do
    local lon, lat = tok:match('^([^,]+),([^,]+)')
    lon, lat = tonumber(lon), tonumber(lat)
    if lon and lat and math.abs(lat) <= 90 and math.abs(lon) <= 180 then
      local last = out[#out]
      if not last or last[1] ~= lat or last[2] ~= lon then out[#out + 1] = { lat, lon } end
    end
  end
  return out
end

-- { name, placemarks = { { name, folder, folderId, style, points = {{lat,lon}...}, lines = { {{lat,lon}...}... } }... } }
-- or nil and why. Lines are also read from <gx:Track> (a recorded drive).
function M.parse(xml)
  if type(xml) ~= 'string' or xml == '' then return nil, 'empty file' end
  xml = xml:gsub('^\239\187\191', '')
  if xml:sub(1, 2) == 'PK' then return nil, 'this is a KMZ: save it as KML from Google Earth' end
  if not xml:find('<[%w:]*kml') and not xml:find('<[%w:]*Placemark') then return nil, 'not a KML file' end
  xml = xml:gsub('<!%-%-.-%-%->', '')
  xml = xml:gsub('<!%[CDATA%[(.-)%]%]>', function(t)
    return (t:gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;'))
  end)
  local doc = { name = nil, placemarks = {} }
  local folders, folderSerial = {}, 0     -- the open <Folder>s
  local pm, text, inLine, inTrack, track, dataName = nil, '', false, false, nil, nil
  local pos = 1
  while true do
    local a, b, close, tag, attrs = xml:find('<(/?)([%w:_%-]+)([^>]*)>', pos)
    if not a then break end
    text = xml:sub(pos, a - 1)
    pos = b + 1
    tag = tag:match('([^:]+)$')
    local empty = attrs:sub(-1) == '/'
    if close == '' then
      if not empty then
        if tag == 'Folder' then
          folderSerial = folderSerial + 1
          folders[#folders + 1] = { id = folderSerial }
        elseif tag == 'Placemark' then
          local f = folders[#folders]
          pm = { folderRef = f, points = {}, lines = {} }
        elseif tag == 'LineString' then inLine = true
        elseif tag == 'Data' and pm then dataName = attrs:match('name%s*=%s*["\']([^"\']*)')
        elseif tag == 'Track' then inTrack, track = true, {} end
      end
    else
      if tag == 'name' then
        local n = trim(unescape(text))
        if pm then pm.name = pm.name or n
        elseif #folders > 0 then folders[#folders].name = folders[#folders].name or n
        else doc.name = doc.name or n end
      elseif tag == 'styleUrl' and pm then pm.style = trim(text)
      elseif tag == 'value' and pm and dataName then
        pm.data = pm.data or {}
        pm.data[dataName] = trim(unescape(text))
        if dataName == 'earthRallyPoints' then
          local v = coords(text)
          pm.vias = #v >= 2 and v or nil
        end
        dataName = nil
      elseif tag == 'coordinates' and pm then
        local c = coords(text)
        if inLine then
          if #c >= 2 then pm.lines[#pm.lines + 1] = c end
        elseif #c == 1 then pm.points[#pm.points + 1] = c[1] end
      elseif tag == 'coord' and inTrack then
        local lon, lat = text:match('(%S+)%s+(%S+)')
        lon, lat = tonumber(lon), tonumber(lat)
        if lon and lat then track[#track + 1] = { lat, lon } end
      elseif tag == 'LineString' then inLine = false
      elseif tag == 'Track' then
        if pm and track and #track >= 2 then pm.lines[#pm.lines + 1] = track end
        inTrack, track = false, nil
      elseif tag == 'Folder' then folders[#folders] = nil
      elseif tag == 'Placemark' and pm then
        local f = pm.folderRef
        pm.folderRef = nil
        pm.folder, pm.folderId = f and f.name or nil, f and f.id or 0
        pm.name = pm.name or ''
        doc.placemarks[#doc.placemarks + 1] = pm
        pm = nil
      end
    end
  end
  if #doc.placemarks == 0 then return nil, 'no placemarks in the KML' end
  return doc
end

------------------------------------------------------------------------------------------
-- writing: what the rally creator saves

M.coords = coords
M.CREATOR = '<!-- Earth Rally creator -->'

local function esc(s) return (tostring(s or ''):gsub('[%z\1-\31]', ' '):gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;')) end
local function lonlat(pts)
  local out = {}
  for i, p in ipairs(pts) do out[i] = string.format('%.6f,%.6f', p[2], p[1]) end
  return table.concat(out, ' ')
end

-- r: { name, parc, service, finish, start = { lat, lon } or nil, liaisons = { { points, vias }... }, stages = { { name = 'SS 1 - X',
--   points, vias, snap, marks = { startAt, finishAt, stopAt, tcAt, own = { ... } } }... } }
function M.write(r)
  local o = { '<?xml version="1.0" encoding="UTF-8"?>', M.CREATOR, '<kml xmlns="http://www.opengis.net/kml/2.2">', '<Document>',
    '<name>' .. esc(r.name) .. '</name>' }
  local function add(s) o[#o + 1] = s end
  local function point(name, p)
    if p then add('<Placemark><name>' .. name .. '</name><Point><coordinates>' .. lonlat({ p }) .. '</coordinates></Point></Placemark>') end
  end
  point('Closed Park', r.parc)
  point('Start', r.start)
  point('Service', r.service)
  point('Finish', r.finish)
  local function clicked(vias, snap)
    if vias and #vias > 0 then
      add('<ExtendedData><Data name="earthRallyPoints"><value>' .. lonlat(vias) .. '</value></Data>' .. (snap == nil and ''
        or '<Data name="earthRallySnap"><value>' .. (snap and '1' or '0') .. '</value></Data>') .. '</ExtendedData>')
    end
  end
  for _, st in ipairs(r.stages) do
    add('<Folder><name>' .. esc(st.name) .. '</name>')
    add('<Placemark><name>' .. esc(st.name) .. '</name>')
    clicked(st.vias, st.snap ~= false)
    add('<LineString><tessellate>1</tessellate><coordinates>' .. lonlat(st.points) .. '</coordinates></LineString></Placemark>')
    local m = st.marks or {}
    point('Start', m.startAt)
    point('Finish', m.finishAt)
    point('Time control', m.tcAt)
    point('Stop', m.stopAt)
    for i, p in ipairs(m.own or {}) do point('CP' .. i, p) end
    add('</Folder>')
  end
  for i, l in ipairs(r.liaisons or {}) do
    add('<Placemark><name>Road section ' .. i .. '</name>')
    clicked(l.vias)
    add('<LineString><tessellate>1</tessellate><coordinates>' .. lonlat(l.points) .. '</coordinates></LineString></Placemark>')
  end
  add('</Document>')
  add('</kml>')
  return table.concat(o, '\n') .. '\n'
end

return M
