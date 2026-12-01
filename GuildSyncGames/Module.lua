-- GuildSyncGames: registers the Games module through GuildSync's public API (API.md) and captures the hub reads the
-- other files use. Every field handed to RegisterModule is a closure that looks up its ns.* function when it is called
-- and does nothing while it is missing (the People pattern): Store, SyncKit, Sync, Grain, Boards, Page, WoWdle,
-- Harvest, Races, Flight, Toast, Demo and Facts load after this file and define those functions (plan Seams).
-- Words.lua, Core.lua and GrainCore.lua load before it.
-- The page is the Games window page (a tab row, WoWdle first). There is no slash command of its own:
-- /gsync games opens the page, /gsync games flight on|off turns the flight prompt on or off.

local _, ns = ...

local function say(text)
  if GuildSync and GuildSync.Say then GuildSync.Say("Games: " .. text) end
end

local function slash(rest)
  local cmd, arg = string.match(string.lower(rest or ""), "^%s*(%S*)%s*(%S*)")
  if cmd == nil or cmd == "" then
    ns.M.OpenPage()
  elseif cmd == "flight" and (arg == "on" or arg == "off") then
    if ns.SetFlight then
      ns.SetFlight(arg == "on")
      say("the flight prompt is " .. arg .. ".")
    end
  else
    say("/gsync games opens the page; /gsync games flight on|off turns the flight prompt on or off.")
  end
end

