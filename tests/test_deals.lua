local H = require("harness")
local Fx = require("fixtures")
local test = H.test

-- The deal finder (Data/Deals.lua): items whose lowest price now is under what they are worth, worked out as the profit to be made
-- by buying at the lowest price and selling again. Three kinds: a Flip (buy, resell at the usual price on the Auction House, which
-- keeps its cut), a Vendor deal (buy, sell to a vendor, which keeps nothing) and a Rare (an item that is seldom listed, bought at
-- its cheapest). How the Overview lists them is in test_overview.lua, and the message after a scan in test_deals_scan.lua.

local function load(settings)
  local A = H.newA({ "Core/Init.lua", "Core/Format.lua", "Data/Fees.lua", "Data/Stats.lua", "Data/Deals.lua" }, Fx.env({}))
  A.db = A.InitDB({})
  for k, v in pairs(settings or {}) do A.db.settings[k] = v end
  return A
end

-- A summary the way the Controller makes it, from the daily lows. opts: qty (listed each day), last (the price now, if not the
-- newest day's low), age (days since the newest day).
local function summary(A, lows, opts)
  opts = opts or {}
  local days = {}
  for i, low in ipairs(lows) do days[i] = { day = 1000 + i - 1, low = low, high = low, qty = opts.qty } end
  local newest = 1000 + #lows - 1
  return A.Stats.Summarize({ key = "1", last = opts.last or lows[#lows], days = days }, newest + (opts.age or 0))
end

-- seven days around 10,000 and then a price of `now`
local function steady(A, now, opts)
  return summary(A, { 10000, 10100, 9900, 10000, 10050, 9950, 10000, now }, opts)
end

local function copper(g, s, c) return (g or 0) * 10000 + (s or 0) * 100 + (c or 0) end

-- ---------------------------------------------------------------------------
-- A flip
-- ---------------------------------------------------------------------------
test("a flip is buying at the lowest price and selling again at the usual price, after the Auction House's cut", function()
  local A = load()
  local d = A.Deals.Evaluate(steady(A, 8000))
  H.truthy(d, "8,000 against a usual 10,000")
  H.eq(d.kind, "flip")
  H.eq(d.price, 8000)
  H.eq(d.worth, 10000, "the usual price is the median of the daily lows")
  H.eq(d.profit, 1500, "9,500 after the 5% cut, less the 8,000 paid")
  H.near(d.margin, 1500 / 8000)
  H.eq(d.units, nil, "how many are at that price is not known")
  H.eq(d.total, 1500, "so one is counted")
end)

test("the usual price is the median, not the mean, so one wild day does not make a deal or hide one", function()
  local A = load()
  local spiked = summary(A, { 10000, 10000, 10000, 10000, 10000, 90000, 8000 })
  H.eq(spiked.avg > 20000, true, "the mean is dragged up by the spike")
  H.eq(A.Deals.Evaluate(spiked).worth, 10000, "the median is not")
  local crashed = summary(A, { 10000, 10000, 10000, 10000, 10000, 100, 9900 })
  H.eq(A.Deals.Evaluate(crashed), nil, "9,900 is no deal against a usual 10,000, whatever the one day of 100 did to the mean")
end)

test("the cut is the player's: 15% at a neutral Auction House takes more of the profit", function()
  local A = load({ ahCut = 15 })
  local d = A.Deals.Evaluate(steady(A, 8000))
  H.eq(d.profit, 500, "8,500 after the cut, less the 8,000 paid")
  H.eq(A.Deals.Evaluate(steady(A, 8400)), nil, "100 profit on 8,400 is a margin of 1%")
  local five = load()
  H.eq(five.Deals.Evaluate(steady(five, 8400)).kind, "flip", "while at 5% the same price is a deal")
end)

test("a flip must pay at least 5% and at least a silver on what it costs", function()
  local A = load()
  H.truthy(A.Deals.Evaluate(steady(A, 9000)), "500 on 9,000 is 5.5%")
  H.eq(A.Deals.Evaluate(steady(A, 9100)), nil, "400 on 9,100 is 4.4%")
  H.eq(A.Deals.Evaluate(steady(A, 9500)), nil, "nothing after the cut")
  H.eq(A.Deals.Evaluate(steady(A, 10000)), nil, "at the usual price")
  H.eq(A.Deals.Evaluate(steady(A, 12000)), nil, "over it")
  -- a margin that is large but of a few copper is not worth the clicks
  local cheap = summary(A, { 12, 12, 12, 12, 12, 12, 12, 10 })
  H.eq(A.Deals.Evaluate(cheap), nil, "1 copper on 10 is 10% but a copper")
  local fine = summary(A, { 120, 120, 120, 120, 120, 120, 120, 100 })
  H.eq(A.Deals.Evaluate(fine), nil, "14 copper on 100 is 14% but under a silver")
  local enough = summary(A, { 1300, 1300, 1300, 1300, 1300, 1300, 1300, 1100 })
  H.eq(A.Deals.Evaluate(enough).profit, 135, "a silver and a bit on 1,100 is a deal")
end)

test("a flip needs five days of prices behind it and a price from today or yesterday", function()
  local A = load()
  H.truthy(A.Deals.Evaluate(summary(A, { 10000, 10000, 10000, 10000, 8000 })), "five days")
  H.eq(A.Deals.Evaluate(summary(A, { 10000, 10000, 10000, 8000 })), nil, "four days say too little of what it usually costs")
  H.truthy(A.Deals.Evaluate(steady(A, 8000, { age = 1 })), "seen yesterday")
  H.eq(A.Deals.Evaluate(steady(A, 8000, { age = 2 })), nil, "two days ago it may be gone")
  H.truthy(A.Deals.Evaluate(summary(A, { 10000, 10000, 10000, 10000, 8000 }, { age = 0 })))
  local noAge = steady(A, 8000)
  noAge.ageDays = nil
  H.eq(A.Deals.Evaluate(noAge), nil, "a price of no known age is not trusted to be on sale")
end)

-- ---------------------------------------------------------------------------
-- Selling to a vendor
-- ---------------------------------------------------------------------------
test("a vendor deal is a price under what a vendor pays, which has no cut and needs no history", function()
  local A = load()
  local one = summary(A, { 300 })
  local d = A.Deals.Evaluate(one, { vendor = 400 })
  H.truthy(d, "300 for what pays 400 at a vendor")
  H.eq(d.kind, "vendor")
  H.eq(d.worth, 400)
  H.eq(d.profit, 100, "the whole of it: a vendor keeps nothing")
  H.near(d.margin, 100 / 300)
  H.eq(A.Deals.Evaluate(summary(A, { 350 }), { vendor = 400 }), nil, "50 copper is not worth the trip")
  H.eq(A.Deals.Evaluate(one, { vendor = 300 }), nil, "no profit at the vendor's price")
  H.eq(A.Deals.Evaluate(one, { vendor = 0 }), nil, "an item no vendor buys")
  H.eq(A.Deals.Evaluate(one, {}), nil, "nothing known of a vendor")
  H.eq(A.Deals.Evaluate(summary(A, { 300 }, { age = 2 }), { vendor = 400 }), nil, "and a price two days old is not trusted")
  local fifteen = load({ ahCut = 15 })
  H.eq(fifteen.Deals.Evaluate(summary(fifteen, { 300 }), { vendor = 400 }).profit, 100, "the Auction House's cut is not the vendor's")
end)

test("a vendor deal under 5% is no deal either", function()
  local A = load()
  H.eq(A.Deals.Evaluate(summary(A, { 5000 }), { vendor = 5200 }), nil, "200 on 5,000 is 4%")
  H.truthy(A.Deals.Evaluate(summary(A, { 5000 }), { vendor = 5250 }), "250 is 5%")
end)

test("when both a flip and a vendor sale pay, the one that pays more is told", function()
  local A = load()
  local both = A.Deals.Evaluate(steady(A, 8000), { vendor = 9000 })
  H.eq(both.kind, "flip", "1,500 beats 1,000")
  H.eq(both.profit, 1500)
  local vendor = A.Deals.Evaluate(steady(A, 8000), { vendor = 9800 })
  H.eq(vendor.kind, "vendor", "1,800 beats 1,500")
  H.eq(vendor.profit, 1800)
  H.eq(A.Deals.Evaluate(steady(A, 8000), { vendor = 9500 }).kind, "vendor", "a tie goes to the sale that cannot fall through")
end)

-- ---------------------------------------------------------------------------
-- A rare
-- ---------------------------------------------------------------------------
-- A rare item's summary: five days at its usual price (60 gold unless opts.usual), a few listed each day (opts.qty, 2 unless
-- given), and the price now
local function rare(A, now, opts)
  opts = opts or {}
  local usual = opts.usual or copper(60)
  return summary(A, { usual, usual, usual, usual, usual }, { qty = opts.qty or 2, last = now })
end

local function kindOf(A, s, extra)
  local d = A.Deals.Evaluate(s, extra)
  return d and d.kind
end

test("a rare is an item seldom listed, worth 50 gold or more, found at its cheapest and 20% or more under the usual", function()
  local A = load()
  local s = summary(A, { copper(60), copper(60), copper(62), copper(58), copper(60) }, { qty = 2, last = copper(45) })
  local d = A.Deals.Evaluate(s)
  H.truthy(d)
  H.eq(d.kind, "rare")
  H.eq(d.worth, copper(60), "the median of 58, 60, 60, 60 and 62 gold")
  H.eq(d.profit, copper(57) - copper(45), "after the cut, like a flip")
  H.near(d.margin, d.profit / copper(45))
end)

test("a rare is not told when any of what makes it one is missing", function()
  local A = load()
  H.eq(kindOf(A, rare(A, copper(48))), "rare", "exactly 20% under: 48 of 60")
  H.eq(kindOf(A, rare(A, copper(49))), "flip", "19% under is a flip like any other")
  H.eq(kindOf(A, rare(A, copper(40), { qty = 3 })), "rare", "listed 3 at a time still is rare")
  H.eq(kindOf(A, rare(A, copper(40), { qty = 4 })), "flip", "4 is a market")
  H.eq(kindOf(A, rare(A, copper(30), { usual = copper(49) })), "flip", "worth under 50 gold")
  H.eq(kindOf(A, rare(A, copper(40), { usual = copper(50) })), "rare", "50 gold exactly")
  local noQty = summary(A, { copper(60), copper(60), copper(60), copper(60), copper(60) }, { last = copper(40) })
  H.eq(kindOf(A, noQty), "flip", "with no quantities it cannot be told rare")
  local cheaperBefore = summary(A, { copper(60), copper(40), copper(60), copper(60), copper(60) }, { qty = 2, last = copper(45) })
  H.eq(kindOf(A, cheaperBefore), "flip", "it was cheaper than this on another day, so this is not its cheapest")
  local atLow = summary(A, { copper(60), copper(45), copper(60), copper(60), copper(60) }, { qty = 2, last = copper(45) })
  H.eq(kindOf(A, atLow), "rare", "as cheap as it has been is cheapest enough")
end)

test("a rare needs three days of prices, not five, since a rare item is hardly ever listed", function()
  local A = load()
  local function kind(days) return kindOf(A, summary(A, days, { qty = 1, last = copper(40) })) end
  H.eq(kind({ copper(60), copper(60), copper(60) }), "rare", "three days")
  H.eq(kind({ copper(60), copper(60) }), nil, "two days")
  H.eq(kind({ copper(60), copper(60), copper(60), copper(60) }), "rare", "four")
  local stale = summary(A, { copper(60), copper(60), copper(60) }, { qty = 1, last = copper(40), age = 2 })
  H.eq(kindOf(A, stale), nil, "a rare's price must be from today or yesterday as well")
end)

-- ---------------------------------------------------------------------------
-- What each deal says
-- ---------------------------------------------------------------------------
test("a price of one copper is a price, and a vendor deal needs no median: an item with no usual price is still a vendor deal", function()
  local A = load()
  local d = A.Deals.Evaluate({ last = 1, ageDays = 0, nDays = 3 }, { vendor = 500 })
  H.truthy(d, "one copper for what a vendor pays 500")
  H.eq({ d.kind, d.price, d.worth, d.profit }, { "vendor", 1, 500, 499 })
  H.eq(A.Deals.Evaluate({ last = 3000, ageDays = 0, nDays = 3 }, { vendor = 4000 }).kind, "vendor", "with no median to resell at")
  H.eq(A.Deals.Evaluate({ last = 3000, ageDays = 0, nDays = 9 }), nil, "and nothing at all with neither")
end)

test("the usual price is whole copper, though the median of an even number of days can be half a copper", function()
  local A = load()
  local s = summary(A, { 10000, 10001, 10000, 10001, 10000, 10001 }, { last = 8000 })
  H.eq(s.med, 10000.5, "the middle two days are 10,000 and 10,001")
  local d = A.Deals.Evaluate(s)
  H.eq(d.worth, 10000)
  H.eq(d.worth % 1, 0)
  H.eq(d.profit, 9500 - 8000)
end)

test("no sales a day is a figure, and not the same as not knowing", function()
  local A = load()
  H.eq(A.Deals.Evaluate(steady(A, 8000), { rate = 0 }).rate, 0)
  H.eq(A.Deals.Evaluate(steady(A, 8000), { rate = 2.5 }).rate, 2.5)
  H.eq(A.Deals.Evaluate(steady(A, 8000), { rate = -1 }).rate, nil)
  H.eq(A.Deals.Evaluate(steady(A, 8000), { rate = 0 / 0 }).rate, nil)
  H.eq(A.Deals.Evaluate(steady(A, 8000), { rate = math.huge }).rate, nil)
  H.eq(A.Deals.Evaluate(steady(A, 8000), {}).rate, nil)
end)

test("units are those at the lowest price, and the total is the profit on all of them", function()
  local A = load()
  local d = A.Deals.Evaluate(steady(A, 8000), { units = 5 })
  H.eq(d.units, 5)
  H.eq(d.profit, 1500)
  H.eq(d.total, 7500)
  H.eq(A.Deals.Evaluate(steady(A, 8000), { units = 0 }).total, 1500, "none is not a reason to say there is no profit")
  H.eq(A.Deals.Evaluate(steady(A, 8000), { units = -3 }).units, nil, "nor is a count that cannot be")
  H.eq(A.Deals.Evaluate(steady(A, 8000), { units = 2.5 }).units, nil, "or one that is not whole")
  H.eq(A.Deals.Evaluate(steady(A, 8000), { units = "5" }).units, nil, "or text")
  H.eq(A.Deals.Evaluate(steady(A, 8000), { rate = 3.5 }).rate, 3.5, "how many sell a day is carried along")
  H.eq(A.Deals.Evaluate(steady(A, 8000)).rate, nil)
  H.eq(A.Deals.Evaluate(steady(A, 8000), { rate = -1 }).rate, nil, "a rate that cannot be is dropped")
end)

test("nothing that is not a price makes a deal or an error", function()
  local A = load()
  H.eq(A.Deals.Evaluate(nil), nil)
  H.eq(A.Deals.Evaluate("deal"), nil)
  H.eq(A.Deals.Evaluate({}), nil)
  for _, bad in ipairs({ 0, -5, 0 / 0, math.huge, "8000" }) do
    local s = steady(A, 8000)
    s.last = bad
    H.nothrows(function() H.eq(A.Deals.Evaluate(s), nil, "a price of " .. tostring(bad)) end)
  end
  local s = steady(A, 8000)
  s.med = 0 / 0
  H.eq(A.Deals.Evaluate(s), nil, "a usual price that is not a number")
  s.med = math.huge
  H.eq(A.Deals.Evaluate(s), nil, "or is no price")
  for _, bad in ipairs({ 0 / 0, math.huge, -1, "400" }) do
    H.nothrows(function() H.eq(A.Deals.Evaluate(summary(A, { 300 }), { vendor = bad }), nil, "a vendor price of " .. tostring(bad)) end)
  end
end)

test("the thresholds are the ones the Overview and the message say", function()
  local A = load()
  local D = A.Deals
  H.eq(D.MIN_DAYS, 5)
  H.eq(D.RARE_MIN_DAYS, 3)
  H.eq(D.MAX_AGE, 1)
  H.eq(D.MIN_PROFIT, 100)
  H.eq(D.MIN_MARGIN, 0.05)
  H.eq(D.RARE_QTY, 3)
  H.eq(D.RARE_WORTH, 500000)
  H.eq(D.RARE_RATIO, 0.8)
  H.eq(D.ALERT_TOTAL, 50000)
  H.eq(D.ALERT_MARGIN, 0.10)
  H.eq(D.KINDS, { "flip", "vendor", "rare" })
end)

-- ---------------------------------------------------------------------------
-- Every item
-- ---------------------------------------------------------------------------
-- A market for Rows: items 1 to 4, where `units` and `rate` are what the Controller and Data/Sold.lua would say.
local function market(A)
  local s = {
    [1] = steady(A, 8000),                                       -- a flip
    [2] = summary(A, { 300 }),                                   -- a vendor deal
    [3] = steady(A, 10000),                                      -- at its usual price
    [4] = steady(A, 6000, { age = 3 }),                          -- a deal, but from days ago
  }
  return {
    ids = { 1, 2, 3, 4, 5 },
    summary = function(id) return s[id] end,
    depth = function(id) if id == 1 then return 30, 4, true end return nil, nil, false end,
    vendor = function(id) return id == 2 and 400 or nil end,
    rate = function(id) return id == 1 and 2.5 or nil end,
  }
end

test("Rows go through every item and keep the deals, with what is known of each", function()
  local A = load()
  local rows = A.Deals.Rows(market(A))
  H.eq(#rows, 2)
  local byID = {}
  for _, r in ipairs(rows) do byID[r.id] = r end
  H.eq(byID[1].kind, "flip")
  H.eq(byID[1].units, 4, "units at the lowest price, from the latest scan")
  H.eq(byID[1].total, 6000)
  H.eq(byID[1].rate, 2.5)
  H.eq(byID[1].s.last, 8000, "the summary is kept for the Overview's own columns")
  H.eq(byID[2].kind, "vendor")
  H.eq(byID[2].units, nil)
  H.eq(byID[2].rate, nil)
  H.eq(byID[3], nil)
  H.eq(byID[4], nil, "a price three days old")
end)

test("units from a count that is only Auctionator's guess of what was listed are not used", function()
  local A = load()
  local m = market(A)
  m.depth = function() return 30, 4, false end
  H.eq(A.Deals.Rows(m)[1].units, nil, "the count at the lowest price is known only when it comes from the scan that set the price")
end)

test("Rows survive an item whose lookups fail: it is left out and the rest are kept", function()
  local A = load()
  local m = market(A)
  local good = m.summary
  m.summary = function(id) if id == 2 then error("no such item") end return good(id) end
  local rows
  H.nothrows(function() rows = A.Deals.Rows(m) end)
  H.eq(#rows, 1)
  H.eq(rows[1].id, 1)
end)

test("a search of the same market done in slices of the frame gives the same deals", function()
  local A = load()
  local m = market(A)
  local ids = {}
  for i = 1, 3000 do ids[i] = i + 10 end
  for _, id in ipairs({ 1, 2, 3, 4, 5 }) do ids[#ids + 1] = id end
  m.ids = ids
  local viaRows = A.Deals.Rows(m)
  local found, calls = nil, 0
  A.env.C_Timer = { After = function(_, fn) calls = calls + 1; fn() end }
  A.Deals.Find(m, function(rows) found = rows end)
  H.truthy(found, "it finished")
  H.truthy(calls >= 1, "and went over more than one frame")
  H.eq(#found, #viaRows)
  H.eq(found[1].id, viaRows[1].id)
end)

test("a search that a newer one has replaced says nothing", function()
  local A = load()
  local m = market(A)
  local ids = {}
  for i = 1, 3000 do ids[i] = i + 10 end
  for _, id in ipairs({ 1, 2 }) do ids[#ids + 1] = id end
  m.ids = ids
  local held, told = {}, {}
  A.env.C_Timer = { After = function(_, fn) held[#held + 1] = fn end }
  A.Deals.Find(m, function() told[#told + 1] = "first" end)
  A.Deals.Find(m, function() told[#told + 1] = "second" end)
  while #held > 0 do
    local fn = table.remove(held, 1)
    fn()
  end
  H.eq(told, { "second" }, "the older one gave way")
end)
