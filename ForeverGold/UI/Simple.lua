-- Simple: the main page, as in the design approved on 2026-12-09.
--   Goal card: gold now, the goal (settings goalCopper, goalLabel), a bar
--   and one sentence on what is missing.
--   At the AH: "What to do now", at most Simple.ROWS action cards (sell from
--   the bags, buy for a merchant, recipes that pay off), best gain first,
--   one button each; a line with what to gather.
--   Away from the AH: a card that sends the player to the AH and "While you
--   play, gather" with the best materials within reach.
-- History, full lists, equipment, settings: the gear button (UI/Main.lua).
local _, ns = ...

local W = ns.UI.Widgets
local Money = ns.Economy.Money
ns.UI.Panels = ns.UI.Panels or {}
local Simple = {}
ns.UI.Panels.home = Simple

Simple.ROWS = 3 -- action cards at the AH
Simple.GATHER_ROWS = 4 -- materials away from the AH
Simple.PAD = 18
Simple.CARD_HEIGHT = 54
Simple.CARD_GAP = 8
Simple.GATHER_HEIGHT = 44

local function L(key) return ns.L[key] or key end
local fmt = Money.FormatShort

local function itemName(app, itemID, fallback)
  local info = itemID and app.items and app.items:Read(itemID)
  return (info and info.name) or fallback or ("#" .. tostring(itemID))
end

-- Freshness line and sales hint of the advanced "Actions" screen.
function Simple.Freshness(app) return ns.UI.Panels.todo.Freshness(app) end
function Simple.SalesUnmeasured(app) return ns.UI.Panels.todo.SalesUnmeasured(app) end

-- Goal ------------------------------------------------------------------------

-- { copper, label, have, fraction, missing } or nil.
function Simple.Goal(app, money)
  local settings = app.store:Settings()
  local goal = settings.goalCopper
  if type(goal) ~= "number" or goal <= 0 then return nil end
  local have = money or 0
  return { copper = goal, label = settings.goalLabel, have = have, fraction = math.min(1, have / goal),
    missing = math.max(0, goal - have) }
end

-- "100", "100g", "100 Riding", "75g 50s Mount" -> copper, label or nil.
function Simple.ParseGoal(text)
  if type(text) ~= "string" then return nil end
  local gold, silver, rest = text:match("^%s*(%d+)%s*g?%s*(%d*)%s*s?%s*(.-)%s*$")
  gold = tonumber(gold)
  if not gold then return nil end
  local copper = gold * 10000 + (tonumber(silver) or 0) * 100
  if copper <= 0 then return nil end
  return copper, rest ~= "" and rest or nil
end

function Simple.SetGoal(app, text)
  local settings = app.store:Settings()
  if type(text) == "string" and text:match("^%s*$") then
    settings.goalCopper, settings.goalLabel = nil, nil
    return true
  end
  local copper, label = Simple.ParseGoal(text)
  if not copper then return false end
  -- Slash commands arrive lowercased: "riding" -> "Riding".
  settings.goalCopper, settings.goalLabel = copper, label and (label:gsub("^%l", string.upper)) or nil
  return true
end

-- The sentence under the bar.
function Simple.GoalText(model)
  local goal = model.goal
  if not goal then return L("SIMPLE_GOAL_NONE") end
  if goal.missing == 0 then return L("SIMPLE_GOAL_DONE") end
  local text = string.format(L("SIMPLE_GOAL_MISSING"), fmt(goal.missing))
  if (model.potential or 0) > 0 then text = text .. " " .. string.format(L("SIMPLE_GOAL_BAGS"), fmt(model.potential)) end
  return text
end

-- Model -----------------------------------------------------------------------

