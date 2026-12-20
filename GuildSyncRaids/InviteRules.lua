local _, ns = ...
if not ns.M then return end
-- InviteRules.lua: ticket 57 (stages 1, 4). The invite lists' rules, pure: who is wanted tonight (from the linked
-- roster or the sign-ups), how that compares with the group, the summary line, the plan's input and the missing
-- list. No client call, no state; Tools.lua feeds it the group reads and acts on the answer. #186 adds the promote
-- list's pick (PromoteWanted, for Promote.lua) and Re-form raid's steps (ReformStep, for InviteReform.lua).

local INVITE_PENDING = 60
local INVITE_KINDS = { primary = true, late = true }
local STAND_KINDS = { bench = true, tentative = true }
local DOT = " \194\183 "

-- | and every control byte (a newline would split the chat box text) stripped.
local function noPipes(s) return (string.gsub(tostring(s or ""), "[|%c]", "")) end

local function row(name, key, signup)
  return { name = name, key = key, signup = signup, nosignup = signup == nil or nil,
    role = signup and signup.role or nil, class = signup and signup.class or nil,
    discord = signup and signup.via and signup.discord or nil, via = signup and signup.via or nil }
end

-- ---------- #292: a Discord-only sign-up resolved to a guild character ----------

-- text holds word as a whole word, case ignored: no letter, digit or non-ASCII byte right before or after it.
local function wholeWord(text, word)
  local t, w = string.lower(text), string.lower(word)
  local from = 1
  while true do
    local a, b = string.find(t, w, from, true)
    if not a then return false end
    local before, after = string.sub(t, a - 1, a - 1), string.sub(t, b + 1, b + 1)
    if not string.find(before, "^[%w\128-\255]") and not string.find(after, "^[%w\128-\255]") then return true end
    from = a + 1
  end
end

-- discord, rows ({ [key] = { name, note, officerNote } }), keyOf -> { key, name, how = "same name" | "guild note" } or
-- nil. The same name as a member (keyOf: case ignored, a realm cut) wins; else exactly one member whose public note, or
-- officer note when the row has it, holds the Discord name as a whole word; two or more is no match.
local function Match(discord, rows, keyOf)
  if type(discord) ~= "string" or type(rows) ~= "table" then return nil end
  discord = string.match(discord, "^%s*(.-)%s*$")
  if #discord < 2 then return nil end
  local k = keyOf(discord)
  if k and type(rows[k]) == "table" then return { key = k, name = rows[k].name, how = "same name" } end
  local found, count
  for key, r in pairs(rows) do
    if type(r) == "table" then
      local hit = (type(r.note) == "string" and wholeWord(r.note, discord))
        or (type(r.officerNote) == "string" and wholeWord(r.officerNote, discord))
      if hit then
        count = (count or 0) + 1
        found = { key = key, name = r.name, how = "guild note" }
      end
    end
  end
  if count == 1 then return found end
  return nil
end

-- signups, resolve(discord) -> { key, name, how } | nil -> the sign-ups with each Discord-only one that resolves made a
-- character sign-up: a copy with character and key of the member, and via (how) set. The others are the same tables.
local function Resolved(signups, resolve)
  if type(resolve) ~= "function" then return signups or {} end
  local out = {}
  for i, s in ipairs(signups or {}) do
    local r = (s.character or "") == "" and type(s.discord) == "string" and s.discord ~= "" and resolve(s.discord) or nil
    if r then
      local c = {}
      for k, v in pairs(s) do c[k] = v end
      c.character, c.key, c.via = r.name, r.key, r.how
      out[i] = c
    else
      out[i] = s
    end
  end
  return out
end

