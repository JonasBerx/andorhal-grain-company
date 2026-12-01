-- OfficerView: the hub window's officer surfaces (issue #143, epic #140 B), on Officer.lua's plumbing (API 12).
--   The Officers page      Kit.Tabs from Officer.Tabs(), one holder per tab; one line with no tab
--   Needs you              a block on the Overview, officers only: one row per module needs() with a count ("unknown"
--                          when the module cannot tell), its line and an Open button that runs the module's open
--   The login line         once per session, after the first whole roster read, officers only, when a count is above 0
--   What this character may do   a block on This character, for everyone: View.MayDoRows
-- Window.lua builds the page frames and calls these functions (its main chunk is at LuaJIT's local cap). The words and
-- numbers are View's. In demo every block shows (Demo.PERMS is a leader's, q213) with DemoGuild's rows; nothing acts.

local _, ns = ...
local Compat, View, Kit = ns.Compat, ns.View, ns.Kit

local OfficerView = {}
ns.OfficerView = OfficerView

local function demoOn() return ns.Demo ~= nil and ns.Demo.On() end

local function label(parent, text, role)
  local fs = parent:CreateFontString(nil, "OVERLAY", Kit.Text(role))
  fs:SetJustifyH("LEFT")
  fs:SetWordWrap(false)
  fs:SetText(text or "")
  return fs
end

-- true when this character sees the officer surfaces: an officer (Officer.Check), or anyone in demo.
function OfficerView.IsOfficer()
  if demoOn() then return true end
  return ns.Officer.Check() == true
end

