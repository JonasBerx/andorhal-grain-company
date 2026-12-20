local _, ns = ...
if not ns.M then return end

-- The chosen raid's lower half (right card, plan Task 5): the people panel (the kit's panel fill and its own
-- ScrollFrame) with the sign-ups by kind and No answer (bench included); for a viewer (ns.SeesInvites) on a complete
-- raid today the Tonight section first (ns.DrawInviteLists, InvitesView.lua, through P.draw); the viewer's invite bar
-- above the card's bottom rim. With the Tonight tab (ns.ShowTab and ns.DrawTonight) that raid's section and bar show
-- here only while the all-lists choice is on (ns.AllLists), under a Back to Tonight button. Everything is drawn on
-- card.body. A name is its own FontString, only ns.Escape'd, its class colour set with SetTextColor (d635); the grey
-- "(online)" / "(offline)" marker is a second FontString. Nothing runs without a click: Whisper, Invite and Invite
-- next sign-ups act only from OnClick, through ns.Whisper and ns.InviteClick (Tools.lua), looked up at call time.

local M = ns.M
local K = M.Kit
local C, T = K.Tokens.colour, K.Tokens.text -- a text role is read in a function only (made on the first read)
local BUTTON_H = K.Tokens.space.buttonH -- the kit's button height, read once for the per-draw row buttons
local SB = 22 -- the scrollbar's room on the right (plan section 2)
local KINDS = { "primary", "late", "tentative", "bench", "absence" }
local KIND_TITLE = { primary = "Primary", late = "Late", tentative = "Tentative", bench = "Bench", absence = "Absence" }
local ROLE_ICON = { Tank = "tank", Healer = "heal", ["Melee DPS"] = "dps", ["Ranged DPS"] = "dps", DPS = "dps" }
local function esc(s) return ns.Escape(tostring(s or "")) end
local function grey(fs) fs:SetTextColor(ns.GREY[1], ns.GREY[2], ns.GREY[3]) end

-- A divider across its parent at y, x in from both edges (K.Divider may answer nil).
local function rule(d, x, y)
  if not d then return end
  d:ClearAllPoints()
  d:SetPoint("TOPLEFT", x, y)
  d:SetPoint("TOPRIGHT", -x, y)
  d:Show()
end

local function at(f, x, y, point)
  f:ClearAllPoints()
  f:SetPoint(point or "TOPLEFT", x, y)
end

-- The roster row of a character name, or nil.
local function rowOf(rows, name)
  local key = name and ns.Key(name)
  return key and rows[key] or nil
end

-- The class colour of a name: the roster row r's class, else the sign-up's class upper-cased; white without a colour.
-- RAID_CLASS_COLORS is FrameXML (not in the API dataset): read guarded, as 0.2 read GameTooltip.
local function colour(fs, r, signupClass)
  local token = (r and r.class) or string.upper(tostring(signupClass or ""))
  local all = type(RAID_CLASS_COLORS) == "table" and RAID_CLASS_COLORS or nil
  local cc = all and token ~= "" and all[token]
  if type(cc) == "table" and cc.r then
    fs:SetTextColor(cc.r, cc.g, cc.b)
  else
    fs:SetTextColor(ns.WHITE[1], ns.WHITE[2], ns.WHITE[3])
  end
end

-- ---------- pools (frames are reused on every draw) ----------

-- The next frame of P's kind pool, made on first use, shown.
local function take(P, kind)
  local pool = P.pools[kind]
  pool.n = pool.n + 1
  local f = pool[pool.n]
  if not f then
    f = P.make[kind]()
    pool[pool.n] = f
  end
  f:Show()
  return f
end

local function resetPools(P)
  for _, pool in pairs(P.pools) do
    for i = 1, #pool do pool[i]:Hide() end
    pool.n = 0
  end
end

-- #197: a Discord-only sign-up's grey tag after the name fs, with a hover naming the two link commands. The hover
-- never holds the Discord name; nothing goes to chat.
local NOCHAR = "(no character linked)"
local NOCHAR_TIP = "The member types /char claim Name in Discord, or an officer types /char assign @user Name."
local NOCHAR_ROOM = 54 -- the tag is about 120 px; a marker's 66 px gap before the role text is widened by this

-- The tag's hover (GameTooltip through the hub's compat call).
-- #292: a Discord-only sign-up resolved to a guild character; the hover says why (the Discord name is in the tag).
local MATCH_WHY = { ["same name"] = "The Discord name is the same as this character's name.",
  ["guild note"] = "This character's guild note holds the Discord name.", pick = "You picked this character on this client." }