-- Action cards: { itemID, title, detail, gain, button, primary, enabled, run, tip }.
function Simple.Actions(app)
  local Home = ns.UI.Panels.todo
  local actions = {}
  local money = app.client:Money()
  local settings = app.store:Settings()
  -- Sell from the bags: one auction per click.
  local selling = app.selling
  local plan = selling.plan or selling:Plan()
  local blocked = selling:Blocked()
  for _, lot in ipairs(plan.lots) do
    local detail = lot.lowest and string.format(L("SIMPLE_SELL_DETAIL"), fmt(lot.unitPrice))
      or string.format(L("SIMPLE_SELL_DETAIL_ALONE"), fmt(lot.unitPrice))
    actions[#actions + 1] = {
      kind = "sell",
      itemID = lot.itemID, title = string.format(L("SIMPLE_SELL_TITLE"), lot.quantity, lot.name or itemName(app, lot.itemID)),
      detail = detail, gain = lot.expected or 0, primary = true,
      button = blocked == "scanning" and L("SIMPLE_BTN_SCANNING") or (blocked == "waiting" and L("SIMPLE_BTN_WAIT"))
        or L("SIMPLE_BTN_SELL"), enabled = blocked == nil,
      tip = { lot.name or "?", string.format(L("SELL_TIP_PRICE"), fmt(lot.unitPrice),
        lot.lowest and fmt(lot.lowest) or L("SELL_TIP_NO_LISTING")),
        string.format(L("SELL_TIP_GET"), fmt(lot.net), fmt(lot.deposit or 0), fmt(lot.merchant)) },
      run = Home.SellRun(selling, lot),
    }
  end
  -- Buy on the AH, sell to a merchant: the first click asks, the second buys.
  local results = app.opportunities.results
  if results and not results.demo then
    for _, opportunity in ipairs(ns.Services.Batch.Queue(results.list, app.opportunities.stale)) do
      local label, enabled, state = Home.BuyButton(app, opportunity, money)
      if state == "start" or state == "closed" then label = L("SIMPLE_BTN_BUY") end
      local tip = ns.UI.Main.RowTooltip(opportunity)
      actions[#actions + 1] = {
        kind = "buy", opportunity = opportunity,
        itemID = opportunity.itemID,
        title = string.format(L("SIMPLE_BUY_TITLE"), opportunity.quantity, opportunity.name or itemName(app, opportunity.itemID)),
        detail = string.format(L("SIMPLE_BUY_DETAIL"), fmt(opportunity.cost), fmt(opportunity.revenuePrudent or 0)),
        gain = opportunity.profit or 0, button = label, enabled = enabled, tip = tip,
        run = Home.BuyRun(app, opportunity, state, settings.maxPurchase),
      }
    end
  end
  -- Known recipes that pay off (details in the advanced Crafting tab).
  local crafting = results and not results.demo and (results.crafting or app.lastCrafting) or nil
  for _, row in ipairs(crafting and crafting.learned or {}) do
    local run = row.run
    if run and (run.profit or 0) > 0 and not run.overBudget then
      local made = itemName(app, row.outputItemID, row.name)
      -- Where the materials are, and one button when the AH has them all
      -- (UI/Recipe.lua, design approved 2026-12-10).
      local Recipe = ns.UI.Panels.recipe
      local detail, buyable = Recipe.Summary(app, row)
      -- The game refuses the add-on's purchases on this client build: the
      -- recipe page guides the player to the game's buy button instead.
      if app:QuoteBlocked() then buyable = false end
      local recipeID = row.recipeID
      actions[#actions + 1] = {
        kind = "craft", row = row,
        itemID = row.outputItemID,
        title = string.format(L("SIMPLE_CRAFT_TITLE"), run.crafts * (row.quantity or 1), made),
        detail = detail, primary = buyable and app.ah:IsOpen() and not app.batch.active,
        gain = run.profit, enabled = true,
        button = (buyable and app.ah:IsOpen() and not app.batch.active) and L("SIMPLE_BTN_MATERIALS") or L("SIMPLE_BTN_RECIPE"),
        tip = ns.UI.Panels.professions.Rows(app, { row })[1].tip,
        run = function()
          if buyable and app.ah:IsOpen() and not app.batch.active then
            local ok, reason = app:BuyMaterials(row)
            if not ok then ns.Print(L("RECIPE_REFUSED_" .. tostring(reason))) end
          end
          Recipe.Open(recipeID, "home")
        end,
      }
    end
  end
  table.sort(actions, function(a, b) return a.gain > b.gain end)
  return actions
