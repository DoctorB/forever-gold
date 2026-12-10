local ns = T.LoadAddon()
local Schema, Store, History = ns.Data.Schema, ns.Data.Store, ns.Data.History
local MarketValue = ns.Economy.MarketValue
local Disenchant, Crafting, Conversion = ns.Strategies.Disenchant, ns.Strategies.Crafting, ns.Strategies.Conversion
local Resale, Vendor = ns.Strategies.Resale, ns.Strategies.Vendor

local MARKET = Schema.MarketKey({ product = "p18", realm = "R", faction = "Alliance" })
local DAY = MarketValue.DAY

local function listing(itemID, quantity, total, index, extra)
  local raw = { marketKey = MARKET, itemKey = Schema.ItemKey(itemID, 0), quantity = quantity, buyoutTotal = total,
    divisible = false, source = "replicate", scanId = "s", index = index }
  for key, value in pairs(extra or {}) do raw[key] = value end
  return Schema.NewListing(raw)
end

T.Case("DE: 50% net 400, 50% net 800, cost 500 -> EV profit 100, loss probability 50%", function()
  local outcomes = { { p = 0.5, value = 400 }, { p = 0.5, value = 800 } }
  local scenario = Disenchant.Scenario(outcomes, 500, 1)
  T.Eq(scenario.evProfit, 100)
  T.Eq(scenario.lossProbability, 0.5)
  T.Eq(scenario.worst, -100)
  T.Eq(scenario.best, 300)
end)

T.Case("DE: purchase counted once over several items; small n keeps a real loss chance", function()
  local outcomes = { { p = 0.5, value = 400 }, { p = 0.5, value = 800 } }
  local scenario = Disenchant.Scenario(outcomes, 500, 2)
  T.Eq(scenario.evProfit, 200)
  T.Eq(scenario.lossProbability, 0.25)
  T.Eq(select(2, Disenchant.ExpectedValue({ { p = 0.6, value = 1 } })), "invalid_outcomes")
end)

