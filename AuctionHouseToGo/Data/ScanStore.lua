local ADDON, A = ...

-- What Auction House To Go keeps of a full scan it made itself (Core/Scanner.lua): the prices of one more source beside
-- Auctionator's and Zygor's (Data/Zygor.lua). It is the source that lets the addon work with no Auctionator installed. Like
-- Zygor's copy it is one price list per item, kept as the text the saved-file copy uses ("last|day,low,high,qty;..."), one
-- bucket for each faction and realm, with a day added for each scan and the days past the history window dropped.
-- The Adapter reads it through Keys, Series and LastScan, and merges it day by day with whatever else has prices.
--
-- AHTG_DB.scan = {
--   realms = { [faction - realm] = { [item key] = "last|day,low,high,qty;..." } },
--   scans  = { [faction - realm] = when the newest scan saved here was made },
--   runs   = { [faction - realm] = { time, auctions, items, seconds }, how that scan went (for the Auction House tab) },
--   requestedAt = when a scan was last asked of the server, for the 15 minutes it keeps between full scans,
-- }
-- The table is made by the first scan and not before: reading it never creates it, so a player who never scans here
-- keeps a saved file without it. The keys are Auctionator's ("123", "g:123:200").
local ScanStore = {}
A.ScanStore = ScanStore
ScanStore.name = "ahtg"            -- what Adapter.LastScan calls it

-- The website's limits (docs/export-contract.md): a listing beyond them could not be sent.
local MAX_ID, MAX_PRICE, MAX_QTY = 99999999, 100000000000, 10000000
local CHUNK, BUDGET_MS = 500, 6    -- keys handled per frame at most, and the milliseconds one frame may spend on it
local floor = math.floor

local generation = 0               -- bumped when a save starts or is erased, so one that was taken over stops quietly
local inflight                     -- true while a save is working through its keys
local aborter                      -- the onAbort of the save under way
ScanStore.last = nil               -- what the latest save did: { time, items, dropped }

local function peek()
  local db = A.db
  return db and type(db.scan) == "table" and db.scan or nil
end

local function store()
  local db = A.db
  if not db then return nil end
  if type(db.scan) ~= "table" then db.scan = {} end
  for _, field in ipairs({ "realms", "scans", "runs" }) do
    if type(db.scan[field]) ~= "table" then db.scan[field] = {} end
  end
  return db.scan
end

local function bucketKey()
  local faction = A.env.UnitFactionGroup and A.env.UnitFactionGroup("player")
  return tostring(faction or "?") .. " - " .. tostring(A.Adapter.Realm() or "?")
end
ScanStore.Bucket = bucketKey

-- This faction and realm's { [key] = text }, or nil.
local function bucket()
  local s = peek()
  local t = s and type(s.realms) == "table" and s.realms[bucketKey()]
  return type(t) == "table" and t or nil
end

function ScanStore.Series(key)
  local t = bucket()
  local series = t and t[key] and A.Export.Unpack(t[key])
  if not series then return nil end
  series.key = key
  return series
end

