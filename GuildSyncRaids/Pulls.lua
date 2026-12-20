local _, ns = ...
if not ns.M then return end

-- The pull recorder (S9 L1, Raids 0.5 Pulls): out of combat in a party or raid instance it keeps the last snapshot of
-- the group (PullRules.Snapshot); ENCOUNTER_START stores one pull in ns.DB().pulls and ENCOUNTER_END closes it
-- (PullRules.Start / End). Also ns.PullList (the pulls the Pulls tab shows, demo or saved), the login prune and
-- /gsraids pulls. Nothing is sent. While /gsync demo is on the recorder records nothing (d1237).

local M = ns.M
local PullRules = ns.PullRules
local Plain = GuildSync.Compat.Plain
local call = M.Compat.call

-- Memory only: the last good snapshot and its time, whether a fight is on (set by ENCOUNTER_START), and whether a
-- pull was stored since the last redraw.
local snap, snapAt, inEncounter, dirty

local function now() return Plain(call("GetServerTime")) end

-- The units a snapshot reads: raid1-40 in a raid, else the player and party1-4.
local RAID, PARTY = {}, { "player", "party1", "party2", "party3", "party4" }
for i = 1, 40 do RAID[i] = "raid" .. i end

local function inGroupInstance()
  local _, kind = call("IsInInstance")
  return kind == "party" or kind == "raid"
end

-- Reads the group only when every answer says it is safe: plain false for combat and encounter (anything else, a
-- secret or a missing function included, counts as in a fight), no START seen without its END, in an instance.
-- A dropped snapshot keeps the last good one and its time.
local function snapshot()
  if inEncounter or not inGroupInstance() then return end
  if call("InCombatLockdown") ~= false then return end
  if call("C_InstanceEncounter.IsEncounterInProgress") ~= false then return end
  local inRaid = call("UnitExists", "raid1")
  local units
  if inRaid == true then units = RAID elseif inRaid == false then units = PARTY else return end
  local reads = {}
  for i, unit in ipairs(units) do
    local exists = call("UnitExists", unit)
    local r = { exists = exists }
    if exists == true then
      r.guid = call("UnitGUID", unit)
      r.first, r.second = call("UnitName", unit)
    end
    reads[i] = r
  end
  local people = PullRules.Snapshot(reads)
  if people then snap, snapAt = people, now() end
end

-- After a stored pull, redraws the Raids page (only when it is the shown page) once out of combat (23.pulls-redraw).
local function redraw()
  if not dirty or call("InCombatLockdown") ~= false then return end
  dirty = nil
  M.RefreshPage()
end

-- #180 combat logging: GuildSyncRaidsDB.combatLog = { auto = false when the option is off, ours = PullRules.CombatLog's
-- claim }. Saved, so a reload inside the raid still knows what this addon turned on.
local function logState()
  local db = ns.DB()
  if type(db.combatLog) ~= "table" then db.combatLog = {} end
  return db.combatLog
end

-- initial: PLAYER_ENTERING_WORLD's isInitialLogin. Assumed (BETA-CHECK-180 steps 4b, 4c): the game's logging does not
-- outlive a relog or crash, so a claim from before it is dropped (else a logged-off "on" would read as the player's
-- /combatlog off). If it does outlive one, logging only stays on after the raid: harmless.
local function combatLog(initial)
  local s = logState()
  if initial == true then s.ours = nil end
  local _, kind = call("IsInInstance")
  local logging = call("LoggingCombat")
  local set, ours = PullRules.CombatLog(s.auto ~= false, kind == "raid", logging, s.ours)
  s.ours = ours
  if set ~= nil then call("LoggingCombat", set) end
end

-- The settings row "combatlog". true, or nil and why.
function ns.SetCombatLogOption(on)
  if type(on) ~= "boolean" then return nil, "not true or false" end
  logState().auto = on
  return true
end