end

-- Gathering rows within reach, then the next one out of reach.
function Simple.Gathering(app, limit)
  local rows, next = {}, nil
  for _, row in ipairs(app:GatheringRows()) do
    if row.can then
      if #rows < limit then rows[#rows + 1] = row end
    elseif not next then
      next = row
    end
  end
  if next and #rows < limit then rows[#rows + 1] = next end
  return rows
end

function Simple.Model(app)
  local money = app.client:Money()
  local atAH = app.ah:IsOpen()
  local model = { money = money, goal = Simple.Goal(app, money), atAH = atAH }
  local actions = Simple.Actions(app)
  local potential = 0
  for _, action in ipairs(actions) do potential = potential + (action.gain or 0) end
  model.potential = atAH and potential or 0
  model.more = math.max(0, #actions - Simple.ROWS)
  while #actions > Simple.ROWS do table.remove(actions) end
  model.actions = actions
  model.gather = Simple.Gathering(app, atAH and 3 or Simple.GATHER_ROWS)
  local scan = ns.UI.Main.LastScan(app)
  model.scanned = scan ~= nil
  model.age = scan and ns.UI.Main.Age(app.clock() - scan.t) or nil
  return model
end

-- Words for one gathering row: name, advice, advice color.
function Simple.GatherWords(app, row)
  local P = W.PALETTE
  if not row.can then
    local source = row.kind == "cloth" and string.format(L("SIMPLE_AT_LEVEL"), row.low)
      or string.format(L("SIMPLE_AT_SKILL"), L("GATHER_PROF_" .. row.kind), row.skill, row.missing)
    return itemName(app, row.itemID), source, P.dim
  end
  if row.best == "smelt" then return itemName(app, row.itemID), L("SIMPLE_SMELT"), P.green end
  if row.kind == "cloth" then return itemName(app, row.itemID), L("SIMPLE_FROM_HUMANOIDS"), P.muted end
  return itemName(app, row.itemID), L("SIMPLE_SELL_AS_IS"), P.muted
end

-- Layout ----------------------------------------------------------------------

local function showTip(owner, lines)
  if not lines or type(GameTooltip) ~= "table" then return end
  GameTooltip:SetOwner(owner, "ANCHOR_CURSOR")
  for index, line in ipairs(lines) do
    if index == 1 then GameTooltip:SetText(line) else GameTooltip:AddLine(line, 0.9, 0.9, 0.9, true) end
  end
  GameTooltip:Show()
end

local function hideTip() if type(GameTooltip) == "table" then GameTooltip:Hide() end end

local function card(parent)
  return W.Box(CreateFrame("Frame", nil, parent))
end

local function newAction(panel)
  local P = W.PALETTE
  local row = card(panel)
  row:SetHeight(Simple.CARD_HEIGHT)
  row:EnableMouse(true)
  row.icon = W.Icon(row, 32)
  row.icon:SetPoint("LEFT", row, "LEFT", 12, 0)
  local function click() if row.item and row.item.run then row.item.run() Simple.RefreshNow() end end
  row.button = W.FlatButton(row, "", 120, 30, "primary", click)
  row.button:SetPoint("RIGHT", row, "RIGHT", -12, 0)
  row.secondary = W.FlatButton(row, "", 120, 30, "secondary", click)
  row.secondary:SetPoint("RIGHT", row, "RIGHT", -12, 0)
  row.gain = W.Label(row, 14, P.green, "RIGHT")
  row.gain:SetWidth(90)
  row.gain:SetPoint("RIGHT", row, "RIGHT", -144, 0)
  row.title = W.Label(row, 13, P.text)
  row.title:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 12, -1)
  row.title:SetPoint("RIGHT", row.gain, "LEFT", -8, 0)
  row.detail = W.Label(row, 11, P.muted)
  row.detail:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 12, 1)
  row.detail:SetPoint("RIGHT", row.gain, "LEFT", -8, 0)
  row:SetScript("OnEnter", function() showTip(row, row.item and row.item.tip) end)
  row:SetScript("OnLeave", hideTip)
  return row
