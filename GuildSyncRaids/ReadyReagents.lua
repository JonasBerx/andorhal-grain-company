local _, ns = ...
if not ns.M then return end

-- The class raid reagents the raid check counts (#267): class file (UnitClass's second return) -> the reagent item ids
-- of that class's raid spells. Data only; Ready.lua sums C_Item.GetItemCount over a class's list. A class without a
-- row carries no raid reagent and its cell shows "-", never red.
-- Source: the Wowhead Classic item pages (https://www.wowhead.com/classic/item=<id>). Every row is unverified until the
-- beta check (BETA-CHECK-267.md) confirms the count in Forever's client.

ns.ReadyReagents = {
  MAGE = { 17020 }, -- Arcane Powder (Arcane Brilliance)
  PRIEST = { 17029 }, -- Sacred Candle (Prayer of Fortitude, Prayer of Spirit, Prayer of Shadow Protection)
  DRUID = { 17026 }, -- Wild Thornroot (Gift of the Wild)
  PALADIN = { 21177 }, -- Symbol of Kings (the greater blessings)
  SHAMAN = { 17030 }, -- Ankh (Reincarnation)
  WARLOCK = { 6265 }, -- Soul Shard (soulstones, summoning)
}
