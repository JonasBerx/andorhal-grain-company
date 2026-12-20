local _, ns = ...
if not ns.M then return end

-- Pure rules (plan "Newest wins, stale guard, snapshot", "Expiry, gone, compare"): the paste plan, the held data,
-- compare, the view (with the rosters' lineups), status, age, weeks, selfcheck. Built on ns.Codec. No client calls;
-- only string, table, math. A roster (g key, ROSTER-FORMAT.md) is never the held data and the paste never cancels it.
-- Rosters (stage D): Rules.RosterDrop (the bound), Rules.RosterHead, Rules.RosterConflict, and the publish and delete
-- plans Rules.PlanRoster and Rules.PlanDelete, which Store.lua's ns.PublishRoster and ns.DeleteRoster write.
-- records = { [key] = { rev, hash, by, body } }; gone = { [key] = { at, rev } }; now = epoch seconds.

local Codec = ns.Codec
local Rules = { STALE = 3600, FUTURE = 300, MAX_SHARE = 90, MAX_ROSTERS = 12, MAX_ROSTER_OTHER = 18, X_DAYS = 90 }
ns.Rules = Rules

local DAY, TEAM_DAYS, MAX_TEAMS, WARN_AGE = 86400, 15, 6, 6 * 3600
local KINDS = { "primary", "late", "tentative", "bench", "absence" }
local ROLE_CODE = { Tank = "T", Healer = "H", ["Melee DPS"] = "M", ["Ranged DPS"] = "R" }
Rules.ROLE_CODE = ROLE_CODE -- the sign-up role to its counts key; Nights.lua (#293 typed sign-ups) counts with it too

local function isX(body) return string.sub(body or "", 1, 2) == "X," end
local function live(r, now) return r and type(r.body) == "string" and not Codec.Expired(r.body, now) end
local function count(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end
local function isRoster(key) return string.sub(key, 1, 1) == "g" end

-- When a record stops being kept: its finish + 1 day, or (team lists and their X) its gen + 15 days.
local function expiry(body)
  local d = Codec.Decode(body)
  if not d then return nil end
  if d.finish then return d.finish + DAY end
  return d.gen + TEAM_DAYS * DAY
end

-- "25 min", "4 h", "3 d" (Page.lua words its age lines with it too).
local function duration(s)
  s = math.max(0, math.floor(s))
  if s < 3600 then return math.floor(s / 60) .. " min" end
  if s < 2 * DAY then return math.floor(s / 3600) .. " h" end
  return math.floor(s / DAY) .. " d"
end
Rules.Duration = duration

-- The held data: the non-expired record with the highest rev (its gen, at and by).
function Rules.Held(records, now)
  local best, bestRev, bestKey
  for key, r in pairs(records or {}) do
    if not isRoster(key) and live(r, now) then
      local rev = tonumber(r.rev) or 0
      if not best or rev > bestRev or (rev == bestRev and key > bestKey) then
        local d = Codec.Decode(r.body)
        if d then best, bestRev, bestKey = { gen = d.gen, at = d.at, by = r.by }, rev, key end
      end
    end
  end
  return best
end

-- Newest wins (RAIDCAL-FORMAT.md:97): effective time is dataAt, or generatedAt when dataAt is unknown; a tie goes to
-- the later generatedAt. An identical (dataAt, generatedAt) is not newer.
local function newerThan(gen, at, held)
  local mine, theirs = tonumber(at) or gen, tonumber(held.at) or held.gen
  if mine ~= theirs then return mine > theirs end
  return gen > held.gen
end

local function eventName(ev)
  if ev.title and ev.title ~= "" then return ev.title .. " (" .. tostring(ev.id) .. ")" end
  return "event " .. tostring(ev.id)
end

-- Refusal order: stale, future, older, teams, parts, empty, records. Stale wins over older when both apply: it needs no
-- held data, and the fix is the same either way (copy it again from /officers/). A generatedAt or dataAt above
-- now + FUTURE would lock out every later paste as "older" (f1491).
function Rules.Plan(cal, records, now, by)
  records = records or {}
  local gen, at = cal.generatedAt, cal.dataAt
  local age = now - gen
  if age > Rules.STALE then return nil, "stale", { age = age } end
  if gen > now + Rules.FUTURE or (tonumber(at) or 0) > now + Rules.FUTURE then return nil, "future", {} end
  local held = Rules.Held(records, now)
  if held and not newerThan(gen, at, held) then return nil, "older", { held = held } end
  local teams = cal.teams or {}
  if #teams > MAX_TEAMS then return nil, "teams", {} end

  local put = {}
  local rb = { raids = 0, signups = 0, teams = #teams, records = 0, skipped = 0, gen = gen, at = at }
  for _, ev in ipairs(cal.events or {}) do
    local id = tostring(ev.id or "")
    if string.match(id, "^%d+$") and Codec.ValidKey("e" .. id) and ev.start and ev.finish then
      if ev.finish <= now - DAY then
        rb.skipped = rb.skipped + 1
      else
        local bodies = Codec.EncodeEvent(ev, gen, at)
        if not bodies then return nil, "parts", { name = eventName(ev) } end
        for key, body in pairs(bodies) do put[key] = body end
        rb.raids = rb.raids + 1
        for _, s in ipairs(ev.signups or {}) do
          for _, k in ipairs(KINDS) do if s.kind == k then rb.signups = rb.signups + 1 end end
        end
      end
    end
  end
  for i, team in ipairs(teams) do
    local bodies = Codec.EncodeTeam(team, i, gen, at)
    if not bodies then return nil, "parts", { name = tostring(team.name) } end
    for key, body in pairs(bodies) do put[key] = body end
  end

  -- Snapshot: every held, live, non-X key the paste does not make gets an X; an event only inside the paste's window.
  for key, r in pairs(records) do
    if not put[key] and not isRoster(key) and Codec.ValidKey(key) and live(r, now) and not isX(r.body) then
      local d = Codec.Decode(r.body)
      if d and (string.sub(key, 1, 1) == "t" or (d.finish and d.finish > gen - DAY)) then
        put[key] = Codec.Cancel(r.body, gen, at)
      end
    end
  end
  if next(put) == nil then return nil, "empty", {} end

  -- Held-set cap: the put plus every kept live held calendar key, X included. Rosters have their own bound (plan D3).
  local total, xCount, oldest = count(put), 0, nil
  local function seeX(body)
    if not isX(body) then return end
    xCount = xCount + 1
    local e = expiry(body)
    if e and (not oldest or e < oldest) then oldest = e end
  end
  for _, body in pairs(put) do seeX(body) end
  for key, r in pairs(records) do
    if not put[key] and not isRoster(key) and Codec.ValidKey(key) and live(r, now) then
      total = total + 1
      seeX(r.body)
    end
  end
  if total > Rules.MAX_SHARE then
    return nil, "records", { xCount = xCount, oldestExpiry = oldest }
  end

  rb.records = count(put)
  return { put = put, readback = rb }
end

local function newer(rev1, hash1, rev2, hash2)
  if (rev1 or 0) ~= (rev2 or 0) then return (rev1 or 0) > (rev2 or 0) end
  return (hash1 or "") > (hash2 or "")
end

-- Hello.lua's compare plus: invalid keys are never asked; a gone key or an expired held key is asked only at a rev
-- above the gone or held rev; only live held keys are offered.
function Rules.Compare(records, gone, entries, now)
  records, gone = records or {}, gone or {}
  local send, ask, theirs = {}, {}, {}
  for _, e in ipairs(entries or {}) do
    if Codec.ValidKey(e.key) then
      theirs[e.key] = e
      local r, g = records[e.key], gone[e.key]
      local rev = tonumber(e.rev) or 0
      if live(r, now) then
        if newer(rev, e.hash, r.rev, r.hash) then ask[#ask + 1] = { key = e.key, rev = r.rev } end
      elseif r or g then
        local floor = math.max(r and tonumber(r.rev) or 0, g and tonumber(g.rev) or 0)
        if rev > floor then ask[#ask + 1] = { key = e.key, rev = r and r.rev or 0 } end
      else
        ask[#ask + 1] = { key = e.key, rev = 0 }
      end
    end
  end
  local mine = {}
  for key, r in pairs(records) do
    if Codec.ValidKey(key) and live(r, now) then mine[#mine + 1] = key end
  end
  table.sort(mine)
  for _, key in ipairs(mine) do
    local e, r = theirs[key], records[key]
    if not e or newer(r.rev, r.hash, tonumber(e.rev) or 0, e.hash) then send[#send + 1] = key end
  end
  return send, ask
end

-- Parts of base key k: { [i] = decoded } for live, valid records, leaving out the keys in drop.
local function gather(records, now, letter, drop)
  local groups = {}
  for key, r in pairs(records or {}) do
    if string.sub(key, 1, 1) == letter and not (drop and drop[key]) and Codec.ValidKey(key) and live(r, now)
      and not isX(r.body) then
      local base, suf = string.match(key, "^(%a%d+)([bcd]?)$")
      local d = Codec.Decode(r.body)
      if d then
        local i = (suf == "" and 1) or (suf == "b" and 2) or (suf == "c" and 3) or 4
        groups[base] = groups[base] or {}
        groups[base][i] = { d = d, rev = tonumber(r.rev) or 0, by = r.by }
      end
    end
  end
  return groups
end

-- Items of the parts that carry part 1's gen (and, with sameBy, part 1's author), and whether all n parts are there.
local function assemble(parts, sameBy)
  local head = parts[1].d
  local items, complete = {}, true
  for i = 1, head.n do
    local p = parts[i]
    if p and p.d.gen == head.gen and p.d.n == head.n and (not sameBy or p.by == parts[1].by) then
      for _, it in ipairs(p.d.items) do items[#items + 1] = it end
    else
      complete = false
    end
  end
  return items, complete
end

local function idLess(a, b)
  if #a ~= #b then return #a < #b end
  return a < b
end

-- ---------- Rosters (plan D1 to D5): the bound, the head, the publish and delete plans ----------
-- Roster ids stay strings (19 or 20 digits); only gen cells are numbers.
local SUFFIX = { "", "b", "c", "d" }
local INDEX = { [""] = 1, b = 2, c = 3, d = 4 }

-- A live, valid roster record's base, part index, kind and gen, read from the head cells by one match (no decode).
local function rosterCells(key, r, now)
  if not Codec.ValidKey(key) or not isRoster(key) or type(r) ~= "table" or type(r.body) ~= "string" then return nil end
  if Codec.Expired(r.body, now) then return nil end
  local kind, gen = string.match(r.body, "^(%a),(%d+),")
  if not kind then return nil end
  local base, suf = string.match(key, "^(g%d+)([bcd]?)$")
  return base, INDEX[suf], kind, tonumber(gen)
end

-- A gone mark that may rank with the held records (the convergence rule under RosterDrop).
local function candidate(key, g, records, now)
  if type(key) ~= "string" or not string.match(key, "^g%d+[bcd]?$") or not Codec.ValidKey(key) then return false end
  if records[key] ~= nil or type(g) ~= "table" or not g.bound then return false end
  if g.kind ~= "G" and g.kind ~= "X" then return false end
  local gen, ends = g.gen, g.ends
  if type(gen) ~= "number" or gen ~= gen or gen == math.huge or gen == -math.huge then return false end
  if ends ~= nil and type(ends) ~= "number" then return false end
  if ends ~= nil and ends <= now - DAY then return false end
  return not (g.kind == "X" and ends == nil and gen <= now - TEAM_DAYS * DAY)
end

-- The bound (D3a): pool A, bases whose part 1 is a live G, keeps the first MAX_ROSTERS; pool B, every other base,
-- keeps the longest prefix whose records sum to at most MAX_ROSTER_OTHER. Order: base gen descending, then the larger
-- key. Reads records and gone (optional); answers drop, back: the held keys the bound drops and the bound marks that
-- come back, each a set ({ [key] = true }; back is {} without gone).
-- Convergence: a bound mark in gone (bound, a finite number gen, kind G or X, a valid string g key, ends nil or a
-- number, no record held there) is a true image of its dropped record, so it ranks with the held records; a base that
-- ranks outside drops its held keys, as it would have in any order, and a base that ranks inside names its marks in
-- back. A mark past ends + DAY, or an X mark with no ends past TEAM_DAYS of age, is no candidate. Clients settle after
-- offers repeat until no mark comes back.
-- A push-1 bound mark on part 1 with no gen drops its base whole and none of its marks come back.
function Rules.RosterDrop(records, now, gone)
  records = records or {}
  local bases = {}
  local function see(key, base, i, kind, gen, marked)
    local b = bases[base]
    if not b then b = { base = base, keys = {}, marks = {}, top = gen }; bases[base] = b end
    local list = marked and b.marks or b.keys
    list[#list + 1] = key
    if gen > b.top then b.top = gen end
    if i == 1 and kind == "G" then b.g1 = gen end
  end
  for key, r in pairs(records) do
    local base, i, kind, gen = rosterCells(key, r, now)
    if base then see(key, base, i, kind, gen) end
  end
  for key, g in pairs(gone or {}) do
    if candidate(key, g, records, now) then
      local base, suf = string.match(key, "^(g%d+)([bcd]?)$")
      see(key, base, INDEX[suf], g.kind, g.gen, true)
    end
  end
  local drop, back = {}, {}
  local function out(b) for _, k in ipairs(b.keys) do drop[k] = true end end
  local function inside(b) for _, k in ipairs(b.marks) do back[k] = true end end
  local a, other = {}, {}
  for _, b in pairs(bases) do
    b.gen = b.g1 or b.top
    local g = gone and records[b.base] == nil and gone[b.base]
    if type(g) == "table" and g.bound and type(g.gen) ~= "number" then
      out(b)
    elseif b.g1 then
      a[#a + 1] = b
    else
      other[#other + 1] = b
    end
  end
  local function first(x, y)
    if x.gen ~= y.gen then return x.gen > y.gen end
    return idLess(y.base, x.base)
  end
  table.sort(a, first)
  table.sort(other, first)
  for i, b in ipairs(a) do if i > Rules.MAX_ROSTERS then out(b) else inside(b) end end
  local held, full = 0, false
  for _, b in ipairs(other) do
    local n = #b.keys + #b.marks
    if not full and held + n <= Rules.MAX_ROSTER_OTHER then held = held + n; inside(b) else full = true; out(b) end
  end
  return drop, back
end

-- Reads records only. Answers a held base's save: part 1's cells and author, x for a deleted base, mixed and other
-- when a later part of the same gen has another author, newer ({ gen, by } of the held later part with the highest gen
-- above part 1's, a newer save held only in part), top (the highest held part index) and keys (the base's live keys).
-- nil when part 1 is not a live G or X.
function Rules.RosterHead(records, base, now)
  records = records or {}
  local r = records[base]
  local d = live(r, now) and Codec.Decode(r.body)
  if not d or (d.kind ~= "G" and d.kind ~= "X") then return nil end
  local h = { gen = d.gen, at = d.at, by = r.by, n = d.n, finish = d.finish, x = d.kind == "X" or nil, top = 1,
    keys = {} }
  for i, suf in ipairs(SUFFIX) do
    local key = base .. suf
    local _, _, kind, gen = rosterCells(key, records[key], now)
    if gen then
      h.keys[#h.keys + 1] = key
      if i > h.top then h.top = i end
      local by = records[key].by
      if i > 1 and not h.x and kind == "G" and gen == d.gen and by ~= r.by then h.mixed, h.other = true, by end
      if i > 1 and gen > d.gen and (not h.newer or gen > h.newer.gen) then h.newer = { gen = gen, by = by } end
    end
  end
  return h
end

-- The overwrite warning (D5), pure. head is RosterHead's answer, base and baseBy the draft's. Answers { by, at, gone }
-- for a newer save by another than me (part 1, or a later part held before its part 1), or the same gen by another
-- than baseBy or mixed; else nil.
function Rules.RosterConflict(head, base, baseBy, me)
  if not head then return nil end
  local by
  local b = tonumber(base)
  local nw = head.newer
  if head.gen > (b or 0) and head.by ~= me then
    by = head.by
  elseif nw and nw.gen > (b or 0) and nw.by ~= me then
    return { by = nw.by, at = nw.gen, gone = false }
  elseif head.gen == b and (head.by ~= baseBy or head.mixed) then
    by = (head.by ~= me and head.by) or head.other or head.by
  else
    return nil
  end
  return { by = by, at = head.gen, gone = head.x and true or false }
end

-- A base's next gen (above every live held part, at least now) and N, the parts a save or delete must cover.
local function span(records, base, now)
  local gen, n = now, 1
  for i, suf in ipairs(SUFFIX) do
    local key = base .. suf
    local _, _, kind, g = rosterCells(key, records[key], now)
    if g then
      if g + 1 > gen then gen = g + 1 end
      if i > n then n = i end
      local d = i == 1 and kind == "G" and Codec.Decode(records[key].body)
      if d and d.n > n then n = d.n end
    end
  end
  return gen, math.min(n, #SUFFIX)
end

-- A roster's X body over source: gen and at as given, the end time gen + X_DAYS when source has none.
local function rosterX(source, gen, at)
  return Codec.Cancel(source, gen, at, gen + Rules.X_DAYS * DAY)
end

-- The publish plan (D1, D2, D4), pure: reads the draft d and records, writes nothing. Answers { put, gen } (put =
-- { [key] = body }, an X for every suffix past the new parts up to N), or nil and "conflict" (with RosterConflict's
-- answer, unless opts.force), the 13th roster's sentence, "parts", or "This draft cannot be read." for an id that is not
-- 1 to 20 digits (so a plan never writes a key outside its own base).
function Rules.PlanRoster(d, records, now, opts)
  records, opts = records or {}, opts or {}
  if type(d.id) ~= "string" or #d.id > 20 or not string.match(d.id, "^%d+$") then
    return nil, "This draft cannot be read."
  end
  local base = "g" .. tostring(d.id)
  local c = Rules.RosterConflict(Rules.RosterHead(records, base, now), d.base, d.baseBy, opts.me)
  if c and not opts.force then return nil, "conflict", c end
  local shared = 0
  for key, r in pairs(records) do
    if key ~= base and Codec.ValidKey(key) and string.match(key, "^g%d+$") and live(r, now)
      and string.sub(r.body, 1, 2) == "G," then
      shared = shared + 1
    end
  end
  if shared >= Rules.MAX_ROSTERS then
    return nil, Rules.MAX_ROSTERS .. " rosters are shared at most. Delete one first."
  end
  local gen, N = span(records, base, now)
  local at = d.made
  if type(at) == "number" and at > now then at = now end
  local put = Codec.EncodeRoster(d, gen, at)
  if not put then return nil, "parts" end
  for i = count(put) + 1, N do put[base .. SUFFIX[i]] = rosterX(put[base], gen, at) end
  return { put = put, gen = gen }
end

-- The delete plan (D2, D7), pure: answers { put, gen }, an X on every part up to N that is not already an X, held or
-- not; nil, "gone" when part 1 is not a live held G.
function Rules.PlanDelete(records, base, now)
  records = records or {}
  local r = records[base]
  if not live(r, now) or string.sub(r.body, 1, 2) ~= "G," then return nil, "gone" end
  local gen, N = span(records, base, now)
  local put = {}
  for i = 1, N do
    local p = records[base .. SUFFIX[i]]
    if not (live(p, now) and isX(p.body)) then put[base .. SUFFIX[i]] = rosterX(r.body, gen, now) end
  end
  return { put = put, gen = gen }
end

-- The lineup an event's pasted plan groups make, in a held roster's shape (ROSTER-FORMAT.md "What a reader gets"):
-- seats are by position, 5 to a group, 20 seats or 40. key g<id> is the key a roster of this raid would have; paste
-- marks it as no held roster. A name twice (by member key) is seated once.
local function pasteLineup(ev, head, by, keyFn)
  local seats = head.seats
  local size = #seats > 20 and 40 or 20
  local groups, seen = {}, {}
  for g = 1, size / 5 do groups[g] = { false, false, false, false, false } end
  for i = 1, math.min(#seats, size) do
    local name = seats[i]
    local key = name ~= "" and keyFn(name) or nil
    if name ~= "" and not (key and seen[key]) then
      if key then seen[key] = true end
      groups[math.floor((i - 1) / 5) + 1][(i - 1) % 5 + 1] = { name = name, key = key }
    end
  end
  return { key = "g" .. ev.id, name = ev.title, size = size, when = ev.start, event = ev.id, by = by, at = head.gen,
    groups = groups, reserve = {}, paste = true }
end

-- ---------- Raids made in the game (#291): kept in nights[<id>].made_raid on the maker's character, never sent ----------

Rules.MADE_TITLE, Rules.MADE_NAME, Rules.MADE_HOURS, Rules.MADE_BACK = 40, 60, 12, 12 * 3600

local function fits(s, max) return type(s) == "string" and #s <= max end

-- A saved made raid is sound: an id of 1 to 15 digits (a Raid-Helper id has 18 or more), a title of 1 to 40 bytes, a
-- team of at most 40, a whole start and finish with the finish after the start and within 12 hours of it, and a maker
-- (key and name) of 1 to 60 bytes.
function Rules.MadeCheck(id, m)
  if type(id) ~= "string" or #id > 15 or not string.match(id, "^%d+$") or type(m) ~= "table" then return false end
  if not (fits(m.title, Rules.MADE_TITLE) and m.title ~= "" and fits(m.team, Rules.MADE_TITLE)) then return false end
  if not (fits(m.by, Rules.MADE_NAME) and m.by ~= "" and fits(m.name, Rules.MADE_NAME) and m.name ~= "") then return false end
  local s, f = m.start, m.finish
  if type(s) ~= "number" or type(f) ~= "number" or s ~= math.floor(s) or f ~= math.floor(f) then return false end
  return s > 0 and f > s and f - s <= Rules.MADE_HOURS * 3600 and f < 4e9
end

-- s cut to at most n bytes without splitting a UTF-8 letter.
function Rules.CutBytes(s, n)
  if #s <= n then return s end
  local cut = n
  while cut > 0 do
    local b = string.byte(s, cut + 1)
    if not b or b < 128 or b >= 192 then break end -- the next byte starts a letter: the cut is at an edge
    cut = cut - 1
  end
  return string.sub(s, 1, cut)
end

-- The form a player filled in { title, team, start, finish }, made at now by the maker (key, name): the record to save,
-- or nil and the sentence to show.
function Rules.MadeNew(f, now, key, name)
  f = type(f) == "table" and f or {}
  local title = type(f.title) == "string" and (string.match(f.title, "^%s*(.-)%s*$")) or ""
  if title == "" then return nil, "Give the raid a title." end
  if #title > Rules.MADE_TITLE then return nil, "The title is at most " .. Rules.MADE_TITLE .. " bytes." end
  local team = type(f.team) == "string" and f.team or ""
  if #team > Rules.MADE_TITLE then return nil, "That team name is too long." end
  local s, e = tonumber(f.start), tonumber(f.finish)
  if not s or not e or e <= s then return nil, "The raid must end after it starts." end
  if e - s > Rules.MADE_HOURS * 3600 then return nil, "A raid is " .. Rules.MADE_HOURS .. " hours at most." end
  if e <= now - Rules.MADE_BACK then return nil, "That time has passed." end
  local m = { title = title, team = team, start = s, finish = e, by = key, name = name }
  if not Rules.MadeCheck("1", m) then return nil, "That raid cannot be saved." end
  return m
end

-- A new id: the make time and three digits of the maker's key (digits only, shorter than a Raid-Helper id), the time
-- moved on a second until no id in taken ({ [id] = true }) is the same.
function Rules.MadeId(now, key, taken)
  local h = 0
  for i = 1, #key do h = (h * 31 + string.byte(key, i)) % 1000 end
  local t = math.floor(now)
  local id = string.format("%d%03d", t, h)
  while taken[id] do
    t = t + 1
    id = string.format("%d%03d", t, h)
  end
  return id
end

-- The view's event for a made raid: the shape of a pasted one with no sign-ups, in the team's colour while a pasted
-- team list names it.
function Rules.MadeEvent(id, m, teams)
  local team = teams and teams[m.team]
  return { key = "e" .. id, id = id, team = m.team, title = m.title, start = m.start, finish = m.finish,
    complete = true, signups = {}, noAnswer = {}, counts = { T = 0, H = 0, M = 0, R = 0 },
    kinds = { primary = 0, late = 0, tentative = 0, bench = 0, absence = 0 }, colour = team and team.colour or nil,
    inGame = true, maker = m.name, makerKey = m.by }
end

-- made: optional list of { id, m } (Nights.lua's ns.MadeList), merged beside the pasted raids by start.
function Rules.View(records, now, keyFn, madeList)
  local view = { held = Rules.Held(records, now), incomplete = 0, events = {}, teams = {} }

  -- Team lists: the newest gen per team name (f1456).
  for _, parts in pairs(gather(records, now, "t")) do
    if parts[1] and parts[1].d.team then
      local head = parts[1].d
      local items = assemble(parts)
      local cur = view.teams[head.team]
      if not cur or head.gen > cur.gen or (head.gen == cur.gen and parts[1].rev > cur.rev) then
        local t = { name = head.team, colour = head.colour, gen = head.gen, rev = parts[1].rev, active = {}, bench = {} }
        for _, it in ipairs(items) do
          local list = (it.kind == "bench") and t.bench or t.active
          list[#list + 1] = it.character
        end
        view.teams[head.team] = t
      end
    end
  end

  local pasted = {} -- event id -> the lineup the paste's plan groups make (#303)
  for base, parts in pairs(gather(records, now, "e")) do
    if parts[1] and parts[1].d.title then
      local head = parts[1].d
      local items, complete = assemble(parts)
      local ev = { key = base, id = string.sub(base, 2), team = head.team, title = head.title, start = head.start,
        finish = head.finish, sr = head.sr, complete = complete, signups = {}, noAnswer = {},
        counts = { T = 0, H = 0, M = 0, R = 0 }, kinds = { primary = 0, late = 0, tentative = 0, bench = 0, absence = 0 } }
      local signed = {}
      for _, it in ipairs(items) do
        local s = { character = it.character, discord = it.discord, role = it.role, class = it.class, kind = it.kind,
          key = keyFn(it.character) }
        ev.signups[#ev.signups + 1] = s
        if s.key then signed[s.key] = true end
        ev.kinds[s.kind] = (ev.kinds[s.kind] or 0) + 1
        local code = ROLE_CODE[s.role]
        if code and (s.kind == "primary" or s.kind == "late") then ev.counts[code] = ev.counts[code] + 1 end
      end
      local team = view.teams[head.team]
      if team then
        ev.colour = team.colour
        for _, list in ipairs({ team.active, team.bench }) do
          for _, name in ipairs(list) do
            local k = keyFn(name)
            if k and not signed[k] then ev.noAnswer[#ev.noAnswer + 1] = name end
          end
        end
      end
      if not complete then view.incomplete = view.incomplete + 1 end
      view.events[#view.events + 1] = ev
      if head.seats then pasted[ev.id] = pasteLineup(ev, head, parts[1].by, keyFn) end
    end
  end
  local listed = {}
  for _, ev in ipairs(view.events) do listed[ev.id] = true end
  for _, r in ipairs(madeList or {}) do
    if not listed[r.id] and Rules.MadeCheck(r.id, r.m) then
      view.events[#view.events + 1] = Rules.MadeEvent(r.id, r.m, view.teams)
    end
  end
  table.sort(view.events, function(a, b)
    if (a.start or 0) ~= (b.start or 0) then return (a.start or 0) < (b.start or 0) end
    return idLess(a.id, b.id)
  end)
  for _, t in pairs(view.teams) do t.rev = nil end

  -- Rosters: every part-1-held roster whose items keep the rules across parts is listed; complete ones get a lineup.
  -- A name keyFn cannot key keeps key nil and is never a duplicate by key.
  local raidOf = {}
  for _, ev in ipairs(view.events) do raidOf[ev.id] = ev end
  view.lineups, view.lineupOf = {}, {}
  local newest = {}
  for base, parts in pairs(gather(records, now, "g", Rules.RosterDrop(records, now))) do
    if parts[1] and parts[1].d.size then
      local head = parts[1].d
      local items, complete = assemble(parts, true)
      local good = Codec.RosterCheck(head.size, items)
      local seen, groups, reserve = {}, {}, {}
      for g = 1, head.size / 5 do groups[g] = { false, false, false, false, false } end
      for _, it in ipairs(good and items or {}) do
        local seat = { name = it.name, key = keyFn(it.name), role = it.role, off = it.off, class = it.class }
        if seat.key then
          if seen[seat.key] then good = false end
          seen[seat.key] = true
        end
        if it.group == 0 then reserve[#reserve + 1] = seat else groups[it.group][it.seat] = seat end
      end
      if good then
        local raid = head.event and raidOf[head.event]
        local name = head.name
        if name == "" then name = (raid and raid.title ~= "" and raid.title) or "Roster" end
        local l = { key = base, name = name, size = head.size, when = raid and raid.start or nil, event = head.event,
          by = parts[1].by, at = head.gen, made = head.at, complete = complete }
        view.lineups[#view.lineups + 1] = l
        if complete then
          view.lineupOf[base] = { key = base, name = name, size = head.size, when = l.when, event = head.event,
            by = l.by, at = head.gen, made = head.at, groups = groups, reserve = reserve }
        end
        -- ev.lineup: the newest listed save linked to the raid (ties to the larger key), nil while it is incomplete
        local cur = head.event and newest[head.event]
        if head.event and (not cur or l.at > cur.at or (l.at == cur.at and idLess(cur.key, l.key))) then
          newest[head.event] = l
        end
      end
    end
  end
  table.sort(view.lineups, function(a, b)
    if a.name ~= b.name then return a.name < b.name end
    return idLess(a.key, b.key)
  end)
  for _, ev in ipairs(view.events) do
    local l = newest[ev.id]
    -- a roster linked to the raid wins, even while it is arriving; else the groups the paste carried
    if l then ev.lineup = view.lineupOf[l.key] else ev.lineup = pasted[ev.id] end
  end
  return view
end

-- "arriving" for everyone on an incomplete event (f1454): the sign-up may sit in a part not held yet.
function Rules.Status(ev, meKey)
  if not ev.complete then return { state = "arriving" } end
  for _, s in ipairs(ev.signups or {}) do
    if meKey and s.key == meKey then return { state = "signed", signup = s } end
  end
  return { state = "none" }
end

function Rules.Age(held, now)
  if not held then return "no raid data yet", false end
  local at = tonumber(held.at)
  if not at then return "Raid-Helper time unknown, copied " .. duration(now - held.gen) .. " ago", true end
  return "data " .. duration(now - at) .. " old", now - at >= WARN_AGE
end

-- Monday-start weeks in local time. Each start is moved to its day's noon before stepping back to Monday, so a DST
-- change between them cannot move the date. A time date() cannot show (nil) keeps t and sorts last (f1490).
local function mondayNoon(t, dateFn)
  local d = dateFn("*t", t)
  if not d then return t end
  local noon = t - (d.hour * 3600 + d.min * 60 + d.sec) + 43200
  return noon - ((d.wday + 5) % 7) * DAY
end

local function dayKey(t, dateFn)
  local d = dateFn("*t", t)
  if not d then return math.huge end
  return d.year * 10000 + d.month * 100 + d.day
end

function Rules.Weeks(events, now, dateFn)
  local this = mondayNoon(now, dateFn)
  local thisKey, nextKey = dayKey(this, dateFn), dayKey(this + 7 * DAY, dateFn)
  local groups, byKey = {}, {}
  for _, ev in ipairs(events or {}) do
    local m = mondayNoon(ev.start or now, dateFn)
    local k = dayKey(m, dateFn)
    local g = byKey[k]
    if not g then
      local label = (k == thisKey and "This week") or (k == nextKey and "Next week") or ("Week of " .. (dateFn("%a %d %b", m) or "?"))
      g = { label = label, events = {}, sort = k }
      byKey[k] = g
      groups[#groups + 1] = g
    end
    g.events[#g.events + 1] = ev
  end
  table.sort(groups, function(a, b) return a.sort < b.sort end)
  for _, g in ipairs(groups) do g.sort = nil end
  return groups
end

-- Fail first (a failed attach never resolves), then wait for the roster, then pass.
function Rules.SelfCheck(o)
  if not o.attached then return "fail", "raids domain not attached: " .. tostring(o.why or "unknown reason") end
  if not o.known then return "wait", "waiting for the guild roster" end
  local view = o.view or { events = {}, incomplete = 0 }
  local n = #(view.events or {})
  local r = #(view.lineups or {})
  local text = n .. (n == 1 and " raid" or " raids") .. ", " .. (view.incomplete or 0) .. " incomplete"
    .. ", " .. r .. (r == 1 and " roster" or " rosters")
  if view.held then text = text .. ", " .. (Rules.Age(view.held, o.now)) else text = text .. ", no raid data yet" end
  return "pass", text
end
