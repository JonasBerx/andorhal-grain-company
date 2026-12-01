local _, ns = ...
if not ns.M then return end

-- Pure rules over the held raids_n records (ticket 61, N1 to N6): raid matching, the joined view with the deleted
-- rules, your jobs, the You line, the demo set, the edit rules (N3: an edit becomes a list of writes, or a refusal
-- text), tonight's holders (N4: the overlay, what a call sends, the copy state), the raid chat and whisper lines
-- (N5: what To raid chat and Whisper send) and the roster marks (N6: reserve, not in the roster, the stand-in).
-- Exports ns.NotesRules: Words, Tokens, MatchRaid, View, ForEvent, Holders, YourJobs, CallHolders, ChatLines,
-- WhisperLine, BossHolders, RosterMarks, CopyState, YouLine, Url, Demo, Num, Counter, NewId, ChangedText, OrphanText,
-- Edit, NameKey, FollowBoss. Built on ns.NotesCodec. No client calls; only string, table, math.
-- Nothing here writes to a table it was given.

local R = {}
ns.NotesRules = R

local NC = ns.NotesCodec

local function lower(s) return type(s) == "string" and string.lower(s) or "" end

-- A boss or encounter name as a match key: tostring(s or "") lower-cased, leading and trailing space trimmed.
function R.NameKey(s) return tostring(s or ""):lower():match("^%s*(.-)%s*$") end

-- The boss the job card follows to after an encounter (N7): on a wipe the boss of that name, on a kill the boss after
-- it in raid.bosses (nil after the last). Nil for no raid, a non-string or empty name, or no match. No job check.
function R.FollowBoss(raid, name, kill)
  if type(raid) ~= "table" or type(raid.bosses) ~= "table" or type(name) ~= "string" then return nil end
  local key = R.NameKey(name)
  if key == "" then return nil end
  for i, b in ipairs(raid.bosses) do
    if type(b) == "table" and R.NameKey(b.name) == key then
      if kill then
        local nxt = raid.bosses[i + 1]
        return type(nxt) == "table" and nxt or nil
      end
      return b
    end
  end
end

-- The bot's rule (tactics-match.js:6): lowercased runs of [a-z'] longer than 2 bytes.
function R.Words(s)
  local out = {}
  for w in string.gmatch(lower(s), "[a-z']+") do if #w > 2 then out[#out + 1] = w end end
  return out
end

