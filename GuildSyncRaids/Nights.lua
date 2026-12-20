local _, ns = ...
if not ns.M then return end
-- Nights.lua: F (shared piece E), wave 1 (F, second PR). The per-raid saved state: GuildSyncRaidsDB.nights, keyed by the
-- Raid-Helper event id as a string. Each owner keeps its own fields in a night; made and ends are reserved here.
-- ns.Night(key) answers the night, made on first use with made = server time and ends = the held raid's finish (one
-- ns.View() read at creation). ns.NightsLogin() runs at login before the store prune (Raids.lua onLogin): it removes a
-- broken entry, stamps a missing made, copies the held raid's finish into ends (outside demo), and prunes a night at
-- ends + 1 day, or with no ends at made + 2 days. In /gsync demo ns.Night answers a session-only table, never saved.
-- Raids made in the game (#291): a night may hold made_raid = { title, team, start, finish, by, name } (Rules.MadeCheck),
-- kept on the maker's character only and never sent. ns.MakeRaid saves one (ends = its finish, so it prunes like any
-- night), ns.MadeList answers the sound ones for ns.View() (Store.lua) to list beside the pasted raids, ns.DeleteMadeRaid
-- lets its maker remove it, and NightsLogin drops a night whose made_raid is not sound. In demo all three use the
-- session-only table.

local M, Rules = ns.M, ns.Rules
local Plain = GuildSync.Compat.Plain
local call = M.Compat.call

local DAY = 86400

-- Session-only nights for /gsync demo.
local demoNights = {}

local function now()
  local t = Plain(call("GetServerTime"))
  if type(t) == "number" then return t end
  return nil
end

-- The held raids' finishes by event id (the digits, a string), from the view (Store.lua ns.View, Rules.View).
local function finishes()
  local out = {}
  local view = ns.View and ns.View()
  local events = type(view) == "table" and view.events
  if type(events) ~= "table" then return out end
  for _, ev in ipairs(events) do
    if type(ev) == "table" and type(ev.id) == "string" and type(ev.finish) == "number" then out[ev.id] = ev.finish end
  end
  return out
end

-- ns.Night(ev.id).holders: the night for a Raid-Helper event id (a string or a number); nil for any other key.
function ns.Night(key)
  key = Plain(key)
  if type(key) ~= "string" and type(key) ~= "number" then return nil end
  local k = tostring(key)
  if k == "" then return nil end
  local list
  if M.Demo() == true then list = demoNights else list = ns.DB().nights end
  local n = list[k]
  if type(n) ~= "table" then
    n = { made = now(), ends = finishes()[k] }
    list[k] = n
  end
  return n
end

local function nightsNow()
  if M.Demo() == true then return demoNights end
  return ns.DB().nights
end

