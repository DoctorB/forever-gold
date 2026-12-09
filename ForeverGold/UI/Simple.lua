-- Simple: the main page. One screen, no tabs:
--   gold now and the goal bar (settings goalCopper, goalLabel);
--   "Sell now"        items in the bags the AH pays well for (one auction per click);
--   "Buy and earn"    AH offers and recipes that pay off (buy: one purchase per click);
--   "Worth gathering" the best materials within the character's reach.
-- Everything else (history, settings, equipment, recipes to learn) is in the
-- advanced view (UI/Main.lua, "Advanced" button).
local _, ns = ...

local W = ns.UI.Widgets
local Money = ns.Economy.Money
ns.UI.Panels = ns.UI.Panels or {}
local Simple = {}
ns.UI.Panels.home = Simple

Simple.ROWS = 4 -- per section
Simple.ROW_HEIGHT = 22
Simple.SECTIONS = { "sell", "earn", "gather" }

local function L(key) return ns.L[key] or key end
local fmt = Money.Format

local function itemName(app, itemID, fallback)
  local info = itemID and app.items and app.items:Read(itemID)
  return (info and info.name) or fallback or ("#" .. tostring(itemID))
end

-- Same freshness line and sales hint as the advanced "Actions" screen.
function Simple.Freshness(app) return ns.UI.Panels.todo.Freshness(app) end
function Simple.SalesUnmeasured(app) return ns.UI.Panels.todo.SalesUnmeasured(app) end

-- Goal: { copper, label, have, fraction, missing } or nil.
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

