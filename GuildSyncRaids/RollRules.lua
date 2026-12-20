local _, ns = ...
if not ns.M then return end

-- RollRules.lua: the pure rules of a loot roll. No client calls and no clock: times are passed in. A refusal is
-- nil, why. st is the roll state RR.Open makes.
-- Exports ns.RollRules (RR), with the constants RANGES, ENGLISH, ROLLTIME, MINTIME, MAXTIME, EXTRA, CHATMAX,
-- OTHERSMAX, WHYMAX (the longest council reason, in bytes), REFMAX (the longest ref Record makes), MAXENTRIES (the
-- most not-counted lines Add stores per round), COUNCILTIME (the council's seconds), COUNCILMAX (council names),
-- RESERVEMAX (the rows ReserveParse keeps), WARNTIME (#260: the seconds left at the roll's one warning line) and:
--   RR.ParseRoll(line, fmt) -> { name, roll, lo, hi } | nil    a /roll system line, fmt nil reads ENGLISH
--   RR.RollTime(v) -> seconds        RR.Open(t, opts) -> st    opts { item, suffix, count, rollTime, group, fill,
--     only, reserved } only = { [key] = true }: only those keys roll, on 100; another key is "not named" (Again
--     clears it). reserved = { [key] = true }: a reserved roll (st.reserved, kept by Again); in round 1 another key is
--     "no reserve" and 99 counts too; Record answers how "sr"
--   RR.Add(st, r, t) -> entry | nil, why                       RR.Typed(st, t, r) -> entry | nil, why
--     Add judges first and never refuses a roll that counts. It refuses "roll" (outside lo..hi or not whole); of the
--     lines that do not count it stores at most 3 per player per round ("repeat") and MAXENTRIES per round over all
--     players ("full"), and each line it drops this way raises st.dropped. Again starts the round's counts again.
--     Typed is never limited and also works after the time limit and after Close.
--   RR.Pick(st, i) / RR.Down(st, i) / RR.SetFill(st, key, on) -> true | nil, why   the leader's hand
--   RR.More(st, t) -> closesAt       RR.Close(st, t)           RR.IsOpen(st, t) -> bool    RR.Unread(st, n, t)
--   RR.Rank(st) -> entries           RR.Result(st) -> { kind, winners, tied, places, left, hi }  kind win, tie, de,
--     none; left = the copies nobody won (count less winners)
--   RR.Again(st, t, rollTime) -> true | nil, why               a roll-off of a tie
--   RR.Record(st, pick, at, session, n, place) -> award | nil, "ref" (ref over REFMAX, never cut)    RR.Correction(pick) -> fix    RR.DoneText(rec) -> text
--   RR.CouncilRecord(row, pick, at, session, place) -> award | nil, why ("who", "why", "others", "ref")    row { item,
--     suffix, n }, pick { who, why, others }
--   RR.CouncilWhy(case, why) -> why    case "time" | "nobody" (a council item rolled), any other case answers why
--   RR.CouncilRows(wants, info) -> rows (a bad wants or info answers {})    info { raid = { [key] = name }, guild =
--     { [key] = { class } }, standing = { [key] = "trial"|"fill" }, firstPull, council = { key }, added = { { key,
--     name } }, last = { [key] = { item, suffix, at } } }; row { key, name, class, standing ("raider", "trial",
--     "fill", "pug"), grey (nil, "trial", "fill-in", "not in the guild"), position, spec, has, changed, late, last,
--     sitsOut, hand }
--   RR.CouncilOthers(rows, winnerKey) -> text    RR.CouncilOffer(rows, left) -> nil | "open" | "main", keys
--   RR.CouncilNames(line) -> names | nil, why    commas split, at most COUNCILMAX
--   RR.ReserveParse(text, item, key) -> { rows, bad, notKept, why }    item(s) -> id, suffix | nil; key(name) -> key;
--     row { name, key, item, suffix, line }, bad { line, why }; past RESERVEMAX rows go to notKept; why "No line could
--     be read." when a line was there and no row came out. bad why: "no colon after the name", "no name before the
--     colon", "the name holds |, ~ or a control character", "the name is over 48 bytes", "the name is not a character
--     name" (key answered no string), "not an item link or id: <piece>", "no item after the colon"
--   RR.ReserveLimit(size) -> 1 | 2 (1 for a 10)
--   RR.ReserveCheck(rows, opts) -> { counted, notCounted }    opts { size, council = { [item] = true }, raid = { [key]
--     = name }, names = { [pastedKey] = memberKey } }; why "listed twice", "council item", "not in the raid", "over
--     the limit of <n>"
--   RR.Reservers(rows, item, suffix, raid, used) -> keys (sorted) | nil, count (raid nil)    used { [ref] = { key, item } }
--   RR.ReserveUse(used, ref, rec, key) -> used (a new table)
--   RR.ReserveRecord(row, who, at, session, place) -> award (how "sr", no roll) | nil, "who" | "ref"
--   RR.OpenLine(itemText, seconds), RR.AgainLine(itemText, names), RR.WinLine(itemText, recs),
--     RR.ReserveLine(itemText, names, seconds), RR.WarnLine(itemText) -> chat line (WarnLine, #260: "5 seconds left
--     to roll for <item>.")
--   RR.ResultLine(itemText, st) -> "Rolls for <item>[ (tie: A, B)]: Name roll label, ..." | nil (no counted roll)
--     (#256): the winners first (places settled in earlier rounds, then this round's), the tied next, then the other
--     counted rolls of this round in rank order; whole entries only, at most RR.CHATMAX bytes
--   RR.Channel(groupKind, leads) -> "RAID_WARNING" | "RAID" | "PARTY" | nil
--   RR.AwardChannel(choice, groupKind) -> "RAID_WARNING" | "RAID" | "PARTY" | "GUILD" | "OFFICER" | nil   the award
--     line's channel (#256) for the saved choice "RAID" | "RAID_WARNING" | "GUILD" | "OFFICER" | "OFF" (anything else
--     is "RAID_WARNING", today's channel); Raid and Raid warning are party chat in a party and nil solo; "OFF" is nil
-- Groups rank first to last: 1 team main spec, 2 fill-in main spec, 3 off spec, 4 disenchant.

local RR = { RANGES = { [100] = "ms", [99] = "os", [98] = "de" }, ENGLISH = "%s rolls %d (%d-%d)", ROLLTIME = 20,
  MINTIME = 10, MAXTIME = 60, EXTRA = 10, CHATMAX = 255, OTHERSMAX = 120, WHYMAX = 200, REFMAX = 64,
  MAXENTRIES = 80, COUNCILTIME = 120, COUNCILMAX = 3, RESERVEMAX = 120, WARNTIME = 5 }
ns.RollRules = RR

local PERPLAYER = 3 -- not-counted lines stored per player per round
local HOW = { "ms", "ms", "os", "de" }
local GROUPHI = { 100, 100, 99, 98 }
local LABEL = { ms = "main spec", os = "off spec", de = "disenchant", council = "council", sr = "soft reserve" }

local function isInt(v) return type(v) == "number" and v == math.floor(v) end
local function text(v) return type(v) == "string" and v or "" end
-- A name that may go into a chat line: a non-empty string with no "|" (no escape codes).
local function clean(n) return type(n) == "string" and n ~= "" and not n:find("|", 1, true) end

-- list of strings joined by sep, whole items only, at most max bytes.
local function join(list, sep, max)
  local out = ""
  for _, s in ipairs(list) do
    local nx = out == "" and s or out .. sep .. s
    if #nx > max then break end
    out = nx
  end
  return out
end

-- ---------- parse ----------

-- fmt (a RANDOM_ROLL_RESULT style format) -> { pat, map } where map[j] is the field slot (1 name, 2 roll, 3 lo, 4 hi)
-- of capture j; false when fmt is not a roll format with all four slots.
local function compile(fmt)
  local out, map, auto, i = { "^" }, {}, 0, 1
  while i <= #fmt do
    local c = fmt:sub(i, i)
    if c == "%" and fmt:sub(i + 1, i + 1) == "%" then
      out[#out + 1] = "%%"
      i = i + 2
    elseif c == "%" then
      local pos, kind, nx = fmt:match("^(%d*)%$?([sd])()", i + 1)
      if not kind then return false end
      auto = auto + 1
      map[#map + 1] = tonumber(pos) or auto
      out[#out + 1] = kind == "s" and "(.+)" or "(%d+)"
      i = nx
    else
      out[#out + 1] = c:find("^[%^%$%(%)%.%[%]%*%+%-%?]") and "%" .. c or c
      i = i + 1
    end
  end
  local slots = {}
  for _, s in ipairs(map) do slots[s] = true end
  if #map ~= 4 or not (slots[1] and slots[2] and slots[3] and slots[4]) then return false end
  return { pat = table.concat(out) .. "$", map = map }
end

local patterns = {}

-- A system chat line -> { name, roll, lo, hi }, or nil when it is not a roll line. fmt nil reads RR.ENGLISH.
function RR.ParseRoll(line, fmt)
  if fmt == nil then fmt = RR.ENGLISH end
  if type(line) ~= "string" or type(fmt) ~= "string" then return nil end
  local p = patterns[fmt]
  if p == nil then
    p = compile(fmt)
    patterns[fmt] = p
  end
  if not p then return nil end
  local caps, v = { line:match(p.pat) }, {}
  for j, slot in ipairs(p.map) do v[slot] = caps[j] end
  local out = { name = v[1], roll = tonumber(v[2]), lo = tonumber(v[3]), hi = tonumber(v[4]) }
  if not (out.name and out.roll and out.lo and out.hi) then return nil end
  return out
end

-- ---------- open and judge ----------

-- A whole number of seconds from MINTIME to MAXTIME, else ROLLTIME.
function RR.RollTime(v)
  if isInt(v) and v >= RR.MINTIME and v <= RR.MAXTIME then return v end
  return RR.ROLLTIME
end

function RR.Open(t, opts)
  opts = type(opts) == "table" and opts or {}
  t = type(t) == "number" and t or 0
  local secs = RR.RollTime(opts.rollTime)
  local st = { item = opts.item, suffix = opts.suffix,
    count = isInt(opts.count) and opts.count >= 1 and opts.count or 1,
    rollTime = secs, group = type(opts.group) == "table" and opts.group or {},
    fill = type(opts.fill) == "table" and opts.fill or {}, openedAt = t, closesAt = t + secs, round = 1, entries = {},
    settled = {}, unread = 0, dropped = 0 }
  -- opts.only: a roll among named keys, on 100 only; a key outside it is "not named".
  if type(opts.only) == "table" then
    st.tie, st.tieHi, st.only = {}, 100, true
    for k, v in pairs(opts.only) do
      if type(k) == "string" and v == true then st.tie[k] = true end
    end
  end
  -- opts.reserved: a roll among the reservers; in round 1 a key outside it is "no reserve" and 99 counts too.
  if type(opts.reserved) == "table" then
    st.tie, st.tieHi, st.reserved = {}, 100, true
    for k, v in pairs(opts.reserved) do
      if type(k) == "string" and v == true then st.tie[k] = true end
    end
  end
  return st
end

local function groupOf(st, key, hi)
  if hi == 100 then return st.fill[key] and 2 or 1 end
  return hi == 99 and 3 or 4
end

-- The player's counted roll in the current round, if any.
local function countedOf(st, key)
  for _, x in ipairs(st.entries) do
    if x.round == st.round and x.counted and x.key == key then return x end
  end
end

local function already(x) return "already rolled " .. x.roll .. ", " .. LABEL[HOW[x.group]] end

-- Why a key outside st.tie does not count.
local function outside(st)
  if st.reserved and st.round == 1 then return "no reserve" end
  return st.only and "not named" or "not in the tie"
end

-- The range hi when lo-hi is one of RANGES, else nil.
local function rangeHi(e) return e.lo == 1 and RR.RANGES[e.hi] and e.hi or nil end

-- Sets round, at, counted, why and (when counted) group on e. typed: entered by hand, so neither the time limit nor
-- Close applies (the window stops offering it once the roll is assigned).
local function judge(st, e, t, typed)
  e.round, e.at, e.counted = st.round, t, false
  local hi = rangeHi(e)
  if not st.group[e.key] then
    e.why = "not in the group"
  elseif not typed and (st.closed or t >= st.closesAt) then
    e.why = "too late"
  elseif st.tie and not st.tie[e.key] then
    e.why = outside(st)
  elseif not hi or (st.tie and hi ~= st.tieHi and not (st.reserved and st.round == 1 and hi == 99)) then
    e.why = e.lo .. "-" .. e.hi
  else
    local prior = countedOf(st, e.key)
    if prior then
      e.why = already(prior)
    else
      e.counted, e.group = true, groupOf(st, e.key, hi)
    end
  end
  return e
end

-- roll = { name, key, roll, lo, hi } -> the stored entry (counted or not, with why). A roll that counts is always
-- stored; a line that does not count is dropped (st.dropped + 1) past PERPLAYER of that key or MAXENTRIES in all this
-- round.
function RR.Add(st, r, t)
  if type(r) ~= "table" or type(r.name) ~= "string" or type(r.key) ~= "string" or not isInt(r.lo)
    or not isInt(r.hi) or type(t) ~= "number" then
    return nil, "not a roll"
  end
  if not isInt(r.roll) or r.roll < r.lo or r.roll > r.hi then return nil, "roll" end
  local e = judge(st, { name = r.name, key = r.key, roll = r.roll, lo = r.lo, hi = r.hi }, t, false)
  if not e.counted then
    local all, mine = 0, 0
    for _, x in ipairs(st.entries) do
      if x.round == e.round and not x.counted then
        all = all + 1
        if x.key == e.key then mine = mine + 1 end
      end
    end
    local why = mine >= PERPLAYER and "repeat" or all >= RR.MAXENTRIES and "full" or nil
    if why then
      st.dropped = (st.dropped or 0) + 1
      return nil, why
    end
  end
  st.entries[#st.entries + 1] = e
  return e
end

-- A roll typed in by the leader: { name, key, roll, hi }, lo is 1. Stored only when it counts.
function RR.Typed(st, t, r)
  if type(r) ~= "table" or type(r.name) ~= "string" or type(r.key) ~= "string" or type(t) ~= "number" then
    return nil, "not a roll"
  end
  if not RR.RANGES[r.hi] then return nil, "not a roll range" end
  if not isInt(r.roll) or r.roll < 1 or r.roll > r.hi then return nil, "roll 1 to " .. r.hi end
  local e = judge(st, { name = r.name, key = r.key, roll = r.roll, lo = 1, hi = r.hi, byHand = true }, t, true)
  if not e.counted then return nil, e.why end
  st.entries[#st.entries + 1] = e
  return e
end

-- ---------- by hand ----------

-- Makes entry i the player's counted roll in this round; the player's other counted roll stops counting.
function RR.Pick(st, i)
  local e = st.entries[i]
  if type(e) ~= "table" then return nil, "no such roll" end
  if e.round ~= st.round then return nil, "not in this round" end
  local hi = rangeHi(e)
  if not st.group[e.key] then return nil, "not in the group" end
  if st.tie and not st.tie[e.key] then return nil, outside(st) end
  if not hi then return nil, "not a roll range" end
  e.counted, e.why, e.byHand, e.group = true, nil, true, groupOf(st, e.key, hi)
  for _, x in ipairs(st.entries) do
    if x ~= e and x.round == st.round and x.key == e.key and x.counted then
      x.counted, x.why = false, already(e)
    end
  end
  return true
end

-- Moves a counted main-spec roll of this round to off spec.
function RR.Down(st, i)
  local e = st.entries[i]
  if type(e) ~= "table" then return nil, "no such roll" end
  if e.round ~= st.round then return nil, "not in this round" end
  if not e.counted or e.group > 2 then return nil, "not main spec" end
  e.group, e.byHand = 3, true
  return true
end

-- Marks key as a fill-in (on) or a team member; its counted main-spec roll moves group with it.
function RR.SetFill(st, key, on)
  if type(key) ~= "string" then return nil, "no player" end
  st.fill[key] = on and true or nil
  local e = countedOf(st, key)
  if e and e.group <= 2 then e.group = on and 2 or 1 end
  return true
end

-- ---------- time ----------

function RR.More(st, t)
  if type(t) ~= "number" then return st.closesAt end
  st.closesAt = math.max(st.closesAt, t) + RR.EXTRA
  return st.closesAt
end

function RR.Close(st, t)
  st.closed, st.closedAt = true, t
end

function RR.IsOpen(st, t)
  return not st.closed and type(t) == "number" and t < st.closesAt
end

-- The count of rollers not yet read rises while the roll is not closed, up to and at closesAt; frozen after.
function RR.Unread(st, n, t)
  if isInt(n) and n >= 0 and type(t) == "number" and not st.closed and t <= st.closesAt then st.unread = n end
end

-- ---------- outcome ----------

-- The current round's entries: counted by group, roll (high first), name; then the rest in arrival order.
function RR.Rank(st)
  local good, bad = {}, {}
  for _, e in ipairs(st.entries) do
    if e.round == st.round then
      if e.counted then good[#good + 1] = e else bad[#bad + 1] = e end
    end
  end
  table.sort(good, function(a, b)
    if a.group ~= b.group then return a.group < b.group end
    if a.roll ~= b.roll then return a.roll > b.roll end
    return a.name < b.name
  end)
  for _, e in ipairs(bad) do good[#good + 1] = e end
  return good
end

local function same(a, b) return a and b and a.group == b.group and a.roll == b.roll end

-- { kind, winners, tied, places, left, hi }: winners hold the places settled in earlier rounds first; a tie at the cut
-- gives the places above it as winners, the equal rolls as tied and hi as their range; left is the copies nobody won.
-- A roll-off nobody answers is a win for the settled places alone.
function RR.Result(st)
  local c, winners = {}, {}
  for _, e in ipairs(RR.Rank(st)) do if e.counted then c[#c + 1] = e end end
  for _, s in ipairs(st.settled) do winners[#winners + 1] = s.entry end
  local p = st.count - #st.settled
  if #c == 0 then
    return { kind = #winners > 0 and "win" or "none", winners = winners, tied = {}, places = #winners,
      left = st.count - #winners }
  end
  if p >= 1 and same(c[p], c[p + 1]) then
    local tied = {}
    for _, e in ipairs(c) do
      if same(e, c[p]) then
        tied[#tied + 1] = e
      elseif #tied == 0 then
        winners[#winners + 1] = e
      end
    end
    return { kind = "tie", winners = winners, tied = tied, places = #winners, left = st.count - #winners,
      hi = GROUPHI[c[p].group] }
  end
  for i = 1, math.min(p, #c) do winners[#winners + 1] = c[i] end
  local kind = (#st.settled == 0 and c[1].group == 4) and "de" or "win"
  return { kind = kind, winners = winners, tied = {}, places = #winners, left = st.count - #winners }
end

-- A roll-off of the tied players: the places above the tie are settled, a new round opens for the tied keys only.
function RR.Again(st, t, rollTime)
  local res = RR.Result(st)
  if res.kind ~= "tie" then return nil, "no tie" end
  if type(t) ~= "number" then return nil, "no time" end
  for i = #st.settled + 1, #res.winners do st.settled[i] = { key = res.winners[i].key, entry = res.winners[i] } end
  st.tie, st.only = {}, nil
  for _, e in ipairs(res.tied) do st.tie[e.key] = true end
  st.tieHi, st.round = res.hi, st.round + 1
  st.closesAt, st.closed = t + RR.RollTime(rollTime), nil
  return true
end

-- ---------- record ----------

-- pick = { entry } | { who, how, roll?, byHand = true } | { how = "bank" } -> the award table for the loot log.
function RR.Record(st, pick, at, session, n, place)
  if type(pick) ~= "table" then return nil, "no pick" end
  local ref = tostring(session) .. "." .. tostring(n) .. "." .. tostring(place)
  if #ref > RR.REFMAX then return nil, "ref" end
  local t, e = { item = st.item, suffix = st.suffix, at = at, ref = ref }, pick.entry
  if pick.how == "bank" then
    t.how = "bank"
  elseif type(e) == "table" then
    t.who, t.how, t.roll = e.name, st.reserved and "sr" or HOW[e.group], e.roll
    if e.byHand then t.why = "by hand" end
    local others = {}
    for _, x in ipairs(RR.Rank(st)) do
      if x.counted and x.key ~= e.key then others[#others + 1] = x.name end
    end
    local s = join(others, ", ", RR.OTHERSMAX)
    if s ~= "" then t.others = s end
  else
    t.who, t.how, t.roll, t.why = pick.who, pick.how, pick.roll, "by hand"
  end
  return t
end

local CASE = { time = "council: no decision in two minutes", nobody = "council: no Raider wanted it" }

-- A council decision -> the award table for the loot log, the ref shaped as RR.Record's.
function RR.CouncilRecord(row, pick, at, session, place)
  if type(row) ~= "table" or type(pick) ~= "table" then return nil, "no pick" end
  if not clean(pick.who) then return nil, "who" end
  if type(pick.why) ~= "string" or pick.why == "" or #pick.why > RR.WHYMAX then return nil, "why" end
  local others = text(pick.others)
  if #others > RR.OTHERSMAX then return nil, "others" end
  local ref = tostring(session) .. "." .. tostring(row.n) .. "." .. tostring(place)
  if #ref > RR.REFMAX then return nil, "ref" end
  return { item = row.item, suffix = row.suffix, who = pick.who, how = "council", why = pick.why,
    others = others ~= "" and others or nil, at = at, ref = ref }
end

-- The why of a council item that was rolled instead; why is RR.Record's (nil or "by hand").
function RR.CouncilWhy(case, why)
  local s = CASE[case]
  if not s then return why end
  return why and s .. ", " .. why or s
end

-- ---------- council table ----------

local GREY = { trial = "trial", fill = "fill-in", pug = "not in the guild" }

-- wants (ns.Wants rows) and info (see the header) -> the council table's rows: one per key, cut to info.raid; Raiders
-- with main spec first by position, then the other wish rows in wish order, then the hand-added rows.
function RR.CouncilRows(wants, info)
  if type(wants) ~= "table" or type(info) ~= "table" or type(info.raid) ~= "table" then return {} end
  local function tbl(v) return type(v) == "table" and v or {} end
  local guild, standing, last = tbl(info.guild), tbl(info.standing), tbl(info.last)
  local pull = type(info.firstPull) == "number" and info.firstPull or nil
  local council = {}
  for _, k in ipairs(tbl(info.council)) do council[k] = true end
  local seen, main, rest, hand = {}, {}, {}, {}
  local function make(k, name, w)
    local g = guild[k]
    local s = (standing[k] == "trial" or standing[k] == "fill") and standing[k]
      or (type(g) == "table" and "raider" or "pug")
    local changed = type(w.changed) == "number" and w.changed or nil
    seen[k] = true
    return { key = k, name = name, class = type(g) == "table" and text(g.class) or "", standing = s, grey = GREY[s],
      position = isInt(w.position) and w.position or nil, spec = (w.spec == "m" or w.spec == "o") and w.spec or nil,
      has = w.has == true, changed = changed, late = pull ~= nil and changed ~= nil and changed > pull,
      last = type(last[k]) == "table" and last[k] or nil, sitsOut = council[k] == true, hand = w == hand }
  end
  for _, w in ipairs(wants) do
    if type(w) == "table" and type(w.key) == "string" and not seen[w.key] and info.raid[w.key] ~= nil
      and clean(w.name) then
      local r = make(w.key, w.name, w)
      local list = (r.standing == "raider" and r.spec == "m") and main or rest
      list[#list + 1] = r
    end
  end
  for i, r in ipairs(main) do r.order = i end
  table.sort(main, function(a, b)
    local pa, pb = a.position or math.huge, b.position or math.huge
    if pa ~= pb then return pa < pb end
    return a.order < b.order
  end)
  for _, r in ipairs(main) do r.order = nil end
  for _, r in ipairs(rest) do main[#main + 1] = r end
  for _, h in ipairs(tbl(info.added)) do
    if type(h) == "table" and type(h.key) == "string" and not seen[h.key] and clean(h.name) then
      main[#main + 1] = make(h.key, h.name, hand)
    end
  end
  return main
end

-- The other rows' names for a council award: row order, whole names, at most OTHERSMAX bytes, the winner left out.
function RR.CouncilOthers(rows, winnerKey)
  local names = {}
  for _, r in ipairs(type(rows) == "table" and rows or {}) do
    if type(r) == "table" and r.key ~= winnerKey and clean(r.name) then names[#names + 1] = r.name end
  end
  return join(names, ", ", RR.OTHERSMAX)
end

-- What the council view offers with left seconds to go: "main" and the Raider main-spec keys once time is up, "open"
-- (and no keys) when no Raider wants it for main spec, else nil.
function RR.CouncilOffer(rows, left)
  local keys = {}
  for _, r in ipairs(type(rows) == "table" and rows or {}) do
    if type(r) == "table" and r.standing == "raider" and r.spec == "m" and type(r.key) == "string" then
      keys[#keys + 1] = r.key
    end
  end
  if #keys == 0 then return "open", keys end
  if type(left) == "number" and left <= 0 then return "main", keys end
  return nil
end

-- One typed line -> the council's names (commas split it, spaces around a name trimmed), at most COUNCILMAX.
function RR.CouncilNames(line)
  if type(line) ~= "string" then return nil, "not text" end
  local names = {}
  for piece in (line .. ","):gmatch("([^,]*),") do
    local n = piece:match("^%s*(.-)%s*$")
    if n ~= "" then
      -- names go on the wire (kind C O field 12): no "~", no "|", no control byte
      if n:find("[%z\1-\31~|]") then return nil, "a name holds ~, | or a control character" end
      names[#names + 1] = n
    end
  end
  if #names > RR.COUNCILMAX then return nil, "at most " .. RR.COUNCILMAX .. " names" end
  return names
end

-- ---------- reserves ----------

local NAMEMAX = 48 -- SW.KEYMAX's value; RollRules stays free of SessionWire

-- The item pieces of s: split at commas outside an item link, each trimmed, empty ones left out.
local function pieces(s)
  local out, cur, i = {}, {}, 1
  local function push()
    local p = table.concat(cur):match("^%s*(.-)%s*$")
    if p ~= "" then out[#out + 1] = p end
    cur = {}
  end
  while i <= #s do
    if s:sub(i, i) == "," then
      push()
      i = i + 1
    else
      local _, e = s:find("^|c%x+|H.-|h%[.-%]|h|r", i)
      if not e then _, e = s:find("^|H.-|h%[.-%]|h", i) end
      e = e or i
      cur[#cur + 1] = s:sub(i, e)
      i = e + 1
    end
  end
  push()
  return out
end

local function nameWhy(name)
  if name == "" then return "no name before the colon" end
  if name:find("[%z\1-\31~|]") then return "the name holds |, ~ or a control character" end
  if #name > NAMEMAX then return "the name is over " .. NAMEMAX .. " bytes" end
end

-- One pasted list -> { rows, bad, notKept, why }; item(s) -> id, suffix | nil reads one piece, key(name) the key rule.
function RR.ReserveParse(s, item, key)
  local res, seen = { rows = {}, bad = {}, notKept = {} }, false
  local n = 0
  for raw in (text(s) .. "\n"):gmatch("([^\n]*)\n") do
    n = n + 1
    local ln = raw:gsub("\r$", ""):match("^%s*(.-)%s*$")
    if ln ~= "" and ln:sub(1, 1) ~= "#" then
      seen = true
      local function bad(why) res.bad[#res.bad + 1] = { line = n, why = why } end
      local c = ln:find(":", 1, true)
      local name = c and ln:sub(1, c - 1):match("^%s*(.-)%s*$")
      local nameBad = name and nameWhy(name)
      local k = name and not nameBad and key(name)
      if not c then
        bad("no colon after the name")
      elseif nameBad then
        bad(nameBad)
      elseif type(k) ~= "string" then
        bad("the name is not a character name")
      else
        local list = pieces(ln:sub(c + 1))
        if #list == 0 then bad("no item after the colon") end
        for _, p in ipairs(list) do
          local id, suffix = item(p)
          if type(id) ~= "number" then
            bad("not an item link or id: " .. p)
          else
            local into = #res.rows < RR.RESERVEMAX and res.rows or res.notKept
            into[#into + 1] = { name = name, key = k, item = id, suffix = suffix, line = n }
          end
        end
      end
    end
  end
  if seen and #res.rows == 0 then res.why = "No line could be read." end
  return res
end

-- Reserves per member: 1 in a 10, else 2.
function RR.ReserveLimit(size)
  return size == 10 and 1 or 2
end

-- rows (ReserveParse's) and opts { size, council, raid, names } -> { counted, notCounted }; rows are not changed.
function RR.ReserveCheck(rows, opts)
  opts = type(opts) == "table" and opts or {}
  local function tbl(v) return type(v) == "table" and v or {} end
  local council, raid, names = tbl(opts.council), tbl(opts.raid), tbl(opts.names)
  local limit = RR.ReserveLimit(opts.size)
  local out, seen, per = { counted = {}, notCounted = {} }, {}, {}
  for _, r in ipairs(tbl(rows)) do
    if type(r) == "table" and type(r.key) == "string" then
      local k = type(names[r.key]) == "string" and names[r.key] or r.key
      local id = k .. "\0" .. tostring(r.item) .. "\0" .. tostring(r.suffix)
      local why = seen[id] and "listed twice" or council[r.item] and "council item"
        or raid[k] == nil and "not in the raid" or (per[k] or 0) >= limit and "over the limit of " .. limit or nil
      seen[id] = true
      if why then
        out.notCounted[#out.notCounted + 1] = { name = r.name, key = k, item = r.item, suffix = r.suffix, why = why }
      else
        per[k] = (per[k] or 0) + 1
        out.counted[#out.counted + 1] = { key = k, name = r.name, item = r.item, suffix = r.suffix }
      end
    end
  end
  return out
end

-- The keys (sorted) holding an unused reserve on item/suffix who are in raid; raid nil answers nil and their count.
function RR.Reservers(rows, item, suffix, raid, used)
  local spent, seen, keys, n = {}, {}, {}, 0
  for _, u in pairs(type(used) == "table" and used or {}) do
    if type(u) == "table" and type(u.key) == "string" then spent[u.key .. "\0" .. tostring(u.item)] = true end
  end
  for _, r in ipairs(type(rows) == "table" and rows or {}) do
    if type(r) == "table" and type(r.key) == "string" and r.item == item and (r.suffix == nil or r.suffix == suffix)
      and not spent[r.key .. "\0" .. tostring(item)] and not seen[r.key] then
      seen[r.key] = true
      n = n + 1
      if type(raid) == "table" and raid[r.key] ~= nil then keys[#keys + 1] = r.key end
    end
  end
  if type(raid) ~= "table" then return nil, n end
  table.sort(keys)
  return keys
end

-- A new used table: an sr record spends key's reserve under ref, any other record clears ref.
function RR.ReserveUse(used, ref, rec, key)
  local out = {}
  for k, v in pairs(type(used) == "table" and used or {}) do out[k] = v end
  if ref == nil then return out end
  if type(rec) == "table" and rec.how == "sr" and type(key) == "string" then
    out[ref] = { key = key, item = rec.item }
  else
    out[ref] = nil
  end
  return out
end

-- A reserve given without a roll -> the award table for the loot log, the ref shaped as RR.Record's.
function RR.ReserveRecord(row, who, at, session, place)
  if type(row) ~= "table" then return nil, "no pick" end
  if not clean(who) then return nil, "who" end
  local ref = tostring(session) .. "." .. tostring(row.n) .. "." .. tostring(place)
  if #ref > RR.REFMAX then return nil, "ref" end
  return { item = row.item, suffix = row.suffix, who = who, how = "sr", at = at, ref = ref }
end

-- The raid line of a reserved roll: the reservers' names, whole, within CHATMAX; never 98.
function RR.ReserveLine(itemText, names, seconds)
  local list = {}
  for _, n in ipairs(type(names) == "table" and names or {}) do
    if clean(n) then list[#list + 1] = n end
  end
  local head = "Reserved roll for " .. text(itemText) .. ": "
  local tail = ". /roll 100 main spec, /roll 99 off spec. " .. (isInt(seconds) and seconds or RR.ROLLTIME) .. " s."
  return head .. join(list, ", ", RR.CHATMAX - #head - #tail) .. tail
end

-- The change sent for an award set by hand: every field named, false for none.
function RR.Correction(pick)
  if type(pick) ~= "table" then return nil, "no pick" end
  local e = type(pick.entry) == "table" and pick.entry or {}
  local bank = pick.how == "bank"
  return { who = not bank and (pick.who or e.name) or false, how = pick.how or HOW[e.group],
    roll = not bank and (pick.roll or e.roll) or false, why = "by hand" }
end

local function rollText(rec)
  return (LABEL[rec.how] or "?") .. (type(rec.roll) == "number" and " " .. rec.roll or "")
end

function RR.DoneText(rec)
  if type(rec) ~= "table" then return "" end
  if rec.how == "bank" then return "Guild bank" end
  if rec.how == "council" then return text(rec.who) .. ", council" end
  local why = text(rec.why)
  local hand = why == "by hand" or why:sub(-#", by hand") == ", by hand"
  return text(rec.who) .. ", " .. rollText(rec) .. (hand and " (by hand)" or "")
end

-- ---------- chat ----------

function RR.OpenLine(itemText, seconds)
  return "Roll for " .. text(itemText) .. ": /roll 100 main spec, /roll 99 off spec, /roll 98 disenchant. "
    .. (isInt(seconds) and seconds or RR.ROLLTIME) .. " s."
end

function RR.WarnLine(itemText)
  return RR.WARNTIME .. " seconds left to roll for " .. text(itemText) .. "."
end

function RR.AgainLine(itemText, names)
  local list = {}
  for _, n in ipairs(type(names) == "table" and names or {}) do
    if clean(n) then list[#list + 1] = n end
  end
  local head = "Roll again for " .. text(itemText) .. ": "
  return head .. join(list, ", ", RR.CHATMAX - #head)
end

function RR.WinLine(itemText, recs)
  local pieces = {}
  for _, r in ipairs(type(recs) == "table" and recs or {}) do
    if type(r) == "table" and r.how == "bank" then
      pieces[#pieces + 1] = "the guild bank"
    elseif type(r) == "table" and clean(r.who) then
      pieces[#pieces + 1] = r.who .. " (" .. rollText(r) .. ")"
    end
  end
  local head = text(itemText) .. " goes to "
  return head .. join(pieces, ", ", RR.CHATMAX - #head)
end

function RR.ResultLine(itemText, st)
  if type(st) ~= "table" or type(st.entries) ~= "table" then return nil end
  local res = RR.Result(st)
  if #res.winners == 0 and #res.tied == 0 then return nil end
  local list, seen = {}, {}
  local function add(e)
    if seen[e] or not clean(e.name) then return end
    seen[e] = true
    list[#list + 1] = e.name .. " " .. e.roll .. " " .. LABEL[HOW[e.group]]
  end
  for _, e in ipairs(res.winners) do add(e) end
  for _, e in ipairs(res.tied) do add(e) end
  for _, e in ipairs(RR.Rank(st)) do if e.counted then add(e) end end
  local head = "Rolls for " .. text(itemText)
  if #res.tied > 0 then
    local names = {}
    for _, e in ipairs(res.tied) do if clean(e.name) then names[#names + 1] = e.name end end
    head = head .. " (tie: " .. join(names, ", ", RR.OTHERSMAX) .. ")"
  end
  head = head .. ": "
  local body = join(list, ", ", RR.CHATMAX - #head)
  if body == "" then return nil end
  return head .. body
end

function RR.Channel(groupKind, leads)
  if groupKind == "raid" then return leads and "RAID_WARNING" or "RAID" end
  if groupKind == "party" then return "PARTY" end
  return nil
end

local OWN = { GUILD = true, OFFICER = true }
function RR.AwardChannel(choice, groupKind)
  if choice == "OFF" then return nil end
  if OWN[choice] then return choice end
  if groupKind == "party" then return "PARTY" end
  if groupKind ~= "raid" then return nil end
  return choice == "RAID" and "RAID" or "RAID_WARNING"
end
