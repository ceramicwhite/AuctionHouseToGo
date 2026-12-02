local ADDON, A = ...

-- Auction House To Go's own copy of Auctionator's prices. A disabled addon's saved data is not loaded at all, so without a copy of
-- its own this addon, started with Auctionator disabled, would see only what Zygor had (hours older) and call that the last scan, and
-- every item only Auctionator knew would be gone. So after each scan of Auctionator's (see Main.OnDataReloaded) its prices and
-- the time of its newest scan are copied into AHTG_DB.kept, the same way the other sources are kept ("last|day,low,high,qty;..." per
-- key, one bucket for each faction and realm). It is read only when Auctionator is NOT installed: while it is, Auctionator's own data
-- is the live one and this copy is just insurance. Each copy replaces the last, so what Auctionator dropped is dropped here too.
--
-- AHTG_DB.kept = {
--   realms = { [faction - realm] = { [item key] = "last|day,low,high,qty;..." } },
--   scans  = { [faction - realm] = the time of the Auctionator scan the copy is of },
-- }
-- The table is made by the first copy and not before: reading never creates it. Only Auctionator's own series go in, never Zygor's or
-- this addon's own scan's (those have copies of their own), so nothing is kept twice over.
local Kept = {}
A.Kept = Kept
Kept.name = "kept"           -- what Adapter.LastScan calls it

local CHUNK, BUDGET_MS = 500, 6
local generation = 0         -- bumped when a copy starts or is erased, so one that was taken over stops quietly
local inflight = false

local function peek()
  local db = A.db
  return db and type(db.kept) == "table" and db.kept or nil
end

local function store()
  local db = A.db
  if not db then return nil end
  if type(db.kept) ~= "table" then db.kept = {} end
  for _, field in ipairs({ "realms", "scans" }) do
    if type(db.kept[field]) ~= "table" then db.kept[field] = {} end
  end
  return db.kept
end

local function bucketKey() return A.ScanStore.Bucket() end

-- The copy is read only without Auctionator.
local function active() return not A.Adapter.Installed() end

-- This faction and realm's { [key] = text } and its name, or nil. The game may name the market differently with no Auctionator
-- (the name is worked out, Adapter.Realm) than Auctionator did when the copy was made: the one market of this faction that is
-- kept is then the one, rather than nothing. With two of them there is no telling which, and none is used.
local function bucket()
  local s = peek()
  local realms = s and type(s.realms) == "table" and s.realms
  if not realms then return nil end
  local name = bucketKey()
  if type(realms[name]) == "table" then return realms[name], name end
  local faction = name:match("^(.-) %- ")
  if not faction then return nil end
  local only, count = nil, 0
  for other, t in pairs(realms) do
    if type(t) == "table" and other:sub(1, #faction + 3) == faction .. " - " then
      only, count = other, count + 1
    end
  end
  if count == 1 then return realms[only], only end
  return nil
end

local function cutoff() return A.Adapter.Today() - A.Adapter.HistoryDays() end

function Kept.Keys()
  local out = {}
  if not active() then return out end
  local t = bucket()
  if not t then return out end
  local limit = cutoff()
  for key, text in pairs(t) do
    -- the newest day is read from the text: a key with nothing inside the window is not offered
    local newest = type(text) == "string" and tonumber(text:match(";(%d+),[^;]*$") or text:match("|(%d+),[^;]*$"))
    if newest and newest > limit then out[#out + 1] = key end
  end
  return out
end

function Kept.Series(key)
  if not active() then return nil end
  local t = bucket()
  local series = t and t[key] and A.Export.Unpack(t[key])
  if not series then return nil end
  A.Export.TrimDays(series, cutoff())
  if #series.days == 0 then return nil end
  series.key = key
  return series
end

-- The time of the Auctionator scan the copy is of; nil with Auctionator there, or when nothing is kept.
function Kept.LastScan()
  if not active() then return nil end
  local t, name = bucket()
  local s = peek()
  return t and tonumber(s.scans and s.scans[name]) or nil
end

function Kept.Syncing() return inflight end

-- Copies Auctionator's prices when it has scanned since the last copy. Returns "off" (Auctionator is not there, or its data is not
-- loaded) | "unchanged" (nothing new, or no scan time to date the copy by) | "busy" (a copy is under way) | "done" | "started" (a
-- slice a frame). opts.now does it all before returning and takes over one under way (for logout, which has no later frames).
function Kept.Sync(opts)
  opts = opts or {}
  if not (A.Adapter.Installed() and A.Adapter.IsReady()) then return "off" end
  local at = A.Adapter.OwnScanTime()
  if not at then return "unchanged" end
  local name = bucketKey()
  local s = peek()
  if s and type(s.realms) == "table" and type(s.realms[name]) == "table" and (tonumber(s.scans and s.scans[name]) or 0) >= at then
    return "unchanged"
  end
  if inflight and not opts.now then return "busy" end
  local realm = A.Adapter.RealmData()
  if not realm then return "off" end
  local keys = {}
  for key, value in pairs(realm) do
    if type(value) == "table" and A.Adapter.ParseKey(key) then keys[#keys + 1] = key end
  end

  generation = generation + 1
  local mine = generation
  inflight = true
  local fresh, finished = {}, false
  local i = 1
  local step
  local function slice()
    local cap, budget = CHUNK, BUDGET_MS
    if opts.now then cap, budget = math.huge, math.huge end
    i = A.RunBudgeted(i, #keys, cap, budget, function(k)
      local series = A.Adapter.AuctionatorSeries(keys[k])
      if series and #series.days > 0 then fresh[keys[k]] = A.Export.Pack(series) end
    end)
    if i <= #keys then
      A.After(0, step)
      return
    end
    local st = store()                       -- whole: only now does it go into the saved data, replacing the last copy
    if st then
      st.realms[name] = fresh
      st.scans[name] = at
    end
    inflight, finished = false, true
  end
  -- an error in a slice must not leave this copy marked as under way (every later one would be turned away as busy)
  step = function()
    if mine ~= generation then return end
    local ok, err = pcall(slice)
    if not ok then
      if mine == generation then inflight = false end
      error(err, 0)
    end
  end
  step()
  return finished and "done" or "started"
end

-- At logout there are no later frames: a copy under way is finished now, so the saved file has it.
function Kept.Flush()
  if inflight then Kept.Sync({ now = true }) end
end

function Kept.Reset()
  generation = generation + 1
  inflight = false
  local s = peek()
  if s then s.realms, s.scans = {}, {} end
end

-- One line for /ahtg debug.
function Kept.DebugLine()
  local s = peek()
  local t, name = bucket()
  if not t then return "Saved copy of Auctionator's prices: none yet (made after Auctionator's next scan)" end
  local count = 0
  for _ in pairs(t) do count = count + 1 end
  local at = tonumber(s.scans and s.scans[name])
  return string.format("Saved copy of Auctionator's prices: %d items from the scan of %s%s", count,
    at and A.Format.DateTime(at) or "an unknown time", active() and " (in use: Auctionator is not installed)" or "")
end
