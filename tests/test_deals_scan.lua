local H = require("harness")
local Boot = require("boot_ui")
local Fx = require("fixtures")
local test = H.test

-- The deal finder after a scan (Data/Deals.lua): when the data loads again because a scan has been made, the deals it found that were
-- not there before are told, in DEALS_FOUND, if they are worth a message (5 gold of profit in all and 10% on what is paid).
-- Opening the game tells nothing, and nor does a reload that no scan has made. How the deals are found is in test_deals.lua, and
-- how they are put on the screen in test_deals_ui.lua.

Boot.ITEMS[30001] = { name = "Pricey Flip", quality = 3, class = 7, sub = 7, sell = 0 }
Boot.ITEMS[30002] = { name = "Small Flip", quality = 1, class = 7, sub = 7, sell = 0 }
Boot.ITEMS[30003] = { name = "Modest Flip", quality = 2, class = 7, sub = 7, sell = 0 }
Boot.ITEMS[30004] = { name = "Vendor Pearl", quality = 2, class = 7, sub = 7, sell = 4000 }
Boot.ITEMS[30006] = { name = "Grand Flip", quality = 4, class = 7, sub = 7, sell = 0 }

local TEN_GOLD = { 100000, 101000, 99000, 100500, 99500, 101000, 100000 }
local TEN_SILVER = { 1000, 1010, 990, 1005, 995, 1010, 1000 }

-- Auctionator's prices on the newest scan: `deals` brings the prices that are deals; without it they are all at their usual prices.
local function market(realm, deals)
  Boot.put(realm, 30001, Boot.withLast(TEN_GOLD, deals and 70000 or 100000), 30)     -- 25,000 profit each: 100,000 with 4 at the price
  Boot.put(realm, 30002, Boot.withLast(TEN_SILVER, deals and 600 or 1000), 30)        -- a deal, but of 350 copper
  Boot.put(realm, 30003, Boot.withLast(TEN_GOLD, deals and 88000 or 100000), 30)      -- 8% after the cut: 70,000 with 10 at the price
  Boot.put(realm, 30004, { deals and 3000 or 5000 }, 30)                              -- a vendor pays 4,000: 60,000 with 60 at the price
end

-- What the scan listed at those prices.
local function listed(A, env)
  Boot.scan(A, env, {
    ["30001"] = { { price = 70000, available = 4 }, { price = 75000, available = 6 } },
    ["30003"] = { { price = 88000, available = 10 } },
    ["30004"] = { { price = 3000, available = 60 }, { price = 3500, available = 10 } },
  })
end

