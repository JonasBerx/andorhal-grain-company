local _, ns = ...
if not ns.M then return end

-- PullTimer.lua (#180 part 1): the Pull and Break buttons of the raid bar (MarkerBar.lua). Pull runs the pull
-- countdown with the saved seconds (Pulls.lua's ns.PullSlash: the game's own C_PartyInfo.DoCountdown, which every
-- raider sees with or without the addon), Break the break timer with the saved minutes (Timer.lua's ns.TimerSlash: the
-- raids_r kind T, a bar for every raider with the addon). Both check the raid leader or an assistant in a raid; the
-- click is the key press DoCountdown needs. Their raid warnings go through ns.SayLine with fill false (d224): sent, or
-- dropped with the send option off, never put in the chat box. A break started here says one more line when a minute
-- is left, unless it was replaced or cancelled by then.
-- Saved: GuildSyncRaidsDB.pullTimer = { pull = seconds, brk = minutes }. Exports ns.PullClick, ns.BreakClick and
-- ns.SetPullTimerOption (the Options rows in Raids.lua).

local M = ns.M
-- key = { lowest, highest, default }
local LIMITS = { pull = { 1, 60, ns.PullRules.COUNT }, brk = { 1, ns.TimerRules.MAXMIN, 5 } }

local pending -- the break whose one-minute line is still to come; a newer break takes its place

local function whole(v, l) return type(v) == "number" and v % 1 == 0 and v >= l[1] and v <= l[2] end

local function value(key)
  local db, l = ns.DB(), LIMITS[key]
  local v = type(db.pullTimer) == "table" and db.pullTimer[key] or nil
  if whole(v, l) then return v end
  return l[3]
end

-- key "pull" (seconds) | "brk" (minutes); true when saved, nil for anything else.
function ns.SetPullTimerOption(key, v)
  local l = LIMITS[key]
  if not l or not whole(v, l) then return nil end
  local db = ns.DB()
  if type(db.pullTimer) ~= "table" then db.pullTimer = {} end
  db.pullTimer[key] = v
  return true
end

function ns.PullClick() ns.PullSlash(tostring(value("pull")), false) end

function ns.BreakClick()
  if ns.TimerSlash("break", tostring(value("brk")), false) ~= true then return end -- refused, or demo
  local s = ns.TimerState()
  if s.left <= 60 then return end -- a 1 minute break says no one-minute line
  local token = {}
  pending = token
  M.After(s.left - 60, function()
    local now = ns.TimerState()
    if pending ~= token or now.at ~= s.at or not now.mine or now.left <= 0 then return end
    pending = nil
    ns.SayLine("RAID_WARNING", now.name .. ": 1 min left", false)
  end)
end