-- Everything the page shows. Pure apart from the services' reads.
-- { sections = { sell = { rows, more, empty }, ... }, goal, money, potential }
-- row = { text, value, valueColor?, button?, enabled?, run?, tip }
function Simple.Model(app)
  local money = app.client:Money()
  local model = { money = money, goal = Simple.Goal(app, money), sections = {} }
  local todo = ns.UI.Panels.todo.Model(app)
  local sell, earn = { rows = {} }, { rows = {} }
  local potential = 0
  for _, action in ipairs(todo.actions) do
    local row = { text = action.text, value = (action.kind == "sell" and "" or "+") .. fmt(action.gain),
      button = action.button, enabled = action.enabled, run = action.run, tip = action.tip }
    if action.kind == "sell" then
      sell.rows[#sell.rows + 1] = row
      potential = potential + (action.gain or 0)
    else
      earn.rows[#earn.rows + 1] = row
    end
  end
  model.potential = potential
  local scanned = ns.UI.Main.LastScan(app) ~= nil
  sell.empty = L(scanned and "SIMPLE_SELL_NONE" or "SIMPLE_NO_PRICES")
  earn.empty = L(scanned and "SIMPLE_EARN_NONE" or "SIMPLE_NO_PRICES")
  local gather = { rows = {} }
  for _, row in ipairs(app:GatheringRows()) do
    if row.can then
      local how = L("SIMPLE_GATHER_SELL")
      if row.best == "smelt" then how = string.format(L("SIMPLE_GATHER_SMELT"), itemName(app, row.smeltInto)) end
      local tip = ns.UI.Panels.gather.Rows(app, { row })[1].tip
      gather.rows[#gather.rows + 1] = {
        text = itemName(app, row.itemID) .. "  " .. W.Color(how, row.best == "smelt" and W.EMERALD or W.MUTED),
        value = string.format(L("SIMPLE_EACH"), fmt(row.value)), valueColor = W.GOLD, tip = tip,
      }
    end
  end
  gather.empty = L(scanned and "SIMPLE_GATHER_NONE" or "SIMPLE_NO_PRICES")
  for name, section in pairs({ sell = sell, earn = earn, gather = gather }) do
    section.more = math.max(0, #section.rows - Simple.ROWS)
    while #section.rows > Simple.ROWS do table.remove(section.rows) end
    model.sections[name] = section
  end
  if not app.ah:IsOpen() and not scanned then model.hint = L("SIMPLE_OPEN_AH") end
  return model
end

-- Layout --------------------------------------------------------------------

local function showTip(owner, lines)
  if not lines or type(GameTooltip) ~= "table" then return end
  GameTooltip:SetOwner(owner, "ANCHOR_CURSOR")
  for index, line in ipairs(lines) do
    if index == 1 then GameTooltip:SetText(line) else GameTooltip:AddLine(line, 0.9, 0.9, 0.9, true) end
  end
  GameTooltip:Show()
end

local function hideTip() if type(GameTooltip) == "table" then GameTooltip:Hide() end end

local function newRow(panel)
  local row = CreateFrame("Frame", nil, panel)
  row:SetHeight(Simple.ROW_HEIGHT)
  row:EnableMouse(true)
  local highlight = row:CreateTexture(nil, "HIGHLIGHT")
  highlight:SetAllPoints()
  highlight:SetColorTexture(1, 0.82, 0.2, 0.08)
  row.text = W.Text(row, "GameFontHighlight")
  row.text:SetPoint("LEFT", row, "LEFT", 8, 0)
  row.value = W.Text(row, "GameFontNormal", "RIGHT")
  row.value:SetWidth(110)
  row.button = W.Button(row, "", 120, function() if row.item and row.item.run then row.item.run() Simple.RefreshNow() end end)
  row.button:SetPoint("RIGHT", row, "RIGHT", 0, 0)
  row.value:SetPoint("RIGHT", row, "RIGHT", -128, 0)
  row.text:SetPoint("RIGHT", row.value, "LEFT", -8, 0)
  row:SetScript("OnEnter", function() showTip(row, row.item and row.item.tip) end)
  row:SetScript("OnLeave", hideTip)
  return row
end

function Simple.Build(panel)
  panel.money = W.Text(panel, "GameFontNormalLarge")
  panel.money:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, 0)
  -- Goal bar right of the gold; a click on "Goal" edits it.
  panel.bar = CreateFrame("StatusBar", nil, panel)
  panel.bar:SetSize(260, 14)
  panel.bar:SetPoint("TOPLEFT", panel, "TOPLEFT", 200, -3)
  panel.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
  panel.bar:SetStatusBarColor(W.GOLD[1], W.GOLD[2], W.GOLD[3])
  panel.bar:SetMinMaxValues(0, 1)
  local back = panel.bar:CreateTexture(nil, "BACKGROUND")
  back:SetAllPoints()
  back:SetColorTexture(0, 0, 0, 0.5)
  panel.goalText = W.Text(panel, "GameFontHighlightSmall")
  panel.goalButton = W.Button(panel, L("SIMPLE_GOAL_BTN"), 90, function() Simple.EditGoal(panel) end)
  panel.goalButton:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -124, 0)
  panel.goalEdit = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  panel.goalEdit:SetSize(200, 20)
  panel.goalEdit:SetPoint("TOPLEFT", panel, "TOPLEFT", 206, 0)
  panel.goalEdit:SetAutoFocus(false)
  panel.goalEdit:SetScript("OnEnterPressed", function(box)
    if not Simple.SetGoal(ns.app, box:GetText()) then ns.Print(L("SIMPLE_GOAL_USAGE")) end
    box:ClearFocus()
    box:Hide()
    Simple.RefreshNow()
  end)
  panel.goalEdit:SetScript("OnEscapePressed", function(box) box:ClearFocus() box:Hide() end)
  panel.goalEdit:Hide()
  panel.fresh = W.Text(panel, "GameFontHighlightSmall")
  panel.fresh:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -26)
  panel.fresh:SetPoint("RIGHT", panel, "RIGHT", -150, 0)
  panel.scan = W.Button(panel, L("BTN_SCAN"), 140, function()
    ns.UI.Main.demoResults = nil
    ns.UI.Feedback.StartScan(ns.app)
    Simple.RefreshNow()
  end)
  panel.scan:SetPoint("TOPRIGHT", panel, "TOPRIGHT", 0, -22)
  panel.titles, panel.rows, panel.empty, panel.more = {}, {}, {}, {}
  for _, name in ipairs(Simple.SECTIONS) do
    local title = W.Text(panel, "GameFontNormal")
    title:SetText(L("SIMPLE_TITLE_" .. name))
    panel.titles[name] = title
    panel.rows[name] = {}
    for index = 1, Simple.ROWS do panel.rows[name][index] = newRow(panel) end
    panel.empty[name] = W.Text(panel, "GameFontDisable")
    panel.more[name] = W.Text(panel, "GameFontDisableSmall", "RIGHT")
  end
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
  panel.goalEdit:SetText(current)
  panel.goalEdit:Show()
  panel.goalEdit:SetFocus()