-- ev, "roster" | "signups", keyOf(name), resolve(discord) (optional, #292) -> { source, list = { w }, standins = { w } }
local function Wanted(ev, source, keyOf, resolve)
  local signups = Resolved(ev.signups, resolve)
  local lineup = ev.lineup
  local groups = type(lineup) == "table" and type(lineup.groups) == "table" and lineup.groups or nil
  local list, standins = {}, {}
  if source ~= "roster" or not groups then
    for _, s in ipairs(signups) do
      local name = s.character or ""
      if INVITE_KINDS[s.kind] then
        if name == "" then
          list[#list + 1] = { name = s.discord or "", nochar = true, signup = s, role = s.role, class = s.class }
        else
          list[#list + 1] = row(name, s.key or keyOf(name), s)
        end
      elseif STAND_KINDS[s.kind] and name ~= "" then
        standins[#standins + 1] = row(name, s.key or keyOf(name), s)
      end
    end
    return { source = "signups", list = list, standins = standins }
  end
  local byKey = {}
  for _, s in ipairs(signups) do
    local name = s.character or ""
    if name ~= "" then
      local k = s.key or keyOf(name)
      if byKey[k] == nil then byKey[k] = s end
    end
  end
  local seen = {}
  for gi, g in ipairs(groups) do
    for si = 1, 5 do -- an empty seat is false: ipairs would stop there
      local seat = type(g) == "table" and g[si] or nil
      if type(seat) == "table" and type(seat.name) == "string" and seat.name ~= "" then
        local k = seat.key or keyOf(seat.name)
        if not seen[k] then
          seen[k] = true
          local w = row(seat.name, k, byKey[k])
          w.group, w.role, w.class = gi, seat.role or w.role, seat.class or w.class
          list[#list + 1] = w
        end
      end
    end
  end
  local function stand(name, k, s)
    if seen[k] then return end
    seen[k] = true
    standins[#standins + 1] = row(name, k, s)
  end
  for _, r in ipairs(type(lineup.reserve) == "table" and lineup.reserve or {}) do
    local name = type(r) == "table" and r.name or r
    if type(name) == "string" and name ~= "" then
      local k = type(r) == "table" and r.key or keyOf(name)
      stand(name, k, byKey[k])
    end
  end
  for _, kinds in ipairs({ INVITE_KINDS, STAND_KINDS }) do
    for _, s in ipairs(signups) do
      local name = s.character or ""
      if name ~= "" and kinds[s.kind] then stand(name, s.key or keyOf(name), s) end
    end
  end
  return { source = "roster", list = list, standins = standins }
end

local function copy(w)
  local out = {}
  for k, v in pairs(w) do out[k] = v end
  return out
end

-- wanted, { raid, kind, me, now, pending, member(name), inGroupOf(name) } -> st
local function Compare(wanted, inp)
  local pending, t = inp.pending or {}, inp.now or 0
  local inRaid = {}
  for _, r in ipairs(inp.raid or {}) do if r.key then inRaid[r.key] = r end end
  local function state(w)
    if not w.key then return "unknown" end
    if w.key == inp.me or inRaid[w.key] then return "in" end
    if not inp.raid and inp.inGroupOf and inp.inGroupOf(w.name) then return "in" end
    if pending[w.key] and t - pending[w.key] < INVITE_PENDING then return "invited" end
    local m = inp.member and inp.member(w.name)
    if not m then return "unknown" end
    return m.online and "online" or "offline"
  end
  local counts = { total = 0, ["in"] = 0, wrong = 0, invited = 0, online = 0, offline = 0, unknown = 0, extras = 0 }
  local list, wantedKeys = {}, {}
  for _, w in ipairs(wanted.list or {}) do
    local r = copy(w)
    r.state = state(w)
    if w.key then wantedKeys[w.key] = true end
    local at = w.key and inRaid[w.key]
    if r.state == "in" and at and wanted.source == "roster" and inp.kind == "raid" and at.group ~= w.group then
      r.wrong, r.at = true, at.group
      counts.wrong = counts.wrong + 1
    end
    counts.total = counts.total + 1
    counts[r.state] = counts[r.state] + 1
    list[#list + 1] = r
  end
  local standins, standKeys = {}, {}
  for _, w in ipairs(wanted.standins or {}) do
    if w.key then standKeys[w.key] = true end
    local s = state(w)
    if s == "online" or s == "invited" then
      local r = copy(w)
      r.state = s
      standins[#standins + 1] = r
    end
  end
  local extras = {}
  for _, r in ipairs(inp.raid or {}) do
    if r.key and r.key ~= inp.me and not wantedKeys[r.key] then
      extras[#extras + 1] = { name = r.name, key = r.key, group = r.group, standin = standKeys[r.key] or nil }
    end
  end
  counts.extras = #extras
  return { source = wanted.source, list = list, standins = standins, extras = extras, counts = counts }
end

-- st -> "In the raid 14 of 20 · wrong group 2 · ..."; a part whose count is 0 is left out, the first always shows.
local function Line(st)
  local n = st.counts or {}
  local parts = { "In the raid " .. (n["in"] or 0) .. " of " .. (n.total or 0) }
  for _, p in ipairs({ { "wrong", "wrong group " }, { "invited", "invited " }, { "online", "online, not in " },
      { "offline", "offline " }, { "unknown", "not in the guild roster " }, { "extras", "not on the list " } }) do
    local v = n[p[1]] or 0
    if v > 0 then parts[#parts + 1] = p[2] .. v end
  end
  return table.concat(parts, DOT)
end

local TAKEN = { ["in"] = true, invited = true, online = true }

-- st -> the plan's sign-ups: the in, invited and online rows in wanted order, then the extras (never invited).
local function AsSignups(st)
  local out = {}
  for _, w in ipairs(st.list or {}) do
    if TAKEN[w.state] then out[#out + 1] = { character = w.name, key = w.key, kind = "primary" } end
  end
  for _, x in ipairs(st.extras or {}) do out[#out + 1] = { character = x.name, key = x.key, kind = "extra" } end
  -- an invited stand-in holds a party seat too; never invited from here
  for _, x in ipairs(st.standins or {}) do
    if x.state == "invited" then out[#out + 1] = { character = x.name, key = x.key, kind = "extra" } end
  end
  return out
end

local MISSING = { invited = true, online = true, offline = true, unknown = true }

-- st, max -> "Missing: A, B" and the number cut (0 when none), at most max bytes, cut between names; nil when nobody.
local function MissingText(st, max)
  local names = {}
  for _, w in ipairs(st.list or {}) do
    -- a Discord-only row (nochar) stays out: its Discord name is never put into game chat
    if MISSING[w.state] and not w.nochar then names[#names + 1] = noPipes(w.name) end
  end
  if #names == 0 then return nil end
  local full = "Missing: " .. table.concat(names, ", ")
  if #full <= max then return full, 0 end
  local kept = #names - 1
  while kept > 0 do
    local text = "Missing: " .. table.concat(names, ", ", 1, kept) .. " (+" .. (#names - kept) .. " more)"
    if #text <= max then return text, #names - kept end
    kept = kept - 1
  end
  return "Missing: (+" .. #names .. " more)", #names
end

local function seatGroup(g)
  return type(g) == "number" and g == math.floor(g) and g >= 1 and g <= 8
end

-- 57-5. raid { { key, index, group } }, seats (Wanted's roster list), groups (planned, at most 8) ->
-- { moves = { { kind = "set", index, group } | { kind = "swap", index, other } }, wrong, left, missing }.
-- One pass: each member in at most one move, room freed by a move is not reused, outsiders who must make room last.
local function SortPlan(raid, seats, groups)
  local home, order = {}, {}
  for _, s in ipairs(seats or {}) do
    if type(s) == "table" and s.key ~= nil and seatGroup(s.group) and home[s.key] == nil then
      home[s.key] = s.group
      order[#order + 1] = s
    end
  end
  local rows, byKey, room = {}, {}, {}
  for g = 1, 8 do room[g] = 5 end
  for _, r in ipairs(raid or {}) do
    rows[#rows + 1] = r
    if room[r.group] then room[r.group] = room[r.group] - 1 end
    if r.key ~= nil then
      byKey[r.key] = byKey[r.key] or {}
      table.insert(byKey[r.key], r)
    end
  end
  table.sort(rows, function(a, b) return a.index < b.index end)
  local function homeOf(r) return r.key ~= nil and home[r.key] or nil end
  local moves, used, missing, out, outIn = {}, {}, {}, {}, {}
  local wrong = 0
  for _, s in ipairs(order) do
    local G, mine = s.group, byKey[s.key]
    local inPlace = false
    for _, r in ipairs(mine or {}) do if r.group == G then inPlace = true end end
    if not mine then
      missing[#missing + 1] = s.name
    elseif not inPlace then
      wrong = wrong + 1
      local X = mine[1]
      out[#out + 1] = X
      if not used[X.index] then
        if (room[G] or 0) > 0 then
          room[G] = room[G] - 1
          used[X.index] = true
          moves[#moves + 1] = { kind = "set", index = X.index, group = G }
        else
          local best, rank
          for _, P in ipairs(rows) do
            local h = homeOf(P)
            if P.group == G and not used[P.index] and h ~= G then
              local pr = h == X.group and 1 or h and 2 or 3
              if not rank or pr < rank then best, rank = P, pr end
            end
          end
          if best then
            used[X.index], used[best.index] = true, true
            moves[#moves + 1] = { kind = "swap", index = X.index, other = best.index }
            if rank == 3 then outIn[X.group] = (outIn[X.group] or 0) + 1 end
          end
        end
      end
    end
  end
  local last = math.min(groups or 0, 8)
  for g = 1, last do
    local needed, outsiders = 0, {}
    for _, s in ipairs(order) do if s.group == g and byKey[s.key] then needed = needed + 1 end end
    -- outsiders still in g after the roster moves: the unused ones plus those a swap brought in
    for _, r in ipairs(rows) do
      if r.group == g and not homeOf(r) and not used[r.index] then outsiders[#outsiders + 1] = r end
    end
    local extra = needed - (5 - #outsiders - (outIn[g] or 0))
    for _, r in ipairs(outsiders) do
      if extra <= 0 then break end
      for h = last + 1, 8 do
        if room[h] > 0 then
          room[h] = room[h] - 1
          used[r.index] = true
          moves[#moves + 1] = { kind = "set", index = r.index, group = h }
          extra = extra - 1
          break
        end
      end
    end
  end
  local left = 0
  for _, X in ipairs(out) do if not used[X.index] then left = left + 1 end end
  return { moves = moves, wrong = wrong, left = left, missing = missing }
end

-- ---------- 57 wave 4: invite results and the keyword (pure) ----------

-- The client's global strings for an invite's answer, in match order, each with its kind. No English default: a
-- missing string switches its own pattern off.
local RESULT_STRINGS = { { "ERR_DECLINE_GROUP_S", "declined" }, { "ERR_ALREADY_IN_GROUP_S", "busy" },
  { "ERR_BAD_PLAYER_NAME_S", "notfound" }, { "ERR_JOINED_GROUP_S", "joined" }, { "ERR_RAID_MEMBER_ADDED_S", "joined" } }

local function escape(s) return (string.gsub(s, "[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")) end

-- line: a system line; lookup(name) -> the client string. -> { kind, name } for the first format that matches, else
-- nil. A format that is not a string or does not hold exactly one %s is skipped. A player link is cut to its name.
local function MatchResult(line, lookup)
  if type(line) ~= "string" then return nil end
  for _, e in ipairs(RESULT_STRINGS) do
    local v = lookup(e[1])
    if type(v) == "string" then
      local left, right = string.match(v, "^(.-)%%s(.*)$")
      if left and not string.find(right, "%s", 1, true) then
        local name = string.match(line, "^" .. escape(left) .. "(.+)" .. escape(right) .. "$")
        if name then
          name = string.match(name, "^|Hplayer:([^:|]+)") or name
          return { kind = e[2], name = name }
        end
      end
    end
  end
  return nil
end

local function trim(s) return (string.match(s, "^%s*(.-)%s*$")) end

-- The whole text is one of the keywords (words split by spaces): trimmed, case ignored, plain equality.
local function KeywordMatch(text, keywords)
  if type(text) ~= "string" or type(keywords) ~= "string" then return false end
  local t = string.lower(trim(text))
  if t == "" then return false end
  for w in string.gmatch(keywords, "%S+") do
    if t == string.lower(w) then return true end
  end
  return false
end

local WORD_WHY = "the keyword is 1 to 20 characters, with no space and no |"

-- A keyword as stored: trimmed, 1 to 20 characters, no space, no |, lower-case; else nil and the why.
local function KeywordWord(arg)
  if type(arg) ~= "string" then return nil, WORD_WHY end
  local w = trim(arg)
  if #w < 1 or #w > 20 or string.find(w, "[%s%c]") or string.find(w, "|", 1, true) then return nil, WORD_WHY end
  return string.lower(w)
end

local WORDS_MAX = 5
local WORDS_WHY = "give 1 to 5 keywords, each 1 to 20 characters, with no |"

-- The keywords as stored: 1 to 5 words split by spaces, each by KeywordWord, a repeat dropped, joined by one space
-- (a single word is a list of one); "on" and "off" are the slash's switch (#279) and no keywords; else nil and the why.
local function KeywordWords(arg)
  if type(arg) ~= "string" then return nil, WORDS_WHY end
  local out, seen, n = {}, {}, 0
  for raw in string.gmatch(arg, "%S+") do
    n = n + 1
    local w = KeywordWord(raw)
    if not w or n > WORDS_MAX or w == "on" or w == "off" then return nil, WORDS_WHY end
    if not seen[w] then
      seen[w] = true
      out[#out + 1] = w
    end
  end
  if #out == 0 then return nil, WORDS_WHY end
  return table.concat(out, " ")
end

-- The stored keywords for a line: "a", "a" or "b", "a", "b" or "c".
local function KeywordQuote(keywords)
  local q = {}
  if type(keywords) ~= "string" then return "" end
  for w in string.gmatch(keywords, "%S+") do q[#q + 1] = '"' .. w .. '"' end
  if #q < 2 then return q[1] or "" end
  return table.concat(q, ", ", 1, #q - 1) .. " or " .. q[#q]
end

-- ---------- #186: the promote list and Re-form raid (pure) ----------

-- raid { { name, key, ranked, online } } (ranked: plain true for the leader or an assistant, false for neither, nil
-- unknown), list { [key] = name }, me -> the rows to promote: on the list, plainly neither, online, not me.
local function PromoteWanted(raid, list, me)
  local out = {}
  for _, r in ipairs(raid or {}) do
    if r.key ~= nil and r.key ~= me and list[r.key] and r.ranked == false and r.online ~= false then
      out[#out + 1] = r
    end
  end
  return out
end

local REFORM_MAX, ALONE_SEATS = 120, 4

-- The re-form's next step. s = { names, sent = { [name] = true }, converted, started, out } (out: the old group may
-- still stand), g = { kind = "raid" | "party" | nil, leader, now } -> { kind = "wait" } | { kind = "invite", names } |
-- { kind = "convert" } | { kind = "done" } | { kind = "stop", why = "late" | "leader" }.
local function ReformStep(s, g)
  if g.now - s.started > REFORM_MAX then return { kind = "stop", why = "late" } end
  if s.out then return { kind = "wait" } end
  if g.kind and not g.leader then return { kind = "stop", why = "leader" } end
  local unsent = {}
  for _, name in ipairs(s.names) do if not s.sent[name] then unsent[#unsent + 1] = name end end
  if #unsent == 0 then return { kind = "done" } end
  if g.kind == "raid" then return { kind = "invite", names = unsent } end
  if g.kind == "party" then return s.converted and { kind = "wait" } or { kind = "convert" } end
  if next(s.sent) then return { kind = "wait" } end -- alone with invites out: wait for the first to join
  local first = {}
  for i = 1, math.min(ALONE_SEATS, #unsent) do first[i] = unsent[i] end
  return { kind = "invite", names = first }
end

ns.InviteRules = { Match = Match, Resolved = Resolved, Wanted = Wanted, Compare = Compare, Line = Line, AsSignups = AsSignups, MissingText = MissingText,
  SortPlan = SortPlan, RESULT_STRINGS = RESULT_STRINGS, MatchResult = MatchResult, KeywordMatch = KeywordMatch,
  KeywordWord = KeywordWord, KeywordWords = KeywordWords, KeywordQuote = KeywordQuote, PromoteWanted = PromoteWanted, ReformStep = ReformStep, REFORM_MAX = REFORM_MAX }
