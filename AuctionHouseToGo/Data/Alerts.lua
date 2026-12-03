local ADDON, A = ...

-- Price alerts. The player picks, for an item, a price it should be at or below ("below") and/or at or above ("above"), and every
-- scan that sees the item is checked against them. An alert goes off once: it is told when the item's lowest price reaches the line,
-- and not again until a scan has seen the price on the other side of it, so a scan every few minutes does not repeat itself.
-- That state (`hit`) is saved with the alert, so a new session does not tell what it already told.
--
-- What is looked at is the lowest unit price a scan found for the item, as it hands it over:
--   * Auctionator's scans: Data/Depth.lua hears Database:ProcessScan before Auctionator runs it and calls OnScan. That is also what a
--     search at the Auction House ends in, so a scan is not always every item: an item the scan did not list is left as it was (no
--     news is not the price going back up). Only Auctionator's whole scans (Sold.IsWhole) have seen every version of a piece of gear;
--     in any other scan the plain id may hold only some of them (a page of a search), so its lowest price may be higher than the real
--     one. That is so for any gear, whether or not the scan names a version (Depth.IsGear). Such a look can still say "this cheap is
--     listed" (a listing is a listing) but can say nothing of a high price and cannot send a told alert back to ready.
--   * This addon's own scan: Data/ScanStore.lua calls Observe for each item it saves and Announce when the save is done.
--   Prices copied from Zygor Guides' scan are not looked at.
--
-- Telling the player is not done here: Announce fires ALERT_FIRED with what went off (UI/AlertToast.lua says it in chat, on screen and
-- with a sound, as the options say), and ALERTS_CHANGED whenever an alert is set, cleared, goes off or is made ready again.
--
-- AHTG_DB.alerts.realms[faction - realm][item id] = { below = copper, above = copper, hit = "below" | "above" }
-- Each of below and above is optional but not both missing, and below is under above. Prices are per faction and realm, like the
-- scans, so alerts are too. A record that is not one of those is dropped when the file loads.
local Alerts = {}
A.Alerts = Alerts

Alerts.MAX_PRICE = A.Format.MAX_MONEY
Alerts.MAX_ITEM = 99999999     -- the largest item id the scans keep (Data/ScanStore.lua)
Alerts.lastError = nil         -- the last fault met while looking at a scan, for /ahtg debug (it is never raised)

local floor = math.floor

local root                     -- AHTG_DB.alerts
local pending, dirty = {}, false

local function market() return A.ScanStore.Bucket() end

local function validItem(id)
  return type(id) == "number" and id == id and id >= 1 and id <= Alerts.MAX_ITEM and id == floor(id)
end

local function validPrice(price)
  return type(price) == "number" and price == price and price >= 1 and price <= Alerts.MAX_PRICE and price == floor(price)
end

-- A record's own values: below, above, hit. nil when it is not an alert (a value that is not a price, nothing to watch for, a low
-- price that is not under the high one); a `hit` its prices cannot account for is dropped.
local function clean(record)
  if type(record) ~= "table" then return nil end
  local below, above, hit = record.below, record.above, record.hit
  if below ~= nil and not validPrice(below) then return nil end
  if above ~= nil and not validPrice(above) then return nil end
  if below == nil and above == nil then return nil end
  if below and above and below >= above then return nil end
  if (hit == "below" and not below) or (hit == "above" and not above) or (hit ~= "below" and hit ~= "above") then hit = nil end
  return below, above, hit
end

function Alerts.Init(db)
  if type(db.alerts) ~= "table" then db.alerts = {} end
  if type(db.alerts.realms) ~= "table" then db.alerts.realms = {} end
  root = db.alerts
  pending, dirty = {}, false
  for name, records in pairs(root.realms) do
    if type(records) ~= "table" then
      root.realms[name] = nil
    else
      for id, record in pairs(records) do
        local below, above, hit = clean(record)
        if validItem(id) and (below or above) then
          record.hit = hit
        else
          records[id] = nil
        end
      end
      if next(records) == nil then root.realms[name] = nil end
    end
  end
end

-- This faction and realm's { [item id] = record }, made when `create` is set; nil when there is none.
local function records(create)
  if not root then return nil end
  local name = market()
  local t = root.realms[name]
  if type(t) ~= "table" and create then
    t = {}
    root.realms[name] = t
  end
  return type(t) == "table" and t or nil
end

-- ---------------------------------------------------------------------------
-- The alerts
-- ---------------------------------------------------------------------------
-- below, above, hit for an item's alert here: the prices (either may be nil) and which of them has gone off and not been made ready
-- again. Nothing at all when there is no alert.
function Alerts.Get(id)
  local t = records()
  local record = t and validItem(id) and t[id]
  if not record then return end
  local below, above, hit = clean(record)
  if below or above then return below, above, hit end
end

function Alerts.Has(id)
  local below, above = Alerts.Get(id)
  return below ~= nil or above ~= nil
end

