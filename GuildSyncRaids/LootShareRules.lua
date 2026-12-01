local _, ns = ...
if not ns.M then return end

-- Pure rules for the officers' shared loot ledger (ticket 59, s6): the raids_l keys, the S1 body and the merge of a
-- shared night with this client's own records. No client calls; only string, table, math, ns.LootRules (the caps and
-- Cut) and ns.NotesCodec (Clean and Utf8), both looked up at call time. Exports ns.LootShareRules: LIMITS, ValidKey,
-- Encode, Decode, Merge.
--   S1,<tag>,<part>,<parts>,<sharedAt>,<by>,<enc table>[,...];<row>;<row>...
--   <enc table>: <enc>:<boss> pairs joined by "/" (this part's encounters; a row names one by its index, 1 up)
--   <row>: item,suffix,who,how,roll,why,others,encIndex,dAt,count,gone,src,uid,dEd[,...]
--   dAt and dEd are at and ed minus sharedAt; src one letter (h a t s); a uid "#<n>" reads as "<by>#<n>".
--   Every text cell escapes % ~ ; , | and the line break as %XX (the enc table also : and /).

local SR = {}
ns.LootShareRules = SR

SR.LIMITS = { PART = 2000, RECV = 3000, PARTS = 8, ROWS = 80, BY = 60, UID = 64 }
local L = SR.LIMITS

local LETTER = { hand = "h", award = "a", told = "t", seen = "s" }
local WORD = { h = "hand", a = "award", t = "told", s = "seen" }
local HOW = { council = true, sr = true, ms = true, os = true, de = true, bank = true, need = true, greed = true }
local RANK = { hand = 3, award = 2, told = 1, seen = 0 }
local SUFFIX = { "", "b", "c", "d", "e", "f", "g", "h" }

local function R() return ns.LootRules end

local function finite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
local function int(v) return finite(v) and math.floor(v) == v end
local BIG, DAY35, AHEAD = 2 ^ 53, 35 * 86400, 300
local function within(v, lo, hi) return v ~= nil and v >= lo and v <= hi end

-- l<id> and l<id>b to l<id>h, id 1 to 20 digits: id, part | nil.
function SR.ValidKey(key)
  if type(key) ~= "string" then return nil end
  local id, s = string.match(key, "^l(%d+)([b-h]?)$")
  if not id or #id > 20 then return nil end
  return id, s == "" and 1 or (string.byte(s) - 96)
end

-- The key of part n of the night with event id digits id.
function SR.Key(id, n) return "l" .. id .. SUFFIX[n] end

local function adler(s)
  local a, b = 1, 0
  for i = 1, #s do
    a = (a + string.byte(s, i)) % 65521
    b = (b + a) % 65521
  end
  return string.format("%04x%04x", b, a)
end

local function hex(c) return string.format("%%%02X", string.byte(c)) end
local function esc(s) return (string.gsub(s, "[%%~;,|\n]", hex)) end
local function escEnc(s) return (string.gsub(s, "[%%~;,|\n:/]", hex)) end

local function unesc(s)
  local bad = false
  local out = string.gsub(s or "", "%%(.?.?)", function(h)
    if not string.match(h, "^%x%x$") then bad = true; return "" end
    return string.char(tonumber(h, 16))
  end)
  if bad then return nil end
  return out
end

-- A received or sent text: unescaped (received), cleaned, valid UTF-8, cut to cap; nil when empty.
local function text(s, cap)
  if type(s) ~= "string" then return nil end
  local NC = ns.NotesCodec
  if NC then s = NC.Utf8(NC.Clean(s)) end
  return R().Cut(s, cap)
end

local function split(s, sep)
  local out, pos = {}, 1
  while true do
    local at = string.find(s, sep, pos, true)
    if not at then out[#out + 1] = string.sub(s, pos); return out end
    out[#out + 1] = string.sub(s, pos, at - 1)
    pos = at + 1
  end
end

local function intCell(s)
  if type(s) ~= "string" or not string.match(s, "^%-?%d+$") or #s > 17 then return nil end
  return tonumber(s)
end

local function n2s(v) if int(v) and v >= -BIG and v <= BIG then return string.format("%d", v) end return "" end

-- A uid as sent: 1 to UID bytes, no control byte.
local function goodUid(u)
  return type(u) == "string" and #u >= 1 and #u <= L.UID and not string.find(u, "[%z\1-\31\127]")
end

-- ---------- Encode ----------

-- One row's cells with the enc cell given; nil for a row that cannot be sent.
local function rowCells(r, by, sharedAt, encCell)
  local Rl = R()
  if type(r) ~= "table" or not goodUid(r.uid) or not int(r.item) or not finite(r.at) then return nil end
  local uid = r.uid
  if by ~= "" and string.sub(uid, 1, #by + 1) == by .. "#" then uid = string.sub(uid, #by + 1) end
  local function t(v, cap) return esc(text(v, cap) or "") end
  return table.concat({ n2s(r.item), n2s(r.suffix), t(r.who, Rl.WHOCAP), HOW[r.how] and r.how or "",
    n2s(r.roll), t(r.why, Rl.WHYCAP), t(r.others, Rl.OTHERSCAP), encCell, n2s(math.floor(r.at - sharedAt)),
    (int(r.count) and r.count <= 1000) and n2s(r.count) or "", r.gone == true and "1" or "", LETTER[r.src] or "t", esc(uid),
    finite(r.ed) and n2s(math.floor(r.ed - sharedAt)) or "" }, ",")
end

local function head(tag, n, total, sharedAt, by, encs)
  return table.concat({ "S1", tag, tostring(n), tostring(total), n2s(sharedAt), esc(by), table.concat(encs, "/") }, ",")
end

-- night = { by, sharedAt, rows }: the fewest part bodies of at most LIMITS.PART bytes each and the count of rows
-- encoded, or nil, "big".
function SR.Encode(night)
  local by = text(night.by, L.BY) or ""
  local sharedAt = int(night.sharedAt) and night.sharedAt or 0
  local rows, canon = {}, {}
  for _, r in ipairs(type(night.rows) == "table" and night.rows or {}) do
    local whole = type(r) == "table" and rowCells(r, by, sharedAt,
      n2s(r.enc) ~= "" and (n2s(r.enc) .. ":" .. escEnc(text(r.boss, R().BOSSCAP) or "")) or "")
    if whole then
      rows[#rows + 1] = r
      canon[#canon + 1] = whole
    end
  end
  local tag = adler(table.concat(canon, ";"))
  local parts = {}
  local i = 1
  repeat
    local encs, encIdx, cells = {}, {}, {}
    local size = #head(tag, 1, 1, sharedAt, by, encs)
    while i <= #rows do
      local r = rows[i]
      local idx, pair = "", nil
      if n2s(r.enc) ~= "" then
        local k = n2s(r.enc) .. ":" .. escEnc(text(r.boss, R().BOSSCAP) or "")
        if encIdx[k] then idx = tostring(encIdx[k]) else pair = k; idx = tostring(#encs + 1) end
      end
      local c = rowCells(r, by, sharedAt, idx)
      local grow = 1 + #c + (pair and (#pair + (#encs > 0 and 1 or 0)) or 0)
      if size + grow > L.PART then break end
      size = size + grow
      if pair then
        encs[#encs + 1] = pair
        encIdx[pair] = #encs
      end
      cells[#cells + 1] = c
      i = i + 1
    end
    if #cells == 0 and i <= #rows then return nil, "big" end
    parts[#parts + 1] = { encs = encs, cells = cells }
    if #parts > L.PARTS then return nil, "big" end
  until i > #rows
  local out = {}
  for n, p in ipairs(parts) do
    local h = head(tag, n, #parts, sharedAt, by, p.encs)
    out[n] = #p.cells > 0 and (h .. ";" .. table.concat(p.cells, ";")) or h
  end
  return out, #rows
end

-- ---------- Decode ----------

local function decodeRow(f, by, sharedAt, encs)
  local Rl = R()
  local item = intCell(f[1])
  if not item or item < 1 or item > 2 ^ 31 - 1 then return nil end
  local dAt = intCell(f[9])
  if not within(dAt, -DAY35, AHEAD) then return nil end
  local rawUid = unesc(f[13] or "")
  if not rawUid or rawUid == "" then return nil end
  if string.sub(rawUid, 1, 1) == "#" then rawUid = by .. rawUid end
  if not goodUid(rawUid) then return nil end
  local function t(i, cap)
    local u = unesc(f[i] or "")
    return u and text(u, cap) or nil
  end
  local r = { item = item, at = sharedAt + dAt, uid = rawUid, src = WORD[f[12]] or "told" }
  local suffix = intCell(f[2])
  if within(suffix, -BIG, BIG) and suffix ~= 0 then r.suffix = suffix end
  r.who = t(3, Rl.WHOCAP)
  if HOW[f[4]] then r.how = f[4] end
  local roll = intCell(f[5])
  if roll and roll >= 1 and roll <= 100 then r.roll = roll end
  r.why, r.others = t(6, Rl.WHYCAP), t(7, Rl.OTHERSCAP)
  local e = encs[intCell(f[8]) or 0]
  if e then r.enc, r.boss = e.enc, e.boss end
  local count = intCell(f[10])
  if within(count, 2, 1000) then r.count = count end
  if f[11] == "1" then r.gone = true end
  local dEd = intCell(f[14])
  if dEd and not within(dEd, -DAY35, AHEAD) then return nil end
  if dEd then r.ed = sharedAt + dEd end
  if r.who == nil and r.how ~= "de" and r.how ~= "bank" then return nil end
  return r
end

-- body -> { tag, part, parts, sharedAt, by, rows } | nil, why. With now, a sharedAt more than 35 days back or 300 s
-- ahead of it is refused ("time"). A row repeating an earlier uid is dropped.
function SR.Decode(body, now)
  if type(body) ~= "string" or body == "" or #body > L.RECV then return nil, "body" end
  local lines = split(body, ";")
  local h = split(lines[1], ",")
  local tag, part, parts, sharedAt = h[2], intCell(h[3]), intCell(h[4]), intCell(h[5])
  if h[1] ~= "S1" or type(tag) ~= "string" or not string.match(tag, "^%x%x%x%x%x%x%x%x$") then return nil, "header" end
  if not part or not parts or parts < 1 or parts > L.PARTS or part < 1 or part > parts or not sharedAt then
    return nil, "header"
  end
  local rawBy = unesc(h[6] or "")
  local by = rawBy and #rawBy <= L.BY and text(rawBy, L.BY)
  if not by then return nil, "header" end
  if finite(now) and not within(sharedAt, now - DAY35, now + AHEAD) then return nil, "time" end
  local encs = {}
  if h[7] and h[7] ~= "" then
    for i, pair in ipairs(split(h[7], "/")) do
      local e, b = string.match(pair, "^([^:]*):(.*)$")
      local enc = intCell(e)
      local boss = unesc(b or "")
      if within(enc, -BIG, BIG) and boss then encs[i] = { enc = enc, boss = text(boss, R().BOSSCAP) } end
    end
  end
  if #lines - 1 > L.ROWS then return nil, "rows" end
  local rows, seen = {}, {}
  for i = 2, #lines do
    if lines[i] ~= "" then
      local r = decodeRow(split(lines[i], ","), by, sharedAt, encs)
      if r and not seen[r.uid] then
        seen[r.uid] = true
        rows[#rows + 1] = r
      end
    end
  end
  return { tag = string.lower(tag), part = part, parts = parts, sharedAt = sharedAt, by = by, rows = rows }
end

-- ---------- Merge ----------

local function sameKill(a, b)
  if not finite(a.at) or not finite(b.at) then return false end
  if a.enc ~= nil and b.enc ~= nil then return a.enc == b.enc and math.abs(a.at - b.at) <= 7200 end
  if a.enc == nil and b.enc == nil then return math.abs(a.at - b.at) <= 1800 end
  return false
end

local function same(h, o, keyFn)
  return h.item == o.item and h.suffix == o.suffix and keyFn(h.who) == keyFn(o.who) and sameKill(h, o)
end

local function edOf(r) if finite(r.ed) then return r.ed end return tonumber(r.at) or 0 end

-- held (the complete shared night) with own (this client's rows): a flat list, one row per drop. A held row that
-- beats an own row with an id comes out as a copy carrying that id and adopt = true.
function SR.Merge(held, own, keyFn)
  local used, out = {}, {}
  held = type(held) == "table" and held or {}
  for _, o in ipairs(type(own) == "table" and own or {}) do
    local hit
    for i, h in ipairs(held) do
      if not used[i] and h.uid ~= nil and h.uid == o.uid then hit = i; break end
    end
    if not hit then
      for i, h in ipairs(held) do
        if not used[i] and same(h, o, keyFn) then hit = i; break end
      end
    end
    local win = o
    if hit then
      used[hit] = true
      local h = held[hit]
      local rh, ro = RANK[h.src] or 1, RANK[o.src] or 1
      if rh > ro or (rh == ro and edOf(h) > edOf(o)) then
        win = h
        if o.id ~= nil then
          win = {}
          for k, v in pairs(h) do win[k] = v end
          win.id, win.adopt = o.id, true
        end
      end
    end
    out[#out + 1] = win
  end
  for i, h in ipairs(held) do if not used[i] then out[#out + 1] = h end end
  return out
end
