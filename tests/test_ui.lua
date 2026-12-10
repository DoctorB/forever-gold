-- UI smoke test on a frame mock: the addon loads as in the client (Init.lua
-- runs), ADDON_LOADED is simulated, every tab and the details view build.
-- Catches nil calls and missing strings; says nothing about real layout.

local function withClient(fn)
  local clock = Fakes.Clock()
  local ah = Fakes.AuctionHouse({ { itemID = 101, count = 20, buyout = 700 } })
  local globals = Fakes.Env(clock, ah, { items = { [101] = { name = "Linen", sellPrice = 50 } } })
  globals.math = nil -- keep the real math library
  for key, value in pairs(Fakes.UIGlobals()) do globals[key] = value end
  local saved = {}
  for key in pairs(globals) do saved[key] = _G[key] end
  local ok, err = pcall(function()
    local ns = T.LoadAddon({ globals = globals, keepGlobals = true })
    local eventFrame = globals.created[1]
    T.Ok(eventFrame and eventFrame.events.ADDON_LOADED, "event frame registered ADDON_LOADED")
    eventFrame.scripts.OnEvent(eventFrame, "ADDON_LOADED", "SomeOtherAddon")
    T.NotOk(ns.app.loaded, "ignores other addons")
    eventFrame.scripts.OnEvent(eventFrame, "ADDON_LOADED", "ForeverGold")
    fn(ns, globals, clock, ah, eventFrame)
  end)
  for key, value in pairs(saved) do _G[key] = value end
  _G.ForeverGoldDB, _G.SLASH_FOREVERGOLD1, _G.SLASH_FOREVERGOLD2 = nil, nil, nil
  if not ok then error(err, 0) end
end

