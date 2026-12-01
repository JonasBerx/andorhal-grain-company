local _, ns = ...
if not ns.M then return end

-- The job card (ticket 61, N2). Exports ns.PinBoss, ns.NotesCallArrived, ns.JobCardDataChanged, ns.SetCardOption,
-- ns.OnFightEvent and ns.JobCardFrame. A plain movable frame on the screen parent that shows one boss: the line
-- Your jobs on this boss: (after "Called by <name>. " once that boss is called), each of your jobs in a gold outline
-- (ns.NotesBox, NotesView.lua) with its hint under it, else the no-job line, then the older-copy line and the boss
-- note, each label pooled by key. Opened by Pin (the Notes tab) or by a boss call that names a job you hold in the
-- record's holders for the raid's team. Every change the module makes goes through one combat gate (apply): in a
-- fight it is held (the last one wins) and runs at PLAYER_REGEN_ENABLED. The player's own Close click and drag act at
-- once, outside the gate: the card is not a protected frame. The place is saved in GuildSyncRaidsDB.notes.card (x, y),
-- with the three settings onCall and hideInFight (unset reads on) and follow (unset reads off: after an encounter the
-- card goes to the boss wiped on, or the next after a kill, where you hold a job; acted on out of combat, used once,
-- dropped at the next pull, a call, a Pin or Close). Every text from another player is escaped at draw.
-- This file sends nothing.

local M, NR = ns.M, ns.NotesRules
local K = M.Kit
local C, T = K.Tokens.colour, K.Tokens.text -- a text role is read in a function only (made on the first read)
local call = M.Compat.call
local WIDTH, PAD = 260, 10
local NO_JOB = "You hold no job on this boss."
local AFTER = "after the fight"
local TONIGHT = " (tonight)"
local OLDER = "Your copy of this boss is older than the raid leader's"
local NOTE_MAX = 300 -- bytes of the boss note the card shows

-- s in the inline colour code of a colour token (read in a function: the tokens are made on the first read).
local function tint(s, c)
  local function byte(v) return math.floor((tonumber(v) or 1) * 255 + 0.5) end
  return string.format("|cff%02x%02x%02x%s|r", byte(c[1]), byte(c[2]), byte(c[3]), s)
end

-- The note's first NOTE_MAX bytes cut at a UTF-8 character boundary, and true when it was cut.
local function cut(s)
  if #s <= NOTE_MAX then return s, false end
  local i = NOTE_MAX
  while i > 0 do
    local b = s:byte(i + 1)
    if not (b and b >= 128 and b < 192) then break end -- byte i + 1 continues a character: cut before it
    i = i - 1
  end
  return s:sub(1, i), true
end

local f -- the card
local current -- { ev, boss } while the card is open (or hidden by the fight)
local pending -- the change held back in a fight
local followed -- { name, kill } of the last ENCOUNTER_END while follow is on, until used or dropped
local hiddenByFight, placed = false, false
local boxes = 0 -- the outlines the last draw showed

-- The one combat gate: only a plain false counts as out of combat (a compat call can answer no value at all).
local function fighting()
  local v = call("InCombatLockdown")
  return v ~= false
end

local function apply(change)
  if fighting() then
    pending = change
    return false
  end
  change()
  return true
end

local function finite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end

local function card() return ns.NotesDB().card end

-- The notes store's demo test (NotesStore.lua), the answer in a local first.
-- The follow setting, read without making any saved table (card() would build GuildSyncRaidsDB.notes).
local function followOn()
  local db = GuildSyncRaidsDB
  if type(db) ~= "table" or db.v ~= 1 or type(db.notes) ~= "table" or type(db.notes.card) ~= "table" then
    return false
  end
  return db.notes.card.follow == true
end

local function demo()
  local dd = type(ns.DemoData) == "function" and ns.DemoData()
  return dd ~= nil and dd ~= false
end

