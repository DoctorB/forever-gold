-- Crafting: buy reagents, craft, sell (spec 9.4), phase 4.
--   profitCraft = netOutputRevenue - reagentCost - extraCosts - expectedLostDeposits
-- Reagents already in bags are not free: their opportunity cost is reported
-- separately from the incremental money cost. Bound outputs have no AH value.
local _, ns = ...

local Money = ns.Economy.Money
local Depth = ns.Economy.Depth
local Costs = ns.Economy.Costs
local Crafting = { id = "crafting" }
ns.Strategies.Crafting = Crafting

local function outputPerCraft(recipe, itemID)
  for _, output in ipairs(recipe.outputs) do
    if output.itemID == itemID then return output.quantity end
  end
  return nil
end

-- Whole crafts needed for `needed` units of the recipe's output itemID.
-- Returns { crafts, outputs, reagents = { [itemID] = qty } } or nil, reason.
function Crafting.Plan(recipe, itemID, needed)
  local per = outputPerCraft(recipe, itemID)
  if not Money.IsQuantity(per) then return nil, "output_unknown" end
  if not Money.IsQuantity(needed) then return nil, "quantity" end
  local crafts = math.ceil(needed / per)
  local reagents = {}
  for _, reagent in ipairs(recipe.reagents) do
    if not Money.IsQuantity(reagent.quantity) then return nil, "reagent_unknown" end
    reagents[reagent.itemID] = (reagents[reagent.itemID] or 0) + reagent.quantity * crafts
  end
  return { crafts = crafts, outputs = crafts * per, reagents = reagents }
end

-- Monetary evaluation of a plan.
-- market[itemID] = { levels = {...}, owned = n, ownedValue = copper per unit? }
-- outputPrice: prudent gross unit price for the output (nil = unknown).
function Crafting.Price(plan, market, outputPrice, feeBp, extra)
  local cost, opportunity = 0, 0
  for itemID, quantity in pairs(plan.reagents) do
    local entry = market[itemID] or {}
    local owned = math.min(entry.owned or 0, quantity)
    local toBuy = quantity - owned
    if toBuy > 0 then
      local purchase = Depth.BuyCost(entry.levels or {}, toBuy)
      if not purchase or not purchase.complete then return nil, "reagent_depth" end
      cost = cost + purchase.cost
    end
    if owned > 0 then
      if not Money.IsCopper(entry.ownedValue) then return nil, "owned_value_unknown" end
      opportunity = opportunity + entry.ownedValue * owned
    end
  end
  if not Money.IsCopper(outputPrice) then return nil, "output_price_unknown" end
  local result, reason = Costs.Evaluate({
    B = 0, R = outputPrice * plan.outputs, feeBp = feeBp, L = extra and extra.lostDeposits or 0,
    X = cost + (extra and extra.costs or 0),
  })
  if not result then return nil, reason end
  result.moneyCost = cost
  result.opportunityCost = opportunity
  result.economicProfit = result.profit - opportunity
  return result
end

-- Strategy entry point for the per-item pipeline: crafting spans several
-- items, so it runs once over all recipes (Crafting.EvaluateRecipes).
function Crafting.Evaluate(context)
  local recipes = context.recipes or ns.Data.Recipes
  if not recipes or recipes.status ~= "observed" then
    return {}, { recipes_unavailable = 1 }
  end
  return {}, {}
end

local MarketValue = ns.Economy.MarketValue

-- Best exit for `quantity` crafted units of one output.
-- market: { levels, sellPrice?, estimate?, sales? (SellThrough:Stats) }. Returns { exit, net, gross, fee }
-- for the merchant and for the AH (history-based or, without three days of
-- history, the lowest current listing), the better one first; nil if none.
-- The "current lowest" AH price is used only with at least this many
-- listings of the result: in game (2026-11-07) single overpriced weapons and
-- armour made unlearned recipes look worth 100-250 gold.
Crafting.MIN_LISTINGS = 3

