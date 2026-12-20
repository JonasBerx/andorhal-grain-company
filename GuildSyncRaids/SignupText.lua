local _, ns = ...
if not ns.M then return end
-- SignupText.lua: #293. Typed sign-ups, the pure part: no frames, no saved data, nothing sent. Parse reads a pasted or
-- typed list into ops in order; Apply puts the ops onto a typed list (the entries Nights.lua keeps in
-- nights[<raid id>].typed). The words:
--   Name           signs the guild member up as primary (a role from the class: DPS by class)
--   Name/t /h /d   Tank, Healer or DPS (DPS becomes Melee or Ranged by class)
--   tank: ...      a line that starts tank:, heal: or dps: (any case) sets the role for the names after it
--   ?Name          tentative         -Name   removes a typed sign-up
-- Names split on spaces, commas and new lines.

local S = {}
ns.SignupText = S

S.MAX_TEXT = 4000 -- bytes of text one Add reads
S.MAX_TYPED = 40 -- typed sign-ups on one raid

local SUFFIX = { t = "Tank", h = "Healer", d = "DPS" }
local PREFIX = { tank = "Tank", heal = "Healer", dps = "DPS" }
-- The classes that fight from a distance; every other class is Melee DPS when a sign-up only says DPS.
local RANGED = { MAGE = true, WARLOCK = true, HUNTER = true, PRIEST = true }

-- The sign-up role of a typed role (Tank, Healer, DPS or nil) for a class token: "Tank", "Healer", "Melee DPS" or
-- "Ranged DPS" (the roles Raid-Helper's sign-ups use).
function S.Role(role, class)
  if role == "Tank" or role == "Healer" then return role end
  return RANGED[string.upper(tostring(class or ""))] and "Ranged DPS" or "Melee DPS"
end

-- text -> { ops = { { kind = "add" | "remove", word, role, tentative } }, unread = { word } }, or nil and a sentence.
function S.Parse(text)
  text = tostring(text or "")
  if #text > S.MAX_TEXT then return nil, "That is too long: " .. S.MAX_TEXT .. " characters at most." end
  local out = { ops = {}, unread = {} }
  for line in (text .. "\n"):gmatch("([^\r\n]*)[\r\n]") do
    local head, rest = string.match(line, "^%s*(%a+):%s*(.*)$")
    local lineRole = head and PREFIX[string.lower(head)]
    if not lineRole then rest = line end
    for word in string.gmatch(rest, "[^%s,]+") do
      local kind, tentative, body = "add", nil, word
      local mark = string.sub(body, 1, 1)
      if mark == "-" then kind, body = "remove", string.sub(body, 2)
      elseif mark == "?" then tentative, body = true, string.sub(body, 2) end
      local name, code = string.match(body, "^([^/]*)/(.*)$")
      local role = lineRole
      if name then
        role = SUFFIX[string.lower(code)]
        body = name
        if not role then body = "" end
      end
      if body == "" then
        out.unread[#out.unread + 1] = word
      elseif kind == "remove" then
        out.ops[#out.ops + 1] = { kind = "remove", word = body }
      else
        out.ops[#out.ops + 1] = { kind = "add", word = body, role = role, tentative = tentative }
      end
    end
  end
  return out
end

-- The words of one result: counts joined as "3 added, 1 removed".
local function line(r)
  local parts = {}
  local function say(n, text) if n > 0 then parts[#parts + 1] = n .. " " .. text end end
  say(r.added, "added")
  say(r.updated, "updated")
  say(r.removed, "removed")
  say(r.already, "already signed up")
  say(r.onlyThere, "signed up on Raid-Helper; only there")
  say(r.missing, "not on the typed list")
  if r.full > 0 then parts[#parts + 1] = "No room for " .. r.full .. " (" .. S.MAX_TYPED .. " typed at most)" end
  if #r.unread > 0 then parts[#parts + 1] = "Could not read: " .. table.concat(r.unread, " ") end
  if #parts == 0 then return "Nothing changed." end
  return table.concat(parts, ", ")
end

-- Puts ops onto the typed list (changed in place). ctx: rows (the guild roster by key), keyFn, signed (the keys signed up
-- on Raid-Helper), anyway (a word that names no member is added as written). Answers the line, and the add ops that
-- named no member (the Not read words).
function S.Apply(typed, ops, unread, ctx)
  local r = { added = 0, updated = 0, removed = 0, already = 0, onlyThere = 0, missing = 0, full = 0, unread = unread or {} }
  local notRead = {}
  local function find(key)
    for i, e in ipairs(typed) do if e.key == key then return i, e end end
  end
  for _, op in ipairs(ops) do
    local key = ctx.keyFn(op.word)
    if not key then
      r.unread[#r.unread + 1] = op.word
    elseif op.kind == "remove" then
      local i = find(key)
      if i then
        table.remove(typed, i)
        r.removed = r.removed + 1
      elseif ctx.signed[key] then
        r.onlyThere = r.onlyThere + 1
      else
        r.missing = r.missing + 1
      end
    else
      local kind = op.tentative and "tentative" or "primary"
      local i, e = find(key)
      local row = ctx.rows[key]
      if ctx.signed[key] then
        r.already = r.already + 1
      elseif i then
        local role = op.role and S.Role(op.role, e.class) or e.role
        if role == e.role and kind == e.kind then
          r.already = r.already + 1
        else
          e.role, e.kind = role, kind
          r.updated = r.updated + 1
        end
      elseif not row and not ctx.anyway then
        notRead[#notRead + 1] = { word = op.word, role = op.role, tentative = op.tentative }
      elseif #typed >= S.MAX_TYPED then
        r.full = r.full + 1
      else
        local class = row and row.class or nil
        typed[#typed + 1] = { name = row and row.name or op.word, key = key, role = S.Role(op.role, class), kind = kind,
          class = class }
        r.added = r.added + 1
      end
    end
  end
  return line(r), notRead
end
