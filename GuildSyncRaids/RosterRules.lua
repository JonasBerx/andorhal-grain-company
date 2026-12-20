local _, ns = ...
if not ns.M then return end
-- RosterRules.lua: ticket 56 stage C, the pure draft rules and the lineup lines. No client calls.
-- A draft: { id, name, size, event, finish, made, groups = { [g] = { seat|false x5 } }, reserve = { seat... } };
-- seat = { name, class, role, off, out }. place = { g = n, s = n }, g 0 = reserve position s. Every edit runs on a
-- copy, then R.Check; a refusal leaves the draft unchanged and answers nil, reason. Names are answered raw (the
-- caller escapes), except the texts R.Matches answers, which are escaped.
-- Who may be added (d124): a guild member at level R.MIN_LEVEL or above, read through ctx = { keyFn, rows, ready,
-- level }: rows are the guild rows by key, ready is false until the guild list is whole, and a member's level is the
-- row's own `level`, else ctx.level(key). Seats that are there already are never checked against it (R.Mark only
-- names them).

local R = {}
ns.RosterRules = R

R.MAX_DRAFTS, R.MAX_RESERVE, R.TITLE_MAX = 12, 20, 40
R.MIN_LEVEL = 60 -- a roster takes guild members at this level or above; read when a rule runs

local NAME_RULE = "A character name is letters only, 2 to 25 of them, with at most one space."
local TOO_LONG = "That name is too long to share."
local TITLE_LONG = "A roster name is 40 characters at most."
local PIPE = "A roster name cannot hold the | sign."
local NO_TITLE = "Give the roster a name."
local SIZE = "A roster is 10, 20 or 40 players."
local GONE = "That draft is gone."
local FULL = "12 drafts at most."
local LINKED = "Another draft is linked to that raid."
local TAKEN = "That seat is taken."
local RESERVE = "The reserve list holds 20 at most."
local NO_SEAT = "That seat is not on this roster."
local NOBODY = "Nobody sits there."
local TOO_BIG = "This roster is too big to share."
local UNREADABLE = "This draft cannot be read."
local LOADING = "The guild list is still loading."
local NO_LEVELS = "Levels are not known yet."
local WIDEST_GEN = 4102444800 -- the widest gen cell Codec reads

-- The class words Codec writes (the class menu of a seat outside the guild) and the role letters with their words.
local WORDS = { "Warrior", "Paladin", "Hunter", "Rogue", "Priest", "Shaman", "Mage", "Warlock", "Druid",
  "Death Knight", "Monk", "Demon Hunter", "Evoker" }
local ROLE_WORD = { T = "tank", H = "healer", D = "dps" }
-- The short class words of the editor's per-class counts.
local SHORT = { Warrior = "War", Paladin = "Pal", Hunter = "Hun", Rogue = "Rog", Priest = "Pri", Shaman = "Sha", Mage = "Mag",
  Warlock = "Lock", Druid = "Dru", ["Death Knight"] = "DK", Monk = "Monk", ["Demon Hunter"] = "DH", Evoker = "Evo" }
R.SHORT = SHORT
R.CLASS_WORDS, R.ROLE_WORD = WORDS, ROLE_WORD
local SIGNUP_ROLE = { Tank = "T", Healer = "H", ["Melee DPS"] = "D", ["Ranged DPS"] = "D" }
local CLASS_ROLE = { Warrior = "T", Priest = "H", Paladin = "H", Druid = "H", Shaman = "H" }

local function lower(n) return type(n) == "string" and string.lower(n) or nil end

local function copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = copy(x) end
  return out
end

-- A seat to read: a table with a string name (a hand-edited seat that is not is skipped).
local function seatOk(x) return type(x) == "table" and type(x.name) == "string" end

-- fn(seat) for every taken seat of a draft or lineup l: its groups, then its reserve.
local function eachSeat(l, fn)
  for _, grp in ipairs(type(l.groups) == "table" and l.groups or {}) do
    if type(grp) == "table" then
      for s = 1, 5 do if seatOk(grp[s]) then fn(grp[s]) end end
    end
  end
  for _, x in ipairs(type(l.reserve) == "table" and l.reserve or {}) do if seatOk(x) then fn(x) end end
end

local function validSize(size) return size == 10 or size == 20 or size == 40 end

local function emptyGroups(size)
  local groups = {}
  for g = 1, size / 5 do groups[g] = { false, false, false, false, false } end
  return groups
end

-- ---------- class words ----------

function R.Token(class)
  if type(class) ~= "string" then return nil end
  local t = string.upper((string.gsub(class, "%s", "")))
  if t == "" then return nil end
  return t
end

local WORD_OF = {}
for _, w in ipairs(WORDS) do WORD_OF[R.Token(w)] = w end
function R.Word(class)
  local t = R.Token(class)
  return t and WORD_OF[t] or nil
end

-- ---------- names ----------

-- One two-byte letter: U+00C0-U+00FF less U+00D7 and U+00F7, U+0100-U+024F, U+0400-U+047F.
local function letter2(a, b)
  if not b or b < 0x80 or b > 0xBF then return false end
  if a == 0xC3 then return b ~= 0x97 and b ~= 0xB7 end
  if a >= 0xC4 and a <= 0xC8 then return true end
  if a == 0xC9 then return b <= 0x8F end
  return a == 0xD0 or a == 0xD1
end

function R.Name(text)
  if type(text) ~= "string" then return nil, NAME_RULE end
  local s = string.match((string.gsub(text, "%s+", " ")), "^ ?(.-) ?$")
  local n, i, spaces = 0, 1, 0
  while i <= #s do
    local b = string.byte(s, i)
    if b == 32 then
      spaces = spaces + 1
      if spaces > 1 then return nil, NAME_RULE end
      i = i + 1
    elseif (b >= 65 and b <= 90) or (b >= 97 and b <= 122) then
      i = i + 1
    elseif letter2(b, string.byte(s, i + 1)) then
      i = i + 2
    else
      return nil, NAME_RULE
    end
    n = n + 1
  end
  if n < 2 or n > 25 then return nil, NAME_RULE end
  if #s > 40 then return nil, TOO_LONG end
  return s
end

-- A roster name: no |, controls stripped, spaces trimmed, at most R.TITLE_MAX characters (UTF-8 lead bytes, as Codec).
local function title(text)
  local s = tostring(text or "")
  if string.find(s, "|", 1, true) then return nil, PIPE end
  s = string.gsub(s, "[%z\1-\31\127]", "")
  s = string.match(s, "^%s*(.-)%s*$")
  local count = 0
  for i = 1, #s do
    local b = string.byte(s, i)
    if b < 128 or b > 191 then count = count + 1 end
  end
  if count == 0 then return nil, NO_TITLE end
  if count > R.TITLE_MAX then return nil, TITLE_LONG end
  return s
