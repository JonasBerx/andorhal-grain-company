local _, ns = ...
if not ns.M then return end

-- The Raids page (0.3, t53): a header (the age line, the fixed Discord line, Load raid data for officers) over two
-- M.Kit.Card columns: the raid list on the left, the chosen raid or Load raid data on the right. Each card draws into
-- its card.body. The cards' contents come from RaidList.lua, RaidView.lua and Paste.lua, looked up at call time.
-- Every cell from the string or another player goes through ns.Escape before SetText (API.md GuildSync.Escape).
-- Owner cards (raid suite F1, plan Task 4): a file later in the TOC sets ns.Cards[name] = { build, draw, officers };
-- ns.ShowCard(name) puts that card's own K.Card host in the right column (made on its first show), and the header's
-- "My BiS list" (wish), "All notes" (notes, officers), "Attendance" (attendance, officers, #181) and "Inspect"
-- (inspect, #187) buttons toggle it. build and draw each run under M.Safe. An entry's may (#187; a function asked under
-- M.Safe) must answer exactly true for the card to show; while the roster is not ready such a card is held like an
-- officers card.
-- An entry's wide (wave 4; true, or a function asked at every draw) gives its card the page's whole width while it
-- is or answers true: the raid list hides and draw gets a copy of the layout with viewW = L.wideW and wide = true.

local M, Rules = ns.M, ns.Rules
local K = M.Kit
-- The kit's colours and text roles (API 10). A text role is read only inside a function, never here: the kit makes
-- its font object on the first read.
local C, T = K.Tokens.colour, K.Tokens.text
local DISCORD = "Sign up on Discord (Raid-Helper). This list is read-only."
local WAITING = "Load raid data: waiting for the guild roster"
-- The page's colours, one table each for every card file, read by index [1..3] only (set with SetTextColor, never as
-- an inline code). White is module data (the kit's white is hub-only); orange is the kit's "data is old" colour
-- (trackerOld, the age line); grey is the kit's grey.
ns.WHITE, ns.ORANGE, ns.GREY = { 1, 1, 1 }, C.trackerOld, C.grey
-- The empty state's dark tint over the next raid's art (d634).
ns.ART_DIM = { 0.45, 0.45, 0.45 }
-- The website's team palette (website/src/styles/global.css --team-1 .. --team-4, dark theme), by slot: the list
-- rows' team bars and names and the chosen raid's square.
ns.SLOT = { { 0.612, 0.486, 0.757 }, { 0.867, 0.682, 0.341 }, { 0.431, 0.651, 0.871 }, { 0.890, 0.518, 0.624 } }

-- ---------- raid art (d377) ----------
-- The game's own picture of each raid, picked from the Raid-Helper title and loaded by fileDataID at run time (the
-- path is in the comment; nothing is committed as art). Drawn as the Notice Board draws its banners
-- (GuildSyncNoticeBoard/Banners.lua on board-2col): SetTexture(<fileDataID>), the 4-argument SetTexCoord(l, r, t, b)
-- cut to the box's aspect so the picture is never stretched, SetSize. Raids keeps its own table: no Notice Board needed.

-- [key] = { file (fileDataID), w, h (texture size in pixels), crop = { l, r, t, b }? (the part worth showing) }
ns.RaidArt = {
  mc = { file = 340678, w = 256, h = 128 },   -- interface/lfgframe/ui-lfg-background-moltencore
  ony = { file = 1396463, w = 512, h = 512,   -- interface/encounterjournal/ui-ej-background-onyxiaslair
    -- the painting fills the top left (about 395 x 425) inside a smoky white edge; the crop keeps the band with the
    -- figures on the ledge
    crop = { l = 0.08, r = 0.68, t = 0.14, b = 0.48 } },
  bwl = { file = 340659, w = 256, h = 128 },  -- interface/lfgframe/ui-lfg-background-blackwinglair
  zg = { file = 340705, w = 256, h = 128 },   -- interface/lfgframe/ui-lfg-background-zulgurub
  aq20 = { file = 340649, w = 256, h = 128 }, -- interface/lfgframe/ui-lfg-background-aqruins
  aq40 = { file = 340650, w = 256, h = 128 }, -- interface/lfgframe/ui-lfg-background-aqtemple
  naxx = { file = 340679, w = 256, h = 128 }, -- interface/lfgframe/ui-lfg-background-naxxramas
}

