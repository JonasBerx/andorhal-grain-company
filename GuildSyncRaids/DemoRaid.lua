local _, ns = ...
if not ns.M then return end
-- DemoRaid.lua: the made-up raid of /gsync demo for the loot flow (#244), so one officer can run a loot night alone.
-- Exports ns.DemoRaid:
--   random(lo, hi) -> a whole number lo..hi (math.random; tests swap it)
--   State() -> this demo session's loot state { list, res, drops, log } (the loot window's list and reserve store,
--     the drops, the demo loot log), or nil with demo off. Memory only, dropped on every
--     "demo" event, so demo off drops the list, the log and every open demo roll.
--   Roster() -> { { key, name } }: the player first, then up to RAIDERS made-up members (the demo rows by key); {} with
--     demo off
--   Drops() -> the item ids the loot window starts with: the first main-spec, not-had item of the demo wish list
--     (ns.WishMine) first; when that list holds none, DROPS[1] goes on it at main spec (ns.WishSave, which in demo
--     writes the session copy only), so the roll popup's BIS tag shows
--   Plan(ranges, rollTime, only) -> { { delay, name, key, roll, hi } } for the made-up raiders (never the player):
--     only (a set of keys, a roll-off or a named roll) -> each named raider rolls on ranges[1]; else a third pass and
--     the others roll main 50 %, off 30 %, disenchant 20 % (ranges[1] when that range is not offered), and one plan in
--     four has its last roller copy the best roll, range and number, so Again can be tried. delay is 1 .. rollTime - 2.
--   MyRoll(hi) -> the player's own roll 1..hi, made here (never /roll: in a real group that goes to the group's chat)
--     and handed to ns.DemoRollIn (LootWindow.lua); printed locally through ns.Say
--   Res() -> this demo session's reserve store { reserves, used, names } (LootWindow's resStore in demo), made once
--     with a made-up list saved by the player: DROPS[3] reserved by the player and raiders 1 and 2 (a reserved roll),
--     DROPS[5] by raider 3 (Assign to <name>); nil with demo off. The Reserve list form may replace the list.
--   Record(rec) -> id (a copy kept in the log, ids from 1001, after LootView's made-up drops); Change(id, fix) ->
--     true | nil, why (false clears a field); Log() -> copies of the records
-- Nothing here is saved or sent.

local M = ns.M
local Plain = GuildSync.Compat.Plain

local RAIDERS = 9
local DROPS = { 16800, 16805, 18814, 17063, 16865, 18832 } -- 18832: a one-hand sword, the Loot council item
local GROUP = { [100] = 1, [99] = 3, [98] = 4 } -- the roll rules' order: main, off, disenchant

local D = { random = function(lo, hi) return math.random(lo, hi) end }
ns.DemoRaid = D

local held, heldFor -- the state and the DemoData table it belongs to

function D.State()
  local d = ns.DemoData and ns.DemoData()
  if type(d) ~= "table" then held, heldFor = nil, nil return nil end
  if heldFor ~= d then
    held, heldFor = { log = {} }, d
  end
  return held
end

M.On("demo", function() held, heldFor = nil, nil end)

local function myName()
  local n = Plain(M.Compat.call("UnitName", "player"))
  return type(n) == "string" and n or "You"
end

function D.Roster()
  local d = ns.DemoData and ns.DemoData()
  if type(d) ~= "table" then return {} end
  local me = ns.MyKey()
  local out = { { key = me, name = myName() } }
  local keys = {}
  for k, r in pairs(type(d.rows) == "table" and d.rows or {}) do
    if k ~= me and type(r) == "table" and type(r.name) == "string" then keys[#keys + 1] = k end
  end
  table.sort(keys)
  for i = 1, math.min(RAIDERS, #keys) do out[#out + 1] = { key = keys[i], name = d.rows[keys[i]].name } end
  return out
end

function D.Drops()
  local st = D.State()
  if not st then return {} end
  if st.drops then return st.drops end
  local list = type(ns.WishMine) == "function" and ns.WishMine() or nil
  local items = type(list) == "table" and type(list.items) == "table" and list.items or {}
  local wish
  for _, w in ipairs(items) do
    if not wish and type(w) == "table" and w.spec == "m" and w.has ~= true and type(w.id) == "number" then wish = w.id end
  end
  if not wish and type(ns.WishSave) == "function" then
    local copy = {}
    for i, w in ipairs(items) do copy[i] = w end
    table.insert(copy, 1, { id = DROPS[1], spec = "m" })
    if ns.WishSave({ changed = type(list) == "table" and list.changed or 0, items = copy }) then wish = DROPS[1] end
  end
  local out = { wish }
  for _, id in ipairs(DROPS) do if id ~= wish then out[#out + 1] = id end end
  st.drops = out
  return out
end

local function offered(ranges, hi)
  for _, r in ipairs(ranges) do if r == hi then return true end end
  return false
end

function D.Plan(ranges, rollTime, only)
  local rnd = D.random
  local last = math.max(1, (tonumber(rollTime) or 20) - 2)
  local out = {}
  for i, m in ipairs(D.Roster()) do
    if i > 1 then
      local hi
      if type(only) == "table" then
        if only[m.key] then hi = ranges[1] end
      elseif rnd(1, 3) ~= 1 then
        local p = rnd(1, 10)
        hi = p <= 5 and 100 or p <= 8 and 99 or 98
        if not offered(ranges, hi) then hi = ranges[1] end
      end
      if hi then out[#out + 1] = { delay = rnd(1, last), name = m.name, key = m.key, roll = rnd(1, hi), hi = hi } end
    end
  end
  if type(only) ~= "table" and #out >= 2 and rnd(1, 4) == 1 then
    local top
    for _, e in ipairs(out) do
      if not top or GROUP[e.hi] < GROUP[top.hi] or (GROUP[e.hi] == GROUP[top.hi] and e.roll > top.roll) then top = e end
    end
    local copier = out[#out] ~= top and out[#out] or out[1]
    copier.hi, copier.roll = top.hi, top.roll
  end
  return out
end

function D.MyRoll(hi)
  if not D.State() or not GROUP[hi] then return end
  local roll = D.random(1, hi)
  ns.Say("Raids demo: you roll " .. roll .. " (1-" .. hi .. ").")
  if type(ns.DemoRollIn) == "function" then
    ns.DemoRollIn({ name = myName(), key = ns.MyKey(), roll = roll, lo = 1, hi = hi })
  end
end

function D.Res()
  local st = D.State()
  if not st then return nil end
  if not st.res then
    local r = D.Roster()
    local rows = {}
    for i = 1, math.min(3, #r) do rows[i] = { key = r[i].key, item = DROPS[3] } end
    if r[4] then rows[#rows + 1] = { key = r[4].key, item = DROPS[5] } end
    st.res = { reserves = { by = ns.MyKey(), at = 1, rows = rows } }
  end
  return st.res
end

local function copy(t)
  local out = {}
  for k, v in pairs(t) do out[k] = v end
  return out
end

function D.Record(rec)
  local st = D.State()
  if not st or type(rec) ~= "table" then return nil, "demo is off" end
  local r = copy(rec)
  r.id, r.src = 1001 + #st.log, "award"
  st.log[#st.log + 1] = r
  return r.id
end

function D.Change(id, fix)
  local st = D.State()
  if not st then return nil, "demo is off" end
  for _, r in ipairs(st.log) do
    if r.id == id then
      for k, v in pairs(type(fix) == "table" and fix or {}) do r[k] = (v ~= false) and v or nil end
      return true
    end
  end
  return nil, "no such award"
end

function D.Log()
  local st = D.State()
  local out = {}
  for i, r in ipairs(st and st.log or {}) do out[i] = copy(r) end
  return out
end