T.Case("DE ranking disabled without a verified dataset", function()
  local list, excluded = Disenchant.Evaluate({})
  T.Eq(#list, 0)
  T.Eq(excluded.dataset_unavailable, 1)
end)

T.Case("crafting: 2 outputs per craft, need 3 -> 2 crafts, 4 outputs, reagents for 2", function()
  local recipe = { id = 1, outputs = { { itemID = 10, quantity = 2 } }, reagents = { { itemID = 20, quantity = 3 }, { itemID = 21, quantity = 1 } } }
  local plan = Crafting.Plan(recipe, 10, 3)
  T.Eq(plan.crafts, 2)
  T.Eq(plan.outputs, 4)
  T.Eq(plan.reagents[20], 6)
  T.Eq(plan.reagents[21], 2)
end)

T.Case("crafting: owned reagents are not free, reported apart", function()
  local recipe = { id = 1, outputs = { { itemID = 10, quantity = 1 } }, reagents = { { itemID = 20, quantity = 2 } } }
  local plan = Crafting.Plan(recipe, 10, 2)
  local market = { [20] = { levels = { { quantity = 10, unitPrice = 100, divisible = true } }, owned = 2, ownedValue = 90 } }
  local r = Crafting.Price(plan, market, 400, 0)
  T.Eq(r.moneyCost, 200)
  T.Eq(r.opportunityCost, 180)
  T.Eq(r.profit, 600)
  T.Eq(r.economicProfit, 420)
  T.Eq(select(2, Crafting.Price(plan, market, nil, 0)), "output_price_unknown")
end)

T.Case("conversion: a cycle stops and resources are never duplicated", function()
  local recipes = {
    { id = "AtoB", reagents = { { itemID = 1, quantity = 1 } }, outputs = { { itemID = 2, quantity = 1 } } },
    { id = "BtoA", reagents = { { itemID = 2, quantity = 1 } }, outputs = { { itemID = 1, quantity = 1 } } },
  }
  local market = {
    [1] = { levels = { { quantity = 5, unitPrice = 10, divisible = true } }, sellPrice = 10 },
    [2] = { sellPrice = 12 },
  }
  local result = Conversion.Plan(1, 5, recipes, market, 3)
  T.Ok(result.cyclesBlocked > 0, "cycle blocked")
  T.Eq(#result.best.path, 1)
  T.Eq(result.best.inventory[2], 5)
  T.Eq(result.best.inventory[1], nil)
  T.Eq(result.best.profit, 10)
  local total = 0
  for _, quantity in pairs(result.best.inventory) do total = total + quantity end
  T.Eq(total, 5, "units conserved")
end)

T.Case("conversion: finite start stock is respected", function()
  local market = { [1] = { levels = { { quantity = 2, unitPrice = 10, divisible = true } } } }
  T.Eq(select(2, Conversion.Plan(1, 5, {}, market)), "start_depth")
end)

local function seededHistory(prices, now)
  local store = Store.New(nil, { now = now })
  local history = History.New(store, function() return now end)
  for back, price in ipairs(prices) do
    local t = now - back * DAY
    history:Record({ id = "h" .. back, marketKey = MARKET, coverage = "full_unverified", finished = t },
      { listing(5, 100, price * 100, 1), listing(5, 100, price * 100, 2) })
  end
  return store, history
end

T.Case("resale: prudent opportunity ranked as speculative while the fee is a scenario", function()
  local now = 200 * DAY
  local _, history = seededHistory({ 1000, 1000, 1000, 1000, 1000, 1000, 1000 }, now)
  local itemKey = Schema.ItemKey(5, 0)
  local entry = {
    listings = { listing(5, 10, 3000, 1), listing(5, 10, 10000, 2), listing(5, 10, 10000, 3) },
    estimate = MarketValue.Estimate(history, itemKey, MARKET, now), depositPerUnit = 10,
    sales = { perHour = 2, clearPrice = 1000, hours = 5, units = 10 },
  }
  local settings = { feeBp = 500, feeVerified = false, bufferBp = 500, minRoiBp = 1500, minProfit = 1000 }
  local list = Resale.Evaluate({ items = { [itemKey] = entry }, settings = settings, scan = { ageSeconds = 60, partial = true } })
  T.Eq(#list, 1)
  local o = list[1]
  T.Eq(o.class, "speculative")
  T.Eq(o.quantity, 10)
  T.Eq(o.cost, 3000)
  T.Ok(o.profit > 1000)
  T.Eq(o.formula.feeVerified, false)
  -- Units beyond what the AH bought in 4 h (2/h) are inventory, not profit.
  T.Eq(o.formula.sellUnits, 8)
  T.Eq(o.formula.sellUnits + o.formula.residualUnits, 10)
end)

T.Case("resale: needs units seen selling, priced at most at the clearing price", function()
  local now = 200 * DAY
  local _, history = seededHistory({ 1000, 1000, 1000, 1000, 1000, 1000, 1000 }, now)
  local itemKey = Schema.ItemKey(5, 0)
  local function entry(sales)
    return { listings = { listing(5, 10, 3000, 1), listing(5, 10, 10000, 2) },
      estimate = MarketValue.Estimate(history, itemKey, MARKET, now), depositPerUnit = 10, sales = sales }
  end
  local settings = { feeBp = 500, bufferBp = 500, minRoiBp = 1500, minProfit = 100 }
  local list, excluded = Resale.Evaluate({ items = { [itemKey] = entry(nil) }, settings = settings })
  T.Eq(#list, 0)
  T.Eq(excluded.no_sales_evidence, 1, "asking prices alone are not enough")
  list, excluded = Resale.Evaluate({ items = { [itemKey] = entry({ perHour = 0, hours = 3, units = 0 }) }, settings = settings })
  T.Eq(#list, 0)
  T.Eq(excluded.no_sales, 1, "watched and nothing sold")
  -- Sold at 450 while listed at 1000: the resale is priced on 450.
  list = Resale.Evaluate({ items = { [itemKey] = entry({ perHour = 10, clearPrice = 450, hours = 3, units = 30 }) },
    settings = settings })
  T.Eq(#list, 1)
  T.Eq(list[1].formula.basePrice, 450)
  T.Eq(list[1].formula.clearPrice, 450)
end)

T.Case("resale: insufficient history yields a scenario, not a ranked deal", function()
  local now = 200 * DAY
  local _, history = seededHistory({ 1000 }, now)
  local itemKey = Schema.ItemKey(5, 0)
  local entry = { listings = { listing(5, 10, 3000, 1) }, estimate = MarketValue.Estimate(history, itemKey, MARKET, now) }
  local list, excluded, scenarios = Resale.Evaluate({ items = { [itemKey] = entry }, settings = { feeBp = 500 } })
  T.Eq(#list, 0)
  T.Eq(excluded.insufficient_history, 1)
  T.Eq(scenarios[itemKey].lowest, 300)
end)

T.Case("resale: unknown variant is excluded", function()
  local key = Schema.ItemKey(5, nil, true)
  local _, excluded = Resale.Evaluate({ items = { [key] = { listings = {} } }, settings = { feeBp = 500 } })
  T.Eq(excluded.variant_unknown, 1)
end)

T.Case("resale: a single very high competitor does not create a deal", function()
  local now = 200 * DAY
  local _, history = seededHistory({ 300, 300, 300, 300, 300, 300, 300 }, now)
  local itemKey = Schema.ItemKey(5, 0)
  local entry = {
    listings = { listing(5, 10, 3000, 1), listing(5, 1, 900000, 2) },
    estimate = MarketValue.Estimate(history, itemKey, MARKET, now),
  }
  local list = Resale.Evaluate({ items = { [itemKey] = entry }, settings = { feeBp = 500, minRoiBp = 1500, minProfit = 1000 } })
  T.Eq(#list, 0)
end)

T.Case("vendor: unknown sell price is excluded and counted", function()
  local entry = { listings = { listing(7, 1, 10, 1) }, info = nil }
  local list, excluded = Vendor.Evaluate({ items = { k = entry }, settings = {} })
  T.Eq(#list, 0)
  T.Eq(excluded.sell_price_unknown, 1)
end)

-- Reagents made by the player (crafting chains). Market: ore 30 each on the
-- AH (commodity), the bar sold on the AH at 200+ (3 listings), the grinding
-- stone nowhere.
local function chainMarket(itemID)
  if itemID == 102 then return { levels = { { quantity = 100, unitPrice = 30, divisible = true, buyable = true } } } end
  if itemID == 301 then
    local levels = {}
    for index = 1, 3 do levels[index] = { quantity = 1, buyoutTotal = 190 + index * 10, divisible = false, buyable = true } end
    return { levels = levels, sellPrice = 10 }
  end
  return { levels = {}, sellPrice = 0 }
end
local CHAIN_SETTINGS = { feeBp = 500, bufferBp = 500 }

T.Case("crafting chain: a reagent nobody sells is costed by the recipe that makes it", function()
  local ns = T.LoadAddon()
  local Crafting = ns.Strategies.Crafting
  local recipes = {
    { id = 5, name = "Grinding Stone", learned = true, outputs = { { itemID = 778, quantity = 1 } },
      reagents = { { itemID = 102, quantity = 2 } } },
    { id = 6, name = "Sword", learned = true, outputs = { { itemID = 301, quantity = 1 } },
      reagents = { { itemID = 778, quantity = 1 }, { itemID = 102, quantity = 1 } } },
  }
  local result = Crafting.EvaluateRecipes(recipes, chainMarket, CHAIN_SETTINGS)
  T.Eq(#result.learned, 1, "the stone has no value of its own; the sword is priced")
  local sword = result.learned[1]
  -- Stone: 2 ore = 60; sword: 60 + 30 = 90; bar 200 - 5% = 190, - 5% fee = 180.
  T.Eq(sword.cost, 90)
  T.Eq(sword.profit, 90)
  T.Eq(sword.reagents[1].crafted.name, "Grinding Stone")
  T.Eq(sword.reagents[1].crafted.learned, true)
  T.Eq(sword.alsoLearn, nil)
end)

T.Case("crafting chain: an unknown step moves the result to the learnable list", function()
  local ns = T.LoadAddon()
  local Crafting = ns.Strategies.Crafting
  local recipes = {
    { id = 5, name = "Grinding Stone", learned = false, outputs = { { itemID = 778, quantity = 2 } },
      reagents = { { itemID = 102, quantity = 2 } } },
    { id = 6, name = "Sword", learned = true, outputs = { { itemID = 301, quantity = 1 } },
      reagents = { { itemID = 778, quantity = 3 } } },
  }
  local result = Crafting.EvaluateRecipes(recipes, chainMarket, CHAIN_SETTINGS)
  T.Eq(#result.learned, 0)
  local sword = result.learnable[1]
  T.Ok(sword, "priced as learnable")
  -- 3 stones need 2 crafts of 2 (whole crafts): 4 ore = 120.
  T.Eq(sword.reagents[1].crafted.crafts, 2)
  T.Eq(sword.cost, 120)
  T.Eq(sword.profit, 60)
  T.Eq(sword.alsoLearn[1], "Grinding Stone")
end)

T.Case("crafting chain: cycles and long chains stop, the recipe stays unpriced", function()
  local ns = T.LoadAddon()
  local Crafting = ns.Strategies.Crafting
  local recipes = {
    { id = 1, name = "A from B", learned = true, outputs = { { itemID = 801, quantity = 1 } }, reagents = { { itemID = 802, quantity = 1 } } },
    { id = 2, name = "B from A", learned = true, outputs = { { itemID = 802, quantity = 1 } }, reagents = { { itemID = 801, quantity = 1 } } },
    { id = 3, name = "Sword from A", learned = true, outputs = { { itemID = 301, quantity = 1 } }, reagents = { { itemID = 801, quantity = 1 } } },
    -- Four levels deep: 901 <- 902 <- 903 <- 904 <- ore.
    { id = 11, learned = true, outputs = { { itemID = 904, quantity = 1 } }, reagents = { { itemID = 102, quantity = 1 } } },
    { id = 12, learned = true, outputs = { { itemID = 903, quantity = 1 } }, reagents = { { itemID = 904, quantity = 1 } } },
    { id = 13, learned = true, outputs = { { itemID = 902, quantity = 1 } }, reagents = { { itemID = 903, quantity = 1 } } },
    { id = 14, name = "Deep", learned = true, outputs = { { itemID = 301, quantity = 1 } }, reagents = { { itemID = 902, quantity = 1 } } },
  }
  local result = Crafting.EvaluateRecipes(recipes, chainMarket, CHAIN_SETTINGS)
  for _, row in ipairs(result.learned) do
    T.NotOk(row.recipeID == 3, "no price from a cycle")
  end
  local deep
  for _, row in ipairs(result.learned) do if row.recipeID == 14 then deep = row end end
  T.Ok(deep, "three levels are allowed (902 <- 903 <- 904 <- ore)")
  T.Ok(result.excluded.reagent_not_on_ah >= 1)
end)

-- Several crafts. Ore: 5 at 30, then 5 at 60 (a dearer level).
local function runMarket(itemID)
  if itemID == 102 then
    return { levels = { { quantity = 5, unitPrice = 30, divisible = true, buyable = true },
      { quantity = 5, unitPrice = 60, divisible = true, buyable = true } } }
  end
  if itemID == 101 then return { levels = {}, sellPrice = 50 } end -- merchant only
  if itemID == 301 then
    -- 100 bars listed from 200: the AH takes 5% of them = 5 without history.
    return { levels = { { quantity = 100, unitPrice = 200, divisible = true, buyable = true },
      { quantity = 1, buyoutTotal = 210, divisible = false, buyable = true },
      { quantity = 1, buyoutTotal = 220, divisible = false, buyable = true } }, sellPrice = 10 }
  end
  return { levels = {}, sellPrice = 0 }
end

-- The multi-craft rules below are about price, demand and reagents: the
-- daily-sales cap is lifted (it has its own test).
local function selling(market, ns)
  ns.Strategies.Crafting.UNMEASURED_UNITS = 1000
  return market
end

T.Case("several crafts: stops where the reagents get dearer than the gain", function()
  local ns = T.LoadAddon()
  local Crafting = ns.Strategies.Crafting
  -- 1 ore (30, then 60) -> 1 linen to a merchant for 50: +20 for 5 crafts, then -10 each.
  local result = Crafting.EvaluateRecipes({ { id = 1, name = "Linen", learned = true,
    outputs = { { itemID = 101, quantity = 1 } }, reagents = { { itemID = 102, quantity = 1 } } } },
    selling(runMarket, ns), { feeBp = 500, bufferBp = 500 })
  local run = result.learned[1].run
  T.Eq(run.crafts, 5)
  T.Eq(run.cost, 150)
  T.Eq(run.profit, 100)
  T.Eq(run.limit, "price")
end)

T.Case("several crafts: the AH takes only part, the rest goes to a merchant", function()
  local ns = T.LoadAddon()
  local Crafting = ns.Strategies.Crafting
  -- 1 ore -> 1 bar. AH: 200 - 5% = 190, - 5% fee; at most 5 bars (5% of 102), then the merchant pays 10.
  local result = Crafting.EvaluateRecipes({ { id = 2, name = "Bar", learned = true,
    outputs = { { itemID = 301, quantity = 1 } }, reagents = { { itemID = 102, quantity = 1 } } } },
    selling(runMarket, ns), { feeBp = 500, bufferBp = 500 })
  local row = result.learned[1]
  T.Eq(row.profit, 180 - 30 - 0, "one craft: 190 - 10 fee = 180 for 30")
  local run = row.run
  T.Eq(run.crafts, 5, "the sixth bar would go to a merchant for 10, below the ore")
  T.Eq(run.sold, 5)
  T.Eq(run.limit, "demand")
  -- 5 x 190 = 950, fee 5% of the total = 48 (rounded up once): 902 - 150.
  T.Eq(run.profit, 752)
end)

T.Case("several crafts: not enough reagents stops the count", function()
  local ns = T.LoadAddon()
  local Crafting = ns.Strategies.Crafting
  -- 2 ore -> 1 linen... plus merchant pays 200: every craft pays, ten ore allow five crafts.
  local market = function(itemID)
    if itemID == 101 then return { levels = {}, sellPrice = 200 } end
    return runMarket(itemID)
  end
  local result = Crafting.EvaluateRecipes({ { id = 3, name = "Linen", learned = true,
    outputs = { { itemID = 101, quantity = 1 } }, reagents = { { itemID = 102, quantity = 2 } } } },
    selling(market, ns), { feeBp = 500, bufferBp = 500 })
  local run = result.learned[1].run
  T.Eq(run.crafts, 5)
  T.Eq(run.limit, "reagents")
  T.Eq(run.cost, 5 * 30 + 5 * 60)
end)

T.Case("several crafts: at most what sells in a day, and at most 10% of the gold on materials", function()
  local ns = T.LoadAddon()
  local Crafting = ns.Strategies.Crafting
  local recipe = { { id = 2, name = "Bar", learned = true,
    outputs = { { itemID = 301, quantity = 1 } }, reagents = { { itemID = 102, quantity = 1 } } } }
  local settings = { feeBp = 500, bufferBp = 500 }
  -- Measured sales: about 2.4 a day -> two crafts.
  T.Eq(Crafting.SalesCrafts({ sales = { perHour = 0.2, hours = 20 } }, 1), 2, "4.8 gone a day, half sold: two")
  T.Eq(Crafting.SalesCrafts({ sales = { perHour = 0, hours = 20 } }, 1), 1, "none sold: still one")
  T.Eq(Crafting.SalesCrafts({ sales = { perHour = 7.1, hours = 2.4 } }, 1), 5,
    "watched 2.4 h only (the knife seen in game): not measured yet, five")
  T.Eq(Crafting.SalesCrafts({}, 1), 5, "not measured: five")
  T.Eq(Crafting.SalesCrafts({}, 2), 2, "two per craft, not measured: two crafts")
  local run = Crafting.EvaluateRecipes({ { id = 3, name = "Linen", learned = true,
    outputs = { { itemID = 101, quantity = 1 } }, reagents = { { itemID = 102, quantity = 1 } } } },
    function(itemID)
      if itemID == 101 then return { levels = {}, sellPrice = 200 } end
      return runMarket(itemID)
    end, settings).learned[1].run
  T.Eq(run.crafts, 5, "a merchant would take ten: five while sales are not measured")
  T.Eq(run.limit, "sales")
  -- Gold: 10% of 1 silver = 10 copper, one ore costs 30: not even one craft.
  local poor = Crafting.EvaluateRecipes(recipe, selling(runMarket, ns), settings, nil, nil, 100).learned[1].run
  T.Ok(poor.overBudget, "one craft needs more than 10% of the gold")
  -- 10% of 9 silver = 90: three ore at 30.
  local some = Crafting.EvaluateRecipes(recipe, selling(runMarket, ns), settings, nil, nil, 900).learned[1].run
  T.Eq(some.crafts, 3)
  T.Eq(some.limit, "gold")
  T.NotOk(some.overBudget)
end)

T.Case("an AH price far above the merchant's, sales not watched, is not trusted", function()
  local ns = T.LoadAddon()
  local Crafting = ns.Strategies.Crafting
  local settings = { feeBp = 500, bufferBp = 500 }
  -- Copper Shortsword seen in game: ten listed at 2 gold, merchant 7 copper.
  local levels = {}
  for i = 1, 10 do levels[i] = { quantity = 1, buyoutTotal = 20000, divisible = false, buyable = true, id = i } end
  local sword = { levels = levels, sellPrice = 7, classID = 2 }
  T.Ok(Crafting.SuspectPrice(sword))
  local best = Crafting.Exits(sword, 1, settings)
  T.Eq(best.exit, "vendor", "only the merchant")
  -- The same price backed by sales watched for a day is trusted.
  local watched = { levels = levels, sellPrice = 7, classID = 2,
    sales = { perHour = 0.5, hours = 24, clearPrice = 20000 } }
  T.NotOk(Crafting.SuspectPrice(watched))
  -- Materials (trade goods, class 7) are never suspect: a herb at 300 times
  -- its merchant price still sells at once.
  local herb = { levels = { { quantity = 20, unitPrice = 300, divisible = true, buyable = true } }, sellPrice = 1,
    classID = 7 }
  T.NotOk(Crafting.SuspectPrice(herb))
  -- No merchant price: nothing to compare with.
  T.NotOk(Crafting.SuspectPrice({ levels = levels, classID = 2 }))
end)

T.Case("posting waits while a scan reads the AH", function()
  local ns = T.LoadAddon()
  local scanning = true
  local selling = setmetatable({
    post = { Supports = function() return true end }, ah = { IsOpen = function() return true end },
    scanning = function() return scanning end, scanAge = function() return 60 end,
  }, { __index = ns.Services.Selling })
  T.Eq(selling:Blocked(), "scanning")
  scanning = false
  T.Eq(selling:Blocked(), nil)
end)

-- Gathering ------------------------------------------------------------------
local Gathering = ns.Strategies.Gathering

local function gatherInput(prices, extra)
  local input = {
    skills = { mining = 132 }, level = 40, feeBp = 500,
    price = function(itemID) return prices[itemID] end,
    recipes = {
      { id = 2658, name = "Smelt Silver", learned = true, reagents = { { itemID = 2775, quantity = 1 } },
        outputs = { { itemID = 2842, quantity = 1 } } },
      { id = 3307, name = "Smelt Iron", learned = false, reagents = { { itemID = 2772, quantity = 1 } },
        outputs = { { itemID = 3575, quantity = 1 } } },
      { id = 3308, name = "Smelt Gold", learned = false, reagents = { { itemID = 2776, quantity = 1 } },
        outputs = { { itemID = 3577, quantity = 1 } } },
    },
  }
  for key, value in pairs(extra or {}) do input[key] = value end
  return input
end

local function byItem(rows, itemID)
  for _, row in ipairs(rows) do if row.itemID == itemID then return row end end
end

T.Case("gathering: silver is worth more smelted, iron and gold raw (2026-12-09 prices)", function()
  local rows = Gathering.Rows(gatherInput({
    [2775] = { price = 611, min = 600, depth = 40 }, [2842] = { price = 876, min = 870, depth = 369 },
    [2772] = { price = 450, min = 399, depth = 1726 }, [3575] = { price = 341, min = 330 },
    [2776] = { price = 1529, min = 1529, depth = 865 }, [3577] = { price = 1018, min = 1000 },
  }))
  local silver, iron, gold = byItem(rows, 2775), byItem(rows, 2772), byItem(rows, 2776)
  T.Eq(silver.best, "smelt")
  T.Eq(silver.smeltNet, 876 - 43, "bar net of the 5% fee")
  T.Eq(silver.value, 833)
  T.Eq(silver.flip, 833 - 600, "AH only: ore at its lowest, bar sold")
  T.Ok(silver.smeltLearned)
  T.Eq(iron.best, "sell")
  T.Eq(iron.sellNet, 450 - 22)
  T.NotOk(iron.smeltLearned)
  T.NotOk(iron.flip, "the bar is worth less than the ore")
  T.Ok(iron.can)
  T.NotOk(gold.can, "Gold needs 155")
  T.Eq(gold.missing, 23)
  T.Eq(gold.best, "sell")
end)

T.Case("gathering: what can be gathered now comes first, then by value; no profession, no rows", function()
  local prices = {
    [2772] = { price = 450, min = 399 }, [2776] = { price = 1529, min = 1529 }, [2770] = { price = 150, min = 146 },
    [4338] = { price = 556, min = 550 }, [14047] = { price = 2000, min = 1900 }, [4234] = { price = 384, min = 374 },
  }
  local rows = Gathering.Rows(gatherInput(prices))
  T.Eq(rows[1].itemID, 4338, "Mageweave at level 40, the most valuable within reach")
  T.Eq(rows[2].itemID, 2772)
  T.Eq(rows[3].itemID, 2770)
  T.NotOk(rows[4].can)
  T.NotOk(byItem(rows, 4234), "no Skinning: no leather rows")
  local skinner = Gathering.Rows(gatherInput(prices, { skills = { skinning = 139 } }))
  T.Ok(byItem(skinner, 4234), "Skinning: leather rows")
  T.NotOk(byItem(skinner, 4234).can, "Heavy Leather needs 150")
  T.NotOk(byItem(skinner, 2772), "no Mining: no ore rows")
  T.Eq(#Gathering.Rows(gatherInput({}, { skills = {} })), 0)
end)

T.Case("gathering: skills from GetProfessions by skill line, then by name", function()
  local skills = Gathering.Skills({
    { name = "Mining", skill = 141, skillLine = 186 }, { name = "Blacksmithing", skill = 90, skillLine = 164 },
    { name = "Scuoiatura", skill = 139 },
  })
  T.Eq(skills.mining, 141)
  T.Eq(skills.skinning, 139)
  T.Eq(skills.blacksmithing, nil)
  T.Ok(Gathering.WatchedKeys()["i:2772:0"])
end)
