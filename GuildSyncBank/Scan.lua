-- GuildSyncBank contents scans (brief D10, D11): what the guild bank holds, as this character reads it, into its own
-- local records. d177 (#194): the stock is the guild bank's only; no character's bags, bank tabs or own gold are read,
-- recorded or sent, whatever its rank. A character with banker powers (ns.Ranks.HasPowers) records:
--   g<n>~self { scanned, tab, items }        guild bank tab n, only when every reader is there (beta check), and only
--                                            once its tab is marked loaded since the guild bank opened: 0.8 s after
--                                            the open the viewable tabs are queried one at a time, each marked loaded
--                                            on the next GUILDBANKBAGSLOTS_CHANGED, or skipped after 2.5 s with no
--                                            answer. Every such event also marks the tab on screen
--                                            (the optional GetCurrentGuildBankTab, the UI's selection) loaded and
--                                            "sure": Blizzard's frame queried it (old recorder, Bags.lua). The event
--                                            may be another tab's, and a tab whose data has not arrived reads as all
--                                            empty, so an all-empty read never replaces a non-empty record unless the
--                                            tab is "sure"; any other read replaces it, smaller or not. A tab not
--                                            loaded keeps its last record, and nothing is written after
--                                            GUILDBANKFRAME_CLOSED (a held change is dropped)
--   ns.Scan.GuildBankReadable() -> bool, why
--   ns.Scan.GuildBankItems(tabs) -> items | nil   pure: tabs = { { viewable = bool, slots = { { id = n, count = n } } } }
-- Only a complete read changes a record: a closed bank, or any nil or secret read keeps the last one.
-- A record is written only when its items or tab changed, at most once per settings.debounce seconds
-- (LIMITS.debounce by default). The first scan waits for the first Ranks.OnChange where this character has banker
-- powers and its own key is settled (MyKey has a roster row). Store.Put publishes each write as a P (t42). g is clamped
-- to g1..g8; past the cap the scan cuts and ns.Scan.Cut() names this character. After a complete read of g, every own
-- key in ns.Sync.UnheldScan("g") beyond the new count becomes {} (d784, f5336); a key a scan writes leaves that set.
--   ns.Scan.Cut() -> holderKey | nil
-- Week totals (#211): after a complete read, h1~self[this week] = { at = now, items = { [id] = guild bank total } } over
-- the watched items (Derive's view.invest), the two weeks before kept. Written when this week has no own entry or a
-- count differs from the merged week value (another banker's newer entry included); one Derive per read at most, none
-- while no saved w1 watches anything, and none again this week after a read that wrote no g record and found h current.
-- Guild gold (d1087): j1~self { scanned, guild, guildAt }, read at the guild bank's open and on GUILDBANK_UPDATE_MONEY;
-- j waits LIMITS.ledgerDebounce between writes (d1086); the guild bank's close and PLAYER_LOGOUT force a held one.
-- Nothing under /gsync demo.

local _, ns = ...
if not ns.M then return end

local M = ns.M
local Scan = {}
ns.Scan = Scan

local GUILD_READERS = { "GetNumGuildBankTabs", "GetGuildBankTabInfo", "QueryGuildBankTab", "GetGuildBankItemInfo",
  "GetGuildBankItemLink" }
local GUILD_SLOTS = 98
local OPEN_DELAY, QUERY_TIMEOUT = 0.8, 2.5 -- seconds: the old recorder's (GuildSync 0.11 Bags.lua)
local NOT_READABLE = "guild bank not readable on this client"

local started, guildOpen = false, false -- powers ready (d176)
local lastAt, held = {}, {} -- key -> time of this session's last write; key -> true while a write waits
-- Guild bank tabs since GUILDBANKFRAME_OPENED: still to query, queried with no answer yet, answered ({ [n] = true }).
local guildQueue, guildPending, guildLoaded = {}, nil, {}
local guildGen = 0 -- bumped by every reset and query; a timer acts only while its generation is current
local cut = nil   -- this character's key once a scan was cut at the g cap (8; d772)
local guildMoney -- the guild gold read (below), called from the open read

local function plain(v) return GuildSync.Compat.Plain(v) end
local function call(...) return M.Compat.call(...) end
local function now() return plain(call("GetServerTime")) end
local function num(v)
  v = plain(v)
  if type(v) == "number" then return v end
  return nil
end

local function same(a, b)
  if a == b then return true end
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  for k, v in pairs(a) do if not same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

-- The body without its scan time, to tell a real change from a rescan.
local function content(body)
  local out = {}
  for k, v in pairs(type(body) == "table" and body or {}) do
    if k ~= "scanned" then out[k] = v end
  end
  return out
end

local function me() return GuildSync.Comm.MyKey() end

-- ready(): banker powers (guild bank, guild gold).
local function ready()
  local key = me()
  return started and key ~= nil and ns.Ranks.HasPowers(key)
end

-- Store.Put; a key it writes leaves the session's unheld set (d784, f5336).
local function put(key, body, t)
  if not ns.Store.Put(key, body, t) then return false end
  local set = ns.Sync.UnheldScan(ns.ParseKey(key))
  if set then set[key] = nil end
  return true
end

-- After a complete read of family: {} over every own key in the session's unheld set beyond the new count (f5336).
local function unheldTail(family, count, t)
  local set = ns.Sync.UnheldScan(family)
  for key in pairs(set or {}) do
    local _, n = ns.ParseKey(key)
    if n and n > count then put(key, {}, t) end
  end
end

local function heldBody(key)
  local records = ns.DB().records.bank or {}
  return records[key] and records[key].body
end

-- Writes body under key when its content changed: now, or once the debounce allows (again() reads afresh then).
local function save(key, body, again, force)
  local old = heldBody(key)
  if old and same(content(old), content(body)) then return end
  local t = body.scanned
  local wait = ns.ParseKey(key) == "j" and ns.LIMITS.ledgerDebounce -- keyed by family (d1086)
    or tonumber(ns.DB().settings.debounce) or ns.LIMITS.debounce
  local last = lastAt[key]
  if not force and last and t - last < wait then
    if not held[key] then
      held[key] = true
      M.After(last + wait - t, function()
        held[key] = nil
        if ready() then again() end
      end)
    end
    return
  end
  if put(key, body, t) then
    lastAt[key] = t
    return true
  end
end

-- ---------- guild bank (D11) ----------

-- This character's key once a scan was cut at a family cap, else nil (Health's `cut: <holder>`).
function Scan.Cut() return cut end

function Scan.GuildBankReadable()
  if plain(call("C_GuildBank.IsGuildBankEnabled")) ~= true then return false, NOT_READABLE end
  for _, name in ipairs(GUILD_READERS) do
    if not GuildSync.Compat.Has(name) then return false, NOT_READABLE end
  end
  return true
end

function Scan.GuildBankItems(tabs)
  if type(tabs) ~= "table" then return nil end
  local items = {}
  for _, tab in ipairs(tabs) do
    if type(tab) ~= "table" then return nil end
    local viewable = plain(tab.viewable)
    if type(viewable) ~= "boolean" then return nil end
    if viewable then
      for _, slot in ipairs(type(tab.slots) == "table" and tab.slots or {}) do
        if type(slot) ~= "table" then return nil end
        local id, count = num(slot.id), num(slot.count)
        if not id or not count then return nil end
        items[id] = (items[id] or 0) + count
      end
    end
  end
  return items
end

-- Tab n as GuildBankItems takes it; empty slots (no link) are left out.
local function readGuildTab(n)
  local _, _, viewable = call("GetGuildBankTabInfo", n)
  local tab = { viewable = viewable, slots = {} }
  if viewable ~= true then return tab end
  for slot = 1, GUILD_SLOTS do
    local link = call("GetGuildBankItemLink", n, slot)
    if type(link) == "string" then
      local _, count = call("GetGuildBankItemInfo", n, slot)
      tab.slots[#tab.slots + 1] = { id = tonumber(link:match("item:(%d+)")), count = count }
    end
  end
  return tab
end

local function guildTabs()
  return num(call("GetNumGuildBankTabs")) or 0
end

local function empty(items) return type(items) ~= "table" or next(items) == nil end

local weekDone -- week and watch lists whose h1 was found current after a read with no g write (no Derive again)

-- The saved w1 records as "key=rev" text, or nil when none watches anything.
local function watching()
  local any, list = false, {}
  for key, r in pairs(ns.DB().records.bank or {}) do
    if ns.ParseKey(key) == "w" and type(r) == "table" and type(r.body) == "table" then
      list[#list + 1] = key .. "=" .. tostring(r.rev)
      for _, e in pairs(r.body) do if type(e) == "table" and e.w == 1 then any = true end end
    end
  end
  if not any then return nil end
  table.sort(list)
  return table.concat(list, ";")
end

local function saveWeek(t, wrote)
  local W0, lists = ns.Week(t), watching()
  local done = lists and W0 .. lists
  if not lists or (not wrote and weekDone == done) then return end
  local view = ns.Data(t, true).view
  local key = ns.Key("h", 1, me())
  local old = heldBody(key) or {}
  local items, change = {}, old[W0] == nil
  for _, row in ipairs(view.invest) do
    items[row.id] = row.now
    local e = view.weekEnds and view.weekEnds[W0] and view.weekEnds[W0][row.id]
    if not e or e.count ~= row.now then change = true end
  end
  if not change or next(items) == nil then
    weekDone = done
    return
  end
  local body = { [W0] = { at = t, items = items } }
  for wk, e in pairs(old) do if wk == W0 - ns.WEEK or wk == W0 - 2 * ns.WEEK then body[wk] = e end end
  put(key, body, t)
  weekDone = done
end

local function scanGuild()
  if not ready() or not guildOpen or not Scan.GuildBankReadable() then return end
  local t = now()
  if not t then return end
  local records = ns.DB().records.bank
  local count, complete, wrote = math.min(guildTabs(), ns.CAPS.g), true, false
  if guildTabs() > count then cut = me() end
  for n = 1, count do
    local tab = guildLoaded[n] and readGuildTab(n)
    if not tab then complete = false end
    if tab and tab.viewable == true then
      local items = Scan.GuildBankItems({ tab })
      local key = ns.Key("g", n, me())
      local old = records and records[key]
      -- No wipe from an uncertain read: the event may have answered another tab (Blizzard's frame, a tab click),
      -- and tab n read before its data arrived looks all empty. A tab whose items read as secret looks empty too.
      -- A read with any item is tab n's data and replaces the record, smaller or not (a real withdrawal).
      if items and guildLoaded[n] ~= "sure" and empty(items) and old and not empty(old.body and old.body.items) then
        items = nil
      end
      if items then wrote = save(key, { scanned = t, tab = n, items = items }, scanGuild) or wrote else complete = false end
    end
  end
  if complete then
    unheldTail("g", count, t)
    saveWeek(t, wrote)
  end
end

local function resetGuild()
  guildQueue, guildPending, guildLoaded = {}, nil, {}
  guildGen = guildGen + 1 -- a timer from an earlier visit or query finds a newer generation and does nothing
end

-- Sends the next query; with no answer in 2.5 s (the tab was already current, or the server throttled it) the queue
-- moves on without marking that tab loaded.
local function queryNextTab()
  guildPending = table.remove(guildQueue, 1)
  if not guildPending then return end
  guildGen = guildGen + 1
  local gen, tab = guildGen, guildPending
  call("QueryGuildBankTab", tab)
  M.After(QUERY_TIMEOUT, function()
    if guildOpen and guildGen == gen and guildPending == tab then queryNextTab() end
  end)
end

-- The queue starts OPEN_DELAY after the open, as the old recorder did (Bags.lua): the client settles its own queries first.
local function onGuildBankOpened()
  if guildOpen then return end -- the second of GUILDBANKFRAME_OPENED and SHOW GuildBanker in one visit (#202)
  resetGuild()
  guildOpen = true
  local gen = guildGen
  M.After(OPEN_DELAY, function()
    if not guildOpen or guildGen ~= gen then return end
    if not ready() or not Scan.GuildBankReadable() then return end
    guildMoney(false)
    for n = 1, guildTabs() do
      local _, _, viewable = call("GetGuildBankTabInfo", n)
      if viewable == true then guildQueue[#guildQueue + 1] = n end
    end
    queryNextTab()
  end)
end

-- Any GUILDBANKBAGSLOTS_CHANGED marks the tab on screen loaded and "sure" (Blizzard's frame queried it, as the old
-- recorder assumed: Bags.lua), marks the pending tab loaded and sends the next; then the loaded tabs are read.
-- GetCurrentGuildBankTab returns the UI's selection, not the last QueryGuildBankTab; it is undocumented on Forever
-- (beta check), optional in Bank.lua's apis, and used only when the client has it.
local function onGuildSlotsChanged()
  if not guildOpen then return end
  local current = GuildSync.Compat.Has("GetCurrentGuildBankTab") and num(call("GetCurrentGuildBankTab")) or nil
  if current then guildLoaded[current] = "sure" end
  if guildPending then
    guildLoaded[guildPending] = guildLoaded[guildPending] or true
    queryNextTab()
  end
  scanGuild()
end

local function onGuildBankClosed()
  guildOpen = false
  resetGuild()
end

-- ---------- guild gold (d1087, d1086) ----------

local MAX_MONEY = 1e12
local jBody -- the working j1 body { scanned, guild, guildAt }: the held one, then each read's copy

-- A plain whole number in 0..1e12, else nil (f6361: a secret, a string, a fraction or out of range records nothing).
local function whole(v)
  v = plain(v)
  if type(v) ~= "number" or v ~= math.floor(v) or v < 0 or v > MAX_MONEY then return nil end
  return v
end

-- A whole second (a 0.8 s timer can land between server seconds in the sim).
local function stamp()
  local t = now()
  return t and math.floor(t)
end

-- Writes the working body under j1; a held write is forced when its timer comes (the wait is over).
local function saveGold(force)
  if not jBody or not ready() then return end
  save(ns.Key("j", 1, me()), jBody, function() saveGold(true) end, force)
end

-- The open read writes only a value > 0 or a first one; an update event may write 0.
guildMoney = function(update)
  if not ready() or M.Demo() or not guildOpen then return end
  if not Scan.GuildBankReadable() or not GuildSync.Compat.Has("GetGuildBankMoney") then return end
  local t, v = stamp(), whole(call("GetGuildBankMoney"))
  if not t or not v or (not update and v == 0 and jBody and jBody.guild ~= nil) then return end
  jBody = { scanned = t, guild = v, guildAt = t }
  saveGold(false)
end

-- ---------- events ----------

ns.Ranks.OnChange(function()
  if started then return end
  local key = me()
  -- settled: MyKey has a roster row, so Store.Put writes (Store.IsOwn is not roster-gated, f5328)
  if not key or not GuildSync.Comm.Member(key) or not ns.Ranks.HasPowers(key) then return end
  started = true
  local old = heldBody(ns.Key("j", 1, key))
  if type(old) == "table" and whole(old.guild) then jBody = { scanned = old.scanned, guild = old.guild, guildAt = old.guildAt } end
end)

local function onGuildBankLeft()
  saveGold(true) -- a held guild gold read goes in at the close (d1086)
  onGuildBankClosed()
end

-- The forever client opens its guild bank through the interaction manager (#202, f49); the old events stay as a fallback.
local function isGuildBanker(kind)
  local types = Enum and Enum.PlayerInteractionType
  return types ~= nil and types.GuildBanker ~= nil and kind == types.GuildBanker
end

ns.Listen("GUILDBANKFRAME_OPENED", onGuildBankOpened)
ns.Listen("GUILDBANKBAGSLOTS_CHANGED", onGuildSlotsChanged)
ns.Listen("GUILDBANKFRAME_CLOSED", onGuildBankLeft)
ns.Listen("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(_, kind) if isGuildBanker(kind) then onGuildBankOpened() end end)
ns.Listen("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind) if isGuildBanker(kind) then onGuildBankLeft() end end)
ns.Listen("GUILDBANK_UPDATE_MONEY", function() guildMoney(true) end)
ns.Listen("PLAYER_LOGOUT", function() saveGold(true) end)
