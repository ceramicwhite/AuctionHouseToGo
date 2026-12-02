local ADDON, A = ...

-- Auction House To Go's own scan: what lets it show prices with no Auctionator installed. It has two methods (Scanner.Method):
--  * "browse" (the default): the scan Auctionator's own default scan makes, item by item, page by page (see "The browse scan" below).
--  * "full": it asks the game for the Auction House's whole list at once (C_AuctionHouse.ReplicateItems, the "replicate" scan
--    Auctionator's Full Scan button uses when it is set to that), and reads it a slice a frame so the game never stalls. On the
--    Forever client this list was never sent when it was asked for, which is why browse is the default.
-- Either way the lowest price of each item is kept and handed to Data/ScanStore.lua, which keeps it and adds it to the item's price
-- history.
--
-- The game lets one full-list scan through every 15 minutes, as Auctionator keeps to as well, so a scan too soon is turned away
-- here with the time left instead of being asked of the server. (A browse scan has no wait.) When Auctionator is installed it scans and this does not (the
-- Auction House To Go tab's button and the automatic scan both press Auctionator's own button instead: Core/AutoScan.lua);
-- this file does not look at Auctionator at all.
--
-- The list is read the way Auctionator reads it: GetReplicateItemInfo(i) for i from 0 gives, among 18 values, the stack's count
-- (3rd), its buyout price (10th) and the item's id (17th); the price of one is buyout / count. Pets, auctions with no buyout
-- and rows with no item are left out. A weapon or armor at or above item level 168 also gets a key of its own with its item
-- level ("g:123:200"), as Auctionator keys it; its base key ("123") has the lowest price of all its variants.
local Scanner = {}
A.Scanner = Scanner

