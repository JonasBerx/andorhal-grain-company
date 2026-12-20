local _, ns = ...
if not ns.M then return end
-- InviteReform.lua: #186 part 1. Re-form raid: the leader disbands the group and invites who was in it again. A click
-- (ns.ReformClick) checks and asks first (ns.ReformAsk, Kit.Confirm); OK (ns.ReformRun) removes everyone else with
-- C_PartyInfo.UninviteUnit, then each GROUP_ROSTER_UPDATE takes the next step of InviteRules.ReformStep: alone, invite
-- up to 4; a party with more to come, convert; a raid, invite the rest. It stops after InviteRules.REFORM_MAX seconds,
-- on a block or when someone else leads, naming who is left to invite by hand. Never LeaveParty, nothing in combat or
-- in a boss fight (ns.GroupActionsShut, Promote.lua), nothing in demo. Memory only; one local line per step.

local M = ns.M
local Text = ns.Text
local DEMO_LINE = ns.Text.DEMO
local NOT_LEADER = "Lead the group to re-form the raid."
local NOBODY = "Nobody else is in the group: nothing to re-form."
local RUNNING = "A re-form is already running."
local NO_UNINVITE = "Removing players is not available on this client: re-form by hand."

local function call(...) return M.Compat.call(...) end
local function now() return call("GetServerTime") or 0 end
local function noPipes(s) return (string.gsub(tostring(s or ""), "|", "")) end
local function say(text) ns.Say("Raids: " .. text) end

local reform -- { names, sent, converted, started, out } while a re-form runs

-- nil when a re-form may start now, else the line why not.
local function refusal()
  if reform then return RUNNING end
  if not ns.GroupKind() then return Text.NO_GROUP end
  if call("UnitIsGroupLeader", "player") ~= true then return NOT_LEADER end
  return ns.GroupActionsShut()
end

-- The other members' names as read now, or nil and the line why not.
local function others()
  local rows = ns.RaidRoster()
  if type(rows) ~= "table" then return nil, NOBODY end
  local me, names = ns.MyKey(), {}
  for _, r in ipairs(rows) do
    if r.key ~= me and type(r.name) == "string" then names[#names + 1] = noPipes(r.name) end
  end
  if #names == 0 then return nil, NOBODY end
  return names
end

-- The question; a test may replace it. true when it opened.
function ns.ReformAsk(text, onOk) return M.Kit.Confirm("GSRaidsReform", text, "Re-form", onOk) end

-- One click: nil when the question opened, else the line for the caller.
function ns.ReformClick()
  if ns.InDemo() then return DEMO_LINE end
  local why = refusal()
  if why then return why end
  local names, none = others()
  if not names then return none end
  local rest = #names == 1 and "1 other member" or (#names .. " other members")
  ns.ReformAsk("Disband the group and invite its " .. rest .. " again? Everyone leaves the group,"
    .. " inside an instance too.", function() M.Safe(ns.ReformRun) end)
  return nil
end

local function left()
  local out = {}
  for _, name in ipairs(reform.names) do if not reform.sent[name] then out[#out + 1] = name end end
  return table.concat(out, ", ")
end

local function stop(line)
  say(line)
  reform = nil
end

-- OK on the question: checks again, then removes everyone else.
function ns.ReformRun()
  if ns.InDemo() then return say(DEMO_LINE) end
  local why = refusal()
  if why then return say(why) end
  local names, none = others()
  if not names then return say(none) end
  local removed = {}
  local blocked = ns.GroupGuard(function()
    for _, name in ipairs(names) do
      if M.Compat.Try("C_PartyInfo.UninviteUnit", name) then removed[#removed + 1] = name end
    end
  end)
  if blocked then return say("the game blocked " .. blocked .. ": re-form by hand.") end
  if #removed == 0 then return say(NO_UNINVITE) end
  reform = { names = removed, sent = {}, started = now(), out = true }
  say("Re-forming: removed " .. #removed .. ". The invites follow when the group is gone.")
  M.After(ns.InviteRules.REFORM_MAX + 1, function() M.Safe(ns.ReformNext) end)
end

-- The next step, on each GROUP_ROSTER_UPDATE (and after a fight, and once at the time limit).
function ns.ReformNext()
  if not reform or ns.GroupActionsShut() then return end
  local kind = ns.GroupKind()
  if reform.out and not kind then reform.out = false end
  local a = ns.InviteRules.ReformStep(reform, { kind = kind, leader = call("UnitIsGroupLeader", "player") == true,
    now = now() })
  if a.kind == "stop" then
    local why = a.why == "late" and "Re-form stopped after 2 minutes" or "Re-form stopped: someone else leads the group"
    return stop(why .. ": invite by hand: " .. left() .. ".")
  elseif a.kind == "done" then
    return stop("Re-form done: invited " .. #reform.names .. " again.")
  elseif a.kind == "convert" then
    local ran
    local blocked = ns.GroupGuard(function() ran = M.Compat.Try("C_PartyInfo.ConvertToRaid") end)
    if blocked then return stop("the game blocked " .. blocked .. ": convert by hand, then invite: " .. left() .. ".") end
    if not ran then return stop("Converting to a raid is not available on this client: convert by hand, then invite: "
      .. left() .. ".") end
    reform.converted = true
  elseif a.kind == "invite" then
    local blocked = ns.GroupGuard(function()
      for _, name in ipairs(a.names) do
        if M.Compat.Try("C_PartyInfo.InviteUnit", name) then reform.sent[name] = true end
      end
    end)
    if blocked then
      for _, name in ipairs(a.names) do reform.sent[name] = nil end -- a block counts nobody as invited
      return stop("the game blocked " .. blocked .. ": invite by hand: " .. left() .. ".")
    end
    if next(reform.sent) == nil then return stop("The invite is not available on this client: invite by hand: "
      .. left() .. ".") end
    if left() == "" then return stop("Re-form done: invited " .. #reform.names .. " again.") end
  end
end

local promoteGroup = ns.OnGroupEvent
function ns.OnGroupEvent(event, ...)
  if promoteGroup then M.Safe(promoteGroup, event, ...) end
  ns.ReformNext()
end
ns.AfterCombat(function() ns.ReformNext() end)
