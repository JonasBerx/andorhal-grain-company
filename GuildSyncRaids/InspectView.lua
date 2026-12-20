local _, ns = ...
if not ns.M then return end

-- The Inspect card (#187): one block per raid member for the leader, an assistant or an officer (ns.MayEdit, the
-- card's may; Page.lua's "Inspect" header button). A block holds the name (and in demo the class), the talent
-- points and the flags (enchantable slots worn without an enchant, empty slots), then the worn items as two rows of
-- item icons (#251): 10 slots, then 7, in the character window's order; hovering one shows the game's tooltip for
-- the item with its enchant, and an enchantable slot worn without one carries an orange mark. The player's
-- own block is the own read; another raider's is the report heard after an ask (Inspect.lua); a raider with no
-- report shows "no answer (no addon?)". Ask the raid (leader or assistant only) sends one ask. In demo made-up
-- raiders are shown and nothing is read or sent. Every line goes through ns.Escape; colours via SetTextColor.

local M = ns.M
local K = M.Kit
local C, T = K.Tokens.colour, K.Tokens.text -- a text role is read in a function only
local IR = ns.InspectRules
local SB = 22 -- the scrollbar's room on the right (ns.ScrollArea)
local NOTE = "Each raider with the addon sends their own gear and talents when asked. Out of combat only."
local NO_ANSWER = "no answer (no addon?)"

local V -- the card's parts, built once
local function esc(s) return ns.Escape(tostring(s or "")) end
local function color(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local function at(f, x, y)
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", x, y)
end
local function demo() return type(ns.DemoData) == "function" and ns.DemoData() ~= nil end

local function slotList(slots)
  local out = {}
  for i, s in ipairs(slots) do out[i] = IR.SlotName(s) end
  return table.concat(out, ", ")
end

-- The worn slots as two rows of icons, in the character window's order: row 1 head to feet (10), row 2 the rings,
-- the trinkets, a gap, then the weapons (7). false is the gap.
local ROWS = { { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8 }, { 11, 12, 13, 14, false, 16, 17, 18 } }
local ICON_SCALE = 0.75 -- 37 px x 0.75 = 28 px
local STEP = 30 -- one icon and its gap, on screen

-- ---------- demo (made-up raiders from the demo guild; never read, never sent) ----------

local DEMO_TALENTS = { { 31, 20, 0 }, { 0, 21, 30 }, { 11, 0, 40 }, { 0, 31, 20 }, { 14, 37, 0 }, { 21, 30, 0 } }

-- One real item per slot (Molten Core and tier 1 items), so the icons in demo are sensible.
local DEMO_ITEMS = { [1] = 16866, [2] = 18404, [3] = 16868, [5] = 16865, [6] = 16864, [7] = 16867, [8] = 16862,
  [9] = 16861, [10] = 16863, [11] = 17063, [12] = 17110, [13] = 17082, [14] = 11815, [15] = 17102, [16] = 17076,
  [17] = 17106, [18] = 17069 }

local function demoGear(i)
  local g = {}
  for _, s in ipairs(IR.SLOTS) do g[s] = { id = DEMO_ITEMS[s], ench = IR.ENCHANTABLE[s] and (2500 + s) or nil } end
  if i == 2 then g[5].ench, g[8].ench = nil, nil end -- chest and feet not enchanted
  if i == 3 then g[2] = false end -- no neck
  if i == 4 then g[15].ench, g[12] = nil, false end
  return g
end

-- { { name, class, data = { gear, talents } | nil } }: six made-up raiders, the fifth without an answer.
local function demoRows()
  local d = ns.DemoData()
  local names = {}
  for _, r in pairs(type(d.rows) == "table" and d.rows or {}) do
    if type(r) == "table" and type(r.name) == "string" then names[#names + 1] = r end
  end
  table.sort(names, function(x, y) return x.name < y.name end)
  local out = {}
  for i = 1, math.min(6, #names) do
    local cls = tostring(names[i].class or "")
    out[i] = { name = names[i].name, class = cls:sub(1, 1):upper() .. cls:sub(2):lower(),
      data = i ~= 5 and { gear = demoGear(i), talents = DEMO_TALENTS[i] } or nil }
  end
  return out
end

-- ---------- live rows ----------

-- The raid's rows with their data, or nil and the line to show.
local function liveRows()
  if ns.GroupKind() ~= "raid" then return nil, ns.Text.NO_RAID end
  local roster = ns.RaidRoster()
  if type(roster) ~= "table" or roster.kind ~= "raid" then return nil, "The raid cannot be read in a fight." end
  local own = ns.ReadInspect()
  if own then V.own = own end
  local reports = ns.InspectState().reports
  local me = ns.MyKey()
  local out = {}
  for i, row in ipairs(roster) do
    out[i] = { name = row.name, data = (row.key == me) and V.own or reports[row.key] }
  end
  return out
end

-- ---------- the card ----------

local function askClick()
  if demo() then
    V.why = ns.Text.DEMO
  else
    V.why = ns.InspectAsk() or "Asked the raid; answers arrive in a few seconds."
  end
  M.RefreshPage()
end

local function build(card)
  local body = card.body
  V = { lines = { n = 0 }, icons = { n = 0 } }
  V.title = ns.Label(body, T.normal)
  V.title:SetText("Inspect")
  at(V.title, 12, -12)
  V.note = ns.Label(body, T.highlightSmall)
  V.note:SetText(NOTE)
  color(V.note, ns.GREY)
  at(V.note, 12, -30)
  V.ask = K.Button(body, "Ask the raid", 120)
  V.ask:SetPoint("TOPRIGHT", -12, -10)
  V.ask:SetScript("OnClick", function() M.Safe(askClick) end)
  V.scroll, V.child = ns.ScrollArea(body)
end

-- The next FontString of the pool in the scroll child at (x, -y), width w; answers y below it.
local function line(text, font, c, x, y, w)
  local pool = V.lines
  pool.n = pool.n + 1
  local fs = pool[pool.n]
  if not fs then
    fs = ns.Label(V.child, font)
    fs:SetWordWrap(true)
    pool[pool.n] = fs
  end
  fs:SetFontObject(font)
  at(fs, x, -y)
  fs:SetWidth(w)
  fs:SetText(esc(text))
  color(fs, c)
  fs:Show()
  return y + (tonumber(fs:GetStringHeight()) or 14) + 2
end

-- The tooltip of an icon: the game's item tooltip for the item with its enchant and random suffix (SetHyperlink),
-- else the item by id, else its name; an empty or unread slot names itself.
local tips = setmetatable({}, { __mode = "k" }) -- icon -> { id, ench, suffix, text }: what its hover shows
local function tipShow(b)
  local tip = M.Compat.Tooltip()
  local t = tips[b]
  if not (tip and t) then return end
  tip:SetOwner(b, "ANCHOR_RIGHT")
  if t.id and type(tip.SetHyperlink) == "function" then
    local link = "item:" .. t.id
    if t.suffix then
      link = link .. ":" .. (t.ench or "") .. ":::::" .. t.suffix
    elseif t.ench then
      link = link .. ":" .. t.ench
    end
    tip:SetHyperlink(link)
  elseif t.id and type(tip.SetItemByID) == "function" then
    tip:SetItemByID(t.id)
  else
    local info = t.id and ns.Items.Info(t.id)
    tip:SetText((info and info.name) or t.text)
  end
  tip:Show()
end

local function tipHide()
  local tip = M.Compat.Tooltip()
  if tip then tip:Hide() end
end

-- The next pooled icon of the scroll child, made once with its hover, its enchant mark and its "?".
local function icon()
  local pool = V.icons
  pool.n = pool.n + 1
  local b = pool[pool.n]
  if not b then
    b = K.ItemButton(V.child)
    if not b then return nil end
    b:SetScale(ICON_SCALE)
    b:SetScript("OnEnter", function(self) M.Safe(tipShow, self) end)
    b:SetScript("OnLeave", function() M.Safe(tipHide) end)
    b.mark = b:CreateTexture(nil, "OVERLAY")
    b.mark:SetSize(10, 10)
    b.mark:SetPoint("TOPRIGHT", b, "TOPRIGHT", -1, -1)
    b.mark:SetColorTexture(ns.ORANGE[1], ns.ORANGE[2], ns.ORANGE[3])
    b.unread = ns.Label(b, T.highlightSmall)
    b.unread:SetPoint("CENTER", b, "CENTER", 0, 0)
    b.unread:SetText("?")
    pool[pool.n] = b
  end
  return b
end

-- One slot's icon at (x, -y) on screen units: the item (worn), nothing (empty) or "?" (not read).
local function slotIcon(slot, v, x, y)
  local b = icon()
  if not b then return end
  b:ClearAllPoints()
  b:SetPoint("TOPLEFT", x / ICON_SCALE, -y / ICON_SCALE)
  local name = IR.SlotName(slot)
  local info
  if type(v) == "table" then
    tips[b] = { id = v.id, ench = v.ench, suffix = v.suffix, text = name }
    info = ns.Items.Info(v.id)
  else
    tips[b] = { text = name .. (v == false and ": empty" or ": not read") }
  end
  K.SetItem(b, info and info.icon or nil, info and info.quality or nil, nil)
  b.mark:SetShown(type(v) == "table" and IR.ENCHANTABLE[slot] == true and v.ench == nil)
  b.unread:SetShown(v == nil)
  b:Show()
end

-- Both rows of one raider at x from y; answers y below them.
local function gearIcons(gear, x, y)
  for _, row in ipairs(ROWS) do
    for i, slot in ipairs(row) do
      if slot then slotIcon(slot, gear[slot], x + (i - 1) * STEP, y) end
    end
    y = y + STEP
  end
  return y + 2
end

local function block(r, y, PW)
  local head = r.name .. (r.class and ("  " .. r.class) or "")
  local d = r.data
  if not d then return line(head .. "  " .. NO_ANSWER, T.highlightSmall, ns.GREY, 0, y, PW) + 4 end
  y = line(head .. "  " .. (IR.TalentLine(d.talents) or "talents ?"), T.highlightSmall, ns.WHITE, 0, y, PW)
  local f = IR.Flags(d.gear)
  if #f.missing > 0 then y = line("No enchant: " .. slotList(f.missing), T.highlightSmall, ns.ORANGE, 8, y, PW - 8) end
  if #f.empty > 0 then y = line("Empty: " .. slotList(f.empty), T.highlightSmall, ns.ORANGE, 8, y, PW - 8) end
  y = gearIcons(d.gear, 8, y + 2)
  return y + 4
end

local function draw(card, view, rows, t, L)
  local W = L.viewW
  local isDemo = demo()
  V.note:SetWidth(W - 24 - 130)
  V.ask:SetShown(isDemo or ns.Leads("player"))
  V.scroll:ClearAllPoints()
  V.scroll:SetPoint("TOPLEFT", card.body, "TOPLEFT", 12, -52)
  V.scroll:SetPoint("BOTTOMRIGHT", card.body, "BOTTOMRIGHT", -12 - SB, 12)
  local pool = V.lines
  for i = 1, #pool do pool[i]:Hide() end
  pool.n = 0
  local icons = V.icons
  for i = 1, #icons do icons[i]:Hide() end
  icons.n = 0
  local PW = W - 24 - SB
  local list, why
  if isDemo then list = demoRows() else list, why = liveRows() end
  local y = 4
  if V.why then y = line(V.why, T.highlightSmall, ns.WHITE, 0, y, PW) + 2 end
  if not list then
    y = line(why, T.highlightSmall, ns.WHITE, 0, y, PW)
  else
    local answered = 0
    for _, r in ipairs(list) do if r.data then answered = answered + 1 end end
    y = line(answered .. " of " .. #list .. " with gear and talents", T.small, C.gold, 0, y, PW) + 2
    for _, r in ipairs(list) do y = block(r, y, PW) end
  end
  V.child:SetWidth(PW)
  V.child:SetHeight(math.max(10, y))
end

ns.Cards.inspect = { build = build, draw = draw, may = function() return ns.MayEdit() end }

-- Item names arrive later: redraw while the card shows.
ns.Items.OnLoad(function()
  if ns.PageState and ns.PageState.card == "inspect" then M.RefreshPage() end
end)
