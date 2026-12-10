-- Gathering: what is worth gathering for the character's gathering
-- professions, priced on the AH, and whether a raw material is worth more
-- smelted. Also the AH-only side: ore bought on the AH, smelted, sold as
-- bars. Pure: prices, sales, skills and recipes come in through `input`.
--
-- The node, skinning and cloth tables are reference game data (item IDs
-- and the usual skill or level ranges), not observed on Forever: rows say
-- "about" for them and the prices and sales always come from the scans.
local _, ns = ...

local Money = ns.Economy.Money
local Gathering = {}
ns.Strategies.Gathering = Gathering

-- Professions by skill line (GetProfessionInfo, 7th value) and by name.
Gathering.SKILL_LINES = { [186] = "mining", [393] = "skinning", [182] = "herbalism" }
Gathering.NAMES = { Mining = "mining", Skinning = "skinning", Herbalism = "herbalism",
  ["Estrazione mineraria"] = "mining", Scuoiatura = "skinning", Erbalismo = "herbalism" }

-- Mining: the vein needed (skill) for each ore, stone and gem.
-- Skinning: the least skill for the leather tier. Cloth: humanoid levels.
Gathering.ITEMS = {
  { itemID = 2770, kind = "mining", skill = 1 }, -- Copper Ore
  { itemID = 2835, kind = "mining", skill = 1 }, -- Rough Stone
  { itemID = 774, kind = "mining", skill = 1 }, -- Malachite
  { itemID = 818, kind = "mining", skill = 1 }, -- Tigerseye
  { itemID = 2771, kind = "mining", skill = 65 }, -- Tin Ore
  { itemID = 2836, kind = "mining", skill = 65 }, -- Coarse Stone
  { itemID = 1210, kind = "mining", skill = 65 }, -- Shadowgem
  { itemID = 1206, kind = "mining", skill = 65 }, -- Moss Agate
  { itemID = 1705, kind = "mining", skill = 65 }, -- Lesser Moonstone
  { itemID = 2775, kind = "mining", skill = 75 }, -- Silver Ore
  { itemID = 2772, kind = "mining", skill = 125 }, -- Iron Ore
  { itemID = 2838, kind = "mining", skill = 125 }, -- Heavy Stone
  { itemID = 1529, kind = "mining", skill = 125 }, -- Jade
  { itemID = 3864, kind = "mining", skill = 125 }, -- Citrine
  { itemID = 2776, kind = "mining", skill = 155 }, -- Gold Ore
  { itemID = 7909, kind = "mining", skill = 155 }, -- Aquamarine
  { itemID = 3858, kind = "mining", skill = 175 }, -- Mithril Ore
  { itemID = 7912, kind = "mining", skill = 175 }, -- Solid Stone
  { itemID = 7910, kind = "mining", skill = 175 }, -- Star Ruby
  { itemID = 7911, kind = "mining", skill = 230 }, -- Truesilver Ore
  { itemID = 10620, kind = "mining", skill = 245 }, -- Thorium Ore
  { itemID = 12365, kind = "mining", skill = 245 }, -- Dense Stone
  { itemID = 2318, kind = "skinning", skill = 1 }, -- Light Leather
  { itemID = 783, kind = "skinning", skill = 1 }, -- Light Hide
  { itemID = 2319, kind = "skinning", skill = 100 }, -- Medium Leather
  { itemID = 4232, kind = "skinning", skill = 100 }, -- Medium Hide
  { itemID = 4234, kind = "skinning", skill = 150 }, -- Heavy Leather
  { itemID = 4235, kind = "skinning", skill = 150 }, -- Heavy Hide
  { itemID = 4304, kind = "skinning", skill = 200 }, -- Thick Leather
  { itemID = 8169, kind = "skinning", skill = 200 }, -- Thick Hide
  { itemID = 8170, kind = "skinning", skill = 250 }, -- Rugged Leather
  { itemID = 8171, kind = "skinning", skill = 250 }, -- Rugged Hide
  { itemID = 2589, kind = "cloth", low = 5, high = 20 }, -- Linen Cloth
  { itemID = 2592, kind = "cloth", low = 15, high = 30 }, -- Wool Cloth
  { itemID = 4306, kind = "cloth", low = 25, high = 40 }, -- Silk Cloth
  { itemID = 4338, kind = "cloth", low = 35, high = 50 }, -- Mageweave Cloth
  { itemID = 14047, kind = "cloth", low = 48, high = 60 }, -- Runecloth
}

-- Net of the AH fee for `units` sold at `unitPrice`.
local function net(unitPrice, feeBp)
  if not unitPrice then return nil end
  return unitPrice - Money.DivFloor(unitPrice * (feeBp or 500), Money.BP)
end

