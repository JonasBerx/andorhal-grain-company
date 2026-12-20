local _, ns = ...
if not ns.M then return end
-- InvitesView.lua: ticket 57 (stages 1, 3, 4, 5, 6; wave 4). The Tonight tab's slot (ns.DrawTonight: the three-step
-- strip, the Invite section, the status line and the Groups row, scrolling when taller than the slot), the session's
-- "all lists" choice (ns.AllLists / ns.SetAllLists, memory only), the Tonight section at the top of the Sign-ups panel
-- (ns.DrawInviteLists, drawn only through the panel's P.draw helpers; with the Tonight tab only while the choice is
-- on) and the summary in the Groups tab's slot (ns.DrawInvites, whose Invites button opens the Tonight tab). The
-- Tonight section also shows each row's invite result (declined, in another group, not found; ns.InviteResult), and,
-- only while the keyword option is on (ns.KeywordState), the Keyword and Announce buttons, the gold ON line and the
-- "Asked for an invite" list; with a function missing there is no mark and no keyword row.
-- Nothing acts without a click: Invite, Invite next, Whisper, Copy missing, Setup, Sort groups, Keyword, Announce and
-- the source switch run only from OnClick, each through a function looked up on ns at click time (Tools.lua holds the
-- acting side, including the one exception, a keyword whisper's invite while the switch is on; InviteRules.lua the
-- rules).

local M = ns.M
local K = M.Kit
local T = K.Tokens.text -- a text role is read in a function only (made on the first read)
local STALE = "In combat, last read: "
local NONE = "In combat: the group is read after the fight."
local GONE = "This raid is no longer in the list: nothing was moved." -- a Sort groups click whose raid dropped out
local GONE_KW = "This raid is no longer in the list: nothing was switched." -- a Keyword or Announce click, the same
-- A result of this session's invites (ns.InviteResult) as the row's mark.
local MARK = { declined = "declined", busy = "in another group", notfound = "not found" }
-- The Tonight tab's slot (plan revision 4, Layout): heights, the two width sets (wide from 412) and its lines.
local LINE_H, BASE_H, ROW_P = 63, 96, 24 -- the line form's answer; strip, heading, bar and status; one row
local NARROW = { source = 92, copy = 84, invite = 84, all = 54, name = 84 }
local WIDE = { source = 110, copy = 100, invite = 100, all = 70, name = 104 }
local TIGHT = { source = 84, copy = 76, invite = 78, all = 54, name = 84 } -- under 332: the smallest window, scrolled
local SB = 22 -- the scrollbar's room on the right (ns.ScrollArea)
local GONE_DONE = "This raid is no longer in the list: nothing was done." -- a Tonight tab click, the same
local NO_READ = "In combat: read after the fight"
local NOBODY = "Nobody is invited, offline or a stand-in online."
local STEPS = { "Sign-ups", "Invite", "Setup", "Groups", "Ready check" } -- #296; 1 and 3 (#266) are buttons, 4 when this client may edit the roster
local SEP = " \194\183 "

local function noPipes(s) return (string.gsub(tostring(s or ""), "|", "")) end

-- The session's "all lists" choice: the Sign-ups tab shows its Tonight section and bar while it is on. Never saved.
local allLists = false
function ns.AllLists() return allLists end
function ns.SetAllLists(on) allLists = (on == true) end

-- A Whisper row's words for the raid titled title (already without pipes): signed up, else on the roster.
local function invitedWords(title, signed)
  return "Raid tonight: " .. title .. (signed and ". You are signed up: an invite is on its way, or whisper me."
    or ". You are on the roster: an invite is on its way, or whisper me.")
end

-- A row's result mark (ns.InviteResult) and "(no sign-up)", or nil.
local function noSignup(w)
  local result = type(ns.InviteResult) == "function" and ns.InviteResult or nil
  local mark = result and w.key ~= nil and MARK[result(w.key)] or nil
  if mark then return w.nosignup and (mark .. " (no sign-up)") or mark end
  return w.nosignup and "(no sign-up)" or nil
end