-- The words that name each raid, matched as whole words in a title cut to lower-case letters and digits (so
-- "Zul'Gurub" reads "zul gurub" and "Onyxia's Lair" holds "onyxia"). The first raid named wins.
local ART_NAMES = {
  { "mc", { "molten core", "mc" } },
  { "ony", { "onyxia", "ony" } },
  { "bwl", { "blackwing lair", "bwl" } },
  { "zg", { "zul gurub", "zg" } },
  { "aq20", { "ruins of ahn qiraj", "aq20" } },
  { "aq40", { "temple of ahn qiraj", "aq40" } },
  { "naxx", { "naxxramas", "naxx" } },
}

-- -> the RaidArt key a title names, or nil (nothing named, or not a string).
function ns.ArtFor(title)
  if type(title) ~= "string" then return nil end
  local words = " " .. title:lower():gsub("[^%w]", " "):gsub("%s+", " ") .. " "
  for _, entry in ipairs(ART_NAMES) do
    for _, name in ipairs(entry[2]) do
      if words:find(" " .. name .. " ", 1, true) then return entry[1] end
    end
  end
  return nil
end

local function positive(n) return type(n) == "number" and n > 0 end

-- -> l, r, t, b: the art's own crop, then its centre cut to the w x h box's aspect (every division guarded).
local function artCrop(a, w, h)
  local c = a.crop or { l = 0, r = 1, t = 0, b = 1 }
  local l, r, t, bot = c.l, c.r, c.t, c.b
  local cw, ch = (r - l) * a.w, (bot - t) * a.h
  if not (positive(w) and positive(h) and positive(cw) and positive(ch)) then return l, r, t, bot end
  local A, S = w / h, cw / ch
  if S > A then
    local half = (r - l) * A / S / 2
    local mid = (l + r) / 2
    return mid - half, mid + half, t, bot
  end
  local half = (bot - t) * S / A / 2
  local mid = (t + bot) / 2
  return l, r, mid - half, mid + half
end

-- Draws the art of key into tex as a w x h box and shows it; -> true. No art for key, or a texture the client could
-- not load (SetTexture answers false): tex is hidden and the answer is false, so the caller lays out as without art.
function ns.DrawArt(tex, key, w, h)
  local a = key and ns.RaidArt[key]
  if not a or tex:SetTexture(a.file) == false then
    tex:Hide()
    return false
  end
  tex:SetTexCoord(artCrop(a, w, h))
  tex:SetSize(w, h)
  tex:Show()
  return true
end

local ui

local function now() return M.Compat.call("GetServerTime") or 0 end
local function esc(s) return ns.Escape(tostring(s or "")) end
local ago = Rules.Duration

-- ---------- helpers every card file calls (at call time) ----------

-- A clock text, or "?" when date() answers nil or throws (a time past what the client can show, f1490).
function ns.When(fmt, t)
  local okDate, s = pcall(date, fmt, t)
  return (okDate and s) or "?"
end

-- The roster name of a key (escaped), else the key itself.
function ns.Who(rows, key)
  local r = key and rows[key]
  return esc((r and r.name) or key or "?")
end

-- A FontString on parent, justified LEFT unless justify says otherwise: the one place a Raids FontString gets its
-- font. font is a K.Tokens.text role (default highlight) or a font name: a string goes in as CreateFontString's
-- template, anything else (a font object) is set with SetFontObject on a plain FontString.
function ns.Label(parent, font, justify)
  font = font or T.highlight
  local fs
  if type(font) == "string" then
    fs = parent:CreateFontString(nil, "OVERLAY", font)
  else
    fs = parent:CreateFontString(nil, "OVERLAY")
    fs:SetFontObject(font)
  end
  fs:SetJustifyH(justify or "LEFT")
  return fs
end

-- ---------- pure pieces ----------

-- The page's layout at w x h (nil = the default window), clamped to the minimum 586 x 388 (plan section 2).
function ns.Layout(w, h)
  local W = math.max(586, tonumber(w) or 726)
  local H = math.max(388, tonumber(h) or 508)
  local listW = math.min(280, math.max(220, 220 + math.floor((W - 586) * 60 / 140)))
  -- wideW: the page's whole width (listW + gap + viewW), the width of a wide owner card.
  return { listW = listW, viewW = W - listW - 10, gap = 10, cardH = H - 38, banner = (H >= 508) and 100 or 64,
    thumbs = listW >= 280, wideW = W }
end

