-- PurchasePanel: the assisted-buying section of the details window.
-- Step 1 asks the server for a quote (or locates the auction) and spends
-- nothing; step 2 is the only button that spends, enabled only when the
-- quote fits the plan, the spending cap and the player's money.
local _, ns = ...

local W = ns.UI.Widgets
local Money = ns.Economy.Money
local PurchasePanel = {}
ns.UI.PurchasePanel = PurchasePanel

local function L(key) return ns.L[key] or key end
local fmt = Money.Format

local function reasonText(reason)
  if not reason then return "" end
  local key = tostring(reason):match("^([%w_]+)")
  return ns.L["PR_" .. key] or ns.L["REASON_" .. key] or tostring(reason)
end

-- Why the auction house refused a purchase: our sentence for the client's
-- error name, else the name itself, else the bare code.
function PurchasePanel.AuctionErrorText(current)
  local name = current.errorName
  if name then return ns.L["AHERR_" .. name] or name end
  if current.errorCode then return string.format(L("AHERR_CODE"), tostring(current.errorCode)) end
  return L("AHERR_UNKNOWN")
end

-- Pure view model: text and button states for the current situation.
-- view: { enabled, demo, ahOpen, current, beginError, beginNeed, money, cap, quoteLeft }
-- The second button always reads "2. Buy" (with the amount once known): in
-- game (2026-11-07) both buttons read "1. Get quote" when no purchase could
-- be planned.
function PurchasePanel.Model(view)
  local model = { quote = false, buy = false, cancel = false, quoteLabel = L("PB_QUOTE"), buyLabel = L("PB_BUY_IDLE") }
  if not view.enabled then
    model.text = L("PB_DISABLED")
    model.quote, model.quoteLabel, model.enable = true, L("PB_ENABLE"), true
    return model
  end
  if view.demo then
    model.text = L("PB_DEMO")
    return model
  end
  if not view.ahOpen then
    model.text = L("PB_AH_CLOSED")
    return model
  end
  local current = view.current
  if not current then
    local need = view.beginNeed
    if view.beginError == "unaffordable" and Money.IsCopper(need) then
      if Money.IsCopper(view.money) and view.money < need then
        model.text = string.format(L("PB_CANNOT_GOLD"), fmt(need), fmt(view.money))
      else
        model.text = string.format(L("PB_CANNOT_CAP"), fmt(need), fmt(view.cap))
      end
    else
      model.text = L("PB_CANNOT") .. " " .. reasonText(view.beginError)
    end
    return model
  end
  local plan = current.plan
  local name = plan.name or plan.itemKey
  local lines = {}
  if plan.kind == "commodity" then
    lines[#lines + 1] = string.format(L("PB_PLAN_COMMODITY"), plan.quantity, name, fmt(plan.expectedTotal), fmt(plan.unitMax))
  else
    model.quoteLabel = L("PB_LOCATE")
    lines[#lines + 1] = string.format(L("PB_PLAN_AUCTION"), plan.quantity, name, fmt(plan.expectedTotal))
  end
  if plan.expectedProfit then
    local profit = fmt(plan.expectedProfit)
    if plan.expectedProfit > 0 then profit = W.Color("+" .. profit, W.EMERALD) end
    lines[#lines + 1] = string.format(L(plan.strategy == "vendor" and "PB_GAIN_VENDOR" or "PB_GAIN_RESALE"),
      fmt(plan.expectedRevenue), profit)
  end
  lines[#lines + 1] = string.format(L("PB_LIMITS"), fmt(view.cap), fmt(view.money))
  local state = current.state
  if state == "planned" then
    model.quote, model.cancel = true, true
  elseif state == "needs_click" then
    lines[#lines + 1] = L(current.reason == "busy" and "PB_NEEDS_CLICK_BUSY" or "PB_NEEDS_CLICK")
    model.quote, model.cancel = true, true
  elseif state == "quoting" or state == "locating" or state == "waiting" then
    lines[#lines + 1] = L("PB_WAIT")
    model.cancel = true
  elseif state == "quoted" then
    lines[#lines + 1] = W.Color(string.format(L("PB_QUOTED"), fmt(current.quote.total), fmt(current.quote.unit),
      view.quoteLeft or 0), W.EMERALD)
    model.buy, model.cancel = true, true
    model.buyLabel = string.format(L("PB_BUY"), fmt(current.quote.total))
  elseif state == "located" then
    lines[#lines + 1] = W.Color(string.format(L("PB_LOCATED"), fmt(current.auction.amount)), W.EMERALD)
    model.buy, model.cancel = true, true
    model.buyLabel = string.format(L("PB_BUY"), fmt(current.auction.amount))
  elseif state == "confirming" then
    lines[#lines + 1] = L("PB_CONFIRMING")
  elseif state == "done" then
    lines[#lines + 1] = W.Color(string.format(L("PB_DONE"), plan.quantity, name, fmt(view.paid or plan.expectedTotal),
      fmt(plan.expectedRevenue)), W.EMERALD)
  elseif state == "uncertain" then
    lines[#lines + 1] = W.Color(L("PB_UNCERTAIN"), W.WARN)
  else
    local text = reasonText(current.reason)
    if current.reason == "server_error" then text = text .. ": " .. PurchasePanel.AuctionErrorText(current) end
    lines[#lines + 1] = W.Color(L("PB_STOPPED") .. " " .. text, W.WARN)
  end
  model.text = table.concat(lines, "\n")
  if not model.buy then model.buyLabel = string.format(L("PB_BUY"), fmt(plan.expectedTotal)) end
  return model
end

function PurchasePanel.Build(frame)
  local section = CreateFrame("Frame", nil, frame)
  section:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 12, 12)
  section:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -12, 12)
  section:SetHeight(140)
  local title = W.Text(section, "GameFontNormal")
  title:SetPoint("TOPLEFT", section, "TOPLEFT", 0, 0)
  title:SetText(L("PB_TITLE"))
  local text = W.Text(section, "GameFontHighlightSmall")
  if text.SetWordWrap then text:SetWordWrap(true) end
  if text.SetJustifyV then text:SetJustifyV("TOP") end
  text:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
  text:SetPoint("RIGHT", section, "RIGHT", 0, 0)
  text:SetHeight(84)
  section.text = text
  section.quote = W.Button(section, L("PB_QUOTE"), 130, function() PurchasePanel.Primary() end)
  section.quote:SetPoint("BOTTOMLEFT", section, "BOTTOMLEFT", 0, 0)
  section.buy = W.Button(section, L("PB_BUY_IDLE"), 170, function() ns.app.purchases:Confirm() end, "primary")
  section.buy:SetPoint("LEFT", section.quote, "RIGHT", 6, 0)
  section.cancel = W.Button(section, L("BTN_CANCEL"), 80, function() ns.app.purchases:Cancel("user") end)
  section.cancel:SetPoint("LEFT", section.buy, "RIGHT", 6, 0)
  frame.purchase = section
  return section
end

local function view()
  local app = ns.app
  local settings = app.store:Settings()
  local current = app.purchases.current
  local paid
  if current and current.ledgerIndex then paid = app.store.db.ledger[current.ledgerIndex].cost end
  return {
    enabled = settings.assistedBuy == true, demo = ns.UI.Main.demoResults ~= nil, ahOpen = app.ah:IsOpen(),
    current = current, beginError = PurchasePanel.beginError, beginNeed = PurchasePanel.beginNeed,
    money = app.client:Money(), cap = settings.maxPurchase,
    quoteLeft = current and current.state == "quoted" and app.purchases.purchase:QuoteRemaining() or nil, paid = paid,
  }
end

function PurchasePanel.Update()
  local frame = ns.UI.Details.frame
  local section = frame and frame.purchase
  if not section then return end
  local model = PurchasePanel.Model(view())
  section.text:SetText(model.text)
  section.quote:SetText(model.quoteLabel)
  section.quote:SetEnabled(model.quote)
  section.buy:SetText(model.buyLabel)
  section.buy:SetEnabled(model.buy)
  section.cancel:SetEnabled(model.cancel)
end

-- First button: enables assisted purchases when off, otherwise step 1
-- (quote or locate). Never spends.
function PurchasePanel.Primary()
  local app = ns.app
  local settings = app.store:Settings()
  if not settings.assistedBuy then
    settings.assistedBuy = true
    if ns.UI.Details.current then PurchasePanel.Show(ns.UI.Details.current) end
    ns.UI.Main.RefreshTable()
    return
  end
  app.purchases:Prepare(true)
end

-- "Buy all" button: starts a batch, then becomes the spending button of
-- each prepared purchase (one click per purchase, as the game requires) and,
-- for a commodity, first the "Get price" button (the quote needs a click).
function PurchasePanel.BuildBatchButton(parent)
  return W.Button(parent, L("BATCH_IDLE"), 220, function() local b = ns.app.batch if b.ready then ns.app.purchases:Confirm() elseif b.active and b.needsClick then b:Quote() elseif not b.active then PurchasePanel.BatchStart() end end, "primary")
end

-- Label and enabled state of the batch button. Pure.
function PurchasePanel.BatchModel(batch, offers, cap, canStart)
  if batch.active then
    local total = #batch.queue
    if batch.ready then
      return string.format(L("BATCH_READY"), batch.index, total, fmt(batch.amount)), true
    end
    if batch.needsClick then
      local current = ns.app and ns.app.purchases.current
      local busy = current and current.reason == "busy"
      return string.format(L(busy and "BATCH_QUOTE_BUSY" or "BATCH_QUOTE"), batch.index, total), true
    end
    local current = ns.app and ns.app.purchases.current
    if current and current.state == "confirming" then
      return string.format(L("BATCH_BUYING"), batch.index, total), false
    end
    return string.format(L("BATCH_PREPARING"), batch.index, total), false
  end
  return string.format(L("BATCH_IDLE"), fmt(cap)), canStart and offers > 0
end

function PurchasePanel.UpdateBatchButton()
  local frame = ns.UI.Main.frame
  local button = frame and frame.batchButton
  if not button then return end
  local app = ns.app
  local Main = ns.UI.Main
  local offers = #ns.Services.Batch.Queue(Main.Visible(Main.Results(), Main.filters), app.opportunities.stale)
  local canStart = app.ah:IsOpen() and not app.scanner:IsActive() and not Main.demoResults
  local text, enabled = PurchasePanel.BatchModel(app.batch, offers, app.store:Settings().maxPurchase, canStart)
  button:SetText(text)
  button:SetEnabled(enabled)
end

function PurchasePanel.BatchStart()
  local app = ns.app
  local Main = ns.UI.Main
  local settings = app.store:Settings()
  if Main.demoResults then
    ns.Print(L("BATCH_REFUSED_demo"))
    return
  end
  settings.assistedBuy = true
  local list = Main.Visible(Main.Results(), Main.filters)
  local count = #ns.Services.Batch.Queue(list, app.opportunities.stale)
  local ok, reason = app.batch:Start(list, settings.maxPurchase)
  if ok then
    ns.Print(string.format(L("BATCH_START_CHAT"), count, fmt(settings.maxPurchase)))
  else
    ns.Print(L("BATCH_REFUSED_" .. tostring(reason)))
  end
  PurchasePanel.UpdateBatchButton()
end

-- Smallest amount a purchase of this opportunity can spend: one unit of a
-- commodity, or the cheapest whole auction. Pure.
function PurchasePanel.CheapestSpend(opportunity)
  local cheapest
  for _, lot in ipairs(opportunity.lots or {}) do
    local listing = lot.listing or {}
    local spend = (opportunity.commodity == true and Money.IsCopper(listing.unitPrice)) and listing.unitPrice or lot.cost
    if Money.IsCopper(spend) and (not cheapest or spend < cheapest) then cheapest = spend end
  end
  return cheapest
end

-- A new opportunity in the details window: plan it (spends nothing).
function PurchasePanel.Show(opportunity)
  local app = ns.app
  local settings = app.store:Settings()
  PurchasePanel.beginError, PurchasePanel.beginNeed = nil, nil
  if app.batch.active then
    -- The batch owns the purchase in progress: only show it.
    PurchasePanel.Update()
    return
  end
  local current = app.purchases.current
  local sameItem = current and current.plan.itemKey == opportunity.itemKey
  local busy = current and (current.state == "confirming" or current.state == "done" or current.state == "uncertain")
  if settings.assistedBuy and app.ah:IsOpen() and not ns.UI.Main.demoResults and not (sameItem and busy) then
    local started, reason = app.purchases:Begin(opportunity, settings.maxPurchase)
    if not started then
      PurchasePanel.beginError = reason
      PurchasePanel.beginNeed = PurchasePanel.CheapestSpend(opportunity)
    end
  end
  PurchasePanel.Update()
end

-- Rejections that mean the offer in the list no longer exists as shown.
-- A search the server never answered proves nothing about the offer
-- (live 70790: most searches went unanswered), so no_answer is not one.
PurchasePanel.STALE_REASONS = { lot_gone = true, price_up = true, unavailable = true, has_bid = true }

function PurchasePanel.Attach(app)
  app.bus:Subscribe("purchase.state", function(current)
    PurchasePanel.Update()
    if current and current.state == "done" then
      local plan = current.plan
      ns.Print(string.format(L("PB_DONE_CHAT"), plan.quantity, plan.name or plan.itemKey,
        fmt(app.store.db.ledger[current.ledgerIndex].cost)))
      app.opportunities:Consume(plan, current.auction)
      app:EvaluateChunked(nil, nil, { [plan.itemID] = true })
      ns.UI.Main.RefreshPanel("portfolio")
    elseif current and current.state == "uncertain" then
      ns.Print(L("PB_UNCERTAIN"))
    elseif current and current.state == "rejected" and PurchasePanel.STALE_REASONS[current.reason] then
      app.opportunities:MarkStale(current.plan.itemID)
      app:EvaluateChunked(nil, nil, { [current.plan.itemID] = true })
    elseif current and current.state == "rejected" and current.reason == "price_moved" then
      -- Priced again at the live lowest price (Purchases:BrowseFallback).
      app:EvaluateChunked(nil, nil, { [current.plan.itemID] = true })
    end
  end)
  app.bus:Subscribe("batch.state", function(batch)
    PurchasePanel.UpdateBatchButton()
    ns.UI.Main.RefreshTable()
    if not batch.active and batch.stopReason and batch.stopReason ~= "reported" and batch.kind == "materials"
      and not batch.reported then
      -- Materials of a recipe: nothing to sell to a merchant; the recipe page
      -- keeps showing the outcome (UI/Recipe.lua).
      ns.Print(string.format(L("RECIPE_DONE_CHAT"), batch.title or "?", batch.bought, fmt(batch.spent),
        L("BATCH_STOP_" .. batch.stopReason)))
      batch.reported = true
    elseif not batch.active and batch.stopReason and batch.stopReason ~= "reported" and not batch.reported then
      ns.Print(string.format(L("BATCH_DONE"), L("BATCH_STOP_" .. batch.stopReason), batch.bought, fmt(batch.spent),
        fmt(batch.expected), fmt(batch.expected - batch.spent)))
      batch.stopReason = "reported"
    end
  end)
  app.bus:Subscribe("vendor.check", function(report)
    local line = string.format(L("VC_REPORT"), fmt(report.gained), report.sold, fmt(report.expected))
    if report.match then
      line = line .. " " .. W.Color(string.format(L("VC_MATCH"), fmt(report.profit)), W.EMERALD)
      if report.verifiedNow then line = line .. " " .. L("VC_VERIFIED") end
    else
      line = line .. " " .. L("VC_MISMATCH")
    end
    ns.Print(line)
    app:EvaluateChunked()
    ns.UI.Main.RefreshPanel("portfolio")
  end)
end