-- The summary line of st: "In combat, last read: " before a stale read; the combat line when there is no read.
local function lineOf(st)
  if st.none then return NONE end
  local R = ns.InviteRules
  local text = (type(R) == "table" and type(R.Line) == "function") and R.Line(st) or ""
  return st.stale and (STALE .. text) or text
end

-- A row's role word: the sign-up's role when it has one, else the seat's letter as a word (never a bare letter).
local SEAT_ROLE = { T = "Tank", H = "Healer", D = "DPS" }
local function roleOf(w)
  local s = w.signup and w.signup.role
  if type(s) == "string" and s ~= "" then return s end
  return SEAT_ROLE[w.role] or w.role
end

local function hasLineup(ev) return type(ev.lineup) == "table" and type(ev.lineup.groups) == "table" end

-- The record for ev as the store holds it now (ns.View(), by key, else id), or nil when it dropped out. A click acts
-- on this, never on the draw's ev: the store redraws up to a second after a change (Store.lua refreshSoon).
local function current(ev)
  local view = type(ns.View) == "function" and ns.View() or nil
  local events = type(view) == "table" and type(view.events) == "table" and view.events or {}
  for _, x in ipairs(events) do
    if (ev.key ~= nil and x.key == ev.key) or (ev.key == nil and ev.id ~= nil and x.id == ev.id) then return x end
  end
  return nil
end

-- Sort groups is offered on the roster source with someone in the wrong group.
local function sortShown(st)
  return st.source == "roster" and not st.none and type(st.counts) == "table" and (st.counts.wrong or 0) > 0
end

