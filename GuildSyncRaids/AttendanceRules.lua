local _, ns = ...
if not ns.M then return end

-- Pure attendance rules (#181): attendance per raid night and per raider over the pulls this character saved
-- (PULLS-FORMAT.md), and its plain-text export. No client calls; only string, table, math. Nothing is saved or sent.
-- Calendar events expire soon after their raid, so a night is a date, not an event: a pull before 06:00 counts for the
-- night before. A party's pull (groupSize 5 or less) is no raid's; a pull with no names (no snapAge) counts as a pull
-- of its night and is left out of attendance.

local A = { SHIFT = 6 * 3600 }
ns.AttendanceRules = A
local PullRules = ns.PullRules

local function plural(n, one, many) return n .. " " .. (n == 1 and one or many) end

-- pulls: the saved list; key(name) a name's key (nil: skipped); when(fmt, t) a date (ns.When or os.date); personOf
-- (optional, Comm.Person) joins a raider's characters under the main (one count a pull, the main's name shown).
-- -> { nights = { { label, pulls, named, kills, first, last, people = { { name, k } } } } newest first,
--      raiders = { { name, nights, pulls } }, n = nights with names, m = pulls with names, hidden = pulls without }
function A.Build(pulls, key, when, personOf)
  local R = { nights = {}, raiders = {}, n = 0, m = 0, hidden = 0 }
  -- in at order; the saved order breaks a tie (table.sort is not stable)
  local list, pos = {}, {}
  for i, p in ipairs(type(pulls) == "table" and pulls or {}) do
    if PullRules.RaidPull(p) then list[#list + 1], pos[p] = p, i end
  end
  table.sort(list, function(a, b) if a.at ~= b.at then return a.at < b.at end return pos[a] < pos[b] end)
  local person = {}
  local function who(name)
    local k = key(name)
    if not k then return nil end
    if person[k] == nil then
      local P = personOf and personOf(name)
      local main = type(P) == "table" and type(P.main) == "string" and P.main ~= "" and P.main
      local shown = name
      if main and type(P.chars) == "table" then
        for _, ch in ipairs(P.chars) do
          if type(ch) == "table" and ch.key == main and type(ch.name) == "string" then shown = ch.name end
        end
      end
      person[k] = { id = main or k, name = shown }
    end
    return person[k]
  end
  local byDay, raiders, order = {}, {}, {}
  for _, p in ipairs(list) do
    local day = when("%Y-%m-%d", p.at - A.SHIFT)
    local night = byDay[day]
    if not night then
      night = { label = when("%a %d %b", p.at - A.SHIFT), pulls = 0, named = 0, kills = 0, first = p.name,
        people = {}, seen = {} }
      byDay[day] = night
      R.nights[#R.nights + 1] = night
    end
    night.pulls, night.first, night.last = night.pulls + 1, night.first or p.name, p.name or night.last
    if p.success == true then night.kills = night.kills + 1 end
    if p.snapAge == nil then
      R.hidden = R.hidden + 1
    else
      night.named, R.m = night.named + 1, R.m + 1
      local here = {}
      for _, x in ipairs(p.people) do
        local w = type(x) == "table" and type(x.name) == "string" and who(x.name)
        if w and not here[w.id] then
          here[w.id] = true
          local s = night.seen[w.id]
          if not s then
            s = { name = w.name, k = 0, id = w.id }
            night.seen[w.id] = s
            night.people[#night.people + 1] = s
          end
          s.k = s.k + 1
          local r = raiders[w.id]
          if not r then
            r = { name = w.name, nights = 0, pulls = 0, id = w.id }
            raiders[w.id] = r
            order[#order + 1] = r
          end
          r.pulls = r.pulls + 1
          if s.k == 1 then r.nights = r.nights + 1 end
        end
      end
    end
  end
  for _, night in ipairs(R.nights) do
    if night.named > 0 then R.n = R.n + 1 end
    table.sort(night.people, function(a, b) if a.k ~= b.k then return a.k > b.k end return a.id < b.id end)
    for i, s in ipairs(night.people) do night.people[i] = { name = s.name, k = s.k } end
    night.seen = nil
  end
  -- newest night first
  for i = 1, math.floor(#R.nights / 2) do
    local j = #R.nights - i + 1
    R.nights[i], R.nights[j] = R.nights[j], R.nights[i]
  end
  table.sort(order, function(a, b)
    if a.nights ~= b.nights then return a.nights > b.nights end
    if a.pulls ~= b.pulls then return a.pulls > b.pulls end
    return a.id < b.id
  end)
  for i, r in ipairs(order) do R.raiders[i] = { name = r.name, nights = r.nights, pulls = r.pulls } end
  return R
end

-- The lines both the card and the export show, unescaped: { head, raiders = { line }, nights = { line }, foot }.
-- A night's line: "<date>, <first boss>[ to <last boss>], <n> pulls, <k> kills[: Name k/named, ...]".
function A.Lines(R)
  local L = { raiders = {}, nights = {} }
  if #R.nights == 0 then
    L.head = "No boss pulls recorded on this character yet. A pull is recorded when your group pulls a boss."
    return L
  end
  L.head = "Attendance from boss pulls recorded on this character: " .. plural(R.n, "night", "nights") .. ", "
    .. plural(R.m, "pull", "pulls") .. " with names."
  for _, r in ipairs(R.raiders) do
    L.raiders[#L.raiders + 1] = r.name .. ": " .. r.nights .. " of " .. plural(R.n, "night", "nights") .. ", "
      .. r.pulls .. " of " .. plural(R.m, "pull", "pulls")
  end
  for _, night in ipairs(R.nights) do
    local bosses = night.first or "Unknown boss"
    if night.last and night.last ~= night.first then bosses = bosses .. " to " .. night.last end
    local line = night.label .. ", " .. bosses .. ", " .. plural(night.pulls, "pull", "pulls") .. ", "
      .. plural(night.kills, "kill", "kills")
    local names = {}
    for _, s in ipairs(night.people) do names[#names + 1] = s.name .. " " .. s.k .. "/" .. night.named end
    line = line .. ": " .. (#names > 0 and table.concat(names, ", ") or "no names")
    L.nights[#L.nights + 1] = line
  end
  if R.hidden > 0 then
    L.foot = plural(R.hidden, "pull", "pulls") .. " without names " .. (R.hidden == 1 and "is" or "are") .. " left out."
  end
  return L
end

-- The plain text to copy: A.Lines with no pipe (an escape in the game's text) and no control character from a saved
-- name or boss.
function A.Export(R)
  local function clean(s) return (string.gsub(s, "[%c|]", "")) end
  local L = A.Lines(R)
  local out = { clean(L.head) }
  if #L.raiders > 0 then
    out[#out + 1] = "Raiders (nights, pulls):"
    for _, s in ipairs(L.raiders) do out[#out + 1] = clean(s) end
  end
  if #L.nights > 0 then
    out[#out + 1] = "Nights:"
    for _, s in ipairs(L.nights) do out[#out + 1] = clean(s) end
  end
  if L.foot then out[#out + 1] = L.foot end
  return table.concat(out, "\n")
end
