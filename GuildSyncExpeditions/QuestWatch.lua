-- GuildSyncExpeditions QuestWatch.lua: finishes open writs from what the client reports (slice H plan, Task 2).
--   ns.BringCount(writ) -> n | nil
-- One function in ns.EventHooks and one in ns.LoginHooks. It only reads: nothing is sent or clicked for the player.

local _, ns = ...
if not ns.M then return end

local M = ns.M
local Plain = GuildSync.Compat.Plain
local D = ns.QuestData

local TICK = 10 -- seconds between position re-reads while a place writ on this map waits
-- A talk writ's npc targeted within the game's own interact range (UnitIsInInteractRange: where a right-click would
-- talk to it, a few yards) opens the talk box; its button finishes the writ. Not every npc has a talk window.
local RECHECK = 1 -- seconds between range re-reads while a talk writ's npc is the target

local ticking, nearing = false, false

local function eachOpen(kind, fn)
  -- A game event must not create a saved part.
  if not M.Demo() and (type(GuildSyncExpeditionsDB) ~= "table" or GuildSyncExpeditionsDB.quests == nil) then return end
  for _, open in ipairs(ns.OpenWrits()) do
    local w = D.BY_ID[open.id]
    if w.kind == kind then fn(w) end
  end
end

-- The npc id is the 6th dash field of a Creature GUID.
local function creatureId(guid)
  guid = Plain(guid)
  if type(guid) ~= "string" then return nil end
  return tonumber(string.match(guid, "^Creature%-[^-]*%-[^-]*%-[^-]*%-[^-]*%-([^-]*)"))
end

local function lists(w, npc)
  for _, id in ipairs(w.npcs) do
    if id == npc then return true end
  end
  return false
end

-- The o2878 mail capture replaces the MAIL branch and countOf.
local function countOf(writ)
  local n = M.Compat.call("C_Item.GetItemCount", writ.item)
  if type(n) == "number" then return n end
  return nil
end
ns.BringCount = countOf

local function atSpot(w, map)
  if not w.pos then return true end
  local p = M.Compat.call("C_Map.GetPlayerMapPosition", map, "player")
  if type(p) ~= "table" then return false end
  local x, y = Plain(p.x), Plain(p.y)
  if type(x) ~= "number" or type(y) ~= "number" then return false end
  local dx, dy = x - w.pos.x, y - w.pos.y
  return dx * dx + dy * dy <= w.radius * w.radius
end

-- Finishes what this map and spot complete; true when a place writ on this map stays open.
local function checkPlaces()
  local map = M.Compat.call("C_Map.GetBestMapForUnit", "player")
  if type(map) ~= "number" then return false end
  local waiting = false
  eachOpen("go", function(w)
    if w.map ~= map then return end
    if atSpot(w, map) then ns.FinishWrit(w.id) else waiting = true end
  end)
  return waiting
end

local function watchPlaces()
  if not checkPlaces() or ticking then return end
  ticking = true
  M.After(TICK, function()
    ticking = false -- first, so a throw below cannot end the loop for the session
    if M.Demo() then return end
    watchPlaces()
  end)
end

local function onKill(killer, victim)
  killer = Plain(killer)
  if type(killer) ~= "string" or killer ~= M.Compat.call("UnitGUID", "player") then return end
  local npc = creatureId(victim)
  if not npc then return end
  eachOpen("kill", function(w)
    if lists(w, npc) then ns.AddWritProgress(w.id, 1) end
  end)
end

-- The first open talk writ the target's npc completes, or nil.
local function talkWrit()
  local npc = creatureId(M.Compat.call("UnitGUID", "target"))
  if not npc then return nil end
  local found
  eachOpen("talk", function(w)
    if not found and lists(w, npc) then found = w end
  end)
  return found
end

-- Shows the talk box (TalkBox.lua) while the writ's npc is targeted within range, hides it otherwise; true while that
-- npc stays the target, so the range is read again.
local function checkTalk()
  local w = talkWrit()
  local near = w and M.Compat.call("UnitIsInInteractRange", "target") == true
  ns.ShowTalk(near and w or nil)
  return w ~= nil
end

local function watchTalk()
  if not checkTalk() or nearing then return end
  nearing = true
  M.After(RECHECK, function()
    nearing = false -- first, so a throw below cannot end the loop for the session
    if M.Demo() then return end
    watchTalk()
  end)
end

local function onMail()
  eachOpen("bring", function(w)
    local n = countOf(w)
    if n and n >= w.need then ns.FinishWrit(w.id) end
  end)
end

ns.EventHooks[#ns.EventHooks + 1] = function(event, ...)
  if M.Demo() then return end
  if event == "ZONE_CHANGED_NEW_AREA" then
    watchPlaces()
  elseif event == "PARTY_KILL" then
    onKill(...)
  elseif event == "PLAYER_TARGET_CHANGED" then
    watchTalk()
  elseif event == "MAIL_SHOW" then
    onMail()
  end
end

ns.LoginHooks[#ns.LoginHooks + 1] = function()
  if M.Demo() then return end
  watchPlaces()
end
