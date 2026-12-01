-- GuildSync Window: the minimap button and the window it opens.
--   Minimap button: left-click opens or closes the window, right-click rescans, drag moves it round the minimap.
--   Window (0.7): Forever's portrait frame (the classic frame on a client without it), a sidebar with three pages
--   and a gear in the title bar for Settings. Overview (counts strip, class mix, who is online, professions covered,
--   the last guild log entries), Roster (the recorded guild roster: rank filter dropdown, search, sortable list, member
--   panel, a right-click menu per row; chip buttons and a scroll frame on a client without them), This character (one status line per module, the /gsync actions as buttons) and Settings.
--   The window is resizable from its bottom-right corner; its size and place are saved in GuildSyncDB3.settings.window.
--   /gsync ui (or /gsync window) opens the window, /gsync minimap shows or hides the button.
--   Officer actions (0.9): the Roster's member panel and row menu get Promote, Demote, Remove from guild (asks first)
--   and Edit notes, each shown only to a character the client says may use it; one client call per click, from the click handler.
-- Every button calls the same function the slash command calls (ns.Commands in Core.lua). The words, the rows, the
-- counts and the sizes come from View.lua; this file only builds frames, through Compat and Kit. Row frames are built
-- once and reused; a page is drawn only while it is shown.
-- This file's main chunk is at LuaJIT's 200-local limit (f6288): new top-level state goes into an existing table (for
-- example `search`, `SRCH` or `MOD`), never a new top-level local.

local ADDON, ns = ...
local Compat, View, Kit = ns.Compat, ns.View, ns.Kit

local Window = {}
ns.Window = Window

local ICON = "Interface\\Icons\\INV_Misc_Bag_10"
local GEAR_ICON = "Interface\\Icons\\INV_Misc_Gear_01" -- the Settings gear without its atlas
local HIGHLIGHT = "Interface\\QuestFrame\\UI-QuestTitleHighlight"
local BAR_TEXTURE = "Interface\\TargetingFrame\\UI-StatusBar"
local GRIP_UP = "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up"
local GRIP_DOWN = "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down"
local GRIP_HIGHLIGHT = "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight"
local PANEL_BG = Kit.PANEL_BG
local TC = Kit.Tokens.colour -- read by index only (# and unpack see nothing)

local GAP = View.GAP
local BUTTON_W, BUTTON_H = 120, 22
local ROW_H, HEADER_H, CHIP_LINE, CHIP_H = 18, 20, 22, 20
local SEARCH_W = 150

local frame, ui, minimapButton, refreshQueued
-- For the selftest: nil (never tried) | "building" (threw) | "built" | "failed" (nil back or an error recorded)
local buttonBuild, windowBuild
local frameKind -- "modern" (PortraitFrameTemplate with its NineSlice and TitleContainer) | "classic", once built
local currentPage = View.DEFAULT_PAGE -- the last page used, for this session only
-- Where Settings live: "window" (the in-window page) until Window.RegisterOptions registered "vertical" or "canvas".
-- verticalLive: the vertical category reached the AddOns list, so its proxy setters may act.
local settingsPath, optionsCategory, verticalLive, optionsRegistered = "window", nil, false, false

-- GuildSyncDB3.settings.minimap = { angle, hidden }
local function minimapSettings()
  local s = ns.DB().settings
  if type(s.minimap) ~= "table" then s.minimap = {} end
  if type(s.minimap.angle) ~= "number" then s.minimap.angle = View.DEFAULT_ANGLE end
  s.minimap.hidden = s.minimap.hidden and true or false
  return s.minimap
end

-- GuildSyncDB3.settings.window = { w, h, x, y } (x, y: the top-left corner from the screen's bottom-left)
local function windowSettings()
  local s = ns.DB().settings
  if type(s.window) ~= "table" then s.window = {} end
  return s.window
end

-- GuildSyncDB3.settings.windowIcon = "crest" | "bag" (nil or anything else reads as the bag). Read only.
local function crestOn() return ns.DB().settings.windowIcon == "crest" end

-- The window's portrait: the bag or the faction crest (View.WindowIcon). Modern frame only; the classic one has none.
local function applyPortrait(f)
  if not f or frameKind ~= "modern" or type(f.SetPortraitToAsset) ~= "function" then return end
  pcall(f.SetPortraitToAsset, f, View.WindowIcon(ns.DB().settings.windowIcon, Compat.Faction()))
end

-- Saves the choice and puts it on the window at once; before the window exists it only saves.
function Window.SetWindowIcon(choice)
  ns.DB().settings.windowIcon = choice == "crest" and "crest" or "bag"
  applyPortrait(ui and ui.frame)
end

-- Runs a command from a click, then shows what changed.
local function run(fn, ...)
  if type(fn) == "function" then ns.Safe("Window", fn, ...) end
  Window.Refresh()
end

local function safely(fn) return function(...) ns.Safe("Window", fn, ...) end end

-- anchor (optional): the tooltip's BOTTOMLEFT goes on that frame's TOPRIGHT and the lines wrap (the Modules rows).
local function showTooltip(owner, lines, anchor)
  local tip = Compat.Tooltip()
  if not tip or type(lines) ~= "table" or #lines == 0 then return end
  if anchor then
    tip:SetOwner(owner, "ANCHOR_NONE")
    tip:ClearAllPoints() -- the shared GameTooltip may still hold another owner's points (f3303)
    tip:SetPoint("BOTTOMLEFT", anchor, "TOPRIGHT")
  else
    tip:SetOwner(owner, "ANCHOR_RIGHT")
  end
  tip:SetText(lines[1])
  for i = 2, #lines do tip:AddLine(lines[i], 1, 1, 1, anchor ~= nil) end
  tip:Show()
end

local function hideTooltip()
  local tip = Compat.Tooltip()
  if tip then tip:Hide() end
end

-- ---------- minimap button ----------

local function placeButton()
  local map = Compat.Minimap()
  if not minimapButton or not map then return end
  local w = map:GetWidth()
  local x, y = View.Offset(minimapSettings().angle, type(w) == "number" and w > 0 and w / 2 + 5 or nil) -- any minimap size (f712)
  minimapButton:ClearAllPoints()
  minimapButton:SetPoint("CENTER", map, "CENTER", x, y)
end

local function followCursor()
  local map = Compat.Minimap()
  if not map then return end
  local mx, my = map:GetCenter()
  local px, py = Compat.CursorPosition()
  local scale = map:GetEffectiveScale()
  if not mx or not px or not scale or scale <= 0 then return end
  local angle = View.Angle(px / scale - mx, py / scale - my)
  if angle then
    minimapSettings().angle = angle
    placeButton()
  end
end

local function buildButton()
  local map = Compat.Minimap()
  if not map then return nil end
  local b = Compat.CreateFrame("Button", "GuildSyncMinimapButton", map)
  if not b then return nil end
  b:SetSize(31, 31)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  local back = b:CreateTexture(nil, "BACKGROUND")
  back:SetSize(20, 20)
  back:SetPoint("TOPLEFT", 7, -5)
  back:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  local icon = b:CreateTexture(nil, "ARTWORK")
  icon:SetSize(17, 17)
  icon:SetPoint("TOPLEFT", 7, -6)
  icon:SetTexture(ICON)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  local border = b:CreateTexture(nil, "OVERLAY")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

  b:SetScript("OnClick", function(_, which)
    if which == "RightButton" then run(ns.Commands.Scan) else ns.Safe("Window", Window.Toggle) end
  end)
  b:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function() ns.Safe("Window", followCursor) end)
  end)
  b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  b:SetScript("OnEnter", function(self) showTooltip(self, View.TOOLTIP) end)
  b:SetScript("OnLeave", hideTooltip)
  return b
end

local function showButton()
  if minimapSettings().hidden then
    if minimapButton then minimapButton:Hide() end
    return
  end
  if not minimapButton then
    buttonBuild = "building"
    local errors = ns.SessionErrors("Window")
    minimapButton = buildButton()
    buttonBuild = (minimapButton and ns.SessionErrors("Window") == errors) and "built" or "failed"
  end
  if not minimapButton then return end
  placeButton()
  minimapButton:Show()
end

-- /gsync minimap and the "Show minimap button" checkbox.
function Window.ToggleMinimap()
  local m = minimapSettings()
  m.hidden = not m.hidden
  showButton()
  if m.hidden then
    ns.Say("minimap button hidden. /gsync minimap brings it back.")
  elseif minimapButton then
    ns.Say("minimap button shown.")
  else
    ns.Say("this client has no minimap to put the button on. /gsync ui opens the window.")
  end
  Window.Refresh()
end

-- ---------- building blocks ----------

local function label(parent, text, role)
  local fs = parent:CreateFontString(nil, "OVERLAY", Kit.Text(role))
  fs:SetJustifyH("LEFT")
  fs:SetText(text or "")
  return fs
end

local function button(parent, text, x, y, onClick, width, point)
  local b = Kit.Button(parent, text, width or BUTTON_W, onClick)
  if not b then return nil end
  b:SetPoint(point or "BOTTOMLEFT", x, y)
  return b
end

local function checkbox(parent, text, x, y, onClick)
  local c = Compat.CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  if not c then return nil end
  c:SetSize(24, 24)
  c:SetPoint("TOPLEFT", x, y)
  c:SetScript("OnClick", onClick)
  local fs = label(parent, text)
  fs:SetPoint("LEFT", c, "RIGHT", 4, 0)
  return c
end

local function background(f, c)
  local t = f:CreateTexture(nil, "BACKGROUND")
  t:SetAllPoints(f)
  t:SetColorTexture(c[1], c[2], c[3], c[4])
  return t
end

local function icon(parent, size, layer)
  local t = parent:CreateTexture(nil, layer or "ARTWORK")
  t:SetSize(size, size)
  return t
end

-- A flat button: its text on a faint plate. The highlight shows on hover and stays while it is the chosen one.
local function flatButton(parent, w, h, font)
  local b = Compat.CreateFrame("Button", nil, parent)
  if not b then return nil end
  b:SetSize(w, h)
  b:SetNormalFontObject(font or Kit.Text("highlightSmall"))
  b:SetHighlightTexture(HIGHLIGHT, "ADD")
  b.bg = background(b, TC.flat)
  return b
end

local function markSelected(b, on)
  if on then b:LockHighlight() else b:UnlockHighlight() end
  local c = on and TC.chipOn or TC.flat
  b.bg:SetColorTexture(c[1], c[2], c[3], c[4])
end

-- getLines(frame) -> the tooltip lines, or nil for none; getAnchor(frame) (optional) -> showTooltip's anchor
local function withTooltip(f, getLines, getAnchor)
  f:EnableMouse(true)
  f:SetScript("OnEnter", function(self)
    ns.Safe("Window", function() showTooltip(self, getLines(self), getAnchor and getAnchor(self)) end)
  end)
  f:SetScript("OnLeave", hideTooltip)
end

local function setNameColor(fs, class)
  local r, g, b = Compat.ClassColor(class)
  if r then fs:SetTextColor(r, g, b) else fs:SetTextColor(TC.white[1], TC.white[2], TC.white[3]) end
end

-- Class icon on a reused row: only touched when the class changes. prefix: an atlas family tried first (Kit.ClassIcon).
local function setClassIcon(holder, class, prefix)
  if holder.iconClass == class then return end
  holder.iconClass = class
  Kit.ClassIcon(holder.icon, class, prefix)
end

-- A rank badge: the rank on a plate in its tier's colour. Two regions on the row, no frame of its own.
local function makeBadge(parent)
  local text = label(parent, "", "highlightSmall")
  text:SetWordWrap(false)
  local plate = parent:CreateTexture(nil, "BORDER")
  plate:SetPoint("TOPLEFT", text, "TOPLEFT", -4, 2)
  plate:SetPoint("BOTTOMRIGHT", text, "BOTTOMRIGHT", 4, -2)
  return { text = text, plate = plate }
end

local function setBadge(badge, rank, order, raiderOrder, maxW)
  badge.text:SetText(rank or "?")
  local w = badge.text:GetStringWidth()
  badge.text:SetWidth((type(w) == "number" and w > 0) and math.min(math.ceil(w) + 2, maxW) or maxW)
  local c = View.TIER_COLORS[View.RankTier(order, raiderOrder)]
  badge.plate:SetColorTexture(c[1], c[2], c[3], 0.5)
end

-- Every page frame (hub, module and Crafting's) fills the page area: the content inset less its padding (View.SHELL).
-- The demo banner sits in the title bar's band above it, so no page moves for it.
function Window.PlacePage(p)
  local P = View.SHELL.page
  p:ClearAllPoints()
  p:SetPoint("TOPLEFT", P.left, P.top)
  p:SetPoint("BOTTOMRIGHT", P.right, P.bottom)
end

local function pageFrame(f)
  local p = Compat.CreateFrame("Frame", nil, f)
  if not p then return nil end
  Window.PlacePage(p)
  return p
end

-- A sidebar row (Kit.SideRow) whose button also carries the text, through its own font string (the label).
function Window.SideRow(parent, text, icon, onClick)
  local b = Kit.SideRow(parent, text, icon, onClick)
  if not b then return nil end
  if b.label then b:SetFontString(b.label) end
  b:SetText(text)
  return b
end

-- The chosen sidebar entry: the row's chosen look (Kit.SetChosen; the gear has none) and its locked highlight.
function Window.MarkChosen(b, on)
  if type(b) ~= "table" then return end
  Kit.SetChosen(b, on)
  if on then b:LockHighlight() else b:UnlockHighlight() end
end

-- ---------- the recorded roster, shared by Overview and Roster ----------
-- Rows come from View.RosterRows(GuildSyncDB3.guild) and are rebuilt only when Roster.lua writes a new roster (a new
-- table); the selection (a GUID) and the scroll stay where they were.

local roster = { sort = View.DEFAULT_SORT, desc = false, chip = "all", query = "", all = {}, shown = {}, stamp = 0 }

-- Officer actions (0.9) the roster has not shown yet: { kind, guid, name, rankOrder | note }, oldest first.
local acting = { pending = {} }

-- Drops the actions the recorded roster now shows. final: the action whose time is up; if the roster still does not
-- show it, a plain line says so. True when that line was said.
local function checkPending(final)
  local guild = ns.DB().guild
  local keep, failed = {}, false
  for _, p in ipairs(acting.pending) do
    local result = View.PendingResult(p, guild)
    if result == "notyet" and p == final then
      ns.Say(View.FailLine(p))
      failed = true
    elseif result == "notyet" then
      table.insert(keep, p)
    end
  end
  acting.pending = keep
  return failed
end

-- The pages' one data source (Demo.lua, D5): guild, log, perms. Without Demo.lua loaded (a test that loads only
-- Compat, Core, View and Window), the recorded roster, log and this character's permissions.
local function demoOn() return ns.Demo ~= nil and ns.Demo.On() end
local function source()
  if ns.Demo then return ns.Demo.Source() end
  local db = ns.DB()
  return db.guild, db.guildLog, Compat.GuildPermissions()
end

local function syncRows()
  local guild = source() -- the demo guild while demo is on, else the recorded roster
  if type(guild) ~= "table" then guild = nil end
  if guild ~= roster.guild and #acting.pending > 0 then checkPending(nil) end
  if guild ~= roster.guild then
    roster.guild = guild
    roster.all = View.RosterRows(guild)
    View.SortRows(roster.all, roster.sort, roster.desc)
    roster.raiderOrder = View.RaiderOrder(guild and guild.ranks)
    roster.stamp = roster.stamp + 1
  end
  return guild
end

local function selectedRow()
  for _, r in ipairs(roster.shown) do if r.guid == roster.selected then return r end end
  return nil
end

-- ---------- This character and Settings ----------

-- This character (View.CHAR): two header bars, the class icon, name, level and the money line, one Kit.ModuleRow per
-- module (View.CharRows) and the Errors row last, the four /gsync buttons at the foot. Row frames come from a pool
-- that only grows (drawChar); placeChar re-places them for the page size and makes no frame.
local function buildCharPage(p, u)
  local C = View.CHAR
  local ch = { page = p, rows = {}, n = 0 }
  ch.header = Kit.HeaderBar(p, "This character", 1)
  ch.recorded = Kit.HeaderBar(p, "What's recorded", 1)
  -- the card (d530): the inset border and a dark fill, the class art on its left; the icon, name, level and money line
  -- are on the card so they draw in front of it (a child frame draws above every region of its parent)
  ch.card = Kit.Inset(p)
  ch.money = ch.card and Kit.MoneyLine(ch.card)
  ch.errors = Kit.ModuleRow(p)
  if not ch.header or not ch.recorded or not ch.card or not ch.money or not ch.errors then return false end
  -- the whole status text, hidden, filled on every Refresh (View.InfoText; tests and module addons read ui.info.text)
  u.info = label(p, "")
  u.info:SetPoint("TOPLEFT", 0, 0)
  u.info:SetJustifyV("TOP")
  u.info:Hide()
  ch.header:SetPoint("TOPLEFT", C.header.x, -C.header.y)
  ch.recorded:SetPoint("TOPLEFT", C.recorded.x, -C.recorded.y)
  local cd, A = ch.card, C.classBg
  cd:SetPoint("TOPLEFT", C.card.x, -C.card.y)
  cd:SetHeight(C.card.h)
  local fill = cd:CreateTexture(nil, "BACKGROUND")
  fill:SetAllPoints(cd)
  fill:SetColorTexture(TC.cardFill[1], TC.cardFill[2], TC.cardFill[3], TC.cardFill[4])
  ch.classBg = cd:CreateTexture(nil, "BACKGROUND", nil, 1) -- the solid part of the class art, above the fill
  ch.classBg:SetPoint("TOPLEFT", A.x, -A.y)
  ch.classBg:SetSize(A.solidW, A.h)
  ch.classFade = cd:CreateTexture(nil, "BACKGROUND", nil, 1) -- the rest, fading out to the right
  ch.classFade:SetPoint("TOPLEFT", A.x + A.solidW, -A.y)
  ch.classFade:SetSize(A.w - A.solidW, A.h)
  -- page numbers (View.CHAR) placed on the card
  local function onCard(f, at) f:SetPoint("TOPLEFT", at.x - C.card.x, -(at.y - C.card.y)) end
  ch.icon = icon(cd, C.icon.size)
  onCard(ch.icon, C.icon)
  ch.name = label(cd, "", "large")
  onCard(ch.name, C.name)
  ch.level = label(cd, "", "highlightSmall")
  onCard(ch.level, C.level)
  onCard(ch.money, C.gold)
  u.char = ch

  -- actions: the same functions /gsync calls
  local B = C.buttons
  button(p, "Rescan", B.x[1], 0, function() run(ns.Commands.Scan) end, B.w)
  button(p, "Show errors", B.x[2], 0, function() run(ns.Commands.Errors) end, B.w)
  button(p, "Probe", B.x[3], 0, function() run(ns.Commands.Probe) end, B.w)
  -- not through run(): opening the report redraws nothing (o2602)
  button(p, "Report a bug", B.x[4], 0, function() ns.Safe("Window", function() ns.Commands.Bug() end) end, B.w)
  return true
end

local function fillRow(row, data)
  row.name:SetText(data[1])
  row.status:SetText(data[2])
  Kit.SetState(row.mark, data[3], View.STATE_WORD[data[3]])
end

