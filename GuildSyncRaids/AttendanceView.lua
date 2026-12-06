local _, ns = ...
if not ns.M then return end

-- The officers' Attendance card (#181): attendance per raider and per raid night over the pulls this character saved
-- (ns.PullList, AttendanceRules), and an Export box with the same as plain text to copy. Opened from the page header's
-- "Attendance" button (Page.lua). Reads only; nothing is saved or sent. In demo the made-up pulls of tonight's raid
-- are shown with two made-up earlier weeks (built here in memory, d174). Every line goes through ns.Escape; colours
-- are set with SetTextColor.

local M = ns.M
local K = M.Kit
local C, T = K.Tokens.colour, K.Tokens.text -- a text role is read in a function only
local SB = 22 -- the scrollbar's room on the right (ns.ScrollArea)
local NOTE = "Recorded by this client: everyone in the raid group just before each boss pull, guild or not, up to"
  .. " 35 days. Nothing is sent."

local V -- the card's parts, built once
local exporting = false -- this session only

local function esc(s) return ns.Escape(tostring(s or "")) end
local function color(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local function at(f, x, y)
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", x, y)
end

-- Demo (d174): tonight's made-up pulls, and the same pulls 7 and 14 days before with the first one and two raiders
-- left out, so the raiders' night counts differ.
local function demoPulls(list)
  local out = {}
  for _, p in ipairs(list) do out[#out + 1] = p end
  for week = 1, 2 do
    for _, p in ipairs(list) do
      local q = {}
      for k, v in pairs(p) do q[k] = v end
      q.at, q.people = p.at - week * 7 * 86400, {}
      for i, x in ipairs(p.people or {}) do if i > week then q.people[#q.people + 1] = x end end
      out[#out + 1] = q
    end
  end
  return out
end

local function report()
  local pulls = ns.PullList()
  -- the same test ns.PullList makes, so real pulls are never fanned out
  if ns.DemoData and ns.DemoData() then pulls = demoPulls(pulls) end
  local A = ns.AttendanceRules
  local R = A.Build(pulls, ns.Key, ns.When, function(n) local P = GuildSync.Comm.Person; return P and P(n) end)
  return A.Lines(R), A.Export(R)
end

local function exportClick()
  exporting = not exporting
  M.RefreshPage()
  if exporting and V then
    V.box:SetFocus()
    V.box:HighlightText()
  end
end

local function build(card)
  local body = card.body
  V = { lines = { n = 0 } }
  V.title = ns.Label(body, T.normal)
  V.title:SetText("Attendance")
  at(V.title, 12, -12)
  V.note = ns.Label(body, T.highlightSmall)
  V.note:SetText(NOTE)
  color(V.note, ns.GREY)
  at(V.note, 12, -30)
  V.export = K.Button(body, "Export", 110)
  V.export:SetPoint("TOPRIGHT", -12, -10)
  V.export:SetScript("OnClick", function() M.Safe(exportClick) end)
  V.scroll, V.child = ns.ScrollArea(body)
  V.inset, V.box = ns.InsetTextBox(body, 0)
  V.box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
  V.box:SetScript("OnTextChanged", function(self, user) if user then self:SetText(V.text or "") end end) -- read only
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
  return y + (tonumber(fs:GetStringHeight()) or 14) + 3
end

local function draw(card, view, rows, t, L)
  local W, H = L.viewW, L.cardH
  local lines, text = report()
  V.text = text
  V.note:SetWidth(W - 24 - 120)
  V.export:SetText(exporting and "Hide export" or "Export")
  local top = 52
  for _, f in ipairs({ V.scroll, V.inset }) do
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", card.body, "TOPLEFT", 12, -top)
    f:SetPoint("BOTTOMRIGHT", card.body, "BOTTOMRIGHT", -12 - (f == V.scroll and SB or 0), 12)
  end
  V.inset:SetShown(exporting)
  V.scroll:SetShown(not exporting)
  if exporting then
    -- only a new text replaces the box's (a redraw would drop the selection)
    if V.box:GetText() ~= text then V.box:SetText(text) end
    return
  end
  local pool = V.lines
  for i = 1, #pool do pool[i]:Hide() end
  pool.n = 0
  local PW = W - 24 - SB
  local y = 4
  y = line(lines.head, T.highlightSmall, ns.WHITE, 0, y, PW)
  if #lines.raiders > 0 then
    y = line("Raiders (" .. #lines.raiders .. ")", T.small, C.gold, 0, y + 6, PW)
    for _, s in ipairs(lines.raiders) do y = line(s, T.highlightSmall, ns.WHITE, 8, y, PW - 8) end
  end
  if #lines.nights > 0 then
    y = line("Nights (" .. #lines.nights .. ")", T.small, C.gold, 0, y + 6, PW)
    for _, s in ipairs(lines.nights) do y = line(s, T.highlightSmall, ns.WHITE, 8, y, PW - 8) + 2 end
  end
  if lines.foot then y = line(lines.foot, T.highlightSmall, ns.GREY, 0, y + 4, PW) end
  V.child:SetWidth(PW)
  V.child:SetHeight(math.max(10, y))
end

ns.Cards.attendance = { build = build, draw = draw, officers = true }