function ns.OnPullEvent(event, ...)
  -- d1237: demo records nothing (no read, no snapshot, no pull); the fight flag still follows START, END and zoning,
  -- so a fight that ends in demo does not block snapshots after demo off.
  local demo = M.Demo()
  if event == "ENCOUNTER_START" then
    inEncounter = true
    if demo then return end
    local t = now()
    if type(t) == "number" then
      PullRules.Start(ns.DB().pulls, snap, snapAt, { ... }, t, Plain)
      dirty = true
    end
  elseif event == "ENCOUNTER_END" then
    inEncounter = nil
    if demo then return end
    local t = now()
    if type(t) == "number" then
      PullRules.End(ns.DB().pulls, { ... }, t, Plain)
      dirty = true
    end
    redraw()
  elseif event == "PLAYER_ENTERING_WORLD" then
    -- R-f4: a new zone drops the held snapshot first, so zoning in demo never carries the old group past demo off
    inEncounter, snap, snapAt = nil, nil, nil
    -- #180: combat logging follows raid instances (entering or leaving one always shows a loading screen); local to
    -- this client, nothing recorded, so demo does not stop it
    combatLog((...))
    if demo then return end
    if inGroupInstance() then snapshot() end
  elseif not demo then -- GROUP_ROSTER_UPDATE, PLAYER_REGEN_ENABLED
    snapshot()
    if event == "PLAYER_REGEN_ENABLED" then redraw() end
  end
end

-- The pulls the Pulls tab shows: the demo's made-up ones while demo is on, else the saved list.
function ns.PullList()
  if ns.DemoData then
    local d = ns.DemoData()
    if d then return d.pulls or {} end
  end
  return ns.DB().pulls
end

-- Login: drop pulls older than 35 days and broken entries.
function ns.PullsLogin()
  local t = now()
  if type(t) ~= "number" then return end
  local db = ns.DB()
  db.pulls = PullRules.Prune(db.pulls, t)
end

-- /gsraids pulls: the last 5 saved pulls (never the demo's), boss names escaped.
function ns.PullsChat()
  local list = {}
  for _, p in ipairs(ns.DB().pulls) do
    if type(p) == "table" then
      local q = {}
      for k, v in pairs(p) do q[k] = v end
      if type(q.name) == "string" then q.name = ns.Escape(q.name) end
      list[#list + 1] = q
    end
  end
  for _, line in ipairs(PullRules.ChatLines(list, 5, ns.When)) do ns.Say("Raids: " .. line) end
end

-- #180 /gsraids pull [seconds | cancel]: the raid leader or an assistant starts (or cancels) the game's own countdown,
-- which every raider sees with or without the addon, then says it as a raid warning through ns.SayLine (Chat.lua: sent,
-- or put in the chat box when the send option is off). A slash or macro is a key press, which SayLine needs.
local USAGE = "/gsraids pull [1-" .. PullRules.MAXCOUNT .. "] starts the pull countdown (10 s by default);"
  .. " /gsraids pull cancel stops it"
ns.PullUsage = USAGE

-- fill: ns.SayLine's third argument (false from the raid bar's Pull button, PullTimer.lua: d224).
function ns.PullSlash(arg, fill)
  local n = PullRules.CountdownArg(arg)
  if not n then return ns.Say("Raids: " .. USAGE) end
  local line = n > 0 and ("Pull in " .. n) or "Pull cancelled"
  -- d174: demo prints the raid warning it would send; nothing starts, nothing is said
  if M.Demo() then return ns.Say("Raids: demo: would announce " .. line) end
  if ns.GroupKind() ~= "raid" then return ns.Say("Raids: " .. ns.Text.NO_RAID) end
  if not ns.Leads("player") then return ns.Say("Raids: " .. ns.Text.LEADS) end
  local tried, started = M.Compat.Try("C_PartyInfo.DoCountdown", n)
  if not tried or started == false then
    return ns.Say("Raids: the game did not start the countdown.")
  end
  ns.SayLine("RAID_WARNING", line, fill)
end
