local _, ns = ...
if not ns.M then return end

-- The "raids_l" domain (officers audience, prefix GSyncO, officer rule) over GuildSyncRaidsDB.lootShare: the officers'
-- shared loot ledger (ticket 59, s6). Each night is 1 to 8 S1 parts under l<id>[b-h] (LootShareRules.lua). The
-- store copies NotesStore.lua's shape and rules: no new key while full, a refused body goes to gone, a night is pruned
-- 35 days after its share, at most 40 keys per author. Exports ns.LootShared(ev), ns.LootShareMerged(ev),
-- ns.LootShareNight(ev) (a click only), ns.LootShareImport(row), ns.LootShareStatus(). Only this file reads or writes lootShare; only ns.LootShareNight calls Sync.Changed. No timer.
-- On a hub that refuses the domain (a fifth domain before #154), sharing is off and ns.LootShareStatus says why.

local M, SR, NC = ns.M, ns.LootShareRules, ns.NotesCodec
local call = M.Compat.call
local ID, SEP = "raids_l", "~"
local DAY, KEEP_DAYS, MAX_RECORDS, BY_MAX, HASH_MAX, PER_AUTHOR = 86400, 35, 100, 60, 16, 40
local GONE_MAX = 2 * MAX_RECORDS

local function now()
  local v = call("GetServerTime")
  return tonumber(v) or 0
end

local function count(t)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end

local function shareDB()
  local d = ns.DB()
  if type(d.lootShare) ~= "table" then d.lootShare = {} end
  local s = d.lootShare
  if type(s.records) ~= "table" then s.records = {} end
  if type(s.gone) ~= "table" then s.gone = {} end
  return s
end

-- A read never adds lootShare to the SavedVariable.
local EMPTY = { records = {}, gone = {} }
local function held()
  if type(ns.DB().lootShare) ~= "table" then return EMPTY end
  return shareDB()
end

local function finite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end

local function keyFn(name)
  if type(name) ~= "string" then return nil end
  local k = ns.Key(name)
  return k
end

-- r's body decoded against the time t, when it is the part its key names.
local function decode(key, r, t)
  if type(r) ~= "table" or type(r.body) ~= "string" then return nil end
  local d = SR.Decode(r.body, t)
  local _, part = SR.ValidKey(key)
  if d and d.part == part then return d end
end

local function capGone(gone)
  local list = {}
  for key, g in pairs(gone) do list[#list + 1] = { key = key, at = tonumber(g.at) or 0 } end
  if #list <= GONE_MAX then return end
  table.sort(list, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.key < b.key end)
  for i = 1, #list - GONE_MAX do gone[list[i].key] = nil end
end

-- A night's part more than KEEP_DAYS past its share goes (no gone entry: an older copy is as old); gone entries are
-- kept as long. The record's sharedAt is read once from its body. A record or gone entry the file does not hold in
-- shape (a hand edit) goes.
local function prune(t)
  local n = held()
  for key, r in pairs(n.records) do
    if type(r) ~= "table" or not finite(r.rev) or type(r.hash) ~= "string" or type(r.by) ~= "string"
      or type(r.body) ~= "string" then
      n.records[key] = nil
    else
      if not finite(r.sharedAt) then
        local d = decode(key, r, t)
        r.sharedAt = d and d.sharedAt or nil
      end
      if not r.sharedAt or r.sharedAt < t - KEEP_DAYS * DAY then n.records[key] = nil end
    end
  end
  for key, g in pairs(n.gone) do
    if type(g) ~= "table" or not finite(g.rev) or (tonumber(g.at) or 0) <= t - KEEP_DAYS * DAY then n.gone[key] = nil end
  end
  capGone(n.gone)
  return n
end

-- A change from a peer redraws the open page, out of combat only.
local function changed()
  local v = call("InCombatLockdown")
  if v == false then M.RefreshPage() end
end

-- ---------- logical codec (NotesStore.lua's, with the raids_l keys) ----------

local function packMsg(m)
  if m.t == "P" then
    return table.concat({ "P", m.key, tostring(m.rev), m.hash or "", m.by or "", m.body or "" }, SEP)
  end
  if m.t == "H" then return "H" .. SEP .. (m.hash or "") end
  if m.t == "D" or m.t == "R" then
    local list = {}
    for _, e in ipairs(m.entries or {}) do list[#list + 1] = e.key .. "," .. tostring(e.rev or 0) .. "," .. (e.hash or "") end
    return m.t .. SEP .. table.concat(list, ";")
  end
  return nil
end

local function revOf(s)
  if type(s) ~= "string" or #s < 1 or #s > 16 or not string.match(s, "^%d+$") then return nil end
  return tonumber(s)
end

local function unpackMsg(logical)
  if type(logical) ~= "string" then return nil end
  local f = {}
  for x in (logical .. SEP):gmatch("([^~]*)~") do f[#f + 1] = x end
  local t = f[1]
  if t == "P" then
    local rev = revOf(f[3])
    if not rev or not SR.ValidKey(f[2]) then return nil end
    return { t = "P", key = f[2], rev = rev, hash = NC.Clean(f[4], HASH_MAX) or "", by = NC.Clean(f[5], BY_MAX) or "",
      body = f[6] or "" }
  end
  if t == "H" then return { t = "H", hash = NC.Clean(f[2], HASH_MAX) or "" } end
  if t == "D" or t == "R" then
    local entries = {}
    for e in ((f[2] or "") .. ";"):gmatch("([^;]*);") do
      local k, r, h = e:match("^([^,]*),([^,]*),(.*)$")
      local rev = k and revOf(r)
      if rev and SR.ValidKey(k) then entries[#entries + 1] = { key = k, rev = rev, hash = NC.Clean(h, HASH_MAX) or "" } end
    end
    return { t = t, entries = entries }
  end
  return nil
end

-- ---------- the store (NotesStore.lua:277-414) ----------

local store = { recordRule = "officer", kinds = { round = "H", digest = "D", ask = "R", record = "P" },
  maxRecords = MAX_RECORDS, maxEntries = 2 * MAX_RECORDS }

local function listKeys(t)
  local n = prune(t)
  local list = {}
  for k, r in pairs(n.records) do if type(r) == "table" and r.rev then list[#list + 1] = k end end
  table.sort(list)
  return list, n
end

function store.get(key) return held().records[key] end
function store.keys() return (listKeys(now())) end
function store.content(key)
  local r = held().records[key]
  return r and ((r.by or "") .. SEP .. (r.body or "")) or nil
end
function store.stamp(key, rev, hash)
  local recs = shareDB().records
  local r = recs[key] or {}
  recs[key] = r
  r.rev, r.hash = rev, hash
end
function store.isOwn() return false end
function store.heardOwn() end
function store.build(key, t)
  local r = prune(t).records[key]
  if type(r) ~= "table" or not r.rev then return nil end
  return { t = "P", key = key, rev = r.rev, hash = r.hash, by = r.by, body = r.body }
end
-- The officer log's line (API 12 describe, issue #152): raids_l has one record kind, a part of a shared night.
function store.describe() return "Shared a night's loot" end
ns.lootShareStore = store -- the table attached below (test seam)

-- The keys n holds whose author is by.
local function authored(n, by)
  local k, c = keyFn(by), 0
  for _, r in pairs(n.records) do if type(r) == "table" and keyFn(r.by) == k then c = c + 1 end end
  return c
end

-- A rev at or below the gone rev, or below the held one, is dropped; a full store takes no new key, nor a new key of
-- an author who holds PER_AUTHOR. A refused body (over RECV, undecodable, the wrong part for its key, shared out of
-- Decode's time bounds, a by other than the record's author) goes to gone with its rev.
function store.merge(msg, t)
  local key = msg.key
  if not SR.ValidKey(key) then return true end
  prune(t)
  local n = shareDB()
  local rev = tonumber(msg.rev) or 0
  local g = n.gone[key]
  if g and rev <= (tonumber(g.rev) or 0) then return true end
  local cur = n.records[key]
  if cur and rev < (tonumber(cur.rev) or 0) then return true end
  if not cur and (count(n.records) >= MAX_RECORDS or authored(n, msg.by) >= PER_AUTHOR) then return true end
  local d = decode(key, { body = msg.body }, t)
  if not d or keyFn(d.by) ~= keyFn(msg.by) then
    n.records[key] = nil
    n.gone[key] = { at = t, rev = rev }
    capGone(n.gone)
  else
    n.records[key] = { rev = rev, hash = NC.Clean(msg.hash, HASH_MAX) or "", by = NC.Clean(msg.by, BY_MAX) or "",
      body = msg.body, sharedAt = d.sharedAt }
    n.gone[key] = nil
  end
  changed()
  return true
end

-- While the roster is known and whole, a record whose author is not an officer is left out of rounds and digests.
local function sharedKeys(t)
  local list, n = listKeys(t)
  local _, partial, _, known = ns.Roster()
  if partial or not known then return list, n end
  local out = {}
  for _, k in ipairs(list) do
    local by = n.records[k].by
    if type(by) == "string" and ns.IsOfficer(by) then out[#out + 1] = k end
  end
  return out, n
end

function store.round(t)
  local list, n = sharedKeys(t)
  local parts = {}
  for _, k in ipairs(list) do parts[#parts + 1] = k .. "=" .. n.records[k].rev .. "=" .. (n.records[k].hash or "") end
  return { t = "H", hash = ns.Adler(table.concat(parts, "/")) }
end
function store.digest(t)
  local list, n = sharedKeys(t)
  local entries = {}
  for _, k in ipairs(list) do entries[#entries + 1] = { key = k, rev = n.records[k].rev, hash = n.records[k].hash } end
  return { t = "D", entries = entries }
end

local function newer(rev1, hash1, rev2, hash2)
  if (rev1 or 0) ~= (rev2 or 0) then return (rev1 or 0) > (rev2 or 0) end
  return (hash1 or "") > (hash2 or "")
end

function store.compare(msg, t)
  local n = prune(t)
  local records, gone = n.records, n.gone
  local full = count(records) >= MAX_RECORDS
  local send, ask, theirs = {}, {}, {}
  for _, e in ipairs(type(msg.entries) == "table" and msg.entries or {}) do
    if type(e) == "table" and SR.ValidKey(e.key) then
      theirs[e.key] = e
      local r, g = records[e.key], gone[e.key]
      local rev = tonumber(e.rev) or 0
      if type(r) == "table" and r.rev then
        if newer(rev, e.hash, tonumber(r.rev), r.hash) then ask[#ask + 1] = { key = e.key, rev = r.rev } end
      elseif not full and rev > (g and tonumber(g.rev) or 0) then
        ask[#ask + 1] = { key = e.key, rev = 0 }
      end
    end
  end
  for _, key in ipairs((sharedKeys(t))) do
    local e, r = theirs[key], records[key]
    if not e or newer(tonumber(r.rev), r.hash, tonumber(e.rev) or 0, e.hash) then send[#send + 1] = key end
  end
  return send, ask
end
function store.stillWanted(w, t)
  local r = prune(t).records[w.subject]
  if w.t == "P" then return type(r) == "table" and r.rev == tonumber(w.version) end
  if w.t == "R" then return ((type(r) == "table" and r.rev) or 0) == (tonumber(w.version) or 0) end
  return true
end
store.pack = packMsg
function store.parts(msg) return { msg } end
function store.subject(msg)
  if msg.t == "P" then return msg.key, msg.rev end
  return "-", 0
end

local handle = {}
for kind, role in pairs({ H = "round", D = "digest", R = "ask", P = "record" }) do
  handle[kind] = function(msg, from, t) M.Sync.Handle(ID, role, msg, from, t) end
end

-- ---------- read and write API ----------

local registered, refusal = false, nil

-- The raid's event id digits, or nil.
local function eventId(ev)
  local id = type(ev) == "table" and ev.id ~= nil and tostring(ev.id) or nil
  if id and #id <= 20 and string.match(id, "^%d+$") then return id end
end

-- true | false, why (the hub refused the domain).
function ns.LootShareStatus()
  if registered then return true end
  return false, refusal
end

-- The complete shared night for ev as { by, sharedAt, rows } (each row's from is the sharer), nil, "partial" while
-- some parts are held or the parts disagree on tag, parts, by or sharedAt, else nil. A uid read in an earlier part
-- is dropped. Nothing in demo.
function ns.LootShared(ev)
  local id = eventId(ev)
  if not id or M.Demo() == true then return nil end
  local recs, t = held().records, now()
  local first = decode(SR.Key(id, 1), recs[SR.Key(id, 1)], t)
  if not first then
    for n = 2, SR.LIMITS.PARTS do if recs[SR.Key(id, n)] then return nil, "partial" end end
    if recs[SR.Key(id, 1)] then return nil, "partial" end
    return nil
  end
  local rows, seen = {}, {}
  for n = 1, first.parts do
    local d = n == 1 and first or decode(SR.Key(id, n), recs[SR.Key(id, n)], t)
    if not d or d.tag ~= first.tag or d.parts ~= first.parts or d.by ~= first.by or d.sharedAt ~= first.sharedAt then
      return nil, "partial"
    end
    for _, r in ipairs(d.rows) do
      if not seen[r.uid] then
        seen[r.uid] = true
        r.from = first.by
        rows[#rows + 1] = r
      end
    end
  end
  return { by = first.by, sharedAt = first.sharedAt, rows = rows }
end

-- This client's records ev owns (not party), each as a share row: uid = ref or <me>#<id>, id kept.
local function ownRows(ev, me)
  local events = {}
  if type(ns.View) == "function" then
    local good, view = M.Safe(ns.View)
    if good and type(view) == "table" and type(view.events) == "table" then events = view.events end
  end
  local pulls = ns.PullList()
  local groups = ns.LootRules.ForRaid(ns.LootList(), ev, events, type(pulls) == "table" and pulls or {})
  local out = {}
  local function add(list)
    for _, rec in ipairs(list) do
      local r = {}
      for k, v in pairs(rec) do r[k] = v end
      r.uid = rec.ref or (me .. "#" .. tostring(rec.id))
      out[#out + 1] = r
    end
  end
  for _, g in ipairs(groups) do add(g.rows) end
  add(groups.trash.rows)
  return out
end

-- The shared night merged with this client's own rows (LootShareRules.Merge), or nil when no complete night is held.
function ns.LootShareMerged(ev)
  local night = ns.LootShared(ev)
  if not night then return nil end
  return SR.Merge(night.rows, ownRows(ev, ns.MyKey() or ""), keyFn), night
end

-- A click: shares ev's night (the held night merged with the own records) with the officers. true, line | nil, line.
function ns.LootShareNight(ev)
  if M.Demo() == true then return nil, ns.Text.DEMO end
  if type(ev) == "table" and ev.inGame == true then return nil, "Made in the game: only raids from the calendar can be shared." end
  if call("InCombatLockdown") ~= false then return nil, "Not shared: wait for the end of combat." end
  local isOfficer, _, text = ns.OfficerCheck()
  if not isOfficer then return nil, text end
  local me = ns.MyKey()
  if not registered then return nil, "Sharing is off: this GuildSync refused it (" .. tostring(refusal) .. ")." end
  local id = eventId(ev)
  if not id then return nil, "This raid has no event id to share under." end
  local t = now()
  if t <= 0 then return nil, "Not shared: the server time is unknown." end
  local night, why = ns.LootShared(ev)
  if why == "partial" then return nil, "A shared night is still arriving. Share once it is complete." end
  local rows = SR.Merge(night and night.rows or {}, ownRows(ev, me), keyFn)
  local parts, sent = SR.Encode({ by = me, sharedAt = t, rows = rows })
  if not parts then return nil, "Not shared: the night is too big to share." end
  prune(t)
  local n = shareDB()
  local mine = authored(n, me)
  for i = 1, SR.LIMITS.PARTS do
    local r = n.records[SR.Key(id, i)]
    if type(r) == "table" and keyFn(r.by) == keyFn(me) then mine = mine - 1 end
  end
  if mine + #parts > PER_AUTHOR then
    return nil, "Not shared: you hold " .. PER_AUTHOR .. " shared parts already; they leave 35 days after their share."
  end
  for i, body in ipairs(parts) do
    local key = SR.Key(id, i)
    local r = n.records[key] or {}
    n.records[key] = r
    local g = n.gone[key]
    local floor = type(g) == "table" and tonumber(g.rev) or nil
    if floor and floor > (tonumber(r.rev) or 0) then r.rev = floor end
    r.by, r.body, r.sharedAt = me, body, t
    n.gone[key] = nil
    M.Sync.Changed(ID, key, t)
  end
  return true, "Shared " .. sent .. (sent == 1 and " drop" or " drops") .. " with the officers."
end

local ADOPT = { "who", "how", "roll", "why", "others", "gone", "enc", "boss" }

-- A held-only row made an own told record (ref = its uid, from = the sharer) before its first correction; a held row
-- that beat an own record (adopt, SR.Merge) first written into that record (Loot.Change). id | nil, why.
function ns.LootShareImport(row)
  if type(row) ~= "table" then return nil, "row" end
  if row.adopt == true and row.id ~= nil then
    local t = {}
    for _, f in ipairs(ADOPT) do
      if row[f] == nil then t[f] = false else t[f] = row[f] end
    end
    local good, why = ns.Loot.Change(row.id, t)
    if not good then return nil, why end
    return row.id
  end
  return ns.Loot.Import({ src = "told", ref = row.uid, from = row.from, item = row.item, suffix = row.suffix,
    who = row.who, how = row.how, roll = row.roll, why = row.why, others = row.others, enc = row.enc, boss = row.boss,
    at = row.at })
end

-- ---------- the domain: register, then attach, last ----------

local good, why = M.Comm.Register({
  id = ID, prefix = "GSyncO", audience = "officers", owner = "officer", maxChunks = 16,
  kinds = { H = { rule = "round" }, D = { rule = "digest" }, R = { rule = "ask" }, P = { rule = "officer" } },
  unpack = unpackMsg, handle = handle,
})
if good then
  registered = true
  M.Sync.Attach(ID, store)
else
  refusal = why or "refused"
end