end

local function newGatherRow(panel)
  local P = W.PALETTE
  local row = CreateFrame("Frame", nil, panel)
  row:SetHeight(Simple.GATHER_HEIGHT)
  row:EnableMouse(true)
  row.icon = W.Icon(row, 28)
  row.icon:SetPoint("LEFT", row, "LEFT", 4, 0)
  row.price = W.Label(row, 13, P.gold, "RIGHT")
  row.price:SetWidth(120)
  row.price:SetPoint("RIGHT", row, "RIGHT", -4, 0)
  row.advice = W.Label(row, 11, P.muted)
  row.advice:SetWidth(170)
  row.advice:SetPoint("RIGHT", row.price, "LEFT", -12, 0)
  row.name = W.Label(row, 13, P.text)
  row.name:SetPoint("LEFT", row.icon, "RIGHT", 12, 0)
  row.name:SetPoint("RIGHT", row.advice, "LEFT", -8, 0)
  row.line = W.Rect(row, P.line)
  row.line:SetHeight(1)
  row.line:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
  row.line:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
  row:SetScript("OnEnter", function() showTip(row, row.tip) end)
  row:SetScript("OnLeave", hideTip)
  return row
end

local function buildGoal(panel)
  local P = W.PALETTE
  local goal = card(panel)
  goal:SetPoint("TOPLEFT", panel, "TOPLEFT", Simple.PAD, -Simple.PAD)
  goal:SetPoint("RIGHT", panel, "RIGHT", -Simple.PAD, 0)
  goal:SetHeight(116)
  panel.goal = goal
  goal.label = W.Label(goal, 11, P.muted)
  goal.label:SetPoint("TOPLEFT", goal, "TOPLEFT", 18, -16)
  goal.edit = W.FlatButton(goal, L("SIMPLE_GOAL_EDIT"), 90, 16, "link", function() Simple.EditGoal(panel) end)
  goal.edit:SetPoint("TOPRIGHT", goal, "TOPRIGHT", -18, -14)
  goal.input = W.Input(goal, 220, 22)
  goal.input:SetPoint("TOPLEFT", goal, "TOPLEFT", 24, -10)
  goal.input:SetAutoFocus(false)
  goal.input:SetScript("OnEnterPressed", function(box)
    if not Simple.SetGoal(ns.app, box:GetText()) then ns.Print(L("SIMPLE_GOAL_USAGE")) end
    box:ClearFocus()
    box:Hide()
    Simple.RefreshNow()
  end)
  goal.input:SetScript("OnEscapePressed", function(box) box:ClearFocus() box:Hide() Simple.RefreshNow() end)
  goal.input:Hide()
  goal.hint = W.Label(goal, 11, P.muted)
  goal.hint:SetPoint("LEFT", goal.input, "RIGHT", 10, 0)
  goal.money = W.Label(goal, 24, P.gold)
  goal.money:SetPoint("TOPLEFT", goal, "TOPLEFT", 18, -34)
  goal.target = W.Label(goal, 14, P.muted)
  goal.target:SetPoint("BOTTOMLEFT", goal.money, "BOTTOMRIGHT", 8, 2)
  goal.track = W.Rect(goal, P.track)
  goal.track:SetHeight(8)
  goal.track:SetPoint("TOPLEFT", goal, "TOPLEFT", 18, -72)
  goal.track:SetPoint("RIGHT", goal, "RIGHT", -18, 0)
  goal.fill = W.Rect(goal, P.gold, "OVERLAY")
  goal.fill:SetHeight(8)
  goal.fill:SetPoint("TOPLEFT", goal.track, "TOPLEFT", 0, 0)
  goal.line = W.Label(goal, 12, P.soft)
  goal.line:SetPoint("TOPLEFT", goal, "TOPLEFT", 18, -90)
  goal.line:SetPoint("RIGHT", goal, "RIGHT", -18, 0)
  -- The bar's length follows the card's width (known only after layout).
  goal:SetScript("OnSizeChanged", function(self, width) Simple.SizeFill(self, width) end)
  return goal
