local _, ns = ...
if not ns.M then return end

-- Pure rules of the gear and talent inspect (#187): the raids_r kind I text (INSPECT-FORMAT.md), the enchant read
-- from an item link, the worn slots and the flags (missing enchant, empty slot). Pure: string, table and math only.
--   ask:    I ~ by ~ at ~ ?
--   report: I ~ by ~ at ~ 1 ~ gear ~ talents [~ suffixes]
-- gear: 17 cells joined by "," in SLOTS order; a cell is "" (nothing worn), "?" (not read), "<id>" or
-- "<id>.<enchant>". talents: the points per talent group joined by "/", or "?" (not read). suffixes: 17 cells in the
-- same order, each the item's random suffix id or empty; sent only when a slot has one and the text stays within
-- MAXTEXT. Fields after the last one a reader knows are ignored (a later version may add some); any mode other
-- than "?" or "1" is refused.

local IR = { MAXTEXT = 480, KEYMAX = 48, MAXTABS = 5, FSEP = "~", LSEP = ",", TSEP = "/", ESEP = "." }
-- The worn slots, shirt (4) and tabard (19) left out.
IR.SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 }
local NAMES = { [1] = "Head", [2] = "Neck", [3] = "Shoulder", [5] = "Chest", [6] = "Waist", [7] = "Legs", [8] = "Feet",
  [9] = "Wrist", [10] = "Hands", [11] = "Finger 1", [12] = "Finger 2", [13] = "Trinket 1", [14] = "Trinket 2",
  [15] = "Back", [16] = "Main hand", [17] = "Off hand", [18] = "Ranged" }
-- The slots a raider is expected to enchant; an empty off hand is never flagged (a two-hander leaves it empty).
IR.ENCHANTABLE = { [1] = true, [3] = true, [5] = true, [7] = true, [8] = true, [9] = true, [10] = true, [15] = true,
  [16] = true }
local IDMAX, ENCHMAX, SUFFIXMAX = 2147483647, 999999, 99999
ns.InspectRules = IR

function IR.SlotName(slot) return NAMES[slot] end

-- A whole decimal number of 1 to maxDigits digits with no leading zero (or "0" when zero is allowed), or nil.
local function number(s, maxDigits, zero)
  if type(s) ~= "string" or #s < 1 or #s > maxDigits then return nil end
  if s == "0" then return zero and 0 or nil end
  if not string.find(s, "^[1-9]%d*$") then return nil end
  return tonumber(s)
end

-- A wire key: 1 to KEYMAX bytes, neither field nor list separator, and its own form under the key rule key (ns.Key
-- in game).
local function keyOk(k, key)
  return type(k) == "string" and #k >= 1 and #k <= IR.KEYMAX and not string.find(k, "[~,]") and key(k) == k
end

