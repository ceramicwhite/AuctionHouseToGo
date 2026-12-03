local H = require("harness")
local Fx = require("fixtures")
local Boot = require("boot_ui")
local Stub = require("ui_stub")
local test = H.test

-- Units sold per day (Data/Sold.lua). The game does not show sales, so the addon counts what leaves the Auction House between two
-- looks at an item: if 1,000 were listed and an hour later 900 are, about 100 went (some of them may have been cancelled or
-- have expired, and new postings hide some sales, so it is an estimate). Only looks no more than 12 hours apart are compared,
-- and the rate is the units that went divided by the time actually looked over, so gaps do not pull it down.

local FILES = { "Core/Init.lua", "Core/Format.lua", "Data/Adapter.lua", "Data/Zygor.lua", "Data/ScanStore.lua", "Data/Depth.lua",
  "Data/Sold.lua", "Core/Export.lua" }
local HOUR, DAY = 3600, 86400
local T0 = Fx.NOW

local clock, faction

-- The game with Auctionator in it, noon on scan day 1005. o.timer: a fake timer, so the work done a frame at a time waits for flush.
local function load(o)
  o = o or {}
  clock = { now = o.now or T0 }
  faction = o.faction or "Horde"
  local env = Fx.env({
    time = function(t) if t then return Fx.DAY0 end return clock.now end,
    UnitFactionGroup = function() return faction end,
    GetRealmName = function() return "TestRealm" end,
    C_Timer = o.timer,
  })
  -- o.class[id] is the item class the game gives an item (2 weapon, 4 armor); every other item is a trade good
  local class = o.class or {}
  env.C_Item = { GetItemInfoInstant = function(id) return id, "t", "s", "", 100000 + id, class[id] or 7, 1 end }
  local A = H.newA(FILES, env)
  A.db = A.InitDB({})
  A.Depth.Init(A.db)
  A.Sold.Init(A.db)
  return A, env
end

-- A scan as Auctionator hands it to ProcessScan: { [key] = { {price, available}, ... } }.
local function scanOf(totals)
  local scan = {}
  for key, total in pairs(totals) do scan[key] = { { price = 100, available = total - 1 }, { price = 120, available = 1 } } end
  return scan
end

-- ---------------------------------------------------------------------------
-- Counting
-- ---------------------------------------------------------------------------
test("what vanished between two looks is counted as sold, and the rate is per day of looking", function()
  local A = load()
  H.eq(A.Sold.Observe("123", 1000, T0), 0, "the first look has nothing to compare with")
  H.eq(A.Sold.Observe("123", 900, T0 + HOUR), 100)
  H.eq(A.Sold.Observe("123", 800, T0 + 4 * HOUR), 100)
  clock.now = T0 + 4 * HOUR
  local perDay, info = A.Sold.Rate("123")
  H.eq(info.sold, 200)
  H.eq(info.watched, 4 * HOUR)
  H.near(perDay, 200 / (4 / 24), 1e-6, "200 units in 4 hours of looking")
  H.near(A.Sold.ForItem(123), perDay, 1e-6, "by item id too")
end)

test("a rate needs three hours of looking behind it", function()
  local A = load()
  A.Sold.Observe("123", 1000, T0)
  A.Sold.Observe("123", 900, T0 + HOUR)
  clock.now = T0 + HOUR
  local perDay, info = A.Sold.Rate("123")
  H.eq(perDay, nil, "one hour is not enough to say")
  H.eq(info.sold, 100)
  H.eq(info.watched, HOUR)
  A.Sold.Observe("123", 850, T0 + 3 * HOUR)
  clock.now = T0 + 3 * HOUR
  H.near(A.Sold.Rate("123"), 150 / (3 / 24), 1e-6, "three hours is")
  H.eq(A.Sold.Rate("999"), nil, "an item never looked at")
end)

test("more listed than before is new postings, not a sale, and starts the next comparison", function()
  local A = load()
  A.Sold.Observe("5", 100, T0)
  H.eq(A.Sold.Observe("5", 160, T0 + HOUR), 0)
  H.eq(A.Sold.Observe("5", 150, T0 + 2 * HOUR), 10, "compared with 160, not with 100")
  local _, info = A.Sold.Rate("5", T0 + 2 * HOUR)
  H.eq(info.sold, 10)
  H.eq(info.watched, 2 * HOUR, "the time between looks counts either way")
end)

test("looks more than 12 hours apart say nothing, but the next comparison starts from the later one", function()
  local A = load()
  A.Sold.Observe("5", 1000, T0)
  H.eq(A.Sold.Observe("5", 500, T0 + 13 * HOUR), 0, "13 hours: no way to know how many of the 500 went when")
  local _, info = A.Sold.Rate("5", T0 + 13 * HOUR)
  H.eq(info.sold, 0)
  H.eq(info.watched, 0, "and none of those 13 hours was looked over")
  H.eq(A.Sold.Observe("5", 400, T0 + 14 * HOUR), 100)
  H.eq(A.Sold.Observe("5", 300, T0 + 14 * HOUR + A.Sold.MAX_GAP), 100, "exactly 12 hours still counts")
end)

