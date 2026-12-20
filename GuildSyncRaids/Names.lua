local _, ns = ...
if not ns.M then return end
-- Names.lua: #292. A sign-up the bot could not tie to a character comes in with the Discord name (character ""). This
-- resolves such a name to a guild character: this client's own pick first (GuildSyncRaidsDB.names[<discord name in
-- lower case>] = <character key>, in demo memory only), then InviteRules.Match over the guild's names and notes. Local to
-- this client: nothing is sent, and the guild's data is only read. ns.PickMenu is the Pick character menu.

local M = ns.M
local demoPicks = {} -- demo: memory only

local function lower(discord) return string.lower((string.match(discord, "^%s*(.-)%s*$"))) end

-- The pick table. write = false answers an empty table when none is saved (a read creates nothing).
local function picks(write)
  if ns.InDemo() then return demoPicks end
  local db = ns.DB()
  if type(db.names) ~= "table" then
    if not write then return {} end
    db.names = {}
  end
  return db.names
end

local memo = { rows = nil, serial = nil, by = {} } -- the rule's answers for this roster read

-- discord -> { key, name, how = "pick" | "same name" | "guild note" } | nil. A pick of a member no longer on the guild
-- list is ignored (and stays saved).
function ns.ResolveDiscord(discord)
  if type(discord) ~= "string" then return nil end
  local d = lower(discord)
  if d == "" then return nil end
  local rows, _, serial = ns.Roster()
  if type(rows) ~= "table" then return nil end
  local key = picks(false)[d]
  local row = type(key) == "string" and rows[key] or nil
  if type(row) == "table" then return { key = key, name = row.name, how = "pick" } end
  if memo.rows ~= rows or memo.serial ~= serial then memo = { rows = rows, serial = serial, by = {} } end
  local got = memo.by[d]
  if got == nil then
    got = ns.InviteRules.Match(discord, rows, ns.Key) or false
    memo.by[d] = got
  end
  return got or nil
end

-- Saves the pick of key for a Discord name; key nil clears it. true, or nil and why.
function ns.PickName(discord, key)
  if type(discord) ~= "string" or lower(discord) == "" then return nil, "no name" end
  local d = lower(discord)
  if key == nil then
    picks(false)[d] = nil
    return true
  end
  local rows = ns.Roster()
  if type(key) ~= "string" or type(rows) ~= "table" or type(rows[key]) ~= "table" then return nil, "not in the guild" end
  picks(true)[d] = key
  return true
end

-- The Pick character menu under owner: Clear pick when one is saved, then the guild's members, level 60 first.
function ns.PickMenu(owner, discord)
  local rows = ns.Roster()
  if type(rows) ~= "table" then return end
  local P = type(ns.RosterPeople) == "function" and ns.RosterPeople() or nil
  local min = type(ns.RosterRules) == "table" and ns.RosterRules.MIN_LEVEL or 60
  local list = {}
  for key, r in pairs(rows) do
    if type(r) == "table" and type(r.name) == "string" then
      local level = P and P.level(key) or nil
      list[#list + 1] = { key = key, name = r.name, top = type(level) == "number" and level >= min }
    end
  end
  table.sort(list, function(a, b)
    if a.top ~= b.top then return a.top end
    return string.lower(a.name) < string.lower(b.name)
  end)
  local current = picks(false)[lower(discord)]
  M.Kit.Menu(owner, function(_, root)
    root:CreateTitle("Character for " .. ns.Escape(discord))
    if current then
      root:CreateButton("Clear pick", function() ns.PickName(discord, nil) M.RefreshPage() end)
      root:CreateDivider()
    end
    local tops = true
    for _, e in ipairs(list) do
      if tops and not e.top and e ~= list[1] then root:CreateDivider() end
      if not e.top then tops = false end
      root:CreateRadio(ns.Escape(e.name), function() return current == e.key end,
        function() ns.PickName(discord, e.key) M.RefreshPage() end)
    end
    if root.SetScrollMode then root:SetScrollMode(400) end
  end)
end