local function split(s, sep)
  local out, from = {}, 1
  while true do
    local at = string.find(s, sep, from, true)
    if not at then out[#out + 1] = string.sub(s, from) return out end
    out[#out + 1] = string.sub(s, from, at - 1)
    from = at + 1
  end
end

local function cell(v)
  if v == false then return "" end
  if type(v) ~= "table" then return "?" end
  if v.ench ~= nil then return tostring(v.id) .. IR.ESEP .. tostring(v.ench) end
  return tostring(v.id)
end

local function readCell(c)
  if c == "" then return true, false end
  if c == "?" then return true, nil end
  local idText, enchText = string.match(c, "^([^%.]*)%.([^%.]*)$")
  if not idText then idText = c end
  local id = number(idText, 10)
  if not id or id > IDMAX then return false end
  if not enchText then return true, { id = id } end
  local ench = number(enchText, 6)
  if not ench or ench > ENCHMAX then return false end
  return true, { id = id, ench = ench }
end

local function readTalents(t)
  if t == "?" then return true, nil end
  local parts = split(t, IR.TSEP)
  if #parts > IR.MAXTABS then return false end
  local points = {}
  for i, p in ipairs(parts) do
    local n = number(p, 2, true)
    if not n then return false end
    points[i] = n
  end
  return true, points
end

-- text -> msg ({ t = "I", by, at, ask = true } or { t = "I", by, at, gear = { [slot] = cell }, talents }), or nil.
-- A gear cell is { id, ench?, suffix? }, false (nothing worn) or nil (not read); talents is nil when not read. key is the wire
-- key rule (ns.Key in game).
function IR.Unpack(text, key)
  if type(text) ~= "string" or #text > IR.MAXTEXT or type(key) ~= "function" then return nil end
  local f = split(text, IR.FSEP)
  if f[1] ~= "I" or #f < 4 or not keyOk(f[2], key) then return nil end
  local at = number(f[3], 10)
  if not at then return nil end
  if f[4] == "?" then return { t = "I", by = f[2], at = at, ask = true } end
  if f[4] ~= "1" or #f < 6 then return nil end
  local cells = split(f[5], IR.LSEP)
  if #cells ~= #IR.SLOTS then return nil end
  local gear = {}
  for i, slot in ipairs(IR.SLOTS) do
    local good, v = readCell(cells[i])
    if not good then return nil end
    gear[slot] = v
  end
  local good, talents = readTalents(f[6])
  if not good then return nil end
  -- Field 7 only decorates the tooltip: an odd one, or an odd cell, is left out and the report stays.
  local suffixes = f[7] and split(f[7], IR.LSEP)
  if suffixes and #suffixes == #IR.SLOTS then
    for i, slot in ipairs(IR.SLOTS) do
      if gear[slot] then gear[slot].suffix = number(suffixes[i], 5) end
    end
  end
  return { t = "I", by = f[2], at = at, gear = gear, talents = talents }
end

-- msg -> text, or nil when any field is outside the format (the packed text must unpack again under key).
-- A suffix as the report carries it (a whole number of 1 to SUFFIXMAX), or nil.
function IR.Suffix(s)
  if type(s) == "number" and s >= 1 and s <= SUFFIXMAX and s == math.floor(s) then return s end
  return nil
end

function IR.Pack(msg, key)
  if type(msg) ~= "table" or msg.t ~= "I" or type(msg.at) ~= "number" or msg.at ~= math.floor(msg.at) then
    return nil
  end
  local fields = { "I", tostring(msg.by), string.format("%d", msg.at) }
  local suffixes, any = {}, false
  if msg.ask then
    fields[4] = "?"
  else
    local cells = {}
    local gear = type(msg.gear) == "table" and msg.gear or {}
    for i, slot in ipairs(IR.SLOTS) do
      cells[i] = cell(gear[slot])
      local s = type(gear[slot]) == "table" and IR.Suffix(gear[slot].suffix)
      if s then
        suffixes[i], any = string.format("%d", s), true
      else
        suffixes[i] = ""
      end
    end
    fields[4], fields[5] = "1", table.concat(cells, IR.LSEP)
    fields[6] = IR.TalentLine(msg.talents) or "?"
  end
  local text = table.concat(fields, IR.FSEP)
  if any then
    local long = text .. IR.FSEP .. table.concat(suffixes, IR.LSEP)
    if #long <= IR.MAXTEXT then text = long end -- older readers refuse a longer text
  end
  local back = IR.Unpack(text, key)
  if not back or back.by ~= msg.by then return nil end
  return text
end

-- An item link -> its item id and permanent enchant id (link field 2; nil when none or 0), or nil.
function IR.Enchant(link)
  if type(link) ~= "string" then return nil end
  local idText, enchText = string.match(link, "|Hitem:(%d+):(%-?%d*)")
  local id = idText and tonumber(idText)
  if not id or id < 1 or id > IDMAX then return nil end
  local ench = tonumber(enchText)
  if not ench or ench < 1 or ench > ENCHMAX then ench = nil end
  return id, ench
end

-- gear -> { missing = { slot, ... }, empty = { slot, ... } } in SLOTS order. Missing: an enchantable slot worn without
-- an enchant. Empty: nothing worn, every slot but the off hand. A slot not read flags nothing.
function IR.Flags(gear)
  local out = { missing = {}, empty = {} }
  gear = type(gear) == "table" and gear or {}
  for _, slot in ipairs(IR.SLOTS) do
    local v = gear[slot]
    if v == false and slot ~= 17 then
      out.empty[#out.empty + 1] = slot
    elseif type(v) == "table" and IR.ENCHANTABLE[slot] and v.ench == nil then
      out.missing[#out.missing + 1] = slot
    end
  end
  return out
end

-- { 31, 20, 0 } -> "31/20/0"; nil for anything but a list of numbers.
function IR.TalentLine(points)
  if type(points) ~= "table" or #points == 0 then return nil end
  local out = {}
  for i, p in ipairs(points) do
    if type(p) ~= "number" then return nil end
    out[i] = string.format("%d", p)
  end
  return table.concat(out, IR.TSEP)
end
