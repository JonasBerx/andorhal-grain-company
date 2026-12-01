-- Dni: the officer's do-not-invite list (issue #145). Local only: saved on this computer, never sent. No frames.
--   Add(name, guid, reason) -> id | nil, text, why    the officer check runs inside the call
--   Remove(id)              -> true | nil, text, why  writes gone[id], so Annals' copy never brings it back
--   Entries()               -> { { id, g, n, why, at, hit } } sorted by name, for the tab
--   Hits()                  -> { { id, guid, name, why } } | nil while the roster is unknown or partial
--   Needs()                 -> count | nil, line, open  (the shape of a module's officer.needs hook)
-- Saved: GuildSyncDB3.dni[<guild name>] = { list = { [id] = { g, n, why, at } }, gone = { [id] = time }, imported }.
-- Ids are the guid, or "n:" .. NameKey(name) for a typed name (Annals' shape, AnnalsStore.lua:484-520).
-- At the first roster read of a session the list imports Annals' list read-only (AnnalsDB is never written).

local _, ns = ...
local Dni = {}
ns.Dni = Dni

Dni.REASON_MAX = 100
Dni.WHY = { name = "a name is needed", reason = "a reason is needed", guild = "not in a guild",
  id = "that name is not on the list" }
Dni.LINE_ONE = "1 do-not-invite name is in the guild"
Dni.LINE_MANY = "%d do-not-invite names are in the guild"

-- Annals' NameKey: the part before "-", spaces folded, lower case; nil for no name.
function Dni.NameKey(name)
  if type(name) ~= "string" then return nil end
  local k = (name:match("^([^-]*)") or ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""):lower()
  if k == "" then return nil end
  return k
end

local function now() return ns.Compat.ServerTime() end

-- The roster table when it is this session's (known), else nil; and whether it is whole.
local function roster()
  local _, partial, g, known = ns.Comm.Roster()
  if not known or type(g) ~= "table" then return nil end
  return g, not partial
end

-- This guild's saved list, created on first use; nil until this session's roster names the guild (the saved guild
-- table before that may be another character's).
local function list()
  local g = roster()
  local name = type(g) == "table" and g.name or nil
  if type(name) ~= "string" or name == "" then return nil end
  local db = ns.DB()
  if type(db.dni) ~= "table" then db.dni = {} end
  local T = db.dni[name]
  if type(T) ~= "table" then T = {} db.dni[name] = T end
  if type(T.list) ~= "table" then T.list = {} end
  if type(T.gone) ~= "table" then T.gone = {} end
  return T
end

-- NameKey -> guid over the roster's members; false when two share the key, so an ambiguous name matches nobody.
local function byKey(g)
  local out = {}
  for guid, m in pairs(type(g.members) == "table" and g.members or {}) do
    local k = type(m) == "table" and Dni.NameKey(m.name)
    if k then out[k] = out[k] == nil and guid or false end
  end
  return out
end

-- Typed entries learn their guid when exactly one member has their name key (a whole roster only). An entry for a
-- guid that already has its own entry merges into that one.
local function bind(T, g)
  local keys = byKey(g)
  for id, e in pairs(T.list) do
    if not e.g then
      local guid = keys[Dni.NameKey(e.n) or ""]
      if guid then
        if T.list[guid] then T.list[id] = nil else e.g = guid end
      end
    end
  end
end

-- The id of a typed entry: "n:" and the name key.
local function typedId(key) return "n:" .. key end

-- Writes one entry; a guid entry replaces the typed entry for the same name that is unbound or bound to that guid.
local function put(T, id, guid, name, reason, at)
  local k = typedId(Dni.NameKey(name))
  local typed = T.list[k]
  if guid and typed and (typed.g == nil or typed.g == guid) then T.list[k] = nil end
  T.list[id] = { g = guid, n = name, why = reason:sub(1, Dni.REASON_MAX), at = at }
end

function Dni.Add(name, guid, reason)
  local yes, why, text = ns.Officer.Check()
  if not yes then return nil, text, why end
  name = type(name) == "string" and name:match("^%s*(.-)%s*$") or nil
  local k = Dni.NameKey(name)
  if not k then return nil, Dni.WHY.name, "name" end
  if type(reason) ~= "string" or not reason:find("%S") then return nil, Dni.WHY.reason, "reason" end
  local T = list()
  if not T then return nil, Dni.WHY.guild, "guild" end
  if type(guid) ~= "string" or guid == "" then guid = nil end
  local id = guid or typedId(k)
  put(T, id, guid, name, reason, now())
  local g, whole = roster()
  if g and whole then bind(T, g) end
  return id
end

function Dni.Remove(id)
  local yes, why, text = ns.Officer.Check()
  if not yes then return nil, text, why end
  local T = list()
  if not T then return nil, Dni.WHY.guild, "guild" end
  if type(id) ~= "string" or not T.list[id] then return nil, Dni.WHY.id, "id" end
  T.list[id] = nil
  T.gone[id] = now()
  return true
end

-- ---------- hits and needs ----------

function Dni.Hits()
  local g, whole = roster()
  if not (g and whole) then return nil end
  local T = list()
  local hits = {}
  if not T then return hits end
  local members = type(g.members) == "table" and g.members or {}
  local keys = byKey(g)
  for id, e in pairs(T.list) do
    local guid = e.g
    if not guid then
      guid = keys[Dni.NameKey(e.n) or ""]
      if guid and T.list[guid] then guid = nil end
    end
    local m = guid and members[guid]
    if type(m) == "table" then hits[#hits + 1] = { id = id, guid = guid, name = m.name, why = e.why } end
  end
  table.sort(hits, function(a, b) return a.id < b.id end)
  return hits
end

local function open() if ns.DniView then ns.DniView.Open() end end

function Dni.Needs()
  local hits = Dni.Hits()
  if not hits then return nil, nil, open end
  local n = #hits
  return n, n == 1 and Dni.LINE_ONE or string.format(Dni.LINE_MANY, n), open
end

function Dni.Entries()
  local T = list()
  local out = {}
  if not T then return out end
  local hit = {}
  for _, h in ipairs(Dni.Hits() or {}) do hit[h.id] = true end
  for id, e in pairs(T.list) do
    out[#out + 1] = { id = id, g = e.g, n = e.n, why = e.why, at = e.at, hit = hit[id] == true }
  end
  table.sort(out, function(a, b)
    local x, y = Dni.NameKey(a.n) or "", Dni.NameKey(b.n) or ""
    if x ~= y then return x < y end
    return a.id < b.id
  end)
  return out
end

-- ---------- the import from Annals (read only) ----------

-- Takes Annals' entries for this guild: all on the first import, later only those at or after `imported`. An id (or
-- the guid it is bound to) in gone is never taken, a bound typed entry whose guid has its own entry is not taken, and
-- a hub entry newer than Annals' is kept. Bad shapes are skipped. `imported` is stamped only when Annals had a table
-- for this guild, so a session without Annals never hides older entries from the next import.
local function import(T, guildName)
  local A = ns.Compat.AnnalsDB()
  local G = type(A) == "table" and type(A.guilds) == "table" and A.guilds[guildName] or nil
  if type(G) ~= "table" then return end
  local src = type(G.dni) == "table" and G.dni or nil
  local since = type(T.imported) == "number" and T.imported or nil
  for id, e in pairs(src or {}) do
    local k = type(e) == "table" and Dni.NameKey(e.n)
    if k and (e.g == nil or type(e.g) == "string") and (id == e.g or id == typedId(k))
        and type(e.why) == "string" and e.why:find("%S") and type(e.at) == "number"
        and not T.gone[id] and not (e.g and T.gone[e.g]) and not (e.g and id ~= e.g and T.list[e.g])
        and (not since or e.at >= since) then
      local mine = T.list[id]
      if not (type(mine) == "table" and type(mine.at) == "number" and mine.at > e.at) then
        put(T, id, e.g, e.n, e.why, e.at)
      end
    end
  end
  T.imported = now()
end

local imported = {} -- guild name -> true once imported this session

ns.On("rosterRead", function(partial)
  local g = roster()
  local T = g and list()
  if not T then return end
  if not imported[g.name] then
    imported[g.name] = true
    import(T, g.name)
  end
  if not partial then bind(T, g) end
end, "Do not invite")
