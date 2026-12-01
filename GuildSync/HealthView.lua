-- HealthView: the Health tab of the Officers page (issue #147), registered through ns.Officer.AddTab. Annals' Health
-- tab moved into the hub: a counts strip, then one list of Health.Rows (bands, New this week, Anniversaries, Former).
-- Kit pieces only. A member row: name in class colour, rank, last online, the addon version heard (Guildmates' rule,
-- View.TrackerRows), the officer note when this character may view them, and a "Do not invite" button.
--   left click on a member row     opens that member on the Roster (Window.OpenMember)
--   right click on a member row    the Roster's own menu (Window.MemberMenu: its gates, Remove's confirm, the rank read)
--   right click on a former row    a menu with only "Add to do not invite" (Dni.Prefill)
-- One Kit.List (frames only for the shown rows, reused on every redraw); without the list templates, a pool of at most
-- L.cap stacked rows and a "n more" line. In demo the demo guild, its made-up adverts and Health.DemoHistory; nothing acts.
-- ns.HealthView.ui = { strip, rows (Health.Rows' list), frames[i] (the frame drawing rows[i] now) }.

local _, ns = ...
local Compat, Kit, View, Health = ns.Compat, ns.Kit, ns.View, ns.Health
local HealthView = {}
ns.HealthView = HealthView

local KEY = "health"
local T = { label = "Health", dni = "Do not invite", addDni = "Add to do not invite", members = " members" }
local L = { pad = 8, listY = 30, rowH = 22, nameW = 150, rankW = 100, lastW = 80, versionW = 110, dniW = 110, cap = 40 }

local function demoOn() return ns.Demo ~= nil and ns.Demo.On() end

local function label(parent, text, role)
  local fs = parent:CreateFontString(nil, "OVERLAY", Kit.Text(role))
  fs:SetJustifyH("LEFT")
  fs:SetWordWrap(false)
  fs:SetText(text or "")
  return fs
end

local function colour(fs, key)
  local c = Kit.Tokens.colour[key]
  if c then fs:SetTextColor(c[1], c[2], c[3]) end
end

local function classColour(fs, class)
  local r, g, b = Compat.ClassColor(class)
  if r then fs:SetTextColor(r, g, b) else colour(fs, "gold") end
end

-- ---------- actions ----------

local function inert()
  if not demoOn() then return false end
  ns.Say(ns.Demo.LINES.inert)
  return true
end

-- The name as the player typed it (rows hold it escaped).
local function plainName(r) return (string.gsub(r.name, "||", "|")) end

local function addDni(r)
  if inert() or not (ns.Dni and ns.Dni.Prefill) then return end
  ns.Dni.Prefill(plainName(r))
end

local function rowClicked(f, button)
  local r = f.data
  if type(r) ~= "table" then return end
  if r.kind == "member" then
    if button == "RightButton" then ns.Window.MemberMenu(f, r.guid) else ns.Window.OpenMember(r.guid) end
  elseif r.kind == "former" and button == "RightButton" then
    Kit.ContextMenu(f, function(_, root)
      root:CreateTitle(r.name)
      root:CreateButton(T.addDni, function() ns.Safe(T.label, addDni, r) end)
    end)
  end
end

-- ---------- rows ----------

local function buildRow(f)
  f:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  f:SetScript("OnClick", function(self, button) ns.Safe(T.label, rowClicked, self, button) end)
  Kit.ListHover(f)
  f.name = label(f, "", "highlightSmall")
  f.name:SetPoint("LEFT", f, "LEFT", 4, 0)
  f.name:SetWidth(L.nameW)
  local x = 4 + L.nameW
  f.rank = label(f, "", "highlightSmall")
  f.rank:SetPoint("LEFT", f, "LEFT", x, 0)
  f.rank:SetWidth(L.rankW)
  f.last = label(f, "", "highlightSmall")
  f.last:SetPoint("LEFT", f, "LEFT", x + L.rankW, 0)
  f.last:SetWidth(L.lastW)
  f.version = label(f, "", "highlightSmall")
  f.version:SetPoint("LEFT", f, "LEFT", x + L.rankW + L.lastW, 0)
  f.version:SetWidth(L.versionW)
  f.dni = Kit.Button(f, T.dni, L.dniW, function(self)
    local r = self:GetParent().data
    if type(r) == "table" then ns.Safe(T.label, addDni, r) end
  end)
  if f.dni then f.dni:SetPoint("RIGHT", f, "RIGHT", -2, 0) end
  f.note = label(f, "", "highlightSmall")
  f.note:SetPoint("LEFT", f, "LEFT", x + L.rankW + L.lastW + L.versionW, 0)
  f.note:SetPoint("RIGHT", f, "RIGHT", -(L.dniW + L.pad), 0)
  colour(f.note, "grey")
  f.detail = label(f, "", "highlightSmall")
  f.detail:SetPoint("LEFT", f, "LEFT", x, 0)
  f.detail:SetPoint("RIGHT", f, "RIGHT", -(L.dniW + L.pad), 0)
  f.head = label(f, "", "normal")
  f.head:SetPoint("LEFT", f, "LEFT", 4, 0)
end

-- Every piece set both ways: frames are reused across kinds.
local function initRow(f, r)
  f.data = r
  local member, former, person = r.kind == "member", r.kind == "former", r.kind == "member" or r.kind == "former"
  local columns = member and r.detail == nil
  f.head:SetText(r.kind == "header" and r.text or (r.kind == "note" and r.text or ""))
  if r.kind == "header" then colour(f.head, "gold") else colour(f.head, "grey") end
  f.name:SetText(person and r.name or "")
  if person then classColour(f.name, r.class) end
  f.rank:SetText(columns and r.rank or "")
  f.last:SetText(columns and View.LastOnlineText(r.online, r.days) or "")
  f.version:SetText(columns and r.version or "")
  colour(f.version, (member and r.old) and "trackerOld" or "white")
  f.note:SetText(columns and r.officerNote or "")
  f.detail:SetText((person and r.detail) or "")
  if f.dni then f.dni:SetShown(person) end
  local ui = HealthView.ui
  if ui and r.i then ui.frames[r.i] = f end
end

-- Kit.List on parent, else at most L.cap Button rows stacked from its top and a "n more" line.
local function rowList(parent)
  local list = Kit.List(parent, L.rowH, buildRow, initRow)
  if list then return list end
  local pool = {}
  local more = label(parent, "", "highlightSmall")
  colour(more, "grey")
  list = {}
  function list.SetRows(_, rows)
    local n = math.min(#rows, L.cap)
    for i = 1, n do
      local f = pool[i]
      if not f then
        f = Compat.CreateFrame("Button", nil, parent)
        if not f then return end
        f:SetHeight(L.rowH)
        f:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(i - 1) * L.rowH)
        f:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -(i - 1) * L.rowH)
        buildRow(f)
        pool[i] = f
      end
      initRow(f, rows[i])
      f:Show()
    end
    for i = n + 1, #pool do pool[i]:Hide() pool[i].data = nil end
    more:ClearAllPoints()
    more:SetPoint("TOPLEFT", parent, "TOPLEFT", 4, -n * L.rowH - 4)
    more:SetText(View.MoreText(#rows - n))
  end
  return list
end

-- ---------- data ----------

-- key(name) -> { version, old } over Guildmates' rule (View.TrackerRows), demo adverts in demo.
local function versionsOf(guild, now)
  local C = ns.Comm
  local key = C.Wire.Key
  local own = ns.VERSION ~= Compat.DEV_VERSION and ns.VERSION or nil
  local members = {}
  for _, m in pairs(type(guild.members) == "table" and guild.members or {}) do
    local k = type(m) == "table" and key(m.name)
    if k then members[#members + 1] = { key = k, name = m.name, class = m.class } end
  end
  local versions, opts
  if demoOn() then
    versions, opts = ns.DemoGuild.SuiteVersions(guild, now, key, own), { own = own }
  else
    local mine = C.Version.Mine()
    local ownKey = key(mine.name)
    versions = C.Version.Versions()
    if ownKey then versions[ownKey] = mine end
    opts = { own = own, isOfficer = C.IsOfficer, ownKey = ownKey }
  end
  local out = {}
  for _, r in ipairs((View.TrackerRows(members, versions, now, opts))) do
    if r.kind == "member" and r.version then out[r.key] = { version = r.version, old = r.old == true } end
  end
  return out, key
end

local function data()
  local guild, log = ns.Demo.Source()
  guild = type(guild) == "table" and guild or { members = {} }
  local now = Compat.ServerTime()
  local history
  if demoOn() then history = Health.DemoHistory(guild, log, now)
  elseif type(guild.name) == "string" then history = ns.History.Guild(guild.name) end
  local versions, key = versionsOf(guild, now)
  return Health.Rows({ guild = guild, history = history, now = now, versions = versions, key = key })
end

-- ---------- the tab ----------

function HealthView.Build(frame)
  local ui = { frame = frame, rows = {}, frames = {} }
  HealthView.ui = ui
  ui.strip = label(frame, "", "highlight")
  ui.strip:SetPoint("TOPLEFT", frame, "TOPLEFT", L.pad, -L.pad)
  local holder = Compat.CreateFrame("Frame", nil, frame)
  if not holder then error("Health: no list holder") end
  holder:SetPoint("TOPLEFT", frame, "TOPLEFT", L.pad, -L.listY)
  holder:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -L.pad, L.pad)
  ui.list = rowList(holder)
end

function HealthView.Refresh(frame)
  local ui = HealthView.ui
  if not (ui and ui.frame == frame and ui.list) then return end
  local rows, counts, total = data()
  for i, r in ipairs(rows) do r.i = i end
  local parts = {}
  for _, c in ipairs(counts) do parts[#parts + 1] = c.label .. " " .. c.n end
  ui.strip:SetText(table.concat(parts, "  ·  ") .. "  ·  " .. total .. T.members)
  ui.rows, ui.frames = rows, {}
  ui.list:SetRows(rows, true)
end

ns.Officer.AddTab({ key = KEY, label = T.label,
  build = function(frame) HealthView.Build(frame) end,
  refresh = function(frame) HealthView.Refresh(frame) end })
