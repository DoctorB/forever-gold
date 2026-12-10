-- Recipe page (design approved 2026-12-10, canvas "Forever Gold – materiali
-- del crafting"): one crafting row with, for each material, how many are
-- needed, in the bags and missing, and where the missing ones come from
-- (AH, merchant, another recipe; whether the character can gather them).
-- When every missing material is on the AH one button buys them, one click
-- per purchase (Services/Batch, kind "materials"); the page then follows
-- the purchase step by step. Opened from a Crafting tab row or a recipe
-- card of the main page; "back" returns there.
local _, ns = ...

local W = ns.UI.Widgets
local Money = ns.Economy.Money
ns.UI.Panels = ns.UI.Panels or {}
local Recipe = { recipeID = nil, back = "home", last = nil, searchIndex = 1 }
ns.UI.Panels.recipe = Recipe

Recipe.ROWS = 6 -- material rows shown
Recipe.PAD = 18
Recipe.ROW_HEIGHT = 44

local function L(key) return ns.L[key] or key end
local fmt = Money.FormatShort

local function itemName(app, itemID, fallback)
  local info = itemID and app.items and app.items:Read(itemID)
  return (info and info.name) or fallback or ("#" .. tostring(itemID))
end

-- The crafting row of a recipe in the latest pricing, or nil.
function Recipe.Find(app, recipeID)
  local results = app.opportunities.results
  local crafting = results and not results.demo and (results.crafting or app.lastCrafting) or nil
  for _, list in ipairs({ crafting and crafting.learned or {}, crafting and crafting.learnable or {} }) do
    for _, row in ipairs(list) do
      if row.recipeID == recipeID then return row end
    end
  end
  return nil
end

-- A learned Mining recipe that makes the item (smelting), or nil.
local function smeltRecipe(itemID)
  for _, recipe in ipairs(ns.Data.Recipes.List()) do
    local output = recipe.outputs and recipe.outputs[1]
    if recipe.learned and recipe.profession == "Mining" and output and output.itemID == itemID then return recipe end
  end
  return nil
end

-- Where one material comes from: source word, its color, the text after it,
-- and a second line (gathering, smelting) or nil. Pure apart from reads.
function Recipe.Where(app, material)
  local P = W.PALETTE
  local source = material.source
  local word, color, text
  if source == "bags" then
    word, color, text = L("RECIPE_SRC_bags"), P.soft, L("RECIPE_WHERE_bags")
  elseif source == "ah" then
    local unit = material.missing > 0 and Money.DivCeil(material.cost, material.missing) or 0
    word, color, text = L("RECIPE_SRC_ah"), P.gold, string.format(L("RECIPE_WHERE_ah"), fmt(unit))
  elseif source == "merchant" then
    word, color, text = L("RECIPE_SRC_merchant"), P.soft, L("RECIPE_WHERE_merchant")
  elseif source == "craft" then
    local crafted = material.crafted or {}
    word, color = L("RECIPE_SRC_craft"), P.soft
    text = string.format(L(crafted.learned and "RECIPE_WHERE_craft" or "RECIPE_WHERE_craft_learn"), crafted.name or "?")
  else
    word, color, text = L("RECIPE_SRC_none"), P.dim, L("RECIPE_WHERE_none")
  end
  local alt
  if source ~= "bags" then
    local can, gather = app:CanGather(material.itemID)
    local smelt = smeltRecipe(material.itemID)
    if can and gather.kind == "cloth" then
      alt = L("RECIPE_ALT_cloth")
    elseif can then
      alt = string.format(L("RECIPE_ALT_gather"), L("GATHER_PROF_" .. gather.kind))
    elseif smelt and source ~= "craft" then
      alt = string.format(L("RECIPE_ALT_smelt"), smelt.name or "?")
    end
  end
  return word, color, text, alt
end

-- Short sentence on the materials for the main page card, and whether one
-- button can buy them. Pure apart from reads.
function Recipe.Summary(app, row)
  local run = row.run or {}
  local missing, spend, blocker = 0, 0, nil
  for _, material in ipairs(run.materials or {}) do
    if material.missing > 0 then
      missing = missing + material.missing
      spend = spend + (material.cost or 0)
      if material.source ~= "ah" and not blocker then blocker = material end
    end
  end
  if missing == 0 then return L("RECIPE_CARD_ALL_BAGS"), false end
  if blocker then
    return string.format(L("RECIPE_CARD_NOT_AH_" .. (blocker.source or "none")), itemName(app, blocker.itemID)), false
  end
  return string.format(L("RECIPE_CARD_BUY"), missing, fmt(spend)), run.buyable == true
end

-- What the batch did per item of this recipe: { [itemID] = "bought" |
-- "skipped" | "now" }, or nil when no materials purchase of it is shown.
function Recipe.Progress(batch, recipeID)
  if not batch or batch.kind ~= "materials" or batch.recipeID ~= recipeID or not batch.queue then return nil end
  local status = {}
  for index, entry in ipairs(batch.queue) do
    local id = entry.itemID
    if batch.active and index == batch.index then
      status[id] = "now"
    elseif entry.outcome == "skipped" and status[id] ~= "now" then
      status[id] = "skipped"
    elseif entry.outcome == "bought" and status[id] == nil then
      status[id] = "bought"
    end
  end
  return status
end

-- Everything the page shows. Pure apart from reads.
function Recipe.Model(app, row)
  local model = { found = row ~= nil, rows = {} }
  if not row then
    model.title = L("RECIPE_GONE")
    return model
  end
  local run = row.run or {}
  local made = itemName(app, row.outputItemID, row.name)
  model.itemID = row.outputItemID
  model.title = string.format(L("RECIPE_TITLE"), (run.crafts or 1) * (row.quantity or 1), made)
  model.detail = string.format(L("RECIPE_DETAIL"), row.profession or "?", L("CRAFT_EXIT_SHORT_" .. (run.exit or "vendor")),
    fmt(run.revenue or 0))
  model.gain = run.profit or 0
  local batch = app.batch
  local progress = Recipe.Progress(batch, row.recipeID)
  local missingUnits, spend, gatherable = 0, 0, false
  -- The game refuses the add-on's price requests on this client build: the
  -- page counts the bags live and sends the player to the game's own buy
  -- button, one material at a time (D77).
  local searchMode = app:QuoteBlocked() and not (batch and batch.active)
  local toSearch = {}
  for _, original in ipairs(run.materials or {}) do
    local material = original
    if searchMode then
      material = ns.CopyTable(original)
      material.have = math.min(material.need, app:BagCount(material.itemID))
      material.missing = material.need - material.have
      if material.missing <= 0 then material.source = "bags" end
      if material.source == "ah" then toSearch[#toSearch + 1] = material end
    end
    local word, color, text, alt = Recipe.Where(app, material)
    local state = progress and progress[material.itemID]
    if state == "bought" then
      word, color, text = L("RECIPE_STATE_bought"), W.PALETTE.green, L("RECIPE_STATE_bought_text")
    elseif state == "now" then
      word, color = L("RECIPE_STATE_now"), W.PALETTE.gold
    elseif state == "skipped" then
      word, color, text = L("RECIPE_STATE_skipped"), W.PALETTE.dim, L("RECIPE_STATE_skipped_text")
    end
    model.rows[#model.rows + 1] = {
      itemID = material.itemID, name = itemName(app, material.itemID), need = material.need, have = material.have,
      missing = material.missing, where = W.Color(word, color) .. "  " .. text, alt = alt,
      cost = material.missing > 0 and fmt(material.cost or 0) or "-",
    }
    if material.missing > 0 then
      missingUnits = missingUnits + material.missing
      spend = spend + (material.cost or 0)
      if material.source == "ah" and app:CanGather(material.itemID) then gatherable = true end
    end
  end
  local atAH = app.ah:IsOpen()
  if searchMode then
    if missingUnits == 0 then
      model.summary = string.format(L("RECIPE_READY"), row.profession or "?")
      return model
    end
    if #toSearch == 0 then
      model.summary = L("RECIPE_MISSING_ELSEWHERE")
      return model
    end
    local target = toSearch[((Recipe.searchIndex or 1) - 1) % #toSearch + 1]
    local name = itemName(app, target.itemID)
    model.target = target.itemID
    model.summary = string.format(L("RECIPE_SEARCH_SUMMARY"), target.missing, name)
    model.note = L("RECIPE_SEARCH_NOTE")
    if atAH then
      model.button, model.enabled, model.action = string.format(L("RECIPE_BTN_SEARCH"), name), true, "search"
      if #toSearch > 1 then model.secondary, model.secondaryAction = L("RECIPE_BTN_NEXT"), "next" end
    else
      model.button, model.enabled = L("RECIPE_BTN_GO_AH"), false
    end
    return model
  end
  local queue = app:MaterialsQueue(row)
  local mine = batch and batch.kind == "materials" and batch.recipeID == row.recipeID
  if mine and batch.active then
    local done = 0
    for _, entry in ipairs(batch.queue) do if entry.outcome then done = done + 1 end end
    model.summary = string.format(L("RECIPE_BUYING"), done + 1, #batch.queue, fmt(batch.spent or 0), fmt(batch.cap or 0))
    model.note = L("RECIPE_ONE_CLICK")
    if batch.ready then
      model.button, model.enabled = string.format(L("RECIPE_BTN_CONFIRM"), fmt(batch.amount or 0)), true
      model.action = "confirm"
    elseif batch.needsClick then
      model.button, model.enabled, model.action = L("RECIPE_BTN_QUOTE"), true, "quote"
    else
      model.button, model.enabled = L("RECIPE_BTN_WAIT"), false
    end
    model.secondary, model.secondaryAction = L("RECIPE_BTN_CANCEL"), "cancel"
  else
    if mine and batch.stopReason then
      model.result = string.format(L("RECIPE_DONE"), batch.bought or 0, fmt(batch.spent or 0),
        L("BATCH_STOP_" .. batch.stopReason))
    end
    if missingUnits == 0 then
      model.summary = string.format(L("RECIPE_READY"), row.profession or "?")
    elseif run.buyable then
      model.summary = string.format(L("RECIPE_MISSING_AH"), missingUnits)
      model.note = string.format(L("RECIPE_PURCHASES"), #queue,
        fmt(spend + Money.ShareUp(spend, ns.Core.App.MATERIALS_MARGIN_BP)))
      if atAH then
        model.button, model.enabled, model.action = string.format(L("RECIPE_BTN_BUY"), fmt(spend)), true, "buy"
        if gatherable and #app:MaterialsQueue(row, { skipGatherable = true }) > 0 then
          model.secondary, model.secondaryAction = L("RECIPE_BTN_NO_GATHER"), "buy_no_gather"
        end
      else
        model.button, model.enabled = L("RECIPE_BTN_GO_AH"), false
      end
    else
      model.summary = L("RECIPE_MISSING_ELSEWHERE")
    end
  end
  return model
end

-- Navigation -------------------------------------------------------------------

-- Opens the page for a recipe; back: "home" or "professions".
function Recipe.Open(recipeID, back)
  if recipeID ~= Recipe.recipeID then Recipe.searchIndex, Recipe.searched = 1, nil end
  Recipe.recipeID, Recipe.back = recipeID, back or "home"
  Recipe.last = ns.app and Recipe.Find(ns.app, recipeID) or nil
  ns.UI.Main.OpenPage("recipe")
end

function Recipe.Back()
  if Recipe.back == "professions" then
    ns.UI.Main.SetAdvanced(true, "professions")
  else
    ns.UI.Main.SetAdvanced(false)
  end
end

-- Buttons ----------------------------------------------------------------------

function Recipe.Act(action)
  local app = ns.app
  local row = Recipe.Find(app, Recipe.recipeID) or Recipe.last
  if action == "search" then
    local model = Recipe.model
    local ok, reason = false, "no_name"
    if model and model.target then ok, reason = app:SearchMaterial(model.target) end
    if ok then Recipe.searched = model.target end
    if not ok then ns.Print(L("RECIPE_SEARCH_FAIL_" .. tostring(reason or "no_name"))) end
  elseif action == "next" then
    Recipe.searchIndex = (Recipe.searchIndex or 1) + 1
    Recipe.searched = nil
  elseif action == "quote" then
    app.batch:Quote()
  elseif action == "cancel" then
    app.batch:Cancel()
  elseif (action == "buy" or action == "buy_no_gather") and row then
    local ok, reason = app:BuyMaterials(row, { skipGatherable = action == "buy_no_gather" })
    if not ok then ns.Print(L("RECIPE_REFUSED_" .. tostring(reason))) end
  end
  ns.UI.Main.RefreshPanel("recipe")
end

-- Layout -----------------------------------------------------------------------

local COLUMNS = { -- x of each column's right edge (numbers) or left edge (text), from the card's left
  name = 12, need = 236, have = 296, missing = 362, where = 380, cost = -12,
}

local function newRow(panel)
  local P = W.PALETTE
  local row = CreateFrame("Frame", nil, panel)
  row:SetHeight(Recipe.ROW_HEIGHT)
  row.icon = W.Icon(row, 22)
  row.icon:SetPoint("LEFT", row, "LEFT", COLUMNS.name, 0)
  row.name = W.Label(row, 12, P.text)
  row.name:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
  row.name:SetWidth(COLUMNS.need - 90 - COLUMNS.name)
  for _, key in ipairs({ "need", "have", "missing" }) do
    row[key] = W.Label(row, 12, P.text, "RIGHT")
    row[key]:SetWidth(56)
    row[key]:SetPoint("RIGHT", row, "LEFT", COLUMNS[key], 0)
  end
  row.cost = W.Label(row, 12, P.text, "RIGHT")
  row.cost:SetWidth(80)
  row.cost:SetPoint("RIGHT", row, "RIGHT", COLUMNS.cost, 0)
  row.where = W.Label(row, 11, P.soft)
  row.where:SetPoint("TOPLEFT", row, "TOPLEFT", COLUMNS.where, -8)
  row.where:SetPoint("RIGHT", row.cost, "LEFT", -10, 0)
  row.alt = W.Label(row, 10, P.muted)
  row.alt:SetPoint("TOPLEFT", row.where, "BOTTOMLEFT", 0, -4)
  row.alt:SetPoint("RIGHT", row.cost, "LEFT", -10, 0)
  row.line = W.Rect(row, P.line)
  row.line:SetHeight(1)
  row.line:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
  row.line:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
  return row
end

function Recipe.Build(panel)
  local P = W.PALETTE
  local pad = Recipe.PAD
  panel.back = W.FlatButton(panel, L("RECIPE_BACK"), 130, 24, "secondary", function() Recipe.Back() end)
  panel.back:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -pad, -14)
  panel.icon = W.Icon(panel, 40)
  panel.icon:SetPoint("TOPLEFT", panel, "TOPLEFT", pad, -48)
  panel.title = W.Label(panel, 16, P.text)
  panel.title:SetPoint("TOPLEFT", panel.icon, "TOPRIGHT", 12, -2)
  panel.title:SetPoint("RIGHT", panel, "RIGHT", -150, 0)
  panel.detail = W.Label(panel, 11, P.muted)
  panel.detail:SetPoint("BOTTOMLEFT", panel.icon, "BOTTOMRIGHT", 12, 2)
  panel.detail:SetPoint("RIGHT", panel, "RIGHT", -150, 0)
  panel.gainLabel = W.Label(panel, 11, P.muted, "RIGHT")
  panel.gainLabel:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -pad, -50)
  panel.gainLabel:SetText(L("RECIPE_GAIN"))
  panel.gain = W.Label(panel, 18, P.green, "RIGHT")
  panel.gain:SetPoint("TOPRIGHT", panel.gainLabel, "BOTTOMRIGHT", 0, -4)

  local grid = W.Box(CreateFrame("Frame", nil, panel))
  grid:SetPoint("TOPLEFT", panel, "TOPLEFT", pad, -104)
  grid:SetPoint("RIGHT", panel, "RIGHT", -pad, 0)
  grid:SetHeight(26 + Recipe.ROWS * Recipe.ROW_HEIGHT)
  panel.table = grid
  local heads = { { "name", COLUMNS.name, "LEFT" }, { "need", COLUMNS.need, "RIGHT" }, { "have", COLUMNS.have, "RIGHT" },
    { "missing", COLUMNS.missing, "RIGHT" }, { "where", COLUMNS.where, "LEFT" } }
  for _, head in ipairs(heads) do
    local label = W.Label(grid, 10, P.muted, head[3])
    label:SetText(L("RECIPE_COL_" .. head[1]))
    if head[3] == "RIGHT" then
      label:SetWidth(70)
      label:SetPoint("TOPRIGHT", grid, "TOPLEFT", head[2], -8)
    else
      label:SetPoint("TOPLEFT", grid, "TOPLEFT", head[2], -8)
    end
  end
  local costHead = W.Label(grid, 10, P.muted, "RIGHT")
  costHead:SetText(L("RECIPE_COL_cost"))
  costHead:SetPoint("TOPRIGHT", grid, "TOPRIGHT", COLUMNS.cost, -8)
  panel.rows = {}
  for index = 1, Recipe.ROWS do
    local row = newRow(grid)
    row:SetPoint("TOPLEFT", grid, "TOPLEFT", 0, -26 - (index - 1) * Recipe.ROW_HEIGHT)
    row:SetPoint("RIGHT", grid, "RIGHT", 0, 0)
    panel.rows[index] = row
  end

  local bar = W.Box(CreateFrame("Frame", nil, panel))
  bar:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", pad, 16)
  bar:SetPoint("RIGHT", panel, "RIGHT", -pad, 0)
  bar:SetHeight(64)
  panel.bar = bar
  -- The spending step (Purchases:Confirm) only from this button's click.
  bar.button = W.FlatButton(bar, "", 210, 36, "primary", function() local action = panel.model and panel.model.action if action == "confirm" then ns.app.purchases:Confirm() ns.UI.Main.RefreshPanel("recipe") else Recipe.Act(action) end end)
  bar.button:SetPoint("RIGHT", bar, "RIGHT", -14, 0)
  bar.secondary = W.FlatButton(bar, "", 160, 30, "secondary",
    function() Recipe.Act(panel.model and panel.model.secondaryAction) end)
  bar.secondary:SetPoint("RIGHT", bar.button, "LEFT", -10, 0)
  bar.summary = W.Label(bar, 13, P.text)
  bar.summary:SetPoint("TOPLEFT", bar, "TOPLEFT", 16, -14)
  bar.summary:SetPoint("RIGHT", bar.secondary, "LEFT", -12, 0)
  bar.note = W.Label(bar, 11, P.muted)
  bar.note:SetPoint("TOPLEFT", bar.summary, "BOTTOMLEFT", 0, -5)
  bar.note:SetPoint("RIGHT", bar.secondary, "LEFT", -12, 0)
  panel.result = W.Label(panel, 11, P.green)
  panel.result:SetPoint("BOTTOMLEFT", bar, "TOPLEFT", 2, 8)
  panel.result:SetPoint("RIGHT", bar, "RIGHT", 0, 0)

  if ns.app and ns.app.bus then
    local function refresh() ns.UI.Main.RefreshPanel("recipe") end
    for _, topic in ipairs({ "crafting.updated", "purchase.state", "batch.state", "opportunities.updated",
      "selling.updated" }) do
      ns.app.bus:Subscribe(topic, refresh)
    end
  end
end

local function show(region, on) if on then region:Show() else region:Hide() end end

function Recipe.Refresh(panel)
  local app = ns.app
  local row = Recipe.Find(app, Recipe.recipeID)
  if row then Recipe.last = row else row = Recipe.last end
  local model = Recipe.Model(app, row)
  panel.model, Recipe.model = model, model
  -- The material searched is now in the bags: search the next one at once.
  if Recipe.searched and model.action == "search" and model.target ~= Recipe.searched then
    Recipe.searched = model.target
    app:SearchMaterial(model.target)
  elseif Recipe.searched and model.action ~= "search" then
    Recipe.searched = nil
  end
  panel.icon:SetItem(model.itemID and app.client:ItemIcon(model.itemID))
  panel.title:SetText(model.title or "")
  panel.detail:SetText(model.detail or "")
  panel.gain:SetText(model.found and ("+" .. fmt(model.gain)) or "")
  show(panel.gainLabel, model.found)
  for index, line in ipairs(panel.rows) do
    local data = model.rows[index]
    if data then
      line.icon:SetItem(app.client:ItemIcon(data.itemID))
      line.name:SetText(data.name)
      line.need:SetText(tostring(data.need))
      line.have:SetText(tostring(data.have))
      line.missing:SetText(tostring(data.missing))
      local missingColor = data.missing > 0 and W.PALETTE.text or W.PALETTE.green
      line.missing:SetTextColor(missingColor[1], missingColor[2], missingColor[3])
      line.where:SetText(data.where)
      line.alt:SetText(data.alt or "")
      line.cost:SetText(data.cost)
      line:Show()
    else
      line:Hide()
    end
  end
  local bar = panel.bar
  show(bar, model.found)
  bar.summary:SetText(model.summary or "")
  if bar.summary.GetFont then
    local file, _, flags = bar.summary:GetFont()
    if file then bar.summary:SetFont(file, model.action == "search" and 15 or 13, flags) end
  end
  bar.note:SetText(model.note or "")
  show(bar.button, model.button ~= nil)
  if model.button then
    bar.button:SetLabel(model.button)
    bar.button:SetActive(model.enabled)
  end
  show(bar.secondary, model.secondary ~= nil)
  if model.secondary then bar.secondary:SetLabel(model.secondary) end
  bar.summary:ClearAllPoints()
  bar.summary:SetPoint("TOPLEFT", bar, "TOPLEFT", 16, -14)
  bar.summary:SetPoint("RIGHT", model.secondary and bar.secondary or bar.button, "LEFT", -12, 0)
  panel.result:SetText(model.result or "")
  show(panel.result, model.result ~= nil)
end