end

local function buildAH(panel, goal)
  local P = W.PALETTE
  panel.heading = W.Label(panel, 14, P.text)
  panel.heading:SetPoint("TOPLEFT", goal, "BOTTOMLEFT", 0, -16)
  panel.heading:SetText(L("SIMPLE_NOW_TITLE"))
  panel.fresh = W.Label(panel, 11, P.muted, "RIGHT")
  panel.fresh:SetPoint("TOPRIGHT", goal, "BOTTOMRIGHT", 0, -18)
  panel.scan = W.FlatButton(panel, L("SIMPLE_BTN_SCAN"), 120, 22, "secondary", function()
    ns.UI.Main.demoResults = nil
    ns.UI.Feedback.StartScan(ns.app)
    Simple.RefreshNow()
  end)
  panel.scan:SetPoint("TOPRIGHT", goal, "BOTTOMRIGHT", 0, -12)
  panel.cards = {}
  for index = 1, Simple.ROWS do
    local row = newAction(panel)
    row:SetPoint("TOPLEFT", goal, "BOTTOMLEFT", 0, -42 - (index - 1) * (Simple.CARD_HEIGHT + Simple.CARD_GAP))
    row:SetPoint("RIGHT", goal, "RIGHT", 0, 0)
    panel.cards[index] = row
  end
  panel.empty = card(panel)
  panel.empty:SetPoint("TOPLEFT", goal, "BOTTOMLEFT", 0, -42)
  panel.empty:SetPoint("RIGHT", goal, "RIGHT", 0, 0)
  panel.empty:SetHeight(Simple.CARD_HEIGHT)
  panel.empty.text = W.Label(panel.empty, 12, P.muted)
  panel.empty.text:SetPoint("LEFT", panel.empty, "LEFT", 16, 0)
  panel.empty.text:SetPoint("RIGHT", panel.empty, "RIGHT", -16, 0)
  panel.more = W.FlatButton(panel, "", 200, 18, "link", function() ns.UI.Main.SetAdvanced(true, "todo") end)
  panel.tip = W.Box(CreateFrame("Frame", nil, panel), { 0.09, 0.098, 0.114 }, P.border)
  panel.tip:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", Simple.PAD, 16)
  panel.tip:SetPoint("RIGHT", panel, "RIGHT", -Simple.PAD, 0)
  panel.tip:SetHeight(40)
  panel.tip.text = W.Label(panel.tip, 12, P.soft)
  panel.tip.text:SetPoint("LEFT", panel.tip, "LEFT", 14, 0)
  panel.tip.text:SetPoint("RIGHT", panel.tip, "RIGHT", -14, 0)
end

local function buildAway(panel, goal)
  local P = W.PALETTE
  panel.away = card(panel)
  panel.away:SetPoint("TOPLEFT", goal, "BOTTOMLEFT", 0, -16)
  panel.away:SetPoint("RIGHT", goal, "RIGHT", 0, 0)
  panel.away:SetHeight(64)
  panel.away.title = W.Label(panel.away, 13, P.text)
  panel.away.title:SetPoint("TOPLEFT", panel.away, "TOPLEFT", 18, -15)
  panel.away.title:SetText(L("SIMPLE_GO_AH"))
  panel.away.detail = W.Label(panel.away, 11, P.muted)
  panel.away.detail:SetPoint("TOPLEFT", panel.away.title, "BOTTOMLEFT", 0, -5)
  panel.away.detail:SetPoint("RIGHT", panel.away, "RIGHT", -18, 0)
  panel.gatherTitle = W.Label(panel, 14, P.text)
  panel.gatherTitle:SetPoint("TOPLEFT", panel.away, "BOTTOMLEFT", 0, -18)
  panel.gatherTitle:SetText(L("SIMPLE_GATHER_TITLE"))
  panel.gather = {}
  for index = 1, Simple.GATHER_ROWS do
    local row = newGatherRow(panel)
    row:SetPoint("TOPLEFT", panel.gatherTitle, "BOTTOMLEFT", 0, -6 - (index - 1) * Simple.GATHER_HEIGHT)
    row:SetPoint("RIGHT", goal, "RIGHT", 0, 0)
    panel.gather[index] = row
  end
  panel.gatherEmpty = W.Label(panel, 12, P.muted)
  panel.gatherEmpty:SetPoint("TOPLEFT", panel.gatherTitle, "BOTTOMLEFT", 0, -12)
