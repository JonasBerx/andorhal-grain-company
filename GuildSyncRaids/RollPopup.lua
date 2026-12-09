local _, ns = ...
if not ns.M then return end
-- RollPopup.lua: the raider's side of the loot master's roll session: the roll popup (an O), the told award (a W) and
-- the reserve list (an L).
-- Exports:
--   ns.SessionCounts() -> a copy of { O = { [why] = n }, W = { [why] = n }, L = { [why] = n } } (what each reader
--     dropped or kept)
--   ns.RollPopupFrame() -> the popup frame, or nil
--   ns.YouReserves(ev) -> "Reserved: <item names, ', '>" for the player's own rows (ns.MyKey()) of the raid's kept L, or
--     nil (demo, no list, none of mine); it reads ns.DB().nights directly, never ns.Night, so a read makes no night
--   ns.CouncilViewFrame() -> the council member's view frame, or nil before its first use
--   ns.ReserveSlash() -> nothing; says through ns.Say one of "Raids: no raid tonight.", "Raids: no reserve list for
--     tonight yet." (also in demo), "Raids: you have no reserve tonight." or "Raids: " .. ns.YouReserves(ev), for the
--     first event of ns.View() that ns.Tonight calls tonight; it reads ns.DB().nights only
-- Sets at load the handles of SessionWire's O, W and L entries: ns.RaidsR.O.handle(msg, from),
-- ns.RaidsR.W.handle(msg, from) and ns.RaidsR.L.handle(msg, from); never a new entry and never a pack, so this file
-- sends nothing on any comm domain.
-- Saved keys written: GuildSyncRaidsDB.session.popup = { x, y } (on drag stop); ns.Night(<event>).reserves =
-- { by, at, rows } (a kept L).
--
-- The L reader: not a table, no string event or no number at -> "bad"; demo -> "demo"; not in a raid -> "group"; the sender not exactly leading my raid -> "sender"; no event
-- in ns.View().events with that id -> "raid"; at more than 300 s ahead -> "far"; this player leads now (ns.Leads("player"),
-- a throw counts as no), the saved list's by is my own key and the sender is someone else -> "mine" (my list is kept;
-- once per sender this login ns.Say "Raids: <sender's name> sent a reserve list for this raid. Yours is kept."); the saved list's at (read from
-- ns.DB().nights, never ns.Night) at or after this at -> "old"; else the whole list is replaced through ns.Night,
-- "kept" (ns.Night answering no table -> "night"). No check before the write makes a night.
--
-- The O and W readers first: demo -> "demo"; not in a raid -> "group"; the sender not exactly leading my raid
-- (ns.LeadsMyRaid, a throw counts as no) -> "sender".
-- The O reader then: closes at or before now -> "late"; closes more than 300 s
-- ahead -> "far"; not newer than the last O kept for its by (session, then n, then closes) -> "old"; a (by, session,
-- n) the player passed -> "passed"; else it is kept and shown through the combat gate. At most 40 senders are kept.
--
-- The combat gate (as JobCard.lua): fighting unless InCombatLockdown answers exactly false. In a fight the one O to
-- show is held (the last wins) and an item load's redraw is held; at the fight's end (ns.AfterCombat) the gate is
-- checked again, then the held O opens while still in time, else it counts "late". The player's own Pass, Close and
-- drag, and the close at the closing time (M.After), act at once, also in a fight: the popup is not a protected frame.
--
-- The popup (300 x 146) names the item in its quality colour (C_Item.GetItemQualityColor, else LootView's map, else
-- ns.WHITE), the time left "m:ss" at the top right (a 1 s tick while shown; in a fight it holds a redraw instead) and
-- "Run by <by>" (names: the raid roster's display name for a key, else the key, escaped), with " · on your BiS list
-- (main spec)" / " (off spec)" when ns.WishMine() (pcall; a throw counts as none) holds the item at spec m / o.
-- A gold "BIS" sits just above the "100 Main spec" button while that button shows and ns.WishMine() holds the item at
-- spec m and not has (219-1, d190).
-- Per kind: R the roll buttons for the O's ranges ("100 Main spec", "99 Off spec", "98 Disenchant"), the line "Your
-- roll goes in chat as a normal /roll." until a click, and Pass; S the same when my key is among the reservers, else
-- "Reserved: <names>" and Close; C and N one line and Close. A kind C whose
-- council list holds my key opens the council member's view instead (read only: the item, "Run by <by>", the time left,
-- up to 10 one-line rows of RR.CouncilRows over ns.Wants cut to the raid, built on open and on a told W while the 1 s
-- tick sets only the time line, the told line, Close); it stays past closes ("Time is
-- up.") until Close or a newer O, and its told line is a W of the same by, item and suffix with at from its opening on.
-- Close marks the (by, session, n) passed, as Pass does. The one roll seam is rollFor: a roll button's click asks the
-- game for the roll through M.Compat.Try, and when that did not run it opens the chat box with "/roll <hi>". After a click the roll buttons are grey for that (by, session, n) and
-- "In chat" opens the chat box with the same line again. Nothing rolls from a timer, a message or a fight's end.
-- Popup state is memory only, apart from the saved place.
--
-- The W reader (a told award) then: by is my own key -> "own" (my award is recorded under its own ref); 30 or more W's of
-- this sender handed to the store in the last 60 s -> "rate"; no subject or version (SessionWire.Subject) ->
-- "subject"; a version not higher than the last seen for that subject -> "old"; a new subject while the sender's set
-- holds 150 this login, or once 200 new subjects of all senders were acted on this login (TOTAL) -> "cap" (a
-- correction to a known subject is free). Every W handed to the store adds its time (the rate counts a refused one
-- too); its subject and version are remembered, and a new subject is spent against the caps, only once
-- ns.Loot.Record answered an id. So a W the store refused leaves its subject unknown: the same W again is not dropped
-- "old" but goes to the store (and the rate) again, and a later W on that subject is a new subject under the caps.
-- At most 40 senders are kept, the oldest dropped with its state. The record is built field by field
-- (item, suffix, who, how, roll, why when not empty, at, ref = the subject, src = "told", from = the sender's roster
-- name or key): src, by, id and from are never read from the message, and the store cleans who and why. One
-- ns.Loot.Record: nil -> "refused <why>", "kept" ->
-- "kept". Recorded or kept, the line "<who> got <item> (<label> <roll>)" is printed locally with ns.Say (escaped
-- parts, never a chat send) and shown on the popup while it shows the same by, session and n.

local M = ns.M
local K = M.Kit
local C, T = K.Tokens.colour, K.Tokens.text -- a text role is read in a function only (made on the first read)
local call = M.Compat.call
local WIDTH, HEIGHT, PAD, BW, SW = 300, 146, 10, 89, 70 -- BW: three range buttons across; SW: In chat, Pass, Close
local AHEAD = 300 -- an O may close at most this many seconds ahead
local SENDERS = 40 -- senders kept by the readers
local COUNCIL_LINE = "Council item: the council decides."
local NAMED_LINE = "Named item: the loot master assigns it."
local ROLL_LINE = "Your roll goes in chat as a normal /roll."
local RANGES = { { 100, "100 Main spec" }, { 99, "99 Off spec" }, { 98, "98 Disenchant" } }
local SPEC_TEXT = { m = "main spec", o = "off spec" } -- the wish suffix and the council view's rows

-- ---------- counts and shared reads ----------

local counts = { O = {}, W = {}, L = {} }
local function count(kind, why) counts[kind][why] = (counts[kind][why] or 0) + 1 end

function ns.SessionCounts()
  local out = { O = {}, W = {}, L = {} }
  for kind, t in pairs(counts) do
    for why, n in pairs(t) do out[kind][why] = n end
  end
  return out
end

local function now()
  local t = call("GetServerTime")
  return type(t) == "number" and t or 0
end

local function fighting()
  local v = call("InCombatLockdown")
  return v ~= false
end

local function finite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end

local function esc(s) return ns.Escape(tostring(s or "")) end

-- A handler body under M.Safe: a throw is recorded under the module, never a script error.
local function safe(fn) return function(...) M.Safe(fn, ...) end end

-- true only when the sender exactly leads my raid (leader or assistant); a throw counts as no.
local function leads(from)
  local good, v = pcall(ns.LeadsMyRaid, from)
  return good and v == true
end

-- The checks both readers make first -> the why of a drop, or nil.
local function refused(from)
  if M.Demo() then return "demo" end
  if ns.GroupKind() ~= "raid" then return "group" end
  if not leads(from) then return "sender" end
end

-- ---------- the popup ----------

local f -- the popup
local cv, drawView, viewTime -- the council member's view (built at first use), its draw and its time line (below build)
local current -- { msg, key, told, council, since } while shown
local held -- { msg, key }: the O held back in a fight
local redrawHeld = false
local clicked, passed = {}, {} -- [key] = the range clicked; [key] = true

local function keyOf(msg) return tostring(msg.by) .. " " .. tostring(msg.session) .. "." .. tostring(msg.n) end

local function mine(list)
  local me = ns.MyKey()
  if type(me) ~= "string" then return false end
  for _, k in ipairs(type(list) == "table" and list or {}) do
    if k == me then return true end
  end
  return false
end

local function offers(ranges, hi)
  for _, r in ipairs(ranges) do
    if r == hi then return true end
  end
  return false
end

-- key -> the raid roster's display name, read once per draw; empty when the roster is unknown or throws. In demo
-- the made-up raid's (DemoRaid.Roster).
local function rosterNames()
  local names = {}
  local good, roster = pcall(M.Demo() and type(ns.DemoRaid) == "table" and ns.DemoRaid.Roster or ns.RaidRoster)
  if not good or type(roster) ~= "table" then return names end
  for _, r in ipairs(roster) do
    if type(r) == "table" and type(r.key) == "string" and type(r.name) == "string" then names[r.key] = r.name end
  end
  return names
end

-- The item name's colour (LootView's rule, own copy): what C_Item.GetItemQualityColor answers when that is three
-- numbers, else 0 Poor grey, 2 Uncommon green, 3 and up gold, anything else ns.WHITE.
local function itemColour(fs, q)
  if type(q) == "number" then
    local r, g, b = call("C_Item.GetItemQualityColor", q)
    if type(r) == "number" and type(g) == "number" and type(b) == "number" then
      fs:SetTextColor(r, g, b)
      return
    end
  end
  local col = q == 0 and C.grey or q == 2 and C.green or (type(q) == "number" and q >= 3) and C.gold or ns.WHITE
  fs:SetTextColor(col[1], col[2], col[3])