function ScanStore.Keys()
  local out = {}
  local t = bucket()
  if t then
    for key in pairs(t) do out[#out + 1] = key end
  end
  return out
end

function ScanStore.Count()
  local n = 0
  for _ in pairs(bucket() or {}) do n = n + 1 end
  return n
end

-- When the newest scan saved here (for this faction and realm) was made.
function ScanStore.LastScan()
  local s = peek()
  local t = s and type(s.scans) == "table" and s.scans[bucketKey()]
  return tonumber(t) or nil
end

-- { time, auctions, items, seconds } for that scan, or nil.
function ScanStore.Summary()
  local s = peek()
  local r = s and type(s.runs) == "table" and s.runs[bucketKey()]
  if type(r) ~= "table" then return nil end
  return { time = r.time, auctions = r.auctions, items = r.items, seconds = r.seconds }
end

-- When a scan was last asked of the server (Core/Scanner.lua keeps its 15 minutes from this), or nil.
function ScanStore.Requested()
  local s = peek()
  return s and tonumber(s.requestedAt) or nil
end

function ScanStore.SetRequested(time)
  local s = store()
  if s then s.requestedAt = time end
end

function ScanStore.Saving() return inflight == true end

-- ---------------------------------------------------------------------------
-- Saving a scan
-- ---------------------------------------------------------------------------
-- One result row as the website would take it: whole copper, at least one listed, no more at the lowest price than listed. nil
-- when it cannot be an item's price.
local function clean(key, row)
  if type(key) ~= "string" or type(row) ~= "table" then return nil end
  local id = A.Adapter.ParseKey(key)
  if not id or id < 1 or id > MAX_ID then return nil end
  local low, atLow, listed = tonumber(row[1]), tonumber(row[2]), tonumber(row[3])
  if not low or low < 1 or low > MAX_PRICE or low ~= low then return nil end
  low = floor(low + 0.5)
  listed = math.min(floor(listed or 0), MAX_QTY)
  if listed < 1 then return nil end
  atLow = math.min(math.max(floor(atLow or 1), 1), listed)
  return low, atLow, listed
end

-- Data/Sold.lua counts what left the Auction House between two scans, and Data/Alerts.lua checks each price against the player's
-- alerts. A fault in either is kept there for /ahtg debug and never stops a save.
local function sideCall(module, name, ...)
  if not module then return end
  local ok, err = pcall(module[name], ...)
  if not ok then module.lastError = tostring(err) end
end
local function soldCall(name, ...) sideCall(A.Sold, name, ...) end
local function alertsCall(name, ...) sideCall(A.Alerts, name, ...) end

-- Add one scan: results[key] = { lowest unit price, how many sit at it, how many are listed in all }, and info = { time, day,
-- auctions, seconds }. Each key's day is added to its series (see Export.AddDay), the count at the lowest price goes to
-- Data/Depth.lua, and afterwards every key the scan did not see is aged out. The work is a slice a frame; opts.now does it all
-- before returning (for logout, which has no later frames) and takes over any save under way. opts.onProgress(done, total) is
-- called after each slice and opts.onDone(stats) at the end. opts.noDepth: the count at the lowest price is not known (a browse scan
-- says only the lowest price and the total), so none is recorded, and the one an earlier scan left for the key is forgotten. opts.onAbort(why) is called instead when the save cannot finish:
-- "error" (a slice raised an error, which is then raised again) or "erased" (Reset ran meanwhile); a save that another one took
-- over is not aborted, it is replaced. Seeing the same scan twice is harmless.
-- Returns "done" or "started" (opts.onDone runs later), and the counts so far: { time, items, dropped }; or "unavailable"
-- while there is no saved table to keep it in.
function ScanStore.Save(results, info, opts)
  opts = opts or {}
  local s = store()
  if not s or type(results) ~= "table" or type(info) ~= "table" then return "unavailable" end
  local name = bucketKey()
  local t = s.realms[name]
  if type(t) ~= "table" then
    t = {}
    s.realms[name] = t
  end

  generation = generation + 1
  local mine = generation
  inflight = true
  aborter = opts.onAbort

  local keys = {}
  for key in pairs(results) do keys[#keys + 1] = key end
  local day = info.day or A.Adapter.TimeToDay(info.time)
  local cutoff = A.Adapter.Today() - A.Adapter.HistoryDays()
  local newer = info.time > (A.Adapter.OwnScanTime() or 0)       -- made after Auctionator's newest scan: its counts win a tie
  local stats = { time = info.time, items = 0, dropped = 0 }
  local touched = {}
  local finished = false

  local function copyOne(key)
    local low, atLow, listed = clean(key, results[key])
    if not low then
      stats.dropped = stats.dropped + 1
      return
    end
    local series = A.Export.Unpack(t[key]) or { days = {} }
    A.Export.AddDay(series, day, low, listed)
    A.Export.TrimDays(series, cutoff)
    touched[key] = true
    t[key] = #series.days > 0 and A.Export.Pack(series) or nil
    if A.Depth then
      if opts.noDepth then A.Depth.Clear(key) else A.Depth.Record(key, low, atLow, listed, day, newer) end
    end
    soldCall("Observe", key, listed, info.time)
    alertsCall("Observe", key, low)
    stats.items = stats.items + 1
  end

  -- afterwards: everything the scan did not touch is aged out of every bucket, a slice at a time like the copy
  local sweepTables, sweepKeys
  local function startSweep()
    s.scans[name] = info.time
    sweepTables, sweepKeys = {}, {}
    for bucketName, tb in pairs(s.realms) do
      if type(tb) ~= "table" then
        s.realms[bucketName], s.scans[bucketName], s.runs[bucketName] = nil, nil, nil
      else
        for k in pairs(tb) do
          if not (tb == t and touched[k]) then
            sweepTables[#sweepTables + 1] = tb
            sweepKeys[#sweepKeys + 1] = k
          end
        end
      end
    end
  end

  local function finish()
    for bucketName, tb in pairs(s.realms) do
      if bucketName ~= name and type(tb) == "table" and next(tb) == nil then
        s.realms[bucketName], s.scans[bucketName], s.runs[bucketName] = nil, nil, nil
      end
    end
    s.runs[name] = { time = info.time, auctions = info.auctions, items = stats.items, seconds = info.seconds }
    soldCall("Sweep", info.time, info.time, { now = opts.now })       -- every item this scan did not see, and that was listed before, has sold out
    alertsCall("Announce")                                           -- and the alerts it set off are told together
    ScanStore.last = stats
    inflight, aborter = nil, nil
    finished = true
    if opts.onDone then opts.onDone(stats) end
  end

  local i = 1
  local step
  local function slice()
    local cap, budget = CHUNK, BUDGET_MS
    if opts.now then cap, budget = math.huge, math.huge end
    if not sweepKeys then
      i = A.RunBudgeted(i, #keys, cap, budget, function(k) copyOne(keys[k]) end)
      if opts.onProgress then opts.onProgress(math.min(i - 1, #keys), #keys + 1) end
      if i <= #keys then
        A.After(0, step)
        return
      end
      startSweep()
      i = 1
    end
    i = A.RunBudgeted(i, #sweepKeys, cap, budget, function(k) A.Export.AgeEntry(sweepTables[k], sweepKeys[k], cutoff) end)
    if i <= #sweepKeys then
      A.After(0, step)
      return
    end
    if opts.onProgress then opts.onProgress(#keys + 1, #keys + 1) end
    finish()
  end

  -- an error in a slice must not leave this save marked as under way (Saving would stay true for good)
  step = function()
    if mine ~= generation then return end
    local ok, err = pcall(slice)
    if not ok then
      if mine == generation then
        local abort = aborter
        inflight, aborter = nil, nil
        if abort then pcall(abort, "error", err) end
      end
      error(err, 0)
    end
  end

  step()
  return finished and "done" or "started", stats
end

-- Erase what was kept. The request time stays: the server's 15 minutes do not start over because the prices were erased.
function ScanStore.Reset()
  local abort = inflight and aborter
  generation = generation + 1
  inflight, aborter, ScanStore.last = nil, nil, nil
  if abort then pcall(abort, "erased") end
  local s = peek()
  if s then s.realms, s.scans, s.runs = {}, {}, {} end
end

-- Age out what is kept, with no scan to do it: Save does this after each scan, and with Auctionator installed there are no
-- scans of this addon's own to do it, so what an earlier one left is trimmed here, a slice a frame. Nothing is touched while a
-- save is under way (it ages everything itself when it ends).
function ScanStore.Age()
  local s = peek()
  if not s or type(s.realms) ~= "table" or inflight then return end
  local cutoff = A.Adapter.Today() - A.Adapter.HistoryDays()
  local tables, keys = {}, {}
  for name, tb in pairs(s.realms) do
    if type(tb) ~= "table" then
      s.realms[name], s.scans[name], s.runs[name] = nil, nil, nil
    else
      for k in pairs(tb) do
        tables[#tables + 1], keys[#keys + 1] = tb, k
      end
    end
  end
  local mine = generation
  local i = 1
  local step
  step = function()
    if mine ~= generation or inflight then return end          -- a save started (or the data was erased): it does the aging
    i = A.RunBudgeted(i, #keys, CHUNK, BUDGET_MS, function(k) A.Export.AgeEntry(tables[k], keys[k], cutoff) end)
    if i <= #keys then
      A.After(0, step)
      return
    end
    for name, tb in pairs(s.realms) do
      if type(tb) == "table" and next(tb) == nil then s.realms[name], s.scans[name], s.runs[name] = nil, nil, nil end
    end
  end
  step()
end

-- One line for /ahtg debug.
function ScanStore.DebugLine()
  local at, summary = ScanStore.LastScan(), ScanStore.Summary()
  if not at then return "Own scan: none saved for " .. bucketKey() .. " yet" end
  return string.format("Own scan: %d items from the scan of %s%s", ScanStore.Count(), A.Format.DateTime(at),
    summary and summary.auctions and (" (" .. A.Format.Count(summary.auctions) ..
      (A.Scanner and A.Scanner.Method() == "browse" and " units listed)" or " auctions)")) or "")   -- (as the tab words it)
end
