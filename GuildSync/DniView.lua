-- DniView: the "Do not invite" tab of the Officers page (issue #145), registered through ns.Officer.AddTab.
-- The note that the list stays on this computer, Name and Reason boxes with Add, a line for a refusal, and one row
-- per entry (name, reason, "In the guild" on a hit, Remove). Kit pieces only. ns.DniView.ui holds the pieces.
--   ns.DniView.Open()   opens the window at this tab (ns.Window.ShowOfficerTab, the Officers page, when it exists)
--   ns.Dni.Prefill(name) opens the tab with the name typed (ticket F's "Add to do not invite")

local _, ns = ...
local Kit = ns.Kit
local Dni = ns.Dni
local DniView = {}
ns.DniView = DniView

local KEY = "dni"
local T = {
  label = "Do not invite",
  note = "This list is local: it stays on this computer and is never sent to anyone.", -- Annals' wording
  name = "Name", reason = "Reason", add = "Add", remove = "Remove", hit = "In the guild",
  empty = "Nobody is on the list.",
}
local L = { pad = 8, boxY = 30, nameW = 160, reasonW = 260, labelW = 50, statusY = 56, listY = 78, rowH = 24,
  nameColW = 150, markW = 90, removeW = 80, nameMax = 60 }

local pending -- a name Prefill typed before the tab was built

local function label(parent, text, role)
  local fs = parent:CreateFontString(nil, "OVERLAY", Kit.Text(role))
  fs:SetJustifyH("LEFT")
  fs:SetText(text or "")
  return fs
end

local function colour(fs, key)
  local c = Kit.Tokens.colour[key]
  fs:SetTextColor(c[1], c[2], c[3])
end

-- An edit box's text; "" when it has none.
local function boxText(box)
  local t = box and box:GetText()
  return type(t) == "string" and t or ""
end

local function shown(s, cap) return ns.Escape(ns.PlainLine(s or "", cap)) end

local function refreshNow()
  local ui = DniView.ui
  if ui and ui.frame then DniView.Refresh(ui.frame) end
end

local function say(text)
  local ui = DniView.ui
  if ui and ui.status then ui.status:SetText(shown(text, 120)) end
end

local function add()
  local ui = DniView.ui
  local id, text = Dni.Add(boxText(ui.name), nil, boxText(ui.reason))
  if not id then say(text) return end
  ui.name:SetText("")
  ui.reason:SetText("")
  say("")
  refreshNow()
end

local function removeRow(f)
  if not f.id then return end
  local ok, text = Dni.Remove(f.id)
  say(ok and "" or text)
  refreshNow()
end

-- One row frame: the name, "In the guild" on a hit, the reason, Remove.
local function buildRow(f)
  f.name = label(f, "", "normal")
  f.name:SetPoint("LEFT", f, "LEFT", 0, 0)
  f.name:SetWidth(L.nameColW)
  f.mark = label(f, T.hit, "small")
  f.mark:SetPoint("LEFT", f, "LEFT", L.nameColW + L.pad, 0)
  f.mark:SetWidth(L.markW)
  colour(f.mark, "warn")
  f.remove = Kit.Button(f, T.remove, L.removeW, function() removeRow(f) end)
  if f.remove then f.remove:SetPoint("RIGHT", f, "RIGHT", 0, 0) end
  f.why = label(f, "", "highlightSmall")
  f.why:SetPoint("LEFT", f, "LEFT", L.nameColW + L.markW + 2 * L.pad, 0)
  f.why:SetPoint("RIGHT", f, "RIGHT", -(L.removeW + L.pad), 0)
  colour(f.why, "mute")
end

-- e is a Dni.Entries() row with its place i. ui.rows[i] is the frame showing it.
local function initRow(f, e)
  f.id = e.id
  f.name:SetText(shown(e.n, L.nameMax))
  f.why:SetText(shown(e.why, Dni.REASON_MAX))
  if e.hit then f.mark:Show() else f.mark:Hide() end
  if DniView.ui then DniView.ui.rows[e.i] = f end
end

-- Kit.List on parent, else row frames stacked from its top (a client without the list templates), as Window's
-- stackedList.
local function rowList(parent)
  local list = Kit.List(parent, L.rowH, buildRow, initRow)
  if list then return list end
  local pool = {}
  list = {}
  function list.SetRows(_, rows)
    for i, e in ipairs(rows) do
      local f = pool[i]
      if not f then
        f = ns.Compat.CreateFrame("Frame", nil, parent)
        if not f then return end
        f:SetHeight(L.rowH)
        f:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(i - 1) * L.rowH)
        f:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -(i - 1) * L.rowH)
        buildRow(f)
        pool[i] = f
      end
      initRow(f, e)
      f:Show()
    end
    for i = #rows + 1, #pool do pool[i]:Hide() pool[i].id = nil end
  end
  return list
end

function DniView.Build(frame)
  local ui = { frame = frame, rows = {} }
  DniView.ui = ui
  ui.note = label(frame, T.note, "highlightSmall")
  ui.note:SetPoint("TOPLEFT", frame, "TOPLEFT", L.pad, -L.pad)
  colour(ui.note, "mute")
  ui.status = label(frame, "", "small")
  ui.status:SetPoint("TOPLEFT", frame, "TOPLEFT", L.pad, -L.statusY)
  colour(ui.status, "red")
  local name, reason = Kit.InputBox(frame, L.nameW, L.nameW), Kit.InputBox(frame, L.reasonW, L.reasonW)
  local addButton = Kit.Button(frame, T.add, nil, add)
  local holder = ns.Compat.CreateFrame("Frame", nil, frame)
  if not (name and reason and addButton and holder) then return end
  ui.name, ui.reason, ui.add = name, reason, addButton
  local nameLabel = label(frame, T.name, "normal")
  nameLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", L.pad, -L.boxY - 3)
  name:SetPoint("TOPLEFT", frame, "TOPLEFT", L.pad + L.labelW, -L.boxY)
  local reasonLabel = label(frame, T.reason, "normal")
  reasonLabel:SetPoint("LEFT", name, "RIGHT", L.pad * 2, 0)
  reason:SetPoint("LEFT", reasonLabel, "RIGHT", L.pad, 0)
  reason:SetMaxLetters(Dni.REASON_MAX)
  addButton:SetPoint("LEFT", reason, "RIGHT", L.pad, 0)
  holder:SetPoint("TOPLEFT", frame, "TOPLEFT", L.pad, -L.listY)
  holder:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -L.pad, L.pad)
  ui.list = rowList(holder)
  ui.empty = label(holder, T.empty, "highlightSmall")
  ui.empty:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
  if pending then name:SetText(pending) pending = nil end
end

function DniView.Refresh(frame)
  local ui = DniView.ui
  if not (ui and ui.frame == frame and ui.list) then return end
  local entries = Dni.Entries()
  for i, e in ipairs(entries) do e.i = i end
  ui.rows = {}
  ui.list:SetRows(entries)
  if #entries == 0 then ui.empty:Show() else ui.empty:Hide() end
end

function DniView.Open()
  local W = ns.Window
  if W and type(W.ShowOfficerTab) == "function" then W.ShowOfficerTab(KEY) end
end

function Dni.Prefill(name)
  name = type(name) == "string" and name or ""
  DniView.Open()
  local ui = DniView.ui
  if ui and ui.name then
    ui.name:SetText(name)
    ui.reason:SetFocus()
  else
    pending = name
  end
end

ns.Officer.AddTab({ key = KEY, label = T.label,
  build = function(frame) DniView.Build(frame) end,
  refresh = function(frame) DniView.Refresh(frame) end })