-- The hub's own row (board 2.0, ask 1 from 145): ns.Dni.Needs() -> count | nil, line, open, read as a module's needs
-- hook (Officer.Needs' rules), titled ns.Dni.TITLE.
OfficerView.HUB_TITLE = "Do not invite"

local function hubRow()
  local Dni = ns.Dni
  if type(Dni) ~= "table" or type(Dni.Needs) ~= "function" then return nil end
  local title = type(Dni.TITLE) == "string" and Dni.TITLE or OfficerView.HUB_TITLE
  local ok, count, line, open = pcall(Dni.Needs)
  if not ok then ns.RecordError(title, count) count, line, open = nil, nil, nil end
  local whole = type(count) == "number" and count >= 0 and count < math.huge and count == math.floor(count)
  return { id = "dni", title = title, count = whole and count or nil,
    line = type(line) == "string" and ns.Escape(ns.PlainLine(line, ns.Officer.LINE_MAX)) or nil,
    open = type(open) == "function" and open or nil }
end

-- The real rows: the hub's own first, then the modules' (Officer.Needs).
local function realNeeds()
  local rows = ns.Officer.Needs()
  local hub = hubRow()
  if hub then table.insert(rows, 1, hub) end
  return rows
end

local function needsRows()
  if demoOn() then return ns.DemoGuild and ns.DemoGuild.NEEDS or {} end
  return realNeeds()
end

local function rolesRows()
  if demoOn() then return ns.DemoGuild and ns.DemoGuild.ROLES or {} end
  return ns.Officer.Roles()
end

-- ---------- the Officers page ----------

local HOLDER_Y = 32 -- below the tab strip, as the Modules page's holders

local function showTab(o)
  for key, holder in pairs(o.holders) do holder:SetShown(key == o.current) end
  if o.tabs then
    o.tabs:Select(o.current)
  else
    for key, b in pairs(o.buttons) do if key == o.current then b:LockHighlight() else b:UnlockHighlight() end end
  end
end

-- Builds the tabs registered now (modules register them at load, before the window is built). Throws on a missing
-- piece, so Window's ns.Safe hides the page and its row.
function OfficerView.BuildPage(p, u)
  local o = { page = p, holders = {}, buttons = {}, list = ns.Officer.Tabs() }
  o.empty = label(p, View.OFFICERS_EMPTY, "highlight")
  o.empty:SetPoint("TOPLEFT", 8, -8)
  u.officers = o
  if #o.list == 0 then return end
  o.empty:Hide()
  local function choose(key)
    o.current = key
    OfficerView.DrawPage(u)
  end
  local entries = {}
  for i, t in ipairs(o.list) do entries[i] = { key = t.key, text = t.label } end
  o.tabs = Kit.Tabs(p, entries, function(key) ns.Safe("Window", choose, key) end)
  local x = 4
  for _, t in ipairs(o.list) do
    if not o.tabs then -- no tab template: one Kit.Button per tab in the same strip
      local key = t.key
      local b = Kit.Button(p, t.label, nil, function() ns.Safe("Window", choose, key) end)
      if not b then error("Officers: no tab button") end
      b:SetPoint("TOPLEFT", x, -4)
      x = x + b:GetWidth() + 2
      o.buttons[key] = b
    end
    local holder = Compat.CreateFrame("Frame", nil, p)
    if not holder then error("Officers: no tab holder") end
    holder:SetPoint("TOPLEFT", 0, -HOLDER_Y)
    holder:SetPoint("BOTTOMRIGHT", 0, 0)
    holder:Hide()
    if ns.Safe(t.label, t.build, holder) then o.holders[t.key] = holder end
  end
  o.current = o.list[1].key
  showTab(o)
end

-- The chosen tab shown and refreshed; only while the page is current (Window.Refresh).
function OfficerView.DrawPage(u)
  local o = u and u.officers
  if not o or not o.current then return end
  showTab(o)
  for _, t in ipairs(o.list) do
    local holder = o.holders[t.key]
    if t.key == o.current and holder then ns.Safe(t.label, t.refresh, holder) end
  end
end

-- Opens the window on the Officers page at the tab key (board 2.0, ask 1 from 145). Officers only; true when shown.
function OfficerView.ShowTab(key)
  local W = ns.Window
  if not W.IsOpen() then W.Toggle() end
  local u = W.UI()
  local o = u and u.officers
  if not (o and o.holders[key]) then return false end
  o.current = key
  W.ShowPage(View.OFFICERS_PAGE.key)
  return W.CurrentPage() == View.OFFICERS_PAGE.key
end

-- ---------- Needs you (Overview) ----------

local function needsRow(n, i)
  local N = View.NEEDS
  local row = Compat.CreateFrame("Frame", nil, n.block)
  if not row then return nil end
  row:SetHeight(N.rowH)
  row:SetPoint("TOPLEFT", 0, -(N.rowY + (i - 1) * N.rowH))
  row:SetPoint("TOPRIGHT", 0, -(N.rowY + (i - 1) * N.rowH))
  local r = { frame = row }
  r.title = label(row, "", "normal")
  r.title:SetPoint("LEFT", 4, 0)
  r.title:SetWidth(N.titleW)
  r.count = label(row, "", "highlight")
  r.count:SetPoint("LEFT", 4 + N.titleW, 0)
  r.count:SetWidth(N.countW)
  r.line = label(row, "", "highlightSmall")
  r.line:SetPoint("LEFT", 4 + N.titleW + N.countW, 0)
  r.line:SetPoint("RIGHT", -(N.openW + 8), 0)
  r.open = Kit.Button(row, N.open, N.openW, function()
    local fn, title = r.run, r.runTitle
    if type(fn) == "function" then ns.Safe(title, fn) end
  end)
  if r.open then r.open:SetPoint("RIGHT", -4, 0) end
  return r
end

function OfficerView.BuildNeeds(p, u)
  local N = View.NEEDS
  local block = Compat.CreateFrame("Frame", nil, p)
  if not block then return end
  block:SetPoint("TOPLEFT", 0, -View.OverviewLayout(0).logHeader)
  block:SetPoint("TOPRIGHT", 0, -View.OverviewLayout(0).logHeader)
  block:Hide()
  local n = { block = block, rows = {}, height = 0 }
  n.header = Kit.HeaderBar(block, N.title, 1)
  if n.header then n.header:SetPoint("TOPLEFT", 0, 0) end
  u.needs = n
end

-- Fills the rows, none when the block is hidden (not an officer; no row; every count 0). PlaceNeeds shows them.
function OfficerView.DrawNeeds(u)
  local n = u and u.needs
  if not n then return end
  local rows = OfficerView.IsOfficer() and needsRows() or {}
  if not View.NeedsShown(rows) then rows = {} end
  n.count = 0
  for i, data in ipairs(rows) do
    local r = n.rows[i] or needsRow(n, i)
    if not r then break end
    n.rows[i] = r
    r.title:SetText(tostring(data.title))
    r.count:SetText(View.NeedsCountText(data.count))
    r.line:SetText(data.line or "")
    r.run, r.runTitle = data.open, data.title
    if r.open then r.open:SetShown(type(data.open) == "function") end
    n.count = i
  end
  for i = n.count + 1, #n.rows do
    local r = n.rows[i]
    r.run = nil
    r.title:SetText("")
    r.line:SetText("")
  end
end

-- Shows the rows that fit the page box L under the block's top; hidden whole when no row fits. n.height is the room
-- it takes (0 when hidden); Window places the guild log under it. Makes no frame.
function OfficerView.PlaceNeeds(u, L)
  local n = u and u.needs
  if not n or type(L) ~= "table" then return end
  local N = View.NEEDS
  local fit = math.floor((L.contentH - View.OverviewLayout(0).logHeader - N.rowY) / N.rowH)
  local k = math.max(0, math.min(n.count or 0, fit))
  for i, r in ipairs(n.rows) do r.frame:SetShown(i <= k) end
  if n.header then n.header:SetWidth(L.contentW) end
  n.block:SetHeight(N.rowY + k * N.rowH)
  n.block:SetShown(k > 0)
  n.height = k > 0 and (N.rowY + k * N.rowH + N.gap) or 0
end

-- ---------- the login line ----------

local told = false -- this session: the first whole roster read was looked at

function OfficerView.OnRosterRead(partial)
  if told or partial then return end
  local officer, why = ns.Officer.Check()
  if not officer and why ~= "officer" then return end -- the rank is not known yet: the next whole read decides
  told = true
  if demoOn() or not officer then return end
  local line = View.NeedsLoginLine(realNeeds())
  if line then ns.Say(line) end
end

ns.On("rosterRead", OfficerView.OnRosterRead, "Officers")

-- ---------- What this character may do (This character) ----------
-- Rows stacked under a header bar, no scroll frame on the page: the rows that fit above the buttons show, then one
-- line in View.MoreText's wording for the rest (the window grows to show them).

local function mayDoRow(m, i)
  local A = View.MAYDO
  local row = Compat.CreateFrame("Frame", nil, m.block)
  if not row then return nil end
  row:SetHeight(A.rowH)
  row:SetPoint("TOPLEFT", 0, -(A.headerH + A.gap + (i - 1) * A.rowH))
  row:SetPoint("TOPRIGHT", 0, -(A.headerH + A.gap + (i - 1) * A.rowH))
  local r = { frame = row, mark = Kit.StateMark(row) }
  r.label = label(row, "", "normal")
  r.label:SetPoint("LEFT", 28, 0)
  r.label:SetWidth(A.labelW)
  r.why = label(row, "", "highlightSmall")
  r.why:SetPoint("LEFT", 28 + A.labelW + 8, 0)
  r.why:SetPoint("RIGHT", -4, 0)
  return r
end

function OfficerView.BuildMayDo(p, u)
  local block = Compat.CreateFrame("Frame", nil, p)
  if not block then return end
  block:Hide()
  local m = { block = block, rows = {}, n = 0 }
  m.header = Kit.HeaderBar(block, View.MAYDO.title, 1)
  if m.header then m.header:SetPoint("TOPLEFT", 0, 0) end
  m.more = label(block, "", "disableSmall")
  u.maydo = m
end

-- The rows from View.MayDoRows, into a pool that only grows; PlaceMayDo shows the ones that fit.
function OfficerView.DrawMayDo(u)
  local m = u and u.maydo
  if not m then return end
  local check, _, why = ns.Officer.Check()
  local guild, perms
  guild, _, perms = ns.Demo.Source() -- the demo guild and Demo.PERMS while on, else the real ones
  local list = View.MayDoRows({ officer = demoOn() or check == true, why = why, perms = perms,
    guild = type(guild) == "table" and guild or nil, roles = rolesRows() })
  m.n = 0
  for i, data in ipairs(list) do
    local r = m.rows[i] or mayDoRow(m, i)
    if not r then break end
    m.rows[i] = r
    local state = data.yes == true and "pass" or (data.yes == false and "fail" or nil)
    Kit.SetState(r.mark, state, state and View.STATE_WORD[state] or nil)
    r.label:SetText(data.label)
    r.why:SetText(data.why)
    m.n = i
  end
end

-- Places the block from top (px below the page top) to bottomGap above the page foot for the page box L: the rows that
-- fit, then the more line; hidden whole when fewer than View.MAYDO.minRows fit. Makes no frame.
function OfficerView.PlaceMayDo(u, L, top, bottomGap)
  local m = u and u.maydo
  if not m or type(L) ~= "table" then return end
  local A = View.MAYDO
  local room = L.contentH - bottomGap - top - A.headerH - A.gap
  local fit = math.max(0, math.floor(room / A.rowH))
  if fit < m.n then fit = math.max(0, fit - 1) end -- the last slot holds the more line
  m.block:ClearAllPoints()
  m.block:SetPoint("TOPLEFT", 0, -top)
  m.block:SetSize(L.contentW, math.max(1, L.contentH - bottomGap - top))
  if m.header then m.header:SetWidth(L.contentW) end
  for i, r in ipairs(m.rows) do r.frame:SetShown(i <= math.min(fit, m.n)) end
  m.more:ClearAllPoints()
  m.more:SetPoint("TOPLEFT", 28, -(A.headerH + A.gap + fit * A.rowH + 4))
  m.more:SetText(View.MoreText(m.n - fit))
  m.more:SetShown(m.n > fit)
  m.block:SetShown(fit >= A.minRows or (m.n > 0 and fit >= m.n))
end
