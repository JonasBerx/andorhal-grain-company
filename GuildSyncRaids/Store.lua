local _, ns = ...
if not ns.M then return end

-- The "raids" domain (officer rule) over the SavedVariable: the store the engine syncs, its logical codec, the
-- officer's share, the view (ns.Lineups and ns.Lineup read the rosters, g keys, from it), the selftest and the
-- status line. Records live in ns.DB().records, read at every call (the SavedVariable is set only after the files
-- ran). Every function that gets t or reads the time prunes expired records into gone[key] = { at, rev } first (plan
-- "Expiry, gone, compare"), then applies the roster bound (Rules.RosterDrop).
-- Rosters (stage D): ns.RosterHead reads a held save; ns.PublishRoster and ns.DeleteRoster write the plans of
-- Rules.PlanRoster and Rules.PlanDelete into records, one M.Sync.Changed per key, officers only, never in the demo.
-- Attach copies the store at the call (CommSync.lua:577-591): everything is defined above, and the file ends with the
-- domain's registration and the attach.

local M, Codec, Rules = ns.M, ns.Codec, ns.Rules
local ID, SEP = "raids", "~"
local DAY, GONE_DAYS, BY_MAX, RECV_MAX = 86400, 16, 60, 3000

local okRegister, whyRegister, okAttach, whyAttach

local function now() return M.Compat.call("GetServerTime") or 0 end

local function db()
  local d = ns.DB()
  d.records = d.records or {}
  d.gone = d.gone or {}
  return d
end

local adler, clean = ns.Adler, Codec.Clean

-- The roster bound (ROSTER-FORMAT.md, plan D3): each key Rules.RosterDrop drops, and only a g key, leaves records
-- for gone as a bound mark { at, rev, bound = true, gen, kind, ends } (gen and kind from the head cells, ends from the
-- decoded finish, nil when the body does not decode), so RosterDrop ranks it as a candidate. Each key it names in
-- back, a g key with a bound mark and no record, gets a plain floor one below the mark's rev: a peer at that rev or
-- newer is asked again. Drafts, the calendar and GuildSyncRaidsDB.v are never touched.
local function bound(d, t)
  local drop, back = Rules.RosterDrop(d.records, t, d.gone)
  for key in pairs(drop) do
    if type(key) == "string" and string.sub(key, 1, 1) == "g" and d.records[key] then
      local r = d.records[key]
      local body = type(r.body) == "string" and r.body or ""
      local kind, gen = string.match(body, "^(%a),(%d+),")
      local rec = Codec.Decode(body)
      d.records[key] = nil
      d.gone[key] = { at = t, rev = tonumber(r.rev) or 0, bound = true, gen = tonumber(gen), kind = kind,
        ends = rec and rec.finish or nil }
    end
  end
  for key in pairs(back or {}) do
    local g = d.gone[key]
    if type(key) == "string" and string.sub(key, 1, 1) == "g" and type(g) == "table" and g.bound
      and not d.records[key] then
      d.gone[key] = { at = g.at, rev = (tonumber(g.rev) or 0) - 1 }
    end
  end
end

-- Expired records go to gone with their rev; gone entries are kept GONE_DAYS. Then the roster bound.
local function prune(t)
  local d = db()
  for key, r in pairs(d.records) do
    if type(r.body) == "string" and Codec.Expired(r.body, t) then
      d.records[key] = nil
      d.gone[key] = { at = t, rev = tonumber(r.rev) or 0 }
    end
  end
  for key, g in pairs(d.gone) do
    if (tonumber(g.at) or 0) <= t - GONE_DAYS * DAY then d.gone[key] = nil end
  end
  bound(d, t)
  return d
end

