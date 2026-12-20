local _, ns = ...
if not ns.M then return end

-- Setup.lua: #266 part 1. One Setup click (the Tonight strip's step 2, InvitesView.lua) readies the raid for its
-- leader: a party is asked to convert to a raid, the loot method and threshold are set from the options, and the
-- named assists in the raid are promoted. The named assists are the promote list (Promote.lua): just converted, its
-- own promotion on joining takes them as the raid forms. Options are saved per character as
-- GuildSyncRaidsDB.setup = { loot, threshold }; the menu (right-click on Setup) also picks assists from the guild list.
-- Only from the click, only for the group's leader, never in combat or a boss fight (ns.GroupActionsShut), inert in
-- demo. Every game call goes through M.Compat.Try under ns.GroupGuard. Sends nothing: the answer is one line.

local M = ns.M
local DEMO_LINE = ns.Text.DEMO
-- The loot methods offered, in menu order: option key, Enum.LootMethod value (LootConstantsDocumentation), label.
-- The fourth field is the strip's short form (the summary under Setup has room for about 12 characters).
local METHODS = { { "group", 3, "Group loot", "Group" }, { "needbeforegreed", 4, "Need before greed", "NBG" },
  { "master", 2, "Master looter", "ML" }, { "freeforall", 0, "Free for all", "FFA" }, { "roundrobin", 1, "Round robin", "RR" } }
-- The thresholds the game's own menu offers (UnitPopupLootThresholdButtonMixin): item quality and label.
local THRESHOLDS = { { 2, "Uncommon" }, { 3, "Rare" }, { 4, "Epic" } }
local DEFAULT = { loot = "master", threshold = 2 }

local function call(...) return M.Compat.call(...) end
local function noPipes(s) return (string.gsub(tostring(s or ""), "|", "")) end

local function find(list, v)
  for _, x in ipairs(list) do if x[1] == v then return x end end
end
local OFFERED = { loot = METHODS, threshold = THRESHOLDS }

-- ---------- the options ----------

-- The saved option ("loot" or "threshold"), or its default when unset or not offered.
function ns.SetupOption(key)
  local s = ns.DB().setup
  local v = type(s) == "table" and s[key] or nil
  if OFFERED[key] and find(OFFERED[key], v) then return v end
  return DEFAULT[key]
end

-- Saves an offered value: true, else false and nothing saved.
function ns.SetSetupOption(key, v)
  if not (OFFERED[key] and find(OFFERED[key], v)) then return false end
  local db = ns.DB()
  if type(db.setup) ~= "table" then db.setup = {} end
  db.setup[key] = v
  return true
end

-- The strip's line under Setup: "<method's short form>, <threshold>".
function ns.SetupStep()
  return find(METHODS, ns.SetupOption("loot"))[4] .. ", " .. find(THRESHOLDS, ns.SetupOption("threshold"))[2]
end

