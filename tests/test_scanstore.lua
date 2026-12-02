local H = require("harness")
local Fx = require("fixtures")
local test = H.test

-- Auction House To Go's own scan (Data/ScanStore.lua): what it keeps of a scan it made itself, as one more source of prices
-- beside Auctionator's and Zygor's, and the Adapter working without Auctionator at all.

local FILES = { "Core/Init.lua", "Core/Format.lua", "Data/Adapter.lua", "Data/Zygor.lua", "Data/ScanStore.lua", "Data/Depth.lua",
  "Core/Export.lua" }

local clock

-- The game with no Auctionator in it, at noon on scan day 1005. opts.auctionator = true puts the fixture's Auctionator back.
local function world(opts)
  opts = opts or {}
  clock = { now = opts.now or Fx.NOW }
  local env = Fx.env({
    time = function(t) if t then return Fx.DAY0 end return clock.now end,
    UnitFactionGroup = function() return opts.faction or "Horde" end,
    GetRealmName = function() return "TestRealm" end,
    C_Timer = opts.timer,
  })
  for k, v in pairs(opts.env or {}) do env[k] = v end
  if not opts.auctionator then
    env.Auctionator, env.AUCTIONATOR_PRICE_DATABASE, env.AUCTIONATOR_SAVEDVARS = nil, nil, nil
    env.AUCTIONATOR_POSTING_HISTORY, env.AUCTIONATOR_SHOPPING_LISTS = nil, nil
  end
  return env
end

local function load(opts)
  local env = world(opts)
  local A = H.newA(FILES, env)
  A.db = A.InitDB({})
  A.Depth.Init(A.db)
  return A, env
end

-- results[key] = { lowest unit price, how many at it, how many listed }
local function save(A, results, at, extra)
  local info = { time = at or clock.now, day = A.Adapter.TimeToDay(at or clock.now), auctions = 10, seconds = 3 }
  local opts = { now = true }
  for k, v in pairs(extra or {}) do opts[k] = v end
  return A.ScanStore.Save(results, info, opts)
end

-- ---------------------------------------------------------------------------
-- Reading and writing
-- ---------------------------------------------------------------------------
test("a scan is kept as one price list per key, under this faction and realm", function()
  local A = load()
  H.eq(save(A, { ["12359"] = { 11000, 3, 40 }, ["g:19019:200"] = { 5000000, 1, 2 } }), "done")
  local s = A.ScanStore.Series("12359")
  H.eq(s.key, "12359")
  H.eq(s.last, 11000)
  H.eq(s.days, { { day = 1005, low = 11000, high = 11000, qty = 40 } })
  H.eq(A.ScanStore.Series("g:19019:200").last, 5000000)
  local keys = A.ScanStore.Keys()
  table.sort(keys)
  H.eq(keys, { "12359", "g:19019:200" })
  H.eq(A.ScanStore.LastScan(), Fx.NOW)
  H.eq(A.ScanStore.Count(), 2)
  H.truthy(A.db.scan.realms["Horde - TestRealm Horde"], "one bucket for each faction and realm, as Zygor's copy has")
end)

test("reading never creates anything in the saved table", function()
  local A = load()
  H.eq(A.ScanStore.Keys(), {})
  H.eq(A.ScanStore.Series("12359"), nil)
  H.eq(A.ScanStore.LastScan(), nil)
  H.eq(A.ScanStore.Summary(), nil)
  H.eq(A.ScanStore.Count(), 0)
  H.eq(A.db.scan, nil, "a player who never scans here keeps a saved file that has no scan table")
end)

test("another faction on the same realm has its own prices", function()
  local A = load({ faction = "Horde" })
  save(A, { ["12359"] = { 11000, 1, 1 } })
  A.env.UnitFactionGroup = function() return "Alliance" end
  H.eq(A.ScanStore.Series("12359"), nil)
  H.eq(A.ScanStore.LastScan(), nil)
  A.env.UnitFactionGroup = function() return "Horde" end
  H.truthy(A.ScanStore.Series("12359"))
end)

test("a second scan on the same day merges the way Auctionator merges two: lowest low, highest high, most listed", function()
  local A = load()
  save(A, { ["12359"] = { 11000, 3, 40 } })
  save(A, { ["12359"] = { 10500, 1, 55 } }, clock.now + 600)
  local s = A.ScanStore.Series("12359")
  H.eq(s.days, { { day = 1005, low = 10500, high = 11000, qty = 55 } })
  H.eq(s.last, 10500, "the last price is the newest scan's")
  save(A, { ["12359"] = { 11800, 1, 20 } }, clock.now + 1200)
  H.eq(A.ScanStore.Series("12359").days[1], { day = 1005, low = 10500, high = 11800, qty = 55 })
end)

