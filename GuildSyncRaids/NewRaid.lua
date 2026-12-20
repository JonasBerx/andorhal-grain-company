local _, ns = ...
if not ns.M then return end

-- The New raid card (#291): a raid made in the game. Opened from the raid list's "New raid" (RaidList.lua) in the right
-- column: a title, a team (none, or a team from the pasted data), a day, a start time and a length, then Save or Cancel.
-- Save makes the raid with ns.MakeRaid (Nights.lua, saved on this character only, never sent) and chooses it. The
-- menus are ns.NewRaidMenu(which, owner) for "team", "day", "time" and "length". Kit pieces only; every name from the
-- pasted data goes through ns.Escape.

local M = ns.M
local K = M.Kit
local T = K.Tokens.text -- a text role is read in a function only
local DAY, DAYS, HOURS = 86400, 14, 8
local FIRST_START = 20 * 60 -- the start offered first, in minutes after midnight
local ROWS = { { "team", "Team" }, { "day", "Day" }, { "time", "Start" }, { "length", "Length" } }
local ROW_Y, ROW_H, LABEL_X, BOX_X = 72, 32, 12, 84

local V -- the card's parts, built once
local draft -- { team, day (a time on the chosen day), minutes (after midnight), hours }
local note -- the last refusal

local function now()
  local t = M.Compat.call("GetServerTime")
  if type(t) == "number" then return t end
  return 0
end

-- The calendar fields of t, or nil when the client cannot show it.
local function fields(t)
  local good, d = pcall(date, "*t", t)
  if good and type(d) == "table" then return d end
  return nil
end

-- A time at noon of t's calendar day (noon, so a change of clock never moves it to another day).
local function noonOf(t)
  local d = fields(t)
  if not d then return t end
  return time({ year = d.year, month = d.month, day = d.day, hour = 12 })
end

local function reset()
  local t = now()
  local d = fields(t)
  local day = noonOf(t)
  local minutes = FIRST_START
  if d and d.hour * 60 + d.min >= FIRST_START then day = noonOf(day + DAY) end
  draft = { team = "", day = day, minutes = minutes, hours = 3 }
  note = nil
end

local function startOf()
  local d = fields(draft.day)
  if not d then return draft.day end
  return time({ year = d.year, month = d.month, day = d.day, hour = math.floor(draft.minutes / 60),
    min = draft.minutes % 60, sec = 0 })
end

local function clock(minutes) return string.format("%02d:%02d", math.floor(minutes / 60), minutes % 60) end
local function hoursText(h) return h .. (h == 1 and " hour" or " hours") end
local function dayText(t) return ns.When("%a %d %b", t) end
local function sameDay(a, b) return ns.When("%Y-%m-%d", a) == ns.When("%Y-%m-%d", b) end

local function redraw() M.RefreshPage() end

-- The menus: a radio per choice that sets the draft and redraws the card.
function ns.NewRaidMenu(which, owner)
  if not draft then reset() end
  M.Kit.Menu(owner, function(_, root)
    local function radio(text, is, set)
      root:CreateRadio(text, is, function() set() redraw() end)
    end
    if which == "team" then
      radio("No team", function() return draft.team == "" end, function() draft.team = "" end)
      local names = {}
      for name in pairs(ns.View().teams or {}) do names[#names + 1] = name end
      table.sort(names)
      for _, name in ipairs(names) do
        radio(ns.Escape(name), function() return draft.team == name end, function() draft.team = name end)
      end
    elseif which == "day" then
      local first = noonOf(now())
      for i = 0, DAYS - 1 do
        local day = noonOf(first + i * DAY)
        radio(dayText(day), function() return sameDay(draft.day, day) end, function() draft.day = day end)
      end
    elseif which == "time" then
      for minutes = 0, 24 * 60 - 30, 30 do
        radio(clock(minutes), function() return draft.minutes == minutes end, function() draft.minutes = minutes end)
      end
      if root.SetScrollMode then root:SetScrollMode(400) end
    elseif which == "length" then
      for h = 1, HOURS do
        radio(hoursText(h), function() return draft.hours == h end, function() draft.hours = h end)
      end
    end
  end)
end

-- Opens the card on a new draft: the next 20:00, three hours, no team, an empty title.
function ns.OpenNewRaid()
  reset()
  if V and V.title then V.title:SetText("") end
  ns.ShowCard("newraid")
end

local function saveClick()
  local text = V.title and V.title:GetText()
  if type(text) ~= "string" then text = "" end
  text = ns.Rules.CutBytes(text, ns.Rules.MADE_TITLE)
  local s = startOf()
  local id, why = ns.MakeRaid({ title = text, team = draft.team, start = s, finish = s + draft.hours * 3600 })
  if not id then
    note = why
    redraw()
    return
  end
  note = nil
  ns.Select("e" .. id)
end

local function at(f, x, y)
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", x, y)
end

local function build(card)
  local body = card.body
  V = { rows = {} }
  V.heading = ns.Label(body, T.normal)
  V.heading:SetText("New raid")
  at(V.heading, 12, -12)
  V.titleLabel = ns.Label(body, T.small)
  V.titleLabel:SetText("Title")
  at(V.titleLabel, LABEL_X, -44)
  V.title = K.InputBox(body, 260, 260)
  if V.title then
    V.title:SetMaxBytes(ns.Rules.MADE_TITLE)
    at(V.title, BOX_X, -38)
  end
  for i, row in ipairs(ROWS) do
    local which = row[1]
    local y = ROW_Y + (i - 1) * ROW_H
    local label = ns.Label(body, T.small)
    label:SetText(row[2])
    at(label, LABEL_X, -(y + 6))
    local b = K.Button(body, "", 160, function(self) M.Safe(ns.NewRaidMenu, which, self) end)
    at(b, BOX_X, -y)
    V.rows[which] = b
  end
  local y = ROW_Y + #ROWS * ROW_H + 8
  V.save = K.Button(body, "Save", 100, function() M.Safe(saveClick) end)
  at(V.save, BOX_X, -y)
  V.cancel = K.Button(body, "Cancel", 100, function() M.Safe(ns.ShowCard, nil) end)
  at(V.cancel, BOX_X + 108, -y)
  V.note = ns.Label(body, T.highlightSmall)
  V.note:SetTextColor(ns.ORANGE[1], ns.ORANGE[2], ns.ORANGE[3])
  at(V.note, LABEL_X, -(y + 34))
  V.hint = ns.Label(body, T.highlightSmall)
  V.hint:SetTextColor(ns.GREY[1], ns.GREY[2], ns.GREY[3])
  V.hint:SetText("Only this character keeps the raid. Nothing is sent to the guild or to Raid-Helper.")
  at(V.hint, LABEL_X, -(y + 58))
end

local function draw(card, view, rows, t, L)
  if not draft then reset() end
  V.rows.team:SetText(draft.team == "" and "No team" or ns.Escape(draft.team))
  V.rows.day:SetText(dayText(draft.day))
  V.rows.time:SetText(clock(draft.minutes))
  V.rows.length:SetText(hoursText(draft.hours))
  V.note:SetWidth(L.viewW - 24)
  V.note:SetText(note and ns.Escape(note) or "")
  V.hint:SetWidth(L.viewW - 24)
end

ns.Cards.newraid = { build = build, draw = draw }
