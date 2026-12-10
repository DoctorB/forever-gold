-- Dock: the compact panel beside the game's auction house window (design
-- approved 2026-12-10, canvas "Forever Gold – pannello accanto all'asta").
-- It opens and closes with the AH window and only leans on it (anchored to
-- its right edge, parented to UIParent): nothing of the game's window is
-- changed, so the player's own purchases stay clean.
--   Normal: goal, price age, the three best actions of the main page, the
--   shopping list of the materials missing for the recipe actions.
--   Shopping: one material at a time ("Set 6 and buy Coarse Stone"); its
--   exact name is searched in the AH window; when the bags hold enough, the
--   next one is searched by itself.
-- The add-on never buys from here: the game refuses add-on purchases of
-- commodities (2026-12-10, build 71346); the player buys with the game's
-- own button.
local _, ns = ...

local W = ns.UI.Widgets
local Money = ns.Economy.Money
local Dock = { shop = nil }
ns.UI.Dock = Dock

Dock.WIDTH = 340
Dock.HEIGHT = 560
Dock.ACTIONS = 3
Dock.LIST = 5
Dock.RECIPES = 2 -- recipe actions whose materials make the shopping list

local function L(key) return ns.L[key] or key end
local fmt = Money.FormatShort

local function itemName(app, itemID, fallback)
  local info = itemID and app.items and app.items:Read(itemID)
  return (info and info.name) or fallback or ("#" .. tostring(itemID))
end

-- Model ------------------------------------------------------------------------