test("each day adds a day, and days past the history window are dropped", function()
  local A = load()
  A.Set("scanKeepDays", 7)
  for d = 0, 9 do
    clock.now = Fx.NOW - (9 - d) * 86400 + 60
    save(A, { ["12359"] = { 1000 + d, 1, 5 } })
  end
  local s = A.ScanStore.Series("12359")
  H.eq(#s.days, 7, "seven days: the window is the setting, not Auctionator's")
  H.eq(s.days[1].day, 1005 - 6)
  H.eq(s.days[#s.days].day, 1005)
  H.eq(s.last, 1009)
end)

test("a key the scan did not see ages out only when nothing of it is inside the window", function()
  local A = load()
  A.Set("scanKeepDays", 7)
  clock.now = Fx.NOW - 9 * 86400
  save(A, { ["111"] = { 100, 1, 1 }, ["222"] = { 200, 1, 1 } })     -- day 996
  clock.now = Fx.NOW - 4 * 86400
  save(A, { ["222"] = { 210, 1, 1 } })                              -- day 1001: 222 again, 111 not seen
  clock.now = Fx.NOW
  save(A, { ["333"] = { 300, 1, 1 } })                              -- day 1005: window is days 999..1005
  H.eq(A.ScanStore.Series("111"), nil, "111's only day is outside the window")
  H.eq(A.ScanStore.Series("222").days, { { day = 1001, low = 210, high = 210, qty = 1 } }, "222 keeps the day inside it")
  H.truthy(A.ScanStore.Series("333"))
end)

test("rows that could not be prices are left out and counted", function()
  local A = load()
  local _, stats = save(A, {
    ["12359"] = { 11000, 2, 5 },
    ["0"] = { 100, 1, 1 },                         -- not an item
    ["abc"] = { 100, 1, 1 },                       -- not a key
    ["p:1234"] = { 100, 1, 1 },                    -- pets are not indexed
    ["10620"] = { 0, 1, 1 },                       -- no price
    ["12363"] = { 1e12, 1, 1 },                    -- more than the limit
    ["19019"] = { 5000000, 9, 3 },                 -- more at the lowest than listed: clamped
    ["100000000"] = { 100, 1, 1 },                 -- id past the limit
  })
  local keys = A.ScanStore.Keys()
  table.sort(keys)
  H.eq(keys, { "12359", "19019" })
  H.eq(stats.items, 2)
  H.eq(stats.dropped, 6)
  local depthPrice, atLow, total = A.Depth.Get("19019")
  H.eq({ depthPrice, atLow, total }, { 5000000, 3, 3 })
end)

test("the count at the lowest price is kept for the item window, like Auctionator's scans", function()
  local A = load()
  save(A, { ["12359"] = { 11000, 3, 40 } })
  local price, atLow, total, day = A.Depth.Get("12359")
  H.eq({ price, atLow, total, day }, { 11000, 3, 40, 1005 })
end)

test("the scan's own summary is kept per faction and realm for the Auction House tab", function()
  local A = load()
  save(A, { ["12359"] = { 11000, 3, 40 }, ["10620"] = { 100, 1, 2 } })
  H.eq(A.ScanStore.Summary(), { time = Fx.NOW, auctions = 10, items = 2, seconds = 3 })
end)

test("a slow save runs a slice a frame, reports progress and tells when it is done", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  local results = {}
  for id = 1000, 2400 do results[tostring(id)] = { id, 1, 1 } end      -- 1,401 keys
  local progress, doneStats = {}, nil
  local status = A.ScanStore.Save(results, { time = clock.now, day = 1005, auctions = 1401, seconds = 1 },
    { onProgress = function(done, total) progress[#progress + 1] = done / total end, onDone = function(s) doneStats = s end })
  H.eq(status, "started")
  H.falsy(doneStats, "not all in one frame")
  H.truthy(A.ScanStore.Saving())
  timer.flush()
  H.truthy(doneStats)
  H.eq(doneStats.items, 1401)
  H.falsy(A.ScanStore.Saving())
  H.truthy(#progress >= 2, "progress was reported along the way")
  for i = 2, #progress do H.truthy(progress[i] >= progress[i - 1], "and only ever grows") end
end)

test("saving at once finishes a save that is under way and takes it over", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  local results = {}
  for id = 1000, 2400 do results[tostring(id)] = { id, 1, 1 } end
  local first = 0
  A.ScanStore.Save(results, { time = clock.now, day = 1005, auctions = 1, seconds = 1 }, { onDone = function() first = first + 1 end })
  local status = A.ScanStore.Save(results, { time = clock.now, day = 1005, auctions = 1, seconds = 1 }, { now = true })
  H.eq(status, "done")
  H.eq(A.ScanStore.Count(), 1401)
  timer.flush()
  H.eq(first, 0, "the save that was taken over stops quietly")
  H.falsy(A.ScanStore.Saving())
end)

test("an error in a slice does not leave the store looking busy", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  local results = { ["12359"] = { 11000, 1, 1 } }
  A.Depth.Record = function() error("boom") end
  local ok = pcall(A.ScanStore.Save, results, { time = clock.now, day = 1005, auctions = 1, seconds = 1 }, { now = true })
  H.falsy(ok)
  H.falsy(A.ScanStore.Saving())
end)

test("Reset erases what was kept and leaves the request time alone", function()
  local A = load()
  save(A, { ["12359"] = { 11000, 1, 1 } })
  A.ScanStore.SetRequested(Fx.NOW - 5)
  A.ScanStore.Reset()
  H.eq(A.ScanStore.Keys(), {})
  H.eq(A.ScanStore.LastScan(), nil)
  H.eq(A.ScanStore.Summary(), nil)
  H.eq(A.ScanStore.Requested(), Fx.NOW - 5)
end)

test("the request time is remembered across a reload, and a clock that ran backwards does not lock the scan out", function()
  local A = load()
  H.eq(A.ScanStore.Requested(), nil)
  A.ScanStore.SetRequested(Fx.NOW - 100)
  H.eq(A.ScanStore.Requested(), Fx.NOW - 100)
  H.eq(A.db.scan.requestedAt, Fx.NOW - 100)
end)

test("Age trims what an earlier scan left, with no scan to do it, and leaves a save under way to do its own", function()
  local A = load()
  A.Set("scanKeepDays", 7)
  clock.now = Fx.NOW - 20 * 86400
  save(A, { ["111"] = { 100, 1, 1 }, ["222"] = { 200, 1, 1 } })           -- day 985
  clock.now = Fx.NOW - 3 * 86400
  save(A, { ["222"] = { 210, 1, 1 } })                                    -- day 1002: 111 is not seen again
  clock.now = Fx.NOW
  A.ScanStore.Age()
  H.eq(A.ScanStore.Series("111"), nil, "nothing of it is inside the window")
  H.eq(A.ScanStore.Series("222").days, { { day = 1002, low = 210, high = 210, qty = 1 } }, "the old day of 222 went, the new stayed")
  A.db.scan.realms["Alliance - Gone"] = { ["333"] = "1|900,1,1,1" }
  A.ScanStore.Age()
  H.eq(A.db.scan.realms["Alliance - Gone"], nil, "a bucket with nothing left in the window is dropped")
end)

test("Age reads nothing into existence", function()
  local A = load()
  A.ScanStore.Age()
  H.eq(A.db.scan, nil)
end)

-- ---------------------------------------------------------------------------
-- The Adapter without Auctionator
-- ---------------------------------------------------------------------------
test("without Auctionator the Adapter is ready at once and reads the store", function()
  local A = load()
  H.falsy(A.Adapter.Installed())
  H.truthy(A.Adapter.IsReady(), "nothing to wait for")
  H.eq(A.Adapter.RealmData(), nil)
  H.eq(A.Adapter.Keys(), {})
  save(A, { ["12359"] = { 11000, 3, 40 }, ["g:19019:200"] = { 5000000, 1, 2 } })
  local keys = A.Adapter.Keys()
  table.sort(keys)
  H.eq(keys, { "12359", "g:19019:200" })
  local idx = A.Adapter.BuildIndex()
  H.truthy(idx.items[12359] and idx.items[19019], "the index has both items")
  H.eq(A.Adapter.GetSeries("12359").last, 11000)
  H.eq(A.Adapter.GetSeries("g:19019:200").days[1].day, 1005)
  H.eq(A.Adapter.Realm(), "TestRealm Horde", "the realm name and the faction, as Auctionator names it on Forever")
  H.eq(A.Adapter.OwnScanTime(), nil, "Auctionator made no scan")
end)

test("on the Forever client (no realm name, a ruleset) the scan is kept and saved-file copy named under \"PvP Horde\"", function()
  local A = load({ env = {
    WOW_PROJECT_ID = 19, WOW_PROJECT_MAINLINE = 1,
    GetRealmName = function() return "" end,
    RegionalUniqueNamesEnabled = function() return true end,
    Enum = { GameRule = { PvPRuleset = 1, RPRuleset = 2, HardcoreRuleset = 3 } },
    C_GameRules = { IsGameRuleActive = function(rule) return rule == 1 end },
  } })
  H.eq(A.Adapter.Realm(), "PvP Horde")
  save(A, { ["12359"] = { 11000, 3, 40 } })
  H.truthy(A.db.scan.realms["Horde - PvP Horde"], "filed under the market's name, as Auctionator files its own")
  H.eq(A.ScanStore.Series("12359").last, 11000)
  H.eq(A.Export.Build().realm, "PvP Horde")
end)

test("without Auctionator the history window is the player's setting", function()
  local A = load()
  H.eq(A.Adapter.HistoryDays(), 21)
  A.Set("scanKeepDays", 14)
  H.eq(A.Adapter.HistoryDays(), 14)
  A.Set("scanKeepDays", "junk")
  H.eq(A.Adapter.HistoryDays(), 21)
end)

test("with Auctionator the window is still Auctionator's", function()
  local A = load({ auctionator = true })
  A.Set("scanKeepDays", 7)
  H.truthy(A.Adapter.Installed())
  H.eq(A.Adapter.HistoryDays(), 21)
end)

test("LastScan counts this addon's own scan, and names it", function()
  local A = load()
  H.eq(A.Adapter.LastScan(), {})
  save(A, { ["12359"] = { 11000, 3, 40 } })
  local scan = A.Adapter.LastScan()
  H.eq(scan.time, Fx.NOW)
  H.eq(scan.kind, "ahtg")
  H.eq(scan.ahtg, Fx.NOW)
end)

test("with Auctionator and this addon's scan, the newer of the two names the last scan", function()
  local A = load({ auctionator = true })
  save(A, { ["12359"] = { 11000, 3, 40 } }, Fx.NOW - 7000)         -- Auctionator's browse scan was at NOW - 7200
  H.eq(A.Adapter.LastScan().kind, "ahtg")
  A.ScanStore.Reset()
  save(A, { ["12359"] = { 11000, 3, 40 } }, Fx.NOW - 9000)
  H.eq(A.Adapter.LastScan().kind, "browse")
end)

test("a key both Auctionator and this addon's scan have is one series, merged day by day", function()
  local A = load({ auctionator = true })
  A.env.AUCTIONATOR_SAVEDVARS.TimeOfLastBrowseScan = Fx.NOW - 7200
  save(A, { ["12359"] = { 10000, 2, 9 }, ["777"] = { 50, 1, 1 } }, Fx.NOW - 60)
  local s = A.Adapter.GetSeries("12359")
  local day1005
  for _, d in ipairs(s.days) do if d.day == 1005 then day1005 = d end end
  H.eq(day1005, { day = 1005, low = 10000, high = 11240, qty = 44 }, "the lowest low, the highest high, the larger quantity")
  H.eq(s.last, 10000, "the scan made later sets the last price")
  H.eq(#s.days, 5, "Auctionator's five days are all still there, the scan's day being one of them")
  H.eq(A.Adapter.GetSeries("777").last, 50, "a key only the scan has is the scan's alone")
  local keys = A.Adapter.Keys()
  local seen = {}
  for _, k in ipairs(keys) do H.falsy(seen[k], "each key once: " .. k); seen[k] = true end
  H.truthy(seen["777"] and seen["12359"] and seen["10620"])
end)

test("Zygor's copy and this addon's scan fold into one series, the later scan setting the last price", function()
  local A = load()
  A.db.zygor = { realms = { ["Horde - TestRealm Horde"] = { ["12359"] = "9100|1004,9000,9000,5;1005,9100,9100,6" } },
    scans = { ["Horde - TestRealm Horde"] = Fx.NOW - 3600 }, seen = {} }
  save(A, { ["12359"] = { 9500, 1, 8 } }, Fx.NOW - 60)
  local s = A.Adapter.GetSeries("12359")
  H.eq(s.days[#s.days], { day = 1005, low = 9100, high = 9500, qty = 8 })
  H.eq(s.last, 9500, "this scan was made after Zygor's")
  A.ScanStore.Reset()
  save(A, { ["12359"] = { 9500, 1, 8 } }, Fx.NOW - 7200)
  H.eq(A.Adapter.GetSeries("12359").last, 9100, "and Zygor's, when it was the later one")
end)

test("the saved-file copy is built from this addon's scan when Auctionator is not there", function()
  local A = load()
  save(A, { ["12359"] = { 11000, 3, 40 } })
  local block = A.Export.Build()
  H.truthy(block, "a block, not 'Auctionator's saved prices are not loaded'")
  H.eq(block.market["12359"], "11000|1005,11000,11000,40")
  H.eq(block.realm, "TestRealm Horde")
end)
