local ADDON, A = ...

-- The only file that knows how Auctionator stores its data. Everything here is
-- read-only: Almanac never writes into Auctionator's tables. Only
-- Auctionator.API.v1 is a promised-stable interface and it exposes just the
-- last price, so the saved tables are read directly and this module is the one
-- place to fix if Auctionator changes its format.
local Adapter = {}
A.Adapter = Adapter

local floor = math.floor

local function E() return A.env end

local function auctionator()
  local a = E().Auctionator
  if type(a) == "table" then return a end
end

-- ---------------------------------------------------------------------------
-- Readiness and access
-- ---------------------------------------------------------------------------
function Adapter.RealmData()
  local a = auctionator()
  if a and type(a.Database) == "table" and type(a.Database.db) == "table" then
    return a.Database.db
  end
  local all = E().AUCTIONATOR_PRICE_DATABASE
  local realm = a and a.State and a.State.CurrentRealm
  if type(all) == "table" and realm and type(all[realm]) == "table" then
    return all[realm]
  end
  return nil
end

function Adapter.IsReady()
  local a = auctionator()
  if not (a and type(a.State) == "table" and a.State.Loaded) then return false end
  return Adapter.RealmData() ~= nil
end

function Adapter.Realm()
  local a = auctionator()
  local realm = a and a.State and a.State.CurrentRealm
  if realm then return realm end
  local get = E().GetRealmName
  return get and get() or nil
end

function Adapter.HistoryDays()
  local a = auctionator()
  local config = a and a.Config
  if config and config.Get and config.Options and config.Options.PRICE_HISTORY_DAYS then
    local ok, value = pcall(config.Get, config.Options.PRICE_HISTORY_DAYS)
    if ok and tonumber(value) then return tonumber(value) end
  end
  return 21
end

-- ---------------------------------------------------------------------------
-- Keys
-- ---------------------------------------------------------------------------
-- "123" plain, "g:123:200" gear at item level 200, "gr:123:of Bear" legacy
-- suffix gear. Pet keys ("p:...") and anything else are not items we index.
function Adapter.ParseKey(key)
  if type(key) ~= "string" then return nil end
  local plain = key:match("^(%d+)$")
  if plain then return tonumber(plain), nil end
  local gid, ilvl = key:match("^g:(%d+):(%d+)$")
  if gid then return tonumber(gid), "g:" .. ilvl end
  local rid, suffix = key:match("^gr:(%d+):(.+)$")
  if rid then return tonumber(rid), "gr:" .. suffix end
  return nil
end