end

-- ---------- ids ----------

-- A time id plus one, on the string (carry, no tonumber); nil past 20 digits.
function R.NextId(id)
  if type(id) ~= "string" or not string.match(id, "^%d+$") then return nil end
  local digits = {}
  for k = 1, #id do digits[k] = string.sub(id, k, k) end
  local i = #id
  while i >= 1 do
    if digits[i] == "9" then
      digits[i] = "0"
      i = i - 1
    else
      digits[i] = string.char(string.byte(digits[i]) + 1)
      break
    end
  end
  local out = table.concat(digits)
  if i == 0 then out = "1" .. out end
  if #out > 20 then return nil end
  return out
end

local function raidId(id) return type(id) == "string" and string.match(id, "^%d+$") ~= nil and #id <= 20 end

-- Another draft in drafts (not d) linked to raid id.
local function linkedElsewhere(drafts, id, d)
  for _, x in pairs(drafts or {}) do
    if type(x) == "table" and x ~= d and x.event == id then return true end
  end
  return false
end

-- ---------- check ----------

-- A draft time cell: nil, or a whole number in [0, WIDEST_GEN] (security f2).
local function timeCell(x)
  return x == nil or (type(x) == "number" and x >= 0 and x <= WIDEST_GEN and math.floor(x) == x)
end