end

function Simple.Build(panel)
  local goal = buildGoal(panel)
  buildAH(panel, goal)
  buildAway(panel, goal)
  if ns.app and ns.app.bus then
    local function refresh() ns.UI.Main.RefreshPanel("home") end
    for _, topic in ipairs({ "crafting.updated", "selling.updated", "purchase.state", "batch.state",
      "opportunities.updated" }) do
      ns.app.bus:Subscribe(topic, refresh)
    end
  end
end

function Simple.EditGoal(panel)
  local settings = ns.app.store:Settings()
  local current = ""
  if settings.goalCopper then
    current = tostring(math.floor(settings.goalCopper / 10000)) .. (settings.goalLabel and (" " .. settings.goalLabel) or "")
  end
  local goal = panel.goal
  goal.label:Hide()
  goal.edit:Hide()
  goal.input:SetText(current)
  goal.input:Show()
  goal.hint:SetText(L("SIMPLE_GOAL_HINT"))
  goal.hint:Show()
  goal.input:SetFocus()
end

function Simple.RefreshNow() ns.UI.Main.RefreshPanel("home") end

function Simple.SizeFill(goal, width)
  local inner = (width or 0) - 36
  if inner > 0 then goal.fill:SetWidth(math.max(1, inner * (goal.fraction or 0))) end
end

local function show(region, on) if on then region:Show() else region:Hide() end end

local function refreshGoal(panel, model)
  local goal = panel.goal
  local data = model.goal
  local editing = goal.input:IsShown()
  show(goal.label, not editing)
  show(goal.edit, not editing)
  show(goal.hint, editing)
  if data then
    goal.label:SetText(data.label and string.format(L("SIMPLE_GOAL_LABEL"), data.label:upper()) or L("SIMPLE_GOAL_LABEL_PLAIN"))
    goal.edit:SetLabel(L("SIMPLE_GOAL_EDIT"))
    goal.target:SetText(string.format(L("SIMPLE_GOAL_OF"), fmt(data.copper)))
    goal.target:Show()
    goal.track:Show()
    goal.fraction = data.fraction
    Simple.SizeFill(goal, goal:GetWidth())
    show(goal.fill, data.fraction > 0)
  else
    goal.label:SetText(L("SIMPLE_YOUR_GOLD"))
    goal.edit:SetLabel(L("SIMPLE_GOAL_SET"))
    goal.target:Hide()
    goal.track:Hide()
    goal.fill:Hide()
  end
  goal.money:SetText(model.money and fmt(model.money) or "-")
  goal.line:SetText(Simple.GoalText(model))
end

