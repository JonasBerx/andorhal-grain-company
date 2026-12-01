-- GuildSync Health (issue #147): the pure rows of the Officers page's Health tab, no frames and no client calls.
-- Annals' Health tab moved into the hub: the roster's last-online bands (Annals' numbers, AnnalsRules.lua BANDS), each
-- member's addon version as Guildmates reads it, and New this week, Anniversaries and Former from History (#144).
--   Health.Band(days, online) -> key, label
--   Health.Rows(d) -> rows, counts, total   d = { guild (the roster table), history (a History guild table or nil),
--                                           now, versions (key -> { version, old } or nil), key (name -> version key) }
--     rows: { kind = "header", text, section } | { kind = "member", section, guid, name, class, rank, rankOrder,
--           online, days, version, old, officerNote, detail } | { kind = "former", section, guid, name, class, detail }
--           | { kind = "note", section, text }. Sections: "band:<key>" per band, then "new", "anniv", "former".
--     counts: { { key, label, n }, ... } per band in order; total the roster count.
--   Health.DemoHistory(guild, log, now) -> a History guild table made from DemoGuild's guild and log, so demo fills
--     every section. Pure: it reads only its arguments.
local _, ns = ...
local Health = {}
ns.Health = Health

local DAY = 86400
local floor = math.floor

Health.BANDS = {
  { key = "active", label = "Active", maxDays = 3 },
  { key = "cooling", label = "Cooling", maxDays = 7 },
  { key = "fading", label = "Fading", maxDays = 14 },
  { key = "atrisk", label = "At risk", maxDays = 30 },
  { key = "gone", label = "Gone" },
  { key = "unknown", label = "No data" },
}

Health.T = { new = "New this week", anniv = "Anniversaries", former = "Former", none = "None.",
  noneHeard = "none heard", old = " (old)",
  how = { left = "left", removed = "removed", unknown = "gone, no log entry" } }

local function escape(v) return (string.gsub(tostring(v), "|", "||")) end
local function str(v) if type(v) == "string" and v ~= "" then return v end end

-- Online is Active; no last-online data is No data (AnnalsRules.Band).
function Health.Band(days, online)
  local B = Health.BANDS
  if online then return B[1].key, B[1].label end
  if type(days) ~= "number" then return B[#B].key, B[#B].label end
  for i = 1, #B - 1 do
    if B[i].maxDays == nil or days <= B[i].maxDays then return B[i].key, B[i].label end
  end
end

local function ago(t, now)
  local d = floor((now - t) / DAY)
  if d <= 0 then return "today" end
  if d == 1 then return "yesterday" end
  return d .. " days ago"
end

local function plural(n, word) return n .. " " .. word .. (n == 1 and "" or "s") end

local function memberRow(guid, m, d, section)
  local v = d.versions and d.key and d.versions[d.key(m.name)]
  local version = Health.T.noneHeard
  if type(v) == "table" and v.version then version = v.version .. (v.old and Health.T.old or "") end
  return { kind = "member", section = section, guid = guid, name = escape(m.name or "?"), class = str(m.class),
    rank = escape(str(m.rank) or "?"), rankOrder = m.rankIndex, online = m.online == true, days = m.lastOnlineDays,
    version = version, old = type(v) == "table" and v.old == true or false,
    officerNote = d.guild.canSeeOfficerNotes == true and str(m.officerNote) and escape(m.officerNote) or nil }
end

local function byName(a, b)
  local x, y = a.name:lower(), b.name:lower()
  if x ~= y then return x < y end
  return a.guid < b.guid
end

local function header(rows, text, section) rows[#rows + 1] = { kind = "header", text = text, section = section } end
local function none(rows, section) rows[#rows + 1] = { kind = "note", section = section, text = Health.T.none } end

-- New this week and Anniversaries: History's list, each a member row with its line, when still in the roster.
local function eventSection(rows, d, section, title, list, line)
  header(rows, title, section)
  local n = 0
  for _, e in ipairs(list) do
    local m = d.guild.members[e.guid]
    if type(m) == "table" then
      local r = memberRow(e.guid, m, d, section)
      r.detail = line(e)
      rows[#rows + 1] = r
      n = n + 1
    end
  end
  if n == 0 then none(rows, section) end
end

function Health.Rows(d)
  local guild = type(d.guild) == "table" and d.guild or {}
  d.guild = guild
  local members = type(guild.members) == "table" and guild.members or {}
  local now = d.now
  local byBand, counts, total = {}, {}, 0
  for guid, m in pairs(members) do
    if type(m) == "table" then
      local key = Health.Band(m.lastOnlineDays, m.online)
      byBand[key] = byBand[key] or {}
      table.insert(byBand[key], memberRow(tostring(guid), m, d, "band:" .. key))
      total = total + 1
    end
  end
  local rows = {}
  for _, b in ipairs(Health.BANDS) do
    local list = byBand[b.key] or {}
    table.sort(list, byName)
    counts[#counts + 1] = { key = b.key, label = b.label, n = #list }
    header(rows, b.label .. " (" .. #list .. ")", "band:" .. b.key)
    for _, r in ipairs(list) do rows[#rows + 1] = r end
  end
  local H, G = ns.History, d.history
  local has = type(G) == "table" and H ~= nil
  eventSection(rows, d, "new", Health.T.new, has and H.NewThisWeek(G, now) or {}, function(e)
    return "joined " .. ago(e.j, now) .. (e.approx and " (first seen)" or "")
  end)
  eventSection(rows, d, "anniv", Health.T.anniv, has and H.Anniversaries(G, now) or {}, function(e)
    local what = e.years and plural(e.years, "year") or plural(e.months, "month")
    local days = floor(e.due / DAY) - floor(now / DAY)
    return what .. (days <= 0 and " today" or (" in " .. plural(days, "day")))
  end)
  header(rows, Health.T.former, "former")
  local former = has and H.Former(G) or {}
  for _, f in ipairs(former) do
    local how = Health.T.how[f.gh or "unknown"] or Health.T.how.unknown
    if str(f.gb) then how = how .. " by " .. escape(f.gb) end
    if type(f.ga) == "number" then how = how .. ", " .. ago(f.ga, now) end
    rows[#rows + 1] = { kind = "former", section = "former", guid = f.guid, name = escape(f.n or "?"),
      class = str(f.c), detail = how }
  end
  if #former == 0 then none(rows, "former") end
  return rows, counts, total
end

-- The demo guild's history: every member first seen long ago, the demo log's joins (New this week), two members a
-- year and two years in on a day this week (Anniversaries), and the log's quits and removals as former members.
function Health.DemoHistory(guild, log, now)
  local H = ns.History
  local G = H.New()
  local members = type(guild) == "table" and type(guild.members) == "table" and guild.members or {}
  H.ApplyRead(G, members, false, now - 800 * DAY)
  local entries = type(log) == "table" and type(log.entries) == "table" and log.entries or {}
  H.MergeLog(G, entries, now)
  local guids = {}
  for guid in pairs(G.members) do guids[#guids + 1] = guid end
  table.sort(guids)
  local years = 0
  for _, guid in ipairs(guids) do
    local rec = G.members[guid]
    if rec.j == nil and years < 2 then
      years = years + 1
      rec.j, rec.js = now - years * 365 * DAY + 2 * DAY, "log"
    end
  end
  for i, e in ipairs(entries) do
    if (e.type == "quit" or e.type == "remove") and str(e.target) then
      G.former["Demo-F" .. i] = { n = e.target, ga = math.min(e.ts, now), gh = e.type == "quit" and "left" or "removed",
        gb = e.type == "remove" and str(e.actor) or nil }
    end
  end
  return G
end