-- The smelting recipe that takes this raw material, or nil.
local function smeltingFor(itemID, recipes)
  for _, recipe in ipairs(recipes or {}) do
    local outputs = recipe.outputs or {}
    if #outputs == 1 then
      for _, reagent in ipairs(recipe.reagents or {}) do
        if reagent.itemID == itemID then return recipe, reagent.quantity end
      end
    end
  end
  return nil
end

-- Value of one unit smelted (net of the fee, other reagents bought on the
-- AH at their lowest price), or nil, reason.
local function smeltValue(itemID, recipes, price, feeBp)
  local recipe, quantity = smeltingFor(itemID, recipes)
  if not recipe or (quantity or 0) <= 0 then return nil end
  local output = recipe.outputs[1]
  local bar = price(output.itemID)
  if not (bar and bar.price) then return nil, recipe end
  local others = 0
  for _, reagent in ipairs(recipe.reagents) do
    if reagent.itemID ~= itemID then
      local other = price(reagent.itemID)
      if not (other and other.min) then return nil, recipe end
      others = others + other.min * reagent.quantity
    end
  end
  local gross = net(bar.price, feeBp) * (output.quantity or 1) - others
  return math.floor(gross / quantity), recipe, output.itemID
end

-- input: { skills = { mining = n, skinning = n }, level = n, feeBp,
--   price(itemID) -> { price, min, depth } or nil,
--   sales(itemID) -> { perHour, clearPrice } or nil,
--   recipes = Mining recipes (smelting) }
-- Returns rows sorted: what the character can gather now first, then by
-- value per unit. Row: { itemID, kind, skill?, low?, high?, can, missing,
-- price, min, depth, perHour, sellNet, smeltNet?, smeltInto?, smeltLearned?,
-- best = "sell" | "smelt", value, flip? (AH ore -> bar gain per unit) }.
function Gathering.Rows(input)
  local rows, skills = {}, input.skills or {}
  local feeBp = input.feeBp or 500
  for _, item in ipairs(Gathering.ITEMS) do
    local have = skills[item.kind]
    local relevant = item.kind == "cloth" or have ~= nil
    local quote = relevant and input.price(item.itemID)
    if relevant and quote and quote.price then
      local row = { itemID = item.itemID, kind = item.kind, skill = item.skill, low = item.low, high = item.high,
        price = quote.price, min = quote.min, depth = quote.depth }
      if item.kind == "cloth" then
        local level = input.level or 0
        row.can = level >= item.low
        row.missing = (not row.can) and (item.low - level) or nil
      else
        row.can = have >= item.skill
        row.missing = (not row.can) and (item.skill - have) or nil
      end
      local sales = input.sales and input.sales(item.itemID)
      row.perHour = sales and sales.perHour or nil
      row.sellNet = net(quote.price, feeBp)
      row.best, row.value = "sell", row.sellNet
      if item.kind == "mining" then
        local smelt, recipe, into = smeltValue(item.itemID, input.recipes, input.price, feeBp)
        if recipe then
          row.smeltInto, row.smeltLearned, row.smeltNet = into or recipe.outputs[1].itemID, recipe.learned == true, smelt
          if smelt and smelt > row.sellNet then row.best, row.value = "smelt", smelt end
          -- AH only: buy the ore at its lowest price, smelt, sell the bars.
          if smelt and quote.min and smelt > quote.min then row.flip = smelt - quote.min end
        end
      end
      rows[#rows + 1] = row
    end
  end
  table.sort(rows, function(a, b)
    if a.can ~= b.can then return a.can end
    if a.value ~= b.value then return a.value > b.value end
    return a.itemID < b.itemID
  end)
  return rows
end

-- Skills of the gathering professions from GetProfessions results:
-- list = { { name, skill, skillLine } } -> { mining = n, ... }.
function Gathering.Skills(list)
  local skills = {}
  for _, p in ipairs(list or {}) do
    local kind = (p.skillLine and Gathering.SKILL_LINES[p.skillLine]) or Gathering.NAMES[p.name or ""]
    if kind and type(p.skill) == "number" then skills[kind] = p.skill end
  end
  return skills
end

-- Whether the character can gather an item itself: { kind, can, skill?,
-- low? } for a gathering material of one of its professions (cloth: any
-- character, from its level), or nil.
function Gathering.Source(itemID, skills, level)
  for _, item in ipairs(Gathering.ITEMS) do
    if item.itemID == itemID then
      if item.kind == "cloth" then
        return { kind = "cloth", can = (level or 0) >= item.low, low = item.low }
      end
      local have = skills and skills[item.kind]
      if not have then return nil end
      return { kind = item.kind, can = have >= item.skill, skill = item.skill }
    end
  end
  return nil
end

-- Item keys of every gathering item: kept by the history pruning, so their
-- prices survive the 10,000-key cap.
function Gathering.WatchedKeys()
  local keys = {}
  for _, item in ipairs(Gathering.ITEMS) do keys["i:" .. item.itemID .. ":0"] = true end
  return keys
end
