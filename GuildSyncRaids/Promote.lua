local _, ns = ...
if not ns.M then return end
local addonName = ... -- this addon's folder name, matched by the block guard below

-- Promote.lua: #186 part 1. The promote list: raiders on it are promoted to assistant when they join, while this
-- character leads the raid (the game lets only the leader promote). The list is saved per character as
-- GuildSyncRaidsDB.promote = { [key] = name }; in demo it is a memory-only list and nobody is promoted. The rule is
-- InviteRules.PromoteWanted; InvitesView.lua draws the Assistants menu.
-- Also the two pieces InviteReform.lua shares: ns.GroupActionsShut (combat or a boss fight) and ns.GroupGuard (the
-- game's block report during our own calls). C_PartyInfo.PromoteToAssistant and UninviteUnit carry HasRestrictions,
-- so neither is called in combat or under the Encounter restriction.
-- Runs on GROUP_ROSTER_UPDATE (wrapping Tools.lua's ns.OnGroupEvent) and after a fight (ns.AfterCombat). Sends
-- nothing: each promote or block is one local line.

local M = ns.M
local RETRY = 10 -- seconds before the same raider is tried again
local COMBAT_LINE = "In combat: try again after the fight."
local BOSS_LINE = "A boss fight is on: try again after it."

local function call(...) return M.Compat.call(...) end
local function now() return call("GetServerTime") or 0 end
local function noPipes(s) return (string.gsub(tostring(s or ""), "|", "")) end
local function keyOf(name) return (ns.Key and ns.Key(name)) or string.lower(tostring(name or "")) end
local function say(text) ns.Say("Raids: " .. text) end
function ns.InDemo() return (M.Demo()) == true or ns.DB().demo == true end

-- nil while group actions may run, else the line why not: combat (no answer counts as combat, Group.lua's rule) or
-- the Encounter restriction (a missing kind or function counts as open, as Loot.lua).
function ns.GroupActionsShut()
  if call("InCombatLockdown") ~= false then return COMBAT_LINE end
  local kind = type(Enum) == "table" and type(Enum.AddOnRestrictionType) == "table"
    and Enum.AddOnRestrictionType.Encounter or nil
  if kind ~= nil and call("C_RestrictedActions.IsAddOnRestrictionActive", kind) == true then return BOSS_LINE end
  return nil
end

-- The block guard: fn runs; an ADDON_ACTION_BLOCKED / _FORBIDDEN for this addon or the hub during it is kept and
-- answered (the blocked function's name, or "an action"). Outside our calls Tools.lua's handler gets the event; during
-- them another addon's block is dropped (Tools.lua ignores those too).
local guarding, blockedBy = false, nil
local toolsBlocked = ns.OnBlockedEvent
function ns.OnBlockedEvent(event, addon, func)
  if guarding then
    local a = tostring(GuildSync.Compat.Plain(addon) or "")
    if a == addonName or a == "GuildSync" then blockedBy = noPipes(GuildSync.Compat.Plain(func) or "an action") end
    return
  end
  if toolsBlocked then return toolsBlocked(event, addon, func) end
end
function ns.GroupGuard(fn)
  guarding, blockedBy = true, nil
  local good, err = pcall(fn)
  guarding = false
  if not good then error(err, 0) end
  return blockedBy
end

-- ---------- the list ----------

local demoList -- the memory-only list while demo is on

-- The list; a read (write not true) of an unsaved list answers an empty table and saves nothing.
local function list(write)
  if ns.InDemo() then
    demoList = demoList or {}
    return demoList
  end
  demoList = nil
  local db = ns.DB()
  if type(db.promote) == "table" then return db.promote end
  if not write then return {} end
  db.promote = {}
  return db.promote
end

local function sorted(set)
  local out = {}
  for _, name in pairs(set) do out[#out + 1] = name end
  table.sort(out)
  return out
end

function ns.IsPromoted(name) return list()[keyOf(name)] ~= nil end

-- Adds name, or removes it when it is on the list. true when added, false when removed; nil, why for no name.
function ns.TogglePromote(name)
  name = noPipes(name)
  if name == "" then return nil, "no name" end
  local l, k = list(true), keyOf(name)
  if l[k] then
    l[k] = nil
    return false
  end
  l[k] = name
  return true
end

-- The names the Assistants menu offers: tonight's rows (st from ns.InviteState, may be nil), the raid as read out of
-- combat and the list itself, each once, sorted, never this character.
function ns.PromoteCandidates(st)
  local set, me = {}, ns.MyKey()
  local function add(name)
    if type(name) ~= "string" or name == "" then return end
    local k = keyOf(name)
    if k ~= me and not set[k] then set[k] = name end
  end
  st = type(st) == "table" and st or {}
  for _, part in ipairs({ st.list, st.standins, st.extras }) do
    for _, w in ipairs(type(part) == "table" and part or {}) do if not w.nochar then add(w.name) end end
  end
  local rows = ns.RaidRoster()
  for _, r in ipairs(type(rows) == "table" and rows or {}) do add(r.name) end
  for _, name in pairs(list()) do add(name) end
  return sorted(set)
end

-- ---------- promoting ----------

local tried, missingSaid = {}, false

-- Promotes the raiders on the list who are in the raid and plainly neither leader nor assistant, at most once per
-- raider per RETRY seconds. Only while this character leads a raid, out of combat and outside a boss fight; never in
-- demo.
function ns.PromoteNow()
  local l = list() -- first: an empty list reads nothing of the group
  if next(l) == nil or ns.InDemo() then return end
  if ns.GroupKind() ~= "raid" or call("UnitIsGroupLeader", "player") ~= true or ns.GroupActionsShut() then return end
  local rows, why = ns.RaidRoster()
  if type(rows) ~= "table" or why ~= nil then return end
  for _, r in ipairs(rows) do
    local lead, assist = call("UnitIsGroupLeader", r.unit), call("UnitIsGroupAssistant", r.unit)
    if lead == true or assist == true then r.ranked = true
    elseif lead == false and assist == false then r.ranked = false end -- anything else stays unknown
  end
  local t = now()
  for _, r in ipairs(ns.InviteRules.PromoteWanted(rows, l, ns.MyKey())) do
    if not (tried[r.key] and t - tried[r.key] < RETRY) then
      tried[r.key] = t
      local ran
      local blocked = ns.GroupGuard(function() ran = M.Compat.Try("C_PartyInfo.PromoteToAssistant", r.name) end)
      local name = noPipes(r.name)
      if blocked then
        say("the game blocked " .. blocked .. ": promote " .. name .. " by hand.")
      elseif ran then
        say("promoted " .. name .. " to assistant (promote list).")
      elseif not missingSaid then
        missingSaid = true
        say("Promoting is not available on this client: promote by hand.")
      end
    end
  end
end

local toolsGroup = ns.OnGroupEvent
function ns.OnGroupEvent(event, ...)
  if toolsGroup then M.Safe(toolsGroup, event, ...) end
  ns.PromoteNow()
end
ns.AfterCombat(function() ns.PromoteNow() end)
