-- GuildSyncExpeditions TalkBox.lua: the talk box. Many npcs have no talk window of their own, so when a talk writ's
-- npc is targeted within interact range (QuestWatch.lua) this box stands in for it, drawn as the game's own talk window
-- (GossipFrame): a portrait frame titled with the npc's name, its portrait, the quest parchment with its line, the
-- reply as a gossip line with the chat icon, Goodbye at the bottom right, and the quest list sounds on open and close.
-- The reply finishes the writ; Goodbye or the frame's close button keeps it closed until the player steps away or
-- changes target.
--   ns.ShowTalk(writ | nil)   shows the box for a talk row of QuestData, or hides it (nil)
-- Kit pieces: M.Kit.Atlas, M.Kit.Button, M.Kit.Tokens. The kit has no dialog or gossip-line piece for modules yet, so
-- two plain frames stay, each in its own helper (shell, gossipLine); text on parchment has no Tokens font or colour, so
-- it is made in one helper (ink): the game's quest font (QUEST_FONT) with no shadow, in INK, the one loose colour.
-- Only the plain frame's name, without the portrait frame, is in a Tokens font. expeditions_quest_watch_test.lua's kit guard counts all three.

local _, ns = ...
if not ns.M then return end

local M = ns.M

local W, H = 338, 300 -- the game's talk window is 338 wide
local TEMPLATE = "PortraitFrameTemplate"
local PARCHMENT_ATLAS = "QuestBG-Parchment"
local PARCHMENT = { 0.80, 0.70, 0.52, 1 } -- without the atlas (MapTab.lua's page fallback)
local INK = { 0.17, 0.10, 0.04 } -- the game's dark text on parchment
local GOSSIP_ICON = "Interface\\GossipFrame\\GossipGossipIcon"
local QUEST_FONT = "QuestFont"
local LINE_HIGHLIGHT = "Interface\\QuestFrame\\UI-QuestTitleHighlight"
local LINE_W, TEXT_W, FACE = 300, 270, 52
local BYE_W = 90

local box, shown, dismissed -- the frame; the writ id it shows; the writ id closed with Goodbye

-- Text on the parchment as the game's talk window draws it (GossipGreetingTextTemplate): its quest font, no shadow,
-- dark ink. font: a Tokens font in place of the quest font.
local function ink(parent, font)
  local fs = parent:CreateFontString(nil, "OVERLAY", not font and QUEST_FONT or nil)
  if font then fs:SetFontObject(font) end
  fs:SetShadowOffset(0, 0)
  fs:SetTextColor(INK[1], INK[2], INK[3])
  return fs
end

-- The kit has no dialog piece for modules: the game's portrait frame when the client has it, else a plain frame.
local function shell()
  local modern = type(M.Compat.call("C_XMLUtil.GetTemplateInfo", TEMPLATE)) == "table"
  local f = CreateFrame("Frame", "GuildSyncExpeditionsTalk", UIParent, modern and TEMPLATE or nil)
  f:SetSize(W, H)
  f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
  f:SetFrameStrata("DIALOG")
  f:SetToplevel(true)
  f:EnableMouse(true)
  return f, modern and type(rawget(f, "TitleContainer")) == "table"
end

-- The kit has no gossip-line piece: a line as the game's talk window draws an option (GossipTitleButtonArtTemplate).
local function gossipLine(parent, onClick)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(LINE_W, 16)
  b.icon = b:CreateTexture(nil, "BACKGROUND")
  b.icon:SetSize(16, 16)
  b.icon:SetPoint("TOPLEFT", b, "TOPLEFT", 3, 1)
  b.icon:SetTexture(GOSSIP_ICON)
  local label = ink(b)
  label:SetWidth(LINE_W - 25)
  label:SetJustifyH("LEFT")
  label:SetPoint("LEFT", b, "LEFT", 20, 0)
  b:SetFontString(label)
  b:SetHighlightTexture(LINE_HIGHLIGHT, "ADD")
  b:SetScript("OnClick", function() M.Safe(onClick) end)
  return b
end

local function hide()
  if not shown then return end
  shown = nil
  box:Hide()
  ns.PlayCue("talkClose")
end

local function goodbye()
  dismissed = shown
  hide()
end

local function build()
  local K = M.Kit
  local T = K.Tokens
  local f, modern = shell()
  f.bg = f:CreateTexture(nil, "BACKGROUND", nil, 1)
  if modern then
    f.bg:SetPoint("TOPLEFT", f, "TOPLEFT", 7, -62)
    f.bg:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -9, 30)
    f.name = f.TitleContainer.TitleText
    local pc = rawget(f, "PortraitContainer")
    f.face = type(pc) == "table" and rawget(pc, "portrait") or nil
    local close = rawget(f, "CloseButton")
    if type(close) == "table" then close:SetScript("OnClick", function() M.Safe(goodbye) end) end
  else
    f.bg:SetAllPoints(f)
    f.name = ink(f, T.text.large)
    f.name:SetPoint("TOPLEFT", f, "TOPLEFT", 18 + FACE, -24)
  end
  K.Atlas(f.bg, PARCHMENT_ATLAS, PARCHMENT)
  if not f.face then
    f.face = f:CreateTexture(nil, "ARTWORK")
    f.face:SetSize(FACE, FACE)
    f.face:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -10)
  end
  f.line = ink(f)
  f.line:SetWidth(TEXT_W)
  f.line:SetJustifyH("LEFT")
  f.line:SetJustifyV("TOP")
  f.line:SetPoint("TOPLEFT", f, "TOPLEFT", 18, -75)
  f.reply = gossipLine(f, function()
    local id = shown
    ns.ShowTalk(nil)
    if id then ns.FinishWrit(id) end
  end)
  f.reply:SetPoint("TOPLEFT", f.line, "BOTTOMLEFT", -10, -15)
  f.bye = K.Button(f, "Goodbye", BYE_W, goodbye)
  f.bye:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -6, 4)
  f:Hide()
  return f
end

function ns.ShowTalk(w)
  if not w then
    dismissed = nil
    hide()
    return
  end
  if shown == w.id or dismissed == w.id then return end
  box = box or build()
  M.Compat.call("SetPortraitTexture", box.face, "target")
  box.name:SetText(w.who)
  box.line:SetText(w.say)
  box.reply:SetText(w.reply)
  if not shown then ns.PlayCue("talkOpen") end
  box:Show()
  shown = w.id
end
