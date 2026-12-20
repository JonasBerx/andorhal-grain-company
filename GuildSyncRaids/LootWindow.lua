local _, ns = ...
if not ns.M then return end
-- LootWindow.lua: the loot window, where the loot runner lists items, runs one roll at a time and assigns the winner.
-- Exports:
--   ns.LootRoom(host, w, h, tab) -> true | false  draws the window's one content (V.root, built once) in host, w x h
--     from host's top left, moving it from whichever host showed it last. Order: tab and not leading -> false (nothing
--     built, onTab cleared, the content hidden when on host); a build that threw -> false for good; w nil -> false (onTab
--     cleared when the content is on host); else drawn, onTab = tab. The tab (LootBoard.lua) and the card share it.
--   ns.Cards.loot = { build(card), draw(card, view, rows, t, L) }  the "loot" owner card (Page.lua's ns.Cards contract):
--     a host on the card's body, drawn through ns.LootRoom(host, L.viewW - 16, L.cardH - 44, false)
--   ns.OnLootWindow(event)        LOOT_OPENED merges the boss loot window into the list; LOOT_CLOSED forgets it
--   ns.DrawLootBar(bar, ev) -> h  the "Loot to roll" bar button for the Loot tab; (bar, nil) hides it and answers 0
--   ns.WantLootTab(ev) -> bool    true when this player runs the loot and ev's raid is chosen or already holds a list
--   ns.RollSlash()                /gsraids roll: the page, then the Loot tab's window for the shown raid when that tab
--                                 shows it (the bar's click too), else the loot card
--   ns.SetSessionOption(key, v) -> true | nil  writes rollTime, send, council, give or awardChannel in
--                                 GuildSyncRaidsDB.session
--   ns.LootMethod(ev) -> "roll" | "sr" | "council"  ev's saved loot method (the item list's method), read from
--                                 GuildSyncRaidsDB.nights without making a night; anything else answers "roll"
-- Only the raid leader, an assistant or the party leader runs the loot (ns.Leads("player")); anyone may see the list.
-- The item list: { items = { { n, item, suffix, count, from } }, done = {}, next } in ns.Night(<shown raid>).session
-- while a raid is shown, else in a session-only table; demo uses DemoRaid.State() (DemoRaid.lua). n is the list's
-- next number (1-999), never reused. Items come from the item box (a typed or pasted link or id, or a shift-click
-- through ns.Items.Box), "From raid chat" (the player's own raid lines of the last 2 minutes) and the boss loot window
-- (ns.OnLootWindow on LOOT_OPENED, merged by item and suffix, never doubled on a re-open).
-- The loot method (219-2, d199): list.method = "sr" (Soft reserve) | "council" (Loot council), nil = Roll (the default;
-- fixList drops any other value). The method button ("Loot: Roll" | "Loot: SR" | "Loot: Council"; leading only)
-- opens a menu of
-- Roll, Soft reserve and Loot council; a pick saves it on the shown list (the raid's night; the loose and demo lists
-- keep it in memory), closes the Reserve list form outside Soft reserve and the council form and view outside Loot
-- council, and sends nothing (an open roll goes on). Under Roll every row rolls; Kinds and Reserves below apply only
-- under their method.
-- Kinds (Loot council only; else every row is a Roll row and hand kinds, cases and flags are not read): each row is
-- a Roll or a Council item (ns.LootPolicy over ns.Items.Info, the raid size and the flags); the size is the linked
-- lineup's (ns.Lineups), else GetInstanceInfo's, else the group's. A hand choice is saved on the
-- row as kind ("roll" | "council") and case ("time" | "nobody": why a council item went to a roll, recorded through
-- RR.CouncilWhy). The raid leader's council flags, set before the first pull (ns.PullRules, ns.PullList), are saved
-- as ns.Night(<shown raid>).flagged = { [itemId] = true }. A Council row opens the council form (winner, reason,
-- others considered), which records how "council" through RR.CouncilRecord; Change on a council award uses the same form.
-- Reserves (Soft reserve only; no item is a council item there, and a hand "roll" from Roll for everyone is kept):
-- "Reserve list" (leading only; it takes the method button's place on the item row, the method button going to a line
-- of its own below) opens a paste form on the card. Save reads it (RR.ReserveParse,
-- RR.ReserveCheck against the raid roster, the size and the council items) and writes ns.Night(<shown raid>).reserves
-- = { by, at, rows = { { key, item, suffix } } } (the counted rows; at above the saved one), then sends one L; with
-- the raid roster unknown (no group) or no line read nothing is saved. Pick on a "not in the raid" line maps the
-- pasted key to a roster member in night.names = { [pastedKey] = memberKey } and re-saves (it sends nothing); "Send
-- to the raid" re-sends the saved list with a new at. The form lists the result lines in a scroll area: every
-- not-counted row, the first 40 bad lines and the first 20 not-kept rows, each cut ending in one "and <k> more"
-- line (the paste box takes at most 20000 letters). Only a list whose by is this player's own key settles rows or is re-sent; a list
-- held from another player's L is named when the form opens. A Roll row (no hand kind) with unused reserves of members in the
-- raid is a Reserved row: two or more start a reserved roll (RR.Open's opts.reserved, an O of kind S on 100 and 99,
-- RR.ReserveLine), one is "Assign to <name>" (RR.ReserveRecord, how sr); "Roll for everyone" in its menu makes it a
-- Roll row. Each sr award spends the reserve in night.used = { [ref] = { key, item } } (RR.ReserveUse; a Change moves
-- or clears it). In demo the three keys live in DemoRaid.Res(), which starts with a made-up list, and nothing is sent.
-- Demo (#244): the player leads a made-up raid (DemoRaid.Roster) and the list starts with made-up drops. Start roll
-- and Roll again plan the raiders' rolls (DemoRaid.Plan, added at their delays) and open the player's own popup
-- (ns.DemoRollPopup); the popup's click comes back through ns.DemoRollIn. No chat roll counts in a demo roll. Awards
-- and Changes go to the demo loot log (DemoRaid.Record, DemoRaid.Change); a demo roll ends with any "demo" event.
-- Under Soft reserve the made-up reserve list settles rows; under Loot council the demo's sword is a Council row and
-- the council view lists the made-up raiders who want it (#244 part 2).
-- Every library (Items, Group, Nights, Chat, RollRules, LootPolicy, Store, PullRules) is read at call time.
-- Every handler runs under M.Safe. Text from another player or typed by this one goes through ns.Escape before SetText.
-- Sends (raids_r through ns.SendRaidsR, read at the moment of sending; LOOT-SESSION-FORMAT.md): from a click only, and
-- only while leading in a raid with demo off, one O at Start roll, 10 s more (the open roll's stamp with the later
-- closes while it is still the last stamp taken, else the next stamp) and
-- Roll again, one L per reserve Save and per "Send to the raid" (SW.PackL; written to the night before the send, so
-- the own echo reads old), one W per award whose loot record answered an id, and one W per good Change (edited above the last
-- version sent, kept as d.sent on the done row). Close sends nothing. An O takes its (session, n) from SW.NextStamp,
-- saved at GuildSyncRaidsDB.session.wire before the send (the first of a login takes a new stamp session); a W uses
-- the list's session, the row's n and the place. A refusal shows one "Not sent to the raid: <why>" line and nothing is
-- tried again by itself. The reader knows a W's subject only once its store took the record (RollPopup.lua, onWon),
-- so the Change of an award whose W was refused reaches the raiders as a new subject and counts against the told cap.
-- Chat (#256, #260), from a click only (the 5 s line from the tick), never in demo: Start roll says the open line;
-- Roll again its line, then the tie's result line (RR.ResultLine, built before RR.Again); an award from a roll the
-- award line (RR.WinLine) on session.awardChannel (RR.AwardChannel, Off says none; a refused channel fills the chat box
-- and the notice says why), then the result line. The 1 s tick says RR.WarnLine once per round when RR.WARNTIME
-- seconds are left, sent only (d224: never the chat box; with send off it is dropped). Roll calls (open, reserved, again, the 5 s line) take RR.Channel: a raid warning while leading,
-- raid chat otherwise; the result line keeps to raid (or party) chat. The result line follows only when the line
-- before it did not fill the chat box (the box holds one line).
-- Hand-over (session.give, off by default): after an award's record, W and chat line, Assign, Assign by hand, council
-- Assign and the one-reserver Assign (never the guild bank or a Change) give the item from the open loot window by
-- master loot (GiveMasterLoot), once, from the click, only when the record was accepted; a failure shows one "Not handed over: <why>" line.
-- Layout: state and inputs, the list, the hand-over, the roll, the bar, the content (build, draw), the room and the
-- card, the slash and the settings.
-- A counted main-spec roll row (group 1 or 2) whose key holds the item at spec m and not has on its BiS list (ns.Wants)
-- gets the note "BIS" first (219-1, d190); the roll order does not read the list.
-- The board, top to bottom: the hint and the item row (box, From raid chat, the method button; under Soft reserve
-- Reserve list there and the method button on a line of its own below), the why
-- line, the roll block (V.roll, an outlined Kit.Inset: head, BiS line, roll rows, outcome, buttons right to left,
-- typing row), the Reserve list form, the hand form, the council form and view, the two lists (To roll (n), Done (n):
-- side by side from STACK_W, else stacked; two-line rows), and the foot line ("Loot log" on the tab only). The room's
-- height decides what gives way (Done folds, then the roll rows go down to 1, then To roll folds). Class colours
-- through ns.ClassText (GroupsView.lua), item colours through C_Item.GetItemQualityColor; no item icons.

local M = ns.M
local K = M.Kit
local Plain = GuildSync.Compat.Plain

local LOOT_BUTTON = "Loot to roll"
local LEAD_WHY = ns.Text.LEADS_GROUP
local NO_BOX = "No edit box on this client."
local HEARD_SECONDS, HEARD_MAX = 120, 20
local MAX_N, MAX_COUNT, MAX_ID = 999, 9, 2147483647
local FULL = "The list is full (" .. MAX_N .. " items this night)."
local ROW_H = 24

-- A text role of the kit, read at call time (the kit makes its font object on the first read).
local function role(name) return K.Tokens.text[name] end

local function now()
  local t = M.Compat.call("GetServerTime")
  t = Plain(t)
  return type(t) == "number" and t or 0
end

local function esc(s) return ns.Escape(tostring(s or "")) end

-- true only when ns.Leads("player") answers true; a missing function counts as not allowed. In demo the player runs
-- the made-up raid (DemoRaid.lua), so it is always true.
local function leads()
  if M.Demo() == true then return true end
  if type(ns.Leads) ~= "function" then return false end
  local a = ns.Leads("player")
  return Plain(a) == true
end

-- onTab: the content was last drawn by the Loot tab (ns.LootRoom with tab true) and not left since.
local onTab = false

-- Refreshes the page while the loot card shows, or while the Loot tab shows the window (no card, no paste, not the log).
local function redraw()
  local u = ns.UI and ns.UI()
  local P = ns.PageState
  if not u or not P then return end
  if P.card == "loot" or (onTab and P.card == nil and not P.pasting and P.tab == "loot" and P.lootPart ~= "log") then
    ns.RefreshPage(u.page)
  end
end

-- ---------- the item list ----------

local loose = { items = {}, done = {}, next = 0 } -- no raid shown

local function whole(v, lo, hi) return type(v) == "number" and v % 1 == 0 and v >= lo and v <= hi end

-- Saved rows are read back as written by this file only; anything else (a hand edit, an old shape) is dropped.
local function goodRow(r)
  return type(r) == "table" and whole(r.n, 1, MAX_N) and whole(r.item, 1, MAX_ID) and whole(r.count, 1, MAX_COUNT)
    and (r.suffix == nil or type(r.suffix) == "number")
end
local function goodDone(d)
  return type(d) == "table" and type(d.rec) == "table" and whole(d.rec.item, 1, MAX_ID) and type(d.rec.how) == "string"
end
local function keep(list, good)
  local out = {}
  for _, x in ipairs(list) do if good(x) then out[#out + 1] = x end end
  return out
end

local function fixList(s)
  s.items = keep(type(s.items) == "table" and s.items or {}, goodRow)
  s.done = keep(type(s.done) == "table" and s.done or {}, goodDone)
  if not whole(s.next, 0, MAX_N) then s.next = 0 end
  if s.method ~= "sr" and s.method ~= "council" then s.method = nil end
  for _, r in ipairs(s.items) do if r.n > s.next then s.next = r.n end end
  return s
end

-- -> the shown raid's event from ns.View().events, or nil (no raid chosen, or demo).
local function shownEvent(view)
  if M.Demo() == true then return nil end
  local chosen = ns.PageState and ns.PageState.chosen
  local ev
  if chosen ~= nil and type(ns.View) == "function" then
    for _, x in ipairs((view or ns.View()).events) do if x.key == chosen then ev = x end end
  end
  return ev
end

-- The demo's list: DemoRaid's state for this demo session, started once with its made-up drops (rows from 1).
local function demoList()
  local D = ns.DemoRaid
  local st = type(D) == "table" and D.State() or nil
  if not st then return fixList({}) end
  if not st.list then
    st.list = { items = {}, done = {}, next = 0 }
    for i, id in ipairs(D.Drops()) do st.list.items[i] = { n = i, item = id, count = 1, from = "demo" } st.list.next = i end
  end
  return st.list
end

-- -> the item list of the shown raid, else the session-only table.
local function currentList()
  if M.Demo() == true then return demoList() end
  local ev = shownEvent()
  local key = ev and ev.id
  local night = key ~= nil and type(ns.Night) == "function" and ns.Night(key) or nil
  if type(night) ~= "table" then return fixList(loose) end
  if type(night.session) ~= "table" then night.session = {} end
  return fixList(night.session)
end

local function findRow(list, id, suffix)
  for i, r in ipairs(list.items) do
    if r.item == id and r.suffix == suffix then return r, i end
  end
  return nil
end

-- Adds one of id (suffix) to list -> row | nil, why. The same item again raises its count.
local function addItem(list, id, suffix, from)
  local r = findRow(list, id, suffix)
  if r then
    if r.count >= MAX_COUNT then return nil, "At most " .. MAX_COUNT .. " of one item." end
    r.count = r.count + 1
    return r
  end
  if list.next >= MAX_N then return nil, FULL end
  list.next = list.next + 1
  r = { n = list.next, item = id, suffix = suffix, count = 1, from = from }
  list.items[#list.items + 1] = r
  return r
end

local function removeRow(list, n)
  for i, r in ipairs(list.items) do
    if r.n == n then table.remove(list.items, i) return true end
  end
  return nil
end

local function itemName(id)
  local info = ns.Items and ns.Items.Info(id)
  return type(info) == "table" and info.name or ("item #" .. tostring(id))
end

-- The item shown on a row: its name (escaped), and the count past 1.
local function itemText(r)
  local s = esc(itemName(r.item))
  if r.count > 1 then s = s .. " x" .. r.count end
  return s
end

-- ---------- kinds (LOOT-POLICY.md through ns.LootPolicy) ----------

local SIZES = { [10] = true, [20] = true, [40] = true }

-- The raid's size: the linked roster's, else the game's instance answer, else the group's -> 10 | 20 | 40 | "party"
-- | nil (a raid of unknown size: the council rules apply).
local function raidSize(ev)
  if ev ~= nil and type(ns.Lineups) == "function" then
    local ls = ns.Lineups()
    for _, l in ipairs(type(ls) == "table" and ls or {}) do
      if type(l) == "table" and tostring(l.event) == tostring(ev.id) and SIZES[l.size] then return l.size end
    end
  end
  -- the 2nd value is the instance type, the 5th the most players; a compat call can answer nothing
  local _, kind, _, _, most = M.Compat.call("GetInstanceInfo")
  if kind == "raid" and most ~= nil and SIZES[most] then return most end
  if kind == "party" then return "party" end
  local g = type(ns.GroupKind) == "function" and ns.GroupKind() or nil
  if Plain(g) == "party" then return "party" end
  return nil
end

-- The raid leader's council flags for ev: { [itemId] = true }, read from ns.Night(ev.id).flagged; bad entries are
-- dropped. ns.Night is called only for an event found in ns.View().events (shownEvent).
local function flagsOf(ev)
  local out = {}
  if ev == nil or type(ns.Night) ~= "function" then return out end
  local night = ns.Night(ev.id)
  local f = type(night) == "table" and night.flagged or nil
  if type(f) == "table" then
    for k, v in pairs(f) do if whole(k, 1, MAX_ID) and v == true then out[k] = true end end
  end
  return out
end

-- Flags close at the raid's first pull: -> false, or true, why. A missing pull record or a throw counts as done.
local PULLED, NO_PULLS = "the first pull is done", "the pull record is missing"
local function firstPullDone(ev)
  local PR = ns.PullRules
  if type(PR) ~= "table" or type(PR.ForRaid) ~= "function" or type(ns.PullList) ~= "function"
    or type(ns.View) ~= "function" then return true, NO_PULLS end
  local n
  if not M.Safe(function() n = #PR.ForRaid(ns.PullList(), ev, ns.View().events) end) or type(n) ~= "number" then
    return true, NO_PULLS
  end
  if n > 0 then return true, PULLED end
  return false
end

-- The list's loot method -> "roll" | "sr" | "council" (anything but "sr" or "council" is Roll).
local METHODS = { sr = true, council = true }
local function methodOf(list)
  local m = type(list) == "table" and list.method or nil
  return METHODS[m] and m or "roll"
end

-- ev's saved loot method, read from GuildSyncRaidsDB.nights without making a night -> "roll" | "sr" | "council".
function ns.LootMethod(ev)
  if type(ev) ~= "table" or ev.id == nil or type(ns.DB) ~= "function" then return "roll" end
  local db = ns.DB()
  local nights = type(db) == "table" and rawget(db, "nights") or nil
  local night = type(nights) == "table" and rawget(nights, tostring(ev.id)) or nil
  return methodOf(type(night) == "table" and rawget(night, "session") or nil)
end

-- A row's kind under method -> "roll" | "council", reason | nil, hand. Outside Loot council every row rolls (under
-- Soft reserve a hand "roll" stays a hand choice, so Roll for everyone still clears the reserve); under Loot council
-- a hand choice saved on the row (r.kind) wins.
local function kindOf(r, size, flags, method)
  if method ~= "council" then
    if method == "sr" and r.kind == "roll" then return "roll", nil, true end
    return "roll", nil, false
  end
  if r.kind == "roll" or r.kind == "council" then return r.kind, nil, true end
  local LP = ns.LootPolicy
  if type(LP) ~= "table" or type(LP.Kind) ~= "function" then return "roll", "loading" end
  local info = ns.Items and ns.Items.Info(r.item)
  return LP.Kind(info, size, flags[r.item] == true)
end

-- What the kinds are read against, now: -> the shown raid's size, its flags, its event (or nil).
local function policyNow()
  local ev = shownEvent()
  return raidSize(ev), flagsOf(ev), ev
end

-- A row's kind, read now for the list's own raid.
local function kindNow(r)
  local size, flags = policyNow()
  return kindOf(r, size, flags, methodOf(currentList()))
end

-- -> row n of list, or nil.
local function rowAt(list, n)
  for _, r in ipairs(list.items) do if r.n == n then return r end end
end

local CASES = { { "time", "Roll: no decision in two minutes" }, { "nobody", "Roll: no Raider wanted it" } }

local function kindText(kind, reason, hand, case)
  local word = kind == "council" and "Council" or "Roll"
  if hand then
    if kind == "council" then return "Council: by the loot master" end
    for _, c in ipairs(CASES) do if c[1] == case then return c[2] end end
    return word
  end
  local LP = ns.LootPolicy
  return type(LP) == "table" and type(LP.Text) == "function" and LP.Text(kind, reason) or word
end

-- ---------- inputs ----------

local V -- the card's pieces, set by build
local function say(text)
  if V and V.why then V.why:SetText(text or "") end
end

-- A typed or pasted value -> id, suffix | nil, why (why escaped).
local function parseInput(text)
  text = Plain(text)
  if type(text) ~= "string" then return nil, "Type or paste an item link or id." end
  local s = text:match("^%s*(.-)%s*$")
  if s == "" then return nil, "Type or paste an item link or id." end
  if s:find("|Hitem:", 1, true) then
    local id, suffix = ns.Items.Id(s)
    if id then return id, suffix end
    return nil, "Not an item link: " .. esc(s)
  end
  local digits = s:match("^%d+$")
  local id = digits and tonumber(digits)
  if id and id >= 1 and id <= MAX_ID then return id, nil end
  if digits then return nil, "Not an item id: " .. esc(s) end
  return nil, "Not an item link or id: " .. esc(s)
end

local function submitBox(box)
  local text = box:GetText()
  box:SetText("")
  local id, suffix = parseInput(text)
  if not id then
    say(suffix)
  else
    local r, why = addItem(currentList(), id, suffix, "typed")
    say(r and "" or why)
  end
  redraw()
end

-- The player's own item links in raid chat: { item, suffix, at }, the last HEARD_SECONDS, at most HEARD_MAX.
local heard = {}

local function pruneHeard(t)
  local keep = {}
  for _, h in ipairs(heard) do
    if t - h.at <= HEARD_SECONDS then keep[#keep + 1] = h end
  end
  while #keep > HEARD_MAX do table.remove(keep, 1) end
  heard = keep
end

local function onRaidLine(text, name)
  if type(text) ~= "string" or type(name) ~= "string" then return end
  local me = ns.MyKey()
  if me == nil or ns.Key(name) ~= me then return end
  local t = now()
  for link in text:gmatch("|Hitem:[^|]*") do
    local id, suffix = ns.Items.Id(link)
    if id then heard[#heard + 1] = { item = id, suffix = suffix, at = t } end
  end
  pruneHeard(t)
end
if type(ns.OnChat) == "function" then ns.OnChat("raid", onRaidLine) end

local function fromChat()
  pruneHeard(now())
  if #heard == 0 then
    say("No item links from you in raid chat in the last 2 minutes.")
  else
    local list, why = currentList(), nil
    for _, h in ipairs(heard) do
      local r, w = addItem(list, h.item, h.suffix, "chat")
      if not r then why = w end
    end
    heard = {}
    say(why or "")
  end
  redraw()
end

-- ---------- the hand-over (master loot) ----------

-- With GuildSyncRaidsDB.session.give on, an award (Assign, Assign by hand, council Assign, the one-reserver Assign;
-- never the guild bank or a Change) hands the item over after its record: the lowest slot of the open loot window
-- not yet given in this window whose link has the row's item and suffix (a slot given stays given until LOOT_CLOSED,
-- or until its link holds another item), the candidate whose full name is the winner's, else the one candidate whose
-- ns.Key matches the winner's (two or more and none exact: none), one GiveMasterLoot. Only for an accepted record.
-- From a click only, never retried, nothing in demo. Answers nil (handed over or not tried) or one
-- "Not handed over: <why>" line. Not checked in the game client.
local keepSlots, safeHandOver
do
  local NA = "Not handed over: not available on this client"
  local NEEDS = { "InCombatLockdown", "GetNumLootItems", "GetLootSlotLink", "GetMasterLootCandidate", "GiveMasterLoot",
    "C_PartyInfo.GetLootMethod", "GetRaidRosterInfo" }
  local open -- nil while the loot window is closed, else { used = { [slot] = "<item>:<suffix>" given } } (memory only)

  local function has(path)
    return type(GuildSync) == "table" and type(GuildSync.Compat) == "table"
      and type(GuildSync.Compat.Has) == "function" and GuildSync.Compat.Has(path) == true
  end

  local function giveOn()
    local db = ns.DB()
    return type(db.session) == "table" and db.session.give == true
  end

  function keepSlots(event)
    if event == "LOOT_OPENED" then open = open or { used = {} } elseif event == "LOOT_CLOSED" then open = nil end
  end

  local function masterLoot()
    local method, partyID, raidID = M.Compat.call("C_PartyInfo.GetLootMethod")
    local ML = 2
    local E = type(Enum) == "table" and Enum.LootMethod or nil
    if type(E) == "table" and type(E.Masterlooter) == "number" then ML = E.Masterlooter end
    if method ~= ML and method ~= "master" then return false end
    if partyID == 0 then return true end
    if type(raidID) ~= "number" then return false end
    local rn = M.Compat.call("GetRaidRosterInfo", raidID)
    local k = type(rn) == "string" and ns.Key(rn) or nil
    return k ~= nil and k == ns.MyKey()
  end

  local function handOver(row, who)
    if not giveOn() or M.Demo() == true then return nil end
    for _, path in ipairs(NEEDS) do
      if not has(path) then return NA end
    end
    local combat = M.Compat.call("InCombatLockdown")
    if combat ~= false then return "Not handed over: in combat" end
    if not open then return "Not handed over: the loot window is not open" end
    if not masterLoot() then return "Not handed over: master loot is not on" end
    local n = M.Compat.call("GetNumLootItems")
    if type(n) ~= "number" then n = 0 end
    local want, slot = tostring(row.item) .. ":" .. tostring(row.suffix), nil
    for s = 1, math.min(n, 50) do
      local link = M.Compat.call("GetLootSlotLink", s)
      local id, suffix = ns.Items.Id(link)
      local here = id and (tostring(id) .. ":" .. tostring(suffix)) or nil
      if open.used[s] ~= nil and open.used[s] ~= here then open.used[s] = nil end -- the slot holds another item now
      if open.used[s] == nil and here == want then slot = s break end
    end
    if not slot then return "Not handed over: the item is not in the loot window" end
    local notOn = "Not handed over: " .. esc(who) .. " is not on the master loot list"
    local key = type(who) == "string" and ns.Key(who) or nil
    if key == nil then return notOn end
    local max = type(MAX_RAID_MEMBERS) == "number" and MAX_RAID_MEMBERS or 40
    local index, matches, only = nil, 0, nil
    for i = 1, max do
      local name = M.Compat.call("GetMasterLootCandidate", slot, i)
      if type(name) == "string" then
        if name == who then index = i break end
        local k = ns.Key(name)
        if k ~= nil and k == key then matches, only = matches + 1, i end
      end
    end
    if not index and matches == 1 then index = only end
    if not index then return notOn end
    local ok = M.Compat.Try("GiveMasterLoot", slot, index)
    if ok ~= true then return NA end
    open.used[slot] = want
    return nil
  end

  function safeHandOver(row, who)
    local line
    if not M.Safe(function() line = handOver(row, who) end) then line = NA end
    return line
  end
end

-- Routed by Raids.lua for LOOT_OPENED and LOOT_CLOSED. The loot window's slots merge into the list by item and suffix
-- at the window's count, so a re-open never doubles a row. LOOT_CLOSED forgets the open window.
function ns.OnLootWindow(event)
  keepSlots(event)
  if event ~= "LOOT_OPENED" or not leads() then return end
  local kind = type(ns.GroupKind) == "function" and ns.GroupKind() or nil
  kind = Plain(kind)
  if kind ~= "raid" and kind ~= "party" then return end
  local n = M.Compat.call("GetNumLootItems")
  n = Plain(n)
  if type(n) ~= "number" or n < 1 then return end
  local seen, order = {}, {}
  for i = 1, math.min(n, 50) do
    local link = M.Compat.call("GetLootSlotLink", i)
    local id, suffix = ns.Items.Id(link)
    -- only uncommon or better: a quality known and below 2 (poor, common) is skipped; a loading item is kept
    local info = id and ns.Items.Info(id)
    if id and type(info) == "table" and type(info.quality) == "number" and info.quality < 2 then id = nil end
    if id then
      local k = tostring(id) .. ":" .. tostring(suffix)
      if not seen[k] then
        seen[k] = { item = id, suffix = suffix, count = 0 }
        order[#order + 1] = seen[k]
      end
      seen[k].count = seen[k].count + 1
    end
  end
  if #order == 0 then return end
  local list = currentList()
  for _, s in ipairs(order) do
    local r = findRow(list, s.item, s.suffix)
    if r then
      r.count = math.min(MAX_COUNT, math.max(r.count, s.count))
    elseif list.next < MAX_N then
      list.next = list.next + 1
      list.items[#list.items + 1] = { n = list.next, item = s.item, suffix = s.suffix,
        count = math.min(MAX_COUNT, s.count), from = "loot" }
    else
      say(FULL)
    end
  end
  redraw()
end

-- ---------- the roll ----------

-- The open roll, memory only (one at a time): { list, row, n, rr, hiddenBase, chat, over }. list is the item list it
-- was started from, so Assign and Close write there whatever raid is shown. A row marked rolling with no open roll
-- (after a /reload) says the roll was lost.
local RR = ns.RollRules
local R
local HOW_TEXT = { ms = "Main spec", os = "Off spec", de = "Disenchant", bank = "Guild bank", sr = "Soft reserve" }
local HOW_HI = { ms = 100, os = 99, de = 98 }
local LOST = "The open roll was lost in a reload."

-- The game's roll line format, read in the one pinned form (a translated client has its own).
local function rollFormat()
  return type(RANDOM_ROLL_RESULT) == "string" and RANDOM_ROLL_RESULT or RR.ENGLISH
end

local function demo() return M.Demo() == true end

-- The demo loot log's id for rec (DemoRaid.lua), or nil.
local function demoRecord(rec)
  return type(ns.DemoRaid) == "table" and ns.DemoRaid.Record(rec) or nil
end

-- The raid roster as ns.RaidRoster answers it; in demo DemoRaid's made-up raid (the player and the raiders) only.
local function rosterList()
  if demo() then return type(ns.DemoRaid) == "table" and ns.DemoRaid.Roster() or {} end
  local roster = type(ns.RaidRoster) == "function" and ns.RaidRoster() or nil
  return roster
end

local function groupKind() return Plain(type(ns.GroupKind) == "function" and ns.GroupKind() or nil) end

-- The one chat path: ns.SayLine on the channel for this group, from a click or the 5 s line's tick, never in demo.
-- A roll call goes as a raid warning while this player leads (RR.Channel); plain (the result line, #260) keeps to raid
-- or party chat. fill goes to SayLine (false: sent or dropped, never the chat box). Answers SayLine's.
local function sayLine(text, plain, fill)
  if demo() or type(ns.SayLine) ~= "function" or type(text) ~= "string" then return nil end
  local channel = RR.Channel(groupKind(), not plain and leads())
  if channel then return ns.SayLine(channel, text, fill) end
  return nil
end

-- The award line (#256) on the channel saved as session.awardChannel (RR.AwardChannel; Off says nothing). A channel
-- this player cannot use fills the chat box. Answers SayLine's first two values and the window's note (or nil).
local AWARD_WHY = { ["not in a guild"] = "You are not in a guild.", ["not an officer"] = "You are not an officer.",
  ["not leader"] = "You do not lead the raid.", ["not in a raid"] = "NO_RAID", ["not grouped"] = "NO_GROUP" }
local function awardLine(text)
  if demo() or type(ns.SayLine) ~= "function" then return nil end
  local db = ns.DB()
  local choice = type(db.session) == "table" and db.session.awardChannel or nil
  local channel = RR.AwardChannel(choice, groupKind())
  if not channel then return nil end
  local good, how, why = ns.SayLine(channel, text, true)
  local text = why and AWARD_WHY[why]
  text = text and (ns.Text[text] or text) or (why and esc(tostring(why)) .. ".")
  local note = why and ("Award line not sent. " .. text .. " It is in the chat box.")
  return good, how, note
end

-- After today's line from the same click: the roll's result line, unless that line filled the chat box (it holds one).
local function sayResult(line, how)
  if line and how ~= "filled" then sayLine(line, true) end
end

-- ---------- the sends ----------

local NOT_SENT = "Not sent to the raid: "
local stamped -- the last stamp taken this login ({ s, n }), nil before the first (which takes a new stamp session)

-- true only while this player leads, in a raid, with demo off: else nothing is tried, shown or written.
local function canTell()
  if not leads() or demo() then return false end
  local g = type(ns.GroupKind) == "function" and ns.GroupKind() or nil
  return Plain(g) == "raid"
end

-- Sends msg on raids_r -> nil when sent or not tried, else the refusal line. opening: msg is an O with no stamp yet;
-- the next stamp is taken (for the list of listSession, default the shown list's) and saved before the send. Never
-- tried again.
local function tell(msg, opening, listSession)
  if not canTell() then return nil end
  local SW = ns.SessionWire
  if type(SW) ~= "table" or type(SW.Pack) ~= "function" then return NOT_SENT .. "the wire is missing" end
  local t = now()
  -- no server time: a stamp of session 0 would make every later O read old
  if t <= 0 then return NOT_SENT .. "no server time" end
  if msg.t == "O" and type(msg.closes) == "number" and msg.closes - t > SW.AHEAD then
    return NOT_SENT .. "the roll closes more than " .. SW.AHEAD .. " s from now"
  end
  if opening then
    if listSession == nil then listSession = currentList().session end
    local db = ns.DB()
    if type(db.session) ~= "table" then db.session = {} end
    local st = SW.NextStamp(db.session.wire, t, listSession, not stamped)
    stamped = st
    db.session.wire = { s = st.s, n = st.n }
    msg.session, msg.n = st.s, st.n
  end
  if msg.t == "L" then
    local text, bad = nil, "bad"
    if type(SW.PackL) == "function" then text, bad = SW.PackL(msg) end
    if text == nil and bad == "long" then return NOT_SENT .. "the list is over " .. SW.LMAXTEXT .. " bytes" end
    if text == nil then return NOT_SENT .. "the message does not fit the wire" end
  elseif SW.Pack(msg) == nil then
    return NOT_SENT .. "the message does not fit the wire"
  end
  local send = ns.SendRaidsR
  if type(send) ~= "function" then return NOT_SENT .. "the raid wire is missing" end
  local sent, why = send(msg)
  if sent then return nil end
  return NOT_SENT .. esc(why or "refused")
end

local function orNil(v) if v == false then return nil end return v end
local function suffixOf(v) return type(v) == "number" and v or nil end

-- An O's kind and reservers for a roll among keys: S with the keys (at most SW.MAXRESERVERS, each a wire key), else R.
local function oKind(keys)
  local SW = ns.SessionWire
  local max = type(SW) == "table" and SW.MAXRESERVERS or 8
  if #keys < 1 or #keys > max or type(ns.Key) ~= "function" then return "R", {} end
  for _, k in ipairs(keys) do
    if type(k) ~= "string" or ns.Key(k) ~= k then return "R", {} end
  end
  return "S", keys
end

-- An O with no stamp yet (tell takes it): by this player, the suffix a number or nil.
local function oOf(item, suffix, count, ranges, closes, kind, reservers, council)
  return { t = "O", by = ns.MyKey(), item = item, suffix = suffixOf(suffix), count = count, ranges = ranges,
    closes = closes, kind = kind, reservers = reservers, council = council }
end

-- The W of an award: the list's session, the row's n, the place and the record (every false as nil).
local function wOf(session, n, place, rec, edited)
  return { t = "W", by = ns.MyKey(), session = session, n = n, at = rec.at, item = rec.item,
    suffix = suffixOf(rec.suffix), who = orNil(rec.who), how = rec.how, roll = orNil(rec.roll), why = orNil(rec.why),
    place = place, edited = edited }
end

-- One W for a new done row d of the list of session, only when its record answered an id: d.sent keeps the version
-- tried for a later Change. -> nil when sent or not tried, else the refusal line.
local function tellAward(d, session)
  if d.id == nil or not canTell() then return nil end
  d.sent = d.rec.at
  return tell(wOf(session, d.n, d.place, d.rec), false)
end

-- The record line and the send line in one notice.
local function joined(a, b)
  if a ~= "" and b then return a .. "; " .. b end
  return b or a
end

-- ---------- reserves ----------

-- The raid roster as { [key] = name }, or nil when RaidRoster answers no list (no group, combat with no earlier read).
local function raidMap()
  local roster = rosterList()
  if type(roster) ~= "table" then return nil end
  local map = {}
  for _, m in ipairs(roster) do
    if type(m) == "table" and type(m.key) == "string" and type(m.name) == "string" then map[m.key] = m.name end
  end
  return map
end

-- The table holding reserves, used and names for list: demo's memory table, else ns.Night of the shown raid when
-- list is the shown list, else nil.
local function resStore(list)
  if demo() then return type(ns.DemoRaid) == "table" and ns.DemoRaid.Res() or nil end
  local ev = shownEvent()
  if ev == nil or list ~= currentList() then return nil end
  local night = type(ns.Night) == "function" and ns.Night(ev.id) or nil
  return type(night) == "table" and night or nil
end

-- store's reserve list when this player saved it (by = ns.MyKey()), else nil: a list held from another player's L
-- settles nothing here and is never re-sent.
local function ownReserves(store)
  local res = type(store) == "table" and store.reserves or nil
  if type(res) ~= "table" or type(res.rows) ~= "table" or res.by == nil or res.by ~= ns.MyKey() then return nil end
  return res
end

-- A Roll row's reserve (no hand kind) -> nil (none applies), { unknown = true } (roster not known now), or { keys,
-- names } (the unused reservers in the raid, sorted, with their roster names). ctx = { store, map } read once by
-- the caller (draw), else read here.
local function reservedOf(list, r, size, flags, ctx)
  if methodOf(list) ~= "sr" then return nil end
  local kind, _, hand = kindOf(r, size, flags, "sr")
  if kind ~= "roll" or hand then return nil end
  ctx = ctx or { store = resStore(list), map = raidMap() }
  local store = ctx.store
  local res = ownReserves(store)
  local rows = res and res.rows
  if not rows or #rows == 0 then return nil end
  local map = ctx.map
  local keys, n = RR.Reservers(rows, r.item, r.suffix, map, store.used)
  if not map then return (n or 0) > 0 and { unknown = true } or nil end
  if #keys == 0 then return nil end
  local names = {}
  for i, k in ipairs(keys) do names[i] = map[k] end
  return { keys = keys, names = names }
end

-- Spends (an sr record) or clears (any other record holding a use) the reserve under rec.ref in list's store.
local function spend(list, rec, key)
  local store = resStore(list)
  if not store or rec.ref == nil then return end
  local held = type(store.used) == "table" and store.used[rec.ref] ~= nil
  if rec.how ~= "sr" and not held then return end
  store.used = RR.ReserveUse(store.used, rec.ref, rec, key)
end

local function hiddenNow()
  local counts = type(ns.ChatCounts) == "function" and ns.ChatCounts() or nil
  local row = type(counts) == "table" and counts.system or nil
  return type(row) == "table" and row.hidden or 0
end

-- The unread count: hidden system lines since Start roll, taken while the roll may still count them.
local function takeUnread(t)
  if R then RR.Unread(R.rr, hiddenNow() - R.hiddenBase, t) end
end

-- The roll's one "5 seconds left" line per round (#260), once 1 to RR.WARNTIME seconds are left: the one SayLine
-- call from a timer (Chat.lua). Its channel is read now, so it goes on raid chat once the lead is lost. Sent only
-- (d224): with send off, or a send the client refuses now, it is dropped and the chat box never opens.
local function warn(t)
  local left = R.rr.closesAt - t
  if R.warned == R.rr.round or left <= 0 or left > RR.WARNTIME then return end
  R.warned = R.rr.round
  sayLine(RR.WarnLine(R.chat), false, false)
end

-- A 1 s tick while a roll runs: it redraws, takes the unread count once at the closing moment and says the 5 s line
-- (after the next tick is set, so a failed say cannot stop the roll). It never assigns or records.
local ticking, tick, demoRolls
local function startTick()
  if ticking then return end
  ticking = true
  M.After(1, function() M.Safe(tick) end)
end
function tick()
  ticking = false
  if not R or R.rr.closed then return end
  local t = now()
  if not R.over and t >= R.rr.closesAt then
    takeUnread(R.rr.closesAt)
    R.over = true
  end
  redraw()
  if not R.over then
    startTick()
    warn(t)
  end
end

-- In demo only: the made-up raiders' rolls for the open roll (DemoRaid.Plan; only = the named keys or nil), each
-- added at its delay while the same roll and round are open, and the player's own popup (ns.DemoRollPopup) when the
-- roll is open to the player (no names, or the player's key among them).
function demoRolls(only, ranges)
  local D = ns.DemoRaid
  if not R or not R.demo or type(D) ~= "table" then return end
  local S, round = R, R.rr.round
  for _, p in ipairs(D.Plan(ranges, R.rr.rollTime, only) or {}) do
    M.After(p.delay, function()
      M.Safe(function()
        if R ~= S or R.rr.round ~= round then return end
        if RR.Add(R.rr, { name = p.name, key = p.key, roll = p.roll, lo = 1, hi = p.hi }, now()) then redraw() end
      end)
    end)
  end
  if (only == nil or only[ns.MyKey()]) and type(ns.DemoRollPopup) == "function" then ns.DemoRollPopup(R.o) end
end

-- The player's own demo roll (DemoRaid.MyRoll) into the open demo roll.
function ns.DemoRollIn(r)
  if not R or not R.demo or not demo() then return end
  if RR.Add(R.rr, r, now()) then redraw() end
end

-- A demo roll ends with the demo (on or off).
M.On("demo", function() if R and R.demo then R.row.rolling = nil R = nil end end)

-- only: { [key] = true } for a roll among named keys on 100 (RR.Open's opts.only), or nil for an open roll.
-- reserved: the reservers' keys (sorted) for a reserved roll on 100 and 99 (RR.Open's opts.reserved), or nil.
local function startRoll(list, n, only, reserved)
  if not leads() or (R and RR.IsOpen(R.rr, now())) then return end
  local dropped = ""
  if R then
    R.row.rolling = nil
    dropped = esc(itemName(R.row.item)) .. "'s roll was dropped."
    say(dropped)
    R = nil
  end
  local row
  for _, r in ipairs(list.items) do if r.n == n then row = r end end
  if not row then return end
  local t = now()
  if type(list.session) ~= "number" then list.session = t end
  local group = {}
  local roster = rosterList()
  for _, m in ipairs(type(roster) == "table" and roster or {}) do
    if type(m) == "table" and type(m.key) == "string" and type(m.name) == "string" then group[m.key] = m.name end
  end
  local db = ns.DB()
  local rollTime = type(db.session) == "table" and db.session.rollTime or nil
  local set, names
  if reserved then
    set, names = {}, {}
    for _, k in ipairs(reserved) do set[k] = true names[#names + 1] = group[k] or k end
  end
  local rr = RR.Open(t, { item = row.item, suffix = row.suffix, count = row.count, rollTime = rollTime,
    group = group, fill = {}, only = only, reserved = set })
  R = { list = list, row = row, n = row.n, rr = rr, hiddenBase = hiddenNow(), chat = "[" .. itemName(row.item) .. "]",
    demo = demo() }
  row.rolling = true
  local keys = {}
  if type(only) == "table" then
    for k, v in pairs(only) do if v == true then keys[#keys + 1] = k end end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  end
  if reserved then keys = reserved end
  local kind, reservers = oKind(keys)
  local ranges = reserved and { 100, 99 } or only and { 100 } or { 100, 99, 98 }
  R.o = oOf(row.item, row.suffix, rr.count, ranges, rr.closesAt, kind, reservers, {})
  local line = tell(R.o, true, list.session)
  if line then say(joined(dropped, line)) end
  sayLine(reserved and RR.ReserveLine(R.chat, names, rr.rollTime) or RR.OpenLine(R.chat, rr.rollTime))
  demoRolls(set or only, ranges)
  startTick()
  redraw()
end

-- A roll line from the system chat goes into the open roll (counted or not, with its why); never into a demo roll.
local function onSystem(text)
  if not R or R.demo then return end
  local p = RR.ParseRoll(text, rollFormat())
  if not p then return end
  local key = ns.Key(p.name) or string.lower(p.name)
  -- a line not stored ("full", "repeat", "roll") is not listed: RR.Add counts the dropped ones in st.dropped, and the
  -- 1 s tick redraws that count
  local e = RR.Add(R.rr, { name = p.name, key = key, roll = p.roll, lo = p.lo, hi = p.hi }, now())
  if e then redraw() end
end
if type(ns.OnChat) == "function" then ns.OnChat("system", onSystem) end

local function more()
  if not R or R.rr.closed or not leads() then return end
  RR.More(R.rr, now())
  R.over = false
  -- the open roll's stamp again with the later closes (a new stamp when its opening never took one)
  if R.o then
    local o = {}
    for k, v in pairs(R.o) do o[k] = v end
    o.closes = R.rr.closesAt
    R.o = o
    -- a newer stamp went out since (another opening): the roll takes the next stamp, or readers drop it as old
    local latest = stamped and stamped.s == o.session and stamped.n == o.n
    if not latest then o.session, o.n = nil, nil end
    local line = tell(o, not latest, R.list.session)
    if line then say(line) end
  end
  startTick()
  redraw()
end

local function closeRoll()
  if not R or R.rr.closed or not leads() then return end
  local t = now()
  takeUnread(t)
  RR.Close(R.rr, t)
  redraw()
end

local function rollAgain()
  if not R or not leads() then return end
  local res = RR.Result(R.rr)
  if res.kind ~= "tie" then return end
  local db = ns.DB()
  local rollTime = type(db.session) == "table" and db.session.rollTime or nil
  local t = now()
  local result = RR.ResultLine(R.chat, R.rr) -- before Again: the tie's own round
  local good, why = RR.Again(R.rr, t, rollTime)
  if not good then say(esc(why)) redraw() return end
  -- the roll-off counts its own unread lines from 0
  R.hiddenBase = hiddenNow()
  RR.Unread(R.rr, 0, t)
  local names = {}
  local keys = {}
  for _, e in ipairs(res.tied) do names[#names + 1] = e.name keys[#keys + 1] = e.key end
  local kind, reservers = oKind(keys)
  R.o = oOf(R.rr.item, R.rr.suffix, res.left, { res.hi }, R.rr.closesAt, kind, reservers, {})
  local line = tell(R.o, true, R.list.session)
  if line then say(line) end
  R.over = false
  sayResult(result, select(2, sayLine(RR.AgainLine(R.chat, names))))
  local tied = {}
  for _, k in ipairs(keys) do tied[k] = true end
  demoRolls(tied, { res.hi })
  startTick()
  redraw()
end

-- Records each pick in the loot log, adds the done rows to the roll's own list, says one line. The row stays with the
-- copies nobody won (its places go on from the ones given). A Record that throws counts as not recorded, so the click
-- always finishes and no place is given twice.
local function award(picks)
  local S = R
  if not S or #picks == 0 then return end
  local rr, list, row = S.rr, S.list, S.row
  local case = methodOf(list) == "council" and row.case or nil -- a saved case counts under Loot council only
  local at = now()
  local base = whole(row.placed, 0, MAX_COUNT) and row.placed or 0
  local recs, refused, seen, sendLine = {}, {}, {}, nil
  local hand, handSeen = {}, {}
  local function refuse(why)
    if not seen[why] then seen[why] = true refused[#refused + 1] = why end
  end
  for i, pick in ipairs(picks) do
    local place = base + i
    local rec = RR.Record(rr, pick, at, list.session, S.n, place)
    -- a council item rolled for (the row's case) records the council's reason with the roll's
    if rec and case ~= nil then rec.why = RR.CouncilWhy(case, rec.why) end
    local id, why
    if rec and not demo() then
      local loot = ns.Loot
      if type(loot) == "table" and type(loot.Record) == "function" then
        if not M.Safe(function() id, why = loot.Record(rec) end) then id, why = nil, "the loot log failed" end
        if id == nil then refuse(tostring(why or "refused")) end
      else
        refuse("the loot log is missing")
      end
    elseif rec then
      id = demoRecord(rec)
    end
    if rec then
      local d = { n = S.n, place = place, rec = rec, id = id, recorded = demo() or id ~= nil, case = case }
      list.done[#list.done + 1] = d
      recs[#recs + 1] = rec
      if rec.how == "sr" and d.recorded then
        local key = type(pick.entry) == "table" and pick.entry.key or nil
        if key == nil and type(rec.who) == "string" then key = ns.Key(rec.who) end
        spend(list, rec, key)
      end
      sendLine = tellAward(d, list.session) or sendLine
      if rec.how ~= "bank" and d.recorded then
        local h = safeHandOver(row, rec.who)
        if h and not handSeen[h] then handSeen[h] = true hand[#hand + 1] = h end
      end
    end
  end
  local left = row.count - #picks -- the row's count now (a copy added while rolling stays on it)
  if left > 0 then
    row.count, row.placed, row.rolling = left, base + #picks, nil
  else
    removeRow(list, S.n)
  end
  R = nil
  local _, how, note = awardLine(RR.WinLine(S.chat, recs))
  say(joined(joined(joined(#refused > 0 and ("Not recorded: " .. esc(table.concat(refused, "; "))) or "", sendLine),
    #hand > 0 and table.concat(hand, "; ") or nil), note))
  sayResult(RR.ResultLine(S.chat, rr), how)
  redraw()
end

-- Asks "Give <item> to <to>?" (to already escaped), then awards the picks, but only while the roll is the one asked
-- about: the same open roll, round and closing time, not running, and the player still leads.
local CHANGED = "That roll changed. Nothing was assigned."
local function confirmAward(picks, to)
  local S, round, closesAt = R, R.rr.round, R.rr.closesAt
  K.Confirm("GSRaidsLootAssign", "Give " .. esc(R.chat) .. " to " .. to .. "?", "Assign", function()
    M.Safe(function()
      if R ~= S or R.rr.round ~= round or R.rr.closesAt ~= closesAt or RR.IsOpen(R.rr, now()) or not leads() then
        say(CHANGED)
        redraw()
        return
      end
      award(picks)
    end)
  end)
end

local function assign()
  if not R or RR.IsOpen(R.rr, now()) or not leads() then return end
  local res = RR.Result(R.rr)
  if res.kind ~= "win" and res.kind ~= "de" then return end
  local picks, names = {}, {}
  for _, e in ipairs(res.winners) do
    picks[#picks + 1] = { entry = e }
    names[#names + 1] = esc(e.name)
  end
  if #picks == 0 then return end
  confirmAward(picks, table.concat(names, ", "))
end

local function toBank()
  if not R or RR.IsOpen(R.rr, now()) or not leads() then return end
  local picks = {}
  for i = 1, R.rr.count do picks[i] = { how = "bank" } end
  confirmAward(picks, "the guild bank")
end

-- ---------- the bar ----------

-- The page, then the Loot tab's window for ev when that tab shows it to this player, else the loot card. The last call
-- does the visible draw.
local function openRun(ev)
  M.OpenPage()
  if ev ~= nil and type(ns.WantLootTab) == "function" and ns.WantLootTab(ev) == true
    and type(ns.ShowLoot) == "function" and ns.ShowLoot(ev) == true and type(ns.ShowTab) == "function"
    and type(ns.LootPart) == "function" and type(ns.DrawLootRun) == "function" then
    ns.ShowTab("loot")
    ns.LootPart("run")
    if ns.PageState and ns.PageState.card ~= nil then ns.ShowCard(nil) end
  else
    ns.ShowCard("loot")
  end
end

local bars = setmetatable({}, { __mode = "k" })

-- One "Loot to roll" button per bar, made once and reused -> the height used; (bar, nil) hides it -> 0.
function ns.DrawLootBar(bar, ev)
  if type(bar) ~= "table" then return 0 end
  local B = bars[bar]
  if ev == nil then
    if B then
      B.button:Hide()
      B.why:Hide()
      B.rolling:Hide()
    end
    return 0
  end
  if not B then
    B = { button = K.Button(bar, LOOT_BUTTON, 120), why = ns.Label(bar, role("disable")) }
    B.button:SetPoint("TOPLEFT", 0, 0)
    B.button:SetScript("OnClick", function() M.Safe(openRun, B.ev) end)
    B.why:SetPoint("LEFT", B.button, "RIGHT", 8, 0)
    B.why:SetText(LEAD_WHY)
    B.rolling = ns.Label(bar, role("highlightSmall"))
    B.rolling:SetPoint("TOPLEFT", B.button, "BOTTOMLEFT", 2, -4)
    bars[bar] = B
  end
  B.ev = ev
  local lead = leads()
  B.button:SetEnabled(lead)
  B.button:Show()
  B.why:SetShown(not lead)
  B.rolling:SetText(R and ("Rolling: " .. esc(itemName(R.rr.item))) or "")
  B.rolling:SetShown(R ~= nil)
  return R and ROW_H + 18 or ROW_H
end

-- ---------- the card ----------

-- A how button: its text is the form's how; a click opens a Kit.Menu of the hows (bank only in the Change form).
local function howButton(parent, form, withBank)
  local b = K.Button(parent, HOW_TEXT.ms, 100)
  b:SetScript("OnClick", function(self)
    M.Safe(function()
      K.Menu(self, function(_, root)
        for _, how in ipairs(withBank and { "ms", "os", "de", "bank" } or { "ms", "os", "de" }) do
          root:CreateButton(HOW_TEXT[how], function()
            M.Safe(function()
              form.how = how
              self:SetText(HOW_TEXT[how])
            end)
          end)
        end
      end)
    end)
  end)
  return b
end

-- Opens the council form for row n of list; gives row n of list to its one reserver (both defined below).
local openCouncil, assignReserve

-- A row's main button: read the row's kind and reserve at the click (the button is bound once and rows are reused).
local function rowButtonClick(self)
  local list = currentList()
  local r = rowAt(list, self.n)
  if not r then return end
  local size, flags = policyNow()
  local res = reservedOf(list, r, size, flags)
  if res and res.unknown then return end
  if res and #res.keys == 1 then
    assignReserve(list, r.n, res.keys[1], res.names[1])
  elseif res then
    startRoll(list, r.n, nil, res.keys)
  elseif kindNow(r) == "council" then
    openCouncil(list, r.n)
  else
    startRoll(list, r.n)
  end
end

-- The two cases where a council item goes to a roll after all (RR.CouncilWhy).
local FLAG, UNFLAG = "Flag for the council", "Remove the council flag"

-- Writes (or clears) the council flag for item id in ev's night, unless the first pull is done.
local function setFlag(ev, id, on)
  local done, why = firstPullDone(ev)
  if done then say(why) return end
  local night = ns.Night(ev.id)
  if type(night) ~= "table" then return end
  local f = flagsOf(ev)
  f[id] = on or nil
  night.flagged = f
end

local function itemRowMenu(row)
  local list, n = currentList(), row.n
  local function rolling() return R and R.list == list and R.n == n end
  K.Menu(row, function(_, root)
    local function entry(text, fn)
      root:CreateButton(text, function()
        M.Safe(function()
          local r = rowAt(list, n)
          if not leads() then
            say(LEAD_WHY)
          elseif rolling() then say("That item is being rolled for.") elseif r then fn(r) end
          redraw()
        end)
      end)
    end
    entry("Remove", function() removeRow(list, n) end)
    local r = rowAt(list, n)
    if not r or rolling() then return end
    local size, flags, ev = policyNow()
    local method = methodOf(list)
    if method ~= "council" then
      -- no council entries outside Loot council; Roll for everyone needs a reserved row (Soft reserve only)
      if reservedOf(list, r, size, flags) then entry("Roll for everyone", function(x) x.kind, x.case = "roll", nil end) end
      return
    end
    if kindOf(r, size, flags, method) == "council" then
      for _, c in ipairs(CASES) do entry(c[2], function(x) x.kind, x.case = "roll", c[1] end) end
    else
      entry("Make it Council", function(x) x.kind, x.case = "council", nil end)
    end
    -- the flag: the raid leader's, for a raid shown (never demo or the loose list) where the policy has a council
    if ev == nil or not leads() or size == 10 or size == "party" then return end
    local on = flags[r.item] == true
    local text = on and UNFLAG or FLAG
    local done, why = firstPullDone(ev)
    if done then
      root:CreateButton(text .. " (closed: " .. why .. ")", function()
        M.Safe(function() say(why) redraw() end)
      end)
    else
      entry(text, function(x) setFlag(ev, x.item, not on) end)
    end
  end)
end

-- The index of e in the open roll's entries.
local function indexOf(e)
  for i, x in ipairs(R.rr.entries) do if x == e then return i end end
end

local function lineMenu(line)
  local e = line.entry
  if not R or not e then return end
  K.Menu(line, function(_, root)
    local function item(text, fn)
      root:CreateButton(text, function()
        M.Safe(function()
          if not R or not indexOf(e) or not leads() then return end
          local good, why = fn()
          say(good and "" or esc(why))
          redraw()
        end)
      end)
    end
    item("Count this roll", function() return RR.Pick(R.rr, indexOf(e)) end)
    item("Set to off spec", function() return RR.Down(R.rr, indexOf(e)) end)
    local on = R.rr.fill[e.key] and true or false
    item(on and "Fill-in off" or "Fill-in on", function() return RR.SetFill(R.rr, e.key, not on) end)
  end)
end

-- A row Button (right-click: menu) with a label; extra is the right-hand button's text, or nil.
local function makeRow(parent, onMenu, extra, onExtra)
  local row = CreateFrame("Button", nil, parent)
  row:SetHeight(ROW_H)
  row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  row:SetScript("OnClick", function(self, mouse)
    M.Safe(function() if mouse == "RightButton" then onMenu(self) end end)
  end)
  row.label = ns.Label(row, role("highlight"))
  row.label:SetPoint("LEFT", 4, 0)
  if extra then
    row.extra = K.Button(row, extra, 80)
    row.extra:SetPoint("RIGHT", -2, 0)
    row.extra:SetScript("OnClick", function() M.Safe(onExtra, row) end)
    row.label:SetPoint("RIGHT", row.extra, "LEFT", -6, 0)
  else
    row.label:SetPoint("RIGHT", -4, 0)
  end
  return row
end

-- The Type a roll form (name, number, how, Add) and the hand form (name, how, Save) for Assign by hand and Change.
local typing = { how = "ms" }
local form = { how = "ms" } -- mode "hand" | "change"; done = the done row being changed

local function rosterName(text)
  local key = ns.Key(text) or string.lower(text)
  local roster = rosterList()
  for _, m in ipairs(type(roster) == "table" and roster or {}) do
    if type(m) == "table" and m.key == key and type(m.name) == "string" then return m.name, key end
  end
  return text, key
end

-- A player name typed by hand: 1-60 bytes with no |, ~, comma or control byte (it goes into the loot log and the
-- wire's who field) -> true | nil, why.
local NAME_MAX = 60
local BAD_NAME = "A name is 1 to " .. NAME_MAX .. " letters, with no |, ~, comma or control character."
local function goodName(s)
  if s == "" or #s > NAME_MAX or s:find("[|~,%c]") then return nil, BAD_NAME end
  return true
end

local function boxText(box)
  local s = box and box:GetText()
  s = Plain(s)
  return type(s) == "string" and s:match("^%s*(.-)%s*$") or ""
end

local function addTyped()
  if not R or not leads() then return end
  local name = boxText(V.tName)
  local n = tonumber(boxText(V.tNum))
  local okName, bad = goodName(name)
  if not okName then say(bad) redraw() return end
  local who, key = rosterName(name)
  local e, why = RR.Typed(R.rr, now(), { name = who, key = key, roll = n, hi = HOW_HI[typing.how] })
  if not e then say("Not added: " .. esc(why)) redraw() return end
  typing.open = false
  V.tName:SetText("")
  V.tNum:SetText("")
  say("")
  redraw()
end

-- The council form (Council on a row, Change on a council award): one at a time with the hand form.
-- council = { mode "assign" | "change", list, n (assign), done (change) }
local council = {}
-- The Reserve list form's state (described at its section below); here so the forms close each other.
local resForm = { lines = {}, note = "" }
local NEED_WHY = "A council item needs a one-line reason."
local BAD_TEXT = "The reason and others considered may not hold ~ or a control character."

local function showCouncil(mode, who, why, others)
  council.mode, council.from = mode, currentList()
  form.mode, form.done = nil, nil
  resForm.open = false -- one form at a time
  V.cWho:SetText(who or "")
  V.cWhy:SetText(why or "")
  V.cOthers:SetText(others or "")
  V.cSave:SetText(mode == "change" and "Save" or "Assign")
  say("")
  redraw()
end

local viewOpened, buildView, drawView -- the council view (its own section below)

function openCouncil(list, n)
  if not leads() or not V or not V.cWho then return end
  council.list, council.n, council.done = list, n, nil
  showCouncil("assign")
  viewOpened(list, n)
end

local function str(v) return type(v) == "string" and v or "" end

local function openForm(mode, done)
  if done and done.rec.how == "council" then
    if not V.cWho then return end
    council.list, council.n, council.done = nil, nil, done
    showCouncil("change", str(done.rec.who), str(done.rec.why), str(done.rec.others))
    return
  end
  council.mode = nil
  resForm.open = false -- one form at a time
  form.mode, form.done = mode, done
  form.how = done and done.rec.how or "ms"
  V.fHow:SetText(HOW_TEXT[form.how] or HOW_TEXT.ms)
  V.fName:SetText(done and type(done.rec.who) == "string" and done.rec.who or "")
  redraw()
end

-- Asks once, then sends fix for the done row d to the loot log and patches d.rec (false clears a field).
local function sendChange(d, fix)
  K.Confirm("GSRaidsLootChange", "Change this award to " .. esc(RR.DoneText(fix)) .. "?", "Save", function()
    M.Safe(function()
      if not leads() then return end
      local good, why = true, nil
      if not demo() then
        local loot = ns.Loot
        if type(loot) == "table" and type(loot.Change) == "function" then
          good, why = loot.Change(d.id, fix)
        else
          good, why = nil, "the loot log is missing"
        end
      elseif type(ns.DemoRaid) == "table" then
        ns.DemoRaid.Change(d.id, fix)
      end
      if good then
        for k, v in pairs(fix) do d.rec[k] = (v ~= false) and v or nil end
        d.note = nil
        -- the reserve use follows the award (a Change to another how clears it)
        local list = currentList()
        for _, x in ipairs(list.done) do
          if x == d then spend(list, d.rec, type(d.rec.who) == "string" and ns.Key(d.rec.who) or nil) end
        end
        -- one W on the award's subject (the list's session from the record's ref), edited above the last version
        local session = tonumber(string.match(tostring(d.rec.ref), "^(%d+)%."))
        if d.id ~= nil and canTell() and session and type(d.rec.at) == "number" then
          local last = type(d.sent) == "number" and d.sent or d.rec.at
          d.sent = math.max(now(), last + 1)
          local line = tell(wOf(session, d.n, d.place, d.rec, d.sent), false)
          if line then say(line) end
        end
      else
        d.note = "Not changed: " .. tostring(why or "refused")
      end
      form.mode, form.done, council.mode = nil, nil, nil
      redraw()
    end)
  end)
end

-- Save: Assign by hand records a pick; Change sends the correction for the done row.
local function saveForm()
  if not leads() then return end
  local name = boxText(V.fName)
  local how = form.how
  if how ~= "bank" then
    local okName, bad = goodName(name)
    if not okName then say(bad) redraw() return end
  end
  local who = how ~= "bank" and (rosterName(name)) or nil
  if form.mode == "hand" then
    if not R then return end
    local picks = {}
    for i = 1, R.rr.count do
      picks[i] = how == "bank" and { how = "bank" } or { who = who, how = how, byHand = true }
    end
    form.mode = nil
    confirmAward(picks, who and esc(who) or "the guild bank")
    redraw()
    return
  end
  local d = form.done
  if not d then return end
  local fix = RR.Correction(how == "bank" and { how = "bank" } or { who = who, how = how })
  if d.case ~= nil then fix.why = RR.CouncilWhy(d.case, "by hand") end
  sendChange(d, fix)
end

-- The council form's boxes -> { who, why, others } | nil, why. Box caps are letters, so the bytes are checked here.
local function readCouncil()
  local name, why, others = boxText(V.cWho), boxText(V.cWhy), boxText(V.cOthers)
  local okName, bad = goodName(name)
  if not okName then return nil, bad end
  if why == "" then return nil, NEED_WHY end
  if #why > RR.WHYMAX then return nil, "A reason is at most " .. RR.WHYMAX .. " bytes (an accented letter counts as 2)." end
  if why:find("[~%c]") or others:find("[~%c]") then return nil, BAD_TEXT end
  if #others > RR.OTHERSMAX then
    return nil, "Others considered is at most " .. RR.OTHERSMAX .. " bytes (an accented letter counts as 2)."
  end
  return { who = (rosterName(name)), why = why, others = others ~= "" and others or nil }
end

local CHANGED_ROW = "That item changed. Nothing was assigned."

-- Gives one copy of row n to the council's pick: one confirm, re-checked in the OK, one loot log record, no chat line.
local function councilAssign()
  local list, n = council.list, council.n
  local row = list and rowAt(list, n)
  if not row then council.mode = nil redraw() return end
  local pick, bad = readCouncil()
  if not pick then say(bad) redraw() return end
  local function stale(r)
    return not leads() or not r or r.rolling or (R and R.list == list and R.n == n) or kindNow(r) ~= "council"
  end
  if stale(row) then say(leads() and CHANGED_ROW or LEAD_WHY) redraw() return end
  K.Confirm("GSRaidsLootCouncil", "Give " .. esc(itemName(row.item)) .. " to " .. esc(pick.who) .. " (council)?",
    "Assign", function()
    M.Safe(function()
      local r = rowAt(list, n)
      if stale(r) then say(CHANGED_ROW) redraw() return end
      local t = now()
      if type(list.session) ~= "number" then list.session = t end
      local place = (whole(r.placed, 0, MAX_COUNT) and r.placed or 0) + 1
      local rec, why = RR.CouncilRecord(r, pick, t, list.session, place)
      if not rec then say("Not recorded: " .. esc(why)) redraw() return end
      local id
      if not demo() then
        local loot = ns.Loot
        if type(loot) == "table" and type(loot.Record) == "function" then
          if not M.Safe(function() id, why = loot.Record(rec) end) then id, why = nil, "the loot log failed" end
        else
          why = "the loot log is missing"
        end
      else
        id = demoRecord(rec)
      end
      local d = { n = n, place = place, rec = rec, id = id, recorded = demo() or id ~= nil }
      list.done[#list.done + 1] = d
      local sendLine = tellAward(d, list.session)
      local handLine = d.recorded and safeHandOver(r, rec.who) or nil
      if r.count > 1 then r.count, r.placed = r.count - 1, place else removeRow(list, n) end
      council.mode = nil
      say(joined(joined((demo() or id ~= nil) and "" or ("Not recorded: " .. esc(tostring(why or "refused"))), sendLine),
        handLine))
      redraw()
    end)
  end)
end

-- Gives one copy of row n to its one reserver (key, roster name): one confirm, re-checked in the OK, one loot log
-- record with how sr and no roll, one W, the reserve spent.
function assignReserve(list, n, key, name)
  local row = rowAt(list, n)
  local function stale(r)
    if not leads() or not r or r.rolling or (R and R.list == list and R.n == n) then return true end
    local size, flags = policyNow()
    local res = reservedOf(list, r, size, flags)
    return not res or res.unknown or #res.keys ~= 1 or res.keys[1] ~= key
  end
  if stale(row) then say(leads() and CHANGED_ROW or LEAD_WHY) redraw() return end
  K.Confirm("GSRaidsLootAssign", "Give " .. esc("[" .. itemName(row.item) .. "]") .. " to " .. esc(name) .. "?",
    "Assign", function()
    M.Safe(function()
      local r = rowAt(list, n)
      if stale(r) then say(CHANGED_ROW) redraw() return end
      local t = now()
      if type(list.session) ~= "number" then list.session = t end
      local place = (whole(r.placed, 0, MAX_COUNT) and r.placed or 0) + 1
      local rec, why = RR.ReserveRecord(r, name, t, list.session, place)
      if not rec then say("Not recorded: " .. esc(why)) redraw() return end
      local id
      if not demo() then
        local loot = ns.Loot
        if type(loot) == "table" and type(loot.Record) == "function" then
          if not M.Safe(function() id, why = loot.Record(rec) end) then id, why = nil, "the loot log failed" end
        else
          why = "the loot log is missing"
        end
      else
        id = demoRecord(rec)
      end
      local d = { n = n, place = place, rec = rec, id = id, recorded = demo() or id ~= nil }
      list.done[#list.done + 1] = d
      if d.recorded then spend(list, rec, key) end
      local sendLine = tellAward(d, list.session)
      local handLine = d.recorded and safeHandOver(r, rec.who) or nil
      if r.count > 1 then r.count, r.placed = r.count - 1, place else removeRow(list, n) end
      say(joined(joined(d.recorded and "" or ("Not recorded: " .. esc(tostring(why or "refused"))), sendLine), handLine))
      redraw()
    end)
  end)
end

-- Change on a council award: who, reason and others, sent after one confirm.
local function councilChange()
  local d = council.done
  if not d or not leads() then return end
  local pick, bad = readCouncil()
  if not pick then say(bad) redraw() return end
  sendChange(d, { who = pick.who, how = "council", why = pick.why, others = pick.others or false })
end

local function councilSave()
  if council.from ~= currentList() then council.mode = nil redraw() return end
  if council.mode == "change" then councilChange() else councilAssign() end
end

-- The Reserve list form: { open, from (the list it was opened on), parsed (the last Save's ReserveParse), pulled,
-- lines = { { text, pick } } (escaped; pick = the pasted key of a "not in the raid" line), note }.
local RES_LINES = 6 -- result rows seen at once; the rest scroll
local RES_LETTERS = 20000 -- the paste box's cap
-- the bad lines and not-kept rows shown before one "and <k> more" line (so a mis-paste makes few row frames);
-- not-counted rows are never cut
local BAD_SHOWN, NOT_KEPT_SHOWN = 40, 20
local NO_ROSTER = "The raid roster is not known now. Nothing was saved."
local AFTER_PULL = "Changed after the first pull: the list still counts."

-- Sends the saved list of store as one L -> nil when sent or not tried, else the refusal line.
local function tellReserves(store, ev)
  if not canTell() or ev == nil then return nil end
  -- a raid made in the game is unknown to the raiders' addons, which would drop the list
  if ev.inGame == true then return "Made in the game: raiders' addons cannot show this for it yet." end
  local res = store.reserves
  local rows = {}
  for _, r in ipairs(res.rows) do
    if type(r) == "table" then rows[#rows + 1] = { key = r.key, item = r.item, suffix = r.suffix } end
  end
  return tell({ t = "L", by = ns.MyKey(), event = tostring(ev.id), at = res.at, rows = rows }, false)
end

local function nextAt(store)
  local old = type(store.reserves) == "table" and store.reserves.at or nil
  return math.max(now(), (type(old) == "number" and old or 0) + 1)
end

-- Checks resForm.parsed against map and writes store.reserves (the counted rows, a new at) and the result lines.
local function commitReserves(store, map, ev)
  local res = resForm.parsed
  -- the form opens under Soft reserve only, where no item is a council item (219-2)
  local check = RR.ReserveCheck(res.rows, { size = raidSize(ev), council = {}, raid = map,
    names = type(store.names) == "table" and store.names or {} })
  local rows = {}
  for i, r in ipairs(check.counted) do rows[i] = { key = r.key, item = r.item, suffix = r.suffix } end
  store.reserves = { by = ns.MyKey(), at = nextAt(store), rows = rows }
  local out = {}
  local function add(text, pick) out[#out + 1] = { text = text, pick = pick } end
  local function notCounted(away)
    for _, r in ipairs(check.notCounted) do
      if (r.why == "not in the raid") == away then
        add(esc(r.name) .. " - " .. esc(itemName(r.item)) .. ": " .. esc(r.why), away and ns.Key(r.name) or nil)
      end
    end
  end
  -- the lines in order: the head, the after-pull line, the not-in-the-raid rows (each with Pick, never cut), the bad
  -- lines (the first BAD_SHOWN, then one fold line), the other not-counted rows (never cut) and the not-kept rows (the
  -- first NOT_KEPT_SHOWN, then one fold line)
  add(#res.rows .. (#res.rows == 1 and " reserve" or " reserves") .. " read, " .. #check.notCounted .. " not counted")
  if resForm.pulled then add(AFTER_PULL) end
  notCounted(true)
  local kept = ": not kept (over " .. RR.RESERVEMAX .. " reserves)"
  for i, b in ipairs(res.bad) do
    if i <= BAD_SHOWN then add("Line " .. b.line .. " not read: " .. esc(b.why)) end
  end
  local bad = #res.bad - BAD_SHOWN
  if bad > 0 then add("and " .. bad .. (bad == 1 and " more line" or " more lines") .. " not read") end
  notCounted(false)
  for i, r in ipairs(res.notKept) do
    if i <= NOT_KEPT_SHOWN then add(esc(r.name) .. " - " .. esc(itemName(r.item)) .. kept) end
  end
  local over = #res.notKept - NOT_KEPT_SHOWN
  if over > 0 then
    add("and " .. over .. (over == 1 and " more reserve" or " more reserves") .. " not kept (over " .. RR.RESERVEMAX
      .. " reserves)")
  end
  resForm.lines = out
end

ns.TellReserves = tellReserves -- the test seam

local function resSave()
  if not leads() or not V.rBox then return end
  resForm.lines, resForm.note = {}, ""
  local ev = shownEvent()
  local store = resStore(currentList())
  if not store then resForm.note = "Choose a raid first." redraw() return end
  local map = raidMap()
  if not map then resForm.note = NO_ROSTER redraw() return end
  local res = RR.ReserveParse(boxText(V.rBox), parseInput, function(name) return ns.Key(name) end)
  if res.why then resForm.note = esc(res.why) .. " Nothing was saved." redraw() return end
  local done, why = false, nil
  if ev ~= nil then done, why = firstPullDone(ev) end
  resForm.parsed, resForm.pulled = res, done == true and why == PULLED
  commitReserves(store, map, ev)
  resForm.note = tellReserves(store, ev) or ""
  redraw()
end

local function resSend()
  if not leads() then return end
  local store = resStore(currentList())
  local res = ownReserves(store)
  if not res then resForm.note = "No reserve list saved yet: paste one and press Save." redraw() return end
  res.at = nextAt(store)
  resForm.note = tellReserves(store, shownEvent()) or ""
  redraw()
end

-- Pick: maps the pasted key to a roster member, re-checks and re-saves the list; it sends nothing.
local function resPick(pasted, member)
  if not leads() or not resForm.parsed or type(pasted) ~= "string" then return end
  local store, map = resStore(currentList()), raidMap()
  if not store or not map then resForm.note = NO_ROSTER redraw() return end
  local names = {}
  for k, v in pairs(type(store.names) == "table" and store.names or {}) do names[k] = v end
  names[pasted] = member
  store.names = names
  commitReserves(store, map, shownEvent())
  resForm.note = "The list changed. Send to the raid to share it."
  redraw()
end

local function pickMenu(row)
  local pasted, map = row.pick, raidMap()
  if not pasted or not map then return end
  local keys = {}
  for k in pairs(map) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return map[a] < map[b] end)
  K.Menu(row.extra, function(_, root)
    for _, k in ipairs(keys) do
      root:CreateButton(esc(map[k]), function() M.Safe(resPick, pasted, k) end)
    end
  end)
end

-- Opens the form; a held list another player sent is named, since it settles nothing here.
local function openReserves()
  if not leads() then return end
  if methodOf(currentList()) ~= "sr" then say("Reserves apply only when the loot is Soft reserve.") redraw() return end
  resForm.open, resForm.from, resForm.lines, resForm.note = true, currentList(), {}, ""
  council.mode, form.mode, form.done = nil, nil, nil -- one form at a time
  if V.rBox then V.rBox:SetText("") end
  local store = resStore(currentList())
  local res = type(store) == "table" and store.reserves or nil
  if type(res) == "table" and type(res.rows) == "table" and not ownReserves(store) then
    local map = raidMap()
    local who = type(res.by) == "string" and (map and map[res.by] or res.by) or "another player"
    resForm.note = "A reserve list from " .. esc(who) .. " is held (" .. #res.rows
      .. (#res.rows == 1 and " reserve" or " reserves") .. "). Save your own list to settle reserved items."
  end
  redraw()
end

-- ---------- the loot method (Roll, Soft reserve, Loot council) ----------

-- { method, menu entry, button text }: the button's text is short so it fits its 100 px.
local METHOD_MENU = { { "roll", "Roll", "Loot: Roll" }, { "sr", "Soft reserve", "Loot: SR" },
  { "council", "Loot council", "Loot: Council" } }
local function methodText(m)
  for _, e in ipairs(METHOD_MENU) do if e[1] == m then return e[3] end end
end

-- A pick: saved on the shown list (the raid's night, the loose list or demo's, both in memory; nil for Roll); the
-- forms the new method no longer has close. An open roll goes on; nothing is sent.
local function setMethod(m)
  if not leads() then say(LEAD_WHY) redraw() return end
  local list = currentList()
  list.method = m ~= "roll" and m or nil
  if m ~= "sr" then resForm.open = false end
  if m ~= "council" then council.mode = nil end
  redraw()
end

local function methodMenu(owner)
  K.Menu(owner, function(_, root)
    for _, e in ipairs(METHOD_MENU) do
      root:CreateButton(e[2], function() M.Safe(setMethod, e[1]) end)
    end
  end)
end


local HINT = "Add an item: shift-click it, or paste its link, then Enter"
local FOOT = "Rolls and awards go to every raider with the addon. Each award also lands in the loot log of this raid."

-- The content, built once on host (V.root); ns.LootRoom moves it to whichever host draws it.
local function buildContent(host)
  local body = CreateFrame("Frame", nil, host)
  -- kinds: the kind label of each to-roll row; cols: the extra labels of each roll row and done row (weak keys)
  V = { root = body, rows = {}, lines = {}, doneRows = {}, kinds = {}, cols = setmetatable({}, { __mode = "k" }) }
  V.lead = ns.Label(body, role("disable"))
  V.lead:SetText(LEAD_WHY)
  V.teams = ns.Label(body, role("small")) -- #220: "Items tonight: Team A 4, Team B 3", set by teamLine
  V.teams:SetWordWrap(false) -- one line, cut on a narrow card
  -- the roll block: an outlined inset
  V.roll = K.Inset(body) or CreateFrame("Frame", nil, body)
  V.roll:SetHeight(1)
  V.rHead = ns.Label(V.roll, role("normal"))
  V.rHead:SetText("Rolling")
  V.rItem = ns.Label(V.roll, role("highlight"))
  V.rTime = ns.Label(V.roll, role("highlight"), "RIGHT")
  V.rWish = ns.Label(V.roll, role("highlightSmall"))
  V.rUnread = ns.Label(V.roll, role("disable"))
  V.rOutcome = ns.Label(V.roll, role("normal"))
  V.rDropped = ns.Label(V.roll, role("disable"))
  local function btn(parent, text, w, fn)
    local b = K.Button(parent, text, w)
    b:SetScript("OnClick", function() M.Safe(fn) end)
    return b
  end
  V.bMore = btn(V.roll, "10 s more", 72, more)
  V.bClose = btn(V.roll, "Close roll", 76, closeRoll)
  V.bType = btn(V.roll, "Type a roll", 84, function() typing.open = not typing.open redraw() end)
  V.bAgain = btn(V.roll, "Roll again", 84, rollAgain)
  V.bAssign = btn(V.roll, "Assign to ", 150, assign)
  V.bBank = btn(V.roll, "Guild bank", 84, toBank)
  V.bHand = btn(V.roll, "Assign by hand", 104, function() if leads() then openForm("hand", nil) end end)
  V.tName = K.InputBox(V.roll, 110, 110)
  V.tNum = K.InputBox(V.roll, 36, 36)
  if V.tName then V.tName:SetMaxLetters(NAME_MAX) end
  if V.tNum then V.tNum:SetMaxLetters(3) end
  V.tHow = howButton(V.roll, typing, false)
  V.tHow:SetWidth(90)
  V.tAdd = btn(V.roll, "Add", 50, addTyped)
  V.lineScroll, V.lineChild = ns.ScrollArea(V.roll)
  -- the item box
  V.addLabel = ns.Label(body, role("small"))
  V.addLabel:SetText(HINT)
  V.box = K.InputBox(body, 100, 100)
  if V.box then
    V.box:SetScript("OnEnterPressed", function(self) M.Safe(submitBox, self) end)
    V.box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    V.box:SetText("")
    if ns.Items and ns.Items.Box then ns.Items.Box(V.box) end
  else
    V.noBox = ns.Label(body, role("disable"))
    V.noBox:SetText(NO_BOX)
  end
  V.chat = btn(body, "From raid chat", 120, fromChat)
  V.why = ns.Label(body, role("highlightSmall"))
  -- the Reserve list form
  V.resBtn = btn(body, "Reserve list", 100, openReserves)
  V.methodBtn = K.Button(body, methodText("roll"), 100)
  V.methodBtn:SetScript("OnClick", function(self) M.Safe(methodMenu, self) end)
  V.res = CreateFrame("Frame", nil, body)
  V.res:SetHeight(1)
  V.rInset, V.rBox = ns.InsetTextBox(V.res, RES_LETTERS) -- the reserves paste box (Page.lua)
  V.rSave = btn(V.res, "Save", 60, resSave)
  V.rSend = btn(V.res, "Send to the raid", 130, resSend)
  V.rBack = btn(V.res, "Back", 60, function() resForm.open = false redraw() end)
  V.rNote = ns.Label(V.res, role("highlightSmall"))
  V.rScroll, V.rChild = ns.ScrollArea(V.res)
  V.rRows = {}
  -- the hand form (Assign by hand, Change)
  V.form = CreateFrame("Frame", nil, body)
  V.form:SetHeight(24)
  V.fName = K.InputBox(V.form, 140, 140)
  if V.fName then V.fName:SetMaxLetters(NAME_MAX) end
  V.fHow = howButton(V.form, form, true)
  V.fHow:SetWidth(90)
  V.fSave = btn(V.form, "Save", 60, saveForm)
  -- the council form (winner, reason, others considered; Assign, or Save on a Change)
  V.council = CreateFrame("Frame", nil, body)
  V.council:SetHeight(68)
  V.cHead = ns.Label(V.council, role("small"))
  V.cHead:SetText("Council: the winner, the reason (one line, needed) and the others considered.")
  V.cWho = K.InputBox(V.council, 120, 120)
  V.cWhy = K.InputBox(V.council, 200, 200)
  V.cOthers = K.InputBox(V.council, 140, 140)
  if V.cWho then V.cWho:SetMaxLetters(NAME_MAX) end
  if V.cWhy then V.cWhy:SetMaxLetters(RR.WHYMAX) end
  if V.cOthers then V.cOthers:SetMaxLetters(RR.OTHERSMAX) end
  V.cSave = btn(V.council, "Assign", 70, councilSave)
  buildView(body)
  -- the lists
  V.toRollHead = ns.Label(body, role("normal"))
  V.scroll, V.child = ns.ScrollArea(body)
  V.doneHead = ns.Label(body, role("normal"))
  V.doneScroll, V.doneChild = ns.ScrollArea(body)
  -- the foot
  V.foot = ns.Label(body, role("small"))
  V.foot:SetText(FOOT)
  V.logBtn = btn(body, "Loot log", 80, function() ns.LootPart("log") end)
  if ns.Items and ns.Items.OnLoad then ns.Items.OnLoad(function() redraw() end) end
end

-- Pins f's top left at x, y in its parent, dropping its other points.
local function at(f, x, y)
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", x, y)
end

-- Lays shown pieces out left to right from x0 (default 0) at y in their parent.
local function rowOf(list, y, x0)
  local x = x0 or 0
  for _, b in ipairs(list) do
    if b then
      at(b, x, y)
      b:Show()
      x = x + (b:GetWidth() or 80) + 6
    end
  end
end

-- Lays buttons out right to left, the last of list at the right edge (right, 26-high lines from y down), starting a
-- new line when the next does not fit after left -> the lines used.
local function rowRight(list, y, right, left)
  local x, lines = right, 1
  for i = #list, 1, -1 do
    local b = list[i]
    local bw = b:GetWidth() or 80
    if x - bw < left and x < right then
      lines, x = lines + 1, right
      y = y - 26
    end
    at(b, x - bw, y)
    b:Show()
    x = x - bw - 6
  end
  return #list > 0 and lines or 0
end

-- SetTextColor from three numbers, else ns.WHITE.
local function tint(fs, r, g, b)
  if type(r) == "number" and type(g) == "number" and type(b) == "number" then
    fs:SetTextColor(r, g, b)
  else
    fs:SetTextColor(ns.WHITE[1], ns.WHITE[2], ns.WHITE[3])
  end
end

-- A player's name label in the class colour (the class from ns.Member, through GroupsView.lua's ns.ClassText), else
-- ns.WHITE.
local function classTint(fs, name)
  local g = type(ns.Member) == "function" and type(name) == "string" and ns.Member(name) or nil
  local class = type(g) == "table" and g.class or nil
  if type(ns.ClassText) == "function" then ns.ClassText(fs, class) else tint(fs) end
end

-- An item label in its quality colour: C_Item.GetItemQualityColor, else LootView.lua:47-64's map.
local function itemTint(fs, id)
  local C = K.Tokens.colour
  local info = ns.Items and ns.Items.Info(id)
  local q = type(info) == "table" and info.quality or nil
  if type(q) == "number" then
    local r, g, b = M.Compat.call("C_Item.GetItemQualityColor", q)
    if type(r) == "number" and type(g) == "number" and type(b) == "number" then fs:SetTextColor(r, g, b) return end
  end
  local c = ns.WHITE
  if q == 0 then c = C.grey elseif q == 2 then c = C.green elseif type(q) == "number" and q >= 3 then c = C.gold end
  tint(fs, c[1], c[2], c[3])
end

-- Puts row i (from 1, h high) of a list across child and shows it.
local function placeRow(row, child, i, h)
  at(row, 0, -(i - 1) * h)
  row:SetPoint("RIGHT", child, "RIGHT", 0, 0)
  row:Show()
end

-- Hides the pool's rows past n (clearing their entry) and sizes child to n rows of h.
local function endRows(pool, n, child, h)
  for i = n + 1, #pool do pool[i].entry = nil pool[i]:Hide() end
  child:SetHeight(math.max(10, n * h))
end

-- ---------- the council view ----------
-- Shown with the council form while it assigns a Council row (council.mode "assign"): a countdown of RR.COUNCILTIME
-- from the row's first opening this login, the table of RR.CouncilRows (ns.Wants cut to the raid roster, class and
-- guild from ns.Member, ns.Loot.LastCouncil per key (an item only told by another player's client is marked
-- "(told)"), standing, the first pull, the kept council names, hand rows),
-- the council names (RR.CouncilNames, saved through ns.SetSessionOption("council"); in demo in memory only), Add a
-- raider, a standing menu per row (night.standing; memory for the loose list and in demo), and at zero the offer of
-- RR.CouncilOffer, whose click sets the row's kind and case and starts the roll. The first opening of a row this login
-- with no roll open tells one kind C O (council = the kept names' keys); with a roll open it sends nothing and shows
-- ROLL_OPEN, and the next opening sends it. The countdown's 1 s redraw only redraws. Memory: view.first, view.sent,
-- view.added and view.standing per list (weak keys) and row n; view.names in demo.
do
  local ROLL_OPEN = "Council notice not sent: a roll is open"
  local STANDINGS = { { "raider", "Raider" }, { "trial", "Trial" }, { "fill", "Fill-in" } }
  local STANDING_TEXT = { raider = "Raider", trial = "Trial", fill = "Fill-in", pug = "Pug" }
  local SPEC_TEXT = { m = "main spec", o = "off spec" }
  local function weak() return setmetatable({}, { __mode = "k" }) end
  local view = { first = weak(), sent = weak(), added = weak(), standing = weak(), rows = {} }
  local function per(t, list)
    local x = t[list]
    if not x then x = {} t[list] = x end
    return x
  end

  -- The kept council names: GuildSyncRaidsDB.session.council (in demo view.names), at most RR.COUNCILMAX.
  local function keptNames()
    local s = view.names
    if not demo() then
      local db = ns.DB()
      s = type(db.session) == "table" and db.session.council or nil
    end
    local out = {}
    for _, x in ipairs(type(s) == "table" and s or {}) do
      if type(x) == "string" and #out < RR.COUNCILMAX then out[#out + 1] = x end
    end
    return out
  end

  -- names -> their wire keys. A key failing the key rule or holding ~ , | or a control byte (a hand-edited save) is
  -- left out (D1), so one bad saved name never makes the opening unsendable.
  local function keysOf(names)
    local out, seen = {}, {}
    for _, name in ipairs(names) do
      local k = type(ns.Key) == "function" and ns.Key(name) or nil
      if type(k) == "string" and #k <= 48 and not k:find("[~,|%c]") and ns.Key(k) == k and not seen[k] then
        seen[k] = true
        out[#out + 1] = k
      end
    end
    return out
  end

  -- The shown raid's night for list, or nil (the loose list, demo).
  local function nightOf(list)
    local _, _, ev = policyNow()
    if ev == nil or demo() or list ~= currentList() then return nil end
    local night = ns.Night(ev.id)
    return type(night) == "table" and night or nil
  end

  local function standingOf(list)
    local night = nightOf(list)
    local src = night and night.standing or (not night and view.standing[list]) or nil
    local out = {}
    for k, v in pairs(type(src) == "table" and src or {}) do
      if type(k) == "string" and (v == "trial" or v == "fill") then out[k] = v end
    end
    return out
  end

  local function setStanding(list, key, value)
    local s = standingOf(list)
    s[key] = value ~= "raider" and value or nil
    local night = nightOf(list)
    if night then night.standing = s else view.standing[list] = s end
  end

  local function firstPullAt()
    local _, _, ev = policyNow()
    local PR = ns.PullRules
    if ev == nil or type(PR) ~= "table" or type(PR.ForRaid) ~= "function" or type(ns.PullList) ~= "function" then
      return nil
    end
    local p
    M.Safe(function() p = PR.ForRaid(ns.PullList(), ev, ns.View().events)[1] end)
    return type(p) == "table" and type(p.at) == "number" and p.at or nil
  end

  -- The table's rows for row of list (RR.CouncilRows).
  local function rowsFor(list, row)
    local raid, guild, last = {}, {}, {}
    local roster = rosterList()
    for _, m in ipairs(type(roster) == "table" and roster or {}) do
      if type(m) == "table" and type(m.key) == "string" and type(m.name) == "string" then raid[m.key] = m.name end
    end
    local added = per(view.added, list)[row.n] or {}
    local loot = ns.Loot
    local function look(key, name)
      if type(ns.Member) == "function" then
        local g = ns.Member(name)
        if type(g) == "table" then guild[key] = { class = g.class } end
      end
      if type(loot) == "table" and type(loot.LastCouncil) == "function" then
        local l = loot.LastCouncil(key)
        if type(l) == "table" then last[key] = l end
      end
    end
    for k, name in pairs(raid) do look(k, name) end
    for _, a in ipairs(added) do if not raid[a.key] then look(a.key, a.name) end end
    local wants = type(ns.Wants) == "function" and ns.Wants(row.item) or {}
    return RR.CouncilRows(wants, { raid = raid, guild = guild, standing = standingOf(list), firstPull = firstPullAt(),
      council = keysOf(keptNames()), added = added, last = last })
  end

  local function left(list, n)
    local first = per(view.first, list)[n] or now()
    return math.max(0, first + RR.COUNCILTIME - now())
  end

  -- The first opening this login starts the countdown and tells the kind C O, unless a roll is open.
  function viewOpened(list, n)
    local row = rowAt(list, n)
    if not row then return end
    local t = now()
    local first = per(view.first, list)
    if not first[n] then first[n] = t end
    if V.vNames then V.vNames:SetText(table.concat(keptNames(), ", ")) end
    if V.vAdd then V.vAdd:SetText("") end
    local sent = per(view.sent, list)
    -- marked sent only when the C O went out; a refused or untried one is tried again at the next opening (a click)
    if not sent[n] and canTell() then
      if R and RR.IsOpen(R.rr, t) then
        say(ROLL_OPEN)
      else
        if type(list.session) ~= "number" then list.session = t end
        local line = tell(oOf(row.item, row.suffix, row.count, { 100 }, t + RR.COUNCILTIME, "C", {},
          keysOf(keptNames())), true, list.session)
        if line then say(line) else sent[n] = true end
      end
    end
    redraw()
  end

  -- An offer's click: the row goes to a roll (case "time" among the main-spec keys, "nobody" for an open roll).
  local function rollFromView(main)
    local list, n = council.list, council.n
    local r = list and rowAt(list, n)
    if not r or not leads() or (R and RR.IsOpen(R.rr, now())) or left(list, n) > 0 then return end
    local offer, keys = RR.CouncilOffer(rowsFor(list, r), 0)
    if (offer == "main") ~= main then return end
    local only
    if main then
      only = {}
      for _, k in ipairs(keys) do only[k] = true end
    end
    r.kind, r.case = "roll", main and "time" or "nobody"
    council.mode = nil
    startRoll(list, n, only)
  end

  local function saveNames()
    if not leads() or not V.vNames then return end
    local names, why = RR.CouncilNames(boxText(V.vNames))
    if not names then
      say("Not saved: " .. esc(why))
    elseif demo() then
      view.names = names
      say("")
    else
      ns.SetSessionOption("council", names)
      say("")
    end
    redraw()
  end

  local function addRaider()
    if not leads() or not V.vAdd or not council.list then return end
    local name = boxText(V.vAdd)
    local okName, bad = goodName(name)
    if not okName then say(bad) redraw() return end
    local who, key = rosterName(name)
    local added = per(view.added, council.list)
    local list = added[council.n] or {}
    added[council.n] = list
    local known = false
    for _, a in ipairs(list) do if a.key == key then known = true end end
    if not known then list[#list + 1] = { key = key, name = who } end
    V.vAdd:SetText("")
    say("")
    redraw()
  end

  -- A table row's click fills the winner and the others considered.
  local function fill(self)
    if not self.key then return end
    V.cWho:SetText(self.name)
    V.cOthers:SetText(RR.CouncilOthers(view.rows, self.key))
  end

  local function standingMenu(row)
    local key = row.key
    K.Menu(row.extra, function(_, root)
      for _, s in ipairs(STANDINGS) do
        root:CreateButton(s[2], function()
          M.Safe(function()
            if leads() and council.list and key then setStanding(council.list, key, s[1]) end
            redraw()
          end)
        end)
      end
    end)
  end

  local function rowText(r)
    local parts = { esc(r.name) }
    if r.class ~= "" then parts[#parts + 1] = esc(r.class) end
    if r.position then parts[#parts + 1] = "#" .. r.position end
    if SPEC_TEXT[r.spec] then parts[#parts + 1] = SPEC_TEXT[r.spec] end
    if r.has then parts[#parts + 1] = "has it" end
    if r.late then parts[#parts + 1] = "changed after the first pull" end
    local item = r.last and whole(r.last.item, 1, MAX_ID) and r.last.item or nil
    parts[#parts + 1] = "last council item: " .. (item and esc(itemName(item)) or "never")
      .. (item and r.last.src == "told" and " (told)" or "")
    if r.sitsOut then parts[#parts + 1] = "sits out" end
    if r.hand then parts[#parts + 1] = "added by hand" end
    if r.grey then parts[#parts + 1] = esc(r.grey) end
    return table.concat(parts, ", ")
  end

  -- One frame holding a box and its button (so each box sits only with its own button).
  local function boxLine(parent, text, fn)
    local f = CreateFrame("Frame", nil, parent)
    f:SetHeight(24)
    local box = K.InputBox(f, 160, 160)
    if box then
      box:SetMaxLetters(160)
      box:SetPoint("TOPLEFT", 6, -2)
    end
    local b = K.Button(f, text, 110)
    b:SetScript("OnClick", function() M.Safe(fn) end)
    b:SetPoint("TOPLEFT", box and 174 or 6, 0)
    return f, box
  end

  function buildView(body)
    V.view = CreateFrame("Frame", nil, body)
    V.view:SetHeight(1)
    V.vTime = ns.Label(V.view, role("highlight"))
    V.vBack = K.Button(V.view, "Back", 70)
    V.vBack:SetScript("OnClick", function() M.Safe(function() council.mode = nil say("") redraw() end) end)
    V.vMain = K.Button(V.view, "Roll among main spec", 160)
    V.vMain:SetScript("OnClick", function() M.Safe(rollFromView, true) end)
    V.vOpen = K.Button(V.view, "Open roll", 90)
    V.vOpen:SetScript("OnClick", function() M.Safe(rollFromView, false) end)
    V.vScroll, V.vChild = ns.ScrollArea(V.view)
    V.vRows = {}
    V.vNamesLine, V.vNames = boxLine(V.view, "Save names", saveNames)
    V.vAddLine, V.vAdd = boxLine(V.view, "Add a raider", addRaider)
  end

  -- Draws the view at y in the room (room high at most) -> the new y; hidden unless the council form assigns a row of
  -- the shown list. Its table scroll takes what is left of room past the fixed 100, hidden under 20.
  function drawView(w, y, room)
    local list, n = council.list, council.n
    local row = council.mode == "assign" and list and rowAt(list, n) or nil
    if not row then V.view:Hide() return y end
    V.view:Show()
    at(V.view, 0, y)
    V.view:SetWidth(w)
    local secs = left(list, n)
    V.vTime:ClearAllPoints()
    V.vTime:SetPoint("TOPLEFT", 0, 0)
    V.vTime:SetText(string.format("Time left: %d:%02d", math.floor(secs / 60), secs % 60))
    local rows = rowsFor(list, row)
    view.rows = rows
    V.vMain:Hide()
    V.vOpen:Hide()
    local offer = secs <= 0 and RR.CouncilOffer(rows, 0) or nil
    local shown = { V.vBack }
    if offer == "main" then shown[2] = V.vMain elseif offer == "open" then shown[2] = V.vOpen end
    rowOf(shown, -18)
    local lead = leads()
    for i, r in ipairs(rows) do
      local line = V.vRows[i]
      if not line then
        line = makeRow(V.vChild, function() end, "Raider", standingMenu)
        line:SetScript("OnClick", function(self, mouse) M.Safe(function() if mouse ~= "RightButton" then fill(self) end end) end)
        V.vRows[i] = line
      end
      line.key, line.name = r.key, r.name
      line:SetHeight(20)
      line.label:SetFontObject(role(r.grey and "disable" or "highlight"))
      line.label:SetText(rowText(r))
      line.extra:SetText(STANDING_TEXT[r.standing] or "Raider")
      line.extra:SetShown(lead)
      placeRow(line, V.vChild, i, 20)
    end
    endRows(V.vRows, #rows, V.vChild, 20)
    local lh = math.min(math.min(math.max(#rows, 1), 6) * 20 + 4, room - 100)
    if lh < 20 then lh = 0 end
    at(V.vScroll, 0, -44)
    V.vScroll:SetSize(w - 22, lh)
    V.vScroll:SetShown(lh > 0)
    local vy = -44 - lh
    at(V.vNamesLine, 0, vy)
    V.vNamesLine:SetSize(w, 24)
    at(V.vAddLine, 0, vy - 28)
    V.vAddLine:SetSize(w, 24)
    vy = vy - 56
    V.view:SetHeight(-vy)
    -- the countdown's redraw while time is left (it only redraws)
    if secs > 0 and not view.ticking then
      view.ticking = true
      M.After(1, function() M.Safe(function() view.ticking = false redraw() end) end)
    end
    return y + vy - 4
  end
end

local STACK_W, ROW2 = 380, 30 -- the lists sit side by side from STACK_W wide; list rows are two lines
local DOT = "\194\183"
local SPEC = { "Main spec", "Main spec, fill-in", "Off spec", "Disenchant" }

-- The wish-list line of item, cut to the raid (map: raidMap()) -> "" when nobody in the raid wants it.
local function wishLine(item, map)
  local wants = type(ns.Wants) == "function" and map and ns.Wants(item) or nil
  local parts = {}
  for _, x in ipairs(type(wants) == "table" and wants or {}) do
    if type(x) == "table" and type(x.key) == "string" and map[x.key] then
      local tag = x.has and " (has it)" or x.spec == "m" and " (main spec)" or x.spec == "o" and " (off spec)" or ""
      parts[#parts + 1] = esc(map[x.key]) .. tag
    end
  end
  return #parts > 0 and ("On a BiS list: " .. table.concat(parts, ", ")) or ""
end

-- { [key] = true } for each list that holds item at main spec and does not have it (219-1, d190: the BIS tag on a
-- main-spec roll); a missing ns.Wants or a bad row adds nothing.
local function bisKeys(item)
  local wants = type(ns.Wants) == "function" and ns.Wants(item) or nil
  local out = {}
  for _, x in ipairs(type(wants) == "table" and wants or {}) do
    if type(x) == "table" and type(x.key) == "string" and x.spec == "m" and not x.has then out[x.key] = true end
  end
  return out
end

-- How many in the raid (map) want item and do not have it.
local function wantCount(item, map)
  local wants = type(ns.Wants) == "function" and map and ns.Wants(item) or nil
  local n = 0
  for _, x in ipairs(type(wants) == "table" and wants or {}) do
    if type(x) == "table" and type(x.key) == "string" and map[x.key] and not x.has then n = n + 1 end
  end
  return n
end

-- One roll row (20 high): name x 0 w 84, spec x 88 w 80, number x 172 w 28, note x 204 to the edge; a not-counted
-- row: name, then one grey label from x 88 (its roll, range and why).
local function rollLine(line, e, first, goesFirst, rowW, bis)
  local c = V.cols[line]
  if not c then
    c = { spec = ns.Label(line, role("highlight")), num = ns.Label(line, role("highlight")),
      note = ns.Label(line, role("highlightSmall")) }
    V.cols[line] = c
  end
  line:SetHeight(20)
  local name = line.label
  name:ClearAllPoints()
  at(name, 0, -3)
  name:SetWidth(84)
  name:SetFontObject(role(e.counted and "highlight" or "disable"))
  name:SetText(esc(e.name))
  classTint(name, e.name)
  at(c.spec, 88, -3)
  if not e.counted then
    c.spec:SetWidth(math.max(0, rowW - 88))
    c.spec:SetFontObject(role("disable"))
    c.spec:SetText(e.roll .. " (" .. e.lo .. "-" .. e.hi .. ")  not counted: " .. esc(e.why))
    local C = K.Tokens.colour
    tint(c.spec, C.grey[1], C.grey[2], C.grey[3])
    c.num:Hide()
    c.note:Hide()
    return
  end
  c.spec:SetWidth(80)
  c.spec:SetFontObject(role("highlight"))
  c.spec:SetText(SPEC[e.group] or "")
  tint(c.spec)
  at(c.num, 172, -3)
  c.num:SetWidth(28)
  c.num:SetText(tostring(e.roll))
  c.num:Show()
  local notes = {}
  if bis and e.group <= 2 and bis[e.key] then notes[#notes + 1] = "BIS" end
  if first then notes[#notes + 1] = "leads" end
  if goesFirst then notes[#notes + 1] = "main spec goes first" end
  if e.byHand then notes[#notes + 1] = "by hand" end
  at(c.note, 204, -3)
  c.note:SetWidth(math.max(0, rowW - 204))
  c.note:SetText(table.concat(notes, ", "))
  c.note:SetShown(#notes > 0)
end

-- The roll block on V.roll, w wide and at most room high (fold: the head and buttons only) -> its height (0 with no
-- roll). The roll rows show min(#rank, 3) while room allows, never under 1; the rest scroll.
local function drawRoll(t, w, room, fold)
  for _, b in ipairs({ V.bMore, V.bClose, V.bType, V.bAgain, V.bAssign, V.bBank, V.bHand, V.tHow, V.tAdd }) do b:Hide() end
  if V.tName then V.tName:Hide() end
  if V.tNum then V.tNum:Hide() end
  if not R then V.roll:Hide() return 0 end
  V.roll:Show()
  local rr = R.rr
  local open = RR.IsOpen(rr, t)
  if open then takeUnread(t) end
  local res = RR.Result(rr)
  local iw = w - 12
  -- the head row: "Rolling", the item, the countdown
  at(V.rHead, 6, -6)
  V.rHead:SetWidth(54)
  at(V.rItem, 62, -6)
  V.rItem:SetWidth(math.max(0, iw - 102))
  V.rItem:SetText(esc(itemName(rr.item)) .. (rr.count > 1 and (" x" .. rr.count) or ""))
  itemTint(V.rItem, rr.item)
  local secs = math.max(0, rr.closesAt - t)
  at(V.rTime, w - 46, -6)
  V.rTime:SetWidth(40)
  V.rTime:SetText(open and string.format("%d:%02d", math.floor(secs / 60), secs % 60)
    or (rr.closed and "closed" or "time is up"))
  -- the buttons (today's show rules), placed once to count their lines
  local shown = {}
  if not rr.closed then
    shown[#shown + 1] = V.bMore
    shown[#shown + 1] = V.bClose
  end
  shown[#shown + 1] = V.bType -- until the roll is assigned (a roll typed after Close counts by hand)
  if res.kind == "win" or res.kind == "de" then
    local names = {}
    for _, e in ipairs(res.winners or {}) do names[#names + 1] = esc(e.name) end
    V.bAssign:SetText("Assign to " .. (#names > 1 and (#names .. " winners") or (names[1] or "")))
    V.bAssign:SetWidth(math.min(iw, 150))
    shown[#shown + 1] = V.bAssign
    V.bAssign:SetEnabled(not open)
  elseif res.kind == "tie" and not open then
    shown[#shown + 1] = V.bAgain
  elseif res.kind == "none" and not open then
    shown[#shown + 1] = V.bBank
    shown[#shown + 1] = V.bHand
  end
  local lines = rowRight(shown, 0, w - 6, 6)
  local wish = not fold and wishLine(rr.item, raidMap()) or ""
  local u, d = rr.unread or 0, rr.dropped or 0
  if fold then u, d = 0, 0 end
  local outcome
  if fold then
    outcome = nil
  elseif res.kind == "tie" then
    outcome = "Tie: " .. #res.tied .. " players"
  elseif res.kind == "none" and not open then
    outcome = "Nobody rolled."
  end
  local typed = not fold and typing.open and V.tName and V.tNum
  local fixed = 6 + 16 + (wish ~= "" and 14 or 0) + (u > 0 and 16 or 0) + (d > 0 and 16 or 0) + (outcome and 16 or 0)
    + lines * 26 + (typed and 26 or 0) + 6
  local rank = RR.Rank(rr) -- RR.Add already limits the not-counted lines; every counted roll is listed
  local n = math.max(1, math.min(math.min(math.max(#rank, 1), 3), math.floor((room - fixed) / 20)))
  local y = -22
  at(V.rWish, 6, y)
  V.rWish:SetWidth(iw)
  V.rWish:SetText(wish)
  V.rWish:SetShown(wish ~= "")
  if wish ~= "" then y = y - 14 end
  at(V.rUnread, 6, y)
  V.rUnread:SetText(u == 1 and "1 roll could not be read" or (u .. " rolls could not be read"))
  V.rUnread:SetShown(u > 0)
  if u > 0 then y = y - 16 end
  at(V.rDropped, 6, y)
  V.rDropped:SetText(d == 1 and "1 line not listed" or (d .. " lines not listed"))
  V.rDropped:SetShown(d > 0)
  if d > 0 then y = y - 16 end
  local rowW = iw - 22
  local lead1 = rank[1] and rank[1].counted and rank[1] or nil
  local firstOff = false
  local bis = not fold and bisKeys(rr.item) or nil
  for i, e in ipairs(rank) do
    local line = V.lines[i] or makeRow(V.lineChild, lineMenu)
    V.lines[i] = line
    line.entry = e
    local goesFirst = false
    if e.counted and e.group == 3 and not firstOff and lead1 and lead1.group <= 2 then
      goesFirst, firstOff = true, true
    end
    rollLine(line, e, e == lead1, goesFirst, rowW, bis)
    placeRow(line, V.lineChild, i, 20)
  end
  endRows(V.lines, #rank, V.lineChild, 20)
  at(V.lineScroll, 6, y)
  V.lineScroll:SetSize(rowW, n * 20)
  V.lineScroll:SetShown(not fold)
  if not fold then y = y - n * 20 end
  at(V.rOutcome, 6, y)
  V.rOutcome:SetText(outcome or "")
  V.rOutcome:SetShown(outcome ~= nil)
  if outcome then y = y - 16 end
  rowRight(shown, y, w - 6, 6)
  y = y - lines * 26
  if typed then
    rowOf({ V.tName, V.tNum, V.tHow, V.tAdd }, y - 2, 6)
    V.tHow:SetText(HOW_TEXT[typing.how])
    y = y - 26
  end
  local bh = -y + 6
  V.roll:SetSize(w, bh)
  return bh
end

-- A list's head and scroll at x, y, colW wide and hh high; under head + ROW2 the list folds to its head.
local function placeList(head, scroll, x, y, colW, hh)
  at(head, x, y)
  head:SetWidth(colW)
  head:Show()
  if hh < 16 + ROW2 then scroll:Hide() return 16 end
  at(scroll, x, y - 16)
  scroll:SetSize(colW - 22, hh - 16)
  scroll:Show()
  return hh
end

-- The two lists from y in room (high): side by side from STACK_W, else To roll above Done (Done folds while a roll
-- exists or a form is open); both hidden when even their heads do not fit.
local function drawLists(t, w, y, room, lead, formOn)
  local list = currentList()
  V.toRollHead:SetText("To roll (" .. #list.items .. ")")
  V.doneHead:SetText("Done (" .. #list.done .. ")")
  local stacked = w < STACK_W
  if room < (stacked and 36 or 16) then
    for _, f in ipairs({ V.toRollHead, V.doneHead, V.scroll, V.doneScroll }) do f:Hide() end
  elseif stacked then
    local folds = R ~= nil or formOn
    local toH = folds and (room - 20) or math.floor((room - 4) / 2)
    local used = placeList(V.toRollHead, V.scroll, 0, y, w, toH)
    placeList(V.doneHead, V.doneScroll, 0, y - used - 4, w, folds and 16 or (room - 4 - toH))
  else
    local colW = math.floor((w - 8) / 2)
    placeList(V.toRollHead, V.scroll, 0, y, colW, room)
    placeList(V.doneHead, V.doneScroll, colW + 8, y, colW, room)
  end

  local size, flags = policyNow()
  local ctx = { store = resStore(list), map = raidMap() } -- read once per draw for every row's reserve
  for i, r in ipairs(list.items) do
    local row = V.rows[i] or makeRow(V.child, itemRowMenu, "Start roll", rowButtonClick)
    V.rows[i] = row
    row.n = r.n
    local kl = V.kinds[row]
    if not kl then
      kl = ns.Label(row, role("highlightSmall"))
      V.kinds[row] = kl
      row.label:ClearAllPoints()
      row.label:SetPoint("TOPLEFT", 4, -2)
      row.label:SetPoint("TOPRIGHT", row, "TOPRIGHT", -90, -2)
      kl:SetPoint("TOPLEFT", 4, -16)
      kl:SetPoint("TOPRIGHT", row, "TOPRIGHT", -90, -16)
    end
    local text = itemText(r)
    if r.rolling and not (R and R.row == r) then text = text .. " - " .. LOST end
    row.label:SetText(text)
    itemTint(row.label, r.item)
    local kind, reason, hand = kindOf(r, size, flags, methodOf(list))
    local res = reservedOf(list, r, size, flags, ctx)
    local names = {}
    for j, name in ipairs(res and res.names or {}) do names[j] = esc(name) end
    if res and res.unknown then
      kl:SetText("reserved (roster not known now)")
    elseif res then
      kl:SetText("reserved: " .. table.concat(names, ", "))
    else
      local s = esc(kindText(kind, reason, hand, methodOf(list) == "council" and r.case or nil))
      local n = wantCount(r.item, ctx.map)
      if n > 0 then s = s .. " " .. DOT .. " " .. n .. (n == 1 and " wants it" or " want it") end
      kl:SetText(s)
    end
    row.extra:SetText(res and #names == 1 and ("Assign to " .. names[1]) or kind == "council" and "Council" or "Start roll")
    row.extra:SetShown(lead and not (res and res.unknown))
    row.extra:SetEnabled(kind == "council" or R == nil or not RR.IsOpen(R.rr, t))
    row:SetHeight(ROW2)
    placeRow(row, V.child, i, ROW2)
  end
  endRows(V.rows, #list.items, V.child, ROW2)

  -- a done row's line 2 runs from x 4 to the row's width - 90 (the row is its scroll's width)
  local lineW = math.max(0, (stacked and w or math.floor((w - 8) / 2)) - 22 - 94)
  for i, d in ipairs(list.done) do
    local row = V.doneRows[i] or makeRow(V.doneChild, function() end, "Change", function(self)
      openForm("change", self.done)
    end)
    V.doneRows[i] = row
    local c = V.cols[row]
    if not c then
      c = { who = ns.Label(row, role("highlightSmall")), how = ns.Label(row, role("highlightSmall")) }
      V.cols[row] = c
      row.label:ClearAllPoints()
      row.label:SetPoint("TOPLEFT", 4, -2)
      row.label:SetPoint("TOPRIGHT", row, "TOPRIGHT", -90, -2)
      c.who:SetPoint("TOPLEFT", 4, -16)
      c.how:SetPoint("LEFT", c.who, "RIGHT", 4, 0)
      c.how:SetPoint("RIGHT", row, "RIGHT", -90, 0) -- line 2 ends where the to-roll line does
    end
    row.done = d
    local rec = d.rec
    local s = esc(itemName(rec.item))
    if not d.recorded then s = s .. " (not recorded)" end
    if d.note then s = s .. " - " .. esc(d.note) end
    row.label:SetText(s)
    itemTint(row.label, rec.item)
    if rec.how == "bank" then
      local why = type(rec.why) == "string" and rec.why or ""
      c.who:SetText("Guild bank" .. (why ~= "" and (" " .. DOT .. " " .. esc(why)) or ""))
      c.who:SetWidth(lineW)
      tint(c.who)
      c.how:Hide()
    else
      local full, who = RR.DoneText(rec), type(rec.who) == "string" and rec.who or ""
      local rest = full:sub(1, #who + 2) == who .. ", " and full:sub(#who + 3) or full
      c.who:SetText(esc(who))
      -- the name takes its own width, at most half the line (a client with no measure: half)
      local sw = c.who:GetUnboundedStringWidth()
      local half = math.floor(lineW / 2)
      c.who:SetWidth(type(sw) == "number" and math.min(sw + 2, half) or half)
      classTint(c.who, who)
      c.how:SetText(DOT .. " " .. esc(rest))
      c.how:Show()
    end
    row.extra:SetShown(lead and d.id ~= nil)
    row:SetHeight(ROW2)
    placeRow(row, V.doneChild, i, ROW2)
  end
  endRows(V.doneRows, #list.done, V.doneChild, ROW2)
end

-- #220: the shown raid's per-team item count for the night, as one line, or nil (no raid, a demo, or fewer than two
-- teams among its raiders). Teams come from the pasted team lists (ns.View().teams); the count only shows.
local function teamLine()
  local LR = ns.LootRules
  if M.Demo() == true or type(ns.View) ~= "function" or type(ns.Key) ~= "function" or type(LR) ~= "table"
      or type(LR.TeamCount) ~= "function" then return nil end
  local view = ns.View() -- one view build per redraw
  local ev = shownEvent(view)
  if ev == nil then return nil end
  local recs = {}
  for _, d in ipairs(currentList().done) do recs[#recs + 1] = d.rec end
  return LR.TeamLine(LR.TeamCount(recs, ev.signups, view.teams, ns.Key, ev.team), ns.SLOT, esc)
end

-- The content in w x h: the top row, the why line, the foot, then the roll block, the forms and the lists in the
-- middle (each gets what the ones above it left).
local function drawContent(w, h)
  local t = now()
  local lead = leads()
  local y = 0
  at(V.lead, 0, y)
  V.lead:SetWidth(w)
  V.lead:SetShown(not lead)
  if not lead then y = y - 18 end
  at(V.addLabel, 0, y)
  V.addLabel:SetWidth(w)
  y = y - 16
  local boxW = lead and math.max(100, w - 232) or math.max(100, w - 126)
  local box = V.box or V.noBox
  at(box, 0, y)
  box:SetWidth(boxW)
  at(V.chat, lead and (w - 226) or (w - 120), y)
  -- the item row's right button: Reserve list under Soft reserve (the method button then gets a line of its own
  -- below: the row has no room for both at 332), else the method button
  local method = methodOf(currentList())
  local resOn = lead and method == "sr"
  V.resBtn:SetShown(resOn)
  at(V.resBtn, w - 100, y)
  V.methodBtn:SetText(methodText(method))
  V.methodBtn:SetShown(lead)
  if resOn then y = y - 28 end
  at(V.methodBtn, w - 100, y)
  y = y - 28
  local teams = teamLine()
  V.teams:SetText(teams or "")
  V.teams:SetShown(teams ~= nil)
  if teams then
    at(V.teams, 0, y)
    V.teams:SetWidth(w)
    y = y - 16
  end
  local whyText = V.why:GetText()
  local hasWhy = type(whyText) == "string" and whyText ~= ""
  at(V.why, 0, y)
  V.why:SetWidth(w)
  V.why:SetShown(hasWhy)
  if hasWhy then y = y - 16 end
  -- the foot
  local footH = w < STACK_W and 36 or 26
  local footY = -(h - footH)
  at(V.foot, 0, footY)
  V.foot:SetWidth(onTab and (w - 86) or w)
  at(V.logBtn, w - 80, footY)
  V.logBtn:SetShown(onTab)
  local bottom = footY + 4 -- the middle ends 4 above the foot (y counts down)
  -- the forms close when this player stops leading or the shown list changes
  if resForm.from ~= currentList() or not lead then resForm.open = false end
  if council.from ~= currentList() then council.mode = nil end
  local councilOn = council.mode ~= nil and V.cWho ~= nil
  -- the roll block (hidden under the council form: the roll runs on); the lists keep at least their heads
  local bh = drawRoll(t, w, (y - bottom) - 4 - (w < STACK_W and 36 or 16), resForm.open == true)
  if councilOn then V.roll:Hide() bh = 0 end
  if bh > 0 then
    at(V.roll, 0, y)
    y = y - bh - 4
  end
  -- the Reserve list form
  V.res:SetShown(resForm.open == true)
  if resForm.open then
    at(V.res, 0, y)
    V.res:SetWidth(w)
    local ih = h >= 320 and 80 or 60
    at(V.rInset, 0, 0)
    V.rInset:SetSize(w, ih)
    rowOf({ V.rSave, V.rSend, V.rBack }, -(ih + 4))
    at(V.rNote, 0, -(ih + 28))
    V.rNote:SetWidth(w)
    V.rNote:SetText(resForm.note)
    for i, l in ipairs(resForm.lines) do
      local row = V.rRows[i] or makeRow(V.rChild, function() end, "Pick", pickMenu)
      V.rRows[i] = row
      row.pick = l.pick
      row:SetHeight(20)
      row.label:SetText(l.text)
      row.extra:SetShown(l.pick ~= nil)
      placeRow(row, V.rChild, i, 20)
    end
    endRows(V.rRows, #resForm.lines, V.rChild, 20)
    local fixed = ih + 46
    local lh = #resForm.lines > 0 and math.min(math.min(#resForm.lines, RES_LINES) * 20 + 4, (y - bottom) - fixed) or 0
    if lh < 20 then lh = 0 end
    at(V.rScroll, 0, -fixed)
    V.rScroll:SetSize(w - 22, lh)
    V.rScroll:SetShown(lh > 0)
    V.res:SetHeight(fixed + lh)
    y = y - fixed - lh - 4
  end
  -- the hand form (Assign by hand, Change)
  local formOn = form.mode ~= nil and V.fName ~= nil and (form.mode == "change" or R ~= nil)
  V.form:SetShown(formOn)
  if formOn then
    at(V.form, 0, y)
    V.form:SetSize(w, 24)
    rowOf({ V.fName, V.fHow, V.fSave }, 0)
    y = y - 28
  end
  -- the council form, two lines: winner and Assign (Save), then the reason and the others considered
  V.council:SetShown(councilOn)
  if councilOn then
    at(V.council, 0, y)
    V.council:SetSize(w, 68)
    at(V.cHead, 0, 0)
    V.cHead:SetWidth(w)
    at(V.cWho, 0, -16)
    V.cWho:SetWidth(120)
    at(V.cSave, 126, -16)
    local whyW = math.floor((w - 6) * 0.6)
    at(V.cWhy, 0, -42)
    V.cWhy:SetWidth(whyW)
    at(V.cOthers, whyW + 6, -42)
    V.cOthers:SetWidth(w - whyW - 6)
    y = y - 68
  end
  y = drawView(w, y, y - bottom)
  drawLists(t, w, y, y - bottom, lead, resForm.open == true or formOn or councilOn)
end

-- ---------- the room and the card ----------

local broken = false -- a build that threw: no later call builds or draws
local cardHosts = setmetatable({}, { __mode = "k" })

function ns.LootRoom(host, w, h, tab)
  if tab == true and not leads() then
    onTab = false
    if V and V.root and V.root:GetParent() == host then V.root:Hide() end
    return false
  end
  if broken then return false end
  -- (host, nil): nothing is built for it; the tab state ends when the content is on host
  if w == nil then
    if V and V.root and V.root:GetParent() == host then onTab = false end
    return false
  end
  if not V then
    broken = true
    buildContent(host)
    broken = false
  end
  local root = V.root
  if root:GetParent() ~= host then root:SetParent(host) end
  at(root, 0, 0)
  root:SetSize(w, h)
  root:Show()
  onTab = tab == true
  drawContent(w, h)
  return true
end

-- The card makes only its host; the content is built at the first draw (ns.LootRoom).
local function build(card)
  local host = CreateFrame("Frame", nil, card.body)
  host:SetPoint("TOPLEFT", 8, -10)
  cardHosts[card] = host
end

-- The card's draw; the page's view, rows and time are not used (the content reads its own list and the clock).
local function draw(card, _, _, _, L)
  local host = cardHosts[card]
  if not host then return end
  local w = (L and L.viewW or 400) - 16
  local h = (L and L.cardH or 400) - 44
  host:SetSize(w, h)
  host:Show()
  ns.LootRoom(host, w, h, false)
end

ns.Cards.loot = { build = build, draw = draw }

-- ---------- slash and settings ----------

-- /gsraids roll: the page, then the Loot tab's window for the shown raid when that tab shows it, else the loot card.
function ns.RollSlash()
  openRun(shownEvent())
end

-- The session settings (Raids.lua's settings, and the council view's names): rollTime, send, council, give and
-- awardChannel (#256: "RAID" | "RAID_WARNING" | "GUILD" | "OFFICER" | "OFF", read through RR.AwardChannel), in
-- GuildSyncRaidsDB.session. Any other key writes nothing.
local OPTIONS = { rollTime = true, send = true, council = true, give = true, awardChannel = true }
function ns.SetSessionOption(key, v)
  if not OPTIONS[key] then return nil end
  local db = ns.DB()
  if type(db.session) ~= "table" then db.session = {} end
  db.session[key] = v
  return true
end

-- Whether this player runs the loot window for ev (RaidView.lua draws ns.DrawLootRun on the Loot tab, openRun opens it):
-- exactly true when this player runs the loot and ev is the raid chosen on the page or a raid whose night already
-- holds a list (read without making a night), else false. It no longer decides whether the tab shows (137-q2).
function ns.WantLootTab(ev)
  if not leads() or type(ev) ~= "table" then return false end
  if ev.key ~= nil and ns.PageState and ev.key == ns.PageState.chosen then return true end
  if demo() or ev.id == nil then return false end
  local night = ns.DB().nights[tostring(ev.id)]
  local s = type(night) == "table" and night.session or nil
  if type(s) ~= "table" then return false end
  local held = (type(s.items) == "table" and #s.items > 0) or (type(s.done) == "table" and #s.done > 0)
  return held and true or false
end