-- The status pill's words (escaped) and tone for meKey on ev; short for the list rows.
function ns.StatusPill(ev, meKey, short)
  if ev.inGame then return "in game", "grey" end
  local st = Rules.Status(ev, meKey)
  if st.state == "arriving" then return short and "arriving" or "sign-ups arriving", "gold" end
  if st.state ~= "signed" then return "not signed up", "grey" end
  local s = st.signup
  local text = esc((s.role or "") ~= "" and s.role or "?")
  if s.kind ~= "primary" then text = text .. " (" .. tostring(s.kind) .. ")" end
  return short and text or ("signed up \194\183 " .. text), "green"
end

-- A ScrollFrame on parent and its scroll child: ScrollFrameTemplate (the minimal bar), else UIPanelScrollFrameTemplate
-- when CreateFrame throws or answers nil. Only OnSizeChanged is set (the child's width follows); the caller anchors
-- the frame and leaves 22 px on its right for the bar.
function ns.ScrollArea(parent)
  local good, scroll = pcall(CreateFrame, "ScrollFrame", nil, parent, "ScrollFrameTemplate")
  if not good or not scroll then scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate") end
  local child = CreateFrame("Frame", nil, scroll)
  child:SetSize(400, 10)
  scroll:SetScrollChild(child)
  scroll:SetScript("OnSizeChanged", function(_, w) if w then child:SetWidth(w) end end)
  return scroll, child
end

-- The one multi-line text box (#137 item 10; the kit has no multi-line box at API 11, M.Kit.InputBox is one line):
-- a raw EditBox with the kit's highlight text font as the scroll child of an ns.ScrollArea on parent. letters caps
-- the text (0: no cap); Escape clears the focus. The caller anchors scroll. -> box, scroll.
function ns.TextBox(parent, letters)
  local scroll, spare = ns.ScrollArea(parent)
  spare:Hide()
  local box = CreateFrame("EditBox", nil, scroll)
  box:SetMultiLine(true)
  box:SetMaxLetters(letters or 0)
  box:SetAutoFocus(false)
  box:SetFontObject(T.highlight)
  box:SetWidth(400)
  scroll:SetScrollChild(box)
  scroll:SetScript("OnSizeChanged", function(_, w) if w then box:SetWidth(w) end end)
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  return box, scroll
end

-- ns.TextBox in an Inset with the kit's pillBg fill (Load raid data, the wish list's entry, the loot window's
-- reserves). -> inset, box.
function ns.InsetTextBox(parent, letters)
  local inset = K.Inset(parent) or CreateFrame("Frame", nil, parent)
  local fill = inset:CreateTexture(nil, "ARTWORK")
  fill:SetAllPoints(inset)
  fill:SetColorTexture(C.pillBg[1], C.pillBg[2], C.pillBg[3], C.pillBg[4])
  local box, scroll = ns.TextBox(inset, letters)
  scroll:SetPoint("TOPLEFT", 8, -7)
  scroll:SetPoint("BOTTOMRIGHT", -22, 7)
  return inset, box
end

-- ---------- page state ----------

-- card: the shown owner card's name, nil at first (and while none shows).
ns.PageState = { pasting = false }
-- The owner cards by name ("wish", "notes", "roster"), reset at load: owner files come later in the TOC.
ns.Cards = {}

-- -> the ns.Cards entry of name when this player may see it, else nil (no entry; officers only and not an officer).
local function cardFor(name)
  local entry = name ~= nil and ns.Cards[name]
  if not entry then return nil end
  if entry.officers and not ns.IsOfficer(ns.MyKey()) then return nil end
  if type(entry.may) == "function" then
    local good, v = M.Safe(entry.may)
    if not (good and v == true) then return nil end
  end
  return entry
end

-- nil closes the shown card; a name this player may see shows it (and ends a paste) -> true; else nothing -> nil.
function ns.ShowCard(name)
  if name == nil then
    ns.PageState.card = nil
    if ui then ns.RefreshPage(ui.page) end
    return nil
  end
  if not cardFor(name) then return nil end
  ns.PageState.card, ns.PageState.pasting = name, false
  if ui then ns.RefreshPage(ui.page) end
  return true
end

function ns.Select(key)
  ns.PageState.landed = true -- a pick made by hand ends the landing for this open
  ns.PageState.chosen, ns.PageState.pasting, ns.PageState.card = key, false, nil
  if ui then ns.RefreshPage(ui.page) end
end

-- The chosen raid's tab (RaidView.lua's keys: "signups", "groups", "tonight", "notes", "loot", "pulls"), then a redraw.
-- A key that is not shown on the chosen raid draws as Sign-ups, as a click would.
function ns.ShowTab(key)
  ns.PageState.landed = true -- a tab chosen by hand (before the roster was read too) ends the landing for this open
  ns.PageState.tab = key
  if ui then ns.RefreshPage(ui.page) end