-- The promote list's candidates with the guild list (offline members too): ns.PromoteCandidates does the rest.
local function assistNames()
  local guild, rows = {}, ns.Roster()
  for _, r in pairs(type(rows) == "table" and rows or {}) do if type(r) == "table" then guild[#guild + 1] = r.name end end
  return ns.PromoteCandidates(nil, guild)
end

-- The options menu on owner (the Setup button's right-click): loot method, threshold, and the assists as checkboxes on
-- the promote list. Opened with M.Kit read at call time.
function ns.SetupMenu(owner)
  M.Kit.Menu(owner, function(_, root)
    root:CreateTitle("Loot method")
    local function isLoot(v) return ns.SetupOption("loot") == v end
    local function setLoot(v) ns.SetSetupOption("loot", v) M.RefreshPage() end
    for _, m in ipairs(METHODS) do root:CreateRadio(m[3], isLoot, setLoot, m[1]) end
    root:CreateDivider()
    root:CreateTitle("Threshold")
    local function isThreshold(v) return ns.SetupOption("threshold") == v end
    local function setThreshold(v) ns.SetSetupOption("threshold", v) M.RefreshPage() end
    for _, t in ipairs(THRESHOLDS) do root:CreateRadio(t[2], isThreshold, setThreshold, t[1]) end
    root:CreateDivider()
    root:CreateTitle("Assistants (promoted when they join)")
    local names = assistNames()
    for _, name in ipairs(names) do root:CreateCheckbox(noPipes(name), ns.IsPromoted, ns.TogglePromote, name) end
    if #names > 20 then root:SetScrollMode(400) end
  end)
end

-- ---------- the click ----------

-- why for a refused call's answer (ns.GroupTry's false or a blocked name).
local function why(done)
  if type(done) == "string" then return "the game blocked " .. noPipes(done) end
  return "not on this client"
end

-- One click: returns the result line.
function ns.SetupClick()
  if ns.InDemo() then return DEMO_LINE end
  local shut = ns.GroupActionsShut()
  if shut then return shut end
  local kind = ns.GroupKind()
  if kind ~= "raid" and kind ~= "party" then return ns.Text.NO_GROUP end
  if call("UnitIsGroupLeader", "player") ~= true then return ns.Text.LEADER end
  local did, refused = {}, {}
  local function step(done, what)
    if done == true then did[#did + 1] = what else refused[#refused + 1] = what .. " (" .. why(done) .. ")" end
  end
  local converted = false
  if kind == "party" then
    if call("C_PartyInfo.AllowedToDoPartyConversion", true) == false then -- no answer does not block the ask
      refused[#refused + 1] = "convert to a raid (not allowed now)"
    else
      local done = ns.GroupTry("C_PartyInfo.ConvertToRaid")
      converted = done == true
      if converted then did[#did + 1] = "asked to convert to a raid"
      else refused[#refused + 1] = "convert to a raid (" .. why(done) .. ")" end
    end
  end
  local m = find(METHODS, ns.SetupOption("loot"))
  local what = "loot method " .. m[3]
  if call("C_PartyInfo.GetLootMethod") == m[2] then
    did[#did + 1] = what .. " already"
  elseif call("C_PartyInfo.IsLootMethodAvailable", m[2]) == false then
    refused[#refused + 1] = what .. " (not available)"
  elseif m[1] == "master" then
    step(ns.GroupTry("C_PartyInfo.SetLootMethod", m[2], noPipes(call("UnitName", "player"))), what)
  else
    step(ns.GroupTry("C_PartyInfo.SetLootMethod", m[2]), what)
  end
  local t = find(THRESHOLDS, ns.SetupOption("threshold"))
  what = "threshold " .. t[2]
  if call("GetLootThreshold") == t[1] then did[#did + 1] = what .. " already"
  else step(ns.GroupTry("SetLootThreshold", t[1]), what) end
  if converted then -- not a raid yet: the promote list's own promotion on joining takes them
    if ns.HasPromoteList() then did[#did + 1] = "assists on the promote list are promoted as they join the raid" end
  else
    local promoted = {}
    for _, r in ipairs(ns.PromoteTargets() or {}) do
      local done = ns.GroupTry("C_PartyInfo.PromoteToAssistant", r.name)
      if done == true then
        promoted[#promoted + 1] = ns.Escape(noPipes(r.name))
      elseif done == false then
        refused[#refused + 1] = "promote (not on this client)"
        break
      else
        refused[#refused + 1] = "promote " .. ns.Escape(noPipes(r.name)) .. " (" .. why(done) .. ")"
      end
    end
    if #promoted > 0 then did[#did + 1] = "promoted " .. table.concat(promoted, ", ") end
  end
  local line = "Setup: " .. (#did > 0 and table.concat(did, ", ") or "nothing done") .. "."
  if #refused > 0 then line = line .. " Refused: " .. table.concat(refused, ", ") .. "." end
  return line
end