-- Listings and units of an item on the AH, computed once per market entry.
function Crafting.Liquidity(market)
  if not market then return 0, 0, nil end
  if market.book == nil then
    local book = Depth.Book(market.levels or {})
    local units = 0
    for _, level in ipairs(book) do units = units + level.quantity end
    market.book, market.units = book, units
  end
  local first = market.book[1]
  local lowest = first and (first.divisible and first.unitPrice or Money.DivCeil(first.buyoutTotal, first.quantity))
  return #market.book, market.units, lowest
end

-- Without price history, the AH is assumed to take at most this share of
-- the units already listed (at least one): a guess, labelled speculative.
Crafting.AH_NOW_SHARE_BP = 500

-- Units the AH cannot take go to a merchant when the item has a merchant
-- price; otherwise they stay unsold (no revenue counted).
local function withRest(exit, sold, quantity, sellPrice)
  local rest = quantity - sold
  exit.sold, exit.unsold, exit.vendorUnits = sold, 0, 0
  if rest > 0 then
    if Money.IsCopper(sellPrice) and sellPrice > 0 then
      local extra = Money.Mul(sellPrice, rest)
      exit.gross, exit.net, exit.vendorUnits = exit.gross + extra, exit.net + extra, rest
    else
      exit.unsold = rest
    end
  end
  return exit
end

-- Expected deposit loss of an AH sale (Economy/Deposit), 0 when the
-- deposit is unknown (no merchant price): the row then says so.
local function depositLoss(market, units, settings)
  local deposit = market and market.depositFor and market.depositFor(units)
  if not deposit then return 0 end
  return ns.Economy.Deposit.ExpectedLoss(deposit, settings.depositLossBp or ns.Strategies.Resale.DEFAULT_DEPOSIT_LOSS_BP) or 0
end

-- An AH price far above the merchant price, with no sales watched long
-- enough to back it, is not trusted: in game 2026-12-10 ten Copper
-- Shortswords (a level 4 weapon) were listed at 2 gold and Forever Gold
-- posted one at 1 copper under (owner: "sicuramente un prezzo gonfiato").
Crafting.SUSPECT_RATIO = 100
-- Only equipment (weapons 2, armour 4): materials with a tiny merchant price
-- sell at many times it, and they sell at once (owner 2026-12-10).
Crafting.SUSPECT_CLASSES = { [2] = true, [4] = true }

function Crafting.SuspectPrice(market)
  if not market or not Crafting.SUSPECT_CLASSES[market.classID] then return false end
  local sellPrice = market.sellPrice
  if not (Money.IsCopper(sellPrice) and sellPrice > 0) then return false end
  local sales = market.sales
  if sales and (sales.hours or 0) >= Crafting.SALES_MIN_HOURS then return false end
  local _, _, lowest = Crafting.Liquidity(market)
  local reference = lowest or (market.estimate and market.estimate.reference)
  return type(reference) == "number" and reference > sellPrice * Crafting.SUSPECT_RATIO
end

