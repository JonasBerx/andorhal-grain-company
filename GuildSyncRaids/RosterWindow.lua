local _, ns = ...
if not ns.M then return end

-- RosterWindow.lua (#302): the roster editor's own window. A movable, resizable frame on UIParent, 900x600 by default
-- (720x480 at the smallest), closed by its Close button (RosterEdit.lua) or Escape. Its place and size are saved per
-- character in GuildSyncRaidsDB.rosterWindow = { x, y, w, h } at the end of a move or a resize; reading never makes the
-- key, and a saved value that is not a finite number is ignored. The window holds no editor logic: RosterEdit.lua fills
-- it, sets ns.RosterWindow.onSize (a resize) and .onHide (any way of closing it) and draws into the frame.

local M = ns.M
local K = M.Kit
local C = K.Tokens.colour
local NAME = "GuildSyncRaidsRosterWindow"
local W_DEF, H_DEF, W_MIN, H_MIN = 900, 600, 720, 480
local GRIP = "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-"

local RW = { W_DEF = W_DEF, H_DEF = H_DEF, W_MIN = W_MIN, H_MIN = H_MIN }
ns.RosterWindow = RW

local f
local placed = false -- the saved place is applied once a session; after that the frame keeps where it was put

local function finite(v) return type(v) == "number" and v == v and v > -1e7 and v < 1e7 end

-- The saved table, or nil. Read only.
local function saved()
  local db = ns.DB()
  local s = type(db) == "table" and rawget(db, "rosterWindow") or nil
  return type(s) == "table" and s or nil
end

local function screen()
  local p, w, h = UIParent, nil, nil
  if type(p) == "table" and type(p.GetWidth) == "function" then w, h = p:GetWidth(), p:GetHeight() end
  return finite(w) and w or 1e5, finite(h) and h or 1e5
end

local function clampSize(w, h)
  local sw, sh = screen()
  w = math.max(W_MIN, math.min(finite(w) and w or W_DEF, math.max(W_MIN, sw)))
  h = math.max(H_MIN, math.min(finite(h) and h or H_DEF, math.max(H_MIN, sh)))
  return w, h
end

local function save()
  local w, h, x, y = f:GetWidth(), f:GetHeight(), f:GetLeft(), f:GetTop()
  if not (finite(w) and finite(h) and finite(x) and finite(y)) then return end
  local db = ns.DB()
  if type(db.rosterWindow) ~= "table" then db.rosterWindow = {} end
  local s = db.rosterWindow
  s.x, s.y, s.w, s.h = math.floor(x + 0.5), math.floor(y + 0.5), math.floor(w + 0.5), math.floor(h + 0.5)
end

local function build()
  f = CreateFrame("Frame", NAME, UIParent)
  f.body = f -- ns.DrawLineup and the editor's builders take a host with a body
  f:Hide()
  f:SetFrameStrata("HIGH")
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self) self:StartMoving() end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    M.Safe(save)
  end)
  f:SetScript("OnSizeChanged", function(_, w, h)
    if type(RW.onSize) == "function" then M.Safe(RW.onSize, w, h) end
  end)
  f:SetScript("OnHide", function() if type(RW.onHide) == "function" then M.Safe(RW.onHide) end end)
  local bg = f:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(C.panel[1], C.panel[2], C.panel[3], C.panel[4])
  -- the resize grip: bounds through SetResizeBounds, each method read guarded (a client without them keeps the size)
  if type(f.SetResizable) == "function" and type(f.StartSizing) == "function" then
    f:SetResizable(true)
    if type(f.SetResizeBounds) == "function" then f:SetResizeBounds(W_MIN, H_MIN) end
    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -2, 2)
    grip:SetNormalTexture(GRIP .. "Up")
    grip:SetPushedTexture(GRIP .. "Down")
    grip:SetHighlightTexture(GRIP .. "Highlight")
    grip:SetScript("OnMouseDown", function(_, button) if button == "LeftButton" then f:StartSizing("BOTTOMRIGHT") end end)
    grip:SetScript("OnMouseUp", function()
      f:StopMovingOrSizing()
      M.Safe(save)
    end)
    f.grip = grip
  end
  if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, NAME) end -- Escape closes it
  return f
end

-- The frame, made on the first call.
function RW.Frame() return f or build() end

-- Shows the window; the first time this session at its saved size and place, else the default's.
function RW.Show()
  local w = RW.Frame()
  if not placed then
    placed = true
    local s = saved()
    local sw, sh = clampSize(s and s.w, s and s.h)
    w:SetSize(sw, sh)
    w:ClearAllPoints()
    if s and finite(s.x) and finite(s.y) then
      w:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", s.x, s.y)
    else
      w:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
  end
  w:Show()
  return w
end

function RW.Hide()
  if f and f:IsShown() then f:Hide() end
end
