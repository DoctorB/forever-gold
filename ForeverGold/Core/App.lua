-- App: wires adapters, data, services and UI hooks together.
-- Built from an injected `env` (the global table in game, a fake offline),
-- so the whole addon can be loaded and driven by the offline tests.
local _, ns = ...

local App = {}
ns.Core.App = App

function App.New(env)
  local self = setmetatable({ env = env, loaded = false }, { __index = App })
  local client = ns.Compat.ClientAdapter.New(env)
  self.client = client
  self.capabilities = ns.Core.Capabilities.New()
  self.schedulerEnv = client:SchedulerEnv()
  self.clock = self.schedulerEnv.now
  self.bus = ns.Core.EventBus.New(function(message) self:Log(message) end)
  return self
end

App.ERRORS_KEEP = 20

-- Errors caught in events, bus listeners, timers and frame steps. Kept in
-- memory and in ForeverGoldDB.diagnostics.errors (newest last, bounded), so
-- an error seen in game can be read after a /reload or a logout; a repeat of
-- the last one only raises its count.
function App:Log(message)
  message = tostring(message)
  self.errors = self.errors or {}
  self.errors[#self.errors + 1] = message
  while #self.errors > App.ERRORS_KEEP do table.remove(self.errors, 1) end
  local db = self.store and self.store.db
  if not (db and db.diagnostics) then return end
  local saved = db.diagnostics.errors or {}
  db.diagnostics.errors = saved
  local last = saved[#saved]
  local now = self.clock()
  if last and last.message == message:sub(1, 400) then
    last.count, last.last = (last.count or 1) + 1, now
    return
  end
  local ok, inInstance, kind = self.client:Call(nil, "IsInInstance")
  saved[#saved + 1] = { t = now, message = message:sub(1, 400), count = 1,
    instance = ok and inInstance and type(kind) == "string" and kind or nil }
  while #saved > App.ERRORS_KEEP do table.remove(saved, 1) end
end

-- saved: the SavedVariables table as handed over by the client.
-- Returns the table to assign back to the global.
function App:Load(saved)
  local clock = self.clock
  self.store = ns.Data.Store.New(saved, { now = clock() })
  -- Evidence the addon gathered itself on this client (e.g. vendor check).
  self.store.db.verifiedRuntime = self.store.db.verifiedRuntime or {}
  ns.Core.Capabilities.runtime = self.store.db.verifiedRuntime
  self.client:Detect(self.capabilities)
  self.scheduler = ns.Core.Scheduler.New(self.schedulerEnv)
  self.work = ns.Core.Scheduler.New(self.schedulerEnv) -- history and evaluation steps
  self.craftWork = ns.Core.Scheduler.New(self.schedulerEnv) -- crafting steps
  self.ah = ns.Compat.AuctionHouse.New(self.client)
  self.items = ns.Compat.Items.New(self.client, ns.Core.Scheduler.New(self.schedulerEnv), function(itemID)
    self.bus:Publish("items.resolved", itemID)
  end)
  self.professions = ns.Compat.Professions.New(self.client)
  self.merchant = ns.Compat.Merchant.New(self.client)
  self.trainer = ns.Compat.Trainer.New(self.client)
  -- The first probe (32108fc) saved a report named "unknown" when called
  -- with no window open; it held the previous window's recipes.
  local professions = self.store.db.diagnostics and self.store.db.diagnostics.professions
  if professions then professions.unknown = nil end
  self.history = ns.Data.History.New(self.store, clock)
  self.store.db.sellThrough = self.store.db.sellThrough or {}
  self.sellThrough = ns.Services.SellThrough.New(self.store.db.sellThrough, clock)
  self.salesWork = ns.Core.Scheduler.New(self.schedulerEnv) -- sell-through steps
  self.events = { registered = {}, rejected = {} }
  self.diagnostics = ns.Services.Diagnostics.New({
    client = self.client, capabilities = self.capabilities, store = self.store, clock = clock, events = self.events,
  })
  self:LoadRecipes() -- after diagnostics: a migration is traced
  local settings = self.store:Settings()
  self.scanner = ns.Services.Scanner.New({
    adapter = self.ah, scheduler = self.scheduler, clock = clock, bus = self.bus,
    marketKey = function() return self:MarketKey() end,
    build = function() return self.client:BuildInfo().version end,
    trace = function(kind, data) self.diagnostics:Trace(kind, data) end,
    timing = function(phase, fields) self.diagnostics:Timing(phase, fields) end,
    memory = self:ScannerMemory(),
  }, { budgetMs = settings.frameBudgetMs })
  self.opportunities = ns.Services.Opportunities.New({
    store = self.store, history = self.history, items = self.items, clock = clock, bus = self.bus,
    commodity = function(itemID) return self.ah:IsCommodity(itemID) end,
    merchantPrice = function(itemID) return self:MerchantPrice(itemID) end,
    depositVerified = function() return self.depositCheck ~= nil and self.depositCheck:Status().verified end,
    ownedCount = function(itemID) return self.client:ItemCount(itemID) end,
    sales = self.sellThrough,
  })
  self.transactions = ns.Services.Transactions.New(clock)
  self.purchases = ns.Services.Purchases.New({
    purchase = ns.Compat.Purchase.New(self.client), client = self.client, scanner = self.scanner,
    scheduler = ns.Core.Scheduler.New(self.schedulerEnv), clock = clock, bus = self.bus, store = self.store,
    trace = function(kind, data) self.diagnostics:Trace(kind, data) end,
    isReady = function() return self.ah:IsReady() end,
    stale = function() return self.opportunities and self.opportunities.stale end,
    isCommodity = function(itemID) return self.ah:IsCommodity(itemID) end,
    priceFloor = function(itemID, unit) return self.opportunities:DropBelow(itemID, unit) end,
  })
  self.batch = ns.Services.Batch.New({ purchases = self.purchases, client = self.client, bus = self.bus, clock = clock,
    stale = function() return self.opportunities.stale end })
  self.bus:Subscribe("purchase.state", function(current) self.batch:OnPurchase(current) end)
  -- A price request refused by the game: remembered for this client build,
-- the recipe page then sends the player to the game's own buy button.
  self.bus:Subscribe("purchase.state", function(current)
    if current and current.state == "rejected" and current.reason == "blocked" then
      self.store.db.diagnostics.quoteBlocked = { at = self.clock(), build = self.client:BuildInfo().build,
        itemID = current.plan.itemID }
    end
  end)
  -- An equipment upgrade bought, or found gone or dearer: off its list.
  self.bus:Subscribe("purchase.state", function(current)
    local plan = current and current.plan
    local gone = current and current.state == "rejected" and App.GEAR_GONE[current.reason]
    if plan and plan.strategy == "gear" and (current.state == "done" or gone) then
      self.gearFinder:Drop(plan.itemKey)
    end
  end)
  self.store.db.autoScan = self.store.db.autoScan or {}
  self.autoScan = ns.Services.AutoScan.New({
    scanner = self.scanner, ah = self.ah, scheduler = ns.Core.Scheduler.New(self.schedulerEnv), clock = clock,
    settings = function() return self.store:Settings() end, memory = self.store.db.autoScan, bus = self.bus,
    trace = function(kind, data) self.diagnostics:Trace(kind, data) end,
    -- Never while a scan is processed or a purchase uses the AH.
    busy = function()
      local current = self.purchases.current
      local using = current and (current.state == "waiting" or current.state == "quoting"
        or current.state == "locating" or current.state == "confirming")
      return self.processing == true or self.batch.active == true or using == true
    end,
  })
  self.bus:Subscribe("scanner.state", function(state, reason) self.autoScan:OnScannerState(state, reason) end)
  self.store.db.depositChecks = self.store.db.depositChecks or {}
  self.depositCheck = ns.Services.DepositCheck.New({
    client = self.client, ah = self.ah, items = self.items, scheduler = ns.Core.Scheduler.New(self.schedulerEnv),
    clock = clock, memory = self.store.db.depositChecks, bus = self.bus,
    trace = function(kind, data) self.diagnostics:Trace(kind, data) end,
  })
  self.bus:Subscribe("deposit.checked", function(status)
    -- The formula just became verified: re-rank with deposits now "known".
    if status.verified and not self.depositWasVerified then
      self.depositWasVerified = true
      if self.opportunities.results and not self.processing then self:EvaluateChunked() end
    end
  end)
  self.depositWasVerified = self.depositCheck:Status().verified
  self.probe = ns.Services.Probe.New({
    scanner = self.scanner, ah = self.ah, client = self.client, items = self.items, opportunities = self.opportunities,
    scheduler = ns.Core.Scheduler.New(self.schedulerEnv), clock = clock, store = self.store,
    printer = function(kind, data) self.bus:Publish("probe.progress", kind, data) end,
  })
  self.gearProbe = ns.Services.GearProbe.New({
    client = self.client, opportunities = self.opportunities, store = self.store, preciseMs = self.schedulerEnv.preciseMs,
    after = self.schedulerEnv.after,
  })
  self.gearFinder = ns.Services.GearFinder.New({
    client = self.client, opportunities = self.opportunities, store = self.store, bus = self.bus, clock = clock,
    scheduler = ns.Core.Scheduler.New(self.schedulerEnv),
    budgetMs = function() return self.store:Settings().frameBudgetMs end,
  })
  self.feeTest = ns.Services.FeeTest.New({
    client = self.client, ah = self.ah, items = self.items, opportunities = self.opportunities, store = self.store,
    clock = clock, printer = function(kind, data) self.bus:Publish("feetest", kind, data) end,
  })
  self.ah.callbacks.onOwned = function() self.feeTest:OnOwnedAuctions() end
  self.ah.callbacks.onAuctionCreated = function()
    self.feeTest:OnBagsOrMoney()
    self.selling:OnEvent("AUCTION_HOUSE_AUCTION_CREATED")
  end
  -- Selling from the bags: one auction per click on the Sell tab.
  self.post = ns.Compat.Post.New(self.client)
  self.selling = ns.Services.Selling.New({
    client = self.client, ah = self.ah, items = self.items, post = self.post, store = self.store, clock = clock,
    scheduler = ns.Core.Scheduler.New(self.schedulerEnv), bus = self.bus,
    trace = function(kind, data) self.diagnostics:Trace(kind, data) end,
    slots = function() return self.depositCheck:Slots() end,
    market = function(itemID) return self.craftMarket and self.craftMarket(itemID) or nil end,
    outputs = function() return App.CraftedOutputs() end,
    scanning = function() return self.scanner:IsActive() end,
    scanAge = function()
      local results = self.opportunities.results
      if not results or results.demo or not results.at then return nil end
      return self.clock() - results.at
    end,
  })
  self.vendorCheck = ns.Services.VendorCheck.New({
    client = self.client, store = self.store, clock = clock,
    printer = function(report) self.bus:Publish("vendor.check", report) end,
    trace = function(kind, data) self.diagnostics:Trace(kind, data) end,
    -- An item leaves or joins the vendor exit: the offers change.
    changed = function()
      self.craftMarket = nil
      if self.opportunities.results and not self.processing then self:EvaluateChunked() end
    end,
  })
  self.opportunities.noVendor = function(itemID) return self.vendorCheck:Blocks(itemID) end
  -- Callbacks beyond the scanner's own: commodity info and purchase events.
  self.ah.callbacks.onItemKeyInfo = function(itemID) self.bus:Publish("items.resolved", itemID) end
  self.ah.callbacks.onPurchase = function(event, ...) self.purchases:OnEvent(event, ...) end
  local scannerReady = self.ah.callbacks.onThrottleReady
  self.ah.callbacks.onThrottleReady = function()
    scannerReady()
    self.purchases:OnReady()
  end
  self:Subscribe()
  self.loaded = true
  -- Trim saved data written by older versions (smaller file, less memory).
  self.history:Prune(clock(), ns.Strategies.Gathering.WatchedKeys())
  self:RestoreView()
  -- Price requests already refused before the add-on remembered it (the
  -- trace of 2026-12-10 10:27): the same client build is assumed.
  local diagnostics = self.store.db.diagnostics
  if diagnostics and not diagnostics.quoteBlocked then
    for _, entry in ipairs(diagnostics.trace or {}) do
      if entry.k == "purchase" and entry.reason == "blocked" then
        diagnostics.quoteBlocked = { at = entry.t, build = self.client:BuildInfo().build, itemID = entry.itemID,
          fromTrace = true }
      end
    end
  end
  return self.store:Persisted(saved)
end

-- Listing fields kept across /reload (plain data only).
local VIEW_FIELDS = { "marketKey", "itemKey", "quantity", "buyoutTotal", "unitPrice", "divisible", "auctionID", "source",
  "scanId", "complete", "buyable", "own", "seen", "id", "link" }

-- Saves the opportunities and the auctions behind them, so the list
-- survives /reload and relog while the replicate is cooling down.
-- Per item only the auctions in an opportunity's lots and the cheapest
-- VIEW_CHEAPEST buyable ones are kept: on the live server one item had 3,285
-- auctions and the saved view grew to about 95,000 lines.
App.VIEW_CHEAPEST = 50
-- Besides the opportunities, the materials and products of the recipes and
-- the gathering materials keep their VIEW_WATCHED cheapest auctions, so the
-- Crafting tab, the main page and the sales plan work right after /reload
-- (owner 2026-12-10: "a seguito di un reload perdo sempre tutti i dati").
App.VIEW_WATCHED = 10
-- Fields kept for those auctions (no item link: it tripled the file, 6 -> 9.4
-- MB on the Mac 2026-12-10; materials and gathering items have no variants).
local WATCHED_FIELDS = { "itemKey", "quantity", "buyoutTotal", "unitPrice", "divisible", "source", "buyable", "id" }
-- A view older than this is not restored: the auctions have changed too much.
App.VIEW_MAX_AGE = 2 * 3600

-- Item IDs whose cheapest auctions are saved with the view.
function App.ViewWatched()
  local watched = {}
  for _, recipe in ipairs(ns.Data.Recipes.List()) do
    for _, reagent in ipairs(recipe.reagents or {}) do watched[reagent.itemID] = true end
    for _, output in ipairs(recipe.outputs or {}) do watched[output.itemID] = true end
  end
  for _, item in ipairs(ns.Strategies.Gathering.ITEMS) do watched[item.itemID] = true end
  return watched
end

local function unitCost(listing)
  if not listing.buyable or not listing.buyoutTotal or (listing.quantity or 0) <= 0 then return math.huge end
  return listing.buyoutTotal / listing.quantity
end

function App:SaveView()
  local results = self.opportunities.results
  if not results or results.demo or not results.snapshot then return end
  local keys, used = {}, {}
  for _, o in ipairs(results.list) do
    keys[o.itemKey] = true
    for _, lot in ipairs(o.lots or {}) do
      local listing = lot.listing
      if listing and listing.itemKey then keys[listing.itemKey] = true end
      if listing and listing.id then used[listing.id] = true end
    end
  end
  local watched = App.ViewWatched()
  local limits = {}
  for itemKey in pairs(keys) do limits[itemKey] = App.VIEW_CHEAPEST end
  for itemKey in pairs(self.opportunities.latest) do
    local itemID = ns.Data.Schema.ItemIDOf(itemKey)
    if not limits[itemKey] and itemID and watched[itemID] then limits[itemKey] = App.VIEW_WATCHED end
  end
  local listings, savedKeys = {}, 0
  for itemKey, limit in pairs(limits) do
    local view = self.opportunities.latest[itemKey]
    local order = {}
    for _, listing in ipairs(view and view.listings or {}) do order[#order + 1] = listing end
    table.sort(order, function(a, b) return unitCost(a) < unitCost(b) end)
    if #order > 0 then savedKeys = savedKeys + 1 end
    local fields = keys[itemKey] and VIEW_FIELDS or WATCHED_FIELDS
    for rank, listing in ipairs(order) do
      if rank <= limit or (listing.id and used[listing.id]) then
        local copy = {}
        for _, field in ipairs(fields) do copy[field] = listing[field] end
        listings[#listings + 1] = copy
      end
    end
  end
  local s = results.snapshot
  self.store.db.lastView = {
    snapshot = { id = s.id, marketKey = s.marketKey, mode = s.mode, scope = s.scope, coverage = s.coverage,
      started = s.started, finished = s.finished, counts = s.counts },
    listings = listings, saved = { keys = savedKeys, listings = #listings },
  }
end

function App:RestoreView()
  local saved = self.store.db.lastView
  if type(saved) ~= "table" or type(saved.snapshot) ~= "table" or type(saved.listings) ~= "table" then return false end
  local finished = saved.snapshot.finished
  if type(finished) == "number" and self.clock() - finished > App.VIEW_MAX_AGE then
    self.diagnostics:Trace("view_expired", { age = self.clock() - finished })
    return false
  end
  local snapshot = ns.CopyTable(saved.snapshot)
  snapshot.restored = true
  self.opportunities:Ingest(snapshot, ns.CopyTable(saved.listings))
  self:EvaluateChunked(nil, "restored")
  return true
end

-- Persisted scanner measurements (replicate cooldown bounds), seeded with
-- the bounds measured in game when nothing has been measured yet.
function App:ScannerMemory()
  local db = self.store.db
  db.scanner = db.scanner or {}
  local memory, measured = db.scanner, ns.Services.Scanner.MEASURED
  if memory.lowerBound == nil and memory.upperBound == nil then
    memory.lowerBound, memory.upperBound, memory.seed = measured.lowerBound, measured.upperBound, measured.source
  end
  return memory
end

-- Market fields with a fixed realm (D61). The client's realm names are not
-- dependable on Forever: on 2026-11-20 none for a whole evening (scans went
-- to a market "?" and the character got a record "Name-?"), on 2026-11-21
-- "Cacao", the suffix of the character's WTF folder (another character's is
-- "Lafava"), while all of them share one AH. So the realm is chosen once
-- (db.realm): the realm of the saved history, else the first name read on a
-- new install. What the client answers is traced once per session.
-- Markets and character records saved under any other realm are merged into
-- it (the account plays one realm; Forever Gold is not published).
function App:MarketFields()
  local fields = self.client:MarketFields()
  local db = self.store.db
  local answered = fields.realm
  if not db.realm then db.realm = App.HistoryRealm(db) or answered end
  db.lastRealm = nil -- replaced by db.realm
  fields.realm = db.realm
  if self.diagnostics and not self.realmTraced then
    self.realmTraced = true
    local answers = fields.realmAnswers or {}
    self.diagnostics:Trace("realm_read", { realm = fields.realm or "none", realmID = fields.realmID,
      normalized = answers.normalized, name = answers.name, full = answers.full })
  end
  if fields.realm then self:MergeOtherRealms(fields) end
  return fields
end

-- The realm of the saved markets with the most snapshots ("?" left out).
function App.HistoryRealm(db)
  local best, most = nil, -1
  for key, market in pairs(db.markets or {}) do
    local realm = key:match("^m%d+|[^|]*|[^|]*|([^|]*)|")
    local count = market.snapshots and #market.snapshots or 0
    if realm and realm ~= ns.Data.Schema.UNKNOWN and count > most then best, most = realm, count end
  end
  return best
end

-- Markets (same product, region and faction) and character records saved
-- under another realm go into db.realm; per profession the latest wins.
function App:MergeOtherRealms(fields)
  if self.otherRealmsMerged then return end
  self.otherRealmsMerged = true
  local Schema, db = ns.Data.Schema, self.store.db
  local known = Schema.MarketKey(fields)
  local markets, characters = 0, 0
  for key, market in pairs(db.markets or {}) do
    local probe = { product = fields.product, region = fields.region, faction = fields.faction,
      realm = key:match("^m%d+|[^|]*|[^|]*|([^|]*)|") }
    if key ~= known and probe.realm and Schema.MarketKey(probe) == key then
      ns.Data.History.MergeMarket(market, self.store:Market(known, true))
      db.markets[key] = nil
      markets = markets + 1
    end
  end
  local suffix = "-" .. fields.realm
  for key, data in pairs(db.characters or {}) do
    local name = key:match("^([^%-]+)%-")
    if name and key ~= name .. suffix then
      local target = name .. suffix
      db.characters[target] = db.characters[target] or { migrated = data.migrated, professions = {} }
      local record = db.characters[target]
      record.professions = record.professions or {}
      for profession, observed in pairs(data.professions or {}) do
        local mine = record.professions[profession]
        if not mine or (observed.at or 0) > (mine.at or 0) then record.professions[profession] = observed end
      end
      db.characters[key] = nil
      characters = characters + 1
    end
  end
  if (markets > 0 or characters > 0) and self.diagnostics then
    self.diagnostics:Trace("realm_merged", { markets = markets, characters = characters, realm = fields.realm })
  end
end

-- Cached only with a realm: a "?" key is read again at the next call.
function App:MarketKey()
  if not self.marketKeyCache then
    local fields = self:MarketFields()
    local key = ns.Data.Schema.MarketKey(fields)
    if not fields.realm then return key end
    self.marketKeyCache = key
  end
  return self.marketKeyCache
end

function App:Subscribe()
  local bus = self.bus
  bus:Subscribe("scanner.snapshot", function(snapshot, listings) self:Process(snapshot, listings) end)
  -- Item data arrives in bursts after a scan: re-evaluate once it has been
  -- quiet for RESOLVE_QUIET seconds, and later if a pipeline is running (in
  -- game every burst started a full pass: three per scan, ~1.4 s CPU each).
  bus:Subscribe("items.resolved", function(itemID)
    self.resolvedAt = self.clock()
    self.resolvedIDs = self.resolvedIDs or {}
    if type(itemID) == "number" then self.resolvedIDs[itemID] = true end
    if self.reevaluatePending then return end
    self.reevaluatePending = true
    local function check()
      if self.processing or self.clock() - self.resolvedAt < App.RESOLVE_QUIET then
        self.scheduler:After(App.RESOLVE_QUIET, check)
        return
      end
      self.reevaluatePending = false
      -- Only the items whose data arrived (in game 2026-11-21 each burst
      -- re-ran all 22,354 item keys).
      local ids = self.resolvedIDs
      self.resolvedIDs = nil
      self:EvaluateChunked(nil, nil, next(ids or {}) and ids or nil)
    end
    self.scheduler:After(App.RESOLVE_QUIET, check)
  end)
  bus:Subscribe("quotes.invalidate", function(reason)
    self.transactions:Invalidate(reason)
    self.purchases:Cancel(reason)
  end)
end

-- Snapshot pipeline: history, then evaluation, both spread over frames
-- within the configured budget. A newer snapshot restarts the pipeline.
-- Bus: "pipeline.progress"(phase, done, total, mode), phase history | evaluate | done.
local PROGRESS_EVERY = 100

function App:Progress(phase, done, total, mode)
  self.bus:Publish("pipeline.progress", phase, done, total, mode)
end

-- Runs fn in one go and records how long it blocked the frame.
function App:Timed(phase, rows, fn)
  local preciseMs = self.schedulerEnv.preciseMs
  local started = preciseMs()
  local a, b, c = fn()
  local spent = preciseMs() - started
  self.diagnostics:Timing(phase, { rows = rows, frames = 1, worstMs = spent, busyMs = spent })
  return a, b, c
end

-- Records a chunked phase from its scheduler handle; describe(index)
-- returns the key and row count of the slowest step.
function App:ChunkTiming(phase, handle, startedAt, describe)
  local slowestKey, slowestRows
  if describe and handle.slowestIndex then slowestKey, slowestRows = describe(handle.slowestIndex) end
  self.diagnostics:Timing(phase, { rows = handle.steps, frames = handle.frames, worstMs = handle.worstMs,
    busyMs = handle.busyMs, wall = self.clock() - startedAt, slowestMs = handle.slowestMs,
    slowestKey = slowestKey, slowestRows = slowestRows })
end

-- Every pass over the raw listings (about 160,000 on the live server) is
-- chunked: grouping for history, for the market view and for the buyout
-- evidence happens in one "group" phase; history then runs per item key.
function App:Process(snapshot, listings)
  local work, budget = self.work, self.store:Settings().frameBudgetMs
  local History, Diagnostics = ns.Data.History, ns.Services.Diagnostics
  work:Invalidate()
  self.processing = true
  local job, ingest, votes = self:Timed("history_begin", #listings, function()
    return self.history:BeginRecord(snapshot), ns.Services.Opportunities.BeginIngest(snapshot),
      snapshot.mode == "replicate" and Diagnostics.BuyoutVotesBegin() or nil
  end)
  local groupStarted = self.clock()
  self:Progress("history", 0, #listings, snapshot.mode)
  work:Chunk(1, #listings, budget, function(index)
    local listing = listings[index]
    History.AddListing(job, listing)
    ns.Services.Opportunities.IngestListing(ingest, listing)
    if votes then Diagnostics.BuyoutVotesAdd(votes, listing) end
  end, function(grouped, groupHandle)
    if not grouped then
      if groupHandle and groupHandle.failed then self.processing = false end
      return
    end
    self:ChunkTiming("group", groupHandle, groupStarted)
    self:RecordHistory(snapshot, job, ingest, votes)
  end)
end

-- Sell-through (Services/SellThrough): this full scan against the previous
-- one, spread over frames like the history (about 3,000 item keys).
function App:ObserveSales(snapshot, grouped)
  local sales = self.sellThrough
  local counts = snapshot.counts or {}
  -- Only a scan read to the end: on 2026-11-19 the AH was closed after
  -- 218,511 of 340,437 rows and every lot not read yet counted as sold
  -- (813,456 units in 16 minutes). Such a scan is not kept as the base of
  -- the next comparison either. `valid` is what was read, `rows` what the
  -- server announced.
  local read, announced = counts.valid, counts.rows
  if snapshot.reason == "ah_closed" or (type(read) == "number" and type(announced) == "number"
      and read < announced * ns.Services.SellThrough.MIN_READ_RATIO) then
    self.diagnostics:Trace("sell_through", { reason = "cut_short", read = read, rows = announced })
    return
  end
  local job = sales:Begin(grouped or {}, snapshot.finished or self.clock(), read or announced)
  local work = self.salesWork
  work:Invalidate()
  work:Chunk(1, #job.keys, self.store:Settings().frameBudgetMs, function(index)
    sales:Step(job, index)
  end, function(done)
    if not done then return end
    local run = sales:Finish(job)
    self.diagnostics:Trace("sell_through", { items = run.items, compared = run.compared, units = run.units,
      reason = run.reason })
  end)
end

function App:RecordHistory(snapshot, job, ingest, votes)
  local History = ns.Data.History
  local total = #job.order
  local startedAt = self.clock()
  self:Progress("history", 0, total, snapshot.mode)
  self.work:Chunk(1, total, self.store:Settings().frameBudgetMs, function(index)
    History.RecordStep(job, index)
    if index % PROGRESS_EVERY == 0 then self:Progress("history", index, total, snapshot.mode) end
  end, function(done, handle)
    if not done then
      if handle and handle.failed then self.processing = false end
      return
    end
    self:ChunkTiming("history", handle, startedAt, function(index)
      local key = job.order[index]
      return key, key and #job.byItem[key] or nil
    end)
    self:Timed("history_finish", total, function()
      if votes then snapshot.buyoutVotes = ns.Services.Diagnostics.BuyoutVotesFinish(votes) end
      History.FinishRecord(job)
      self.opportunities:FinishIngest(ingest)
    end)
    if snapshot.mode == "replicate" then self:ObserveSales(snapshot, ingest.grouped) end
    -- A search observes one item: only its keys are evaluated again.
    local itemIDs
    if snapshot.mode ~= "replicate" then
      itemIDs = {}
      for itemKey in pairs(ingest.grouped) do
        local itemID = ns.Data.Schema.ItemIDOf(itemKey)
        if itemID then itemIDs[itemID] = true end
      end
      local scoped = ns.Data.Schema.ItemIDOf(snapshot.scope)
      if scoped then itemIDs[scoped] = true end
    end
    self:EvaluateChunked(function(results)
      -- A user scan is summarised by UI/Feedback; notices are for the rest.
      if snapshot.mode == "replicate" then
        self:AlertAutoScan(results)
        return
      end
      self.opportunities:NotifyIfDue(function(good, counts)
        ns.Print(string.format(ns.L["NOTIFY_FOUND"], good, counts.itemKeys))
      end)
    end, snapshot.mode, itemIDs)
  end)
end

App.RESOLVE_QUIET = 3

-- After an automatic scan: one chat line and a sound when it found offers
-- that are not speculative (the player may be away from the screen).
App.ALERT_SOUND = 8959 -- SOUNDKIT.RAID_WARNING

function App:AlertAutoScan(results)
  if not self.autoScan or not self.autoScan.justAnswered then return false end
  self.autoScan.justAnswered = false
  if not self.store:Settings().notify or not results then return false end
  local good, profit = 0, 0
  for _, opportunity in ipairs(results.list or {}) do
    if opportunity.class ~= "speculative" then
      good, profit = good + 1, profit + (opportunity.profit or 0)
    end
  end
  if good == 0 then return false end
  ns.Print(string.format(ns.L["AUTO_FOUND"], good, ns.Economy.Money.Format(profit)))
  local kit = type(self.client.env.SOUNDKIT) == "table" and self.client.env.SOUNDKIT.RAID_WARNING or App.ALERT_SOUND
  self.client:Call(nil, "PlaySound", kit)
  return true
end

-- itemIDs: set of item IDs to evaluate again (after a purchase, a search,
-- item data arriving); nil evaluates every item key. A partial run asked
-- while a full one is going waits for it (the full run may still have read
-- those keys before the change).
-- Equipment or level changed: search the upgrades again once it settles
-- (changing a set fires one event per slot).
App.GEAR_QUIET = 2
-- Rejections after which an upgrade row is not offered again (an
-- unanswered request is not one: the auction may still be there).
App.GEAR_GONE = { lot_gone = true, price_up = true, unavailable = true, has_bid = true, price_moved = true,
  grouped = true, is_commodity = true }
-- Materials of a crafting row (Strategies/Crafting.Materials) ------------

-- Whether the character can gather an item itself (Gathering.Source).
function App:CanGather(itemID)
  local okLevel, level = self.client:Call(nil, "UnitLevel", "player")
  local source = ns.Strategies.Gathering.Source(itemID, self:GatheringSkills(),
    okLevel and type(level) == "number" and level or nil)
  return source ~= nil and source.can == true, source
end

-- Purchases that buy the missing materials of a crafting row, in recipe
-- order: one per commodity, one per auction otherwise. opts.skipGatherable
-- leaves out what the character can gather. Returns queue, expected total.
App.MATERIALS_MARGIN_BP = 500 -- the spending cap allows 5 % over the planned total

function App:MaterialsQueue(row, opts)
  local queue, total = {}, 0
  local run = row and row.run
  for _, material in ipairs(run and run.materials or {}) do
    local skip = opts and opts.skipGatherable and self:CanGather(material.itemID)
    if material.source == "ah" and material.missing > 0 and not skip then
      local lots = material.lots or {}
      local first = lots[1] and lots[1].listing
      local commodity = first and first.divisible == true or nil
      if commodity == nil then commodity = self.ah:IsCommodity(material.itemID) end
      local info = self.items and self.items:Read(material.itemID)
      local base = { itemID = material.itemID, itemKey = (first and first.itemKey) or ("i:" .. material.itemID .. ":0"),
        name = info and info.name, strategy = "material", commodity = commodity == true }
      if commodity == true then
        local entry = ns.CopyTable(base)
        entry.lots, entry.quantity, entry.cost = lots, material.missing, material.cost
        queue[#queue + 1] = entry
      else
        for _, lot in ipairs(lots) do
          local entry = ns.CopyTable(base)
          entry.lots, entry.quantity, entry.cost = { lot }, lot.quantity, lot.cost
          if lot.listing and lot.listing.itemKey then entry.itemKey = lot.listing.itemKey end
          queue[#queue + 1] = entry
        end
      end
      total = total + material.cost
    end
  end
  return queue, total
end

-- True when the game refused a price request on this client build: the
-- add-on cannot buy commodities itself (Mac 2026-12-10, build 71346).
function App:QuoteBlocked()
  local blocked = self.store.db.diagnostics and self.store.db.diagnostics.quoteBlocked
  return type(blocked) == "table" and blocked.build ~= nil and blocked.build == self.client:BuildInfo().build
end

-- Units of an item in the bags now.
function App:BagCount(itemID)
  local ok, count = pcall(self.client.ItemCount, self.client, itemID)
  return ok and type(count) == "number" and count or 0
end

-- Writes the material's name into the AH search box (UI/Recipe.lua).
function App:SearchMaterial(itemID)
  local info = self.items and self.items:Read(itemID)
  if not (info and info.name) then return false, "no_name" end
  if not self.ah:IsOpen() then return false, "closed" end
  local found, searched = self.ah:FillSearch(info.name)
  if not found then return false, "no_box" end
  self.diagnostics:Trace("material_search", { itemID = itemID, searched = searched })
  return true
end

-- Starts buying the missing materials (spends nothing until each click).
-- Returns ok, reason.
function App:BuyMaterials(row, opts)
  if not self.ah:IsOpen() then return false, "closed" end
  local queue, total = self:MaterialsQueue(row, opts)
  if #queue == 0 then return false, "nothing" end
  local cap = total + ns.Economy.Money.ShareUp(total, App.MATERIALS_MARGIN_BP)
  self.diagnostics:Trace("materials_start", { recipeID = row.recipeID, purchases = #queue, total = total, cap = cap })
  return self.batch:StartQueue(queue, cap, { kind = "materials", recipeID = row.recipeID, name = row.name })
end

-- An AH view the equipment search can use: auctions from a scan of this
-- session. After /reload only the few auctions behind the opportunities
-- are restored, and a search on them would replace the real one with
-- nothing (Mac SavedVariables 2026-12-10: 0 candidates after /reload).
function App:GearView()
  local snapshot = self.opportunities.lastSnapshot
  return next(self.opportunities.latest) ~= nil and type(snapshot) == "table" and not snapshot.restored
end

function App:GearSoon()
  if self.gearPending or not self:GearView() then return end
  self.gearPending = true
  self.scheduler:After(App.GEAR_QUIET, function()
    self.gearPending = false
    self.gearFinder:Start("equipment")
  end)
end

function App:EvaluateChunked(after, mode, itemIDs)
  local work, opportunities = self.work, self.opportunities
  if itemIDs and self.fullRunning then
    self.queuedIDs = self.queuedIDs or {}
    for itemID in pairs(itemIDs) do self.queuedIDs[itemID] = true end
    return
  end
  if self.queuedIDs then
    -- Left by a full run that was cancelled: a partial run takes them, a
    -- full one covers them.
    if itemIDs then
      for itemID in pairs(self.queuedIDs) do itemIDs[itemID] = true end
    end
    self.queuedIDs = nil
  end
  self.processing = true
  local job = self:Timed("evaluate_begin", nil, function() return opportunities:BeginEvaluate(itemIDs) end)
  local full = not job.partial
  if full then self.fullRunning = true end
  local total = #job.keys
  local startedAt = self.clock()
  self:Progress("evaluate", 0, total, mode)
  work:Chunk(1, total, self.store:Settings().frameBudgetMs, function(index)
    opportunities:EvaluateStep(job, index)
    if index % PROGRESS_EVERY == 0 then self:Progress("evaluate", index, total, mode) end
  end, function(done, handle)
    if full then self.fullRunning = false end
    if not done then
      -- A failed step (reported by the scheduler) leaves no newer run behind.
      if handle and handle.failed then self.processing = false end
      return
    end
    self.processing = false
    self:ChunkTiming(full and "evaluate" or "evaluate_items", handle, startedAt, function(index)
      local key = job.keys[index]
      local view = key and opportunities.latest[key]
      return key, view and #view.listings or nil
    end)
    local results = self:Timed("evaluate_finish", total, function()
      local finished = opportunities:FinishEvaluate(job)
      self:SaveView()
      return finished
    end)
    self:EvaluateCrafting()
    -- Equipment upgrades from the same AH view, after every full pass.
    if full and not (results and results.demo) and self:GearView() then self.gearFinder:Start("scan") end
    self:Progress("done", total, total, mode)
    if after then after(results) end
    if full and self.queuedIDs then
      local queued = self.queuedIDs
      self.queuedIDs = nil
      self:EvaluateChunked(nil, nil, queued)
    end
  end)
end

-- Observes the open profession window (read-only) once its list settles:
-- the list events come in bursts while the window fills.
-- While a profession window stays open the client fires
-- TRADE_SKILL_LIST_UPDATE every 1-2 s (seen in game, build 70862): opening
-- a window always observes it, list updates at most every
-- PROFESSION_REFRESH seconds.
App.PROFESSION_REFRESH = 60

function App:ObserveProfessionSoon(opened)
  if self.professionPending then return end
  if not opened and self.professionObservedAt and self.clock() - self.professionObservedAt < App.PROFESSION_REFRESH then
    return
  end
  self.professionPending = true
  self.scheduler:After(1, function()
    self.professionPending = false
    self:ObserveProfession()
  end)
end

-- Returns the report, or nil, "no_window" when no profession window is open.
function App:ObserveProfession()
  -- One frame: about 500 recipes for Blacksmithing; timed to check in game.
  local report, catalogue = self:Timed("profession_observe", nil, function() return self.professions:Observe() end)
  if not report then return nil, catalogue end
  self.professionObservedAt = self.clock()
  self.diagnostics:RecordProfessions(report)
  local db = self.store.db
  db.recipes = db.recipes or {}
  local previous = db.recipes[report.name]
  local owned = self:CharacterProfessions()
  local mine = owned and owned[report.name]
  local changed
  if owned then
    changed = not previous or not mine
      or App.CatalogueSignature(previous.list, mine.learned) ~= App.CatalogueSignature(catalogue)
  else
    changed = not previous or App.CatalogueSignature(previous.list) ~= App.CatalogueSignature(catalogue)
  end
  local now = self.clock()
  db.recipes[report.name] = {
    at = now, build = self.client:BuildInfo().build, skill = report.skill, maxSkill = report.maxSkill,
    list = catalogue,
  }
  if owned then
    owned[report.name] = { at = now, skill = report.skill, maxSkill = report.maxSkill,
      learned = App.LearnedSet(catalogue) }
  end
  -- Prices only change with a scan: re-price only when the recipes did.
  if changed then
    self:LoadRecipes()
    self:EvaluateCrafting()
  end
  return report, changed
end

-- Professions are per character, the account's SavedVariables are shared:
-- in game a Rogue saw the Warrior's Blacksmithing recipes as known, and its
-- own Cooking and First Aid replaced the Warrior's. The recipe lists stay
-- shared (reagents and products do not depend on who crafts); skill and
-- learned recipes live in ForeverGoldDB.characters["Name-Realm"].professions.
function App:CharacterKey()
  local ok, name = self.client:Call(nil, "UnitName", "player")
  if not ok or self.client:IsSecret(name) or type(name) ~= "string" or name == "" then return nil end
  -- Without a realm there is no record ("Name-?" on 2026-11-20 split the
  -- Warrior's professions in two): the saved lists load as they are.
  local realm = self:MarketFields().realm
  if not realm then return nil end
  return name .. "-" .. realm
end

-- Records saved under the same name and realm written differently are
-- merged into `key`: per profession the latest observation wins.
function App:MergeCharacterRecords(key)
  local characters = self.store.db.characters or {}
  local record = characters[key]
  for other, data in pairs(characters) do
    if other ~= key and other:gsub("[%s%-]", "") == key:gsub("[%s%-]", "") then
      for name, profession in pairs(data.professions or {}) do
        local mine = record.professions[name]
        if not mine or (profession.at or 0) > (mine.at or 0) then record.professions[name] = profession end
      end
      characters[other] = nil
    end
  end
end

-- The current character's professions record, or nil when the character is
-- not known yet (then the saved lists load as they are).
function App:CharacterProfessions()
  if self.character then return self.character.professions end
  local key = self:CharacterKey()
  if not key then return nil end
  local db = self.store.db
  db.characters = db.characters or {}
  local record = db.characters[key] or {}
  db.characters[key] = record
  record.professions = record.professions or {}
  self:MergeCharacterRecords(key)
  -- Version 2: in game the first pass (same skill only) gave the Rogue
  -- Skinning and Cooking but not Leatherworking and First Aid.
  if record.migrated ~= 2 then
    self:MigrateRecipes(record)
    record.migrated = 2
  end
  self.characterKey, self.character = key, record
  return record.professions
end

-- Lists saved before the per-character record had no owner. A list is given
-- to this character when it has that profession (GetProfessions, any skill:
-- the skill moves on between observations) and no other character claimed
-- the same observation; the others wait for the profession window.
-- Gathering screen (Strategies/Gathering): the character's gathering
-- skills read now (GetProfessions), prices of the latest scan, sales
-- measured between scans, the Mining recipes for smelting.
function App:GatheringSkills()
  local c = self.client
  local result = { c:Call(nil, "GetProfessions") }
  if result[1] ~= true then return {} end
  local list = {}
  for position = 2, table.maxn(result) do
    local index = result[position]
    if type(index) == "number" then
      local ok, name, _, skill, _, _, _, skillLine = c:Call(nil, "GetProfessionInfo", index)
      if ok and not c:IsSecret(skill) then list[#list + 1] = { name = name, skill = skill, skillLine = skillLine } end
    end
  end
  return ns.Strategies.Gathering.Skills(list)
end

function App:GatheringRows()
  local marketKey = self:MarketKey()
  local history, sales = self.history, self.sellThrough
  local function price(itemID)
    local item = marketKey and history:Item(marketKey, "i:" .. itemID .. ":0")
    local last = item and item.recent and item.recent[#item.recent]
    if last and last.price then return { price = last.price, min = last.min, depth = last.depth, t = last.t } end
    local days = item and item.days
    local best
    for day, bucket in pairs(days or {}) do
      if bucket.price and (not best or day > best.day) then best = { day = day, price = bucket.price, min = bucket.min } end
    end
    if best then return { price = best.price, min = best.min } end
    return nil
  end
  local recipes = {}
  for _, recipe in ipairs(ns.Data.Recipes.List()) do
    if recipe.profession == "Mining" then recipes[#recipes + 1] = recipe end
  end
  local okLevel, level = self.client:Call(nil, "UnitLevel", "player")
  return ns.Strategies.Gathering.Rows({
    skills = self:GatheringSkills(), level = okLevel and type(level) == "number" and level or nil,
    feeBp = self.store:Settings().feeBp, price = price, recipes = recipes,
    sales = function(itemID) return sales and sales:Stats("i:" .. itemID .. ":0") or nil end,
  })
end

function App:MigrateRecipes(record)
  local c, db = self.client, self.store.db
  local result = { c:Call(nil, "GetProfessions") }
  if result[1] ~= true then return 0 end
  local moved, seen = 0, {}
  for position = 2, table.maxn(result) do
    local index = result[position]
    if type(index) == "number" then
      local ok, name, _, skill, maxSkill = c:Call(nil, "GetProfessionInfo", index)
      if ok and type(name) == "string" then seen[#seen + 1] = name .. " " .. tostring(skill) end
      if type(skill) ~= "number" then skill = nil end
      local entry = ok and type(name) == "string" and db.recipes and db.recipes[name]
      if entry and type(entry.list) == "table" and not record.professions[name] then
        local claimed = false
        for _, other in pairs(db.characters or {}) do
          local theirs = other ~= record and other.professions and other.professions[name]
          if theirs and theirs.at == entry.at then claimed = true end
        end
        if not claimed then
          record.professions[name] = { at = entry.at, skill = skill or entry.skill, maxSkill = maxSkill or entry.maxSkill,
            learned = App.LearnedSet(entry.list) }
          moved = moved + 1
        end
      end
    end
  end
  self.diagnostics:Trace("recipes_migrated", { professions = moved, seen = table.concat(seen, ", ") })
  return moved
end

function App:LoadRecipes()
  local trainer = self.store.db.trainer
  return ns.Data.Recipes.Load(self.store.db.recipes, self:CharacterProfessions(), trainer and trainer.skills)
end

function App:ObserveTrainerSoon()
  if self.trainerPending then return end
  self.trainerPending = true
  -- The service list may arrive just after TRAINER_SHOW (TRAINER_UPDATE).
  self.scheduler:After(1, function()
    self.trainerPending = false
    self:ObserveTrainer()
  end)
end

-- Skill and cost of each profession recipe the trainer lists, kept per
-- account in ForeverGoldDB.trainer.skills[profession][recipe name] =
-- { skill, cost, at }. Returns the number of new or changed entries, or
-- nil, reason.
function App:ObserveTrainer()
  local report, reason = self.trainer:Read()
  if not report then return nil, reason end
  local db = self.store.db
  db.trainer = db.trainer or {}
  db.trainer.skills = db.trainer.skills or {}
  -- Class spells recorded before the profession filter.
  for name, list in pairs(db.trainer.skills) do
    if not (db.recipes and db.recipes[name]) then
      local keep = false
      for _, entry in pairs(list) do if (entry.skill or 0) > 0 then keep = true end end
      if not keep then db.trainer.skills[name] = nil end
    end
  end
  local now, changed, recorded = self.clock(), 0, 0
  for _, row in ipairs(report.rows) do
    -- Class spells carry their talent tree and skill 0 (seen: "Arms" Rend):
    -- only profession recipes are kept.
    local profession = type(row.skillName) == "string" and row.skillName ~= ""
      and ((db.recipes and db.recipes[row.skillName]) or (type(row.skill) == "number" and row.skill > 0))
    if profession and type(row.skill) == "number" then
      local byName = db.trainer.skills[row.skillName] or {}
      db.trainer.skills[row.skillName] = byName
      local known = byName[row.name]
      recorded = recorded + 1
      if not known or known.skill ~= row.skill or known.cost ~= row.cost then changed = changed + 1 end
      byName[row.name] = { skill = row.skill, cost = row.cost, at = now }
    end
  end
  db.diagnostics.trainer = { at = now, build = self.client:BuildInfo().build, services = report.services,
    rows = #report.rows, recorded = recorded, changed = changed, symbols = report.symbols, samples = report.samples }
  self.diagnostics:Trace("trainer", { services = report.services, recorded = recorded, changed = changed })
  if changed > 0 then
    self:LoadRecipes()
    self:EvaluateCrafting()
  end
  return changed
end

-- { [itemID] = recipe name } for what the character's known recipes make.
function App.CraftedOutputs()
  local outputs = {}
  for _, recipe in ipairs(ns.Data.Recipes.List()) do
    local output = recipe.learned and recipe.outputs and recipe.outputs[1]
    if output then outputs[output.itemID] = recipe.name or true end
  end
  -- Gathered materials (ore, bars, gems, leather, cloth) are sold from the
  -- bags too: the main page's "Sell now".
  for _, item in ipairs(ns.Strategies.Gathering.ITEMS) do
    if outputs[item.itemID] == nil then outputs[item.itemID] = true end
  end
  for _, recipe in ipairs(ns.Data.Recipes.List()) do
    local output = recipe.profession == "Mining" and recipe.outputs and recipe.outputs[1]
    if output and outputs[output.itemID] == nil then outputs[output.itemID] = true end
  end
  return outputs
end

-- { [recipeID] = true } for the learned recipes of a list.
function App.LearnedSet(list)
  local set = {}
  for _, recipe in ipairs(list or {}) do if recipe.learned then set[recipe.id] = true end end
  return set
end

-- Merchant prices (Compat/Merchant), kept in ForeverGoldDB.merchant.prices
-- [itemID] = { unit, at }: the lowest gold price per unit seen for an
-- unlimited offer. A price older than MERCHANT_MAX_AGE is replaced by the
-- next one seen even if higher (prices may change with reputation).
App.MERCHANT_MAX_AGE = 14 * 86400

function App:MerchantPrice(itemID)
  local merchant = self.store.db.merchant
  local entry = merchant and merchant.prices and merchant.prices[itemID]
  return entry and entry.unit or nil
end

function App:ObserveMerchantSoon()
  if self.merchantPending then return end
  self.merchantPending = true
  -- The item list may arrive just after MERCHANT_SHOW (MERCHANT_UPDATE).
  self.scheduler:After(1, function()
    self.merchantPending = false
    self:ObserveMerchant()
  end)
end

-- Returns the number of new or lower prices, or nil, reason.
function App:ObserveMerchant()
  local report, reason = self.merchant:Read()
  if not report then return nil, reason end
  local db = self.store.db
  db.merchant = db.merchant or {}
  db.merchant.prices = db.merchant.prices or {}
  local prices, now, changed, total = db.merchant.prices, self.clock(), 0, 0
  for itemID, unit in pairs(report.prices) do
    total = total + 1
    local known = prices[itemID]
    if not known or unit < known.unit or (unit ~= known.unit and now - (known.at or 0) > App.MERCHANT_MAX_AGE) then
      prices[itemID] = { unit = unit, at = now }
      changed = changed + 1
    elseif unit == known.unit then
      known.at = now
    end
  end
  db.diagnostics.merchant = {
    at = now, build = self.client:BuildInfo().build, rows = report.rows, priced = total, changed = changed,
    skipped = report.skipped, symbols = report.symbols, samples = report.samples,
  }
  -- In game MERCHANT_UPDATE repeats every few seconds while the window is
  -- open (15 identical traces in 45 s): unchanged reads are traced once a minute.
  if changed > 0 or now - (self.merchantTracedAt or -math.huge) >= 60 then
    self.merchantTracedAt = now
    self.diagnostics:Trace("merchant", { rows = report.rows, priced = total, changed = changed })
  end
  if changed > 0 then self:EvaluateCrafting() end
  return changed
end

-- A recipe learned from a trainer or a recipe item: mark it in the saved
-- catalogue and re-price, without reopening the profession window.
-- Returns true when the recipe was in a catalogue.
function App:OnRecipeLearned(recipeID)
  self.diagnostics:Trace("recipe_learned", { recipeID = recipeID })
  local owned = self:CharacterProfessions()
  for name, entry in pairs(self.store.db.recipes or {}) do
    for _, recipe in ipairs(entry.list or {}) do
      if recipe.id == recipeID then
        if owned then
          local mine = owned[name]
          -- A profession this character has not shown yet: the window adds it.
          if not mine then return true end
          mine.learned = mine.learned or {}
          if mine.learned[recipeID] then return true end
          mine.learned[recipeID] = true
        else
          if recipe.learned then return true end
          recipe.learned = true
        end
        self:LoadRecipes()
        self:EvaluateCrafting()
        return true
      end
    end
  end
  return false
end

-- The bags changed (reagents bought, crafted or looted): re-price crafting
-- once they have been quiet for BAG_QUIET seconds.
App.BAG_QUIET = 10

function App:CraftingAfterBags()
  if not self.opportunities.results or ns.Data.Recipes.status ~= "observed" then return end
  self.bagsChangedAt = self.clock()
  if self.bagsPending then return end
  self.bagsPending = true
  local function check()
    if self.clock() - self.bagsChangedAt < App.BAG_QUIET then
      self.scheduler:After(App.BAG_QUIET, check)
      return
    end
    self.bagsPending = false
    if not self.processing then self:EvaluateCrafting() end
  end
  self.scheduler:After(App.BAG_QUIET, check)
end

-- Recipes and which of them are learned, as one comparable string.
-- `learned` (a LearnedSet) replaces the flags saved in the list.
function App.CatalogueSignature(list, learned)
  local parts = {}
  for _, recipe in ipairs(list or {}) do
    local known
    if learned then known = learned[recipe.id] == true else known = recipe.learned end
    parts[#parts + 1] = tostring(recipe.id) .. (known and "+" or "-")
  end
  table.sort(parts)
  return table.concat(parts, ",")
end

-- Crafting over every known recipe with the latest AH view, spread over
-- frames (one recipe per step). A newer run cancels the one in progress.
-- Returns true when a run started. Bus: "crafting.updated"(crafting).
App.CRAFTING_KEEP = 10 -- rows per list kept in diagnostics

function App:EvaluateCrafting()
  local results = self.opportunities.results
  -- The character may be known only after login: bind it before pricing.
  if not self.character and self:CharacterProfessions() then self:LoadRecipes() end
  if not results or results.demo or ns.Data.Recipes.status ~= "observed" then return false end
  local work = self.craftWork
  work:Invalidate()
  local recipes = ns.Data.Recipes.List()
  local skills = {}
  for name, profession in pairs(ns.Data.Recipes.professions) do skills[name] = profession.skill end
  local job = self:Timed("crafting_begin", #recipes, function()
    return self.opportunities:BeginCrafting(recipes, skills, self.client:Money())
  end)
  local startedAt = self.clock()
  self.craftingRunning = true
  work:Chunk(1, #recipes, self.store:Settings().frameBudgetMs, function(index)
    ns.Strategies.Crafting.RecipeStep(job, index)
  end, function(done, handle)
    if not done then
      if handle and handle.failed then self.craftingRunning = false end
      return
    end
    self.craftingRunning = false
    self:ChunkTiming("crafting", handle, startedAt, function(index)
      local recipe = recipes[index]
      return recipe and ("r:" .. tostring(recipe.id)), recipe and #(recipe.reagents or {})
    end)
    local crafting = self.opportunities:FinishCrafting(job)
    self.craftMarket = job.market -- prices of the same scan, for the Sell tab
    self.selling.plan = nil
    -- The results may have been replaced by a newer evaluation meanwhile.
    local current = self.opportunities.results
    if current and not current.demo then current.crafting = crafting end
    self.lastCrafting = crafting
    self:RecordCrafting(crafting)
    -- The recipes may be known only now (profession window): their
    -- materials join the view kept across /reload.
    self:SaveView()
    self.bus:Publish("crafting.updated", crafting)
  end)
  return true
end

-- Compact copy of the best rows in ForeverGoldDB.diagnostics.crafting, to
-- check the evaluation against the game.
function App:RecordCrafting(crafting)
  local function rows(list)
    local out = {}
    for index = 1, math.min(#list, App.CRAFTING_KEEP) do
      local row = list[index]
      out[index] = { recipeID = row.recipeID, name = row.name, profession = row.profession, quantity = row.quantity,
        cost = row.cost, exit = row.exit, revenue = row.revenue, profit = row.profit, outputItemID = row.outputItemID,
        crafts = row.run and row.run.crafts, runCost = row.run and row.run.cost, runProfit = row.run and row.run.profit,
        runExit = row.run and row.run.exit, limit = row.run and row.run.limit }
    end
    return out
  end
  self.store.db.diagnostics.crafting = {
    at = crafting.at, counts = crafting.counts, excluded = crafting.excluded,
    learned = rows(crafting.learned), learnable = rows(crafting.learnable),
    totals = { learned = #crafting.learned, learnable = #crafting.learnable },
  }
end

-- Client events forwarded by Core/Init.
function App:OnEvent(event, ...)
  if not self.loaded then return end
  if event == "GET_ITEM_INFO_RECEIVED" then
    self.items:OnItemInfo(...)
  elseif event == "PLAYER_LOGOUT" then
    self.history:Prune(self.clock(), ns.Strategies.Gathering.WatchedKeys())
  elseif event == "PLAYER_MONEY" or event == "BAG_UPDATE_DELAYED" then
    self.feeTest:OnBagsOrMoney()
    if event == "BAG_UPDATE_DELAYED" then self:CraftingAfterBags() end
  elseif event == "MAIL_INBOX_UPDATE" then
    self.feeTest:OnInbox()
  elseif event == "MERCHANT_SHOW" then
    self.vendorCheck:OnMerchantShow()
    self:ObserveMerchantSoon()
  elseif event == "MERCHANT_UPDATE" then
    self:ObserveMerchantSoon()
  elseif event == "TRAINER_SHOW" or event == "TRAINER_UPDATE" then
    self:ObserveTrainerSoon()
  elseif event == "AUCTION_HOUSE_POST_ERROR" or event == "AUCTION_HOUSE_POST_WARNING" then
    self.selling:OnEvent(event)
  elseif event == "MERCHANT_CLOSED" then
    self.vendorCheck:OnMerchantClosed()
  elseif event == "UI_ERROR_MESSAGE" then
    self.vendorCheck:OnUIError(select(2, ...))
  elseif event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_LIST_UPDATE" or event == "TRADE_SKILL_CLOSE" then
    -- Opening and closing are traced; the list updates are not: they come
    -- several per second while crafting (256 of 400 entries on 2026-11-14).
    if event ~= "TRADE_SKILL_LIST_UPDATE" then self.diagnostics:Trace("tradeskill", { event = event }) end
    if event ~= "TRADE_SKILL_CLOSE" then self:ObserveProfessionSoon(event == "TRADE_SKILL_SHOW") end
  elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
    self.autoScan:OnBlocked(event, ...)
    self.purchases:OnBlocked(...)
  elseif event == "NEW_RECIPE_LEARNED" then
    self:OnRecipeLearned(...)
  elseif event == "PLAYER_EQUIPMENT_CHANGED" or event == "PLAYER_LEVEL_UP" then
    self:GearSoon()
  else
    if event == "AUCTION_HOUSE_SHOW" then self.marketKeyCache = nil end
    self.ah:OnEvent(event, ...)
    if event == "AUCTION_HOUSE_SHOW" then
      self.autoScan:OnShow()
      self.depositCheck:OnShow()
    elseif event == "AUCTION_HOUSE_CLOSED" then
      self.autoScan:OnClose()
    end
  end
  -- The Sell tab depends on the bags and on the AH being open.
  if event == "BAG_UPDATE_DELAYED" or event == "AUCTION_HOUSE_SHOW" or event == "AUCTION_HOUSE_CLOSED" then
    self.selling.plan = nil
    self.bus:Publish("selling.updated")
  end
end

-- Demo mode: fixture data in a separate, in-memory market. Never mixed with
-- real history; everything shown is labelled DEMO.
function App:Demo()
  local demo = ns.Data.Demo
  local store = ns.Data.Store.New(nil, { now = self.clock() })
  local history = ns.Data.History.New(store, self.clock)
  local opportunities = ns.Services.Opportunities.New({ store = store, history = history, clock = self.clock,
    sales = demo.Sales() })
  local snapshot, listings = demo.Build(self.clock(), history)
  opportunities:Ingest(snapshot, listings)
  opportunities.items = demo.Items()
  local results = opportunities:Evaluate()
  results.demo = true
  return results
end