function Crafting.Exits(market, quantity, settings)
  local exits = {}
  local sellPrice = market and market.sellPrice
  if Money.IsCopper(sellPrice) and sellPrice > 0 then
    local gross = Money.Mul(sellPrice, quantity)
    exits[#exits + 1] = { exit = "vendor", gross = gross, net = gross, fee = 0 }
  end
  -- A bound output (bind on pickup) cannot be sold on the AH; an
  -- inflated AH price is no exit either (SuspectPrice).
  if market and (market.bound or Crafting.SuspectPrice(market)) then
    table.sort(exits, function(a, b) return a.net > b.net end)
    return exits[1], exits
  end
  local levels = market and market.levels or {}
  local feeBp = settings.feeBp or 500
  local _, _, competitor = Crafting.Liquidity(market)
  -- Sales evidence (Services/SellThrough): watched long enough and nothing
  -- sold means no AH exit at all; units sold cap price and quantity.
  local sales = market and market.sales
  local salePrice, saleUnits = MarketValue.SalesLimit(sales)
  if sales and not salePrice then
    table.sort(exits, function(a, b) return a.net > b.net end)
    return exits[1], exits
  end
  local resale = market and market.estimate and MarketValue.PrudentResale({
    estimate = market.estimate, competitor = competitor, units = quantity, bufferBp = settings.bufferBp,
    sales = sales,
  })
  if resale then
    local net, fee = Costs.NetRevenue(resale.prudentGross, feeBp)
    net = net and net - depositLoss(market, resale.sellUnits, settings)
    if net and net > 0 then
      exits[#exits + 1] = withRest({ exit = "ah", gross = resale.prudentGross, net = net, fee = fee,
        deposit = market.depositFor and market.depositFor(resale.sellUnits), sales = sales ~= nil },
        resale.sellUnits, quantity, sellPrice)
    end
  else
    local listings, units, lowest = Crafting.Liquidity(market)
    if lowest and listings >= Crafting.MIN_LISTINGS then
      if salePrice and salePrice < lowest then lowest = salePrice end
      local unit = lowest - Money.ShareUp(lowest, settings.bufferBp or 0)
      local cap = saleUnits or math.max(1, math.floor(units * Crafting.AH_NOW_SHARE_BP / Money.BP))
      local sold = math.min(quantity, cap)
      local gross = Money.Mul(unit, sold)
      local net, fee = Costs.NetRevenue(gross, feeBp)
      net = net and net - depositLoss(market, sold, settings)
      if net and net > 0 then
        exits[#exits + 1] = withRest({ exit = "ah_now", gross = gross, net = net, fee = fee,
          deposit = market.depositFor and market.depositFor(sold), sales = sales ~= nil }, sold, quantity, sellPrice)
      end
    end
  end
  table.sort(exits, function(a, b) return a.net > b.net end)
  return exits[1], exits
end

-- One recipe, one craft: reagents bought on the AH at their real depth, the
-- output sold at its best exit. market(itemID) -> { levels, sellPrice?, estimate? } or nil;
-- cache: per-run table shared by all recipes (reagent costs by item and quantity).
-- Returns a row, or nil, reason.
-- Reagents the player can make: a reagent with no price (not on the AH,
-- no merchant seen) or too few units is costed by the cheapest recipe of
-- the catalogue that produces it, down to MAX_CHAIN levels. In game
-- (2026-11-07) Solid Grinding Stone alone blocked 20 recipes, and it is made
-- from Solid Stone.
Crafting.MAX_CHAIN = 3