end

-- " · on your BiS list (main spec)" / " (off spec)" when ns.WishMine() holds this item at spec m / o, else "" (a
-- missing WishMine, a throw or another shape counts as none).
local function wishSuffix(item)
  if type(ns.WishMine) ~= "function" then return "" end
  local good, list = pcall(ns.WishMine)
  local items = good and type(list) == "table" and list.items
  for _, w in ipairs(type(items) == "table" and items or {}) do
    if type(w) == "table" and w.id == item and SPEC_TEXT[w.spec] then
      return " \194\183 on your BiS list (" .. SPEC_TEXT[w.spec] .. ")"
    end
  end
  return ""
end

-- True when ns.WishMine() holds item at spec m and not has (219-1, d190: the BIS tag by the main-spec button); a
-- missing WishMine, a throw or another shape counts as no.
local function mineBis(item)
  if type(ns.WishMine) ~= "function" then return false end
  local good, list = pcall(ns.WishMine)
  local items = good and type(list) == "table" and list.items
  for _, w in ipairs(type(items) == "table" and items or {}) do
    if type(w) == "table" and w.id == item and w.spec == "m" and w.has ~= true then return true end
  end
  return false
end

local function popupTime(o)
  local left = math.max(0, o.closes - now())
  f.time:SetText(string.format("%d:%02d", math.floor(left / 60), left % 60))
