local _, ns = ...
if not ns.M then return end

-- The "raids_n" domain (officer rule) over GuildSyncRaidsDB.notes: the store the engine syncs (Store.lua's form), the
-- read API the Notes tab and the job card use, the kind B reader on raids_r and the redraw that waits out combat
-- (ticket 61, N1 and N2), and the officer's write side (N3): save, the conflict check, lost saves kept as drafts and
-- Save again as me. Round and digest answer an empty store too (N3 lifts the quiet rule). Exports ns.NotesDB,
-- ns.NotesAfterFight, ns.NotesView, ns.NotesFor, ns.NotesCalled, ns.NotesSave, ns.NotesRevs, ns.NotesUsed,
-- ns.NotesDrafts, ns.NotesDraftSave, ns.NotesDraftDiscard, ns.NotesKeepDraft, ns.NotesOrphans, ns.NotesSaveAgain,
-- ns.NotesStrays, ns.NotesDeleteStrays, and the raid leader's call with tonight's holders (N4): ns.NotesTonight,
-- ns.NotesTonightState, ns.NotesTonightSet, ns.NotesCall(ev, bossId, opts) (true, line | nil, line, reason; reason
-- "older" for the older-copy gate, which opts.anyway skips), ns.NotesHoldRedraw. A read never creates a saved night.
-- ns.notesStore (test seam) and ns.RaidsR.B. Only the save functions call Sync.Changed; nothing calls Comm.Send, and
-- only ns.NotesCall calls SendRaidsR. Attach copies the store at the call, so the file ends with the registration
-- and the attach.

local M, NC, NR = ns.M, ns.NotesCodec, ns.NotesRules
local Plain = GuildSync.Compat.Plain
local call = M.Compat.call
local ID, SEP = "raids_n", "~"
local DAY, X_DAYS, GONE_DAYS, MAX_RECORDS, BY_MAX, HASH_MAX = 86400, 60, 60, NC.LIMITS.RECORDS, 60, 16
local FUTURE, CEIL, KEYMAX = 300, 4102444800, 48
local GONE_MAX, WINDOW = 2 * MAX_RECORDS, 7200
local CROSS, DRAFT_MAX, STRAY_AGE = 120, 20, 600
local RECV = NC.LIMITS.RECV

local function now()
  local v = call("GetServerTime")
  return tonumber(v) or 0
end

local function count(t)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end

-- GuildSyncRaidsDB.notes; each of the four tables is made {} when missing or not a table. v and the top-level
-- records and gone are never touched.
function ns.NotesDB()
  local d = ns.DB()
  if type(d.notes) ~= "table" then d.notes = {} end
  local n = d.notes
  for _, k in ipairs({ "records", "gone", "drafts", "card" }) do
    if type(n[k]) ~= "table" then n[k] = {} end
  end
  return n
end

-- A read never adds the notes key to the SavedVariable (the engine's rounds and demo read it): with no saved notes it
-- answers one empty shape, never saved and never written to (writes go through ns.NotesDB), so the view cache holds.
local EMPTY = { records = {}, gone = {} }
local function held()
  if type(ns.DB().notes) ~= "table" then return EMPTY end
  return ns.NotesDB()
end

-- The view over the held records, built once per records table (or demo table) and dropped on every change. It is
-- shared by reference: every reader only reads it (NotesRules.Edit copies what it changes).
local cache
local function dropView() cache = nil end

-- gone holds at most GONE_MAX entries: refused bodies go first, then deleted marks (x = true), the oldest at first.
local function capGone(gone)
  local list = {}
  for key, g in pairs(gone) do
    local x = type(g) == "table" and g.x == true
    list[#list + 1] = { key = key, x = x, at = tonumber(type(g) == "table" and g.at) or 0 }
  end
  if #list <= GONE_MAX then return end
  table.sort(list, function(a, b)
    if a.x ~= b.x then return b.x end
    if a.at ~= b.at then return a.at < b.at end
    return a.key < b.key
  end)
  for i = 1, #list - GONE_MAX do gone[list[i].key] = nil end
end

local function isX(r) return type(r) == "table" and type(r.body) == "string" and string.sub(r.body, 1, 2) == "X," end

-- An X record moves to gone early (x = true, its rev), so its slot is free.
local function evict(n, key, t)
  local r = n.records[key]
  if not isX(r) then return end
  n.records[key] = nil
  n.gone[key] = { at = t, rev = tonumber(r.rev) or 0, x = true }
  dropView()
end

-- The held X keys, lowest gen first, then by key.
local function oldestX(records)
  local list = {}
  for key, r in pairs(records) do
    if isX(r) then
      local d = NC.Decode(key, r.body)
      list[#list + 1] = { key = key, gen = type(d) == "table" and tonumber(d.gen) or 0 }
    end
  end
  table.sort(list, function(a, b) if a.gen ~= b.gen then return a.gen < b.gen end return a.key < b.key end)
  return list
end

-- Live notes never expire. An X (deleted mark) more than X_DAYS past its gen goes to gone with its rev; gone entries
-- are kept GONE_DAYS, at most GONE_MAX of them.
local function prune(t)
  local n = held()
  for key, r in pairs(n.records) do
    if type(r) == "table" and type(r.body) == "string" and string.sub(r.body, 1, 2) == "X," then
      local rec = NC.Decode(key, r.body)
      if rec and rec.kind == "x" and rec.gen < t - X_DAYS * DAY then
        n.records[key] = nil
        n.gone[key] = { at = t, rev = tonumber(r.rev) or 0, x = true }
        dropView()
      end
    end
  end
  for key, g in pairs(n.gone) do
    if type(g) ~= "table" or (tonumber(g.at) or 0) <= t - GONE_DAYS * DAY then n.gone[key] = nil end
  end
  capGone(n.gone)
  return n
end

-- ---------- the deferred redraw (Pulls.lua's wait for the end of combat) ----------

local dirty, waiting = false, false
local function changed()
  local v = call("InCombatLockdown")
  if v ~= false then
    dirty = true
    -- The card holds its own refresh behind its combat gate, so it is redrawn at PLAYER_REGEN_ENABLED before it is
    -- shown again (no wait for the redraw below).
    local f = ns.JobCardDataChanged
    if type(f) == "function" then f() end
    return
  end
  if waiting then return end
  waiting = true
  M.After(1, function()
    waiting = false
    local again = call("InCombatLockdown")
    if again ~= false then
      dirty = true
      return
    end
    dirty = false
    M.RefreshPage()
    local f = ns.JobCardDataChanged
    if type(f) == "function" then f() end
  end)
end

-- Called by ns.OnFightEvent at PLAYER_REGEN_ENABLED: the change held back in combat, through the same path.
function ns.NotesAfterFight()
  if not dirty then return end
  local v = call("InCombatLockdown")
  if v ~= false then return end
  dirty = false
  changed()
end

-- ---------- logical codec (Store.lua's, with the notes keys; every text cleaned on receipt) ----------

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

-- A received rev: 1 to 16 digits, else nil.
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
    if not rev or not NC.ValidKey(f[2]) then return nil end
    return { t = "P", key = f[2], rev = rev, hash = NC.Clean(f[4], HASH_MAX) or "", by = NC.Clean(f[5], BY_MAX) or "",
      body = f[6] or "" }
  end
  if t == "H" then return { t = "H", hash = NC.Clean(f[2], HASH_MAX) or "" } end
  if t == "D" or t == "R" then
    local entries = {}
    for e in ((f[2] or "") .. ";"):gmatch("([^;]*);") do
      local k, r, h = e:match("^([^,]*),([^,]*),(.*)$")
      local rev = k and revOf(r)
      if rev and NC.ValidKey(k) then entries[#entries + 1] = { key = k, rev = rev, hash = NC.Clean(h, HASH_MAX) or "" } end
    end
    return { t = t, entries = entries }
  end
  return nil
end

-- ---------- lost saves (memory of this session's own saves, plan option o65) ----------

-- recent[base] = { revs = { [key] = rev }, at, rec } for each record this client saved in this session.
local recent = {}

-- The record's key without its part-2 "b": b21b -> b21.
local function baseOf(key) return string.match(key, "^([bj]%d+)b$") or key end

-- A deep copy of plain data, so a caller never holds a table the store keeps.
local function plain(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = plain(x) end
  return out
end

-- The display name of a key (the roster's, else the key), cleaned.
local function nameOfKey(by)
  local m = ns.Member(by)
  local name = type(m) == "table" and m.name or nil
  return NC.Clean(type(name) == "string" and name or by, BY_MAX) or ""
end

-- The name a record shows: its own, else its boss's name in the view (jobs), else the key.
local function recName(base, rec)
  if type(rec.name) == "string" then return rec.name end
  for _, raid in ipairs(ns.NotesView().raids or {}) do
    for _, b in ipairs(raid.bosses or {}) do if "j" .. b.id == base then return b.name end end
  end
  return base
end

-- At most DRAFT_MAX drafts: the oldest at goes first.
local function capDrafts(drafts)
  while count(drafts) > DRAFT_MAX do
    local oldest, at
    for base, d in pairs(drafts) do
      local a = tonumber(type(d) == "table" and d.at) or 0
      if not at or a < at or (a == at and base < oldest) then oldest, at = base, a end
    end
    drafts[oldest] = nil
  end
end

-- On the part-1 key only: another author's newer record over my own save of this session, whose gen is at most CROSS
-- seconds after my save, keeps my record as a draft (with the replacing rev) and prints one line. A later replacement
-- is an ordinary later edit: no draft, no line, and the memory of my save is dropped.
local function lostSave(base, cur, msg, t)
  local me = ns.MyKey()
  local mine = recent[base]
  local by = NC.Clean(msg.by, BY_MAX) or ""
  if not (me and cur.by == me and by ~= me and mine and mine.revs[base] == cur.rev) then return end
  recent[base] = nil
  local d = type(msg.body) == "string" and NC.Decode(base, msg.body)
  if type(d) ~= "table" or (tonumber(d.gen) or 0) - mine.at > CROSS then return end
  local deleted = d.kind == "x"
  local drafts = ns.NotesDB().drafts
  drafts[base] = { at = t, by = by, deleted = deleted or nil, rev = tonumber(msg.rev), rec = mine.rec }
  capDrafts(drafts)
  local what = NC.Clean(recName(base, mine.rec), BY_MAX) or base
  local who = nameOfKey(by)
  if deleted then
    ns.Say("Raids: Your change to " .. what .. " was deleted by " .. who .. ". It is kept as a draft.")
  else
    ns.Say("Raids: Your change to " .. what .. " was replaced by " .. who .. "'s newer save. It is kept as a draft.")
  end
end

-- ---------- the store (CommSync.lua:7-10) ----------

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
  local recs = ns.NotesDB().records
  local r = recs[key] or {}
  recs[key] = r
  r.rev, r.hash = rev, hash
  dropView()
end
function store.isOwn() return false end
function store.heardOwn() end
function store.build(key, t)
  local r = prune(t).records[key]
  if type(r) ~= "table" or not r.rev then return nil end
  return { t = "P", key = key, rev = r.rev, hash = r.hash, by = r.by, body = r.body }
end

-- The officer log's line for a raids_n record (API 12 describe, issue #152), by key letter; an X body deletes.
local NOTE_LINE = { r = "Changed raid notes", b = "Changed boss notes", j = "Changed boss jobs" }
function store.describe(key, msg)
  local body = type(msg) == "table" and msg.body
  if type(body) == "string" and string.sub(body, 1, 1) == "X" then return "Deleted notes" end
  return NOTE_LINE[string.sub(tostring(key), 1, 1)]
end

-- A rev at or below the gone rev is dropped, and so is a rev below the held one; a new key is not stored while
-- MAX_RECORDS live records are held, else the oldest X records give way to a new live record (never to a refused
-- body or an X). A refused body (over RECV, undecodable, a gen beyond t + FUTURE) goes to gone with its rev.
function store.merge(msg, t)
  local key = msg.key
  if not NC.ValidKey(key) then return true end
  prune(t)
  local n = ns.NotesDB()
  local rev = tonumber(msg.rev) or 0
  local g = n.gone[key]
  if g and rev <= (tonumber(g.rev) or 0) then return true end
  local cur = n.records[key]
  if cur and rev < (tonumber(cur.rev) or 0) then return true end
  local body = msg.body
  local rec = type(body) == "string" and #body <= RECV and NC.Decode(key, body)
  local good = rec and rec.gen <= t + FUTURE
  if not cur and count(n.records) >= MAX_RECORDS then
    -- Only a new live record makes older deleted marks give way; a refused body or an X on a new key is dropped.
    if not good or rec.kind == "x" then return true end
    local xs = oldestX(n.records)
    if count(n.records) - #xs >= MAX_RECORDS then return true end
    for i = 1, count(n.records) - MAX_RECORDS + 1 do evict(n, xs[i].key, t) end
  end
  if cur and key == baseOf(key) then lostSave(key, cur, msg, t) end
  if not good then
    n.records[key] = nil
    n.gone[key] = { at = t, rev = rev }
    capGone(n.gone)
  else
    n.records[key] = { rev = rev, hash = NC.Clean(msg.hash, HASH_MAX) or "", by = NC.Clean(msg.by, BY_MAX) or "",
      body = body }
    n.gone[key] = nil
  end
  dropView()
  changed()
  return true
end

-- The keys a round and a digest list: while the roster is known and whole, a record whose author is not an officer is
-- left out (it stays held and shown), so peers that refuse it never ask for it again.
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

-- An empty store answers too (N3 lifts the quiet rule), so an empty client asks and catches up.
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

-- Rules.Compare's rule over the notes keys; a full store asks for no key it does not hold.
function store.compare(msg, t)
  local n = prune(t)
  local records, gone = n.records, n.gone
  local full = count(records) >= MAX_RECORDS
  local send, ask, theirs = {}, {}, {}
  for _, e in ipairs(type(msg.entries) == "table" and msg.entries or {}) do
    if type(e) == "table" and NC.ValidKey(e.key) then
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
  local mine = sharedKeys(t) -- row K's keys: a record by a non-officer is never offered
  for _, key in ipairs(mine) do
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
ns.notesStore = store -- the table attached below (test seam)

local handle = {}
for kind, role in pairs({ H = "round", D = "digest", R = "ask", P = "record" }) do
  handle[kind] = function(msg, from, t) M.Sync.Handle(ID, role, msg, from, t) end
end

-- ---------- read API ----------

-- Demo: the made-up notes over the made-up guild, cached in the demo state (memory only, never saved).
local function demoRecords(d)
  if not d.notes then
    local keys, names = {}, {}
    for k in pairs(type(d.rows) == "table" and d.rows or {}) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    for _, k in ipairs(keys) do
      local r = d.rows[k]
      if type(r) == "table" and type(r.name) == "string" then names[#names + 1] = r.name end
    end
    local me
    if type(M.MyCharacters) == "function" then
      local chars = M.MyCharacters()
      local first = type(chars) == "table" and chars[1]
      local name = type(first) == "table" and first.name or nil
      me = Plain(name)
    end
    if type(me) ~= "string" then
      local unit = call("UnitName", "player")
      me = Plain(unit)
    end
    d.notes = NR.Demo(names, type(me) == "string" and me or nil, tonumber(d.now) or now())
  end
  return d.notes
end

-- The cached view while the source is the same demo table (false outside demo) and the same held records table.
function ns.NotesView()
  local d = ns.DemoData and ns.DemoData()
  local src = d and demoRecords(d) or false
  local recs = held().records
  if cache and cache.src == src and cache.recs == recs then return cache.view end
  local view = NR.View(src or recs, d and tonumber(d.now) or now())
  cache = { src = src, recs = recs, view = view }
  return view
end

function ns.NotesFor(ev) return NR.ForEvent(ns.NotesView(), ev) end

-- The one rule for "my keys" (the tab and the job card): { [key] = true } for the logged-in character (ns.MyKey, so
-- it works before the first full roster read) and each of M.MyCharacters, keyed with ns.Key(name) as
-- NotesRules.YourJobs keys a holder's name. Every hub result goes into a local first (it can answer no value).
function ns.NotesMyKeys()
  local keys = {}
  local me = ns.MyKey and ns.MyKey()
  if type(me) == "string" then keys[me] = true end
  local chars
  if type(M.MyCharacters) == "function" then chars = M.MyCharacters() end
  for _, ch in ipairs(type(chars) == "table" and chars or {}) do
    local name = type(ch) == "table" and ch.name or nil
    local k = type(name) == "string" and ns.Key(name) or nil
    if type(k) == "string" then keys[k] = true end
  end
  return keys
end

-- The called boss per event id (memory only). In demo, Magmadar is called on the first demo event that holds him.
local called = {}
local replaced = {} -- "<event id>:<boss id>" = true: a call replaced this client's unsent holders (memory only)
local function replacedKey(eventId, bossId) return tostring(eventId) .. ":" .. bossId end
local function calledMap()
  local d = ns.DemoData and ns.DemoData()
  if not d then return called end
  if not d.notesCalled then
    d.notesCalled = {}
    for _, ev in ipairs(ns.View().events or {}) do
      local raid = ns.NotesFor(ev)
      for _, b in ipairs(type(raid) == "table" and raid.bosses or {}) do
        if b.name == "Magmadar" then
          d.notesCalled[tostring(ev.id)] = { raid = raid.id, boss = b.id }
          return d.notesCalled
        end
      end
    end
  end
  return d.notesCalled
end

-- The last call for the event (memory only): its boss id and the caller's display name (another player's text, escape
-- it at draw), nil for an empty or unknown name. bossId | nil, name | nil.
function ns.NotesCalled(eventId)
  local c = calledMap()[tostring(eventId)]
  if type(c) ~= "table" then return nil end
  local name = type(c.by) == "string" and nameOfKey(c.by) or nil
  if type(name) ~= "string" or name == "" then name = nil end
  return c.boss, name
end

-- ---------- the write side (N3) ----------

-- ns.Share's order: the officer check (the hub's sentence is the why), then demo, then the server time. me, t | nil, why.
local function writer()
  local isOfficer, _, text = ns.OfficerCheck()
  if not isOfficer then return nil, text end
  local me = ns.MyKey()
  if ns.DemoData and ns.DemoData() then return nil, "demo" end
  local t = now()
  if t <= 0 then return nil, "time" end
  return me, t
end

-- The record is in the table with by and body before the mint (Changed reads the held rev and content). A key only
-- gone remembers keeps that rev as its floor, so the mint goes above it and peers that hold the gone entry take it.
local function put(key, me, body, t)
  local n = ns.NotesDB()
  local r = n.records[key] or {}
  n.records[key] = r
  local g = n.gone[key]
  local floor = type(g) == "table" and tonumber(g.rev) or nil
  if floor and floor > (tonumber(r.rev) or 0) then r.rev = floor end
  r.by, r.body = me, body
  n.gone[key] = nil
  M.Sync.Changed(ID, key, t)
end

-- The "changed" answer for a held record h on key: { by, name, minutes, text }.
local function changedInfo(key, h, t)
  local d = NC.Decode(key, h.body)
  local gen = type(d) == "table" and tonumber(d.gen) or t
  local minutes = math.max(1, math.floor((t - gen) / 60))
  local name = nameOfKey(h.by)
  return { by = h.by, name = name, minutes = minutes, text = NR.ChangedText(name, minutes) }
end

-- The newest written key held by someone else at a rev other than the one the editor opened on.
local function conflict(writes, records, base, me, t)
  local top
  for _, w in ipairs(writes) do
    local h = records[w.key]
    if type(h) == "table" and h.rev ~= base[w.key] and h.by ~= me and (not top or (tonumber(h.rev) or 0) > top.rev) then
      top = { key = w.key, rev = tonumber(h.rev) or 0, by = h.by, body = h.body }
    end
  end
  if not top then return nil end
  return changedInfo(top.key, top, t)
end

-- After a save: drops the draft of each written base and remembers each base written with a record (its keys' new
-- revs, a copy of the record) for lostSave; a base written only with X marks, or an r written only for its boss order
-- (boss add, move, delete), is forgotten.
local ORDER_ONLY = { ["boss.add"] = true, ["boss.move"] = true, ["boss.delete"] = true }
local function remember(writes, t, op)
  local recs, drafts = ns.NotesDB().records, ns.NotesDB().drafts
  local done = {}
  for _, w in ipairs(writes) do
    local base = baseOf(w.key)
    drafts[base] = nil
    if w.rec and not (ORDER_ONLY[op] and w.rec.kind == "r") then
      if not done[base] then
        done[base] = { revs = {}, at = t, rec = plain(w.rec) }
        recent[base] = done[base]
      end
      done[base].revs[w.key] = recs[w.key].rev
    elseif not done[base] then
      recent[base] = nil
    end
  end
end

-- true, { id, keys } | nil, why[, info]. opts.base (the revs the editor opened on) asks for the conflict check;
-- opts.force skips it.
function ns.NotesSave(edit, opts)
  local me, t = writer()
  if not me then return nil, t end
  opts = type(opts) == "table" and opts or {}
  local n = prune(t)
  local writes, made = NR.Edit(ns.NotesView(), n.records, edit, t, me, n.gone)
  if not writes then return nil, made end
  if not opts.force and type(opts.base) == "table" then
    local info = conflict(writes, n.records, opts.base, me, t)
    if info then return nil, "changed", info end
  end
  for _, key in ipairs(type(made.evict) == "table" and made.evict or {}) do evict(n, key, t) end
  capGone(n.gone)
  local keys = {}
  for _, w in ipairs(writes) do
    put(w.key, me, w.body, t)
    keys[#keys + 1] = w.key
  end
  remember(writes, t, type(edit) == "table" and edit.op or nil)
  dropView()
  changed()
  return true, { id = made.id, keys = keys }
end

function ns.NotesRevs()
  local out = {}
  for k, r in pairs(held().records) do if type(r) == "table" and r.rev then out[k] = r.rev end end
  return out
end

function ns.NotesUsed() return count(held().records) end

-- The saved drafts, sorted by at: copies, cleaned; an entry whose rec does not pack is left out. A read never creates
-- the notes key.
local function savedDrafts()
  local n = ns.DB().notes
  return type(n) == "table" and type(n.drafts) == "table" and n.drafts or {}
end

function ns.NotesDrafts()
  local list = {}
  for base, d in pairs(savedDrafts()) do
    if type(base) == "string" and NC.ValidKey(base) and type(d) == "table" and type(d.rec) == "table"
      and NC.Pack(d.rec) then
      local by = NC.Clean(d.by, BY_MAX) or ""
      local name = type(d.name) == "string" and NC.Clean(d.name, BY_MAX) or nameOfKey(by)
      list[#list + 1] = { base = base, at = tonumber(d.at) or 0, by = by, name = name,
        deleted = d.deleted == true, rec = plain(d.rec) }
    end
  end
  table.sort(list, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.base < b.base end)
  return list
end

local function draftOf(base)
  local d = savedDrafts()[base]
  return type(d) == "table" and type(d.rec) == "table" and d or nil
end

local DRAFT_GONE = "That draft is gone."
local ROSTER_LOADING = "The guild roster is still loading. Try again."

-- Saves the draft (NotesSave drops the draft of each written base). Unless opts.force, a held part-1 record whose rev
-- is no longer the draft's rev (the record that replaced the save) answers nil, "changed", info.
function ns.NotesDraftSave(base, opts)
  local me, t = writer()
  if not me then return nil, t end
  local d = draftOf(base)
  if not d then return nil, DRAFT_GONE end
  local h = held().records[base]
  if not (type(opts) == "table" and opts.force) and d.rev ~= nil and type(h) == "table" and h.rev ~= d.rev then
    return nil, "changed", changedInfo(base, h, t)
  end
  local good, why
  good, why = ns.NotesSave({ op = "record", rec = plain(d.rec) }, { force = true })
  if not good then return nil, why end
  ns.NotesDB().drafts[base] = nil
  return true
end

function ns.NotesDraftDiscard(base)
  local me, why = writer()
  if not me then return nil, why end
  if not draftOf(base) then return nil, DRAFT_GONE end
  ns.NotesDB().drafts[base] = nil
  return true
end

-- Keeps an editor's changed copy as a draft (row D: its boss was deleted while it was open), in the lost-save hook's
-- shape on the record's part-1 key; replaces a draft there, keeps the cap, prints nothing. info = { at?, by?, name?,
-- deleted?, rev? }. true | nil, why (the hub's officer sentence | "demo" | "time" | "draft" for a record that is not a b or j or does
-- not pack).
function ns.NotesKeepDraft(rec, info)
  local me, t = writer()
  if not me then return nil, t end
  info = type(info) == "table" and info or {}
  if type(rec) ~= "table" or (rec.kind ~= "b" and rec.kind ~= "j") or not NC.Pack(rec) then return nil, "draft" end
  local drafts = ns.NotesDB().drafts
  drafts[rec.kind .. tostring(rec.id)] = { at = tonumber(info.at) or t, by = NC.Clean(info.by, BY_MAX) or "",
    name = type(info.name) == "string" and NC.Clean(info.name, BY_MAX) or nil, deleted = info.deleted == true or nil,
    rev = type(info.rev) == "number" and info.rev or nil, rec = plain(rec) }
  capDrafts(drafts)
  return true
end

-- The name a live r<id> (raids) or b<id> (bosses) record gives, else nil.
local function liveName(records, kind, id)
  local key = (kind == "r" and "r" or "b") .. id
  local r = records[key]
  if type(r) ~= "table" or isX(r) then return nil end
  local d = NC.Decode(key, r.body)
  return type(d) == "table" and type(d.name) == "string" and d.name or nil
end

-- The held records whose author is no longer an officer: { raids, bosses, deleted, keys, names }. raids and bosses
-- count live orphan ids, deleted counts orphan X records; names holds one name per live orphan id and one entry per
-- orphan X ("<name> (deleted)", or "a deleted record" when no live record of its id gives a name), sorted. nil
-- unless an officer, out of demo, with the whole roster known.
function ns.NotesOrphans()
  local me = writer()
  if not me then return nil end
  local _, partial, _, known = ns.Roster()
  if partial or not known then return nil end
  local records = held().records
  local raids, bosses, keys, names, deleted = {}, {}, {}, {}, 0
  for key, r in pairs(records) do
    local kind, id = NC.ValidKey(key)
    if kind and type(r) == "table" and r.rev and not (type(r.by) == "string" and ns.IsOfficer(r.by)) then
      keys[#keys + 1] = key
      local name = liveName(records, kind, id)
      if isX(r) then
        deleted = deleted + 1
        names[#names + 1] = name and (name .. " (deleted)") or "a deleted record"
      else
        local ids = kind == "r" and raids or bosses
        if not ids[id] then
          ids[id] = true
          names[#names + 1] = name or "a record"
        end
      end
    end
  end
  table.sort(keys)
  table.sort(names)
  return { raids = count(raids), bosses = count(bosses), deleted = deleted, keys = keys, names = names }
end

-- Re-authors each orphan as me: the body (and so its gen) is kept, so two parts still join. No recent entry and no
-- draft, so two officers doing it at once give no lines.
function ns.NotesSaveAgain()
  local me, t = writer()
  if not me then return nil, t end
  local o = ns.NotesOrphans()
  if not o then return nil, ROSTER_LOADING end
  local recs = ns.NotesDB().records
  for _, key in ipairs(o.keys) do
    recs[key].by = me
    M.Sync.Changed(ID, key, t)
  end
  dropView()
  changed()
  return true, #o.keys
end

-- The key that must be live for a record to show: b part 1 -> its raid's r, b..b and j -> b, j..b -> j.
local function parentKey(key, r)
  local kind, id, part = NC.ValidKey(key)
  if kind == "b" and part == 1 then
    local d = NC.Decode(key, r.body)
    return type(d) == "table" and d.raid and ("r" .. d.raid) or nil
  end
  if kind == "b" or (kind == "j" and part == 1) then return "b" .. id end
  if kind == "j" then return "j" .. id end
  return nil
end

-- A parent key is known deleted when it is held as an X or gone remembers it with x = true; an absent parent is
-- unknown (it may not have arrived yet), never a stray.
local function deletedKey(n, key)
  local g = n.gone[key]
  return isX(n.records[key]) or (type(g) == "table" and g.x == true)
end

local function strayKeys(n, t)
  local keys = {}
  for key, r in pairs(n.records) do
    if type(r) == "table" and type(r.body) == "string" and not isX(r) then
      local parent = parentKey(key, r)
      local d = NC.Decode(key, r.body)
      local gen = type(d) == "table" and tonumber(d.gen) or nil
      if parent and gen and t - gen > STRAY_AGE and deletedKey(n, parent) then keys[key] = true end
    end
  end
  return keys
end

-- A stray's name for the ask: a boss part 1 its own name, jobs "jobs of <boss name>" while that boss is live, else
-- "a record".
local function strayName(records, key)
  local kind, id, part = NC.ValidKey(key)
  local name = liveName(records, "b", id)
  if kind == "b" and part == 1 and name then return name end
  if kind == "j" and name then return "jobs of " .. name end
  return "a record"
end

-- Live records whose parent is known deleted and whose gen is more than STRAY_AGE seconds old:
-- { n, keys (sorted), names (up to 8, in key order) }; nil when there is none, or unless an officer out of demo.
function ns.NotesStrays()
  local me, t = writer()
  if not me then return nil end
  local n = held()
  local keys = {}
  for key in pairs(strayKeys(n, t)) do keys[#keys + 1] = key end
  if #keys == 0 then return nil end
  table.sort(keys)
  local names = {}
  for i = 1, math.min(8, #keys) do names[i] = strayName(n.records, keys[i]) end
  return { n = #keys, keys = keys, names = names }
end

-- Writes X on each listed key that is still a stray now (the officer and demo checks first):
-- true, count | nil, the hub's officer sentence | "demo" | "time" | "list".
function ns.NotesDeleteStrays(list)
  local me, t = writer()
  if not me then return nil, t end
  if type(list) ~= "table" then return nil, "list" end
  local still = strayKeys(held(), t)
  local done = 0
  for _, key in ipairs(list) do
    if still[key] then
      still[key] = nil
      put(key, me, "X,1," .. string.format("%d", t), t)
      done = done + 1
    end
  end
  if done > 0 then
    dropView()
    changed()
  end
  return true, done
end

-- ---------- kind B on raids_r (plan "Kind B text") ----------

local function digits(s, max) return type(s) == "string" and #s >= 1 and #s <= max and string.match(s, "^%d+$") ~= nil end

local function holderNames(s)
  local list = {}
  for name in (s .. "/"):gmatch("([^/]*)/") do
    if #name < 1 or #name > NC.LIMITS.NAME or string.find(name, "[~,=/%%|%c]") or NC.Utf8(name) ~= name then
      return nil
    end
    list[#list + 1] = name
  end
  if #list < 1 or #list > NC.LIMITS.HOLDERS then return nil end
  return list
end

local B = { v = 1 }

function B.unpack(logical)
  if type(logical) ~= "string" or #logical > RECV then return nil end
  local f = {}
  for x in (logical .. SEP):gmatch("([^~]*)~") do f[#f + 1] = x end
  if #f < 8 or #f > 16 or f[1] ~= "B" then return nil end
  local by = f[2]
  if #by < 1 or #by > KEYMAX or string.find(by, ",", 1, true) or ns.Key(by) ~= by then return nil end
  local at = digits(f[3], 10) and tonumber(f[3])
  if not at or at > CEIL then return nil end
  if not digits(f[4], 20) or not digits(f[5], 20) or not digits(f[6], 20) or not digits(f[7], 16) then return nil end
  local holders, n = {}, 0
  if f[8] ~= "" then
    for entry in (f[8] .. ","):gmatch("([^,]*),") do
      local no, names = string.match(entry, "^(%d%d?)=(.*)$")
      no = tonumber(no)
      if not no or no < 1 or no > 20 or holders[no] then return nil end
      local list = holderNames(names)
      if not list then return nil end
      holders[no] = list
      n = n + 1
      if n > 20 then return nil end
    end
  end
  return { t = "B", by = by, at = at, event = f[4], raid = f[5], boss = f[6], ver = f[7], holders = holders }
end

-- The text with no size check (ns.NotesCall measures it); nil when a field is the wrong type or a name fails the
-- holder-name rule.
local function build(msg)
  if type(msg) ~= "table" or msg.t ~= "B" or type(msg.holders) ~= "table" then return nil end
  local nos = {}
  for no, list in pairs(msg.holders) do
    if type(no) ~= "number" or type(list) ~= "table" then return nil end
    nos[#nos + 1] = no
  end
  table.sort(nos)
  local entries = {}
  for _, no in ipairs(nos) do
    local list = msg.holders[no]
    for _, name in ipairs(list) do
      local one = type(name) == "string" and holderNames(name) or nil
      if not one or #one ~= 1 then return nil end
    end
    entries[#entries + 1] = no .. "=" .. table.concat(list, "/")
  end
  local fields = { "B", msg.by, msg.at, msg.event, msg.raid, msg.boss, msg.ver }
  for i = 2, 7 do
    if type(fields[i]) ~= "string" and type(fields[i]) ~= "number" then return nil end
    fields[i] = tostring(fields[i])
  end
  fields[8] = table.concat(entries, ",")
  return table.concat(fields, SEP)
end

function B.pack(msg)
  local text = build(msg)
  if not text or not B.unpack(text) then return nil end
  return text
end

function B.subject(msg) return "call:" .. msg.event, msg.at end

-- A copy of a { [no] = { names } } map, its list values only.
local function copyHolders(map)
  local out = {}
  for no, list in pairs(map or {}) do
    if type(list) == "table" then
      local names = {}
      for i, name in ipairs(list) do names[i] = name end
      out[no] = names
    end
  end
  return out
end

-- Only a call from the raid's leader (a plain true), for a held event whose notes raid is the call's raid and holds
-- the boss; ns.Night is called only after that.
function B.handle(msg, from, t)
  local leads = ns.LeadsMyRaid
  if type(leads) ~= "function" then return end
  local isLeader = leads(from)
  if isLeader ~= true then return end
  local ev
  for _, e in ipairs(ns.View().events or {}) do
    if type(e) == "table" and tostring(e.id) == msg.event then
      ev = e
      break
    end
  end
  if not ev then return end
  local raid = ns.NotesFor(ev)
  if type(raid) ~= "table" or raid.id ~= msg.raid then return end
  -- The call counts only inside the event's window, WINDOW seconds either side; no number start, no call.
  local start = ev.start
  if type(start) ~= "number" then return end
  local finish = type(ev.finish) == "number" and ev.finish or start
  if type(t) ~= "number" or t < start - WINDOW or t > finish + WINDOW then return end
  local found
  for _, b in ipairs(raid.bosses or {}) do if b.id == msg.boss then found = b end end
  if not found then return end
  -- This client's own call: its local mark in ns.NotesCall has done the work.
  if from == ns.MyKey() then return end
  calledMap()[tostring(ev.id)] = { raid = msg.raid, boss = msg.boss, ver = msg.ver, at = msg.at, by = from }
  local night = type(ns.Night) == "function" and ns.Night(ev.id)
  if type(night) == "table" then
    if type(night.holders) ~= "table" then night.holders = {} end
    night.holders[msg.boss] = copyHolders(msg.holders)
    if type(night.holdersVer) ~= "table" then night.holdersVer = {} end
    night.holdersVer[msg.boss] = msg.ver
    if type(night.holdersUnsent) == "table" and night.holdersUnsent[msg.boss] then
      night.holdersUnsent[msg.boss] = nil
      replaced[replacedKey(ev.id, msg.boss)] = true
    end
  end
  changed()
  local arrived = ns.NotesCallArrived
  if type(arrived) == "function" then arrived(ev, msg.boss) end
end

-- ---------- tonight's holders and the call (N4, plan "Saved shape" and "Lines") ----------

-- The held event with ev's id (ns.Night is only ever asked for one of these).
local function heldEvent(ev)
  if type(ev) ~= "table" then return nil end
  for _, e in ipairs(ns.View().events or {}) do
    if type(e) == "table" and tostring(e.id) == tostring(ev.id) then return e end
  end
  return nil
end

-- The held event, its notes raid and the boss bossId on it; nil when any is missing.
local function heldBoss(ev, bossId)
  local held = heldEvent(ev)
  local raid = held and ns.NotesFor(held)
  if type(raid) ~= "table" then return nil end
  for _, b in ipairs(raid.bosses or {}) do if b.id == tostring(bossId) then return held, raid, b end end
  return nil
end

-- The night of a held event, read only: field k of it for boss b, nil when missing. Outside demo it reads the saved
-- night directly (ns.Night creates one); in demo through ns.Night (session only).
local function nightRead(held, k, b)
  local n
  if M.Demo() == true then
    local f = ns.Night
    n = type(f) == "function" and f(held.id) or nil
  else
    local list = ns.DB().nights
    n = type(list) == "table" and list[tostring(held.id)] or nil
  end
  local t = type(n) == "table" and n[k] or nil
  if type(t) ~= "table" then return nil end
  return t[b]
end

-- The night of a held event with its three boss maps made tables, for a write.
local function nightOf(held)
  local f = ns.Night
  local n = type(f) == "function" and f(held.id) or nil
  if type(n) ~= "table" then return nil end
  for _, k in ipairs({ "holders", "holdersVer", "holdersUnsent" }) do
    if type(n[k]) ~= "table" then n[k] = {} end
  end
  return n
end

-- This client's rev of b<bossId> as digits, else nil.
local function myRev(bossId)
  local r = ns.NotesRevs()["b" .. tostring(bossId)]
  if type(r) == "number" then r = string.format("%d", r) end
  if type(r) ~= "string" or not string.match(r, "^%d+$") then return nil end
  return r
end

function ns.NotesTonight(ev)
  local out = {}
  local held = heldEvent(ev)
  local raid = held and ns.NotesFor(held)
  if type(raid) ~= "table" then return out end
  for _, b in ipairs(raid.bosses or {}) do
    local h = nightRead(held, "holders", b.id)
    if type(h) == "table" and NR.CopyState(myRev(b.id), nightRead(held, "holdersVer", b.id)) == "same" then
      -- Copies, and per job number only a list of 1 to 5 strings.
      local copy = {}
      for no, list in pairs(h) do
        if type(no) == "number" and type(list) == "table" and #list >= 1 and #list <= NC.LIMITS.HOLDERS then
          local names = {}
          for i = 1, #list do
            if type(list[i]) ~= "string" then names = nil break end
            names[i] = list[i]
          end
          copy[no] = names
        end
      end
      out[b.id] = copy
    end
  end
  return out
end

function ns.NotesTonightState(ev, bossId)
  local st = { copy = nil, unsent = false, replaced = false }
  local held, _, boss = heldBoss(ev, bossId)
  if not held then return st end
  local c = NR.CopyState(myRev(boss.id), nightRead(held, "holdersVer", boss.id))
  local h = nightRead(held, "holders", boss.id)
  if c == "newer" and (type(h) ~= "table" or next(h) == nil) then c = nil end
  if c == "older" or c == "newer" then st.copy = c end
  st.unsent = nightRead(held, "holdersUnsent", boss.id) == true
  st.replaced = replaced[replacedKey(held.id, boss.id)] == true
  return st
end

local NOTHING = " Nothing was sent."
local OLDER = "Your copy of this boss is older than the last call's. Wait for the notes to sync."

function ns.NotesTonightSet(ev, bossId, no, names)
  local fight = call("InCombatLockdown")
  if fight ~= false then return nil, "In combat: set tonight's holders after the fight." end
  local held, _, boss = heldBoss(ev, bossId)
  if not held then return nil, "This boss is not in this raid's notes." end
  local job
  for _, j in ipairs(boss.jobs or {}) do if j.no == no then job = j end end
  if not job then return nil, "That job is not on this boss." end
  local list
  if names ~= nil then
    if type(names) ~= "table" or #names < 1 or #names > NC.LIMITS.HOLDERS then
      return nil, "A job holds 1 to " .. NC.LIMITS.HOLDERS .. " names."
    end
    list = {}
    local seen = {}
    for _, name in ipairs(names) do
      local one = type(name) == "string" and holderNames(name) or nil
      if not one or #one ~= 1 then return nil, "A name in tonight's holders cannot be sent." end
      -- A repeated name (the same by ns.Key, else the same string) is kept once.
      local k = ns.Key(name)
      if type(k) ~= "string" then k = name end
      if not seen[k] then
        seen[k] = true
        list[#list + 1] = name
      end
    end
  end
  local rev = myRev(boss.id)
  if not rev then return nil, "This boss has no saved copy here." end
  local c = NR.CopyState(rev, nightRead(held, "holdersVer", boss.id))
  if c == "older" then return nil, OLDER end
  -- A set that leaves the job showing what it shows now (tonight's list at this version, else the record's for the
  -- raid's team), or a set back on a job with no entry tonight, writes nothing: no night, no not-sent mark.
  local map = c == "same" and nightRead(held, "holders", boss.id) or nil
  local entry = type(map) == "table" and map[no] or nil
  if type(entry) ~= "table" then entry = nil end
  if list == nil then
    if not entry then return true end
  else
    local shown = entry or NR.Holders(job, held.team)
    local same = #shown == #list
    for i = 1, #list do if shown[i] ~= list[i] then same = false end end
    if same then return true end
  end
  local night = nightOf(held)
  if not night then return nil, "The night cannot be read here." end
  -- A map set on another rev (or by 0.20.6, with no ver) never applies: start from an empty one.
  if c ~= "same" or type(night.holders[boss.id]) ~= "table" then night.holders[boss.id] = {} end
  night.holders[boss.id][no] = list
  night.holdersVer[boss.id] = rev
  night.holdersUnsent[boss.id] = true
  replaced[replacedKey(held.id, boss.id)] = nil
  changed()
  return true
end

-- SendRaidsR's refusals (plan "Lines"); M.Comm.Gate's reasons get the closed line with the reason.
local GATE = { ["prefix off"] = true, ["roster not known"] = true }
local CANNOT = "This version cannot send a call." .. NOTHING
local SENDLINE = {
  ["demo"] = ns.Text.DEMO,
  ["combat"] = "In combat: call after the fight.",
  ["not in a raid"] = ns.Text.NO_RAID,
  ["unknown kind"] = CANNOT,
  ["no pack for kind B"] = CANNOT,
  ["unpackable"] = CANNOT,
  ["by is not you"] = "Your character is not known yet. Try again in a moment.",
  ["bad subject"] = "This raid's event id is too long to call." .. NOTHING,
  ["too many user sends"] = "Too many sends this minute. Try again shortly.",
  ["full"] = "The send queue is full. Try again shortly.",
}

-- Gate order: demo, combat, raid, leads, boss, rev, window, older copy, own key, build, size, unpack, send; then the
-- local mark (the hub drops this client's own message, so it never hears its own call).
function ns.NotesCall(ev, bossId, opts)
  local anyway = type(opts) == "table" and opts.anyway == true
  if ns.DemoData and ns.DemoData() then return nil, SENDLINE["demo"] end
  -- a raid made in the game is unknown to the raiders' addons, which would drop the call
  if type(ev) == "table" and ev.inGame == true then return nil, "Made in the game: raiders' addons cannot show this for it yet." end
  local fight = call("InCombatLockdown")
  if fight ~= false then return nil, SENDLINE["combat"] end
  local kind = type(ns.GroupKind) == "function" and ns.GroupKind() or nil
  if kind ~= "raid" then return nil, SENDLINE["not in a raid"] end
  local leads = type(ns.Leads) == "function" and ns.Leads("player") or nil
  if leads ~= true then return nil, ns.Text.LEADS end
  local held, raid, boss = heldBoss(ev, bossId)
  if not held then return nil, "This boss is not in this raid's notes." .. NOTHING end
  local rev = myRev(boss.id)
  if not rev then return nil, "This boss has no saved copy here." .. NOTHING end
  local t = now()
  local start = held.start
  local finish = type(held.finish) == "number" and held.finish or start
  if type(start) ~= "number" or t < start - WINDOW or t > finish + WINDOW then
    return nil, "This raid is not on now: a call counts from two hours before the raid to two hours after it."
      .. NOTHING
  end
  local c = NR.CopyState(rev, nightRead(held, "holdersVer", boss.id))
  if c == "older" and not anyway then return nil, OLDER .. NOTHING, "older" end
  local mine = nightRead(held, "holders", boss.id)
  local held1 = type(mine) == "table" and next(mine) ~= nil
  local holders, stale, dropped = {}, false, false
  if c == "same" then
    holders = NR.CallHolders(boss, held.team, type(mine) == "table" and mine or {})
  elseif c == "older" then
    dropped = held1
  elseif c == "newer" then
    stale = held1
  end
  local me = ns.MyKey()
  if me == nil then return nil, "Your character is not known yet. Try again in a moment." end
  local msg = { t = "B", by = me, at = t, event = tostring(held.id), raid = raid.id, boss = boss.id, ver = rev,
    holders = holders }
  local text = build(msg)
  if text and #text > RECV then
    return nil, "This call is " .. #text .. " bytes; a call carries at most 3,000." .. NOTHING
  end
  if not text or not B.unpack(text) then return nil, "A name in tonight's holders cannot be sent." .. NOTHING end
  local send = ns.SendRaidsR
  if type(send) ~= "function" then return nil, CANNOT end
  local sent, why = send(msg)
  if sent ~= true then
    why = tostring(why)
    if why == "too big" then
      return nil, "This call is " .. #text .. " bytes and needs more than 16 messages." .. NOTHING
    end
    if GATE[why] then return nil, "Guild messages are closed right now (" .. why .. ")." .. NOTHING end
    return nil, SENDLINE[why] or ("The call was not sent (" .. why .. ").")
  end
  local night = nightOf(held)
  calledMap()[tostring(held.id)] = { raid = raid.id, boss = boss.id, ver = rev, at = t, by = me }
  local sentMap = copyHolders(holders)
  if night then
    night.holders[boss.id] = sentMap
    night.holdersVer[boss.id] = rev
    night.holdersUnsent[boss.id] = nil
  end
  replaced[replacedKey(held.id, boss.id)] = nil
  changed()
  local arrived = ns.NotesCallArrived
  if type(arrived) == "function" then arrived(held, boss.id) end
  if stale then
    return true, "Called " .. boss.name .. ". Tonight's holders were set on an older copy and were not sent."
  end
  if dropped then return true, "Called " .. boss.name .. ". Tonight's holders from the last call were dropped." end
  local n = count(sentMap)
  if n > 0 then return true, "Called " .. boss.name .. " with tonight's holders for " .. n .. " job(s)." end
  return true, "Called " .. boss.name .. "."
end

-- Holds the redraw until the end of combat: ns.NotesAfterFight redraws once (no unconditional redraw).
function ns.NotesHoldRedraw() dirty = true end

if type(ns.RaidsR) == "table" then ns.RaidsR.B = B end

-- ---------- the domain: register, then attach, last ----------

local okRegister = M.Comm.Register({
  id = ID, prefix = "GSync", audience = "guild", owner = "officer", maxChunks = 16,
  kinds = { H = { rule = "round" }, D = { rule = "digest" }, R = { rule = "ask" }, P = { rule = "officer" } },
  unpack = unpackMsg, handle = handle,
})
if okRegister then M.Sync.Attach(ID, store) end