T.Case("loads like the client and registers commands and events", function()
  withClient(function(ns, globals, _, _, eventFrame)
    T.Ok(ns.app.loaded)
    T.Eq(type(_G.ForeverGoldDB), "table")
    T.Eq(_G.ForeverGoldDB.schema, ns.Data.Migrations.CURRENT)
    T.Eq(globals.SlashCmdList.FOREVERGOLD, ns.UI.Commands.Handle)
    T.Eq(_G.SLASH_FOREVERGOLD1, "/fg")
    T.Ok(eventFrame.events.AUCTION_HOUSE_SHOW)
    T.Ok(eventFrame.events.REPLICATE_ITEM_LIST_UPDATE)
    T.Eq(#ns.app.events.rejected, 0)
  end)
end)

T.Case("every tab builds and refreshes; demo rows and details render", function()
  withClient(function(ns)
    ns.UI.Commands.Handle("")
    local frame = ns.UI.Main.frame
    T.Ok(frame and frame:IsShown())
    for _, tab in ipairs(ns.UI.Main.TABS) do ns.UI.Main.SelectTab(tab) end
    ns.UI.Main.SelectTab("opportunities")
    T.Ok(frame.empty:GetText():find(ns.L.EMPTY_NO_DATA, 1, true) ~= nil)
    ns.UI.Commands.Handle("demo")
    T.Ok(frame.status:GetText():find(ns.L.DEMO_BANNER, 1, true) ~= nil, "demo labelled")
    local first = ns.UI.Main.rows[1]
    T.Ok(first.opportunity ~= nil, "demo row shown")
    first.scripts.OnClick()
    local details = ns.UI.Details.frame
    T.Ok(details:IsShown())
    T.NotOk(details.purchase.buy.enabled, "no purchase on demo data")
    T.Ok(details.body.text:find("DEMO", 1, true) ~= nil)
  end)
end)

T.Case("recipe page: materials, where they come from, back to the list", function()
  withClient(function(ns)
    ns.UI.Commands.Handle("")
    local Recipe, Main = ns.UI.Panels.recipe, ns.UI.Main
    local row = { recipeID = 77, name = "Smelt Linen", profession = "Tailoring", outputItemID = 101, quantity = 1,
      run = { crafts = 2, revenue = 500, profit = 120, exit = "ah", buyable = true, materials = {
        { itemID = 101, need = 4, have = 1, missing = 3, source = "ah", cost = 90,
          lots = { { listing = { itemKey = "i:101:0", divisible = true, unitPrice = 30 }, quantity = 3, cost = 90 } } },
        { itemID = 102, need = 1, have = 1, missing = 0, source = "bags", cost = 0 },
      } } }
    Recipe.Open(77, "professions")
    Recipe.last = row
    Main.RefreshPanel("recipe")
    local panel = Main.frame.panels.recipe
    T.Ok(panel:IsShown(), "page shown")
    T.Eq(Main.Advanced(), false, "in the simple view")
    T.Ok(panel.title:GetText():find("Linen", 1, true), panel.title:GetText())
    T.Ok(panel.rows[1]:IsShown() and panel.rows[2]:IsShown())
    T.NotOk(panel.rows[3]:IsShown())
    T.Eq(panel.rows[1].missing:GetText(), "3")
    T.Ok(panel.bar.summary:GetText():find("3", 1, true), panel.bar.summary:GetText())
    Recipe.Back()
    T.Eq(Main.Advanced(), true)
    T.Eq(Main.tab, "professions")
    T.NotOk(panel:IsShown())
  end)
end)

T.Case("panel beside the AH opens and closes with the AH window", function()
  withClient(function(ns, _, _, _, eventFrame)
    local Dock = ns.UI.Dock
    eventFrame.scripts.OnEvent(eventFrame, "AUCTION_HOUSE_SHOW")
    T.Ok(Dock.frame and Dock.frame:IsShown(), "shown with the AH")
    T.Ok(Dock.frame.normal:IsShown())
    Dock.SetCollapsed(true)
    T.NotOk(Dock.frame:IsShown())
    T.Ok(Dock.tab:IsShown(), "a small tab when reduced")
    Dock.SetCollapsed(false)
    T.Ok(Dock.frame:IsShown())
    eventFrame.scripts.OnEvent(eventFrame, "AUCTION_HOUSE_CLOSED")
    T.NotOk(Dock.frame:IsShown(), "hidden with the AH")
    T.NotOk(Dock.tab:IsShown())
  end)
end)

T.Case("details text expands the resale formula with the verified fee", function()
  withClient(function(ns)
    local results = ns.app:Demo()
    local resale
    for _, o in ipairs(results.list) do if o.strategy == "resale" then resale = o end end
    local text = ns.UI.Details.Text(resale)
    T.Ok(text:find(string.format(ns.L.DETAIL_RESALE_F, "5.0%", ns.L.VERIFIED), 1, true) ~= nil, "fee shown as verified")
    T.Ok(text:find(ns.L.DETAIL_DISCLAIMER, 1, true) ~= nil)
    T.Ok(text:find("x (1 - 5.0%)", 1, true) ~= nil, "formula expanded")
  end)
end)

T.Case("settings validate all inputs before applying any", function()
  withClient(function(ns)
    local settings = ns.app.store:Settings()
    local ok, invalid = ns.UI.Settings.Apply(settings, { budget = "100", feeBp = "abc", minRoiBp = "20" })
    T.NotOk(ok)
    T.Eq(invalid[1], "feeBp")
    T.Eq(settings.budget, nil, "nothing applied")
    T.Ok(ns.UI.Settings.Apply(settings, { budget = "100", feeBp = "5", minRoiBp = "20", minProfit = "10" }))
    T.Eq(settings.budget, 1000000)
    T.Eq(settings.feeBp, 500)
    T.Eq(settings.minRoiBp, 2000)
    T.Eq(settings.minProfit, 1000)
    T.Ok(ns.UI.Settings.Apply(settings, { budget = "" }))
    T.Eq(settings.budget, nil)
  end)
end)

T.Case("a scan through the client event frame updates the open window", function()
  withClient(function(ns, _, clock, ah, eventFrame)
    ns.UI.Commands.Handle("")
    eventFrame.scripts.OnEvent(eventFrame, "AUCTION_HOUSE_SHOW")
    ns.UI.Commands.Handle("scan")
    ah.delivered = true
    eventFrame.scripts.OnEvent(eventFrame, "REPLICATE_ITEM_LIST_UPDATE")
    clock.advance(30)
    local first = ns.UI.Main.rows[1]
    T.Ok(first.opportunity and first.opportunity.strategy == "vendor")
    T.Ok(ns.UI.Main.frame.status:GetText():find("Last scan 0 min ago · 1 auctions read · 1 items", 1, true) ~= nil,
      ns.UI.Main.frame.status:GetText())
    T.Eq(ns.UI.Main.frame.hint:GetText(), ns.L.HINT_CLICK)
    T.Eq(ah.spendCalls, 0)
  end)
end)

T.Case("tooltip line stays silent without history", function()
  withClient(function(ns)
    T.Eq(ns.UI.Tooltips.Line(ns.app, "|Hitem:101::::::::|h[Linen]|h"), nil)
  end)
end)

T.Case("scan with the window closed: a few chat lines tell what happens", function()
  withClient(function(ns, _, clock, ah, eventFrame)
    eventFrame.scripts.OnEvent(eventFrame, "AUCTION_HOUSE_SHOW")
    local before = #ns.printed
    ns.UI.Commands.Handle("scan")
    T.Ok(ns.printed[#ns.printed]:find(ns.L.FB_REQUESTED, 1, true) ~= nil, "requested")
    ah.delivered = true
    eventFrame.scripts.OnEvent(eventFrame, "REPLICATE_ITEM_LIST_UPDATE")
    T.Ok(ns.printed[#ns.printed]:find(ns.L.FB_RECEIVING, 1, true) ~= nil, "receiving")
    clock.advance(60)
    local text = table.concat(ns.printed, "\n", before + 1)
    T.Ok(text:find(string.format(ns.L.FB_READING, 1), 1, true) ~= nil, "reading rows")
    T.Ok(text:find("AH prices read in", 1, true) ~= nil, "plain outcome: " .. text)
    T.Ok(text:find("1 offers found", 1, true) ~= nil, "analysis")
    T.Ok(#ns.printed - before <= 8, "few lines, got " .. (#ns.printed - before))
  end)
end)

T.Case("scan with the window open: progress bar while working, button disabled", function()
  withClient(function(ns, _, clock, ah, eventFrame)
    local rows = {}
    for index = 1, 600 do rows[index] = { itemID = 1000 + index, count = 1, buyout = 100 } end
    ah.rows = rows
    ns.UI.Commands.Handle("")
    local frame = ns.UI.Main.frame
    T.NotOk(frame.progressBar.shown, "hidden when idle")
    eventFrame.scripts.OnEvent(eventFrame, "AUCTION_HOUSE_SHOW")
    ns.UI.Commands.Handle("scan")
    T.Ok(frame.progressBar.shown)
    T.NotOk(frame.scanButton.enabled, "scan button disabled")
    T.Eq(frame.scanButton:GetText(), ns.L.BTN_SCANNING)
    ah.delivered = true
    eventFrame.scripts.OnEvent(eventFrame, "REPLICATE_ITEM_LIST_UPDATE")
    clock.advance(2.5)
    T.Eq(ns.UI.Main.progress.phase, "read")
    T.Ok(frame.progressText:GetText():find(ns.L.PHASE_read, 1, true) ~= nil)
    local value = frame.progressBar:GetValue()
    T.Ok(value > 0 and value < 0.6, "reading share: " .. tostring(value))
    clock.advance(120)
    T.NotOk(frame.progressBar.shown, "hidden when done")
    T.NotOk(frame.scanButton.enabled, "cooling down after a scan")
    T.Ok(frame.scanButton:GetText():find("min", 1, true) ~= nil, frame.scanButton:GetText())
    T.Eq(ns.UI.Main.progress, nil)
  end)
end)

T.Case("progress text and fraction", function()
  withClient(function(ns)
    local Main = ns.UI.Main
    T.Eq(Main.ProgressText({ phase = "read", done = 250, total = 1000 }), ns.L.PHASE_read .. " 250/1000 (25%)")
    T.Eq(Main.ProgressText({ phase = "recheck", done = 2, total = 4 }), ns.L.PHASE_recheck .. " 2/4")
    T.Eq(Main.ProgressText({ phase = "receiving" }), ns.L.PHASE_receiving .. "...")
    T.Eq(Main.ProgressFraction({ phase = "evaluate", done = 50, total = 100 }), 0.9)
    T.Eq(Main.ProgressText(nil), nil)
  end)
end)

T.Case("waiting shows elapsed time; silence explains the cooldown; refusal says when", function()
  withClient(function(ns, _, clock, ah, eventFrame)
    ns.UI.Commands.Handle("")
    eventFrame.scripts.OnEvent(eventFrame, "AUCTION_HOUSE_SHOW")
    ns.UI.Commands.Handle("scan")
    ah.delivered = true
    eventFrame.scripts.OnEvent(eventFrame, "REPLICATE_ITEM_LIST_UPDATE")
    clock.advance(120)
    ah.delivered = false
    -- No prior measurement: forget the seeded bounds.
    ns.app.scanner.memory.lowerBound, ns.app.scanner.memory.upperBound = nil, nil
    ns.app.scanner.opts.timeout = 60 -- keeps the pacing check below in range
    clock.advance(400)
    ns.UI.Commands.Handle("scan")
    clock.advance(5)
    T.Ok(ns.UI.Main.frame.progressText:GetText():find("5 s / 60 s", 1, true) ~= nil, ns.UI.Main.frame.progressText:GetText())
    clock.advance(60)
    local last = ns.printed[#ns.printed]
    T.Ok(last:find("no answer from the server in 60 s", 1, true) ~= nil, last)
    T.Ok(last:find("no answer up to 8 min 40 s", 1, true) ~= nil, last)
    ns.UI.Commands.Handle("scan")
    last = ns.printed[#ns.printed]
    T.Ok(last:find("next attempt possible in 25 s", 1, true) ~= nil, last)
    T.Eq(ah.replicateCalls, 2)
  end)
end)

T.Case("durations read naturally", function()
  withClient(function(ns)
    local D = ns.UI.Feedback.Duration
    T.Eq(D(45), "45 s")
    T.Eq(D(606), "10 min 6 s")
    T.Eq(D(900), "15 min")
  end)
end)

T.Case("with the measured cooldown a scan too early is refused before sending", function()
  withClient(function(ns, _, clock, ah, eventFrame)
    eventFrame.scripts.OnEvent(eventFrame, "AUCTION_HOUSE_SHOW")
    ns.UI.Commands.Handle("scan")
    ah.delivered = true
    eventFrame.scripts.OnEvent(eventFrame, "REPLICATE_ITEM_LIST_UPDATE")
    clock.advance(600) -- 10 min after the answered request
    ns.UI.Commands.Handle("scan")
    local last = ns.printed[#ns.printed]
    -- The proven upper bound (15 min 38 s), not the proven silence (14 min 27 s).
    T.Ok(last:find("still cooling down: next scan possible in 5 min 38 s", 1, true) ~= nil, last)
    T.Ok(last:find("between 14 min 27 s and 15 min 38 s", 1, true) ~= nil, last)
    T.Eq(ah.replicateCalls, 1)
    clock.advance(270)
    ns.UI.Commands.Handle("scan")
    T.Eq(ah.replicateCalls, 1, "past the silence bound: still refused")
    clock.advance(70)
    ns.UI.Commands.Handle("scan")
    T.Eq(ah.replicateCalls, 2, "allowed once the proven bound has passed")
  end)
end)

T.Case("banner says clearly whether a real gain is available", function()
  withClient(function(ns)
    local Main = ns.UI.Main
    local function o(class, profit, capital) return { class = class, profit = profit, capital = capital, lots = { { cost = capital } } } end
    local text = Main.Banner({ list = { o("vendor_confirmed", 300, 700), o("prudent", 50, 100) } }, 9676)
    T.Eq(text, "Verified gain available: +3s 0c (1 offers)  ·  your gold 96s 76c")
    text = Main.Banner({ list = { o("prudent", 400, 1100) } }, 1500)
    T.Eq(text, "Probable gain: +4s 0c (1 offers)  ·  your gold 15s 0c")
    -- Seen in game 2026-11-07: a verified 15s offer, 1s 74c in the bags.
    local color
    text, color = Main.Banner({ list = { o("vendor_confirmed", 400, 1500) } }, 174)
    T.Eq(text, "Verified gain +4s 0c (1 offers), but none you can pay for with your gold  ·  your gold 1s 74c")
    T.Eq(color, ns.UI.Widgets.MUTED)
    text = Main.Banner({ list = { o("vendor_confirmed", 400, 1500), o("vendor_confirmed", 100, 100) } }, 174)
    T.Eq(text, "Verified gain available: +5s 0c (2 offers, 1 within your gold)  ·  your gold 1s 74c")
    T.Ok(Main.Banner({ list = { o("speculative", 1, 1) } }, nil):find("speculative", 1, true) ~= nil)
    T.Eq(Main.Banner({ list = {} }, nil), ns.L.BANNER_NONE)
  end)
end)

T.Case("purchase panel explains why it cannot buy", function()
  withClient(function(ns)
    local Model = ns.UI.PurchasePanel.Model
    T.Eq(Model({ enabled = false }).text, ns.L.PB_DISABLED)
    T.Eq(Model({ enabled = true, demo = true }).text, ns.L.PB_DEMO)
    T.Eq(Model({ enabled = true, ahOpen = false }).text, ns.L.PB_AH_CLOSED)
    local m = Model({ enabled = true, ahOpen = true, beginError = "unaffordable" })
    T.Ok(m.text:find(ns.L.PR_unaffordable, 1, true) ~= nil)
    T.NotOk(m.buy)
    -- Seen in game 2026-11-07: 15s catfish, 1s 74c in the bags; both buttons read "1. Get quote".
    m = Model({ enabled = true, ahOpen = true, beginError = "unaffordable", beginNeed = 1500, money = 174, cap = 5000 })
    T.Eq(m.text, "Not enough gold: the cheapest lot costs 15s 0c, you have 1s 74c.")
    T.Eq(m.quoteLabel, "1. Get quote")
    T.Eq(m.buyLabel, "2. Buy", "second button never reads Get quote")
    m = Model({ enabled = true, ahOpen = true, beginError = "unaffordable", beginNeed = 1500, money = 9000, cap = 1000 })
    T.Eq(m.text, "Above your limit per purchase: the cheapest lot costs 15s 0c, the limit is 10s 0c (Settings).")
    for _, v in ipairs({ { enabled = false }, { enabled = true, demo = true }, { enabled = true, ahOpen = false } }) do
      T.Eq(Model(v).buyLabel, "2. Buy")
    end
    local P = ns.UI.PurchasePanel
    T.Eq(P.CheapestSpend({ commodity = true, lots = { { cost = 700, listing = { unitPrice = 35 } }, { cost = 400, listing = { unitPrice = 40 } } } }), 35)
    T.Eq(P.CheapestSpend({ lots = { { cost = 1500 }, { cost = 900 } } }), 900)
  end)
end)

T.Case("full assisted purchase from the window: plan, quote, click, done", function()
  withClient(function(ns, globals, clock, ah, eventFrame)
    globals.GetMoney = function() return 9676 end
    _G.GetMoney = globals.GetMoney
    ah.commodityItems[101] = true
    ns.app.store:Settings().assistedBuy = true
    ns.UI.Commands.Handle("")
    eventFrame.scripts.OnEvent(eventFrame, "AUCTION_HOUSE_SHOW")
    ns.UI.Commands.Handle("scan")
    ah.delivered = true
    eventFrame.scripts.OnEvent(eventFrame, "REPLICATE_ITEM_LIST_UPDATE")
    clock.advance(60)
    local frame = ns.UI.Main.frame
    T.Ok(frame.banner:GetText():find("Verified gain available: +3s 0c", 1, true) ~= nil, frame.banner:GetText())
    T.Eq(frame.hint:GetText(), ns.L.HINT_CLICK_BUY)
    ns.UI.Main.rows[1].scripts.OnClick()
    local section = ns.UI.Details.frame.purchase
    T.Ok(section.text:GetText():find("Plan: buy 20 x Linen for 7s 0c", 1, true) ~= nil, section.text:GetText())
    T.Ok(section.quote.enabled)
    T.NotOk(section.buy.enabled, "no spending before a quote")
    section.quote.scripts.OnClick()
    T.Eq(ah.calls.StartCommoditiesPurchase, 1)
    eventFrame.scripts.OnEvent(eventFrame, "COMMODITY_PRICE_UPDATED", 35, 700)
    T.Ok(section.buy.enabled)
    T.Eq(section.buy:GetText(), "2. Buy: spend 7s 0c")
    T.Eq(ah.spendCalls, 0)
    section.buy.scripts.OnClick()
    T.Eq(ah.spendCalls, 1)
    eventFrame.scripts.OnEvent(eventFrame, "COMMODITY_PURCHASE_SUCCEEDED")
    T.Ok(ns.printed[#ns.printed]:find("bought 20 x Linen", 1, true) ~= nil, ns.printed[#ns.printed])
    T.Ok(section.text:GetText():find("Now sell to a merchant", 1, true) ~= nil)
    _G.GetMoney = nil
  end)
end)

T.Case("plain-language hint, footer and row tooltip", function()
  withClient(function(ns)
    local Main = ns.UI.Main
    T.Eq(Main.Hint(ns.app, nil, {}), ns.L.HINT_SCAN)
    local results = { counts = { itemKeys = 5 }, excluded = { below_threshold = 3, insufficient_history = 40 } }
    T.Eq(Main.Hint(ns.app, results, {}), ns.L.HINT_NONE)
    T.Eq(Main.FooterText(results), "3 small margins hidden (Settings > vendor minimum gain)  ·  Resale: 40 items need at least 3 days of prices")
    local lines = Main.RowTooltip({ name = "Linen", strategy = "vendor", quantity = 20, cost = 700, revenuePrudent = 1000,
      profit = 300, class = "prudent" })
    T.Eq(lines[2], "Buy 20 for 7s 0c and sell to any merchant for 10s 0c.")
    T.Eq(lines[3], "Gain: +3s 0c")
    T.Eq(Main.Cell({ strategy = "vendor" }, "strategy"), ns.L.ACTION_vendor)
  end)
end)

T.Case("the purchase panel can enable assisted buying itself", function()
  withClient(function(ns, _, clock, ah, eventFrame)
    ns.UI.Commands.Handle("")
    eventFrame.scripts.OnEvent(eventFrame, "AUCTION_HOUSE_SHOW")
    ns.UI.Commands.Handle("scan")
    ah.delivered = true
    eventFrame.scripts.OnEvent(eventFrame, "REPLICATE_ITEM_LIST_UPDATE")
    clock.advance(60)
    ns.UI.Main.rows[1].scripts.OnClick()
    local section = ns.UI.Details.frame.purchase
    T.Eq(section.quote:GetText(), ns.L.PB_ENABLE)
    T.NotOk(ns.app.store:Settings().assistedBuy)
    section.quote.scripts.OnClick()
    T.Ok(ns.app.store:Settings().assistedBuy)
    T.Eq(ah.calls.StartCommoditiesPurchase, nil, "enabling spends nothing and asks nothing")
  end)
end)

T.Case("language can be switched to Italian from a command", function()
  withClient(function(ns)
    ns.UI.Commands.Handle("lang it")
    T.Eq(ns.L.TAB_history, "Storico")
    T.Eq(ns.app.store:Settings().locale, "itIT")
    ns.UI.Commands.Handle("lang en")
    T.Eq(ns.L.TAB_history, "History")
  end)
end)

T.Case("cooldown countdown on the scan button and in the hint", function()
  withClient(function(ns, _, clock, ah, eventFrame)
    ns.UI.Commands.Handle("")
    eventFrame.scripts.OnEvent(eventFrame, "AUCTION_HOUSE_SHOW")
    ns.UI.Commands.Handle("scan")
    ah.delivered = true
    eventFrame.scripts.OnEvent(eventFrame, "REPLICATE_ITEM_LIST_UPDATE")
    clock.advance(60)
    local frame = ns.UI.Main.frame
    frame.scripts.OnUpdate(frame, 1)
    T.Eq(frame.scanButton:GetText(), "Scan (in 15 min)")
    T.NotOk(frame.scanButton.enabled)
    T.Eq(ns.UI.Main.Hint(ns.app, nil, {}), "Next scan possible in 15 min. Meanwhile, items you search in the AH window are evaluated.")
    clock.advance(900)
    frame.scripts.OnUpdate(frame, 1)
    T.Eq(frame.scanButton:GetText(), ns.L.BTN_SCAN)
    T.Ok(frame.scanButton.enabled)
    T.Ok(frame.status:GetText():find(ns.L.STATUS_OLD, 1, true) ~= nil)
  end)
end)

T.Case("one analysis summary in chat, with the count after item data arrives", function()
  withClient(function(ns, globals, clock, ah, eventFrame)
    local items = {}
    globals.C_Item.GetItemInfo = function(itemID)
      local info = items[itemID]
      if not info then return nil end
      return info.name, "link", 1, 1, 1, "Type", "Sub", 20, "", 1, info.sellPrice, 7, 0, 0
    end
    ns.UI.Commands.Handle("")
    eventFrame.scripts.OnEvent(eventFrame, "AUCTION_HOUSE_SHOW")
    ns.UI.Commands.Handle("scan")
    ah.delivered = true
    eventFrame.scripts.OnEvent(eventFrame, "REPLICATE_ITEM_LIST_UPDATE")
    clock.advance(4)
    local function summaries()
      local n, last = 0, nil
      for _, line in ipairs(ns.printed) do
        if line:find("offers found", 1, true) then n, last = n + 1, line end
      end
      return n, last
    end
    T.Eq(summaries(), 0, "waits for item data")
    items[101] = { name = "Linen", sellPrice = 50 }
    eventFrame.scripts.OnEvent(eventFrame, "GET_ITEM_INFO_RECEIVED", 101, true)
    clock.advance(10)
    local n, last = summaries()
    T.Eq(n, 1)
    T.Ok(last:find("1 offers found", 1, true) ~= nil, last)
  end)
end)

T.Case("buy all button: start, one click per purchase, summary in chat", function()
  withClient(function(ns, globals, clock, ah, eventFrame)
    globals.GetMoney = function() return 9676 end
    _G.GetMoney = globals.GetMoney
    ah.commodityItems[101] = true
    ns.UI.Commands.Handle("")
    eventFrame.scripts.OnEvent(eventFrame, "AUCTION_HOUSE_SHOW")
    ns.UI.Commands.Handle("scan")
    ah.delivered = true
    eventFrame.scripts.OnEvent(eventFrame, "REPLICATE_ITEM_LIST_UPDATE")
    clock.advance(60)
    local button = ns.UI.Main.frame.batchButton
    T.Eq(button:GetText(), "Buy all (max 50s 0c)")
    T.Ok(button.enabled)
    button.scripts.OnClick()
    T.Ok(ns.printed[#ns.printed]:find("Buy all: 1 offers, up to 50s 0c", 1, true) ~= nil, ns.printed[#ns.printed])
    T.Eq(button:GetText(), "Preparing 1/1...")
    T.NotOk(button.enabled)
    T.Eq(ns.UI.Main.frame.hint:GetText(), ns.L.HINT_BATCH)
    eventFrame.scripts.OnEvent(eventFrame, "COMMODITY_PRICE_UPDATED", 35, 700)
    T.Eq(button:GetText(), "Buy 1/1: spend 7s 0c")
    T.Ok(button.enabled)
    T.Eq(ah.spendCalls, 0)
    button.scripts.OnClick()
    T.Eq(ah.spendCalls, 1)
    eventFrame.scripts.OnEvent(eventFrame, "COMMODITY_PURCHASE_SUCCEEDED")
    local found = false
    for _, line in ipairs(ns.printed) do
      if line:find("Buy all finished (no more offers): 1 purchases, spent 7s 0c", 1, true) then found = true end
    end
    T.Ok(found, "summary printed")
    T.Eq(button:GetText(), "Buy all (max 50s 0c)")
    _G.GetMoney = nil
  end)
end)

T.Case("an empty list after a scan says the scan found nothing", function()
  withClient(function(ns)
    local Main = ns.UI.Main
    local app = ns.app
    T.Eq(Main.EmptyReason(app, nil), ns.L.EMPTY_NO_DATA)
    local market = app.store:Market(app:MarketKey(), true)
    market.snapshots[#market.snapshots + 1] = { mode = "replicate", t = app.clock(), items = 6724, counts = { valid = 132942 } }
    T.Eq(Main.EmptyReason(app, { counts = { itemKeys = 0 }, excluded = {}, list = {} }), ns.L.EMPTY_NO_DEALS_SCAN)
  end)
end)

T.Case("history: price chart of one item, one bar per scan, from a click", function()
  withClient(function(ns, _, clock, ah, eventFrame)
    local app = ns.app
    local market = app.store:Market(app:MarketKey(), true)
    -- Two days of buckets: three scans, then two.
    market.items["i:2840:0"] = { lastSeen = clock.now(), recent = {}, days = {
      [20763] = { p = { 50, 55, 60 }, min = 47, price = 55 },
      [20764] = { p = { 45, 70 }, min = 40, price = 45 },
    } }
    local History = ns.UI.Panels.history
    local data = History.ChartData(app, "i:2840:0")
    T.Eq(#data.points, 5)
    T.Eq(data.low, 45)
    T.Eq(data.high, 70)
    T.Eq(data.firstDay, 20763)
    T.Eq(data.lastDay, 20764)
    local heights = History.BarHeights(data)
    T.Eq(heights[4], History.MIN_BAR, "the lowest price gets the shortest bar")
    T.Eq(heights[5], 1, "the highest the tallest")
    T.Eq(History.ChartData(app, "i:9999:0"), nil)
    ns.UI.Commands.Handle("")
    ns.UI.Main.SelectTab("history")
    local panel = ns.UI.Main.frame.panels.history
    local row
    for _, r in ipairs(panel.prices.rows) do if r.itemKey == "i:2840:0" then row = r end end
    T.Ok(row and row.onClick, "price rows can be clicked")
    row.onClick()
    T.Ok(panel.chart:IsShown())
    T.NotOk(panel.scans.frame:IsShown())
    T.Eq(#panel.chart.bars, 5)
    T.Ok(panel.chart.title:GetText():find("5 scans", 1, true), panel.chart.title:GetText())
    panel.chart.scripts.OnMouseUp(panel.chart)
    T.NotOk(panel.chart:IsShown(), "a click goes back to the scans")
    T.Ok(panel.scans.frame:IsShown())
    local _ = ah and eventFrame
  end)
end)

T.Case("the window opens on the simple 'To do' screen; Advanced shows the tabs", function()
  withClient(function(ns)
    ns.UI.Commands.Handle("")
    local Main = ns.UI.Main
    local frame = Main.frame
    T.Eq(Main.tab, "home")
    T.Ok(frame.panels.home:IsShown(), "To do screen shown")
    T.NotOk(frame.tabs.opportunities:IsShown(), "no tab bar in the simple view")
    T.NotOk(frame.status:IsShown(), "no technical status line")
    T.Eq(frame.viewButton.tip, ns.L.BTN_ADVANCED, "the gear opens the advanced view")
    local home = frame.panels.home
    T.Ok(home.away:IsShown(), "away from the AH: the card that sends there")
    T.Eq(home.away.title:GetText(), ns.L.SIMPLE_GO_AH)
    T.NotOk(home.heading:IsShown(), "no action list away from the AH")
    T.Eq(home.goal.line:GetText(), ns.L.SIMPLE_GOAL_NONE, "goal invitation")
    T.Eq(home.goal.label:GetText(), ns.L.SIMPLE_YOUR_GOLD)
    frame.viewButton.scripts.OnClick()
    T.Ok(frame.tabs.opportunities:IsShown(), "tabs in the advanced view")
    T.Eq(frame.viewButton.tip, ns.L.BTN_SIMPLE_VIEW, "the gear leads back")
    T.Eq(ns.app.store:Settings().advancedView, true, "remembered")
    for _, tab in ipairs(Main.TABS) do if tab ~= "home" then Main.SelectTab(tab) end end
    frame.tabs.home.scripts.OnClick()
    T.Eq(Main.tab, "home")
    T.NotOk(frame.tabs.history:IsShown(), "the To do tab goes back to the simple view")
    T.Ok(frame.viewButton:IsShown())
  end)
end)

T.Case("the window says when sales could not be measured and how to fix it", function()
  withClient(function(ns)
    local app = ns.app
    local Home, History = ns.UI.Panels.home, ns.UI.Panels.history
    app.ah.IsOpen = function() return true end
    app.autoScan.Status = function() return "waiting", 300 end
    -- Previous scan 2 h 16 min earlier (in game 2026-12-05): nothing compared.
    app.sellThrough.memory.lastRun = { t = 1, compared = 0, units = 0, items = 10, reason = "gap", gap = 8160 }
    T.Ok(Home.Freshness(app):find(ns.L.HOME_SALES_STAY, 1, true), Home.Freshness(app))
    local summary = History.SummaryLine(app)
    T.Ok(summary:find("2 h", 1, true) and summary:find("30 min", 1, true), summary)
    -- Data saved before the reasons were split still gets the hint.
    app.sellThrough.memory.lastRun.reason = "gap_or_rows"
    T.Ok(Home.SalesUnmeasured(app), "old reason")
    -- After a real comparison the hint goes away.
    app.sellThrough.memory.lastRun = { t = 2, compared = 12, units = 30, items = 10 }
    T.NotOk(Home.Freshness(app):find(ns.L.HOME_SALES_STAY, 1, true), "no hint after a comparison")
    T.Ok(History.SummaryLine(app):find("12", 1, true), "last comparison count")
    -- With the AH closed the line keeps asking to open it, nothing more.
    app.sellThrough.memory.lastRun = { t = 3, compared = 0, reason = "gap", gap = 9000 }
    app.ah.IsOpen = function() return false end
    T.NotOk(Home.Freshness(app):find(ns.L.HOME_SALES_STAY, 1, true), "AH closed")
  end)
end)

T.Case("main page: the gold goal from a command or the box, its bar and what is missing", function()
  withClient(function(ns)
    local Simple = ns.UI.Panels.home
    T.Eq(Simple.ParseGoal("100"), 1000000)
    local copper, label = Simple.ParseGoal("75g 50s Mount")
    T.Eq(copper, 755000)
    T.Eq(label, "Mount")
    T.Eq(Simple.ParseGoal("riding"), nil)
    T.Eq(Simple.ParseGoal("0"), nil)
    local app = ns.app
    ns.UI.Commands.Handle("goal 100 riding")
    T.Eq(app.store:Settings().goalCopper, 1000000)
    T.Eq(app.store:Settings().goalLabel, "Riding", "capitalised after the lowercased command")
    local goal = Simple.Goal(app, 561200)
    T.Eq(goal.missing, 438800)
    T.Eq(goal.fraction, 0.5612)
    local text = Simple.GoalText({ goal = goal, potential = 12400 })
    T.Ok(text:find("43g 88s", 1, true) and text:find("1g 24s", 1, true), text)
    T.Eq(Simple.GoalText({ goal = Simple.Goal(app, 1200000) }), ns.L.SIMPLE_GOAL_DONE)
    T.Ok(Simple.SetGoal(app, "  "), "empty removes it")
    T.Eq(app.store:Settings().goalCopper, nil)
    T.NotOk(Simple.SetGoal(app, "abc"))
  end)
end)

T.Case("main page at the AH: action cards with one button; away: what to gather", function()
  withClient(function(ns)
    local app = ns.app
    local Simple = ns.UI.Panels.home
    ns.UI.Commands.Handle("")
    local home = ns.UI.Main.frame.panels.home
    local clicked = 0
    local savedActions, savedRows = Simple.Actions, app.GatheringRows
    Simple.Actions = function()
      return {
        { itemID = 2842, title = "Sell 15 Silver Bar", detail = "8s 70c each", gain = 12400, primary = true,
          button = "Post", enabled = true, run = function() clicked = clicked + 1 end },
        { itemID = 2775, title = "Buy 20 Silver Ore", detail = "Costs 1g 20s", gain = 3800, button = "Buy", enabled = false },
      }
    end
    app.GatheringRows = function()
      return {
        { itemID = 4338, kind = "cloth", low = 35, high = 50, can = true, best = "sell", value = 528, price = 556 },
        { itemID = 2775, kind = "mining", skill = 75, can = true, best = "smelt", value = 833, price = 611, smeltInto = 2842 },
        { itemID = 2776, kind = "mining", skill = 155, can = false, missing = 14, best = "sell", value = 1452, price = 1529 },
      }
    end
    app.ah.IsOpen = function() return true end
    Simple.Refresh(home)
    T.Ok(home.heading:IsShown())
    T.Eq(home.cards[1].title:GetText(), "Sell 15 Silver Bar")
    T.Ok(home.cards[1].button:IsShown(), "selling: the gold button")
    T.NotOk(home.cards[2].button:IsShown())
    T.Ok(home.cards[2].secondary:IsShown(), "buying: the grey button")
    T.NotOk(home.cards[3]:IsShown())
    T.NotOk(home.empty:IsShown())
    T.Ok(home.tip:IsShown(), "what to gather, in one line")
    T.Ok(home.tip.text:GetText():find(ns.L.SIMPLE_TIP_SMELT .. " ", 1, true), home.tip.text:GetText())
    home.cards[1].button.scripts.OnClick()
    T.Eq(clicked, 1)
    T.NotOk(home.away:IsShown())
    app.ah.IsOpen = function() return false end
    Simple.Refresh(home)
    T.Ok(home.away:IsShown())
    T.NotOk(home.cards[1]:IsShown())
    T.Eq(home.gather[1].advice:GetText(), ns.L.SIMPLE_FROM_HUMANOIDS)
    T.Eq(home.gather[2].advice:GetText(), ns.L.SIMPLE_SMELT)
    T.Ok(home.gather[3].advice:GetText():find("155", 1, true), "out of reach: the skill needed")
    T.NotOk(home.gather[4]:IsShown())
    Simple.Actions, app.GatheringRows = savedActions, savedRows
  end)
end)

T.Case("the main page never sits under the tabs; the window opens on it", function()
  withClient(function(ns)
    local Main = ns.UI.Main
    ns.app.store:Settings().advancedView = true -- left on in an earlier session (in game 2026-12-09)
    ns.UI.Commands.Handle("")
    local frame = Main.frame
    T.Eq(Main.tab, "home", "opens on the main page")
    T.NotOk(frame.tabs.todo:IsShown())
    frame.viewButton.scripts.OnClick()
    T.Ok(frame.tabs.todo:IsShown(), "the gear shows the tabs")
    T.Eq(Main.tab, "todo", "on the Actions tab, not the main page")
    T.NotOk(frame.panels.home:IsShown(), "the main page does not cover the tabs")
    Main.SelectTab("home")
    T.Eq(Main.tab, "todo")
  end)
end)
