-- GuildSync History (issue #144): the guild log and member history, kept by the hub from its own roster and guild
-- log reads (Roster.lua calls OnRoster and OnGuildLog), so Health and the audit log need no Annals.
-- Saved as GuildSyncDB3.history[<guild name>] = G, so alts in another guild never mix:
--   G.log     = { { type, actor, target, rank, ts }, ... } oldest first, the guildLog entry shape (Roster.lua)
--   G.members = { [guid] = { n, c, j, js, iv, fs, ls, mc, mf } }: j the join time, js "log" (from a log join) or
--               "seen" (first seen, approximate), iv the inviter, fs first seen, ls last listed, mc/mf counted misses
--   G.former  = { [guid] = { n, c, j, js, iv, ls, ga, gh, gb } }: gone at, how ("left", "removed", "unknown"), by
--   G.seeded  = the time the guild was seeded from Annals' saved data (stamped once, Annals installed or not)
-- Rules follow Annals' (AnnalsRules.lua, AnnalsStore.lua): the same names and numbers, so both read alike.
-- The seed reads AnnalsDB.guilds[<guild>] once and never writes AnnalsDB.
-- Pure calls for other hub files (G is a guild's table, History.Guild(name) the saved one): Log, Join, Former,
-- NewThisWeek, Anniversaries. Times are server seconds, passed in.
local _, ns = ...
local History = {}
ns.History = History

local HOUR, DAY = 3600, 86400
local floor = math.floor

History.LOG_SPAN = 7200          -- one entry read twice lies in [T-1800, T+5400) both times (AnnalsRules LOG_ERROR)
History.MONTH = 30.5 * DAY       -- an entry this old was read with months of 30.5 days (Roster.lua) ...
History.COARSE_SPAN = 3 * DAY    -- ... so a month change can move it by days
History.LOG_MAX = 1000           -- the kept log: the newest this many (q169)
History.LOG_KEEP = 365 * DAY     -- within this long
History.FORMER_MAX = 50          -- former members: the newest this many (AnnalsRules FORMER_MAX)
History.FORMER_KEEP = 180 * DAY  -- within this long (FORMER_KEEP)
History.GONE_FULL_READS = 3      -- gone by absence: this many counted full reads missing them (GONE_FULL_READS)
History.GONE_SPAN = 2 * DAY      -- with the first of them this far back (GONE_SPAN)
History.LOG_SLACK = DAY          -- a departure speaks about a member only when no older than their last listing minus this
History.NEW_DAYS = 7

local TYPES = { invite = true, join = true, promote = true, demote = true, remove = true, quit = true }

local function str(v) if type(v) == "string" and v ~= "" then return v end end
local function num(v) if type(v) == "number" then return v end end
local function key(name) return str(name) and name:lower() end -- names arrive realm-cut (Compat.ShortName)

function History.New()
  return { log = {}, members = {}, former = {} }
end

-- Derived state ----------------------------------------------------------------------------------------------------

-- name key -> guid over a list; false when two share the key, so an ambiguous name matches nobody.
local function byKey(list)
  local out = {}
  for guid, rec in pairs(list) do
    local k = key(rec.n)
    if k then out[k] = out[k] == nil and guid or false end
  end
  return out
end

local function toFormer(G, guid, rec, at, how, by)
  G.members[guid] = nil
  rec.mc, rec.mf = nil, nil
  rec.ga, rec.gh, rec.gb = at, how, by
  G.former[guid] = rec
end

-- Join times and inviters from the kept log, then departures; idempotent over the whole log (as AnnalsStore.ApplyLog).
-- A log join sets j once (the earliest kept then; a seeded or earlier one is never moved). Departure times are capped
-- at now (hour rounding can put them up to half an hour ahead).
local function derive(G, now)
  local members, former = byKey(G.members), byKey(G.former)
  local firstJoin, lastIn, invites = {}, {}, {}
  for _, e in ipairs(G.log) do
    local k = key(e.target)
    if k and (e.type == "join" or e.type == "invite") then
      if e.type == "join" and (not firstJoin[k] or e.ts < firstJoin[k]) then firstJoin[k] = e.ts end
      if not lastIn[k] or e.ts > lastIn[k] then lastIn[k] = e.ts end
      if e.type == "invite" and str(e.actor) then
        invites[k] = invites[k] or {}
        table.insert(invites[k], e)
      end
    end
  end
  for k, t in pairs(firstJoin) do
    local rec = members[k] and G.members[members[k]]
    if rec and (rec.js ~= "log" or type(rec.j) ~= "number") then rec.j, rec.js = math.min(t, now), "log" end
    if rec and rec.iv == nil and invites[k] then
      local best
      for _, e in ipairs(invites[k]) do
        local d = math.abs(e.ts - rec.j)
        if d <= HOUR and (not best or d < best.d or (d == best.d and e.actor < best.actor)) then
          best = { d = d, actor = e.actor }
        end
      end
      if best then rec.iv = best.actor end
    end
  end
  for _, e in ipairs(G.log) do
    local k = key(e.target)
    if k and (e.type == "quit" or e.type == "remove") and not (lastIn[k] and lastIn[k] >= e.ts) then
      local how = e.type == "quit" and "left" or "removed"
      local by = e.type == "remove" and str(e.actor) or nil
      local guid = members[k]
      local rec = guid and G.members[guid]
      if rec and G.last and type(rec.ls) == "number" and rec.ls < G.last and e.ts >= rec.ls - History.LOG_SLACK then
        toFormer(G, guid, rec, math.min(e.ts, now), how, by)
        members[k], former[k] = nil, guid
      else
        rec = former[k] and G.former[former[k]]
        if rec and rec.gh == "unknown" and type(rec.ls) == "number" and e.ts >= rec.ls - History.LOG_SLACK then
          rec.gh, rec.gb = how, by
        end
      end
    end
  end
end

local function prune(G, now)
  local list = {}
  for guid, rec in pairs(G.former) do
    if type(rec.ga) ~= "number" or now - rec.ga > History.FORMER_KEEP then G.former[guid] = nil
    else list[#list + 1] = guid end
  end
  if #list > History.FORMER_MAX then
    table.sort(list, function(a, b)
      local x, y = G.former[a].ga, G.former[b].ga
      if x ~= y then return x > y end
      return a < b
    end)
    for i = History.FORMER_MAX + 1, #list do G.former[list[i]] = nil end
  end
  local log, from = {}, 1
  for _, e in ipairs(G.log) do
    if now - e.ts <= History.LOG_KEEP then log[#log + 1] = e end
  end
  if #log > History.LOG_MAX then from = #log - History.LOG_MAX + 1 end
  G.log = {}
  for i = from, #log do G.log[#G.log + 1] = log[i] end
end

-- Reads ------------------------------------------------------------------------------------------------------------

local function sig(e)
  return e.type .. "\1" .. (e.actor or "") .. "\1" .. (e.target or "") .. "\1" .. (e.rank or "")
end

-- Merges one read of the guild log (guildLog entries) into G.log; returns how many entries were new. An entry is one
-- already kept when type, actor, target and rank match and the times lie within the span; each kept entry stands
-- for at most one entry of a read, so two equal events in one read stay two. Never by list position.
function History.MergeLog(G, entries, now)
  if type(entries) ~= "table" or #entries == 0 then return 0 end
  local index = {}
  for _, k in ipairs(G.log) do
    local s = sig(k)
    index[s] = index[s] or {}
    table.insert(index[s], k)
  end
  local used, added = {}, 0
  for _, e in ipairs(entries) do
    if type(e) == "table" and TYPES[e.type] and type(e.ts) == "number" then
      local s = sig(e)
      local span = now - e.ts >= History.MONTH and History.COARSE_SPAN or History.LOG_SPAN
      local best, bestD
      for _, k in ipairs(index[s] or {}) do
        local d = math.abs(k.ts - e.ts)
        if not used[k] and d < span and (not bestD or d < bestD) then best, bestD = k, d end
      end
      if not best then
        best = { type = e.type, actor = str(e.actor), target = str(e.target), rank = str(e.rank), ts = e.ts }
        G.log[#G.log + 1] = best
        index[s] = index[s] or {}
        table.insert(index[s], best)
        added = added + 1
      end
      used[best] = true
    end
  end
  if added > 0 then
    table.sort(G.log, function(a, b)
      if a.ts ~= b.ts then return a.ts < b.ts end
      return sig(a) < sig(b)
    end)
  end
  derive(G, now)
  prune(G, now)
  return added
end

-- One roster read (Compat.GuildMembers: { [guid] = { name, class, ... } }). A returner leaves former; a new member
-- is first seen now (no join time at the first full read, as Annals' base). Full reads count misses; gone by absence
-- moves a member to former with how "unknown". Partial reads count nothing.
function History.ApplyRead(G, roster, partial, now)
  for guid, m in pairs(roster) do
    local rec = G.members[guid]
    if not rec and G.former[guid] then
      rec = G.former[guid]
      G.former[guid] = nil
      rec.ga, rec.gh, rec.gb = nil, nil, nil
      G.members[guid] = rec
    end
    if not rec then
      rec = { fs = now }
      if G.base then rec.j, rec.js = now, "seen" end
      G.members[guid] = rec
    end
    rec.n, rec.c = str(m.name) or rec.n, str(m.class) or rec.c
    rec.ls, rec.mc, rec.mf = now, nil, nil
  end
  if not partial then
    for guid, rec in pairs(G.members) do
      if not roster[guid] then
        rec.mc = (rec.mc or 0) + 1
        rec.mf = rec.mf or now
        if rec.mc >= History.GONE_FULL_READS and now - rec.mf >= History.GONE_SPAN then
          toFormer(G, guid, rec, now, "unknown", nil)
        end
      end
    end
    G.base = G.base or now
  end
  G.last = now
  derive(G, now)
  prune(G, now)
end

-- The seed: once per guild, from Annals' saved data, read only (AnnalsStore.lua's chars and former shape).
local function seedRec(rec, former)
  local out = { n = str(rec.n), c = str(rec.c), j = num(rec.j), iv = str(rec.iv), fs = num(rec.fs), ls = num(rec.ls) }
  if out.j then out.js = rec.js == "log" and "log" or "seen" end
  if former then out.ga, out.gh, out.gb = num(rec.ga), str(rec.gh) or "unknown", str(rec.gb) end
  return out
end

function History.Seed(G, annals, guildName, now)
  if G.seeded then return end
  G.seeded = now
  local AG = type(annals) == "table" and type(annals.guilds) == "table" and annals.guilds[guildName]
  if type(AG) ~= "table" then return end
  for guid, rec in pairs(type(AG.chars) == "table" and AG.chars or {}) do
    if type(guid) == "string" and type(rec) == "table" and not G.members[guid] then G.members[guid] = seedRec(rec) end
  end
  for guid, rec in pairs(type(AG.former) == "table" and AG.former or {}) do
    if type(guid) == "string" and type(rec) == "table" and not G.members[guid] and not G.former[guid] then
      G.former[guid] = seedRec(rec, true)
    end
  end
  G.base = G.base or num(AG.base)
  prune(G, now)
end

-- The saved guild table (nil when none); For creates it and seeds it once.
function History.Guild(name)
  local db = ns.SavedDB and ns.SavedDB()
  return db and type(db.history) == "table" and db.history[name] or nil
end

local function For(name, now)
  local db = ns.DB()
  if type(db.history) ~= "table" then db.history = {} end
  local G = db.history[name]
  if type(G) ~= "table" then
    G = History.New()
    db.history[name] = G
  end
  History.Seed(G, ns.Compat.AnnalsDB(), name, now)
  return G
end

-- Roster.lua's two hooks; a read with no guild name does nothing.
function History.OnRoster(guildName, roster, partial, now)
  if not str(guildName) or type(roster) ~= "table" then return end
  History.ApplyRead(For(guildName, now), roster, partial, now)
end

function History.OnGuildLog(guildName, entries, now)
  if not str(guildName) or type(entries) ~= "table" or #entries == 0 then return end
  History.MergeLog(For(guildName, now), entries, now)
end

-- Pure calls ---------------------------------------------------------------------------------------------------------

function History.Log(G) return G.log end

-- at, approximate, inviter for a current member; nil for anyone else. A member with no log join reads first seen.
function History.Join(G, guid)
  local rec = G.members[guid]
  if not rec then return nil end
  local at = rec.j or rec.fs
  if not at then return nil end
  return at, rec.js ~= "log", rec.iv
end

-- { { guid, n, c, ga, gh, gb }, ... } newest first.
function History.Former(G)
  local out = {}
  for guid, rec in pairs(G.former) do
    out[#out + 1] = { guid = guid, n = rec.n, c = rec.c, ga = rec.ga, gh = rec.gh, gb = rec.gb }
  end
  table.sort(out, function(a, b)
    if (a.ga or 0) ~= (b.ga or 0) then return (a.ga or 0) > (b.ga or 0) end
    return a.guid < b.guid
  end)
  return out
end

-- { { guid, n, j, approx }, ... } for members with a join time in the last NEW_DAYS days, newest first.
function History.NewThisWeek(G, now)
  local out = {}
  for guid, rec in pairs(G.members) do
    if type(rec.j) == "number" and now - rec.j < History.NEW_DAYS * DAY then
      out[#out + 1] = { guid = guid, n = rec.n, j = rec.j, approx = rec.js ~= "log" }
    end
  end
  table.sort(out, function(a, b)
    if a.j ~= b.j then return a.j > b.j end
    return a.guid < b.guid
  end)
  return out
end

-- UTC civil days (Hinnant's algorithms, as AnnalsRules.lua; no date()).
local function daysFromCivil(y, m, d)
  if m <= 2 then y = y - 1 end
  local era = floor(y / 400)
  local yoe = y - era * 400
  local mp = m > 2 and m - 3 or m + 9
  local doy = floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + floor(yoe / 4) - floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

local function civil(t)
  local z = floor(t / DAY) + 719468
  local era = floor(z / 146097)
  local doe = z - era * 146097
  local yoe = floor((doe - floor(doe / 1460) + floor(doe / 36524) - floor(doe / 146096)) / 365)
  local doy = doe - (365 * yoe + floor(yoe / 4) - floor(yoe / 100))
  local mp = floor((5 * doy + 2) / 153)
  local d = doy - floor((153 * mp + 2) / 5) + 1
  local m = mp < 10 and mp + 3 or mp - 9
  local y = yoe + era * 400
  if m <= 2 then y = y + 1 end
  return y, m, d
end

-- Annals' rule (AnnalsRules.Anniversary): due in [today, today + 6] (UTC days), 1 to 11 months, then whole years; a
-- join on a day the due month lacks is due on its last day. { months = n } or { years = n }, and the due day's start.
local function anniversary(joinAt, now)
  local jy, jm, jd = civil(joinAt)
  local ty, tm = civil(now)
  local today = floor(now / DAY)
  local diff = (ty * 12 + tm) - (jy * 12 + jm)
  for k = diff, diff + 1 do
    if k >= 1 then
      local idx = jy * 12 + (jm - 1) + k
      local y, m = floor(idx / 12), idx % 12 + 1
      local last = daysFromCivil(m == 12 and y + 1 or y, m == 12 and 1 or m + 1, 1) - daysFromCivil(y, m, 1)
      local due = daysFromCivil(y, m, math.min(jd, last))
      if due >= today and due <= today + 6 then
        if k < 12 then return { months = k }, due * DAY end
        if k % 12 == 0 then return { years = k / 12 }, due * DAY end
        return nil
      end
    end
  end
  return nil
end

-- { { guid, n, months or years, due }, ... } for members with an anniversary due this week, soonest first.
function History.Anniversaries(G, now)
  local out = {}
  for guid, rec in pairs(G.members) do
    if type(rec.j) == "number" then
      local a, due = anniversary(rec.j, now)
      if a then out[#out + 1] = { guid = guid, n = rec.n, months = a.months, years = a.years, due = due } end
    end
  end
  table.sort(out, function(a, b)
    if a.due ~= b.due then return a.due < b.due end
    return a.guid < b.guid
  end)
  return out
end
