-- ClientAdapter: the only place that touches general client globals.
-- Everything goes through `env` (the global table in game, a fake offline)
-- and every probe is non-destructive: presence checks and plain getters only.
local _, ns = ...

local ClientAdapter = {}
ns.Compat.ClientAdapter = ClientAdapter

-- Symbols audited by /fg diagnostics (spec 3, investigation matrix).
-- { capability id, namespace or nil, function name }
ClientAdapter.SYMBOLS = {
  { "GetBuildInfo", nil, "GetBuildInfo" },
  { "C_AuctionHouse.ReplicateItems", "C_AuctionHouse", "ReplicateItems" },
  { "C_AuctionHouse.GetNumReplicateItems", "C_AuctionHouse", "GetNumReplicateItems" },
  { "C_AuctionHouse.GetReplicateItemInfo", "C_AuctionHouse", "GetReplicateItemInfo" },
  { "C_AuctionHouse.GetReplicateItemLink", "C_AuctionHouse", "GetReplicateItemLink" },
  { "C_AuctionHouse.SendSearchQuery", "C_AuctionHouse", "SendSearchQuery" },
  { "C_AuctionHouse.GetItemSearchResultInfo", "C_AuctionHouse", "GetItemSearchResultInfo" },
  { "C_AuctionHouse.GetNumItemSearchResults", "C_AuctionHouse", "GetNumItemSearchResults" },
  { "C_AuctionHouse.HasFullItemSearchResults", "C_AuctionHouse", "HasFullItemSearchResults" },
  { "C_AuctionHouse.GetCommoditySearchResultInfo", "C_AuctionHouse", "GetCommoditySearchResultInfo" },
  { "C_AuctionHouse.GetNumCommoditySearchResults", "C_AuctionHouse", "GetNumCommoditySearchResults" },
  { "C_AuctionHouse.HasFullCommoditySearchResults", "C_AuctionHouse", "HasFullCommoditySearchResults" },
  { "C_AuctionHouse.IsThrottledMessageSystemReady", "C_AuctionHouse", "IsThrottledMessageSystemReady" },
  { "C_AuctionHouse.MakeItemKey", "C_AuctionHouse", "MakeItemKey" },
  { "C_AuctionHouse.SupportsCopperValues", "C_AuctionHouse", "SupportsCopperValues" },
  { "C_AuctionHouse.GetItemKeyInfo", "C_AuctionHouse", "GetItemKeyInfo" },
  { "C_AuctionHouse.GetItemCommodityStatus", "C_AuctionHouse", "GetItemCommodityStatus" },
  { "C_AuctionHouse.GetQuoteDurationRemaining", "C_AuctionHouse", "GetQuoteDurationRemaining" },
  { "C_AuctionHouse.CancelCommoditiesPurchase", "C_AuctionHouse", "CancelCommoditiesPurchase" },
  { "C_AuctionHouse.PlaceBid", "C_AuctionHouse", "PlaceBid" },
  { "C_AuctionHouse.StartCommoditiesPurchase", "C_AuctionHouse", "StartCommoditiesPurchase" },
  { "C_AuctionHouse.ConfirmCommoditiesPurchase", "C_AuctionHouse", "ConfirmCommoditiesPurchase" },
  { "C_AuctionHouse.CalculateItemDeposit", "C_AuctionHouse", "CalculateItemDeposit" },
  { "C_AuctionHouse.CalculateCommodityDeposit", "C_AuctionHouse", "CalculateCommodityDeposit" },
  { "C_Item.GetItemInfo", "C_Item", "GetItemInfo" },
  { "C_Item.RequestLoadItemDataByID", "C_Item", "RequestLoadItemDataByID" },
  { "C_TradeSkillUI.GetRecipeInfo", "C_TradeSkillUI", "GetRecipeInfo" },
  { "C_TradeSkillUI.GetRecipeSchematic", "C_TradeSkillUI", "GetRecipeSchematic" },
  { "C_EventUtils.IsEventValid", "C_EventUtils", "IsEventValid" },
  { "issecretvalue", nil, "issecretvalue" },
  { "GetMoney", nil, "GetMoney" },
  { "C_AuctionHouse.QueryOwnedAuctions", "C_AuctionHouse", "QueryOwnedAuctions" },
  { "C_AuctionHouse.GetOwnedAuctions", "C_AuctionHouse", "GetOwnedAuctions" },
  { "GetInboxNumItems", nil, "GetInboxNumItems" },
  { "GetInboxHeaderInfo", nil, "GetInboxHeaderInfo" },
  { "GetInboxInvoiceInfo", nil, "GetInboxInvoiceInfo" },
  { "GetItemCount", nil, "GetItemCount" },
}

