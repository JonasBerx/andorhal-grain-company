local _, ns = ...
if not ns.M then return end
-- TimerRules.lua (#185): the pure rules of the break timer and named timers. The slash's argument (Arg), the raids_r
-- kind T text (Pack, Unpack; WIRE.md), the time left (Left), the bar's clock (Clock) and the raid warning lines.
-- Nothing here reads the client or sends. ns.Key (Raids.lua) is looked up at call time.

local TR = {}
ns.TimerRules = TR

TR.MAXMIN = 60      -- a timer runs 1 to 60 minutes
TR.NAMEMAX = 24     -- bytes of a timer's name
TR.FUTURE = ns.Rules.FUTURE -- a T stamped more than this many seconds ahead is dropped (Rules.lua)
TR.BREAK = "Break"
local CEIL, KEYMAX = 4102444800, 48

-- A name a raider may see: 1 to NAMEMAX bytes, no field separator, no escape bar, no control character, not blank.
local function goodName(s)
  return type(s) == "string" and #s >= 1 and #s <= TR.NAMEMAX and not string.find(s, "[~|%c]")
    and string.find(s, "%S") ~= nil
end

local function minutes(s)
  if type(s) ~= "string" or not string.find(s, "^%d+$") then return nil end
  local n = tonumber(s)
  if n < 1 or n > TR.MAXMIN then return nil end
  return n * 60
end

-- kind "break" | "timer", arg the slash's rest: seconds and name; 0 to cancel; nil for anything else.
function TR.Arg(kind, arg)
  arg = type(arg) == "string" and arg or ""
  if string.lower(arg) == "cancel" then return 0 end
  if kind == "break" then
    local secs = minutes(arg)
    if not secs then return nil end
    return secs, TR.BREAK
  end
  local m, name = string.match(arg, "^(%S+)%s+(.-)%s*$")
  local secs = minutes(m)
  if not secs or not goodName(name) then return nil end
  return secs, name
end

-- T~<by>~<at>~<secs>~<name>; secs 0 (a cancel) carries an empty name.
function TR.Pack(msg)
  if type(msg) ~= "table" or msg.t ~= "T" then return nil end
  return "T~" .. tostring(msg.by) .. "~" .. tostring(msg.at) .. "~" .. tostring(msg.secs) .. "~" .. tostring(msg.name)
end

function TR.Unpack(text)
  if type(text) ~= "string" or #text > 200 then return nil end
  local f = {}
  for x in (text .. "~"):gmatch("([^~]*)~") do f[#f + 1] = x end
  if #f ~= 5 or f[1] ~= "T" then return nil end
  local by = f[2]
  if #by < 1 or #by > KEYMAX or type(ns.Key) ~= "function" or ns.Key(by) ~= by then return nil end
  if not string.find(f[3], "^%d+$") or not string.find(f[4], "^%d+$") or #f[3] > 10 or #f[4] > 4 then return nil end
  local at, secs = tonumber(f[3]), tonumber(f[4])
  if at > CEIL or secs > TR.MAXMIN * 60 or (secs > 0 and secs < 60) then return nil end
  if secs == 0 then
    if f[5] ~= "" then return nil end
  elseif not goodName(f[5]) then
    return nil
  end
  return { t = "T", by = by, at = at, secs = secs, name = f[5] }
end

-- Whole seconds left at now, never below 0.
function TR.Left(at, secs, now)
  local left = at + secs - now
  if left < 0 then return 0 end
  return left
end

-- m:ss
function TR.Clock(left)
  return string.format("%d:%02d", math.floor(left / 60), left % 60)
end

function TR.StartLine(name, secs) return name .. ": " .. math.floor(secs / 60) .. " min" end
function TR.EndLine(name) return name .. " is over" end
function TR.CancelLine(name) return name .. " cancelled" end
