local _, ns = ...
if not ns.M then return end

-- The gear and talent inspect (#187): the own read (worn items with their permanent enchant, talent points per
-- group), the leader's ask and each raider's answer on raids_r kind I (InspectRules, INSPECT-FORMAT.md), and what a
-- receiver keeps. The game's own inspect works only up close, so each raider reads and sends their own; nothing is
-- read or sent without a leader's ask, in a fight (the answer waits for its end), outside a raid or in demo.
-- raids_r is heard by the whole guild: a report is kept only in a raid, from a sender on this client's raid roster,
-- and an ask is answered only from the leader or an assistant of this raid. Memory only; nothing is saved.

local M = ns.M
local IR = ns.InspectRules
local Plain = GuildSync.Compat.Plain
local call, Try = M.Compat.call, M.Compat.Try

local ASKHOLD, ANSWERHOLD = 10, 30 -- seconds between two asks of this leader, between two answers of this raider
local PAST, AHEAD = 60, 300 -- an ask is answered only when its time is within now - PAST .. now + AHEAD
local HELD_WHY = "Asked a moment ago; wait a few seconds."
local DEMO_WHY = ns.Text.DEMO

local function noDrops() return { bad = 0, raid = 0, roster = 0, old = 0, leader = 0, combat = 0 } end
-- reports: wire key -> the newest kept report; dropped: what was refused, by reason.
local state = { reports = {}, dropped = noDrops() }
local lastAsk, lastAnswer, pending, refreshing

local function now()
  local t = call("GetServerTime")
  return type(t) == "number" and math.floor(t) or nil
end

local function inRaid() return ns.GroupKind() == "raid" end
local function inFight() return call("InCombatLockdown") ~= false end

-- ---------- the own read ----------