local PICK_W = 96 -- the Pick character button

local function tipShow(self)
  local tip = M.Compat.Tooltip()
  if not tip then return end
  local why = rawget(self, "gsTip") -- a frame may answer a method for an unknown field
  tip:SetOwner(self, "ANCHOR_RIGHT")
  tip:SetText(why and "Matched to a character" or "No character linked")
  tip:AddLine(why or NOCHAR_TIP, C.grey[1], C.grey[2], C.grey[3], true)
  tip:Show()
end

local function rowButton(parent)
  local b = K.Button(parent, "")
  b:SetScript("OnClick", function(self) if self.gsClick then M.Safe(self.gsClick) end end)
  return b
end

function ns.BuildSignups(card)
  local body = card.body
  local P = {}
  card.signups = P
  P.panel = CreateFrame("Frame", nil, body)
  P.fill = P.panel:CreateTexture(nil, "ARTWORK")
  P.fill:SetAllPoints(P.panel)
  P.fill:SetColorTexture(C.panel[1], C.panel[2], C.panel[3], C.panel[4])
  P.tile = P.panel:CreateTexture(nil, "ARTWORK", nil, 1)
  P.tile:SetPoint("TOPLEFT", P.panel, "TOPLEFT", 0, 0)
  P.tile:SetPoint("TOPRIGHT", P.panel, "TOPRIGHT", 0, 0)
  P.tile:SetHeight(3)
  K.Atlas(P.tile, "_UI-Frame-InnerTopTile")
  P.scroll, P.child = ns.ScrollArea(P.panel)
  P.scroll:SetPoint("TOPLEFT", P.panel, "TOPLEFT", 0, -4)
  P.scroll:SetPoint("BOTTOMRIGHT", P.panel, "BOTTOMRIGHT", -SB, 4)
  local child = P.child
  P.tonightDiv = K.Divider(child)
  P.note = ns.Label(child, T.highlightSmall, "CENTER") -- CENTER: the game's default, as before ns.Label
  grey(P.note)
  P.note:SetText("primary and late sign-ups")
  local function fs(font, isGrey)
    return function()
      local f = ns.Label(child, font)
      f:SetWordWrap(false)
      if isGrey then grey(f) end
      return f
    end
  end
  P.make = {
    heads = fs(T.small), names = fs(T.highlightSmall), markers = fs(T.highlightSmall, true),
    roles = fs(T.highlightSmall, true),
    icons = function()
      local t = child:CreateTexture(nil, "ARTWORK")
      t:SetSize(14, 14)
      return t
    end,
    buttons = function() return rowButton(child) end,
    hovers = function()
      local h = CreateFrame("Frame", nil, child)
      h:EnableMouse(true)
      h:SetScript("OnEnter", function(self) M.Safe(tipShow, self) end)
      h:SetScript("OnLeave", ns.HideHint)
      return h
    end,
  }
  P.pools = { heads = { n = 0 }, names = { n = 0 }, markers = { n = 0 }, roles = { n = 0 }, icons = { n = 0 },
    buttons = { n = 0 }, hovers = { n = 0 } }
  -- the officer's bar
  P.barDiv = K.Divider(body)
  P.result = ns.Label(body, T.highlightSmall)
  P.result:SetWordWrap(true)
  grey(P.result)
  P.invite = K.Button(body, ns.Text.InviteNext(5), 160)
  P.invite:SetScript("OnClick", function()
    M.Safe(function()
      local click = ns.InviteClick
      if P.ev and type(click) == "function" then
        -- on a raid tonight the group is read again at click time, never the draw's P.st
        local state, st = ns.InviteState, nil
        if P.tonight and type(state) == "function" then st = state(P.ev) end
        P.first = false
        P.result:SetText(click(P.ev, nil, st))
      end
    end)
  end)
  -- ticket 57: the Tonight section's summary line (InvitesView.lua draws it through P.draw.line)
  P.line = ns.Label(child, T.highlightSmall)
  P.line:SetWordWrap(true)
  grey(P.line)
  -- #293: the Type sign-ups box (the paste box helper) with its Add and Cancel, and the line of what happened
  P.typeInset, P.typeBox = ns.InsetTextBox(child, ns.SignupText.MAX_TEXT)
  P.typeLine = ns.Label(child, T.highlightSmall)
  P.typeLine:SetWordWrap(true)
  grey(P.typeLine)
  P.all = {}
  for _, k in ipairs({ "typeInset", "typeLine", "panel", "tonightDiv", "note", "line", "barDiv", "result", "invite" }) do
    if P[k] then P.all[#P.all + 1] = P[k] end
  end
  for _, f in ipairs(P.all) do f:Hide() end
end

-- A role icon at (14, -y) by the role's atlas; hidden for a role it has none for.
local function icon(P, role, y)
  local key = ROLE_ICON[role]
  if not key then return end
  local t = take(P, "icons")
  at(t, 14, -y)
  K.Atlas(t, "groupfinder-icon-role-large-" .. key)
end

-- A name FontString at (34, -y), escaped.
local function nameText(P, text, y, width)
  local f = take(P, "names")
  at(f, 34, -y)
  f:SetWidth(width)
  f:SetText(esc(text))
  return f
end

-- The role FontString at (x, -y), only for a role with text and a panel wide enough (D.roleShown).
local function roleText(P, D, role, x, y)
  if (role or "") == "" or not D.roleShown then return end
  local rf = take(P, "roles")
  at(rf, x, -y)
  rf:SetText(esc(role))
end

local function noCharTag(P, fs)
  local m = take(P, "markers")
  m:ClearAllPoints()
  m:SetPoint("LEFT", fs, "RIGHT", 4, 0)
  m:SetText(NOCHAR)
  local h = take(P, "hovers")
  h:ClearAllPoints()
  h:SetAllPoints(m)
  return m
end

local function button(P, text, x, y, w, onClick)
  local b = take(P, "buttons")
  at(b, x, -y)
  b:SetSize(w, BUTTON_H)
  b:SetText(text)
  b:SetEnabled(true) -- a reused button may have been disabled by an earlier draw
  b.gsClick = onClick
  return b
end

-- #292: the grey "(discord name)" tag after a matched row's character name ("(name, auto)" for a match the rule made),
-- with its hover; extra (a row's own mark) goes first.
local function matchTag(P, fs, disc, via, extra)
  local m = take(P, "markers")
  m:ClearAllPoints()
  m:SetPoint("LEFT", fs, "RIGHT", 4, 0)
  m:SetText((extra and (extra .. " ") or "") .. "(" .. esc(disc) .. (via == "pick" and "" or ", auto") .. ")")
  local h = take(P, "hovers")
  h:ClearAllPoints()
  h:SetAllPoints(m)
  h.gsTip = MATCH_WHY[via]
  return m
end

-- #292: the Pick character button (Change on a matched row) at the right edge of the line at py; it opens the pick menu.
local function pickButton(P, py, disc, matched)
  local b
  b = button(P, matched and "Change" or "Pick character", P.PW - PICK_W - 4, py, PICK_W, function()
    if type(ns.PickMenu) == "function" then ns.PickMenu(b, disc) end
  end)
  return b
end

-- The name width of a Discord-only row: room for its tag, and without the role text for the button too.
local function discNameW(D)
  return D.roleShown and (D.nameW - NOCHAR_ROOM) or math.max(40, D.PW - 258)
end

-- One sign-up line (or a No answer line with role nil): icon, name, marker when the name has a roster row, role;
-- with no character (#197) the no-character tag, the name narrowed to leave it room. disc (#292) is the Discord name of
-- a Discord-only sign-up: its line is a button high with the Pick character button, and via (how it resolved) says the
-- name is a matched character's.
local function signupLine(P, rows, py, D, text, class, role, character, disc, via, typed)
  local dy = disc and 3 or 0
  if role then icon(P, role, py + dy) end
  local f = nameText(P, text, py + 2 + dy, disc and discNameW(D) or character and D.nameW or (D.nameW - NOCHAR_ROOM))
  local r = rowOf(rows, character)
  colour(f, r, class)
  if disc then
    if via then matchTag(P, f, disc, via) else noCharTag(P, f) end
    pickButton(P, py, disc, via ~= nil)
  elseif not character then
    noCharTag(P, f)
  elseif r then
    local m = take(P, "markers")
    m:ClearAllPoints()
    m:SetPoint("LEFT", f, "RIGHT", 4, 0)
    m:SetText((r.online and "(online)" or "(offline)") .. (typed and " typed" or ""))
  elseif typed then
    local m = take(P, "markers")
    m:ClearAllPoints()
    m:SetPoint("LEFT", f, "RIGHT", 4, 0)
    m:SetText("typed") -- #293: a sign-up typed on this client
  end
  roleText(P, D, role, D.PW - 180, py + 2 + dy)
end

local function heading(P, text, py)
  local h = take(P, "heads")
  at(h, 10, -py)
  h:SetText(text)
end

-- The panel's pooled helpers for InvitesView.lua (the P.draw seam; y positive downwards on P.child).
local function drawHelpers(P)
  return {
    heading = function(text, py) heading(P, text, py) end,
    name = function(text, py, width) return nameText(P, text, py, width) end,
    marker = function(fs, text)
      local m = take(P, "markers")
      m:ClearAllPoints()
      m:SetPoint("LEFT", fs, "RIGHT", 4, 0)
      m:SetText(text)
      return m
    end,
    noChar = function(fs) return noCharTag(P, fs) end,
    matched = function(fs, disc, via, extra) return matchTag(P, fs, disc, via, extra) end,
    pick = function(py, disc, matched) return pickButton(P, py, disc, matched) end,
    icon = function(role, py) icon(P, role, py) end,
    role = function(D, role, x, py) roleText(P, D, role, x, py) end,
    colour = colour,
    button = function(text, x, py, w, onClick) return button(P, text, x, py, w, onClick) end,
    rowOf = rowOf,
    say = function(line) P.first = false; P.result:SetText(line) end,
    first = function() P.first = true end,
    note = function(text, py)
      at(P.note, 0, -(py + 1), "TOPRIGHT")
      P.note:SetText(text)
      P.note:Show()
    end,
    line = function(text, py)
      at(P.line, 10, -py)
      P.line:SetWidth(P.PW - 20)
      P.line:SetHeight(28)
      P.line:SetText(text)
      P.line:Show()
      return py + 30
    end,
  }
end

-- #293: Type sign-ups. The button opens the box; Add types its text onto this client's sign-ups for the raid (never
-- sent) and answers in one line, with the words that named no guild member and an Add anyway button each.
local function typedBlock(P, ev, D, py)
  local function again() M.RefreshPage() end
  if P.typing then
    at(P.typeInset, 10, -py)
    P.typeInset:SetSize(D.PW - 20, 70)
    P.typeInset:Show()
    py = py + 74
    P.draw.button("Add", 10, py, 70, function()
      local line, notRead = ns.TypeSignups(ev.id, P.typeBox:GetText())
      P.typed = { key = ev.key, line = line or notRead or "", notRead = line and notRead or {} }
      if line then P.typeBox:SetText("") end
      P.typing = false
      again()
    end)
    P.draw.button("Cancel", 86, py, 70, function() P.typing = false; again() end)
  else
    P.draw.button("Type sign-ups", 10, py, 120, function() P.typing = true; again() end)
  end
  py = py + BUTTON_H + 4
  local r = P.typed
  if not (r and r.key == ev.key) then return py end
  at(P.typeLine, 10, -py)
  P.typeLine:SetWidth(D.PW - 20)
  P.typeLine:SetText(esc(r.line))
  P.typeLine:Show()
  py = py + 20
  if #r.notRead > 0 then
    heading(P, "Not read (" .. #r.notRead .. ")", py)
    py = py + 16
    for i, w in ipairs(r.notRead) do
      nameText(P, w.word, py + 2, math.max(40, D.PW - 160))
      P.draw.button("Add anyway", D.PW - 110, py, 100, function()
        local line = ns.TypeAnyway(ev.id, w)
        table.remove(r.notRead, i)
        r.line = line or r.line
        again()
      end)
      py = py + BUTTON_H + 2
    end
    py = py + 4
  end
  return py
end

function ns.DrawSignups(card, ev, view, rows, t, layout, top)
  local P = card.signups
  if not P then return end
  resetPools(P)
  for _, f in ipairs(P.all) do f:Hide() end
  P.ev = ev
  if not ev then
    P.key = nil
    return
  end
  rows = rows or {}
  local L = layout or ns.Layout()
  local IW = L.viewW - 24
  local PW = IW - SB
  local barY = L.cardH - 24 - 34
  local me = ns.MyKey()
  local sees = ns.SeesInvites
  local viewer = type(sees) == "function" and sees() == true
  if P.key ~= ev.key then
    P.key = ev.key
    P.scroll:SetVerticalScroll(0)
    P.first = true -- the result line holds its first words until an invite click answers in it
    P.typing, P.typed = false, nil
  end
  -- ticket 57: a viewer on a complete raid today. Wave 4: with the Tonight tab (the shell's ns.ShowTab and 57's
  -- ns.DrawTonight) the Tonight section and the bar live there; this tab shows them only while the session's
  -- all-lists choice is on (ns.AllLists), with Back to Tonight on top. Every other case draws as before.
  P.tonight = (viewer and ev.complete and ns.Tonight(ev, t, date)) and true or false
  local shell = type(ns.ShowTab) == "function" and type(ns.DrawTonight) == "function"
  local allOn = type(ns.AllLists) == "function" and ns.AllLists() == true
  P.lists = P.tonight and (not shell or allOn)
  local bar = viewer and not (P.tonight and shell and not allOn)
  -- the panel
  local y = top or 0
  local bottom = bar and (barY - 10) or (L.cardH - 24)
  P.panel:ClearAllPoints()
  P.panel:SetPoint("TOPLEFT", card.body, "TOPLEFT", 12, -y)
  P.panel:SetSize(IW, math.max(1, bottom - y))
  P.panel:Show()
  P.child:SetWidth(PW)
  P.PW = PW
  P.draw = P.draw or drawHelpers(P)
  local D = { PW = PW, roleShown = PW >= 390, rows = rows, me = me }
  D.nameW = (D.roleShown and PW - 180 or PW) - 34 - 70
  local py = 6
  -- the Tonight section first; InvitesView.lua draws it
  P.st = nil
  if P.lists and shell then
    P.draw.button("Back to Tonight", 10, py, 120, function()
      if type(ns.SetAllLists) == "function" then ns.SetAllLists(false) end
      ns.ShowTab("tonight")
    end)
    py = py + 26
  end
  if P.lists then
    local state, lists = ns.InviteState, ns.DrawInviteLists
    if type(state) == "function" then P.st = state(ev, t) end
    if P.st and type(lists) == "function" then
      py = lists(P, ev, P.st, D, py, t)
      rule(P.tonightDiv, 4, -py)
      py = py + 8
    end
  end
  py = typedBlock(P, ev, D, py)
  for _, k in ipairs(KINDS) do
    local list = {}
    for _, s in ipairs(ev.signups or {}) do if s.kind == k then list[#list + 1] = s end end
    if #list > 0 then
      heading(P, KIND_TITLE[k] .. " (" .. #list .. ")", py)
      py = py + 16
      for _, s in ipairs(list) do
        local char = (s.character or "") ~= "" and s.character or nil
        local disc = (not char and (s.discord or "") ~= "") and s.discord or nil
        local via = disc and type(ns.ResolveDiscord) == "function" and ns.ResolveDiscord(disc) or nil
        signupLine(P, rows, py, D, via and via.name or char or s.discord, s.class, s.role or "", char or (via and via.name),
          disc, via and via.how, s.typed)
        py = py + (disc and (BUTTON_H + 2) or 17)
      end
      py = py + 4
    end
  end
  local noAnswer = ev.noAnswer or {}
  heading(P, "No answer (bench included) (" .. #noAnswer .. ")", py)
  py = py + 16
  for _, n in ipairs(noAnswer) do
    signupLine(P, rows, py, D, n, nil, nil, n)
    py = py + 17
  end
  py = py + 4
  P.child:SetHeight(math.max(10, py))
  -- the viewer's bar
  if not bar then return end
  rule(P.barDiv, 12, -(barY - 6))
  at(P.result, 12, -(barY + 1))
  P.result:SetWidth(IW - 172)
  P.result:Show()
  if not ev.complete then
    P.first = true -- back to the first words once the raid is complete; the scroll stays (f4769)
    P.result:SetText("Sign-ups still arriving.")
    return
  end
  -- The first words follow the current batch (/gsraids batch, the Options dropdown) at every draw (f4768).
  if P.first then
    local source = ns.InviteSource
    local n = ns.DB().batch or 5
    if P.tonight and type(source) == "function" and source(ev) == "roster" then
      P.result:SetText("One click invites the next " .. (n == 1 and "online player" or n .. " online players")
        .. " on the roster, group 1 first.")
    else
      P.result:SetText("One click invites the next " .. (n == 1 and "online player signed up as primary or late."
        or n .. " online primary and late sign-ups."))
    end
  end
  P.invite:SetText(ns.Text.InviteNext(ns.DB().batch or 5)) -- the label follows the batch, as Tonight's does
  at(P.invite, -12, -(barY + 2), "TOPRIGHT")
  P.invite:Show()
end
