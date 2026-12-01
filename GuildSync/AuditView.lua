-- AuditView: the "Audit log" tab of the Officers page (issue #146), registered through ns.Officer.AddTab, so only
-- B's gate decides who sees it. A kind filter and an officer filter (Kit.Dropdown), then one row per Audit.Lines row,
-- newest first (when, title, who, text), or one line when nothing matches. Kit pieces only. ns.AuditView.ui holds the
-- pieces: kind, officer (the dropdowns), rows[i] = { when, title, by, text }, empty; ui.filter = { kind, officer }.

local _, ns = ...
local Kit = ns.Kit
local Audit = ns.Audit
local AuditView = {}
ns.AuditView = AuditView

local KEY = "audit"
local T = {
  label = "Audit log",
  kinds = { { key = "all", text = "All" }, { key = "guild", text = "Guild log" }, { key = "suite", text = "Suite records" } },
  anyone = "All officers",
  empty = "Nothing matches these filters.",
  about = "about %s ago", ago = "%s ago",
}
local L = { pad = 8, ddW = 150, listY = 40, rowH = 20, whenW = 110, titleW = 110, byW = 110 }

local function label(parent, text, role)
  local fs = parent:CreateFontString(nil, "OVERLAY", Kit.Text(role))
  fs:SetJustifyH("LEFT")
  fs:SetWordWrap(false)
  fs:SetText(text or "")
  return fs
end

local function colour(fs, key)
  local c = Kit.Tokens.colour[key]
  fs:SetTextColor(c[1], c[2], c[3])
end

local function refreshNow()
  local ui = AuditView.ui
  if ui and ui.frame then AuditView.Refresh(ui.frame) end
end

local function choose(field, value)
  AuditView.ui.filter[field] = value
  refreshNow()
end

local function buildRow(f)
  f.when = label(f, "", "small")
  f.when:SetPoint("LEFT", f, "LEFT", 0, 0)
  f.when:SetWidth(L.whenW)
  colour(f.when, "mute")
  f.title = label(f, "", "small")
  f.title:SetPoint("LEFT", f, "LEFT", L.whenW + L.pad, 0)
  f.title:SetWidth(L.titleW)
  f.by = label(f, "", "normal")
  f.by:SetPoint("LEFT", f, "LEFT", L.whenW + L.titleW + 2 * L.pad, 0)
  f.by:SetWidth(L.byW)
  f.text = label(f, "", "highlightSmall")
  f.text:SetPoint("LEFT", f, "LEFT", L.whenW + L.titleW + L.byW + 3 * L.pad, 0)
  f.text:SetPoint("RIGHT", f, "RIGHT", 0, 0)
end

local function initRow(f, r)
  local age = ns.View.AgeText(math.max(0, r.now - r.at))
  f.when:SetText((r.about and T.about or T.ago):format(age))
  f.title:SetText(r.title)
  f.by:SetText(r.name or "")
  f.text:SetText(r.text)
  if AuditView.ui then AuditView.ui.rows[r.i] = f end
end

-- Kit.List on parent, else row frames stacked from its top (a client without the list templates), as DniView's.
local function rowList(parent)
  local list = Kit.List(parent, L.rowH, buildRow, initRow)
  if list then return list end
  local pool = {}
  list = {}
  function list.SetRows(_, rows)
    for i, r in ipairs(rows) do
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
      initRow(f, r)
      f:Show()
    end
    for i = #rows + 1, #pool do pool[i]:Hide() end
  end
  return list
end

function AuditView.Build(frame)
  local ui = { frame = frame, rows = {}, filter = { kind = "all" } }
  AuditView.ui = ui
  ui.kind = Kit.Dropdown(frame, L.ddW, function(_, root)
    for _, k in ipairs(T.kinds) do
      root:CreateRadio(k.text, function() return ui.filter.kind == k.key end, function() choose("kind", k.key) end, k.key)
    end
  end, "Audit log")
  ui.officer = Kit.Dropdown(frame, L.ddW, function(_, root)
    root:CreateRadio(T.anyone, function() return ui.filter.officer == nil end, function() choose("officer", nil) end)
    for _, o in ipairs(Audit.Officers()) do
      root:CreateRadio(o.name, function() return ui.filter.officer == o.key end,
        function() choose("officer", o.key) end, o.key)
    end
  end, "Audit log")
  local holder = ns.Compat.CreateFrame("Frame", nil, frame)
  if not (ui.kind and ui.officer and holder) then return end
  ui.kind:SetPoint("TOPLEFT", frame, "TOPLEFT", L.pad, -L.pad)
  ui.officer:SetPoint("LEFT", ui.kind, "RIGHT", L.pad, 0)
  holder:SetPoint("TOPLEFT", frame, "TOPLEFT", L.pad, -L.listY)
  holder:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -L.pad, L.pad)
  ui.list = rowList(holder)
  ui.empty = label(holder, T.empty, "highlightSmall")
  ui.empty:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
end

function AuditView.Refresh(frame)
  local ui = AuditView.ui
  if not (ui and ui.frame == frame and ui.list) then return end
  local now = ns.Compat.ServerTime()
  local names = {}
  for _, o in ipairs(Audit.Officers(now)) do names[o.key] = o.name end
  local rows = Audit.Lines(ui.filter.kind, ui.filter.officer, now)
  for i, r in ipairs(rows) do r.i, r.now, r.name = i, now, r.by and names[r.by] end
  ui.rows = {}
  ui.list:SetRows(rows)
  if #rows == 0 then ui.empty:Show() else ui.empty:Hide() end
end

ns.Officer.AddTab({ key = KEY, label = T.label,
  build = function(frame) AuditView.Build(frame) end,
  refresh = function(frame) AuditView.Refresh(frame) end })