-- Candidate events (spec 3); registered only when the client validates them.
ClientAdapter.EVENTS = {
  "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "REPLICATE_ITEM_LIST_UPDATE",
  "ITEM_SEARCH_RESULTS_UPDATED", "COMMODITY_SEARCH_RESULTS_UPDATED",
  "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
  "GET_ITEM_INFO_RECEIVED", "ITEM_KEY_ITEM_INFO_RECEIVED",
  "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE", "COMMODITY_PURCHASE_SUCCEEDED",
  "COMMODITY_PURCHASE_FAILED", "COMMODITY_PURCHASED", "ITEM_PURCHASED", "AUCTION_HOUSE_PURCHASE_COMPLETED",
  "AUCTION_HOUSE_SHOW_ERROR", "MERCHANT_SHOW", "MERCHANT_CLOSED", "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED",
  "OWNED_AUCTIONS_UPDATED", "AUCTION_HOUSE_AUCTION_CREATED", "PLAYER_MONEY", "BAG_UPDATE_DELAYED", "MAIL_INBOX_UPDATE",
  "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_CLOSE", "NEW_RECIPE_LEARNED", "MERCHANT_UPDATE",
  "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN", "TRAINER_SHOW", "TRAINER_UPDATE",
  "AUCTION_HOUSE_POST_ERROR", "AUCTION_HOUSE_POST_WARNING", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP",
  "UI_ERROR_MESSAGE",
}

function ClientAdapter.New(env)
  return setmetatable({ env = env or _G }, { __index = ClientAdapter })
end

-- Function from env, or nil. Never calls it.
function ClientAdapter:Lookup(namespace, name)
  local env = self.env
  if namespace then
    local space = env[namespace]
    if type(space) ~= "table" then return nil end
    local fn = space[name]
    return type(fn) == "function" and fn or nil
  end
  local fn = env[name]
  return type(fn) == "function" and fn or nil
end

-- Calls an existing function in protected mode. Returns ok, results...
function ClientAdapter:Call(namespace, name, ...)
  local fn = self:Lookup(namespace, name)
  if not fn then return false, "missing" end
  return pcall(fn, ...)
end

function ClientAdapter:IsSecret(value)
  local check = self:Lookup(nil, "issecretvalue")
  if not check then return false end
  local ok, result = pcall(check, value)
  return (not ok) or result == true
end

-- { version, build, date, interface, projectID }
function ClientAdapter:BuildInfo()
  local info = {}
  local ok, version, build, date, interface = self:Call(nil, "GetBuildInfo")
  if ok then
    info.version, info.build, info.date, info.interface = version, build, date, interface
  end
  if type(self.env.WOW_PROJECT_ID) == "number" then info.projectID = self.env.WOW_PROJECT_ID end
  return info
end

