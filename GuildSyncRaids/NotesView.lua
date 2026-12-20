local _, ns = ...
if not ns.M then return end

-- The Notes tab of the chosen raid, the "You tonight" jobs cell and the officers' "notes" card (ticket 61, N1 to N6).
-- Exports ns.ShowNotes, ns.YouJobs, ns.DrawNotes and ns.Cards.notes. ns.ShowNotes and
-- ns.DrawNotes(card, ev, layout, top, view) are called by RaidView.lua (the ns.DrawPulls shape: built once on the
-- card, everything hidden, then laid out in one scroll child); ns.YouJobs answers plain text that RaidView escapes.
-- Every text from another player goes through ns.Escape here.
-- The officer's editor (N3) sits on the tab and on the card (one shared boss pane: the boss editor with its jobs and
-- holder menu, Add boss, Move, the draft lines; the card adds the raid form, the orphan line and Save again as me):
-- every edit control shows only for an officer, every click runs through edit() and redraws the page at once (also in
-- combat); a data-driven redraw waits for the store's changed(). An open editor's boxes are never hidden or
-- overwritten by a redraw while it is open. Writes go through the store: ns.NotesSave, ns.NotesDraftSave,
-- ns.NotesDraftDiscard, ns.NotesKeepDraft, ns.NotesDeleteStrays and ns.NotesSaveAgain. The one game function this file
-- calls is GetServerTime (through M.Compat.call, for a kept draft). ns.PinBoss (JobCard.lua) is looked up at call time.
-- The tab draws one line (a gold `Your jobs tonight` label, then the jobs or the no-job text in a label right of
-- it), then two columns (board): on the left one row per boss with its mark
-- (killed, called or your job count) and the chosen row outlined, then Add boss; on the right the chosen boss's title
-- row (Pin, Edit, Tonight, Whisper, To raid chat, Call this boss; they wrap under the name in a narrow column), the
-- not-sent, older-copy, newer-copy and replaced lines, the note, Jobs (n) and one block per job (holders in class
-- colour, a tonight pill and Plan: <names>. when tonight's holders apply, your own job outlined), the Saved by foot
-- line, Move and the draft lines. Call this boss shows for every raider (`after the fight` in combat, nothing sent;
-- out of combat ns.NotesCall answers the notice or the refusal line); Tonight shows for the raid leader or an
-- assistant in a raid (not in demo) and opens a menu of the boss's jobs, each opening that job's menu that calls
-- ns.NotesTonightSet. Whisper and To raid chat (N5) show for the raid leader or an assistant on a real event: To raid
-- chat posts one line of NotesRules.ChatLines per click through ns.SayLine on RAID (a line counter kept on the pane,
-- never saved), refused with a line in demo, out of a raid, not leading, in combat, under the chat lockdown
-- (C_ChatInfo.InChatMessagingLockdown through M.Compat.call) or with no holder; Whisper opens a kit menu of the other
-- holders and a pick calls ns.Whisper, refused with a line in demo, not leading or with no one else. The roster marks
-- (N6, NotesRules.RosterMarks against the event's linked lineup): a holder in no group reads `(reserve)` or `(not in
-- the roster)`; for an officer before the raid forms, or the raid leader or an assistant in a raid, a Stand-in line
-- with Take swaps that one holder for the proposed raider through ns.NotesTonightSet.
-- ns.SayLine, ns.Whisper and ns.OpenChat (through SayLine) are looked up at call time.
-- These clicks redraw at once, also in combat. The card keeps the single-column boss pane with <job>: <holders>
-- rows. Outlines are pooled ns.NotesBox textures (also used by JobCard.lua). It also calls InCombatLockdown (through
-- M.Compat.call; only a plain false is out of combat). ns.NotesTonight, ns.NotesTonightState, ns.NotesTonightSet,
-- ns.NotesCall, ns.NotesHoldRedraw, ns.Leads, ns.GroupKind, ns.RaidRoster, ns.Member, ns.When, ns.PullList,
-- ns.PullRules, ns.View and ns.RosterRules are looked up at call time; RAID_CLASS_COLORS is read guarded.

local M = ns.M
local K = M.Kit
local C, T = K.Tokens.colour, K.Tokens.text -- a text role is read in a function only
local NR = ns.NotesRules
local NC = ns.NotesCodec
local SB = 22 -- the scrollbar's room on the right (ns.ScrollArea)
local BTN_H, GAP = 24, 4
local HOLDERS = 5
local SAFE_WHY = "That did not work; see /gsync errors."
local WHY = { demo = ns.Text.DEMO,
  time = "No server time yet. Try again." }
local BOSS_GONE, RAID_GONE = "That boss is gone.", "That raid is gone."
local CALLING = "Calling a boss shows it to every raider with the addon and opens their job card when they hold a job"
  .. " on it."
local INCOMPLETE = "This boss has not fully arrived. Save anyway? The part that has not arrived is lost."

local function esc(s) return ns.Escape(tostring(s or "")) end
local function clean(s, breaks) return NC.Clean(s, nil, breaks) or "" end
local function paint(fs, col) fs:SetTextColor(col[1], col[2], col[3]) end
local function officer()
  local me = ns.MyKey and ns.MyKey()
  return type(me) == "string" and ns.IsOfficer(me) == true
end

local function at(f, x, y)
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", x, y)
end

-- The one local fill helper of the outlines (indexed, from a colour token; no K.Atlas).
local function tint(t, c) t:SetColorTexture(c[1], c[2], c[3], c[4]) end

local function place(t, x, y, w, h)
  t:ClearAllPoints()
  t:SetPoint("TOPLEFT", x, -y)
  t:SetSize(w, h)
end

-- A pooled 1 px outline (edge token, default C.cardAccent) with an optional fill (fill token) at (x, -y), w by h, on
-- parent, kept in pool[key]; every point is SetPoint("TOPLEFT", x, -y) with no relative frame. ns.NotesBox(parent,
-- pool) with no key hides every box of pool. Answers nothing. Also called by JobCard.lua.
function ns.NotesBox(parent, pool, key, x, y, w, h, fill, edge)
  if type(pool) ~= "table" then return end
  if key == nil then
    for _, b in pairs(pool) do for _, t in pairs(b) do t:Hide() end end
    return
  end
  local function tex(layer) return parent:CreateTexture(nil, layer) end
  local b = pool[key]
  if not b then
    b = {}
    for i = 1, 4 do b[i] = tex("BORDER") end
    pool[key] = b
  end
  edge = edge or C.cardAccent
  place(b[1], x, y, w, 1)
  place(b[2], x, y + h - 1, w, 1)
  place(b[3], x, y, 1, h)
  place(b[4], x + w - 1, y, 1, h)
  for i = 1, 4 do
    tint(b[i], edge)
    b[i]:Show()
  end
  if fill then
    b.fill = b.fill or tex("BACKGROUND")
    place(b.fill, x, y, w, h)
    tint(b.fill, fill)
    b.fill:Show()
  elseif b.fill then
    b.fill:Hide()
  end
end

local function calledBoss(ev)
  local f = ns.NotesCalled
  if type(f) ~= "function" or ev.id == nil then return nil end
  local id = f(ev.id)
  return id ~= nil and tostring(id) or nil
end

-- ns[name] when it is a function now, else nil (other files are looked up at call time).
local function fnOf(name)
  local f = ns[name]
  return type(f) == "function" and f or nil
end

local function inCombat()
  local v = M.Compat.call("InCombatLockdown")
  return v ~= false
end

-- Tonight's holders of a real event (ns.NotesTonight), {} for the card or with no store.
local function tonightOf(ev)
  local f = fnOf("NotesTonight")
  if not f or ev.id == nil then return {} end
  local t = f(ev)
  return type(t) == "table" and t or {}
end

local function bossIn(raid, id)
  for _, b in ipairs(raid and raid.bosses or {}) do if b.id == id then return b end end
end

local function raidIn(raids, id)
  for _, r in ipairs(raids or {}) do if r.id == id then return r end end
end

-- -> true only for a raid whose notes raid holds at least one boss.
function ns.ShowNotes(ev)
  local r = ev and ns.NotesFor(ev)
  return type(r) == "table" and #r.bosses > 0
end

-- The "You tonight" cell: the job names on the called boss, else "n jobs", else nil (plain text).
function ns.YouJobs(ev)
  local raid = ev and ns.NotesFor(ev)
  if type(raid) ~= "table" then return nil end
  return NR.YouLine(NR.YourJobs(raid, ev.team, ns.NotesMyKeys(), ns.Key, tonightOf(ev)), calledBoss(ev))
end

-- ---------- pooled pieces of a pane (the tab and the card) ----------

-- P: { child, lines, btns, boxes, outlines, pills, used, chosen, note, edit, err, notice, noted, counter, noteScroll,
-- noteBox }.
local function pane(P, child)
  P.child, P.lines, P.btns, P.boxes, P.used, P.chosen = child, { n = 0 }, {}, {}, {}, {}
  P.outlines, P.pills = {}, {} -- ns.NotesBox boxes and K.Pill frames by key (the tab only draws them)
  P.note = ns.Label(child, T.highlight)
  P.note:SetWordWrap(true)
  P.note:SetNonSpaceWrap(true)
  return P
end

-- Lines, buttons, the note label and the counter are hidden before a draw; boxes only after it, when unused (sweep).
local function reset(P)
  for i = 1, #P.lines do P.lines[i]:Hide() end
  P.lines.n = 0
  for _, b in pairs(P.btns) do b:Hide() end
  P.note:Hide()
  if P.counter then P.counter:Hide() end
  ns.NotesBox(P.child, P.outlines)
  for _, p in pairs(P.pills) do p:Hide() end
  P.used, P.noted = {}, false
end

local function sweep(P)
  for _, b in pairs(P.boxes) do if not P.used[b] then b:Hide() end end
  if P.noteScroll and not P.used[P.noteBox] then P.noteScroll:Hide() end
end

-- The next pooled FontString at (x, -y), width w; dim true is grey, a colour table paints it; oneLine true does not
-- wrap. Answers y below it.
local function line(V, font, text, x, y, w, dim, oneLine)
  V.lines.n = V.lines.n + 1
  local fs = V.lines[V.lines.n]
  if not fs then
    fs = ns.Label(V.child, font)
    V.lines[V.lines.n] = fs
  end
  fs:SetWordWrap(not oneLine)
  fs:SetFontObject(font)
  at(fs, x, -y)
  fs:SetWidth(w)
  fs:SetText(text)
  if type(dim) == "table" then paint(fs, dim) elseif dim then paint(fs, C.grey) else paint(fs, ns.WHITE) end
  fs:Show()
  local h = fs:GetStringHeight()
  return y + (tonumber(h) or 14) + 3
end

-- The x and width of a run of lines: across the pane (x0 nil: x 4, w PW - 8), or a column at x0, PW wide (the tab).
local function col(PW, x0)
  if x0 then return x0, PW end
  return 4, PW - 8
end

-- An orange small line across the pane or the column at x0 (text already escaped).
local function warn(P, text, y, PW, x0)
  local x, w = col(PW, x0)
  return line(P, T.highlightSmall, text, x, y, w, ns.ORANGE)
end

-- The pooled button of key (made on first use); a click runs the fn of the last draw.
local function button(P, key, text, w, x, y, fn)
  local b = P.btns[key]
  if not b then
    b = K.Button(P.child, "", w, function(self, ...) if self.fn then self.fn(self, ...) end end)
    if not b then return nil end
    P.btns[key] = b
  end
  b.fn = fn
  b:SetWidth(w)
  b:SetText(text)
  at(b, x, -y)
  b:Show()
  return b
end

-- Sets a box's text from the edit copy only when it differs and the box has no focus (review#f1, RosterEdit.lua:456).
local function fill(box, text)
  local focused = box.HasFocus and box:HasFocus()
  if not focused and box:GetText() ~= text then box:SetText(text) end
end

local function onTyped(self, user) if user and self.write then self.write(self:GetText()) end end

-- The pooled one-line box of key; write gets what the officer types (the closure of the last draw).
local function inbox(P, key, w, x, y, text, write)
  local b = P.boxes[key]
  if not b then
    b = K.InputBox(P.child, w, w)
    if not b then return nil end
    b:SetAutoFocus(false)
    b:SetScript("OnTextChanged", onTyped)
    b:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    P.boxes[key] = b
  end
  b.write = write
  P.used[b] = true
  at(b, x, -y)
  b:SetWidth(w)
  fill(b, text)
  b:Show()
  return b
end

-- The note box: ns.TextBox (Page.lua), the module's one multi-line box.
local function noteBox(parent)
  local box, scroll = ns.TextBox(parent, 0)
  box:SetScript("OnTextChanged", onTyped)
  return scroll, box
end

local function placeNote(P, x, y, w, text, write)
  if not P.noteBox then P.noteScroll, P.noteBox = noteBox(P.child) end
  local s, b = P.noteScroll, P.noteBox
  b.write = write
  P.used[b] = true
  at(s, x, -y)
  s:SetSize(w - SB, 200)
  b:SetWidth(w - SB)
  fill(b, text)
  s:Show()
end

-- Every editor callback (RosterEdit.lua:104-120): officers only; the pane's boxes let go of focus first; fn answers
-- true or nil, why (shown on the refusal line); then the page redraws at once, also in combat.
local function edit(P, fn)
  return function(...)
    if not officer() then return end
    for _, b in pairs(P.boxes) do b:ClearFocus() end
    if P.noteBox then P.noteBox:ClearFocus() end
    P.notice = nil
    local n, args = select("#", ...), { ... }
    local ran = false
    M.Safe(function()
      local good, why = fn(unpack(args, 1, n))
      P.err = (not good and why) and (WHY[why] or tostring(why)) or nil
      ran = true
    end)
    if not ran then P.err = SAFE_WHY end
    ns.RefreshPage()
  end
end

-- Cancel: closes the open editor, dropping its copy.
local function closer(P) return edit(P, function() P.edit = nil return true end) end

-- A click that only opens a menu (an ask): officers only, no redraw.
local function asking(fn)
  return function(owner) if officer() then M.Safe(fn, owner) end end
end

-- A menu used as a confirm (RosterEdit.lua:288-300, o59): the question as its title, one button per answer.
local function ask(owner, title, answers)
  K.Menu(owner, function(_, root)
    root:CreateTitle(title)
    for _, a in ipairs(answers) do root:CreateButton(a[1], a[2]) end
  end)
end

-- The ask when a save meets another officer's newer change (the boss editor, the raid form, a draft).
local function conflictAsk(owner, info, mine, theirs)
  ask(owner, esc(info.text), { { "Save mine", mine }, { "Keep theirs (your text is dropped)", theirs } })
end

-- ---------- the shared boss pane ----------

-- The edit copy of a boss: cleaned texts for the boxes; holders kept as held (escaped at draw).
local function bossCopy(boss, raidId)
  local jobs = {}
  for _, j in ipairs(boss.jobs or {}) do
    local h = {}
    for team, names in pairs(j.holders or {}) do
      local l = {}
      for i, n in ipairs(names) do l[i] = n end
      h[team] = l
    end
    jobs[#jobs + 1] = { name = clean(j.name), hint = clean(j.hint), holders = h }
  end
  local name, text = clean(boss.name), clean(boss.text, true)
  return { kind = "boss", id = boss.id, name = name, text = text, jobs = jobs, orig = { name = name, text = text },
    base = ns.NotesRevs(), raid = raidId, rev = tonumber(boss.rev) }
end

-- The refusal line of the last click, if any.
local function errLine(P, y, PW, x0)
  if P.err then y = warn(P, esc(P.err), y, PW, x0) end
  return y
end

-- Once per draw: the notice (a gone boss or raid), then the refusal line unless an open editor shows it below.
local function notices(P, y, PW)
  if P.noted then return y end
  P.noted = true
  if P.notice then y = warn(P, P.notice, y, PW) end
  if not P.edit then y = errLine(P, y, PW) end
  return y
end

-- The name a draft shows: its record's own, else its boss's name in the view (jobs), else the key.
local function draftName(d)
  if type(d.rec.name) == "string" then return d.rec.name end
  for _, raid in ipairs(ns.NotesView().raids or {}) do
    for _, b in ipairs(raid.bosses or {}) do if "j" .. b.id == d.base then return b.name end end
  end
  return d.base
end

-- The draft lines (only: { [base] = true }, or nil for all), each with Save draft and Discard.
local function draftLines(P, y, PW, only, pre, x0)
  local bx = col(PW, x0) + 8
  for i, d in ipairs(ns.NotesDrafts()) do
    if not only or only[d.base] then
      local base = d.base
      local text = "Your change to " .. esc(draftName(d)) .. (d.deleted and (" was deleted by " .. esc(d.name) .. ".")
        or (" was replaced by " .. esc(d.name) .. "'s newer save.")) .. " It is kept as a draft."
      y = warn(P, text, y, PW, x0)
      -- Save draft over a record changed again since asks first (triage B): Save mine forces, Keep theirs discards.
      local function saveIt(owner)
        return edit(P, function()
          local good, why, info = ns.NotesDraftSave(base)
          if why == "changed" and type(info) == "table" then
            conflictAsk(owner, info, edit(P, function() return ns.NotesDraftSave(base, { force = true }) end),
              edit(P, function() return ns.NotesDraftDiscard(base) end))
            return true
          end
          return good, why
        end)
      end
      button(P, pre .. "ds" .. i, "Save draft", 90, bx, y, asking(function(owner)
        if d.deleted then
          ask(owner, esc(d.name) .. " deleted this. Save it again?", { { "Save again", saveIt(owner) } })
        else
          saveIt(owner)(owner)
        end
      end))
      button(P, pre .. "dd" .. i, "Discard", 80, bx + 94, y, asking(function(owner)
        ask(owner, "Discard this draft?", { { "Discard draft", edit(P, function() return ns.NotesDraftDiscard(base) end) } })
      end))
      y = y + BTN_H + GAP
    end
  end
  return y
end

local function saveBoss(P, owner, o)
  local e = P.edit
  if not (e and e.kind == "boss") then return true end
  local op = { op = "boss.save", boss = e.id, anyway = o.anyway or nil }
  if e.name ~= e.orig.name then op.name = e.name end
  if e.text ~= e.orig.text then op.text = e.text end
  if e.jobsDirty then op.jobs = e.jobs end
  local good, why, info = ns.NotesSave(op, { base = e.base, force = o.force })
  if good then
    P.edit = nil
    return true
  end
  if why == "changed" and type(info) == "table" then
    conflictAsk(owner, info, edit(P, function() return saveBoss(P, owner, { force = true, anyway = o.anyway }) end),
      closer(P))
    return true
  end
  if why == "incomplete" then
    ask(owner, INCOMPLETE, { { "Save anyway", edit(P, function()
      return saveBoss(P, owner, { force = o.force, anyway = true })
    end) } })
    return true
  end
  return nil, why
end

local function sameName(a, b) return (ns.Key(a) or a) == (ns.Key(b) or b) end

-- The holder menu of one job for team: the holders to remove, then the team's active and bench names, then Whole
-- guild; with no team list the sorted guild roster at once (scroll mode, o72). At 5 holders no name is offered.
local function holderMenu(P, owner, e, job, team)
  local list = job.holders[team] or {}
  local function on(name)
    for _, h in ipairs(list) do if sameName(h, name) then return true end end
    return false
  end
  local function add(name)
    return edit(P, function()
      local l = job.holders[team] or {}
      if #l >= HOLDERS then return true end
      l[#l + 1] = name
      job.holders[team], e.jobsDirty = l, true
      return true
    end)
  end
  local function roster(root)
    local rows = ns.Roster()
    local names = {}
    for _, r in pairs(type(rows) == "table" and rows or {}) do
      if type(r) == "table" and type(r.name) == "string" and not on(r.name) then names[#names + 1] = r.name end
    end
    table.sort(names)
    for _, n in ipairs(names) do root:CreateButton(esc(n), add(n)) end
    root:SetScrollMode(300)
  end
  local full = #list >= HOLDERS
  local v = ns.View()
  local listed = type(v) == "table" and type(v.teams) == "table" and v.teams[team] or nil
  K.Menu(owner, function(_, root)
    root:CreateTitle((team == "" and "No team" or esc(team))
      .. (full and (" \194\183 " .. HOLDERS .. " of " .. HOLDERS .. " players") or ""))
    for _, n in ipairs(list) do
      root:CreateButton("Remove " .. esc(n), edit(P, function()
        local l = job.holders[team] or {}
        for i = #l, 1, -1 do if l[i] == n then table.remove(l, i) end end
        e.jobsDirty = true
        return true
      end))
    end
    if full then return end
    root:CreateDivider()
    if type(listed) ~= "table" then return roster(root) end
    for _, side in ipairs({ listed.active or {}, listed.bench or {} }) do
      for _, n in ipairs(side) do if type(n) == "string" and not on(n) then root:CreateButton(esc(n), add(n)) end end
    end
    root:CreateButton("Whole guild", function()
      K.Menu(owner, function(_, r2)
        r2:CreateTitle("Whole guild")
        roster(r2)
      end)
    end)
  end)
end

local function jobIndex(e, job)
  for i, j in ipairs(e.jobs) do if j == job then return i end end
end

local function moveJob(e, job, by)
  local i = jobIndex(e, job)
  local to = i and i + by
  if to and e.jobs[to] then
    e.jobs[i], e.jobs[to] = e.jobs[to], e.jobs[i]
    e.jobsDirty = true
  end
  return true
end

-- The editor's Name box, the note box and its counter.
local function nameAndNote(P, e, y, PW)
  y = line(P, T.highlightSmall, "Name", 4, y, PW - 8, true)
  inbox(P, "name", 200, 4, y, e.name, function(s) e.name = s end)
  y = line(P, T.highlightSmall, "Note", 4, y + 26, PW - 8, true)
  if not P.counter then P.counter = ns.Label(P.child, T.highlightSmall) end
  placeNote(P, 4, y, PW - 8, e.text, function(s)
    e.text = s
    P.counter:SetText(NR.Counter(s))
  end)
  y = y + 204
  at(P.counter, 4, -y)
  P.counter:SetText(NR.Counter(e.text))
  P.counter:Show()
  return y + 20
end

-- One row per job of the edit copy (name and hint boxes; Up, Down, Remove, Holders for team), then Add job.
local function jobRows(P, team, e, y, PW)
  for i, job in ipairs(e.jobs) do
    inbox(P, "jn" .. i, 140, 12, y, job.name, function(s) job.name, e.jobsDirty = s, true end)
    inbox(P, "jh" .. i, math.max(100, PW - 176), 160, y, job.hint, function(s) job.hint, e.jobsDirty = s, true end)
    y = y + 26
    button(P, "ju" .. i, "Up", 50, 12, y, edit(P, function() return moveJob(e, job, -1) end))
    button(P, "jd" .. i, "Down", 60, 66, y, edit(P, function() return moveJob(e, job, 1) end))
    button(P, "jr" .. i, "Remove", 70, 130, y, edit(P, function()
      local at2 = jobIndex(e, job)
      if at2 then table.remove(e.jobs, at2) end
      e.jobsDirty = true
      return true
    end))
    local n = #(job.holders[team] or {})
    button(P, "jo" .. i, "Holders (" .. n .. " of " .. HOLDERS .. ")", 120, 204, y, asking(function(owner)
      holderMenu(P, owner, e, job, team)
    end))
    y = y + BTN_H + GAP + 4
  end
  button(P, "addjob", "Add job", 80, 12, y, edit(P, function()
    e.jobs[#e.jobs + 1] = { name = "", hint = "", holders = {} }
    e.jobsDirty = true
    return true
  end))
  return y + BTN_H + GAP + 4
end

-- The open boss's editor: name, note, jobs, then Save, Cancel and Delete over the refusal line.
local function bossEditor(P, boss, team, e, y, PW)
  y = jobRows(P, team, e, nameAndNote(P, e, y, PW), PW)
  button(P, "save", "Save", 70, 4, y, edit(P, function(self) return saveBoss(P, self, {}) end))
  button(P, "cancel", "Cancel", 70, 78, y, closer(P))
  button(P, "delete", "Delete", 70, 152, y, asking(function(owner)
    ask(owner, "Delete " .. esc(boss.name) .. "?", { { "Delete boss", edit(P, function()
      local good, why = ns.NotesSave({ op = "boss.delete", boss = e.id })
      if good then P.edit = nil end
      return good, why
    end) } })
  end))
  return errLine(P, y + BTN_H + GAP, PW)
end

-- The boss buttons, wrapping, then the officer's Add boss (unless the new-boss form is open).
local function bossRow(P, raid, ev, called, off, adding, y, PW)
  local x = 4
  for i, b in ipairs(raid.bosses) do
    if x > 4 and x + 130 > PW then x, y = 4, y + BTN_H + GAP end
    button(P, "boss" .. i, esc(b.name) .. (b.id == called and " (called)" or ""), 130, x, y, function()
      P.chosen[ev.key] = b.id
      ns.RefreshPage()
    end)
    x = x + 130 + GAP
  end
  if off and not adding then
    if x > 4 and x + 90 > PW then x, y = 4, y + BTN_H + GAP end
    button(P, "addboss", "Add boss", 90, x, y, edit(P, function()
      P.edit = { kind = "newboss", name = "" }
      return true
    end))
  end
  return y + BTN_H + GAP + 6
end

-- The new-boss form; a save chooses the new boss and opens its editor.
local function newBossForm(P, raid, ev, e, y, PW, x0)
  local x, w = col(PW, x0)
  y = line(P, T.highlightSmall, "New boss name", x, y, w, true)
  inbox(P, "newboss", 200, x, y, e.name, function(s) e.name = s end)
  y = y + 26
  button(P, "nbsave", "Save", 70, x, y, edit(P, function()
    local good, why = ns.NotesSave({ op = "boss.add", raid = raid.id, name = e.name })
    if not good then return nil, why end
    P.edit = nil
    local id = type(why) == "table" and why.id or nil
    if id then
      P.chosen[ev.key] = id
      local nb = bossIn(raidIn(ns.NotesView().raids, raid.id), id)
      if nb then P.edit = bossCopy(nb, raid.id) end
    end
    return true
  end))
  button(P, "nbcancel", "Cancel", 70, x + 74, y, closer(P))
  return errLine(P, y + BTN_H + GAP, PW, x0)
end

-- The officer's Move up and Move down of the chosen boss, then its draft lines.
local function moveRow(P, raid, boss, ev, y, PW, x0)
  local x = col(PW, x0)
  local first, last = raid.bosses[1] == boss, raid.bosses[#raid.bosses] == boss
  local function move(by)
    return edit(P, function()
      P.chosen[ev.key] = boss.id
      return ns.NotesSave({ op = "boss.move", boss = boss.id, by = by })
    end)
  end
  if not first then button(P, "mu", "Move up", 80, x, y, move(-1)) end
  if not last then button(P, "md", "Move down", 90, first and x or x + 84, y, move(1)) end
  if not (first and last) then y = y + BTN_H + GAP + 4 end
  return draftLines(P, y, PW, { ["b" .. boss.id] = true, ["j" .. boss.id] = true }, "p", x0)
end

-- A tonight click's answer: the refusal line or none, then the page redraws at once (also in combat).
local function tonightDone(P, good, why)
  P.notice, P.err = nil, (not good) and why and tostring(why) or nil
  ns.RefreshPage()
end

-- Why tonight's holders cannot be set now (in combat, out of a raid, no group), else nil and the raid group's rows.
local function tonightWhy()
  if inCombat() then return "In combat: set tonight's holders after the fight." end
  local kind = fnOf("GroupKind")
  if not (kind and kind() == "raid") then return ns.Text.NO_RAID end
  local roster = fnOf("RaidRoster")
  local rows = roster and roster()
  if type(rows) ~= "table" then return "The raid group cannot be read here." end
  return nil, rows
end

-- The Tonight menu of one job (the holderMenu pattern, not shared; o51): tonight's or the plan's holders to remove,
-- then the raid group's other names, then Back to the plan's holders when tonight's list is set. At 5 no name is
-- offered; Remove only while more than one name is on. Each pick reads tonight's list (and, adding, the raid group)
-- again at pick time and calls ns.NotesTonightSet. In combat, out of a raid or with no group, a line and no menu.
local function tonightMenu(P, owner, ev, boss, job, team, over)
  local function inGroup(name)
    local roster = fnOf("RaidRoster")
    local rows = roster and roster()
    for _, r in ipairs(type(rows) == "table" and rows or {}) do
      if type(r) == "table" and type(r.name) == "string" and sameName(r.name, name) then return true end
    end
    return false
  end
  local why, rows = tonightWhy()
  if why then return tonightDone(P, nil, why) end
  local list, isTonight = NR.Holders(job, team, over)
  local function on(name)
    for _, h in ipairs(list) do if sameName(h, name) then return true end end
    return false
  end
  -- names(now) answers the list to write from tonight's list at pick time (nil = back to the plan).
  local function set(names)
    return function()
      local f = fnOf("NotesTonightSet")
      if not f then return end
      local now = NR.Holders(job, team, tonightOf(ev)[boss.id])
      local good, why = f(ev, boss.id, job.no, names and names(now))
      tonightDone(P, good, why)
    end
  end
  local function without(name)
    return function(now)
      local l = {}
      for _, h in ipairs(now) do if h ~= name then l[#l + 1] = h end end
      return l
    end
  end
  local function with(name)
    local pickIt = set(function(now)
      local l = {}
      for i, h in ipairs(now) do l[i] = h end
      l[#l + 1] = name
      return l
    end)
    return function()
      if not inGroup(name) then return tonightDone(P, nil, name .. " is not in the raid group any more.") end
      pickIt()
    end
  end
  local full = #list >= HOLDERS
  local names = {}
  for _, r in ipairs(rows) do
    if type(r) == "table" and type(r.name) == "string" and not on(r.name) then names[#names + 1] = r.name end
  end
  table.sort(names)
  K.Menu(owner, function(_, root)
    root:CreateTitle(esc(job.name) .. " \194\183 tonight"
      .. (full and (" \194\183 " .. HOLDERS .. " of " .. HOLDERS .. " players") or ""))
    if #list > 1 then
      for _, n in ipairs(list) do root:CreateButton("Remove " .. esc(n), set(without(n))) end
    end
    if not full then
      root:CreateDivider()
      for _, n in ipairs(names) do root:CreateButton(esc(n), with(n)) end
    end
    if isTonight then root:CreateButton("Back to the plan's holders", set(nil)) end
  end)
end

-- One call through ns.NotesCall: the sent line as the notice, a refusal on the error line; answers the reason.
local function runCall(P, ev, boss, opts)
  local f = fnOf("NotesCall")
  if not f then return nil end
  local good, text, reason = f(ev, boss.id, opts)
  if good then P.notice, P.err = esc(text), nil else P.notice, P.err = nil, text and tostring(text) or nil end
  return reason
end

-- Call this boss: in combat only the label (after the fight), the end-of-combat redraw and no line; else
-- ns.NotesCall's answer. An older-copy refusal also asks whether to call anyway (sends the own rev, no holders).
local function callClick(P, ev, boss)
  return function(owner)
    local hold = fnOf("NotesHoldRedraw")
    local reason
    if inCombat() then
      if hold then hold() end
      P.notice, P.err = nil, nil
    else
      reason = runCall(P, ev, boss)
    end
    ns.RefreshPage()
    if reason == "older" then
      ask(owner, "Your copy of this boss is older than the last call's.", { { "Call anyway", function()
        runCall(P, ev, boss, { anyway = true })
        ns.RefreshPage()
      end } })
    end
  end
end

-- #295 /gsraids next: Call this boss for the boss after the one called last this night (the first when none is, or
-- when the called one is not in these notes), through ns.NotesCall: its sent line or its refusal. The older-copy
-- question is the button's: the word says the refusal.
function ns.RunNext(ev)
  local notesFor, call = fnOf("NotesFor"), fnOf("NotesCall")
  local raid = notesFor and notesFor(ev)
  local bosses = type(raid) == "table" and type(raid.bosses) == "table" and raid.bosses or {}
  if not call or #bosses == 0 then return ns.Text.NO_NOTES end
  local last, at = calledBoss(ev), 0
  for i, b in ipairs(bosses) do
    if tostring(b.id) == last then at = i end
  end
  local boss = bosses[at + 1]
  if not boss then return "No boss is left to call: every boss of " .. esc(raid.name) .. " was called." end
  local _, text = call(ev, boss.id)
  return type(text) == "string" and esc(text) or "The call was not sent."
end

-- The boss note at (x, -y), w wide, wrapping; answers y below it.
local function noteAt(P, boss, x, y, w)
  if (boss.text or "") == "" then return y end
  y = y + 4
  at(P.note, x, -y)
  P.note:SetWidth(w)
  P.note:SetText(esc(boss.text))
  P.note:Show()
  local h = P.note:GetStringHeight()
  return y + (tonumber(h) or 14) + 3
end

-- The chosen boss read-only on the All notes card: its name with Edit (officer), its jobs for team as
-- <job>: <holders> and its note.
local function bossRead(P, boss, team, ev, off, y, PW, raidId)
  local nameY = y
  y = line(P, T.normal, esc(boss.name), 4, y, PW - 140)
  if off then
    button(P, "edit", "Edit", 60, PW - 68, nameY - 2, edit(P, function()
      P.edit = bossCopy(boss, raidId)
      return true
    end))
    y = math.max(y, nameY + BTN_H)
  end
  local over = tonightOf(ev)[boss.id]
  for _, job in ipairs(boss.jobs or {}) do
    local names = {}
    local list, isTonight = NR.Holders(job, team, over)
    for _, n in ipairs(list) do names[#names + 1] = esc(n) end
    y = line(P, T.highlightSmall, esc(job.name) .. ": " .. (#names > 0 and table.concat(names, ", ") or "open")
      .. (isTonight and " (tonight)" or ""), 12, y, PW - 16)
    if (job.hint or "") ~= "" then y = line(P, T.small, esc(job.hint), 20, y, PW - 24, true) end
  end
  return noteAt(P, boss, 4, y, PW - 8)
end

-- ---------- the Notes tab's two columns ----------

-- The title-row Tonight: the refusal line at the click (no menu), else a menu of the boss's jobs; a pick opens that
-- job's own Tonight menu with the same owner.
local function jobsMenu(P, owner, ev, boss, team, over)
  local why = tonightWhy()
  if why then return tonightDone(P, nil, why) end
  K.Menu(owner, function(_, root)
    root:CreateTitle("Tonight")
    for _, job in ipairs(boss.jobs or {}) do
      local _, isTonight = NR.Holders(job, team, over)
      root:CreateButton(esc(job.name) .. (isTonight and " (tonight)" or ""), function()
        M.Safe(tonightMenu, P, owner, ev, boss, job, team, over)
      end)
    end
  end)
end

-- A class word as a token through ns.RosterRules.Token, nil without one.
local function tokenFor(class)
  local RR = ns.RosterRules
  local token = type(RR) == "table" and type(RR.Token) == "function" and RR.Token(class) or nil
  return token
end

-- A holder's class token from ns.Member, else the raid group's row; nil without one.
local function tokenOf(name, rows)
  local key = ns.Key(name)
  local member = fnOf("Member")
  local m = key and member and member(key)
  local class = type(m) == "table" and m.class or nil
  if not class then
    for _, r in ipairs(type(rows) == "table" and rows or {}) do
      if type(r) == "table" and type(r.name) == "string" and sameName(r.name, name) then class = r.class break end
    end
  end
  return tokenFor(class)
end

-- A holder's class colour ({ r, g, b }) from its token; nil (white) without one.
-- RAID_CLASS_COLORS is FrameXML: read guarded (GroupsView.lua's classColour).
local function classOf(name, rows)
  local token = tokenOf(name, rows)
  local all = type(RAID_CLASS_COLORS) == "table" and RAID_CLASS_COLORS or nil
  local cc = all and token and all[token]
  if type(cc) == "table" and type(cc.r) == "number" then return { cc.r, cc.g, cc.b } end
  return nil
end

local NOT_LEAD = ns.Text.LEADS

-- The chat lockdown as Chat.lua reads it: locked unless the function is absent or answers a plain false.
local function chatLocked()
  if not GuildSync.Compat.Has("C_ChatInfo.InChatMessagingLockdown") then return false end
  local v = M.Compat.call("C_ChatInfo.InChatMessagingLockdown")
  return v ~= false
end

local function demoOn()
  local d = M.Demo()
  return d == true
end

local function leading()
  local f = fnOf("Leads")
  local yes = f and f("player")
  return yes == true
end

local function inRaid()
  local kind = fnOf("GroupKind")
  local k = kind and kind()
  return k == "raid"
end

-- To raid chat: one line per click through ns.SayLine on RAID, the counter (P.chat, UI memory) moving on only when
-- SayLine answers true; the notice is worded from SayLine's "sent" or "filled". Refusals go to the error line.
local function chatClick(P, ev, boss, team)
  return function()
    if demoOn() then return tonightDone(P, nil, WHY.demo) end
    if not inRaid() then return tonightDone(P, nil, ns.Text.NO_RAID) end
    if not leading() then return tonightDone(P, nil, NOT_LEAD) end
    if inCombat() then return tonightDone(P, nil, "In combat: post the jobs after the fight.") end
    if chatLocked() then return tonightDone(P, nil, "Chat is locked right now. Try again in a moment.") end
    local lines = NR.ChatLines(boss, team, tonightOf(ev)[boss.id], 255 - #"/raid ")
    if #lines == 0 then return tonightDone(P, nil, "No job on this boss has a holder.") end
    local sig = table.concat({ tostring(ev.key), tostring(boss.id), tostring(boss.rev), table.concat(lines, "\n") }, "\n")
    if not P.chat or P.chat.sig ~= sig then P.chat = { at = P.chat and P.chat.at, sig = sig, next = 1 } end
    local i = P.chat.next <= #lines and P.chat.next or 1
    local say = fnOf("SayLine")
    local good, how
    if say then good, how = say("RAID", lines[i]) end
    if good ~= true then
      return tonightDone(P, nil, how == "no chat box" and "No chat box could be opened." or SAFE_WHY)
    end
    P.chat.next = i % #lines + 1
    local where = how == "sent" and " was sent." or " is in the chat box. Press Enter to send it."
    P.notice, P.err = "Raid chat: line " .. i .. " of " .. #lines .. where, nil
    ns.RefreshPage()
  end
end

-- Whisper: a kit menu of the boss's holders (tonight applied, the player's own keys left out); a pick fills a tell
-- through ns.Whisper with the jobs that raider holds. In demo, not leading or with no one else, a line and no menu.
local function whisperClick(P, ev, boss, team)
  return function(owner)
    if demoOn() then return tonightDone(P, nil, WHY.demo) end
    if not leading() then return tonightDone(P, nil, NOT_LEAD) end
    local mine = ns.NotesMyKeys()
    local names = {}
    for _, n in ipairs(NR.BossHolders(boss, team, tonightOf(ev)[boss.id], ns.Key)) do
      local key = ns.Key(n)
      if not (type(mine) == "table" and mine[key]) then names[#names + 1] = n end
    end
    if #names == 0 then return tonightDone(P, nil, "No one else holds a job on this boss.") end
    local function pickIt(n)
      return function()
        if demoOn() then return tonightDone(P, nil, WHY.demo) end
        if not leading() then return tonightDone(P, nil, NOT_LEAD) end
        if inCombat() then return tonightDone(P, nil, "In combat: post the jobs after the fight.") end
        local name = (string.gsub(n, "[|%c]", ""))
        local key = ns.Key(n)
        local text = NR.WhisperLine(boss, team, tonightOf(ev)[boss.id], key, ns.Key, 255 - #("/w " .. name .. " "))
        -- the error line escapes it (errLine)
        if not text or name == "" then return tonightDone(P, nil, n .. " holds no job on this boss any more.") end
        local w = fnOf("Whisper")
        if w then w(name, text) end
      end
    end
    K.Menu(owner, function(_, root)
      root:CreateTitle("Whisper")
      for _, n in ipairs(names) do root:CreateButton(esc(n), pickIt(n)) end
    end)
  end
end

-- N6: who may take a stand-in: an officer before the raid forms, or the raid's leader or an assistant in a raid.
local function mayTake(ev)
  if ev.id == nil or demoOn() then return false end
  if inRaid() then return leading() end
  return officer()
end

-- The roster marks of one boss against the event's linked lineup ({} without one), rows for the class fallback.
local function marksOf(boss, team, over, ev, rows)
  return NR.RosterMarks(boss, team, over, ev.lineup, {
    key = ns.Key, class = function(n) return tokenOf(n, rows) end, token = tokenFor })
end

-- The Take click: again allowed, not in combat, and the holder still carries the same stand-in on tonight's
-- current holders; then only that entry is replaced (same index) through ns.NotesTonightSet. Otherwise the
-- changed line and a redraw, nothing written.
local function takeClick(P, ev, boss, team, job, entry)
  return function()
    if not mayTake(ev) then return end
    if inCombat() then return tonightDone(P, nil, "In combat: set tonight's holders after the fight.") end
    local roster = fnOf("RaidRoster")
    local rows = roster and roster()
    local now = tonightOf(ev)[boss.id]
    local marks = marksOf(boss, team, now, ev, rows)
    local same = false
    for _, e in ipairs(marks[job.no] or {}) do
      if e.name == entry.name and e.stand == entry.stand then same = true end
    end
    local list, at = {}, nil
    for i, h in ipairs(NR.Holders(job, team, now)) do
      list[i] = h
      if not at and h == entry.name then at = i end
    end
    if not same or not at then return tonightDone(P, nil, "That stand-in changed; look again.") end
    list[at] = entry.stand
    local f = fnOf("NotesTonightSet")
    if not f then return end
    local good, why = f(ev, boss.id, job.no, list)
    tonightDone(P, good, why)
  end
end

-- The title row: the boss name, then Pin, Edit, Tonight, Whisper, To raid chat and Call this boss from the right;
-- when the name would get under 96 px the buttons move to rows under it, right to left, wrapping inside the column.
-- Answers y below it.
local function titleRow(P, boss, team, ev, off, y, RX, RW, raid, over)
  local list = {}
  if type(ns.PinBoss) == "function" then
    list[#list + 1] = { "pin", "Pin", 50, function()
      local f = ns.PinBoss
      if type(f) == "function" then f(ev, boss.id) end
    end }
  end
  if off then
    list[#list + 1] = { "edit", "Edit", 50, edit(P, function()
      P.edit = bossCopy(boss, raid.id)
      return true
    end) }
  end
  local call = ev.id ~= nil
  local leads, kind = fnOf("Leads"), fnOf("GroupKind")
  local lead = call and M.Demo() ~= true and leads ~= nil and leads("player") == true and kind ~= nil
    and kind() == "raid" and #(boss.jobs or {}) > 0
  if lead then
    list[#list + 1] = { "tonight", "Tonight", 70, function(self) M.Safe(jobsMenu, P, self, ev, boss, team, over) end }
  end
  -- the line counter belongs to one boss of one event: another boss drawn starts it again at line 1
  local here = tostring(ev.key) .. "\n" .. tostring(boss.id)
  if P.chat and P.chat.at ~= here then P.chat = nil end
  if call and leading() then
    P.chat = P.chat or { at = here }
    list[#list + 1] = { "whisper", "Whisper", 70, whisperClick(P, ev, boss, team) }
    list[#list + 1] = { "chat", "To raid chat", 90, chatClick(P, ev, boss, team) }
  end
  if call then
    local fight = inCombat()
    if fight then
      local hold = fnOf("NotesHoldRedraw")
      if hold then hold() end
    end
    list[#list + 1] = { "call", fight and "after the fight" or "Call this boss", 100, callClick(P, ev, boss) }
  end
  local used = 0
  for _, b in ipairs(list) do used = used + b[3] + GAP end
  local nameW = RW - used
  local wrap = nameW < 96
  local nameY = y
  y = line(P, T.normal, esc(boss.name), RX, y, wrap and RW or nameW)
  -- rows filled left to right in list order (Pin, Edit, Tonight, Call), each row flush right
  local rows, cur, w = {}, {}, 0
  for _, b in ipairs(list) do
    if #cur > 0 and w + GAP + b[3] > RW then rows[#rows + 1], cur, w = cur, {}, 0 end
    w = w + (#cur > 0 and GAP or 0) + b[3]
    cur[#cur + 1] = b
  end
  if #cur > 0 then rows[#rows + 1] = cur end
  local by = wrap and y or nameY
  for _, row in ipairs(rows) do
    local bx = RX + RW
    for k = #row, 1, -1 do
      local b = row[k]
      button(P, b[1], b[2], b[3], bx - b[3], by, b[4])
      bx = bx - b[3] - GAP
    end
    by = by + BTN_H + GAP
  end
  if #list > 0 then y = math.max(y, by) end
  return y
end

-- One job block in the right column: the name, its holders (right of the name from 240 px, else under it) in class
-- colour, the tonight pill on the row, the hint, Plan: <names>. when tonight's holders differ; the viewer's own job
-- is outlined. Answers y below it.
-- marks: this job's RosterMarks entries (a marked label wraps); take(entry) answers the Take click, or nil when the
-- viewer may not take: then no proposal line.
local function jobBlock(P, i, job, team, over, mine, y, RX, RW, rows, marks, take)
  local list, isTonight = NR.Holders(job, team, over)
  local markOf = {}
  for _, e in ipairs(marks or {}) do markOf[e.name] = e end
  local rowY, pw = y, 0
  if isTonight then
    local p = P.pills["job" .. i]
    if not p then
      p = K.Pill(P.child, "tonight")
      P.pills["job" .. i] = p
    end
    if p then
      K.SetPill(p, "tonight")
      local w = p:GetWidth()
      pw = tonumber(w) or 0
      at(p, RX + RW - 4 - pw, -rowY)
      p:Show()
    end
  end
  local wide = RW >= 240
  local nameW = wide and math.floor((RW - 16) * 0.42) or (RW - 16 - (pw > 0 and pw + 8 or 0))
  local ny = line(P, T.highlightSmall, esc(job.name), RX + 8, rowY, nameW)
  local hx = wide and (RX + 8 + nameW + 8) or (RX + 16)
  local hw = wide and (RX + RW - (pw > 0 and pw + 8 or 4) - hx) or (RW - 24)
  local hy = wide and rowY or ny
  if #list == 0 then hy = line(P, T.highlightSmall, "open", hx, hy, hw, true) end
  for _, n in ipairs(list) do
    local e = markOf[n]
    local text = e and (esc(n) .. (e.mark == "reserve" and " (reserve)" or " (not in the roster)")) or esc(n)
    hy = line(P, T.highlightSmall, text, hx, hy, hw, classOf(n, rows), wide and not e)
  end
  y = math.max(ny, hy, rowY + 21)
  for k, e in ipairs(take and marks or {}) do
    if e.stand then
      local ly = line(P, T.small, "Stand-in for " .. esc(e.name) .. ": " .. esc(e.stand), RX + 8, y, RW - 16 - 54, true)
      button(P, "take" .. i .. "_" .. k, "Take", 50, RX + RW - 54, y, take(e))
      y = math.max(ly, y + BTN_H + 2)
    end
  end
  if (job.hint or "") ~= "" then y = line(P, T.small, esc(job.hint), RX + 8, y, RW - 16, true) end
  if isTonight then
    local names = {}
    for _, n in ipairs(NR.Holders(job, team, nil)) do names[#names + 1] = esc(n) end
    y = line(P, T.small, "Plan: " .. (#names > 0 and table.concat(names, ", ") or "open") .. ".", RX + 8, y, RW - 16,
      true)
  end
  if mine[job] then ns.NotesBox(P.child, P.outlines, "job" .. i, RX + 2, rowY - 2, RW - 4, y - rowY + 1, nil, C.gold) end
  return y + 4
end

-- The right column: the title row, the tonight lines, the note, Jobs (n), one block per job, then the foot line.
local function boardRead(P, boss, team, ev, off, y, RX, RW, raid)
  local over = tonightOf(ev)[boss.id]
  y = titleRow(P, boss, team, ev, off, y, RX, RW, raid, over)
  local stateOf = ev.id ~= nil and fnOf("NotesTonightState")
  local st = stateOf and stateOf(ev, boss.id)
  if type(st) == "table" then
    if st.copy == "older" then y = warn(P, "Your copy of this boss is older than the raid leader's", y, RW, RX) end
    if st.copy == "newer" then
      y = warn(P, "Tonight's holders were set on an older copy of this boss; the plan's holders show.", y, RW, RX)
    end
    if st.replaced then y = warn(P, "Another call for this boss replaced your unsent holders.", y, RW, RX) end
    if st.unsent then y = warn(P, "Tonight's changes are not sent yet. Call this boss to send them.", y, RW, RX) end
  end
  y = noteAt(P, boss, RX, y, RW)
  local jobs = boss.jobs or {}
  y = line(P, T.highlightSmall, "Jobs (" .. #jobs .. ")", RX, y + 4, RW, true)
  local mine = {}
  for _, e in ipairs(NR.YourJobs(raid, team, ns.NotesMyKeys(), ns.Key, tonightOf(ev))) do mine[e.job] = true end
  local roster = fnOf("RaidRoster")
  local rows = roster and roster() -- read once per draw for the holders' class colours
  local marks = marksOf(boss, team, over, ev, rows) -- {} without a linked roster
  local may = mayTake(ev)
  for i, job in ipairs(jobs) do
    local take = may and function(e) return takeClick(P, ev, boss, team, job, e) end or nil
    y = jobBlock(P, i, job, team, over, mine, y, RX, RW, rows, marks[job.no], take)
  end
  -- The foot: the calling sentence, then the boss record's saver and save time (no Saved by for an empty or demo
  -- saver or no save time; no time text ends the line after the name)
  y = line(P, T.small, CALLING, RX, y, RW, true)
  local by, rev = boss.by, tonumber(boss.rev)
  if type(by) == "string" and by ~= "" and by ~= "demo" and rev and rev > 0 then
    local member, when = fnOf("Member"), fnOf("When")
    local m = member and member(by)
    local who = type(m) == "table" and type(m.name) == "string" and m.name or by
    local t = when and when("%a %d %b %H:%M", rev)
    local at2 = (type(t) == "string" and t ~= "" and t ~= "?") and (", " .. esc(t)) or ""
    y = line(P, T.small, "Saved by " .. esc(who) .. at2 .. ".", RX, y, RW, true)
  end
  return y
end

-- The bosses ev's pulls killed, by lower-cased trimmed name (a read of ns.PullList through ns.PullRules only).
local function killedOf(ev)
  local out = {}
  local PR, pulls, view = ns.PullRules, fnOf("PullList"), fnOf("View")
  if type(PR) ~= "table" or type(PR.ForRaid) ~= "function" or not pulls or ev.id == nil then return out end
  local list = pulls()
  local v = view and view()
  local events = type(v) == "table" and v.events or nil
  if type(events) ~= "table" then events = { ev } end
  local mine = PR.ForRaid(list, ev, events)
  for _, p in ipairs(type(mine) == "table" and mine or {}) do
    if p.success == true and type(p.name) == "string" then out[NR.NameKey(p.name)] = true end
  end
  return out
end

-- The left column: one 22 px row per boss with its mark (killed, called, else the viewer's n job(s)), the chosen
-- row outlined, then the officer's Add boss. Answers y below it.
local function bossList(P, raid, ev, boss, called, off, adding, y, LW)
  local killed, count = killedOf(ev), {}
  for _, e in ipairs(NR.YourJobs(raid, ev.team, ns.NotesMyKeys(), ns.Key, tonightOf(ev))) do
    count[e.boss.id] = (count[e.boss.id] or 0) + 1
  end
  for i, b in ipairs(raid.bosses) do
    local n = count[b.id] or 0
    local mark, tone = nil, C.grey
    if killed[NR.NameKey(b.name)] then mark, tone = "killed", C.green
    elseif b.id == called then mark, tone = "called", C.gold
    elseif n > 0 then mark = n == 1 and "1 job" or (n .. " jobs") end
    local btn = button(P, "boss" .. i, esc(b.name), LW, 4, y, function()
      P.chosen[ev.key] = b.id
      ns.RefreshPage()
    end)
    if btn then
      btn:SetHeight(22)
      local m = rawget(btn, "notesMark")
      if not m then
        m = ns.Label(btn, T.highlightSmall)
        m:SetJustifyH("RIGHT")
        btn.notesMark = m
      end
      local mw = 0
      if mark then
        m:SetText(mark)
        local w = m:GetStringWidth()
        mw = math.min(LW - 8, math.max(30, math.ceil(tonumber(w) or 30)))
        m:SetWidth(mw)
        at(m, LW - 4 - mw, -4)
        paint(m, tone)
        m:Show()
      else
        m:Hide()
      end
      -- The name: one line from the left, ending left of the mark (the mark is never cut).
      local fs = btn:GetFontString()
      if type(fs) ~= "table" and type(btn.SetFontString) == "function" then
        fs = ns.Label(btn, T.normal)
        btn:SetFontString(fs)
        btn:SetText(esc(b.name))
      end
      if type(fs) == "table" then
        fs:SetWordWrap(false)
        fs:ClearAllPoints()
        fs:SetPoint("LEFT", 5, 0)
        fs:SetJustifyH("LEFT")
        fs:SetWidth(LW - 10 - mw)
      end
    end
    if b == boss then ns.NotesBox(P.child, P.outlines, "row", 3, y - 1, LW + 2, 24, nil, C.gold) end
    y = y + 24
  end
  if off and not adding then
    button(P, "addboss", "Add boss", 90, 4, y, edit(P, function()
      P.edit = { kind = "newboss", name = "" }
      return true
    end))
    y = y + BTN_H + GAP
  end
  return y + 6
end

-- The tab under the full-width lines: the boss list on the left (LW), the new-boss form, the chosen boss, Move and
-- its draft lines on the right (RX, RW), all from the passed width PW. Answers the lower column's bottom.
local function board(P, raid, team, ev, boss, called, off, adding, e, y, PW)
  local LW = math.max(96, math.min(128, math.floor(PW * 0.3)))
  local RX = 4 + LW + 8
  local RW = PW - RX
  local left, right = bossList(P, raid, ev, boss, called, off, adding, y, LW), y
  if adding then right = newBossForm(P, raid, ev, e, right, RW, RX) end
  if boss then
    right = boardRead(P, boss, team, ev, off, right, RX, RW, raid)
    if off then right = moveRow(P, raid, boss, ev, right, RW, RX) end
  end
  return math.max(left, right)
end

-- Row D: an editor whose boss was deleted keeps its changed parts as drafts (deleted = true, by the deleting
-- officer's key read from the held X); an unchanged copy keeps nothing. A read of the saved records only.
-- The kept record's gen is the server time; the rev the editor opened on goes in info.rev (row R).
local function keepGone(e)
  local n = ns.DB().notes
  local held = type(n) == "table" and type(n.records) == "table" and n.records["b" .. e.id] or nil
  local info = { deleted = true, by = type(held) == "table" and held.by or nil, rev = e.rev }
  local t = M.Compat.call("GetServerTime")
  local gen = tonumber(t) or 0
  if e.name ~= e.orig.name or e.text ~= e.orig.text then
    ns.NotesKeepDraft({ kind = "b", id = e.id, gen = gen, raid = e.raid, name = e.name, text = e.text }, info)
  end
  if e.jobsDirty then ns.NotesKeepDraft({ kind = "j", id = e.id, gen = gen, jobs = e.jobs }, info) end
end

-- Rows D and Q: an open boss editor whose boss is in no held raid keeps its draft, then closes (boss or raid gone).
local function closeGone(P)
  local e = P.edit
  if not (e and e.kind == "boss") then return end
  for _, r in ipairs(ns.NotesView().raids or {}) do if bossIn(r, e.id) then return end end
  keepGone(e)
  P.edit, P.notice = nil, raidIn(ns.NotesView().raids, e.raid) and BOSS_GONE or RAID_GONE
end

-- One raid's bosses: the editor of the open boss, else on the tab the two columns (board), else on the card the boss
-- row, the new-boss form, Move and the draft lines, the chosen boss. A raid with no boss draws only Add boss.
local function bossPane(P, raid, team, ev, y, PW, tab)
  local off = officer()
  if not off then P.edit = nil end
  local e = P.edit
  if e and e.kind == "boss" and not bossIn(raid, e.id) then
    keepGone(e)
    P.edit, P.notice, P.noted, e = nil, BOSS_GONE, false, nil
  end
  y = notices(P, y, PW)
  if e and e.kind == "boss" then return bossEditor(P, bossIn(raid, e.id), team, e, y, PW) end
  local called = calledBoss(ev)
  local boss = bossIn(raid, P.chosen[ev.key]) or bossIn(raid, called) or raid.bosses[1]
  local adding = e and e.kind == "newboss"
  if tab then return board(P, raid, team, ev, boss, called, off, adding, e, y, PW) end
  y = bossRow(P, raid, ev, called, off, adding, y, PW)
  if adding then y = newBossForm(P, raid, ev, e, y, PW) end
  if not boss then return y end
  if off then y = moveRow(P, raid, boss, ev, y, PW) end
  return bossRead(P, boss, team, ev, off, y, PW, raid.id)
end

-- ---------- the Notes tab ----------

local function build(card)
  local V = {}
  card.notesView = V
  V.pane = CreateFrame("Frame", nil, card.body)
  V.scroll, V.child = ns.ScrollArea(V.pane)
  V.scroll:SetPoint("TOPLEFT", V.pane, "TOPLEFT", 0, 0)
  V.scroll:SetPoint("BOTTOMRIGHT", V.pane, "BOTTOMRIGHT", -SB, 4)
  -- the read-only copy box (RaidView's urlBox): focus selects all, Escape lets go, typing puts self.url back
  V.copy = K.InputBox(V.child, 340, 340)
  if V.copy then
    V.copy:SetAutoFocus(false)
    V.copy:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    V.copy:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    V.copy:SetScript("OnTextChanged", function(self, user) if user and self.url then self:SetText(self.url) end end)
  end
  return pane(V, V.child)
end

local function draw(V, ev, raid, PW)
  local y = 6
  -- 1. Your jobs
  local mine = NR.YourJobs(raid, ev.team, ns.NotesMyKeys(), ns.Key, tonightOf(ev))
  local rest = "No job for you in this raid."
  if #mine > 0 then
    local parts = {}
    for i, e in ipairs(mine) do parts[i] = esc(e.boss.name) .. ": " .. esc(e.job.name) end
    rest = table.concat(parts, " \194\183 ")
  end
  -- one line: the heading in the gold token, then right of it the jobs (or the no-job text), wrapping in the rest
  local n = V.lines.n + 1
  local hb = line(V, T.highlightSmall, "Your jobs tonight", 4, y, PW - 8, C.gold, true)
  -- a client that does not measure (no value, or 0) gets the fallback width, as Kit.SetPill does
  local w = tonumber((V.lines[n]:GetStringWidth()))
  if not w or w <= 0 then w = 110 end
  local hw = math.min(PW - 8, math.ceil(w))
  V.lines[n]:SetWidth(hw)
  -- the no-job text stays grey, as before part A
  y = math.max(hb, line(V, T.highlightSmall, rest, 4 + hw + 6, y, PW - 14 - hw, #mine == 0))
  y = y + 6
  -- 2. The sketches line and its copy box
  if (raid.sketches or "") ~= "" then
    y = line(V, T.highlightSmall, esc(raid.sketches), 4, y, PW - 8, true)
    local url = NR.Url(raid.sketches)
    if url and V.copy then
      at(V.copy, 10, -y)
      V.copy:SetWidth(math.min(340, PW - 16))
      V.copy.url = url
      V.copy:SetText(url)
      V.copy:Show()
      y = y + 24
    end
    y = y + 6
  end
  -- 3. The bosses (the choice is kept per raid, the default is the called boss, else the first)
  return bossPane(V, raid, ev.team, ev, y, PW, true) + 6
end

-- ev nil hides the pane.
function ns.DrawNotes(card, ev, layout, top, view)
  local V = rawget(card, "notesView") or build(card)
  reset(V)
  if V.copy then V.copy:Hide() end
  closeGone(V)
  local raid = ev and ns.NotesFor(ev)
  if type(raid) ~= "table" or #raid.bosses == 0 then
    V.pane:Hide()
    return
  end
  local L = layout or ns.Layout()
  top = top or 0
  local IW = L.viewW - 24
  at(V.pane, 12, -top)
  V.pane:SetSize(IW, math.max(1, L.cardH - 6 - top))
  V.pane:Show()
  if V.key ~= ev.key then
    V.key = ev.key
    V.edit, V.err, V.notice = nil, nil, nil
    V.scroll:SetVerticalScroll(0)
  end
  V.child:SetWidth(IW - SB)
  V.child:SetHeight(math.max(10, draw(V, ev, raid, IW - SB)))
  sweep(V)
end

-- ---------- the raid form (the card) ----------

local function raidForm(V, e, y, W)
  for _, f in ipairs({ { "fname", "Name", "name", 200 }, { "fwords", "Match words", "words", 200 },
    { "fsketch", "Sketches line", "sketches", W - 16 } }) do
    y = line(V, T.highlightSmall, f[2], 4, y, W - 8, true)
    inbox(V, f[1], f[4], 4, y, e[f[3]], function(s) e[f[3]] = s end)
    y = y + 26
  end
  -- A change by another officer since the form opened asks first (triage A); Save mine saves with force.
  local function save(owner, force)
    local good, why, info = ns.NotesSave({ op = e.id and "raid.edit" or "raid.add", raid = e.id, name = e.name,
      words = e.words, sketches = e.sketches }, { base = e.base, force = force })
    if good then V.edit = nil end
    if why == "changed" and type(info) == "table" then
      conflictAsk(owner, info, edit(V, function() return save(owner, true) end), closer(V))
      return true
    end
    return good, why
  end
  button(V, "fsave", "Save", 70, 4, y, edit(V, function(owner) return save(owner) end))
  button(V, "fcancel", "Cancel", 70, 78, y, closer(V))
  return errLine(V, y + BTN_H + GAP, W)
end

local function teamMenu(V)
  return asking(function(owner)
    local v = ns.View()
    local names = {}
    for n in pairs(type(v) == "table" and type(v.teams) == "table" and v.teams or {}) do
      if type(n) == "string" then names[#names + 1] = n end
    end
    table.sort(names)
    K.Menu(owner, function(_, root)
      root:CreateButton("No team", edit(V, function() V.team = "" return true end))
      for _, n in ipairs(names) do root:CreateButton(esc(n), edit(V, function() V.team = n return true end)) end
    end)
  end)
end

-- ---------- the officers' "notes" card ----------

-- The officer's head of the card: records used, the orphan line with Save again as me, every draft line.
-- The live records held (deleted marks left out, triage H); a read only, never makes the notes key.
local function liveCount()
  local n = ns.DB().notes
  local recs = type(n) == "table" and type(n.records) == "table" and n.records or {}
  local live = 0
  for _, r in pairs(recs) do
    if type(r) == "table" and type(r.body) == "string" and string.sub(r.body, 1, 2) ~= "X," then live = live + 1 end
  end
  return live
end

local function count(n, one, many) return NR.Num(n) .. " " .. (n == 1 and one or many) end

-- The orphan line: live raids and bosses, deleted marks apart (triage I).
local function orphanText(o)
  local parts = {}
  if (o.raids or 0) > 0 then parts[#parts + 1] = count(o.raids, "raid", "raids") end
  if (o.bosses or 0) > 0 then parts[#parts + 1] = count(o.bosses, "boss", "bosses") end
  if (o.deleted or 0) > 0 then parts[#parts + 1] = count(o.deleted, "deleted mark", "deleted marks") end
  local total = (o.raids or 0) + (o.bosses or 0) + (o.deleted or 0)
  return table.concat(parts, " and ") .. (total == 1 and " was" or " were")
    .. " saved by someone who is no longer an officer."
end

-- Save again as me asks first, naming up to 8 records; with no list (roster not whole) the store answers why.
local function againAsk(V)
  local run = edit(V, function() return ns.NotesSaveAgain() end)
  return asking(function(owner)
    local o = ns.NotesOrphans()
    if type(o) ~= "table" then return run(owner) end
    K.Menu(owner, function(_, root)
      root:CreateTitle("Save again as me:")
      local names = o.names or {}
      for i = 1, math.min(8, #names) do root:CreateTitle(esc(names[i])) end
      if #names > 8 then root:CreateTitle("and " .. NR.Num(#names - 8) .. " more") end
      root:CreateButton("Save again", run)
    end)
  end)
end

local function cardHead(V, y, W)
  y = line(V, T.highlightSmall, NR.Num(liveCount()) .. " of " .. NR.Num(NC.LIMITS.RECORDS) .. " used", 4, y, W - 8,
    true)
  local o = ns.NotesOrphans()
  if type(o) == "table" and (o.raids or 0) + (o.bosses or 0) + (o.deleted or 0) > 0 then
    y = warn(V, orphanText(o), y, W)
    button(V, "again", "Save again as me", 140, 12, y, againAsk(V))
    y = y + BTN_H + GAP
  end
  -- Records with no live raid or boss (triage G): a line and Delete them, which asks once.
  local s = ns.NotesStrays()
  if type(s) == "table" and (s.n or 0) > 0 then
    local what = count(s.n, "record", "records")
    y = warn(V, what .. (s.n == 1 and " has" or " have") .. " no raid or boss.", y, W)
    -- The ask names what it deletes and deletes only the keys it showed (row N).
    button(V, "strays", "Delete them", 100, 12, y, asking(function(owner)
      local now = ns.NotesStrays()
      if type(now) ~= "table" then return end
      local keys, names = now.keys, now.names or {}
      K.Menu(owner, function(_, root)
        root:CreateTitle("Delete " .. count(now.n, "record", "records") .. " with no raid or boss?")
        for i = 1, math.min(8, #names) do root:CreateTitle(esc(names[i])) end
        if now.n > 8 then root:CreateTitle("and " .. NR.Num(now.n - 8) .. " more") end
        root:CreateButton("Delete them", edit(V, function() return ns.NotesDeleteStrays(keys) end))
      end)
    end))
    y = y + BTN_H + GAP
  end
  return draftLines(V, y, W, nil, "c")
end

-- One raid of the list: its name and words, sketches, a line per boss; for an officer Edit, Delete and Bosses.
local function raidEntry(V, r, i, off, y, W)
  y = line(V, T.highlightSmall, esc(r.name) .. ((r.words or "") ~= "" and (" (" .. esc(r.words) .. ")") or ""), 4, y,
    W - 8)
  if (r.sketches or "") ~= "" then y = line(V, T.highlightSmall, "  " .. esc(r.sketches), 4, y, W - 8) end
  for _, b in ipairs(r.bosses or {}) do
    local n = #(b.jobs or {})
    y = line(V, T.highlightSmall, "  " .. esc(b.name) .. ": " .. n .. (n == 1 and " job" or " jobs"), 4, y, W - 8)
  end
  if off then
    button(V, "re" .. i, "Edit", 60, 12, y, edit(V, function()
      V.edit = { kind = "raid", id = r.id, name = clean(r.name), words = clean(r.words), sketches = clean(r.sketches),
        base = ns.NotesRevs() }
      return true
    end))
    button(V, "rd" .. i, "Delete", 70, 76, y, asking(function(owner)
      ask(owner, "Delete " .. esc(r.name) .. "?", { { "Delete raid and its bosses", edit(V, function()
        local good, why = ns.NotesSave({ op = "raid.delete", raid = r.id })
        if good and V.open == r.id then V.open, V.edit = nil, nil end
        return good, why
      end) } })
    end))
    -- While a boss editor is open, only its own raid's Bosses button shows (triage E).
    if not (V.edit and V.edit.kind == "boss" and V.open ~= r.id) then
      button(V, "rb" .. i, "Bosses (" .. #r.bosses .. ")", 100, 150, y, edit(V, function()
        V.open = V.open ~= r.id and r.id or nil
        if V.edit and V.edit.kind ~= "raid" then V.edit = nil end
        return true
      end))
    end
    y = y + BTN_H + GAP
  end
  return y + 6
end

-- The card: the officer's head, notices, the raid form or Add notes raid, the raid list, then the open raid's bosses
-- for the chosen team. An open raid or form whose raid is gone closes with a notice.
local function cardDraw(V, W)
  local raids = ns.NotesView().raids or {}
  local off = officer()
  if not off then V.edit, V.open = nil, nil end
  if V.open and not raidIn(raids, V.open) then
    closeGone(V)
    V.open, V.notice = nil, RAID_GONE
  end
  local e = V.edit
  if e and e.kind == "raid" and e.id and not raidIn(raids, e.id) then V.edit, V.notice, e = nil, RAID_GONE, nil end
  if e and e.kind ~= "raid" and not V.open then V.edit, e = nil, nil end
  local y = 4
  if off then y = cardHead(V, y, W) end
  y = notices(V, y, W)
  if off then
    if e and e.kind == "raid" then
      y = raidForm(V, e, y, W)
    else
      button(V, "addraid", "Add notes raid", 130, 4, y, edit(V, function()
        V.edit = { kind = "raid", name = "", words = "", sketches = "" }
        return true
      end))
      y = y + BTN_H + GAP
    end
    y = y + 4
  end
  if #raids == 0 then y = line(V, T.highlightSmall, ns.Text.NO_NOTES, 4, y, W - 8) end
  for i, r in ipairs(raids) do y = raidEntry(V, r, i, off, y, W) end
  local open = V.open and raidIn(raids, V.open)
  if open then
    V.team = V.team or ""
    y = line(V, T.normal, esc(open.name), 4, y, W - 180)
    button(V, "team", "Team: " .. (V.team == "" and "No team" or esc(V.team)), 160, W - 164, y - 20, teamMenu(V))
    y = bossPane(V, open, V.team, { key = "raid:" .. open.id }, y + 8, W, false)
  end
  return y + 6
end

ns.Cards.notes = {
  officers = true,
  build = function(c)
    local V = {}
    c.notesCard = V
    V.scroll, V.child = ns.ScrollArea(c.body)
    V.scroll:SetPoint("TOPLEFT", c.body, "TOPLEFT", 12, -12)
    V.scroll:SetPoint("BOTTOMRIGHT", c.body, "BOTTOMRIGHT", -SB - 12, 12)
    pane(V, V.child)
  end,
  draw = function(c, view, rows, t, L)
    local V = c.notesCard
    L = L or ns.Layout()
    local W = L.viewW - 24 - SB
    V.child:SetWidth(W)
    reset(V)
    V.child:SetHeight(math.max(10, cardDraw(V, W)))
    sweep(V)
  end,
}