function R.Check(d, keyFn)
  keyFn = keyFn or lower
  if type(d) ~= "table" or not validSize(d.size) then return nil, SIZE end
  -- A hand-edited saved draft (security f2, review f2): the id and event are digit strings, the times numbers.
  if not raidId(d.id) or not (d.event == nil or raidId(d.event)) or not timeCell(d.finish) or not timeCell(d.made) then
    return nil, UNREADABLE
  end
  if type(d.name) ~= "string" then return nil, NO_TITLE end
  local named, whyT = title(d.name)
  if not named then return nil, whyT end
  local items, seen = {}, {}
  local function add(x, g, s)
    if type(x) ~= "table" or type(x.name) ~= "string" or x.name == "" then return NOBODY end
    if #x.name > 40 then return TOO_LONG end
    local key = keyFn(x.name)
    if key then
      if seen[key] then return x.name .. " is already on this roster." end
      seen[key] = true
    end
    items[#items + 1] = { group = g, seat = s, name = x.name }
  end
  for g, grp in pairs(d.groups or {}) do
    if type(g) ~= "number" or type(grp) ~= "table" then return nil, NO_SEAT end
    for s = 1, 5 do
      if grp[s] then
        local why = add(grp[s], g, s)
        if why then return nil, why end
      end
    end
  end
  for _, x in ipairs(d.reserve or {}) do
    local why = add(x, 0, 0)
    if why then return nil, why end
  end
  local good, why = ns.Codec.RosterCheck(d.size, items)
  if not good then
    if why == "reserve" then return nil, RESERVE end
    if why == "taken" then return nil, TAKEN end
    if why == "person" then return nil, "Someone is on this roster twice." end
    return nil, NO_SEAT
  end
  local bodies = ns.Codec.EncodeRoster({ id = d.id, name = d.name, size = d.size, event = d.event, finish = d.finish,
    groups = d.groups, reserve = d.reserve }, WIDEST_GEN, d.made)
  if type(bodies) ~= "table" then return nil, TOO_BIG end
  return true
end

-- Run change on a copy of d, check the copy, then put its fields back into d (the same table).
local function apply(d, change, keyFn)
  if type(d) ~= "table" then return nil, GONE end
  local c = copy(d)
  local res, why = change(c)
  if res == nil then return nil, why end
  local good, whyC = R.Check(c, keyFn)
  if not good then return nil, whyC end
  for k in pairs(d) do d[k] = nil end
  for k, v in pairs(c) do d[k] = v end
  return res
end

-- ---------- drafts ----------

function R.New(drafts, opts, t, heldKeys)
  drafts, opts, heldKeys = drafts or {}, opts or {}, heldKeys or {}
  local count = 0
  for _, x in pairs(drafts) do if type(x) == "table" then count = count + 1 end end
  if count >= R.MAX_DRAFTS then return nil, FULL end
  local name, whyT = title(opts.name)
  if not name then return nil, whyT end
  if not validSize(opts.size) then return nil, SIZE end
  local event = opts.event
  if event ~= nil then
    if not raidId(event) then return nil, "That raid cannot be linked." end
    if linkedElsewhere(drafts, event, nil) then return nil, LINKED end
  end
  local function used(id)
    if drafts[id] or heldKeys["g" .. id] then return true end
    for _, x in pairs(drafts) do if type(x) == "table" and x.id == id then return true end end
    return false
  end
  local id
  if event ~= nil and not used(event) then
    id = event
  else
    id = tostring(t)
    while id and used(id) do id = R.NextId(id) end
    if not id or not raidId(id) then return nil, "No free id for this draft." end
  end
  local d = { id = id, name = name, size = opts.size, event = event, finish = event and opts.finish or nil, made = t,
    groups = emptyGroups(opts.size), reserve = {} }
  local good, why = R.Check(d)
  if not good then return nil, why end
  return d
end

-- A held lineup (Rules.View lineupOf) copied into a draft for editing (plan D5, D6). head is its Rules.RosterHead.
-- Person names are copied raw; the title loses every | (| is not a pattern sign) and an empty result becomes Roster.
-- drafts[id] itself (Take theirs) is not counted toward the cap or the link check. Reads only; answers the new
-- draft (the caller stores it), or nil and the sentence.
function R.FromLineup(l, head, t, drafts, keyFn, rows)
  drafts, keyFn, rows = drafts or {}, keyFn or lower, rows or {}
  if type(l) ~= "table" or type(head) ~= "table" or head.mixed or head.newer then
    return nil, "This roster is still arriving."
  end
  local id = type(l.key) == "string" and string.sub(l.key, 2) or nil
  if string.sub(tostring(l.key), 1, 1) ~= "g" or not raidId(id) then return nil, GONE end
  local count = 0
  for k, x in pairs(drafts) do if type(x) == "table" and k ~= id then count = count + 1 end end
  if count >= R.MAX_DRAFTS then return nil, FULL end
  if l.event ~= nil and linkedElsewhere(drafts, l.event, drafts[id]) then return nil, LINKED end
  if not validSize(l.size) then return nil, SIZE end
  local name, whyT = title((string.gsub(tostring(l.name or ""), "|", "")))
  if not name then
    if whyT ~= NO_TITLE then return nil, whyT end
    name = "Roster"
  end
  local function seatOf(x)
    local k = keyFn(x.name)
    return { name = x.name, class = x.class, role = x.role, off = x.off, out = not (k and rows[k]) or nil }
  end
  local groups = emptyGroups(l.size)
  for g = 1, #groups do
    local grp = type(l.groups) == "table" and l.groups[g]
    if type(grp) == "table" then
      for s = 1, 5 do if seatOk(grp[s]) then groups[g][s] = seatOf(grp[s]) end end
    end
  end
  local reserve = {}
  for _, x in ipairs(type(l.reserve) == "table" and l.reserve or {}) do
    if seatOk(x) then reserve[#reserve + 1] = seatOf(x) end
  end
  local d = { id = id, name = name, size = l.size, event = l.event, finish = head.finish, made = l.made or t,
    groups = groups, reserve = reserve, base = l.at, baseBy = l.by }
  local good, why = R.Check(d, keyFn)
  if not good then return nil, why end
  return d
end

function R.Discard(drafts, id)
  if type(drafts) ~= "table" or id == nil or drafts[id] == nil then return nil, GONE end
  drafts[id] = nil
  return true
end

function R.Rename(d, text)
  local name, why = title(text)
  if not name then return nil, why end
  return apply(d, function(c) c.name = name; return true end)
end

function R.Link(d, event, drafts)
  if event ~= nil then
    if type(event) ~= "table" or not raidId(event.id) then return nil, "That raid cannot be linked." end
    if linkedElsewhere(drafts, event.id, d) then return nil, LINKED end
  end
  return apply(d, function(c)
    c.event = event and event.id or nil
    c.finish = event and event.finish or nil
    return true
  end)
end

function R.Resize(d, size)
  if not validSize(size) then return nil, SIZE end
  return apply(d, function(c)
    local from, to = #c.groups, size / 5
    for g = to + 1, from do
      for s = 1, 5 do
        if c.groups[g][s] then
          return nil, "Move the people out of groups " .. (to + 1) .. " to " .. from .. " first."
        end
      end
    end
    for g = to + 1, from do c.groups[g] = nil end
    for g = from + 1, to do c.groups[g] = { false, false, false, false, false } end
    c.size = size
    return true
  end)
end

-- ---------- seats ----------

-- The value at a place (false for an empty seat), or nil, reason for a place not on the roster.
local function at(c, p)
  if type(p) ~= "table" then return nil, NO_SEAT end
  if p.g == 0 then
    local x = c.reserve[p.s]
    if x == nil then return nil, NO_SEAT end
    return x
  end
  local grp = c.groups[p.g]
  if type(grp) ~= "table" or type(p.s) ~= "number" or p.s < 1 or p.s > 5 then return nil, NO_SEAT end
  return grp[p.s]
end

local function put(c, p, v)
  if p.g == 0 then c.reserve[p.s] = v else c.groups[p.g][p.s] = v end
end

-- The reserve with emptied places closed up.
local function close(c)
  local out = {}
  for i = 1, table.maxn(c.reserve) do if c.reserve[i] then out[#out + 1] = c.reserve[i] end end
  c.reserve = out
end

function R.FirstRole(name, key, ctx)
  ctx = ctx or {}
  local keyFn = ctx.keyFn or lower
  key = key or keyFn(name)
  if key == nil then return nil end
  for _, s in ipairs(ctx.signups or {}) do
    if (s.key or keyFn(s.character)) == key and SIGNUP_ROLE[s.role] then return SIGNUP_ROLE[s.role] end
  end
  local best, role
  for _, l in ipairs(ctx.lineups or {}) do
    local found, r = false, nil
    eachSeat(l, function(x)
      if type(x) == "table" and (x.key or keyFn(x.name)) == key then found, r = true, x.role end
    end)
    if found then
      local la, ba = tonumber(l.at) or 0, best and (tonumber(best.at) or 0)
      local lk, bk = tostring(l.key or ""), best and tostring(best.key or "")
      if not best or la > ba or (la == ba and (#lk > #bk or (#lk == #bk and lk > bk))) then best, role = l, r end
    end
  end
  return role
end

-- ---------- who may be added (d124) ----------

-- The guild row of key when that member may be added; else nil and why: "loading" (the guild list is not whole),
-- "guild" (not on it), "unknown" (no level is known; then the row) or "level" (then the row and the level).
function R.Eligible(key, ctx)
  ctx = ctx or {}
  if ctx.ready == false then return nil, "loading" end
  local row = key ~= nil and type(ctx.rows) == "table" and ctx.rows[key] or nil
  if type(row) ~= "table" or type(row.name) ~= "string" then return nil, "guild" end
  local level = row.level
  if type(level) ~= "number" and type(ctx.level) == "function" then
    local asked = ctx.level(key) -- a local first: the read may answer no value
    level = asked
  end
  if type(level) ~= "number" then return nil, "unknown", row end
  if level < R.MIN_LEVEL then return nil, "level", row, level end
  return row
end

-- R.Eligible's refusal as a sentence about name.
local function refusal(name, why, level)
  if why == "loading" then return LOADING end
  if why == "level" then
    return name .. " is level " .. level .. "; a roster takes level " .. R.MIN_LEVEL .. " guild members."
  end
  if why == "unknown" then return name .. "'s level is not known yet." end
  return name .. " is not in the guild."
end

-- Why a seat's person may not be added today, for the mark on a seat that is kept: "not in the guild" or
-- "level 34". nil for a member who may, for a level that is not known and while the guild list is not whole.
function R.Mark(seat, ctx)
  if not seatOk(seat) then return nil end
  ctx = ctx or {}
  local keyFn = ctx.keyFn or lower
  local row, why, _, level = R.Eligible(seat.key or keyFn(seat.name), ctx)
  if row then return nil end
  if why == "guild" then return "not in the guild" end
  if why == "level" then return "level " .. level end
  return nil
end

-- The row of ctx.raid (the current raid group: { { name, key, class }, ... }, #254) whose key is key, or nil.
local function raidRow(key, ctx)
  if key == nil or type(ctx.raid) ~= "table" then return nil end
  for _, r in ipairs(ctx.raid) do
    if type(r) == "table" and r.key == key and type(r.name) == "string" then return r end
  end
  return nil
end

-- The place key sits at in d ({ g, s }, g 0 = the reserve), or nil.
function R.Find(d, key, keyFn)
  keyFn = keyFn or lower
  if type(d) ~= "table" or key == nil then return nil end
  for g, grp in ipairs(type(d.groups) == "table" and d.groups or {}) do
    if type(grp) == "table" then
      for s = 1, 5 do if seatOk(grp[s]) and keyFn(grp[s].name) == key then return { g = g, s = s } end end
    end
  end
  for i, x in ipairs(type(d.reserve) == "table" and d.reserve or {}) do
    if seatOk(x) and keyFn(x.name) == key then return { g = 0, s = i } end
  end
  return nil
end

-- person = { name, key }: the guild member of that key (else of that name) is seated under the guild row's own name
-- and class. Anyone R.Eligible refuses is refused here, with the sentence, unless ctx.raid holds them (#254): then
-- they sit as the guild row has them (a member below the level or of a level not known), else under the raid row's
-- name and class, out; R.Mark gives the seat its * mark (none while a level is not known). replace: a taken group seat is not
-- refused; the newcomer takes it and the one who sat there leaves the roster.
function R.Add(d, person, place, ctx, replace)
  ctx = ctx or {}
  local keyFn = ctx.keyFn or lower
  if type(person) ~= "table" or type(person.name) ~= "string" then return nil, NAME_RULE end
  local key = person.key or keyFn(person.name)
  local row, why, known, level = R.Eligible(key, ctx)
  local raid = not row and why ~= "loading" and raidRow(key, ctx) or nil
  if not row and not raid then return nil, refusal(known and known.name or person.name, why, level) end
  local out = raid and why == "guild" or nil -- out: outside the guild (R.Set's class menu)
  row = row or (out and raid) or known
  local name = row.name
  return apply(d, function(c)
    local seated = false
    eachSeat(c, function(x)
      if x.name == name or (key and keyFn(x.name) == key) then seated = true end
    end)
    if seated then return nil, name .. " is already on this roster." end
    local p
    if place == nil then
      for g = 1, #c.groups do
        for s = 1, 5 do if not p and not c.groups[g][s] then p = { g = g, s = s } end end
      end
    end
    if p == nil and (place == nil or place == "reserve" or (type(place) == "table" and place.g == 0)) then
      if #c.reserve >= R.MAX_RESERVE then return nil, RESERVE end
      p = { g = 0, s = #c.reserve + 1 }
    elseif p == nil then
      local x, why = at(c, place)
      if x == nil then return nil, why end
      if x and not replace then return nil, TAKEN end
      p = { g = place.g, s = place.s }
    end
    put(c, p, { name = name, class = R.Word(row.class), role = R.FirstRole(name, key, ctx), out = out })
    return p
  end, keyFn)
end

function R.Swap(d, a, b)
  return apply(d, function(c)
    local va, whyA = at(c, a)
    if va == nil then return nil, whyA end
    local vb, whyB = at(c, b)
    if vb == nil then return nil, whyB end
    put(c, a, vb)
    put(c, b, va)
    close(c)
    return true
  end)
end

function R.ToReserve(d, place)
  return apply(d, function(c)
    if type(place) ~= "table" or place.g == 0 then return nil, NO_SEAT end
    local x, why = at(c, place)
    if x == nil then return nil, why end
    if not x then return nil, NOBODY end
    if #c.reserve >= R.MAX_RESERVE then return nil, RESERVE end
    put(c, place, false)
    c.reserve[#c.reserve + 1] = x
    return true
  end)
end

function R.Remove(d, place)
  return apply(d, function(c)
    local x, why = at(c, place)
    if x == nil then return nil, why end
    if not x then return nil, NOBODY end
    put(c, place, false)
    close(c)
    return true
  end)
end

function R.Set(d, place, field, value)
  return apply(d, function(c)
    local x, why = at(c, place)
    if x == nil then return nil, why end
    if not x then return nil, NOBODY end
    if field == "role" or field == "off" then
      if value ~= nil and not ROLE_WORD[value] then return nil, "A role is tank, healer or dps." end
      x[field] = value
    elseif field == "class" then
      if not x.out then return nil, "Class is set only for someone outside the guild." end
      if value ~= nil and not R.Word(value) then return nil, "That is not a class." end
      x.class = R.Word(value)
    else
      return nil, "That cannot be set."
    end
    return true
  end)
end

-- A click on a seat's role letter (d126): the main role steps T, H, D and round again (not set starts at T); the
-- off-spec steps none, T, H, D, none. true, or nil and the sentence.
local NEXT_ROLE = { T = "H", H = "D", D = "T" }
function R.Cycle(d, place, field)
  if type(d) ~= "table" then return nil, GONE end
  local x, why = at(d, place)
  if x == nil then return nil, why end
  if not x then return nil, NOBODY end
  if field == "role" then return R.Set(d, place, "role", NEXT_ROLE[x.role] or "T") end
  if field == "off" then
    local to = "T"
    if x.off == "D" then to = nil elseif x.off ~= nil then to = NEXT_ROLE[x.off] end
    return R.Set(d, place, "off", to)
  end
  return nil, "That cannot be set."
end

-- ---------- a drop (d125) ----------

-- What a drag that ends on a target does. from = { place = { g, s } } (a seated person; g 0 = a reserve place) or
-- { person = { name, key } } (a row of the pick list). to = { place = { g, s } }, "reserve" (the reserve as a whole)
-- or "out" (the pick list: out of the roster). It only picks which rule runs, and changes nothing by itself:
-- a seat onto a seat swaps the two (onto an empty seat that is a move), a group seat onto the reserve goes to its
-- end, a person from the list is added where it lands (on a taken seat the newcomer takes it and the one who sat
-- there leaves the roster, d126; anywhere on the reserve appends). true, or nil and the rule's sentence.
function R.Drop(d, from, to, ctx)
  if type(d) ~= "table" then return nil, GONE end
  if type(from) ~= "table" then return nil, NO_SEAT end
  local place = type(to) == "table" and to.place or nil
  if from.person ~= nil then
    if to == "out" then return true end
    local target = (to == "reserve") and to or place -- R.Add appends for the reserve and for any reserve place
    if target == nil then return nil, NO_SEAT end
    local p, why = R.Add(d, from.person, target, ctx, true)
    if not p then return nil, why end
    return true
  end
  local src = from.place
  local x, whyX = at(d, src)
  if x == nil then return nil, whyX end
  if not x then return nil, NOBODY end
  if to == "out" then return R.Remove(d, src) end
  if to == "reserve" then
    if src.g == 0 then return true end
    return R.ToReserve(d, src)
  end
  if type(place) ~= "table" then return nil, NO_SEAT end
  if place.g == src.g and place.s == src.s then return true end
  return R.Swap(d, src, place)
end

-- ---------- speed (stage E) ----------

-- Adds many people in one click. people = { { name, key, reserve = true | nil }, ... }, in order; someone already on
-- the roster, or named twice, is skipped. Each goes through R.Add (the first free seat, else the reserve; reserve =
-- true: the reserve), so the level-60 rule holds for every one. Answers the counts { added, already, refused, full },
-- or nil and the sentence with no draft or while the guild list is not whole.
function R.AddMany(d, people, ctx)
  if type(d) ~= "table" then return nil, GONE end
  ctx = ctx or {}
  if ctx.ready == false then return nil, LOADING end
  local keyFn = ctx.keyFn or lower
  local res = { added = 0, already = 0, refused = 0, full = 0 }
  local seen = {}
  for _, p in ipairs(type(people) == "table" and people or {}) do
    local key = type(p) == "table" and type(p.name) == "string" and p.name ~= "" and (p.key or keyFn(p.name)) or nil
    if key and not seen[key] then
      seen[key] = true
      if R.Find(d, key, keyFn) then
        res.already = res.already + 1
      else
        local place, why = R.Add(d, { name = p.name, key = key }, p.reserve and "reserve" or nil, ctx)
        if place then
          res.added = res.added + 1
        elseif why == RESERVE then
          res.full = res.full + 1
        else
          res.refused = res.refused + 1
        end
      end
    end
  end
  return res
end

-- R.AddMany's counts as one line: "Added 12. 3 were on it already. 2 are not level 60 guild members. No room for 4."
function R.AddedLine(res)
  local parts = { "Added " .. res.added .. "." }
  if res.already == 1 then parts[#parts + 1] = "1 was on it already." end
  if res.already > 1 then parts[#parts + 1] = res.already .. " were on it already." end
  if res.refused == 1 then parts[#parts + 1] = "1 is not a level " .. R.MIN_LEVEL .. " guild member." end
  if res.refused > 1 then parts[#parts + 1] = res.refused .. " are not level " .. R.MIN_LEVEL .. " guild members." end
  if res.full > 0 then parts[#parts + 1] = "No room for " .. res.full .. "." end
  return table.concat(parts, " ")
end

-- A raid's sign-ups as R.AddMany's people, in sign-up order: bench and tentative go to the reserve, an absence and
-- a line with no character are left out.
function R.SignupPeople(signups, keyFn)
  keyFn = keyFn or lower
  local out = {}
  for _, s in ipairs(type(signups) == "table" and signups or {}) do
    if type(s) == "table" and type(s.character) == "string" and s.character ~= "" and s.kind ~= "absence" then
      out[#out + 1] = { name = s.character, key = s.key or keyFn(s.character),
        reserve = (s.kind == "bench" or s.kind == "tentative") or nil }
    end
  end
  return out
end

-- The first n characters of s (UTF-8 lead bytes, as the title rule counts).
local function cut(s, n)
  local count = 0
  for i = 1, #s do
    local b = string.byte(s, i)
    if b < 128 or b > 191 then
      count = count + 1
      if count > n then return string.sub(s, 1, i - 1) end
    end
  end
  return s
end

-- A new draft copied from a held lineup (Copy on a held roster's card): its people, roles and reserve under a new
-- id, the name with " (copy)", no raid link, never published. Answers the draft (the caller stores it), or nil and
-- the sentence.
function R.Copy(l, t, drafts, heldKeys, keyFn, rows)
  keyFn, rows = keyFn or lower, rows or {}
  if type(l) ~= "table" then return nil, "This roster is still arriving." end
  local base = title((string.gsub(tostring(l.name or ""), "|", ""))) or "Roster"
  local d, why = R.New(drafts, { name = cut(base, R.TITLE_MAX - 7) .. " (copy)", size = l.size }, t, heldKeys)
  if not d then return nil, why end
  local function seatOf(x)
    local k = keyFn(x.name)
    return { name = x.name, class = x.class, role = x.role, off = x.off, out = not (k and rows[k]) or nil }
  end
  for g = 1, #d.groups do
    local grp = type(l.groups) == "table" and l.groups[g]
    if type(grp) == "table" then
      for s = 1, 5 do if seatOk(grp[s]) then d.groups[g][s] = seatOf(grp[s]) end end
    end
  end
  for _, x in ipairs(type(l.reserve) == "table" and l.reserve or {}) do
    if seatOk(x) and #d.reserve < R.MAX_RESERVE then d.reserve[#d.reserve + 1] = seatOf(x) end
  end
  local good, whyC = R.Check(d, keyFn)
  if not good then return nil, whyC end
  return d
end

-- ---------- Paste groups (#242, d200) ----------

local ROWS_WHY = "Pick \"Groups as rows\" in Raid-Helper's Export and paste that."

-- The names to try for one pasted seat: the text, then each part around " / ", and each part's name and bracket.
local function candidates(text)
  local out = { text }
  for part in string.gmatch(text .. " / ", "(.-) / ") do
    out[#out + 1] = part
    local a, b = string.match(part, "^(.-)%s*%((.-)%)%s*$")
    if a then out[#out + 1], out[#out + 2] = a, b end
  end
  return out
end

-- A kept seat's name: the text without control characters, cut to 40 bytes on a whole character.
local function keptName(text)
  local s = string.gsub(text, "[%z\1-\31\127]", "")
  local n = 40
  while #s > 40 do
    s = cut(s, n)
    n = n - 1
  end
  return s
end

-- Raid-Helper's "Groups as rows" text, or groups typed by hand (#302, #294), into d's groups (an edit, as R.Add): a
-- line fills a group seat by seat, "-" an empty seat, the groups the text leaves out empty. A line may start with its
-- group number ("2:" or "Group 2:"); with none it is the group after the line before. A line "bench:" (or "reserve:")
-- is the reserve: it replaces d's reserve with those names. A name or one of its parts that R.Eligible takes sits as that
-- guild member (and leaves the reserve); any other name keeps its seat as written, out (R.Mark names why). A name
-- seated already is left out. Answers the bar's line, or nil and the sentence.
function R.PasteGroups(d, text, ctx)
  if type(d) ~= "table" then return nil, GONE end
  ctx = ctx or {}
  if ctx.ready == false then return nil, LOADING end
  local keyFn = ctx.keyFn or lower
  local lines = {}
  for line in string.gmatch(string.gsub(tostring(text or ""), "\r", "") .. "\n", "(.-)\n") do
    lines[#lines + 1] = string.match(line, "^%s*(.-)%s*$")
  end
  while #lines > 0 and lines[#lines] == "" do lines[#lines] = nil end
  local rows, bench, named, past, nextG = {}, nil, false, false, 1
  for _, line in ipairs(lines) do
    local label, rest = string.match(line, "^(%a+)%s*:%s*(.*)$")
    label = label and string.lower(label)
    local isBench = label == "bench" or label == "reserve"
    local num
    if not isBench then
      line = string.gsub(line, "^[Gg]roup%s+(%d)", "%1")
      num, rest = string.match(line, "^(%d+)%s*:%s*(.*)$")
    end
    local g = num and tonumber(num) or nextG
    if not isBench and (g < 1 or g > 8 or rows[g]) then return nil, ROWS_WHY end
    local seats = {}
    for cell in string.gmatch((rest or line) .. ", ", "(.-), ") do
      cell = string.match(cell, "^%s*(.-)%s*$")
      seats[#seats + 1] = (cell ~= "-" and cell ~= "") and cell or false
      if seats[#seats] then
        named = true
        if not isBench then past = past or g > #d.groups end
      end
    end
    if isBench then
      bench = seats
    else
      if #seats > 5 then return nil, ROWS_WHY end
      rows[g], nextG = seats, g + 1
    end
  end
  if not named then return nil, ROWS_WHY end
  if past then return nil, "This draft has " .. #d.groups .. " groups. Pick a bigger size first." end
  local seen, res = {}, { seated = 0, marked = 0, twice = 0 }
  local function seatFor(cell)
    for _, c in ipairs(candidates(cell)) do
      local name = R.Name(c)
      local key = name and keyFn(name)
      local row = key and not seen[key] and R.Eligible(key, ctx)
      if row then
        seen[key] = true
        return { name = row.name, class = R.Word(row.class), role = R.FirstRole(row.name, key, ctx) }
      end
    end
    local name = keptName(cell)
    if name == "" then return false end
    local key = keyFn(name)
    if key and seen[key] then
      res.twice = res.twice + 1
      return false
    end
    if key then seen[key] = true end
    local seat = { name = name, out = true }
    if R.Mark(seat, ctx) then res.marked = res.marked + 1 end
    return seat
  end
  return apply(d, function(c)
    c.groups = emptyGroups(c.size)
    for g = 1, #c.groups do -- a line past the groups holds no name (refused above)
      local seats = rows[g] or {}
      for s = 1, 5 do
        c.groups[g][s] = seats[s] and seatFor(seats[s]) or false
        if c.groups[g][s] then res.seated = res.seated + 1 end
      end
    end
    if bench then
      c.reserve = {}
      for _, cell in ipairs(bench) do
        local seat = cell and #c.reserve < R.MAX_RESERVE and seatFor(cell)
        if seat then c.reserve[#c.reserve + 1] = seat end
      end
    else
      for i, x in ipairs(c.reserve) do
        if seatOk(x) and seen[keyFn(x.name)] then c.reserve[i] = false end
      end
    end
    close(c)
    local parts = { "Filled " .. res.seated .. (res.seated == 1 and " seat." or " seats.") }
    if bench then parts[#parts + 1] = "Reserve: " .. #c.reserve .. "." end
    if res.marked == 1 then parts[#parts + 1] = "1 is not a level " .. R.MIN_LEVEL .. " guild member and carries a *." end
    if res.marked > 1 then
      parts[#parts + 1] = res.marked .. " are not level " .. R.MIN_LEVEL .. " guild members and carry a *."
    end
    if res.twice == 1 then parts[#parts + 1] = "1 named twice was left out." end
    if res.twice > 1 then parts[#parts + 1] = res.twice .. " named twice were left out." end
    return table.concat(parts, " ")
  end, keyFn)
end

-- A plain list of names (#254) onto d's reserve, in the order given (an edit, as R.Add). Names split on lines, commas
-- and spaces. A name R.Eligible takes sits as that guild member; any other name keeps its place as written, out
-- (R.Mark names why). A name on the draft already, or given twice, is skipped; a full reserve stops the rest. The
-- groups never change. Answers the bar's line, or nil and the sentence.
function R.PasteNames(d, text, ctx)
  if type(d) ~= "table" then return nil, GONE end
  ctx = ctx or {}
  if ctx.ready == false then return nil, LOADING end
  local keyFn = ctx.keyFn or lower
  local names = {}
  for word in string.gmatch(tostring(text or ""), "[^%s,]+") do
    local name = keptName(word)
    if name ~= "" then names[#names + 1] = name end
  end
  if #names == 0 then return nil, "Type or paste at least one name." end
  local res = { added = 0, marked = 0, already = 0, full = 0 }
  return apply(d, function(c)
    for _, name in ipairs(names) do
      local key = keyFn(name)
      local row = key and R.Eligible(key, ctx)
      local seat = row and { name = row.name, class = R.Word(row.class), role = R.FirstRole(row.name, key, ctx) }
        or { name = name, out = true }
      if R.Find(c, keyFn(seat.name), keyFn) then
        res.already = res.already + 1
      elseif #c.reserve >= R.MAX_RESERVE then
        res.full = res.full + 1
      else
        c.reserve[#c.reserve + 1] = seat
        res.added = res.added + 1
        if R.Mark(seat, ctx) then res.marked = res.marked + 1 end
      end
    end
    local parts = { "Added " .. res.added .. " to the reserve." }
    if res.marked == 1 then parts[#parts + 1] = "1 is not a level " .. R.MIN_LEVEL .. " guild member and carries a *." end
    if res.marked > 1 then
      parts[#parts + 1] = res.marked .. " are not level " .. R.MIN_LEVEL .. " guild members and carry a *."
    end
    if res.already == 1 then parts[#parts + 1] = "1 was on it already." end
    if res.already > 1 then parts[#parts + 1] = res.already .. " were on it already." end
    if res.full > 0 then parts[#parts + 1] = "No room for " .. res.full .. "." end
    return table.concat(parts, " ")
  end, keyFn)
end

-- What "Post to raid chat" says, one part a click: { { head = "Group 1: ", names = { ... } }, ..., { head =
-- "Reserve: ", names } } for every group and the reserve that hold someone. A name loses every | (a chat line
-- cannot carry one).
function R.PostParts(l)
  local out = {}
  if type(l) ~= "table" then return out end
  local function names(list, n)
    local res = {}
    for i = 1, n do
      local x = list[i]
      if seatOk(x) then
        local name = string.gsub(x.name, "|", "")
        if name ~= "" then res[#res + 1] = name end
      end
    end
    return res
  end
  for g, grp in ipairs(type(l.groups) == "table" and l.groups or {}) do
    if type(grp) == "table" then
      local ns_ = names(grp, 5)
      if #ns_ > 0 then out[#out + 1] = { head = "Group " .. g .. ": ", names = ns_ } end
    end
  end
  local reserve = type(l.reserve) == "table" and l.reserve or {}
  local rs = names(reserve, #reserve)
  if #rs > 0 then out[#out + 1] = { head = "Reserve: ", names = rs } end
  return out
end

-- ---------- the Add box ----------

-- The picker's list: every member R.Eligible passes who is not seated on d, whose name holds the typed text (empty
-- text: everyone) and whose class is ctx.class (a class word; nil: every class), as
-- { text, value = { name, key }, name, class = word | nil, role = first role | nil }: the linked raid's sign-ups
-- first, in sign-up order, then the rest by name, then (#254) the people of ctx.raid who are not seated and not offered
-- as members, by name, with raid = true. With no entry, a sentence when there is one to give: the typed
-- text is the whole name of someone seated or refused, or a level is not known. Third: info = { classes = the class
-- words on offer among everyone not seated (whatever the text and the class filter), low = guild members below the
-- level, unknown = guild members whose level is not known }.
function R.Matches(text, d, ctx)
  ctx = ctx or {}
  local keyFn = ctx.keyFn or lower
  local esc = ns.Escape
  local entries = {}
  local info = { classes = {}, low = 0, unknown = 0 }
  if ctx.ready == false then return entries, LOADING, info end
  local rows = type(ctx.rows) == "table" and ctx.rows or {}
  local typed = string.match(type(text) == "string" and text or "", "^%s*(.-)%s*$") -- text that is no string: empty
  local low = string.lower(typed)
  local seated = {}
  if type(d) == "table" then eachSeat(d, function(x) seated[keyFn(x.name) or x.name] = true end) end
  local free, unknown, offered = {}, 0, {}
  for key, row in pairs(rows) do
    if type(row) == "table" and type(row.name) == "string" then
      local good, why = R.Eligible(key, ctx)
      if why == "level" then info.low = info.low + 1 elseif why == "unknown" then info.unknown = info.unknown + 1 end
      local word = R.Word(row.class)
      if good and not seated[key] and word then offered[word] = true end
      if not seated[key] and (low == "" or string.find(string.lower(row.name), low, 1, true))
        and (ctx.class == nil or word == ctx.class) then
        if good then free[key] = row elseif why == "unknown" then unknown = unknown + 1 end
      end
    end
  end
  local extra = {} -- the raid group's people not seated and not offered as members (#254), by name
  for _, r in ipairs(type(ctx.raid) == "table" and ctx.raid or {}) do
    local key = type(r) == "table" and type(r.name) == "string" and r.key or nil
    if key and not seated[key] and not R.Eligible(key, ctx) and not extra[key] then
      local word = R.Word(r.class)
      if word then offered[word] = true end
      if (low == "" or string.find(string.lower(r.name), low, 1, true)) and (ctx.class == nil or word == ctx.class) then
        extra[key] = r
        extra[#extra + 1] = r
      end
    end
  end
  table.sort(extra, function(a, b) return a.name < b.name end)
  for _, w in ipairs(WORDS) do if offered[w] then info.classes[#info.classes + 1] = w end end
  local function add(key, row, s)
    local parts = {}
    local word = R.Word(row.class)
    if word then parts[#parts + 1] = word end
    if s then
      parts[#parts + 1] = "sign-up: " .. esc(tostring(s.role ~= "" and s.role or "no role")) .. ", " .. esc(tostring(s.kind))
    end
    entries[#entries + 1] = { text = esc(row.name) .. (#parts > 0 and (" (" .. table.concat(parts, "; ") .. ")") or ""),
      value = { name = row.name, key = key }, name = row.name, class = word, role = R.FirstRole(row.name, key, ctx) }
  end
  for _, s in ipairs(ctx.signups or {}) do
    local key = type(s) == "table" and (s.key or keyFn(s.character)) or nil
    if key and free[key] then
      add(key, free[key], s)
      free[key] = nil
    end
  end
  local rest = {}
  for key, row in pairs(free) do rest[#rest + 1] = { key = key, row = row } end
  table.sort(rest, function(a, b)
    if a.row.name ~= b.row.name then return a.row.name < b.row.name end
    return tostring(a.key) < tostring(b.key)
  end)
  for _, x in ipairs(rest) do add(x.key, x.row) end
  for _, r in ipairs(extra) do
    local word = R.Word(r.class)
    entries[#entries + 1] = { text = esc(r.name) .. " (" .. (word and (word .. "; ") or "") .. "in your raid)",
      value = { name = r.name, key = r.key }, name = r.name, class = word, role = R.FirstRole(r.name, r.key, ctx),
      raid = true }
  end
  if #entries > 0 then return entries, nil, info end
  local key = keyFn(typed)
  local row = key and rows[key]
  if key and seated[key] then
    return entries, (type(row) == "table" and row.name or typed) .. " is already on this roster.", info
  end
  if type(row) == "table" and type(row.name) == "string" then
    local _, why, _, level = R.Eligible(key, ctx)
    return entries, refusal(row.name, why, level), info
  end
  if unknown > 0 then return entries, NO_LEVELS, info end
  return entries, nil, info
end

-- ---------- lines ----------

function R.CountLine(groups)
  local n = { T = 0, H = 0, D = 0, none = 0 }
  for _, grp in ipairs(type(groups) == "table" and groups or {}) do
    for s = 1, 5 do
      local x = type(grp) == "table" and grp[s]
      if seatOk(x) then
        local r = ROLE_WORD[x.role] and x.role or "none"
        n[r] = n[r] + 1
      end
    end
  end
  return n.T .. (n.T == 1 and " tank, " or " tanks, ") .. n.H .. (n.H == 1 and " healer, " or " healers, ")
    .. n.D .. " dps, " .. n.none .. " not set"
end

-- The editor's count line (d126): "31/40 seated, 4 tanks, 9 healers, 18 dps", then ", 2 not set" when some have no
-- main role. Group seats only.
function R.SeatedLine(d)
  local n = { T = 0, H = 0, D = 0, none = 0 }
  local seated = 0
  for _, grp in ipairs(type(d) == "table" and type(d.groups) == "table" and d.groups or {}) do
    for s = 1, 5 do
      local x = type(grp) == "table" and grp[s]
      if seatOk(x) then
        seated = seated + 1
        local r = ROLE_WORD[x.role] and x.role or "none"
        n[r] = n[r] + 1
      end
    end
  end
  local line = seated .. "/" .. tostring(type(d) == "table" and tonumber(d.size) or "?") .. " seated, " -- a size that is no number: ?
    .. n.T .. (n.T == 1 and " tank, " or " tanks, ") .. n.H .. (n.H == 1 and " healer, " or " healers, ") .. n.D .. " dps"
  if n.none > 0 then line = line .. ", " .. n.none .. " not set" end
  return line
end

-- The seated per class, for the editor's class counts: { { word, short, n }, ... } in the class list's order, only
-- classes with someone seated. A seat's class is its guild row's (ctx.rows) when there is one, else the seat's own.
function R.ClassCounts(d, ctx)
  ctx = ctx or {}
  local keyFn = ctx.keyFn or lower
  local rows = type(ctx.rows) == "table" and ctx.rows or {}
  local n = {}
  for _, grp in ipairs(type(d) == "table" and type(d.groups) == "table" and d.groups or {}) do
    for s = 1, 5 do
      local x = type(grp) == "table" and grp[s]
      if seatOk(x) then
        local row = rows[x.key or keyFn(x.name) or false]
        local word = R.Word(type(row) == "table" and row.class or nil) or R.Word(x.class)
        if word then n[word] = (n[word] or 0) + 1 end
      end
    end
  end
  local out = {}
  for _, w in ipairs(WORDS) do
    if n[w] then out[#out + 1] = { word = w, short = SHORT[w] or w, n = n[w] } end
  end
  return out
end

function R.YouLine(lineup, meKey)
  if type(lineup) ~= "table" or meKey == nil then return nil end
  for g, grp in ipairs(lineup.groups or {}) do
    for s = 1, 5 do
      local x = grp[s]
      if type(x) == "table" and x.key == meKey then
        local line = "group " .. g
        if ROLE_WORD[x.role] then line = line .. " as " .. ROLE_WORD[x.role] end
        if ROLE_WORD[x.off] then line = line .. " (off-spec " .. ROLE_WORD[x.off] .. ")" end
        return line
      end
    end
  end
  for _, x in ipairs(lineup.reserve or {}) do
    if type(x) == "table" and x.key == meKey then return "on the reserve list" end
  end
  return nil
end

-- ---------- demo (D9) ----------

local OUTSIDERS = {
  { "Tarn Vale", "Warrior" }, { "Mira Holt", "Priest" }, { "Odo Fell", "Mage" }, { "Sela Brook", "Druid" },
  { "Kade Moor", "Rogue" }, { "Lune Ash", "Hunter" }, { "Bram Stone", "Paladin" }, { "Iris Wren", "Warlock" },
  { "Joss Reed", "Shaman" }, { "Nell Frost", "Priest" }, { "Rook Hale", "Warrior" }, { "Vey Thorn", "Mage" },
  { "Ada Marsh", "Rogue" }, { "Cort Lyle", "Hunter" }, { "Elm Gray", "Druid" }, { "Fay Dorn", "Warlock" },
  { "Gus Pike", "Paladin" }, { "Hale Burr", "Shaman" }, { "Isla Crane", "Mage" }, { "Jory Flint", "Warrior" },
  { "Kip Rowe", "Priest" }, { "Lark Shaw", "Rogue" }, { "Mace Holm", "Hunter" }, { "Nia Dale", "Warlock" },
  { "Orin Sedge", "Mage" }, { "Pell Brand", "Druid" }, { "Quin Ashby", "Warrior" }, { "Rue Banner", "Priest" },
  { "Sorn Gale", "Rogue" }, { "Tess Ivy", "Mage" }, { "Ulf Marrow", "Hunter" }, { "Vida Lorne", "Shaman" },
}

-- Made-up rosters over the demo guild: a 10 of the guild, a 20 and a linked 40 of the guild and outsiders; the
-- player sits in the 40's group 2 seat 1 (healer, off-spec dps) when me is given.
function R.DemoRecords(people, link, t, me)
  local meKey = lower(me)
  local list, taken = {}, {}
  for _, p in ipairs(people or {}) do
    local key = lower(p.name)
    if key and key ~= meKey and not taken[key] then
      taken[key] = true
      local word = R.Word(p.class)
      list[#list + 1] = { name = p.name, class = word, role = CLASS_ROLE[word] or "D" }
    end
  end
  for _, o in ipairs(OUTSIDERS) do
    local key = lower(o[1])
    if key ~= meKey and not taken[key] then
      list[#list + 1] = { name = o[1], class = o[2], role = CLASS_ROLE[o[2]] or "D", outsider = true }
    end
  end
  local function roster(size, guildOnly, seatMe)
    local groups, reserve, i = emptyGroups(size), {}, 0
    if seatMe then groups[2][1] = { name = me, role = "H", off = "D" } end
    for g = 1, size / 5 do
      for s = 1, 5 do
        if not groups[g][s] then
          repeat i = i + 1 until not list[i] or not (guildOnly and list[i].outsider)
          local p = list[i]
          if p then groups[g][s] = { name = p.name, class = p.class, role = p.role } end
        end
      end
    end
    if size == 40 then
      for _ = 1, 2 do
        i = i + 1
        local p = list[i]
        if p then reserve[#reserve + 1] = { name = p.name, class = p.class, role = p.role } end
      end
    end
    return groups, reserve
  end
  local base = tostring(t)
  local ids = { base, R.NextId(base), R.NextId(R.NextId(base)) }
  local linkId = link and raidId(link.id) and link.id or nil
  local records = {}
  local function add(id, name, size, guildOnly, linked)
    local groups, reserve = roster(size, guildOnly, linked and me ~= nil)
    local bodies = ns.Codec.EncodeRoster({ id = id, name = name, size = size, event = linked and linkId or nil,
      finish = linked and link.finish or nil, groups = groups, reserve = reserve }, t, t)
    for key, body in pairs(bodies or {}) do records[key] = { rev = t, hash = "", by = "demo", body = body } end
  end
  add(ids[1], "Alt run 10", 10, true, false)
  add(ids[2], "Weekend 20", 20, false, false)
  local fortyId = ids[3]
  if linkId and linkId ~= ids[1] and linkId ~= ids[2] then fortyId = linkId end
  add(fortyId, "Main raid 40", 40, false, linkId ~= nil)
  return records
end