-- ev, st (ns.InviteState), D = { PW, roleShown, nameW, ev, rows, me }, py, t -> py below the section.
function ns.DrawInviteLists(P, ev, st, D, py, t)
  local d = P.draw
  py = d.line(lineOf(st), py)
  if st.none then return py end -- no read in combat: nothing made up
  -- the button row: Copy missing and, with a lineup, the source switch
  d.button("Copy missing", 10, py, 110, function()
    local copy = ns.CopyMissing
    if type(copy) ~= "function" then return end
    local line = copy(ev)
    if line then d.say(line) end
  end)
  if hasLineup(ev) then
    local source = ns.InviteSource
    local cur = type(source) == "function" and source(ev) or "signups"
    d.button(cur == "roster" and "From roster" or "From sign-ups", 124, py, 110, function()
      local set = ns.SetInviteSource
      if type(set) ~= "function" then return end
      local done, why = set(cur == "roster" and "signups" or "roster")
      if not done then
        if why then d.say(why) end
        return
      end
      d.first()
      M.RefreshPage()
    end)
  end
  py = py + 26
  -- the keyword row, offered only while the option is on; a click acts on the raid as the store holds it now
  local kwState = type(ns.KeywordState) == "function" and ns.KeywordState(ev) or nil
  if type(kwState) ~= "table" then kwState = nil end
  if kwState and kwState.allowed then
    local function kwButton(text, x, name)
      d.button(text, x, py, 110, function()
        local now = current(ev)
        if not now then return d.say(GONE_KW) end
        local act = ns[name]
        if type(act) ~= "function" then return end
        local line = act(now)
        if line then d.say(line) end
        M.RefreshPage()
      end)
    end
    kwButton(kwState.on and "Keyword: on" or "Keyword: off", 10, "KeywordClick")
    kwButton("Announce", 124, "KeywordAnnounce")
    py = py + 26
    if kwState.on then
      d.heading("Keyword invites are ON: whisper " .. noPipes(ns.InviteRules.KeywordQuote(kwState.keyword)), py)
      py = py + 18
    end
  end
  -- Sort groups here too: this section is the Tonight tab's overflow (All lists, with Back to Tonight; 137-q3)
  if sortShown(st) then -- its own row: three 110 buttons do not fit the smallest window
    d.button("Sort groups", 10, py, 110, function()
      local sort, now = ns.SortClick, current(ev)
      if not now then return d.say(GONE) end
      if type(sort) == "function" then d.say(sort(now)) end
    end)
    py = py + 26
  end
  -- #186: Re-form raid (InviteReform.lua). The promote list is ticked only in Setup's right-click menu (q217).
  if type(ns.ReformClick) == "function" then
    d.button("Re-form raid", 10, py, 110, function()
      local line = ns.ReformClick()
      if line then d.say(line) end
    end)
    py = py + 26
  end
  -- the sections
  local title = noPipes(ev.title)
  local SIGNED, ROSTER = invitedWords(title, true), invitedWords(title, false)
  local SIGNUP = "Raid tonight: " .. title .. ". Please sign up on Discord (Raid-Helper) or tell me if you can't come."
  local tl = ns.TonightLists
  local lists = type(tl) == "function" and tl(ev, D.me, t, date) or nil
  local may = lists and lists.mayInvite and true or false
  local nameW = (D.roleShown and 150 or D.PW - 156) - 34 - 6

  local function heading(text, n, always)
    if n == 0 and not always then return false end
    d.heading(n == 0 and (text .. ": nobody") or (text .. " (" .. n .. ")"), py)
    py = py + 18
    return true
  end
  -- One row: with words, a button row (Whisper, and Invite when invite) as today's Tonight rows; else a plain line.
  local function row(w, words, invite, marker)
    local f
    local role = roleOf(w)
    -- #292: the Discord name of a Discord-only sign-up (unmatched, or matched to a character): its plain line carries
    -- the Pick character button, so it is a button high and its name is narrowed to leave the button room
    local disc = (w.nochar and w.name) or w.discord
    if disc and words then disc = nil end -- a Whisper and Invite row has no room: change it in the sign-up list below
    if words then
      if role then d.icon(role, py + 4) end
      f = d.name(w.name, py + 6, nameW)
      d.role(D, role, 150, py + 6)
      local member = d.rowOf(D.rows or {}, w.name) -- whisper the guild's spelling, the name Invite reaches
      local plain = noPipes(member and member.name or w.name)
      d.button("Whisper", D.PW - 156, py, 80, function()
        local whisper = ns.Whisper
        if type(whisper) == "function" then whisper(plain, words) end
      end)
      if invite then
        local s = { character = w.name, key = w.key, kind = "primary" }
        local b = d.button("Invite", D.PW - 70, py, 70, function()
          local click = ns.InviteClick
          if may and type(click) == "function" then d.say(click(ev, s)) end
        end)
        b:SetEnabled(may)
      end
      py = py + 26
    else
      local dy = disc and 3 or 0
      if role then d.icon(role, py + dy) end
      f = d.name(w.name, py + 2 + dy, disc and (D.roleShown and nameW or math.max(40, D.PW - 258)) or nameW)
      if disc then d.pick(py, disc, not w.nochar) end
      py = py + (disc and 26 or 17)
    end
    d.colour(f, d.rowOf(D.rows or {}, w.name), w.class)
    -- #197: a Discord-only sign-up's tag; #292: a matched one shows its Discord name and why
    if w.nochar then d.noChar(f) elseif w.via and w.discord then d.matched(f, w.discord, w.via, marker)
    elseif marker then d.marker(f, marker) end
  end
  local function pick(list, test)
    local out = {}
    for _, w in ipairs(list or {}) do if test(w) then out[#out + 1] = w end end
    return out
  end

  -- the players who whispered the keyword, until they are in the raid or invited
  local asked = {}
  if kwState and type(kwState.asked) == "table" then
    local taken = {}
    for _, w in ipairs(st.list or {}) do
      if w.key and (w.state == "in" or w.state == "invited") then taken[w.key] = true end
    end
    for _, a in ipairs(kwState.asked) do
      if type(a) == "table" and a.name and not (a.key and taken[a.key]) then asked[#asked + 1] = a end
    end
  end
  if heading("Asked for an invite", #asked) then
    local ASKED = "Raid tonight: " .. title .. ". I saw your whisper: I will invite you when I can."
    for _, a in ipairs(asked) do row({ name = a.name, key = a.key }, ASKED, true) end
  end

  local online = pick(st.list, function(w) return w.state == "online" end)
  local headY = py
  heading("Tonight: online, not in the raid", #online, true)
  d.note(st.source == "roster" and "roster seats" or "primary and late sign-ups", headY)
  for _, w in ipairs(online) do row(w, w.signup and SIGNED or ROSTER, true, noSignup(w)) end
  local wrong = pick(st.list, function(w) return w.wrong end)
  if heading("Tonight: in the wrong group", #wrong) then
    for _, w in ipairs(wrong) do row(w, nil, false, "group " .. tostring(w.at) .. ", planned " .. tostring(w.group)) end
  end
  for _, s in ipairs({ { "invited", "Tonight: invited" }, { "offline", "Tonight: offline" },
      { "unknown", "Tonight: not in the guild roster" } }) do
    local rows = pick(st.list, function(w) return w.state == s[1] end)
    if heading(s[2], #rows) then
      for _, w in ipairs(rows) do row(w, nil, false, noSignup(w)) end
    end
  end
  local standins = st.standins or {}
  if heading("Tonight: stand-ins online", #standins) then
    for _, w in ipairs(standins) do row(w, w.signup and SIGNED or ROSTER, true, noSignup(w)) end
  end
  local extras = st.extras or {}
  if heading("Tonight: in the raid, not on the list", #extras) then
    for _, x in ipairs(extras) do row(x, nil, false, x.standin and "(stand-in)" or nil) end
  end
  local listed = {} -- a seated player with no answer is listed once, on the wanted list or among the stand-ins
  for _, group in ipairs({ st.list or {}, standins }) do
    for _, w in ipairs(group) do if w.key then listed[w.key] = true end end
  end
  local notSigned = {}
  for _, r in ipairs(lists and lists.notSigned or {}) do
    local key = ns.Key
    local k = type(key) == "function" and key(r.name) or nil
    if not (k and listed[k]) then notSigned[#notSigned + 1] = r end
  end
  heading("Tonight: online, not signed up", #notSigned, true)
  for _, r in ipairs(notSigned) do row({ name = r.name }, SIGNUP, false) end
  return py
end

-- Ticket 56's slot on the Groups tab: the summary line and an Invites button that opens the Tonight tab (ns.ShowTab;
-- without it, the Sign-ups tab as before), for a viewer on a complete raid tonight with room for a button; otherwise
-- everything it made is hidden. Sort groups sits on the Tonight tab only (137-q3). Never throws.
function ns.DrawInvites(box, ev)
  if type(box) ~= "table" then return end
  M.Safe(function() -- a fault is recorded by the hub, never thrown
    local w = box.gsInvites
    if type(w) ~= "table" then w = nil end -- a frame may answer a method for an unknown field
    local function hide()
      if w then w.line:Hide(); w.button:Hide() end
    end
    local t = M.Compat.call("GetServerTime")
    local sees, tonight, state = ns.SeesInvites, ns.Tonight, ns.InviteState
    local h = box:GetHeight()
    if not (type(ev) == "table" and ev.complete and type(t) == "number" and type(h) == "number" and h >= 22
        and type(sees) == "function" and sees() == true and type(tonight) == "function" and tonight(ev, t, date)
        and type(state) == "function") then
      return hide()
    end
    local st = state(ev, t)
    if type(st) ~= "table" then return hide() end
    if not w then
      w = { line = ns.Label(box, T.highlightSmall), button = K.Button(box, "Invites", 80) }
      w.line:SetWordWrap(true)
      w.line:SetTextColor(ns.GREY[1], ns.GREY[2], ns.GREY[3])
      w.button:SetScript("OnClick", function()
        M.Safe(function()
          if type(ns.ShowTab) == "function" then return ns.ShowTab("tonight") end
          local ps = ns.PageState
          if type(ps) == "table" then ps.tab = "signups" end
          M.RefreshPage()
        end)
      end)
      box.gsInvites = w
    end
    w.button:ClearAllPoints()
    w.button:SetPoint("TOPRIGHT", 0, 0)
    w.button:Show()
    w.line:ClearAllPoints()
    w.line:SetPoint("TOPLEFT", 0, -4)
    w.line:SetWidth(math.max(1, (box:GetWidth() or 0) - 88))
    w.line:SetHeight(math.min(h, 28))
    w.line:SetText(lineOf(st))
    w.line:Show()
  end)
end

-- ---------- the Tonight tab's slot (wave 4) ----------

-- The same raid as a: by key when a has one, else by id (current()'s rule).
local function sameRaid(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  if a.key ~= nil then return b.key == a.key end
  return a.id ~= nil and b.id == a.id
end

-- Shows f at (x, y) in its parent (y positive downwards), width wd and, when given, height ht.
local function place(f, x, y, wd, ht)
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", x, -y)
  f:SetWidth(wd)
  if ht then f:SetHeight(ht) end
  f:Show()
end

-- A click's line held in the status line (o53), then a redraw.
local function hold(w, line)
  if type(line) == "string" then w.held = line end
  M.RefreshPage()
end

-- A click that acts on the raid: on the record the store holds now, or the gone line and nothing done (AC5).
local function acting(w, fn)
  return function()
    local now = w.ev and current(w.ev)
    if not now then return hold(w, GONE_DONE) end
    hold(w, fn(now))
  end
end

-- The slot's pieces, made once on the first draw on the child of the slot's one scroll area; every OnClick is set here
-- and reads what each draw stores.
local function build(slot)
  local w = { all = {}, rows = {}, cells = {} }
  w.scroll, w.child = ns.ScrollArea(slot)
  w.all[1] = w.scroll
  local function label(font, justify, grey, parent)
    local f = ns.Label(parent or w.child, font, justify)
    f:SetWordWrap(false)
    if grey then f:SetTextColor(ns.GREY[1], ns.GREY[2], ns.GREY[3]) end
    w.all[#w.all + 1] = f
    return f
  end
  local function button(text, fn)
    local b = K.Button(w.child, text, 80)
    b:SetScript("OnClick", function() M.Safe(fn) end)
    w.all[#w.all + 1] = b
    return b
  end
  for i = 1, #STEPS do
    local c = { num = label(T.small), state = label(T.highlightSmall, nil, true) }
    c.num:SetText(tostring(i))
    if i == 1 then
      -- #296: the Sign-ups step: a click opens the Sign-ups tab
      c.title = button("Sign-ups", function() if type(ns.ShowTab) == "function" then ns.ShowTab("signups") end end)
    elseif i == 3 then
      -- #266: Setup (Setup.lua): a left click sets the raid up, a right click opens its options; the summary under it
      c.title = K.Button(w.child, STEPS[i], 80)
      w.all[#w.all + 1] = c.title
      c.title:RegisterForClicks("LeftButtonUp", "RightButtonUp")
      c.title:SetScript("OnEnter", function(self)
        M.Safe(ns.Hint, self, "Left-click: set up the raid.", "Right-click: options.")
      end)
      c.title:SetScript("OnLeave", function() M.Safe(ns.HideHint) end)
      c.title:SetScript("OnClick", function(self, mouse)
        M.Safe(function()
          if mouse == "RightButton" then
            if type(ns.SetupMenu) == "function" then ns.SetupMenu(self) end
          elseif type(ns.SetupClick) == "function" then
            hold(w, ns.SetupClick())
          end
        end)
      end)
    else
      c.title = label(T.highlightSmall)
      c.title:SetText(STEPS[i])
      c.state:SetWordWrap(true)
      if i == 4 then -- the Groups step's second action: the roster window (#302), when this client may edit the roster
        c.edit = button("Groups", acting(w, function(now)
          local open = ns.EditRaidRoster
          if type(open) ~= "function" then return end
          local done, why = open(now)
          if not done then return why end
        end))
      end
    end
    w.cells[i] = c
  end
  w.head = label(T.small)
  w.status = label(T.highlightSmall, nil, true, slot) -- on the slot itself: it never scrolls
  w.groups = label(T.highlightSmall)
  w.note = label(T.highlightSmall, nil, true)
  w.note:SetText("Out of combat only; one pass per click.")
  w.source = button("From roster", acting(w, function(now)
    local set, source = ns.SetInviteSource, ns.InviteSource
    if type(set) ~= "function" or type(source) ~= "function" then return end
    local done, why = set(source(now) == "roster" and "signups" or "roster") -- the source at the click (f7)
    if not done then return why end
  end))
  w.copy = button("Copy missing", acting(w, function(now)
    local copy = ns.CopyMissing
    if type(copy) == "function" then return copy(now) end
  end))
  w.invite = button("Invite next", acting(w, function(now)
    local run = ns.RunInvite -- the step /gsraids invite runs too (Tools.lua)
    if type(run) == "function" then return run(now) end
  end))
  w.lists = button("All lists", function()
    ns.SetAllLists(true)
    if type(ns.ShowTab) == "function" then return ns.ShowTab("signups") end
    local ps = ns.PageState
    if type(ps) == "table" then ps.tab = "signups" end
    M.RefreshPage()
  end)
  w.sort = button("Sort groups", acting(w, function(now)
    local sort = ns.SortClick
    if type(sort) == "function" then return sort(now) end
  end))
  for _, f in ipairs(w.all) do f:Hide() end -- each draw shows what it places
  return w
end

-- Row k of the pool, made when first needed; its clicks read row.player, row.words and row.may.
local function rowOf(w, k)
  local r = w.rows[k]
  if r then return r end
  r = { name = ns.Label(w.child, T.highlightSmall), where = ns.Label(w.child, T.highlightSmall) }
  r.name:SetWordWrap(false)
  r.where:SetWordWrap(false)
  r.where:SetTextColor(ns.GREY[1], ns.GREY[2], ns.GREY[3])
  r.whisper = K.Button(w.child, "Whisper", 70)
  r.whisper:SetScript("OnClick", function()
    M.Safe(acting(w, function()
      local whisper = ns.Whisper
      if r.player and type(whisper) == "function" then whisper(r.player.plain, r.words) end
    end))
  end)
  r.invite = K.Button(w.child, "Invite", 70)
  r.invite:SetScript("OnClick", function()
    M.Safe(acting(w, function(now)
      local click = ns.InviteClick
      if r.player and r.may and type(click) == "function" then
        return click(now, { character = r.player.name, key = r.player.key, kind = "primary" })
      end
    end))
  end)
  for _, f in ipairs({ r.name, r.where, r.whisper, r.invite }) do w.all[#w.all + 1] = f end
  w.rows[k] = r
  return r
end

-- The status line: a held click's line, else who is invited, offline or a stand-in online (no pipes, plain grey).
local function statusOf(w, st)
  if w.held then return w.held end
  if st.none then return NONE end
  local parts = {}
  local function part(title, list)
    if #list == 0 then return end
    local names = {}
    for i, x in ipairs(list) do names[i] = noPipes(x.name) end
    parts[#parts + 1] = title .. " (" .. #list .. ") " .. table.concat(names, ", ")
  end
  local invited, offline = {}, {}
  for _, x in ipairs(st.list or {}) do
    if x.state == "invited" then invited[#invited + 1] = x
    elseif x.state == "offline" then offline[#offline + 1] = x end
  end
  part("Invited", invited)
  part("Offline", offline)
  part("Stand-ins online", st.standins or {})
  return #parts > 0 and table.concat(parts, SEP) or NOBODY
end

-- The strip's five states (Lines): Sign-ups (the count), Invite, Setup (its options' summary), Groups, Ready check.
local function stepStates(ev, st)
  local c = type(st.counts) == "table" and st.counts or {}
  local inv, sort
  if st.none then
    inv, sort = NO_READ, NO_READ
  else
    local pre = st.stale and "In combat: " or ""
    inv = pre .. (tonumber(c["in"]) or 0) .. " of " .. (tonumber(c.total) or 0) .. " in the raid"
    local kw = type(ns.KeywordState) == "function" and ns.KeywordState(ev) or nil
    if type(kw) == "table" and kw.on == true then inv = inv .. ", keyword on" end
    local wrong = tonumber(c.wrong) or 0
    if not hasLineup(ev) then sort = "no roster linked"
    elseif st.source ~= "roster" then sort = "list from sign-ups"
    elseif wrong > 0 then sort = wrong .. " in the wrong group"
    else sort = "groups match the roster" end
    sort = pre .. sort
  end
  local ready = type(ns.ReadyStep) == "function" and ns.ReadyStep() or nil
  ready = type(ready) == "string" and (string.gsub(ready, "|", "||")) or "no ready check yet"
  local setup = type(ns.SetupStep) == "function" and ns.SetupStep() or nil
  setup = type(setup) == "string" and (string.gsub(setup, "|", "||")) or ""
  local n = type(ev.signups) == "table" and #ev.signups or 0
  return { n .. " signed up", inv, setup, sort, ready }
end

-- slot, ev, L, view -> the height drawn (0 when nothing is); (slot, nil) hides every piece and answers nothing.
-- Drawn for a viewer on a complete raid tonight in a slot of 63 or more; content taller than the slot scrolls in it, so
-- every row can be reached (#162). A fault, or ns.InviteState answering a non-table there, turns the all-lists choice
-- on so the Sign-ups tab keeps the invite tools. Never throws.
function ns.DrawTonight(slot, ev, L, view)
  if type(slot) ~= "table" then return ev ~= nil and 0 or nil end
  local good, h = M.Safe(function()
    local w = rawget(slot, "gsTonight") -- a frame may answer a method for an unknown field
    if type(w) ~= "table" then w = nil end
    if w then for _, f in ipairs(w.all) do f:Hide() end end
    if ev == nil then
      if w then w.held = nil end
      return nil
    end
    local t = M.Compat.call("GetServerTime")
    local SH = slot:GetHeight()
    local sees, tonight, state = ns.SeesInvites, ns.Tonight, ns.InviteState
    if not (type(ev) == "table" and ev.complete and type(t) == "number"
        and type(sees) == "function" and sees() == true and type(tonight) == "function" and tonight(ev, t, date)
        and type(state) == "function") then
      return 0
    end
    if not (type(SH) == "number" and SH >= LINE_H) then -- no room: the Sign-ups tab keeps the invite tools
      ns.SetAllLists(true)
      return 0
    end
    local st = state(ev, t)
    if type(st) ~= "table" then
      ns.SetAllLists(true)
      return 0
    end
    if not w then
      w = build(slot)
      slot.gsTonight = w
    end
    ns.SetAllLists(false) -- a Tonight draw that reaches the strip ends the choice (o47)
    local same = sameRaid(w.ev, ev)
    if not same then w.held = nil end
    w.ev = ev
    local online = {}
    for _, x in ipairs(st.list or {}) do if x.state == "online" then online[#online + 1] = x end end
    local n = #online
    local wrong = (type(st.counts) == "table" and tonumber(st.counts.wrong)) or 0
    local G = 0 -- the Groups row's height
    if hasLineup(ev) and st.source == "roster" then G = wrong > 0 and 30 or 16 end
    -- the line form: a combat read, or a short slot with nobody to list. Else the whole content, scrolled when taller.
    local line = st.none or (SH < BASE_H and n == 0)
    local full = line and LINE_H or BASE_H + ROW_P * n + G
    local over = full > SH
    local W = slot:GetWidth() - (over and SB or 0)
    local S = W >= 412 and WIDE or W >= 332 and NARROW or TIGHT
    -- scrolled, the status line holds the slot's foot (a click's answer shows) and the area ends above it
    local areaH, childH = over and SH - 16 or full, over and full - 14 or full
    place(w.scroll, 0, 0, W, areaH)
    w.child:SetSize(W, childH)
    -- a redraw of the same raid keeps its place, up to the new end (the template does not pull it back); another starts
    -- at the top
    w.scroll:SetVerticalScroll(same and math.min(w.scroll:GetVerticalScroll() or 0, childH - areaH) or 0)
    local bar = w.scroll.ScrollBar
    if type(bar) == "table" then bar:SetShown(over) end
    local BH = K.Tokens.space.buttonH
    -- the strip
    local states = stepStates(ev, st)
    local colW = math.floor((W - 28) / 5)
    local mayEdit = type(ns.MayEditRoster) == "function" and ns.MayEditRoster() == true
      and type(ns.EditRaidRoster) == "function"
    for i, c in ipairs(w.cells) do
      local x = (i - 1) * (colW + 7)
      place(c.num, x, 0, 12, 12)
      local title = (i == 4 and mayEdit) and c.edit or c.title
      if i == 1 or i == 3 or title == c.edit then -- a button on the top row, its one-line summary under it
        place(title, x + 14, 0, colW - 14, BH)
        place(c.state, x + 14, 24, colW - 14, 14)
      else
        place(title, x + 14, 0, colW - 14, 12)
        place(c.state, x + 14, 13, colW - 14, 25)
      end
      c.state:SetText(states[i])
    end
    w.status:SetText(statusOf(w, st))
    -- the line form: the status line and All lists under the strip
    if line then
      place(w.status, 0, 45, W - S.all - 6, 14)
      place(w.lists, W - S.all, 41, S.all, BH)
      return LINE_H
    end
    -- the heading row and the bar row
    place(w.head, 0, 41, W, 14)
    w.head:SetText("Online, not in the raid (" .. n .. ")")
    local x = 0
    if hasLineup(ev) then
      local source = ns.InviteSource
      local cur = type(source) == "function" and source(ev) or "signups"
      w.source:SetText(cur == "roster" and "From roster" or "From sign-ups")
      place(w.source, 0, 57, S.source, BH)
      x = S.source + 6
    end
    place(w.copy, x, 57, S.copy, BH)
    w.invite:SetText(ns.Text.InviteNext(ns.DB().batch or 5))
    place(w.invite, x + S.copy + 6, 57, S.invite, BH)
    place(w.lists, W - S.all, 57, S.all, BH)
    -- the rows, then the status line and the Groups row; scrolled, the Groups row sits above the rows (Sort groups is
    -- there without scrolling)
    local sy = over and SH - 14 or 82 + ROW_P * n
    local gy = over and 82 or sy + 16
    local top = over and 82 + G or 82
    local tl = ns.TonightLists
    local lists = type(tl) == "function" and tl(ev, ns.MyKey(), t, date) or nil
    local may = type(lists) == "table" and lists.mayInvite and true or false
    local title = noPipes(ev.title)
    local all = type(RAID_CLASS_COLORS) == "table" and RAID_CLASS_COLORS or nil
    for i = 1, n do
      local p, r = online[i], rowOf(w, i)
      local y = top + ROW_P * (i - 1)
      local member = type(ns.Member) == "function" and ns.Member(p.name) or nil -- the guild's spelling, as Sign-ups
      local spelled = type(member) == "table" and member.name or p.name
      r.player = { name = p.name, key = p.key, plain = noPipes(spelled) }
      r.words, r.may = invitedWords(title, p.signup ~= nil), may
      place(r.name, 0, y, S.name, BH)
      r.name:SetText(noPipes(p.name))
      local cc = all and p.class and all[p.class]
      if type(cc) == "table" and cc.r then r.name:SetTextColor(cc.r, cc.g, cc.b)
      else r.name:SetTextColor(ns.WHITE[1], ns.WHITE[2], ns.WHITE[3]) end
      local where = {}
      if st.source == "roster" and p.group then where[#where + 1] = "group " .. tostring(p.group) end
      where[#where + 1] = roleOf(p)
      where[#where + 1] = noSignup(p)
      place(r.where, S.name + 4, y, W - 146 - 6 - (S.name + 4), BH)
      r.where:SetText(noPipes(table.concat(where, SEP)))
      place(r.whisper, W - 146, y, 70, BH)
      place(r.invite, W - 70, y, 70, BH)
      r.invite:SetEnabled(may)
    end
    place(w.status, 0, sy, W, 14)
    if G == 30 then
      place(w.groups, 0, gy, W - 102, 14)
      w.groups:SetText(wrong == 1 and "1 raider is not in their roster group."
        or (wrong .. " raiders are not in their roster group."))
      place(w.note, 0, gy + 14, W - 102, 14)
      place(w.sort, W - 96, gy + 3, 96, BH)
    elseif G == 16 then
      place(w.groups, 0, gy, W, 14)
      w.groups:SetText("Everyone is in their roster group.")
    end
    return math.min(full, SH)
  end)
  if good then return h end
  if ev ~= nil then
    ns.SetAllLists(true) -- a fault: the Sign-ups tab keeps its Tonight section and the invite bar
    return 0
  end
end