-- The sound made raids, { id, m } by id: what ns.View() merges. Reads the table at every call.
function ns.MadeList()
  local out = {}
  for id, n in pairs(nightsNow()) do
    if type(n) == "table" and Rules.MadeCheck(id, n.made_raid) then out[#out + 1] = { id = id, m = n.made_raid } end
  end
  table.sort(out, function(a, b) return a.id < b.id end)
  return out
end

-- Makes a raid from the form { title, team, start, finish }: answers its id, or nil and the sentence to show. A made
-- raid is a night of this character (ends = its finish) and is never sent.
function ns.MakeRaid(form)
  local t = now()
  local me = ns.MyKey()
  if not t or type(me) ~= "string" or me == "" then return nil, "Your character is not known yet." end
  local name = Plain(call("UnitName", "player"))
  if type(name) ~= "string" or name == "" then name = me end
  local m, why = Rules.MadeNew(form, t, me, name)
  if not m then return nil, why end
  local list = nightsNow()
  local taken = {}
  for k in pairs(list) do taken[k] = true end
  for _, ev in ipairs(ns.View().events) do taken[ev.id] = true end
  local id = Rules.MadeId(t, me, taken)
  list[id] = { made = t, ends = m.finish, made_raid = m }
  return id
end

-- Deletes a made raid and its night, for the character that made it: true, or nil and the sentence to show.
function ns.DeleteMadeRaid(id)
  id = Plain(id)
  local list = nightsNow()
  local n = type(id) == "string" and list[id]
  if not (type(n) == "table" and Rules.MadeCheck(id, n.made_raid)) then return nil, "That raid is gone." end
  if n.made_raid.by ~= ns.MyKey() then return nil, "The player who made this raid deletes it." end
  list[id] = nil
  return true
end

-- ---------- typed sign-ups (#293) ----------

-- Puts the typed sign-ups of nights[<id>].typed into the view's events (Store.lua ns.View): each entry that Raid-Helper's
-- list does not hold becomes a sign-up with typed = true, the kinds and counts follow, and the name leaves No answer.
function ns.MergeTyped(view)
  local nights = nightsNow()
  for _, ev in ipairs(view.events) do
    local n = nights[ev.id]
    local list = type(n) == "table" and n.typed
    if type(list) == "table" then
      local signed = {}
      for _, s in ipairs(ev.signups) do if s.key then signed[s.key] = true end end
      for _, e in ipairs(list) do
        if type(e) == "table" and type(e.key) == "string" and type(e.name) == "string" and not signed[e.key]
          and (e.kind == "primary" or e.kind == "tentative") then
          signed[e.key] = true
          ev.signups[#ev.signups + 1] = { character = e.name, role = e.role, class = e.class, kind = e.kind, key = e.key,
            typed = true }
          ev.kinds[e.kind] = ev.kinds[e.kind] + 1
          local code = Rules.ROLE_CODE[e.role] -- Rules.View counts primary and late; a typed one is never late
          if code and e.kind == "primary" then ev.counts[code] = ev.counts[code] + 1 end
          for i, name in ipairs(ev.noAnswer) do
            if ns.Key(name) == e.key then table.remove(ev.noAnswer, i) break end
          end
        end
      end
    end
  end
end

-- Types a list onto this client's sign-ups for raid id: ops from SignupText.Parse, applied in order. Answers the line
-- and the words that named no guild member (each { word, role, tentative }, for ns.TypeAnyway), or nil and a sentence.
-- Local to this client: nothing is sent.
local function typeOn(id, ops, unread, anyway)
  local ev
  for _, e in ipairs(ns.View().events) do if e.id == id then ev = e end end
  if not ev then return nil, "That raid is gone." end
  local signed = {}
  for _, s in ipairs(ev.signups) do if s.key and not s.typed then signed[s.key] = true end end
  local n = ns.Night(id)
  local typed = type(n.typed) == "table" and n.typed or {}
  local line, notRead = ns.SignupText.Apply(typed, ops, unread,
    { rows = ns.Roster() or {}, keyFn = ns.Key, signed = signed, anyway = anyway })
  n.typed = #typed > 0 and typed or nil
  return line, notRead
end

function ns.TypeSignups(id, text)
  id = Plain(id)
  if type(id) ~= "string" then return nil, "That raid is gone." end
  local parsed, why = ns.SignupText.Parse(text)
  if not parsed then return nil, why end
  if #parsed.ops == 0 and #parsed.unread == 0 then return "Type or paste at least one name." end
  return typeOn(id, parsed.ops, parsed.unread, false)
end

-- Add anyway: one Not read word, added as typed as written.
function ns.TypeAnyway(id, word)
  id = Plain(id)
  if type(id) ~= "string" or type(word) ~= "table" then return nil, "That raid is gone." end
  return (typeOn(id, { { kind = "add", word = word.word, role = word.role, tentative = word.tentative } }, {}, true))
end

-- At login, before the store prune (the store drops a raid only at login), so the last login that holds a raid copies
-- its finish.
function ns.NightsLogin()
  local t = now()
  if not t then return end
  local nights = ns.DB().nights
  local held
  if M.Demo() ~= true then held = finishes() end
  for k, n in pairs(nights) do
    if type(n) ~= "table" or (n.made_raid ~= nil and not Rules.MadeCheck(k, n.made_raid)) then
      nights[k] = nil
    else
      if type(n.made) ~= "number" then n.made = t end
      if held and held[k] then n.ends = held[k] end
      if type(n.ends) == "number" then
        if t >= n.ends + DAY then nights[k] = nil end
      elseif t >= n.made + 2 * DAY then
        nights[k] = nil
      end
    end
  end
end
