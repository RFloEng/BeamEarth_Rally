-- Reads the pacenotes of notes.lua out with BeamNG's own rally mode: the co-driver (voice, style, language) chosen in
-- Options > Gameplay > Rally, his timing setting, and the pacenote cards at the top of the screen.
local M = {}
local TAG = 'earthRally'
local R = '/lua/ge/extensions/gameplay/rally/'

local voicepack, util, timing
local entry, text, visual, audio          -- the co-driver
local notes, nextNote, shown = nil, 1, {}
local clock, busyUntil = 0, 0
local serial = 0
local MPH = 2.23694

local function setting(name, default)
  local ok, v = pcall(settings.getValue, name)
  if not ok or v == nil then return default end
  return v
end

-- The co-driver of the player's settings; without a usable one, the game's default. False when the game has none.
function M.load()
  if audio then return true end
  local ok, err = pcall(function()
    voicepack, util, timing = require(R .. 'voicepack'), require(R .. 'util'), require(R .. 'codriverTiming')
    local _, e = voicepack.resolveEffectiveEntry(nil, { type = 'preferences' }, { globalOnly = true })
    if not (e and e.compositorStyle) then
      local all = voicepack.scan()
      e = all[(voicepack.defaultVoicepackId or ''):match('([^:]+)$') or '']
      if not e then for _, v in pairs(all) do if v.compositorStyle then e = v end end end
    end
    if not e then error('no co-driver voice in the game') end
    local t = require(R .. 'compositors/helpers/textCompositor')(e.compositorStyle)
    if not t:load() then error('style ' .. tostring(e.compositorStyle)) end
    t:setVoicepackEntry(e)
    entry, text = e, t
    visual = require(R .. 'compositors/helpers/visualCompositor')(t)
    audio = require(R .. 'audioManager')(nil)
    audio:setVoicepackTiming(e)
  end)
  if not ok then
    audio = nil
    M.error = tostring(err)
    log('W', TAG, 'co-driver: ' .. M.error)
  end
  return ok
end

function M.name() return entry and (entry.label or entry.persona) end

-- a note in the form of BeamNG's structured pacenotes (notebook/structured.lua: slot 4 the corner, 5 after it)
local function structured(n)
  local items = {}
  for i = 1, 6 do items[tostring(i)] = {} end
  local c = n.corner
  if c then
    items['4'] = { type = 'corner', direction = c.dir, intensity = c.diameter, arcDegrees = c.angle, arcMeters = c.arcMeters,
      descriptor = c.descriptor, shape = c.shape }
  end
  if n.finish then items['5'] = { type = 'finish' } end
  return { schemaVersion = 3, items = items }
end

local function distanceWords(n)
  if not text:distanceCallsEnabled() then return nil, nil end
  local before = n.before and text:getDistanceCallShorthand(n.before) or nil      -- "into", "and"
  local after = nil
  if n.after and n.after >= text:getMaxLinkDistance() then
    after = text:distanceToString(math.min(n.after, text:getMaxDistance()))
  end
  return before, after
end