end

local function draw(cur)
  if cur.council then return drawView(cur) end
  local o = cur.msg
  local info = ns.Items.Info(o.item)
  local name = type(info) == "table" and type(info.name) == "string" and info.name or ("item #" .. tostring(o.item))
  local names = rosterNames()
  itemColour(f.item, type(info) == "table" and info.quality or nil)
  popupTime(o)
  local canRoll, notice = false, ""
  if o.kind == "R" then
    canRoll = true
  elseif o.kind == "S" then
    if mine(o.reservers) then
      canRoll = true
    else
      local out = {}
      for i, k in ipairs(o.reservers) do out[i] = esc(names[k] or k) end
      notice = "Reserved: " .. table.concat(out, ", ")
    end
  elseif o.kind == "C" then
    notice = COUNCIL_LINE
  else
    notice = NAMED_LINE
  end
  f.item:SetText(esc(name))
  f.by:SetText("Run by " .. esc(names[o.by] or o.by) .. wishSuffix(o.item))
  f.notice:SetText(notice)
  f.told:SetText(cur.told or "")
  local done = clicked[cur.key]
  for _, b in ipairs(f.rolls) do
    if canRoll and offers(o.ranges, b.hi) then b:Show() else b:Hide() end
    if done then b:Disable() else b:Enable() end
  end
  f.bis:SetShown(canRoll and offers(o.ranges, 100) and mineBis(o.item))
  if canRoll then
    f.pass:Show()
    f.close:Hide()
  else
    f.pass:Hide()
    f.close:Show()
  end
  if canRoll and done then f.chat:Show() else f.chat:Hide() end
  if canRoll and not done then f.rollLine:Show() else f.rollLine:Hide() end
end

-- The saved place (finite numbers only), else the default; read on each open from hidden.
local function place()
  local s = ns.DB().session
  local p = type(s) == "table" and s.popup
  f:ClearAllPoints()
  if type(p) == "table" and finite(p.x) and finite(p.y) then
    f:SetPoint("TOPLEFT", nil, "BOTTOMLEFT", p.x, p.y)
  else
    f:SetPoint("TOP", 0, -160)
  end
