local _, ns = ...
if not ns.M then return end

-- The Ready check section of the Tonight tab (S9 L2; wave 4), drawn by ns.DrawReady(card, ev, layout, top, events) from
-- ns.ReadyState() (or the demo state): the raid leader's table of the raiders who are not ready and a raider's own
-- read with Check my buffs (mock s4r2-2). The leader view shows for the role recorded at the check or a live leader or
-- assistant (d1244); Ask again and Missing to raid chat follow the live answer only, checked again at click. This file
-- sends nothing and says nothing in chat: Missing to raid chat only fills the chat box (ns.OpenChat). Every name goes
-- through ns.Escape; colours are set with SetTextColor, never as an inline code. The pane is built on the first draw,
-- on card.body.

local M = ns.M
local K = M.Kit
local C, T = K.Tokens.colour, K.Tokens.text -- a text role is read in a function only (made on the first read)
local call = M.Compat.call
local Plain = GuildSync.Compat.Plain
local ID = "raids_r"
local SB, ROW_H = 22, 14 -- the scrollbar's room on the right; one table row
local GREEN = C.green
local CATS = ns.ReadyRules.CATS
local LABEL = { flask = "Flask", elixir = "Elixirs", food = "Food", world = "World buffs" }
local HEADS = { "Name", "Flask", "Elixirs", "Food", "World", "Fire res", "Ver", "Dur", "Reag" }
-- Flask, Elixirs, Food, World, Fire res, then the raid check (#267): addon version, lowest durability, reagents; the
-- name column takes the rest. The raid check's three columns show only while the name keeps NAMEMIN; in a narrower
-- pane they go and the row's hover carries them.
local COLW = { 44, 50, 40, 44, 50, 44, 28, 22 }
local BUFFCOLS, NAMEMIN = 5, 60
local RED = C.red
local NO_ANSWER = "no answer (offline or out of range)"
local ROLE_WHY = ns.Text.LEADS
local NOBODY_WHY = "Nobody is missing anything."
local ASKED = "the raid's addons were asked for their reads again."
local PARTY_ASK = "the raid's addon reports are asked in a raid only."
local HOLD_WHY = "You asked a moment ago: wait a few seconds."
local HOVER = "Hover a cell for the buff names."
local NOTE = "Sent only at your raid leader's ready check, out of combat, over the guild channel. Nothing shows in chat; it reads your own buffs, no one else's."
local CHECK_SIDE = "Reads your own buffs again; sends nothing."
local DEMO_LINE = ns.Text.DEMO
local HIDES = { combat = "combat", secret = "the game hides your buffs here" }
local SCAN_WHY = { combat = "combat", secret = "the game hides auras here" } -- st.scanWhy (#178)

local lastAsk -- when Ask again last asked, this session only (f17)

local function esc(s) return ns.Escape(tostring(s or "")) end
local function color(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local function now() return tonumber(Plain(call("GetServerTime"))) or 0 end
local function demo() return ns.DemoData and ns.DemoData() or nil end

local function at(f, x, y, point)
  f:ClearAllPoints()
  f:SetPoint(point or "TOPLEFT", x, y)
end

-- GameTooltip and RAID_CLASS_COLORS are FrameXML (not in the API dataset): read guarded, as RaidView and Signups do.
local function tooltip() return type(GameTooltip) == "table" and GameTooltip or nil end

local function hideTip()
  local tip = tooltip()
  if tip then tip:Hide() end
end

local function classColor(fs, name)
  local r = ns.Member(name)
  local all = type(RAID_CLASS_COLORS) == "table" and RAID_CLASS_COLORS or nil
  local cc = all and r and r.class and all[r.class]
  if type(cc) == "table" and cc.r then fs:SetTextColor(cc.r, cc.g, cc.b) else color(fs, ns.WHITE) end
end

-- In a raid and the raid leader or an assistant now (a plain true).
local function live()
  if call("UnitInRaid", "player") == nil then return false end
  return call("UnitIsGroupLeader", "player") == true or call("UnitIsGroupAssistant", "player") == true
end

-- The state the tab draws: the demo state while demo is on, else the module's.
local function current()
  local d = demo()
  if d then
    local r = type(d.ready) == "table" and d.ready or {}
    -- d174: in combat the demo shows the variant where the leader's raid scan could not run
    if type(r.combat) == "table" and call("InCombatLockdown") == true then r = r.combat end
    return r, true
  end
  return ns.ReadyState(), false
end

local function chatText()
  local st = current()
  return ns.ReadyRules.ChatLine(ns.ReadyRules.Missing(st.rows or {}, ns.ReadyOptions()))
end

local function askWhy()
  if demo() then return nil end
  if not live() then return ROLE_WHY end
  if lastAsk and now() - lastAsk < ns.ReadyRules.ASKHOLD then return HOLD_WHY end
  return nil
end

-- Ask again, past askWhy: asks, answers the line it shows (nil when asked). A shared sentence (ns.Text) is shown as it
-- is; a reason word gets the "Not asked" frame. Shared with the /gsraids ready word (ns.RunReady).
local function askNow()
  local why = ns.ReadyAsk()
  if why == nil then lastAsk = now() end
  if why then why = tostring(why) end
  return why and (why:find("%.$") and why or ("Not asked: " .. why .. ".")) or nil
end

-- The game's own ready check (#295), from a leader (or in a raid an assistant) of a raid or party, through the block
-- guard: the first half of the /gsraids ready line.
local function startLine()
  local started = ns.GroupTry("C_PartyInfo.DoReadyCheck")
  if started == true then return "Ready check started" end
  if started == false then return "The game's ready check did not start here (start it by hand)" end
  return "The game blocked " .. started .. " (start the ready check by hand)"
end

-- Ask again, whole: its refusals (demo, who may, asked a moment ago), then the ask; the line for the bar, nil when it
-- went out. check (the /gsraids ready word, #295): the game's own ready check goes first, and the line carries both
-- outcomes. In a party only that check runs, for its leader: the addons' reads are asked in a raid only.
local function runAsk(check)
  if demo() then return DEMO_LINE end
  local kind = check and ns.GroupKind()
  if check and kind ~= "raid" then
    if kind ~= "party" then return ns.Text.NO_GROUP end
    if call("UnitIsGroupLeader", "player") ~= true then return ns.Text.LEADER end
    return startLine() .. "; " .. PARTY_ASK
  end
  local why = askWhy()
  if why then return why end
  local start = check and startLine()
  local line = askNow()
  if not check then return line end
  return start .. "; " .. (line or ASKED)
end

-- /gsraids ready: Ask again plus the game's ready check, in one go.
function ns.RunReady() return runAsk(true) end

local function chatWhy()
  if demo() then return nil end
  if not live() then return ROLE_WHY end
  if not chatText() then return NOBODY_WHY end
  return nil
end

local function redraw()
  local ui = ns.UI()
  if ui then ns.RefreshPage(ui.page) end
end

local function label(parent, font, c)
  local fs = ns.Label(parent, font or T.highlightSmall)
  if c then color(fs, c) end
  return fs
end

-- Places fs at (x, -y) with width w and text; answers y under it.
local function place(fs, x, y, w, text, c)
  at(fs, x, -y)
  fs:SetWidth(w)
  fs:SetText(text)
  if c then color(fs, c) end
  fs:Show()
  return y + (tonumber(fs:GetStringHeight()) or ROW_H)
end

local function button(parent, text, w, why, click)
  local b = K.Button(parent, text, w)
  if b.SetMotionScriptsWhileDisabled then b:SetMotionScriptsWhileDisabled(true) end
  b:SetScript("OnEnter", function(self)
    M.Safe(function()
      local reason = why and why()
      local tip = reason and tooltip()
      if not tip then return end
      tip:SetOwner(self, "ANCHOR_RIGHT")
      tip:SetText(reason)
      tip:Show()
    end)
  end)
  b:SetScript("OnLeave", hideTip)
  b:SetScript("OnClick", function() M.Safe(click) end)
  return b
end

-- The buff names of a list of ids, ", " between them; "" for none.
local function names(ids)
  local out = {}
  for _, id in ipairs(type(ids) == "table" and ids or {}) do
    local row = ns.ReadyData[id]
    out[#out + 1] = esc(row and row.name or id)
  end
  return table.concat(out, ", ")
end

local function rowEnter(self)
  M.Safe(function()
    local tip, row = tooltip(), self.row
    if not (tip and row) then return end
    tip:SetOwner(self, "ANCHOR_RIGHT")
    tip:SetText(esc(row.name))
    if row.report then
      for _, cat in ipairs(CATS) do
        local list = names(row.report[cat])
        tip:AddLine(LABEL[cat] .. ": " .. (list ~= "" and list or "none"))
      end
    end
    local m = rawget(self, "marks") -- the raid check, its columns shown or not (#267); rawget: unset is nil
    if type(m) == "table" then
      tip:AddLine("Addon: " .. esc(m.ver) .. (m.dur ~= "" and (", durability " .. esc(m.dur)) or "")
        .. (m.reag ~= "" and (", reagents " .. esc(m.reag)) or ""))
    end
    tip:Show()
  end)
end

local function build(card)
  local V = { rows = {}, own = {} }
  card.readyView = V
  V.pane = CreateFrame("Frame", nil, card.body)
  V.result = label(V.pane, nil, ns.GREY)
  -- the leader's table
  V.lead = CreateFrame("Frame", nil, V.pane)
  V.lead:SetAllPoints(V.pane)
  V.head = label(V.lead, nil, ns.GREY)
  V.leadGate = label(V.lead, nil, ns.ORANGE)
  V.hidden = label(V.lead, nil, ns.GREY)
  V.heads = {}
  for i, h in ipairs(HEADS) do
    V.heads[i] = label(V.lead, T.small)
    V.heads[i]:SetText(h)
    V.heads[i]:SetWordWrap(false)
  end
  V.rule = V.lead:CreateTexture(nil, "ARTWORK")
  V.rule:SetColorTexture(C.cardAccent[1], C.cardAccent[2], C.cardAccent[3], C.cardAccent[4])
  V.scroll, V.child = ns.ScrollArea(V.lead)
  V.hover = label(V.lead, nil, ns.GREY)
  V.summary = label(V.lead, nil, ns.WHITE)
  V.chat = button(V.lead, "Missing to raid chat", 160, chatWhy, function()
    if demo() then V.barText = DEMO_LINE return redraw() end
    if chatWhy() then return end
    local text = chatText()
    if ns.OpenChat(text) then V.barText = nil
    else V.barText = "copy this into raid chat: " .. (string.gsub(text, "^/raid ", "")) end
    redraw()
  end)
  V.ask = button(V.lead, "Ask again", 90, askWhy, function()
    V.barText = runAsk(false)
    redraw()
  end)
  -- the raider's own read
  V.mine = CreateFrame("Frame", nil, V.pane)
  V.mine:SetAllPoints(V.pane)
  V.ownHead = label(V.mine, nil, ns.GREY)
  V.ownGate = label(V.mine, nil, ns.ORANGE)
  V.cannot = label(V.mine, nil, ns.ORANGE)
  for i = 1, 5 do V.own[i] = { lab = label(V.mine, T.small), val = label(V.mine) } end
  V.note = label(V.mine, nil, ns.GREY)
  V.check = button(V.mine, "Check my buffs", 130, nil, function()
    if demo() then V.barText = DEMO_LINE return redraw() end
    ns.ReadyCheckMine()
    redraw()
  end)
  V.side = label(V.mine, nil, ns.GREY)
  return V
end

-- The i-th table row (made on first use): a frame in the scroll child, its hover, and one cell per column.
local function tableRow(V, i)
  local r = V.rows[i]
  if r then return r end
  r = CreateFrame("Frame", nil, V.child)
  r:EnableMouse(true)
  r:SetScript("OnEnter", rowEnter)
  r:SetScript("OnLeave", hideTip)
  r.cells = {}
  for k = 1, #HEADS do
    r.cells[k] = label(r)
    r.cells[k]:SetWordWrap(false)
  end
  V.rows[i] = r
  return r
end

-- The header's "Your", "<Leader>'s", or "The" with no recorded leader (f6706).
local function whose(st)
  local me = ns.MyKey()
  local name = st.leaderName or (type(st.leader) == "table" and st.leader.name) or nil
  if me and (st.checkLeader == me or (name and ns.Key(name) == me)) then return "Your" end
  if not name then return "The" end
  return esc(name) .. "'s"
end

local function gateLine()
  if call("UnitInRaid", "player") == nil or type(M.Comm.Gate) ~= "function" then return nil end
  local open, why = M.Comm.Gate(ID)
  if open ~= false then return nil end
  return "The game holds addon messages here (" .. esc(why or "?") .. "): no report is sent."
end

local function cell(fs, x, w, text, c)
  at(fs, x, -1)
  fs:SetWidth(w)
  fs:SetText(text)
  color(fs, c)
  fs:Show()
end

-- The columns' left edges for a table cw wide: xs[1] the name, xs[i + 1] column i; and whether the raid check's
-- columns fit (#267). Without them xs stops at the buff columns and xs[7] is cw.
local function columns(cw)
  local total = 0
  for _, w in ipairs(COLW) do total = total + w end
  local n = (cw - total - 4 >= NAMEMIN) and #COLW or BUFFCOLS
  local xs, x = {}, cw
  for i = n, 1, -1 do x = x - COLW[i]; xs[i + 1] = x end
  xs[1] = 4
  if n == BUFFCOLS then xs[BUFFCOLS + 2] = cw end
  return xs, n > BUFFCOLS
end

local function drawRows(V, st, rows, opts, mark, cw)
  local xs, fits = columns(cw)
  for i, row in ipairs(rows) do
    local r = tableRow(V, i)
    at(r, 0, -((i - 1) * ROW_H))
    r:SetSize(cw, ROW_H)
    r.row = row
    r:Show()
    for _, fs in ipairs(r.cells) do fs:Hide() end
    cell(r.cells[1], xs[1], xs[2] - xs[1] - 4, esc(row.name), ns.WHITE)
    classColor(r.cells[1], row.name)
    local rep = row.report
    -- the raid check (#267): grey, red for a mark (ReadyRules.Marks)
    local m = ns.ReadyRules.Marks(row, st.mine)
    r.marks = m
    if fits then
      cell(r.cells[7], xs[7], COLW[6], esc(m.ver), m.verRed and RED or ns.GREY)
      cell(r.cells[8], xs[8], COLW[7], esc(m.dur), m.durRed and RED or ns.GREY)
      cell(r.cells[9], xs[9], COLW[8], esc(m.reag), m.reagRed and RED or ns.GREY)
    end
    local wide = xs[7] - xs[2] - 4 -- a line over the buff columns, up to the raid check's
    if row.cannot then
      cell(r.cells[2], xs[2], wide, "cannot read" .. (st.why and (" (" .. esc(st.why) .. ")") or ""), ns.GREY)
    elseif not rep then
      cell(r.cells[2], xs[2], wide, NO_ANSWER, ns.GREY)
    else
      local function n(cat) return #(type(rep[cat]) == "table" and rep[cat] or {}) end
      -- white when the row has it, orange when it lacks a counted category
      local function tint(cat) return (n(cat) == 0 and opts[cat]) and ns.ORANGE or ns.WHITE end
      cell(r.cells[2], xs[2], COLW[1], n("flask") > 0 and "yes" or "no", tint("flask"))
      cell(r.cells[3], xs[3], COLW[2], n("elixir") > 0 and tostring(n("elixir")) or "no", tint("elixir"))
      cell(r.cells[4], xs[4], COLW[3], n("food") > 0 and "yes" or "no", tint("food"))
      cell(r.cells[5], xs[5], COLW[4], tostring(n("world")), tint("world"))
      local fire = tonumber(rep.fire)
      if row.scanned or not fire then -- read from the raid (#178): no fire resistance, so no mark
        cell(r.cells[6], xs[6], COLW[5], "?", ns.GREY)
      else
        cell(r.cells[6], xs[6], COLW[5], tostring(fire), (mark > 0 and fire >= mark) and GREEN or ns.GREY)
      end
    end
  end
  for i = #rows + 1, #V.rows do V.rows[i]:Hide() end
  return xs, fits
end

-- The leader's view in a pane paneH high: the head line with the count line ("n ready, n missing something"), the
-- table of the raiders who are not ready (R.Lacking: missing something, no answer, not read), and at the pane's
-- bottom the summary over the two buttons. Nobody to list: no column heads and no table.
local function drawLeader(V, st, isDemo, IW, barRel)
  local rows = st.rows or {}
  local opts = ns.ReadyOptions()
  local mark = (isDemo and tonumber(st.mark)) or opts.fire
  local y = 2
  local heard = tonumber(st.heard) or 0
  local hidden = not isDemo and type(st.roster) ~= "table"
  local lacking, counts = ns.ReadyRules.Lacking(rows, opts, st.mine)
  local text
  if not st.checkAt then
    text = "No ready check yet. Start one from the raid frame; the answers show here."
  else
    text = whose(st) .. " ready check at " .. ns.When("%H:%M", st.checkAt) .. " ("
      .. math.max(0, math.floor((now() - st.checkAt) / 60)) .. " min ago)"
    if hidden then
      text = text .. "."
    else
      -- names Ready.lua dropped for not being on the roster (24.name-key)
      local drop = st.dropped and tonumber(st.dropped.roster) or 0
      text = text .. ": " .. ns.ReadyRules.CountLine(counts)
        .. (drop > 0 and (", " .. drop .. " not on the roster") or "") .. "."
      -- the leader's raid scan could not run (#178): only addon answers count
      if st.scanWhy then text = text .. " Raid buffs not read (" .. esc(SCAN_WHY[st.scanWhy] or st.scanWhy) .. ")." end
    end
  end
  y = place(V.head, 4, y, IW - 8, text) + 4
  V.leadGate:Hide()
  local gate = not isDemo and gateLine()
  if gate then y = place(V.leadGate, 4, y, IW - 8, gate) + 4 end
  V.hidden:Hide()
  -- the bar: the buttons at barRel + 2, the summary over them, the result or the hover note over that
  at(V.chat, 0, -(barRel + 2), "TOPRIGHT")
  V.ask:ClearAllPoints()
  V.ask:SetPoint("TOPRIGHT", V.chat, "TOPLEFT", -6, 0)
  V.ask:SetEnabled(askWhy() == nil)
  V.chat:SetEnabled(chatWhy() == nil)
  local known = st.checkAt and not hidden
  local table_ = known and #lacking > 0
  for _, h in ipairs(V.heads) do h:SetShown(table_) end
  V.rule:SetShown(table_)
  V.scroll:SetShown(table_)
  V.summary:Hide()
  V.hover:Hide()
  if not known then
    if st.checkAt then
      place(V.hidden, 4, y, IW - 8, "The game hid the raid's names here: " .. heard
        .. (heard == 1 and " report heard from guild members." or " reports heard from guild members."))
    end
    if V.barText then place(V.hover, 4, y + 20, IW - 8, V.barText, ns.GREY) end
    return
  end
  local cw = IW - SB
  local missing = ns.ReadyRules.Missing(rows, opts)
  local summary = ns.ReadyRules.Summary(missing) or NOBODY_WHY
  local sumH = place(V.summary, 4, 0, IW - 8, summary)
  local sumY = barRel - 6 - sumH
  V.summary:ClearAllPoints()
  V.summary:SetPoint("TOPLEFT", 4, -sumY)
  if not table_ then
    if V.barText then place(V.hover, 4, y, IW - 8, V.barText, ns.GREY) end
    return
  end
  local xs, fits = drawRows(V, st, lacking, opts, mark, cw)
  for i, h in ipairs(V.heads) do
    if xs[i] and (fits or i <= BUFFCOLS + 1) then
      at(h, xs[i], -y)
      h:SetWidth(i == 1 and (xs[2] - xs[1] - 4) or COLW[i - 1])
    else
      h:Hide()
    end
  end
  y = y + ROW_H + 2
  at(V.rule, 2, -y)
  V.rule:SetSize(IW - 4, 1)
  y = y + 3
  -- the note line: the result of the last click, else how many rows are below the fold and the hover hint. Without a
  -- result the note goes when fewer than two rows would fit over it (a short section under ticket 57's slot).
  local noteH = place(V.hover, 4, 0, IW - 8, V.barText or HOVER, ns.GREY)
  local noteY = sumY - 2 - noteH
  local h = math.max(ROW_H, noteY - 2 - y)
  local more = #lacking - math.floor(h / ROW_H)
  if not V.barText and more > 0 then
    noteH = place(V.hover, 4, 0, IW - 8, "+" .. more .. " more (scroll). " .. HOVER)
    noteY = sumY - 2 - noteH
    h = math.max(ROW_H, noteY - 2 - y)
  end
  if not V.barText and h < 2 * ROW_H then
    V.hover:Hide()
    h = math.max(ROW_H, sumY - 2 - y)
  else
    V.hover:ClearAllPoints()
    V.hover:SetPoint("TOPLEFT", 4, -noteY)
  end
  V.scroll:ClearAllPoints()
  V.scroll:SetPoint("TOPLEFT", V.lead, "TOPLEFT", 0, -y)
  V.scroll:SetSize(cw, h)
  V.child:SetWidth(cw)
  V.child:SetHeight(math.max(10, #lacking * ROW_H))
end

local function drawRaider(V, st, isDemo, IW, paneH)
  local own, y = st.own, 2
  local text
  local when = ns.When("%H:%M", st.ownAt or st.checkAt or 0)
  if st.ownBy == "check" then
    text = own and ("Check my buffs at " .. when .. " read this (not sent):") or ("Check my buffs at " .. when .. ":")
  elseif st.checkAt then
    text = whose(st) .. " ready check at " .. ns.When("%H:%M", st.checkAt) .. ". "
      .. (not own and "Your client could not read your buffs:"
        or (st.sentWhy and ("Your client read this (not sent: " .. esc(st.sentWhy) .. "):"))
        or "Your client answered with this:")
  else
    text = "No ready check yet. Check my buffs shows what your client would answer."
  end
  y = place(V.ownHead, 4, y, IW - 8, text) + 6
  V.ownGate:Hide()
  local gate = not isDemo and gateLine()
  if gate then y = place(V.ownGate, 4, y, IW - 8, gate) + 6 end
  V.cannot:Hide()
  for _, l in ipairs(V.own) do l.lab:Hide() l.val:Hide() end
  if own then
    local opts = ns.ReadyOptions()
    for i, cat in ipairs(CATS) do
      local l, list = V.own[i], names(own[cat])
      place(l.lab, 4, y, 100, LABEL[cat])
      y = math.max(y + ROW_H, place(l.val, 110, y, IW - 114, list ~= "" and list or "none",
        (list == "" and opts[cat]) and ns.ORANGE or ns.WHITE)) + 4
    end
    place(V.own[5].lab, 4, y, 100, "Fire resistance")
    y = place(V.own[5].val, 110, y, IW - 114, tostring(tonumber(own.fire) or 0), ns.WHITE) + 6
  elseif st.why then
    y = place(V.cannot, 4, y, IW - 8, "Cannot read now (" .. esc(HIDES[st.why] or st.why) .. ").") + 6
  end
  -- the note goes when it and the button would not fit in the pane (a short section under ticket 57's slot)
  local noteEnd = place(V.note, 4, y, IW - 8, NOTE)
  if noteEnd + 6 + 24 > paneH then V.note:Hide() else y = noteEnd + 6 end
  at(V.check, 4, -y)
  V.side:ClearAllPoints()
  V.side:SetPoint("LEFT", V.check, "RIGHT", 8, 0)
  V.side:SetWidth(IW - 146)
  V.side:SetText(CHECK_SIDE)
  V.result:Hide()
  if V.barText then place(V.result, 4, y + 28, IW - 8, V.barText, ns.GREY) end
end

-- The room the section keeps on the Tonight tab (ns.ReadyRoom), by what it draws: the raider's own read, the leader's
-- view before the first check (the head line, a result line and the buttons), the leader's table.
local ROOM_MINE, ROOM_FIRST, ROOM_TABLE = 190, 100, 128

-- Whether the leader's view draws: an officer in demo, else the role recorded at the check or a live lead or assist.
local function leaderView(st, isDemo)
  if isDemo then
    local me = ns.MyKey()
    return (me and ns.IsOfficer(me)) and true or false
  end
  return st.role == "leader" or live()
end

-- The least height the section needs now; RaidView.lua gives ticket 57's slot the rest of the Tonight tab. Before the
-- first check the leader's view is short, unless the gate line shows too.
function ns.ReadyRoom()
  local st, isDemo = current()
  if not leaderView(st, isDemo) then return ROOM_MINE end
  if not st.checkAt and (isDemo or not gateLine()) then return ROOM_FIRST end
  return ROOM_TABLE
end

-- The Ready check's state in a few words, for step 3 of ticket 57's strip: the count line ("27 ready, 4 missing
-- something"), "no ready check yet", or the reports heard while the game hides the raid's names; nil for a player
-- without the leader's view. Raw text: the caller escapes it.
function ns.ReadyStep()
  local st, isDemo = current()
  if not leaderView(st, isDemo) then return nil end
  if not st.checkAt then return "no ready check yet" end
  if not isDemo and type(st.roster) ~= "table" then
    local heard = tonumber(st.heard) or 0
    return heard .. (heard == 1 and " report heard" or " reports heard")
  end
  local _, counts = ns.ReadyRules.Lacking(st.rows or {}, ns.ReadyOptions(), st.mine)
  return ns.ReadyRules.CountLine(counts)
end

-- ev nil hides the pane, its rows and its buttons (every tab but Tonight, the empty state). The pane runs from top
-- (under the tabs, or under ticket 57's slot) to 6 above the card's bottom, with the leader's buttons at its bottom.
function ns.DrawReady(card, ev, layout, top, events)
  local V = rawget(card, "readyView") or build(card)
  if not ev then
    V.pane:Hide()
    return
  end
  local L = layout or ns.Layout()
  local IW = L.viewW - 24
  top = top or 0
  local paneH = math.max(1, L.cardH - 6 - top)
  local barRel = paneH - 26
  at(V.pane, 12, -top)
  V.pane:SetSize(IW, paneH)
  V.pane:Show()
  if V.key ~= ev.key then
    V.key, V.barText = ev.key, nil
    V.scroll:SetVerticalScroll(0)
  end
  local st, isDemo = current()
  local leader = leaderView(st, isDemo)
  V.lead:SetShown(leader)
  V.mine:SetShown(not leader)
  V.result:Hide()
  if leader then drawLeader(V, st, isDemo, IW, barRel) else drawRaider(V, st, isDemo, IW, paneH) end
end
