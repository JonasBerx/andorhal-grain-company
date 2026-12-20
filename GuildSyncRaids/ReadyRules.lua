local _, ns = ...
if not ns.M then return end

-- Pure ready-check rules (S9 L2, Raids 0.5 Ready; the raid check C, #267): sorting the own auras into the four categories (Classify), the
-- raids_r wire text of a report and of an ask (Pack / Unpack), the leader's table (Table), who misses what (Missing,
-- Summary, Answered, State, Lacking, CountLine) and the raid chat line (ChatLine). Pure: string, table and math only.
-- Wire text: fields joined by FSEP "~", the ids of one category joined by LSEP ",", numbers in decimal, keys verbatim.
--   report: Y ~ key ~ at ~ leader ~ flask ids ~ elixir ids ~ food ids ~ world ids ~ fire
--   ask:    A ~ by ~ at ~ leader
--   check:  C ~ key ~ at ~ leader ~ version ~ dur ~ reag (#267; dur and reag may be empty)
-- A key, by or leader holding either separator is never packed and never accepted.
-- O, W and B (and later L) are packed by their ns.RaidsR owners (WIRE.md), never here. The raids_r domain allows
-- DOMAINCHUNKS; Y, A and C stay at MAXCHUNKS (Within).

local ReadyRules = { CATS = { "flask", "elixir", "food", "world" }, MAXIDS = 8, MAXCHUNKS = 4, DOMAINCHUNKS = 16,
  FIREMAX = 1000, KEYMAX = 48, SINCE = 60, ASKHOLD = 10, CHATMAX = 255, FSEP = "~", LSEP = ",",
  VERMAX = 16, REAGMAX = 9999, DURLOW = 30 }
-- The longest Y or A text the router reads, whatever the header kind (o69): the worst-case report Pack makes is 371
-- bytes (keys of KEYMAX, a 10-digit at, MAXIDS ids of 7 digits per category, fire FIREMAX), and 4 chunks with the
-- longest header carry 612. A longer text is not a ready-check message and is never counted as bad.
ReadyRules.MAXTEXT = 400
ns.ReadyRules = ReadyRules
local R = ReadyRules

-- The hub's wire key rule (CommWire.lua Wire.Key): the part before a realm dash, spaces folded, lower case. A copy,
-- so Table needs no key function and this file stays pure.
local function wireKey(name)
  if type(name) ~= "string" then return nil end
  local k = (string.match(name, "^([^-]*)") or ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""):lower()
  if k == "" then return nil end
  return k
end

local function isInt(v) return type(v) == "number" and v == math.floor(v) end

-- ids (any list) -> { flask = {id}, elixir = {id}, food = {id}, world = {id} }: integer ids found in data, each once,
-- sorted, at most MAXIDS per category. Anything else is ignored.
function R.Classify(ids, data)
  local out, seen = { flask = {}, elixir = {}, food = {}, world = {} }, {}
  for _, id in ipairs(type(ids) == "table" and ids or {}) do
    local row = isInt(id) and not seen[id] and data[id]
    if row and out[row.cat] then
      seen[id] = true
      local list = out[row.cat]
      list[#list + 1] = id
    end
  end
  for _, cat in ipairs(R.CATS) do
    table.sort(out[cat])
    while #out[cat] > R.MAXIDS do table.remove(out[cat]) end
  end
  return out
end

-- A key field that can be packed: a string without either separator.
local function packable(k)
  return type(k) == "string" and not string.find(k, R.FSEP, 1, true) and not string.find(k, R.LSEP, 1, true)
end

-- msg -> wire text, or nil when a key field cannot be packed or t is unknown.
function R.Pack(msg)
  if type(msg) ~= "table" then return nil end
  if msg.t == "Y" then
    if not (packable(msg.key) and packable(msg.leader)) then return nil end
    local fields = { "Y", msg.key, tostring(msg.at), msg.leader }
    for _, cat in ipairs(R.CATS) do
      local ids = {}
      for i, id in ipairs(type(msg[cat]) == "table" and msg[cat] or {}) do ids[i] = tostring(id) end
      fields[#fields + 1] = table.concat(ids, R.LSEP)
    end
    fields[#fields + 1] = tostring(msg.fire)
    return table.concat(fields, R.FSEP)
  elseif msg.t == "A" then
    if not (packable(msg.by) and packable(msg.leader)) then return nil end
    return table.concat({ "A", msg.by, tostring(msg.at), msg.leader }, R.FSEP)
  elseif msg.t == "C" then
    if not (packable(msg.key) and packable(msg.leader) and packable(msg.version)) then return nil end
    return table.concat({ "C", msg.key, tostring(msg.at), msg.leader, msg.version,
      msg.dur ~= nil and tostring(msg.dur) or "", msg.reag ~= nil and tostring(msg.reag) or "" }, R.FSEP)
  end
  return nil
end

local function split(s, sep)
  local out, from = {}, 1
  while true do
    local a = string.find(s, sep, from, true)
    if not a then out[#out + 1] = string.sub(s, from) return out end
    out[#out + 1] = string.sub(s, from, a - 1)
    from = a + 1
  end
end

-- A non-negative decimal integer, or nil.
local function int(s) if type(s) == "string" and string.match(s, "^%d+$") then return tonumber(s) end end

-- An empty field (nil) or an integer in 0-max; false when it is neither.
local function optInt(s, max)
  if s == "" then return nil end
  local n = int(s)
  if not n or n > max then return false end
  return n
end

-- wire text -> msg, or nil. key is the wire key rule (ns.Key in game): every key field must be its own key form, at
-- most KEYMAX bytes, without a separator; ids, at and fire are integers, fire 0-FIREMAX, at most MAXIDS ids each. A
-- check's version is 1-VERMAX letters, digits, "." or "-"; dur is empty or 0-100, reag empty or 0-REAGMAX.
function R.Unpack(logical, key)
  if type(logical) ~= "string" or type(key) ~= "function" then return nil end
  local f = split(logical, R.FSEP)
  local function keyField(s)
    if #s > R.KEYMAX or string.find(s, R.LSEP, 1, true) or key(s) ~= s then return nil end
    return s
  end
  if f[1] == "Y" and #f == 9 then
    local msg = { t = "Y", key = keyField(f[2]), at = int(f[3]), leader = keyField(f[4]), fire = int(f[9]) }
    if not (msg.key and msg.at and msg.leader and msg.fire) or msg.fire > R.FIREMAX then return nil end
    for i, cat in ipairs(R.CATS) do
      local ids = {}
      if f[4 + i] ~= "" then
        for _, s in ipairs(split(f[4 + i], R.LSEP)) do
          local id = int(s)
          if not id then return nil end
          ids[#ids + 1] = id
        end
      end
      if #ids > R.MAXIDS then return nil end
      msg[cat] = ids
    end
    return msg
  elseif f[1] == "A" and #f == 4 then
    local msg = { t = "A", by = keyField(f[2]), at = int(f[3]), leader = keyField(f[4]) }
    if not (msg.by and msg.at and msg.leader) then return nil end
    return msg
  elseif f[1] == "C" and #f == 7 then
    local dur, reag = optInt(f[6], 100), optInt(f[7], R.REAGMAX)
    local msg = { t = "C", key = keyField(f[2]), at = int(f[3]), leader = keyField(f[4]), version = f[5], dur = dur,
      reag = reag }
    if not (msg.key and msg.at and msg.leader) or dur == false or reag == false then return nil end
    if #f[5] < 1 or #f[5] > R.VERMAX or not string.match(f[5], "^[%w%.%-]+$") then return nil end
    return msg
  end
  return nil
end

-- The kind letter a wire text starts with: one capital followed by FSEP or the end of the text, or nil.
function R.Kind(logical)
  if type(logical) ~= "string" then return nil end
  return string.match(logical, "^(%u)" .. R.FSEP) or string.match(logical, "^(%u)$")
end

-- false only for a Y, an A or a C of more than MAXCHUNKS chunks (the domain's receive limit).
function R.Within(kind, n)
  return not ((kind == "Y" or kind == "A" or kind == "C") and type(n) == "number" and n > R.MAXCHUNKS)
end

-- The leader's table: one row per roster entry ({ guid, name }, PullRules.Snapshot's people) in roster order. A
-- report counts when it is for checkLeader's check and no older than checkAt - SINCE. The row whose guid is myGuid
-- is the own row, filled from own.read (cannot when nil). Another row with no counted report takes scans[guid] (the
-- leader's read of that raider's unit auras, #178) and is marked scanned. A raid check C (#267) from checks counts by
-- the same rule as a report and is kept as row.check; the own row's is own.check. Answers rows and the number of
-- reports from keys not on the roster.
function R.Table(roster, reports, checkAt, checkLeader, own, myGuid, scans, checks)
  local rows, onRoster = {}, {}
  reports = type(reports) == "table" and reports or {}
  checks = type(checks) == "table" and checks or {}
  local function counts(msg)
    return type(msg) == "table" and msg.leader == checkLeader and isInt(msg.at) and isInt(checkAt)
      and msg.at >= checkAt - R.SINCE
  end
  for _, p in ipairs(type(roster) == "table" and roster or {}) do
    local k = wireKey(p.name)
    if k then onRoster[k] = true end
    local row = { name = p.name, key = k, guid = p.guid, mine = false, cannot = false }
    if myGuid ~= nil and p.guid == myGuid then
      row.mine = true
      if own and own.read then row.report = own.read else row.cannot = true end
      if own and type(own.check) == "table" then row.check = own.check end
    else
      local msg = k and reports[k]
      if k and counts(checks[k]) then row.check = checks[k] end
      if counts(msg) then
        row.report = msg
      elseif type(scans) == "table" and p.guid ~= nil and type(scans[p.guid]) == "table" then
        row.report, row.scanned = scans[p.guid], true
      end
    end
    rows[#rows + 1] = row
  end
  local lost = 0
  for k in pairs(reports) do if not onRoster[k] then lost = lost + 1 end end
  return rows, lost
end

-- Per counted category (opts[cat] true), the names of answered rows with none of it; noAnswer for rows without a
-- report. A cannot row is in no list. A category switched off is absent.
function R.Missing(rows, opts)
  local out = { noAnswer = {} }
  for _, cat in ipairs(R.CATS) do if opts and opts[cat] then out[cat] = {} end end
  for _, row in ipairs(rows or {}) do
    if not row.cannot then
      if not row.report then
        out.noAnswer[#out.noAnswer + 1] = row.name
      else
        for _, cat in ipairs(R.CATS) do
          if out[cat] and #(row.report[cat] or {}) == 0 then out[cat][#out[cat] + 1] = row.name end
        end
      end
    end
  end
  return out
end

local LABEL = { flask = "Flask", elixir = "Elixirs", food = "Food", world = "World buffs" }

-- "Missing: flask 3, elixirs 1, food 2. No answer: 2.", empty parts left out; nil when nothing is missing.
function R.Summary(missing)
  local parts, out = {}, {}
  for _, cat in ipairs(R.CATS) do
    if missing[cat] and #missing[cat] > 0 then parts[#parts + 1] = string.lower(LABEL[cat]) .. " " .. #missing[cat] end
  end
  if #parts > 0 then out[#out + 1] = "Missing: " .. table.concat(parts, ", ") .. "." end
  if missing.noAnswer and #missing.noAnswer > 0 then out[#out + 1] = "No answer: " .. #missing.noAnswer .. "." end
  if #out == 0 then return nil end
  return table.concat(out, " ")
end

-- n answered (a cannot row is not), m rows.
function R.Answered(rows)
  local n = 0
  for _, row in ipairs(rows or {}) do if row.report and not row.cannot then n = n + 1 end end
  return n, #(rows or {})
end

-- "/raid Missing flask: A, B. Food: C. No answer: D.": the first category says "Missing", names lose every "|", and
-- the whole text is at most CHATMAX bytes; a cut text ends in "+N more", N the names left out. nil when nothing is
-- missing.
function R.ChatLine(missing)
  local parts, total = {}, 0
  for _, cat in ipairs(R.CATS) do
    local names = missing[cat]
    if names and #names > 0 then
      parts[#parts + 1] = { label = #parts == 0 and ("Missing " .. string.lower(LABEL[cat])) or LABEL[cat], names = names }
      total = total + #names
    end
  end
  if missing.noAnswer and #missing.noAnswer > 0 then
    parts[#parts + 1] = { label = "No answer", names = missing.noAnswer }
    total = total + #missing.noAnswer
  end
  if total == 0 then return nil end
  -- the text with the first k names
  local function text(k)
    local out, left = {}, k
    for _, part in ipairs(parts) do
      if left <= 0 then break end
      local names = {}
      for i = 1, math.min(left, #part.names) do names[i] = (string.gsub(tostring(part.names[i]), "|", "")) end
      left = left - #names
      out[#out + 1] = part.label .. ": " .. table.concat(names, ", ") .. "."
    end
    local s = "/raid " .. table.concat(out, " ")
    if k < total then s = s .. " +" .. (total - k) .. " more" end
    return s
  end
  for k = total, 1, -1 do
    local s = text(k)
    if #s <= R.CHATMAX then return s end
  end
  return nil
end

-- true when version a ("X.Y.Z") is older than b; false when either is not X.Y.Z (a dev build is never old).
function R.Older(a, b)
  local function parts(v)
    local x, y, z = string.match(type(v) == "string" and v or "", "^(%d+)%.(%d+)%.(%d+)$")
    if x then return { tonumber(x), tonumber(y), tonumber(z) } end
  end
  local pa, pb = parts(a), parts(b)
  if not (pa and pb) then return false end
  for i = 1, 3 do
    if pa[i] ~= pb[i] then return pa[i] < pb[i] end
  end
  return false
end

-- A row's raid check cells (#267) against mine, the leader's own addon version: { ver, dur, reag } texts and
-- { verRed, durRed, reagRed }. With a check C: its version (red when older than mine), its lowest durability as
-- "n%" (red under DURLOW) or "-", its reagent count (red at 0) or "-" (a class without raid reagents). With a report
-- and no C (a client before #267): "old" in red, "?" for the rest. The own row without its check: empty cells.
-- Neither (a scanned row, no answer): "no addon".
function R.Marks(row, mine)
  local c = row and row.check
  if type(c) == "table" then
    return { ver = tostring(c.version), dur = c.dur and (c.dur .. "%") or "-", reag = c.reag and tostring(c.reag) or "-",
      verRed = R.Older(c.version, mine), durRed = c.dur ~= nil and c.dur < R.DURLOW, reagRed = c.reag == 0 }
  end
  if row and row.report and not row.scanned and not row.mine then
    return { ver = "old", dur = "?", reag = "?", verRed = true, durRed = false, reagRed = false }
  end
  if row and row.mine then -- the own check could not be read (combat): nothing to show
    return { ver = "", dur = "", reag = "", verRed = false, durRed = false, reagRed = false }
  end
  return { ver = "no addon", dur = "", reag = "", verRed = false, durRed = false, reagRed = false }
end

-- A row's state for the leader's list (wave 4): "cannot" (its own read failed), "none" (no answer), "missing" (it
-- answered and a counted category is empty, or its raid check C has a red mark, #267) or "ready". opts as in Missing:
-- a category that is not on is not counted. mine is the leader's own addon version (R.Marks).
function R.State(row, opts, mine)
  if row.cannot then return "cannot" end
  if not row.report then return "none" end
  if row.check then
    local m = R.Marks(row, mine)
    if m.verRed or m.durRed or m.reagRed then return "missing" end
  end
  for _, cat in ipairs(R.CATS) do
    if opts and opts[cat] and #(row.report[cat] or {}) == 0 then return "missing" end
  end
  return "ready"
end

-- The rows that are not ready, in their order, and the counts { ready, missing, none, cannot }.
function R.Lacking(rows, opts, mine)
  local out, n = {}, { ready = 0, missing = 0, none = 0, cannot = 0 }
  for _, row in ipairs(rows or {}) do
    local s = R.State(row, opts, mine)
    n[s] = n[s] + 1
    if s ~= "ready" then out[#out + 1] = row end
  end
  return out, n
end

-- "27 ready, 4 missing something", then ", 2 no answer" and ", 1 not read" while there are any (n from Lacking).
function R.CountLine(n)
  local text = n.ready .. " ready, " .. n.missing .. " missing something"
  if n.none > 0 then text = text .. ", " .. n.none .. " no answer" end
  if n.cannot > 0 then text = text .. ", " .. n.cannot .. " not read" end
  return text
end