-- The items with an alert here, by id.
function Alerts.List()
  local out = {}
  for id in pairs(records() or {}) do
    if Alerts.Has(id) then out[#out + 1] = id end
  end
  table.sort(out)
  return out
end

function Alerts.Count() return #Alerts.List() end

-- Sets the alert for an item, replacing any it had (and making it ready, whatever it had told): `below` and `above` are copper, either
-- may be nil but not both, and below must be under above. Returns true, or false and why: "item", "none", "price", "order".
function Alerts.Set(id, below, above)
  if not validItem(id) then return false, "item" end
  if below == nil and above == nil then return false, "none" end
  if (below ~= nil and not validPrice(below)) or (above ~= nil and not validPrice(above)) then return false, "price" end
  if below and above and below >= above then return false, "order" end
  local t = records(true)
  if not t then return false, "unavailable" end
  t[id] = { below = below, above = above }
  A.Bus.Fire("ALERTS_CHANGED", id)
  return true
end

-- Takes the alert away; whether there was one.
function Alerts.Clear(id)
  local t = records()
  if not (t and validItem(id) and t[id] ~= nil) then return false end
  t[id] = nil
  if next(t) == nil then root.realms[market()] = nil end
  A.Bus.Fire("ALERTS_CHANGED", id)
  return true
end

-- Every alert, on every faction and realm.
function Alerts.Reset()
  if not root then return end
  root.realms = {}
  pending, dirty = {}, false
  A.Bus.Fire("ALERTS_CHANGED")
end

-- ---------------------------------------------------------------------------
-- Saying what an alert is, in the words every list and message uses
-- ---------------------------------------------------------------------------
local function money(copper) return A.Format.Money(copper, { plain = true }) end

-- "at or below 1g 10s" for a side and its price.
function Alerts.Phrase(side, price)
  return (side == "below" and "at or below " or "at or above ") .. money(price)
end

-- "at or below 1g, at or above 2g 50s": what an alert watches for, from its prices (either may be nil).
function Alerts.Describe(below, above)
  local parts = {}
  if below then parts[#parts + 1] = Alerts.Phrase("below", below) end
  if above then parts[#parts + 1] = Alerts.Phrase("above", above) end
  return table.concat(parts, ", ")
end

-- ---------------------------------------------------------------------------
-- Looking at prices
-- ---------------------------------------------------------------------------
-- A scan saw `price` as the item's lowest. Returns "below" or "above" when that sets off the alert (it is also kept for Announce), and
-- nil otherwise. `reliable` is false for a look that may have missed some of the listings (see the top): then only a low price can
-- be called, and the alert is not made ready again.
function Alerts.Seen(id, price, reliable)
  local t = records()
  local record = t and validItem(id) and t[id]
  if not record then return nil end
  local below, above, hit = clean(record)
  if not (below or above) then return nil end
  if type(price) ~= "number" or price ~= price or price < 1 or price == math.huge then return nil end

  local side
  if below and price <= below then
    side = "below"
  elseif above and price >= above then
    side = "above"
  end
  if reliable == false and side ~= "below" then return nil end
  if not side then
    if hit then
      record.hit, dirty = nil, true
    end
    return nil
  end
  if hit == side then return nil end
  record.hit, dirty = side, true
  pending[#pending + 1] = { id = id, side = side, price = price, limit = side == "below" and below or above }
  return side
end

-- A key of a scan (this addon's own, which saves one per item, version of gear and pet) and its lowest price: only a plain item id counts.
function Alerts.Observe(key, price)
  if type(key) ~= "string" or not key:match("^%d+$") then return nil end
  return Alerts.Seen(tonumber(key), price)
end

-- The lowest of a scan entry's unit prices that is a price: a listing with none, or a zero, says nothing about what is for sale
-- (Depth.Summarize, which counts them, would let one hide the real lowest). nil when there is none.
local function lowest(entries)
  if type(entries) ~= "table" then return nil end
  local low
  for _, entry in ipairs(entries) do
    local price = type(entry) == "table" and tonumber(entry.price)
    if price and price >= 1 and (not low or price < low) then low = price end
  end
  return low
end

-- Auctionator's scan, as it hands it to ProcessScan: { [key] = { {price = unit price, available = count}, ... } }. `whole`: it is one
-- of Auctionator's whole scans (Sold.IsWhole), which has seen every version of every item. In any other, gear may have been seen in part
-- (see the top). Done in one go: it looks only at the items with an alert.
function Alerts.OnScan(scan, whole)
  if type(scan) ~= "table" then return end
  local t = records()
  if not t or next(t) == nil then return end
  local versions = (not whole) and A.Depth.VersionedIds(scan) or nil
  for id in pairs(t) do
    local key = string.format("%d", id)
    local low = lowest(scan[key])
    if low then
      local complete = whole or not (versions[key] or A.Depth.IsGear(id))
      Alerts.Seen(id, low, complete)
    end
  end
  Alerts.Announce()
end

-- Says what went off since the last call, in one ALERT_FIRED with { {id, side, price, limit}, ... } by item id; and tells the lists
-- that an alert's state has changed. Called when a scan has been looked at.
function Alerts.Announce()
  local list, changed = pending, dirty
  pending, dirty = {}, false
  if #list > 0 then
    table.sort(list, function(a, b) return a.id < b.id end)
    A.Bus.Fire("ALERT_FIRED", list)
  end
  if changed then A.Bus.Fire("ALERTS_CHANGED") end
end

function Alerts.DebugLines()
  local ids, told = Alerts.List(), 0
  for _, id in ipairs(ids) do
    if select(3, Alerts.Get(id)) then told = told + 1 end
  end
  local lines = { string.format("Price alerts for %s: %d set, %d gone off and waiting for the price to cross back", market(), #ids, told) }
  if Alerts.lastError then lines[#lines + 1] = "  last fault: " .. Alerts.lastError end
  return lines
end