-- Recipes by the item they produce.
function Crafting.Producers(recipes)
  local producers = {}
  for _, recipe in ipairs(recipes or {}) do
    local output = recipe.outputs and recipe.outputs[1]
    if output and Money.IsQuantity(output.quantity) then
      local list = producers[output.itemID] or {}
      producers[output.itemID] = list
      list[#list + 1] = recipe
    end
  end
  return producers
end

local acquire

-- Cheapest way to make `quantity` units with a producing recipe, or nil.
-- Returns { cost, crafts, recipe, learned (whole chain), alsoLearn = { names } }.
local function craftCost(itemID, quantity, ctx, depth, visiting)
  local list = ctx.producers and ctx.producers[itemID]
  if not list or depth >= Crafting.MAX_CHAIN then return nil end
  visiting[itemID] = true
  local best
  for _, producer in ipairs(list) do
    local per = producer.outputs[1].quantity
    local crafts = math.ceil(quantity / per)
    local cost, learned, alsoLearn, ok = 0, producer.learned == true, {}, true
    if not learned then alsoLearn[#alsoLearn + 1] = producer.name or ("#" .. tostring(producer.id)) end
    for _, reagent in ipairs(producer.reagents or {}) do
      local part = (not visiting[reagent.itemID]) and acquire(reagent.itemID, reagent.quantity * crafts, ctx, depth + 1, visiting)
      if not part then
        ok = false
        break
      end
      cost = cost + part.cost
      if part.crafted then
        learned = learned and part.crafted.learned
        for _, name in ipairs(part.crafted.alsoLearn) do alsoLearn[#alsoLearn + 1] = name end
      end
    end
    -- Prefer recipes already known, then the cheaper one.
    if ok and (not best or (learned and not best.learned) or (learned == best.learned and cost < best.cost)) then
      best = { cost = cost, crafts = crafts, recipe = producer, learned = learned, alsoLearn = alsoLearn }
    end
  end
  visiting[itemID] = nil
  return best
end

-- Cost of `quantity` units: AH and merchant first, otherwise made by the
-- player. Returns { cost, merchant, crafted? } or nil, reason.
acquire = function(itemID, quantity, ctx, depth, visiting)
  local key = itemID .. "x" .. quantity
  local cached = ctx.buys[key]
  if cached ~= nil and depth == 0 then
    if cached then return cached end
    return nil, ctx.reasons[key]
  end
  local entry = ctx.market(itemID)
  local levels = entry and (entry.reagentLevels or entry.levels)
  local purchase
  if levels and #levels > 0 then
    -- Sorted once per item and run: several quantities are priced per recipe.
    entry.reagentBook = entry.reagentBook or Depth.Book(levels)
    purchase = Depth.BuyCostSorted(entry.reagentBook, quantity)
  end
  local result, reason
  if purchase and purchase.complete then
    local merchant = false
    for _, use in ipairs(purchase.used) do if use.level and use.level.merchant then merchant = true end end
    -- used: the book levels bought from ({ level, units, cost }), for the
    -- materials purchase (Crafting.Materials).
    result = { cost = purchase.cost, merchant = merchant, used = purchase.used }
  else
    reason = purchase and "reagent_depth" or "reagent_not_on_ah"
    local made = craftCost(itemID, quantity, ctx, depth, visiting)
    if made then result = { cost = made.cost, merchant = false, crafted = made } end
  end
  if depth == 0 then
    ctx.buys[key] = result or false
    ctx.reasons[key] = reason
  end
  return result, reason
end

-- Context shared by all recipes of one run (caches and producers).
function Crafting.Context(recipes, market, ownedCount, money)
  return { buys = {}, reasons = {}, market = market, producers = Crafting.Producers(recipes), ownedCount = ownedCount,
    money = money }
end

-- Several crafts: the reagents are bought deeper into the AH book (dearer
-- lots, possibly running out) and the AH takes only so many results (the
-- rest goes to a merchant or stays unsold). Every count from 1 to
-- MAX_CRAFTS is priced and the one with the largest total gain is kept,
-- with what stopped it: "reagents" (not enough on sale), "demand" (the AH
-- would not take more), "price" (dearer reagents) or "max".
Crafting.MAX_CRAFTS = 20
-- Owner 2026-12-10 (the panel suggested 20 Big Bronze Knife, about 5 gold of
-- materials): at most what sells in about a day (SALES_HOURS of the rate
-- measured between scans), UNMEASURED_UNITS when no rate is measured yet,
-- and never more than GOLD_SHARE_BP of the player's gold on materials.
Crafting.SALES_HOURS = 24
Crafting.UNMEASURED_UNITS = 5
Crafting.GOLD_SHARE_BP = 1000
-- A rate counts only after this many hours watched, and only this share of
-- the units gone counts as sold (expired and cancelled auctions vanish too).
-- In game 2026-12-10: Big Bronze Knife, 17 gone in 2.4 h watched = 171 "a
-- day", and the cap still allowed 20 knives.
Crafting.SALES_MIN_HOURS = 12
Crafting.SALES_SHARE = 0.5

-- Most crafts the sales allow (at least one).
function Crafting.SalesCrafts(outputMarket, perCraft)
  local sales = outputMarket and outputMarket.sales
  local units = Crafting.UNMEASURED_UNITS
  if sales and type(sales.perHour) == "number" and (sales.hours or 0) >= Crafting.SALES_MIN_HOURS then
    units = math.floor(sales.perHour * Crafting.SALES_HOURS * Crafting.SALES_SHARE)
  end
  return math.max(1, math.floor(units / math.max(1, perCraft or 1)))
end

-- Gold to spend now for `crafts` (reagents in the bags not bought), or nil.
local function spendFor(recipe, output, crafts, ctx)
  local spend = 0
  for _, reagent in ipairs(recipe.reagents or {}) do
    local need = reagent.quantity * crafts
    local have = ctx.ownedCount and math.min(ctx.ownedCount(reagent.itemID) or 0, need) or 0
    if need > have then
      local part = acquire(reagent.itemID, need - have, ctx, 0, { [output.itemID] = true })
      if not part then return nil end
      spend = spend + part.cost
    end
  end
  return spend
end

-- Gold the materials may take, or nil when the player's gold is unknown.
function Crafting.GoldCap(ctx)
  if type(ctx.money) ~= "number" then return nil end
  return Money.ShareDown(ctx.money, Crafting.GOLD_SHARE_BP)
end

function Crafting.BestRun(recipe, output, outputMarket, settings, ctx, first)
  local best, limit = first, nil
  local salesCrafts = Crafting.SalesCrafts(outputMarket, output.quantity)
  local cap = Crafting.GoldCap(ctx)
  for crafts = 2, Crafting.MAX_CRAFTS do
    if crafts > salesCrafts then
      limit = limit or "sales"
      break
    end
    local spend = cap and spendFor(recipe, output, crafts, ctx)
    if cap and spend and spend > cap then
      limit = limit or "gold"
      break
    end
    local cost, ok = 0, true
    for _, reagent in ipairs(recipe.reagents or {}) do
      local part = acquire(reagent.itemID, reagent.quantity * crafts, ctx, 0, { [output.itemID] = true })
      if not part then
        ok = false
        break
      end
      cost = cost + part.cost
    end
    if not ok then
      limit = limit or "reagents"
      break
    end
    local exit = Crafting.Exits(outputMarket, output.quantity * crafts, settings)
    if not exit then break end
    local profit = exit.net - cost
    if profit > best.profit then
      best = { crafts = crafts, cost = cost, revenue = exit.net, profit = profit, exit = exit.exit, sold = exit.sold,
        vendorUnits = exit.vendorUnits, unsold = exit.unsold }
      limit = nil
    elseif not limit then
      limit = ((exit.unsold or 0) > 0 or (exit.vendorUnits or 0) > 0) and "demand" or "price"
    end
  end
  best.limit = limit or (best.crafts == Crafting.MAX_CRAFTS and "max" or "price")
  return best
end

-- Reagents already in the bags (spec 9.4): they are not free, so the gain
-- stays computed at market prices, but the money to spend now only covers
-- what is missing. Fills run.spend (gold to spend), run.ownedValue (market
-- value of the reagents used from the bags) and run.owned[itemID] = units.
-- Where each reagent of the run comes from: run.materials = { { itemID,
-- need, have, missing, source, cost, lots?, crafted? } } in recipe order.
-- source: "bags" (nothing missing), "ah" (the missing units on the AH),
-- "merchant" (a merchant level is among the cheapest), "craft" (made by a
-- producing recipe), "none". lots: the AH levels the missing units come from
-- ({ listing, quantity, cost }). run.buyable: something is missing and all of
-- it is on the AH.
function Crafting.Materials(recipe, output, run, ctx)
  local materials, missingAny, allAH = {}, false, true
  for _, reagent in ipairs(recipe.reagents or {}) do
    local need = reagent.quantity * run.crafts
    local have = ctx.ownedCount and math.min(ctx.ownedCount(reagent.itemID) or 0, need) or 0
    local material = { itemID = reagent.itemID, need = need, have = have, missing = need - have, cost = 0 }
    if material.missing <= 0 then
      material.source = "bags"
    else
      missingAny = true
      local part = acquire(reagent.itemID, material.missing, ctx, 0, { [output.itemID] = true })
      if not part then
        material.source = "none"
      elseif part.crafted then
        material.source, material.cost = "craft", part.cost
        material.crafted = { recipeID = part.crafted.recipe.id, name = part.crafted.recipe.name,
          crafts = part.crafted.crafts, learned = part.crafted.learned }
      elseif part.merchant then
        material.source, material.cost = "merchant", part.cost
      else
        material.source, material.cost, material.lots = "ah", part.cost, {}
        for _, use in ipairs(part.used or {}) do
          material.lots[#material.lots + 1] = { listing = use.level, quantity = use.units, cost = use.cost }
        end
      end
      if material.source ~= "ah" then allAH = false end
    end
    materials[#materials + 1] = material
  end
  run.materials, run.buyable = materials, missingAny and allAH
  return run
end

-- Even one craft needs more gold than the share allowed: not suggested.
local function overBudget(run, ctx)
  local cap = Crafting.GoldCap(ctx)
  if cap and (run.spend or run.cost) > cap then run.overBudget, run.limit = true, "gold" end
  return run
end

function Crafting.Spend(recipe, output, run, ctx)
  run.spend, run.ownedValue, run.owned = run.cost, 0, nil
  Crafting.Materials(recipe, output, run, ctx)
  if not ctx.ownedCount then return overBudget(run, ctx) end
  local spend = 0
  for _, reagent in ipairs(recipe.reagents or {}) do
    local need = reagent.quantity * run.crafts
    local have = math.min(ctx.ownedCount(reagent.itemID) or 0, need)
    local full = acquire(reagent.itemID, need, ctx, 0, { [output.itemID] = true })
    if not full then return run end
    if have > 0 then
      run.owned = run.owned or {}
      run.owned[reagent.itemID] = have
      local rest = need - have
      local part = rest > 0 and acquire(reagent.itemID, rest, ctx, 0, { [output.itemID] = true }) or { cost = 0 }
      if not part then return run end
      spend = spend + part.cost
    else
      spend = spend + full.cost
    end
  end
  run.spend, run.ownedValue = spend, run.cost - spend
  return overBudget(run, ctx)
end

function Crafting.EvaluateRecipe(recipe, market, settings, ctx)
  local output = recipe.outputs and recipe.outputs[1]
  if not output or not Money.IsQuantity(output.quantity) then return nil, "output_unknown" end
  ctx = ctx or Crafting.Context(nil, market)
  ctx.buys, ctx.reasons, ctx.market = ctx.buys or {}, ctx.reasons or {}, ctx.market or market
  local cost, reagents, learned, alsoLearn = 0, {}, recipe.learned == true, {}
  for _, reagent in ipairs(recipe.reagents or {}) do
    local part, reason = acquire(reagent.itemID, reagent.quantity, ctx, 0, { [output.itemID] = true })
    if not part then return nil, reason end
    cost = cost + part.cost
    local crafted = part.crafted
    if crafted then
      learned = learned and crafted.learned
      for _, name in ipairs(crafted.alsoLearn) do alsoLearn[#alsoLearn + 1] = name end
    end
    reagents[#reagents + 1] = { itemID = reagent.itemID, quantity = reagent.quantity, cost = part.cost,
      merchant = part.merchant,
      crafted = crafted and { recipeID = crafted.recipe.id, name = crafted.recipe.name, crafts = crafted.crafts,
        learned = crafted.learned } or nil }
  end
  local outputMarket = market(output.itemID)
  local best, exits = Crafting.Exits(outputMarket, output.quantity, settings)
  local listings, units = Crafting.Liquidity(outputMarket)
  if not best then
    if outputMarket and outputMarket.sellPrice == nil then return nil, "output_price_pending" end
    if listings > 0 and listings < Crafting.MIN_LISTINGS then return nil, "thin_market" end
    return nil, "output_no_value"
  end
  local profit = best.net - cost
  local run = Crafting.BestRun(recipe, output, outputMarket, settings, ctx,
    { crafts = 1, cost = cost, revenue = best.net, profit = profit, exit = best.exit, sold = best.sold,
      vendorUnits = best.vendorUnits, unsold = best.unsold })
  Crafting.Spend(recipe, output, run, ctx)
  return {
    run = run,
    strategy = "crafting", recipeID = recipe.id, name = recipe.name, profession = recipe.profession,
    -- Known only when every recipe of the chain is known; otherwise the
    -- recipes still to learn are listed (alsoLearn, besides this one).
    learned = learned, alsoLearn = #alsoLearn > 0 and alsoLearn or nil, difficulty = recipe.difficulty,
    outputItemID = output.itemID, quantity = output.quantity, quantityMax = recipe.quantityMax,
    cost = cost, reagents = reagents, exit = best.exit, gross = best.gross, fee = best.fee, revenue = best.net,
    profit = profit, roi = cost > 0 and profit / cost or nil, exits = exits,
    listings = listings, units = units, -- the result already on the AH (competition)
    -- The merchant price is verified in game; AH exits have no deposit
    -- estimate yet and the "now" price has no history behind it.
    class = best.exit == "vendor" and "prudent" or "speculative",
  }
end

-- All recipes, in steps (one recipe each) so the client can spread them
-- over frames: in game one pass over ~690 recipes took 360-380 ms in a
-- single frame (2026-11-07, build 70862). EvaluateRecipes runs all steps.
-- Result: { learned = rows, learnable = rows, counts, excluded }, rows with
-- a positive profit only, best profit first.
-- A recipe still to learn and its skill requirement, for the character's
-- skill: { skill, exact = true, cost } when a trainer gave it, else
-- { trivial } (the grey level, an upper bound); `later` when it needs more
-- skill than the character has. Recipes turn grey 20-75 points above the
-- skill they require in the data seen (e.g. Smelt Copper 1 -> 70, Smelt
-- Thorium 230 -> 250): REACH_SPAN keeps a margin before calling it later.
Crafting.REACH_SPAN = 100

function Crafting.Reach(recipe, skill)
  if recipe.learned then return nil end
  local known = type(skill) == "number"
  if type(recipe.requiredSkill) == "number" then
    return { skill = recipe.requiredSkill, exact = true, cost = recipe.learnCost,
      later = known and skill < recipe.requiredSkill }
  end
  if type(recipe.trivial) == "number" then
    return { trivial = recipe.trivial, later = known and skill + Crafting.REACH_SPAN < recipe.trivial }
  end
  return nil
end

-- skills: { [profession] = current skill } of the character (optional).
function Crafting.BeginRecipes(recipes, market, settings, ownedCount, skills, money)
  return {
    skills = skills or {},
    recipes = recipes, market = market, settings = settings,
    cache = Crafting.Context(recipes, market, ownedCount, money),
    result = { learned = {}, learnable = {}, excluded = {}, counts = { recipes = #recipes, evaluated = 0 } },
  }
end

function Crafting.RecipeStep(job, index)
  local result = job.result
  local recipe = job.recipes[index]
  local reach = Crafting.Reach(recipe, job.skills[recipe.profession])
  if reach and reach.later then
    -- Needs more skill than the character has: not a choice for now.
    result.excluded.skill = (result.excluded.skill or 0) + 1
    return
  end
  local row, reason = Crafting.EvaluateRecipe(recipe, job.market, job.settings, job.cache)
  if row then
    row.requires = reach
    result.counts.evaluated = result.counts.evaluated + 1
    if row.run.profit > 0 then
      local list = row.learned and result.learned or result.learnable
      list[#list + 1] = row
    else
      result.excluded.no_profit = (result.excluded.no_profit or 0) + 1
    end
  else
    result.excluded[reason] = (result.excluded[reason] or 0) + 1
  end
end

function Crafting.FinishRecipes(job)
  local result = job.result
  -- Best total gain first (several crafts), then the gain of one craft.
  local function byProfit(a, b)
    if a.run.profit ~= b.run.profit then return a.run.profit > b.run.profit end
    if a.profit ~= b.profit then return a.profit > b.profit end
    return a.recipeID < b.recipeID
  end
  table.sort(result.learned, byProfit)
  table.sort(result.learnable, byProfit)
  return result
end

function Crafting.EvaluateRecipes(recipes, market, settings, ownedCount, skills, money)
  local job = Crafting.BeginRecipes(recipes, market, settings, ownedCount, skills, money)
  for index = 1, #recipes do Crafting.RecipeStep(job, index) end
  return Crafting.FinishRecipes(job)
end