test("only the last 7 days make the rate", function()
  local A = load()
  A.Sold.Observe("5", 1000, T0)
  A.Sold.Observe("5", 600, T0 + 4 * HOUR)               -- 400 sold on day 1005
  local _, week = A.Sold.Rate("5", T0 + 4 * HOUR)
  H.eq(week.sold, 400, "that day counts on the day")
  H.eq(select(2, A.Sold.Rate("5", T0 + 6 * DAY)).sold, 400, "and for the six days after it")
  H.eq(select(2, A.Sold.Rate("5", T0 + 7 * DAY)).sold, 0, "but a week on it is not in the last 7 days")
  H.eq(select(2, A.Sold.Rate("5", T0 - DAY)).sold, 0, "and a day that has not come yet is not in them")
  local later = T0 + 10 * DAY
  A.Sold.Observe("5", 1000, later)                        -- a gap: nothing counted
  A.Sold.Observe("5", 950, later + 4 * HOUR)               -- 50 sold on day 1015
  local perDay, info = A.Sold.Rate("5", later + 4 * HOUR)
  H.eq(info.sold, 50, "day 1005 is more than a week back")
  H.eq(info.watched, 4 * HOUR)
  H.near(perDay, 50 / (4 / 24), 1e-6)
end)

test("a day's numbers older than a week are dropped when the item is looked at again", function()
  local A = load()
  A.Sold.Observe("5", 1000, T0)
  A.Sold.Observe("5", 900, T0 + HOUR)
  H.eq(#A.Sold.Record("5").days, 1)
  A.Sold.Observe("5", 900, T0 + 15 * DAY)
  local record = A.Sold.Record("5")
  H.eq(#record.days, 0, "day 1005 is 15 days back")
  H.eq(record.total, 900)
  for _, key in ipairs({ "6", "7" }) do
    A.Sold.Observe(key, 1000, T0)
    A.Sold.Observe(key, 900, T0 + HOUR)
  end
  A.Sold.Observe("6", 900, T0 + 7 * DAY)
  A.Sold.Observe("7", 900, T0 + 8 * DAY)
  H.eq(#A.Sold.Record("6").days, 1, "a week back is kept")
  H.eq(#A.Sold.Record("7").days, 0, "eight days back is not")
end)

test("only plain items are followed: gear by item level, legacy suffix gear, pets and junk are not", function()
  local A = load()
  for _, key in ipairs({ "g:123:200", "gr:123:of the Bear", "p:1234", "abc", "", "12 3" }) do
    H.eq(A.Sold.Observe(key, 10, T0), nil, "not followed: " .. key)
  end
  H.eq(A.Sold.Observe(123, 10, T0), nil, "a number is not a key")
  H.eq(A.Sold.Count(), 0)
  H.eq(A.Sold.Observe("123", 10, T0), 0)
  H.eq(A.Sold.Count(), 1)
end)

test("an item nobody saw listed is not followed from a look at nothing", function()
  local A = load()
  H.eq(A.Sold.Observe("5", 0, T0), nil)
  H.eq(A.Sold.Count(), 0)
  H.eq(next(A.db.sold.realms), nil, "and no empty market is kept for it")
  A.Sold.Observe("6", 10, T0)
  H.eq(A.Sold.Observe("5", 0, T0), nil, "nor on a market that has other items already")
  H.eq(A.Sold.Count(), 1)
  A.Sold.Observe("5", 10, T0 + HOUR)
  H.eq(A.Sold.Observe("5", 0, T0 + 2 * HOUR), 10, "but once followed, nothing listed any more is all of it gone")
end)

test("a look at the same time, or an older one, changes nothing", function()
  local A = load()
  A.Sold.Observe("5", 100, T0 + HOUR)
  A.Sold.Observe("5", 50, T0 + HOUR)
  A.Sold.Observe("5", 20, T0)
  local record = A.Sold.Record("5")
  H.eq(record.t, T0 + HOUR)
  H.eq(record.total, 100)
  H.eq(#record.days, 0)
end)

test("each faction and realm has its own numbers", function()
  local A = load()
  A.Sold.Observe("5", 100, T0)
  A.Sold.Observe("5", 90, T0 + HOUR)
  H.eq(select(2, A.Sold.Rate("5", T0 + HOUR)).sold, 10)
  faction = "Alliance"
  H.eq(A.Sold.Count(), 0, "the Alliance market has nothing yet")
  H.eq(A.Sold.Rate("5", T0 + HOUR), nil)
  A.Sold.Observe("5", 400, T0 + 2 * HOUR)
  A.Sold.Observe("5", 300, T0 + 3 * HOUR)
  H.eq(select(2, A.Sold.Rate("5", T0 + 3 * HOUR)).sold, 100)
  faction = "Horde"
  H.eq(select(2, A.Sold.Rate("5", T0 + 3 * HOUR)).sold, 10, "Horde's own, untouched")
end)

test("numbers that cannot be a listed count are ignored", function()
  local A = load()
  for _, bad in ipairs({ -1, 0 / 0, math.huge, "12", 1e12 }) do
    H.eq(A.Sold.Observe("5", bad, T0), nil, "ignored: " .. tostring(bad))
  end
  H.eq(A.Sold.Observe("5", 10, "noon"), nil, "a time that is not a number")
  H.eq(A.Sold.Observe("5", 10, -5), nil)
  H.eq(A.Sold.Count(), 0)
  H.eq(A.Sold.Observe("5", 10.7, T0), 0, "a fraction is rounded down")
  H.eq(A.Sold.Record("5").total, 10)
end)

test("a damaged saved entry is replaced, with no error", function()
  local A = load()
  A.Sold.Observe("5", 100, T0)
  local market = A.db.sold.realms[A.ScanStore.Bucket()]
  for _, text in ipairs({ "garbage", "", "1,2", "x,y|", 7 }) do
    market["5"] = text
    H.nothrows(function() A.Sold.Observe("5", 90, T0 + HOUR) end)
    H.eq(A.Sold.Record("5").total, 90, "kept afresh after: " .. tostring(text))
    H.eq(A.Sold.Rate("5", T0 + HOUR), nil)
  end
end)

-- ---------------------------------------------------------------------------
-- Whole scans: what is no longer listed has sold out
-- ---------------------------------------------------------------------------
local function listAll(A, count, total, at)
  for i = 1, count do A.Sold.Observe(tostring(i), total, at) end
end

test("after a whole scan, what was listed before and is gone now has sold out", function()
  local A = load()
  listAll(A, 4, 100, T0)
  for i = 1, 3 do A.Sold.Observe(tostring(i), 80, T0 + HOUR) end        -- the scan saw 1, 2 and 3
  local result = A.Sold.Sweep(T0 + HOUR, T0 + HOUR, { now = true })
  H.eq(result.seen, 3)
  H.eq(result.live, 4)
  H.eq(result.gone, 1)
  local record = A.Sold.Record("4")
  H.eq(record.total, 0)
  H.eq(record.days[1][2], 100, "all 100 went")
  H.eq(record.days[1][3], HOUR)
  H.eq(A.Sold.Record("1").days[1][2], 20, "the ones it saw are not touched by the sweep")
end)

test("a scan that saw fewer than half of what was listed does not call the rest sold out", function()
  local A = load()
  listAll(A, 10, 100, T0)
  for i = 1, 4 do A.Sold.Observe(tostring(i), 80, T0 + HOUR) end
  local result = A.Sold.Sweep(T0 + HOUR, T0 + HOUR, { now = true })
  H.eq(result, nil, "4 of 10 is not a whole scan")
  H.eq(A.Sold.Record("10").total, 100, "nothing was marked")
  H.eq(A.Sold.lastSweep.skipped, true)
  H.eq(A.Sold.lastSweep.seen, 4)
  H.eq(A.Sold.lastSweep.live, 10)
  A.Sold.Observe("5", 80, T0 + HOUR)
  H.truthy(A.Sold.Sweep(T0 + HOUR, T0 + HOUR, { now = true }), "5 of 10 is enough")
  H.eq(A.Sold.Record("10").total, 0)
end)

test("an item already seen sold out is not sold out again, and its return counts no sale", function()
  local A = load()
  listAll(A, 2, 50, T0)
  A.Sold.Observe("1", 40, T0 + HOUR)
  A.Sold.Sweep(T0 + HOUR, T0 + HOUR, { now = true })                 -- 2 sold out
  H.eq(A.Sold.Record("2").total, 0)
  A.Sold.Observe("1", 40, T0 + 2 * HOUR)
  local result = A.Sold.Sweep(T0 + 2 * HOUR, T0 + 2 * HOUR, { now = true })
  H.eq(result.gone, 0, "2 was not listed at the last look")
  H.eq(A.Sold.Record("2").days[1][2], 50)
  H.eq(A.Sold.Observe("2", 30, T0 + 3 * HOUR), 0, "back on the AH: more listed than before is not a sale")
end)

test("an item last looked at more than 12 hours before the whole scan is gone, but no sale is counted for it", function()
  local A = load()
  A.Sold.Observe("1", 100, T0)
  A.Sold.Observe("2", 100, T0)
  A.Sold.Observe("2", 90, T0 + 20 * HOUR)
  A.Sold.Observe("2", 85, T0 + 21 * HOUR)
  local before = A.Sold.Record("1")
  H.eq(before.t, T0)
  H.truthy(A.Sold.Sweep(T0 + 21 * HOUR, T0 + 22 * HOUR, { now = true }))
  local after = A.Sold.Record("1")
  H.eq(after.total, 0)
  H.eq(#after.days, 0, "22 hours since it was last looked at: nothing to say")
end)

test("a sweep done at once first does what is waiting, so the scan's own looks are not missed", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  listAll(A, 4, 100, T0)
  clock.now = T0 + HOUR
  A.Depth.OnScan(scanOf({ ["1"] = 90, ["2"] = 90, ["3"] = 90 }))       -- not looked at yet: the timer has not run
  local result = A.Sold.Sweep(T0 + HOUR, T0 + HOUR, { now = true })
  H.eq(result.seen, 3)
  H.eq(result.gone, 1)
  H.falsy(A.Sold.Pending())
end)

test("a sweep counts the time from the last look to the end of the scan", function()
  local A = load()
  listAll(A, 2, 100, T0)
  A.Sold.Observe("1", 90, T0 + 2 * HOUR)
  A.Sold.Sweep(T0 + HOUR, T0 + 2 * HOUR, { now = true })               -- began an hour in, ended two hours in
  local record = A.Sold.Record("2")
  H.eq(record.t, T0 + 2 * HOUR)
  H.eq(record.days[1][3], 2 * HOUR)
end)

-- ---------------------------------------------------------------------------
-- Auctionator's scans
-- ---------------------------------------------------------------------------
test("Auctionator's scan is looked at over the next frames, not all in one", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  local totals = {}
  for i = 1, 3200 do totals[tostring(1000 + i)] = 10 end
  A.Depth.OnScan(scanOf(totals))
  H.eq(A.Sold.Count(), 0, "nothing is done inside Auctionator's own call")
  H.truthy(A.Sold.Pending())
  timer.flush(1)
  H.eq(A.Sold.Count(), 1500, "one frame's worth")
  timer.flush()
  H.eq(A.Sold.Count(), 3200)
  H.falsy(A.Sold.Pending())
end)

test("Depth hears the scan and the totals are what is listed in all, for plain items only", function()
  local A = load()
  A.Depth.OnScan({
    ["123"] = { { price = 100, available = 40 }, { price = 120, available = 10 } },
    ["g:124:200"] = { { price = 900, available = 1 } },
    ["p:7"] = { { price = 5, available = 3 } },
    ["77"] = { { price = 5, available = "x" }, "junk" },
    ["88"] = {},
  })
  H.eq(A.Sold.Record("123").total, 50)
  H.eq(A.Sold.Record("123").t, T0)
  H.eq(A.Sold.Count(), 1, "gear, pets and items with no count are not followed")
  clock.now = T0 + HOUR
  A.Depth.OnScan({ ["123"] = {} })
  H.eq(A.Sold.Record("123").total, 50, "an item the scan lists with no auctions says nothing about how many are left")
end)

test("a search that shows only some versions of a gear item is not a look at all of it", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  A.Sold.Observe("123", 300, T0)                              -- every version of the item together: gear is followed by its id
  A.Sold.Observe("55", 40, T0)
  local function entry(n) return { { price = 1, available = n } } end
  clock.now = T0 + HOUR
  A.Depth.OnScan({ ["g:123:200"] = entry(100), ["123"] = entry(100), ["55"] = entry(30) })
  timer.flush()
  H.eq(A.Sold.Record("123").total, 300, "100 of the 300 is no sale of 200")
  H.eq(A.Sold.Record("55").total, 30, "an item with no versions is looked at")
  clock.now = T0 + 2 * HOUR
  A.Depth.OnScan({ ["gr:123:of the Bear"] = entry(100), ["123"] = entry(100) })
  timer.flush()
  H.eq(A.Sold.Record("123").total, 300, "nor is a suffix's share of it")
  clock.now = T0 + 3 * HOUR
  A.Sold.FullScanStarted(clock.now)
  A.Depth.OnScan({ ["g:123:200"] = entry(150), ["gr:123:of the Bear"] = entry(100), ["123"] = entry(250) })
  timer.flush()
  H.eq(A.Sold.Record("123").total, 250, "a whole scan sees every version")
  H.eq(A.Sold.Record("123").days[1][2], 50)
end)

-- Auctionator's version keys (g:id:itemlevel) start at item level 168: lower gear shows a page of its versions under the plain id.
test("a search for low-level gear, whose versions the scan does not name, is not a look at all of it", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer, class = { [77] = 4 } })
  A.Sold.Observe("77", 300, T0)
  A.Sold.Observe("55", 40, T0)
  local function entry(n) return { { price = 1, available = n } } end
  clock.now = T0 + HOUR
  A.Depth.OnScan({ ["77"] = entry(100), ["55"] = entry(30) })
  timer.flush()
  H.eq(A.Sold.Record("77").total, 300, "100 of the 300 is no sale of 200")
  H.eq(A.Sold.Record("55").total, 30, "a trade good is looked at")
  clock.now = T0 + 2 * HOUR
  A.Sold.FullScanStarted(clock.now)
  A.Depth.OnScan({ ["77"] = entry(250), ["55"] = entry(30) })
  timer.flush()
  H.eq(A.Sold.Record("77").total, 250, "a whole scan has seen every version")
end)

test("a search made while a whole scan is under way is not that scan", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer, class = { [77] = 4 } })
  for i = 1, 40 do A.Depth.Record(string.format("%d", 9000 + i), 100, 1, 1, Fx.TODAY, true) end
  A.Sold.Observe("77", 300, T0)
  local function entry(n) return { { price = 1, available = n } } end
  clock.now = T0 + HOUR
  A.Sold.FullScanStarted(clock.now)
  A.Depth.OnScan({ ["77"] = entry(100) })
  timer.flush()
  H.eq(A.Sold.Record("77").total, 300, "two keys of forty is a search, however long the whole scan has been going")
  local scan = { ["77"] = entry(250) }
  for i = 1, 12 do scan[string.format("%d", 9000 + i)] = entry(5) end
  A.Depth.OnScan(scan)
  timer.flush()
  H.eq(A.Sold.Record("77").total, 250, "the scan itself")
end)

test("what is waiting is done at once when the game is closing", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  A.Depth.OnScan(scanOf({ ["1"] = 10 }))
  A.Sold.FullScanStarted(T0)
  H.truthy(A.Sold.Pending())
  A.Sold.Flush()
  H.falsy(A.Sold.Pending())
  H.eq(A.Sold.Record("1").total, 10)
end)

test("a count that is not a count is left out of what is listed", function()
  local A = load()
  A.Depth.OnScan({ ["66"] = { { price = 1, available = -5 }, { price = 1, available = 7 }, { price = 1, available = 0 } } })
  H.eq(A.Sold.Record("66").total, 7)
end)

test("a sale between looks either side of midnight goes to the day of the later look", function()
  local A = load()
  A.Sold.Observe("5", 100, T0 + 11 * HOUR)                  -- 23:00 on day 1005
  A.Sold.Observe("5", 90, T0 + 13 * HOUR)                   -- 01:00 on day 1006
  local days = A.Sold.Record("5").days
  H.eq(#days, 1)
  H.eq(days[1][1], 1006)
  H.eq(days[1][2], 10)
  H.eq(days[1][3], 2 * HOUR)
end)

test("a whole scan (start, the scan, complete) counts what sold out; a search does not", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  listAll(A, 4, 100, T0)
  clock.now = T0 + HOUR
  -- a search that shows only item 1
  A.Depth.OnScan(scanOf({ ["1"] = 90 }))
  timer.flush()
  H.eq(A.Sold.Record("2").total, 100, "a search says nothing about the other items")
  clock.now = T0 + 2 * HOUR
  A.Sold.FullScanStarted(clock.now)
  A.Depth.OnScan(scanOf({ ["1"] = 85, ["2"] = 95, ["3"] = 100 }))
  A.Sold.FullScanCompleted(clock.now)
  timer.flush()
  H.eq(A.Sold.Record("4").total, 0, "4 was not in the whole scan")
  H.eq(A.Sold.Record("4").days[1][2], 100)
  H.eq(A.Sold.Record("3").total, 100)
  H.eq(A.Sold.lastSweep.gone, 1)
end)

test("the sweep waits for the scan's own looks, however many frames those take", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  A.Sold.CHUNK = 2
  listAll(A, 6, 100, T0)
  clock.now = T0 + HOUR
  A.Sold.FullScanStarted(clock.now)
  A.Depth.OnScan(scanOf({ ["1"] = 90, ["2"] = 90, ["3"] = 90, ["4"] = 90, ["5"] = 90 }))
  A.Sold.FullScanCompleted(clock.now)          -- Auctionator says it is done long before the looks are
  H.eq(A.Sold.Record("1").total, 100, "none looked at yet")
  timer.flush()
  A.Sold.CHUNK = 1500
  H.eq(A.Sold.Record("5").total, 90)
  H.eq(A.Sold.Record("6").total, 0, "6 was the one not in the scan")
  H.eq(A.Sold.Record("1").days[1][2], 10, "and the ones in it were not called sold out")
  H.eq(A.Sold.lastSweep.gone, 1)
end)

test("a scan that fails sweeps nothing, and neither does a completion with no start", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  listAll(A, 4, 100, T0)
  clock.now = T0 + HOUR
  A.Sold.FullScanStarted(clock.now)
  A.Depth.OnScan(scanOf({ ["1"] = 90, ["2"] = 90, ["3"] = 90 }))
  A.Sold.FullScanFailed()
  A.Sold.FullScanCompleted(clock.now)
  timer.flush()
  H.eq(A.Sold.Record("4").total, 100)
  H.eq(A.Sold.lastSweep, nil)
  A.Sold.FullScanCompleted(clock.now)
  timer.flush()
  H.eq(A.Sold.Record("4").total, 100, "a completion we never saw the start of")
end)

test("the faction a scan was made for is the one it is kept under, even if it changes while the frames go by", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  A.Sold.CHUNK = 1
  A.Depth.OnScan(scanOf({ ["1"] = 10, ["2"] = 10, ["3"] = 10 }))
  timer.flush(1)
  faction = "Alliance"
  timer.flush()
  H.eq(A.Sold.Count(), 0, "nothing of that scan leaked into the Alliance")
  faction = "Horde"
  H.eq(A.Sold.Count(), 3)
end)

-- ---------------------------------------------------------------------------
-- The addon's own scan
-- ---------------------------------------------------------------------------
-- results[key] = { lowest unit price, how many at it, how many listed in all }
local function saveScan(A, results, at, extra)
  local info = { time = at, day = A.Adapter.TimeToDay(at), auctions = 10, seconds = 3 }
  local opts = { now = true }
  for k, v in pairs(extra or {}) do opts[k] = v end
  return A.ScanStore.Save(results, info, opts)
end

test("a scan Auction House To Go saved is looked at, and what is missing from the next one has sold out", function()
  local A = load()
  saveScan(A, { ["1"] = { 100, 5, 100 }, ["2"] = { 100, 5, 100 }, ["3"] = { 100, 5, 100 }, ["4"] = { 100, 5, 100 } }, T0)
  H.eq(A.Sold.Record("1").total, 100)
  saveScan(A, { ["1"] = { 100, 5, 80 }, ["2"] = { 100, 5, 100 }, ["3"] = { 100, 5, 70 } }, T0 + HOUR)
  H.eq(A.Sold.Record("1").days[1][2], 20)
  H.eq(A.Sold.Record("3").days[1][2], 30)
  H.eq(A.Sold.Record("4").total, 0)
  H.eq(A.Sold.Record("4").days[1][2], 100, "it left the Auction House altogether")
  H.eq(A.Sold.lastSweep.gone, 1)
  local perDay = A.Sold.Rate("1", T0 + HOUR)
  H.eq(perDay, nil, "one hour of looking is not a rate yet")
end)

test("a browse scan (no count at the lowest price) counts too", function()
  local A = load()
  saveScan(A, { ["1"] = { 100, 1, 50 }, ["2"] = { 100, 1, 50 } }, T0, { noDepth = true })
  saveScan(A, { ["1"] = { 100, 1, 40 }, ["2"] = { 100, 1, 50 } }, T0 + HOUR, { noDepth = true })
  H.eq(A.Sold.Record("1").days[1][2], 10)
end)

test("a scan saved a slice at a time is swept when it ends", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  local first, second = {}, {}
  for i = 1, 3200 do
    first[tostring(i)] = { 100, 1, 10 }
    if i > 100 then second[tostring(i)] = { 100, 1, 10 } end
  end
  saveScan(A, first, T0, { now = false })
  timer.flush()
  saveScan(A, second, T0 + HOUR, { now = false })
  H.eq(A.Sold.Record("50").total, 10, "not swept before the whole scan is saved")
  timer.flush()
  H.eq(A.Sold.Record("50").total, 0)
  H.eq(A.Sold.Record("50").days[1][2], 10)
  H.eq(A.Sold.Record("200").total, 10)
end)

test("a scan saved at once is swept at once", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  saveScan(A, { ["1"] = { 100, 5, 100 }, ["4"] = { 100, 5, 100 } }, T0)
  saveScan(A, { ["1"] = { 100, 5, 100 } }, T0 + HOUR)
  H.eq(A.Sold.Record("4").total, 0, "before any frame has run")
end)

test("a fault in Sold never stops a scan from being saved", function()
  local A = load()
  A.Sold.Observe = function() error("boom") end
  A.Sold.Sweep = function() error("boom") end
  local status = saveScan(A, { ["1"] = { 100, 1, 50 } }, T0)
  H.eq(status, "done")
  H.truthy(A.ScanStore.Series("1"), "the price was kept")
end)

test("a fault while looking at Auctionator's scan is kept for /ahtg debug and never raised", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  local scan = scanOf({ ["1"] = 10, ["2"] = 10 })
  scan["2"] = { setmetatable({}, { __index = function() error("odd entry") end }) }     -- reading it raises (the same in LuaJIT)
  A.Depth.OnScan(scan)
  H.nothrows(function() timer.flush() end)
  H.truthy(A.Sold.Record("1"), "the others are looked at")
  H.truthy(tostring(A.Sold.lastError):find("odd entry", 1, true), "kept for /ahtg debug: " .. tostring(A.Sold.lastError))
  H.truthy(table.concat(A.Sold.DebugLines(), "\n"):find("odd entry", 1, true))
end)

-- ---------------------------------------------------------------------------
-- Housekeeping
-- ---------------------------------------------------------------------------
test("Prune drops days past a week and items not looked at for a week", function()
  local A = load()
  A.Sold.Observe("1", 100, T0)
  A.Sold.Observe("1", 90, T0 + HOUR)
  A.Sold.Observe("2", 100, T0 + 10 * DAY)
  A.Sold.Observe("2", 90, T0 + 10 * DAY + HOUR)
  A.Sold.Observe("3", 100, T0 + 10 * DAY)
  clock.now = T0 + 17 * DAY
  A.Sold.Prune({ now = true })
  H.eq(A.Sold.Record("1"), nil, "last looked at 17 days ago")
  H.eq(#A.Sold.Record("2").days, 1, "7 days ago: kept")
  H.truthy(A.Sold.Record("3"))
  clock.now = T0 + 25 * DAY
  A.Sold.Prune({ now = true })
  H.eq(A.Sold.Count(), 0)
  H.eq(A.db.sold.realms[A.ScanStore.Bucket()], nil, "an empty market is not kept")
end)

test("Prune over many items goes a slice a frame", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  A.Sold.CHUNK = 10
  for i = 1, 50 do A.Sold.Observe(tostring(i), 5, T0) end
  clock.now = T0 + 30 * DAY
  A.Sold.Prune()
  H.eq(A.Sold.Count(), 50, "nothing yet")
  timer.flush()
  H.eq(A.Sold.Count(), 0)
  A.Sold.CHUNK = 1500
end)

test("Reset erases every market and what is still waiting", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  A.Sold.Observe("1", 5, T0)
  faction = "Alliance"
  A.Sold.Observe("1", 5, T0)
  A.Depth.OnScan(scanOf({ ["9"] = 4 }))
  A.Sold.Reset()
  timer.flush()
  H.eq(A.Sold.Count(), 0)
  faction = "Horde"
  H.eq(A.Sold.Count(), 0)
  H.falsy(A.Sold.Pending())
  H.eq(next(A.db.sold.realms), nil)
end)

test("a saved file from before has a place for it, and the data is left as it is", function()
  local db = H.newA(FILES, Fx.env({ time = function() return T0 end })).InitDB({ version = 3, sold = { realms = { x = { ["1"] = "5,5|" } } } })
  H.eq(db.sold.realms.x["1"], "5,5|")
  local fresh = H.newA(FILES, Fx.env({ time = function() return T0 end })).InitDB({ version = 3 })
  H.eq(fresh.sold, { realms = {} })
end)

test("/ahtg debug says what is followed and how the last whole-scan check went", function()
  local A = load()
  H.eq(A.Sold.DebugLines()[1], "Sold per day: nothing followed yet on this market")
  listAll(A, 4, 100, T0)
  H.eq(A.Sold.DebugLines()[1], "Sold per day: 4 items followed on this market")
  for i = 1, 3 do A.Sold.Observe(tostring(i), 90, T0 + HOUR) end
  A.Sold.Sweep(T0 + HOUR, T0 + HOUR, { now = true })
  local text = table.concat(A.Sold.DebugLines(), "\n")
  H.truthy(text:find("last whole scan: saw 3 of 4 listed items, 1 sold out", 1, true), text)
  for i = 5, 14 do A.Sold.Observe(tostring(i), 90, T0 + 2 * HOUR) end
  A.Sold.Sweep(T0 + 2 * HOUR + 1, T0 + 2 * HOUR + 1, { now = true })
  text = table.concat(A.Sold.DebugLines(), "\n")
  H.truthy(text:find("not used: saw 0 of 13 listed items", 1, true) or text:find("not used", 1, true), text)
end)

-- ---------------------------------------------------------------------------
-- In the addon as a whole
-- ---------------------------------------------------------------------------
local FULL = { ScanStart = "replicate_scan_start", ScanProgress = "replicate_scan_progress",
  ScanComplete = "replicate_scan_complete", ScanFailed = "replicate_scan_failed" }
local BROWSE = { ScanStart = "full_incremental_scan_start", ScanProgress = "full_incremental_scan_progress",
  ScanComplete = "full_incremental_scan_complete", ScanFailed = "full_incremental_scan_failed" }

local function newBus()
  local bus = { registered = {} }
  function bus:Register(listener, names)
    for _, name in ipairs(names) do
      self.registered[name] = self.registered[name] or {}
      table.insert(self.registered[name], listener)
    end
    return self
  end
  function bus.fire(name, ...)
    for _, listener in ipairs(bus.registered[name] or {}) do listener:ReceiveEvent(name, ...) end
  end
  return bus
end

local function world()
  local A, env = Boot.boot({ raw = true })
  local bus = newBus()
  env.Auctionator.EventBus, env.Auctionator.FullScan, env.Auctionator.IncrementalScan = bus, { Events = FULL }, { Events = BROWSE }
  local now = T0
  env.time = function(t) if t then return Fx.DAY0 end return now end
  env.UnitFactionGroup = function() return "Horde" end
  A.Main.InitModules(nil)
  A.Main.Setup()
  A.Controller.Reload()
  env.C_Timer.flush()
  return { A = A, env = env, bus = bus, at = function(t) now = t end }
end

test("Auctionator's scan events start and end a whole-scan check, for both of its scans", function()
  for _, events in ipairs({ FULL, BROWSE }) do
    local w = world()
    for i = 1, 4 do w.A.Sold.Observe(tostring(i), 100, T0) end
    w.at(T0 + HOUR)
    w.bus.fire(events.ScanStart)
    w.A.Depth.OnScan(scanOf({ ["1"] = 90, ["2"] = 90, ["3"] = 90 }))
    w.bus.fire(events.ScanComplete)
    w.env.C_Timer.flush()
    H.eq(w.A.Sold.Record("4").total, 0, "4 sold out after " .. events.ScanStart)
    H.eq(w.A.Sold.Record("1").total, 90)
  end
end)

test("a failed scan clears the start", function()
  local w = world()
  for i = 1, 4 do w.A.Sold.Observe(tostring(i), 100, T0) end
  w.at(T0 + HOUR)
  w.bus.fire(BROWSE.ScanStart)
  w.A.Depth.OnScan(scanOf({ ["1"] = 90, ["2"] = 90, ["3"] = 90 }))       -- enough of it for a completion to sweep
  w.bus.fire(BROWSE.ScanFailed)
  w.bus.fire(BROWSE.ScanComplete)
  w.env.C_Timer.flush()
  H.eq(w.A.Sold.Record("4").total, 100)
end)

test("the saved data is set up at load, and old items are pruned when the prices are read again", function()
  local w = world()
  H.truthy(w.A.db.sold and w.A.db.sold.realms)
  w.A.Sold.Observe("1", 5, T0 - 30 * DAY)
  w.A.Controller.Reload()
  w.env.C_Timer.flush()
  H.eq(w.A.Sold.Record("1"), nil)
end)

test("the item view shows a dash with nothing known, and the rate once there is one", function()
  local w = world()
  local A = w.A
  local win = Boot.open(A, w.env)
  local function show(id)
    A.Controller.Select(id)
    w.env.C_Timer.flush()
    Stub.settle(w.env)
  end
  show(12359)
  local view = win.itemView
  H.truthy(view.stat.sold, "a Sold stat")
  H.eq(view.stat.sold.label:GetText(), "Est. sold / day")
  local function text(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  H.eq(text(view.stat.sold.value:GetText()), "—")
  A.Sold.Observe("12359", 1000, T0 - 5 * HOUR)
  A.Sold.Observe("12359", 880, T0)
  show(nil)
  show(12359)
  H.eq(text(view.stat.sold.value:GetText()), "576", "120 units over 5 hours: 576 a day")
  A.Sold.Observe("12359", 880, T0 + 1)
  show(10620)
  H.eq(text(view.stat.sold.value:GetText()), "—", "an item nobody looked at twice")
end)

test("an open item view follows the numbers as a scan is looked at", function()
  local w = world()
  local A = w.A
  local win = Boot.open(A, w.env)
  A.Controller.Select(12359)
  w.env.C_Timer.flush()
  Stub.settle(w.env)
  local function text(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  A.Sold.Observe("12359", 1000, T0 - 5 * HOUR)
  w.A.Depth.OnScan(scanOf({ ["12359"] = 880 }))
  H.eq(text(win.itemView.stat.sold.value:GetText()), "—", "not looked at yet")
  w.env.C_Timer.flush()
  H.eq(text(win.itemView.stat.sold.value:GetText()), "576", "the view heard that it was")
end)

test("logging out finishes the looks that were waiting", function()
  local w = world()
  w.A.Depth.OnScan(scanOf({ ["12359"] = 880 }))
  H.eq(w.A.Sold.Record("12359"), nil, "not looked at yet")
  w.A.FireEvent("PLAYER_LOGOUT")
  H.eq(w.A.Sold.Record("12359").total, 880)
end)

test("/ahtg reset sold erases it", function()
  local w = world()
  w.A.Sold.Observe("1", 5, T0)
  w.A.Slash.Handle("reset sold")
  H.eq(w.A.Sold.Count(), 1, "asks first")
  w.A.Slash.Handle("reset sold confirm")
  H.eq(w.A.Sold.Count(), 0)
end)

test("/ahtg debug carries the sold-per-day lines", function()
  local w = world()
  w.A.Sold.Observe("1", 5, T0)
  H.truthy(table.concat(w.A.Debug.Lines(), "\n"):find("Sold per day: 1 item followed on this market", 1, true))
end)