-- Every price key there is data for, once each, in no order: Auctionator's, and any the optional Zygor scan (Data/Zygor.lua)
-- has added. Nothing without Auctionator's database: Auctionator is the one required source.
function Adapter.Keys()
  local out, seen = {}, {}
  local realm = Adapter.RealmData()
  if not realm then return out end
  for key, value in pairs(realm) do
    if type(value) == "table" and Adapter.ParseKey(key) then
      out[#out + 1] = key
      seen[key] = true
    end
  end
  if A.Zygor then
    for _, key in ipairs(A.Zygor.Keys()) do
      if not seen[key] and Adapter.ParseKey(key) then out[#out + 1] = key end
    end
  end
  return out
end

-- Keys as the window lists them: the player's own, and the community seed's (Data/Seed.lua) where it has an item the player has
-- no price for. Only the window reads this. The website export, the long-term history and "New finds" use Keys, which
-- never includes the seed.
function Adapter.DisplayKeys()
  local out = Adapter.Keys()
  if not (A.Seed and A.Seed.Active()) then return out end
  local seen = {}
  for _, key in ipairs(out) do seen[key] = true end
  for _, key in ipairs(A.Seed.Keys()) do
    if not seen[key] and Adapter.ParseKey(key) then out[#out + 1] = key end
  end
  return out
end

-- How many price keys the player has of their own (Auctionator's and the optional Zygor scan's, which are what Keys lists).
-- Data/Seed.lua opens the community seed only while this is small.
function Adapter.OwnKeyCount()
  return #Adapter.Keys()
end

-- index.items[itemID] = { keys = {base first, then variants sorted}, base = "123"|nil }
function Adapter.BuildIndex()
  local index = { items = {}, count = 0 }
  for _, key in ipairs(Adapter.DisplayKeys()) do
    local id, variant = Adapter.ParseKey(key)
    local item = index.items[id]
    if not item then
      item = { keys = {}, base = nil }
      index.items[id] = item
      index.count = index.count + 1
    end
    item.keys[#item.keys + 1] = key
    if not variant then item.base = key end
  end
  for _, item in pairs(index.items) do
    if #item.keys > 1 then
      local base = item.base
      table.sort(item.keys, function(a, b)
        if a == base then return b ~= base end
        if b == base then return false end
        return a < b
      end)
    end
  end
  return index
end

-- ---------------------------------------------------------------------------
-- Price series
-- ---------------------------------------------------------------------------
local function dayValue(t, day)
  if type(t) ~= "table" then return nil end
  local v = t[tostring(day)]
  if v == nil then v = t[day] end
  return v
end

-- { key, last, days = { {day, low, high, qty}... ascending } } from Auctionator's own tables.
-- Auctionator only stores "l" on days where the low differs from "h", so the
-- daily low is l[day] or h[day]. "a" is missing in databases from before
-- December 2020.
local function auctionatorSeries(key)
  local realm = Adapter.RealmData()
  local entry = realm and realm[key]
  if type(entry) ~= "table" then return nil end

  local seen, days = {}, {}
  for _, source in ipairs({ entry.h, entry.l }) do
    if type(source) == "table" then
      for dayKey in pairs(source) do
        local day = tonumber(dayKey)
        if day and not seen[day] then
          seen[day] = true
          days[#days + 1] = day
        end
      end
    end
  end
  table.sort(days)

  if #days == 0 and entry.m == nil then return nil end

  local out = {}
  for i, day in ipairs(days) do
    local high = dayValue(entry.h, day)
    local low = dayValue(entry.l, day) or high
    out[i] = { day = day, low = low, high = high or low, qty = dayValue(entry.a, day) }
  end
  return { key = key, last = entry.m, days = out }
end

local function lastDayOf(series)
  local d = series.days[#series.days]
  return d and d.day or -1
end

-- When Auctionator's newest scan (browse or full) was made, or nil.
function Adapter.OwnScanTime()
  local a = auctionator()
  local state = E().AUCTIONATOR_SAVEDVARS or (a and a.SavedState)
  if type(state) ~= "table" then return nil end
  local newest = math.max(tonumber(state.TimeOfLastBrowseScan) or 0, tonumber(state.TimeOfLastReplicateScan) or 0,
    tonumber(state.TimeOfLastGetAllScan) or 0)
  return newest > 0 and newest or nil
end

-- Auctionator's days and Zygor's for one key as one series. A day both have takes the lowest low, the highest high and the
-- larger quantity, which is what a second scan on a day does to Auctionator's own record. The last price is the one with
-- the later day; on the same day, the one from the scan that was made last. Auctionator keeps no time per item, only for
-- its scans as a whole, so a browse scan that did not cover this item still counts as later than Zygor's scan of it: the
-- tie can then go to the older price of the two. That needs a same-day tie and a partial scan, and costs hours, not days.
local function merge(own, extra)
  local byDay, order = {}, {}
  for _, source in ipairs({ own, extra }) do
    for _, d in ipairs(source.days) do
      local m = byDay[d.day]
      if not m then
        byDay[d.day] = { day = d.day, low = d.low, high = d.high, qty = d.qty }
        order[#order + 1] = d.day
      else
        m.low, m.high = math.min(m.low, d.low), math.max(m.high, d.high)
        if d.qty and (not m.qty or d.qty > m.qty) then m.qty = d.qty end
      end
    end
  end
  table.sort(order)
  local days = {}
  for i, day in ipairs(order) do days[i] = byDay[day] end
  local last = own.last
  local ownDay, extraDay = lastDayOf(own), lastDayOf(extra)
  if last == nil or extraDay > ownDay then
    last = extra.last
  elseif extraDay == ownDay then
    local zygor = A.Zygor and A.Zygor.LastScan()          -- the same day: whichever scan was made last
    if zygor and zygor > (Adapter.OwnScanTime() or 0) then last = extra.last end
  end
  return { key = own.key, last = last, days = days }
end

-- The newest day Auctionator itself has a price for the key (Zygor's days not counted), or nil.
function Adapter.OwnLastDay(key)
  local realm = Adapter.RealmData()
  local entry = realm and realm[key]
  if type(entry) ~= "table" or type(entry.h) ~= "table" then return nil end
  local newest
  for dayKey in pairs(entry.h) do
    local day = tonumber(dayKey)
    if day and (not newest or day > newest) then newest = day end
  end
  return newest
end

-- Auctionator's series for the key, with the optional Zygor scan's days merged in where it has any.
function Adapter.GetSeries(key)
  local own = auctionatorSeries(key)
  local extra = A.Zygor and A.Zygor.Series(key)
  if not extra then return own end
  if not own then return extra end
  return merge(own, extra)
end

-- GetSeries, with the community seed's days (Data/Seed.lua) added where the player has none. The player's own day always
-- stands as it is; the price shown (last) is the one from the newest day, the player's own when both have the same newest
-- day. The result says how many seed days it used in `seed`; a series that used none is GetSeries' own. Only the window reads
-- this: the export and the long-term history use GetSeries.
function Adapter.DisplaySeries(key)
  local own = Adapter.GetSeries(key)
  local seed = A.Seed and A.Seed.Active() and A.Seed.Series(key)
  if not seed then return own end
  if not own then
    seed.seed = #seed.days
    return seed
  end
  local have, days, used = {}, {}, 0
  for _, d in ipairs(own.days) do
    have[d.day] = true
    days[#days + 1] = d
  end
  for _, d in ipairs(seed.days) do
    if not have[d.day] then
      days[#days + 1] = d
      used = used + 1
    end
  end
  if used == 0 then return own end
  table.sort(days, function(x, y) return x.day < y.day end)
  local last = own.last
  if lastDayOf(seed) > lastDayOf(own) then last = seed.last end
  return { key = own.key, last = last, days = days, seed = used, ownFirst = own.days[1] and own.days[1].day,
    ownLast = own.days[#own.days] and own.days[#own.days].day }
end

-- ---------------------------------------------------------------------------
-- Time
-- ---------------------------------------------------------------------------
local function day0()
  local a = auctionator()
  local constants = a and a.Constants
  if constants and constants.SCAN_DAY_0 then return constants.SCAN_DAY_0 end
  local timeFn = E().time or os.time
  return timeFn({ year = 2020, month = 1, day = 1, hour = 0 })
end

function Adapter.DayToTime(day) return day0() + day * 86400 end
function Adapter.TimeToDay(t) return floor((t - day0()) / 86400) end

function Adapter.Today()
  local timeFn = E().time or os.time
  return Adapter.TimeToDay(timeFn())
end

-- Newest scan Auctionator recorded. `newestDay` (optional) is the newest day
-- present in the price data, used when no scan timestamp survives.
function Adapter.LastScan(newestDay)
  local a = auctionator()
  local state = E().AUCTIONATOR_SAVEDVARS or (a and a.SavedState)
  local browse, full
  if type(state) == "table" then
    browse = tonumber(state.TimeOfLastBrowseScan)
    local replicate = tonumber(state.TimeOfLastReplicateScan)
    local getAll = tonumber(state.TimeOfLastGetAllScan)
    full = math.max(replicate or 0, getAll or 0)
    if full == 0 then full = nil end
  end
  local result = { browse = browse, full = full }
  if browse or full then
    if (full or 0) >= (browse or 0) then
      result.time, result.kind = full, "full"
    else
      result.time, result.kind = browse, "browse"
    end
  elseif newestDay then
    result.time, result.kind = Adapter.DayToTime(newestDay), "data"
  end
  -- the optional Zygor scan (Data/Zygor.lua) counts when it is the newest
  local zygor = A.Zygor and A.Zygor.LastScan()
  if zygor then
    result.zygor = zygor
    if not result.time or zygor > result.time then result.time, result.kind = zygor, "zygor" end
  end
  return result
end

-- ---------------------------------------------------------------------------
-- Other Auctionator data
-- ---------------------------------------------------------------------------
-- Auctions the player posted (not sales): { {time, price, quantity, bidPrice} } oldest first.
function Adapter.PostingHistory(itemID)
  local history = E().AUCTIONATOR_POSTING_HISTORY
  local out = {}
  if type(history) ~= "table" then return out end
  for key, rows in pairs(history) do
    if type(rows) == "table" and Adapter.ParseKey(key) == itemID then
      for _, row in ipairs(rows) do
        if type(row) == "table" and row.time then
          out[#out + 1] = { time = row.time, price = row.price, quantity = row.quantity, bidPrice = row.bidPrice }
        end
      end
    end
  end
  table.sort(out, function(x, y) return x.time < y.time end)
  return out
end

-- Every posting for every item: { {itemID, time, price, quantity, bidPrice} } oldest first.
function Adapter.AllPostings()
  local history = E().AUCTIONATOR_POSTING_HISTORY
  local out = {}
  if type(history) ~= "table" then return out end
  for key, rows in pairs(history) do
    local itemID = type(rows) == "table" and Adapter.ParseKey(key)
    if itemID then
      for _, row in ipairs(rows) do
        if type(row) == "table" and row.time and row.price then
          out[#out + 1] = {
            itemID = itemID, time = row.time, price = row.price,
            quantity = row.quantity or 1, bidPrice = row.bidPrice,
          }
        end
      end
    end
  end
  table.sort(out, function(x, y)
    if x.time ~= y.time then return x.time < y.time end
    return x.itemID < y.itemID
  end)
  return out
end

function Adapter.ShoppingLists()
  local lists = E().AUCTIONATOR_SHOPPING_LISTS
  local out = {}
  if type(lists) ~= "table" then return out end
  for _, list in ipairs(lists) do
    if type(list) == "table" and type(list.name) == "string" then
      local items = {}
      for _, term in ipairs(type(list.items) == "table" and list.items or {}) do
        if type(term) == "string" then items[#items + 1] = term end
      end
      out[#out + 1] = { name = list.name, items = items }
    end
  end
  return out
end

-- Shopping list entries are Auctionator advanced-search strings:
-- `"Exact Name";category;minilvl;...` (fields separated by ';').
function Adapter.ParseSearchTerm(term)
  local query = (tostring(term or ""):match("^([^;]*)")) or ""
  local quoted = query:match('^"(.*)"$')
  if quoted then return { query = quoted, exact = true } end
  return { query = query, exact = false }
end

-- Auctionator's saved recent searches (its Shopping tab and its item-link search write them), newest first, as plain search text:
-- quotes and advanced-search filters are dropped, and a search that is only filters (a category, a price) has no text and is
-- left out.
function Adapter.RecentSearches()
  local saved = E().AUCTIONATOR_RECENT_SEARCHES
  local out = {}
  if type(saved) ~= "table" then return out end
  for _, term in ipairs(saved) do
    if type(term) == "string" then
      local query = Adapter.ParseSearchTerm(term).query
      if query ~= "" then out[#out + 1] = query end
    end
  end
  return out
end

-- The plain search text of every term in the Auctionator shopping lists, in list order.
function Adapter.ShoppingTerms()
  local out = {}
  for _, list in ipairs(Adapter.ShoppingLists()) do
    for _, term in ipairs(list.items) do
      local query = Adapter.ParseSearchTerm(term).query
      if query ~= "" then out[#out + 1] = query end
    end
  end
  return out
end