-- Fields for Schema.MarketKey. Unknown values stay nil (own partition).
function ClientAdapter:MarketFields()
  local fields = {}
  local info = self:BuildInfo()
  fields.product = info.projectID and ("p" .. info.projectID) or nil
  local ok, region = self:Call(nil, "GetCurrentRegion")
  if ok and type(region) == "number" then fields.region = region end
  -- Realm: what each source answers (fields.realmAnswers, for the trace)
  -- and the first usable one, spaces and dashes dropped ("CAMWOW EU5 Realm 5
  -- PvE" from GetRealmName is "CAMWOWEU5Realm5PvE"). Since 2026-11-20 the
  -- names are not dependable on Forever (none for a whole evening, then
  -- "Cacao", the suffix of the character's own WTF folder): Core/App keeps
  -- the market realm fixed and uses this only on a first install.
  local answers = {}
  local function try(label, name, ...)
    local ok, first, second = self:Call(nil, name, ...)
    local value = first
    if name == "UnitFullName" then value = second end
    if not ok then answers[label] = "error"
    elseif self:IsSecret(value) then answers[label] = "secret"
    elseif type(value) ~= "string" then answers[label] = type(value)
    else
      local realm = value:gsub("[%s%-]", "")
      answers[label] = realm ~= "" and realm:sub(1, 40) or "blank"
      if realm ~= "" then return realm end
    end
    return nil
  end
  local normalized, plain, full = try("normalized", "GetNormalizedRealmName"), try("name", "GetRealmName"),
    try("full", "UnitFullName", "player")
  local okID, realmID = self:Call(nil, "GetRealmID")
  if okID and type(realmID) == "number" and not self:IsSecret(realmID) then fields.realmID = realmID end
  fields.realm = normalized or plain or full
  fields.realmAnswers = answers
  local okFaction, faction = self:Call(nil, "UnitFactionGroup", "player")
  if okFaction and type(faction) == "string" then fields.faction = faction end
  return fields
end

-- Fills a Capabilities registry with presence checks (no side effects).
function ClientAdapter:Detect(capabilities)
  for _, symbol in ipairs(ClientAdapter.SYMBOLS) do
    local id, namespace, name = symbol[1], symbol[2], symbol[3]
    if self:Lookup(namespace, name) then
      capabilities:Set(id, "present")
    else
      capabilities:Set(id, "unsupported", "symbol not found")
    end
  end
  return capabilities
end

-- Whether the client recognises an event; nil when it cannot tell.
function ClientAdapter:IsEventValid(event)
  local ok, valid = self:Call("C_EventUtils", "IsEventValid", event)
  if ok then return valid == true end
  return nil
end

-- Registers events on a frame, skipping the ones the client rejects.
-- Returns registered, rejected (lists).
function ClientAdapter:RegisterEvents(frame, events)
  local registered, rejected = {}, {}
  for _, event in ipairs(events) do
    local valid = self:IsEventValid(event)
    if valid == false then
      rejected[#rejected + 1] = event
    else
      local ok = pcall(frame.RegisterEvent, frame, event)
      if ok then registered[#registered + 1] = event else rejected[#rejected + 1] = event end
    end
  end
  return registered, rejected
end

-- "20/10 14:00" for a timestamp, or "" when the client offers no date().
function ClientAdapter:FormatTime(t)
  if type(t) ~= "number" then return "" end
  local ok, text = self:Call(nil, "date", "%d/%m %H:%M", t)
  if ok and type(text) == "string" then return text end
  return ""
end

-- Effective item level of an item link, or nil.
function ClientAdapter:ItemLevel(link)
  if type(link) ~= "string" then return nil end
  local ok, level = self:Call("C_Item", "GetDetailedItemLevelInfo", link)
  if ok and type(level) == "number" and level > 0 then return level end
  return nil
end

-- AH sale invoices in the mailbox (read-only; the mail is not taken).
-- Buyer names are not read. { { itemName, bid, buyout, deposit, consignment,
--   money, subject, daysLeft, count } }
function ClientAdapter:SellerInvoices()
  local list = {}
  local ok, count = self:Call(nil, "GetInboxNumItems")
  if not ok or type(count) ~= "number" then return list end
  for index = 1, math.min(count, 50) do
    local okHeader, _, _, _, subject, money, _, daysLeft = self:Call(nil, "GetInboxHeaderInfo", index)
    local okInvoice, invoiceType, itemName, _, bid, buyout, deposit, consignment, _, _, units =
      self:Call(nil, "GetInboxInvoiceInfo", index)
    if okInvoice and invoiceType == "seller" and type(itemName) == "string" then
      list[#list + 1] = {
        itemName = itemName, bid = bid, buyout = buyout, deposit = deposit, consignment = consignment,
        money = okHeader and money or nil, subject = okHeader and subject or nil, daysLeft = okHeader and daysLeft or nil,
        count = type(units) == "number" and units or nil,
      }
    end
  end
  return list
end

-- Name of an AUCTION_HOUSE_SHOW_ERROR code ("HigherBid"...), read from the
-- client's own Enum.AuctionHouseError, so no numbering is assumed. nil when
-- the code or the enum is not readable.
function ClientAdapter:AuctionErrorName(code)
  if type(code) ~= "number" or self:IsSecret(code) then return nil end
  local enum = type(self.env.Enum) == "table" and self.env.Enum.AuctionHouseError
  if type(enum) ~= "table" then return nil end
  for name, value in pairs(enum) do
    if value == code and type(name) == "string" then return name end
  end
  return nil
end

-- Player money in copper, or nil.
function ClientAdapter:Money()
  local ok, money = self:Call(nil, "GetMoney")
  if ok and type(money) == "number" and not self:IsSecret(money) then return money end
  return nil
end

-- A client string global (e.g. ERR_VENDOR_DOESNT_BUY), or nil.
function ClientAdapter:GlobalString(name)
  local value = self.env[name]
  if type(value) == "string" and not self:IsSecret(value) then return value end
  return nil
end

-- Icon texture of an item, or nil (no item data yet).
function ClientAdapter:ItemIcon(itemID)
  local ok, icon = self:Call("C_Item", "GetItemIconByID", itemID)
  if not ok or icon == nil then ok, icon = self:Call(nil, "GetItemIcon", itemID) end
  if ok and (type(icon) == "number" or type(icon) == "string") and not self:IsSecret(icon) then return icon end
  return nil
end

-- Count of an item in the bags, or nil.
function ClientAdapter:ItemCount(itemID)
  local ok, count = self:Call(nil, "GetItemCount", itemID)
  if not ok then ok, count = self:Call("C_Item", "GetItemCount", itemID) end
  if ok and type(count) == "number" and not self:IsSecret(count) then return count end
  return nil
end

-- Clock and timer environment for Core/Scheduler.
function ClientAdapter:SchedulerEnv()
  local env = self.env
  return {
    now = function() return env.time and env.time() or 0 end,
    preciseMs = function()
      if env.debugprofilestop then return env.debugprofilestop() end
      return (env.GetTime and env.GetTime() or 0) * 1000
    end,
    after = function(delay, fn)
      if env.C_Timer and env.C_Timer.After then env.C_Timer.After(delay, fn) end
    end,
    random = function() return env.math and env.math.random and env.math.random() or 0.5 end,
  }
end