local function refreshAH(panel, model, app)
  local P = W.PALETTE
  local scanning = ns.UI.Main.progress or (app.scanner and app.scanner:IsActive())
  local kind = app.autoScan and app.autoScan:Status()
  local canScan = not scanning and (app.scanner:Wait() or 0) <= 0 and kind == "off"
  show(panel.scan, canScan)
  if scanning then
    panel.fresh:SetText(Simple.Freshness(app))
  elseif model.age then
    panel.fresh:SetText(string.format(L("SIMPLE_PRICES_AGE"), model.age))
  else
    panel.fresh:SetText(L("SIMPLE_PRICES_NONE"))
  end
  show(panel.fresh, not canScan)
  for index, row in ipairs(panel.cards) do
    local item = model.actions[index]
    row.item = item
    if item then
      row.icon:SetItem(item.itemID and app.client:ItemIcon(item.itemID))
      row.title:SetText(item.title)
      row.detail:SetText(item.detail or "")
      row.gain:SetText("+" .. fmt(item.gain))
      local button = item.primary and row.button or row.secondary
      show(row.button, item.primary)
      show(row.secondary, not item.primary)
      button:SetLabel(item.button)
      button:SetActive(item.enabled ~= false)
      row:Show()
    else
      row:Hide()
    end
  end
  local none = #model.actions == 0
  show(panel.empty, none)
  if none then
    panel.empty.text:SetText(L(scanning and "SIMPLE_READING" or (model.scanned and "SIMPLE_NOTHING" or "SIMPLE_NO_PRICES")))
  end
  local shown = math.max(#model.actions, 1)
  panel.more:ClearAllPoints()
  panel.more:SetPoint("TOPRIGHT", panel.goal, "BOTTOMRIGHT", 0, -42 - shown * (Simple.CARD_HEIGHT + Simple.CARD_GAP) + 2)
  panel.more:SetLabel(model.more > 0 and string.format(L("SIMPLE_MORE"), model.more) or "")
  show(panel.more, model.more > 0)
  local parts = {}
  for _, row in ipairs(model.gather) do
    if row.can then
      local name = Simple.GatherWords(app, row)
      parts[#parts + 1] = W.Color(name, P.text) .. " " .. (row.best == "smelt" and (L("SIMPLE_TIP_SMELT") .. " ") or "")
        .. fmt(row.value)
    end
  end
  show(panel.tip, #parts > 0)
  panel.tip.text:SetText(string.format(L("SIMPLE_TIP_LINE"), table.concat(parts, "  ·  ")))
end

local function refreshAway(panel, model, app)
  local P = W.PALETTE
  panel.away.detail:SetText(model.age and string.format(L("SIMPLE_GO_AH_DETAIL"), model.age) or L("SIMPLE_GO_AH_FIRST"))
  for index, row in ipairs(panel.gather) do
    local data = model.gather[index]
    if data then
      local name, advice, color = Simple.GatherWords(app, data)
      row.icon:SetItem(app.client:ItemIcon(data.itemID))
      row.name:SetText(name)
      row.advice:SetText(advice)
      row.advice:SetTextColor(color[1], color[2], color[3])
      row.price:SetText(string.format(L("SIMPLE_EACH"), fmt(data.value)))
      local text, price = data.can and P.text or P.dim, data.can and P.gold or P.dim
      row.name:SetTextColor(text[1], text[2], text[3])
      row.price:SetTextColor(price[1], price[2], price[3])
      row.tip = ns.UI.Panels.gather.Rows(app, { data })[1].tip
      show(row.line, index < #model.gather)
      row:Show()
    else
      row:Hide()
    end
  end
  show(panel.gatherEmpty, #model.gather == 0)
  panel.gatherEmpty:SetText(L("SIMPLE_GATHER_NONE"))
end

function Simple.Refresh(panel)
  local app = ns.app
  local model = Simple.Model(app)
  panel.model = model
  refreshGoal(panel, model)
  local atAH = model.atAH
  for _, region in ipairs({ panel.heading, panel.fresh, panel.scan, panel.empty, panel.more, panel.tip }) do
    show(region, atAH and region:IsShown())
  end
  for _, row in ipairs(panel.cards) do if not atAH then row:Hide() end end
  show(panel.heading, atAH)
  show(panel.away, not atAH)
  show(panel.gatherTitle, not atAH)
  if atAH then
    for _, row in ipairs(panel.gather) do row:Hide() end
    panel.gatherEmpty:Hide()
    refreshAH(panel, model, app)
  else
    refreshAway(panel, model, app)
  end
end
