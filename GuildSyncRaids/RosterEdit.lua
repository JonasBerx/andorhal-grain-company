local _, ns = ...
if not ns.M then return end
-- RosterEdit.lua: ticket 56 stages C and D, and #302. The "roster" owner card, registered in ns.Cards at load (end of
-- file), shows a held roster (for everyone; Edit, Copy and Post for whoever may edit, Delete for officers). The New roster
-- form and the draft editor live in their own window (RosterWindow.lua), for officers and for whoever leads the group
-- (ns.MayEditRoster); Publish, Publish mine anyway and Delete stay officers'. The window follows ns.RefreshPage. A
-- leader's own draft linked to a raid stands in for the raid's lineup (ns.View is wrapped at the end of the file). Drafts live in GuildSyncRaidsDB.drafts, made at the first saved change only; in demo they live in a table in
-- memory, dropped once the demo is off. Only Publish, Publish mine anyway and Delete roster share (ns.PublishRoster,
-- ns.DeleteRoster in Store.lua); every other edit stays local. The overwrite warning reads ns.RosterHead through
-- Rules.RosterConflict; Edit and Take theirs build a draft with RosterRules' R.FromLineup.
-- The look is the approved mockup's (d126): while a draft or the New roster form is open the card takes the page's
-- full width (the raid list is covered), with two rows of controls, the groups on the left, the guild's level-60
-- list as a card on the right, and under the groups the count line, the class counts, one bar (the hint, an error, or
-- the picked name with To reserve, Take out, Cancel) and the reserve.
-- Stage E (speed): in the editor "Add sign-ups" and "Add my raid" seat many people in one click (R.AddMany, so the
-- level-60 rule holds for each); on a held roster's card an officer has "Copy" (a new draft of it) and "Post to raid
-- chat", which says one line a click through ns.SayLine: that sends only while the saved send setting is on, and
-- fills the chat box otherwise.
-- People are picked, not typed in (d124): the Add box filters, and Add opens a menu of the guild's level-60 members
-- (RosterRules' R.Matches and R.Add over ns.RosterPeople()). A seat that is not one keeps its place, with a mark.
-- The current raid group (ns.RaidRoster) joins the list too (#254): pugs are seated out, with the mark. "Edit roster"
-- on a raid's Roster or Tonight tab opens that raid night's own draft (ns.EditRaidRoster).
-- Names are also dragged (d125): "Add" opens the people panel, a kit list over the raid list, left of the card. A
-- name is dragged from it onto a seat or the reserve, a seated name onto another seat, the reserve, or back onto
-- the panel (out of the roster). Every drop runs RosterRules' R.Drop inside edit(); the drag itself (a ghost frame
-- that follows the cursor, and the target under it at the release) is the one helper below the kit has no piece
-- for. Where the kit list cannot be made, "Add" opens the tick menu instead.

local M = ns.M
local K = M.Kit
local R = ns.RosterRules
local T = K.Tokens.text -- a text role is read in a function only (made on the first read)

local HINT = "Drag a name to a seat, or click a name, then a seat."
local FORM_HINT = "Name the roster, pick its size and raid, then press Make draft."
local PUBLISHED = "Published."
local PUBLISHED_LATER = "Published. It goes out when the game allows it."
local GONE = "This roster is gone."
local ARRIVING = "This roster is still arriving."
local UNREADABLE = "This draft cannot be read."
local SAFE_WHY = "That did not work; see /gsync errors."
local ROLES = { { "T", "Tank" }, { "H", "Healer" }, { "D", "DPS" }, { "", "Not set" } }
local TICK_TITLE = "Tick a name to seat it"
local MENU_H = 300   -- the tick menu (the fallback) shows 15 rows (the title and 14 names); the rest scroll
local ROW_H = 22     -- a row of the guild list (#302)
local SEAT_H = 22    -- a seat row of the groups
local LIST_W = 260   -- the guild list card
local TOP = 96       -- the editor's body starts here, under the header and the two rows of controls
local Y1, Y2 = 34, 62 -- the two rows of controls
local RW = ns.RosterWindow
local OFFICERS_ONLY = "Only officers can publish or delete a roster."
local EDITING = "This roster is open in the roster window."
local BAR_H = 26     -- the bar under the class counts
local SIZES = { 10, 20, 40 }
local LIST_FOOT = "Drop a seated name here to take it out."
local RAID_FOOT = "* in your raid, not in the level 60 list."
local POST_MAX = 249 -- a posted line: 255 less the "/raid " it sits behind in the chat box
local POST_WHY = { demo = ns.Text.DEMO, ["not in a raid"] = ns.Text.NO_RAID,
  ["no chat box"] = "The chat box could not be opened." }

local open           -- { kind = "held"|"draft"|"new", id } or nil (D1)
local sel            -- the picked person in the editor: { key, name }, or nil (a click on a name picks it)
local pickClass      -- the class chip chosen in the guild list (a class word), or nil for All
local post = {}      -- "Post to raid chat": { key = the roster, i = the line said last, text = all its lines }
local form = { size = 40 } -- the New roster form's size and raid ({ id, finish } or nil)
local E = {}         -- the card's pieces, made by build
local memory = {}    -- the demo store (D9): never ns.DB()
local noted          -- { key, text }: the open draft's publish note, until the next edit or another roster opens
local drag           -- the running drag: { key = the draft it started on, from = R.Drop's from }, or nil
local pasting        -- the draft whose paste box is open in place of the guild list (#242), or nil

local function esc(s) return ns.Escape(tostring(s or "")) end
local function now()
  local t = M.Compat.call("GetServerTime")
  return tonumber(t) or 0
end
local function color(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local function demo() return type(ns.DemoData) == "function" and ns.DemoData() ~= nil end
local function officer() return ns.IsOfficer(ns.MyKey()) and true or false end
local baseView = ns.View -- the store's view; ns.View is wrapped at the end of the file

-- The maker of a raid made in the game that is tonight (#291) leads it.
local function madeTonight()
  if type(ns.MadeList) ~= "function" or type(ns.Tonight) ~= "function" then return false end
  local me, t = ns.MyKey(), now()
  for _, r in ipairs(ns.MadeList()) do
    if r.m.by == me and ns.Tonight({ start = r.m.start, finish = r.m.finish }, t, date) then return true end
  end
  return false
end

-- Who may open the editor: an officer, or whoever leads the group (a raid leader or assistant, a party leader), or the
-- maker of a raid made for tonight. A leader's drafts stay on this client; Publish and Delete are the officers'.
local function may()
  if officer() then return true end
  if type(ns.Leads) == "function" and ns.Leads("player") == true then return true end
  return madeTonight()
end
function ns.MayEditRoster() return may() and true or false end

-- ---------- the store (D7) ----------

-- Read only: never creates the key.
local function drafts()
  if demo() then return memory end
  if next(memory) ~= nil then memory = {} end
  local db = ns.DB()
  local t = db and db.drafts
  return type(t) == "table" and t or {}
end

-- The first committed change makes the key.
local function writable()
  if demo() then return memory end
  if next(memory) ~= nil then memory = {} end
  local db = ns.DB()
  if type(db.drafts) ~= "table" then db.drafts = {} end
  return db.drafts
end

-- { key, id, name, size } per draft, sorted by name then key, the first R.MAX_DRAFTS; key is the table key (opened
-- and discarded by it, whatever the draft's own id field holds).
function ns.RosterDrafts()
  local out = {}
  if not may() then return out end
  for k, d in pairs(drafts()) do
    if type(d) == "table" then out[#out + 1] = { key = k, id = d.id, name = d.name, size = d.size } end
  end
  table.sort(out, function(a, b)
    local an, bn = tostring(a.name or ""), tostring(b.name or "")
    if an ~= bn then return an < bn end
    return tostring(a.key) < tostring(b.key)
  end)
  for i = #out, R.MAX_DRAFTS + 1, -1 do out[i] = nil end
  return out
end

-- The open draft, or nil (not open, gone, or no longer an officer).
local function current()
  if not (open and open.kind == "draft" and may()) then return nil end
  local d = drafts()[open.id]
  return type(d) == "table" and d or nil
end

local function redraw() ns.RefreshPage() end

local commitName -- the name box's text into the open draft (below)
local buildEditor -- the editor's pieces on the window, made at the first open (below)

function ns.OpenRoster(kind, id)
  if kind ~= "held" and kind ~= "draft" and kind ~= "new" then return nil, "kind" end
  if kind ~= "held" and not may() then return nil, "officer" end
  -- Typed, unsaved text goes to the draft it was typed into before another roster opens (review f1).
  if E.name then M.Safe(commitName) end
  if kind == "held" and E.win then RW.Hide() end -- a held roster shows on the page: the editor's window closes
  open, sel, E.err, noted ={ kind = kind, id = id }, nil, nil, nil
  E.said = nil
  post = {} -- "Post to raid chat" starts at its first line again
  pickClass = nil
  if E.ghost then E.ghost:Hide() end -- a drag that is still running ends here
  if kind == "new" then form = { size = 40 } end
  if kind ~= "held" then -- the editor lives in its own window (#302); the page's card is for a held roster only
    M.Safe(buildEditor)
    if not E.win then return nil, "window" end
    if ns.PageState.card == "roster" then ns.ShowCard(nil) end
    local d = current()
    E.name:SetText(d and tostring(d.name or "") or "")
    E.add:SetText("")
    RW.Show()
    redraw()
    return true
  end
  if ns.PageState.card == "roster" then redraw() return true end
  return ns.ShowCard("roster")
end

-- D18: every editor callback runs only for an officer with a draft still open (or the New roster form); fn(d, ...)
-- answers true or nil, reason; the reason shows on the error line, then the card redraws.
-- With key, the callback runs only while that draft is still the open one (a menu made for one draft does nothing
-- once another roster is open). A throw is recorded by M.Safe and shows SAFE_WHY. A callback that closed the card
-- (Discard) has redrawn already.
local function edit(fn, key)
  return function(...)
    if not may() then
      if open then -- the lead was lost with the window open: say so once, close it, keep the draft
        ns.Say("Raids: You no longer lead this raid: your draft is kept.")
        RW.Hide()
      end
      return
    end
    if key ~= nil and not (open and open.kind == "draft" and open.id == key) then return end
    local d = current()
    if not d and not (open and open.kind == "new") then return end
    local n, args = select("#", ...), { ... }
    local ran = false
    noted = nil
    E.said = nil
    M.Safe(function()
      local good, why = fn(d, unpack(args, 1, n))
      E.err = (not good) and why or nil
      ran = true
    end)
    if not ran then E.err = SAFE_WHY end
    if E.err then sel = nil end -- the error takes the bar: nobody stays picked out of sight
    if open then redraw() end
  end
end

-- ---------- context for the rules ----------

local function linked(view, id)
  if id == nil then return nil end
  for _, ev in ipairs(view.events or {}) do if ev.id == id then return ev end end
  return nil
end

-- The current raid group as RosterRules' ctx.raid ({ name, key, class } each, #254), or nil outside a group.
local function raidPeople()
  local list = ns.RaidRoster() -- a local first: the read may answer no value
  if type(list) ~= "table" then return nil end
  local out = {}
  for _, m in ipairs(list) do
    if type(m) == "table" and type(m.name) == "string" and m.key ~= nil then
      out[#out + 1] = { name = m.name, key = m.key, class = m.class }
    end
  end
  return out
end

local function ctxFor(d)
  local view = ns.View()
  local ev = linked(view, d and d.event)
  local lineups = {}
  for _, l in pairs(view.lineupOf or {}) do lineups[#lineups + 1] = l end
  local P = ns.RosterPeople()
  return { keyFn = P.keyFn, rows = P.rows, ready = P.ready, level = P.level, signups = ev and ev.signups or nil,
    lineups = lineups, raid = raidPeople() }
end

local function heldKeys(view)
  local out = {}
  for _, l in ipairs(view.lineups or {}) do out[l.key] = true end
  return out
end

-- ---------- menus ----------

local function curSize()
  local d = current()
  return d and d.size or form.size
end

local function curEvent()
  local d = current()
  if d then return d.event end
  return form.event and form.event.id
end

-- The size buttons (10, 20, 40): the open draft is resized, or the New roster form's size is set.
local function setSize(n)
  edit(function(d)
    if d then
      sel = nil
      return R.Resize(d, n)
    end
    form.size = n
    return true
  end)()
end

local function raidMenu(owner)
  local view = ns.View()
  K.Menu(owner, function(_, root)
    root:CreateRadio("No raid", function(v) return (curEvent() or "") == v end, edit(function(d)
      if d then return R.Link(d, nil, drafts()) end
      form.event = nil
      return true
    end), "")
    for _, ev in ipairs(view.events or {}) do
      local text = esc(ev.title) .. " " .. ns.When("%a %d %b", ev.start)
      root:CreateRadio(text, function(v) return curEvent() == v end, edit(function(d)
        local link = { id = ev.id, finish = ev.finish }
        if d then return R.Link(d, link, drafts()) end
        form.event = link
        return true
      end), ev.id)
    end
  end)
end

local function paintStatus()
  local text, col = E.err, ns.ORANGE
  if text then
    text = esc(text)
  else
    text, col = (open and open.kind == "new") and FORM_HINT or HINT, ns.GREY
  end
  E.hint:SetText(text)
  color(E.hint, col)
end

-- A person's key as the editor keeps it: the guild key, else the name itself (a name the guild key rule refuses).
local function keyOf(name) return ns.Key(name) or name end

-- Seats person on dd in the first free seat, else on the reserve (the tick menu's add).
local function addPerson(dd, person)
  local p, whyAdd = R.Add(dd, person, nil, ctxFor(dd))
  if not p then return nil, whyAdd end
  sel = nil
  return true
end

-- The fallback where the kit list cannot be made: a kit menu with one tick row per level-60 guild member not seated
-- on the draft whose name holds the box's text, listed when the menu opens. A tick seats that person at once (the
-- first free seat, else the reserve) and the menu stays open; an untick takes that person out again. A row reads
-- and acts only while the draft it was made for is the open one.
local function matchMenu()
  if not may() then return end
  local d = current()
  if not d then return end
  local key = open.id
  local ctx = ctxFor(d)
  local list, why = R.Matches(E.add:GetText(), d, ctx)
  E.err = why
  paintStatus()
  local function seated(person)
    if not (open and open.kind == "draft" and open.id == key) then return false end
    return R.Find(current(), person.key, ns.Key) ~= nil
  end
  local toggle = edit(function(dd, person)
    local place = R.Find(dd, person.key, ns.Key)
    if place then
      sel = nil
      return R.Remove(dd, place)
    end
    return addPerson(dd, person)
  end, key)
  K.Menu(E.addButton, function(_, root)
    if #list == 0 then
      -- while the guild list is not whole the rule's sentence says so; the title must not say "no match"
      root:CreateTitle(ctx.ready and ("No level " .. R.MIN_LEVEL .. " guild member matches.") or why)
      return
    end
    root:SetScrollMode(MENU_H)
    root:CreateTitle(TICK_TITLE)
    for _, entry in ipairs(list) do root:CreateCheckbox(entry.text, seated, toggle, entry.value) end
  end)
end

-- ---------- picking, the drag and the guild list (d125, d126) ----------

-- R.Drop's from for a person: the place they sit at now (looked up again: an edit may have moved them), else a row
-- of the list.
local function fromOf(dd, person)
  local place = R.Find(dd, person.key, keyOf)
  if place then return { place = place } end
  return { person = { name = person.name, key = person.key } }
end

-- A click on a name (a seat's, a reserve name's, a list row's): that person is picked; the same name again, not.
local function pick(key, name)
  if sel and sel.key == key then sel = nil else sel = { key = key, name = name } end
  E.err, E.said = nil, nil
  redraw()
end

-- The picked person goes to `to` ("reserve", "out", or { place }) through R.Drop, as an edit of the open draft.
local function movePicked(to)
  local person = sel
  if not (person and open) then return end
  edit(function(dd)
    sel = nil
    return R.Drop(dd, fromOf(dd, person), to, ctxFor(dd))
  end, open.id)()
end

-- Where a drop can land, in the order it is tried: the lineup's seats, the reserve, then the guild list (out).
local function dropTargets()
  local out = ns.LineupTargets(E.win)
  if E.people then out[#out + 1] = { frame = E.people, to = "out" } end
  return out
end

-- The one drag helper (the kit has no piece for a drag; the shape is BagGrid.lua's and Blizzard's raid frame's).
-- Start: a ghost with the name over the button, moved with the cursor by StartMoving. The draft and what is dragged
-- are noted now, not at the release.
local function dragStart(button, from, name)
  if not may() then return end
  local d = current()
  if not d then return end
  if drag then E.ghost:Hide() end -- an earlier drag whose release never came
  drag = { key = open.id, from = from }
  local g = E.ghost
  g.text:SetText(esc(name))
  g:SetSize(button:GetWidth(), button:GetHeight())
  g:ClearAllPoints()
  g:SetPoint("CENTER", button, "CENTER", 0, 0)
  g:Show()
  g:StartMoving()
end

-- Ends a drag whose release never came (the game sends no OnDragStop to a frame that went away under it): at the
-- next press on a seat or a list row. The card is drawn again, since it held its redraws back meanwhile.
local function dragCancel()
  if not drag then return end
  E.ghost:Hide()
  redraw()
end

-- Stop: the ghost goes (its OnHide ends the move and forgets the drag), then the first shown target under the cursor
-- takes the drop through R.Drop, as an edit of the draft the drag started on. No target: the roster is unchanged,
-- and the card is drawn again (it held its redraws back while the drag ran).
local function dragStop()
  local dg = drag
  if not dg then return end
  E.ghost:Hide()
  local to
  for _, target in ipairs(dropTargets()) do
    local f = target.frame
    if to == nil and f and f:IsVisible() and f:IsMouseOver() then to = target.to end
  end
  local ran = false
  if to ~= nil then
    edit(function(dd)
      ran = true
      sel = nil
      return R.Drop(dd, dg.from, to, ctxFor(dd))
    end, dg.key)()
  end
  if not ran then redraw() end -- a miss, or an edit that was not allowed to run: edit() drew nothing
end

-- A highlight behind a kit button (made on first use), shown for the one that is on (a size, a class chip).
local function lit(b, on)
  if not rawget(b, "lit") then
    b.lit = b:CreateTexture(nil, "ARTWORK")
    b.lit:SetAllPoints(b)
    K.Atlas(b.lit, "common-button-list-small-selected", K.Tokens.colour.active)
  end
  b.lit:SetShown(on and true or false)
end

-- "Add" in the guild list card and Enter in its filter box: when the typed text matches exactly one level-60 member,
-- that member is added (first free seat, else the reserve; #254). Otherwise the list is filtered again by the box's
-- text (the rule's sentence, when it has one, goes on the bar); where the kit list cannot be made, the tick menu opens.
local function filterPressed()
  if not may() then return end
  local d = current()
  if not d then return end
  local ctx = ctxFor(d)
  ctx.class = pickClass
  local list, why = R.Matches(E.add:GetText(), d, ctx)
  local typed = E.add:GetText() -- a local first: a box never typed in may answer a function in the sim
  if #list == 1 and type(typed) == "string" and string.find(typed, "%S") then -- one level-60 member matches (#254)
    return edit(function(dd)
      local good, whyAdd = addPerson(dd, list[1].value)
      if not good then return nil, whyAdd end
      E.said = "Added " .. list[1].name .. "."
      E.add:SetText("")
      return true
    end)()
  end
  if not E.list then return matchMenu() end
  E.err = why
  if why then sel = nil end -- the error takes the bar: nobody stays picked out of sight
  redraw()
end

-- The guild list card, made by build: a kit card with a heading, the filter box, the class chips, a kit list of the
-- people R.Matches offers and a foot line. A row picks its person on a click and starts a drag. Without the kit list
-- (E.list nil) the card holds the filter box and an "Add" button that opens the tick menu.
local function buildPeople(body)
  local P = K.Card(body, LIST_W, 100) or CreateFrame("Frame", nil, body)
  P.head = ns.Label(P, T.highlight)
  P.head:SetWordWrap(false)
  P.head:ClearAllPoints()
  P.head:SetPoint("TOPLEFT", 8, -8)
  E.add = K.InputBox(P, LIST_W - 22, LIST_W - 22)
  E.add:ClearAllPoints()
  E.add:SetPoint("TOPLEFT", 12, -26)
  E.add:SetScript("OnEnterPressed", function() M.Safe(filterPressed) end)
  E.add:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  P.chips = {}
  P.foot = ns.Label(P, T.small)
  color(P.foot, ns.GREY)
  P.foot:ClearAllPoints()
  P.foot:SetPoint("BOTTOMLEFT", 8, 6)
  P.host = CreateFrame("Frame", nil, P)
  E.list = K.List(P.host, ROW_H, function(row) -- on E, a plain table: nil where the kit list cannot be made
    row.sel = row:CreateTexture(nil, "ARTWORK")
    row.sel:SetAllPoints(row)
    K.Atlas(row.sel, "common-button-list-small-selected", K.Tokens.colour.active)
    row.role = ns.Label(row, T.highlightSmall)
    row.role:ClearAllPoints()
    row.role:SetPoint("LEFT", 2, 0)
    row.role:SetWidth(12)
    row.text = ns.Label(row, T.highlightSmall)
    row.text:SetWordWrap(false)
    row.text:ClearAllPoints()
    row.text:SetPoint("LEFT", 16, 0)
    row.class = ns.Label(row, T.small)
    row.class:SetWordWrap(false)
    row.class:ClearAllPoints()
    row.class:SetPoint("RIGHT", -2, 0)
    color(row.class, ns.GREY)
    row.text:SetPoint("RIGHT", row.class, "LEFT", -4, 0)
    K.ListHover(row, "Interface\\QuestFrame\\UI-QuestTitleHighlight")
    row:RegisterForClicks("LeftButtonUp")
    row:RegisterForDrag("LeftButton")
    row:SetScript("OnMouseDown", function(self)
      self.dragged = nil
      M.Safe(dragCancel) -- a drag whose release never came ends at the next press
    end)
    row:SetScript("OnClick", function(self)
      M.Safe(function()
        if rawget(self, "dragged") then -- the release that ends a drag is no click
          self.dragged = nil
          return
        end
        local person = rawget(self, "person")
        if person and may() and current() then pick(person.key, person.name) end
      end)
    end)
    row:SetScript("OnDragStart", function(self)
      M.Safe(function()
        local person = rawget(self, "person") -- copied now: a list row is reused for another person as the list scrolls
        if not person then return end
        self.dragged = true
        dragStart(self, { person = { name = person.name, key = person.key } }, person.name)
      end)
    end)
    row:SetScript("OnDragStop", function() M.Safe(dragStop) end)
  end, function(row, entry)
    row.person = entry.value
    row.role:SetText(R.ROLE_WORD[entry.role] and entry.role or "-")
    row.text:SetText((entry.raid and "* " or "") .. esc(entry.name)) -- in your raid, not a level-60 member (#254)
    ns.ClassText(row.text, entry.class)
    row.class:SetText(entry.class or "")
    row.sel:SetShown(sel ~= nil and sel.key == entry.value.key)
  end)
  if E.list then P.list = E.list end
  E.addButton = K.Button(P, "Add", 60, function() filterPressed() end)
  E.addButton:ClearAllPoints()
  E.addButton:SetPoint("TOPLEFT", 8, -50)
  P:EnableMouse(true)
  P:Hide()
  return P
end

-- The class chips: "All", then one per class on offer (the rule's short words); the chosen one is lit.
local function drawChips(P, classes)
  local labels = { { text = "All" } }
  for _, word in ipairs(classes) do labels[#labels + 1] = { text = R.SHORT[word] or word, word = word } end
  local perRow, w = 5, math.floor((LIST_W - 16 - 4 * 3) / 5)
  for i, c in ipairs(labels) do
    local b = P.chips[i]
    if not b then
      b = K.Button(P, c.text, w, function(self)
        pickClass = rawget(self, "word")
        redraw()
      end)
      P.chips[i] = b
    end
    b.word = c.word
    b:SetText(c.text)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", 8 + ((i - 1) % perRow) * (w + 3), -50 - math.floor((i - 1) / perRow) * 24)
    b:Show()
    lit(b, pickClass == c.word)
  end
  for i = #labels + 1, #P.chips do P.chips[i]:Hide() end
  return math.ceil(#labels / perRow) * 24
end

-- Draws the guild list card for draft d at (x, y) on the body, w wide and h high; d nil hides it.
local function drawPeople(d, x, y, h)
  local P = E.people
  if not d then
    P:Hide()
    return
  end
  P:ClearAllPoints()
  P:SetPoint("TOPLEFT", x, -y)
  P:SetSize(LIST_W, h)
  local ctx = ctxFor(d)
  ctx.class = pickClass
  local list, _, info = R.Matches(E.add:GetText(), d, ctx)
  local offered = false
  for _, word in ipairs(info.classes) do offered = offered or word == pickClass end
  if pickClass and not offered then -- the chosen class has nobody left on offer: its chip is gone, so the filter goes too
    pickClass, ctx.class = nil, nil
    list, _, info = R.Matches(E.add:GetText(), d, ctx)
  end
  P.head:SetText("Guild \194\183 level " .. R.MIN_LEVEL .. " (" .. #list .. ")")
  local foot = LIST_FOOT
  local raid = false
  for _, entry in ipairs(list) do raid = raid or entry.raid == true end
  if raid then foot = foot .. "\n" .. RAID_FOOT end
  if info.low > 0 then
    foot = foot .. "\nBelow level " .. R.MIN_LEVEL .. ": " .. info.low .. (info.low == 1 and " member" or " members") .. ", not shown."
  end
  P.foot:SetWidth(LIST_W - 16)
  P.foot:SetText(foot)
  if E.list then
    E.addButton:Hide()
    local chipsH = drawChips(P, info.classes)
    P.host:ClearAllPoints()
    P.host:SetPoint("TOPLEFT", 8, -(50 + chipsH + 2))
    P.host:SetPoint("BOTTOMRIGHT", -8, 34)
    E.list:SetRows(list, true)
  else
    E.addButton:Show()
  end
  P:Show()
end

local function seatMenu(owner, d, place)
  local seat = (place.g == 0) and d.reserve[place.s] or (d.groups[place.g] or {})[place.s]
  if type(seat) ~= "table" then return end
  local key = open.id
  local mark = R.Mark(seat, ns.RosterPeople())
  K.Menu(owner, function(_, root)
    root:CreateTitle(esc(seat.name) .. (mark and (" (" .. mark .. ")") or ""))
    for _, field in ipairs({ { "role", "Main role" }, { "off", "Off-spec" } }) do
      root:CreateTitle(field[2])
      for _, r in ipairs(ROLES) do
        root:CreateRadio(r[2], function(v) return (seat[field[1]] or "") == v end, edit(function(dd, v)
          return R.Set(dd, place, field[1], v ~= "" and v or nil)
        end, key), r[1])
      end
    end
    if seat.out then
      root:CreateTitle("Class")
      for _, w in ipairs(R.CLASS_WORDS) do
        root:CreateRadio(w, function(v) return seat.class == v end, edit(function(dd, v)
          return R.Set(dd, place, "class", v)
        end, key), w)
      end
    end
    root:CreateDivider()
    if place.g > 0 then
      root:CreateButton("Move to reserve", edit(function(dd)
        sel = nil
        return R.ToReserve(dd, place)
      end, key))
    end
    root:CreateButton("Remove", edit(function(dd)
      sel = nil
      return R.Remove(dd, place)
    end, key))
  end)
end

-- A click on a seat (d126): with someone picked who does not sit there, that person is placed on it (a seated one
-- swaps with whoever sits there, one from the list takes the seat); else the seat's own person is picked. An empty
-- seat with nobody picked does nothing. A right click opens the seat's menu.
local function onSeat(place, button, mouseButton)
  if not may() then return end
  local d = current()
  if not d then return end
  if mouseButton == "RightButton" then
    seatMenu(button, d, place)
    return
  end
  local seat = (place.g == 0) and d.reserve[place.s] or (d.groups[place.g] or {})[place.s]
  local occupant = type(seat) == "table" and keyOf(seat.name) or nil
  if sel and sel.key ~= occupant then
    movePicked({ place = { g = place.g, s = place.s } })
  elseif type(seat) == "table" then
    pick(occupant, seat.name)
  end
end

local function confirmDiscard(owner)
  local d = current()
  if not d then return end
  local key = open.id
  K.Menu(owner, function(_, root)
    root:CreateTitle("Discard " .. esc(d.name) .. "?")
    root:CreateButton("Discard draft", edit(function()
      local good, why = R.Discard(writable(), key)
      if not good then return nil, why end
      RW.Hide() -- its OnHide forgets the open draft
      return true
    end, key))
  end)
end

-- ---------- publish, the overwrite warning, Edit and Delete (stage D: D5, D7, D8, D9) ----------

-- Another officer's newer save or delete of the draft's roster ({ by, at, gone }), or nil. Reads only.
local function conflictOf(d)
  local me = ns.MyKey()
  local head = ns.RosterHead(d.id)
  return ns.Rules.RosterConflict(head, d.base, d.baseBy, me)
end

-- The orange warning line for conflictOf's answer (the same words as Store.lua's rosterRefusal), escaped; raw: with
-- the name unescaped, for the error line, which paintStatus escapes once.
local function warnText(c, raw)
  local rows = ns.Roster()
  local r = c.by and rows[c.by]
  local who = raw and tostring((r and r.name) or c.by or "?") or ns.Who(rows, c.by)
  local ago = ns.Rules.Duration(now() - (tonumber(c.at) or now()))
  if c.gone then return who .. " deleted this roster " .. ago .. " ago." end
  return who .. " saved a newer version " .. ago .. " ago."
end

-- Publish (force false: held back while the warning shows, with the warning's sentence on the error line) and Publish
-- mine anyway (force true), as edit callbacks. On success writes the draft's base and baseBy and the publish note.
local function publish(force)
  return function(d)
    if not d then return nil end
    if not officer() then return nil, OFFICERS_ONLY end
    local c = not force and conflictOf(d)
    if c then return nil, warnText(c, true) end
    local key = open.id
    local good, res = ns.PublishRoster(d, force)
    if not good then return nil, res end
    d.base, d.baseBy = res.gen, ns.MyKey()
    local gate = type(M.Comm.Gate) == "function" and M.Comm.Gate("raids")
    noted = { key = key, text = gate and PUBLISHED or PUBLISHED_LATER }
    return true
  end
end

-- Take theirs: the held roster copied over the draft (same id), or the draft discarded after a delete. An edit
-- callback: answers true, or nil and the sentence.
local function takeTheirs(d)
  if not d then return nil end
  local c = conflictOf(d)
  if not c then return true end
  local key = open.id
  if c.gone then
    local good, why = R.Discard(writable(), key)
    if not good then return nil, why end
    RW.Hide()
    return true
  end
  local id = tostring(d.id)
  local head = ns.RosterHead(id)
  local l = ns.View().lineupOf["g" .. id]
  if not l or not head or head.mixed then return nil, ARRIVING end
  local rows = ns.Roster()
  local nd, why = R.FromLineup(l, head, now(), drafts(), ns.Key, rows)
  if not nd then return nil, why end
  sel = nil
  writable()[key] = nd
  return true
end

-- The draft of the held roster under key ("g" .. id) opened: its own draft when there is one, else one made from its
-- lineup (Edit on a held card, and "Edit roster" on a raid). true, or nil and why.
local function openHeld(key, lineup)
  local id = string.sub(tostring(key), 2)
  if type(drafts()[id]) == "table" then return ns.OpenRoster("draft", id) end
  local l, head = ns.View().lineupOf[key], ns.RosterHead(id)
  if not l and type(lineup) == "table" and head == nil then
    -- a lineup that came from the paste has no held roster record: a draft is made from it all the same
    local n = type(lineup.groups) == "table" and #lineup.groups * 5 or 40
    l = { key = key, name = lineup.name, size = lineup.size or n, event = lineup.event or lineup.eventId, groups = lineup.groups,
      reserve = lineup.reserve, made = lineup.made }
    head = { finish = lineup.finish }
  end
  local d, why = R.FromLineup(l, head, now(), drafts(), ns.Key, ns.Roster())
  if not d then return nil, why end
  writable()[id] = d
  return ns.OpenRoster("draft", id)
end

-- Edit on a held card (officers): opens the roster's draft, made from the held lineup when there is none.
local function editHeld()
  if not (may() and open and open.kind == "held") then return end
  local good, why = openHeld(open.id)
  if good then return good end
  E.err = why
  return redraw()
end

-- "Edit roster" on a raid's Roster or Tonight tab (#254, officers): the editor opens on that raid night's own roster:
-- the draft linked to the raid, else a draft of its held lineup (ev.lineup, as Edit on a held card), else a new
-- 40-player draft named after the raid and linked to it. Nothing is shared until Publish. true, or nil and why.
function ns.EditRaidRoster(ev)
  if not may() then return nil, "officer" end
  if type(ev) ~= "table" or ev.id == nil then return nil, GONE end
  for key, d in pairs(drafts()) do
    if type(d) == "table" and d.event == ev.id then return ns.OpenRoster("draft", key) end
  end
  if type(ev.lineup) == "table" then
    -- the raid's own id names the draft when the lineup has no roster key of its own (it came from the paste)
    local l = ev.lineup
    if type(l.key) ~= "string" or string.sub(l.key, 1, 1) ~= "g" then
      l = setmetatable({ key = "g" .. tostring(ev.id), event = ev.id, finish = ev.finish }, { __index = l })
      return openHeld(l.key, l)
    end
    return openHeld(l.key, l)
  end
  for _, x in ipairs(ns.View().lineups or {}) do
    if x.event == ev.id then return nil, ARRIVING end -- a roster linked to the raid is held in part (decision-m6)
  end
  local name = string.gsub(tostring(ev.title or ""), "|", "")
  if #name > R.TITLE_MAX then name = "" end -- bytes: a long title gives way to "Roster"
  local d, why = R.New(drafts(), { name = string.find(name, "%S") and name or "Roster", size = 40, event = ev.id,
    finish = ev.finish }, now(), heldKeys(ns.View()))
  if not d then return nil, why end
  writable()[d.id] = d
  return ns.OpenRoster("draft", d.id)
end

-- Delete on a held card (officers): a kit menu made for this roster's key; its action acts on that key only.
local function confirmDelete(owner)
  if not (may() and open and open.kind == "held") then return end
  if not officer() then
    E.err = OFFICERS_ONLY
    return redraw()
  end
  local key = open.id
  local held
  for _, l in ipairs(ns.View().lineups or {}) do if l.key == key then held = l end end
  if not held then return end
  K.Menu(owner, function(_, root)
    root:CreateTitle("Delete " .. esc(held.name) .. " for the whole guild?")
    root:CreateButton("Delete roster", function()
      if not officer() then return end
      local ran, good, why = false, nil, nil
      M.Safe(function()
        good, why = ns.DeleteRoster(key)
        ran = true
      end)
      if not ran then why = SAFE_WHY end
      if open and open.kind == "held" and open.id == key then E.err = (not good) and why or nil end
      if open then redraw() end
    end)
  end)
end

-- ---------- speed (stage E) ----------

-- "Add sign-ups" (an edit callback): everyone signed up for the draft's raid, in sign-up order; bench and tentative
-- go to the reserve. The bar then says how many were added and why the others were not.
local function addSignups(dd)
  if not dd then return nil end
  local ev = linked(ns.View(), dd.event)
  if dd.event == nil then return nil, "Link the draft to a raid first." end
  if not ev then return nil, "The draft's raid is not in the raid list any more." end
  local res, why = R.AddMany(dd, R.SignupPeople(ev.signups, ns.Key), ctxFor(dd))
  if not res then return nil, why end
  E.said = R.AddedLine(res)
  return true
end

-- "Add my raid" (an edit callback): everyone in the raid or party this character is in (ns.RaidRoster, Group.lua).
local function addRaid(dd)
  if not dd then return nil end
  local list, why = ns.RaidRoster()
  if type(list) ~= "table" then
    return nil, why == "combat" and "The raid cannot be read in combat." or ns.Text.NO_GROUP
  end
  local people = {}
  for _, m in ipairs(list) do
    if type(m) == "table" and type(m.name) == "string" then people[#people + 1] = { name = m.name, key = m.key } end
  end
  local res, whyAdd = R.AddMany(dd, people, ctxFor(dd))
  if not res then return nil, whyAdd end
  E.said = R.AddedLine(res)
  return true
end

-- "Fill groups" in the paste box (an edit callback, #242): Raid-Helper's "Groups as rows" text into the draft's groups
-- (R.PasteGroups); a good fill closes the box and the bar says what was seated.
local function fillGroups(dd)
  if not (dd and pasting == open.id) then return nil end
  local line, why = R.PasteGroups(dd, E.pasteBox:GetText(), ctxFor(dd))
  if not line then return nil, why end
  E.said, pasting = line, nil
  E.pasteBox:SetText("")
  return true
end

-- "Add names" in the paste box (an edit callback, #254): a plain list of names onto the draft's reserve
-- (R.PasteNames); a good add closes the box and the bar says what was added.
local function addNames(dd)
  if not (dd and pasting == open.id) then return nil end
  local line, why = R.PasteNames(dd, E.pasteBox:GetText(), ctxFor(dd))
  if not line then return nil, why end
  E.said, pasting = line, nil
  E.pasteBox:SetText("")
  return true
end

-- "Copy" on a held card (officers): a new draft of the roster (R.Copy), opened in the editor.
local function copyHeld()
  if not (may() and open and open.kind == "held") then return end
  local view = ns.View()
  local rows = ns.Roster()
  local d, why = R.Copy(view.lineupOf[open.id], now(), drafts(), heldKeys(view), ns.Key, rows)
  if not d then
    E.err = why
    return redraw()
  end
  writable()[d.id] = d
  return ns.OpenRoster("draft", d.id)
end

-- "Post to raid chat" on a held card (officers): one line a click, a group at a time and then the reserve, round
-- again after the last. ns.SayLine decides: it sends only while the saved send setting is on and the game allows it,
-- and fills the chat box otherwise. The card's line says which line went where, or why none did.
local function postHeld()
  if not (may() and open and open.kind == "held") then return end
  local key = open.id
  local lineup = ns.View().lineupOf[key]
  if not lineup then
    E.err = ARRIVING
    return redraw()
  end
  local lines = {}
  for _, part in ipairs(R.PostParts(lineup)) do
    -- 249: the chat box holds 255 characters and the line goes in behind "/raid " when it is not sent
    local packed = ns.PackLines(part.head, part.names, POST_MAX) -- a local first: nil for a line it cannot pack
    for _, text in ipairs(type(packed) == "table" and packed or {}) do lines[#lines + 1] = text end
  end
  if #lines == 0 then
    E.err = "This roster has nobody to post."
    return redraw()
  end
  local all = table.concat(lines, "\n")
  -- the next line of this roster; from the first again when another roster was posted last or its lines changed
  local i = (post.key == key and post.text == all and post.i or 0) + 1
  if i > #lines then i = 1 end
  local good, how = ns.SayLine("RAID", lines[i])
  if good then
    post.key, post.i, post.text = key, i, all
    E.err = "Line " .. i .. " of " .. #lines
      .. (how == "sent" and " sent to raid chat." or " is in your chat box: press Enter to send it.")
  else
    E.err = POST_WHY[how] or ("That line could not be posted (" .. tostring(how) .. ").")
  end
  redraw()
end

-- ---------- the held card (the page) and the editor (its own window, #302) ----------

local function at(f, x, y)
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", x, -y)
end

function commitName()
  local d = current()
  if d and E.name:GetText() ~= d.name then
    edit(function(dd) return R.Rename(dd, E.name:GetText()) end)()
  end
end

local function makeDraft()
  edit(function()
    if not (open and open.kind == "new") then return nil end
    local ev = form.event
    local d, why = R.New(drafts(), { name = E.name:GetText(), size = form.size, event = ev and ev.id,
      finish = ev and ev.finish }, now(), heldKeys(ns.View()))
    if not d then return nil, why end
    writable()[d.id] = d
    open, sel = { kind = "draft", id = d.id }, nil
    return true
  end)()
end

-- The held roster's card on the page: title, detail, the lineup and, for whoever may edit, Edit, Delete, Copy and Post.
local function build(card)
  local body = card.body
  E.title = ns.Label(body, T.highlight)
  E.title:SetWordWrap(false)
  at(E.title, 12, 12)
  E.detail = ns.Label(body, T.highlightSmall)
  E.detail:SetWordWrap(false)
  at(E.detail, 12, 32)
  color(E.detail, ns.GREY)
  E.edit = K.Button(body, "Edit", 60, function() M.Safe(editHeld) end)
  E.edit:ClearAllPoints()
  E.edit:SetPoint("BOTTOMLEFT", 12, 6)
  E.delete = K.Button(body, "Delete", 70, function(self) M.Safe(confirmDelete, self) end)
  E.delete:ClearAllPoints()
  E.delete:SetPoint("BOTTOMLEFT", 80, 6)
  E.copy = K.Button(body, "Copy", 60, function() M.Safe(copyHeld) end)
  E.copy:ClearAllPoints()
  E.copy:SetPoint("BOTTOMLEFT", 156, 6)
  E.post = K.Button(body, "Post to raid chat", 120, function() M.Safe(postHeld) end)
  E.post:ClearAllPoints()
  E.post:SetPoint("BOTTOMLEFT", 222, 6)
  E.hwarn = ns.Label(body, T.highlightSmall)
  E.hwarn:SetWordWrap(false)
  color(E.hwarn, ns.ORANGE)
  E.hwarn:Hide()
end

local HELD = { "title", "detail", "edit", "delete", "copy", "post", "hwarn" }

local function showHeld(card, list)
  local on = {}
  for _, k in ipairs(list) do on[k] = true end
  for _, k in ipairs(HELD) do E[k]:SetShown(on[k] or false) end
  ns.DrawLineup(card, nil)
end

local function gone(card)
  showHeld(card, { "title" })
  at(E.title, 12, 12)
  E.title:SetText(GONE)
end

local function drawHeld(card, view, L)
  local held
  for _, l in ipairs(view.lineups or {}) do if l.key == open.id then held = l end end
  if not held then return gone(card) end
  for _, k in ipairs({ "title", "detail" }) do E[k]:SetWidth(L.viewW - 24) end
  local parts = { "title", "detail" }
  if may() then
    for _, k in ipairs({ "edit", "delete", "copy", "post" }) do parts[#parts + 1] = k end
    if E.err then
      parts[#parts + 1] = "hwarn"
      E.hwarn:ClearAllPoints()
      E.hwarn:SetPoint("BOTTOMLEFT", 12, 34)
      E.hwarn:SetWidth(L.viewW - 24)
      E.hwarn:SetText(esc(E.err))
    end
  end
  showHeld(card, parts)
  at(E.title, 12, 12)
  E.title:SetText(esc(held.name))
  local ev = linked(view, held.event)
  local detail = tostring(held.size or "?") .. " players"
  if ev then detail = detail .. " \194\183 " .. esc(ev.title) end
  local lineup = view.lineupOf and view.lineupOf[held.key]
  if not lineup then detail = detail .. "\n" .. ARRIVING end
  E.detail:SetText(detail)
  if lineup then
    local P = ns.RosterPeople()
    ns.DrawLineup(card, lineup, L, 52, { rows = P.rows, marked = P.marked })
  end
end

-- The controls the editor and the form share: the lit size, the raid button's text, and the right-hand buttons'
-- places in a window W wide.
local function drawControls(view, W)
  for i, n in ipairs(SIZES) do lit(E.sizes[i], curSize() == n) end
  local id = curEvent()
  local ev = linked(view, id)
  E.raid:SetText(ev and esc(ev.title) or (id and "Linked raid" or "No raid"))
  at(E.close, W - 12 - 60, 6)
  at(E.discard, W - 12 - 70, Y1)
  at(E.publish, W - 12 - 76, Y2)
  at(E.mine, W - 12 - 76 - 6 - 136, Y2)
  at(E.theirs, W - 12 - 76 - 6 - 136 - 6 - 96, Y2)
  at(E.make, W - 12 - 100, Y2)
  at(E.addRaid, W - 12 - 76 - 6 - 92, Y2)
  at(E.addSignups, W - 12 - 76 - 6 - 92 - 6 - 96, Y2)
  at(E.pasteGroups, W - 12 - 76 - 6 - 92 - 6 - 96 - 6 - 100, Y2)
end

-- The bar at (x, y), w wide: an error in orange, else "Picked: <name>" with its buttons, else the hint.
local function drawBar(x, y, w, hint, strong)
  local picked = sel ~= nil and not E.err
  E.toReserve:SetShown(picked)
  E.takeOut:SetShown(picked)
  E.cancel:SetShown(picked)
  at(E.hint, x, y + 6)
  if E.err then
    E.hint:SetWidth(w)
    E.hint:SetText(esc(E.err))
    color(E.hint, ns.ORANGE)
  elseif picked then
    E.hint:SetWidth(math.max(1, w - 222))
    E.hint:SetText("Picked: " .. esc(sel.name))
    color(E.hint, ns.WHITE)
    at(E.toReserve, x + w - 60 - 4 - 70 - 4 - 80, y)
    at(E.takeOut, x + w - 60 - 4 - 70, y)
    at(E.cancel, x + w - 60, y)
  else
    E.hint:SetWidth(w)
    E.hint:SetText(hint)
    color(E.hint, strong and ns.WHITE or ns.GREY)
  end
end

-- A cheap shape check of a saved draft (security f2): groups a table of at most 8 tables, reserve a table, every
-- seat false or a table with a string name.
local function readable(d)
  if type(d.name) ~= "string" or type(d.groups) ~= "table" or type(d.reserve) ~= "table" then return false end
  local n = 0
  for _, grp in pairs(d.groups) do
    n = n + 1
    if n > 8 or type(grp) ~= "table" then return false end
    for s = 1, 5 do
      local x = grp[s]
      if x and not (type(x) == "table" and type(x.name) == "string") then return false end
    end
  end
  if d.reserve[R.MAX_RESERVE + 1] ~= nil then return false end
  for i = 1, R.MAX_RESERVE do
    local x = d.reserve[i]
    if x ~= nil and not (type(x) == "table" and type(x.name) == "string") then return false end
  end
  return true
end

local EDITOR = { "wtitle", "close", "bad", "name", "raid", "discard", "status", "warn", "note", "publish", "mine", "theirs",
  "make", "hint", "toReserve", "takeOut", "cancel", "addSignups", "addRaid", "pasteGroups" }

local function showOnly(list)
  local on = {}
  for _, k in ipairs(list) do on[k] = true end
  for _, k in ipairs(EDITOR) do E[k]:SetShown(on[k] or false) end
  for _, b in ipairs(E.sizes) do b:SetShown(on.sizes or false) end
  ns.DrawLineup(E.win, nil)
end

-- Draws the editor (or the New roster form) in the window; answers the open draft when the draft editor is what it drew.
local function drawEditor(view)
  local W, H = tonumber(E.win:GetWidth()) or RW.W_DEF, tonumber(E.win:GetHeight()) or RW.H_DEF
  local IW = W - 24
  if open.kind == "new" then
    showOnly({ "wtitle", "close", "name", "sizes", "raid", "make", "hint" })
    drawControls(view, W)
    drawBar(12, Y2, IW - 110, FORM_HINT)
    return nil
  end
  local d = current()
  if not d then
    RW.Hide()
    return nil
  end
  if not readable(d) then
    showOnly({ "wtitle", "close", "bad", "discard" })
    at(E.close, W - 12 - 60, 6)
    at(E.discard, W - 12 - 70, Y1)
    at(E.bad, 12, Y1 + 4)
    E.bad:SetWidth(math.max(1, W - 24 - 70 - 8))
    return nil
  end
  local parts = { "wtitle", "close", "name", "sizes", "raid", "discard", "hint", "publish" }
  local c = officer() and conflictOf(d)
  local textW = IW - 76 - 8 - 92 - 6 - 96 - 6 - 100 - 6
  if c then
    for _, k in ipairs({ "warn", "mine", "theirs" }) do parts[#parts + 1] = k end
    textW = IW - 76 - 6 - 136 - 6 - 96 - 8
    at(E.warn, 12, Y2 + 5)
    E.warn:SetWidth(textW)
    E.warn:SetText(warnText(c))
  elseif noted and noted.key == open.id then
    for _, k in ipairs({ "note", "addSignups", "addRaid", "pasteGroups" }) do parts[#parts + 1] = k end
    E.note:SetWidth(textW)
    E.note:SetText(noted.text)
  else
    for _, k in ipairs({ "status", "addSignups", "addRaid", "pasteGroups" }) do parts[#parts + 1] = k end
    E.status:SetWidth(textW)
    E.status:SetText(d.base and "Draft of a published roster" or "Draft \194\183 not published")
    color(E.status, ns.GREY)
  end
  showOnly(parts)
  local focused = E.name.HasFocus and E.name:HasFocus()
  if not focused then E.name:SetText(d.name or "") end
  drawControls(view, W)
  -- the groups on the left, the guild list on the right; rows are SEAT_H high whatever the window's height
  local GW = IW - LIST_W - 8
  local bodyH = H - TOP - 6
  local groups = math.min(#d.groups, 8)
  local G = ns.GroupsLayout(groups, GW, true, { seatH = SEAT_H, below = BAR_H })
  local P = ns.RosterPeople()
  local words = {}
  for _, k in ipairs(R.ClassCounts(d, { keyFn = keyOf, rows = P.rows })) do words[#words + 1] = k.short .. " " .. k.n end
  ns.DrawLineup(E.win, d, { viewW = GW + 24 }, TOP, { rows = P.rows, marked = P.marked, edit = true,
    selected = sel and R.Find(d, sel.key, keyOf) or nil, seatH = SEAT_H, below = BAR_H,
    count = R.SeatedLine(d), classes = table.concat(words, "  "),
    onSeat = function(place, button, mouseButton) M.Safe(onSeat, place, button, mouseButton) end,
    onRole = function(place, field)
      if open then edit(function(dd) return R.Cycle(dd, place, field) end, open.id)() end
    end,
    drag = { start = dragStart, stop = dragStop, cancel = dragCancel } })
  drawBar(12, TOP + G.yBelow, GW, E.said and esc(E.said) or HINT, E.said ~= nil)
  E.peopleAt = { x = 12 + GW + 8, y = TOP, h = bodyH }
  return d
end

-- The window, then the guild list (or the typed groups box) beside the groups. While a drag runs nothing is drawn: a
-- redraw hides and re-shows the seats and reuses the list's rows, and the game may send no OnDragStop to a frame that
-- was hidden under the drag. The drop, a miss or a cancelled drag draws it again.
local function drawWindow()
  if drag or not (E.win and E.win:IsShown()) then return end
  if not open or open.kind == "held" or not may() then return RW.Hide() end
  local d = drawEditor(ns.View())
  if not d then sel = nil end
  local at2 = E.peopleAt
  local pasteOpen = d ~= nil and pasting == open.id
  if not pasteOpen and pasting then -- another roster opened: the box closes empty
    pasting = nil
    E.pasteBox:SetText("")
  end
  drawPeople(not pasteOpen and d or nil, d and at2.x, d and at2.y, d and at2.h)
  E.paste:SetShown(pasteOpen)
  if pasteOpen then
    E.paste:ClearAllPoints()
    E.paste:SetPoint("TOPLEFT", at2.x, -at2.y)
    E.paste:SetSize(LIST_W, at2.h)
  end
end

-- The editor's pieces on the window, made at the first open: the drag's ghost, row 1 (the name, the size, the raid,
-- Discard), row 2 (the status or the warning, the speed buttons, Publish), the typed groups box and the guild list.
function buildEditor()
  if E.win then return end
  local body = RW.Frame()
  E.win = body
  -- The drag's ghost: never inside the list, which clips its rows, and above everything while it moves.
  E.ghost = CreateFrame("Frame", nil, body)
  E.ghost:SetFrameStrata("DIALOG")
  E.ghost:SetMovable(true)
  E.ghost:EnableMouse(false)
  E.ghost.art = E.ghost:CreateTexture(nil, "BACKGROUND")
  E.ghost.art:SetAllPoints(E.ghost)
  K.Atlas(E.ghost.art, "common-button-list-small-selected", K.Tokens.colour.active)
  E.ghost.text = ns.Label(E.ghost, T.highlightSmall)
  E.ghost.text:SetWordWrap(false)
  E.ghost.text:ClearAllPoints()
  E.ghost.text:SetPoint("LEFT", 2, 0)
  E.ghost:SetScript("OnHide", function(self)
    M.Safe(function()
      self:StopMovingOrSizing()
      drag = nil
      self:Hide() -- hidden with its window it keeps its shown flag, and would come back with the window
    end)
  end)
  E.ghost:Hide()
  E.wtitle = ns.Label(body, T.highlight)
  E.wtitle:SetWordWrap(false)
  E.wtitle:SetText("Roster editor")
  at(E.wtitle, 12, 10)
  E.close = K.Button(body, "Close", 60, function() RW.Hide() end)
  E.bad = ns.Label(body, T.highlight)
  E.bad:SetWordWrap(false)
  E.bad:SetText(UNREADABLE)
  -- row 1: the name, the size, the raid, Discard
  E.name = K.InputBox(body, 200, 200)
  E.name:SetText("")
  at(E.name, 12, Y1 + 1)
  E.name:SetScript("OnEnterPressed", function(self)
    M.Safe(commitName)
    self:ClearFocus()
  end)
  E.name:SetScript("OnEditFocusLost", function() M.Safe(commitName) end)
  E.name:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  E.sizes = {}
  for i, n in ipairs(SIZES) do
    E.sizes[i] = K.Button(body, tostring(n), 32, function() setSize(n) end)
    at(E.sizes[i], 224 + (i - 1) * 36, Y1)
  end
  E.raid = K.Button(body, "No raid", 170, function(self) raidMenu(self) end)
  at(E.raid, 336, Y1)
  E.discard = K.Button(body, "Discard", 70, function(self) confirmDiscard(self) end)
  -- row 2: the status (or the warning, or the publish note) and Publish; Make draft on the form
  E.status = ns.Label(body, T.highlightSmall)
  E.status:SetWordWrap(false)
  at(E.status, 12, Y2 + 5)
  E.warn = ns.Label(body, T.highlightSmall)
  E.warn:SetWordWrap(false)
  at(E.warn, 12, Y2 + 5)
  color(E.warn, ns.ORANGE)
  E.note = ns.Label(body, T.disable)
  E.note:SetWordWrap(false)
  at(E.note, 12, Y2 + 5)
  E.publish = K.Button(body, "Publish", 76, edit(publish(false)))
  E.mine = K.Button(body, "Publish mine anyway", 136, edit(publish(true)))
  E.theirs = K.Button(body, "Take theirs", 96, edit(takeTheirs))
  E.make = K.Button(body, "Make draft", 100, function() makeDraft() end)
  E.addSignups = K.Button(body, "Add sign-ups", 96, edit(addSignups))
  E.addRaid = K.Button(body, "Add my raid", 92, edit(addRaid))
  E.pasteGroups = K.Button(body, "Paste groups", 100, function()
    pasting = (pasting == nil and open and open.id) or nil
    if not pasting then E.pasteBox:SetText("") end
    redraw()
  end)
  -- the typed groups box (#242, #294), in the guild list's place while it is open
  E.paste = K.Card(body, LIST_W, 100) or CreateFrame("Frame", nil, body)
  E.paste.head = ns.Label(E.paste, T.highlightSmall)
  E.paste.head:ClearAllPoints()
  E.paste.head:SetPoint("TOPLEFT", 8, -8)
  E.paste.head:SetWidth(LIST_W - 16)
  E.paste.head:SetText("One line a group: \"1: name, name, -, name\" (- is an empty seat, the number is optional). "
    .. "A line \"bench: name, name\" is the reserve. Fill groups seats them. A plain list of names: Add names.")
  E.paste.inset, E.pasteBox = ns.InsetTextBox(E.paste, 0)
  E.paste.inset:ClearAllPoints()
  E.paste.inset:SetPoint("TOPLEFT", 8, -86)
  E.paste.inset:SetPoint("BOTTOMRIGHT", -8, 34)
  E.fill = K.Button(E.paste, "Fill groups", 88, edit(fillGroups))
  E.fill:ClearAllPoints()
  E.fill:SetPoint("BOTTOMLEFT", 8, 6)
  E.addNames = K.Button(E.paste, "Add names", 88, edit(addNames))
  E.addNames:ClearAllPoints()
  E.addNames:SetPoint("BOTTOMLEFT", 102, 6)
  E.paste:Hide()
  -- the bar under the class counts: the hint, an error, or the picked name with its three buttons
  E.hint = ns.Label(body, T.highlightSmall)
  E.hint:SetWordWrap(false)
  E.toReserve = K.Button(body, "To reserve", 80, function() M.Safe(movePicked, "reserve") end)
  E.takeOut = K.Button(body, "Take out", 70, function() M.Safe(movePicked, "out") end)
  E.cancel = K.Button(body, "Cancel", 60, function()
    sel = nil
    redraw()
  end)
  E.people = buildPeople(body)
  -- any way of closing the window (Close, Escape, a discard) ends the edit; the typed name is kept first
  RW.onHide = function()
    if open and open.kind ~= "held" then
      if E.name then M.Safe(commitName) end
      open, sel, pasting, noted, E.err, E.said = nil, nil, nil, nil, nil, nil
      E.pasteBox:SetText("")
    end
    E.ghost:Hide()
    ns.RefreshPage()
  end
  RW.onSize = drawWindow
end

-- The card on the page: a held roster only; a draft or the form shows in the window.
local function draw(card, view, _, _, L)
  L = L or ns.Layout()
  card:ClearAllPoints()
  card:SetPoint("TOPLEFT", L.listW + L.gap, -38)
  card:SetSize(L.viewW, L.cardH)
  if not open then return gone(card) end
  if open.kind ~= "held" then
    showHeld(card, { "title" })
    at(E.title, 12, 12)
    E.title:SetText(EDITING)
    return
  end
  drawHeld(card, view, L)
end

ns.Cards.roster = { build = build, draw = draw }

-- The window follows the page's redraws (a guild list read, a record arriving, an edit).
local baseRefresh = ns.RefreshPage
function ns.RefreshPage(...)
  baseRefresh(...)
  if E.win then M.Safe(drawWindow) end
end
M.On("rosterRead", function() M.Safe(drawWindow) end)

-- A raid leader who is not an officer has no way to publish, so their own draft linked to a raid stands in for the
-- raid's lineup where there is none: the invite list's From roster and Sort groups read ev.lineup (#302, q222). It is
-- a read-only table made from the draft; nothing about it is saved or sent.
function ns.View()
  local view = baseView()
  local list = drafts()
  if demo() or next(list) == nil or officer() or not may() then return view end
  for _, ev in ipairs(view.events or {}) do
    if ev.lineup == nil and ev.id ~= nil then
      for id, d in pairs(list) do
        if type(d) == "table" and d.event == ev.id and readable(d) then
          ev.lineup = { key = "d" .. tostring(id), name = d.name, size = d.size, event = d.event, at = d.made,
            made = d.made, draft = true, groups = d.groups, reserve = d.reserve } -- shared with the draft: read only
          break
        end
      end
    end
  end
  return view
end
