local _, ns = ...
if not ns.M then return end
local addonName = ... -- this addon's folder name, matched by the block guard below

-- Promote.lua: #186 part 1. The promote list: raiders on it are promoted to assistant when they join, while this
-- character leads the raid (the game lets only the leader promote). The list is saved per character as
-- GuildSyncRaidsDB.promote = { [key] = name }; in demo it is a memory-only list and nobody is promoted. The rule is
-- InviteRules.PromoteWanted; Setup.lua's right-click menu ticks it (q217).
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
-- One game call through M.Compat.Try under the guard; says nothing. true when the client took it, false when it is
-- missing, else the name of what the game blocked. Promote.lua and Setup.lua use it.
function ns.GroupTry(...)
  local args, n = { ... }, select("#", ...)
  local ran
  local blocked = ns.GroupGuard(function() ran = M.Compat.Try(unpack(args, 1, n)) end)
  if blocked then return blocked end
  return ran and true or false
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
function ns.HasPromoteList() return next(list()) ~= nil end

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

-- The names Setup's Assistants menu offers: tonight's rows (st from ns.InviteState, may be nil), the raid as read out of
-- combat, the list itself and the names in extra (Setup.lua's guild list; may be nil), each once, sorted, never this
-- character.
function ns.PromoteCandidates(st, extra)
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
  for _, name in ipairs(type(extra) == "table" and extra or {}) do add(name) end
  return sorted(set)
end

-- ---------- promoting ----------

local tried, missingSaid = {}, false

-- The raiders on the list who are in the raid and plainly neither leader nor assistant (InviteRules.PromoteWanted),
-- or nil: an empty list (read first, so it reads nothing of the group), demo, not leading a raid, combat or a boss
-- fight, or a raid that cannot be read. ns.PromoteNow and Setup.lua's click share it.
function ns.PromoteTargets()
  local l = list()
  if next(l) == nil or ns.InDemo() then return nil end
  if ns.GroupKind() ~= "raid" or call("UnitIsGroupLeader", "player") ~= true or ns.GroupActionsShut() then return nil end
  local rows, why = ns.RaidRoster()
  if type(rows) ~= "table" or why ~= nil then return nil end
  for _, r in ipairs(rows) do
    local lead, assist = call("UnitIsGroupLeader", r.unit), call("UnitIsGroupAssistant", r.unit)
    if lead == true or assist == true then r.ranked = true
    elseif lead == false and assist == false then r.ranked = false end -- anything else stays unknown
  end
  return ns.InviteRules.PromoteWanted(rows, l, ns.MyKey())
end

-- Promotes ns.PromoteTargets(), at most once per raider per RETRY seconds, one local line each.
function ns.PromoteNow()
  local targets = ns.PromoteTargets()
  if not targets then return end
  local t = now()
  for _, r in ipairs(targets) do
    if not (tried[r.key] and t - tried[r.key] < RETRY) then
      tried[r.key] = t
      local done = ns.GroupTry("C_PartyInfo.PromoteToAssistant", r.name)
      local name = noPipes(r.name)
      if type(done) == "string" then
        say("the game blocked " .. done .. ": promote " .. name .. " by hand.")
      elseif done then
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