-- Places the rows for the page box L (View.WindowLayout): the first View.RowsThatFit modules, then the Errors row in
-- the next slot; the rest hidden. Widths follow the page width. Makes no frame.
local function placeChar(L)
  local ch = ui and ui.char
  if not ch or type(L) ~= "table" then return end
  local C = View.CHAR
  ch.header:SetWidth(L.contentW)
  ch.recorded:SetWidth(L.contentW)
  ch.card:SetWidth(L.contentW)
  local statusW = L.contentW - C.statusX - C.statusRight
  local fit = View.RowsThatFit(L.contentH, ch.n)
  for i, row in ipairs(ch.rows) do
    Kit.PlaceModuleRow(row, statusW)
    row:SetShown(i <= fit)
  end
  ch.errors:ClearAllPoints()
  ch.errors:SetPoint("TOPLEFT", 0, -(C.rowY + fit * C.rowH))
  Kit.PlaceModuleRow(ch.errors, statusW)
  ch.errors:Show()
  -- What this character may do (issue #143): under the Errors row, above the buttons
  if ui.maydo then ns.OfficerView.PlaceMayDo(ui, L, C.rowY + (fit + 1) * C.rowH + 4, C.buttons.h + 8) end
end

-- The class art on the card (d530): Kit.ClassBackground sets the atlas on both textures (which resets the tex coords in
-- the game; an unknown class or a missing atlas hides them), then the rows of the art inside the atlas's own coords,
-- split at solidW: classBg the solid part, classFade the rest, faded from alpha 1 to 0 (hidden when it cannot fade).
local function drawClassArt(ch, class)
  local okBg, okFade = Kit.ClassBackground(ch.classBg, class), Kit.ClassBackground(ch.classFade, class)
  if not okBg or not okFade then
    ch.classBg:Hide()
    ch.classFade:Hide()
    return
  end
  local A = View.CHAR.classBg
  local info = Compat.AtlasInfo(Kit.ClassBackgroundAtlas(class))
  if type(info) ~= "table" then return end
  local l, r, t, b = info.leftTexCoord, info.rightTexCoord, info.topTexCoord, info.bottomTexCoord
  if type(l) ~= "number" or type(r) ~= "number" or type(t) ~= "number" or type(b) ~= "number" then return end
  local top, bottom = t + (b - t) * A.top / A.artH, t + (b - t) * A.bottom / A.artH
  local mid = l + (r - l) * A.solidW / A.w
  ch.classBg:SetTexCoord(l, mid, top, bottom)
  ch.classFade:SetTexCoord(mid, r, top, bottom)
  if not Compat.FadeHorizontal(ch.classFade, 1, 0) then ch.classFade:Hide() end
end

-- The character block from ns.Char(): cheap, so Refresh fills it whatever the current page (as ui.info).
local function drawCharBlock()
  local ch = ui and ui.char
  if not ch then return end
  local c = ns.Char()
  local rows = View.CharacterRows(c)
  local class = type(c) == "table" and c.class or nil
  ch.name:SetText(type(c) == "table" and tostring(c.name or "?") or rows[1][2])
  setNameColor(ch.name, class)
  ch.level:SetText(type(c) == "table" and ("Level " .. tostring(c.level or "?")) or "")
  setClassIcon(ch, class, "groupfinder-icon-class-")
  drawClassArt(ch, class)
  local gold = type(c) == "table" and c.gold or nil
  Kit.SetMoney(ch.money, View.MoneyParts(gold), View.Gold(gold))
end

-- The module rows (each module's selftest runs here) and the Errors row; only while the page is current (Refresh).
local function drawChar()
  local ch = ui and ui.char
  if not ch then return end
  local C = View.CHAR
  local list = View.CharRows(ns.modules, Compat.Plain)
  ch.n = 0
  for i, data in ipairs(list) do
    local row = ch.rows[i]
    if not row then
      row = Kit.ModuleRow(ch.page)
      if not row then break end
      row:SetPoint("TOPLEFT", 0, -(C.rowY + (i - 1) * C.rowH))
      ch.rows[i] = row
    end
    fillRow(row, data)
    ch.n = i
  end
  fillRow(ch.errors, View.ErrorsMark(ns.DB().errors))
  if ui.maydo and not ns.Safe("Window", ns.OfficerView.DrawMayDo, ui) then ui.maydo.block:Hide() end
  placeChar(ui.layout)
end

local function buildSettingsPage(p, u)
  u.minimap = checkbox(p, "Show minimap button", 4, -14, function() run(Window.ToggleMinimap) end)
  -- on the minimap row (d526); a failure here never fails the page
  ns.Safe("Window", function()
    u.crest = checkbox(p, "Show faction crest", 220, -14, function(self)
      run(Window.SetWindowIcon, self:GetChecked() and "crest" or "bag")
    end)
  end)
  -- under the minimap row; none when Motion.lua did not load (the page stays as it was)
  if Kit.Motion then ns.Safe("Window", function()
    u.motion = checkbox(p, "Animations", 4, -44, function(self) run(Kit.Motion.SetEnabled, self:GetChecked()) end)
  end) end
end

-- ---------- Modules (R7, d407-d409) ----------
-- The suite's addons (View.SuiteRows) in one Kit.List under four column headers; the hub's row sits on a Kit.Card.
-- Plain frames only (nothing protected), so it draws in combat. Row cells hang off the row's right edge, as the
-- Roster's, so recycled rows never need placing again; placeModules sizes the column headers and list.
-- API 8 (d1042): the page holds three tabs, Addons | Guildmates | What's new, placed as the Bank page places Kit.Tabs
-- (its 32-tall holder at the page's top, in place of the old header bar), and one holder per tab under them. The
-- Addons pieces sit in their holder; their y offsets below are inside it (each 28 up from the header-bar page).
local MOD = { rowH = 52, headerY = 24, listY = 46, sub = { x = 6, y = 4 } }
-- the plan's View.MODULES_TABS, kept here (View.lua is another task's file): the holders start under the tab row;
-- w = a plain fallback button's width
local TABS = { holderY = 32, w = 96, entries = {
  { key = "addons", text = "Addons" }, { key = "mates", text = "Guildmates" }, { key = "news", text = "What's new" },
} }
local modulesTab = "addons" -- the tab chosen: Addons the first time, then the last chosen, for this session (f6214)
do -- the columns' offsets from the row's right edge (a row is SuiteLayout's listW wide at any page width)
  local Z = View.SuiteLayout(0)
  MOD.versionX, MOD.stateX, MOD.matesX = Z.version.x - Z.listW + 8, Z.state.x - Z.listW + 8, Z.mates.x - Z.listW + 8
  MOD.lineRight = 52 + Z.lineW - Z.listW
  MOD.versionW = Z.version.w - 8 -- the version text, inside its column (f3352)
end

local function modulesBuildRow(row)
  row.card = Kit.Card(row, 712, 50)
  if row.card then
    row.card:ClearAllPoints()
    row.card:SetPoint("TOPLEFT", 0, -1)
    row.card:SetPoint("TOPRIGHT", 0, -1)
    row.card:Hide()
    local level = row:GetFrameLevel() -- the card draws below the row's icon, texts and hover (f4442)
    if type(level) == "number" then row.card:SetFrameLevel(math.max(0, level - 1)) end
  end
  local edge = row:CreateTexture(nil, "BORDER")
  edge:SetColorTexture(TC.black[1], TC.black[2], TC.black[3], TC.black[4])
  edge:SetSize(38, 38)
  edge:SetPoint("TOPLEFT", 7, -7)
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(36, 36)
  row.icon:SetPoint("TOPLEFT", 8, -8)
  row.name = label(row, "", "normal")
  row.name:SetPoint("TOPLEFT", 52, -8)
  row.folder = label(row, "", "highlightSmall")
  row.folder:SetPoint("BOTTOMLEFT", row.name, "BOTTOMRIGHT", 6, 0)
  row.line = label(row, "", "highlightSmall")
  row.line:SetPoint("TOPLEFT", 52, -24)
  row.line:SetPoint("TOPRIGHT", row, "TOPRIGHT", MOD.lineRight, -24)
  row.line:SetJustifyV("TOP")
  if row.line.SetMaxLines then row.line:SetMaxLines(2) end
  row.version = label(row, "", "highlightSmall")
  row.version:SetWidth(MOD.versionW)
  row.version:SetWordWrap(false)
  row.sub = label(row, "", "highlightSmall")
  row.sub:SetPoint("TOPLEFT", row, "TOPRIGHT", MOD.versionX, -28)
  row.sub:SetTextColor(TC.mute[1], TC.mute[2], TC.mute[3])
  row.pill = Kit.Pill(row, "", "grey")
  if row.pill then row.pill:SetPoint("TOPLEFT", row, "TOPRIGHT", MOD.stateX, -16) end
  row.count = label(row, "", "highlightSmall")
  row.count:SetPoint("TOPLEFT", row, "TOPRIGHT", MOD.matesX, -21)
  Kit.ListHover(row)
  withTooltip(row, function(self)
    local r = self.data
    if type(r) ~= "table" then return nil end
    return { r.name, View.SuiteTooltip(r, ns.API, ns.VERSION) }
  end, function(self) return self.pill end)
end

-- Fills a row; every state-dependent piece is set both ways (frames are recycled). A missing row is dimmed piece by
-- piece (never row:SetAlpha, which would dim the pill too).
local function modulesInitRow(row, r)
  row.data = r
  local dim, g = r.dim == true, r.dim and 0.5 or TC.mute[1]
  if row.card then row.card:SetShown(r.state == "hub") end
  row.icon:SetTexture(r.icon)
  if row.icon.SetDesaturated then row.icon:SetDesaturated(dim) end
  row.icon:SetAlpha(dim and 0.5 or 1)
  row.name:SetFontObject(dim and Kit.Text("disable") or Kit.Text("normal"))
  row.name:SetText(r.name)
  row.folder:SetText(r.folder or "")
  row.folder:SetTextColor(g, g, g)
  row.folder:SetShown(r.folder ~= r.name)
  row.line:SetFontObject(dim and Kit.Text("disableSmall") or Kit.Text("highlightSmall"))
  row.line:SetText(r.line or "")
  row.version:SetFontObject(dim and Kit.Text("disableSmall") or Kit.Text("highlightSmall"))
  row.version:SetText(r.version or "")
  row.version:ClearAllPoints()
  row.version:SetPoint("TOPLEFT", row, "TOPRIGHT", MOD.versionX, r.sub and -14 or -21)
  row.sub:SetText(r.sub or "")
  row.sub:SetShown(r.sub ~= nil)
  Kit.SetPill(row.pill, r.pill, r.tone)
  row.count:SetFontObject(r.count == 0 and Kit.Text("disableSmall") or Kit.Text("highlightSmall"))
  row.count:SetText(tostring(r.count) .. " of " .. tostring(ui and ui.modules and ui.modules.total or 0))
end

-- ---------- What's new (API 8, d1040, d1041, d1059; mocks wn-1, wn-2) ----------
-- The login panel and the Modules page's What's new tab draw View.NewsRows as stacked wrapping text in one scroll
-- child (d1059): a version is a section header, an addon head the Suite.lua icon (16) and its gold name, a line a
-- bullet "- <text>" with word wrap and no line cap; each piece 2 px under the one above (8 before a group, 12 before a
-- release), all flush left. The content's height follows the texts. Pieces come from pools, reused on every draw.
local NEWS = { w = 460, h = 440, title = "What's new", foot = "Open it again any time: Modules, What's new.",
  sub = "What changed in each release, newest first.", subH = 24, barRoom = 24, textW = 412, headH = 26, headGap = 6,
  gap = 2, groupGap = 8, sectionGap = 12, iconSize = 16, nameX = 4 }

-- The scroll area on parent (Kit.ScrollArea, its bar 6 right of the frame, in the room left of the right edge),
-- inset by pad.
local function newsScroll(parent, name, pad)
  local s = Kit.ScrollArea(parent, name, 6)
  if not s then return nil end
  s.scroll:SetPoint("TOPLEFT", pad, -pad)
  s.scroll:SetPoint("BOTTOMRIGHT", -NEWS.barRoom, pad)
  return s
end

-- Lays rows out in s.content from the top, reusing s.pools; hides what this draw does not use. Texts come escaped
-- from View.NewsRows.
local function newsLayout(s, rows)
  local content, pools = s.content, s.pools
  local w = s.scroll:GetWidth()
  w = (type(w) == "number" and w > 0) and w or NEWS.textW
  content:SetWidth(w)
  local used = { head = 0, group = 0, line = 0 }
  local function take(kind, make)
    used[kind] = used[kind] + 1
    local p = pools[kind][used[kind]]
    if not p then
      p = make()
      pools[kind][used[kind]] = p
    end
    return p
  end
  local function place(piece, y, wide)
    piece:ClearAllPoints()
    piece:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
    if wide then piece:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, -y) end
    piece:Show()
  end
  local y, prev = 0, nil
  for _, r in ipairs(rows) do
    if r.kind == "version" then
      if prev then y = y + NEWS.sectionGap end
      local h = take("head", function() -- without the section header, its gold label alone
        local f = Kit.SectionHeader(content, 300, "")
        if f then return { frame = f, text = f.label } end
        local l = label(content, "", "normal")
        return { frame = l, text = l }
      end)
      h.text:SetText(r.text)
      place(h.frame, y, true)
      y = y + NEWS.headH + NEWS.headGap
    elseif r.kind == "addon" then
      if prev == "line" then y = y + NEWS.groupGap end
      local g = take("group", function()
        local t = icon(content, NEWS.iconSize)
        local n = label(content, "", "normal")
        n:SetPoint("LEFT", t, "RIGHT", NEWS.nameX, 0)
        return { icon = t, name = n }
      end)
      if r.icon then g.icon:SetTexture(r.icon) end
      place(g.icon, y)
      g.icon:SetShown(r.icon ~= nil)
      g.name:SetText(r.text)
      g.name:Show()
      y = y + NEWS.iconSize + NEWS.gap
    elseif r.kind == "line" then
      local f = take("line", function()
        local l = label(content, "", "highlight")
        l:SetJustifyV("TOP")
        l:SetWordWrap(true)
        return l
      end)
      f:SetWidth(w)
      f:SetText("- " .. r.text)
      place(f, y)
      y = y + f:GetStringHeight() + NEWS.gap
    end
    prev = r.kind
  end
  for kind, list in pairs(pools) do
    for i = used[kind] + 1, #list do
      local p = list[i]
      if kind == "group" then
        p.icon:Hide()
        p.name:Hide()
      elseif kind == "head" then
        p.frame:Hide()
      else
        p:Hide()
      end
    end
  end
  content:SetHeight(math.max(y, 1))
  if s.plain then
    s.range = math.max(0, y - (tonumber(s.scroll:GetHeight()) or 0))
    s.offset = math.min(s.offset or 0, s.range)
    content:ClearAllPoints()
    content:SetPoint("TOPLEFT", s.scroll, "TOPLEFT", 0, s.offset)
  else
    s.scroll:UpdateScrollChildRect()
  end
end

-- The What's new text on parent: { SetRows = function(self, rows) }, as the lists it replaced. A resize lays the
-- last rows out again at the new width. Throws on a missing piece.
local function newsStack(parent, name, pad)
  local s = newsScroll(parent, name, pad)
  if not s then error("What's new: no scroll area") end
  local content = Compat.CreateFrame("Frame", nil, s.scroll)
  if not content then error("What's new: no content frame") end
  content:SetPoint("TOPLEFT", s.scroll, "TOPLEFT", 0, 0)
  content:SetSize(NEWS.textW, 1)
  if not s.plain then s.scroll:SetScrollChild(content) end
  s.content, s.pools = content, { head = {}, group = {}, line = {} }
  function s.SetRows(_, rows)
    s.rows = rows
    newsLayout(s, rows)
  end
  s.scroll:HookScript("OnSizeChanged", safely(function() if s.rows then newsLayout(s, s.rows) end end))
  return s
end

-- A list filling parent: Kit.List, else frameType rows stacked on parent from top, at most spec.cap, then one line
-- in View.MoreText's wording (f6208, d1055).
local function stackedList(parent, spec, top, frameType, buildRow, initRow)
  local list = Kit.List(parent, spec.rowH, buildRow, initRow)
  if list then return list end
  local pool = {}
  local more = label(parent, "", "highlightSmall")
  more:SetTextColor(TC.mute[1], TC.mute[2], TC.mute[3])
  list = {}
  function list.SetRows(_, rows)
    local n = math.min(#rows, spec.cap)
    for i = 1, n do
      local row = pool[i]
      if not row then
        row = Compat.CreateFrame(frameType, nil, parent)
        if not row then return end
        row:SetHeight(spec.rowH)
        row:SetPoint("TOPLEFT", 0, -top - (i - 1) * spec.rowH)
        row:SetPoint("TOPRIGHT", 0, -top - (i - 1) * spec.rowH)
        buildRow(row)
        pool[i] = row
      end
      initRow(row, rows[i])
      row:Show()
    end
    for i = n + 1, #pool do pool[i]:Hide() end
    more:ClearAllPoints()
    more:SetPoint("TOPLEFT", 12, -top - n * spec.rowH - 4)
    more:SetText(View.MoreText(#rows - n))
    more:SetShown(#rows > n)
  end
  return list
end

-- A list row's group header: row.head (Kit.SectionHeader, f6262: the 26-px header and its 26-px art shrunk to fit a
-- rowH row, the label centred on it), and row.headText for a client without the section header art.
local headRow = {} -- one local for both (the main chunk is at LuaJIT's 200-local cap)
function headRow.build(row, rowH)
  row.head = Kit.SectionHeader(row, 300, "")
  if row.head then
    local h = rowH - 2
    row.head:SetHeight(h)
    for _, t in ipairs({ row.head:GetRegions() }) do
      if t ~= row.head.label and t:GetHeight() == 26 then t:SetHeight(h) end
    end
    row.head.label:ClearAllPoints()
    row.head.label:SetPoint("LEFT", 21, 0)
    row.head:SetPoint("TOPLEFT", 0, -1)
    row.head:SetPoint("TOPRIGHT", 0, -1)
  end
  row.headText = label(row, "", "normal")
  row.headText:SetPoint("TOPLEFT", 8, -5)
end

-- Shows text on the header built by headRow.build, or hides it when text is nil (set both ways: frames are recycled).
function headRow.set(row, text)
  if row.head then
    row.head.label:SetText(text or "")
    row.head:SetShown(text ~= nil)
  end
  row.headText:SetText((text and not row.head) and text or "")
  row.headText:SetShown(text ~= nil and not row.head)
end

-- ---------- Guildmates (API 8, f6207-f6209, d1047, d1049; mock tr-1) ----------
-- Rows over View.TrackerRows: a header row is a section header, a member row the class icon, name in class colour,
-- version (orange when older, "dev" grey), one icon per suite module (lit when advertised) and last heard. The column
-- offsets are from the row's right edge: Version 80, Modules 152, Last heard 90 wide; Name takes the rest.
local TRACK = { rowH = 22, cap = 60, headerY = 24, listY = 46, columns = { "Name", "Version", "Modules", "Last heard" },
  x = { -322, -242, -90 }, w = { 80, 152, 90 }, iconStep = 16, you = " |cffb8b8b8(you)|r" }

local function trackerBuildRow(row)
  headRow.build(row, TRACK.rowH)
  row.cls = { icon = icon(row, 16) }
  row.cls.icon:SetPoint("TOPLEFT", 6, -3)
  row.name = label(row, "", "highlightSmall")
  row.name:SetPoint("TOPLEFT", 28, -5)
  row.name:SetPoint("TOPRIGHT", row, "TOPRIGHT", TRACK.x[1] - 4, -5)
  row.name:SetWordWrap(false)
  row.version = label(row, "", "highlightSmall")
  row.version:SetPoint("TOPLEFT", row, "TOPRIGHT", TRACK.x[1] + 8, -5)
  row.mods = {}
  for _, s in ipairs(type(ns.SUITE) == "table" and ns.SUITE or {}) do
    if type(s) == "table" and not s.hub then
      local t = icon(row, 16)
      t:SetPoint("TOPLEFT", row, "TOPRIGHT", TRACK.x[2] + 8 + #row.mods * TRACK.iconStep, -3)
      t:SetTexture(s.icon)
      row.mods[#row.mods + 1] = { id = s.id, tex = t }
    end
  end
  row.heard = label(row, "", "highlightSmall")
  row.heard:SetPoint("TOPLEFT", row, "TOPRIGHT", TRACK.x[3] + 8, -5)
  Kit.ListHover(row)
  withTooltip(row, function(self) -- running rows only: none on header or No addon heard rows (Revision 3)
    local r = self.data
    local t = type(r) == "table" and r.kind == "member" and View.TrackerTooltip(r.entry, ns.SUITE, Compat.ServerTime())
    if not t then return nil end
    local lines = { t.header }
    for _, l in ipairs(t.lines) do lines[#lines + 1] = l end
    return lines
  end)
end

-- Every piece is set both ways (frames are recycled across header and member rows). Texts come escaped from View.
local function trackerInitRow(row, r)
  row.data = r
  local member = r.kind == "member"
  headRow.set(row, r.kind == "header" and r.text or nil)
  row.cls.icon:SetShown(member and r.class ~= nil)
  if member and r.class then setClassIcon(row.cls, r.class) end
  row.name:SetText(member and (r.name .. (r.you and TRACK.you or "")) or "")
  setNameColor(row.name, member and r.class or nil)
  row.version:SetText(member and r.version or "")
  local c = r.old and View.TRACKER_OLD or (r.dev and TC.mute) or TC.white
  row.version:SetTextColor(c[1], c[2], c[3])
  local lit = {}
  for _, id in ipairs(member and type(r.mods) == "table" and r.mods or {}) do lit[id] = true end
  for _, m in ipairs(row.mods) do
    m.tex:SetShown(member)
    if m.tex.SetDesaturated then m.tex:SetDesaturated(not lit[m.id]) end
    m.tex:SetAlpha(lit[m.id] and 1 or 0.25)
  end
  row.heard:SetText(member and r.heard or "")
  local g = r.heardGrey and TC.mute or TC.white
  row.heard:SetTextColor(g[1], g[2], g[3])
end

-- The Guildmates list; its stacked fallback starts at TRACK.listY and uses Buttons (hover and tooltip).
local function trackerList(parent)
  return stackedList(parent, TRACK, TRACK.listY, "Button", trackerBuildRow, trackerInitRow)
end

-- members, versions, opts, roster for the tab and the Addons tab's counts: in demo the DemoGuild's members and
-- made-up adverts (nothing real read); else the roster and one merged map, Versions() plus Version.Mine() under the
-- own key (f6209).
local function trackerData(now)
  local C, members = ns.Comm, {}
  local own = ns.VERSION ~= Compat.DEV_VERSION and ns.VERSION or nil
  if demoOn() then
    local guild = source()
    local key = C.Wire.Key
    for _, mm in pairs(type(guild) == "table" and type(guild.members) == "table" and guild.members or {}) do
      local k = key(mm.name)
      if k then members[#members + 1] = { key = k, name = mm.name, class = mm.class } end
    end
    return members, ns.DemoGuild.SuiteVersions(guild, now, key, own), { own = own }, nil
  end
  local rows = C.Roster()
  for k, r in pairs(rows) do members[#members + 1] = { key = k, name = r.name, class = r.class } end
  local versions, mine = C.Version.Versions(), C.Version.Mine()
  local ownKey = C.Wire.Key(mine.name)
  if ownKey then versions[ownKey] = mine end
  return members, versions, { own = own, isOfficer = C.IsOfficer, ownKey = ownKey }, rows
end

local function drawMates(m, members, versions, opts, now)
  local rows, summary, older = View.TrackerRows(members, versions, now, opts)
  m.mates.summary:SetText(View.TrackerSummary(summary, older))
  m.mates.list:SetRows(rows, true)
end

local newsPanel

-- The login panel (wn-1): a Kit.Dialog with the list in an inset, the foot line and Close. Throws on a missing piece.
local function buildNewsPanel()
  local d = Kit.Dialog("GuildSyncWhatsNew", NEWS.w, NEWS.h)
  if not d then error("What's new: no dialog") end
  d.title:SetText(NEWS.title)
  local inset = Kit.Inset(d)
  if not inset then error("What's new: no inset") end
  inset:SetPoint("TOPLEFT", 8, -28)
  inset:SetPoint("BOTTOMRIGHT", -8, 44)
  d.list = newsStack(inset, "GuildSyncWhatsNewScroll", 8)
  d.foot = label(d, NEWS.foot, "highlightSmall")
  d.foot:SetPoint("BOTTOMLEFT", 12, 16)
  d.foot:SetTextColor(TC.mute[1], TC.mute[2], TC.mute[3])
  d.close = button(d, "Close", -12, 12, function() d:Hide() end, 96, "BOTTOMRIGHT") -- closing stores nothing
  if not d.close then error("What's new: no Close button") end
  return d
end

-- Shows these sections (View.NewsSections, login form) in the panel. store: write the newest version shown to
-- GuildSyncDB3.settings.seenVersion, only once the panel reads shown (store-on-show, d1041); a throw stores nothing.
function Window.ShowNews(sections, store)
  if not newsPanel then newsPanel = buildNewsPanel() end
  newsPanel.list:SetRows(View.NewsRows(sections))
  newsPanel:Show()
  if store and newsPanel:IsShown() and sections[1] then ns.DB().settings.seenVersion = sections[1].version end
end

-- ---------- Report a bug (run r-20261106-s30b): a text to copy; nothing is sent or saved ----------
-- Built on the first open: the Kit.Dialog GuildSyncBugReport with What happened? (one line), the report as a read-only
-- multi-line EditBox in a newsScroll area, the foot line and Close. The typed text is kept for this session only
-- (q1949). Its state sits in this block, not in a new top-level local (f6288).
do
  local BUG = { w = 560, h = 470, textW = 512, typed = "" }

  -- Builds the report text from the facts read at this open (rev-f6, sec-f3: typing rebuilds only the text) and sets
  -- it; in plain mode keeps newsScroll's wheel range on the box.
  local function bugText(d)
    d.current = ns.BugReport.Build(d.facts, BUG.typed)
    d.box:SetText(d.current)
    local s = d.list
    if s.plain then s.range = math.max(0, (tonumber(d.box:GetHeight()) or 0) - (tonumber(s.scroll:GetHeight()) or 0)) end
  end

  -- Throws on a missing piece.
  local function buildBugReport()
    local d = Kit.Dialog("GuildSyncBugReport", BUG.w, BUG.h)
    if not d then error("Report a bug: no dialog") end
    d.title:SetText("Report a bug")
    label(d, "What happened?", "small"):SetPoint("TOPLEFT", 16, -32)
    local typed = Kit.InputBox(d, 516, 510)
    if not typed then error("Report a bug: no input box") end
    typed:SetPoint("TOPLEFT", 22, -46)
    typed:SetAutoFocus(false)
    typed:SetMaxLetters(ns.BugReport.TYPED_MAX or 300) -- the report keeps 300 bytes of it (sec-f3)
    typed:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    typed:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    typed:SetScript("OnTextChanged", safely(function(self, user)
      if not user then return end -- SetText by code fires this too
      BUG.typed = self:GetText() or ""
      bugText(d)
    end))
    label(d, "Report (selected: press Ctrl+C to copy)", "small"):SetPoint("TOPLEFT", 16, -74)
    local inset = Kit.Inset(d)
    if not inset then error("Report a bug: no inset") end
    inset:SetPoint("TOPLEFT", 8, -90)
    inset:SetPoint("BOTTOMRIGHT", -8, 44)
    local s = newsScroll(inset, "GuildSyncBugReportScroll", 8)
    if not s then error("Report a bug: no scroll area") end
    local box = Compat.CreateFrame("EditBox", nil, s.scroll)
    if not box then error("Report a bug: no report box") end
    box:SetMultiLine(true)
    box:SetMaxLetters(0)
    box:SetAutoFocus(false)
    box:SetFontObject("ChatFontNormal")
    local w = s.scroll:GetWidth()
    box:SetWidth((type(w) == "number" and w > 0) and w or BUG.textW)
    if s.plain then
      s.content = box -- newsScroll's own wheel moves it
      box:SetPoint("TOPLEFT", s.scroll, "TOPLEFT", 0, 0)
    else
      s.scroll:SetScrollChild(box)
    end
    -- HookScript: ScrollFrameTemplate may carry its own OnSizeChanged, which SetScript would replace
    s.scroll:HookScript("OnSizeChanged", function(_, sw) if type(sw) == "number" and sw > 0 then box:SetWidth(sw) end end)
    box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    box:SetScript("OnMouseUp", function(self) self:HighlightText() end)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    box:SetScript("OnTextChanged", function(self, user) if user then self:SetText(d.current) end end) -- read only
    d.box, d.list = box, s
    d.foot = label(d, "Paste it in #addon-feedback on Discord and add a screenshot.", "highlightSmall")
    d.foot:SetPoint("BOTTOMLEFT", 12, 16)
    d.close = button(d, "Close", -12, 12, function() d:Hide() end, 96, "BOTTOMRIGHT")
    if not d.close then error("Report a bug: no Close button") end
    return d
  end

  -- /gsync bug and the Report a bug button (ns.Commands.Bug): builds once, refreshes the text, shows and selects it.
  function Window.ShowBugReport()
    local shown = ns.Safe("Window", function()
      if not BUG.d then BUG.d = buildBugReport() end
      local d = BUG.d
      d.facts = ns.BugReport.Facts() -- once per open
      bugText(d)
      d:Show()
      d.box:SetFocus()
      d.box:HighlightText()
    end)
    if not shown then ns.Say("could not open the bug report window on this client.") end
  end
end

-- The login check, View.NEWS_DELAY s after login and again every NEWS_DELAY s while in combat (720 tries at most,
-- then not this session). Nothing for this client: the newest eligible version is stored silently. Demo never stores.
local NEWS_TRIES = 720
local function newsCheck(tries)
  if Compat.InCombat() then
    if tries < NEWS_TRIES then ns.After(View.NEWS_DELAY, function() newsCheck(tries + 1) end, "Window") end
    return
  end
  local seen = ns.DB().settings.seenVersion
  local loaded = function(f) return (Compat.AddOn(f) or {}).loaded end
  local sections = View.NewsSections(ns.CHANGELOG, seen, ns.VERSION, loaded, { login = true, max = View.NEWS_MAX })
  if #sections > 0 then return Window.ShowNews(sections, not demoOn()) end
  -- the newest eligible section, every group counted as loaded
  local newest = View.NewsSections(ns.CHANGELOG, seen, ns.VERSION, function() return true end, { login = true, max = 1 })[1]
  if newest and not demoOn() then ns.DB().settings.seenVersion = newest.version end
end

-- Shows the chosen tab's holder, hides the others and marks its tab (Kit.Tabs starts with every tab unselected).
local function showModulesTab(m)
  for _, e in ipairs(TABS.entries) do m.holders[e.key]:SetShown(e.key == modulesTab) end
  if m.tabs then
    m.tabs:Select(modulesTab)
  else
    for _, e in ipairs(TABS.entries) do markSelected(m.buttons[e.key], e.key == modulesTab) end
  end
end

-- The whole changelog, every release and every addon group (View.NewsSections without login). Never stores.
local function drawNews(m)
  m.news:SetRows(View.NewsRows(View.NewsSections(ns.CHANGELOG)), true)
end

local drawModules

local function chooseModulesTab(key)
  modulesTab = key
  if ui and ui.modules then showModulesTab(ui.modules) end
  drawModules()
end

-- Throws on a missing piece, so the ns.Safe around it records the failure under Window and build() hides the row.
-- Kit.Tabs is called bare: a throw fails the page; nil (no tab template) gives three plain buttons in the same row.
local function buildModulesPage(p, u)
  local m = { page = p, headers = {}, holders = {} }
  m.tabs = Kit.Tabs(p, TABS.entries, function(key) ns.Safe("Window", chooseModulesTab, key) end)
  if not m.tabs then
    m.buttons = {}
    for i, e in ipairs(TABS.entries) do
      local key, b = e.key, flatButton(p, TABS.w, 22)
      if not b then error("Modules: no tab button") end
      b:SetPoint("TOPLEFT", 4 + (i - 1) * (TABS.w + 2), -4)
      b:SetText(e.text)
      b:SetScript("OnClick", function() ns.Safe("Window", chooseModulesTab, key) end)
      m.buttons[key] = b
    end
  end
  for _, e in ipairs(TABS.entries) do
    local holder = Compat.CreateFrame("Frame", nil, p)
    if not holder then error("Modules: no tab holder") end
    holder:SetPoint("TOPLEFT", 0, -TABS.holderY)
    holder:SetPoint("BOTTOMRIGHT", 0, 0)
    holder:Hide()
    m.holders[e.key] = holder
  end
  local mt = { headers = {} } -- the Guildmates tab: summary line, column headers, the list
  mt.summary = label(m.holders.mates, "", "highlightSmall")
  mt.summary:SetPoint("TOPLEFT", MOD.sub.x, -MOD.sub.y)
  mt.summary:SetTextColor(TC.mute[1], TC.mute[2], TC.mute[3])
  for i, text in ipairs(TRACK.columns) do
    mt.headers[i] = Kit.ColumnHeader(m.holders.mates, text)
    if not mt.headers[i] then error("Modules: no column header") end
  end
  mt.list = trackerList(m.holders.mates)
  m.mates = mt
  m.newsSub = label(m.holders.news, NEWS.sub, "highlightSmall") -- mock wn-2's grey line under the tabs
  m.newsSub:SetPoint("TOPLEFT", MOD.sub.x, -MOD.sub.y)
  m.newsSub:SetTextColor(TC.mute[1], TC.mute[2], TC.mute[3])
  local newsBody = Compat.CreateFrame("Frame", nil, m.holders.news)
  if not newsBody then error("Modules: no news holder") end
  newsBody:SetPoint("TOPLEFT", 0, -NEWS.subH)
  newsBody:SetPoint("BOTTOMRIGHT", 0, 0)
  m.news = newsStack(newsBody, "GuildSyncNewsTabScroll", 0)
  p = m.holders.addons -- the Addons pieces below live in their holder
  m.sub = label(p, View.SUITE_SUBLINE, "highlightSmall")
  m.sub:SetPoint("TOPLEFT", MOD.sub.x, -MOD.sub.y)
  m.sub:SetTextColor(TC.mute[1], TC.mute[2], TC.mute[3])
  for i, text in ipairs(View.SUITE_COLUMNS) do
    m.headers[i] = Kit.ColumnHeader(p, text)
    if not m.headers[i] then error("Modules: no column header") end
  end
  withTooltip(m.headers[4], function() return View.SUITE_MATES_TIP end)
  m.list = Kit.List(p, MOD.rowH, modulesBuildRow, modulesInitRow)
  if not m.list then
    -- no ScrollBox templates on this client: the rows stacked on the page (six fit at the minimum size; kept for clients
    -- without the ScrollBox templates, as other hub pages keep theirs)
    local content = Compat.CreateFrame("Frame", nil, p)
    if not content then error("Modules: no list") end
    content:SetPoint("TOPLEFT", 0, -MOD.listY)
    content:SetPoint("TOPRIGHT", 0, -MOD.listY)
    content:SetHeight(1)
    local pool = {}
    m.list = { content = content }
    function m.list.SetRows(_, rows)
      for i, r in ipairs(rows) do
        local row = pool[i]
        if not row then
          row = Compat.CreateFrame("Button", nil, content)
          if not row then return end
          row:SetHeight(MOD.rowH)
          row:SetPoint("TOPLEFT", 0, -(i - 1) * MOD.rowH)
          row:SetPoint("TOPRIGHT", 0, -(i - 1) * MOD.rowH)
          modulesBuildRow(row)
          pool[i] = row
        end
        modulesInitRow(row, r)
        row:Show()
      end
      for i = #rows + 1, #pool do pool[i]:Hide() end
    end
  end
  showModulesTab(m)
  u.modules = m
end

-- Sizes the column headers and list for the page box L (View.WindowLayout). Makes no frame.
local function placeModules(m, L)
  local S = View.SuiteLayout(L.contentW)
  m.sub:SetWidth(L.contentW - 2 * MOD.sub.x) -- follows the page width (f3403)
  for i, key in ipairs({ "name", "version", "state", "mates" }) do
    local h = m.headers[i]
    h:ClearAllPoints()
    h:SetPoint("TOPLEFT", S[key].x, -MOD.headerY)
    h:SetWidth(S[key].w)
  end
  local mt = m.mates -- Guildmates columns: Name takes what the three right columns leave
  mt.summary:SetWidth(L.contentW - 2 * MOD.sub.x)
  for i, h in ipairs(mt.headers) do
    local x = i == 1 and 0 or S.listW + TRACK.x[i - 1]
    h:ClearAllPoints()
    h:SetPoint("TOPLEFT", x, -TRACK.headerY)
    h:SetWidth(i == 1 and S.listW + TRACK.x[1] or TRACK.w[i - 1])
  end
  if mt.list.box then
    mt.list.box:ClearAllPoints()
    mt.list.box:SetPoint("TOPLEFT", 0, -TRACK.listY)
    mt.list.box:SetPoint("BOTTOMRIGHT", S.listW - L.contentW, 0)
    mt.list.bar:ClearAllPoints()
    mt.list.bar:SetPoint("TOPLEFT", mt.list.box, "TOPRIGHT", S.barX - S.listW, 0)
    mt.list.bar:SetPoint("BOTTOMLEFT", mt.list.box, "BOTTOMRIGHT", S.barX - S.listW, 0)
  end
  if not m.list.box then return end -- the stacked fallback is anchored once, in buildModulesPage
  m.list.box:ClearAllPoints()
  m.list.box:SetPoint("TOPLEFT", 0, -MOD.listY)
  m.list.box:SetPoint("BOTTOMRIGHT", S.listW - L.contentW, 0)
  m.list.bar:ClearAllPoints()
  m.list.bar:SetPoint("TOPLEFT", m.list.box, "TOPRIGHT", S.barX - S.listW, 0)
  m.list.bar:SetPoint("BOTTOMLEFT", m.list.box, "BOTTOMRIGHT", S.barX - S.listW, 0)
end

-- The chosen tab; the Addons rows, from this client's addons; Guildmates from the adverts, or in demo only from
-- DemoGuild.SUITE_HEARD (d408). The What's new list draws under its own Safe: a throw hides only its holder.
function drawModules()
  local m = ui and ui.modules
  if not m then return end
  showModulesTab(m)
  if modulesTab == "news" and not ns.Safe("Window", drawNews, m) then m.holders.news:Hide() end
  local now = Compat.ServerTime()
  local members, versions, opts, roster
  local read = ns.Safe("Window", function() members, versions, opts, roster = trackerData(now) end) -- f6220
  if modulesTab == "mates" and not (read and ns.Safe("Window", drawMates, m, members, versions, opts, now)) then
    m.holders.mates:Hide()
  end
  local heard
  if not read then
    heard = { total = 0 } -- the adverts could not be read: the Addons tab still draws, every count 0
  elseif demoOn() then
    local guild = source()
    local total = type(guild) == "table" and tonumber(guild.count) or 0
    heard = { total = total }
    for id, n in pairs(ns.DemoGuild and ns.DemoGuild.SUITE_HEARD or {}) do heard[id] = math.min(n, total) end
  else
    heard = View.SuiteHeard(versions, roster, now) -- the merged map, own row included (f6209)
  end
  m.total = heard.total
  m.list:SetRows(View.SuiteRows(ns.SUITE, Compat.AddOn, ns.NeedsNewer, heard), true)
end

-- ---------- officer actions (0.9) ----------
-- The Roster side panel's Promote, Demote, Remove from guild and Edit notes. View decides who sees which button
-- (View.MemberActions); a button this character may not use is hidden. Each click makes at most one client call,
-- from its own click handler. Remove asks first in a small window. After a rank change
-- or a removal no other one can run until the roster shows it, or View.CONFIRM_SECONDS pass and a line says it did not.

local confirm, notes

local function rowByGuid(guid)
  if guid == nil then return nil end
  for _, r in ipairs(roster.all) do if r.guid == guid then return r end end
  return nil
end

local function movePending()
  for _, p in ipairs(acting.pending) do if p.kind ~= "public" and p.kind ~= "officer" then return true end end
  return false
end

-- For a member row: the line that stops every action now (or nil) and what this character may do.
-- forNotes: a pending rank change does not hold up a note.
local function actionsFor(r, forNotes)
  local guild = roster.guild
  local _, _, perms = source()
  local acts = View.MemberActions(perms, r, guild and type(guild.ranks) == "table" and #guild.ranks or nil)
  acts.notes = acts.editPublic or (acts.editOfficer and guild ~= nil and guild.canSeeOfficerNotes == true)
  local block = View.ActionBlock({ own = guild ~= nil and guild.by == ns.CharKey(), partial = guild ~= nil and guild.partial,
    combat = Compat.InCombat() or Compat.EncounterRestricted(), pending = not forNotes and movePending() })
  return block, acts
end

-- Read the roster now, and the next roster event at once (past the throttle).
local function rescan()
  if not ns.Roster then return end
  ns.Roster.ScanNow()
  ns.Roster.ExpectChange()
end

-- The member a click is for, looked up again, with what may be done now; nil after a line saying why not.
-- A rank change or removal also reads the member's rank in game now: when it is not the recorded one, or cannot be
-- read, no call is made and the roster is read again. With the two equal, every rule (this character's permission
-- and own rank, both read now in Compat.GuildPermissions; not at or above that rank; a promote stays below it) has
-- been checked against the live rank.
-- In demo every click on a member says the inert line and does nothing (no client call, no window).
local function demoInert()
  if not demoOn() then return false end
  ns.Say(ns.Demo.LINES.inert)
  return true
end

local GONE_LINE = "that member is not in the recorded roster any more."

local function clickTarget(guid, forNotes)
  if demoInert() then return nil end -- first: also stops a confirm or notes window opened before demo turned on
  local r = rowByGuid(guid)
  if not r then ns.Say(GONE_LINE) return nil end
  local block, acts = actionsFor(r, forNotes)
  if block then ns.Say(block) return nil end
  if not forNotes then
    local live = Compat.GuildRankIndex(r.guid)
    if live ~= r.rankOrder then
      ns.Say(live == nil and View.RankUnreadLine(r.name) or View.RankChangedLine(r.name))
      rescan()
      Window.Refresh()
      return nil
    end
  end
  return r, acts
end

-- After a call: remember it, ask for the roster, say what was done, and check in CONFIRM_SECONDS.
local function started(p, line)
  table.insert(acting.pending, p)
  if ns.Roster then ns.Roster.ExpectChange() end
  ns.Say(line)
  ns.After(View.CONFIRM_SECONDS, function()
    if ns.Roster then ns.Roster.ScanNow() end
    -- after a failure line the next roster event is read at once, so a late change still shows within seconds
    if checkPending(p) and ns.Roster then ns.Roster.ExpectChange() end
    Window.Refresh()
  end, "Window")
  Window.Refresh()
end

local function rankName(i)
  local ranks = roster.guild and roster.guild.ranks
  return type(ranks) == "table" and ranks[i + 1] or ("rank " .. (i + 1))
end

-- One Promote or Demote call for row r, to rank index newIndex. The call takes the name with realm as the client
-- gives it now; the recorded name (realm cut) is only for the lines.
local function moveRank(r, kind, newIndex)
  local called
  local who = Compat.FullName(r.guid) or r.name
  if kind == "promote" then called = Compat.GuildPromote(who) else called = Compat.GuildDemote(who) end
  if not called then ns.Say("this client did not take the " .. kind .. " call.") return end
  started({ kind = kind, guid = r.guid, name = r.name, rankOrder = newIndex }, View.ActionLine(kind, r.name, rankName(newIndex)))
end

-- Promote or Demote for the member guid (the panel's selection or the right-clicked row; never filled in).
local function onRankButton(kind, guid)
  local r, acts = clickTarget(guid)
  if not r then return end
  if not acts[kind] then ns.Say(View.NOT_YOURS) return end
  moveRank(r, kind, r.rankOrder + (kind == "promote" and -1 or 1))
end

local function buildConfirm()
  local f = Kit.Dialog("GuildSyncConfirm", 340, 120) -- Escape hides it: the same as Cancel
  if not f then return nil end
  f.title:SetText("GuildSync")
  f.question = label(f, "", "highlight")
  f.question:SetPoint("TOPLEFT", 14, -34)
  f.question:SetWidth(312)
  f.remove = button(f, "Remove", -14, 12, safely(function()
    f:Hide()
    local r, acts = clickTarget(f.guid)
    if not r then return end
    if not acts.remove then ns.Say(View.NOT_YOURS) return end
    if not Compat.GuildRemove(r.guid) then ns.Say("this client did not take the remove call.") return end
    started({ kind = "remove", guid = r.guid, name = r.name }, View.ActionLine("remove", r.name))
  end), 100, "BOTTOMRIGHT")
  f.cancel = button(f, "Cancel", 14, 12, function() f:Hide() end, 100)
  f:Hide()
  return f
end

-- "Remove from guild" for the member guid: the confirm window only; its Remove button makes the call.
function Window.AskRemove(guid)
  if demoInert() then return end
  local r = rowByGuid(guid)
  if not r then ns.Say(GONE_LINE) return end
  local block, acts = actionsFor(r)
  if block then ns.Say(block) return end
  if not acts.remove then ns.Say(View.NOT_YOURS) return end
  if not confirm then confirm = buildConfirm() end
  if not confirm then ns.Say("could not open the confirm window on this client.") return end
  confirm.guid = r.guid
  confirm.question:SetText(View.RemoveQuestion(r.name))
  confirm:Show()
end

-- The boxes' notes (a typed "|" counts once), each only when its box is shown.
local function editedNotes(f)
  return { public = f.public:IsShown() and View.NoteFromBox(f.public:GetText()) or nil,
    officer = f.officer:IsShown() and View.NoteFromBox(f.officer:GetText()) or nil }
end

-- "Save public note" / "Save officer note": one SetNote call for that note only. The window stays open while the
-- other note still has an unsaved change.
local function saveNote(isPublic)
  local f = notes
  local key = isPublic and "public" or "officer"
  local r, acts = clickTarget(f.guid, true)
  if not r then return end
  local allowed
  if isPublic then allowed = f.can.editPublic and acts.editPublic else allowed = f.can.editOfficer and acts.editOfficer end
  if not allowed then ns.Say(View.NOT_YOURS) return end
  local edited = editedNotes(f)
  local changes, why = View.NoteChanges(f.saved, { [key] = edited[key] }, { editPublic = isPublic, editOfficer = not isPublic })
  if not changes then
    f.result:SetText(why)
    ns.Say(why)
    return
  end
  local c = changes[1]
  if not c then
    f.result:SetText("The " .. key .. " note did not change.")
    return
  end
  if not Compat.GuildSetNote(r.guid, c.note, c.isPublic) then ns.Say("this client did not take the note call.") return end
  f.saved[key] = c.note
  started({ kind = key, guid = r.guid, name = r.name, note = c.note }, View.ActionLine(key, r.name))
  local rest = View.NoteChanges(f.saved, edited, f.can)
  if rest == nil or #rest > 0 then -- the other note changed (or is too long): keep it on screen
    f.result:SetText((isPublic and "Public" or "Officer") .. " note saved. The other note is not saved yet.")
  else
    f:Hide()
  end
end

local function noteBox(f, text, y)
  local l = label(f, text, "small")
  l:SetPoint("TOPLEFT", 16, y)
  local box = Kit.InputBox(f, 336, 300)
  if not box then return nil end
  box:SetPoint("TOPLEFT", 22, y - 14)
  box:SetAutoFocus(false)
  -- no SetMaxLetters: the box counts a typed "|" as two; Save checks View.NOTE_MAX letters (View.CleanNote)
  box:SetScript("OnEscapePressed", function() f:Hide() end)
  box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  box.label = l
  return box
end

local function showBox(box, on)
  if on then box:Show() box.label:Show() else box:Hide() box.label:Hide() end
end

local function buildNotes()
  local f = Kit.Dialog("GuildSyncNotes", 380, 180)
  if not f then return nil end
  f.saved, f.can = {}, {}
  f.public = noteBox(f, "Public note", -32)
  f.officer = noteBox(f, "Officer note", -76)
  if not f.public or not f.officer then return nil end
  f.result = label(f, "", "highlightSmall")
  f.result:SetPoint("BOTTOMLEFT", 14, 42)
  f.result:SetWidth(352)
  f.saveOfficer = button(f, "Save officer note", -14, 12, safely(function() saveNote(false) end), 130, "BOTTOMRIGHT")
  f.savePublic = button(f, "Save public note", -150, 12, safely(function() saveNote(true) end), 130, "BOTTOMRIGHT")
  f.cancel = button(f, "Cancel", 14, 12, function() f:Hide() end, 80)
  if not f.savePublic or not f.saveOfficer then return nil end
  f:Hide()
  return f
end

-- "Edit notes": the notes of the member guid in two boxes (each only when this character may edit it).
function Window.OpenNotes(guid)
  if demoInert() then return end
  local r = rowByGuid(guid)
  if not r then ns.Say(GONE_LINE) return end
  local block, acts = actionsFor(r, true)
  if block then ns.Say(block) return end
  if not acts.notes then ns.Say(View.NOT_YOURS) return end
  if not notes then notes = buildNotes() end
  if not notes then ns.Say("could not open the notes window on this client.") return end
  local f = notes
  f.guid = r.guid
  f.saved = { public = r.note or "", officer = r.officerNote or "" }
  f.can = { editPublic = acts.editPublic, editOfficer = acts.editOfficer and roster.guild.canSeeOfficerNotes == true }
  f.title:SetText("Notes for " .. r.name)
  f.public:SetText(View.NoteToBox(f.saved.public))
  f.officer:SetText(View.NoteToBox(f.saved.officer))
  showBox(f.public, f.can.editPublic)
  showBox(f.officer, f.can.editOfficer)
  if f.can.editPublic then f.savePublic:Show() else f.savePublic:Hide() end
  if f.can.editOfficer then f.saveOfficer:Show() else f.saveOfficer:Hide() end
  f.result:SetText("")
  f:Show()
end

local ACTIONS = { { key = "promote", text = "Promote" }, { key = "demote", text = "Demote" },
  { key = "remove", text = "Remove from guild" }, { key = "notes", text = "Edit notes" } }

-- What may be done to row sel now, in the panel's order (entries of ACTIONS), and the line when nothing may.
local function shownActions(sel)
  local block, acts = actionsFor(sel)
  if not (acts.promote or acts.demote or acts.remove or acts.notes) then return {}, View.NOT_YOURS end
  if block then return {}, block end
  local out = {}
  for _, a in ipairs(ACTIONS) do if acts[a.key] then table.insert(out, a) end end
  return out, ""
end

-- One action for the member guid, as its panel button does it (called from the button or the menu pick).
local function runAction(key, guid)
  if key == "remove" then Window.AskRemove(guid)
  elseif key == "notes" then Window.OpenNotes(guid)
  else onRankButton(key, guid) end
end

-- The side panel's buttons for the selected row: only those this character may use now, stacked bottom up;
-- else one line (Not yours to change, or why not now).
local function drawActions(d, sel)
  local shown, line = {}, ""
  if sel then
    local acts
    acts, line = shownActions(sel)
    for _, a in ipairs(acts) do
      if d.byAction[a.key] then table.insert(shown, d.byAction[a.key]) end
    end
  end
  for _, b in ipairs(d.actionButtons) do b:Hide() end
  for i, b in ipairs(shown) do
    b:ClearAllPoints()
    b:SetPoint("BOTTOMLEFT", 8, 8 + (#shown - i) * (BUTTON_H + 4))
    b:Show()
  end
  d.actionLine:SetText(line)
  return #shown
end

local function buildActions(d)
  local w = View.DETAIL_W - 16
  d.byAction, d.actionButtons = {}, {}
  for _, a in ipairs(ACTIONS) do
    -- the selection is read at click time and passed as the guid
    local b = button(d, a.text, 8, 8, safely(function() runAction(a.key, roster.selected) end), w)
    if b then
      b:Hide()
      d.byAction[a.key] = b
      table.insert(d.actionButtons, b)
    end
  end
  d.promote, d.demote, d.remove, d.notesButton = d.byAction.promote, d.byAction.demote, d.byAction.remove, d.byAction.notes
  d.actionLine = label(d, "", "disableSmall")
  d.actionLine:SetPoint("BOTTOMLEFT", 8, 10)
  d.actionLine:SetWidth(w)
end

-- The officer action windows and what is waiting for the roster. For the tests.
function Window.ConfirmFrame() return confirm end
function Window.NotesFrame() return notes end
function Window.Acting() return acting end

-- ---------- Overview page ----------
-- Blocks from View.OverviewLayout: the counts strip, the class mix bar and its chips, two columns (Online now,
-- Professions covered) and the guild log, drawn with Forever's own pieces through the Kit. Every frame is made in
-- buildOverview (the chips on their first draw); a resize only re-places them (relayout).

local OL = View.OverviewLayout(0) -- the block tops and sizes (logShown is worked out per size in relayout)
local ROW_TOP = OL.rows - OL.cols -- a block's rows start this far below its top (under the 26-px header)
local MIX_SLOTS = 13 -- class mix segments built up front, one per class the client can have; more are not drawn
local PROF_SCALE = 0.65 -- the profession bars are the class mix bar at this scale
local PROF_BAR_X, PROF_BAR_RIGHT = 130, 40 -- the profession bar runs from x 130 to colW - 40 (page units)
local CHIP_GAP = 14

-- Width of a profession bar in its own (scaled) units.
local function profBarW(L) return (L.colW - PROF_BAR_RIGHT - PROF_BAR_X) / PROF_SCALE end

local function mixLines(c)
  return { c.name, c.count .. (c.count == 1 and " member" or " members") .. " at " .. View.MAX_LEVEL }
end

-- Class mix segments in the bar's 15-px fill line (STAT_INSET in from each end), 1 px apart, widths over what the
-- gaps leave.
local function placeSegments(o)
  local mix = o.mix or {}
  local n = math.min(#mix, #o.segs)
  local fillW = ui.layout.contentW - OL.barX - 2 * Kit.STAT_INSET - math.max(n - 1, 0)
  local widths = View.SegmentWidths({ unpack(mix, 1, n) }, fillW)
  local x = 0
  for i = 1, n do
    local s, w = o.segs[i], widths[i] or 0
    s:ClearAllPoints()
    s:SetPoint("TOPLEFT", x, 0)
    s:SetSize(w, OL.fillH)
    if w > 0 then s:Show() else s:Hide() end
    x = x + w + 1
  end
  for i = n + 1, #o.segs do o.segs[i]:Hide() end
end

-- One chip per class below the bar, 14 px apart; chips past the page's right edge hide.
local function placeChips(o)
  local x = 0
  for i, chip in ipairs(o.chips) do
    if chip.used then
      chip:ClearAllPoints()
      chip:SetPoint("TOPLEFT", x, -OL.chips)
      chip:SetShown(x + chip.w <= ui.layout.contentW)
      x = x + chip.w + CHIP_GAP
    else
      chip:Hide()
    end
  end
end

local function chipFrame(o, i)
  local chip = o.chips[i]
  if chip then return chip end
  chip = Compat.CreateFrame("Frame", nil, o.panel)
  if not chip then return nil end
  chip:SetHeight(18)
  chip.icon = icon(chip, 18)
  chip.icon:SetPoint("LEFT", 0, 0)
  chip.iconClass = false
  chip.label = label(chip, "", "highlightSmall")
  chip.label:SetPoint("LEFT", 22, 0)
  chip.lines = false
  chip.w = 0
  withTooltip(chip, function(self) return self.lines end)
  o.chips[i] = chip
  return chip
end

local function drawMix(o, rows)
  o.mix = View.ClassMix(rows)
  for i, c in ipairs(o.mix) do
    local s = o.segs[i]
    if s then
      local r, g, b = Compat.ClassColor(c.class)
      if not r then r, g, b = 0.5, 0.5, 0.5 end
      s.tex:SetVertexColor(r, g, b)
      s.lines = mixLines(c)
    end
    local chip = chipFrame(o, i)
    if chip then
      setClassIcon(chip, c.class, "groupfinder-icon-class-")
      chip.label:SetText(c.name .. " " .. c.count)
      local sw = chip.label:GetStringWidth()
      chip.w = 22 + ((type(sw) == "number" and sw > 0) and math.ceil(sw) or 7 * #chip.label:GetText())
      chip:SetWidth(chip.w)
      chip.lines = mixLines(c)
      chip.used = true
    end
  end
  for i = #o.mix + 1, #o.chips do o.chips[i].used = false end
  placeSegments(o)
  placeChips(o)
end

-- A row of a column or of the log block: 20 tall, from 30 below the block's top (under its 26-px header).
local function blockRow(kind, parent, i)
  local f = Compat.CreateFrame(kind, nil, parent)
  if not f then return nil end
  local y = -ROW_TOP - (i - 1) * OL.rowH
  f:SetHeight(OL.rowH)
  f:SetPoint("TOPLEFT", 0, y)
  f:SetPoint("TOPRIGHT", 0, y)
  f.icon = icon(f, 16)
  f.icon:SetPoint("LEFT", 4, 0)
  return f
end

local function onlineRow(parent, i)
  local f = blockRow("Button", parent, i)
  if not f then return nil end
  local hl = f:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints(f)
  if not Kit.Atlas(hl, "common-list-hoverbg-mid", HIGHLIGHT) then hl:SetBlendMode("ADD") end
  f.iconClass = false
  f.nameText = label(f, "", "highlightSmall")
  f.nameText:SetPoint("LEFT", 26, 0)
  f.nameText:SetWidth(120)
  f.nameText:SetWordWrap(false)
  f.rank = label(f, "", "highlightSmall")
  f.rank:SetPoint("LEFT", 150, 0)
  f.rank:SetWidth(98)
  f.rank:SetWordWrap(false)
  f.zone = label(f, "", "disableSmall")
  f.zone:SetPoint("LEFT", 252, 0)
  f.zone:SetPoint("RIGHT", -4, 0)
  f.zone:SetWordWrap(false)
  f.member = false
  f:SetScript("OnClick", safely(function(self) if self.member then Window.OpenMember(self.member) end end))
  return f
end

local function professionRow(parent, i)
  local f = blockRow("Frame", parent, i)
  if not f then return nil end
  f.nameText = label(f, "", "highlightSmall")
  f.nameText:SetPoint("LEFT", 26, 0)
  f.nameText:SetWidth(100)
  f.nameText:SetWordWrap(false)
  f.count = label(f, "", "highlightSmall")
  f.count:SetPoint("RIGHT", -4, 0)
  f.count:SetWidth(30)
  f.count:SetJustifyH("RIGHT")
  -- The class mix bar at 0.65: its offsets are in its own scaled units, so divided by the scale.
  local bar = Kit.StatBar(f, PROF_SCALE)
  if not bar then return nil end
  bar:SetPoint("LEFT", PROF_BAR_X / PROF_SCALE, 0)
  f.bar = bar
  f.fill = (bar.fill or bar):CreateTexture(nil, "ARTWORK")
  f.fill:SetPoint("TOPLEFT", 0, 0)
  f.fill:SetPoint("BOTTOMLEFT", 0, 0)
  Kit.Atlas(f.fill, "common-stat-bar-white", BAR_TEXTURE)
  Kit.Mask(bar, { f.fill }, "common-stat-bar-Mask")
  f.frac = 0
  -- The text at normal size: on a frame of the row above the bar, centred on the bar.
  local over = Compat.CreateFrame("Frame", nil, f)
  if over then
    over:SetAllPoints(f)
    local level = bar:GetFrameLevel()
    if type(level) == "number" then over:SetFrameLevel(level + 2) end
  end
  f.barText = label(over or f, "", "highlightSmall")
  f.barText:SetPoint("CENTER", bar, "CENTER", 0, 0)
  f.lines = false
  withTooltip(f, function(self) return self.lines end)
  return f
end

local function placeFill(f, L)
  local w = (profBarW(L) - 2 * Kit.STAT_INSET) * f.frac -- the fill line, inside the track
  if w > 0 then
    f.fill:SetWidth(w)
    f.fill:Show()
  else
    f.fill:SetWidth(0)
    f.fill:Hide()
  end
end

local function logRow(parent, i)
  local f = blockRow("Frame", parent, i)
  if not f then return nil end
  f.text = label(f, "", "highlightSmall")
  f.text:SetPoint("LEFT", 26, 0)
  f.text:SetPoint("RIGHT", -72, 0)
  f.text:SetWordWrap(false)
  f.age = label(f, "", "disableSmall")
  f.age:SetPoint("RIGHT", -4, 0)
  f.age:SetWidth(66)
  f.age:SetJustifyH("RIGHT")
  return f
end

local function buildOverview(p, u)
  local o = { panel = p, cells = {}, dividers = {}, segs = {}, chips = {}, online = {}, profs = {}, log = {}, mix = {} }
  u.overview = o

  -- the counts strip: one stone texture, four cells, three dividers
  local strip = Compat.CreateFrame("Frame", nil, p)
  if not strip then return false end
  strip:SetPoint("TOPLEFT", 0, -OL.strip)
  strip:SetPoint("TOPRIGHT", 0, -OL.strip)
  strip:SetHeight(OL.stripH)
  local stone = strip:CreateTexture(nil, "BACKGROUND")
  stone:SetAllPoints(strip)
  Kit.Atlas(stone, "groupfinder-Stat-StoneBG", PANEL_BG)
  o.strip = strip
  for i = 1, 4 do
    local t = Compat.CreateFrame("Frame", nil, strip)
    if t then
      t:SetHeight(OL.stripH)
      t.value = label(t, "", "huge")
      t.value:SetPoint("TOP", 0, -9)
      t.label = label(t, "", "small")
      t.label:SetPoint("TOP", 0, -35)
      t.lines = false
      withTooltip(t, function(self) return self.lines end)
      o.cells[i] = t
    end
  end
  for k = 1, 3 do
    local d = strip:CreateTexture(nil, "ARTWORK")
    d:SetSize(11, 50)
    Kit.Atlas(d, "common-framedivider", TC.divider)
    o.dividers[k] = d
  end

  -- the class mix: the title left of the bar, the segments in its fill line under one mask
  o.bar = Kit.StatBar(p, 1)
  if not o.bar then return false end
  o.bar:SetPoint("TOPLEFT", OL.barX, -OL.mix)
  o.bar:SetPoint("TOPRIGHT", 0, -OL.mix)
  o.mixTitle = label(p, "Class mix at " .. View.MAX_LEVEL, "normal")
  o.mixTitle:SetPoint("LEFT", o.bar, "LEFT", -OL.barX, 0)
  local textures = {}
  for i = 1, MIX_SLOTS do
    local s = Compat.CreateFrame("Frame", nil, o.bar.fill or o.bar)
    if not s then break end
    s.tex = s:CreateTexture(nil, "ARTWORK")
    s.tex:SetAllPoints(s)
    Kit.Atlas(s.tex, "common-stat-bar-white", BAR_TEXTURE)
    s.lines = false
    withTooltip(s, function(self) return self.lines end)
    s:Hide()
    o.segs[i] = s
    textures[i] = s.tex
  end
  Kit.Mask(o.bar, textures, "common-stat-bar-Mask")

  -- two columns under their header bars
  local left = Compat.CreateFrame("Frame", nil, p)
  local right = Compat.CreateFrame("Frame", nil, p)
  if not left or not right then return false end
  local colH = ROW_TOP + math.max(View.ONLINE_LIMIT, View.PROF_LIMIT) * OL.rowH + 16
  left:SetPoint("TOPLEFT", 0, -OL.cols)
  left:SetHeight(colH)
  right:SetPoint("TOPLEFT", left, "TOPRIGHT", GAP, 0)
  right:SetPoint("TOPRIGHT", p, "TOPRIGHT", 0, -OL.cols)
  right:SetHeight(colH)
  o.left = left

  o.onlineHeader = Kit.HeaderBar(left, "Online now", 1)
  if not o.onlineHeader then return false end
  o.onlineHeader:SetPoint("TOPLEFT", 0, 0)
  for i = 1, View.ONLINE_LIMIT do o.online[i] = onlineRow(left, i) end
  o.onlineMore = label(left, "", "disableSmall")
  o.onlineEmpty = label(left, "", "disableSmall")
  o.onlineEmpty:SetPoint("TOPLEFT", 4, -ROW_TOP - 2)

  o.profHeader = Kit.HeaderBar(right, "Professions covered", 1)
  if not o.profHeader then return false end
  o.profHeader:SetPoint("TOPLEFT", 0, 0)
  for i = 1, View.PROF_LIMIT do o.profs[i] = professionRow(right, i) end
  o.profMore = label(right, "", "disableSmall")
  o.profEmpty = label(right, "", "disableSmall")
  o.profEmpty:SetPoint("TOPLEFT", 4, -ROW_TOP - 2)

  -- the guild log: hidden as a whole when the page is too short for it (relayout)
  local logBlock = Compat.CreateFrame("Frame", nil, p)
  if not logBlock then return false end
  logBlock:SetPoint("TOPLEFT", 0, -OL.logHeader)
  logBlock:SetPoint("TOPRIGHT", 0, -OL.logHeader)
  logBlock:SetHeight(OL.need - OL.logHeader)
  o.logBlock = logBlock
  o.logHeader = Kit.HeaderBar(logBlock, "Recent in the guild log", 1)
  if not o.logHeader then return false end
  o.logHeader:SetPoint("TOPLEFT", 0, 0)
  for i = 1, View.LOG_LIMIT do o.log[i] = logRow(logBlock, i) end
  o.logEmpty = label(logBlock, "", "disableSmall")
  o.logEmpty:SetPoint("TOPLEFT", 4, -ROW_TOP - 2)
  return true
end

-- Redraws the Overview. Skipped when neither the roster nor the guild log changed since the last draw, unless the
-- page was just opened or Crafting's skill fact changed (o.stamp cleared).
function Window.DrawOverview()
  local o = ui and ui.overview
  if not o then return end
  if ui.needs then -- Needs you (issue #143): drawn on every refresh, the guild log placed under it
    if not ns.Safe("Window", ns.OfficerView.DrawNeeds, ui) then ui.needs.count = 0 end
    Window.PlaceOverviewLog(ui.layout)
  end
  local guild = syncRows()
  local _, log = source()
  if o.stamp == roster.stamp and o.logTable == log then return end
  o.stamp, o.logTable = roster.stamp, log
  local rows = roster.all

  for i, tile in ipairs(View.StatTiles(rows, guild and guild.ranks)) do
    local t = o.cells[i]
    if t then
      t.value:SetText(View.TileValue(tile))
      t.label:SetText(tile.label)
      t.lines = { tile.label, tile.hint }
    end
  end

  drawMix(o, rows)

  local online, more = View.OnlineList(rows, View.ONLINE_LIMIT)
  for i = 1, View.ONLINE_LIMIT do
    local f, r = o.online[i], online[i]
    if f and r then
      f.member = r.guid
      setClassIcon(f, r.class, "groupfinder-icon-class-")
      f.nameText:SetText(r.name)
      setNameColor(f.nameText, r.class)
      f.rank:SetText(r.rank or "?")
      local c = View.TIER_TEXT[View.RankTier(r.rankOrder, roster.raiderOrder)]
      f.rank:SetTextColor(c[1], c[2], c[3])
      f.zone:SetText(r.zone or "")
      f:Show()
    elseif f then
      f.member = false
      f.nameText:SetText("") -- a hidden row keeps no name from an earlier draw (a demo name after /gsync demo off)
      f.zone:SetText("")
      f:Hide()
    end
  end
  o.onlineMore:ClearAllPoints()
  o.onlineMore:SetPoint("TOPLEFT", 4, -ROW_TOP - #online * OL.rowH)
  o.onlineMore:SetText(View.MoreText(more))
  o.onlineEmpty:SetText(#online == 0 and View.NOBODY_ONLINE or "")

  -- Crafting's shared skill over the roster rank (ticket 158); none in demo (d148), none without Crafting (nil)
  local Wire = ns.Comm and ns.Comm.Wire
  local profs = View.ProfessionsCovered(rows, not demoOn() and ns.Fact and Wire and function(name, id)
    local key = Wire.Key(name)
    return key and ns.Fact("crafting", "skill", key .. ":" .. id) or nil
  end or nil)
  for i = 1, View.PROF_LIMIT do
    local f, p = o.profs[i], profs[i]
    if f and p then
      Compat.SetIcon(f.icon, p.icon, View.IsGameIcon(p.icon))
      f.nameText:SetText(p.name)
      f.count:SetText(tostring(p.count))
      f.barText:SetText(p.barText)
      f.frac = math.min(p.bar, View.PROF_TARGET) / View.PROF_TARGET
      local c = p.bar >= View.PROF_TARGET and TC.good or TC.amber
      f.fill:SetVertexColor(c[1], c[2], c[3])
      placeFill(f, ui.layout)
      f.lines = View.ProfessionTooltip(p)
      f:Show()
    elseif f then
      f.lines = false
      f:Hide()
    end
  end
  local shownProfs = math.min(#profs, View.PROF_LIMIT)
  o.profMore:ClearAllPoints()
  o.profMore:SetPoint("TOPLEFT", 4, -ROW_TOP - shownProfs * OL.rowH)
  o.profMore:SetText(View.MoreText(#profs - shownProfs))
  o.profEmpty:SetText(#profs == 0 and View.NO_PROFESSIONS or "")

  local entries = View.RecentLog(log, time(), View.LOG_LIMIT)
  for i = 1, View.LOG_LIMIT do
    local f, e = o.log[i], entries[i]
    if f and e then
      Compat.SetIcon(f.icon, e.icon, View.IsGameIcon(e.icon))
      f.text:SetText(e.text)
      f.age:SetText(e.age)
      f:Show()
    elseif f then
      f.text:SetText("")
      f.age:SetText("")
      f:Hide()
    end
  end
  o.logEmpty:SetText(#entries == 0 and View.LOG_EMPTY or "")
end

-- Re-places the Overview's blocks for the layout L (a resize). Makes no frame.
local function placeOverview(o, L)
  for i = 1, 4 do
    local t = o.cells[i]
    if t then
      t:ClearAllPoints()
      t:SetPoint("TOPLEFT", (i - 1) * L.cellW, 0)
      t:SetWidth(L.cellW)
    end
  end
  for k, d in ipairs(o.dividers) do
    d:ClearAllPoints()
    d:SetPoint("TOPLEFT", L.cellW * k - 5.5, -(OL.stripH - 50) / 2)
  end
  o.left:SetWidth(L.colW)
  local oc = View.OnlineColumns(L.colW)
  for _, f in ipairs(o.online) do
    f.nameText:ClearAllPoints()
    f.nameText:SetPoint("LEFT", oc.nameX, 0)
    f.nameText:SetWidth(oc.nameW)
    f.rank:ClearAllPoints()
    f.rank:SetPoint("LEFT", oc.rankX, 0)
    f.rank:SetWidth(oc.rankW)
    f.zone:ClearAllPoints()
    f.zone:SetPoint("LEFT", oc.zoneX, 0)
    f.zone:SetPoint("RIGHT", -4, 0)
  end
  o.onlineHeader:SetWidth(L.colW)
  o.profHeader:SetWidth(L.colW)
  o.logHeader:SetWidth(L.contentW)
  for _, f in ipairs(o.profs) do
    f.bar:SetWidth(profBarW(L))
    placeFill(f, L)
  end
  placeSegments(o)
  placeChips(o)
  Window.PlaceOverviewLog(L)
end

-- The guild log block at its place, under the Needs you block when that shows (issue #143), and shown only when its
-- last row fits. Makes no frame.
function Window.PlaceOverviewLog(L)
  local o = ui and ui.overview
  if not o or type(L) ~= "table" then return end
  if ui.needs then ns.OfficerView.PlaceNeeds(ui, L) end
  local extra = ui.needs and ui.needs.height or 0
  o.logBlock:ClearAllPoints()
  o.logBlock:SetPoint("TOPLEFT", 0, -(OL.logHeader + extra))
  o.logBlock:SetPoint("TOPRIGHT", 0, -(OL.logHeader + extra))
  o.logBlock:SetShown(View.OverviewLayout(L.contentH - extra).logShown)
end

-- What the Overview shows now (its frames). For the tests.
function Window.OverviewState() return ui and ui.overview end

-- ---------- Roster page ----------

-- Cells hang off the row's right edge, so a wider window only widens the name.
local function placeCells(row)
  local c = View.ROW_COLS
  local right = c.rank + c.level + c.last
  row.nameText:ClearAllPoints()
  row.nameText:SetPoint("LEFT", c.icon + 4, 0)
  row.nameText:SetPoint("RIGHT", row, "RIGHT", -right - 4, 0)
  row.badge.text:ClearAllPoints()
  row.badge.text:SetPoint("LEFT", row, "RIGHT", -right + 8, 0)
  row.level:ClearAllPoints()
  row.level:SetPoint("LEFT", row, "RIGHT", -(c.level + c.last) + 4, 0)
  row.last:ClearAllPoints()
  row.last:SetPoint("LEFT", row, "RIGHT", -c.last + 4, 0)
end

local rowClicked -- (guid, button), set after drawDetail

local function rowFrame(r, i)
  local row = r.pool[i]
  if row then return row end
  row = Compat.CreateFrame("Button", nil, r.content)
  if not row then return nil end
  local y = -(i - 1) * ROW_H
  row:SetHeight(ROW_H)
  row:SetPoint("TOPLEFT", 0, y)
  row:SetPoint("TOPRIGHT", 0, y)
  row:SetHighlightTexture(HIGHLIGHT, "ADD")
  local c = View.ROW_COLS
  row.icon = icon(row, 16)
  row.icon:SetPoint("LEFT", 2, 0)
  row.iconClass = false
  row.nameText = label(row, "", "highlightSmall")
  row.nameText:SetWordWrap(false)
  row.badge = makeBadge(row)
  row.level = label(row, "", "highlightSmall")
  row.level:SetWidth(c.level - 8)
  row.last = label(row, "", "highlightSmall")
  row.last:SetWidth(c.last - 8)
  row.last:SetWordWrap(false)
  row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  row:SetScript("OnClick", safely(function(self, button) rowClicked(self.guid, button) end))
  placeCells(row)
  r.pool[i] = row
  return row
end

-- A ScrollBox row, built once per frame: icon, name, then rank, level and last online hung off the right edge (cells
-- at the headers' label x), the hover and the selected art.
local function buildRow(row)
  local c = View.ROW_COLS
  local right = c.rank + c.level + c.last
  row.iconClass = false
  row.icon = icon(row, 16)
  row.icon:SetPoint("LEFT", 4, 0)
  row.nameText = label(row, "", "highlightSmall")
  row.nameText:SetWordWrap(false)
  row.nameText:SetPoint("LEFT", c.icon + 8, 0)
  row.nameText:SetPoint("RIGHT", row, "RIGHT", -right - 4, 0)
  row.rank = label(row, "", "highlightSmall")
  row.rank:SetWordWrap(false)
  row.rank:SetWidth(c.rank - 12)
  row.rank:SetPoint("LEFT", row, "RIGHT", -right + 8, 0)
  row.level = label(row, "", "highlightSmall")
  row.level:SetWidth(c.level - 12)
  row.level:SetPoint("LEFT", row, "RIGHT", -(c.level + c.last) + 8, 0)
  row.last = label(row, "", "highlightSmall")
  row.last:SetWordWrap(false)
  row.last:SetWidth(c.last - 12)
  row.last:SetPoint("LEFT", row, "RIGHT", -c.last + 8, 0)
  row.hover = row:CreateTexture(nil, "HIGHLIGHT")
  row.hover:SetAllPoints()
  if not Kit.Atlas(row.hover, "common-list-hoverbg-mid", HIGHLIGHT) then row.hover:SetBlendMode("ADD") end
  row.selected = row:CreateTexture(nil, "BACKGROUND")
  row.selected:SetAllPoints()
  if Kit.Atlas(row.selected, "common-button-list-small-selected", HIGHLIGHT) then
    Kit.SliceMargins(row.selected, 141, 0, 14, 0)
  else
    row.selected:SetBlendMode("ADD")
  end
  row.selected:Hide()
  row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  row:SetScript("OnClick", safely(function(self, button) rowClicked(self.guid, button) end))
end

-- Fills a ScrollBox row for this member; every field is set each time (frames are recycled).
local function initRow(row, r)
  row.guid = r.guid
  setClassIcon(row, r.class, "groupfinder-icon-class-")
  row.nameText:SetText(r.name)
  setNameColor(row.nameText, r.class)
  row.rank:SetText(r.rank or "?")
  local tc = View.TIER_TEXT[View.RankTier(r.rankOrder, roster.raiderOrder)]
  row.rank:SetTextColor(tc[1], tc[2], tc[3])
  row.level:SetText(tostring(r.level or "?"))
  row.last:SetText(r.last or "")
  local g = r.online and View.ONLINE_GREEN or TC.white
  row.last:SetTextColor(g[1], g[2], g[3])
  row.selected:SetShown(r.guid == roster.selected)
end

local function drawChips(r, chips)
  r.chipWidths = {}
  for i, chip in ipairs(chips) do
    local b = r.chips[i]
    if not b then
      b = flatButton(r.panel, 60, CHIP_H)
      if not b then break end
      b:SetScript("OnClick", safely(function(self)
        roster.chip = self.key
        Window.DrawRoster(true)
      end))
      r.chips[i] = b
    end
    local text = View.ChipText(chip)
    b.key = chip.key
    b:SetText(text)
    local fs = b:GetFontString()
    local w = fs and fs:GetStringWidth()
    r.chipWidths[i] = (type(w) == "number" and w > 0) and (math.ceil(w) + 16) or View.ChipWidth(text)
    b:SetWidth(r.chipWidths[i])
    markSelected(b, chip.key == roster.chip)
    b:Show()
  end
  for i = #chips + 1, #r.chips do r.chips[i]:Hide() end
end

-- Places the filter dropdown (else the wrapping chips), the search box, the headers, the list and the side panel for
-- the current window size.
local function placeRoster(r)
  local L = ui.layout
  local R = View.ROSTER
  local top, listTop
  if r.filter then
    r.filter:ClearAllPoints()
    r.filter:SetPoint("TOPLEFT", R.filter.x, -R.filter.y)
    top, listTop = -R.headerY, -R.rowY
  else
    local lines = 1
    for i, pos in ipairs(View.ChipLayout(r.chipWidths or {}, L.contentW - SEARCH_W - 70, 4)) do
      r.chips[i]:ClearAllPoints()
      r.chips[i]:SetPoint("TOPLEFT", 0 + pos.x, -pos.line * CHIP_LINE)
      if pos.line + 1 > lines then lines = pos.line + 1 end
    end
    top = -lines * CHIP_LINE - 4
    listTop = top - HEADER_H - 2
  end
  if r.modernSearch then
    -- the box's right edge on the list area's right edge
    r.search:ClearAllPoints()
    r.search:SetPoint("TOPRIGHT", -(L.contentW - L.rowW), -R.search.y)
  end
  local cols = View.RosterColumns(L.rowW)
  for i, h in pairs(r.headers) do
    if cols[i] then
      h:ClearAllPoints()
      h:SetPoint("TOPLEFT", cols[i].x, top)
      h:SetWidth(cols[i].w - 2)
      h:Show()
    else
      h:Hide()
    end
  end
  if r.list then
    r.list.box:ClearAllPoints()
    r.list.box:SetPoint("TOPLEFT", 0, listTop)
    r.list.box:SetPoint("BOTTOMRIGHT", -(L.contentW - L.rowW), 0)
  else
    if r.scroll then
      r.scroll:ClearAllPoints()
      r.scroll:SetPoint("TOPLEFT", 0, listTop)
      r.scroll:SetPoint("BOTTOMRIGHT", -(View.DETAIL_W + GAP + View.SCROLLBAR_W), 0)
    else
      r.content:ClearAllPoints()
      r.content:SetPoint("TOPLEFT", 0, listTop)
    end
    -- the fallback scroll frame keeps SCROLLBAR_W for its bar, so its rows are that much narrower than rowW
    r.content:SetWidth(L.listW - View.SCROLLBAR_W)
  end
  -- the empty / no-match line sits just under the headers, which move down when the chips wrap
  r.empty:ClearAllPoints()
  r.empty:SetPoint("TOPLEFT", 4, listTop - 8)
  r.empty:SetWidth(L.rowW - 8)
  r.detail:ClearAllPoints()
  -- full height beside the dropdown; under the chips when they wrap across the page
  r.detailTop = r.filter and 0 or top
  r.detail:SetPoint("TOPRIGHT", 0, r.detailTop)
  r.detail:SetPoint("BOTTOMRIGHT", 0, 0)
end

-- Module member sections (API 7, Api.lua's member field), in id order: { id, title, build, refresh }; once built,
-- frame, and broken (its build threw), last height and shown (for a single section's refresh).
local memberSections = {}

-- Stacks the member sections in the panel's scroll area for row sel (nil: all hidden). Each frame is re-anchored,
-- re-sized and shown, then refreshed (only = that id: only that section is refreshed, the others keep their height);
-- a frame the module hid, or a height not finite or under 1, is hidden for this draw; a taller one is cut to
-- View.MAX_SECTION_H.
local function drawSections(r, sel, buttons, only)
  local s = r.detail.sections
  if not s then return end
  local S = View.MEMBER_PANEL.sections
  local top, bottom
  if sel and ui and ui.layout then top, bottom = View.SectionArea(ui.layout.contentH + (r.detailTop or 0), buttons) end
  if not top then
    s.scroll:Hide()
    s.divider:Hide()
    for _, e in ipairs(memberSections) do if e.frame then e.frame:Hide() end end
    s.guid = nil
    return
  end
  local key = ns.Comm.Wire.Key(sel.name)
  local y, any = S.pad, false
  for _, e in ipairs(memberSections) do
    local f = e.frame
    if f and not e.broken then
      if not only or e.id == only then
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", s.content, "TOPLEFT", S.contentX, -y)
        f:SetWidth(View.SECTION_W)
        f:Show()
        local h
        if ns.Safe(e.title, e.refresh, f, key) and f:IsShown() then h = tonumber(f:GetHeight()) end
        e.shown = h ~= nil and h == h and h < math.huge and h >= 1
        e.height = e.shown and math.min(h, View.MAX_SECTION_H) or 0
      end
      if e.shown then
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", s.content, "TOPLEFT", S.contentX, -y)
        f:Show()
        y, any = y + e.height + S.gap, true
      else
        f:Hide()
      end
    elseif f then
      f:Hide()
    end
  end
  local contentH = any and (y - S.gap) or S.pad
  local areaH = bottom - top
  s.content:SetHeight(contentH)
  s.scroll:ClearAllPoints()
  s.scroll:SetPoint("TOPLEFT", r.detail, "TOPLEFT", 0, -top)
  s.scroll:SetPoint("BOTTOMLEFT", r.detail, "BOTTOMLEFT", 0, ui.layout.contentH + r.detailTop - bottom)
  if any then s.scroll:Show() s.divider:Show() else s.scroll:Hide() s.divider:Hide() end
  if s.bar then if contentH > areaH then s.bar:Show() else s.bar:Hide() end end
  -- back to the top on a new selection, not on a redraw
  local fresh = s.guid ~= sel.guid
  s.guid, s.range = sel.guid, math.max(0, contentH - areaH)
  if s.plain then
    s.offset = fresh and 0 or math.min(s.offset or 0, s.range)
    s.content:ClearAllPoints()
    s.content:SetPoint("TOPLEFT", s.scroll, "TOPLEFT", 0, s.offset)
  else
    s.scroll:UpdateScrollChildRect()
    if fresh then s.scroll:SetVerticalScroll(0) end
  end
end

-- The member sections under the notes (View.MEMBER_PANEL.sections): a second divider, a scroll area and one frame
-- per section, each built once under ns.Safe with its module title. The scroll area is Kit.ScrollArea's, its bar
-- moved to barX, inside the panel.
local function buildSections(d)
  local S = View.MEMBER_PANEL.sections
  local s = Kit.ScrollArea(d, "GuildSyncMemberScroll", S.barX - S.scrollW)
  if not s then return end
  local scroll = s.scroll
  scroll:SetWidth(s.kind == "classic" and S.classicW or S.scrollW)
  scroll:Hide()
  local content = Compat.CreateFrame("Frame", nil, scroll)
  if not content then return end
  content:SetSize(S.contentX + View.SECTION_W, 1)
  if not s.plain then scroll:SetScrollChild(content) end
  s.divider = d:CreateTexture(nil, "ARTWORK")
  s.divider:SetSize(S.divider[3], S.divider[4])
  s.divider:SetPoint("TOPLEFT", S.divider[1], -S.divider[2])
  Kit.Atlas(s.divider, "Options_HorizontalDivider", TC.divider)
  s.divider:Hide()
  for _, e in ipairs(memberSections) do
    local f = Compat.CreateFrame("Frame", nil, content)
    if f then
      f:SetWidth(View.SECTION_W)
      f:Hide()
      e.frame = f
      e.broken = not ns.Safe(e.title, e.build, f)
      f:Hide()
    end
  end
  s.scroll, s.content = scroll, content
  d.sections = s
end

local function drawDetail(r, guild)
  local d, sel = r.detail, selectedRow()
  local m = View.MemberPanel(sel, guild and guild.canSeeOfficerNotes, roster.raiderOrder)
  for _, f in ipairs(d.memberParts) do if m then f:Show() else f:Hide() end end
  d.pick:SetText((not m and #roster.all > 0) and View.PICK_MEMBER or "")
  if m then
    setClassIcon(d, sel.class, "groupfinder-icon-class-")
    d.icon:Show()
    d.nameText:SetText(m.name)
    setNameColor(d.nameText, sel.class)
    d.sub:SetText(m.sub)
    d.rank:SetText(m.rank or "?")
    local tc = m.rankColor or TC.white
    d.rank:SetTextColor(tc[1], tc[2], tc[3])
    d.publicNote:SetText(m.publicNote)
    d.officerNote:SetText(m.officerNote or m.officerHidden)
  else
    d.iconClass = false
    d.icon:Hide()
  end
  for i, row in ipairs(d.factRows) do
    local fact = m and m.facts[i]
    if fact then
      row.label:SetText(fact.label)
      row.value:SetText(fact.value or "")
      local g = fact.green and View.ONLINE_GREEN or TC.white
      row.value:SetTextColor(g[1], g[2], g[3])
      row.label:Show()
      row.value:Show()
    else
      row.label:Hide()
      row.value:Hide()
    end
  end
  d.buttonCount = drawActions(d, sel)
  drawSections(r, sel, d.buttonCount)
end

-- Whisper from the row menu: a tell to the member (nothing sent); the /w line when the client has no chat helpers.
local function whisperMember(guid, name)
  if demoInert() then return end
  local who = Compat.FullName(guid) or name
  if Compat.OpenWhisper(who) ~= "tell" then ns.Say("Whisper " .. who .. ": /w " .. who) end
end

-- The right-click menu on the row showing guid: the name, Whisper, then the panel's actions for that member. Each
-- entry acts on this guid, called straight from the pick. Nothing opens without the client's menu system.
local function memberMenu(r, guid)
  local row = selectedRow()
  if not row or row.guid ~= guid then return end
  local owner
  if r.list then
    owner = r.list.box:FindFrame(row)
  else
    for _, f in ipairs(r.pool) do if f.guid == guid and f:IsShown() then owner = f end end
  end
  if not owner then return end
  Window.MemberMenu(owner, guid)
end

-- The member menu on owner for the recorded member guid, for any page (issue #143; the Roster's row menu is this
-- one): the name, Whisper, then the panel's actions for that member, with the same gates (View.MemberActions,
-- View.ActionBlock), Remove's confirm and the fresh rank read at the pick. True when a menu opened.
function Window.MemberMenu(owner, guid)
  if type(owner) ~= "table" then return false end
  syncRows()
  local row = rowByGuid(guid)
  if not row then return false end
  return Kit.ContextMenu(owner, function(_, root)
    root:CreateTitle(row.name)
    root:CreateButton("Whisper", safely(function() whisperMember(guid, row.name) end))
    local acts = shownActions(row)
    if #acts > 0 then root:CreateDivider() end
    for _, a in ipairs(acts) do
      root:CreateButton(a.text, safely(function() runAction(a.key, guid) end))
    end
  end)
end

-- A click on a Roster row selects that member (the ScrollBox redraws its shown rows, same provider and scroll).
-- Right: then the row's menu.
rowClicked = function(guid, button)
  local r = ui and ui.roster
  if not r then return end
  roster.selected = guid
  if r.list then
    r.list:Refresh()
    drawDetail(r, syncRows())
  else
    Window.DrawRoster(false)
  end
  if button == "RightButton" then memberMenu(r, guid) end
end

-- Redraws the Roster page. resetScroll: back to the top (a new chip, search or sort), not on a rescan.
function Window.DrawRoster(resetScroll)
  local r = ui and ui.roster
  if not r then return end
  local guild = syncRows()

  local chips = View.RosterChips(roster.all)
  local chosen
  for _, chip in ipairs(chips) do if chip.key == roster.chip then chosen = chip end end
  if not chosen then roster.chip, chosen = "all", chips[1] end
  if r.filter then
    if chosen then Kit.DropdownText(r.filter, View.ChipText(chosen)) end
  else
    drawChips(r, chips)
  end
  placeRoster(r)
  for i, col in ipairs(View.COLUMNS) do
    local h = r.headers[i]
    if h then
      local dir = roster.sort == col.key and (roster.desc and "desc" or "asc") or nil
      if Kit.SortArrow(h, dir) then h:SetText(col.label) else h:SetText(View.HeaderText(col.key, roster.sort, roster.desc)) end
    end
  end

  roster.shown = View.FilterRows(roster.all, roster.chip, roster.query)
  if not selectedRow() then roster.selected = nil end
  if r.list then
    r.list:SetRows(roster.shown, not resetScroll)
  else
    local badgeW = View.ROW_COLS.rank - 16
    for i, row in ipairs(roster.shown) do
      local f = rowFrame(r, i)
      if f then
        f.guid = row.guid
        setClassIcon(f, row.class)
        f.nameText:SetText(row.name)
        setNameColor(f.nameText, row.class)
        setBadge(f.badge, row.rank, row.rankOrder, roster.raiderOrder, badgeW)
        f.level:SetText(tostring(row.level or "?"))
        f.last:SetText(row.last)
        if row.guid == roster.selected then f:LockHighlight() else f:UnlockHighlight() end
        f:Show()
      end
    end
    for i = #roster.shown + 1, #r.pool do r.pool[i]:Hide() end
    r.content:SetHeight(math.max(1, #roster.shown * ROW_H))
    if r.scroll then
      r.scroll:UpdateScrollChildRect()
      if resetScroll then r.scroll:SetVerticalScroll(0) end
    end
  end

  if #roster.all == 0 then
    r.empty:SetText(View.ROSTER_EMPTY)
  elseif #roster.shown == 0 then
    r.empty:SetText(View.NO_MATCH)
  else
    r.empty:SetText("")
  end
  drawDetail(r, guild)
end

-- What the Roster page shows now: { sort, desc, chip, query, selected, shown = rows }. For the tests.
function Window.RosterState() return roster end

local function buildRosterPage(p, u)
  local r = { panel = p, chips = {}, headers = {}, pool = {} }
  u.roster = r

  -- the rank filter: a dropdown of the chips as radios (chip buttons when the client has no dropdown)
  r.filter = Kit.Dropdown(p, View.ROSTER.filter.w, function(_, root)
    for _, e in ipairs(View.RosterFilterEntries(View.RosterChips(roster.all))) do
      if e.divider then
        root:CreateDivider()
      else
        root:CreateRadio(e.text, function(key) return roster.chip == key end, function(key)
          roster.chip = key
          Window.DrawRoster(true)
        end, e.key)
      end
    end
  end)

  -- both search boxes redraw only when the text differs from the query (a SetText to the same text keeps the scroll)
  local function searchChanged(self)
    local text = self:GetText() or ""
    if text == roster.query then return end
    roster.query = text
    Window.DrawRoster(true)
  end
  local search = Kit.SearchBox(p, View.ROSTER.search.w, View.SEARCH_HINT)
  if search then
    search:HookScript("OnTextChanged", safely(searchChanged))
    r.search, r.modernSearch = search, true
  else
    search = Compat.CreateFrame("EditBox", "GuildSyncRosterSearch", p, "InputBoxTemplate")
    r.search = search or false
    if search then
      search:SetSize(SEARCH_W, 20)
      search:SetPoint("TOPRIGHT", -4, 0)
      search:SetAutoFocus(false)
      search:SetScript("OnTextChanged", safely(searchChanged))
      search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
      search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
      local hint = label(p, "Search:", "small")
      hint:SetPoint("RIGHT", search, "LEFT", -8, 0)
    end
  end

  for i, col in ipairs(View.COLUMNS) do
    r.headers[i] = Kit.ColumnHeader(p, col.label, safely(function()
      roster.sort, roster.desc = View.NextSort(roster.sort, roster.desc, col.key)
      View.SortRows(roster.all, roster.sort, roster.desc)
      Window.DrawRoster(true)
    end))
  end

  r.list = Kit.List(p, View.ROSTER.rowH, buildRow, initRow)
  if not r.list then
    local area = Kit.ScrollArea(p, "GuildSyncRosterScroll", 6, true)
    local scroll = area and area.scroll
    r.scroll = false
    if scroll then
      local content = Compat.CreateFrame("Frame", nil, scroll)
      if content then
        content:SetSize(300, 1)
        scroll:SetScrollChild(content)
        r.scroll, r.content = scroll, content
      end
    end
    if not r.content then
      -- no scroll frame on this client: rows go straight on the page and the list is cut at the bottom
      r.content = Compat.CreateFrame("Frame", nil, p)
      if not r.content then return false end
      r.content:SetSize(300, 1)
    end
  end
  r.empty = label(p, "")

  -- member panel (View.MEMBER_PANEL): a dark card; the name on a header bar, class icon, class line, rank, three
  -- labelled facts (made once), a divider, the two notes; the officer buttons at the foot
  local M = View.MEMBER_PANEL
  local d = Kit.Inset(p)
  if not d then return false end
  d:SetWidth(View.DETAIL_W)
  local fill = d:CreateTexture(nil, "BACKGROUND", nil, 1)
  fill:SetAllPoints(d)
  fill:SetColorTexture(TC.cardFill[1], TC.cardFill[2], TC.cardFill[3], TC.cardFill[4])
  local textW = View.DETAIL_W - 2 * M.notes.x
  local function text(role, x, y, w)
    local fs = label(d, "", role)
    fs:SetPoint("TOPLEFT", x, -y)
    fs:SetWidth(w)
    fs:SetWordWrap(false)
    return fs
  end
  d.header = Kit.HeaderBar(d, "", M.header.w)
  if not d.header then return false end
  d.header:SetPoint("TOPLEFT", M.header.x, -M.header.y)
  d.nameText = d.header.label
  d.nameText:SetWidth(M.header.w - 16)
  d.nameText:SetWordWrap(false)
  d.icon = icon(d, M.icon.size)
  d.icon:SetPoint("TOPLEFT", M.icon.x, -M.icon.y)
  d.iconClass = false
  d.icon:Hide()
  d.sub = text("highlightSmall", M.sub.x, M.sub.y, View.DETAIL_W - M.sub.x - 8)
  d.rank = text("highlightSmall", M.rank.x, M.rank.y, View.DETAIL_W - M.rank.x - 8)
  d.factRows = {}
  for i = 1, 3 do
    local y = M.facts.y + (i - 1) * M.facts.step
    d.factRows[i] = { label = text("small", M.facts.labelX, y, M.facts.valueX - M.facts.labelX - 4),
      value = text("highlightSmall", M.facts.valueX, y, View.DETAIL_W - M.facts.valueX - 8) }
  end
  d.divider = d:CreateTexture(nil, "ARTWORK")
  d.divider:SetSize(M.divider.w, M.divider.h)
  d.divider:SetPoint("TOPLEFT", M.divider.x, -M.divider.y)
  Kit.Atlas(d.divider, "Options_HorizontalDivider", TC.divider)
  d.publicLabel = text("small", M.notes.x, M.notes.publicLabel, textW)
  d.publicLabel:SetText("Public note")
  d.publicNote = text("highlightSmall", M.notes.x, M.notes.publicValue, textW)
  d.officerLabel = text("small", M.notes.x, M.notes.officerLabel, textW)
  d.officerLabel:SetText("Officer note")
  d.officerNote = text("highlightSmall", M.notes.x, M.notes.officerValue, textW)
  d.pick = text("highlightSmall", M.pick.x, M.pick.y, textW)
  d.pick:SetWordWrap(true)
  d.memberParts = { d.header, d.sub, d.rank, d.divider, d.publicLabel, d.publicNote, d.officerLabel, d.officerNote }
  buildActions(d) -- officer actions (0.9), at the panel's foot
  r.detail = d
  d.sections = false -- set by buildSections when a module adds a member section and the area could be made
  if #memberSections > 0 then buildSections(d) end
  return true
end

-- Opens a member in the Roster (a click on an Overview row): every member shown, that one selected and in view.
function Window.OpenMember(guid)
  local r = ui and ui.roster
  if not r then return end
  roster.chip, roster.query, roster.selected = "all", "", guid
  if r.search then r.search:SetText("") end
  Window.ShowPage("roster") -- its Refresh redraws the list once
  if r.list then
    -- the row as it is in the current provider (ScrollToElementData finds it by identity)
    local row = selectedRow()
    if row then r.list:ScrollTo(row) end
    return
  end
  if not r.scroll then return end
  for i, row in ipairs(roster.shown) do
    if row.guid == guid then
      local target = math.max(0, (i - 3) * ROW_H)
      local range = r.scroll:GetVerticalScrollRange()
      if type(range) == "number" then target = math.min(target, range) end
      r.scroll:SetVerticalScroll(target)
    end
  end
end

-- ---------- the search box and the Search page (API 8 landing 2; mocks se-1..se-4, d1053, d1057, d1061) ----------
-- The box sits in the title band on every page; typing runs ns.Search.Run 0.3 s after the last key, Enter at once. The
-- Search page (View.PAGES' band entry, no sidebar row) draws View.SearchList over the cached groups: a HeaderBar, one
-- grey line (the count, or the short / no-results line), then a Kit.List with 22-px rows. Emptying the box returns to
-- the page before, only while Search shows. Nothing here is saved (f6284).
local SRCH = { rowH = 22, cap = 60, lineY = 32, listY = 50, iconX = 8, textX = 30, detailGap = 8,
  debounce = 0.3, nameShare = 0.6, nameW = 300 } -- nameW: the name's cap while the row has no width yet
local search = { expanded = {} } -- before, last (the text last run), query (trimmed, as typed), groups, fresh
local searchClick -- a list row's click, below

local function searchBuildRow(row)
  headRow.build(row, SRCH.rowH)
  row.cls = { icon = icon(row, 16) }
  row.cls.icon:SetPoint("TOPLEFT", SRCH.iconX, -3)
  row.text = label(row, "", "highlight")
  row.text:SetPoint("TOPLEFT", SRCH.textX, -4)
  row.text:SetWordWrap(false)
  row.detail = label(row, "", "highlightSmall")
  row.detail:SetPoint("LEFT", row.text, "RIGHT", SRCH.detailGap, 0)
  row.detail:SetPoint("RIGHT", row, "RIGHT", -SRCH.detailGap, 0) -- bounded; the client's ellipsis cuts it (f6300)
  row.detail:SetWordWrap(false)
  row.detail:SetTextColor(TC.mute[1], TC.mute[2], TC.mute[3])
  Kit.ListHover(row)
  row:SetScript("OnClick", safely(function(self) searchClick(self.data) end))
end

-- Every piece is set both ways (frames are recycled across group, row and more rows, f6280). Texts come escaped
-- from View.SearchList; nothing is escaped or formatted again here.
local function searchInitRow(row, r)
  row.data = r
  local hit, more = r.kind == "row", r.kind == "more"
  headRow.set(row, r.kind == "group" and r.text or nil)
  local t = row.cls.icon
  if hit and r.icon then
    row.cls.iconClass = nil
    t:SetTexture(r.icon)
    t:SetTexCoord(0, 1, 0, 1) -- a frame that last drew a class atlas keeps its crop across SetTexture (f6287, f6299)
  elseif hit and r.class then
    setClassIcon(row.cls, r.class)
  end
  t:SetShown(hit and (r.icon ~= nil or r.class ~= nil))
  row.text:SetFontObject(more and Kit.Text("normal") or Kit.Text("highlight"))
  row.text:SetText((hit or more) and r.text or "")
  row.text:SetShown(hit or more)
  -- the name's width: its measured width, at most nameShare of the row past the text x (f6300); every init re-measures
  row.text:SetWidth(0)
  local rw = tonumber(row:GetWidth()) or 0
  local cap = rw > SRCH.textX and math.floor((rw - SRCH.textX) * SRCH.nameShare) or SRCH.nameW
  local fs = row.text
  local sw = tonumber(fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()) or cap
  row.text:SetWidth(math.max(1, math.min(math.ceil(sw), cap)))
  row.detail:SetText(hit and r.detail or "")
  row.detail:SetShown(hit and r.detail ~= nil)
end

local function buildSearchPage(p, u)
  local s = { page = p, spec = { rowH = SRCH.rowH, cap = SRCH.cap } }
  s.header = Kit.HeaderBar(p, "Search", 1)
  if not s.header then error("Search: no header") end
  s.header:SetPoint("TOPLEFT", 0, 0)
  s.header:SetPoint("TOPRIGHT", 0, 0)
  local function greyLine()
    local l = label(p, "", "highlightSmall")
    l:SetPoint("TOPLEFT", MOD.sub.x, -SRCH.lineY)
    l:SetTextColor(TC.mute[1], TC.mute[2], TC.mute[3])
    return l
  end
  s.count = greyLine() -- the count line; the short / no-results line on the state screens
  s.line = greyLine()
  s.line:Hide()
  local holder = Compat.CreateFrame("Frame", nil, p)
  if not holder then error("Search: no list holder") end
  holder:SetPoint("TOPLEFT", 0, -SRCH.listY)
  holder:SetPoint("BOTTOMRIGHT", 0, 0)
  s.list = stackedList(holder, s.spec, 0, "Button", searchBuildRow, searchInitRow)
  u.searchPage = s
end

-- Draws the Search page from the cached groups; never runs the search (f6278). A new query starts at the top.
local function drawSearch()
  local s = ui and ui.searchPage
  if not s then return end
  local keep = not search.fresh
  search.fresh = false
  local rows = View.SearchList(search.groups, search.expanded, search.query)
  local state = rows[1] ~= nil and rows[1].kind == "line" -- the short and no-results screens: no count line (d1061)
  s.line:SetText(state and rows[1].text or "")
  s.line:SetShown(state)
  local n = 0
  for _, g in ipairs(type(search.groups) == "table" and search.groups or {}) do n = n + (tonumber(g.total) or 0) end
  s.count:SetText(state and "" or string.format(View.SEARCH_COUNT, n))
  s.count:SetShown(not state)
  s.list:SetRows(state and {} or rows, keep)
  if s.list.box then
    s.list.box:SetShown(not state)
    s.list.bar:SetShown(not state)
  end
end

-- Runs the search for the box text and shows the Search page. expanded resets on a new query only.
local function runSearch(text)
  if not (ui and ui.searchPage and ui.pages.search) then return end
  if text ~= search.last then search.expanded = {} end
  -- the echoed query is cleaned and cut like the search query (f6294)
  search.last, search.query = text, ns.PlainLine(string.gsub(string.gsub(text, "^%s+", ""), "%s+$", ""), View.SEARCH_MAX)
  search.groups = (ns.Search.Run(text)) -- through the table (a test wraps it); nil when the query is short
  search.fresh = true
  local hold = {} -- Enter with this text runs no new search for SRCH.debounce (f6293)
  search.hold = hold
  ns.After(SRCH.debounce, function() if search.hold == hold then search.hold = nil end end, "Window")
  if currentPage ~= "search" then search.before = currentPage end
  Window.ShowPage("search")
end

-- A row's go: acts only on a page that was built (f6279); settings or an unknown page does nothing.
local function goTo(target)
  local page = type(target) == "table" and target.page
  if type(page) ~= "string" or not ui then return end
  if page == "roster" then
    if not ui.pages.roster then return end
    if target.guid then return Window.OpenMember(target.guid) end
    return Window.ShowPage("roster")
  elseif page == "overview" or page == "char" or page == "modules" then
    if ui.pages[page] then Window.ShowPage(page) end
  elseif string.sub(page, 1, 2) == "m:" then
    if ui.pages[page] then Window.ShowModulePage(page)
    elseif ui.pages.modules then Window.ShowPage("modules") end
  end
end

-- A list row's click (bound element data): a more row expands its group; a hit row runs its open (already wrapped
-- under its module, Search.lua) or its go.
function searchClick(r)
  if type(r) ~= "table" then return end
  if r.kind == "more" then
    search.expanded[r.group] = true
    return drawSearch()
  end
  local row = r.kind == "row" and r.row
  if type(row) ~= "table" then return end
  if type(row.open) == "function" then return row.open() end
  if row.go then return goTo(row.go) end
end

-- The empty-text path owns the return to the page before (Escape, the clear button, deleting the text, the hide).
local function searchChanged(self)
  local text = self:GetText() or ""
  if text == "" then
    search.last = nil
    if currentPage == "search" then Window.ShowPage(search.before or View.DEFAULT_PAGE) end
    return
  end
  ns.After(SRCH.debounce, function()
    if not (frame and frame:IsShown()) then return end -- f6277: the window closed before the debounce ran out
    -- the same text is skipped only while Search shows; off it, it runs again (f6290, d1065)
    if (self:GetText() or "") ~= text or (text == search.last and currentPage == "search") then return end
    runSearch(text)
  end, "Window")
end

-- The box on u.chrome: Kit.SearchBox, else an InputBoxTemplate box; u.search = false when neither could be made.
local function buildSearchBox(u)
  local S = View.SHELL.search
  local box = Kit.SearchBox(u.chrome, S.w, View.SEARCH_HINT_BAND)
  if box then
    box:HookScript("OnTextChanged", safely(searchChanged)) -- the template's handler (clear button, hint) stays
  else
    box = Compat.CreateFrame("EditBox", "GuildSyncSearch", u.chrome, "InputBoxTemplate")
    if not box then
      u.search = false
      return
    end
    box:SetSize(S.w, S.h)
    box:SetScript("OnTextChanged", safely(searchChanged))
  end
  box:SetPoint("TOPRIGHT", S.x, S.y)
  box:SetAutoFocus(false)
  box:SetScript("OnEscapePressed", function(self)
    self:SetText("")
    self:ClearFocus()
  end)
  box:SetScript("OnEnterPressed", safely(function(self) -- runs at once, even for the same query past 0.3 s; keeps focus
    local text = self:GetText() or ""
    if text ~= "" and not (text == search.last and search.hold) then runSearch(text) end -- a held Enter (f6293)
  end))
  box:RegisterEvent("PLAYER_REGEN_DISABLED") -- combat releases the box's focus (f6292); unfocused, a no-op
  box:SetScript("OnEvent", function(self) self:ClearFocus() end)
  u.search = box
end

-- Lays the stacked fallback out again for the new height (the Kit.List stretches through its anchors).
local function placeSearch(s, L)
  -- Kit.List: re-run init on the shown rows so each name re-measures its cap at the new width (review x2)
  if s.list.box then
    if currentPage == "search" then s.list:Refresh() end
    return
  end
  s.spec.cap = math.max(1, math.floor((L.contentH - SRCH.listY - 20) / SRCH.rowH))
  if currentPage == "search" then drawSearch() end
end

-- ---------- size and place ----------

-- Lays every page out for a window of w x h. Cheap: rows stretch through their anchors, so only the headers, the
-- chips, the Overview's blocks and a few widths move. Runs while the corner is dragged; makes no frame.
local function relayout(w, h)
  if not ui or type(w) ~= "number" or type(h) ~= "number" then return end
  local L = View.WindowLayout(w, h)
  ui.layout = L
  ui.info:SetWidth(L.contentW - 40)
  if ui.char then placeChar(L) end
  if ui.modules then placeModules(ui.modules, L) end
  if ui.overview then placeOverview(ui.overview, L) end
  if ui.roster and ui.roster.detail then placeRoster(ui.roster) end
  if ui.searchPage then placeSearch(ui.searchPage, L) end
  if Window.OnRelayout then ns.Safe("Window", Window.OnRelayout, L) end
end

local function place(f, x, y)
  f:ClearAllPoints()
  if x and y then f:SetPoint("TOPLEFT", Compat.UIParent(), "BOTTOMLEFT", x, y) else f:SetPoint("CENTER") end
end

-- After a move or a resize: keep the size inside the bounds and save size and place.
local function savePlacement(f)
  local w, h, x, y = f:GetWidth(), f:GetHeight(), f:GetLeft(), f:GetTop()
  if type(w) ~= "number" or type(h) ~= "number" then return end
  local sw, sh = Compat.ScreenSize()
  local cw, ch = View.ClampSize(w, h, sw, sh)
  if cw ~= w or ch ~= h then f:SetSize(cw, ch) end
  local s = windowSettings()
  s.w, s.h = cw, ch
  if type(x) == "number" and type(y) == "number" then
    s.x, s.y = math.floor(x + 0.5), math.floor(y + 0.5)
    place(f, s.x, s.y)
  end
  relayout(cw, ch)
end

local function buildGrip(f, u)
  local sw, sh = Compat.ScreenSize()
  local maxW, maxH = View.ClampSize(1e6, 1e6, sw, sh)
  if not Compat.Resizable(f, View.WINDOW.minW, View.WINDOW.minH, maxW, maxH) then return end
  local grip = Compat.CreateFrame("Button", nil, u.chrome) -- on the title-bar holder: above the modern frame's border
  if not grip then return end
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -4, 4)
  grip:SetNormalTexture(GRIP_UP)
  grip:SetPushedTexture(GRIP_DOWN)
  grip:SetHighlightTexture(GRIP_HIGHLIGHT)
  local level = u.chrome:GetFrameLevel()
  if type(level) == "number" then grip:SetFrameLevel(level + 20) end
  grip:SetScript("OnMouseDown", function(_, button) if button == "LeftButton" then f:StartSizing("BOTTOMRIGHT", true) end end)
  grip:SetScript("OnMouseUp", function()
    f:StopMovingOrSizing()
    ns.Safe("Window", savePlacement, f)
  end)
  u.grip = grip
end

-- ---------- pages ----------

-- Module addons' pages (Api.lua), after View.PAGES in the sidebar: { key = "m:<id>", title, label, icon, build,
-- refresh }. Their frames and buttons sit in ui.pages and ui.side under that key once the window is built.
local modulePages = {}

local function showPage(key)
  currentPage = key
  if not ui then return end
  for _, list in ipairs({ View.PAGES, modulePages, { View.OFFICERS_PAGE } }) do
    for _, page in ipairs(list) do
      local p, b = ui.pages[page.key], ui.side[page.key]
      if p then if page.key == key then p:Show() else p:Hide() end end
      if b then Window.MarkChosen(b, page.key == key) end
    end
  end
  if ui.officersRow then Window.MarkChosen(ui.officersRow, key == View.OFFICERS_PAGE.key) end
end

-- true, or nil and why. Only before the window is built: a later page shows after /reload.
function Window.AddModulePage(entry)
  if frame then return nil, "page after window built" end
  if type(entry) ~= "table" or type(entry.key) ~= "string" or type(entry.build) ~= "function" then
    return nil, "bad page"
  end
  table.insert(modulePages, { key = entry.key, title = tostring(entry.title), label = tostring(entry.label or entry.title),
    icon = entry.icon, build = entry.build, refresh = type(entry.refresh) == "function" and entry.refresh or nil })
  return true
end

-- A module's member section on the Roster panel (API 7): { id, title, build = fn(frame), refresh = fn(frame, key) }.
-- true, or nil and why. Only before the window is built: a later section shows after /reload. Kept in id order.
function Window.AddMemberSection(entry)
  if frame then return nil, "section after window built" end
  if type(entry) ~= "table" or type(entry.id) ~= "string" or type(entry.build) ~= "function"
    or type(entry.refresh) ~= "function" then
    return nil, "bad section"
  end
  table.insert(memberSections, { id = entry.id, title = tostring(entry.title), build = entry.build,
    refresh = entry.refresh })
  table.sort(memberSections, function(a, b) return a.id < b.id end)
  return true
end

-- Runs that member section's refresh for the selected member, only while the Roster page of the open window shows.
function Window.RefreshMemberSection(id)
  if not (frame and frame:IsShown() and ui and ui.roster and currentPage == "roster") then return end
  local p, sel = ui.pages.roster, selectedRow()
  if not (p and p:IsShown() and sel) then return end
  drawSections(ui.roster, sel, ui.roster.detail.buttonCount or 0, id)
end

-- Runs that module page's refresh(frame), only while it is the current page of the open window.
function Window.RefreshModulePage(key)
  if not (frame and frame:IsShown() and ui and currentPage == key) then return end
  local p = ui.pages[key]
  if not (p and p:IsShown()) then return end
  for _, page in ipairs(modulePages) do
    if page.key == key and page.refresh then ns.Safe(page.title, page.refresh, p) end
  end
end

-- Opens the window when closed, then shows that module page.
function Window.ShowModulePage(key)
  if not Window.IsOpen() then Window.Toggle() end
  if ui and ui.pages[key] then Window.ShowPage(key) end
end

-- Opens the window on the Officers page at that tab (board 2.0, ask 1 from 145). True when shown; false for a
-- character that is not an officer or a key with no tab.
function Window.ShowOfficerTab(key)
  return ns.OfficerView ~= nil and ns.OfficerView.ShowTab(key) == true
end

-- Switches page (the sidebar). The page stays chosen until the game reloads.
function Window.ShowPage(key)
  if key == View.OFFICERS_PAGE.key and not Window.PlaceSide() then return end -- officers only
  showPage(key)
  if ui and ui.overview then ui.overview.stamp = nil end
  Window.Refresh()
end

function Window.CurrentPage() return currentPage end
function Window.UI() return ui end
function Window.Building() return windowBuild == "building" end

-- The rows' x inside the sidebar inset (centred).
local ROW_X = (View.SHELL.side.w - View.SIDE.rowW) / 2

-- A row in the sidebar inset for each hub page but Settings (the gear in the title bar opens it) and the band's Search
-- page (the title band's box opens it); a page frame for each.
local function buildSidebar(f, u)
  local strip = u.sideStrip
  if not strip then return false end
  local n = 0
  for _, page in ipairs(View.PAGES) do
    if not page.gear and not page.band then
      n = n + 1
      local b = Window.SideRow(strip, page.label, page.icon, function() ns.Safe("Window", Window.ShowPage, page.key) end)
      if b then
        b:SetPoint("TOPLEFT", ROW_X, View.SIDE.rows[n])
        u.side[page.key] = b
      end
    end
    if not page.gear or settingsPath == "window" then u.pages[page.key] = pageFrame(f) end -- Settings: Options paths have no page
  end
  -- the Officers page (issue #143): its row hidden until Window.PlaceSide finds an officer
  local op = View.OFFICERS_PAGE
  local b = Window.SideRow(strip, op.label, op.icon, function() ns.Safe("Window", Window.ShowPage, op.key) end)
  if b then
    b:Hide()
    u.officersRow = b -- not in u.side: that holds View.PAGES' rows and the modules'
  end
  u.pages[op.key] = pageFrame(f)
  return true
end

-- Each module page: a sidebar row below the hub's, and a page built now under the module's title. A build that
-- throws is recorded under that title and its row is hidden.
local function buildModulePages(f, u)
  local strip = u.sideStrip
  if not strip then return end
  for i, page in ipairs(modulePages) do
    local b = Window.SideRow(strip, page.label, page.icon, function() ns.Safe("Window", Window.ShowPage, page.key) end)
    local p = pageFrame(f)
    if b and p then
      b:SetPoint("TOPLEFT", ROW_X, View.SIDE.moduleY - (i - 1) * View.SIDE.step)
      p:Hide()
      if ns.Safe(page.title, page.build, p) then
        u.side[page.key], u.pages[page.key] = b, p
      else
        b:Hide()
      end
    end
  end
end

-- The sidebar rows for View.SideLayout: the Officers row shown to an officer (OfficerView.IsOfficer; anyone in demo)
-- whose page was built, every row below it one step down. True when the row shows. Makes no frame.
function Window.PlaceSide()
  if not ui then return false end
  local on = ns.OfficerView ~= nil and ui.officers ~= nil and ns.OfficerView.IsOfficer() or false
  local S = View.SideLayout(on)
  for key, y in pairs(S) do
    local b = key == View.OFFICERS_PAGE.key and ui.officersRow or ui.side[key]
    if b and key ~= "moduleY" then
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", ROW_X, y)
    end
  end
  if ui.officersRow then ui.officersRow:SetShown(on) end
  for i, page in ipairs(modulePages) do
    local b = ui.side[page.key]
    if b then
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", ROW_X, S.moduleY - (i - 1) * View.SIDE.step)
    end
  end
  return on
end

-- The title bar: GuildSync's title, counts, demo banner and the Settings gear. On the modern frame they go on one holder
-- above the frame's border (u.chrome); on the classic frame the holder is f.
local function buildTitleBar(f, u)
  local modern = frameKind == "modern"
  if modern then
    u.chrome = Compat.CreateFrame("Frame", nil, f)
    if not u.chrome then return false end
    u.chrome:SetAllPoints(f)
    local level = f.NineSlice:GetFrameLevel()
    if type(level) == "number" then u.chrome:SetFrameLevel(level + 10) end
    applyPortrait(f)
  else
    u.chrome = f
  end
  local text = modern and f.TitleContainer.TitleText
  if type(text) == "table" then
    u.title = text
    u.title:SetText("GuildSync")
  else
    u.title = label(f, "GuildSync", "normal")
    u.title:SetPoint("TOPLEFT", 12, -6)
  end
  local S = View.SHELL
  u.counts = label(u.chrome, "", "highlightSmall")
  u.counts:SetPoint("TOPRIGHT", S.counts.x, S.counts.y)
  u.counts:SetJustifyH("RIGHT")
  u.banner = label(u.chrome, ns.Demo and ns.Demo.LINES.banner or "", "small") -- D7: on the window, so every page shows it
  u.banner:SetPoint("TOPLEFT", S.banner.x, S.banner.y) -- D7: under the title bar, above the page area
  u.banner:SetTextColor(TC.warn[1], TC.warn[2], TC.warn[3])
  u.banner:Hide()
  buildSearchBox(u) -- a box that cannot be made leaves u.search = false; the title bar carries on (f6270)

  local gear = Compat.CreateFrame("Button", nil, u.chrome)
  if not gear then return false end
  gear:SetSize(S.gear.w, S.gear.h)
  gear:SetPoint("TOPRIGHT", S.gear.x, S.gear.y)
  local level = u.chrome:GetFrameLevel()
  if type(level) == "number" then gear:SetFrameLevel(level + 1) end
  local t = gear:CreateTexture(nil, "ARTWORK")
  t:SetAllPoints(gear)
  Kit.Atlas(t, "UI-Character-Info-Icon-Settings", GEAR_ICON)
  withTooltip(gear, function() return View.GearTooltip(settingsPath) end)
  gear:SetScript("OnClick", function()
    ns.Safe("Window", function()
      if settingsPath == "window" then return Window.ShowPage("settings") end
      if Compat.InCombat() then return ns.Say(View.COMBAT_LINE) end
      local opened, err = Compat.OpenOptions(optionsCategory)
      if opened then return end
      ns.Say(View.OPTIONS_FAILED_LINE)
      if type(err) == "string" then error(err, 0) end -- recorded under Window by the ns.Safe around this click
    end)
  end)
  u.side.settings = gear
  return true
end

-- The two dark insets: the sidebar (u.sideStrip) and the content panel the pages sit in.
local function buildInsets(f, u)
  local S = View.SHELL
  local side, content = Kit.Inset(f), Kit.Inset(f)
  if not side or not content then return false end
  side:SetPoint("TOPLEFT", S.side.x, S.side.top)
  side:SetPoint("BOTTOMLEFT", S.side.x, S.side.bottom)
  side:SetWidth(S.side.w)
  content:SetPoint("TOPLEFT", S.content.left, S.content.top)
  content:SetPoint("BOTTOMRIGHT", S.content.right, S.content.bottom)
  u.sideStrip = side
  return true
end

-- PortraitFrameTemplate when the client has it; BasicFrameTemplateWithInset when it has not or that CreateFrame
-- returned nil. A template frame that came back is the window, modern or not (never a second GuildSyncWindow).
local function createWindow()
  local f
  if Kit.HasTemplate("PortraitFrameTemplate") then
    f = Compat.CreateFrame("Frame", "GuildSyncWindow", nil, "PortraitFrameTemplate")
  end
  if not f then f = Compat.CreateFrame("Frame", "GuildSyncWindow", nil, "BasicFrameTemplateWithInset") end
  if not f then return nil end
  frameKind = (type(f.NineSlice) == "table" and type(f.TitleContainer) == "table") and "modern" or "classic"
  return f
end

local function build()
  local f = createWindow()
  if not f then return nil end
  f:Hide() -- shown only once fully built (Window.Toggle), so a build that gives up leaves no empty frame on screen
  local sw, sh = Compat.ScreenSize()
  local w, h, x, y = View.WindowPlacement(windowSettings(), sw, sh)
  f:SetSize(w, h)
  place(f, x, y)
  -- One unit with another addon's HIGH panel: levels are shared across a strata, and the window's children sit up to
  -- 40+ levels above it, so a panel whose level falls in between draws through the window. Toplevel and raised on show
  -- and on a click, the whole tree moves above every other frame in HIGH (children keep their offsets); a toplevel
  -- panel clicked after it goes wholly above in turn. No UIPanelWindows / ShowUIPanel (taint, epic #18).
  f:SetFrameStrata("HIGH")
  f:SetToplevel(true)
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:HookScript("OnMouseDown", function(self) self:Raise() end) -- a click on a child raises it too (toplevel)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    ns.Safe("Window", savePlacement, self)
  end)
  Compat.EscapeCloses("GuildSyncWindow")
  if type(f.CloseButton) == "table" then -- the template's button fades the window out too (A-5)
    f.CloseButton:SetScript("OnClick", function() ns.Safe("Window", Window.Close) end)
  end

  local u = { pages = {}, side = {}, frame = f }
  if not buildTitleBar(f, u) then return nil end
  if not buildInsets(f, u) then return nil end
  if not buildSidebar(f, u) then return nil end
  local P = u.pages
  if not P.overview or not P.roster or not P.char then return nil end
  if settingsPath == "window" and not P.settings then return nil end
  if not buildOverview(P.overview, u) then return nil end
  if not buildRosterPage(P.roster, u) then return nil end
  if not buildCharPage(P.char, u) then return nil end
  if settingsPath == "window" then buildSettingsPage(P.settings, u) end
  if P.modules and not ns.Safe("Window", buildModulesPage, P.modules, u) then
    -- a build that throws is recorded under Window; its row and page are hidden, the rest of the window works
    u.modules = nil
    P.modules:Hide()
    P.modules = nil
    if u.side.modules then u.side.modules:Hide() end
  end
  if P.search and not ns.Safe("Window", buildSearchPage, P.search, u) then
    -- as the Modules page: recorded under Window; the page and the box are hidden, the rest of the window works (f6270)
    u.searchPage = nil
    P.search:Hide()
    P.search = nil
    if u.search then u.search:Hide() end
  end
  buildModulePages(f, u)
  local OV = ns.OfficerView -- the officer surfaces (issue #143); a build that throws is recorded under Window
  if OV then
    if P.officers and not ns.Safe("Window", OV.BuildPage, P.officers, u) then
      u.officers = nil
      P.officers:Hide()
    end
    if not ns.Safe("Window", OV.BuildNeeds, P.overview, u) then u.needs = nil end
    if not ns.Safe("Window", OV.BuildMayDo, P.char, u) then u.maydo = nil end
  end
  buildGrip(f, u)

  f:SetScript("OnShow", function(self)
    self:Raise() -- above another addon's panel opened while the window was closed
    if ui and ui.overview then ui.overview.stamp = nil end
    ns.Safe("Window", Window.Refresh)
    ns.Fire("windowOpened") -- module addons hear it (M.On); a throwing listener is recorded under its module
  end)
  f:Hide()
  -- A parent hide (UIParent hidden) only stops the motion, so the window comes back with the UI. Alt+Z is not one in
  -- Forever: the game closes its panels and this window with them (BETA step 6, Jonas 2026-11-18). Its own hide (Esc,
  -- a FadeOut's end, a plain Hide) ends hidden at alpha 1 whatever order a stopped FadeIn fires in (S8, R3).
  -- The hide then clears the box; its empty-text path takes the Search page back to the page before (f6274)
  f:HookScript("OnHide", function()
    if Kit.Motion then
      local parent = f:GetParent()
      if parent and not parent:IsShown() then Kit.Motion.Stop(f) else Kit.Motion.Hide(f) end
    end
    u.closing = nil
    if u.search then u.search:SetText("") end
  end)
  ui = u
  relayout(w, h)
  f:SetScript("OnSizeChanged", function(_, nw, nh) ns.Safe("Window", relayout, nw, nh) end)
  if Window.OnBuilt then ns.Safe("Window", Window.OnBuilt, f, u) end -- an extra-pages hook; an error is recorded
  showPage(currentPage)
  return f
end

local function drawBanner()
  if not ui or not ui.banner then return end
  if demoOn() then ui.banner:Show() else ui.banner:Hide() end
end

function Window.Refresh()
  drawBanner()
  if not frame or not ui or not frame:IsShown() then return end
  local c = ns.Char()
  ui.info:SetText(View.InfoText(c, ns.modules, ns.DB().errors))
  drawCharBlock()
  if ui.minimap then ui.minimap:SetChecked(not minimapSettings().hidden) end
  if ui.crest then ui.crest:SetChecked(crestOn()) end
  if ui.motion then ui.motion:SetChecked(Kit.Motion.Enabled()) end
  local guild = syncRows()
  ui.title:SetText(View.TitleText(guild))
  ui.counts:SetText(View.TitleCounts(roster.all))
  if not Window.PlaceSide() and currentPage == View.OFFICERS_PAGE.key then showPage(View.DEFAULT_PAGE) end
  if currentPage == "roster" then
    Window.DrawRoster(false)
  elseif currentPage == "overview" then
    Window.DrawOverview()
  elseif currentPage == "char" then
    drawChar()
  elseif currentPage == "modules" then
    ns.Safe("Window", drawModules)
  elseif currentPage == "search" then
    ns.Safe("Window", drawSearch) -- the cached groups only; Search.Run runs from typing and Enter (f6278)
  elseif currentPage == View.OFFICERS_PAGE.key then
    ns.Safe("Window", ns.OfficerView.DrawPage, ui)
  else
    for _, page in ipairs(modulePages) do
      local p = ui.pages[page.key]
      if page.key == currentPage and page.refresh and p and p:IsShown() then ns.Safe(page.title, page.refresh, p) end
    end
  end
end

-- /gsync ui, the minimap button's left-click and the compartment entry.
function Window.Toggle()
  if not frame then
    windowBuild = "building"
    local errors = ns.SessionErrors("Window")
    frame = build()
    windowBuild = (frame and ns.SessionErrors("Window") == errors) and "built" or "failed"
  end
  if not frame then
    ns.Say("could not open a window on this client. /gsync still prints the status.")
    return
  end
  if Window.IsOpen() then
    Window.Close()
  else
    ui.closing = nil
    if Kit.Motion then Kit.Motion.FadeIn(frame) end
    if not frame:IsShown() then frame:Show() end -- Motion leaves a frame it reads as protected untouched in combat
  end
end

-- Shown and not fading out (Window.Close).
function Window.IsOpen()
  return (frame and ui and frame:IsShown() and not ui.closing) and true or false
end

-- Fades the window out; ui.closing holds until it is hidden (OnHide) or the fade is done.
function Window.Close()
  if not (frame and ui) then return end
  ui.closing = true
  local fading = Kit.Motion and Kit.Motion.FadeOut(frame, function() ui.closing = nil end)
  if not fading and frame:IsShown() then frame:Hide() end -- as Toggle: a plain Hide where Motion left it shown
end

ns.On("demo", function() drawBanner() Window.Refresh() end, "Window") -- the banner and pages follow the toggle at once
-- Crafting's skill fact changed: the Overview's profession bars redraw (ticket 158), debounced like any change; the
-- dropped stamp makes DrawOverview draw with the roster unchanged
ns.On("facts", function(id)
  if id ~= "crafting" then return end
  if ui and ui.overview then ui.overview.stamp = nil end
  Window.Changed()
end, "Window")

-- Core calls this after every event it hands to the modules and after every slash command: the window, when open,
-- redraws once a moment later instead of once per event.
function Window.Changed()
  if refreshQueued or not frame or not frame:IsShown() then return end
  refreshQueued = true
  ns.After(0.5, function()
    refreshQueued = false
    Window.Refresh()
  end, "Window")
end

-- ---------- Settings in the game's Options window (Esc > Options > AddOns > GuildSync) ----------
-- Window.OnOptions(kind, arg) --> boolean: an optional hook; nothing sets it since Crafting left the hub (f5452).
-- kind "vertical": arg = the GuildSync category; "canvas": arg = { pages = { settings = holder }, minimap = checkbox }.
-- false or a throw fails that path.
Window.OnOptions = nil

function Window.SettingsPath() return settingsPath end

-- Module settings sub-pages (API 3). entry = { title, add = function(category) }. Queued until Options are decided
-- (they run inside tryVertical); run at once on the vertical path; dropped on canvas and window. true when run or
-- queued, false when dropped.
local moduleSettings = {}
function Window.AddModuleSettings(entry)
  if type(entry) ~= "table" or type(entry.add) ~= "function" then return false end
  if not optionsRegistered then moduleSettings[#moduleSettings + 1] = entry return true end
  if settingsPath ~= "vertical" then return false end
  ns.Safe(entry.title, entry.add, optionsCategory)
  return true
end

-- A nil/false from a Compat wrapper is a silent fallback; a throw comes back as nil plus its error text and ns.Need
-- raises it, so the ns.Safe around the path records it. (A category call's second value on success is its layout.)
local need = ns.Need

local function minimapShown() return not minimapSettings().hidden end

local function addCrestSetting(cat)
  local setting = need(Compat.OptionsProxy(cat, "GUILDSYNC_WINDOW_ICON", "boolean", "Show faction crest", false,
    crestOn,
    function(v)
      if not verticalLive then return end
      Window.SetWindowIcon(v and "crest" or "bag")
    end))
  if setting then need(Compat.OptionsCheckbox(cat, setting)) end
end

local function tryVertical()
  local cat = need(Compat.OptionsCategory("GuildSync"))
  if not cat then return false end
  local setting = need(Compat.OptionsProxy(cat, "GUILDSYNC_SHOW_MINIMAP", "boolean", "Show minimap button", true,
    minimapShown,
    function(v)
      if not verticalLive then return end
      if v ~= minimapShown() then run(Window.ToggleMinimap) end
    end))
  if not setting then return false end
  if not need(Compat.OptionsCheckbox(cat, setting)) then return false end
  ns.Safe("Window", addCrestSetting, cat) -- its own Safe, result ignored: a failure never fails the vertical path
  if Kit.Motion then ns.Safe("Window", function() -- the same for Animations (inline: this chunk is at the 200-local limit)
    local motion = need(Compat.OptionsProxy(cat, "GUILDSYNC_ANIMATIONS", "boolean", "Animations", true,
      Kit.Motion.Enabled,
      function(v)
        if not verticalLive then return end
        Kit.Motion.SetEnabled(v)
      end))
    if motion then need(Compat.OptionsCheckbox(cat, motion)) end
  end) end
  if Window.OnOptions and not Window.OnOptions("vertical", cat) then return false end
  for _, entry in ipairs(moduleSettings) do ns.Safe(entry.title, entry.add, cat) end -- a throw stays the module's
  if not need(Compat.OptionsAddOn(cat)) then return false end
  verticalLive, optionsCategory, settingsPath = true, cat, "vertical"
  return true
end

-- Today's Settings controls on a frame the panel places itself (no anchors on it).
local function tryCanvas()
  local canvas = Compat.CreateFrame("Frame", "GuildSyncOptionsCanvas", nil)
  if not canvas then return false end
  canvas:Hide()
  local holder = Compat.CreateFrame("Frame", nil, canvas)
  if not holder then return false end
  holder:SetPoint("TOPLEFT", 16, -16)
  holder:SetPoint("RIGHT", -16, 0)
  local cu = { pages = { settings = holder } }
  buildSettingsPage(holder, cu)
  if not cu.minimap then return false end
  canvas.OnRefresh = function()
    cu.minimap:SetChecked(minimapShown())
    if cu.crest then cu.crest:SetChecked(crestOn()) end
    if cu.motion then cu.motion:SetChecked(Kit.Motion.Enabled()) end
  end
  if Window.OnOptions and not Window.OnOptions("canvas", cu) then return false end
  local cat = need(Compat.OptionsCanvas(canvas, "GuildSync"))
  if not cat then return false end
  if not need(Compat.OptionsAddOn(cat)) then return false end
  optionsCategory, settingsPath = cat, "canvas"
  return true
end

-- Once per session, from Window.Login: the vertical category, else the canvas one, else Settings stay in the window.
function Window.RegisterOptions()
  if optionsRegistered then return end
  optionsRegistered = true
  local _, done
  if Compat.SettingsHas("vertical") then _, done = ns.Safe("Window", tryVertical) end
  if not done and Compat.SettingsHas("canvas") then ns.Safe("Window", tryCanvas) end
  moduleSettings = {} -- queued module settings ran inside tryVertical or are dropped
end

-- Core calls this at PLAYER_LOGIN, once the saved settings are loaded.
function Window.Login()
  ns.Safe("Window", function()
    showButton()
    Compat.AddToCompartment({
      text = "GuildSync", icon = ICON, notCheckable = true,
      func = function() ns.Safe("Window", Window.Toggle) end,
    })
  end)
  ns.Safe("Window", Window.RegisterOptions) -- its own Safe: a throw above cannot skip it
  ns.After(View.NEWS_DELAY, function() newsCheck(0) end, "Window") -- What's new, once the login rush is over
end

-- A glow on the minimap button, held by modules through M.Glow (Crafting: a request this account can make). Made on
-- the first SetGlow(true) and reused; with no minimap button nothing happens.
local GLOW = "Interface\\Buttons\\CheckButtonGlow" -- the button flash of the profession and spell books
local glow

function Window.SetGlow(on)
  if not minimapButton then return end
  if not glow then
    if not on then return end
    glow = minimapButton:CreateTexture(nil, "OVERLAY")
    glow:SetSize(40, 40)
    glow:SetPoint("CENTER", minimapButton, "TOPLEFT", 15, -14)
    glow:SetTexture(GLOW)
    glow:SetBlendMode("ADD")
  end
  if on then glow:Show() else glow:Hide() end
end

-- A module's hold on the glow (M.Glow): shown while any module holds it. Answers true, also with no minimap button.
local glowHolds = {} -- title -> true
function Window.HoldGlow(title, on)
  glowHolds[tostring(title)] = on and true or nil
  Window.SetGlow(next(glowHolds) ~= nil)
  return true
end

-- /gsync selftest: read only. The hidden flag is read raw (minimapSettings and windowSettings write defaults), and
-- nothing is built here.
local function selftest()
  local fails = {}
  if windowBuild == "failed" or windowBuild == "building" then table.insert(fails, "window build failed") end
  if buttonBuild == "failed" or buttonBuild == "building" then table.insert(fails, "minimap button not built") end
  if #fails > 0 then return "fail", table.concat(fails, "; ") end
  local db = ns.SavedDB()
  local settings = db and type(db.settings) == "table" and db.settings or nil
  local hidden = settings and type(settings.minimap) == "table" and settings.minimap.hidden and true or false
  if not buttonBuild and not hidden then return "wait", "not logged in yet" end
  local kind = frameKind or (Kit.HasTemplate("PortraitFrameTemplate") and "modern" or "classic")
  return "pass", (hidden and "button hidden by setting" or "button shown") .. ", "
    .. (windowBuild == "built" and "window built" or "window not opened yet") .. ", " .. kind .. " frame"
end

ns.RegisterModule({ name = "Window", selftest = selftest })