-- ---------- logical codec (Hello.lua's packMsg/unpackMsg with the key checks) ----------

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

local function unpackMsg(logical)
  if type(logical) ~= "string" then return nil end
  local f = {}
  for x in (logical .. SEP):gmatch("([^~]*)~") do f[#f + 1] = x end
  local t = f[1]
  if t == "P" then
    local rev = tonumber(f[3])
    if not rev or not Codec.ValidKey(f[2]) then return nil end
    return { t = "P", key = f[2], rev = rev, hash = f[4], by = f[5], body = f[6] or "" }
  end
  if t == "H" then return { t = "H", hash = f[2] or "" } end
  if t == "D" or t == "R" then
    local entries = {}
    for e in ((f[2] or "") .. ";"):gmatch("([^;]*);") do
      local k, r, h = e:match("^([^,]*),([^,]*),(.*)$")
      if k and Codec.ValidKey(k) then entries[#entries + 1] = { key = k, rev = tonumber(r) or 0, hash = h } end
    end
    return { t = t, entries = entries }
  end
  return nil
end

-- ---------- the store (CommSync.lua:7-10) ----------

local refreshing = false
local function refreshSoon()
  if refreshing then return end
  refreshing = true
  M.After(1, function()
    refreshing = false
    M.RefreshPage()
  end)
end

local store = { recordRule = "officer", kinds = { round = "H", digest = "D", ask = "R", record = "P" }, maxRecords = 100,
  maxEntries = 2 * Rules.MAX_SHARE } -- f1493: a larger digest or ask is refused whole

local function listKeys(t)
  local d = prune(t)
  local list = {}
  for k, r in pairs(d.records) do if r.rev then list[#list + 1] = k end end
  table.sort(list)
  return list, d
end

-- A key the roster bound dropped reads as held at its gone rev (plan D3d): a re-offer of it is not new to the engine.
function store.get(key)
  local d = db()
  local r = d.records[key]
  if r then return r end
  local g = d.gone[key]
  if type(g) == "table" and g.bound then return { rev = tonumber(g.rev) or 0 } end
  return nil
end
function store.keys() return (listKeys(now())) end
function store.content(key)
  local r = db().records[key]
  return r and ((r.by or "") .. SEP .. (r.body or "")) or nil
end
function store.stamp(key, rev, hash)
  local d = db()
  local r = d.records[key] or {}
  d.records[key] = r
  r.rev, r.hash = rev, hash
end
-- Never own: an officer's copy of another officer's newer record must not be re-minted (plan Findings).
function store.isOwn() return false end
function store.heardOwn() end
function store.build(key, t)
  local r = prune(t).records[key]
  if not r or not r.rev then return nil end
  return { t = "P", key = key, rev = r.rev, hash = r.hash, by = r.by, body = r.body }
end

-- The officer log's line for a raids record (API 12 describe, issue #152): a g key is a roster (an X body deletes it),
-- every other key is the pasted raid data.
function store.describe(key, msg)
  if string.sub(tostring(key), 1, 1) ~= "g" then return "Loaded raid data" end
  local body = type(msg) == "table" and msg.body
  if type(body) == "string" and string.sub(body, 1, 1) == "X" then return "Deleted a roster" end
  return "Changed a roster"
end

-- The body kind each key letter takes besides X (ROSTER-FORMAT.md "Where it lives").
local KEY_KIND = { e = "E", t = "L", g = "G" }

-- A refused body (too big, undecodable, a kind its key letter does not take) or an expired one is not stored: its key
-- goes to gone with its rev, so a digest offering that rev is not asked again. A live record clears its gone entry. A
-- rev at or below the gone rev is dropped (f1492); a gen or at above t + FUTURE counts as refused (f1491).
function store.merge(msg, t)
  local d = prune(t)
  local g = d.gone[msg.key]
  if g and (tonumber(msg.rev) or 0) <= (tonumber(g.rev) or 0) then return true end
  local body = msg.body
  local rec = type(body) == "string" and #body <= RECV_MAX and Codec.Decode(body)
  local kindOk = rec and (rec.kind == "X" or rec.kind == KEY_KIND[string.sub(tostring(msg.key), 1, 1)])
  if not kindOk or Codec.Expired(body, t) or rec.gen > t + Rules.FUTURE or (rec.at or 0) > t + Rules.FUTURE then
    d.records[msg.key] = nil
    d.gone[msg.key] = { at = t, rev = msg.rev }
  else
    d.records[msg.key] = { rev = msg.rev, hash = msg.hash, by = clean(msg.by, BY_MAX), body = body }
    d.gone[msg.key] = nil
    if string.sub(tostring(msg.key), 1, 1) == "g" then
      -- The bound over the new record: what it drops is marked, and the marks that rank inside again (back) become
      -- floors, so Compare asks for those parts again.
      bound(d, t)
    end
  end
  refreshSoon()
  return true
end

function store.round(t)
  local list, d = listKeys(t)
  local parts = {}
  for _, k in ipairs(list) do parts[#parts + 1] = k .. "=" .. d.records[k].rev .. "=" .. (d.records[k].hash or "") end
  return { t = "H", hash = adler(table.concat(parts, "/")) }
end
function store.digest(t)
  local list, d = listKeys(t)
  local entries = {}
  for _, k in ipairs(list) do entries[#entries + 1] = { key = k, rev = d.records[k].rev, hash = d.records[k].hash } end
  return { t = "D", entries = entries }
end
function store.compare(msg, t)
  local d = prune(t)
  return Rules.Compare(d.records, d.gone, msg.entries, t)
end
function store.stillWanted(w, t)
  local r = prune(t).records[w.subject]
  if w.t == "P" then return r ~= nil and r.rev == tonumber(w.version) end
  if w.t == "R" then return ((r and r.rev) or 0) == (tonumber(w.version) or 0) end
  return true
end
function store.pack(msg) return packMsg(msg) end
function store.parts(msg) return { msg } end
function store.subject(msg)
  if msg.t == "P" then return msg.key, msg.rev end
  return "-", 0
end
ns.store = store -- the table attached below (test seam)

local handle = {}
for kind, role in pairs({ H = "round", D = "digest", R = "ask", P = "record" }) do
  handle[kind] = function(msg, from, t) M.Sync.Handle(ID, role, msg, from, t) end
end

-- ---------- share, view, selftest, status ----------

-- An officer's paste: Rules.Plan, then by and body updated in the held record table (so the mint sees the held rev,
-- f1455) and one Changed per put key.
function ns.Share(cal)
  local isOfficer, whyNot, text = ns.OfficerCheck()
  if not isOfficer then return nil, whyNot, text end
  local me = ns.MyKey()
  if ns.DemoData and ns.DemoData() then return nil, ns.Text.DEMO end
  local t = now()
  local d = db()
  local plan, why, info = Rules.Plan(cal, d.records, t, me)
  if not plan then return nil, why, info end
  for key, body in pairs(plan.put) do
    local r = d.records[key]
    if not r then
      r = {}
      d.records[key] = r
    end
    r.by, r.body = me, body
    d.gone[key] = nil
    M.Sync.Changed(ID, key, t)
  end
  refreshSoon()
  return true, plan.readback
end

-- The demo calendar plus the made-up rosters, built once and kept in the demo state (memory only). With no
-- made-up guild (Tools.lua's shared empty state) it answers the records as they are and writes nothing.
local function demoRecords(d)
  if d.withRosters and d.rostersOver == d.records then return d.withRosters end
  if type(d.rows) ~= "table" or next(d.rows) == nil or not ns.RosterRules then return d.records end
  local keys, people = {}, {}
  for k in pairs(d.rows) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do people[#people + 1] = d.rows[k] end
  local t = now()
  local link = Rules.View(d.records, t, ns.Key).events[1]
  local me = M.Compat.call("UnitName", "player")
  if type(me) ~= "string" or me == "" then me = nil end
  local out = {}
  for key, r in pairs(d.records) do out[key] = r end
  for key, r in pairs(ns.RosterRules.DemoRecords(people, link, t, me)) do out[key] = r end
  d.withRosters, d.rostersOver = out, d.records
  return out
end

-- In demo the view is the made-up calendar (ns.DemoData, Tools.lua); the store is neither read nor written.
function ns.View()
  local d = ns.DemoData and ns.DemoData()
  local view = Rules.View(d and demoRecords(d) or db().records, now(), ns.Key, ns.MadeList and ns.MadeList() or nil)
  if ns.MergeTyped then ns.MergeTyped(view) end -- #293: this client's typed sign-ups
  return view
end

-- The rosters (g keys, ROSTER-FORMAT.md) over a fresh ns.View(); a reader that holds a view uses view.lineupOf.
function ns.Lineups() return ns.View().lineups end
function ns.Lineup(key) return ns.View().lineupOf[key] end

-- ---------- publish and delete a roster (plan D1, D2, D4, D5, D7, D8) ----------

-- The held save of roster id (a string): Rules.RosterHead over the records the view reads (the demo's in the demo).
-- Prunes first, writes nothing else; answers RosterHead's table or nil (also for an id that is not 1 to 20 digits,
-- which would name another roster's part).
function ns.RosterHead(id)
  if type(id) ~= "string" or #id > 20 or not string.match(id, "^%d+$") then return nil end
  local t = now()
  local demo = ns.DemoData and ns.DemoData()
  local records = demo and demoRecords(demo) or prune(t).records
  return Rules.RosterHead(records, "g" .. tostring(id), t)
end

-- A plan's puts written like ns.Share's: a key not held takes its gone rev first, so the mint lands above it.
-- Writes d.records and d.gone, one M.Sync.Changed per key; answers the written keys, sorted.
local function putRoster(d, put, me, t)
  local keys = {}
  for key, body in pairs(put) do
    local r = d.records[key]
    if not r then
      local g = d.gone[key]
      r = { rev = type(g) == "table" and tonumber(g.rev) or nil }
      d.records[key] = r
    end
    r.by, r.body = me, body
    d.gone[key] = nil
    keys[#keys + 1] = key
    M.Sync.Changed(ID, key, t)
  end
  table.sort(keys)
  refreshSoon()
  return keys
end

-- The words for PlanRoster's short answers: the overwrite warning, the parts refusal, else its sentence as it is. The
-- conflict sentence is display-ready (ns.Who escapes the name), so a caller does not escape it again.
local function rosterRefusal(why, info, t)
  if why == "conflict" and type(info) == "table" then
    local who = ns.Who(ns.Roster(), info.by)
    local ago = Rules.Duration(t - (tonumber(info.at) or t))
    if info.gone then return who .. " deleted this roster " .. ago .. " ago." end
    return who .. " saved a newer version " .. ago .. " ago."
  end
  if why == "parts" then return "This roster is too big to share." end
  return why
end

-- Who may write a roster: answers my key, or nil and a refusal: the hub's sentence (ns.OfficerCheck), the demo's line in
-- the demo.
local function sharer()
  local isOfficer, _, text = ns.OfficerCheck()
  if not isOfficer then return nil, text end
  local me = ns.MyKey()
  if ns.DemoData and ns.DemoData() then return nil, ns.Text.DEMO end
  return me
end

-- Publish (force: past the overwrite warning). Reads the draft and records; writes the plan's keys. Answers true and
-- { gen, keys } (keys sorted), or nil and the sentence to show.
function ns.PublishRoster(draft, force)
  local me, refused = sharer()
  if not me then return nil, refused end
  -- a raid made in the game is never sent, and a roster's link carries its id
  local link = type(draft) == "table" and draft.event ~= nil and tostring(draft.event) or nil
  for _, ev in ipairs(link and ns.View().events or {}) do
    if ev.inGame and ev.id == link then return nil, "A roster linked to a raid made in the game is not published. Unlink it first." end
  end
  local t = now()
  local d = prune(t)
  local good, why = ns.RosterRules.Check(draft, ns.Key)
  if not good then return nil, why end
  local plan, code, info = Rules.PlanRoster(draft, d.records, t, { me = me, force = force })
  if not plan then return nil, rosterRefusal(code, info, t) end
  return true, { gen = plan.gen, keys = putRoster(d, plan.put, me, t) }
end

-- Delete the roster at base key (a "g<id>" string): writes an X per part (Rules.PlanDelete); drafts are kept.
-- Answers true, or nil and the sentence to show.
function ns.DeleteRoster(key)
  local me, refused = sharer()
  if not me then return nil, refused end
  local t = now()
  local d = prune(t)
  local plan = type(key) == "string" and string.match(key, "^g%d+$") and Rules.PlanDelete(d.records, key, t)
  if not plan then return nil, "This roster is gone." end
  putRoster(d, plan.put, me, t)
  return true
end

function ns.Selftest()
  return Rules.SelfCheck({ attached = okAttach, why = whyRegister or whyAttach, known = select(4, ns.Roster()),
    view = ns.View(), now = now() })
end

-- The wish lists' part of the status line (ticket 58, ns.WishStatus in its own file): "; 3 BiS lists, sending", or ""
-- while that function is absent, answers no text or throws (the hub records the error).
local function wishPart()
  local f = ns.WishStatus
  if type(f) ~= "function" then return "" end
  local good, text = M.Safe(f)
  if good and type(text) == "string" and text ~= "" then return "; " .. text end
  return ""
end

-- "12 raids (1 incomplete), 3 teams, data 40 min old by Kara Vell" or "no raid data yet", then the wish lists' part.
function ns.Status()
  local view = ns.View()
  if not view.held then return "no raid data yet" .. wishPart() end
  local n, teams = #view.events, 0
  for _ in pairs(view.teams) do teams = teams + 1 end
  local row = ns.Member(view.held.by)
  local who = (row and row.name) or tostring(view.held.by or "?")
  return n .. (n == 1 and " raid" or " raids")
    .. (view.incomplete > 0 and (" (" .. view.incomplete .. " incomplete)") or "")
    .. ", " .. teams .. (teams == 1 and " team" or " teams")
    .. ", " .. (Rules.Age(view.held, now())) .. " by " .. who .. wishPart()
end

function ns.Login() prune(now()) end

-- ---------- the domain: register, then attach, last ----------

okRegister, whyRegister = M.Comm.Register({
  id = ID, prefix = "GSync", audience = "guild", owner = "officer", maxChunks = 16,
  kinds = { H = { rule = "round" }, D = { rule = "digest" }, R = { rule = "ask" }, P = { rule = "officer" } },
  unpack = unpackMsg, handle = handle,
})
if okRegister then okAttach, whyAttach = M.Sync.Attach(ID, store) end