end

local function hide()
  current, redrawHeld = nil, false
  f:Hide()
  if cv then cv:Hide() end
end

-- Redraws the shown popup, or holds the redraw until the fight ends.
local function redrawSoon()
  if fighting() then redrawHeld = true else draw(current) end
end

-- since: when onOpen kept the O (the council view's told line takes W's from then on).
local function open(msg, key, since)
  local cur = { msg = msg, key = key, since = since }
  if msg.kind == "C" and mine(msg.council) then cur.council = true end
  draw(cur)
  current = cur
  if cur.council then
    f:Hide()
    cv:Show()
    local function tick() -- the time left, redrawn each second while shown with time left
      if current ~= cur or not cv:IsShown() or msg.closes <= now() then return end
      if fighting() then redrawHeld = true else viewTime(msg) end -- the time line only; the rows stay as built
      M.After(1, safe(tick))
    end
    M.After(1, safe(tick))
  else
    if cv then cv:Hide() end
    if not f:IsShown() then place() end
    f:Show()
    local function tick() -- the countdown, redrawn each second while shown with time left
      if current ~= cur or not f:IsShown() or msg.closes <= now() then return end
      if fighting() then redrawHeld = true else popupTime(msg) end
      M.After(1, safe(tick))
    end
    M.After(1, safe(tick))
  end
  M.After(math.max(msg.closes - now(), 0), function()
    if current == cur then
      if cur.council then redrawSoon() else hide() end
    end
  end)
end

-- The combat gate for the module's own changes: an O to show.
local function want(msg, key, since)
  if fighting() then
    held = { msg = msg, key = key, since = since }
    return
  end
  open(msg, key, since)
end

local function afterFight()
  if fighting() then return end
  local h = held
  held = nil
  if h then
    redrawHeld = false
    if h.msg.closes > now() then open(h.msg, h.key, h.since) else count("O", "late") end
  elseif redrawHeld then
    redrawHeld = false
    if current then draw(current) end
  end
end

local function itemLoaded(id)
  if current and current.msg.item == id then redrawSoon() end
end

-- The one roll seam, called only from a range button's click. In demo the roll is made up (DemoRaid.MyRoll): no
-- /roll, which in a real group goes to the group's chat.
local function rollFor(hi)
  if current and current.msg.session == "demo" then
    if type(ns.DemoRaid) == "table" then ns.DemoRaid.MyRoll(hi) end
    return
  end
  local ok = M.Compat.Try("RandomRoll", 1, hi)
  if ok ~= true then ns.OpenChat("/roll " .. hi) end
end

local function onRoll(self)
  local cur = current
  if not cur or clicked[cur.key] then return end
  local hi = self.hi
  clicked[cur.key] = hi
  rollFor(hi)
  draw(cur)
end

local function onChat()
  if current and current.msg.session == "demo" then return end
  local hi = current and clicked[current.key]
  if hi then ns.OpenChat("/roll " .. hi) end
end

local function onPass()
  if current then passed[current.key] = true end
  hide()
end

local function onDragStop(self)
  self:StopMovingOrSizing()
  local x, y = self:GetLeft(), self:GetTop()
  if finite(x) and finite(y) then
    local db = ns.DB()
    if type(db.session) ~= "table" then db.session = {} end
    db.session.popup = { x = x, y = y }
  end
end

