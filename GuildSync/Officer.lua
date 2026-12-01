-- Officer: the hub's officer plumbing (API 12, issue #142). No frames, no sends, no saved data.
--   Check()                    -> true | nil, why, text: is this character an officer, and why not
--   OnRecord(fn, title)        a listener for every accepted officer record; Tapped() (CommSync) fires it
--   LastHeard(domain)          -> { rev, heardThisSession }
--   Needs(), Roles()           the modules' officer hooks (Api.lua's `officer` field), each call caught
--   AddTab(tab), Tabs()        the Officers page tabs, hub-internal

local _, ns = ...
local Officer = {}
ns.Officer = Officer

Officer.WHY = {
  roster = "The guild roster has not been read yet.",
  partial = "The guild roster was only partly read.",
  officer = "Only officers can do this.",
}
Officer.DEFAULT_LINE = "a record changed by an officer"
Officer.LINE_MAX = 80

-- Fails closed: the roster must be known and whole before the rank is read.
function Officer.Check()
  local _, partial, _, known = ns.Comm.Roster()
  if not known then return nil, "roster", Officer.WHY.roster end
  if partial then return nil, "partial", Officer.WHY.partial end
  local key = ns.Comm.MyKey()
  if not (key and ns.Comm.IsOfficer(key)) then return nil, "officer", Officer.WHY.officer end
  return true
end

-- ---------- the officer-record tap ----------

local listeners = {} -- { { fn, title } }
local heard = {}     -- domain -> true once an officer record arrived from another client this session

function Officer.OnRecord(fn, title)
  listeners[#listeners + 1] = { fn = fn, title = tostring(title or "?") }
end

-- The store's describe(key, msg) line, else the default; control bytes gone, cut, every | doubled.
local function lineOf(describe, key, msg)
  local line
  if type(describe) == "function" then
    local ok, r = pcall(describe, key, msg)
    r = ok and ns.Compat.Plain(r) or nil
    if type(r) == "string" and r ~= "" then line = r end
  end
  return ns.Escape(ns.PlainLine(line or Officer.DEFAULT_LINE, Officer.LINE_MAX))
end

-- CommSync calls this once for each officer record it accepts: received (from another client) or minted here.
function Officer.Tapped(title, domain, key, by, at, describe, msg, received)
  if received then heard[domain] = true end
  local line = lineOf(describe, key, msg)
  for _, l in ipairs(listeners) do
    local ok, err = pcall(l.fn, { at = at, title = title, domain = domain, key = key, by = by, line = line })
    if not ok then ns.RecordError(l.title, err) end
  end
end

function Officer.LastHeard(domain)
  return { rev = ns.Comm.Sync.NewestRev(domain), heardThisSession = heard[domain] == true }
end

-- ---------- the module hooks ----------

local function whole(n) return type(n) == "number" and n == n and n >= 0 and n < math.huge and n == math.floor(n) end
local function shown(s) return type(s) == "string" and ns.Escape(ns.PlainLine(s, Officer.LINE_MAX)) or nil end

function Officer.Needs()
  local rows = {}
  for _, m in ipairs(ns.modules) do
    local hook = m.officer and m.officer.needs
    if hook then
      local ok, count, line, open = pcall(hook)
      if not ok then ns.RecordError(m.name, count) count, line, open = nil, nil, nil end
      rows[#rows + 1] = { id = m.id, title = m.name, count = whole(count) and count or nil, line = shown(line),
                          open = type(open) == "function" and open or nil }
    end
  end
  return rows
end

local function copyRoles(list)
  if type(list) ~= "table" then return nil end
  local out = {}
  for _, r in ipairs(list) do
    if type(r) ~= "table" then return nil end
    out[#out + 1] = { label = shown(r.label), yes = r.yes == true, why = shown(r.why) }
  end
  return out
end

function Officer.Roles()
  local rows = {}
  for _, m in ipairs(ns.modules) do
    local hook = m.officer and m.officer.roles
    if hook then
      local ok, list = pcall(hook)
      if not ok then ns.RecordError(m.name, list) list = nil end
      rows[#rows + 1] = { id = m.id, title = m.name, roles = copyRoles(list) }
    end
  end
  return rows
end

-- ---------- the Officers page tabs ----------

local tabs = {}

function Officer.AddTab(tab)
  if type(tab) ~= "table" then return nil, "the tab is not a table" end
  if type(tab.key) ~= "string" or tab.key == "" then return nil, "the tab has no key" end
  for _, t in ipairs(tabs) do if t.key == tab.key then return nil, "the key " .. tab.key .. " is taken" end end
  if type(tab.label) ~= "string" or tab.label == "" then return nil, "the tab has no label" end
  if type(tab.build) ~= "function" then return nil, "build is not a function" end
  if type(tab.refresh) ~= "function" then return nil, "refresh is not a function" end
  tabs[#tabs + 1] = { key = tab.key, label = tab.label, build = tab.build, refresh = tab.refresh }
  return true
end

function Officer.Tabs()
  local out = {}
  for i, t in ipairs(tabs) do out[i] = { key = t.key, label = t.label, build = t.build, refresh = t.refresh } end
  return out
end