local function clips(entries)
  local meta, out, len = voicepack.getEntryMetadata(entry), {}, 0
  for i, p in ipairs(entries) do
    local base = util.makePacenoteAudioFilename(text:pacenoteHash(p.text))
    local cands = {}
    for _, c in ipairs(voicepack.getAudioCandidatesForEntry(entry, meta, base, p.variant)) do
      if tonumber(c.audioLen) then cands[#cands + 1] = { fname = c.fname, audioLen = tonumber(c.audioLen) } end
    end
    if cands[1] then
      out[#out + 1] = { audioType = 'pacenote', pacenoteFname = cands[1].fname, audioLen = cands[1].audioLen,
        audioCandidates = cands, category = p.category, nextCategory = entries[i + 1] and entries[i + 1].category,
        structuredTimingAfter = 'clip' }
    else M.missing = (M.missing or 0) + 1 M.lastMissing = p.text end
  end
  if out[1] then out[#out].structuredTimingAfter = 'pacenote' end
  for _, o in ipairs(out) do len = len + audio:_audioObjEffectiveLen(o) end
  return out, len
end

local function compile(n)
  local st = structured(n)
  local before, after = distanceWords(n)
  local entries = text:compositePhraseEntries(st, before, after) or {}
  local words = {}
  for i, e in ipairs(entries) do words[i] = e.text end
  n.text = table.concat(words, ' ')
  n.clips, n.len = clips(entries)
  serial = serial + 1
  n.serial = serial
  n.cards = visual:compositeVisual({ name = 'earthRally ' .. serial, id = serial }, st, n.before, n.after)
end

-- The stage's notes ({ s, s1, corner?, before, after, finish? }...), ready to be read from the start.
function M.setNotes(list)
  M.stop()
  if not list or not M.load() then return false end
  M.missing = 0
  local ok, err = pcall(function() for _, n in ipairs(list) do compile(n) end end)
  if not ok then
    M.error = tostring(err)
    log('E', TAG, 'pacenotes: ' .. M.error)
    return false
  end
  if M.missing > 0 then log('W', TAG, M.missing .. ' pacenote words without a recording, e.g. ' .. M.lastMissing) end
  notes, nextNote = list, 1
  return true
end

local function showCards(on)
  if ui_appContainers then pcall(ui_appContainers.setAppVisibility, 'topCenter', 'rally', on) end
end

function M.start() showCards(setting('rallyVisualPacenotes', true)) end

function M.stop()
  notes, nextNote, shown, busyUntil = nil, 1, {}, 0
  if audio then audio:resetQueue() end
  guihooks.trigger('clearAllVisualPacenotes')
  showCards(false)
end

-- One of the co-driver's own lines ('countdown5', 'countdowngo', 'falseStart' ...); false when he has none.
function M.say(name)
  if not audio or not setting('rallyAudioPacenotes', true) then return false end
  local ok, sys = pcall(text.getSystemPacenotes, text, nil, entry)
  local v = ok and sys and sys[name]
  v = v and v[math.random(#v)]
  if not (v and v.audioFname and FS:fileExists(v.audioFname)) then return false end
  local meta = voicepack.getEntryMetadata(entry)[v.audioBasename]
  audio:enqueueSystemPacenote({ name = name, text = v.text, audioFname = v.audioFname }, false, meta and meta.audioLen or 1)
  return true
end

function M.phrase(kind)      -- a single modifier word ('toStop')
  if not audio or not setting('rallyAudioPacenotes', true) then return end
  local items = {}
  for i = 1, 6 do items[tostring(i)] = {} end
  items['5'] = { type = kind }
  local list = clips(text:compositePhraseEntries({ schemaVersion = 3, items = items }) or {})
  audio:enqueueAudioObjs(list)
end

local function call(n)
  M.last = n.text
  M.called = (M.called or 0) + 1
  if setting('rallyAudioPacenotes', true) and n.clips[1] then
    audio:enqueueAudioObjs(n.clips)
    busyUntil = math.max(clock, busyUntil) + n.len
  end
  if setting('rallyVisualPacenotes', true) and n.cards and n.cards[1] then
    guihooks.trigger('showVisualPacenote2', { pacenoteId = n.serial, pacenoteName = n.text, visualPacenotes = n.cards, serialNo = n.serial })
    shown[#shown + 1] = n
  end
end

-- the clips' queue, also when no stage runs
function M.update(dt)
  clock = clock + dt
  if audio then audio:onUpdate(dt, dt, dt) end
end

-- s: metres driven of the stage, speed in m/s. A note is read so that it ends the player's co-driver delay (3 s by
-- default, a little more at speed) before the corner, earlier when others are still being read.
function M.drive(s, speed)
  if not notes then return end
  while notes[nextNote] do
    local n = notes[nextNote]
    if n.s1 + 5 < s and n.corner then nextNote = nextNote + 1          -- behind already (set back on the road further on)
    else
      local delay = timing.delayForSpeed(speed * MPH, entry.enableSpeedScaling, entry.codriverTimingOffsetSeconds)
      local lead = math.max(0, busyUntil - clock) + n.len + delay
      if (n.s - s) / math.max(speed, 10) > lead then break end
      call(n)
      nextNote = nextNote + 1
    end
  end
  while shown[1] and s > shown[1].s1 do
    guihooks.trigger('clearOneVisualPacenote', shown[1].serial)
    table.remove(shown, 1)
  end
end

function M.count() return notes and #notes or 0 end

return M