local M = GuildSync and GuildSync.RegisterModule({
  id = "games",
  title = "Games",
  version = "0.1",
  -- API 12 (issue #150): the officer check and the officer hooks
  needs = 12,
  -- The flight checks and the chat box are optional (f7075): a missing one means no prompt, or the plain share line.
  apis = { "GetServerTime",
    -- GetGuildInfo (f7100, Store.lua): optional because it is absent from the API dataset, as in NoticeBoard.
    optional = { "UnitOnTaxi", "IsInInstance", "InCombatLockdown", "C_DateAndTime.GetSecondsUntilDailyReset",
      "ChatFrameUtil.OpenChat", "ChatFrame_OpenChat", "GetGuildInfo",
      -- GetGameTime (S11): the realm hour in a race's label; missing, the label says UTC.
      "GetGameTime",
      -- UnitClass, UnitName (d1720, S17): the own-card preview reads them through M.Compat.call; missing, it draws with no name or icon.
      "UnitClass", "UnitName",
      -- UnitFactionGroup: the Company banner shows the viewer's faction (CompanyCore ItemIcon); missing, the Horde banner.
      "UnitFactionGroup",
      -- Who said it (S22, q1781): WhoSound.lua plays a line and reads the sound settings; missing, the game is hidden.
      "PlaySound", "C_Sound.PlaySound", "C_Sound.IsPlaying", "C_CVar.GetCVarBool",
      -- GetTime (f8603, d1881): Races.lua's kodos move between two server seconds; missing, they step once a second.
      "GetTime" } },
  -- PLAYER_REGEN_DISABLED (S11): the race toast's combat check (Toast.lua). SOUNDKIT_FINISHED (S22): Who said it's replay.
  events = { "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED", "PLAYER_REGEN_DISABLED", "SOUNDKIT_FINISHED" },
  onEvent = function(event, ...)
    if ns.OnEvent then ns.OnEvent(event, ...) end
    if ns.OnToastEvent then ns.OnToastEvent(event, ...) end
    if ns.OnWhoEvent then ns.OnWhoEvent(event, ...) end
  end,
  -- Grain.lua's ns.OnLogin settles a past bet, arms the toast and starts the tick (idempotent, f7157).
  onLogin = function() if ns.OnLogin then ns.OnLogin() end end,
  page = {
    title = "Games",
    icon = "Interface\\Icons\\INV_Misc_Dice_01",
    build = function(frame) if ns.BuildPage then ns.BuildPage(frame) end end,
    refresh = function(frame) if ns.RefreshPage then ns.RefreshPage(frame) end end,
  },
  slash = slash,
  demo = function(guild, now)
    if ns.DemoState then return ns.DemoState(guild, now) end
    return nil
  end,
  settings = function(S)
    S.Checkbox("flight", "Games: offer a game on flights", true,
      function() if ns.FlightOn then return ns.FlightOn() end return nil end,
      function(v) if ns.SetFlight then ns.SetFlight(v) end end)
  end,
  facts = {
    streak = function(key) if ns.FactStreak then return ns.FactStreak(key) end return nil end,
    wins = function(key) if ns.FactWins then return ns.FactWins(key) end return nil end,
    -- The open Granary project, the read Home.lua's card makes: never ns.CompanyState, which writes (latchBadges).
    granarygoal = function()
      local cp = ns.CompanyProjects and ns.CompanyProjects()
      if type(cp) ~= "table" then return nil end
      if not cp.current then return "done" end
      local p = ns.CompanyCore and ns.CompanyCore.PROJECTS[cp.current]
      return p and p.name or nil
    end,
    granarypct = function()
      local cp = ns.CompanyProjects and ns.CompanyProjects()
      if type(cp) ~= "table" then return nil end
      if not cp.current then return 100 end
      local goal = tonumber(cp.goals and cp.goals[cp.current]) or 0
      local total = tonumber(cp.totals and cp.totals[cp.current]) or 0
      if goal <= 0 then return nil end
      -- The floor of 100 * total / goal, cross-multiplied: games_static.test.js allows only a constant divisor here.
      for pct = 100, 1, -1 do
        if pct * goal <= 100 * math.min(total, goal) then return pct end
      end
      return 0
    end,
    -- Issue 6: the furthest built project, 0-6, which Expeditions latches. The furthest, not the count: a donor hidden
    -- after a later project was built can drop an earlier project's total below its goal again.
    granarybuilt = function()
      local cp = ns.CompanyProjects and ns.CompanyProjects()
      if type(cp) ~= "table" or type(cp.done) ~= "table" then return nil end
      local CC = ns.CompanyCore
      if not CC then return nil end
      local built = 0
      for k = 1, #CC.PROJECTS do
        if cp.done[k] == true then built = k end
      end
      return built
    end,
  },
  -- API 9: the grain purse other suite modules use. Missing, these answer nothing and the hub says "failed".
  purse = {
    read = function() if ns.Purse then return ns.Purse() end end,
    spend = function(n) if ns.Spend then return ns.Spend(n) end end,
    credit = function(n) if ns.Credit then return ns.Credit(n) end end,
  },
  -- API 12 (issue #150): the week's draw waiting for an officer feeds the hub's Needs block (Company.lua)
  officer = {
    needs = function() if ns.OfficerNeeds then return ns.OfficerNeeds() end return nil end,
  },
  -- API 9: picks a game after the hub has shown the page. An unknown key leaves the page as it is (Page.lua).
  openTo = function(key)
    if type(key) == "string" and ns.SelectGame then ns.SelectGame(key) end
  end,
  -- The hub checks the apis and events first; this adds the day, or why there is none.
  selftest = function()
    if type(ns.WORDS) ~= "table" then return "pass", "no words" end
    local today = ns.Today and ns.Today()
    if type(today) ~= "table" then return "pass", "words loaded" end
    return "pass", "today " .. tostring(today.label)
  end,
  status = function()
    local today = ns.Today and ns.Today()
    if type(today) ~= "table" then return "no word today" end
    local tries = type(today.rows) == "table" and #today.rows or 0
    if today.done then return tostring(today.label) .. (today.won and (" solved in " .. tries) or " not solved") end
    return tostring(today.label) .. ", " .. tries .. " of 6 tries"
  end,
})
if not M then return end
ns.M = M -- M stays in this addon: never hand it to other code

-- The hub reads every file uses, captured once right after the guard (API.md).
ns.Escape = GuildSync.Escape
ns.MyKey = GuildSync.Comm.MyKey
ns.Roster = GuildSync.Comm.Roster
ns.Member = GuildSync.Comm.Member
ns.Key = GuildSync.Comm.Key
ns.Person = GuildSync.Comm.Person -- API 7: the boards fold a player's characters under their main (q1547)
ns.OfficerCheck = GuildSync.Comm.OfficerCheck -- API 12: true | nil, why, text (issue #150)
ns.IsOfficer = GuildSync.Comm.IsOfficer -- S14: the officer of a games_c section is the stored record's key (d1602)