-- The points per talent group in the groups' display order (as the game's talent frame shows them), or nil when
-- any part is missing or not a plain number.
local function readTalents()
  local configID = call("C_ClassTalents.GetActiveConfigID")
  if type(configID) ~= "number" then return nil end
  local info = call("C_Traits.GetConfigInfo", configID)
  local tree = type(info) == "table" and type(info.treeIDs) == "table" and Plain(info.treeIDs[1]) or nil
  if type(tree) ~= "number" then return nil end
  local shown = call("C_Traits.GetGroupDisplayInfoByTreeID", tree)
  if type(shown) ~= "table" or #shown == 0 or #shown > IR.MAXTABS then return nil end
  local groups = {}
  for i, g in ipairs(shown) do
    local id, order = type(g) == "table" and Plain(g.groupID), type(g) == "table" and Plain(g.orderIndex)
    if type(id) ~= "number" or type(order) ~= "number" then return nil end
    groups[i] = { id = id, order = order }
  end
  table.sort(groups, function(x, y) return x.order < y.order end)
  local ids = {}
  for i, g in ipairs(groups) do ids[i] = g.id end
  local infos = call("C_Traits.GetGroupCurrencyInfo", configID, ids)
  if type(infos) ~= "table" then return nil end
  local points = {}
  for i, id in ipairs(ids) do
    points[i] = 0 -- a group with no currency info has no points spent (the game's frame shows 0)
    for _, gi in ipairs(infos) do
      if type(gi) == "table" and Plain(gi.traitNodeGroupID) == id then
        local cur = type(gi.currencyInfos) == "table" and gi.currencyInfos[1]
        if type(cur) == "table" then
          local spent = Plain(cur.spent)
          if type(spent) ~= "number" or spent ~= math.floor(spent) or spent < 0 or spent > 99 then return nil end
          points[i] = spent
        end
      end
    end
  end
  return points
end

-- The own read: { gear = { [slot] = { id, ench, suffix } | false }, talents = { n, ... } | nil }, or nil and why ("demo",
-- "combat"). A slot whose call threw, or whose answer is not an item link, is left out (not read); nothing worn is
-- false.
function ns.ReadInspect()
  if M.Demo() then return nil, "demo" end
  if inFight() then return nil, "combat" end
  local gear = {}
  for _, slot in ipairs(IR.SLOTS) do
    local good, link = Try("GetInventoryItemLink", "player", slot)
    if good and link == nil then
      gear[slot] = false
    elseif good then
      local id, ench = IR.Enchant(link)
      if id then
        local _, suffix = ns.Items.Id(link)
        gear[slot] = { id = id, ench = ench, suffix = IR.Suffix(suffix) }
      end
    end
  end
  return { gear = gear, talents = readTalents() }
end

-- ---------- the ask and the answer ----------

-- Ask the raid (leader or assistant): one ask, at most one per ASKHOLD. nil when sent, else the sentence to show.
function ns.InspectAsk()
  if M.Demo() then return DEMO_WHY end
  if not inRaid() then return ns.Text.NO_RAID end
  if not ns.Leads("player") then return ns.Text.LEADS end
  local t = now()
  if not t then return "No server time." end
  if lastAsk and t - lastAsk < ASKHOLD then return HELD_WHY end
  local good, why = ns.SendRaidsR({ t = "I", by = ns.MyKey(), at = t, ask = true })
  if not good then return "Not asked: " .. tostring(why) .. "." end
  lastAsk = t
  return nil
end

-- One answer with a fresh read, at most one per ANSWERHOLD; the hold starts only when the answer went.
local function answer()
  pending = false
  if M.Demo() or not inRaid() then return end
  local t = now()
  if not t or (lastAnswer and t - lastAnswer < ANSWERHOLD) then return end
  local read = ns.ReadInspect()
  if not read then return end
  if ns.SendRaidsR({ t = "I", by = ns.MyKey(), at = t, gear = read.gear, talents = read.talents }) then
    lastAnswer = t
  end
end

local function onAsk(msg, from)
  if M.Demo() or not inRaid() then return end
  if not ns.LeadsMyRaid(from) then
    state.dropped.leader = state.dropped.leader + 1
    return
  end
  local t = now()
  if not t or msg.at < t - PAST or msg.at > t + AHEAD then
    state.dropped.old = state.dropped.old + 1
    return
  end
  if inFight() then pending = true return end -- one deferred answer per fight
  answer()
end

-- The fight's end: the deferred answer, if any (answer checks the raid again).
ns.AfterCombat(function() if pending then answer() end end)

-- ---------- what a receiver keeps ----------

local function refreshSoon()
  if refreshing then return end
  refreshing = true
  M.After(1, function()
    refreshing = false
    if ns.PageState and ns.PageState.card == "inspect" then M.RefreshPage() end
  end)
end

local function onReport(msg)
  if not inRaid() then
    state.dropped.raid = state.dropped.raid + 1
    state.reports = {}
    return
  end
  local t = now()
  if not t or msg.at > t + AHEAD then
    state.dropped.old = state.dropped.old + 1
    return
  end
  local roster = ns.RaidRoster()
  if type(roster) ~= "table" or roster.kind ~= "raid" then
    state.dropped.combat = state.dropped.combat + 1
    return
  end
  local keys = {}
  for _, row in ipairs(roster) do keys[row.key] = true end
  if not keys[msg.by] then
    state.dropped.roster = state.dropped.roster + 1
    return
  end
  for key in pairs(state.reports) do if not keys[key] then state.reports[key] = nil end end
  local old = state.reports[msg.by]
  if old and msg.at <= old.at then
    state.dropped.old = state.dropped.old + 1
    return
  end
  state.reports[msg.by] = msg
  refreshSoon()
end

local function copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = copy(x) end
  return out
end

-- A copy of what this client keeps: { reports = { [key] = msg }, dropped = { [why] = n } }. Outside a raid
-- the kept reports go.
function ns.InspectState()
  if not inRaid() then state.reports = {} end
  return copy(state)
end

-- The raids_r router's owner entry for kind I (Ready.lua). A text the rules refuse counts as bad.
ns.RaidsR.I = {
  v = 1,
  pack = function(msg) return IR.Pack(msg, ns.Key) end,
  unpack = function(text)
    local msg = IR.Unpack(text, ns.Key)
    if msg == nil then state.dropped.bad = state.dropped.bad + 1 end
    return msg
  end,
  subject = function(msg)
    if type(msg) ~= "table" or type(msg.by) ~= "string" then return nil end
    return (msg.ask and "insq:" or "ins:") .. msg.by, msg.at
  end,
  handle = function(msg, from)
    if msg.ask then onAsk(msg, from) else onReport(msg) end
  end,
}
