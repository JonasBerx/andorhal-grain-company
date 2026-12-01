-- Audit: the officer's audit log (issue #146). No frames, no sends. Two sources, one list:
--   suite records  every accepted officer record, received or written here (Officer.OnRecord, ticket A's tap), saved
--   guild log      C's kept log (History.Guild(<guild>).log), read where it lies, never copied
-- Saved: GuildSyncDB3.audit[<guild name>] = { list = { { at, title, domain, key, by, text } } }, oldest first; the
-- newest MAX within KEEP. text is the tap's line saved plain (its doubled | undone); every read escapes it again.
--   Lines(kind, officer, now) -> rows newest first: { at, kind = "guild"|"suite", title, by, text, about }
--                                kind "all"|"guild"|"suite", officer a name key or nil; demo rows while demo is on
--   Officers(now)             -> { { key, name } } everyone who acted in some line, sorted by name

local _, ns = ...
local Audit = {}
ns.Audit = Audit

local DAY = 86400
Audit.MAX = 500
Audit.KEEP = 180 * DAY
Audit.GUILD_TITLE = "Guild log"

local function key(name) return ns.Comm.Wire.Key(name) end
local function demoOn() return ns.Demo ~= nil and ns.Demo.On() end

-- This session's guild name, nil until the roster names it (the saved guild table before that may be another's).
local function guildName()
  local _, _, g, known = ns.Comm.Roster()
  local name = known and type(g) == "table" and g.name or nil
  if type(name) == "string" and name ~= "" then return name end
end

local function saved(name, create)
  local db = create and ns.DB() or (ns.SavedDB and ns.SavedDB())
  if type(db) ~= "table" then return nil end
  if type(db.audit) ~= "table" then
    if not create then return nil end
    db.audit = {}
  end
  local T = db.audit[name]
  if type(T) ~= "table" or type(T.list) ~= "table" then
    if not create then return nil end
    T = { list = {} }
    db.audit[name] = T
  end
  return T
end

-- Appends one line and applies the bounds: nothing older than KEEP, the newest MAX.
function Audit.Add(T, line, now)
  local list = T.list
  list[#list + 1] = line
  local from = 1
  while list[from] and (type(list[from].at) ~= "number" or now - list[from].at > Audit.KEEP) do from = from + 1 end
  from = math.max(from, #list - Audit.MAX + 1)
  if from > 1 then
    local kept = {}
    for i = from, #list do kept[#kept + 1] = list[i] end
    T.list = kept
  end
end

ns.Officer.OnRecord(function(ev)
  local name = guildName()
  if not name then return end
  Audit.Add(saved(name, true), { at = ev.at, title = ev.title, domain = ev.domain, key = ev.key, by = ev.by,
    text = (tostring(ev.line):gsub("||", "|")) }, ns.Compat.ServerTime())
end, "Audit log")

-- ---------- reads ----------

local function esc(s, cap) return ns.Escape(ns.PlainLine(s or "", cap or 60)) end

-- The roster's name for a key, else the key.
local function nameOf(k, members)
  for _, m in pairs(members) do
    if type(m) == "table" and key(m.name) == k then return m.name end
  end
  return k
end

local function guildRow(e, now)
  local v = ns.View.LogEntry(e, now)
  if not v or type(e.ts) ~= "number" then return nil end
  return { at = e.ts, kind = "guild", title = Audit.GUILD_TITLE, by = key(e.actor), text = v.text, about = true }
end

-- Demo: made-up suite lines, by the demo log's actors, and the demo guild's log. Nothing saved is read.
Audit.DEMO = {
  { ago = 2 * 3600, title = "Kill on Sight", text = "Marked a player" },
  { ago = 26 * 3600, title = "Bank", text = "Answered a request" },
  { ago = 3 * DAY, title = "Notice Board", text = "Posted a notice" },
  { ago = 5 * DAY, title = "Raids", text = "Changed a raid night" },
}

local function demoRows(now)
  local _, log = ns.Demo.Source()
  local rows, actors = {}, {}
  for _, e in ipairs(type(log) == "table" and type(log.entries) == "table" and log.entries or {}) do
    local r = guildRow(e, now)
    if r then rows[#rows + 1] = r end
    if type(e.actor) == "string" and e.actor ~= "" then actors[#actors + 1] = e.actor end
  end
  for i, d in ipairs(Audit.DEMO) do
    local by = #actors > 0 and actors[(i - 1) % #actors + 1] or nil
    rows[#rows + 1] = { at = now - d.ago, kind = "suite", title = d.title, by = key(by), text = d.text }
  end
  return rows
end

local function allRows(now)
  if demoOn() then return demoRows(now) end
  local name = guildName()
  if not name then return {} end
  local rows = {}
  local T = saved(name, false)
  for _, l in ipairs(T and T.list or {}) do
    if type(l) == "table" and type(l.at) == "number" then
      rows[#rows + 1] = { at = l.at, kind = "suite", title = esc(l.title), by = key(l.by), text = esc(l.text, ns.Officer.LINE_MAX) }
    end
  end
  local G = ns.History and ns.History.Guild(name)
  for _, e in ipairs(G and type(G.log) == "table" and G.log or {}) do
    local r = guildRow(e, now)
    if r then rows[#rows + 1] = r end
  end
  return rows
end

function Audit.Lines(kind, officer, now)
  now = now or ns.Compat.ServerTime()
  local out = {}
  for _, r in ipairs(allRows(now)) do
    if (kind == nil or kind == "all" or kind == r.kind) and (officer == nil or officer == r.by) then
      out[#out + 1] = r
    end
  end
  table.sort(out, function(a, b)
    if a.at ~= b.at then return a.at > b.at end
    return a.text < b.text
  end)
  return out
end

function Audit.Officers(now)
  local seen, out = {}, {}
  local g = demoOn() and select(1, ns.Demo.Source()) or select(3, ns.Comm.Roster())
  local members = type(g) == "table" and type(g.members) == "table" and g.members or {}
  for _, r in ipairs(allRows(now or ns.Compat.ServerTime())) do
    if r.by and not seen[r.by] then
      seen[r.by] = true
      out[#out + 1] = { key = r.by, name = esc(nameOf(r.by, members)) }
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end