-- The boss on the event's notes raid, your jobs on it (tonight's holders where a call set them, else the record's for
-- ev.team), tonight's holders for the boss and its tonight state, or nil.
local function jobsOn(ev, bossId)
  if type(ev) ~= "table" then return nil end
  local raid = ns.NotesFor(ev)
  if type(raid) ~= "table" then return nil end
  local id, boss = tostring(bossId), nil
  for _, b in ipairs(type(raid.bosses) == "table" and raid.bosses or {}) do
    if b.id == id then boss = b end
  end
  if not boss then return nil end
  local tonight = type(ns.NotesTonight) == "function" and ns.NotesTonight(ev) or nil
  local state = type(ns.NotesTonightState) == "function" and ns.NotesTonightState(ev, id) or nil
  local mine = {}
  for _, m in ipairs(NR.YourJobs(raid, ev.team, ns.NotesMyKeys(), ns.Key, tonight)) do
    if m.boss and m.boss.id == id then mine[#mine + 1] = m.job end
  end
  return boss, mine, type(tonight) == "table" and tonight[id] or nil, type(state) == "table" and state or {}
end

local function esc(s) return ns.Escape(tostring(s or "")) end

-- The pooled label under key (made once with font, the grey token when grey), shown with text at (x, -y), w wide.
-- Answers its measured height.
local function line(key, font, grey, text, x, y, w)
  local fs = f.labels[key]
  if not fs then
    fs = ns.Label(f, font)
    if grey then fs:SetTextColor(C.grey[1], C.grey[2], C.grey[3]) end
    f.labels[key] = fs
  end
  fs:ClearAllPoints()
  fs:SetPoint("TOPLEFT", x, -y)
  fs:SetWidth(w)
  fs:SetText(text)
  fs:Show()
  local h = fs:GetStringHeight()
  return tonumber(h) or 0
end

-- Draws current into the card; false when the boss is no longer held. Every label sits on the card at (x, -y), each y
-- from the label above it.
local function draw()
  local boss, mine, over, state = jobsOn(current.ev, current.boss)
  if not boss then return false end
  f.title:SetText(esc(boss.name))
  for _, fs in pairs(f.labels) do fs:Hide() end
  local box = type(ns.NotesBox) == "function" and ns.NotesBox or nil
  if box and boxes > #mine then box(f, f.outlines) end -- only when an earlier draw left more outlines
  boxes = box and #mine or 0
  local W, IW = WIDTH - 2 * PAD, WIDTH - 2 * PAD - 12
  local y = PAD + 30
  local calledBoss, caller = ns.NotesCalled(current.ev.id)
  local head = "Your jobs on this boss:"
  if calledBoss ~= nil and tostring(calledBoss) == tostring(current.boss) and caller then
    head = "Called by " .. esc(caller) .. ". " .. head
  end
  if #mine > 0 then y = y + line("head", T.small, true, head, PAD, y, W) + 8 end
  for i, job in ipairs(mine) do
    local top = y
    local _, tonight = NR.Holders(job, current.ev.team, over)
    y = y + 4 + line("job" .. i, T.highlightSmall, false, esc(job.name) .. (tonight and tint(TONIGHT, C.gold) or ""), PAD + 6, y + 4, IW)
    if type(job.hint) == "string" and job.hint ~= "" then
      y = y + 2 + line("hint" .. i, T.small, true, esc(job.hint), PAD + 6, y + 2, IW)
    end
    y = y + 4
    if box then box(f, f.outlines, "job" .. i, PAD, top, W, y - top, nil, C.gold) end
    y = y + 6
  end
  if #mine == 0 then y = y + line("nojob", T.highlightSmall, false, NO_JOB, PAD, y, W) + 6 end
  if state.copy == "older" then y = y + line("older", T.highlightSmall, false, OLDER, PAD, y, W) + 6 end
  if type(boss.text) == "string" and boss.text ~= "" then
    local note, long = cut(boss.text)
    y = y + line("note", T.small, true, esc(note) .. (long and " ..." or ""), PAD, y, W) + 6
  end
  f:SetHeight(y + PAD)
  return true
end

-- The saved place, read on the first show (the SavedVariable is set only after the files ran); finite numbers only.
local function place()
  local c = card()
  local x, y = c.x, c.y
  f:ClearAllPoints()
  if finite(x) and finite(y) then
    f:SetPoint("TOPLEFT", nil, "BOTTOMLEFT", x, y)
  else
    f:SetPoint("CENTER", 0, 120)
  end
  placed = true
end

local function hide()
  current, hiddenByFight = nil, false
  f:Hide()
end

local function refresh()
  if not current then return end
  if not draw() then hide() end
end

local function open(ev, bossId)
  return function()
    current, hiddenByFight = { ev = ev, boss = bossId }, false
    if not draw() then return hide() end
    if not placed then place() end
    f:Show()
  end
end

local function build()
  f = CreateFrame("Frame", nil, UIParent)
  f:Hide()
  f:SetSize(WIDTH, 80)
  f:SetFrameStrata("MEDIUM")
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:RegisterForDrag("LeftButton")
  -- The player's own drag and Close: at once, also in combat (outside apply).
  f:SetScript("OnDragStart", function(self) self:StartMoving() end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local x, y = self:GetLeft(), self:GetTop()
    if finite(x) and finite(y) then
      local c = card()
      c.x, c.y = x, y
    end
  end)
  local bg = f:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(C.panel[1], C.panel[2], C.panel[3], C.panel[4])
  f.close = K.Button(f, "Close", 70)
  f.close:SetPoint("TOPRIGHT", -PAD, -PAD)
  f.close:SetScript("OnClick", function()
    pending, followed = nil, nil
    hide()
  end)
  f.title = ns.Label(f, T.normal)
  f.title:SetPoint("TOPLEFT", PAD, -PAD - 4)
  f.title:SetWidth(WIDTH - 2 * PAD - 76)
  f.labels = {} -- the pooled lines under the title, by key (draw)
  f.outlines = {} -- the job blocks' outlines (ns.NotesBox)
end

-- Pin on the Notes tab: true, or nil and why when held for the end of the fight.
function ns.PinBoss(ev, bossId)
  followed = nil
  if apply(open(ev, bossId)) then return true end
  return nil, AFTER
end

-- A boss call (RaidsR B): opens the card only for a job you hold in tonight's holders where a call set them, else the
-- record's, while onCall is not false.
function ns.NotesCallArrived(ev, bossId)
  followed = nil -- any later call cancels a remembered encounter
  if card().onCall == false then return end
  local boss, mine = jobsOn(ev, bossId)
  if not boss or #mine == 0 then return end
  apply(open(ev, bossId))
end

-- New notes data: redraws the open card (or hides it when its boss is gone). A change already held in the fight is
-- kept: it draws from the data as it is when it runs.
function ns.JobCardDataChanged()
  if current and not pending then apply(refresh) end
end

function ns.SetCardOption(key, value)
  if key ~= "onCall" and key ~= "hideInFight" and key ~= "follow" then return nil, "unknown option" end
  if type(value) ~= "boolean" then return nil, "not true or false" end
  card()[key] = value
  return true
end

-- The follow (N7), out of combat only: the remembered encounter is used once; the first of tonight's events with a
-- notes raid whose follow target holds a job for you opens through apply. No hit leaves the card as it was.
local function follow()
  local enc = followed
  followed = nil
  if not enc or not followOn() then return end
  if card().onCall == false or demo() then return end
  local v = ns.View()
  local t = call("GetServerTime")
  if type(v) ~= "table" or type(v.events) ~= "table" or type(t) ~= "number" then return end
  for _, ev in ipairs(v.events) do
    local on = ns.Tonight(ev, t, date)
    local raid = on and ns.NotesFor(ev)
    local target = type(raid) == "table" and NR.FollowBoss(raid, enc.name, enc.kill) or nil
    if target then
      local boss, mine = jobsOn(ev, target.id)
      if boss and #mine > 0 then
        apply(open(ev, target.id))
        return
      end
    end
  end
end

-- Routed by Raids.lua for PLAYER_REGEN_DISABLED, PLAYER_REGEN_ENABLED and ENCOUNTER_END. DISABLED drops a remembered
-- encounter; ENCOUNTER_END remembers one while follow is on (not in demo) and follows at once when out of combat. At
-- ENABLED the held change runs, so a held hide still wins and a held refresh redraws a card that is shown again; the
-- follow runs last.
function ns.OnFightEvent(event, ...)
  if event == "PLAYER_REGEN_DISABLED" then followed = nil end -- never outlasts the next pull
  if event == "ENCOUNTER_END" then
    local _, name, _, _, success = ...
    if followOn() and not demo() and type(name) == "string" then
      followed = { name = name, kill = success == 1 or success == true }
      if not fighting() then follow() end
    end
    return
  end
  if fighting() then return end
  if event == "PLAYER_REGEN_DISABLED" then
    if f:IsShown() and card().hideInFight ~= false then
      f:Hide()
      hiddenByFight = true
    end
  elseif event == "PLAYER_REGEN_ENABLED" then
    if type(ns.NotesAfterFight) == "function" then ns.NotesAfterFight() end
    if hiddenByFight then
      hiddenByFight = false
      f:Show()
    end
    local change = pending
    pending = nil
    if change then change() end
    follow()
  end
end

function ns.JobCardFrame() return f end

build()
