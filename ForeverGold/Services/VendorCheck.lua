-- VendorCheck: closes the loop after an assisted purchase. While a merchant
-- window is open it compares the money gained with the bag counts of items
-- bought through ForeverGold. When the money gained equals exactly
-- sold units x sellPrice, the vendor price is recorded as verified on this
-- client (runtime evidence). Selling stays manual: nothing is sold here.
local _, ns = ...

local Capabilities = ns.Core.Capabilities
local VendorCheck = {}
ns.Services.VendorCheck = VendorCheck

-- deps: { client, store, clock, printer?(report), trace?(kind, data), changed?() }
function VendorCheck.New(deps)
  return setmetatable(deps, { __index = VendorCheck })
end

local function openEntries(ledger)
  local byItem = {}
  for _, entry in ipairs(ledger) do
    if entry.kind == "purchase" and entry.status == "done" and (entry.remaining or 0) > 0 and entry.itemID then
      local list = byItem[entry.itemID] or {}
      list[#list + 1] = entry
      byItem[entry.itemID] = list
    end
  end
  return byItem
end

-- Items a merchant does not buy although the client gives them a vendor
-- price. The vendor exit never counts them (Services/Opportunities).
-- Saved in db.noVendor: [itemID] = { at, source, name }, or false when the
-- player said a merchant does buy it (also overrides the seed).
-- Seed: Blinding Powder, sellPrice 125 in the item data, refused by the
-- merchants of Forever (owner, 2026-12-08; vendor check of 2026-11-22: 20
-- units gone at a merchant, 0 copper gained).
VendorCheck.SEED = { [5530] = "Blinding Powder" }

function VendorCheck:NoVendorList()
  local db = self.store.db
  db.noVendor = db.noVendor or {}
  return db.noVendor
end

function VendorCheck:Blocks(itemID)
  if not itemID then return false end
  local saved = self.store.db.noVendor
  local entry = saved and saved[itemID]
  if entry ~= nil then return entry ~= false end
  return VendorCheck.SEED[itemID] ~= nil
end

-- source: "refused" (merchant error), "no_money" (sold for nothing),
-- "user" (Details window). Returns true when the list changed.
function VendorCheck:Mark(itemID, source, name)
  if type(itemID) ~= "number" or self:Blocks(itemID) then return false end
  self:NoVendorList()[itemID] = { at = self.clock(), source = source, name = name }
  if self.trace then self.trace("no_vendor", { itemID = itemID, source = source }) end
  if self.changed then self.changed() end
  return true
end

function VendorCheck:Unmark(itemID)
  if type(itemID) ~= "number" or not self:Blocks(itemID) then return false end
  self:NoVendorList()[itemID] = false
  if self.trace then self.trace("no_vendor", { itemID = itemID, source = "cleared" }) end
  if self.changed then self.changed() end
  return true
end

-- UI_ERROR_MESSAGE at an open merchant: "The merchant doesn't want that
-- item". The message does not name the item: it is the one bought through
-- ForeverGold and still in the bags, when exactly one such item is there
-- with its count unchanged since the window opened. Otherwise, or for any
-- other message, the trace keeps the facts (wording on this client).
function VendorCheck:OnUIError(message)
  local visit = self.visit
  if not visit or type(message) ~= "string" then return end
  if message ~= self.client:GlobalString("ERR_VENDOR_DOESNT_BUY") then return end
  local candidates = {}
  for itemID in pairs(openEntries(self.store.db.ledger)) do
    local before, now = visit.counts[itemID], self.client:ItemCount(itemID)
    if before and now and now > 0 and now == before and not self:Blocks(itemID) then
      candidates[#candidates + 1] = itemID
    end
  end
  if #candidates == 1 then
    self:Mark(candidates[1], "refused")
  elseif self.trace then
    self.trace("merchant_refused", { candidates = #candidates })
  end
end

function VendorCheck:OnMerchantShow()
  local byItem = openEntries(self.store.db.ledger)
  local counts = {}
  for itemID in pairs(byItem) do counts[itemID] = self.client:ItemCount(itemID) end
  self.visit = { money = self.client:Money(), counts = counts, t = self.clock() }
end

-- Returns a report { sold, expected, gained, match, profit } or nil.
function VendorCheck:OnMerchantClosed()
  local visit = self.visit
  self.visit = nil
  if not visit or not visit.money then return nil end
  local money = self.client:Money()
  if not money then return nil end
  local byItem = openEntries(self.store.db.ledger)
  local report = { sold = 0, expected = 0, gained = money - visit.money, profit = 0, items = 0 }
  local soldItem
  for itemID, entries in pairs(byItem) do
    local before, after = visit.counts[itemID], self.client:ItemCount(itemID)
    if before and after and after < before then
      local sold = before - after
      for _, entry in ipairs(entries) do
        if sold <= 0 then break end
        local units = math.min(sold, entry.remaining)
        sold = sold - units
        entry.remaining = entry.remaining - units
        entry.sold = (entry.sold or 0) + units
        local revenue = units * (entry.sellPrice or 0)
        entry.revenue = (entry.revenue or 0) + revenue
        -- Cost share of the units sold, for the realized profit.
        local costShare = math.floor(entry.cost * units / entry.quantity + 0.5)
        report.sold = report.sold + units
        report.expected = report.expected + revenue
        report.profit = report.profit + revenue - costShare
      end
      report.items = report.items + 1
      soldItem = itemID
    end
  end
  if report.sold == 0 then return nil end
  report.match = report.gained == report.expected
  -- One item gone from the bags at the merchant and no copper at all: the
  -- merchant took it for nothing, or it was used up; either way it is not
  -- a vendor exit.
  if report.items == 1 and report.gained == 0 and report.expected > 0 then
    report.noVendor = self:Mark(soldItem, "no_money")
  end
  local db = self.store.db
  db.diagnostics.vendorChecks = db.diagnostics.vendorChecks or {}
  local checks = db.diagnostics.vendorChecks
  checks[#checks + 1] = { t = self.clock(), sold = report.sold, expected = report.expected, gained = report.gained,
    itemID = report.items == 1 and soldItem or nil }
  while #checks > 20 do table.remove(checks, 1) end
  if report.match and not Capabilities.IsVerified("sellPrice") then
    local evidence = { t = self.clock(), sold = report.sold, gained = report.gained }
    db.verifiedRuntime = db.verifiedRuntime or {}
    db.verifiedRuntime.sellPrice = evidence
    Capabilities.RecordRuntime("sellPrice", evidence)
    report.verifiedNow = true
  end
  if self.printer then self.printer(report) end
  return report
end