-- The game after login with Auctionator's prices as `deals` says; every DEALS_FOUND is kept in A.found.
local function world(deals)
  local A, env = Boot.boot({ noReload = true })
  market(env.AUCTIONATOR_PRICE_DATABASE.TestRealm, deals)
  A.found = {}
  A.Bus.On("DEALS_FOUND", function(list) A.found[#A.found + 1] = list end)
  A.stampAt = Fx.NOW - 7200
  env.AUCTIONATOR_SAVEDVARS.TimeOfLastBrowseScan = A.stampAt        -- the game has been scanned before: the first read has a time
  A.Controller.Reload()
  env.C_Timer.flush()
  return A, env
end

-- A scan is made: Auctionator's prices change, the scan is heard (unless `heard` is false), its time moves, and the window reads it all.
local function scan(A, env, deals, heard)
  market(env.AUCTIONATOR_PRICE_DATABASE.TestRealm, deals)
  if deals and heard ~= false then listed(A, env) end
  A.stampAt = A.stampAt + 600
  env.AUCTIONATOR_SAVEDVARS.TimeOfLastBrowseScan = A.stampAt
  A.Controller.CheckForNewData()
  env.C_Timer.flush()
end

local function ids(list)
  local out = {}
  for i, d in ipairs(list or {}) do out[i] = d.id end
  return out
end

test("the game opening says nothing of the deals it finds, however many", function()
  local A = world(true)
  H.eq(#A.found, 0)
  H.eq(ids(A.Deals.Rows()), { 30001, 30002, 30003, 30004 }, "though they are there to see")
end)

test("a scan that finds new deals says so once, the most profitable first, with what it found", function()
  local A, env = world(false)
  H.eq(#A.found, 0)
  scan(A, env, true)
  H.eq(#A.found, 1, "one message for the scan")
  local list = A.found[1]
  H.eq(ids(list), { 30001, 30004 }, "Pricey Flip pays 100,000 in all and Vendor Pearl 60,000")
  local flip = list[1]
  H.eq(flip.kind, "flip")
  H.eq(flip.price, 70000)
  H.eq(flip.worth, 100000)
  H.eq(flip.profit, 25000)
  H.eq(flip.units, 4)
  H.eq(flip.total, 100000)
  H.near(flip.margin, 25000 / 70000)
  local vendor = list[2]
  H.eq(vendor.kind, "vendor")
  H.eq(vendor.profit, 1000)
  H.eq(vendor.units, 60)
  H.eq(vendor.total, 60000)
end)

test("a deal that is still there on the next scan is not told again", function()
  local A, env = world(false)
  scan(A, env, true)
  H.eq(#A.found, 1)
  scan(A, env, true)
  scan(A, env, true)
  H.eq(#A.found, 1, "told once")
end)

test("a deal that went away and came back is told again", function()
  local A, env = world(false)
  scan(A, env, true)
  scan(A, env, false)
  H.eq(#A.found, 1, "nothing new when the prices went back")
  scan(A, env, true)
  H.eq(#A.found, 2, "the price fell again")
  H.eq(ids(A.found[2]), { 30001, 30004 })
end)

test("only a deal worth a message is told: 5 gold in all and 10% on what is paid", function()
  local A, env = world(false)
  scan(A, env, true, false)
  H.eq(#A.found, 0, "with no count of what was listed at each price they are 25,000, 7,000 and 1,000 in all: under 5 gold")
  H.eq(#A.Deals.Rows(), 4, "they are still deals on the Overview")
  scan(A, env, false)
  scan(A, env, true)
  H.eq(#A.found, 1)
  H.eq(ids(A.found[1]), { 30001, 30004 }, "Modest Flip pays 70,000 in all, but 8% on what is paid is under 10%")
  for _, d in ipairs(A.found[1]) do
    H.truthy(d.total >= A.Deals.ALERT_TOTAL, "in all " .. d.total)
    H.truthy(d.margin >= A.Deals.ALERT_MARGIN, "margin " .. d.margin)
  end
end)

test("a reload that no scan has made says nothing, and what it found is not told as new by the next scan", function()
  local A, env = world(false)
  market(env.AUCTIONATOR_PRICE_DATABASE.TestRealm, true)
  listed(A, env)
  A.Controller.Reload()
  env.C_Timer.flush()
  H.eq(#A.found, 0, "the time of the last scan is the same")
  scan(A, env, true)
  H.eq(#A.found, 0, "so they are old news")
end)

test("the option turns the message off, and what was found then is not told when it is turned back on", function()
  local A, env = world(false)
  H.eq(A.Get("dealAlerts"), true, "it is on to start with")
  A.Set("dealAlerts", false)
  scan(A, env, true)
  H.eq(#A.found, 0)
  A.Set("dealAlerts", true)
  scan(A, env, true)
  H.eq(#A.found, 0, "the deals were there already")
  scan(A, env, false)
  scan(A, env, true)
  H.eq(#A.found, 1, "and are told when they come back")
end)

test("a scan is not lost when the finder is started again before it has finished with the last", function()
  local A, env = world(false)
  -- enough items for the finder to need more than one frame; Pricey Flip is the only one that is a deal
  local ctx = { ids = {}, depth = function() return 10, 4, true end }
  for i = 1, 1700 do ctx.ids[i] = 50000 + i end
  ctx.ids[#ctx.ids + 1] = 30001
  local quiet = A.Controller.Summary(30001)
  ctx.summary = function(id)
    if id ~= 30001 then return nil end
    local s = {}
    for k, v in pairs(quiet) do s[k] = v end
    s.last = 70000
    return s
  end
  local held = {}
  env.C_Timer = { After = function(_, fn) held[#held + 1] = fn end }
  env.AUCTIONATOR_SAVEDVARS.TimeOfLastBrowseScan = Fx.NOW - 60
  A.Deals.OnReloaded(ctx)
  A.Deals.OnReloaded(ctx)
  H.truthy(#held > 0, "the first was not done in one frame")
  while #held > 0 do table.remove(held, 1)() end
  H.eq(#A.found, 1, "told once, though the finder was started twice")
  H.eq(ids(A.found[1]), { 30001 })
end)

-- Items made up for the purpose, each a flip a day old with a week of prices: list[id] = { price, worth (the usual price), units }.
-- A flip of 7,500 against a usual 10,000 pays 2,000 on each (9,500 after the 5% cut); with 25 at the price that is 50,000 in all.
local function made(list, order)
  local ctx = { ids = order, depth = function(id) return 10, list[id].units, true end }
  ctx.summary = function(id) return { last = list[id].price, med = list[id].worth, nDays = 7, ageDays = 0 } end
  return ctx
end

-- What a scan tells when the finder looks at `list`.
local function told(A, env, list, order)
  A.stampAt = A.stampAt + 600
  env.AUCTIONATOR_SAVEDVARS.TimeOfLastBrowseScan = A.stampAt
  local before = #A.found
  A.Deals.OnReloaded(made(list, order))
  return ids(A.found[before + 1])
end

test("a deal exactly at 5 gold in all and exactly 10% on what is paid is told, and one a copper short of either is not", function()
  local A, env = world(false)
  local list = {
    [1] = { price = 7500, worth = 10000, units = 25 },       -- 2,000 on each: 50,000 in all, to the copper
    [2] = { price = 7500, worth = 10000, units = 24 },       -- 48,000
    [3] = { price = 10000, worth = 11579, units = 50 },      -- 11,000 after the cut: 1,000 on each is exactly 10%: 50,000 in all
    [4] = { price = 10001, worth = 11579, units = 51 },      -- 999 on each: 9.99%
  }
  H.eq(told(A, env, list, { 1, 2, 3, 4 }), { 1, 3 })
end)

test("what a scan tells is the most profit in all first, and an even total goes by the item's number", function()
  local A, env = world(false)
  local list = {
    [5] = { price = 7500, worth = 10000, units = 30 },       -- 60,000
    [6] = { price = 7500, worth = 10000, units = 45 },       -- 90,000
    [7] = { price = 7500, worth = 10000, units = 30 },       -- 60,000 again
    [8] = { price = 7500, worth = 10000, units = 60 },       -- 120,000
  }
  H.eq(told(A, env, list, { 7, 5, 6, 8 }), { 8, 6, 5, 7 })
end)

test("a deal that is worth a message and is there when the game opens is not told, whatever the time of the last scan", function()
  local A, env = Boot.boot({ noReload = true })
  local realm = env.AUCTIONATOR_PRICE_DATABASE.TestRealm
  -- 250,000 on each, with no count of how many: worth a message by itself
  Boot.put(realm, 30006, Boot.withLast({ 1000000, 1010000, 990000, 1005000, 995000, 1010000, 1000000 }, 700000), 30)
  A.found = {}
  A.Bus.On("DEALS_FOUND", function(list) A.found[#A.found + 1] = list end)
  env.AUCTIONATOR_SAVEDVARS.TimeOfLastBrowseScan = Fx.NOW - 7200
  A.Controller.Reload()
  env.C_Timer.flush()
  H.eq(ids(A.Deals.Rows()), { 30006 }, "it is a deal")
  H.truthy(A.Deals.Rows()[1].total >= A.Deals.ALERT_TOTAL and A.Deals.Rows()[1].margin >= A.Deals.ALERT_MARGIN, "and worth a message")
  H.eq(#A.found, 0, "but it was there before this game")
  A.Controller.Reload()
  env.C_Timer.flush()
  H.eq(#A.found, 0, "and a second read of the same scan says nothing either")
end)
