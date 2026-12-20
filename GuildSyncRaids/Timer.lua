local _, ns = ...
if not ns.M then return end

-- Timer.lua (#185): the break timer and named timers. /gsraids break <minutes> and /gsraids timer <minutes> <name>
-- (leader or assistant, in a raid, out of combat; "cancel" stops it) send one raids_r kind T (TimerRules.lua, WIRE.md)
-- and say the start as a raid warning through ns.SayLine (the slash is the key press it needs). Every raider with the
-- addon shows a bar for a T from the raid leader or an assistant (ns.LeadsMyRaid); one timer at a time, a new one
-- replaces it, a cancel clears it. When the time is up the starter's bar shows Announce end: its click says the end
-- line, so this file never runs ns.SayLine from a timer (PullTimer.lua's one-minute line does, fill false). A raider's bar hides 10 s after the end, the starter's 60 s after.
-- In /gsync demo the slash shows the bar here and prints the raid warning it would send; nothing is sent.
-- Exports ns.TimerSlash, ns.TimerUsage, ns.TimerState and ns.TimerFrame (tests), ns.RaidsR.T. Saves nothing.

local M, TR = ns.M, ns.TimerRules
local K = M.Kit
local C, T = K.Tokens.colour, K.Tokens.text
local call, Plain = M.Compat.call, GuildSync.Compat.Plain
local WIDTH, HEIGHT, PAD = 260, 26, 4
local HOLD_RAIDER, HOLD_MINE = 10, 60

ns.TimerUsage = "/gsraids break <1-" .. TR.MAXMIN .. "> starts a break timer (minutes); /gsraids timer <1-" .. TR.MAXMIN
  .. "> <name> starts a named timer; /gsraids break cancel or /gsraids timer cancel stops it"

local current -- { name, secs, at, mine } while a timer is shown
local gen = 0 -- the tick loop's generation: a new timer or a clear stops the old loop
local f

local function clear()
  current, gen = nil, gen + 1
  if f then f:Hide() end
end

local function now()
  local raw = call("GetServerTime")
  local t = Plain(raw)
  if type(t) == "number" then return t end
  return nil
end

local function build()
  f = CreateFrame("Frame", nil, UIParent)
  f:Hide()
  f:SetSize(WIDTH, HEIGHT)
  f:SetPoint("TOP", 0, -160)
  f:SetFrameStrata("MEDIUM")
  local bg = f:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(C.panel[1], C.panel[2], C.panel[3], C.panel[4])
  f.fill = f:CreateTexture(nil, "BORDER")
  f.fill:SetPoint("TOPLEFT", PAD, -PAD)
  f.fill:SetHeight(HEIGHT - 2 * PAD)
  f.fill:SetColorTexture(C.cardAccent[1], C.cardAccent[2], C.cardAccent[3], C.cardAccent[4])
  f.announce = K.Button(f, "Announce end", 110)
  f.announce:SetPoint("RIGHT", -PAD, 0)
  f.label = ns.Label(f, T.highlight)
  f.label:SetPoint("LEFT", PAD + 4, 0)
  f.announce:SetScript("OnClick", function()
    if current then ns.SayLine("RAID_WARNING", TR.EndLine(current.name)) end
    clear()
  end)
  f.announce:Hide()
end

local function left()
  local t = now()
  if not current or not t then return 0 end
  return TR.Left(current.at, current.secs, t)
end

local function draw()
  if not f then build() end
  local n = left()
  local width = (WIDTH - 2 * PAD) * (current.secs > 0 and n / current.secs or 0)
  if width < 1 then f.fill:Hide() else
    f.fill:SetWidth(width)
    f.fill:Show()
  end
  local esc = ns.Escape(current.name)
  local ending = n <= 0 and current.mine
  -- the label stops short of Announce end while it shows
  f.label:SetWidth(WIDTH - 2 * PAD - 8 - (ending and 114 or 0))
  if ending then f.announce:Show() else f.announce:Hide() end
  f.label:SetText(n > 0 and (esc .. "  " .. TR.Clock(n)) or ns.Escape(TR.EndLine(current.name)))
  f:Show()
end

-- Once a second while the timer runs and its hold after the end lasts.
local function tick(mine)
  if mine ~= gen or not current then return end
  local t = now()
  local over = t and t - (current.at + current.secs) or 0
  if over >= (current.mine and HOLD_MINE or HOLD_RAIDER) then return clear() end
  draw()
  M.After(1, function() tick(mine) end)
end

local function start(name, secs, at, mine)
  clear()
  current = { name = name, secs = secs, at = at, mine = mine }
  draw()
  local g = gen
  M.After(1, function() tick(g) end)
end

local function say(text) ns.Say("Raids: " .. text) end

-- kind "break" | "timer", arg the slash's rest; fill ns.SayLine's third argument (false from the raid bar's Break
-- button, PullTimer.lua: d224). true only when a timer started here and its T was sent (never in demo).
function ns.TimerSlash(kind, arg, fill)
  local secs, name = TR.Arg(kind, arg)
  if not secs then return say(ns.TimerUsage) end
  if secs == 0 then name = current and current.name or (kind == "break" and TR.BREAK or "Timer") end
  local line = secs > 0 and TR.StartLine(name, secs) or TR.CancelLine(name)
  if M.Demo() then
    if secs > 0 then start(name, secs, now() or 0, true) else clear() end
    return say("demo: would announce " .. line)
  end
  if ns.GroupKind() ~= "raid" then return say(ns.Text.NO_RAID) end
  if not ns.Leads("player") then return say(ns.Text.LEADS) end
  if call("InCombatLockdown") ~= false then return say("In combat: start or cancel the timer after the fight.") end
  local me, t = ns.MyKey(), now()
  if not me or not t then return say("Your character is not known yet. Try again in a moment.") end
  local sent, why = ns.SendRaidsR({ t = "T", by = me, at = t, secs = secs, name = secs > 0 and name or "" })
  if not sent then return say("The timer was not sent (" .. tostring(why) .. ").") end
  if secs > 0 then start(name, secs, t, true) else clear() end
  ns.SayLine("RAID_WARNING", line, fill)
  return secs > 0
end

-- A T heard from another client (the hub drops this client's own): only in a raid, from the raid leader or an
-- assistant, stamped at most FUTURE ahead, not older than the timer shown, and not already over.
local function handle(msg, from)
  if ns.GroupKind() ~= "raid" or not ns.LeadsMyRaid(from) then return end
  local t = now()
  if not t or msg.at > t + TR.FUTURE then return end
  if current and msg.at < current.at then return end -- an older start or cancel that arrived late
  if msg.secs == 0 then return clear() end
  if TR.Left(msg.at, msg.secs, t) <= 0 then return end
  start(msg.name, msg.secs, msg.at, false)
end

-- For tests: a copy of what the bar shows.
function ns.TimerState()
  if not current then return { shown = f ~= nil and f:IsShown() == true } end
  return { name = current.name, secs = current.secs, at = current.at, mine = current.mine, left = left(),
    shown = f:IsShown() == true, announce = f.announce:IsShown() == true, text = f.label:GetText() }
end
function ns.TimerFrame() return f end

if type(ns.RaidsR) == "table" then
  ns.RaidsR.T = { v = 1, unpack = TR.Unpack, pack = TR.Pack, handle = handle,
    subject = function(msg) return "timer", msg.at end }
end
