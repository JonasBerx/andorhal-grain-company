local _, ns = ...
if not ns.M then return end
-- LootBoard.lua: the Loot tab's side of ticket 60's loot window (wave 4 B). The shell (RaidView.lua) draws
-- ns.DrawLootRun instead of the loot log for whoever runs the loot, unless the part is "log".
-- Exports:
--   ns.DrawLootRun(card, ev, L, top, view)  one host frame per card on card.body (made at the first call with an ev),
--     TOPLEFT (12, -top), L.viewW - 24 x L.cardH - 6 - top (L read as viewW 400, cardH 400 when not a table: 332 x
--     278 at the smallest page), shown, and the window drawn in it through ns.LootRoom(host, w, h, true) under M.Safe.
--     When that answers false or throws (the player does not lead, or the window's build threw) the host hides and the log draws in its
--     place (ns.DrawLoot under M.Safe), so the tab shows what the shell would have drawn. (card, nil) hides the host
--     and leaves the window (ns.LootRoom(host, nil)); nothing is made before the first ev. Returns nothing.
--   ns.RunsLoot(ev) -> bool  the title row's "You run the loot" pill: true only when ns.WantLootTab(ev) is exactly true.
-- The window's one content and state live in LootWindow.lua; the last host to draw it shows it.

local M = ns.M

local hosts = setmetatable({}, { __mode = "k" })

function ns.DrawLootRun(card, ev, L, top, view)
  if type(card) ~= "table" then return end
  local host = hosts[card]
  if ev == nil then
    if host then
      host:Hide()
      if type(ns.LootRoom) == "function" then ns.LootRoom(host, nil) end
    end
    return
  end
  if type(card.body) ~= "table" then return end
  if not host then
    host = CreateFrame("Frame", nil, card.body)
    hosts[card] = host
  end
  local viewW = type(L) == "table" and tonumber(L.viewW) or 400
  local cardH = type(L) == "table" and tonumber(L.cardH) or 400
  top = tonumber(top) or 0
  local w, h = viewW - 24, cardH - 6 - top
  host:ClearAllPoints()
  host:SetPoint("TOPLEFT", 12, -top)
  host:SetSize(w, h)
  host:Show()
  -- a throw (the window's build) is reported by M.Safe and counts as not drawn
  local good, drawn = false, nil
  if type(ns.LootRoom) == "function" then good, drawn = M.Safe(ns.LootRoom, host, w, h, true) end
  if not good or drawn ~= true then
    host:Hide()
    if type(ns.DrawLoot) == "function" then M.Safe(ns.DrawLoot, card, ev, L, top, view) end
  end
end

function ns.RunsLoot(ev)
  return type(ns.WantLootTab) == "function" and ns.WantLootTab(ev) == true
end
