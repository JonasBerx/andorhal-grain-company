-- GuildSyncRaids: the guild's raid calendar (Raid-Helper) in the GuildSync window. An officer pastes the string the
-- website's /officers/ "Copy for the game" builds; the module shares it on GuildSync's comms (domain "raids") and every
-- member sees the raids, sign-ups and team lists read-only. This file is the host: it registers the module, captures
-- the GuildSync reads the other files use, owns the SavedVariable and the slash command.
-- Files (TOC order): Raids (host), Decode (GSR1 decoder), Codec (record bodies), Rules (pure rules), PullRules (pure
-- pull rules), ReadyData (the ready check's buff table), ReadyRules (pure ready rules), Store (domain, share), Pulls
-- (the pull recorder), Ready (the ready check: own read, state), Page (the Raids page), RaidList, RaidView, Signups,
-- PullsView (the Pulls tab), ReadyView (the Ready check on the Tonight tab), Paste (its cards), Tools (officers' tools,
-- reminder, demo),
-- Search (the hub search's Raids group).
-- Stubs from F1, each filled by its owner ticket (TOC order): RosterRules (56), WishRules (58), LootRules (59),
-- RollRules (60), NotesCodec (61), NotesRules (61), InviteRules (57), Items, Group, Nights, Chat (F's libraries),
-- WishStore (58), Loot (59), SessionWire (60), LootPolicy (60), NotesStore (61), GroupsView (56), RosterEdit (56),
-- WishCard (58), LootView (59), LootWindow (60), RollPopup (60), NotesView (61), JobCard (61), InvitesView (57).
-- Stubs from the wave 4 skeleton: WishTip (58), LootBoard (60).

local _, ns = ...

-- Delegates are looked up at call time: later files define them, and a test may replace them.
local function slash(rest) if ns.Slash then ns.Slash(rest) end end
-- The pull recorder's events, exactly main's; no new event reaches it.
local PULL = { GROUP_ROSTER_UPDATE = true, PLAYER_REGEN_ENABLED = true, PLAYER_ENTERING_WORLD = true,
  ENCOUNTER_START = true, ENCOUNTER_END = true }
-- The new events, each to its owner's delegate (WIRE.md): chat (F Chat), items (F Items), the loot window (60), the
-- boss loot (59), the fight (61), the blocked guard (57), the worn and carried items (58, the "has it" mark). Two old
-- events are routed too, after the pull recorder and the ready check took them: the fight's end (61) and the roster
-- change (57, a page redraw). Wave 4: the boss's end (61, the job card follows the fight; after the pull recorder), a
-- whisper (57, keyword invites; 57 reads the payload through GuildSync.Compat.Plain itself) and the loot history's
-- drops (59).
local ROUTE = { CHAT_MSG_LOOT = "OnChatEvent", CHAT_MSG_SYSTEM = "OnChatEvent", CHAT_MSG_RAID = "OnChatEvent",
  CHAT_MSG_RAID_LEADER = "OnChatEvent", CHAT_MSG_RAID_WARNING = "OnChatEvent", CHAT_MSG_PARTY = "OnChatEvent",
  CHAT_MSG_PARTY_LEADER = "OnChatEvent", GET_ITEM_INFO_RECEIVED = "OnItemEvent", ITEM_DATA_LOAD_RESULT = "OnItemEvent",
  LOOT_OPENED = "OnLootWindow", LOOT_CLOSED = "OnLootWindow", ENCOUNTER_LOOT_RECEIVED = "OnEncounterLoot",
  PLAYER_REGEN_DISABLED = "OnFightEvent", PLAYER_REGEN_ENABLED = "OnFightEvent",
  ADDON_ACTION_BLOCKED = "OnBlockedEvent", ADDON_ACTION_FORBIDDEN = "OnBlockedEvent",
  PLAYER_EQUIPMENT_CHANGED = "OnWishEvent", BAG_UPDATE_DELAYED = "OnWishEvent",
  GROUP_ROSTER_UPDATE = "OnGroupEvent", ENCOUNTER_END = "OnFightEvent", CHAT_MSG_WHISPER = "OnWhisperEvent",
  LOOT_HISTORY_UPDATE_DROP = "OnLootHistory" }
-- The listeners of ns.AfterCombat (below): each runs when a fight ends, after the delegates above.
local afterCombat = {}
-- Each delegate runs under M.Safe on its own, so a failing pull recorder never stops the ready check, or the reverse.
local function onEvent(event, ...)
  if PULL[event] and ns.OnPullEvent then ns.M.Safe(ns.OnPullEvent, event, ...) end
  if (event == "READY_CHECK" or event == "GROUP_ROSTER_UPDATE") and ns.OnReadyEvent then
    ns.M.Safe(ns.OnReadyEvent, event, ...)
  end
  local fn = ROUTE[event] and ns[ROUTE[event]]
  if type(fn) == "function" then ns.M.Safe(fn, event, ...) end
  if event == "PLAYER_REGEN_ENABLED" then
    for _, listener in ipairs(afterCombat) do ns.M.Safe(listener) end
  end
end

local M = GuildSync and GuildSync.RegisterModule({
  id = "raids",
  title = "Raids",
  version = "0.5",
  needs = 13,
  page = {
    title = "Raids",
    icon = "Interface\\Icons\\INV_Misc_Book_11",
    build = function(frame) if ns.BuildPage then ns.BuildPage(frame) end end,
    refresh = function(frame) if ns.RefreshPage then ns.RefreshPage(frame) end end,
  },
  slash = slash,
  -- The pull recorder (Pulls.lua): the group snapshot out of combat, and the boss pulls. The ready check (Ready.lua):
  -- READY_CHECK, and the raid roster on GROUP_ROSTER_UPDATE. Then the new events in ROUTE above.
  events = { "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED", "PLAYER_ENTERING_WORLD", "ENCOUNTER_START", "ENCOUNTER_END",
    "READY_CHECK", "CHAT_MSG_LOOT", "CHAT_MSG_SYSTEM", "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER", "CHAT_MSG_RAID_WARNING",
    "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT", "LOOT_OPENED",
    "LOOT_CLOSED", "ENCOUNTER_LOOT_RECEIVED", "PLAYER_REGEN_DISABLED", "ADDON_ACTION_BLOCKED",
    "ADDON_ACTION_FORBIDDEN", "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_DELAYED", "CHAT_MSG_WHISPER",
    "LOOT_HISTORY_UPDATE_DROP" },
  onEvent = onEvent,
  -- The Officers page's Roles block (API 12, issue #152): ns.OfficerRoles below, looked up at call time.
  officer = { roles = function() return ns.OfficerRoles and ns.OfficerRoles() end },
  -- The hub search (API 8): ns.SearchFind (Search.lua), looked up at call time.
  search = { find = function(text) return ns.SearchFind and ns.SearchFind(text) end },
  selftest = function()
    if not ns.Selftest then return "wait", "not ready" end
    return ns.Selftest()
  end,
  status = function()
    if not ns.Status then return "no raid data yet" end
    return ns.Status()
  end,
  onLogin = function()
    if ns.NightsLogin then ns.M.Safe(ns.NightsLogin) end
    if ns.Login then ns.Login() end
    if ns.PullsLogin then ns.PullsLogin() end
    if ns.LootLogin then ns.M.Safe(ns.LootLogin) end -- the loot log's prune (59)
    if ns.WishLogin then ns.M.Safe(ns.WishLogin) end -- the wish list's "has it" marks (58)
  end,
  -- /gsync demo: the hub's made-up guild and its time; Tools.lua builds the calendar from them on first read
  -- (ns.DemoData), so a call made while this file registers still works. Never saved, never sent.
  demo = function(guild, now) return { guild = guild, now = now } end,
  apis = { "GetServerTime", optional = { "C_PartyInfo.InviteUnit", "C_PartyInfo.ConvertToRaid",
    "C_PartyInfo.IsPartyFull", "UnitInParty", "UnitInRaid", "UnitIsGroupLeader", "UnitIsGroupAssistant",
    "ChatFrameUtil.OpenChat", "ChatFrame_OpenChat", "UnitGUID", "UnitName", "UnitExists", "InCombatLockdown",
    "IsInInstance", "C_InstanceEncounter.IsEncounterInProgress", "C_UnitAuras.GetAuraDataByIndex",
    "C_Secrets.ShouldAurasBeSecret", "C_Secrets.ShouldUnitAuraIndexBeSecret", "UnitResistance",
    "C_ChatInfo.InChatMessagingLockdown", "C_Item.GetItemInfo", "C_Item.GetItemInfoInstant",
    "C_Item.RequestLoadItemDataByID", "GetNumLootItems", "GetLootSlotLink", "GetRaidRosterInfo", "GetNumGroupMembers",
    "IsInRaid", "C_PartyInfo.CanInvite", "C_PartyInfo.AllowedToDoPartyConversion", "hooksecurefunc",
    "C_Item.IsItemDataCachedByID", "C_Item.GetItemIconByID", "C_Item.DoesItemExistByID", "UnitIsConnected", "IsInGuild",
    "UnitIsVisible", "C_ChatInfo.SendChatMessage", "C_RestrictedActions.IsAddOnRestrictionActive", "C_Item.GetItemQualityColor",
    "RandomRoll", "C_Item.GetItemCount", "C_Item.IsEquippedItem", "GetInstanceInfo", "SetRaidSubgroup",
    "SwapRaidSubgroup",
    -- wave 4: the roster editor's drag (56), the loot history (59), the wish lists' tooltip line (58), handing an
    -- item over under master loot (60)
    "IsMouseButtonDown", "C_LootHistory.GetSortedInfoForDrop", "TooltipDataProcessor.AddTooltipPostCall",
    "GiveMasterLoot", "GetMasterLootCandidate", "C_PartyInfo.GetLootMethod",
    -- #180: the pull countdown (the game's own) and combat logging in raid instances
    "C_PartyInfo.DoCountdown", "LoggingCombat",
    -- #295: /gsraids ready starts the game's own ready check
    "C_PartyInfo.DoReadyCheck",
    -- #187: the inspect's own read (worn items, talent points per group)
    "GetInventoryItemLink", "C_ClassTalents.GetActiveConfigID", "C_Traits.GetConfigInfo",
    "C_Traits.GetGroupDisplayInfoByTreeID", "C_Traits.GetGroupCurrencyInfo",
    -- #186: the promote list and Re-form raid
    "C_PartyInfo.PromoteToAssistant", "C_PartyInfo.UninviteUnit",
    -- #266: raid setup in one click (Setup.lua)
    "C_PartyInfo.SetLootMethod", "C_PartyInfo.IsLootMethodAvailable", "SetLootThreshold", "GetLootThreshold",
    -- #267: the raid check's own read (durability, class reagents, this addon's version)
    "GetInventoryItemDurability", "UnitClass", "C_AddOns.GetAddOnMetadata" } },
  -- The invite batch, the ready check's Options, the roll session's (60), the job card's (61), the keyword invites'
  -- (57) and the wish lists' (58). get reads the SavedVariable directly and writes nothing (it may run before the files
  -- ran); set goes through ns.SetBatch, ns.SetReadyOption, ns.SetSessionOption, ns.SetCardOption, ns.SetInviteOption
  -- or ns.SetWishOption, looked up at call time.
  settings = function(S)
    local values = {}
    for n = 1, 40 do values[n] = { n, tostring(n) } end
    S.Dropdown("batch", "Raids: invite batch", 5, values,
      function()
        local db = GuildSyncRaidsDB
        if type(db) == "table" and db.v == 1 then return db.batch end
        return nil
      end,
      function(v) if ns.SetBatch then ns.SetBatch(v) end end,
      "How many invites one click on Invite next sends.")
    local function ready(key)
      local db = GuildSyncRaidsDB
      if type(db) == "table" and db.v == 1 and type(db.ready) == "table" then return db.ready[key] end
      return nil
    end
    local function setReady(key) return function(v) if ns.SetReadyOption then ns.SetReadyOption(key, v) end end end
    for _, c in ipairs({ { "flask", "a flask", true }, { "elixir", "elixirs", true }, { "food", "buff food", true },
      { "world", "world buffs", false } }) do
      S.Checkbox(c[1], "Raids: ready check counts " .. c[2], c[3], function() return ready(c[1]) end, setReady(c[1]),
        "In the Ready check on the Tonight tab, a raid member without " .. c[2] .. " shows as missing it.")
    end
    local marks = { { 0, "Off" } }
    for n = 50, 300, 50 do marks[#marks + 1] = { n, tostring(n) } end
    S.Dropdown("fire", "Raids: fire resistance mark", 0, marks, function() return ready("fire") end, setReady("fire"),
      "In the Ready check on the Tonight tab, fire resistance at or above this shows green.")
    -- GuildSyncRaidsDB[a][b] or [a][b][c], nil unless v == 1 and each nested value is a table
    local function saved(a, b, c)
      local t = GuildSyncRaidsDB
      if type(t) ~= "table" or t.v ~= 1 or type(t[a]) ~= "table" then return nil end
      t = t[a]
      if c == nil then return t[b] end
      if type(t[b]) ~= "table" then return nil end
      return t[b][c]
    end
    local function setSession(key)
      return function(v) if ns.SetSessionOption then ns.SetSessionOption(key, v) end end
    end
    local function setCard(key) return function(v) if ns.SetCardOption then ns.SetCardOption(key, v) end end end
    local seconds = {}
    for n = 10, 60, 5 do seconds[#seconds + 1] = { n, tostring(n) } end
    S.Dropdown("rolltime", "Raids: roll time (seconds)", 20, seconds,
      function() return saved("session", "rollTime") end, setSession("rollTime"), "How long a loot roll stays open.")
    -- session.send is read by Start roll, To raid chat, Post to raid chat and Say in raid (ns.SayLine)
    S.Checkbox("rollsend", "Raids: chat buttons send their line", false, function() return saved("session", "send") end,
      setSession("send"), "Start roll, To raid chat, Post to raid chat and Say in raid say their line in raid chat"
        .. " themselves. Off: they fill the chat box and you press Enter.")
    -- #256: the award line's channel (LootWindow.lua's awardLine through RR.AwardChannel); roll lines keep theirs
    S.Dropdown("awardchannel", "Raids: award line channel", "RAID_WARNING", { { "RAID", "Raid" },
      { "RAID_WARNING", "Raid warning" }, { "GUILD", "Guild" }, { "OFFICER", "Officer" }, { "OFF", "Off" } },
      function() return saved("session", "awardChannel") end, setSession("awardChannel"),
      "Where Assign says who got the item. Roll lines stay in raid chat. In a party Raid and Raid warning are party chat.")
    S.Checkbox("rollgive", "Raids: Assign hands the item over", false, function() return saved("session", "give") end,
      setSession("give"), "Assign also hands the item over (master loot only).")
    S.Checkbox("cardoncall", "Raids: open the job card on the leader's call", true,
      function() return saved("notes", "card", "onCall") end, setCard("onCall"),
      "The job card opens when the raid leader calls the jobs.")
    S.Checkbox("cardfight", "Raids: hide the job card in a fight", true,
      function() return saved("notes", "card", "hideInFight") end, setCard("hideInFight"),
      "The job card hides while you are in combat.")
    -- wave 4: each row's owner sets its delegate; until then the row writes nothing
    S.Checkbox("cardfollow", "Raids: the job card follows the fight", false,
      function() return saved("notes", "card", "follow") end, setCard("follow"),
      "After a kill or a wipe the job card moves to the boss just fought, or to the next boss after a kill.")
    S.Checkbox("keyword", "Raids: keyword invites", false, function() return saved("invite", "allowKeyword") end,
      function(v) if ns.SetInviteOption then ns.SetInviteOption("allowKeyword", v) end end,
      "Shows the Keyword switch on a raid tonight. While an officer has switched it on for the night, a whisper with"
        .. " the keyword gets an invite without a click. /gsraids keyword on does this for any guild member, with no"
        .. " raid.")
    S.Checkbox("keywordanyone", "Raids: keyword invites from anyone", false,
      function() return saved("invite", "keywordAnyone") end,
      function(v) if ns.SetInviteOption then ns.SetInviteOption("keywordAnyone", v) end end,
      "With /gsraids keyword on (no raid), anyone who whispers a keyword gets an invite, not only a guild member."
        .. " A raid's own Keyword switch still takes only tonight's list.")
    -- the loot log's two switches (59), the same keys as /gsraids loot listen|history; off until in-game check G2
    local function setLoot(key) return function(v) if ns.SetLootOption then ns.SetLootOption(key, v) end end end
    S.Checkbox("lootlisten", "Raids: record loot from the loot lines", false, function() return saved("loot", "listen") end,
      setLoot("listen"), "Records each drop the game reports in the loot lines and at a boss kill into the loot log.")
    S.Checkbox("loothistory", "Raids: read the game's loot history", false, function() return saved("loot", "history") end,
      setLoot("history"), "Reads who rolled what from the game's loot history into the loot log.")
    local function setWish(key) return function(v) if ns.SetWishOption then ns.SetWishOption(key, v) end end end
    S.Checkbox("wishtip", "Raids: BiS lists in item tooltips", false, function() return saved("wish", "tip") end,
      setWish("tip"), "An item's tooltip says how many BiS lists want it. Never in combat. Takes effect at once when"
        .. " switched on; switched off, the line stops at once.")
    -- #180 (Pulls.lua): combat logging follows raid instances
    S.Checkbox("combatlog", "Raids: combat log in raid instances", true,
      function() return saved("combatLog", "auto") end,
      function(v) if ns.SetCombatLogOption then ns.SetCombatLogOption(v) end end,
      "Combat logging turns on when you enter a raid instance and off when you leave, unless you switched it yourself"
        .. " with /combatlog.")
    -- #180 part 1 (PullTimer.lua): the raid bar's Pull seconds and Break minutes
    local function setPullTimer(key)
      return function(v) if ns.SetPullTimerOption then ns.SetPullTimerOption(key, v) end end
    end
    local function list(nums)
      local out = {}
      for _, n in ipairs(nums) do out[#out + 1] = { n, tostring(n) } end
      return out
    end
    S.Dropdown("pullsecs", "Raids: Pull countdown (seconds)", 10, list({ 5, 10, 15, 20, 30 }),
      function() return saved("pullTimer", "pull") end, setPullTimer("pull"),
      "How long the countdown from the Pull button on the marker bar runs. /gsraids markers shows the bar.")
    S.Dropdown("breakmin", "Raids: Break length (minutes)", 5, list({ 1, 2, 3, 5, 10, 15, 20, 30 }),
      function() return saved("pullTimer", "brk") end, setPullTimer("brk"),
      "How long the break from the Break button on the marker bar runs. /gsraids markers shows the bar.")
  end,
})
if not M then return end
ns.M = M -- M stays in this addon: never hand it to other code

-- The texts several Raids screens share (#137, 137-q1): one sentence per refusal rule and per empty state, so a rule
-- reads the same on every screen. Raids.lua is the TOC's first file, so a later file may read them at load; a new
-- shared text goes here.
ns.Text = {
  NO_RAID = "You are not in a raid.",
  NO_GROUP = "You are not in a raid or party.",
  LEADS = "Only the raid leader or an assistant can do this.",          -- in a raid
  LEADS_GROUP = "Only the group's leader or an assistant can do this.", -- in a raid or a party
  LEADS_OFFICER = "Only the raid leader, an assistant or an officer can do this.",
  LEADER = "Only the group's leader can do this.",                     -- leader only, raid or party (#266 Setup)
  NO_DATA = "No raid data yet: an officer loads it with Load raid data.",
  NO_PULLS = "No pulls recorded for this raid on this character. A pull is recorded when your group pulls a boss.",
  NO_LOOT = "No loot recorded for this raid on this character. Awards from the loot window show here.",
  NO_NOTES = "No notes held yet: Add notes raid starts one.",
  OPEN_SEAT = "open seat",
  DEMO = "Demo: nothing is sent or saved.",
}
-- The one label of the button that invites the next batch (Sign-ups and Tonight).
function ns.Text.InviteNext(n) return "Invite next " .. tostring(n) end

-- A button's two-line hover hint (MarkerBar.lua, InvitesView.lua), and the hide every hover shares (Signups.lua too).
function ns.Hint(owner, first, second)
  local tip = M.Compat.Tooltip()
  if not tip then return end
  tip:SetOwner(owner, "ANCHOR_RIGHT")
  tip:SetText(first)
  tip:AddLine(second)
  tip:Show()
end

function ns.HideHint()
  local tip = M.Compat.Tooltip()
  if tip then tip:Hide() end
end

-- The reads this addon uses, captured once right after the guard (API.md: capture what you need at load).
ns.Say, ns.Escape, ns.OpenWhisper = GuildSync.Say, GuildSync.Escape, GuildSync.OpenWhisper
ns.Roster, ns.Member, ns.Key = GuildSync.Comm.Roster, GuildSync.Comm.Member, GuildSync.Comm.Key
ns.MyKey, ns.IsOfficer = GuildSync.Comm.MyKey, GuildSync.Comm.IsOfficer
-- The hub's check for this character's officer writes (API 12, issue #152): true, or nil, why ("roster" | "partial" |
-- "officer") and the hub's sentence, which is the refusal every officer write shows. Fails closed on a partial roster.
ns.OfficerCheck = GuildSync.Comm.OfficerCheck

-- The two Roles rows (issue #152): whether this character leads the group now (ns.Leads) and may edit raid data
-- (ns.MayEdit: an officer, or leads), each with its reason. Group.lua's functions are looked up at call time.
function ns.OfficerRoles()
  local kind, leads = ns.GroupKind(), ns.Leads("player")
  local why
  if kind == "raid" then
    if not leads then why = "not the raid leader or an assistant"
    elseif ns.M.Compat.call("UnitIsGroupLeader", "player") == true then why = "raid leader"
    else why = "raid assistant" end
  elseif kind == "party" then
    why = leads and "party leader" or "not the party leader"
  else
    why = "not in a raid or party"
  end
  local edit
  if ns.IsOfficer(ns.MyKey()) then edit = "officer rank"
  elseif leads then edit = "leads the group"
  else edit = "not an officer and not leading the group" end
  return { { label = "Leads the raid now", yes = leads, why = why },
    { label = "May edit raid data", yes = ns.MayEdit(), why = edit } }
end

-- In demo the roster reads answer from the made-up guild (the player's own rank stays the real one: IsOfficer).
local realRoster, realMember = ns.Roster, ns.Member
function ns.Roster()
  local d = ns.DemoData and ns.DemoData()
  if d then return d.rows, false, 0, true end
  return realRoster()
end
function ns.Member(name)
  local d = ns.DemoData and ns.DemoData()
  if not d then return realMember(name) end
  local r = type(name) == "string" and d.rows[ns.Key(name) or ""]
  return r and { name = r.name, class = r.class, online = r.online, rankIndex = r.rankIndex } or nil
end

local function say(text) ns.Say("Raids: " .. text) end

-- After a fight: fn() runs at every PLAYER_REGEN_ENABLED, under M.Safe on its own, in the order added. For a view
-- that held a redraw back in combat. true, or nil and "fn".
function ns.AfterCombat(fn)
  if type(fn) ~= "function" then return nil, "fn" end
  afterCombat[#afterCombat + 1] = fn
  return true
end

-- The saved data, bound lazily: the SavedVariable is set only after the files ran. A missing or other version
-- starts empty (nothing to migrate).
function ns.DB()
  local db = GuildSyncRaidsDB
  if type(db) ~= "table" or db.v ~= 1 then
    db = { v = 1, records = {}, gone = {}, batch = 5, pulls = {} }
    GuildSyncRaidsDB = db
  end
  -- pre-launch: a missing or broken pulls field starts empty (no migration; PULLS-FORMAT.md)
  if type(db.pulls) ~= "table" then db.pulls = {} end
  if type(db.nights) ~= "table" then db.nights = {} end
  return db
end

-- /gsraids (and /gsync raids ...): open the page, set the invite batch, or list the last pulls.
function ns.Slash(rest)
  local cmd, arg = string.match(rest or "", "^%s*(%S*)%s*(.-)%s*$")
  cmd = string.lower(cmd or "")
  if cmd == "" then
    M.OpenPage()
  elseif cmd == "batch" and ns.SetBatch then
    local okBatch, why = ns.SetBatch(tonumber(arg))
    if okBatch then say("invite batch set to " .. tostring(tonumber(arg))) else say(tostring(why)) end
  elseif cmd == "pulls" and ns.PullsChat then
    ns.PullsChat()
  elseif cmd == "loot" and ns.LootSlash then
    ns.LootSlash(arg)
  elseif cmd == "roll" and ns.RollSlash then
    ns.RollSlash(arg)
  elseif cmd == "sr" and ns.ReserveSlash then
    ns.ReserveSlash(arg)
  elseif cmd == "keyword" and ns.KeywordSlash then
    ns.KeywordSlash(arg)
  elseif cmd == "pull" and ns.PullSlash then
    ns.PullSlash(arg)
  elseif (cmd == "break" or cmd == "timer") and ns.TimerSlash then
    ns.TimerSlash(cmd, arg)
  elseif cmd == "markers" and ns.MarkerSlash then
    ns.MarkerSlash(arg)
  elseif (cmd == "invite" or cmd == "setup" or cmd == "ready" or cmd == "next") and ns.RunSlash then
    ns.RunSlash(cmd)
  else
    -- loot, roll, sr and keyword are named only while their owner's delegate is there (a word with none prints this
    -- line)
    local help = "/gsraids opens the page; /gsraids batch <1-40> sets how many invites one click sends; /gsraids pulls"
      .. " lists the last 5 pulls"
    if ns.LootSlash then
      help = help .. "; /gsraids loot lists the last loot awards; /gsraids loot test <item> records a test award;"
        .. " /gsraids loot listen on|off and /gsraids loot history on|off switch the loot listener and the loot history"
    end
    if ns.RollSlash then help = help .. "; /gsraids roll opens the loot window" end
    if ns.ReserveSlash then help = help .. "; /gsraids sr lists your reserves" end
    if ns.KeywordSlash then
      help = help .. "; /gsraids keyword <words> sets up to 5 invite keywords; /gsraids keyword on|off invites any"
        .. " guild member who whispers one"
    end
    if ns.PullUsage then help = help .. "; " .. ns.PullUsage end
    if ns.TimerUsage then help = help .. "; " .. ns.TimerUsage end
    if ns.MarkerUsage then help = help .. "; " .. ns.MarkerUsage end
    if ns.RunUsage then help = help .. "; " .. ns.RunUsage end
    say(help)
  end
end

SLASH_GSRAIDS1 = "/gsraids"
SlashCmdList.GSRAIDS = function(msg) M.Safe(slash, msg) end
