local _, ns = ...
if not ns.M then return end

-- MarkerBar.lua (#261 part 1): a small bar with the eight marker icons and Clear. A left click on an icon marks the
-- current target with it, a right click drops the ground marker of the same look at the cursor, Clear clears every
-- ground marker. SetRaidTarget, PlaceRaidMarker and ClearRaidMarker are restricted, so every button is a
-- SecureActionButtonTemplate and the client's own SECURE_ACTIONS.raidtarget / worldmarker do the marking from the
-- attributes set here, once, out of combat; the bar works in combat after that. /gsraids markers shows or hides it,
-- /gsraids markers lock locks its place; both and the place are saved in GuildSyncRaidsDB.markers. Showing, hiding
-- and moving a frame with secure children is held for the end of a fight. Who may mark follows the client's raid frame
-- manager: the raid leader or an assistant in a raid, anyone in a party; otherwise a line under the bar says why (the
-- game refuses the click). #180 part 1: Pull and Break, two kit buttons after Clear, run ns.PullClick and ns.BreakClick
-- (PullTimer.lua) from the click. #297: a right click on the bar's edge opens a menu with "Run buttons"; ticked
-- (markers.run), a second row of kit buttons runs the Tonight steps through ns.RunSlash, the /gsraids invite, setup,
-- ready and next words (Tools.lua), so the leader runs the night with the window closed. Exports ns.MarkerSlash,
-- ns.MarkerUsage, ns.MarkerWhy and ns.MarkerBarFrame (tests).

local M = ns.M
local K = M.Kit
local C, T = K.Tokens.colour, K.Tokens.text
local Plain = GuildSync.Compat.Plain
local ICON, GAP, PAD, CLEAR_W, TIMER_W = 24, 2, 6, 56, 52
local BAR_W = 2 * PAD + 8 * (ICON + GAP) + CLEAR_W + 2 * (GAP + TIMER_W)
local RUN_W = math.floor((BAR_W - 2 * PAD - 3 * GAP) / 4)
-- #297 the run row: field on the bar, button text, the run word it runs, the hint's two lines.
local RUN = {
  { "runInvite", "Invite next", "invite", "Invite next: invites tonight's sign-ups who are not in the group.",
    "Same as /gsraids invite." },
  { "runSetup", "Setup", "setup", "Setup: makes the raid, sets loot and threshold, promotes your assistants.",
    "Same as /gsraids setup." },
  { "runReady", "Ready", "ready", "Ready: starts the ready check and asks the raid's addons again.",
    "Same as /gsraids ready." },
  { "runNext", "Next boss", "next", "Next boss: calls the next boss of the notes.", "Same as /gsraids next." },
}
local ICON_PATH = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_"
-- Left to right: skull, cross, square, moon, triangle, diamond, circle, star. raid = the raid target index, world =
-- the ground marker with the same look (the client's raid frame manager, WORLD_RAID_MARKER_ORDER).
local MARKS = { { 8, 8 }, { 7, 4 }, { 6, 1 }, { 5, 7 }, { 4, 2 }, { 3, 3 }, { 2, 6 }, { 1, 5 } }

ns.MarkerUsage = "/gsraids markers shows or hides the marker bar; /gsraids markers lock locks or unlocks its place"

local f
local held = false -- a show or hide waiting for the end of the fight
local apply -- below; the run switch in the menu calls it

local function say(text) ns.Say("Raids: " .. text) end
local function inCombat() return M.Compat.call("InCombatLockdown") ~= false end

local function saved()
  local db = ns.DB()
  if type(db.markers) ~= "table" then db.markers = {} end
  return db.markers
end

-- nil when this player may mark, else the line that says why not.
function ns.MarkerWhy()
  local kind = ns.GroupKind()
  if kind == "party" then return nil end
  if kind == "raid" then
    if ns.Leads("player") then return nil end
    return ns.Text.LEADS
  end
  return "Join a party or raid to place markers."
end

local function drawWhy()
  if not f then return end
  local why = ns.MarkerWhy()
  f.why:SetText(why or "")
  if why then f.why:Show() else f.why:Hide() end
end

local function place()
  local s = saved()
  f:ClearAllPoints()
  if type(s.x) == "number" and type(s.y) == "number" then
    f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", s.x, s.y)
  else
    f:SetPoint("TOP", UIParent, "TOP", 0, -120)
  end
end

local function secure(width)
  local b = CreateFrame("Button", nil, f, "SecureActionButtonTemplate")
  b:SetSize(width, ICON)
  b:RegisterForClicks("AnyUp")
  return b
end

-- Out of combat only (apply).
local function build()
  f = CreateFrame("Frame", nil, UIParent)
  f:Hide()
  f:SetSize(BAR_W, ICON + 2 * PAD)
  f:SetFrameStrata("MEDIUM")
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self)
    if not saved().locked and not inCombat() then self:StartMoving() end
  end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local x, y = Plain(self:GetLeft()), Plain(self:GetTop())
    if type(x) == "number" and type(y) == "number" then
      local s = saved()
      s.x, s.y = x, y
    end
  end)
  local bg = f:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(C.panel[1], C.panel[2], C.panel[3], C.panel[4])
  f.icons = {}
  for i, m in ipairs(MARKS) do
    local b = secure(ICON)
    b:SetPoint("TOPLEFT", f, "TOPLEFT", PAD + (i - 1) * (ICON + GAP), -PAD)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetAllPoints()
    b.icon:SetTexture(ICON_PATH .. m[1])
    b:SetAttribute("unit", "target")
    b:SetAttribute("type1", "raidtarget")
    b:SetAttribute("action1", "set")
    b:SetAttribute("marker1", m[1])
    b:SetAttribute("type2", "worldmarker")
    b:SetAttribute("action2", "set")
    b:SetAttribute("marker2", m[2])
    b:SetScript("OnEnter", function(self)
      M.Safe(ns.Hint, self, "Left-click: mark your target.", "Right-click: ground marker at your cursor.")
    end)
    b:SetScript("OnLeave", function() M.Safe(ns.HideHint) end)
    f.icons[i] = b
  end
  -- Clear: the secure button takes the click, the kit button under it is only its face (no marker: all of them).
  f.clear = secure(CLEAR_W)
  f.clear:SetPoint("TOPLEFT", f, "TOPLEFT", PAD + #MARKS * (ICON + GAP), -PAD)
  f.clear:SetAttribute("type", "worldmarker")
  f.clear:SetAttribute("action", "clear")
  f.clear.face = K.Button(f.clear, "Clear", CLEAR_W)
  if f.clear.face then
    f.clear.face:SetAllPoints()
    f.clear.face:EnableMouse(false)
  end
  -- #180 part 1: plain kit buttons; the click is the key press the countdown needs (PullTimer.lua)
  local x = PAD + #MARKS * (ICON + GAP) + CLEAR_W
  for _, b in ipairs({ { "pull", "Pull", "PullClick" }, { "brk", "Break", "BreakClick" } }) do
    local btn = K.Button(f, b[2], TIMER_W)
    if btn then
      btn:SetPoint("TOPLEFT", f, "TOPLEFT", x + GAP, -PAD)
      btn:SetScript("OnClick", function() if ns[b[3]] then ns[b[3]]() end end)
      f[b[1]] = btn
    end
    x = x + GAP + TIMER_W
  end
  f.why = ns.Label(f, T.normal)
  f.why:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 0, -2)
  f:SetScript("OnMouseUp", function(self, button)
    if button == "RightButton" then M.Safe(M.Kit.Menu, self, function(_, root)
      root:CreateCheckbox("Run buttons", function() return saved().run == true end, function(on)
        saved().run = on and true or false
        if not apply() then say("in combat: the run buttons change after the fight.") end
      end)
    end) end
  end)