-- Materials of the given crafting rows, merged by item, bags read now:
-- { { itemID, need, have, unit, recipes = { names } } } in recipe order.
-- Only materials from the AH or already in the bags (merchant and crafted
-- ones are on the recipe page).
function Dock.Materials(app, rows)
  local list, byItem = {}, {}
  for _, row in ipairs(rows or {}) do
    local run = row.run or {}
    for _, material in ipairs(run.materials or {}) do
      if material.source == "ah" or material.source == "bags" then
        local entry = byItem[material.itemID]
        if not entry then
          entry = { itemID = material.itemID, need = 0, recipes = {} }
          byItem[material.itemID] = entry
          list[#list + 1] = entry
        end
        entry.need = entry.need + material.need
        if material.source == "ah" and material.missing > 0 and not entry.unit then
          entry.unit = Money.DivCeil(material.cost or 0, material.missing)
        end
        entry.recipes[#entry.recipes + 1] = itemName(app, row.outputItemID, row.name)
      end
    end
  end
  for _, entry in ipairs(list) do entry.have = math.min(entry.need, app:BagCount(entry.itemID)) end
  return list
end

-- Recipe rows behind the main page's recipe actions (at most Dock.RECIPES).
function Dock.RecipeRows(actions)
  local rows = {}
  for _, action in ipairs(actions or {}) do
    if action.kind == "craft" and action.row and #rows < Dock.RECIPES then rows[#rows + 1] = action.row end
  end
  return rows
end

-- Starts shopping for these recipe rows (spends nothing).
function Dock.StartShopping(rows)
  Dock.shop = { rows = rows, skipped = {}, searched = nil }
end

function Dock.StopShopping() Dock.shop = nil end

-- The material to buy now: the first one short in the bags and not skipped.
function Dock.Current(materials, skipped)
  for _, entry in ipairs(materials) do
    if entry.have < entry.need and not (skipped and skipped[entry.itemID]) then return entry end
  end
  return nil
end

-- What an action button does in the dock. Pure apart from reads.
local function dockAction(app, action)
  local copy = {}
  for key, value in pairs(action) do copy[key] = value end
  if action.kind == "craft" then
    copy.button, copy.primary = L("DOCK_BTN_SHOP"), false
    copy.run = function() Dock.StartShopping({ action.row }) end
    local missing = 0
    for _, material in ipairs(action.row.run and action.row.run.materials or {}) do
      if material.source == "ah" and material.missing > 0 then missing = missing + 1 end
    end
    copy.detail = missing > 0 and string.format(L("DOCK_CRAFT_DETAIL"), fmt(action.gain or 0), missing)
      or ("+" .. fmt(action.gain or 0))
  elseif action.kind == "buy" and app:QuoteBlocked() then
    -- The game refuses add-on purchases: search it for the player.
    copy.button, copy.primary = L("DOCK_BTN_SEARCH"), false
    copy.run = function() app:SearchMaterial(action.itemID) end
  end
  return copy
end

function Dock.Model(app)
  local money = app.client:Money()
  local model = { goal = ns.UI.Panels.home.Goal(app, money), money = money }
  local scan = ns.UI.Main.LastScan(app)
  local parts = { scan and string.format(L("SIMPLE_PRICES_AGE"), ns.UI.Main.Age(app.clock() - scan.t))
    or L("SIMPLE_PRICES_NONE") }
  local kind, seconds
  if app.autoScan then kind, seconds = app.autoScan:Status() end
  if kind == "waiting" then
    parts[#parts + 1] = string.format(L("DOCK_NEXT_SCAN"), ns.UI.Main.Wait(seconds or 0))
  elseif kind == "scanning" then
    parts[#parts + 1] = L("DOCK_SCANNING")
  end
  model.fresh = table.concat(parts, "  ·  ")
  local actions = ns.UI.Panels.home.Actions(app)
  local shop = Dock.shop
  if shop then
    model.mode = "shop"
    local materials = Dock.Materials(app, shop.rows)
    local done, total = 0, #materials
    for _, entry in ipairs(materials) do if entry.have >= entry.need then done = done + 1 end end
    local names = {}
    for _, row in ipairs(shop.rows) do
      local run = row.run or {}
      names[#names + 1] = string.format("%d %s", (run.crafts or 1) * (row.quantity or 1),
        itemName(app, row.outputItemID, row.name))
    end
    model.title = string.format(L("DOCK_SHOP_TITLE"), table.concat(names, ", "))
    model.progress, model.done, model.total = total > 0 and done / total or 1, done, total
    model.list = materials
    local current = Dock.Current(materials, shop.skipped)
    model.current = current
    if current then
      model.now = string.format(L("DOCK_NOW_SET"), current.need - current.have)
      model.nowItem = string.format(L("DOCK_NOW_ITEM"), itemName(app, current.itemID))
      model.nowDetail = string.format(L("DOCK_NOW_DETAIL"), current.unit and fmt(current.unit) or "?", current.have)
      model.note = L("DOCK_SHOP_NOTE")
    else
      local row = shop.rows[1] or {}
      model.now = L("DOCK_DONE")
      model.nowItem = string.format(L("DOCK_DONE_ITEM"), row.profession or "?")
      model.nowDetail = ""
      model.note = ""
    end
    return model
  end
  model.mode = "normal"
  model.actions = {}
  for index = 1, math.min(Dock.ACTIONS, #actions) do model.actions[index] = dockAction(app, actions[index]) end
  local rows = Dock.RecipeRows(actions)
  model.rows = rows
  model.list = Dock.Materials(app, rows)
  local toBuy, spend = 0, 0
  for _, entry in ipairs(model.list) do
    if entry.have < entry.need then
      toBuy = toBuy + 1
      spend = spend + (entry.unit or 0) * (entry.need - entry.have)
    end
  end
  model.listSummary = #model.list > 0 and string.format(L("DOCK_LIST_SUMMARY"), toBuy, fmt(spend)) or L("DOCK_LIST_EMPTY")
  if #model.list > Dock.LIST then
    model.listSummary = model.listSummary .. "  " .. string.format(L("DOCK_LIST_MORE"), #model.list - Dock.LIST)
  end
  model.canShop = toBuy > 0
  return model
end

-- Frame --------------------------------------------------------------------------

local function ahFrame()
  local env = ns.app and ns.app.client and ns.app.client.env
  local frame = env and env.AuctionHouseFrame
  return type(frame) == "table" and frame or nil
end

local function showTip(owner, lines)
  if not lines or type(GameTooltip) ~= "table" then return end
  GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
  for index, line in ipairs(lines) do
    if index == 1 then GameTooltip:SetText(line) else GameTooltip:AddLine(line, 0.9, 0.9, 0.9, true) end
  end
  GameTooltip:Show()
end

local function hideTip() if type(GameTooltip) == "table" then GameTooltip:Hide() end end

local function show(region, on) if on then region:Show() else region:Hide() end end

local function newAction(parent)
  local P = W.PALETTE
  local row = W.Box(CreateFrame("Frame", nil, parent))
  row:SetHeight(46)
  row:EnableMouse(true)
  row.icon = W.Icon(row, 28)
  row.icon:SetPoint("LEFT", row, "LEFT", 8, 0)
  row.button = W.FlatButton(row, "", 92, 28, "primary", function()
    if row.item and row.item.run then row.item.run() end
    Dock.Refresh()
  end)
  row.button:SetPoint("RIGHT", row, "RIGHT", -8, 0)
  row.secondary = W.FlatButton(row, "", 92, 28, "secondary", function()
    if row.item and row.item.run then row.item.run() end
    Dock.Refresh()
  end)
  row.secondary:SetPoint("RIGHT", row, "RIGHT", -8, 0)
  row.title = W.Label(row, 12, P.text)
  row.title:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 8, 0)
  row.title:SetPoint("RIGHT", row.button, "LEFT", -6, 0)
  row.detail = W.Label(row, 11, P.green)
  row.detail:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 8, 0)
  row.detail:SetPoint("RIGHT", row.button, "LEFT", -6, 0)
  row:SetScript("OnEnter", function() showTip(row, row.item and row.item.tip) end)
  row:SetScript("OnLeave", hideTip)
  return row
end

local function newListRow(parent)
  local P = W.PALETTE
  local row = CreateFrame("Frame", nil, parent)
  row:SetHeight(30)
  row.line = W.Rect(row, P.line)
  row.line:SetHeight(1)
  row.line:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
  row.line:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
  row.search = W.FlatButton(row, L("DOCK_BTN_SEARCH"), 64, 22, "secondary", function()
    if row.itemID and ns.app then ns.app:SearchMaterial(row.itemID) end
  end)
  row.search:SetPoint("RIGHT", row, "RIGHT", 0, 0)
  row.count = W.Label(row, 12, P.text, "RIGHT")
  row.count:SetWidth(54)
  row.count:SetPoint("RIGHT", row.search, "LEFT", -8, 0)
  row.name = W.Label(row, 12, P.text)
  row.name:SetPoint("LEFT", row, "LEFT", 0, 0)
  row.name:SetPoint("RIGHT", row.count, "LEFT", -6, 0)
  return row
end

function Dock.Ensure()
  if Dock.frame then return Dock.frame end
  local P = W.PALETTE
  local frame = W.Box(CreateFrame("Frame", nil, UIParent), P.window, P.border)
  Dock.frame = frame
  frame:Hide()
  frame:SetSize(Dock.WIDTH, Dock.HEIGHT)
  frame:SetFrameStrata("HIGH")
  frame:EnableMouse(true)

  local coin = frame:CreateTexture(nil, "ARTWORK")
  coin:SetSize(18, 18)
  coin:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -11)
  coin:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
  coin:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  frame.title = W.Label(frame, 14, P.gold)
  frame.title:SetPoint("LEFT", coin, "RIGHT", 8, 0)
  frame.title:SetText("Forever Gold")
  frame.collapse = W.FlatButton(frame, ">", 26, 26, "secondary", function() Dock.SetCollapsed(true) end)
  frame.collapse:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -7)
  frame.gear = W.FlatButton(frame, "", 26, 26, "secondary", function()
    ns.UI.Main.Open()
    ns.UI.Main.SetAdvanced(true)
  end)
  frame.gear:SetPoint("RIGHT", frame.collapse, "LEFT", -6, 0)
  local gear = frame.gear:CreateTexture(nil, "ARTWORK")
  gear:SetSize(16, 16)
  gear:SetPoint("CENTER")
  gear:SetTexture("Interface\\Icons\\Trade_Engineering")
  gear:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  frame.stop = W.FlatButton(frame, L("DOCK_BTN_STOP"), 110, 26, "secondary", function()
    Dock.StopShopping()
    Dock.Refresh()
  end)
  frame.stop:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -7)
  local rule = W.Rect(frame, P.line)
  rule:SetHeight(1)
  rule:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -40)
  rule:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -40)

  -- Normal view.
  local normal = CreateFrame("Frame", nil, frame)
  normal:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -48)
  normal:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -12, 12)
  frame.normal = normal
  normal.goal = W.Label(normal, 11, P.muted)
  normal.goal:SetPoint("TOPLEFT", normal, "TOPLEFT", 0, 0)
  normal.money = W.Label(normal, 13, P.gold, "RIGHT")
  normal.money:SetPoint("TOPRIGHT", normal, "TOPRIGHT", 0, 0)
  normal.track = W.Rect(normal, P.track)
  normal.track:SetHeight(6)
  normal.track:SetPoint("TOPLEFT", normal, "TOPLEFT", 0, -20)
  normal.track:SetPoint("RIGHT", normal, "RIGHT", 0, 0)
  normal.fill = W.Rect(normal, P.gold, "OVERLAY")
  normal.fill:SetHeight(6)
  normal.fill:SetPoint("TOPLEFT", normal.track, "TOPLEFT", 0, 0)
  normal.fresh = W.Label(normal, 11, P.muted)
  normal.fresh:SetPoint("TOPLEFT", normal, "TOPLEFT", 0, -34)
  normal.fresh:SetPoint("RIGHT", normal, "RIGHT", 0, 0)
  normal.nowTitle = W.Label(normal, 12, P.soft)
  normal.nowTitle:SetPoint("TOPLEFT", normal, "TOPLEFT", 0, -60)
  normal.nowTitle:SetText(L("SIMPLE_NOW_TITLE"))
  normal.cards = {}
  for index = 1, Dock.ACTIONS do
    local card = newAction(normal)
    card:SetPoint("TOPLEFT", normal, "TOPLEFT", 0, -80 - (index - 1) * 52)
    card:SetPoint("RIGHT", normal, "RIGHT", 0, 0)
    normal.cards[index] = card
  end
  normal.empty = W.Label(normal, 11, P.muted)
  normal.empty:SetPoint("TOPLEFT", normal, "TOPLEFT", 0, -84)
  normal.empty:SetPoint("RIGHT", normal, "RIGHT", 0, 0)
  normal.listTitle = W.Label(normal, 12, P.soft)
  normal.listTitle:SetPoint("TOPLEFT", normal, "TOPLEFT", 0, -244)
  normal.listTitle:SetText(L("DOCK_LIST_TITLE"))
  normal.listSummary = W.Label(normal, 11, P.muted, "RIGHT")
  normal.listSummary:SetPoint("TOPRIGHT", normal, "TOPRIGHT", 0, -245)
  normal.rows = {}
  for index = 1, Dock.LIST do
    local row = newListRow(normal)
    row:SetPoint("TOPLEFT", normal, "TOPLEFT", 0, -264 - (index - 1) * 30)
    row:SetPoint("RIGHT", normal, "RIGHT", 0, 0)
    normal.rows[index] = row
  end
  normal.start = W.FlatButton(normal, L("DOCK_BTN_START"), 316, 34, "primary", function()
    local model = Dock.model
    if model and model.rows and #model.rows > 0 then Dock.StartShopping(model.rows) end
    Dock.Refresh()
  end)
  normal.start:SetPoint("BOTTOMLEFT", normal, "BOTTOMLEFT", 0, 0)
  normal.start:SetPoint("RIGHT", normal, "RIGHT", 0, 0)

  -- Shopping view.
  local shopping = CreateFrame("Frame", nil, frame)
  shopping:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -48)
  shopping:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -12, 12)
  frame.shopping = shopping
  shopping.title = W.Label(shopping, 13, P.text)
  shopping.title:SetPoint("TOPLEFT", shopping, "TOPLEFT", 0, 0)
  shopping.title:SetPoint("RIGHT", shopping, "RIGHT", 0, 0)
  shopping.track = W.Rect(shopping, P.track)
  shopping.track:SetHeight(6)
  shopping.track:SetPoint("TOPLEFT", shopping, "TOPLEFT", 0, -22)
  shopping.track:SetPoint("RIGHT", shopping, "RIGHT", -50, 0)
  shopping.fill = W.Rect(shopping, P.gold, "OVERLAY")
  shopping.fill:SetHeight(6)
  shopping.fill:SetPoint("TOPLEFT", shopping.track, "TOPLEFT", 0, 0)
  shopping.count = W.Label(shopping, 11, P.muted, "RIGHT")
  shopping.count:SetPoint("TOPRIGHT", shopping, "TOPRIGHT", 0, -18)
  local now = W.Box(CreateFrame("Frame", nil, shopping), { 0.122, 0.102, 0.055 }, { 0.42, 0.33, 0.125 })
  now:SetPoint("TOPLEFT", shopping, "TOPLEFT", 0, -40)
  now:SetPoint("RIGHT", shopping, "RIGHT", 0, 0)
  now:SetHeight(104)
  shopping.now = now
  now.label = W.Label(now, 10, P.gold)
  now.label:SetPoint("TOPLEFT", now, "TOPLEFT", 14, -12)
  now.label:SetText(L("DOCK_NOW"))
  now.big = W.Label(now, 22, P.text)
  now.big:SetPoint("TOPLEFT", now, "TOPLEFT", 14, -28)
  now.item = W.Label(now, 13, P.soft)
  now.item:SetPoint("TOPLEFT", now, "TOPLEFT", 14, -58)
  now.item:SetPoint("RIGHT", now, "RIGHT", -14, 0)
  now.detail = W.Label(now, 11, P.muted)
  now.detail:SetPoint("TOPLEFT", now, "TOPLEFT", 14, -80)
  now.detail:SetPoint("RIGHT", now, "RIGHT", -14, 0)
  shopping.rows = {}
  for index = 1, Dock.LIST do
    local row = CreateFrame("Frame", nil, shopping)
    row:SetHeight(28)
    row:SetPoint("TOPLEFT", shopping, "TOPLEFT", 0, -156 - (index - 1) * 28)
    row:SetPoint("RIGHT", shopping, "RIGHT", 0, 0)
    row.line = W.Rect(row, P.line)
    row.line:SetHeight(1)
    row.line:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
    row.line:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
    row.name = W.Label(row, 12, P.text)
    row.name:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.count = W.Label(row, 12, P.text, "RIGHT")
    row.count:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    shopping.rows[index] = row
  end
  shopping.note = W.Label(shopping, 11, P.muted)
  shopping.note:SetPoint("BOTTOMLEFT", shopping, "BOTTOMLEFT", 0, 44)
  shopping.note:SetPoint("RIGHT", shopping, "RIGHT", 0, 0)
  if shopping.note.SetWordWrap then shopping.note:SetWordWrap(true) end
  shopping.again = W.FlatButton(shopping, L("DOCK_BTN_AGAIN"), 152, 32, "secondary", function()
    local model = Dock.model
    if model and model.current and ns.app then ns.app:SearchMaterial(model.current.itemID) end
  end)
  shopping.again:SetPoint("BOTTOMLEFT", shopping, "BOTTOMLEFT", 0, 0)
  shopping.skip = W.FlatButton(shopping, L("DOCK_BTN_SKIP"), 152, 32, "secondary", function()
    local model = Dock.model
    if model and model.current and Dock.shop then Dock.shop.skipped[model.current.itemID] = true end
    Dock.Refresh()
  end)
  shopping.skip:SetPoint("BOTTOMRIGHT", shopping, "BOTTOMRIGHT", 0, 0)

  -- Collapsed: a small tab at the AH window's edge.
  local tab = W.FlatButton(UIParent, "FG", 34, 34, "secondary", function() Dock.SetCollapsed(false) end)
  tab.label:SetTextColor(P.gold[1], P.gold[2], P.gold[3])
  tab:SetFrameStrata("HIGH")
  tab:Hide()
  Dock.tab = tab
  return frame