-- One movable window (the roll popup and the council member's window): clamped, a left-button drag, onStop on release.
-- The kit has no drag piece at API 11, so both windows share this one helper (the guard test counts one per file).
local function movable(w, onStop)
  w:SetClampedToScreen(true)
  w:EnableMouse(true)
  w:SetMovable(true)
  w:RegisterForDrag("LeftButton")
  w:SetScript("OnDragStart", safe(function(self) self:StartMoving() end))
  w:SetScript("OnDragStop", safe(onStop))
end

local function build()
  f = CreateFrame("Frame", nil, UIParent)
  f:Hide()
  f:SetSize(WIDTH, HEIGHT)
  f:SetFrameStrata("MEDIUM")
  movable(f, onDragStop)
  local bg = f:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(C.panel[1], C.panel[2], C.panel[3], C.panel[4])
  f.item = ns.Label(f, T.normal)
  f.item:SetPoint("TOPLEFT", PAD, -PAD)
  f.item:SetWidth(WIDTH - 2 * PAD - 44)
  f.time = ns.Label(f, T.highlight)
  f.time:SetPoint("TOPRIGHT", -PAD, -PAD)
  f.time:SetWidth(34)
  f.time:SetJustifyH("RIGHT")
  f.by = ns.Label(f, T.highlightSmall)
  f.by:SetPoint("TOPLEFT", PAD, -PAD - 20)
  f.by:SetWidth(WIDTH - 2 * PAD)
  f.notice = ns.Label(f, T.highlightSmall)
  f.notice:SetPoint("TOPLEFT", PAD, -PAD - 38)
  f.notice:SetWidth(WIDTH - 2 * PAD)
  f.told = ns.Label(f, T.highlightSmall)
  f.told:SetPoint("BOTTOMLEFT", PAD, PAD + 30)
  f.told:SetWidth(WIDTH - 2 * PAD)
  f.rolls = {}
  for i, r in ipairs(RANGES) do
    local b = K.Button(f, r[2], BW)
    b.hi = r[1]
    b:SetPoint("TOPLEFT", PAD + (i - 1) * (BW + 6), -PAD - 60)
    b:SetScript("OnClick", safe(onRoll))
    f.rolls[i] = b
  end
  -- "BIS" just above the 100 button's right end, in the notice line's empty space (no notice while a roll is offered)
  f.bis = ns.Label(f, T.highlightSmall)
  f.bis:SetPoint("BOTTOMRIGHT", f.rolls[1], "TOPRIGHT", 0, 2)
  f.bis:SetText("BIS")
  f.bis:SetTextColor(C.gold[1], C.gold[2], C.gold[3])
  f.bis:Hide()
  f.rollLine = ns.Label(f, T.highlightSmall)
  f.rollLine:SetPoint("BOTTOMLEFT", PAD, PAD + 4)
  f.rollLine:SetWidth(WIDTH - 2 * PAD - SW - 6)
  f.rollLine:SetText(ROLL_LINE)
  f.chat = K.Button(f, "In chat", SW)
  f.chat:SetPoint("BOTTOMLEFT", PAD, PAD)
  f.chat:SetScript("OnClick", safe(onChat))
  f.pass = K.Button(f, "Pass", SW)
  f.pass:SetPoint("BOTTOMRIGHT", -PAD, PAD)
  f.pass:SetScript("OnClick", safe(onPass))
  f.close = K.Button(f, "Close", SW)
  f.close:SetPoint("BOTTOMRIGHT", -PAD, PAD)
  f.close:SetScript("OnClick", safe(onPass)) -- Close marks the item passed, as Pass does
end

function ns.RollPopupFrame() return f end

-- ---------- the council member's view ----------

local CV_WIDTH, CV_HEIGHT, CV_ROWS = 440, 330, 10

local function itemName(id)
  local info = ns.Items.Info(id)
  return type(info) == "table" and type(info.name) == "string" and info.name or ("item #" .. tostring(id))
end

-- The first event of ns.View().events that ns.Tonight calls tonight, or nil (date read at call time).
local function tonightEvent()
  local view = ns.View()
  local t = now()
  for _, ev in ipairs(type(view) == "table" and type(view.events) == "table" and view.events or {}) do
    if type(ev) == "table" and ns.Tonight(ev, t, date) then return ev end
  end
end

-- The first pull's time of tonight's raid, or nil.
local function firstPull()
  local ev = tonightEvent()
  local PR = ns.PullRules
  if ev == nil or type(PR) ~= "table" or type(PR.ForRaid) ~= "function" or type(ns.PullList) ~= "function" then
    return nil
  end
  local good, p = pcall(function() return PR.ForRaid(ns.PullList(), ev, ns.View().events)[1] end)
  return good and type(p) == "table" and type(p.at) == "number" and p.at or nil
end

-- The view's rows: RR.CouncilRows over ns.Wants cut to the raid roster (names: key -> display name).
local function viewRows(o, names)
  local guild, last = {}, {}
  local loot = ns.Loot
  for k, name in pairs(names) do
    local g = type(ns.Member) == "function" and ns.Member(name) or nil
    if type(g) == "table" then guild[k] = { class = g.class } end
    local l = type(loot) == "table" and type(loot.LastCouncil) == "function" and loot.LastCouncil(k) or nil
    if type(l) == "table" then last[k] = l end
  end
  local wants = type(ns.Wants) == "function" and ns.Wants(o.item) or {}
  return ns.RollRules.CouncilRows(wants, { raid = names, guild = guild, standing = {}, firstPull = firstPull(),
    council = o.council, last = last })
end

local function rowText(r)
  local parts = { esc(r.name) }
  if r.class ~= "" then parts[#parts + 1] = esc(r.class) end
  if r.position then parts[#parts + 1] = "#" .. r.position end
  if SPEC_TEXT[r.spec] then parts[#parts + 1] = SPEC_TEXT[r.spec] end
  if r.has then parts[#parts + 1] = "has it" end
  if r.late then parts[#parts + 1] = "changed after the first pull" end
  local item = r.last and type(r.last.item) == "number" and r.last.item or nil
  parts[#parts + 1] = "last council item: " .. (item and esc(itemName(item)) or "never")
    .. (item and r.last.src == "told" and " (told)" or "")
  if r.sitsOut then parts[#parts + 1] = "sits out" end
  if r.grey then parts[#parts + 1] = esc(r.grey) end
  return table.concat(parts, ", ")
end

local function buildView()
  cv = CreateFrame("Frame", nil, UIParent)
  cv:Hide()
  cv:SetSize(CV_WIDTH, CV_HEIGHT)
  cv:SetFrameStrata("MEDIUM")
  movable(cv, function(self) self:StopMovingOrSizing() end)
  cv:SetPoint("TOP", 0, -160)
  local bg = cv:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(C.panel[1], C.panel[2], C.panel[3], C.panel[4])
  local w = CV_WIDTH - 2 * PAD
  cv.item = ns.Label(cv, T.normal)
  cv.item:SetPoint("TOPLEFT", PAD, -PAD)
  cv.item:SetWidth(w)
  cv.by = ns.Label(cv, T.highlightSmall)
  cv.by:SetPoint("TOPLEFT", PAD, -PAD - 20)
  cv.by:SetWidth(w)
  cv.time = ns.Label(cv, T.highlightSmall)
  cv.time:SetPoint("TOPLEFT", PAD, -PAD - 38)
  cv.time:SetWidth(w)
  cv.rows = {}
  local above = cv.time
  for i = 1, CV_ROWS do
    local r = ns.Label(cv, T.highlightSmall)
    r:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -4)
    r:SetWidth(w)
    r:SetHeight(14) -- one line per row, so ten rows never reach the told line
    local wrap, lines = rawget(r, "SetWordWrap") or r.SetWordWrap, rawget(r, "SetMaxLines") or r.SetMaxLines
    if type(wrap) == "function" then r:SetWordWrap(false) end
    if type(lines) == "function" then r:SetMaxLines(1) end
    cv.rows[i] = r
    above = r
  end
  cv.more = ns.Label(cv, T.highlightSmall)
  cv.more:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -4)
  cv.more:SetWidth(w)
  cv.told = ns.Label(cv, T.highlightSmall)
  cv.told:SetPoint("BOTTOMLEFT", PAD, PAD + 30)
  cv.told:SetWidth(w)
  cv.close = K.Button(cv, "Close", BW)
  cv.close:SetPoint("BOTTOMRIGHT", -PAD, PAD)
  cv.close:SetScript("OnClick", safe(onPass)) -- Close marks the item passed, as the popup's Close does
end

viewTime = function(o)
  local left = o.closes - now()
  if left > 0 then
    cv.time:SetText(string.format("Council decides. Time left: %d:%02d", math.floor(left / 60), left % 60))
  else
    cv.time:SetText("Council decides. Time is up.")
  end
end

drawView = function(cur)
  if not cv then buildView() end
  local o = cur.msg
  local names = rosterNames()
  cv.item:SetText(esc(itemName(o.item)))
  cv.by:SetText("Run by " .. esc(names[o.by] or o.by))
  viewTime(o)
  cur.rows = cur.rows or viewRows(o, names) -- built on open and on a told W, never by the tick
  local rows = cur.rows
  for i, fs in ipairs(cv.rows) do
    local r = rows[i]
    if r then
      fs:SetFontObject(r.grey and T.disable or T.highlightSmall)
      fs:SetText(rowText(r))
      fs:Show()
    else
      fs:SetText("")
      fs:Hide()
    end
  end
  if #rows == 0 then
    cv.more:SetText("No BiS list for this item in the raid.")
  elseif #rows > CV_ROWS then
    cv.more:SetText("and " .. (#rows - CV_ROWS) .. " more")
  else
    cv.more:SetText("")
  end
  cv.told:SetText(cur.told or "")
end

function ns.CouncilViewFrame() return cv end

-- ---------- the O reader ----------

local lastO, lastOrder = {}, {} -- [by] = { session, n, closes }; the senders in the order first kept

local function older(msg, l)
  if msg.session ~= l.session then return msg.session < l.session end
  if msg.n ~= l.n then return msg.n < l.n end
  return msg.closes <= l.closes
end

local function keepO(msg)
  if not lastO[msg.by] then
    lastOrder[#lastOrder + 1] = msg.by
    if #lastOrder > SENDERS then lastO[table.remove(lastOrder, 1)] = nil end
  end
  lastO[msg.by] = { session = msg.session, n = msg.n, closes = msg.closes }
end

local function onOpen(msg, from)
  if type(msg) ~= "table" then return end
  local no = refused(from)
  if no then return count("O", no) end
  local t = now()
  if msg.closes <= t then return count("O", "late") end
  if msg.closes > t + AHEAD then return count("O", "far") end
  local l = lastO[msg.by]
  if l and older(msg, l) then return count("O", "old") end
  local key = keyOf(msg)
  if passed[key] then return count("O", "passed") end
  keepO(msg)
  want(msg, key, t)
end

-- In demo only: the loot window's own O for its open demo roll (LootWindow.lua) shows the popup, no reader checks and
-- nothing sent. Each call takes a new demo n, so a roll-off can be clicked again; the session "demo" is never a real
-- O's (a number), so these keys never mark a real roll. Demo off hides a demo popup and forgets its keys.
local demoN = 0
function ns.DemoRollPopup(o)
  if not M.Demo() or type(o) ~= "table" then return end
  local msg = {}
  for k, v in pairs(o) do msg[k] = v end
  demoN = demoN + 1
  msg.session, msg.n = "demo", demoN
  want(msg, keyOf(msg), now())
end

M.On("demo", function()
  for _, t in ipairs({ clicked, passed }) do
    for k in pairs(t) do if string.find(k, " demo.", 1, true) then t[k] = nil end end
  end
  if held and held.msg.session == "demo" then held = nil end
  if current and current.msg.session == "demo" then hide() end
end)

-- ---------- the W reader ----------

local RATE, WINDOW, SUBJECTS = 30, 60, 150 -- acted on per sender per WINDOW s; new subjects per sender per login
local TOTAL = 200 -- new told subjects per login across all senders (the store holds 500 records in all)
local wNew = 0 -- new told subjects acted on this login
local LABELS = { ms = "main spec", os = "off spec", de = "disenchant", sr = "soft reserve", council = "council" }
local wSenders, wOrder = {}, {} -- [from] = { times = { t, ... }, subjects = { [subject] = version }, n }; first-kept order

local function wState(from)
  local s = wSenders[from]
  if s then return s end
  s = { times = {}, subjects = {}, n = 0 }
  wSenders[from] = s
  wOrder[#wOrder + 1] = from
  if #wOrder > SENDERS then wSenders[table.remove(wOrder, 1)] = nil end
  return s
end

-- The times still inside the window (older ones dropped).
local function recent(s, t)
  local keep = {}
  for _, x in ipairs(s.times) do
    if x > t - WINDOW then keep[#keep + 1] = x end
  end
  s.times = keep
  return #keep
end

-- "<who> got <item> (<label> <roll>)" from escaped parts; the bank and an unknown how have their own forms.
local function gotLine(msg)
  local info = ns.Items.Info(msg.item)
  local item = esc(type(info) == "table" and type(info.name) == "string" and info.name or ("item #" .. tostring(msg.item)))
  if msg.how == "bank" then return "the guild bank got " .. item end
  local line = esc(msg.who) .. " got " .. item
  local label = LABELS[msg.how]
  if not label then return line end
  if type(msg.roll) == "number" then label = label .. " " .. tostring(msg.roll) end
  return line .. " (" .. label .. ")"
end

local function showTold(msg, line)
  local cur = current
  if not cur or cur.msg.by ~= msg.by then return end
  if cur.council then -- a W's (session, n) never pairs with the O's: by, item, suffix and a time from the opening on
    if cur.msg.item ~= msg.item or cur.msg.suffix ~= msg.suffix or type(msg.at) ~= "number" or msg.at < cur.since then
      return
    end
  elseif cur.msg.session ~= msg.session or cur.msg.n ~= msg.n then
    return
  end
  cur.told = line
  cur.rows = nil -- a told W rebuilds the council view's rows once
  redrawSoon()
end

local function onWon(msg, from)
  if type(msg) ~= "table" then return end
  local no = refused(from)
  if no then return count("W", no) end
  if msg.by == ns.MyKey() then return count("W", "own") end
  local t = now()
  local s = wSenders[from]
  if s and recent(s, t) >= RATE then return count("W", "rate") end
  local subject, version = ns.SessionWire.Subject(msg)
  if type(subject) ~= "string" or type(version) ~= "number" then return count("W", "subject") end
  local last = s and s.subjects[subject]
  if last and version <= last then return count("W", "old") end
  if not last and (wNew >= TOTAL or (s and s.n >= SUBJECTS)) then return count("W", "cap") end
  -- handed to the store: the time and the subject are kept only now
  s = wState(from)
  s.times[#s.times + 1] = t
  -- the record, field by field: src, by, id and from are never read from the message. from is who gave the drop out:
  -- the sender's raid roster name, else its key, so the store folds my sighting of the loot master's pick-up in
  local rec = { item = msg.item, who = msg.who, how = msg.how, roll = msg.roll, at = msg.at, ref = subject,
    src = "told", from = rosterNames()[from] or from }
  if msg.suffix ~= nil then rec.suffix = msg.suffix end
  if type(msg.why) == "string" and msg.why ~= "" then rec.why = msg.why end
  local id, why = ns.Loot.Record(rec)
  if id == nil then return count("W", "refused " .. tostring(why)) end
  s.subjects[subject] = version -- known only once the store took it
  if not last then -- a new subject is spent only once the store took it
    s.n = s.n + 1
    wNew = wNew + 1
  end
  if why == "kept" then count("W", "kept") end
  local line = gotLine(msg)
  ns.Say("Raids: " .. line)
  showTold(msg, line)
end

-- ---------- the L reader (a reserve list) and ns.YouReserves ----------

-- The saved night for a raid id, read straight from the DB (never ns.Night, so a read makes no night), or nil.
local function savedNight(id)
  local all = ns.DB().nights
  local n = type(all) == "table" and all[id] or nil
  return type(n) == "table" and n or nil
end

-- true when this client holds an event whose id (as a string) is id.
local function holds(id)
  local view = ns.View()
  for _, ev in ipairs(type(view) == "table" and type(view.events) == "table" and view.events or {}) do
    if type(ev) == "table" and tostring(ev.id) == id then return true end
  end
  return false
end

local mineSaid = {} -- [sender] = true once its "Yours is kept." line was said this login

local function onReserves(msg, from)
  if type(msg) ~= "table" or type(msg.event) ~= "string" or type(msg.at) ~= "number" then return count("L", "bad") end
  local no = refused(from)
  if no then return count("L", no) end
  if not holds(msg.event) then return count("L", "raid") end
  if msg.at > now() + AHEAD then return count("L", "far") end
  local n = savedNight(msg.event)
  local res = n and n.reserves
  local me = ns.MyKey()
  if type(res) == "table" and type(me) == "string" and res.by == me and from ~= me then
    local good, lead = pcall(ns.Leads, "player")
    if good and lead == true then -- the loot master's own list is kept against another leader's L
      if not mineSaid[from] then
        mineSaid[from] = true
        ns.Say("Raids: " .. esc(rosterNames()[from] or from) .. " sent a reserve list for this raid. Yours is kept.")
      end
      return count("L", "mine")
    end
  end
  if type(res) == "table" and type(res.at) == "number" and res.at >= msg.at then return count("L", "old") end
  local night = ns.Night(msg.event)
  if type(night) ~= "table" then return count("L", "night") end
  night.reserves = { by = msg.by, at = msg.at, rows = msg.rows }
  count("L", "kept")
end

function ns.YouReserves(ev)
  if M.Demo() or type(ev) ~= "table" or ev.id == nil then return nil end
  local n = savedNight(tostring(ev.id))
  local res = n and n.reserves
  local me = ns.MyKey()
  if type(res) ~= "table" or type(res.rows) ~= "table" or type(me) ~= "string" then return nil end
  local out = {}
  for _, r in ipairs(res.rows) do
    if type(r) == "table" and r.key == me then
      local info = ns.Items.Info(r.item)
      out[#out + 1] = type(info) == "table" and type(info.name) == "string" and info.name or ("item #" .. tostring(r.item))
    end
  end
  if #out == 0 then return nil end
  return "Reserved: " .. table.concat(out, ", ")
end

function ns.ReserveSlash()
  if M.Demo() then
    ns.Say("Raids: no reserve list for tonight yet.")
    return
  end
  local ev = tonightEvent()
  if ev == nil or ev.id == nil then
    ns.Say("Raids: no raid tonight.")
    return
  end
  local n = savedNight(tostring(ev.id))
  local res = n and n.reserves
  if type(res) ~= "table" or type(res.rows) ~= "table" then
    ns.Say("Raids: no reserve list for tonight yet.")
    return
  end
  local line = ns.YouReserves(ev)
  ns.Say("Raids: " .. (line or "you have no reserve tonight."))
end

-- ---------- wiring at load ----------

build()
ns.AfterCombat(afterFight)
if type(ns.Items) == "table" and type(ns.Items.OnLoad) == "function" then ns.Items.OnLoad(itemLoaded) end
local entries = type(ns.RaidsR) == "table" and ns.RaidsR or {}
if type(entries.O) == "table" then entries.O.handle = onOpen end
if type(entries.W) == "table" then entries.W.handle = onWon end
if type(entries.L) == "table" then entries.L.handle = onReserves end
