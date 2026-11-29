local H = require("harness")
local Boot = require("boot_ui")
local Fx = require("fixtures")
local Seed = require("seed_world")
local test = H.test

-- The seed is for showing. These tests boot the whole addon with a seed folder and check two things: what the window now
-- has (items and days the player never scanned) and what it must never have (the seed in the website file, in the
-- long-term history, or in "New finds").

local boot = Seed.boot

-- ---------------------------------------------------------------------------
-- What the window has
-- ---------------------------------------------------------------------------
test("Reload opens the seed before it builds the list, and the seed's items are in it", function()
  local A, _, calls = boot()
  H.eq(calls, { "AuctionatorAlmanacSeed" })
  local ids = {}
  for _, id in ipairs(A.Controller.ids) do ids[id] = true end
  H.truthy(ids[880001] and ids[880002], "the items only the seed has")
  H.truthy(ids[12359], "and the player's own")
  local s = A.Controller.Summary(880001)
  H.truthy(s.seed, "marked as coming from the seed")
  H.eq(s.last, 5000)
end)

test("an item the player has scanned is unchanged by a seed that only repeats its days", function()
  local seeded = boot()
  local plain = boot({ seed = false })
  H.eq(seeded.Controller.Series(12359).live, plain.Controller.Series(12359).live)
  H.falsy(seeded.Controller.Summary(12359).seed)
end)

test("the player's own day stands, and the seed adds only days the player has none for", function()
  local seed = Seed.sample()
  seed.market["12359"] = "1|1000,1,2,9;1002,50,60,7;1005,3,4,1"     -- own has 1000 and 1005, not 1002
  local A = boot({ seed = seed })
  local series = A.Adapter.DisplaySeries("12359")
  local byDay = {}
  for _, d in ipairs(series.days) do byDay[d.day] = d end
  H.eq(byDay[1000].low, 11000, "own day 1000 untouched")
  H.eq(byDay[1005].high, 11240, "own day 1005 untouched")
  H.eq(byDay[1002], { day = 1002, low = 50, high = 60, qty = 7 }, "the missing day comes from the seed")
  H.eq(series.seed, 1)
  for i = 2, #series.days do H.truthy(series.days[i].day > series.days[i - 1].day, "days ascending") end
  H.eq(series.last, 11240, "the player's price for the newest day")
end)

test("a seed day newer than the player's newest moves the price shown", function()
  local seed = Seed.sample()
  seed.market["19019"] = "4900000|1005,4900000,4900000,2"          -- own has 1004 only
  local A = boot({ seed = seed })
  local series = A.Adapter.DisplaySeries("19019")
  H.eq(series.last, 4900000)
  H.eq(series.seed, 1)
  H.eq(A.Controller.Summary(19019).last, 4900000)
end)

test("a player with no prices of their own sees the seed, and 'newest data' is not claimed from it", function()
  local A = boot({ empty = true, thin = 1 })
  H.eq(A.Controller.pricedCount, 3)
  H.eq(A.Controller.newestDay, nil, "no scan day of the player's own")
  H.eq(A.Controller.oldestDay, nil)
end)

test("the item cache shows the seed's name until the game answers, and never saves it", function()
  local A, env = boot()
  local info = A.Items.Get(880001)
  H.eq(info.name, "Seed Item")
  H.eq(A.Items.Name(880001), "Seed Item")
  H.eq(A.db.items[880001], nil, "nothing of the seed is saved")
  H.truthy(A.Items.NameIndex()[880001], "and the name can be searched")
  -- the game now knows the item, with its own name
  Boot.ITEMS[880001] = { name = "Game Name", quality = 3, class = 7, sub = 12, sell = 777 }
  A.Items.OnLoaded(880001, true)
  env.C_Timer.flush()
  local after = A.Items.Get(880001)
  Boot.ITEMS[880001] = nil
  H.eq(after.name, "Game Name")
end)

-- ---------------------------------------------------------------------------
-- What it must never reach
-- ---------------------------------------------------------------------------
test("the website file is the same with a seed loaded as without one", function()
  local seeded = boot()
  local plain = boot({ seed = false })
  H.eq(seeded.Export.Build(), plain.Export.Build())
end)

test("long-term history takes nothing from a seed", function()
  local seeded = boot()
  local plain = boot({ seed = false })
  local tracked = { [880001] = true, [880002] = true, [12359] = true }
  seeded.History.Snapshot(seeded.Adapter, tracked, 1005, 365)
  plain.History.Snapshot(plain.Adapter, tracked, 1005, 365)
  H.eq(seeded.db.history.items, plain.db.history.items)
  H.eq(seeded.db.history.items[880001], nil)
end)

