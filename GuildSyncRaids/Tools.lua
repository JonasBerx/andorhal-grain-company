local _, ns = ...
if not ns.M then return end
local addonName = ... -- this addon's folder name, matched by ns.OnBlockedEvent

-- The officers' tools' logic (the invite plan and click, the invite lists' acting side, the Tonight lists, the whisper;
-- Signups.lua and InvitesView.lua draw them), the soft-reserve Share rules, the raid-day reminder, the invite batch and
-- ns.Demo. Nothing acts without a click but one thing: a guild member's keyword whisper gets one invite, and only
-- while the saved option and a switch (a raid's Keyword click, or /gsraids keyword on; both off by default) are on.
-- With no raid (#279) a full party may be converted first, and a member who had to wait is invited at the next group
-- change or fight's end. InviteClick,
-- ShareClick, Whisper, KeywordClick and KeywordAnnounce run only from OnClick. A whisper only fills the chat box
-- (GuildSync.OpenWhisper sends nothing); Share and Announce only fill the chat box too (ns.OpenChat): the module
-- sends nothing, the player presses Enter. In demo every action is inert. The
-- reminder is one local chat line.

local M, Rules = ns.M, ns.Rules
local DAY, INVITE_PENDING, BATCH_MAX = 86400, 60, 40
local INVITE_KINDS = { primary = true, late = true }
local SHARE_HOLD, CHAT_MAX = 10, 255
local DEMO_LINE = ns.Text.DEMO
local COMBAT_LINE = "In combat: try again after the fight."
local SOURCES = { roster = true, signups = true }
local NOT_IN_GROUP = "Join the raid group to share"
local MEMBER_WHY = ns.Text.LEADS_OFFICER

local function now() return M.Compat.call("GetServerTime") or 0 end
local function call(...) return M.Compat.call(...) end
local function keyOf(name) return (ns.Key and ns.Key(name)) or string.lower(tostring(name or "")) end
local function noPipes(s) return (string.gsub(tostring(s or ""), "|", "")) end
local function demo() return (M.Demo()) == true or ns.DB().demo == true end

-- The player's group, read at click and render time.
local function groupState()
  local inRaid = call("UnitInRaid", "player") ~= nil
  return {
    inRaid = inRaid, inGroup = inRaid or (call("UnitInParty", "player") and true) or false,
    leader = call("UnitIsGroupLeader", "player") and true or false,
    assist = call("UnitIsGroupAssistant", "player") and true or false,
    partyFull = call("C_PartyInfo.IsPartyFull") and true or false,
  }
end
local function inGroupOf(name) return (call("UnitInParty", name) and true) or call("UnitInRaid", name) ~= nil end

-- An event that starts today (local date) or is running now.
local function tonight(ev, t, dateFn)
  if not ev.start then return false end
  if ev.start <= t and t < (ev.finish or ev.start) then return true end
  return dateFn("%Y-%m-%d", ev.start) == dateFn("%Y-%m-%d", t) and (ev.finish or ev.start) > t
end

-- ---------- invite batch ----------

function ns.SetBatch(n)
  if type(n) ~= "number" or n ~= math.floor(n) or n < 1 or n > BATCH_MAX then
    return nil, "the invite batch is a whole number from 1 to " .. BATCH_MAX
  end
  ns.DB().batch = n
  return true
end

-- ---------- invite plan (pure) and click ----------

local NO_ONE_MARKED = "No one left to invite: the others declined, are in another group or were not found."
  .. " Use a row's Invite to ask again."

-- inp: { complete, signups, me, batch, now, pending = { [key] = t }, member(name), inGroupOf(name), inRaid, inGroup,
-- leader (leader or assistant), partyFull, size (the group's member count, me included, or nil),
-- results = { [key] = kind } (optional: a marked sign-up is passed over) }
-- -> { kind = "invite", names } | { kind = "convert", wanted, free } | { kind = "none", why }
-- Free party seats: 0 when full; with size, 5 minus the larger of size and me plus the grouped sign-ups, minus fresh
-- pending invites; without it, 4 minus grouped and pending sign-ups. In a party I lead, more wanted than free converts.
function ns.InvitePlan(inp)
  if not inp.complete then return { kind = "none", why = "Sign-ups still arriving." } end
  if inp.inGroup and not inp.leader then return { kind = "none", why = ns.Text.LEADS_GROUP } end
  local pending, t = inp.pending or {}, inp.now or 0
  local results = inp.results or {}
  local grouped, pendingOut, candidates, marked = 0, 0, {}, 0
  for _, s in ipairs(inp.signups or {}) do
    local name = s.character or ""
    local key = s.key or string.lower(name)
    if name ~= "" and key ~= inp.me then
      local fresh = pending[key] and t - pending[key] < INVITE_PENDING
      if inp.inGroupOf(name) then
        grouped = grouped + 1
      elseif results[key] then
        marked = marked + 1 -- declined, busy or not found this session: only a row's own Invite asks again
      elseif fresh then
        pendingOut = pendingOut + 1
      elseif INVITE_KINDS[s.kind] then
        local row = inp.member(name)
        if row and row.online then candidates[#candidates + 1] = row.name or name end
      end
    end
  end
  local free
  if inp.partyFull then
    free = 0
  elseif type(inp.size) == "number" then
    free = math.max(0, 5 - math.max(inp.size, 1 + grouped) - pendingOut)
  else
    free = math.max(0, 4 - grouped - pendingOut)
  end
  if #candidates == 0 then
    if marked > 0 then return { kind = "none", why = NO_ONE_MARKED } end
    return { kind = "none", why = "No one left to invite: every online primary or late sign-up is grouped or invited." }
  end
  if not inp.inRaid and inp.inGroup and #candidates > free then
    return { kind = "convert", wanted = #candidates, free = free }
  end
  local limit = inp.batch or 5
  if not inp.inRaid then limit = math.min(limit, free) end
  if limit <= 0 then return { kind = "none", why = "The party seats are taken or invited: wait for answers." } end
  local names = {}
  for i = 1, math.min(limit, #candidates) do names[i] = candidates[i] end
  return { kind = "invite", names = names }
end

local pending = {} -- key -> time of the invite, this session only
-- 57 wave 4, this session only, never saved or sent: results key -> "declined" | "busy" | "notfound" (from the
-- invite's system line), invitedBy key -> true for every player this client invited.
local results, invitedBy = {}, {}
-- The blocked-action guard (ADDON_ACTION_BLOCKED / _FORBIDDEN): clicking is true only while the invite loop runs,
-- blocked holds what the game blocked during it, lastClick the keys the last click marked and when.
local clicking, blocked, lastClick = false, nil, nil
-- An ask to convert succeeded in this party and nothing since has seen the group as anything but a party (this
-- session only). Cleared by a click in a raid or alone, and by ns.OnGroupEvent when the group is not a party.
local convertAsked = false
local CONVERT_ASKED = "Asked the game to convert the party to a raid: more players are wanted than the party has seats."
  .. " Click again to invite once it is a raid."
local CONVERT_REPEAT = "Asked the game to convert the party to a raid. It was asked before in this party and the group"
  .. " is a party now: if it does not become a raid, convert by hand."
local CONVERT_NOT_ALLOWED = "The game does not allow converting this party to a raid right now: convert by hand."

-- One click: read the group, plan, act. With signup (a row's Invite) it plans over that one sign-up with a batch
-- of 1; with st (ns.InviteState) over its wanted rows in order (InviteRules.AsSignups). Nothing in combat.
-- Returns the result line.
function ns.InviteClick(ev, signup, st)
  if demo() then return DEMO_LINE end
  local lock = call("InCombatLockdown")
  if lock ~= false then return COMBAT_LINE end -- no answer counts as combat (Group.lua's rule)
  local g = groupState()
  if g.inRaid or not g.inGroup then convertAsked = false end
  local t = now()
  local size = call("GetNumGroupMembers")
  local R = ns.InviteRules
  local list = signup and { signup } or (st and type(R) == "table" and type(R.AsSignups) == "function" and R.AsSignups(st)) or ev.signups
  local action = ns.InvitePlan({
    complete = ev.complete, signups = list, me = ns.MyKey(),
    batch = signup and 1 or (ns.DB().batch or 5), now = t, pending = pending,
    results = (not signup) and results or nil, -- a row's own Invite asks a marked player again
    member = function(name) return ns.Member(name) end,
    inGroupOf = inGroupOf,
    inRaid = g.inRaid, inGroup = g.inGroup, leader = g.leader or g.assist, partyFull = g.partyFull, size = size,
  })
  if action.kind == "convert" then
    local allowed = call("C_PartyInfo.AllowedToDoPartyConversion", true)
    if allowed == false then return CONVERT_NOT_ALLOWED end -- no answer (the call missing) does not block the ask
    -- Report the ask only when the call ran (f1496): ConvertToRaid may be missing or throw.
    -- The same blocked guard as the invite loop: a block during the call is reported, not claimed.
    blocked, clicking, lastClick = nil, true, nil -- a later block must not clear an earlier click's marks
    local good, ran = pcall(M.Compat.Try, "C_PartyInfo.ConvertToRaid")
    clicking = false
    if not good then error(ran, 0) end
    if blocked then return "The game blocked " .. blocked .. ": convert by hand." end
    if not ran then
      return "Converting to a raid is not available on this client: convert by hand."
    end
    local line = convertAsked and CONVERT_REPEAT or CONVERT_ASKED -- a request: the game may refuse it silently
    convertAsked = true
    return line
  end
  if action.kind ~= "invite" then return action.why end
  -- Only names the client took count as invited (f1473): InviteUnit is optional and may be missing or throw.
  -- A block the game reports during the loop means nobody may be counted invited: marks are set only after it.
  local invited = {}
  blocked, clicking = nil, true
  local good, err = pcall(function()
    for _, name in ipairs(action.names) do
      if M.Compat.Try("C_PartyInfo.InviteUnit", name) then invited[#invited + 1] = name end
    end
  end)
  clicking = false
  if not good then error(err, 0) end
  local keys = {}
  if not blocked then
    for _, name in ipairs(invited) do
      local k = keyOf(name)
      pending[k] = t
      invitedBy[k], results[k] = true, nil
      keys[#keys + 1] = k
    end
  end
  lastClick = { keys = keys, t = t }
  if blocked then return "The game blocked " .. blocked .. ": invite by hand." end
  if #invited == 0 then return "The invite is not available on this client: invite by hand." end
  local line = "Invited " .. #invited .. ": " .. ns.Escape(table.concat(invited, ", ")) .. "."
  if type(size) == "number" or g.inRaid then return line end -- the size counts members who did not sign up
  return line .. " The party count cannot see members who did not sign up: if the game refuses invites, click again"
    .. " to convert to a raid."
end

-- ---------- ticket 57: the invite lists' acting side (InviteRules.lua holds the rules) ----------

-- Who sees the invite lists: an officer, or the player leads the group (ns.Leads; missing means officers only).
function ns.SeesInvites()
  local me = ns.MyKey()
  if me and ns.IsOfficer(me) then return true end
  local leads = ns.Leads
  return type(leads) == "function" and leads("player") == true or false
end

local function hasLineup(ev)
  return type(ev) == "table" and type(ev.lineup) == "table" and type(ev.lineup.groups) == "table"
end

-- The saved source when valid, default "roster"; "signups" when ev has no lineup. A read creates nothing.
local demoSource -- the demo's source switch, this session only; never saved

function ns.InviteSource(ev)
  if not hasLineup(ev) then return "signups" end
  if demo() then return demoSource or "roster" end
  local inv = ns.DB().invite
  local s = type(inv) == "table" and inv.source or nil
  return SOURCES[s] and s or "roster"
end

function ns.SetInviteSource(source)
  if not SOURCES[source] then return nil, "the invite source is \"roster\" or \"signups\"" end
  if demo() then
    demoSource = source
    return true
  end
  local db = ns.DB()
  if type(db.invite) ~= "table" then db.invite = {} end
  db.invite.source = source
  return true
end

local lastState = {} -- ev key -> the last state read out of combat, this session only
local staleShown = false -- InviteState answered a stale state since the last fight ended
local function emptyState(source)
  return { source = source, list = {}, standins = {}, extras = {}, stale = true, none = true,
    counts = { total = 0, ["in"] = 0, wrong = 0, invited = 0, online = 0, offline = 0, unknown = 0, extras = 0 } }
end

-- The wanted list against the group at t. In combat the last read for ev (stale), never a fresh one.
function ns.InviteState(ev, t)
  local source = ns.InviteSource(ev)
  local R = ns.InviteRules
  if type(R) ~= "table" then return emptyState(source) end
  local id = ev.key or ev.id or ""
  local roster, kindOf = ns.RaidRoster, ns.GroupKind
  local list, why
  if type(roster) == "function" then list, why = roster() end
  if why == "combat" then
    staleShown = true -- the fight's end redraws with a fresh read
    local last = lastState[id]
    if not last then return emptyState(source) end
    return { source = last.source, list = last.list, standins = last.standins, extras = last.extras,
      counts = last.counts, stale = true }
  end
  local kind
  if type(kindOf) == "function" then kind = kindOf() end
  local st = R.Compare(R.Wanted(ev, source, keyOf, ns.ResolveDiscord), {
    raid = type(list) == "table" and list or nil, kind = kind, me = ns.MyKey(), now = t or now(), pending = pending,
    member = function(name) return ns.Member(name) end, inGroupOf = inGroupOf,
  })
  lastState[id] = st
  return st
end

-- ---------- 57 wave 4: invite results (stage 6) ----------

-- A client global string by name (_G[name]); nil when the client has none. Tests replace ns.ClientString.
function ns.ClientString(name) return _G[name] end

-- A system line (Chat.lua hands over plain strings only) answering an invite this client sent in this session:
-- clears the pending mark at once and marks declined, busy or not found; joined clears any mark. Inert in demo.
local function onSystem(text)
  if demo() then return end
  local R = ns.InviteRules
  local m = R.MatchResult(text, ns.ClientString)
  if not m then return end
  local k = keyOf(m.name) -- the hub key cuts the realm
  if not invitedBy[k] then return end
  pending[k] = nil
  results[k] = (m.kind ~= "joined") and m.kind or nil
  M.RefreshPage()
end
if type(ns.OnChat) == "function" then ns.OnChat("system", onSystem) end

-- "declined" | "busy" | "notfound" | nil for key, this session only; always nil in demo.
function ns.InviteResult(key)
  if demo() then return nil end
  return results[key]
end

-- ---------- 57 wave 4: keyword invites (stage 3) ----------
-- Two gates, both off by default: the saved option (invite.allowKeyword == true) and a switch (memory only: one raid
-- at a time, set by a KeywordClick, or with no raid by /gsraids keyword on, #279). Only while both are on does a
-- whisper's payload get read.

local KW_OFF = "Keyword invites are off."
local KW_REFUSE_OPTION = "Keyword invites are switched off in the options."
local KW_NOT_TONIGHT = "This raid is not tonight: keyword invites stay off."
local KW_ENDED = "This raid has ended: keyword invites stay off."
local KW_NOT_LEADER = ns.Text.LEADS_GROUP
local KW_TAIL = ": a guild member on tonight's list who whispers "
local MISSING_KW = "Raids: the invite is not available on this client: keyword invites are off. Invite by hand."
local ENDED_LINE = "Raids: the raid has ended: keyword invites are off."
local LEFT_LINE = "Raids: you left the group: keyword invites are off."
local GONE_KW_LINE = "Raids: this raid is no longer in the list: keyword invites are off."
local OPTION_OFF_LINE = "Raids: keyword invites are switched off in the options."
local ANY_OFF = "Raids: keyword invites are off."
local SECRET_LINE = "Raids: A whisper could not be read: the game hides chat text from addons in some places"
  .. " (instances, boss fights). Invite by hand there."
local ANNOUNCE_OFF = "Keyword invites are off: switch them on first."
local SLASH_BAD = "Raids: give 1 to 5 keywords, each 1 to 20 characters, with no |, not on or off."
local function blockedKw(f)
  return "Raids: the game blocked " .. noPipes(f) .. ": keyword invites are off. Invite by hand."
end

-- nil, or { id, grouped } for the one raid whose switch is on, or with no raid { any = true, grouped,
-- waiting = ordered { { name, key } } not invited yet, told = { [key] = true } }
local kw
local kwLast -- { key, t } of the last keyword invite
local asked = {} -- raid id -> ordered { { name, key } }, each player once
local secretSaid = false

local function idOf(ev) return ev.key or ev.id end
local function ended(ev, t) return not ev.finish or t >= ev.finish end -- a nil finish counts as ended

-- The store's record of the raid that is on (it may have changed since the click), or nil when it dropped out.
local function currentEv()
  local view = type(ns.View) == "function" and ns.View() or nil
  for _, e in ipairs(type(view) == "table" and view.events or {}) do
    if idOf(e) == kw.id then return e end
  end
  return nil
end

local function allowed()
  local inv = ns.DB().invite
  return type(inv) == "table" and inv.allowKeyword == true
end

-- The option for the switch with no raid: anyone who whispers a keyword, not only a guild member (#283).
local function anyone()
  local inv = ns.DB().invite
  return type(inv) == "table" and inv.keywordAnyone == true
end

-- The saved keywords when valid (words joined by a space; an old single word is a list of one), else "inv"; every
-- read of the keywords goes through here.
local function keyword()
  local inv = ns.DB().invite
  local w = type(inv) == "table" and ns.InviteRules.KeywordWords(inv.keyword) or nil
  return w or "inv"
end

local function quoted() return ns.InviteRules.KeywordQuote(keyword()) end

local function save(field, v)
  local db = ns.DB()
  if type(db.invite) ~= "table" then db.invite = {} end
  db.invite[field] = v
end

-- Switches the keyword off, says line (local only) when given, redraws.
local function off(line)
  kw, kwLast = nil, nil
  if line then ns.Say(line) end
  M.RefreshPage()
end

-- "allowKeyword" (boolean; false clears an active switch) | "keywordAnyone" (boolean) | "keyword" (InviteRules.KeywordWords)
-- -> true | nil, why
function ns.SetInviteOption(name, v)
  if name == "allowKeyword" then
    if type(v) ~= "boolean" then return nil, "allowKeyword is true or false" end
    save("allowKeyword", v)
    if v == false and kw then off(OPTION_OFF_LINE) end
    return true
  elseif name == "keywordAnyone" then
    if type(v) ~= "boolean" then return nil, "keywordAnyone is true or false" end
    save("keywordAnyone", v)
    return true
  elseif name == "keyword" then
    local w, why = ns.InviteRules.KeywordWords(v)
    if not w then return nil, why end
    save("keyword", w)
    return true
  end
  return nil, "unknown invite option"
end

-- /gsraids keyword on|off: the switch with no raid, for any guild member (#279). Returns the line for the slash.
local function anySwitch(want)
  if want == "off" then
    off()
    return ANY_OFF
  end
  if demo() then return DEMO_LINE end
  if not allowed() then return OPTION_OFF_LINE end
  local g = groupState()
  if g.inGroup and not (g.leader or g.assist) then return "Raids: " .. KW_NOT_LEADER end
  kw = { any = true, grouped = g.inGroup, waiting = {}, told = {} }
  M.RefreshPage()
  return "Raids: keyword invites are ON: any " .. (anyone() and "player" or "guild member") .. " who whispers " .. quoted()
    .. " gets an invite. /gsraids keyword off switches them off."
end

-- One click on ev's Keyword button. Turning off the raid that is on comes first and is never refused.
function ns.KeywordClick(ev)
  local id = idOf(ev)
  if kw and kw.id == id then
    off()
    return KW_OFF
  end
  if demo() then return DEMO_LINE end
  if not allowed() then return KW_REFUSE_OPTION end
  local t = now()
  if not tonight(ev, t, date) then return KW_NOT_TONIGHT end
  if ended(ev, t) then return KW_ENDED end
  local g = groupState()
  if g.inGroup and not (g.leader or g.assist) then return KW_NOT_LEADER end
  local old = kw and currentEv() or nil
  kw = { id = id, grouped = g.inGroup }
  local tail = KW_TAIL .. quoted() .. " gets an invite."
  local head = "Keyword invites are ON for " .. noPipes(ev.title)
  if old then return head .. " and off for " .. noPipes(old.title) .. tail end
  return head .. tail
end

-- Read only (the page calls it while drawing): never redraws, speaks or switches off.
function ns.KeywordState(ev)
  local t, list = now(), {}
  local on = kw ~= nil and kw.id == idOf(ev) and not ended(ev, t)
  for _, a in ipairs(asked[idOf(ev)] or {}) do
    -- an asker with a fresh invite or already in my group has had the answer: left out
    local fresh = pending[a.key] and t - pending[a.key] < INVITE_PENDING
    if not fresh and not inGroupOf(a.name) then list[#list + 1] = { name = a.name, key = a.key } end
  end
  return { allowed = allowed(), on = on, keyword = keyword(), asked = list }
end

-- One click: fills the chat box with the guild line; never sends. nil when the box opened, else a line.
function ns.KeywordAnnounce(ev)
  if demo() then return DEMO_LINE end
  if not ns.KeywordState(ev).on then return ANNOUNCE_OFF end
  local prefix, tail = "/g Invites for ", ": whisper me " .. quoted()
  local text = prefix .. ns.Codec.Clean(noPipes(ev.title), math.max(0, CHAT_MAX - #prefix - #tail)) .. tail
  if ns.OpenChat(text) then return nil end
  return "copy this into guild chat: " .. ns.Escape(text)
end

-- The keyword slash: no argument prints the keywords; "on" and "off" are the switch with no raid; 1 to 5 other words
-- set the keywords. Returns the line, also said once.
function ns.KeywordSlash(arg)
  local line
  local function says(now)
    local several = string.find(keyword(), " ", 1, true) ~= nil
    return (several and "Raids: the invite keywords are " or "Raids: the invite keyword is ") .. now .. quoted() .. "."
  end
  local word = type(arg) == "string" and string.lower(string.match(arg, "^%s*(.-)%s*$")) or nil
  if word == "on" or word == "off" then
    line = anySwitch(word)
  elseif arg == nil or word == "" then
    line = says("")
  elseif ns.SetInviteOption("keyword", arg) then
    line = says("now ")
  else
    line = SLASH_BAD
  end
  ns.Say(line)
  return line
end

-- Lists a player who asked but may not be invited now, once per raid; nothing else.
local function ask(name, k)
  local list = asked[kw.id] or {}
  asked[kw.id] = list
  for _, a in ipairs(list) do if a.key == k then return end end
  list[#list + 1] = { name = name, key = k }
  M.RefreshPage()
end

-- One game call under the blocked guard -> M.Compat.Try's answer; blocked holds what the game blocked during it. A
-- call that throws switches the keyword off before the error goes on.
local function kwTry(api, ...)
  blocked, clicking = nil, true
  local good, ran = pcall(M.Compat.Try, api, ...)
  clicking = false
  if not good then
    off()
    error(ran, 0)
  end
  return ran
end

-- An asker who cannot be invited now: a raid lists them; with no raid they wait for retry and the leader is told once.
local function later(name, k)
  if not kw.any then return ask(name, k) end
  for _, a in ipairs(kw.waiting) do if a.key == k then return end end
  kw.waiting[#kw.waiting + 1] = { name = name, key = k }
  if kw.told[k] then return end
  kw.told[k] = true
  ns.Say("Raids: " .. noPipes(name) .. " asked for an invite: not sent yet. It is tried again when the group changes.")
end

-- One InviteUnit for an asker who may be invited. With no raid a full party the player leads is converted first.
local function kwInvite(name, k, t)
  local lock = call("InCombatLockdown")
  if lock ~= false then return later(name, k) end -- no answer counts as combat
  local g = groupState()
  local size = call("GetNumGroupMembers")
  local fresh = 0
  for _, at in pairs(pending) do
    if t - at < INVITE_PENDING then fresh = fresh + 1 end
  end
  local inRaid = g.inRaid
  if inRaid then
    if type(size) ~= "number" or size + fresh >= 40 then return later(name, k) end
  elseif g.partyFull or math.max(type(size) == "number" and size or 1, 1) + fresh >= 5 then
    -- alone with invites out there is no party to convert yet
    if not (kw.any and g.inGroup and g.leader) then return later(name, k) end
    if call("C_PartyInfo.AllowedToDoPartyConversion", true) == false then return later(name, k) end
    local ran = kwTry("C_PartyInfo.ConvertToRaid")
    if blocked then return off(blockedKw(blocked)) end
    if not ran then return later(name, k) end
    inRaid = true -- asked; the game answers in order, so the invite below lands in the raid
  end
  local action = ns.InvitePlan({ complete = true, signups = { { character = name, key = k, kind = "primary" } },
    me = ns.MyKey(), batch = 1, now = t, pending = pending, results = nil,
    -- with no raid the whisper itself shows the player is online: the guild list can be behind
    member = function(n)
      if kw.any then return { name = n, online = true } end
      return ns.Member(n)
    end, inGroupOf = inGroupOf,
    inRaid = inRaid, inGroup = g.inGroup, leader = g.leader or g.assist, partyFull = g.partyFull, size = size })
  if action.kind ~= "invite" then return later(name, k) end
  local ran = kwTry("C_PartyInfo.InviteUnit", name)
  if blocked then return off(blockedKw(blocked)) end
  if not ran then return off(MISSING_KW) end
  pending[k] = t
  invitedBy[k], results[k] = true, nil
  kwLast = { key = k, t = t }
  for i, a in ipairs(kw.any and kw.waiting or {}) do
    if a.key == k then
      table.remove(kw.waiting, i)
      break
    end
  end
  M.RefreshPage()
end

-- No raid: tries the waiting ones again, in the order they asked (a group change, a fight's end).
local function retry()
  if not (kw and kw.any) or demo() or not allowed() then return end
  local list, t = kw.waiting, now()
  kw.waiting = {}
  for _, a in ipairs(list) do
    if not kw then return end -- a blocked or missing call switched it off
    -- one who has left the guild since asking is dropped
    if (ns.Member(a.name) or anyone()) and not inGroupOf(a.name) and not (pending[a.key] and t - pending[a.key] < INVITE_PENDING) then
      kwInvite(a.name, a.key, t)
    end
  end
end

-- CHAT_MSG_WHISPER (Raids.lua routes it here; the event is never compared). Reads the payload only while both gates
-- are on, through Compat.Plain; a secret or non-string text or sender is dropped. The exact keyword from a guild
-- member gets one invite (kwInvite); a raid's switch takes only the members on tonight's list and lists the others
-- it cannot invite, and never converts. Never whispers back or posts.
function ns.OnWhisperEvent(event, text, sender)
  if not kw then return end
  if demo() then return end
  if not allowed() then return off(OPTION_OFF_LINE) end
  local t, ev = now(), nil
  if not kw.any then
    ev = currentEv()
    if not ev then return off(GONE_KW_LINE) end
    if ended(ev, t) then return off(ENDED_LINE) end
  end
  local plain = GuildSync.Compat.Plain(text)
  local who = GuildSync.Compat.Plain(sender)
  if type(plain) ~= "string" or type(who) ~= "string" then
    if not secretSaid then
      secretSaid = true
      ns.Say(SECRET_LINE)
    end
    return
  end
  local R = ns.InviteRules
  if not R.KeywordMatch(plain, keyword()) then return end
  local row = ns.Member(who)
  local name = type(row) == "table" and row.name or nil -- from here on only the guild row's own name is used
  if type(name) == "string" then
    local senderRealm, rowRealm = string.match(who, "%-(.+)$"), string.match(name, "%-(.+)$")
    if senderRealm and string.lower(senderRealm) ~= string.lower(rowRealm or "") then name = nil end -- another player
  else
    name = nil
  end
  if not name then
    -- not in the guild: only the switch with no raid and the option take them, by the name the whisper gave
    if not (kw.any and anyone()) then return end
    name = who
  end
  local k = keyOf(name)
  if k == ns.MyKey() or inGroupOf(name) or (pending[k] and t - pending[k] < INVITE_PENDING) then return end
  if ev then
    local wanted = false
    for _, w in ipairs(ns.InviteState(ev, t).list or {}) do
      if w.key == k then wanted = true end
    end
    if not wanted or results[k] then return ask(name, k) end -- a marked player is asked again only from the row
  end
  kwInvite(name, k, t)
end

-- ADDON_ACTION_BLOCKED / _FORBIDDEN (Raids.lua routes them here). Only this addon or the hub counts. During an invite,
-- convert or sort click it is recorded (an invite click then marks nobody, a sort pass stops); up to INVITE_PENDING
-- after an invite click it clears that click's marks.
function ns.OnBlockedEvent(event, addon, func)
  local a = GuildSync.Compat.Plain(addon)
  local f = GuildSync.Compat.Plain(func)
  a = tostring(a or "")
  if a ~= addonName and a ~= "GuildSync" then return end
  if clicking then
    blocked = noPipes(f)
    return
  end
  local t = now()
  local click = lastClick and t - lastClick.t < INVITE_PENDING
  if click then
    for _, k in ipairs(lastClick.keys) do pending[k] = nil end
    lastClick = nil
  end
  -- The event does not name the blocked call: a fresh keyword invite always counts, and its one line covers a fresh
  -- click's marks cleared above.
  if kwLast and t - kwLast.t < INVITE_PENDING then
    pending[kwLast.key] = nil
    return off(blockedKw(f))
  end
  if click then
    ns.Say("Raids: the game blocked " .. noPipes(f) .. ": invite by hand.") -- one local line, never sent
    M.RefreshPage()
  end
end

-- One click: fills the chat box with the missing names ("/raid " or "/p "); never sends. nil when the box opened,
-- else a line for the caller.
function ns.CopyMissing(ev)
  if demo() then return DEMO_LINE end
  local kindOf = ns.GroupKind
  local kind
  if type(kindOf) == "function" then kind = kindOf() end
  if kind ~= "raid" and kind ~= "party" then return "Join a group to copy the missing list." end
  local R = ns.InviteRules
  if type(R) ~= "table" then return "Nobody is missing." end
  local prefix = kind == "raid" and "/raid " or "/p "
  local text = R.MissingText(ns.InviteState(ev, now()), CHAT_MAX - #prefix)
  if not text then return "Nobody is missing." end
  if ns.OpenChat(prefix .. text) then return nil end
  return "copy this into " .. (kind == "raid" and "raid" or "party") .. " chat: " .. ns.Escape(text)
end

local SORT_NOT_ROSTER = "Sort groups follows the linked roster: switch the list to From roster first."
local SORT_NO_RAID = ns.Text.NO_RAID
local SORT_NOT_LEADER = ns.Text.LEADS
local SORT_UNREAD = "The raid could not be read: try again."
local SORT_MATCH = "The groups already match the roster."
local SORT_NO_CALL = "Moving players is not available on this client: move them by hand."

-- One click (ev needs ev.lineup): moves the raid's members toward the linked roster's groups, one planner pass
-- (InviteRules.SortPlan) sent in its order; never queued or repeated, nothing in combat. The line reports the moves
-- sent, never moves arrived. Returns the result line.
function ns.SortClick(ev)
  if demo() then return DEMO_LINE end
  local lock = call("InCombatLockdown")
  if lock ~= false then return COMBAT_LINE end -- no answer counts as combat (Group.lua's rule)
  if ns.InviteSource(ev) ~= "roster" then return SORT_NOT_ROSTER end -- "roster" implies a lineup
  local kind = ns.GroupKind()
  if kind ~= "raid" then return SORT_NO_RAID end
  local g = groupState()
  if not (g.leader or g.assist) then return SORT_NOT_LEADER end
  local rows, why = ns.RaidRoster()
  if type(rows) ~= "table" or why ~= nil then return SORT_UNREAD end
  local raid = {}
  for i, r in ipairs(rows) do
    local index = tonumber(type(r.unit) == "string" and r.unit:match("^raid(%d+)$") or nil)
    if not index then return SORT_UNREAD end
    raid[i] = { key = r.key, index = index, group = r.group }
  end
  local n = call("GetNumGroupMembers")
  if type(n) ~= "number" then return SORT_UNREAD end
  if #rows < math.min(n, 40) then
    return "The raid list is still loading (" .. #rows .. " of " .. n .. " read): try again in a moment."
  end
  local R = ns.InviteRules
  local plan = R.SortPlan(raid, R.Wanted(ev, "roster", keyOf).list, math.min(#ev.lineup.groups, 8))
  local total = #plan.moves
  if total == 0 then
    local st = ns.InviteState(ev)
    local wrong = st.counts and st.counts.wrong or 0
    if wrong == 0 then return SORT_MATCH end
    return "Nothing can be moved from here for the " .. wrong .. " in the wrong group: move them by hand."
  end
  -- The same blocked guard as the invite and convert clicks: a block stops the pass and is reported.
  local sent = 0
  blocked, clicking, lastClick = nil, true, nil
  local good, err = pcall(function()
    for _, mv in ipairs(plan.moves) do
      local ran
      if mv.kind == "swap" then
        ran = M.Compat.Try("SwapRaidSubgroup", mv.index, mv.other)
      else
        ran = M.Compat.Try("SetRaidSubgroup", mv.index, mv.group)
      end
      if not ran or blocked then return end
      sent = sent + 1
    end
  end)
  clicking = false
  if not good then error(err, 0) end
  if blocked then
    return "The game blocked " .. blocked .. " after " .. sent .. " of " .. total .. (total == 1 and " move" or " moves")
      .. ": move the rest by hand."
  end
  if sent == 0 then return SORT_NO_CALL end
  if sent < total then
    return "Sent " .. sent .. " of " .. total .. " group moves, then the game had no move call: move the rest by hand."
  end
  return "Sent " .. sent .. " group move" .. (sent == 1 and "" or "s")
    .. ". The wrong-group count updates when the game moves them: click again while any are left."
end

local lastGroupRedraw -- when OnGroupEvent last asked for a redraw
-- GROUP_ROSTER_UPDATE: first, while a convert ask is held (and only then, so no unit is read otherwise), in any
-- combat state and on any tab, the ask is cleared unless the group is a party (ns.GroupKind, its only read); then,
-- also before the combat return and only while a keyword switch is on, the keyword goes off when its raid has ended
-- or when the player left the group after being in one, and with no raid the waiting askers are tried again (#279);
-- then one page redraw at most once a second, out of combat, on the Sign-ups, Groups or Tonight tab.
function ns.OnGroupEvent(event)
  if convertAsked then
    local kind = type(ns.GroupKind) == "function" and ns.GroupKind() or nil
    if kind ~= "party" then convertAsked = false end
  end
  if kw then
    local ev = not kw.any and currentEv() or nil
    if ev and ended(ev, now()) then
      off(ENDED_LINE)
    elseif groupState().inGroup then
      kw.grouped = true
    elseif kw.grouped then
      off(LEFT_LINE)
    end
  end
  retry()
  local lock = call("InCombatLockdown")
  if lock ~= false then return end
  local ps = ns.PageState
  local tab = type(ps) == "table" and ps.tab or nil
  if tab ~= nil and tab ~= "signups" and tab ~= "groups" and tab ~= "tonight" then return end
  local t = now()
  if lastGroupRedraw and t - lastGroupRedraw < 1 then return end
  lastGroupRedraw = t
  M.RefreshPage()
end

-- ---------- the Tonight lists (InvitesView.lua draws notSigned; notIn is no longer drawn) ----------

ns.Tonight = tonight

-- ---------- #295 the run words: the Tonight strip's steps from a macro or key ----------
-- /gsraids invite, setup, ready and next each run one step of the strip and say its line. The steps are ns.RunInvite
-- (here), ns.SetupClick (Setup.lua), ns.RunReady (ReadyView.lua) and ns.RunNext (NotesView.lua); the strip's buttons
-- run the same ones (so does the marker bar's run row, MarkerBar.lua). invite and next work on tonight's raid, (ev) -> the button's
-- line; setup and ready work in any group you lead, with or without a raid on the calendar (d247). Nothing runs but
-- from the typed word or a click on the marker bar's run row.

local NO_TONIGHT = "No raid is on tonight."
local INCOMPLETE = "Tonight's raid has no complete sign-up list yet: load the raid data first."
ns.RunUsage = "/gsraids invite and /gsraids next run on tonight's raid (Invite next; Call this boss for the next boss of"
  .. " the notes); /gsraids setup and /gsraids ready run for any group you lead (Setup; the game's ready check, and in a"
  .. " raid the raid's addons asked again)"
local RUN_STEP = { invite = { "RunInvite", true }, next = { "RunNext", true }, setup = { "SetupClick" },
  ready = { "RunReady" } } -- word -> { step in ns, needs tonight's raid }

-- The raid the Tonight tab shows: of the raids ns.Tonight calls tonight, the one that starts first. ev, count | nil.
function ns.TonightRaid()
  local view = ns.View()
  local t = now()
  local best, n = nil, 0
  for _, ev in ipairs(type(view) == "table" and type(view.events) == "table" and view.events or {}) do
    if type(ev) == "table" and ns.Tonight(ev, t, date) then
      n = n + 1
      if not best or (type(ev.start) == "number" and type(best.start) == "number" and ev.start < best.start) then
        best = ev
      end
    end
  end
  return best, n
end

-- The Invite next click on ev: the strip's button and /gsraids invite both run it. For an officer or the group's
-- leader on a complete raid, with the group read now.
function ns.RunInvite(ev)
  if not ns.SeesInvites() then return MEMBER_WHY end
  if not ev.complete then return INCOMPLETE end
  local st = ns.InviteState(ev)
  return ns.InviteClick(ev, nil, type(st) == "table" and st or nil)
end

-- One word's line: its step's answer; for invite and next on tonight's raid, with the raid named when two are on
-- tonight. nil for another word.
function ns.RunWord(word)
  local run = RUN_STEP[word]
  local step = run and ns[run[1]]
  if type(step) ~= "function" then return nil end
  local ev, n
  if run[2] then
    ev, n = ns.TonightRaid()
    if not ev then return NO_TONIGHT end
  end
  local line = step(ev)
  if type(line) ~= "string" then line = "Done." end
  if n and n > 1 then
    line = ns.Escape(tostring(ev.title or "A raid")) .. ", the next of " .. n .. " raids tonight: " .. line
  end
  return line
end

-- The slash word: says the line.
function ns.RunSlash(word)
  local line = ns.RunWord(word)
  if line then ns.Say("Raids: " .. line) end
end

-- The two Tonight lists of ev for me at t: notIn = online primary and late sign-ups not in my group, not invited in
-- the last minute, not me ({ name, s }); notSigned = online no-answers, not me ({ name }); mayInvite = out of a group,
-- or leader, or assistant. Reads the roster and the group; changes nothing.
function ns.TonightLists(ev, me, t, dateFn) -- dateFn kept for the seam; the caller asks ns.Tonight
  local notIn, notSigned = {}, {}
  -- a Discord-only sign-up that resolves to a guild character (#292) is a character sign-up here
  local signups = type(ns.InviteRules) == "table" and ns.InviteRules.Resolved(ev.signups, ns.ResolveDiscord) or ev.signups or {}
  for _, s in ipairs(signups) do
    local name = s.character or ""
    local k = s.key or keyOf(name)
    local fresh = pending[k] and t - pending[k] < INVITE_PENDING
    if name ~= "" and INVITE_KINDS[s.kind] and k ~= me and not fresh then
      local row = ns.Member(name)
      if row and row.online and not inGroupOf(name) then notIn[#notIn + 1] = { name = row.name or name, s = s } end
    end
  end
  for _, name in ipairs(ev.noAnswer or {}) do
    local row = ns.Member(name)
    if row and row.online and keyOf(name) ~= me then notSigned[#notSigned + 1] = { name = row.name or name } end
  end
  local g = groupState()
  return { notIn = notIn, notSigned = notSigned, mayInvite = ((not g.inGroup) or g.leader or g.assist) and true or false }
end

-- The whisper: the module's own words plus the title with every | stripped (f1458). Never Escape'd: the player
-- sends what the box holds. Only fills the chat box (OpenWhisper sends nothing); inert in demo.
function ns.Whisper(name, text)
  if demo() then return end
  if ns.OpenWhisper(name, text) ~= "tell" then ns.Say("/w " .. name .. " " .. text) end
end

-- ---------- soft-reserve Share (fills the chat box only; the module sends nothing) ----------

-- Opens the chat box with text (its "/raid " or "/p " prefix switches the box's channel). Both calls are FrameXML
-- and optional apis; true when one ran. Tests replace ns.OpenChat.
function ns.OpenChat(text)
  if M.Compat.Try("ChatFrameUtil.OpenChat", text) then return true end
  return M.Compat.Try("ChatFrame_OpenChat", text) and true or false
end

-- nil when ev has no sr (no row); else true, or false and the why.
function ns.ShareState(ev)
  if not ev or not ev.sr then return nil end
  local g = groupState()
  if not g.inGroup then return false, NOT_IN_GROUP end
  local me = ns.MyKey()
  if g.leader or g.assist or (me and ns.IsOfficer(me)) then return true end
  return false, MEMBER_WHY
end

local lastShare -- when Share last opened the box, this session only

-- One click: nil when the chat box opened, else a line (without "Raids: ") for the caller to say once. Never says
-- anything itself.
function ns.ShareClick(ev)
  if demo() then return DEMO_LINE end
  local on, why = ns.ShareState(ev) -- again at click time: the group may have changed since the draw
  if on == nil then return "this raid has no soft reserve link" end
  if not on then return why end
  local t = now()
  if lastShare and t - lastShare < SHARE_HOLD then return "wait a few seconds before sharing again" end
  local inRaid = groupState().inRaid
  local prefix = inRaid and "/raid " or "/p "
  -- never cut; ns.SrUrl keeps it to 200 printable bytes with no |; escapes in uppercase hex (%f0 -> %F0)
  local url = (string.gsub(ev.sr, "%%(%x%x)", function(h) return "%" .. string.upper(h) end))
  local room = CHAT_MAX - #prefix - #"Soft reserve for " - #": " - #url
  local text = "Soft reserve for " .. ns.Codec.Clean(noPipes(ev.title), math.max(0, room)) .. ": " .. url
  lastShare = t
  if ns.OpenChat(prefix .. text) then return nil end
  return "copy this into " .. (inRaid and "raid" or "party") .. " chat: " .. text
end

-- ---------- raid-day reminder (every member) ----------

-- One line when a team I am on (active or bench) raids today and I have no sign-up; incomplete events are skipped
-- (my sign-up may sit in a part not held yet, f1454).
function ns.ReminderLine(view, meKey, t, dateFn)
  if not meKey or not view then return nil end
  local mine = {}
  for name, team in pairs(view.teams or {}) do
    for _, list in ipairs({ team.active or {}, team.bench or {} }) do
      for _, n in ipairs(list) do if keyOf(n) == meKey then mine[name] = true end end
    end
  end
  local first, more = nil, 0
  for _, ev in ipairs(view.events or {}) do
    if ev.complete and not ev.inGame and mine[ev.team] and tonight(ev, t, dateFn) and Rules.Status(ev, meKey).state == "none" then
      if first then more = more + 1 else first = ev end
    end
  end
  if not first then return nil end
  return "Raids: your team raids today: " .. ns.Escape(first.title or "?") .. " at " .. dateFn("%H:%M", first.start)
    .. " (" .. ns.Escape(first.team or "?") .. "), and you have not signed up on Discord (Raid-Helper)"
    .. (more > 0 and (" (+" .. more .. " more)") or "") .. "."
end

local reminded = false
M.On("rosterRead", function(partial)
  if partial or reminded then return end
  reminded = true
  local text = ns.ReminderLine(ns.View(), ns.MyKey(), now(), date)
  if text then ns.Say(text) end
end)

-- ---------- demo (pure; R5 wires it) ----------

local DEMO_GUILD = {
  { name = "Borin Ash", class = "Warrior" }, { name = "Cela Moor", class = "Priest" },
  { name = "Dain Holt", class = "Rogue" }, { name = "Edda Frost", class = "Mage" },
  { name = "Fenn Ray", class = "Hunter" }, { name = "Gale Stone", class = "Paladin" },
  { name = "Hal Brook", class = "Warlock" }, { name = "Ivo Pike", class = "Druid" },
  { name = "Jora Venn", class = "Shaman" }, { name = "Kip Lowe", class = "Warrior" },
}
local DEMO_ROLES = { Warrior = "Tank", Priest = "Healer", Paladin = "Healer", Druid = "Healer", Shaman = "Healer",
  Rogue = "Melee DPS", Mage = "Ranged DPS", Hunter = "Ranged DPS", Warlock = "Ranged DPS" }
local DEMO_KINDS = { "primary", "primary", "primary", "late", "tentative", "bench", "absence" }
local DEMO_SR = "https://softres.it/raid/demo"

-- A made-up two-team calendar from guild (a list of { name, class }; built-in names when nil), as records in the
-- store's shape, and its first event. Every time comes from now; no client call. The first event starts at now, so it
-- is this week on any weekday; the others are 2, 7 and 9 days on.
function ns.Demo(guild, t)
  guild = (guild and #guild > 0) and guild or DEMO_GUILD
  local half = math.max(1, math.floor(#guild / 2))
  local teams = { { name = "Team 1", colour = 1, active = {}, bench = {} },
    { name = "Team 2", colour = 2, active = {}, bench = {} } }
  for i, m in ipairs(guild) do
    local team = teams[i <= half and 1 or 2]
    local list = (#team.active < 8) and team.active or team.bench
    list[#list + 1] = m.name
  end
  local titles = { "Molten Core", "Onyxia's Lair", "Blackwing Lair", "Zul'Gurub" }
  local events = {}
  for i, offset in ipairs({ 0, 2, 7, 9 }) do
    local teamNo = (i % 2 == 1) and 1 or 2
    local signups = {}
    for j, m in ipairs(guild) do
      if (j <= half) == (teamNo == 1) then
        signups[#signups + 1] = { character = m.name, discord = "", role = DEMO_ROLES[m.class] or "Melee DPS",
          class = m.class or "", kind = DEMO_KINDS[(j + i) % #DEMO_KINDS + 1] }
      end
    end
    events[i] = { id = "90000000000000000" .. i, team = teams[teamNo].name, title = titles[i],
      start = t + offset * DAY, finish = t + offset * DAY + 3 * 3600, url = "", signups = signups,
      sr = (i == 1) and DEMO_SR or nil }
  end
  local cal = { generatedAt = t, dataAt = t, count = #events, events = events, teams = teams }
  local plan = Rules.Plan(cal, {}, t, "demo")
  local records = {}
  for key, body in pairs(plan and plan.put or {}) do records[key] = { rev = t, hash = "", by = "demo", body = body } end
  return records, events[1]
end

-- Made-up pulls for the demo's tonight raid ev (Molten Core) over the made-up guild list: 5 pulls from start + 14 min,
-- 4 kills and a wipe. Every primary or late sign-up is at every pull but two: the second last joins from the third
-- pull, the last is at none. The first guild member with no sign-up on ev is at every pull. GUIDs are made up.
-- Built in memory only (Pulls.lua's ns.PullList reads it); never saved, never sent.
local DEMO_PULLS = { { 663, "Lucifron", true }, { 664, "Magmadar", true }, { 665, "Gehennas", false },
  { 665, "Gehennas", true }, { 666, "Garr", true } }
local function demoPulls(ev, list)
  if not ev then return {} end
  local guid, onRaid, signed = {}, {}, {}
  for i, m in ipairs(list) do guid[m.name] = string.format("Player-0-DEMO0%03d", i) end
  for _, s in ipairs(ev.signups) do
    onRaid[s.character] = true
    if s.kind == "primary" or s.kind == "late" then signed[#signed + 1] = s.character end
  end
  local unsigned
  for _, m in ipairs(list) do if not onRaid[m.name] then unsigned = m.name break end end
  local pulls = {}
  for i, b in ipairs(DEMO_PULLS) do
    local people = {}
    for j, name in ipairs(signed) do
      if j < #signed - 1 or (j == #signed - 1 and i >= 3) then people[#people + 1] = { guid = guid[name], name = name } end
    end
    if unsigned then people[#people + 1] = { guid = guid[unsigned], name = unsigned } end
    pulls[i] = { at = ev.start + (14 + (i - 1) * 22) * 60, encounterID = b[1], name = b[2], difficultyID = 9,
      groupSize = 40, success = b[3], duration = b[3] and 150 or 95, snapAge = 20, people = people }
  end
  return pulls
end

-- A made-up ready check for the demo's tonight raid ev at t (ReadyView.lua draws it): 2 minutes ago, led by the
-- player when an officer, else by the first made-up sign-up (f6713), one row per primary or late sign-up.
-- The answered rows cycle through four made-up reads (ReadyData ids):
-- no flask with fire res 112, no food, everything with fire res 100, no world buffs; the last two rows did not
-- answer, and the three before them were read from the raid (#178's leader scan, d174: scanned, no fire). heard is
-- the number of answered rows; the fire res mark is 100. own is the player's made-up read. combat is the variant the
-- Ready tab draws while the player is in combat (d174): the scan could not run, so the scanned rows have no answer and
-- the head line says why. Built in memory only; nothing is read from the client's buffs, nothing is sent.
local DEMO_READS = {
  { flask = {}, elixir = { 17538 }, food = { 1248422 }, world = { 22888, 15366 }, fire = 112 },
  { flask = { 17626 }, elixir = { 17538, 17539 }, food = {}, world = { 22888 }, fire = 64 },
  { flask = { 17626 }, elixir = { 17539 }, food = { 1248422 }, world = { 22888, 15366 }, fire = 100 },
  { flask = { 17626 }, elixir = { 17538 }, food = { 1248422 }, world = {}, fire = 31 },
}
-- The raid check per demo read (#267): the red marks sit on reads that already miss a buff, so the counts stay.
local DEMO_CHECKS = { { version = "1.0.0", dur = 22, reag = 14 }, { version = "0.9.0", dur = 81, reag = 0 },
  { version = "1.0.0", dur = 100, reag = 20 }, { version = "1.0.0", dur = 64 } }
local function demoReady(ev, t)
  local me = noPipes(GuildSync.Compat.Plain(call("UnitName", "player")))
  local ready = { checkAt = t - 120, checkLeader = ns.MyKey(), leader = { name = me }, rows = {}, heard = 0, mark = 100,
    mine = "1.0.0",
    own = { flask = {}, elixir = { 17538 }, food = { 1248422 }, world = { 22888, 15366 }, fire = 47 } }
  local signed = {}
  for _, s in ipairs(ev and ev.signups or {}) do
    if s.kind == "primary" or s.kind == "late" then signed[#signed + 1] = s.character end
  end
  local mine = ns.MyKey()
  if not (mine and ns.IsOfficer(mine)) and signed[1] then
    ready.checkLeader, ready.leader = keyOf(signed[1]), { name = signed[1] }
  end
  for i, name in ipairs(signed) do
    local row = { name = name, key = keyOf(name), mine = false, cannot = false }
    if i <= #signed - 2 then
      local r = DEMO_READS[(i - 1) % #DEMO_READS + 1]
      row.report = { flask = r.flask, elixir = r.elixir, food = r.food, world = r.world, fire = r.fire }
      if i > #signed - 5 then row.report.fire, row.scanned = nil, true
      else row.check = DEMO_CHECKS[(i - 1) % #DEMO_CHECKS + 1] end
      ready.heard = ready.heard + 1
    end
    ready.rows[i] = row
  end
  local combat = {}
  for k, v in pairs(ready) do combat[k] = v end
  combat.scanWhy, combat.rows = "combat", {}
  for i, row in ipairs(ready.rows) do
    local copyRow = {}
    for k, v in pairs(row) do copyRow[k] = v end
    if row.scanned then copyRow.report, copyRow.scanned = nil, nil end
    combat.rows[i] = copyRow
  end
  ready.combat = combat
  return ready
end

-- The demo state (Raids.lua's demo field holds the hub's guild and time): records from ns.Demo over the made-up
-- members (sorted by key, so the same guild gives the same calendar), their roster rows, the tonight raid's made-up
-- pulls and its made-up ready check, built on first read and kept in the state. nil when demo is off; empty when the
-- hub has no state for this module.
local DEMO_EMPTY = { records = {}, rows = {}, pulls = {} }
function ns.DemoData()
  local on, st = M.Demo()
  if not on then return nil end
  if type(st) ~= "table" then return DEMO_EMPTY end
  if not st.records then
    local members = type(st.guild) == "table" and type(st.guild.members) == "table" and st.guild.members or {}
    local keys, list, rows = {}, {}, {}
    for k in pairs(members) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    for _, k in ipairs(keys) do
      local m = members[k]
      if type(m) == "table" and type(m.name) == "string" then
        local cls = tostring(m.class or "")
        list[#list + 1] = { name = m.name, class = string.upper(cls:sub(1, 1)) .. string.lower(cls:sub(2)) }
        local key = ns.Key(m.name)
        if key then rows[key] = { name = m.name, class = m.class, online = m.online and true or false, rankIndex = m.rankIndex } end
      end
    end
    -- never ns.Demo's built-in names: an empty made-up guild gives an empty calendar
    local records, tonightEv = {}, nil
    if #list > 0 then records, tonightEv = ns.Demo(list, tonumber(st.now) or now()) end
    st.records, st.rows, st.pulls = records, rows, demoPulls(tonightEv, list)
    st.ready = demoReady(tonightEv, tonumber(st.now) or now())
  end
  return st
end

-- The hub's demo switch redraws the page (demo data on, the real store off).
M.On("demo", function() M.RefreshPage() end)

-- A fight's end tries the waiting keyword askers, and redraws the page only when the invite lists answered a stale
-- state during it (Raids.lua runs the listeners).
local afterCombat = ns.AfterCombat
if type(afterCombat) == "function" then
  afterCombat(function()
    retry()
    if not staleShown then return end
    staleShown = false
    M.RefreshPage()
  end)
end
