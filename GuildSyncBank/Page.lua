-- GuildSyncBank page: the tab bar, the wait line and the first four tabs (bank/brief.md I19, D11, D12, E13, E14, G17,
-- I20, I21, J23, B4).
--   ns.Page.Build(frame)    M.Kit.Tabs over every ns.TABS entry (0.1's own buttons when the kit answers nil), the
--                           wait line, one holder per tab at y -40 (d667) and the page's OnSizeChanged (d537)
--   ns.Page.Refresh(frame)  redraws from ns.Data: the tab bar (an entry shows when its shown(data) is true), the wait
--                           line from data.wait (else, with no other officer online, the age of the newest
--                           officer-domain record, d781), and the chosen tab
--   ns.Page.Open(id)        choose tab id on the built page and redraw (t58 V4: Running low -> Banker)
--   ns.Page.Filter(text)    -> true | nil: put text in the Contents search box of the built page, no redraw (s6)
--   ns.Page.ItemBox(parent, width, hint, viewOf) ; ns.Page.Parse(box, view)   the item box with suggestions (#211)
-- Page.lua puts Guild bank (id contents), Requisitions, Requests and Mine first in ns.TABS (#195 3c); later entries
-- (PageBanker.lua: Contributions, then Banker last; PageInvest.lua: Investments before Banker) follow and are all loaded when the page builds. Every action goes through ns.Do; every text from another player goes through
-- GuildSync.Escape.

local _, ns = ...
if not ns.M then return end

local M = ns.M
ns.TABS = ns.TABS or {}

local Page = {}
ns.Page = Page

local ROW_H, LEFT, TAB_W, HOLDER_Y = 22, 8, 96, -40
local uis = setmetatable({}, { __mode = "k" }) -- page or tab frame -> its widgets

-- AC10: control bytes (newlines included) never reach a FontString; each run becomes one space, then the escape.
local function E(s) return GuildSync.Escape((tostring(s or ""):gsub("%c+", " "))) end
local function textOf(b) local t = b:GetText() return type(t) == "string" and t or "" end
local function serverNow() return GuildSync.Compat.Plain(M.Compat.call("GetServerTime")) end

local function nameOf(data, key)
  local r = data.ctx.roster and data.ctx.roster[key]
  return E(r and r.name or key)
end

local function act(verb, args)
  local good, msg = ns.Do(verb, args)
  if not good and msg then GuildSync.Say(msg) end
  M.RefreshPage()
end

-- Name candidates for item entry (I20): every item in the view's contents, requisitions, requests and watch list.
local function candidates(view)
  local ids, seen = {}, {}
  local function add(id) if id and not seen[id] then seen[id] = true ids[#ids + 1] = id end end
  for id in pairs(view and view.items or {}) do add(id) end
  for id in pairs(view and view.watch or {}) do add(id) end
  for _, req in ipairs(view and view.reqs or {}) do add(req.item) end
  for _, q in ipairs(view and view.requests or {}) do add(q.item) end
  return ids
end

-- An item entry box: the shift-click target while it has focus; it lets go on focus lost or hide. Hooks, because
-- SearchBoxTemplate owns those scripts.
local function itemEntry(b)
  local function release(self) if ns.Items.Target() == self then ns.Items.SetTarget(nil) end end
  b:HookScript("OnEditFocusGained", function(self) M.Safe(ns.Items.SetTarget, self) end)
  b:HookScript("OnEditFocusLost", function(self) M.Safe(release, self) end)
  b:HookScript("OnHide", function(self) M.Safe(release, self) end)
end

local function label(parent, text)
  local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  fs:SetJustifyH("LEFT")
  if text then fs:SetText(text) end
  return fs
end

local function button(parent, width, text)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width or 80, ROW_H)
  if text then b:SetText(text) end
  return b
end

-- ---------- Requisitions ----------

local GOLD = ns.Cards.GOLD_CODE
local function iconOf(icon) return type(icon) == "number" and icon or nil end

local function buildReqs(frame) uis[frame] = { cards = ns.Cards.List(frame, 0) } end

local function refreshReqs(frame, data)
  local C, ui = ns.Cards, uis[frame].cards
  C.Begin(ui)
  local who, open, filled = data.who, 0, {}
  for _, req in ipairs(data.view.reqs) do
    if req.status == "open" then
      open = open + 1
      local text, icon, _, quality = ns.Items.Line(req.item)
      local d, p = req.delivered or 0, req.pledged or 0
      local btns = {
        { "Pledge", function(c) act("pledge", { id = req.id, amount = tonumber(textOf(c.box)) }) end, 70 },
        { "I sent it", function(c) act("sent", { id = req.id, amount = tonumber(textOf(c.box)) }) end, 76 },
      }
      if who.bank or who.officer then btns[3] = { "Cancel", function() act("cancel", { id = req.id }) end, 64 } end
      C.Card(ui, { kind = "req", key = req.id, item = req.item, icon = iconOf(icon), title = E(text), quality = quality,
        when = C.Ago(data.now, req.posted),
        sub = { "for " .. GOLD .. E(req.why) .. "|r · posted by " .. nameOf(data, req.poster) },
        bar = { value = d, extra = p, max = req.wanted,
          text = d .. " / " .. req.wanted .. " delivered · " .. p .. " pledged" },
        strip = { box = 94, hint = "Amount", buttons = btns } })
    elseif req.status == "filled" then
      filled[#filled + 1] = req
    end
  end
  if open == 0 then C.Line(ui, "No open requisitions.") end
  -- Filled: newest closedAt first, at most 6 (C3); Derive orders by posted
  table.sort(filled, function(a, b) if a.closedAt ~= b.closedAt then return a.closedAt > b.closedAt end return a.id < b.id end)
  if #filled > 0 then C.Section(ui, "Filled") end
  for i = 1, math.min(6, #filled) do
    local req = filled[i]
    local text, icon, _, quality = ns.Items.Line(req.item)
    C.Card(ui, { kind = "filled", key = req.id, quiet = true, item = req.item, icon = iconOf(icon),
      title = E(text), quality = quality,
      when = C.Ago(data.now, req.closedAt),
      sub = { "for " .. E(req.why) .. " · " .. req.wanted .. " / " .. req.wanted .. " delivered" },
      bar = { value = req.wanted, max = req.wanted, text = "filled" } })
  end
  C.End(ui)
end

-- ---------- Contents ----------

local function buildContents(frame)
  local ui = { cards = ns.Cards.List(frame, 30) }
  uis[frame] = ui
  local form = ui.cards.form
  ui.search = ns.Cards.ItemBox(form, 200, "Search")
  ui.search:SetPoint("LEFT", form, "LEFT", 6, 0)
  -- hooks only: the template clears focus on Enter and keeps its own scripts (f11); a typed change redraws, and so
  -- does a box emptied by the template (its clear button or Escape), so every tile comes back (f4801)
  ui.search:HookScript("OnEnterPressed", function() M.Safe(M.RefreshPage) end)
  ui.search:HookScript("OnTextChanged", function(self, user)
    if user or textOf(self) == "" then M.Safe(M.RefreshPage) end
  end)
  -- the scan line: right-aligned, bounded by the search box and the form's right edge (C4)
  ui.guild = label(form)
  ui.guild:SetJustifyH("RIGHT")
  ui.guild:SetWordWrap(false)
  ns.Cards.Grey(ui.guild)
  ui.guild:SetPoint("LEFT", ui.search, "RIGHT", 12, 0)
  ui.guild:SetPoint("RIGHT", form, "RIGHT", 0, 0)
end

-- d1094 (V2), #195 part 3 (d178: 7), #208 (d185): Running low and Raid night as one section above the tab sections, only
-- when a minimum (min > 0) exists: a tile per low item, then per Raid night item that is not low, at most BAND, then
-- "and N more". A click opens an M.Kit.Menu: the item's name, Post requisition (a low item, banker powers, a free
-- requisition slot: V4) and Show in search (the Guild bank box holds the item's name, through Page.Filter; none for an
-- item not cached yet). A handle without M.Kit.Menu (needs 8, on a hub below API 12) draws no section; the tiles keep
-- their pills.
local BAND = 16

local function hasMinimum(view)
  for _, m in pairs(view.mins or {}) do if type(m) == "table" and (m.min or 0) > 0 then return true end end
  return false
end

-- the guild bank tabs holding id, in tab order: { { tab, n, scanned } } (#195 parts 2 and 3)
local function tabsHolding(view, id)
  local out = {}
  for tab, gt in pairs(view.guild and view.guild.tabs or {}) do
    if gt.items[id] then out[#out + 1] = { tab = tab, n = gt.items[id], scanned = gt.scanned } end
  end
  table.sort(out, function(a, b) return a.tab < b.tab end)
  return out
end

-- the ids in view.low, as a set
local function lowSet(view)
  local set = {}
  for _, l in ipairs(view.low or {}) do set[l.id] = true end
  return set
end

local function lowBand(C, ui, data)
  local view = data.view
  local low, raid = view.low or {}, view.raid or {}
  local canPost = data.who.powers and ns.Store.FreeSlot(view, data.now) ~= nil
  local entries = {}
  for _, l in ipairs(low) do entries[#entries + 1] = { id = l.id, have = l.have, min = l.min, short = l.short, raid = l.raid, low = true } end
  for _, r in ipairs(raid) do
    if not r.low then entries[#entries + 1] = { id = r.id, have = r.have, min = r.min, raid = true } end
  end
  C.Section(ui, "Running low · " .. #low .. (#raid > 0 and (" · Raid night · " .. #raid) or ""))
  if #low == 0 then C.Line(ui, "Nothing is running low.") end
  for i = 1, math.min(BAND, #entries) do
    local e = entries[i]
    local text, icon, _, quality = ns.Items.Line(e.id)
    local name = E(text)
    C.Card(ui, { kind = "tile", key = "low:" .. e.id, item = e.id, icon = iconOf(icon) or C.QMARK, title = name,
      quality = quality, sub = { "have " .. e.have .. " / min " .. e.min .. (e.raid and " · Raid night" or "") },
      tooltip = { name }, pill = e.low and { text = "low", tone = "red" } or { text = "raid", tone = "gold" },
      onClick = function(card)
        -- the name at the click: an item not cached yet ("item #N") is found by no search, so it offers none
        local clickName, _, fallback = ns.Items.Line(e.id)
        local function show() if Page.Filter(clickName) then M.RefreshPage() end end
        M.Kit.Menu(card, function(_, root)
          root:CreateTitle(E(clickName))
          if e.short and canPost then
            root:CreateButton("Post requisition for " .. e.short, function()
              ns.Banker.Prefill(e.id, e.short)
              Page.Open("banker")
            end)
          end
          if not fallback then root:CreateButton("Show in search", show) end
        end)
      end })
  end
  if #entries > BAND then C.Line(ui, "and " .. (#entries - BAND) .. " more") end
end

local function refreshContents(frame, data)
  local C, ui = ns.Cards, uis[frame]
  local readable, why = ns.Scan.GuildBankReadable()
  local view = data.view
  local g = view.guild
  -- #195 1 (d178): the guild bank's gold leads the line: "Guild bank 800g · scanned 10m ago by Anya Dusk"
  local gold = view.gold and view.gold.guild
  local parts = {}
  local scan = g and ("scanned " .. C.Ago(data.now, g.scanned) .. " by " .. nameOf(data, g.by))
  if gold then
    parts[1] = "Guild bank " .. ns.Money(gold.money)
    parts[2] = scan
  elseif scan then
    parts[1] = "Guild bank " .. scan
  end
  if not readable then parts[#parts + 1] = why end
  ui.guild:SetText(table.concat(parts, " · "))
  local ids = {}
  for id in pairs(view.items) do ids[#ids + 1] = id end
  local query = textOf(ui.search)
  local searching = query:match("%S") ~= nil
  if searching then
    local found = {}
    for _, id in ipairs(ns.Items.Search(query:match("^%s*(.-)%s*$"), ids)) do
      if view.items[id] then found[#found + 1] = id end
    end
    ids = found
  end
  local tiles = {}
  for _, id in ipairs(ids) do
    local text, icon, _, quality = ns.Items.Line(id)
    tiles[#tiles + 1] = { id = id, text = E(text), icon = iconOf(icon) or ns.Cards.QMARK, quality = quality }
  end
  table.sort(tiles, function(a, b) if a.text ~= b.text then return a.text < b.text end return a.id < b.id end)
  local isLow = lowSet(view)
  -- #195 part 2 (d178: 4b, 5, 6): one section per guild bank tab, in tab order; a tile's line names every tab that
  -- holds the item ("Tab 1 40 · Tab 2 25"); a tab scanned more than LIMITS.oldTabDays ago is marked "(old)"
  local order = {}
  for tab in pairs(g and g.tabs or {}) do order[#order + 1] = tab end
  table.sort(order)
  -- "Tab N<sep>n" for every tab holding id but skip (#204: a tile's line names only the other tabs), and the oldest of
  -- those tabs' scans
  local function where(id, sep, skip)
    local out, oldest = {}, nil
    for _, h in ipairs(tabsHolding(view, id)) do
      if h.tab ~= skip then
        out[#out + 1] = "Tab " .. h.tab .. sep .. h.n
        if not oldest or h.scanned < oldest then oldest = h.scanned end
      end
    end
    return out, oldest
  end
  local oldAfter = (view.ctx.limits or ns.LIMITS).oldTabDays * 86400
  C.Begin(ui.cards)
  if hasMinimum(view) and M.Kit.Menu then lowBand(C, ui.cards, data) end
  -- every scanned tab draws its header, an empty one too; a search draws only the tabs holding a match
  local drawn = 0
  for _, tab in ipairs(order) do
    local gt = g.tabs[tab]
    local mine = {}
    for _, t in ipairs(tiles) do if gt.items[t.id] then mine[#mine + 1] = t end end
    if #mine > 0 or not searching then
      drawn = drawn + 1
      C.Section(ui.cards, "Tab " .. tab .. " · " .. #mine .. " · scanned " .. C.Ago(data.now, gt.scanned)
        .. ((data.now - gt.scanned > oldAfter) and " (old)" or ""))
      for _, t in ipairs(mine) do
        local it = view.items[t.id]
        local tip, oldest = where(t.id, ": ")
        local others = where(t.id, " ", tab)
        table.insert(tip, 1, t.text)
        tip[#tip + 1] = it.total .. " in the guild bank · scanned " .. C.Ago(data.now, oldest)
        C.Card(ui.cards, { kind = "tile", key = tab .. ":" .. t.id, item = t.id, icon = t.icon, count = gt.items[t.id],
          title = t.text, quality = t.quality, sub = #others > 0 and { table.concat(others, " · ") } or nil, tooltip = tip,
          pill = isLow[t.id] and { text = "low", tone = "red" } or nil })
      end
    end
  end
  if drawn == 0 then
    C.Line(ui.cards, g and "Nothing to show."
      or "No guild bank scan yet. It fills when a Banker, Officer or Guild Master opens the guild bank.")
  end
  C.End(ui.cards)
end

-- ---------- Requests ----------

local function pillOf(q)
  if not q.answer then return { text = "open", tone = "gold" } end
  if q.answer.verdict == "fulfilled" then return { text = "fulfilled", tone = "green" } end
  return { text = "declined", tone = "red" }
end

-- #195 part 3 (d178: 8): what the guild bank holds of id, for a request card's line: "guild bank has 65 · Tab 1, Tab 2"
-- (" · running low" when low), else "none in the guild bank"
function Page.StockLine(view, id)
  local it = view.items[id]
  if not it then return "none in the guild bank" end
  local tabs = {}
  for i, h in ipairs(tabsHolding(view, id)) do tabs[i] = "Tab " .. h.tab end
  local line = "guild bank has " .. it.total .. (#tabs > 0 and (" · " .. table.concat(tabs, ", ")) or "")
  return lowSet(view)[id] and (line .. " · running low") or line
end

local function requestCard(C, ui, data, q, quietCard)
  local text, icon, _, quality = ns.Items.Line(q.item)
  local note = (q.note and q.note ~= "") and (GOLD .. E(q.note) .. "|r") or "no note"
  local sub = { nameOf(data, q.member) .. " · " .. note }
  if q.answer and q.answer.reason and q.answer.reason ~= "" then sub[2] = "declined: " .. E(q.answer.reason)
  elseif not q.answer then sub[2] = Page.StockLine(data.view, q.item) end
  C.Card(ui, { kind = "plain", quiet = quietCard, item = q.item, icon = iconOf(icon) or C.QMARK, count = q.count,
    title = E(text),
    quality = quality, when = C.Ago(data.now, q.at), pill = pillOf(q), sub = sub })
end

-- #206 AC1 (o58): while 2 or more letters are typed (no link, no id), the kit's match menu under the Ask item box: the
-- guild bank's items first, then the other items the bank knows (candidates), each group by name, at most SUGGEST_MAX;
-- a pick puts the name in the box, where Items.Parse finds it among the same candidates. The cap keeps the menu under
-- the box short: Kit.Menu draws one row per entry, and a two-letter query can match most of the guild bank.
local SUGGEST_MAX = 12

local function closeSuggest(ui)
  M.Kit.CloseMenu(ui.menu)
  ui.menu = nil
end

local function suggest(ui, user)
  closeSuggest(ui)
  local query = textOf(ui.item):match("^%s*(.-)%s*$")
  local view = ui.viewOf()
  if not (user and view) or #query < 2 or query:find("|", 1, true) or query:match("^%d+$") then return end
  local groups = { {}, {} }
  for _, id in ipairs(ns.Items.Search(query, candidates(view))) do
    local name, icon = ns.Items.Cached(id)
    if name then
      local g = groups[view.items[id] and 1 or 2]
      g[#g + 1] = { text = E(name), icon = iconOf(icon), value = name }
    end
  end
  local entries = {}
  for _, g in ipairs(groups) do
    table.sort(g, function(a, b) return a.value < b.value end)
    for _, e in ipairs(g) do if #entries < SUGGEST_MAX then entries[#entries + 1] = e end end
  end
  ui.menu = M.Kit.MatchMenu(ui.item, entries, function(e) ui.item:SetText(e.value) end, "No matching item")
end

-- Page.ItemBox(parent, width, hint, viewOf) -> box: Cards.ItemBox, the shift-click target while focused, and the #206
-- suggestion menu under it (viewOf() answers the view the names come from); Requests and Investments (#211). Page.Parse(box, view)
-- -> id | nil, why reads it.
function Page.ItemBox(parent, width, hint, viewOf)
  local box = ns.Cards.ItemBox(parent, width, hint)
  local st = { viewOf = viewOf }
  st.item = box
  itemEntry(box)
  box:HookScript("OnTextChanged", function(_, user) M.Safe(suggest, st, user) end)
  box:HookScript("OnHide", function() M.Safe(closeSuggest, st) end)
  return box
end

function Page.Parse(box, view) return ns.Items.Parse(textOf(box), candidates(view)) end

local function buildRequests(frame)
  local ui = { cards = ns.Cards.List(frame, 60) }
  uis[frame] = ui
  ui.panel = ns.Cards.FormCard(ui.cards.form, "Ask the bank")
  ui.item = Page.ItemBox(ui.panel, 200, "Item: shift-click or name", function() return ui.data and ui.data.view end)
  ui.item:SetPoint("TOPLEFT", ui.panel, "TOPLEFT", 12, -30) -- 200: the hint on one line (#204)
  ui.count = ns.Cards.Box(ui.panel, 50, "Count")
  ui.count:SetPoint("LEFT", ui.item, "RIGHT", 8, 0)
  ui.note = ns.Cards.Box(ui.panel, 200, "Note (optional)")
  ui.note:SetPoint("LEFT", ui.count, "RIGHT", 8, 0)
  ui.ask = button(ui.panel, 64, "Ask")
  ui.ask:SetPoint("LEFT", ui.note, "RIGHT", 8, 0) -- d668
  ui.item.nextEditBox, ui.count.previousEditBox = ui.count, ui.item -- Tab order: Item, Count, Note
  ui.count.nextEditBox, ui.note.previousEditBox = ui.note, ui.count
  ui.ask:SetScript("OnClick", function()
    M.Safe(function()
      local id, why = Page.Parse(ui.item, ui.data and ui.data.view)
      if not id then GuildSync.Say(why) return end
      act("ask", { item = id, count = tonumber(textOf(ui.count)), note = textOf(ui.note) })
    end)
  end)
end

-- #206 AC3: an answered request is one log line: "<member> asked <count> <item> · <verdict> by <answerer> · <ago>",
-- then " · <reason>" when declined with one; newest answer first, at most LOG_MAX
local LOG_MAX = 10

local function logLine(data, q)
  local a = q.answer
  local line = nameOf(data, q.member) .. " asked " .. q.count .. " " .. E((ns.Items.Line(q.item))) .. " · " .. a.verdict
    .. " by " .. nameOf(data, a.by) .. " · " .. ns.Cards.Ago(data.now, a.when)
  if a.reason and a.reason ~= "" then line = line .. " · " .. E(a.reason) end
  return line
end

local function refreshRequests(frame, data)
  local C, ui = ns.Cards, uis[frame]
  ui.data = data
  C.Begin(ui.cards)
  local answered = {}
  for _, q in ipairs(data.view.requests) do
    if q.answer then answered[#answered + 1] = q else requestCard(C, ui.cards, data, q, false) end
  end
  if #data.view.requests == 0 then C.Line(ui.cards, "No requests.") end
  table.sort(answered, function(a, b)
    if a.answer.when ~= b.answer.when then return a.answer.when > b.answer.when end
    return a.at > b.at
  end)
  if #answered > 0 then C.Section(ui.cards, "Answered") end
  for i = 1, math.min(LOG_MAX, #answered) do C.Line(ui.cards, logLine(data, answered[i])) end
  C.End(ui.cards)
end

-- ---------- Mine ----------

local SEND = { pending = "waiting for the bank", received = "received", cancelled = "cancelled" }

local function buildMine(frame) uis[frame] = { cards = ns.Cards.List(frame, 0) } end

local function refreshMine(frame, data)
  local C, ui = ns.Cards, uis[frame].cards
  C.Begin(ui)
  local me = data.who.key
  local pl, se, rq = {}, {}, {}
  for _, req in ipairs(data.view.reqs) do
    if req.pledges[me] then pl[#pl + 1] = req end
    if req.sends[me] then se[#se + 1] = req end
  end
  for _, q in ipairs(data.view.requests) do if q.member == me then rq[#rq + 1] = q end end
  if #pl > 0 then
    C.Section(ui, "Your pledges")
    for _, req in ipairs(pl) do
      local p = req.pledges[me]
      local text, icon, _, quality = ns.Items.Line(req.item)
      local spec = { key = req.id, item = req.item, icon = iconOf(icon), count = p.amount,
        title = E(text), quality = quality,
        when = C.Ago(data.now, p.at), sub = { "pledged " .. p.amount .. " for " .. GOLD .. E(req.why) .. "|r" } }
      if req.status == "open" then
        spec.kind = "strip"
        spec.strip = { label = "Mail it to a bank character, then:", buttons = {
          { "I sent it", function() act("sent", { id = req.id, amount = p.amount }) end, 76 },
          { "Withdraw", function() act("pledge", { id = req.id, amount = 0 }) end, 72 } } }
      else
        spec.kind, spec.quiet, spec.pill = "plain", true, { text = "closed", tone = "grey" }
      end
      C.Card(ui, spec)
    end
  end
  if #se > 0 then
    C.Section(ui, "Your sends")
    for _, req in ipairs(se) do
      local s = req.sends[me]
      local text, icon, _, quality = ns.Items.Line(req.item)
      C.Card(ui, { kind = "plain", key = req.id, item = req.item, quiet = s.status ~= "pending",
        icon = iconOf(icon), count = s.amount,
        title = E(text), quality = quality, when = C.Ago(data.now, s.at),
        pill = { text = SEND[s.status] or s.status, tone = s.status == "received" and "green" or s.status == "cancelled" and "red" or "gold" },
        sub = { "sent " .. s.amount .. " for " .. E(req.why) } })
    end
  end
  if #rq > 0 then
    C.Section(ui, "Your requests")
    for _, q in ipairs(rq) do requestCard(C, ui, data, q, q.answer ~= nil) end
  end
  if #pl + #se + #rq == 0 then C.Line(ui, "Nothing of yours yet.") end
  C.End(ui)
end

local always = function() return true end
table.insert(ns.TABS, 1, { id = "contents", label = "Guild bank", build = buildContents, refresh = refreshContents,
  shown = always })
table.insert(ns.TABS, 2, { id = "requisitions", label = "Requisitions", build = buildReqs, refresh = refreshReqs,
  shown = always })
table.insert(ns.TABS, 3, { id = "requests", label = "Requests", build = buildRequests, refresh = refreshRequests,
  shown = always })
table.insert(ns.TABS, 4, { id = "mine", label = "Mine", build = buildMine, refresh = refreshMine, shown = always })

-- ---------- the page: tab bar, wait line, tabs ----------

local function choose(page, id)
  uis[page].current = id
  M.RefreshPage()
end

-- d781 (V1), issue #149: the hub's last-heard line (GuildSync.Comm.LastHeard, the Notice Board's wording) over the
-- officer domains: while no officer record arrived from another client this session, the newest rev held (a rev is
-- minted from the write time); nil once one arrived, with no officer record held, in the demo and below API 12.
local OFFICER_DOMAINS = { "bank", "bank_q", "bank_a" }
local function staleLine(data)
  if data.isDemo or not GuildSync.Comm.LastHeard then return nil end
  local newest
  for _, dom in ipairs(OFFICER_DOMAINS) do
    local h = GuildSync.Comm.LastHeard(dom)
    if h.heardThisSession then return nil end
    if type(h.rev) == "number" and (newest == nil or h.rev > newest) then newest = h.rev end
  end
  if not newest then return nil end
  return "No officer heard this session; last officer update " .. ns.Cards.Ago(data.now, newest) .. "."
end

-- M.Kit.Tabs over every ns.TABS entry (all loaded by now), else 0.1's buttons; one holder per tab under the 32-tall
-- tab row (d667); the page's width drives every list's (d537).
local built -- the page Page.Build made last, for Page.Open

function Page.Build(page)
  local ui = { holders = {} }
  uis[page] = ui
  built = page
  local entries = {}
  for i, entry in ipairs(ns.TABS) do entries[i] = { key = entry.id, text = entry.label } end
  ui.tabs = M.Kit.Tabs(page, entries, function(key) M.Safe(choose, page, key) end)
  if not ui.tabs then
    ui.buttons = {}
    for _, entry in ipairs(ns.TABS) do
      local id = entry.id
      local b = button(page, TAB_W, entry.label)
      b:SetScript("OnClick", function() M.Safe(choose, page, id) end)
      ui.buttons[id] = b
    end
  end
  ui.wait = label(page)
  ui.wait:SetJustifyH("RIGHT")
  ns.Cards.Grey(ui.wait)
  ui.wait:SetPoint("TOPRIGHT", page, "TOPRIGHT", -8, -10)
  for _, entry in ipairs(ns.TABS) do
    local holder = CreateFrame("Frame", nil, page)
    holder:SetPoint("TOPLEFT", page, "TOPLEFT", 0, HOLDER_Y)
    holder:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 0, 0)
    holder:Hide()
    ui.holders[entry.id] = holder
    M.Safe(entry.build, holder)
  end
  ns.Items.HookInsert()
  page:HookScript("OnSizeChanged", function(_, w) -- a hook: the hub's own OnSizeChanged on its frame still runs
    M.Safe(function() if ns.Cards.Resize(w) then M.RefreshPage() end end)
  end)
end

-- Page.Open(id): choose tab id on the built page and redraw (V4 jump); nothing before the page is built.
function Page.Open(id)
  if built then choose(built, id) end
end

-- Page.Filter(text): the Contents search box holds text (a search row's click, s6); nil before the page is built.
function Page.Filter(text)
  local holder = built and uis[built].holders.contents
  local ui = holder and uis[holder]
  if not (ui and ui.search) then return nil end
  ui.search:SetText(text)
  return true
end

function Page.Refresh(page)
  local ui = uis[page]
  if not ui then return end
  -- #204: the lists follow the page's width on every redraw; the page is sized before the Bank builds, so
  -- OnSizeChanged alone never fires until the window is resized
  ns.Cards.Resize(page:GetWidth())
  local data = ns.Data(serverNow())
  local wait = data.wait or staleLine(data) -- the rank-names wait wins (d781)
  if wait then ui.wait:SetText(wait) ui.wait:Show() else ui.wait:SetText("") ui.wait:Hide() end
  local x, shown = 0, {}
  for _, entry in ipairs(ns.TABS) do
    local b = ui.tabs and ui.tabs[entry.id] or ui.buttons[entry.id]
    if entry.shown(data) then
      shown[entry.id] = true
      if ui.buttons then
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", page, "TOPLEFT", LEFT + x, -4)
        x = x + TAB_W + 4
      end
      b:Show()
    else
      b:Hide()
    end
  end
  local tabs = ui.tabs -- Banker is last (#195 3c), so a hidden Banker leaves no gap
  if not (ui.current and shown[ui.current]) then ui.current = ns.TABS[1].id end
  if tabs then tabs:Select(ui.current) end
  for _, entry in ipairs(ns.TABS) do
    local holder = ui.holders[entry.id]
    local b = ui.buttons and ui.buttons[entry.id]
    if entry.id == ui.current then
      holder:Show()
      if b then b:LockHighlight() end
      entry.refresh(holder, data)
    else
      holder:Hide()
      if b then b:UnlockHighlight() end
    end
  end
end
