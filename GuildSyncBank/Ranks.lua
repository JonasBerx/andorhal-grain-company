-- GuildSyncBank ranks: who is a bank character (brief B4, B5; J22's "waiting for rank names").
-- A bank character is a roster member whose rank name is BANKER (any case) and who counts as officer under the hub's
-- rule (GuildSync.Comm.IsOfficer); its own items and gold are never guild stock (d177: only the guild bank is). Banker powers
-- (d176, #192: guild bank scan, guild gold, the Banker tools) also go to an officer whose rank is named OFFICER (any
-- case) or who is rank index 0, the Guild Master; every bank character has them. Rank names come from C_Club on the
-- hub's rosterRead, every field through GuildSync.Compat.Plain; this character's own rank from GetMemberInfoForSelf at login and on rosterRead. Never read
-- on message arrival. A read in chat lockdown (secret fields) or a partial roster keeps the last map and the saved
-- set, never an empty set.
-- Saved: GuildSyncBankDB.ranks = { map = { [rankIndex] = name }, bank = { [key] = true }, powers = { [key] = true } }.

local _, ns = ...
if not ns.M then return end

local M = ns.M
local BANKER = "banker"
local OFFICER = "officer"
local Ranks = {}
ns.Ranks = Ranks
Ranks.BANKER = BANKER -- the Banker rank name, lower case; Health.lua compares against it

local myRank      -- this character's rank name, this session
local changed = {} -- OnChange listeners, in registration order

local function plain(v) return GuildSync.Compat.Plain(v) end
local function saved() return ns.DB().ranks end

local function clubId() return plain(M.Compat.call("C_Club.GetGuildClubId")) end

-- rankIndex -> name for every index in need, or nil when any one could not be read.
local function readMap(need)
  local map, missing = {}, 0
  for _ in pairs(need) do missing = missing + 1 end
  local club = clubId()
  local ids = club and plain(M.Compat.call("C_Club.GetClubMembers", club))
  if type(ids) == "table" then
    for _, id in ipairs(ids) do
      if missing == 0 then break end
      id = plain(id)
      local info = id and plain(M.Compat.call("C_Club.GetMemberInfo", club, id))
      if type(info) == "table" then
        local name, order = plain(info.guildRank), plain(info.guildRankOrder)
        if type(name) == "string" and type(order) == "number" and need[order - 1] and not map[order - 1] then
          map[order - 1] = name
          missing = missing - 1
        end
      end
    end
  end
  if missing > 0 and GuildSync.Compat.Has("GuildControlGetRankName") then
    for ri in pairs(need) do
      if not map[ri] then
        local name = plain(M.Compat.call("GuildControlGetRankName", ri + 1))
        if type(name) == "string" and name ~= "" then
          map[ri] = name
          missing = missing - 1
        end
      end
    end
  end
  if missing > 0 then return nil end
  return map
end

local function onRosterRead(partial)
  Ranks.ReadSelf()
  if not partial then
    local rows = GuildSync.Comm.Roster()
    local need = {}
    for _, row in pairs(rows) do
      if type(row.rankIndex) == "number" then need[row.rankIndex] = true end
    end
    local db = saved()
    local map = readMap(need)
    if map then db.map = map end
    if type(db.map) == "table" and next(db.map) ~= nil then
      local bank, powers = {}, {}
      for key, row in pairs(rows) do
        local name = db.map[row.rankIndex]
        name = type(name) == "string" and name:lower()
        if GuildSync.Comm.IsOfficer(key) then
          if name == BANKER then bank[key] = true end
          if name == BANKER or name == OFFICER or row.rankIndex == 0 then powers[key] = true end
        end
      end
      db.bank, db.powers = bank, powers
    end
  end
  for i = 1, #changed do M.Safe(changed[i]) end
end

-- "noroster": the roster is read and holds nobody; "waiting": no roster yet, or no rank names ever read; "ready".
function Ranks.State()
  local rows, _, _, known = GuildSync.Comm.Roster()
  if not known then return "waiting" end
  if next(rows) == nil then return "noroster" end
  local map = saved().map
  if type(map) == "table" and next(map) ~= nil then return "ready" end
  return "waiting"
end

function Ranks.IsBankChar(key)
  local bank = saved().bank
  return type(bank) == "table" and key ~= nil and bank[key] == true
end

-- Banker powers (d176): a bank character, or an officer on the Officer rank or rank index 0.
function Ranks.HasPowers(key)
  local powers = saved().powers
  return Ranks.IsBankChar(key) or (type(powers) == "table" and key ~= nil and powers[key] == true)
end

function Ranks.Mine()
  return myRank, GuildSync.Comm.IsOfficer(GuildSync.Comm.MyKey() or "")
end

function Ranks.ReadSelf()
  local club = clubId()
  local info = club and plain(M.Compat.call("C_Club.GetMemberInfoForSelf", club))
  if type(info) ~= "table" then return end
  local name = plain(info.guildRank)
  if type(name) == "string" then myRank = name end
end

function Ranks.Who(key)
  return { key = key, bank = Ranks.IsBankChar(key), powers = Ranks.HasPowers(key), officer = GuildSync.Comm.IsOfficer(key) }
end

function Ranks.Ctx(now)
  return {
    now = now,
    me = GuildSync.Comm.MyKey(),
    roster = (GuildSync.Comm.Roster()),
    isBankChar = Ranks.IsBankChar,
    hasPowers = Ranks.HasPowers,
    isOfficer = function(key) return GuildSync.Comm.IsOfficer(key) end,
    keyOf = GuildSync.Comm.Key,
    limits = ns.LIMITS,
  }
end

function Ranks.RanksLine()
  if Ranks.State() ~= "ready" then return "waiting for rank names" end
  return nil
end

-- ---------- the hub's officer hooks (API 12, issue #149) ----------

-- Roles() -> { { label = "Banker", yes, why } } | nil: nil (unknown) until the roster is read whole and rank names are.
function Ranks.Roles()
  local _, partial, _, known = GuildSync.Comm.Roster()
  if not known or partial or Ranks.State() ~= "ready" then return nil end
  local rank, officer = Ranks.Mine()
  local me = GuildSync.Comm.MyKey()
  local row = me and GuildSync.Comm.Member(me)
  local lower = type(rank) == "string" and rank:lower()
  local named = lower == BANKER and "rank named Banker" or lower == OFFICER and "rank named Officer"
    or row and row.rankIndex == 0 and "Guild Master"
  local why = not named and "rank not named Banker"
    or officer and named or named .. ", not counted as an officer"
  return { { label = "Banker", yes = named and officer and true or false, why = why } }
end

local function plural(n, word) return n .. " " .. word .. (n == 1 and "" or "s") end

-- Needs() -> count | nil, line, open: for a character with banker powers, open member requests plus pending sends (those the Banker
-- tab's Cancel send hid on this client left out, PageBanker.lua's hideKey); 0 for anyone else; nil while unknown.
function Ranks.Needs()
  local _, partial, _, known = GuildSync.Comm.Roster()
  if not known or partial or Ranks.State() ~= "ready" then return nil end
  local me = GuildSync.Comm.MyKey()
  if not Ranks.HasPowers(me) then return 0 end
  local view = ns.Data(GuildSync.Compat.Plain(M.Compat.call("GetServerTime")), true).view
  local hidden = type(ns.DB().hidden) == "table" and ns.DB().hidden or {}
  local asks, sends = 0, 0
  for _, q in ipairs(view.requests) do
    if q.answer == nil then asks = asks + 1 end
  end
  for _, req in ipairs(view.reqs) do
    for m, s in pairs(req.sends) do
      if s.status == "pending" and hidden[tostring(req.id) .. "@" .. tostring(m) .. "@" .. tostring(s.at)] == nil then
        sends = sends + 1
      end
    end
  end
  return asks + sends, plural(asks, "request") .. ", " .. plural(sends, "send") .. " to confirm", function()
    M.OpenPage()
    ns.Page.Open("banker")
  end
end

function Ranks.OnChange(fn)
  if type(fn) ~= "function" then error("ns.Ranks.OnChange: the listener is not a function", 2) end
  changed[#changed + 1] = fn
end

M.On("rosterRead", onRosterRead)
ns.Listen("login", function() Ranks.ReadSelf() end)