end

function Dock.SetCollapsed(on)
  ns.app.store:Settings().dockCollapsed = on and true or false
  Dock.Update()
end

local function anchor(region, height)
  region:ClearAllPoints()
  local ah = ahFrame()
  if ah then
    region:SetPoint("TOPLEFT", ah, "TOPRIGHT", 6, 0)
    if height and ah.GetHeight then
      local h = ah:GetHeight()
      if type(h) == "number" and h > 400 then region:SetHeight(h) end
    end
  else
    region:SetPoint("RIGHT", UIParent, "RIGHT", -40, 0)
  end
end

-- Shows or hides the panel with the AH window (bus events from Core/App).
function Dock.Update()
  local app = ns.app
  if not (app and app.ah) then return end
  local settings = app.store:Settings()
  local open = app.ah:IsOpen() and settings.dockAtAH ~= false
  if not open then
    if Dock.frame then Dock.frame:Hide() end
    if Dock.tab then Dock.tab:Hide() end
    return
  end
  local frame = Dock.Ensure()
  if settings.dockCollapsed then
    frame:Hide()
    anchor(Dock.tab)
    Dock.tab:Show()
    return
  end
  Dock.tab:Hide()
  anchor(frame, true)
  frame:Show()
  Dock.Refresh()
end

function Dock.Refresh()
  local frame, app = Dock.frame, ns.app
  if not (frame and frame:IsShown() and app) then return end
  local model = Dock.Model(app)
  Dock.model = model
  local shopping = model.mode == "shop"
  show(frame.normal, not shopping)
  show(frame.shopping, shopping)
  show(frame.stop, shopping)
  show(frame.gear, not shopping)
  show(frame.collapse, not shopping)
  local P = W.PALETTE
  if shopping then
    local view = frame.shopping
    view.title:SetText(model.title)
    view.count:SetText(string.format(L("DOCK_PROGRESS"), model.done, model.total))
    local width = (view.track.GetWidth and view.track:GetWidth()) or 0
    if type(width) == "number" and width > 0 then view.fill:SetWidth(math.max(1, width * model.progress)) end
    view.now.big:SetText(model.now)
    view.now.item:SetText(model.nowItem)
    view.now.detail:SetText(model.nowDetail)
    for index, row in ipairs(view.rows) do
      local entry = model.list[index]
      if entry then
        local ok = entry.have >= entry.need
        local current = model.current and model.current.itemID == entry.itemID
        local skipped = Dock.shop and Dock.shop.skipped[entry.itemID]
        local color = ok and P.green or (current and P.gold or (skipped and P.dim or P.text))
        row.name:SetText(itemName(app, entry.itemID))
        row.name:SetTextColor(color[1], color[2], color[3])
        row.count:SetText(string.format("%d/%d", entry.have, entry.need))
        row.count:SetTextColor(color[1], color[2], color[3])
        row:Show()
      else
        row:Hide()
      end
    end
    view.note:SetText(model.note)
    show(view.again, model.current ~= nil)
    show(view.skip, model.current ~= nil)
    -- The material to buy changed (bought, skipped): search it at once.
    local shop = Dock.shop
    local target = model.current and model.current.itemID
    if shop and target and shop.searched ~= target and app.ah:IsOpen() then
      shop.searched = target
      app:SearchMaterial(target)
    end
    return
  end
  local view = frame.normal
  local goal = model.goal
  if goal then
    view.goal:SetText((goal.label or L("SIMPLE_GOAL_LABEL_PLAIN")):upper())
    view.money:SetText(string.format("%s %s", fmt(goal.have), string.format(L("SIMPLE_GOAL_OF"), fmt(goal.copper))))
    local width = (view.track.GetWidth and view.track:GetWidth()) or 0
    if type(width) == "number" and width > 0 then view.fill:SetWidth(math.max(1, width * goal.fraction)) end
    show(view.fill, goal.fraction > 0)
    view.track:Show()
  else
    view.goal:SetText(L("SIMPLE_YOUR_GOLD"))
    view.money:SetText(model.money and fmt(model.money) or "-")
    view.track:Hide()
    view.fill:Hide()
  end
  view.fresh:SetText(model.fresh)
  for index, card in ipairs(view.cards) do
    local item = model.actions[index]
    card.item = item
    if item then
      card.icon:SetItem(item.itemID and app.client:ItemIcon(item.itemID))
      card.title:SetText(item.title)
      card.detail:SetText(item.kind == "craft" and item.detail or ("+" .. fmt(item.gain or 0)))
      local button = item.primary and card.button or card.secondary
      show(card.button, item.primary)
      show(card.secondary, not item.primary)
      button:SetLabel(item.button)
      button:SetActive(item.enabled ~= false)
      card:Show()
    else
      card:Hide()
    end
  end
  show(view.empty, #model.actions == 0)
  view.empty:SetText(L("SIMPLE_NOTHING"))
  view.listSummary:SetText(model.listSummary)
  for index, row in ipairs(view.rows) do
    local entry = model.list[index]
    if entry then
      local ok = entry.have >= entry.need
      row.itemID = entry.itemID
      -- The recipe is in the action above: no suffix (in game it cut the name).
      row.name:SetText(itemName(app, entry.itemID))
      row.count:SetText(ok and string.format("%d/%d", entry.have, entry.need) or tostring(entry.need - entry.have))
      local color = ok and P.green or P.text
      row.count:SetTextColor(color[1], color[2], color[3])
      show(row.search, not ok)
      row:Show()
    else
      row:Hide()
    end
  end
  view.start:SetActive(model.canShop)
end

function Dock.Attach(app)
  for _, topic in ipairs({ "selling.updated", "opportunities.updated", "crafting.updated", "purchase.state" }) do
    app.bus:Subscribe(topic, function() Dock.Update() end)
  end
end