end

function Simple.RefreshNow() ns.UI.Main.RefreshPanel("home") end

-- The goal line: "56g 12s of 100g (Riding): 43g 88s to go".
function Simple.GoalText(model)
  local goal = model.goal
  if not goal then return L("SIMPLE_GOAL_NONE") end
  local name = goal.label and (" " .. goal.label) or ""
  if goal.missing == 0 then return string.format(L("SIMPLE_GOAL_DONE"), fmt(goal.copper), name) end
  local text = string.format(L("SIMPLE_GOAL_MISSING"), fmt(goal.copper), name, fmt(goal.missing))
  if (model.potential or 0) > 0 then text = text .. "  " .. string.format(L("SIMPLE_GOAL_BAGS"), fmt(model.potential)) end
  return text
end

function Simple.Refresh(panel)
  local app = ns.app
  local model = Simple.Model(app)
  panel.money:SetText(model.money and string.format(L("SIMPLE_MONEY"), fmt(model.money)) or "")
  if model.goal then
    panel.bar:SetValue(model.goal.fraction)
    panel.bar:Show()
  else
    panel.bar:Hide()
  end
  panel.goalText:SetText(Simple.GoalText(model))
  panel.goalText:ClearAllPoints()
  if model.goal then
    panel.goalText:SetPoint("LEFT", panel.bar, "RIGHT", 8, 0)
  else
    panel.goalText:SetPoint("TOPLEFT", panel, "TOPLEFT", 200, -3)
  end
  panel.goalText:SetPoint("RIGHT", panel.goalButton, "LEFT", -6, 0)
  panel.fresh:SetText(model.hint or Simple.Freshness(app))
  local wait = app.scanner:Wait() or 0
  local active = app.scanner:IsActive()
  panel.scan:SetEnabled(app.ah:IsOpen() and not active and wait <= 0)
  panel.scan:SetText(active and L("BTN_SCANNING")
    or (wait > 0 and string.format(L("BTN_SCAN_WAIT"), ns.UI.Main.Wait(wait))) or L("BTN_SCAN"))
  local top = -52
  for _, name in ipairs(Simple.SECTIONS) do
    local section = model.sections[name]
    local title = panel.titles[name]
    title:ClearAllPoints()
    title:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, top)
    top = top - 18
    local more = panel.more[name]
    more:ClearAllPoints()
    more:SetPoint("TOPRIGHT", panel, "TOPRIGHT", 0, top + 16)
    more:SetText(section.more > 0 and string.format(L("SIMPLE_MORE"), section.more) or "")
    local empty = panel.empty[name]
    empty:ClearAllPoints()
    empty:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, top - 4)
    if #section.rows == 0 then
      empty:SetText(section.empty)
      empty:Show()
      top = top - Simple.ROW_HEIGHT
    else
      empty:Hide()
    end
    for index, row in ipairs(panel.rows[name]) do
      local item = section.rows[index]
      row.item = item
      if item then
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, top)
        row:SetPoint("RIGHT", panel, "RIGHT", 0, 0)
        row.text:SetText(item.text)
        row.value:SetText(item.value or "")
        local color = item.valueColor or W.EMERALD
        row.value:SetTextColor(color[1], color[2], color[3])
        if item.button then
          row.button:SetText(item.button)
          row.button:SetEnabled(item.enabled ~= false)
          row.button:Show()
        else
          row.button:Hide()
        end
        row:Show()
        top = top - Simple.ROW_HEIGHT
      else
        row:Hide()
      end
    end
    top = top - 10
  end
end