end

-- Shows or hides the run row as saved and sizes the bar to it (out of combat only, from apply).
local function layoutRun()
  local on = saved().run == true
  if on then
    for i, r in ipairs(RUN) do
      local btn = rawget(f, r[1])
      if not btn then
        btn = K.Button(f, r[2], RUN_W)
        if btn then
          btn:SetScript("OnClick", function() ns.RunSlash(r[3]) end)
          btn:SetScript("OnEnter", function(self) M.Safe(ns.Hint, self, r[4], r[5]) end)
          btn:SetScript("OnLeave", function() M.Safe(ns.HideHint) end)
          btn:SetPoint("TOPLEFT", f, "TOPLEFT", PAD + (i - 1) * (RUN_W + GAP), -(PAD + ICON + GAP))
          f[r[1]] = btn
        end
      end
      if btn then btn:Show() end
    end
  else
    for _, r in ipairs(RUN) do
      local btn = rawget(f, r[1])
      if btn then btn:Hide() end
    end
  end
  f:SetSize(BAR_W, (on and 2 * ICON + GAP or ICON) + 2 * PAD)
end

-- Shows or hides the bar as saved; held for the end of a fight. False when held.
function apply()
  if inCombat() then
    held = true
    return false
  end
  held = false
  if saved().shown then
    if not f then build() end
    place()
    layoutRun()
    drawWhy()
    f:Show()
  elseif f then
    f:Hide()
  end
  return true
end

-- /gsraids markers [lock]
function ns.MarkerSlash(arg)
  arg = string.lower(arg or "")
  local s = saved()
  if arg == "lock" then
    s.locked = not s.locked
    return say(s.locked and "marker bar locked." or "marker bar unlocked: drag it by its edge.")
  elseif arg ~= "" then
    return say(ns.MarkerUsage)
  end
  s.shown = not s.shown
  if not apply() then
    say("in combat: the marker bar " .. (s.shown and "shows" or "hides") .. " after the fight.")
  end
end

function ns.MarkerBarFrame() return f end

local storeLogin = ns.Login
function ns.Login(...)
  if storeLogin then storeLogin(...) end
  local s = ns.DB().markers -- read only: a login writes nothing
  if type(s) == "table" and s.shown then M.Safe(apply) end -- a failed build never stops the later login lines
end

local prevGroup = ns.OnGroupEvent
function ns.OnGroupEvent(event, ...)
  if prevGroup then M.Safe(prevGroup, event, ...) end
  drawWhy()
end

ns.AfterCombat(function() if held then apply() end end)