end

-- The Loot tab's part for whoever runs the loot (wave 4): "log" shows the loot log (ns.DrawLoot), anything else the
-- loot window (ns.DrawLootRun). Kept for the session in ns.PageState.lootPart ("log" or nil), then a redraw.
function ns.LootPart(part)
  ns.PageState.lootPart = (part == "log") and "log" or nil
  if ui then ns.RefreshPage(ui.page) end
end

-- Officers only; anyone else: no-op.
function ns.StartPaste()
  if not ns.IsOfficer(ns.MyKey()) then return end
  ns.PageState.pasting, ns.PageState.card = true, nil
  if ui then ns.RefreshPage(ui.page) end
end

function ns.EndPaste()
  ns.PageState.pasting = false
  if ui then ns.RefreshPage(ui.page) end
end

-- The test seam: the page's ui table (page, listCard, viewCard, pasteCard, cards (the owner hosts by name), layout).
function ns.UI() return ui end

-- ---------- build ----------

-- A K.Card on the page with card.body, the child every module piece draws into (above the card's art).
local function card(page)
  local c = K.Card(page, 100, 100) or CreateFrame("Frame", nil, page)
  c.body = CreateFrame("Frame", nil, c)
  c.body:SetAllPoints(c)
  return c
end

-- A right-column card (the view, the paste card, an owner host) at layout L.
local function placeRight(c, L)
  c:SetSize(L.viewW, L.cardH)
  c:ClearAllPoints()
  c:SetPoint("TOPLEFT", L.listW + L.gap, -38)
end

-- Whether an owner card wants the page's whole width now: its entry's wide is true, or a function that answers
-- exactly true (asked under M.Safe at every draw; a throw, or any other answer, is the right column).
local function wantsWide(entry)
  if entry.wide == true then return true end
  if type(entry.wide) ~= "function" then return false end
  local good, v = M.Safe(entry.wide)
  return (good and v == true) and true or false
end

-- A wide owner card's host at layout L: the page's whole width from the left edge.
local function placeWide(c, L)
  c:SetSize(L.wideW, L.cardH)
  c:ClearAllPoints()
  c:SetPoint("TOPLEFT", 0, -38)
end

local function applyLayout(w, h)
  if not ui then return end
  local L = ns.Layout(w, h)
  ui.layout = L
  ui.listCard:SetSize(L.listW, L.cardH)
  ui.listCard:ClearAllPoints()
  ui.listCard:SetPoint("TOPLEFT", 0, -38)
  for _, c in ipairs({ ui.viewCard, ui.pasteCard }) do placeRight(c, L) end
  for _, c in pairs(ui.cards) do placeRight(c, L) end -- RefreshPage places the shown one again, wide or not
  ns.RefreshPage(ui.page)
end

-- The host card of name, made on its first show; the owner's build(c) runs once, under M.Safe. A build that fails is
-- not tried again this session: the card stays empty and its draw is skipped (broken[c]; a plain table, since a frame
-- may answer any unset key).
local broken = {}
local function hostFor(name, entry)
  local c = ui.cards[name]
  if c then return c end
  c = card(ui.page)
  ui.cards[name] = c
  placeRight(c, ui.layout)
  if type(entry.build) == "function" and not M.Safe(entry.build, c) then broken[c] = true end
  return c
end

-- The header buttons' click: an explicit if/else, so a second click closes the card.
local function toggle(name)
  if ns.PageState.card == name then
    ns.ShowCard(nil)
  else
    ns.ShowCard(name)
  end
end

function ns.BuildPage(page)
  ui = { page = page }
  ui.age = ns.Label(page)
  ui.discord = ns.Label(page, T.highlightSmall)
  ui.discord:SetPoint("TOPLEFT", 2, -18)
  ui.discord:SetTextColor(ns.GREY[1], ns.GREY[2], ns.GREY[3])
  ui.discord:SetText(DISCORD)
  -- Manage (#296): Load raid data, All notes, Attendance and New roster as entries of one menu, built at the click from
  -- the entries RefreshPage found for this player (ui.entries); the button shows only while there is one.
  ui.manage = K.Button(page, "Manage", 90)
  ui.manage:SetPoint("TOPRIGHT", -2, 0)
  ui.manage:SetScript("OnClick", function(self)
    M.Safe(K.Menu, self, function(_, root)
      for _, e in ipairs(ui.entries or {}) do root:CreateButton(e[1], function() M.Safe(e[2]) end) end
    end)
  end)
  -- The owner cards' buttons, shown by RefreshPage only while their ns.Cards entry exists.
  ui.cards = {}
  ui.wish = K.Button(page, "My BiS list", 110)
  ui.wish:SetScript("OnClick", function() M.Safe(toggle, "wish") end)
  ui.inspect = K.Button(page, "Inspect", 90)
  ui.inspect:SetScript("OnClick", function() M.Safe(toggle, "inspect") end)
  ui.waiting = ns.Label(page, T.disable)
  ui.waiting:SetPoint("TOPRIGHT", -2, -4)
  ui.waiting:SetText(WAITING)
  ui.listCard, ui.viewCard, ui.pasteCard = card(page), card(page), card(page)
  if ns.BuildList then ns.BuildList(ui.listCard) end
  if ns.BuildView then ns.BuildView(ui.viewCard) end
  if ns.BuildPaste then ns.BuildPaste(ui.pasteCard) end
  if type(page.HookScript) == "function" then -- the next open lands on Tonight again (ns.LandTonight, RaidView.lua)
    page:HookScript("OnHide", function() ns.PageState.landed = false end)
  end
  page:SetScript("OnSizeChanged", function(_, w, h) M.Safe(applyLayout, w, h) end)
  applyLayout(nil, nil)
end

-- ---------- draw ----------

local function drawAge(view, rows, t)
  local held = view.held
  local text
  if not held then
    text = ns.Text.NO_DATA
  elseif tonumber(held.at) then
    text = "Data from " .. ns.When("%H:%M", held.at) .. " (" .. ns.Who(rows, held.by) .. "), " .. ago(t - held.at)
      .. " ago"
  else
    text = "Data from " .. ns.Who(rows, held.by) .. ": Raid-Helper time unknown, copied " .. ago(t - held.gen) .. " ago"
  end
  if view.incomplete > 0 then
    text = text .. "; " .. view.incomplete .. (view.incomplete == 1 and " raid" or " raids") .. " incomplete"
  end
  local _, warn = Rules.Age(held, t)
  local col = (held and warn) and ns.ORANGE or ns.WHITE
  ui.age:SetText(text)
  ui.age:SetTextColor(col[1], col[2], col[3])
end

function ns.RefreshPage(page)
  if not ui then return end
  local t = now()
  local view = ns.View()
  local rows, partial, _, known = ns.Roster()
  local me = ns.MyKey()
  local S = ns.PageState
  -- Once per open, when the roster is ready: the maker of tonight's raid or the group's leader lands on its Tonight tab.
  if not S.landed and known and not partial then
    S.landed = true
    if type(ns.LandTonight) == "function" then M.Safe(ns.LandTonight) end
  end
  if S.pasting and not ns.IsOfficer(me) then S.pasting = false end
  local chosen
  for _, x in ipairs(view.events) do if x.key == S.chosen then chosen = x end end
  if not chosen then S.chosen = nil end
  local ready = known and not partial
  local officer = ns.IsOfficer(me)
  -- A stale card name (its entry gone, or an officers card for a non-officer) is dropped. While the roster is not
  -- ready ns.IsOfficer cannot be trusted, so an officers card is held (hidden, its name kept) instead (o75).
  local named = S.card ~= nil and ns.Cards[S.card]
  local hold = (named and (named.officers or named.may) and not ready) and true or false
  local entry
  if not hold then entry = cardFor(S.card) end
  if not entry and not hold then S.card = nil end
  -- The header buttons from the right: Load raid data (fixed at TOPRIGHT -2, 0), Attendance, Inspect, All notes,
  -- My BiS list, 6 px apart. Inspect shows for the leader, an assistant or an officer (ns.MayEdit) once the roster is
  -- ready.
  local entries = {}
  if ready and officer then entries[#entries + 1] = { "Load raid data", ns.StartPaste } end
  if ready and officer and ns.Cards.notes then entries[#entries + 1] = { "All notes", function() toggle("notes") end } end
  if ready and officer and ns.Cards.attendance then
    entries[#entries + 1] = { "Attendance", function() toggle("attendance") end }
  end
  local mayEdit = officer -- an officer or a leader (#302)
  if type(ns.MayEditRoster) == "function" then mayEdit = ns.MayEditRoster() == true end
  if mayEdit and type(ns.OpenRoster) == "function" then
    entries[#entries + 1] = { "New roster", function()
      local okOpen, why = ns.OpenRoster("new")
      if not okOpen and why then ns.Say("Raids: " .. tostring(why)) end
    end }
  end
  ui.entries = entries
  local loadOn = #entries > 0
  local prev = loadOn and ui.manage or nil
  local left
  local used = loadOn and 2 + ui.manage:GetWidth() or -4 -- the buttons' room from the right edge, gaps included
  for _, b in ipairs({ { ui.inspect, ready and ns.Cards.inspect and ns.MayEdit() }, { ui.wish, ready and ns.Cards.wish } }) do
    local on = b[2] and true or false
    b[1]:SetShown(on)
    if on then
      b[1]:ClearAllPoints()
      if prev then b[1]:SetPoint("TOPRIGHT", prev, "TOPLEFT", -6, 0) else b[1]:SetPoint("TOPRIGHT", -2, 0) end
      prev, left = b[1], b[1]
      used = used + 6 + b[1]:GetWidth()
    end
  end
  ui.waiting:SetShown(not ready)
  -- The age line ends before the leftmost card button while one shows; else before the waiting line while it shows
  -- (f4773), else before the Load button's room. Longer than the room left of the card buttons (an officer's row of
  -- them), it takes the second row and the Discord sentence gives it up (#137).
  ui.age:ClearAllPoints()
  ui.age:SetPoint("TOPLEFT", 2, 0)
  drawAge(view, rows, t) -- before the right point, so the width read is the text's own
  local second = false
  if left then
    local textW = ui.age.GetUnboundedStringWidth and ui.age:GetUnboundedStringWidth() or ui.age:GetStringWidth()
    second = (tonumber(textW) or 0) > ui.layout.wideW - used - 10
  end
  if second then
    ui.age:ClearAllPoints()
    ui.age:SetPoint("TOPLEFT", 2, -24)
    ui.age:SetPoint("TOPRIGHT", page, "TOPRIGHT", -2, -24)
  elseif left then
    ui.age:SetPoint("TOPRIGHT", left, "TOPLEFT", -8, 0)
  elseif ready then
    ui.age:SetPoint("TOPRIGHT", page, "TOPRIGHT", -140, 0)
  else
    ui.age:SetPoint("TOPRIGHT", ui.waiting, "TOPLEFT", -8, 4)
  end
  ui.age:SetWordWrap(not second) -- the second row ends where the cards start: one line only
  ui.discord:SetShown(not second)
  ui.manage:SetShown(loadOn)
  -- The cards' contents, each looked up at call time (nil: the card stays empty).
  if ns.DrawList then ns.DrawList(ui.listCard, view, rows, t, ui.layout) end
  -- A shown owner card hides the view, the paste card and every other host card. While it wants the page's width
  -- (asked at every draw) it is placed wide, the raid list hides too, and its draw gets the wide copy of the layout.
  local host = entry and hostFor(S.card, entry)
  local wide = entry ~= nil and wantsWide(entry)
  local cardL = ui.layout
  if host and wide then
    placeWide(host, ui.layout)
    cardL = {}
    for k, v in pairs(ui.layout) do cardL[k] = v end
    cardL.viewW, cardL.wide = ui.layout.wideW, true
  elseif host then
    placeRight(host, ui.layout)
  end
  for name, c in pairs(ui.cards) do c:SetShown(entry ~= nil and name == S.card) end
  ui.listCard:SetShown(not wide)
  ui.viewCard:SetShown(not S.pasting and not entry)
  ui.pasteCard:SetShown(S.pasting and not entry)
  if entry then
    if not broken[host] then M.Safe(entry.draw, host, view, rows, t, cardL) end
  elseif S.pasting then
    if ns.DrawPaste then ns.DrawPaste(ui.pasteCard, view, rows, t, ui.layout) end
  elseif ns.DrawView then
    ns.DrawView(ui.viewCard, chosen, view, rows, t, ui.layout)
  end
end

-- The Load button, the online markers and the end of the waiting line need the roster.
M.On("rosterRead", function() M.RefreshPage() end)
