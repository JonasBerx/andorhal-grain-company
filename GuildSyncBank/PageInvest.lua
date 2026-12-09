-- GuildSyncBank page, the Investments tab (#211 part 1, d187): the watched materials and how the guild bank's amount of
-- each went up or down. Inserts { id = "investments", label = "Investments", build, refresh, shown } before Banker
-- (shown for everyone, AC3).
-- With banker powers (data.who.powers) a "Watch list" form card: the shared item box with suggestions (ns.Page.ItemBox)
-- and M.Kit.Button Watch and Remove -> ns.Do("watch", { item, on }). Without powers no form: the list only.
-- One card per view.invest row: the item, now as its count, "this week +12 · last week -5"; a change Derive cannot tell
-- shows its why instead, after its week's name ("this week: no scan yet · last week: no scan").

local _, ns = ...
if not ns.M then return end

local M = ns.M
ns.TABS = ns.TABS or {}

local uis = setmetatable({}, { __mode = "k" }) -- tab frame -> its widgets
local FORM_H = 60

local function E(s) return GuildSync.Escape((tostring(s or ""):gsub("%c+", " "))) end
local function iconOf(icon) return type(icon) == "number" and icon or nil end

local function act(verb, args)
  local good, msg = ns.Do(verb, args)
  if not good and msg then GuildSync.Say(msg) end
  M.RefreshPage()
end

local function send(ui, on)
  local id, why = ns.Page.Parse(ui.item, ui.data and ui.data.view)
  if not id then GuildSync.Say(why) return end
  act("watch", { item = id, on = on })
end

local function build(frame)
  local ui = { list = ns.Cards.List(frame, FORM_H) }
  uis[frame] = ui
  if not M.Kit.Button then return end -- a hub below API 10 has no kit button: the list only
  ui.panel = ns.Cards.FormCard(ui.list.form, "Watch list")
  ui.item = ns.Page.ItemBox(ui.panel, 200, "Item: shift-click or name", function() return ui.data and ui.data.view end)
  ui.item:SetPoint("TOPLEFT", ui.panel, "TOPLEFT", 12, -30)
  ui.watch = M.Kit.Button(ui.panel, "Watch", 72, function() M.Safe(send, ui, true) end)
  ui.watch:SetPoint("LEFT", ui.item, "RIGHT", 8, 0)
  ui.remove = M.Kit.Button(ui.panel, "Remove", 72, function() M.Safe(send, ui, false) end)
  ui.remove:SetPoint("LEFT", ui.watch, "RIGHT", 8, 0)
end

local function signed(n) return n > 0 and ("+" .. n) or tostring(n) end

-- each half of the week line names its week, then the change or why it cannot be told
local THIS_WHY = { ["no scan this week"] = "no scan yet", ["no scan last week"] = "no scan last week to compare",
  ["not watched then"] = "not watched last week" }
local LAST_WHY = { ["no scan last week"] = "no scan", ["no scan the week before"] = "no scan the week before",
  ["not watched then"] = "not watched then" }

local function part(label, n, why, words)
  if n then return label .. " " .. signed(n) end
  return label .. ": " .. (words[why] or "?")
end

local function refresh(frame, data)
  local C, ui = ns.Cards, uis[frame]
  ui.data = data
  local form = data.who.powers == true and ui.panel ~= nil
  ui.list.form:SetShown(form)
  ui.list.top = form and FORM_H + 8 or 0
  C.Begin(ui.list)
  local rows = {}
  for _, r in ipairs(data.view.invest or {}) do
    local text, icon, _, quality = ns.Items.Line(r.id)
    rows[#rows + 1] = { r = r, text = text, icon = icon, quality = quality }
  end
  table.sort(rows, function(a, b)
    if a.text ~= b.text then return a.text < b.text end
    return a.r.id < b.r.id
  end)
  if #rows == 0 then
    C.Line(ui.list, form and "No materials watched yet. Add one above."
      or "No materials watched yet. Officers choose them.")
  end
  for _, x in ipairs(rows) do
    local r = x.r
    C.Card(ui.list, { kind = "plain", key = "w:" .. r.id, item = r.id, icon = iconOf(x.icon) or C.QMARK, count = r.now,
      title = E(x.text), quality = x.quality,
      sub = { part("this week", r.this, r.thisWhy, THIS_WHY) .. " · "
        .. part("last week", r.last, r.lastWhy, LAST_WHY) } })
  end
  C.End(ui.list)
end

local entry = { id = "investments", label = "Investments", build = build, refresh = refresh,
  shown = function() return true end }
local at = #ns.TABS + 1
for i, e in ipairs(ns.TABS) do if e.id == "banker" then at = i end end
table.insert(ns.TABS, at, entry)
