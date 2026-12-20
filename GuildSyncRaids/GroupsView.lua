local _, ns = ...
if not ns.M then return end

-- The Groups tab of the chosen raid and the lineup drawing the roster card shares (ticket 56 stages B and C).
-- ns.DrawLineup draws a lineup's groups of five on a pane on card.body (built on the
-- first draw and kept on the card, the ns.DrawPulls shape) and answers its height; ns.DrawGroups(card, ev, L, top, view) is
-- the tab's draw (view is passed by RaidView and not read) and
-- leaves the rest of the card under the lineup to ns.DrawInvites (#57) when that is a function. Every name from another
-- player goes through ns.Escape; colours are set with SetTextColor, never as an inline code. Nothing is saved or sent.
-- ns.RosterPeople() is the one read of the guild's people (d124): the guild rows, whether the list is whole, and a
-- member's level. A seat whose person is not a level-60 guild member keeps its place and gets a leading "* "
-- (opts.marked, RosterRules' R.Mark).
-- In the editor a seat is also a drag source and a drop target (d125): opts.drag = { start, stop, cancel } is the
-- editor's drag (RosterEdit.lua), and ns.LineupTargets(card) lists where a drop can land. Without opts.drag a seat starts no
-- drag, so the Groups tab and a held roster's card are as before.
-- The editor's look (d126, the approved mockup) is the edit mode with a few more opts, all optional: seatH (taller
-- seat rows), onRole(place, field) (the role letter and the off-spec letter become buttons; a click cycles them),
-- count and classes (the two lines under the grid), below (room under them for the editor's own bar). Outside the
-- edit mode nothing changes: the Groups tab and a held roster's card keep their heights.

local M = ns.M
local K = M.Kit
local C, T = K.Tokens.colour, K.Tokens.text -- a text role is read in a function only (made on the first read)
local COL_GAP, HEAD_H, SEAT_H, BAND_GAP, LINE_H, MARK_W = 6, 12, 12, 4, 12, 16
local GROUP_H = HEAD_H + 5 * SEAT_H
local TAIL_H = 4 + 3 * LINE_H                         -- count line, reserve line, saved-by line
local RES_COLS, RES_ROWS = 5, 4 -- the editor's reserve: 20 names
local MAX_GROUPS = 8 -- a 40-player lineup; a hand-edited one with more draws its first 8
local R = ns.RosterRules
local MARKS = R.ROLE_WORD -- the role letters a seat shows

local function esc(s) return ns.Escape(tostring(s or "")) end
local function color(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end

local function at(f, x, y)
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", x, y)
end

-- ---------- the guild's people (d124) ----------

-- The levels read so far. A level at or above R.MIN_LEVEL is kept while its member stays on the guild list (a level
-- never drops): top[key] = level. A lower one, or none, is kept for LOW_KEEP seconds, so a member who reaches the
-- level is offered within that time: low[key] = { level = n | false, at = server time }. The demo keeps none.
local LOW_KEEP = 600
local kept = { serial = nil, top = {}, low = {} }

local function now()
  local t = M.Compat.call("GetServerTime") -- a local first: the call may answer no value
  return tonumber(t) or 0
end

-- The level of guild member key from the hub: GuildSync.Comm.Person(key).chars holds the asked key's own row with
-- its level (addon/API.md). The hub's roster row carries no level; this is one hub read per member. Answers the
-- level or nil, then whether the hub has that read at all.
local function hubLevel(key)
  local read = type(GuildSync) == "table" and type(GuildSync.Comm) == "table" and GuildSync.Comm.Person
  if type(read) ~= "function" then return nil, false end
  local person = read(key) -- a local first: the read may answer no value
  if type(person) == "table" and type(person.chars) == "table" then
    for _, ch in ipairs(person.chars) do
      if type(ch) == "table" and ch.key == key and type(ch.level) == "number" then return ch.level, true end
    end
  end
  return nil, true
end

-- { keyFn, rows, ready, level(key), marked(seat) }: RosterRules' context for who may be added. rows are the guild
-- rows by key (ns.Roster's answer, not written to here), ready is true once the guild list is read whole. level(key)
-- is the row's own level when the hub's row carries one, R.MIN_LEVEL for every made-up member in the demo, else the
-- hub read above, remembered as said at `kept`. marked(seat) is R.Mark over this context.
function ns.RosterPeople()
  local rows, partial, serial, known = ns.Roster()
  rows = type(rows) == "table" and rows or {}
  local isDemo = type(ns.DemoData) == "function" and ns.DemoData() ~= nil
  local t = now()
  if not isDemo and kept.serial ~= serial then
    -- a new guild list: forget everyone who left it, and every low answer that is too old
    local top, low = {}, {}
    for key, level in pairs(kept.top) do if rows[key] then top[key] = level end end
    for key, e in pairs(kept.low) do if rows[key] and t - e.at < LOW_KEEP then low[key] = e end end
    kept = { serial = serial, top = top, low = low }
  end
  local P = { keyFn = ns.Key, rows = rows, ready = (known and not partial) and true or false }
  function P.level(key)
    local row = key ~= nil and rows[key] or nil
    if type(row) ~= "table" then return nil end
    if type(row.level) == "number" then return row.level end
    if isDemo then return R.MIN_LEVEL end
    if kept.top[key] then return kept.top[key] end
    local e = kept.low[key]
    if e and t - e.at < LOW_KEEP then return e.level or nil end
    local level, could = hubLevel(key)
    if level and level >= R.MIN_LEVEL then
      kept.top[key] = level
    elseif could then
      kept.low[key] = { level = level or false, at = t }
    end
    return level
  end
  function P.marked(seat) return R.Mark(seat, P) end
  return P
end

-- The lineup's measures. Read mode: the grid, then TAIL_H. Edit mode (o = { seatH, below }, both optional): the grid
-- with seat rows seatH high, then at yCount the count line, at yClasses the class counts, at yBelow the caller's own
-- room (below px), at yReserve the reserve head and RES_ROWS rows of RES_COLS names.
function ns.GroupsLayout(groups, IW, edit, o)
  local n = math.max(1, tonumber(groups) or 1)
  local cols = math.min(n, 4)
  local bands = math.ceil(n / cols)
  local colW = math.floor((IW - (cols - 1) * COL_GAP) / cols)
  if not edit then
    local gridH = bands * GROUP_H + (bands - 1) * BAND_GAP
    return { cols = cols, colW = colW, bands = bands, gridH = gridH, h = gridH + TAIL_H, seatH = SEAT_H, groupH = GROUP_H }
  end
  o = type(o) == "table" and o or {}
  local seatH = math.max(SEAT_H, math.floor(tonumber(o.seatH) or SEAT_H))
  local groupH = HEAD_H + 5 * seatH
  local gridH = bands * groupH + (bands - 1) * BAND_GAP
  local yCount = gridH + 4
  local yBelow = yCount + 2 * LINE_H
  local yReserve = yBelow + math.max(0, math.floor(tonumber(o.below) or 0)) + 2
  return { cols = cols, colW = colW, bands = bands, gridH = gridH, seatH = seatH, groupH = groupH, yCount = yCount,
    yClasses = yCount + LINE_H, yBelow = yBelow, yReserve = yReserve, h = yReserve + LINE_H + RES_ROWS * LINE_H }
end

local function line(parent, font)
  local fs = ns.Label(parent, font)
  fs:SetWordWrap(false)
  fs:SetHeight(LINE_H)
  return fs
end

local function build(card)
  local V = { seats = {}, heads = {} }
  card.groupsView = V
  V.pane = CreateFrame("Frame", nil, card.body)
  V.count = line(V.pane, T.highlightSmall)
  V.reserve = line(V.pane, T.highlightSmall)
  V.saved = line(V.pane, T.small)
  color(V.saved, ns.GREY)
  V.resHead = line(V.pane, T.small)
  V.classes = line(V.pane, T.small)
  color(V.classes, ns.GREY)
  V.resHint = line(V.pane, T.small)
  color(V.resHint, ns.GREY)
  -- The reserve as a drop target (edit mode only): a frame over the reserve head and its grid. It takes no mouse
  -- input (IsMouseOver needs none), so the reserve seats under it keep their clicks.
  V.resZone = CreateFrame("Frame", nil, V.pane)
  V.resZone:EnableMouse(false)
  V.resZone:Hide()
  return V
end

-- The i-th seat Button (made on first use): the chosen mark, the name, the main mark and the off-spec mark.
local function seatButton(V, i)
  local b = V.seats[i]
  if b then return b end
  b = CreateFrame("Button", nil, V.pane)
  b.sel = b:CreateTexture(nil, "ARTWORK")
  b.sel:SetAllPoints(b)
  K.Atlas(b.sel, "common-button-list-small-selected", C.active)
  b.sel:Hide()
  b.name = line(b, T.highlightSmall)
  b.main = line(b, T.highlightSmall)
  b.off = line(b, T.small)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetScript("OnClick", function(self, which)
    M.Safe(function()
      -- The release that ends a drag is no click, whether or not the game sends one for it. (Fields a draw may
      -- leave unset are read raw: a frame may answer any unset key.)
      if rawget(self, "dragged") then
        self.dragged = nil
        return
      end
      if self.onSeat then self.onSeat(self.place, self, which) end
    end)
  end)
  b:SetScript("OnMouseDown", function(self)
    self.dragged = nil
    M.Safe(function()
      local drag = rawget(self, "drag")
      if drag and drag.cancel then drag.cancel() end -- a drag whose release never came ends at the next press
    end)
  end)
  -- The drag (d125): only where the caller passed opts.drag on this draw, and only from a seat that holds someone.
  b:SetScript("OnDragStart", function(self)
    M.Safe(function()
      local drag, seat = rawget(self, "drag"), rawget(self, "seat")
      if not (drag and seat) then return end
      self.dragged = true
      drag.start(self, { place = { g = self.place.g, s = self.place.s } }, seat.name)
    end)
  end)
  b:SetScript("OnDragStop", function(self)
    M.Safe(function()
      local drag = rawget(self, "drag")
      if drag then drag.stop() end
    end)
  end)
  V.seats[i] = b
  return b
end

local function headLabel(V, i)
  local h = V.heads[i]
  if h then return h end
  h = line(V.pane, T.small)
  color(h, ns.GREY)
  V.heads[i] = h
  return h
end

-- The class colour of a seat (D10): its guild row's class first (by key, else by name for a draft seat), then
-- A role letter as a button on seat b (made on first use): a click runs the caller's onRole(place, field).
local function letterButton(b, field)
  local l = CreateFrame("Button", nil, b)
  l.field = field
  l.text = line(l, field == "role" and T.highlightSmall or T.small)
  l.text:ClearAllPoints()
  l.text:SetPoint("CENTER", 0, 0)
  K.ListHover(l, "Interface\\QuestFrame\\UI-QuestTitleHighlight")
  l:RegisterForClicks("LeftButtonUp")
  l:SetScript("OnClick", function(self)
    M.Safe(function()
      local fn = rawget(self, "onRole")
      if fn then fn(self.place, self.field) end
    end)
  end)
  return l
end

-- The colour of a main-role letter, from the module's own tokens; not set is grey.
local ROLE_COLOUR = { T = C.tierRaider, H = C.green, D = C.red }

-- seat.class; white without a colour. RAID_CLASS_COLORS is FrameXML (not in the API dataset): read guarded.
local function classColour(fs, rows, seat)
  local key = seat.key or (type(seat.name) == "string" and ns.Key(seat.name)) or nil
  local row = key and rows[key]
  local token = R.Token(row and row.class) or R.Token(seat.class)
  local all = type(RAID_CLASS_COLORS) == "table" and RAID_CLASS_COLORS or nil
  local cc = all and token and all[token]
  if type(cc) == "table" and cc.r then
    fs:SetTextColor(cc.r, cc.g, cc.b)
  else
    color(fs, ns.WHITE)
  end
end

-- fs in the colour of class (a class word or token); white without one. For the editor's guild list.
function ns.ClassText(fs, class)
  local token = R.Token(class)
  local all = type(RAID_CLASS_COLORS) == "table" and RAID_CLASS_COLORS or nil
  local cc = all and token and all[token]
  if type(cc) == "table" and cc.r then fs:SetTextColor(cc.r, cc.g, cc.b) else color(fs, ns.WHITE) end
end

-- One seat at (x, -y) on the pane, colW wide and h high (SEAT_H when not given); seat false or nil is an empty seat.
-- With opts.onRole the main-role letter sits left of the name and the off-spec letter right of it, each a button;
-- plain (a reserve name, which has a fifth of the width) keeps the two letters as text at the right.
local function drawSeat(b, seat, place, x, y, colW, rows, opts, h, plain)
  at(b, x, -y)
  b:SetSize(colW, h or SEAT_H)
  local letters = not plain and opts.onRole ~= nil and type(seat) == "table"
  if rawget(b, "roleBtn") then
    b.roleBtn:SetShown(letters)
    b.offBtn:SetShown(letters)
  end
  if letters then
    if not rawget(b, "roleBtn") then b.roleBtn, b.offBtn = letterButton(b, "role"), letterButton(b, "off") end
    local side = h or SEAT_H
    for _, l in ipairs({ b.roleBtn, b.offBtn }) do
      l.onRole, l.place = opts.onRole, place
      l:SetSize(MARK_W, side)
      l:ClearAllPoints()
      l:Show()
    end
    b.roleBtn:SetPoint("LEFT", b, "LEFT", 0, 0)
    b.offBtn:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    b.roleBtn.text:SetText(MARKS[seat.role] and seat.role or "-")
    color(b.roleBtn.text, ROLE_COLOUR[seat.role] or ns.GREY)
    b.offBtn.text:SetText(MARKS[seat.off] and string.lower(seat.off) or "-")
    color(b.offBtn.text, ns.GREY)
  end
  b.place = place
  b.onSeat = opts.onSeat
  b.drag = opts.drag -- set on every draw: the buttons are reused by draws that pass none
  b.seat = type(seat) == "table" and seat or nil
  b:EnableMouse(opts.onSeat ~= nil)
  local sel = opts.selected
  b.sel:SetShown(type(sel) == "table" and sel.g == place.g and sel.s == place.s)
  b.name:ClearAllPoints()
  if letters then
    b.name:SetPoint("LEFT", b, "LEFT", MARK_W + 2, 0)
    b.name:SetWidth(math.max(1, colW - 2 * MARK_W - 4))
  else
    b.name:SetPoint("LEFT", b, "LEFT", 0, 0)
    b.name:SetWidth(math.max(1, colW - MARK_W - 2))
  end
  at(b.main, colW - MARK_W, 0)
  b.main:SetWidth(MARK_W / 2)
  at(b.off, colW - MARK_W / 2, 0)
  b.off:SetWidth(MARK_W / 2)
  if type(seat) ~= "table" then
    b.name:SetText(ns.Text.OPEN_SEAT)
    color(b.name, ns.GREY)
    b.main:Hide()
    b.off:Hide()
  else
    b.name:SetText((opts.marked and opts.marked(seat) and "* " or "") .. esc(seat.name))
    classColour(b.name, rows, seat)
    if letters then
      b.main:Hide()
      b.off:Hide()
    elseif MARKS[seat.role] then
      b.main:SetText(seat.role)
      color(b.main, ns.WHITE)
    else
      b.main:SetText("-")
      color(b.main, ns.GREY)
    end
    if not letters then
      b.main:Show()
      if MARKS[seat.off] then
        b.off:SetText(string.lower(seat.off))
        color(b.off, ns.GREY)
        b.off:Show()
      else
        b.off:Hide()
      end
    end
  end
  b:Show()
end

-- The lineup's groups at (12, -top) on card.body, then the count line and the reserve (a line, or with opts.edit a head
-- and a grid of seats), then "Saved by" when the lineup has one. Answers the height drawn (ns.GroupsLayout's h).
-- opts.marked(seat), when given, names the seats that get a leading "* " (ns.RosterPeople().marked).
function ns.DrawLineup(card, lineup, L, top, opts)
  local V = rawget(card, "groupsView") or build(card)
  if type(lineup) ~= "table" then
    V.pane:Hide()
    return 0
  end
  opts = opts or {}
  L = L or ns.Layout()
  local rows = opts.rows or {}
  local IW = L.viewW - 24
  local groups = type(lineup.groups) == "table" and lineup.groups or {}
  local nG = math.min(#groups, MAX_GROUPS)
  local G = ns.GroupsLayout(nG, IW, opts.edit, opts)
  at(V.pane, 12, -(top or 0))
  V.pane:SetSize(IW, G.h)
  V.pane:Show()
  local nSeat = 0
  for g = 1, nG do
    local grp = type(groups[g]) == "table" and groups[g] or {}
    local col, band = (g - 1) % G.cols, math.floor((g - 1) / G.cols)
    local x, y = col * (G.colW + COL_GAP), band * (G.groupH + BAND_GAP)
    local h = headLabel(V, g)
    at(h, x, -y)
    h:SetWidth(G.colW)
    local filled = 0
    for s = 1, 5 do if type(grp[s]) == "table" then filled = filled + 1 end end
    h:SetText("Group " .. g .. (opts.edit and ("  " .. filled .. "/5") or ""))
    h:Show()
    for s = 1, 5 do
      nSeat = nSeat + 1
      drawSeat(seatButton(V, nSeat), grp[s], { g = g, s = s }, x, y + HEAD_H + (s - 1) * G.seatH, G.colW, rows, opts,
        G.seatH)
    end
  end
  for i = nG + 1, #V.heads do V.heads[i]:Hide() end
  local y = G.gridH + 4
  at(V.count, 0, -y)
  V.count:SetWidth(IW)
  V.count:SetText(opts.edit and opts.count or R.CountLine(groups))
  V.count:Show()
  y = y + LINE_H
  local reserve = type(lineup.reserve) == "table" and lineup.reserve or {}
  V.resZone:SetShown(opts.edit and opts.drag ~= nil)
  V.classes:SetShown(opts.edit and opts.classes ~= nil)
  V.resHint:SetShown(opts.edit and opts.drag ~= nil and #reserve == 0)
  if opts.edit then
    V.reserve:Hide()
    V.saved:Hide()
    at(V.classes, 0, -G.yClasses)
    V.classes:SetWidth(IW)
    V.classes:SetText(opts.classes or "")
    y = G.yReserve
    at(V.resZone, 0, -y)
    V.resZone:SetSize(IW, LINE_H + RES_ROWS * LINE_H)
    at(V.resHead, 0, -y)
    V.resHead:SetWidth(IW)
    V.resHead:SetText("Reserve (" .. #reserve .. "/" .. R.MAX_RESERVE .. ")")
    V.resHead:Show()
    y = y + LINE_H
    at(V.resHint, 0, -y)
    V.resHint:SetWidth(IW)
    V.resHint:SetText("Drop a name here to keep it on the reserve.")
    local resW = math.floor((IW - (RES_COLS - 1) * COL_GAP) / RES_COLS)
    for i = 1, math.min(#reserve, R.MAX_RESERVE) do
      local seat = reserve[i]
      local col, r = (i - 1) % RES_COLS, math.floor((i - 1) / RES_COLS)
      nSeat = nSeat + 1
      drawSeat(seatButton(V, nSeat), seat, { g = 0, s = i }, col * (resW + COL_GAP), y + r * LINE_H, resW, rows, opts,
        nil, true)
    end
  else
    V.resHead:Hide()
    local names = {}
    for _, seat in ipairs(reserve) do
      names[#names + 1] = (opts.marked and opts.marked(seat) and "* " or "") .. esc(seat.name)
    end
    at(V.reserve, 0, -y)
    V.reserve:SetWidth(IW)
    V.reserve:SetText("Reserve (" .. #reserve .. ")" .. (#names > 0 and (": " .. table.concat(names, ", ")) or ""))
    V.reserve:Show()
    y = y + LINE_H
    if lineup.by then
      at(V.saved, 0, -y)
      V.saved:SetWidth(IW)
      V.saved:SetText("Saved by " .. ns.Who(rows, lineup.by) .. ", " .. ns.When("%a %d %b %H:%M", lineup.at or 0))
      V.saved:Show()
    else
      V.saved:Hide()
    end
  end
  for i = nSeat + 1, #V.seats do
    V.seats[i]:Hide()
    V.seats[i].drag = nil -- a seat this draw did not use is no drag source or target
  end
  return G.h
end

-- Where a drop can land on the lineup card draws in edit mode, in the order a drop is tried: every seat (hidden ones
-- are skipped by the caller's IsVisible), then the reserve as a whole. Each is { frame, to }, to as R.Drop takes it.
function ns.LineupTargets(card)
  local V = rawget(card, "groupsView")
  local out = {}
  if not V then return out end
  for _, b in ipairs(V.seats) do
    if rawget(b, "drag") and type(rawget(b, "place")) == "table" then
      out[#out + 1] = { frame = b, to = { place = { g = b.place.g, s = b.place.s } } }
    end
  end
  out[#out + 1] = { frame = V.resZone, to = "reserve" }
  return out
end

-- The Groups tab (D13): view (the fifth parameter) is the page's view, passed by the caller and not read here. ev nil, or an ev with no lineup, hides the pane and the invites box and returns before L is
-- read. Else the lineup, then the invites box under it to the card's bottom limit, filled by ns.DrawInvites(box, ev)
-- when that is a function; without it the box hides and nothing else moves.
-- Who sees the Roster tab with no roster (#302): a leader who is not an officer (on any raid), and an officer on a raid with
-- no team, which is a 40-player raid whose roster the website sends no groups for; the page's Edit roster (RaidView.lua)
-- starts one there. RosterEdit.lua is later in the TOC: looked up at call time.
local function startsRoster(ev)
  local may = ns.MayEditRoster
  if type(may) ~= "function" or not may() then return false end
  if not ns.IsOfficer(ns.MyKey()) then return true end
  return ev.team == nil or ev.team == ""
end

function ns.DrawGroups(card, ev, L, top, view)
  local V = rawget(card, "groupsView")
  if V and V.none then V.none:Hide() end
  if type(ev) ~= "table" or ev.lineup == nil then
    if V then
      V.pane:Hide()
      if V.box then V.box:Hide() end
    end
    if type(ev) == "table" and startsRoster(ev) then
      V = V or build(card)
      V.none = V.none or ns.Label(card.body, T.small)
      V.none:SetText("No roster for this raid yet. Edit roster starts an empty one of 40.")
      color(V.none, ns.GREY)
      at(V.none, 12, -(top or 0))
      V.none:Show()
    end
    return
  end
  L = L or ns.Layout()
  top = top or 0
  local P = ns.RosterPeople()
  local h = ns.DrawLineup(card, ev.lineup, L, top, { rows = P.rows, marked = P.marked })
  V = rawget(card, "groupsView")
  V.box = V.box or CreateFrame("Frame", nil, card.body)
  local draw = ns.DrawInvites
  if type(draw) ~= "function" then
    V.box:Hide()
    return
  end
  local y = top + h + 4
  at(V.box, 12, -y)
  V.box:SetSize(L.viewW - 24, math.max(1, L.cardH - 6 - y))
  V.box:Show()
  M.Safe(draw, V.box, ev)
end

function ns.ShowGroups(ev)
  if type(ev) ~= "table" then return false end
  return ev.lineup ~= nil or startsRoster(ev) -- the tab shows where a roster can be started
end

-- "You tonight" (D16): raw text, RaidView escapes it.
function ns.YouGroup(ev)
  return R.YouLine(type(ev) == "table" and ev.lineup or nil, ns.MyKey())
end
