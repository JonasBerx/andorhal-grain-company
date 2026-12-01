local _, ns = ...
if not ns.M then return end

-- The tooltip line (ticket 58, wave 4, S6a): with the setting "wish lists in item tooltips" on (wish.tip, off by
-- default) an item tooltip gets one gold line, R.TipLine over ns.Wants. Nothing is sent or saved here.
--   ns.WishTipLogin()      registers the item post-call once a session, through M.Compat.Try; nothing while off
--   ns.WishTipState()      false (off) | true (registered) | nil, why
-- Not verified in the client: the callback's argument order (tooltip, data), read as Hooks.lua does, and whether
-- item tooltip data is secret in combat (no line in combat, and a secret id reads as nil). The client cannot remove
-- a post-call: off after on leaves a callback that returns at once. The line also shows on the module's own item
-- tooltips. A failed registration (recorded once as a "wish tooltip:" error), or the first error in the callback,
-- stops the line until /reload.
-- The count for one item id is cached for 2 s of server time (ns.Wants at most once per id per 2 s), so a save,
-- a has-it flip or a received list may show a line up to 2 s old.

local M, R = ns.M, ns.WishRules
local Plain = GuildSync.Compat.Plain
local FRESH = 2      -- seconds a cached line holds
local CACHE_MAX = 256 -- item ids held before the whole cache is dropped

local tried, hooked, broken = false, false, false
local tipCache, cached = {}, 0 -- id -> { at, line (string or false) }; the number of ids held

local function lineFor(id, t)
  local e = tipCache[id]
  if e and t - e.at >= 0 and t - e.at < FRESH then return e.line end
  local good, wants = M.Safe(ns.Wants, id)
  local line = false
  if good == true then
    line = R.TipLine(wants) or false
  else
    broken = true
  end
  if not e then
    if cached >= CACHE_MAX then tipCache, cached = {}, 0 end
    cached = cached + 1
  end
  tipCache[id] = { at = t, line = line }
  return line
end

local function show(tooltip, data)
  if not ns.WishOption("tip") then return end
  local c = M.Compat.call("InCombatLockdown")
  if c ~= false then return end
  if type(tooltip) ~= "table" then return end
  if type(tooltip.IsForbidden) == "function" then
    local forbidden = tooltip:IsForbidden()
    if Plain(forbidden) ~= false then return end
  end
  if type(tooltip.AddLine) ~= "function" or type(data) ~= "table" then return end
  local id = Plain(data.id)
  if not R.ValidId(id) then return end
  local t = M.Compat.call("GetServerTime")
  if type(t) ~= "number" then return end
  local line = lineFor(id, t)
  if type(line) ~= "string" then return end
  local gold = M.Kit.Tokens.colour.gold
  tooltip:AddLine(line, gold[1], gold[2], gold[3])
end

local function post(tooltip, data)
  if broken then return end
  local good = M.Safe(show, tooltip, data)
  if good ~= true then broken = true end
end

function ns.WishTipLogin()
  if tried or not ns.WishOption("tip") then return end
  local tdp, kinds = TooltipDataProcessor, Enum and Enum.TooltipDataType
  local item = type(kinds) == "table" and kinds.Item or nil
  if type(tdp) ~= "table" or type(tdp.AddTooltipPostCall) ~= "function" or item == nil then return end
  tried = true
  local ok = M.Compat.Try("TooltipDataProcessor.AddTooltipPostCall", item, post)
  hooked = (ok == true)
  -- the client has the call but it failed (or the name is not listed): one hub error, no retry this session
  if not hooked then M.Safe(error, "wish tooltip: the tooltip hook could not be registered", 0) end
end

function ns.WishTipState()
  if not ns.WishOption("tip") then return false end
  if broken then return nil, "tooltip line stopped after an error" end
  if hooked then return true end
  if tried then return nil, "tooltip hook failed" end
  return nil, "no tooltip hook in this client"
end