test("New finds remembers no first-seen day, and no floor, from a seed", function()
  local seed = Seed.sample()
  seed.market["880003"] = "700|990,700,700,1;1005,700,700,1"        -- a seed day earlier than any of the player's
  local seeded = boot({ seed = seed })
  local plain = boot({ seed = false })
  seeded.Discovery.Observe(seeded.Controller.summaries, seeded.Controller.oldestDay)
  plain.Discovery.Observe(plain.Controller.summaries, plain.Controller.oldestDay)
  H.eq(seeded.db.discovery, plain.db.discovery)
  H.eq(seeded.db.discovery.first[880001], nil)
  H.eq(seeded.db.discovery.floor, 1000)
end)

test("a player with enough prices of their own never opens the folder, whatever the window does", function()
  local A, _, calls = boot({ thin = 6 })
  H.eq(#calls, 0)
  local ids = {}
  for _, id in ipairs(A.Controller.ids) do ids[id] = true end
  H.falsy(ids[880001])
end)

test("the seed is decided once, however often the data reloads", function()
  local A, e, calls = boot()
  A.Controller.Reload()
  e.C_Timer.flush()
  H.eq(#calls, 1)
end)

-- ---------------------------------------------------------------------------
-- Found in review: the other places the seed's prices could have been kept
-- ---------------------------------------------------------------------------
test("watching an item that has only the seed's price does not save that price", function()
  local A = boot()
  A.UI.Detail.ToggleWatch(880001)
  H.truthy(A.History.IsWatched(880001))
  H.eq(A.db.history.watched[880001].price, nil, "the seed's price is not the player's price at the time they watched")
  A.UI.Detail.ToggleWatch(12359)
  H.truthy(A.db.history.watched[12359].price, "an item the player has scanned keeps its price")
end)

test("New finds never lists an item that only the seed knows", function()
  local A = boot()
  A.Discovery.Observe(A.Controller.summaries, A.Controller.oldestDay)
  local result = A.Discovery.NewFinds(A.Controller.summaries, A.Controller.newestDay, { window = 60 })
  for _, row in ipairs(result.rows) do H.falsy(row.s.seed, "item " .. row.id .. " is the seed's") end
  H.eq(result.seen, 5, "and it is not counted among the items seen: the five the player scanned")
end)

test("an item the player has scanned keeps its own first and last day when the seed adds earlier days", function()
  local seed = Seed.sample()
  seed.market["12359"] = "1|990,1,2,9;995,1,2,9"                  -- two days before the player's first (1000)
  local A = boot({ seed = seed })
  local s = A.Controller.Summary(12359)
  H.truthy(s.seed, "the series used seed days")
  H.eq(s.ownFirstDay, 1000)
  H.eq(s.ownLastDay, 1005)
  A.Discovery.Observe(A.Controller.summaries, A.Controller.oldestDay)
  H.eq(A.db.discovery.first[12359], 1000, "first seen on the player's own first day, not the seed's")
  H.eq(A.db.discovery.floor, 1000)
  H.eq(A.Controller.newestDay, 1005)
  H.eq(A.Controller.oldestDay, 1000, "the player's own items still set the first and last day of their data")
end)

test("a missing last price of the player's own is not filled in from an older seed day", function()
  local seed = Seed.sample()
  seed.market["77777"] = "50|1003,50,50,1"
  local A, env = boot({ seed = seed, reload = false, thin = 8 })
  env.Auctionator.Database.db["77777"] = { h = { ["1005"] = 100 }, l = {}, a = {} }     -- no price of its own saved as "last"
  A.Controller.Reload()
  env.C_Timer.flush()
  local series = A.Adapter.DisplaySeries("77777")
  H.eq(series.seed, 1)
  H.truthy(series.last == nil or series.last == 100, "not the seed's 50, which is two days older")
end)

test("the item cache asks the seed once per item, however often the item is looked up", function()
  local A, env = boot({ reload = false })
  local calls = 0
  local info = A.Seed.Info
  A.Seed.Info = function(id)
    if id == 880001 then calls = calls + 1 end
    return info(id)
  end
  A.Controller.Reload()
  env.C_Timer.flush()
  for _ = 1, 10 do A.Items.Get(880001) end
  H.eq(calls, 1)
end)

test("the tooltip says a price is the community's when it is", function()
  local A = boot()
  local lines = A.Tooltip.LinesFor(880001)
  H.truthy(lines[1].left:find("community", 1, true), lines[1].left)
  H.falsy(A.Tooltip.LinesFor(12359)[1].left:find("community", 1, true))
end)