-- Lowercased runs of ASCII letters, digits and apostrophe, any length (the officer's match words).
function R.Tokens(s)
  local out = {}
  for w in string.gmatch(lower(s), "[%w']+") do out[#out + 1] = w end
  return out
end

local function set(list)
  local s = {}
  for _, w in ipairs(list) do s[w] = true end
  return s
end

-- Id order: digit strings by length, then by value.
local function before(a, b)
  if #a ~= #b then return #a < #b end
  return a < b
end

function R.MatchRaid(raids, title)
  if type(raids) ~= "table" then return nil end
  local W, T = set(R.Words(title)), set(R.Tokens(title))
  local list = {}
  for _, r in ipairs(raids) do if type(r) == "table" and type(r.id) == "string" then list[#list + 1] = r end end
  table.sort(list, function(a, b) return before(a.id, b.id) end)
  for _, r in ipairs(list) do
    for _, w in ipairs(R.Words(r.name)) do if W[w] then return r end end
    for _, w in ipairs(R.Tokens(r.words)) do if T[w] then return r end end
  end
  return nil
end

-- The view. An X replaces the record on its own key, so the deleted rules follow from what is live: a boss needs a
-- live b part 1 and a live r for its raid; jobs need a live j part 1; a part 2 counts only with its part 1's gen.
-- So while an X is held, a related key at or below its gen never shows. A newer record on the X's key replaces the X,
-- and then every related key shows again whatever its gen: the view does not compare gens across keys (a writer never
-- reuses an id; NOTES-FORMAT.md). A note's text loses its invalid UTF-8 here, after the join or alone as incomplete.
function R.View(records, t)
  local d = {}
  for key, r in pairs(type(records) == "table" and records or {}) do
    if type(r) == "table" then d[key] = NC.Decode(key, r.body) end
  end
  local function live(key, kind, part)
    local x = d[key]
    if x and x.kind == kind and x.part == part then return x end
  end
  local function second(p1, key)
    local p2 = p1.n == 2 and live(key, p1.kind, 2)
    -- The pair tag (N3): when both parts carry one, they must match; a part without a tag joins by gen alone.
    if p2 and p2.gen == p1.gen and (p1.tag == nil or p2.tag == nil or p1.tag == p2.tag) then return p2 end
  end

  local function jobsOf(id)
    local p1 = live("j" .. id, "j", 1)
    if not p1 then return {} end
    local jobs, byNo, loose = {}, {}, { p1.loose }
    for _, j in ipairs(p1.jobs) do jobs[#jobs + 1] = j; byNo[j.no] = j end
    local p2 = second(p1, "j" .. id .. "b")
    if p2 and #jobs + #p2.jobs <= NC.LIMITS.JOBS then
      local clash = false
      for _, j in ipairs(p2.jobs) do if byNo[j.no] then clash = true end end
      if not clash then
        for _, j in ipairs(p2.jobs) do jobs[#jobs + 1] = j; byNo[j.no] = j end
        loose[2] = p2.loose
      end
    end
    -- h rows that landed in the other part than their job; the first list for a team wins.
    for _, l in ipairs(loose) do
      for no, teams in pairs(l) do
        local j = byNo[no]
        if j then for team, names in pairs(teams) do if j.holders[team] == nil then j.holders[team] = names end end end
      end
    end
    return jobs
  end

  local byId, order, found = {}, {}, {}
  for key, x in pairs(d) do
    if x.kind == "r" then
      byId[x.id] = { id = x.id, name = x.name, words = x.words, sketches = x.sketches, rev = records[key].rev,
        bosses = {} }
      order[x.id], found[x.id] = x.bosses, {}
    end
  end
  for key, x in pairs(d) do
    if x.kind == "b" and x.part == 1 and byId[x.raid] then
      local boss = { id = x.id, name = x.name, text = x.text, rev = records[key].rev, by = records[key].by,
        jobs = jobsOf(x.id) }
      if x.n == 2 then
        local p2 = second(x, key .. "b")
        if p2 and x.escLen + p2.escLen <= NC.LIMITS.NOTE then boss.text = x.text .. p2.text
        else boss.incomplete = true end
      end
      boss.text = NC.Utf8(boss.text)
      found[x.raid][x.id] = boss
    end
  end

  local raids = {}
  for id, raid in pairs(byId) do
    local held, rest = found[id], {}
    for _, bid in ipairs(order[id]) do
      if held[bid] then raid.bosses[#raid.bosses + 1] = held[bid]; held[bid] = nil end
    end
    for bid in pairs(held) do rest[#rest + 1] = bid end
    table.sort(rest, before)
    for _, bid in ipairs(rest) do raid.bosses[#raid.bosses + 1] = held[bid] end
    raids[#raids + 1] = raid
  end
  table.sort(raids, function(a, b) return before(a.id, b.id) end)
  return { raids = raids }
end

-- The event's notes raid: MatchRaid over the raids with at least one boss.
function R.ForEvent(nv, ev)
  if type(nv) ~= "table" or type(nv.raids) ~= "table" or type(ev) ~= "table" then return nil end
  local list = {}
  for _, r in ipairs(nv.raids) do if #r.bosses > 0 then list[#list + 1] = r end end
  return R.MatchRaid(list, ev.title)
end

-- A job's holders for one team; no team reads the "" list. With over (tonight's { [no] = { names } } for the boss)
-- holding a list at job.no, that list and true.
function R.Holders(job, team, over)
  if type(job) ~= "table" then return {} end
  if type(over) == "table" and type(over[job.no]) == "table" then return over[job.no], true end
  if type(job.holders) ~= "table" then return {} end
  local list = job.holders[team == nil and "" or team]
  return type(list) == "table" and list or {}
end

-- Every job on the raid held by one of myKeys (keyFn(name) is the key), for the raid's team; tonight
-- ({ [bossId] = { [no] = { names } } } or nil) overrides the record per job.
function R.YourJobs(raid, team, myKeys, keyFn, tonight)
  local out = {}
  if type(raid) ~= "table" or type(raid.bosses) ~= "table" or type(myKeys) ~= "table" or type(keyFn) ~= "function" then
    return out
  end
  for _, boss in ipairs(raid.bosses) do
    for _, job in ipairs(boss.jobs or {}) do
      for _, name in ipairs(R.Holders(job, team, tonight and tonight[boss.id])) do
        local k = keyFn(name)
        if k ~= nil and myKeys[k] then out[#out + 1] = { boss = boss, job = job }; break end
      end
    end
  end
  return out
end

local function sameList(a, b)
  if #a ~= #b then return false end
  for i = 1, #a do if a[i] ~= b[i] then return false end end
  return true
end

-- What a call sends for one boss: nightHolders[no] for each job on the boss whose night list (1 to 5 names) differs
-- from the record's list for team, raw strings in order.
function R.CallHolders(boss, team, nightHolders)
  local out = {}
  if type(boss) ~= "table" or type(boss.jobs) ~= "table" or type(nightHolders) ~= "table" then return out end
  for _, job in ipairs(boss.jobs) do
    local list = type(job) == "table" and nightHolders[job.no] or nil
    if type(list) == "table" and #list >= 1 and #list <= 5 and not sameList(list, R.Holders(job, team)) then
      out[job.no] = list
    end
  end
  return out
end

-- ---------- N5: the raid chat lines and the whisper line (plain text; the view adds /raid or /w <name>) ----------

-- s without | and control characters (line breaks included).
local function plain(s) return (string.gsub(tostring(s or ""), "[|%c]", "")) end

-- The longest prefix of s at most n bytes that does not end inside a UTF-8 character (Chat.lua's cutAt, copied).
local function cutAt(s, n)
  local cut = n
  while cut > 0 do
    local b = s:byte(cut + 1)
    if not b or b < 0x80 or b > 0xBF then break end
    cut = cut - 1
  end
  if cut == 0 then cut = n end -- no boundary in reach: cut at n, the loop ends
  return s:sub(1, cut), s:sub(cut + 1)
end

local function sized(boss, max)
  return type(boss) == "table" and type(boss.jobs) == "table" and type(max) == "number" and max >= 1 and max % 1 == 0
end

-- "<boss>: ", cut to half of max at a character boundary when longer (a guard only).
local function headOf(boss, max)
  local head = plain(boss.name) .. ": "
  local half = math.floor(max / 2)
  if #head > half then head = (cutAt(head, half)) end
  return head
end

-- The boss's held jobs as lines of at most max bytes, each headed "<boss>: ": "<job>: <a>, <b>" joined by "; ", a job
-- that fits on a fresh line never split, a longer one cut at character boundaries. Tonight (over) applies per job; a
-- job with no holder (after cleaning) is left out. {} on bad args or with no holder.
function R.ChatLines(boss, team, over, max)
  local lines = {}
  if not sized(boss, max) then return lines end
  local head = headOf(boss, max)
  local room = max - #head
  local cur
  local function flush()
    if cur then lines[#lines + 1] = head .. cur end
    cur = nil
  end
  for _, job in ipairs(boss.jobs) do
    local names = {}
    for _, n in ipairs(R.Holders(job, team, over)) do
      local p = plain(n)
      if p ~= "" then names[#names + 1] = p end
    end
    if #names > 0 then
      local seg = plain(job.name) .. ": " .. table.concat(names, ", ")
      if cur and #cur + 2 + #seg <= room then
        cur = cur .. "; " .. seg
      elseif #seg <= room then
        flush()
        cur = seg
      else
        flush()
        local piece = seg
        while #piece > room do
          local first
          first, piece = cutAt(piece, room)
          lines[#lines + 1] = head .. first
        end
        if piece ~= "" then cur = piece end
      end
    end
  end
  flush()
  return lines
end

-- "<boss>: <job>; <job>" for the jobs whose holders (tonight applied) hold key (keyFn(name)), cleaned, cut at a
-- character boundary to max bytes; nil with none or on bad args.
function R.WhisperLine(boss, team, over, key, keyFn, max)
  if not sized(boss, max) or key == nil or type(keyFn) ~= "function" then return nil end
  local names = {}
  for _, job in ipairs(boss.jobs) do
    for _, n in ipairs(R.Holders(job, team, over)) do
      local k = keyFn(n)
      if k ~= nil and k == key then
        local p = plain(job.name)
        if p ~= "" then names[#names + 1] = p end
        break
      end
    end
  end
  if #names == 0 then return nil end
  local text = headOf(boss, max) .. table.concat(names, "; ")
  if #text > max then text = (cutAt(text, max)) end
  return text
end

-- The raw names holding a job on the boss (tonight applied), once per key, in job then holder order.
function R.BossHolders(boss, team, over, keyFn)
  local out, seen = {}, {}
  if type(boss) ~= "table" or type(boss.jobs) ~= "table" or type(keyFn) ~= "function" then return out end
  for _, job in ipairs(boss.jobs) do
    for _, n in ipairs(R.Holders(job, team, over)) do
      local k = keyFn(n)
      if k ~= nil and not seen[k] then
        seen[k] = true
        out[#out + 1] = n
      end
    end
  end
  return out
end

-- ---------- N6: the roster marks and the stand-in ----------

-- { [job.no] = { { name = raw, mark = "reserve"|"out", stand = seatName|nil }, ... } } for the boss's holders
-- (tonight applied) who sit in no group of the linked lineup; {} without lineup.groups. fns = { key = fn(name),
-- class = fn(name) -> token|nil, token = fn(class) -> token|nil }. Seats are re-keyed with fns.key(seat.name) (seat.key
-- is not trusted); false seats and seats with a nil key are skipped; a holder with a nil key is never marked. A reserve
-- holder's class is its reserve record's, an out holder's fns.class. The stand-in is the first seated raider, in group
-- then seat order, of that class who holds no job on the boss; a seat with a nil fns.token(seat.class) is never
-- proposed; seat.off is ignored; a proposal made in this pass counts as a held job.
function R.RosterMarks(boss, team, over, lineup, fns)
  local out = {}
  if type(boss) ~= "table" or type(boss.jobs) ~= "table" or type(lineup) ~= "table" or type(lineup.groups) ~= "table"
    or type(fns) ~= "table" or type(fns.key) ~= "function" or type(fns.class) ~= "function"
    or type(fns.token) ~= "function" then
    return out
  end
  local function keyOf(s)
    if type(s) ~= "table" or type(s.name) ~= "string" then return nil end
    return fns.key(s.name)
  end
  local seats, seated = {}, {}
  for _, g in ipairs(lineup.groups) do
    if type(g) == "table" then
      for s = 1, 5 do
        local k = keyOf(g[s])
        if k ~= nil then
          seated[k] = true
          seats[#seats + 1] = { key = k, name = g[s].name, token = fns.token(g[s].class) }
        end
      end
    end
  end
  local reserve = {}
  for _, s in ipairs(type(lineup.reserve) == "table" and lineup.reserve or {}) do
    local k = keyOf(s)
    if k ~= nil and not reserve[k] then reserve[k] = s end
  end
  local held = {}
  for _, job in ipairs(boss.jobs) do
    for _, n in ipairs(R.Holders(job, team, over)) do
      local k = fns.key(n)
      if k ~= nil then held[k] = true end
    end
  end
  for _, job in ipairs(boss.jobs) do
    local list = {}
    for _, n in ipairs(R.Holders(job, team, over)) do
      local k = fns.key(n)
      if k ~= nil and not seated[k] then
        local rec = reserve[k]
        local tok
        if rec then tok = fns.token(rec.class) else tok = fns.class(n) end
        local stand
        if tok ~= nil then
          for _, s in ipairs(seats) do
            if s.token == tok and not held[s.key] then
              stand = s.name
              held[s.key] = true
              break
            end
          end
        end
        list[#list + 1] = { name = n, mark = rec and "reserve" or "out", stand = stand }
      end
    end
    if #list > 0 then out[job.no] = list end
  end
  return out
end

-- A positive whole number from digits or a number, at most CEIL (the ceiling `at` has), else nil.
local CEIL = 4102444800
local function rev(v)
  if type(v) == "number" then v = tostring(v) end
  if type(v) ~= "string" or not string.match(v, "^%d+$") then return nil end
  local n = tonumber(v)
  return n > 0 and n <= CEIL and n or nil
end

-- This copy's rev of the boss against the rev tonight's holders are for: "same", "older", "newer"; nil when either
-- is missing, "0" or not digits.
function R.CopyState(myRev, ver)
  local a, b = rev(myRev), rev(ver)
  if not a or not b then return nil end
  if a == b then return "same" end
  return a < b and "older" or "newer"
end

-- Job names on the called boss, else "n jobs", else nil.
function R.YouLine(mine, calledBossId)
  if type(mine) ~= "table" or #mine == 0 then return nil end
  if calledBossId ~= nil then
    local names, called = {}, tostring(calledBossId)
    for _, e in ipairs(mine) do if e.boss.id == called then names[#names + 1] = e.job.name end end
    if #names > 0 then return table.concat(names, ", ") end
  end
  return #mine == 1 and "1 job" or (#mine .. " jobs")
end

-- The first http(s) address in s, without trailing .,;:!?)]'" (inner dots and brackets stay).
function R.Url(s)
  if type(s) ~= "string" then return nil end
  local url = string.match(s, "https?://%S+")
  if not url then return nil end
  url = string.gsub(url, "[%.,;:!%?%)%]'\"]+$", "")
  return string.match(url, "^https?://.+") and url or nil
end

-- Made-up records in the store shape, for demo only.
function R.Demo(names, me, t)
  local who = {}
  for _, n in ipairs(type(names) == "table" and names or {}) do if type(n) == "string" then who[#who + 1] = n end end
  local mine = type(me) == "string" and me or nil
  local function list(...)
    local out = {}
    for i = 1, select("#", ...) do
      local n = select(i, ...)
      if type(n) == "string" then out[#out + 1] = n end
    end
    return out
  end
  local long = string.rep("Stay out of the fire and keep the adds off the healers. ", 6)
  local recs = {
    { kind = "r", id = "1", gen = t, name = "Molten Core", words = "MC",
      sketches = "Sketches: https://example.org/mc-sketches", bosses = { "11", "12", "13", "14" } },
    { kind = "b", id = "11", gen = t, raid = "1", name = "Lucifron",
      text = "Decurse the tanks first.\n" .. long .. "\nKill the guards, then Lucifron." },
    { kind = "b", id = "12", gen = t, raid = "1", name = "Magmadar", text = "Fear ward on the main tank." },
    { kind = "b", id = "13", gen = t, raid = "1", name = "Gehennas", text = "Spread for the rain of fire." },
    { kind = "b", id = "14", gen = t, raid = "1", name = "Garr", text = "Banish the adds, then kill Garr." },
    { kind = "j", id = "11", gen = t, jobs = {
      { no = 1, name = "Main tank", hint = "Face him away from the raid.",
        holders = { ["Team 1"] = list(mine, who[1]), ["Team 2"] = list(mine, who[3]) } },
      { no = 2, name = "Decurse", hint = "Mages and druids.",
        holders = { ["Team 1"] = list(who[2]), ["Team 2"] = list(who[4]) } } } },
    { kind = "j", id = "12", gen = t, jobs = {
      { no = 1, name = "Fear ward", hint = "Priest on the main tank.",
        holders = { ["Team 1"] = list(mine, who[2]), ["Team 2"] = list(mine, who[4]) } } } },
    { kind = "r", id = "2", gen = t, name = "Blackwing Lair", words = "BWL", sketches = "", bosses = { "21" } },
    { kind = "b", id = "21", gen = t, raid = "2", name = "Razorgore", text = "One player controls the orb." },
  }
  local out = {}
  for _, r in ipairs(recs) do
    for key, body in pairs(NC.Pack(r) or {}) do out[key] = { rev = t, hash = "", by = "demo", body = body } end
  end
  return out
end

-- ---------- N3: the edit rules ----------

local L = NC.LIMITS
local RAID_GONE, BOSS_GONE = "That raid is gone.", "That boss is gone."
local JOBS_LONG, BAD = "The jobs are too long to send. Shorten the hints.", "That draft cannot be saved."

-- 3712 -> "3,712".
function R.Num(n)
  local s, k = string.format("%d", math.floor(tonumber(n) or 0))
  repeat s, k = string.gsub(s, "^(-?%d+)(%d%d%d)", "%1,%2") until k == 0
  return s
end

-- The note box's counter: wire bytes of the cleaned note.
function R.Counter(text) return R.Num(NC.WireLen(text, true)) .. " of " .. R.Num(L.NOTE) end

function R.ChangedText(name, minutes)
  return tostring(name) .. " changed this " .. R.Num(minutes) .. (minutes == 1 and " minute" or " minutes") .. " ago."
end

function R.OrphanText(raids, bosses)
  raids, bosses = tonumber(raids) or 0, tonumber(bosses) or 0
  local parts = {}
  if raids > 0 then parts[#parts + 1] = R.Num(raids) .. (raids == 1 and " raid" or " raids") end
  if bosses > 0 then parts[#parts + 1] = R.Num(bosses) .. (bosses == 1 and " boss" or " bosses") end
  if #parts == 0 then return nil end
  local verb = (raids + bosses == 1) and " was" or " were"
  return table.concat(parts, " and ") .. verb .. " saved by someone who is no longer an officer."
end

-- Server second and a 3-digit tail from who (sum of byte * position, mod 1000), stepped past every id that is held
-- in any key form, in gone, or listed in a held r record's boss rows.
function R.NewId(t, records, gone, who)
  local taken = {}
  local function scan(map)
    for key in pairs(type(map) == "table" and map or {}) do
      local _, id = NC.ValidKey(key)
      if id then taken[id] = true end
    end
  end
  scan(records)
  scan(gone)
  for key, r in pairs(type(records) == "table" and records or {}) do
    local d = type(r) == "table" and NC.Decode(key, r.body)
    if d and d.kind == "r" then for _, b in ipairs(d.bosses) do taken[b] = true end end
  end
  local tail = 0
  who = type(who) == "string" and who or ""
  for i = 1, #who do tail = tail + string.byte(who, i) * i end
  tail = tail % 1000
  local head = string.format("%d", math.floor(tonumber(t) or 0))
  for _ = 1, 1000 do
    local id = head .. string.format("%03d", tail)
    if not taken[id] then return id end
    tail = (tail + 1) % 1000
  end
  return nil, "ids"
end

local function txt(s, keepBreaks) return NC.Utf8(NC.Clean(s, nil, keepBreaks)) end

local function tooLong(what, n, cap) return what .. " too long: " .. R.Num(n) .. " of " .. R.Num(cap) .. " bytes." end
local function tooMany(what, n, cap) return "Too many " .. what .. ": " .. R.Num(n) .. " of " .. R.Num(cap) .. "." end

local function nameOf(s)
  local c = txt(s)
  if c == "" then return nil, "Give it a name." end
  if #c > L.NAME then return nil, tooLong("The name is", #c, L.NAME) end
  return c
end

local function capped(s, cap, what)
  local c = txt(s)
  if #c > cap then return nil, tooLong(what, #c, cap) end
  return c
end

-- A cleaned copy of a jobs list, numbered 1..n in list order.
local function cleanJobs(list)
  if type(list) ~= "table" then list = {} end
  if #list > L.JOBS then return nil, tooMany("jobs", #list, L.JOBS) end
  local out = {}
  for i, j in ipairs(list) do
    if type(j) ~= "table" then return nil, BAD end
    local name, why = nameOf(j.name)
    if not name then return nil, why end
    local hint
    hint, why = capped(j.hint, L.HINT, "A hint is")
    if not hint then return nil, why end
    local holders = {}
    for team, names in pairs(type(j.holders) == "table" and j.holders or {}) do
      if type(team) == "string" and type(names) == "table" then
        local tm = txt(team)
        if #tm > L.NAME then return nil, tooLong("The name is", #tm, L.NAME) end
        if #names > L.HOLDERS then return nil, tooMany("players on a job", #names, L.HOLDERS) end
        local cleaned = {}
        for _, n in ipairs(names) do
          local c
          c, why = nameOf(n)
          if not c then return nil, why end
          cleaned[#cleaned + 1] = c
        end
        holders[tm] = cleaned
      end
    end
    out[i] = { no = i, name = name, hint = hint, holders = holders }
  end
  return out
end

local function raidRec(id, gen, src, bosses)
  local name, why = nameOf(src.name)
  if not name then return nil, why end
  local words, sketches
  words, why = capped(src.words, L.WORDS, "The match words are")
  if not words then return nil, why end
  sketches, why = capped(src.sketches, L.SKETCH, "The sketches line is")
  if not sketches then return nil, why end
  if #bosses > L.BOSSES then return nil, tooMany("bosses", #bosses, L.BOSSES) end
  return { kind = "r", id = id, gen = gen, name = name, words = words, sketches = sketches, bosses = bosses }
end

local function bossRec(id, gen, raid, name, text)
  local why
  name, why = nameOf(name)
  if not name then return nil, why end
  text = txt(text, true)
  local n = NC.WireLen(text, true)
  if n > L.NOTE then return nil, tooLong("The note is", n, L.NOTE) end
  return { kind = "b", id = id, gen = gen, raid = raid, name = name, text = text }
end

local function live(records, key)
  local r = records[key]
  return type(r) == "table" and type(r.body) == "string" and string.sub(r.body, 1, 2) ~= "X,"
end

-- Packs rec into out; a b or j record that now fits one part writes an X over a live part 2.
local function put(out, records, x, rec, why)
  if not rec then return nil, why end
  local packed
  packed, why = NC.Pack(rec)
  if not packed then return nil, why == "parts" and JOBS_LONG or BAD end
  local base = rec.kind .. rec.id
  out[#out + 1] = { key = base, body = packed[base], rec = rec }
  if rec.kind ~= "r" then
    if packed[base .. "b"] then out[#out + 1] = { key = base .. "b", body = packed[base .. "b"], rec = rec }
    elseif live(records, base .. "b") then out[#out + 1] = { key = base .. "b", body = x } end
  end
  return true
end

-- An X on every live key of a boss.
local function dropBoss(out, records, id, x)
  for _, key in ipairs({ "b" .. id, "b" .. id .. "b", "j" .. id, "j" .. id .. "b" }) do
    if live(records, key) then out[#out + 1] = { key = key, body = x } end
  end
end

local function raids(nv) return type(nv) == "table" and type(nv.raids) == "table" and nv.raids or {} end

local function findRaid(nv, id)
  for _, r in ipairs(raids(nv)) do if r.id == tostring(id) then return r end end
end

local function findBoss(nv, id)
  for _, r in ipairs(raids(nv)) do
    for i, b in ipairs(r.bosses) do if b.id == tostring(id) then return b, r, i end end
  end
end

local function order(raid)
  local out = {}
  for _, b in ipairs(raid.bosses) do out[#out + 1] = b.id end
  return out
end

local function sameJobs(id, gen, a, b)
  local function pack(jobs) return NC.Pack({ kind = "j", id = id, gen = gen, jobs = jobs }) end
  local pa, pb = a and pack(a), pack(b)
  return pa and pb and pa["j" .. id] == pb["j" .. id] and pa["j" .. id .. "b"] == pb["j" .. id .. "b"]
end

-- The op helpers of R.Edit. c = { nv, records, gen, x (the X body at gen), who, out (the writes), info }. Each answers
-- true, or nil, why; "none" is a no-op that skips the record cap.
local NO_ID = "No free id this second. Try again."

local function raidAdd(c, edit)
  local rec, why = raidRec("0", c.gen, edit, {})
  if not rec then return nil, why end
  rec.id = R.NewId(c.gen, c.records, c.gone, c.who)
  if not rec.id then return nil, NO_ID end
  c.info.id = rec.id
  return put(c.out, c.records, c.x, rec)
end

-- raid.edit, raid.delete and boss.add: ops on a held raid.
local function onRaid(c, op, edit)
  local raid = findRaid(c.nv, edit.raid)
  if not raid then return nil, RAID_GONE end
  local ids = order(raid)
  if op == "raid.edit" then return put(c.out, c.records, c.x, raidRec(raid.id, c.gen, edit, ids)) end
  if op == "raid.delete" then
    -- Every held boss of the raid, shown or not: the r rows and each b part 1 that names the raid.
    c.out[1] = { key = "r" .. raid.id, body = c.x }
    local held, bosses = {}, {}
    local r = c.records["r" .. raid.id]
    local d = type(r) == "table" and NC.Decode("r" .. raid.id, r.body)
    for _, id in ipairs(d and d.bosses or {}) do held[id] = true end
    for key, h in pairs(c.records) do
      local b = type(h) == "table" and NC.Decode(key, h.body)
      if b and b.kind == "b" and b.part == 1 and b.raid == raid.id then held[b.id] = true end
    end
    for id in pairs(held) do bosses[#bosses + 1] = id end
    table.sort(bosses, before)
    for _, id in ipairs(bosses) do dropBoss(c.out, c.records, id, c.x) end
    return true
  end
  local name, why = nameOf(edit.name)
  if not name then return nil, why end
  ids[#ids + 1] = "0"
  local r
  r, why = raidRec(raid.id, c.gen, raid, ids)
  if not r then return nil, why end
  local id = R.NewId(c.gen, c.records, c.gone, c.who)
  if not id then return nil, NO_ID end
  ids[#ids], c.info.id = id, id
  local ok
  ok, why = put(c.out, c.records, c.x, bossRec(id, c.gen, raid.id, name, ""))
  if not ok then return nil, why end
  return put(c.out, c.records, c.x, r)
end

-- boss.save: the b record when its name or text changed (or anyway), the j record when its jobs changed.
local function bossSave(c, boss, raid, edit)
  local b, why = bossRec(boss.id, c.gen, raid.id, edit.name == nil and boss.name or edit.name,
    edit.text == nil and boss.text or edit.text)
  if not b then return nil, why end
  local jobs
  if edit.jobs ~= nil then
    jobs, why = cleanJobs(edit.jobs)
    if not jobs then return nil, why end
  end
  if boss.incomplete and edit.anyway ~= true then return nil, "incomplete" end
  local ok = true
  if edit.anyway == true or b.name ~= boss.name or b.text ~= boss.text then ok, why = put(c.out, c.records, c.x, b) end
  if ok and jobs and not sameJobs(boss.id, c.gen, cleanJobs(boss.jobs), jobs) then
    ok, why = put(c.out, c.records, c.x, { kind = "j", id = boss.id, gen = c.gen, jobs = jobs })
  end
  return ok, why
end

-- boss.save, boss.move and boss.delete: ops on a held boss.
local function onBoss(c, op, edit)
  local boss, raid, at = findBoss(c.nv, edit.boss)
  if not boss then return nil, BOSS_GONE end
  if op == "boss.save" then return bossSave(c, boss, raid, edit) end
  local ids = order(raid)
  if op == "boss.move" then
    local to = at + (tonumber(edit.by) or 0)
    if (edit.by ~= -1 and edit.by ~= 1) or not ids[to] then return "none" end
    ids[at], ids[to] = ids[to], ids[at]
  else
    dropBoss(c.out, c.records, boss.id, c.x)
    table.remove(ids, at)
  end
  return put(c.out, c.records, c.x, raidRec(raid.id, c.gen, raid, ids))
end

-- record: a whole record as kept in a draft, written over whatever is held.
local function onRecord(c, src)
  if type(src) ~= "table" then return nil, BAD end
  local rec, why
  if src.kind == "r" then
    local ids = {}
    for _, id in ipairs(type(src.bosses) == "table" and src.bosses or {}) do ids[#ids + 1] = id end
    rec, why = raidRec(tostring(src.id), c.gen, src, ids)
  elseif src.kind == "b" then
    if not findRaid(c.nv, src.raid) then return nil, RAID_GONE end
    rec, why = bossRec(tostring(src.id), c.gen, tostring(src.raid), src.name, src.text)
  elseif src.kind == "j" then
    if not findBoss(c.nv, src.id) then return nil, BOSS_GONE end
    local jobs
    jobs, why = cleanJobs(src.jobs)
    rec = jobs and { kind = "j", id = tostring(src.id), gen = c.gen, jobs = jobs }
  else
    return nil, BAD
  end
  if not rec then return nil, why end
  return put(c.out, c.records, c.x, rec)
end

-- Over L.RECORDS held, the oldest X records (lowest gen, then key) give way: the keys to move to gone, in order.
-- A save is refused only when the live records plus the new live keys pass L.RECORDS.
local function cap(records, out)
  local written, xs, held, total, new = {}, {}, 0, 0, 0
  for _, w in ipairs(out) do written[w.key] = w end
  for key, r in pairs(records) do
    total = total + 1
    local d = type(r) == "table" and NC.Decode(key, r.body)
    if d and d.kind == "x" then
      if not written[key] then xs[#xs + 1] = { key = key, gen = d.gen } end
    else
      held = held + 1
    end
  end
  for _, w in ipairs(out) do
    if records[w.key] == nil then total = total + 1 end
    if string.sub(w.body, 1, 2) ~= "X," and not live(records, w.key) then new = new + 1 end
  end
  if held + new > L.RECORDS then
    return nil, "The notes are full: " .. R.Num(held + new) .. " of " .. R.Num(L.RECORDS) .. " records."
  end
  table.sort(xs, function(a, b) if a.gen ~= b.gen then return a.gen < b.gen end return before(a.key, b.key) end)
  local evict = {}
  for _, x in ipairs(xs) do
    if total <= L.RECORDS then break end
    evict[#evict + 1] = x.key
    total = total - 1
  end
  return evict
end

-- writes, info | nil, why. nv is NotesRules.View(records); gone (optional) is the store's gone map, so a new id is
-- never one it holds. Validates everything, then builds the writes; never writes to nv, records, edit or gone.
-- info = { id = <new id>?, evict = { key, ... } }: held X records the store moves to gone first (oldest first).
-- why "incomplete" asks the officer first; edit.anyway = true saves over it.
function R.Edit(nv, records, edit, t, who, gone)
  if type(edit) ~= "table" then return nil, BAD end
  records = type(records) == "table" and records or {}
  local gen = math.floor(tonumber(t) or 0)
  local out, info = {}, {}
  local c = { nv = nv, records = records, gen = gen, x = "X,1," .. string.format("%d", gen), who = who, out = out,
    info = info, gone = type(gone) == "table" and gone or {} }
  local op, ok, why = edit.op, nil, nil
  if op == "raid.add" then
    ok, why = raidAdd(c, edit)
  elseif op == "raid.edit" or op == "raid.delete" or op == "boss.add" then
    ok, why = onRaid(c, op, edit)
  elseif op == "boss.save" or op == "boss.move" or op == "boss.delete" then
    ok, why = onBoss(c, op, edit)
  elseif op == "record" then
    ok, why = onRecord(c, edit.rec)
  else
    return nil, BAD
  end
  if ok == "none" then return out, info end
  if not ok then return nil, why end
  local evict
  evict, why = cap(records, out)
  if not evict then return nil, why end
  info.evict = evict
  return out, info
end