Scanner.COOLDOWN = 15 * 60       -- seconds the game keeps between full scans
Scanner.TIMEOUT = 60             -- seconds to wait for the game's answer to the request
Scanner.LOAD_WAIT = 3            -- seconds to give the game to load the item data of gear whose item level it could not say
Scanner.GEAR_LEVEL = 168         -- Auctionator's ITEM_LEVEL_THRESHOLD
Scanner.BROWSE_STALL = 30        -- seconds with no word from the Auction House after which a browse scan is given up
Scanner.BATCH = 500              -- a browse result list this short is a new search (Auctionator's SummaryBatchSize)
Scanner.state = "idle"           -- idle | waiting | reading | saving | done | failed
Scanner.events = {}              -- [event] = whether the game let the scanner listen to it
Scanner.message = nil            -- why the last scan failed

local CHUNK, BUDGET_MS = 1000, 8 -- rows read per frame at most, and the milliseconds one frame may spend on it
local MAX_ID, MAX_PRICE = 99999999, 100000000000
local PET_CAGE = 82800           -- every battle pet is sold in this item; pets are not indexed
local READ, SAVE = 0.7, 0.3      -- the shares of the progress bar: reading the list, saving the prices
local floor = math.floor

local run                        -- the scan under way (or the last one): { id, started, total, i, agg, ... }
local runs = 0
local registered = false
local last                       -- the last scan that finished: { time, auctions, items, skipped, seconds }

local function now()
  local t = A.env.time
  return t and t() or 0
end

local function api() return A.env.C_AuctionHouse end

-- The scan method: "browse" (the default: what Auctionator's own scan does, item by item) or "full" (the game's whole list at once, one
-- every 15 minutes). On the Forever client the full list was never sent when it was asked for, which is why browse is the default.
function Scanner.Method()
  return A.Get("scanMethod") == "full" and "full" or "browse"
end

local function fullSupported()
  local c = api()
  return type(c) == "table" and type(c.ReplicateItems) == "function" and type(c.GetNumReplicateItems) == "function"
    and type(c.GetReplicateItemInfo) == "function"
end

local function browseSupported()
  local c = api()
  return type(c) == "table" and type(c.SendBrowseQuery) == "function" and type(c.GetBrowseResults) == "function"
    and type(c.HasFullBrowseResults) == "function" and type(c.RequestMoreBrowseResults) == "function"
end

function Scanner.Supported()
  if Scanner.Method() == "full" then return fullSupported() end
  return browseSupported()
end

local function auctionHouseOpen()
  local frame = A.env.AuctionHouseFrame
  if type(frame) ~= "table" or type(frame.IsShown) ~= "function" then return false end
  local ok, shown = pcall(frame.IsShown, frame)
  return ok and shown and true or false
end

function Scanner.State() return Scanner.state end
function Scanner.Message() return Scanner.message end
function Scanner.Result() return last end

-- Seconds until the game would take another full scan: 0 when it would. A request time in the future (the clock was set
-- back) counts as just made, so the wait is never more than the 15 minutes. Auctionator takes a scan only when MORE than
-- 15 minutes have passed, and so does this: at exactly 15 minutes there is still a second to wait.
function Scanner.Remaining()
  if Scanner.Method() ~= "full" then return 0 end          -- the game's 15 minutes are for the full list; a browse scan has none
  local at = A.ScanStore.Requested()
  if not at then return 0 end
  local elapsed = math.max(0, now() - at)
  if elapsed > Scanner.COOLDOWN then return 0 end
  return math.max(1, Scanner.COOLDOWN - elapsed)
end

local function busy() return Scanner.state == "waiting" or Scanner.state == "reading" or Scanner.state == "saving" end
function Scanner.Busy() return busy() end

-- true, or false and why: "unsupported" (the client has no replicate scan) | "closed" (the Auction House is not open) |
-- "busy" (a scan is under way) | "cooldown" (and how many seconds are left).
function Scanner.CanScan()
  if not Scanner.Supported() then return false, "unsupported" end
  if not auctionHouseOpen() then return false, "closed" end
  if busy() then return false, "busy" end
  local left = Scanner.Remaining()
  if left > 0 then return false, "cooldown", left end
  return true
end

-- Whether the automatic scan may start now: a scan is possible, and the player's interval has passed since the last one.
function Scanner.AutoReady()
  if not Scanner.CanScan() then return false end
  local interval = (tonumber(A.Get("scanInterval")) or 15) * 60
  local at = A.ScanStore.LastScan()
  return not at or now() - at >= interval
end

-- ---------------------------------------------------------------------------
-- Progress, for the Auction House tab
-- ---------------------------------------------------------------------------
local fraction = 0

local TEXT = {
  idle = "Ready to scan.",
  waiting = "Waiting for the Auction House to send its list...",
  done = "Done.",
}

-- { state, fraction (0 to 1), text, done, total } for the scan under way or the last one.
function Scanner.Progress()
  local state = Scanner.state
  local text = TEXT[state]
  local done, total
  if state == "reading" and run and run.loading then
    text = "Loading item data for gear..."
  elseif state == "reading" and run and run.kind == "browse" then
    text = string.format("Reading the Auction House: %s items so far", A.Format.Count(run.seen or 0))
  elseif state == "reading" and run then
    done, total = math.min(run.i - 1, run.total), run.total
    text = string.format("Reading auctions: %s of %s", A.Format.Count(done), A.Format.Count(total))
  elseif state == "saving" then
    text = "Saving prices..."
  elseif state == "failed" then
    text = Scanner.message or "The scan did not finish."
  end
  return { state = state, fraction = fraction, text = text or "", done = done, total = total }
end

local function changed(newFraction)
  if newFraction then fraction = newFraction end
  A.Bus.Fire("SCAN_STATE")
end

-- ---------------------------------------------------------------------------
-- Ending a scan
-- ---------------------------------------------------------------------------
local function fail(r, why)
  if run ~= r or Scanner.state == "failed" then return end      -- (a save that raised an error says so twice: once is enough)
  Scanner.state, Scanner.message = "failed", why
  r.agg, r.gear, r.pending, r.wanted = nil, nil, nil, nil
  A.Print(why)
  changed()
end

-- `quiet`: the game is closing (Flush), so nothing is said and nothing is read again.
local function succeed(r, stats, quiet)
  if run ~= r then return end
  local seconds = math.max(0, now() - r.started)
  last = { time = r.time, auctions = r.auctions, items = stats.items, skipped = r.skipped, unresolved = r.unresolved or 0,
    seconds = seconds }
  Scanner.state, Scanner.message = "done", nil
  r.agg, r.gear, r.pending, r.wanted = nil, nil, nil, nil
  if quiet then return end
  if r.kind == "browse" then
    A.Print(string.format("Scan done: %s items priced (%s listed).", A.Format.Count(stats.items), A.Format.Count(r.auctions)))
  else
    A.Print(string.format("Scan done: %s items priced from %s auctions.", A.Format.Count(stats.items), A.Format.Count(r.auctions)))
  end
  changed(1)
  -- the window and everything built from the prices read them again
  if A.Controller and A.Controller.CheckForNewData then A.Controller.CheckForNewData(true) end
end

-- ---------------------------------------------------------------------------
-- Reading the list
-- ---------------------------------------------------------------------------
-- One stack at `unit` copper each, `count` of them, added to its key's { lowest, how many at it, how many in all }.
local function add(agg, key, unit, count)
  local row = agg[key]
  if not row then
    agg[key] = { unit, count, count }
    return
  end
  row[3] = row[3] + count
  if unit < row[1] then
    row[1], row[2] = unit, count
  elseif unit == row[1] then
    row[2] = row[2] + count
  end
end

local function isGear(r, id)
  local known = r.gear[id]
  if known == nil then
    local c = A.env.C_Item
    local class
    if c and c.GetItemInfoInstant then class = select(6, c.GetItemInfoInstant(id)) end
    local item = A.env.Enum and A.env.Enum.ItemClass
    local weapon, armor, profession = item and item.Weapon or 2, item and item.Armor or 4, item and item.Profession or 19
    known = class == weapon or class == armor or class == profession
    r.gear[id] = known
  end
  return known
end

-- One row of the list: the item's id, the price of one, and how many are in the stack; nil when it is not an auction of an item
-- that can be priced (no item, a pet, no buyout, an empty stack, a price the saved file could not hold).
local function rowOf(index)
  local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, id = api().GetReplicateItemInfo(index)
  if type(id) ~= "number" or id < 1 or id > MAX_ID or id == PET_CAGE
    or type(count) ~= "number" or count < 1 or type(buyout) ~= "number" or buyout < 1 then
    return nil
  end
  local unit = math.max(1, floor(buyout / count + 0.5))
  if unit > MAX_PRICE then return nil end
  return id, unit, count
end

-- The item level of the row's item, as Auctionator keys gear on it; nil while the game has not loaded the item.
local function levelOf(index)
  local c = api()
  local item = A.env.C_Item
  local link = c.GetReplicateItemLink and c.GetReplicateItemLink(index)
  local level = link and item and item.GetDetailedItemLevelInfo and item.GetDetailedItemLevelInfo(link)
  return type(level) == "number" and floor(level) or nil
end

local function readRow(r, index)
  local id, unit, count = rowOf(index)
  if not id then
    r.skipped = r.skipped + 1
    return
  end
  r.auctions = r.auctions + 1
  add(r.agg, tostring(id), unit, count)
  if isGear(r, id) then
    local level = levelOf(index)
    if level then
      if level >= Scanner.GEAR_LEVEL then add(r.agg, "g:" .. id .. ":" .. level, unit, count) end
    else
      r.pending[#r.pending + 1] = index        -- the game has not loaded this item: asked for, and looked at again
      r.wanted[id] = true
    end
  end
end

local save

-- The gear whose item level was not known when its row was read: the game has had a few seconds to load it, so ask again. What it
-- still cannot say keeps its base key (which already has the price) and goes without a key of its own.
local function retrySlice(r)
  if run ~= r or Scanner.state ~= "reading" then return end
  if not auctionHouseOpen() then
    fail(r, "The Auction House closed before the scan finished.")
    return
  end
  local ok, err = pcall(function()
    r.j = A.RunBudgeted(r.j, #r.pending, CHUNK, BUDGET_MS, function(k)
      local index = r.pending[k]
      local id, unit, count = rowOf(index)
      local level = id and levelOf(index)
      if not level then
        r.unresolved = r.unresolved + 1
      elseif level >= Scanner.GEAR_LEVEL then
        add(r.agg, "g:" .. id .. ":" .. level, unit, count)
      end
    end)
  end)
  if not ok then
    fail(r, "The scan stopped on an error: " .. tostring(err))
    return
  end
  if r.j <= #r.pending then
    A.After(0, function() retrySlice(r) end)
  else
    save(r)
  end
end

-- The whole list has been read: save it, after giving the game a moment to load the gear it could not say the level of.
local function readDone(r)
  if #r.pending == 0 then
    save(r)
    return
  end
  r.loading, r.j = true, 1
  local item = A.env.C_Item
  if item and item.RequestLoadItemDataByID then
    for id in pairs(r.wanted) do pcall(item.RequestLoadItemDataByID, id) end
  end
  changed(READ)
  A.After(Scanner.LOAD_WAIT, function() retrySlice(r) end)
end

save = function(r)
  r.loading = nil
  if next(r.agg) == nil then
    fail(r, "The Auction House listed auctions, but none of them could be priced, so there was nothing to save.")
    return
  end
  Scanner.state = "saving"
  local info = { time = r.time, day = r.day, auctions = r.auctions, seconds = math.max(0, now() - r.started) }
  r.info = info
  changed(READ)
  local opts = {
    onProgress = function(done, total)
      if run == r and Scanner.state == "saving" then changed(READ + SAVE * (total > 0 and done / total or 1)) end
    end,
    onDone = function(stats) succeed(r, stats) end,
    noDepth = r.kind == "browse",
    onAbort = function(why, err)
      fail(r, why == "erased" and "The prices were erased while the scan was being saved, so it was not kept."
        or ("The scan stopped on an error: " .. tostring(err)))
    end,
  }
  local ok, status = pcall(A.ScanStore.Save, r.agg, info, opts)
  if not ok then
    fail(r, "The scan stopped on an error: " .. tostring(status))
  elseif status == "unavailable" then
    fail(r, "The scan could not be saved: Auction House To Go's saved data is not loaded.")
  end
end

local function readSlice(r)
  if run ~= r or Scanner.state ~= "reading" then return end
  if not auctionHouseOpen() then
    fail(r, "The Auction House closed before the scan finished.")
    return
  end
  local ok, err = pcall(function()
    r.i = A.RunBudgeted(r.i, r.total, CHUNK, BUDGET_MS, function(k) readRow(r, k - 1) end)
  end)
  if not ok then
    fail(r, "The scan stopped on an error: " .. tostring(err))
    return
  end
  if r.i <= r.total then
    changed(0.02 + (READ - 0.02) * ((r.i - 1) / r.total))
    A.After(0, function() readSlice(r) end)
  else
    readDone(r)
  end
end

-- The game has sent the list (REPLICATE_ITEM_LIST_UPDATE).
local function onList()
  local r = run
  if not r or r.kind == "browse" or Scanner.state ~= "waiting" then return end   -- not a full-list scan asked for here (or one given up on)
  local ok, total = pcall(api().GetNumReplicateItems)
  if not ok then
    fail(r, "The scan stopped on an error: " .. tostring(total))
    return
  end
  total = tonumber(total) or 0
  if total < 1 then
    fail(r, "The Auction House listed no auctions, so there was nothing to save.")
    return
  end
  r.total, r.i, r.agg, r.gear, r.pending, r.wanted = total, 1, {}, {}, {}, {}
  r.auctions, r.skipped, r.unresolved = 0, 0, 0
  r.time = now()
  r.day = A.Adapter.TimeToDay(r.time)
  Scanner.state = "reading"
  changed(0.02)
  A.After(0, function() readSlice(r) end)
end

local function onClosed()
  local r = run
  if r and (Scanner.state == "waiting" or Scanner.state == "reading") then
    fail(r, "The Auction House closed before the scan finished.")
  end
end

-- ---------------------------------------------------------------------------
-- The browse scan (Auctionator's default scan, Source_ModernAH/IncrementalScan)
-- ---------------------------------------------------------------------------
-- An empty browse query is sent. The game answers with the first page of results (AUCTION_HOUSE_BROWSE_RESULTS_UPDATED, and
-- GetBrowseResults has them), each with the item's key, its lowest price and how many are listed. Until HasFullBrowseResults says
-- it has sent them all, the next page is asked for (RequestMoreBrowseResults) and arrives with AUCTION_HOUSE_BROWSE_RESULTS_ADDED. The
-- game throttles the messages it takes, so each is sent only when IsThrottledMessageSystemReady says so (Auctionator keeps a queue
-- for this; here the scan has only the one message in flight at a time, so waiting for it is the queue). A browse result does not
-- say how many sit at the lowest price, so no count at the lowest price is recorded for it.
local function browseActive()
  return run ~= nil and run.kind == "browse" and (Scanner.state == "waiting" or Scanner.state == "reading")
end

-- Sends a message to the game when its message system is ready, polling a few times a second for up to thirty seconds.
local function sendWhenReady(r, send)
  local function attempt(n)
    if run ~= r or not browseActive() then return end
    local c = api()
    local ready = true
    if type(c.IsThrottledMessageSystemReady) == "function" then
      local ok, value = pcall(c.IsThrottledMessageSystemReady)
      ready = not ok or value ~= false
    end
    if ready then
      local ok, err = pcall(send)
      if not ok then fail(r, "The game refused the scan request: " .. tostring(err)) end
      return
    end
    if n >= 150 then
      fail(r, "The Auction House is not taking requests at the moment. Try again in a moment.")
      return
    end
    A.After(0.2, function() attempt(n + 1) end)
  end
  attempt(1)
end

-- Gives the scan up when the Auction House has said nothing for BROWSE_STALL seconds.
local function watch(r)
  local timer = A.env.C_Timer
  if not (timer and timer.After) then return end
  timer.After(5, function()
    if run ~= r or not browseActive() then return end
    if now() - r.activity > Scanner.BROWSE_STALL then
      if r.retried then
        fail(r, "The Auction House did not answer the scan. Try again in a moment.")
        return
      end
      -- the first silence: the message may have been dropped (the game drops what it is not ready for), so it is sent once more
      r.retried, r.activity = true, now()
      sendWhenReady(r, function()
        if r.gotFirst then api().RequestMoreBrowseResults() else api().SendBrowseQuery({ searchString = "", sorts = {}, filters = {}, itemClassFilters = {} }) end
      end)
    end
    watch(r)
  end)
end

local function browseFraction(r)
  local expected = r.expected or 0
  local share = expected > 0 and math.min(0.97, (r.seen or 0) / expected) or 0.5
  return 0.02 + (READ - 0.02) * share
end

-- The rows of one page of results: each item's key, lowest price and quantity listed. Pets are not indexed. A weapon or armor at or
-- above the item level Auctionator keys gear on also gets its own key; the base key has the lowest price of all its variants.
local function browseRows(r, results)
  for _, result in ipairs(results) do
    local key = type(result) == "table" and result.itemKey
    if type(key) == "table" then
      local id, price, quantity = key.itemID, result.minPrice, result.totalQuantity
      local pet = key.battlePetSpeciesID
      if type(id) == "number" and id >= 1 and id <= MAX_ID and type(price) == "number" and price >= 1 and price <= MAX_PRICE
        and type(quantity) == "number" and quantity >= 1 and (pet == nil or pet == 0) then
        price = math.max(1, floor(price + 0.5))
        r.seen = r.seen + 1
        r.listed = r.listed + quantity
        add(r.agg, tostring(id), price, quantity)
        local level = tonumber(key.itemLevel)
        if level and level >= Scanner.GEAR_LEVEL and isGear(r, id) then
          add(r.agg, "g:" .. id .. ":" .. floor(level), price, quantity)
        end
      end
    end
  end
end

local function browseDone(r)
  r.time = now()
  r.day = A.Adapter.TimeToDay(r.time)
  r.auctions = r.listed
  save(r)
end

-- After a page: the next one if the game has more, else the scan is whole.
local function browseNext(r)
  r.activity = now()
  local c = api()
  local ok, full = pcall(c.HasFullBrowseResults)
  if not ok then
    fail(r, "The scan stopped on an error: " .. tostring(full))
    return
  end
  if full then
    browseDone(r)
    return
  end
  Scanner.state = "reading"
  changed(browseFraction(r))
  sendWhenReady(r, function() c.RequestMoreBrowseResults() end)
end

-- Anything that goes wrong while taking a page ends the scan with a message instead of leaving it stuck.
local function guarded(r, fn)
  local ok, err = pcall(fn)
  if not ok then fail(r, "The scan stopped on an error: " .. tostring(err)) end
end

local function onBrowseUpdated()
  local r = run
  if not browseActive() or not r.sent then return end             -- not this scan's: someone browsing the Auction House
  guarded(r, function()
    local ok, results = pcall(api().GetBrowseResults)
    if not ok or type(results) ~= "table" then return end
    -- A list this long is not a new search, the game's list growing: unless it is the first the scan has had, which is taken however long
    if #results > Scanner.BATCH and r.gotFirst then return end
    r.gotFirst = true
    r.agg, r.gear, r.seen, r.listed = {}, {}, 0, 0
    Scanner.state = "reading"
    browseRows(r, results)
    changed(browseFraction(r))
    browseNext(r)
  end)
end

local function onBrowseAdded(_, results)
  local r = run
  if not browseActive() or not r.sent or type(results) ~= "table" then return end
  guarded(r, function()
    Scanner.state = "reading"
    browseRows(r, results)
    changed(browseFraction(r))
    browseNext(r)
  end)
end

local function onBrowseFailure()
  local r = run
  if browseActive() then fail(r, "The Auction House did not take the scan request. Try again in a moment.") end
end

local function startBrowse(r)
  r.kind = "browse"
  r.agg, r.gear, r.seen, r.listed = {}, {}, 0, 0
  r.activity = now()
  r.expected = A.ScanStore.Count()                    -- how many items to expect: what is known of this market
  if r.expected == 0 then r.expected = #A.Adapter.Keys() end
  A.Print("Scanning the Auction House. This takes a little while.")
  changed(0)
  sendWhenReady(r, function()
    r.sent = true
    api().SendBrowseQuery({ searchString = "", sorts = {}, filters = {}, itemClassFilters = {} })
  end)
  watch(r)
  return "started"
end

-- ---------------------------------------------------------------------------
-- Starting
-- ---------------------------------------------------------------------------
-- Asks the game for the Auction House's list. Returns "started", or why not (see CanScan) and, for "cooldown", the seconds left.
function Scanner.Start()
  local ok, why, left = Scanner.CanScan()
  if not ok then return why, left end
  runs = runs + 1
  local r = { id = runs, started = now(), kind = Scanner.Method() }
  run = r
  Scanner.state, Scanner.message = "waiting", nil
  if r.kind == "browse" then
    startBrowse(r)
    return Scanner.state == "failed" and "failed" or "started"      -- (a refused query has already ended it)
  end
  local asked, err = pcall(api().ReplicateItems)
  if not asked then
    fail(r, "The game refused the scan request" .. (err and (": " .. tostring(err)) or ".") )
    return "failed"
  end
  A.ScanStore.SetRequested(r.started)           -- the game's 15 minutes run from here
  A.Print("Scanning the Auction House. This takes a little while.")
  changed(0)
  local timer = A.env.C_Timer
  if timer and timer.After then              -- without a timer the wait would end at once
    timer.After(Scanner.TIMEOUT, function()
      if run == r and Scanner.state == "waiting" then
        fail(r, "The Auction House did not answer. The game allows one full scan every 15 minutes: try again after that.")
      end
    end)
  end
  return "started"
end

-- Gives up on a scan that is waiting for the list or reading it. Returns whether there was one.
function Scanner.Cancel()
  if Scanner.state ~= "waiting" and Scanner.state ~= "reading" then return false end
  if run then run.agg, run.gear, run.pending, run.wanted = nil, nil, nil, nil end
  run, Scanner.state, Scanner.message = nil, "idle", nil
  changed(0)
  return true
end

-- The Auction House tab has shown the end of the last scan (done, or why it failed): back to ready.
function Scanner.Acknowledge()
  if Scanner.state == "done" or Scanner.state == "failed" then
    Scanner.state, Scanner.message, fraction = "idle", nil, 0
    changed()
  end
end

-- At logout there are no later frames: a scan being saved is saved now, all of it, so the saved file carries it.
function Scanner.Flush()
  local r = run
  if not r or Scanner.state ~= "saving" or not r.agg or not r.info then return end
  A.ScanStore.Save(r.agg, r.info, { now = true, noDepth = r.kind == "browse", onDone = function(stats) succeed(r, stats, true) end })
end

-- Listens for the game's answer. Safe to call twice.
function Scanner.Install()
  if registered then return end
  registered = true
  -- whether the game knows each event is kept for /ahtg debug: an event the client does not have cannot be listened to
  local function listen(event, fn) Scanner.events[event] = A.RegisterEvent(event, fn) and true or false end
  listen("REPLICATE_ITEM_LIST_UPDATE", onList)
  listen("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", onBrowseUpdated)
  listen("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", onBrowseAdded)
  listen("AUCTION_HOUSE_BROWSE_FAILURE", onBrowseFailure)
  listen("AUCTION_HOUSE_CLOSED", onClosed)
end

-- Lines for /ahtg debug.
function Scanner.DebugLines()
  local method = Scanner.Method()
  local lines
  if not Scanner.Supported() then
    lines = { string.format("Scanner: not available (method %s: this client has no %s)", method,
      method == "full" and "C_AuctionHouse.ReplicateItems" or "C_AuctionHouse.SendBrowseQuery and its results functions") }
  else
    lines = { string.format("Scanner: available, method %s, %s%s", method, Scanner.state,
      Scanner.message and (" (" .. Scanner.message .. ")") or "") }
    if method == "full" then
      local left = Scanner.Remaining()
      lines[#lines + 1] = left > 0 and string.format("  The game takes the next full scan in %d seconds", left)
        or "  The game would take a full scan now"
    end
  end
  local names = {}
  for event in pairs(Scanner.events) do names[#names + 1] = event end
  table.sort(names)
  local parts = {}
  for _, event in ipairs(names) do parts[#parts + 1] = event .. (Scanner.events[event] and "" or " (NOT KNOWN TO THE GAME)") end
  lines[#lines + 1] = "  Listening to: " .. (#parts > 0 and table.concat(parts, ", ") or "nothing yet")
  lines[#lines + 1] = "  Both methods in this client: full list " .. (fullSupported() and "yes" or "no") .. ", browse "
    .. (browseSupported() and "yes" or "no")
  return lines
end
