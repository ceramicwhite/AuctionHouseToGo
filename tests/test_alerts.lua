local H = require("harness")
local Fx = require("fixtures")
local test = H.test

-- Price alerts (Data/Alerts.lua): the player picks a price an item should be at or below, or at or above, and is told when a scan
-- sees it there. An alert tells once and tells again only after the price has gone back across the line, so a scan every few
-- minutes does not repeat itself. The store is per faction and realm, like the prices.

local FILES = { "Core/Init.lua", "Core/Format.lua", "Data/Adapter.lua", "Data/Zygor.lua", "Data/ScanStore.lua", "Data/Depth.lua",
  "Data/Sold.lua", "Data/Alerts.lua", "Core/Export.lua" }
local T0 = Fx.NOW

local faction

-- The game with Auctionator in it; the faction can change between calls (an alt on the other side).
local function load(o)
  o = o or {}
  faction = o.faction or "Horde"
  local env = Fx.env({
    time = function(t) if t then return Fx.DAY0 end return T0 end,
    UnitFactionGroup = function() return faction end,
    GetRealmName = function() return "TestRealm" end,
    C_Timer = o.timer,
  })
  -- o.class[id] is the item class the game gives an item (2 weapon, 4 armor); every other item is a trade good
  local class = o.class or {}
  env.C_Item = { GetItemInfoInstant = function(id) return id, "t", "s", "", 100000 + id, class[id] or 7, 1 end }
  local A = H.newA(FILES, env)
  A.db = A.InitDB(o.saved or {})
  A.Depth.Init(A.db)
  A.Sold.Init(A.db)
  A.Alerts.Init(A.db)
  A.fired, A.changed = {}, 0
  A.Bus.On("ALERT_FIRED", function(list) A.fired[#A.fired + 1] = list end)
  A.Bus.On("ALERTS_CHANGED", function() A.changed = A.changed + 1 end)
  return A, env
end

-- One item's auctions as Auctionator hands them over: { {price = unit price, available = count}, ... }.
local function listing(...)
  local entries = {}
  for _, e in ipairs({ ... }) do entries[#entries + 1] = { price = e[1], available = e[2] or 1 } end
  return entries
end

-- ---------------------------------------------------------------------------
-- The store
-- ---------------------------------------------------------------------------
test("an alert is kept for the faction and realm it was set on", function()
  local A = load()
  H.eq(A.Alerts.Count(), 0)
  H.truthy(A.Alerts.Set(12359, 10000, 20000))
  local below, above, hit = A.Alerts.Get(12359)
  H.eq(below, 10000)
  H.eq(above, 20000)
  H.eq(hit, nil, "nothing has been told yet")
  H.truthy(A.Alerts.Has(12359))
  H.eq(A.Alerts.Has(10620), false)
  local saved = A.db.alerts.realms["Horde - TestRealm"][12359]
  H.eq(saved.below, 10000, "kept in the saved file as plain numbers")
  H.eq(saved.above, 20000)
  faction = "Alliance"
  H.eq(A.Alerts.Has(12359), false, "the other faction's market has none of it")
  H.eq(A.Alerts.Count(), 0)
  H.truthy(A.Alerts.Set(12359, 1))
  faction = "Horde"
  H.eq((A.Alerts.Get(12359)), 10000, "and setting one there leaves this one alone")
end)

test("an alert can be a price to be at or below, at or above, or both", function()
  local A = load()
  H.truthy(A.Alerts.Set(1, 500, nil))
  local below, above = A.Alerts.Get(1)
  H.eq(below, 500); H.eq(above, nil)
  H.truthy(A.Alerts.Set(2, nil, 900))
  below, above = A.Alerts.Get(2)
  H.eq(below, nil); H.eq(above, 900)
  H.eq(A.Alerts.Get(3), nil, "no alert: nothing")
  H.eq(select("#", A.Alerts.Get(3)), 0)
end)

test("setting an alert changes an earlier one for the item rather than adding to it", function()
  local A = load()
  A.Alerts.Set(5, 100, 900)
  A.Alerts.Set(5, nil, 800)
  local below, above = A.Alerts.Get(5)
  H.eq(below, nil, "the old low price is gone with the new alert")
  H.eq(above, 800)
  H.eq(A.Alerts.Count(), 1)
end)

test("a price that cannot be one is refused and leaves the alert as it was", function()
  local A = load()
  A.Alerts.Set(7, 100, 900)
  local function refused(item, below, above, why)
    local ok, reason = A.Alerts.Set(item, below, above)
    H.eq(ok, false, "refused")
    H.eq(reason, why, tostring(item) .. "/" .. tostring(below) .. "/" .. tostring(above))
  end
  refused(7, nil, nil, "none")
  refused(7, 900, 100, "order")
  refused(7, 500, 500, "order")
  refused(7, 0, nil, "price")
  refused(7, -5, nil, "price")
  refused(7, 12.5, nil, "price")
  refused(7, nil, 0 / 0, "price")
  refused(7, math.huge, nil, "price")
  refused(7, "100", nil, "price")
  refused(7, nil, A.Alerts.MAX_PRICE + 1, "price")
  refused(0, 100, nil, "item")
  refused(-3, 100, nil, "item")
  refused(1.5, 100, nil, "item")
  refused("7", 100, nil, "item")
  refused(nil, 100, nil, "item")
  refused(100000000, 100, nil, "item")
  local below, above = A.Alerts.Get(7)
  H.eq(below, 100, "the alert that was there is untouched")
  H.eq(above, 900)
  H.eq(A.Alerts.Count(), 1)
  H.truthy(A.Alerts.Set(7, 1, A.Alerts.MAX_PRICE), "the ends of the range are fine")
end)

test("an alert can be taken away", function()
  local A = load()
  A.Alerts.Set(5, 100)
  A.Alerts.Set(3, nil, 900)
  H.eq(A.Alerts.Clear(5), true)
  H.eq(A.Alerts.Has(5), false)
  H.eq(A.Alerts.Clear(5), false, "nothing left to take away")
  H.eq(A.Alerts.Clear("x"), false)
  H.eq(A.Alerts.Count(), 1)
  H.eq(A.Alerts.List()[1], 3)
end)

test("the alerts are listed by item id", function()
  local A = load()
  for _, id in ipairs({ 30, 4, 12359, 7 }) do A.Alerts.Set(id, 100) end
  local list = A.Alerts.List()
  H.eq(table.concat(list, ","), "4,7,30,12359")
  list[1] = 999
  H.eq(A.Alerts.List()[1], 4, "the list is a copy")
end)

test("changes are announced, and nothing is announced when nothing changed", function()
  local A = load()
  A.Alerts.Set(5, 100)
  H.eq(A.changed, 1)
  A.Alerts.Set(5, 0)
  H.eq(A.changed, 1, "a refused alert changes nothing")
  A.Alerts.Clear(6)
  H.eq(A.changed, 1, "nor does clearing one that was never there")
  A.Alerts.Clear(5)
  H.eq(A.changed, 2)
  A.Alerts.Set(5, 100)
  A.Alerts.Reset()
  H.eq(A.changed, 4)
  H.eq(A.Alerts.Count(), 0)
end)

test("reset erases the alerts on every faction and realm", function()
  local A = load()
  A.Alerts.Set(5, 100)
  faction = "Alliance"
  A.Alerts.Set(6, 100)
  A.Alerts.Reset()
  H.eq(next(A.db.alerts.realms), nil)
  faction = "Horde"
  H.eq(A.Alerts.Count(), 0)
end)

test("a saved file with something wrong in the alerts is tidied when it loads", function()
  local A = load({ saved = { alerts = { realms = {
    ["Horde - TestRealm"] = {
      [12359] = { below = 5000, hit = "above" },     -- no high price: "above" cannot have been told
      [10620] = { below = 5000, above = 9000, hit = "below" },
      [0] = { below = 1 },                           -- not an item
      [5] = "text",
      [6] = { below = -5 },
      [7] = { below = 9, above = 3 },                -- low above high
      [8] = {},
      [9] = { below = 0 / 0 },
      [11] = { below = 1.5 },
      [12] = { above = 700, hit = "sideways" },
      ["13"] = { below = 100 },                      -- a text key is not an item id
    },
    ["Alliance - TestRealm"] = "broken",
    ["Horde - Other"] = { [3] = { above = 100 } },
  } } } })
  local ids = A.Alerts.List()
  H.eq(table.concat(ids, ","), "12,10620,12359")
  local _, _, hit = A.Alerts.Get(12359)
  H.eq(hit, nil, "a state the alert's own prices cannot account for is dropped")
  _, _, hit = A.Alerts.Get(10620)
  H.eq(hit, "below", "and one they can is kept")
  _, _, hit = A.Alerts.Get(12)
  H.eq(hit, nil)
  H.eq(A.db.alerts.realms["Alliance - TestRealm"], nil, "a market that is not a table is dropped")
  H.truthy(A.db.alerts.realms["Horde - Other"][3], "other markets' alerts are kept")
end)

test("a saved file from before alerts, or with the alerts the wrong type, still loads", function()
  local A = load({ saved = { alerts = "oops" } })
  H.eq(A.Alerts.Count(), 0)
  H.truthy(A.Alerts.Set(1, 5))
  A = load({ saved = { alerts = { realms = 5 } } })
  H.eq(A.Alerts.Count(), 0)
  H.truthy(A.Alerts.Set(1, 5))
  H.eq(A.Alerts.List()[1], 1)
end)

-- ---------------------------------------------------------------------------
-- When an alert goes off
-- ---------------------------------------------------------------------------
test("a price at or below the low price tells once, and again only after it has gone back above", function()
  local A = load()
  A.Alerts.Set(12359, 10000)
  H.eq(A.Alerts.Seen(12359, 10001), nil, "just above is not there")
  H.eq(A.Alerts.Seen(12359, 10000), "below", "the line itself is")
  H.eq(A.Alerts.Seen(12359, 9000), nil, "already told: lower still is no news")
  H.eq(A.Alerts.Seen(12359, 10000), nil)
  H.eq(A.Alerts.Seen(12359, 10001), nil, "back above: ready again")
  H.eq(A.Alerts.Seen(12359, 9999), "below", "and it tells again")
end)

test("a price at or above the high price tells once, and again only after it has come back down", function()
  local A = load()
  A.Alerts.Set(12359, nil, 20000)
  H.eq(A.Alerts.Seen(12359, 19999), nil)
  H.eq(A.Alerts.Seen(12359, 20000), "above")
  H.eq(A.Alerts.Seen(12359, 30000), nil)
  H.eq(A.Alerts.Seen(12359, 19999), nil, "back below: ready again")
  H.eq(A.Alerts.Seen(12359, 25000), "above")
end)

test("a price that jumps from one side of the band to the other tells the new side", function()
  local A = load()
  A.Alerts.Set(1, 5000, 20000)
  H.eq(A.Alerts.Seen(1, 4000), "below")
  H.eq(A.Alerts.Seen(1, 25000), "above", "straight across, with no look in between")
  H.eq(A.Alerts.Seen(1, 4500), "below")
  H.eq(A.Alerts.Seen(1, 10000), nil, "inside the band: nothing, and ready for either")
  H.eq(A.Alerts.Seen(1, 20000), "above")
end)

test("the state is saved, so a new session does not tell what it already told", function()
  local A = load()
  A.Alerts.Set(1, 5000)
  A.Alerts.Seen(1, 4000)
  local saved = A.db
  local B = load({ saved = saved })
  H.eq(B.Alerts.Seen(1, 4000), nil, "still below, and told before")
  H.eq(B.Alerts.Seen(1, 6000), nil)
  H.eq(B.Alerts.Seen(1, 4000), "below")
end)

test("setting the alert again makes it ready again", function()
  local A = load()
  A.Alerts.Set(1, 5000)
  A.Alerts.Seen(1, 4000)
  A.Alerts.Set(1, 5000)
  H.eq(select(3, A.Alerts.Get(1)), nil)
  H.eq(A.Alerts.Seen(1, 4000), "below", "an alert set while the price is already there tells when a scan sees it there")
end)

test("a price that is not a price, and an item with no alert, are ignored", function()
  local A = load()
  A.Alerts.Set(1, 5000)
  for _, price in ipairs({ 0, -4, 0 / 0, math.huge }) do
    H.eq(A.Alerts.Seen(1, price), nil)
  end
  H.eq(A.Alerts.Seen(1, nil), nil)
  H.eq(A.Alerts.Seen(1, "4000"), nil)
  H.eq(select(3, A.Alerts.Get(1)), nil, "and none of it counted as a look")
  H.eq(A.Alerts.Seen(2, 4000), nil)
  H.eq(A.Alerts.Seen(nil, 4000), nil)
  H.eq(A.Alerts.Seen("1", 4000), nil, "an item id is a number")
  H.eq(A.Alerts.Count(), 1)
end)

test("a look that may have missed some listings can tell of a low price but never calls a high one or sends it back", function()
  local A = load()
  A.Alerts.Set(1, 5000, 20000)
  H.eq(A.Alerts.Seen(1, 25000, false), nil, "the lowest of some of the listings says nothing of a high price")
  H.eq(select(3, A.Alerts.Get(1)), nil)
  H.eq(A.Alerts.Seen(1, 4000, false), "below", "but a listing that cheap is there whoever else is")
  H.eq(A.Alerts.Seen(1, 9000, false), nil, "it cannot say the price has gone back up")
  H.eq(select(3, A.Alerts.Get(1)), "below")
  H.eq(A.Alerts.Seen(1, 4000, true), nil, "so the alert has not been made ready again")
  H.eq(A.Alerts.Seen(1, 9000, true), nil)
  H.eq(A.Alerts.Seen(1, 4000, true), "below", "a whole look can")
end)

-- ---------------------------------------------------------------------------
-- Telling the player
-- ---------------------------------------------------------------------------
test("what went off is announced together, by item id", function()
  local A = load()
  A.Alerts.Set(30, 500)
  A.Alerts.Set(4, nil, 900)
  A.Alerts.Set(7, 100)
  A.Alerts.Seen(30, 400)
  A.Alerts.Seen(7, 100)
  A.Alerts.Seen(4, 1000)
  H.eq(#A.fired, 0, "not until the scan is done")
  A.Alerts.Announce()
  H.eq(#A.fired, 1, "one announcement for all of them")
  local list = A.fired[1]
  H.eq(#list, 3)
  H.eq(list[1].id, 4); H.eq(list[1].side, "above"); H.eq(list[1].price, 1000); H.eq(list[1].limit, 900)
  H.eq(list[2].id, 7); H.eq(list[2].side, "below"); H.eq(list[2].price, 100); H.eq(list[2].limit, 100)
  H.eq(list[3].id, 30); H.eq(list[3].limit, 500)
  A.Alerts.Announce()
  H.eq(#A.fired, 1, "and only once")
end)

test("a change of state is announced even when there is nothing to tell", function()
  local A = load()
  A.Alerts.Set(1, 5000)
  local before = A.changed
  A.Alerts.Seen(1, 6000)
  A.Alerts.Announce()
  H.eq(A.changed, before, "a look that changes nothing announces nothing")
  A.Alerts.Seen(1, 4000)
  A.Alerts.Announce()
  H.eq(A.changed, before + 1, "told: the list's status changes")
  A.Alerts.Seen(1, 6000)
  A.Alerts.Announce()
  H.eq(A.changed, before + 2, "ready again: it changes back, with nothing to tell")
  H.eq(#A.fired, 1)
end)

test("a listener that fails does not stop the others or the scan", function()
  local A = load()
  A.Bus.On("ALERT_FIRED", function() error("listener broke") end)
  local reached
  A.Bus.On("ALERT_FIRED", function() reached = true end)
  A.Alerts.Set(1, 5000)
  A.Alerts.Seen(1, 4000)
  H.nothrows(function() A.Alerts.Announce() end)
  H.truthy(reached)
end)

-- ---------------------------------------------------------------------------
-- Scans
-- ---------------------------------------------------------------------------
test("a scan's lowest price for an item is the price an alert looks at", function()
  local A = load()
  A.Alerts.Set(12359, 9500)
  A.Alerts.OnScan({
    ["12359"] = listing({ 9800, 4 }, { 9000, 2 }, { 12000, 9 }),
    ["10620"] = listing({ 1, 1 }),
  }, true)
  H.eq(#A.fired, 1)
  H.eq(A.fired[1][1].price, 9000, "the lowest of its auctions")
  H.eq(A.fired[1][1].limit, 9500)
end)

test("an item the scan did not list is left as it was", function()
  local A = load()
  A.Alerts.Set(12359, 9500)
  A.Alerts.OnScan({ ["12359"] = listing({ 9000 }) }, true)
  A.Alerts.OnScan({ ["10620"] = listing({ 50 }) }, true)
  H.eq(select(3, A.Alerts.Get(12359)), "below", "no news is not the price going back up")
  A.Alerts.OnScan({ ["12359"] = {} }, true)
  A.Alerts.OnScan({ ["12359"] = "oops" }, true)
  H.eq(select(3, A.Alerts.Get(12359)), "below", "nor are listings with no price")
  H.eq(#A.fired, 1)
end)

test("a scan that is not a table, or an alert for another faction, does nothing", function()
  local A = load()
  A.Alerts.Set(12359, 9500)
  H.nothrows(function() A.Alerts.OnScan(nil, true) end)
  H.nothrows(function() A.Alerts.OnScan("scan", true) end)
  faction = "Alliance"
  A.Alerts.OnScan({ ["12359"] = listing({ 100 }) }, true)
  faction = "Horde"
  H.eq(#A.fired, 0)
  H.eq(select(3, A.Alerts.Get(12359)), nil)
end)

test("a search that shows only some versions of a piece of gear cannot call a high price or end a low one", function()
  local A = load()
  A.Alerts.Set(19019, 4000000, 6000000)
  local partial = {
    ["19019"] = listing({ 7000000 }),                 -- the plain id holds the versions this search showed
    ["g:19019:60"] = listing({ 7000000 }),
  }
  A.Alerts.OnScan(partial, false)
  H.eq(#A.fired, 0, "the cheaper versions may simply not have been in the search")
  local whole = { ["19019"] = listing({ 7000000 }), ["g:19019:60"] = listing({ 7000000 }) }
  A.Alerts.OnScan(whole, true)
  H.eq(#A.fired, 1, "a whole scan has seen every version")
  H.eq(A.fired[1][1].side, "above")
  A.Alerts.Set(19019, 4000000, 6000000)
  A.Alerts.OnScan({ ["19019"] = listing({ 3500000 }), ["g:19019:60"] = listing({ 3500000 }) }, false)
  H.eq(#A.fired, 2, "a version that cheap is listed, however much of the rest was seen")
  H.eq(A.fired[2][1].side, "below")
end)

test("a search for an item with no versions to miss is as good as a whole scan", function()
  local A = load()
  A.Alerts.Set(12359, 5000, 20000)
  A.Alerts.OnScan({ ["12359"] = listing({ 25000 }) }, false)
  H.eq(#A.fired, 1)
  H.eq(A.fired[1][1].side, "above")
end)

-- Auctionator keeps a version of a piece of gear under "g:id:itemlevel" only from item level 168, and a search shows one page of what
-- is listed: below that, the plain id's entry is the versions that page had, and nothing in the scan says so.
test("a search for gear whose versions the scan does not name is not trusted to call a high price either", function()
  local A = load({ class = { [15001] = 4, [16001] = 2, [17001] = 19 } })
  for _, id in ipairs({ 15001, 16001, 17001 }) do A.Alerts.Set(id, 4000, 6000) end
  local search = {}
  for _, id in ipairs({ 15001, 16001, 17001 }) do search[string.format("%d", id)] = listing({ 7000 }) end
  A.Alerts.OnScan(search, false)
  H.eq(#A.fired, 0, "armor, a weapon and profession gear: the cheaper ones may not have been on the page")
  A.Alerts.OnScan(search, true)
  H.eq(#A.fired, 1, "a whole scan has seen them all")
  H.eq(#A.fired[1], 3)
end)

test("a search for gear can still tell of a low price, and cannot send a told alert back to ready", function()
  local A = load({ class = { [15001] = 4 } })
  A.Alerts.Set(15001, 4000, 6000)
  A.Alerts.OnScan({ ["15001"] = listing({ 3500 }) }, false)
  H.eq(#A.fired, 1, "a listing that cheap is a listing")
  H.eq(A.fired[1][1].side, "below")
  A.Alerts.OnScan({ ["15001"] = listing({ 5000 }) }, false)
  H.eq(select(3, A.Alerts.Get(15001)), "below", "the cheap one may just not be on this page")
  A.Alerts.OnScan({ ["15001"] = listing({ 3500 }) }, false)
  H.eq(#A.fired, 1, "so it is not told again")
  A.Alerts.OnScan({ ["15001"] = listing({ 5000 }) }, true)
  H.eq(select(3, A.Alerts.Get(15001)), nil, "a whole scan sees the price has gone back up")
end)

test("an item whose class is not known is looked at as a trade good", function()
  local A, env = load()
  env.C_Item = nil
  A.Alerts.Set(15001, 4000, 6000)
  A.Alerts.OnScan({ ["15001"] = listing({ 7000 }) }, false)
  H.eq(#A.fired, 1)
  env.C_Item = { GetItemInfoInstant = function() error("the game refused") end }
  A.Alerts.Set(15001, 4000, 6000)
  H.nothrows(function() A.Alerts.OnScan({ ["15001"] = listing({ 7000 }) }, false) end)
  H.eq(#A.fired, 2)
end)

test("Depth hands every scan to the alerts, and a whole Auctionator scan counts as whole", function()
  local A = load()
  A.Alerts.Set(19019, nil, 6000000)
  local scan = { ["19019"] = listing({ 7000000 }), ["g:19019:60"] = listing({ 7000000 }) }
  A.Depth.OnScan(scan)
  H.eq(#A.fired, 0, "a search")
  A.Sold.FullScanStarted(T0)
  A.Depth.OnScan(scan)
  H.eq(#A.fired, 1, "a whole scan")
  A.Sold.FullScanFailed()
end)

-- Auctionator's whole scan takes minutes, and a search made at the Auction House in the meantime comes through ProcessScan too.
local function market(A, n)
  for i = 1, n do A.Depth.Record(string.format("%d", 500000 + i), 100, 1, 1, Fx.TODAY, true) end
end

local function bigScan(extra)
  local scan = {}
  for i = 1, 30 do scan[string.format("%d", 500000 + i)] = listing({ 100 }) end
  for key, entries in pairs(extra) do scan[key] = entries end
  return scan
end

test("a search made while a whole scan is under way is not taken for the whole scan", function()
  local A = load({ class = { [100] = 4 } })
  market(A, 40)
  A.Alerts.Set(100, 60, 500)
  A.Sold.FullScanStarted(T0)
  A.Depth.OnScan({ ["100"] = listing({ 40 }) })
  H.eq(#A.fired, 1, "a low price is a low price")
  A.Depth.OnScan({ ["g:100:200"] = listing({ 600 }), ["100"] = listing({ 600 }) })
  H.eq(#A.fired, 1, "a search shows only some versions: it cannot call a high price")
  A.Depth.OnScan({ ["100"] = listing({ 300 }) })
  H.eq(select(3, A.Alerts.Get(100)), "below", "nor send the low one back to ready")
  A.Depth.OnScan({ ["100"] = listing({ 40 }) })
  H.eq(#A.fired, 1, "so a second look at the cheap listing is not news")
  A.Depth.OnScan(bigScan({ ["100"] = listing({ 600 }), ["g:100:200"] = listing({ 600 }) }))
  H.eq(#A.fired, 2, "the whole scan itself has seen every version")
  H.eq(A.fired[2][1].side, "above")
  A.Sold.FullScanFailed()
end)

test("what is a whole scan is judged by how much of the market it covers", function()
  local A = load()
  H.eq(A.Sold.IsWhole({ ["1"] = listing({ 5 }) }), false, "no whole scan is under way")
  A.Sold.FullScanStarted(T0)
  H.eq(A.Sold.IsWhole({ ["1"] = listing({ 5 }) }), true, "with nothing known of the market, whatever comes in the scan's time is it")
  market(A, 40)
  H.eq(A.Sold.IsWhole({ ["1"] = listing({ 5 }), ["2"] = listing({ 5 }) }), false, "two of forty items")
  local scan = {}
  for i = 1, 10 do scan[string.format("%d", i)] = listing({ 5 }) end
  H.eq(A.Sold.IsWhole(scan), true, "a quarter of them is a scan, not a search")
  H.eq(A.Sold.IsWhole("scan"), false)
  A.Sold.FullScanFailed()
  H.eq(A.Sold.IsWhole(scan), false, "the whole scan failed")
end)

-- ---------------------------------------------------------------------------
-- Prices in a scan that are not prices
-- ---------------------------------------------------------------------------
test("a listing with no price in it does not hide the lowest real one", function()
  local A = load()
  A.Alerts.Set(12359, nil, 7000)
  A.Alerts.OnScan({ ["12359"] = listing({ 0, 1 }, { 8000, 2 }, { 9000, 1 }) }, true)
  H.eq(#A.fired, 1, "8000 is the lowest price there is")
  H.eq(A.fired[1][1].price, 8000)
  A.Alerts.Set(10620, nil, 7000)
  A.Alerts.OnScan({ ["10620"] = listing({ 0 / 0, 1 }, { 7500, 1 }, { -5, 1 }) }, true)
  H.eq(#A.fired, 2)
  H.eq(A.fired[2][1].price, 7500)
  A.Alerts.OnScan({ ["10620"] = listing({ 0, 1 }, { 0 / 0, 1 }) }, true)
  H.eq(select(3, A.Alerts.Get(10620)), "above", "a listing with nothing real in it says nothing, like one with no listings")
end)

test("a fault in the alerts never reaches Auctionator's scan", function()
  local A = load()
  local original = A.Alerts.OnScan
  A.Alerts.OnScan = function() error("alerts broke") end
  H.nothrows(function() A.Depth.OnScan({ ["1"] = listing({ 5 }) }) end)
  H.truthy(tostring(A.Alerts.lastError):find("alerts broke", 1, true), "kept for /ahtg debug")
  A.Alerts.OnScan = original
  H.nothrows(function() A.Depth.OnScan({ ["1"] = listing({ 5 }) }) end)
end)

test("a scan this addon made itself is looked at as it is saved, and announced when it is done", function()
  local A = load()
  A.Alerts.Set(12359, 9500)
  A.Alerts.Set(10620, nil, 4000)
  local results = {
    ["12359"] = { 9000, 2, 15 },      -- { lowest, how many at it, how many listed }
    ["10620"] = { 3000, 1, 4 },
    ["12363"] = { 1500000, 1, 2 },
  }
  local stats
  A.ScanStore.Save(results, { time = T0, day = Fx.TODAY, auctions = 21, seconds = 1 }, { now = true, onDone = function(s) stats = s end })
  H.truthy(stats, "saved")
  H.eq(#A.fired, 1, "one announcement for the scan")
  H.eq(#A.fired[1], 1)
  H.eq(A.fired[1][1].id, 12359)
  H.eq(A.fired[1][1].price, 9000)
  H.eq(select(3, A.Alerts.Get(10620)), nil, "10620 is below its high price")
  A.ScanStore.Save({ ["10620"] = { 4500, 1, 4 } }, { time = T0 + 600, day = Fx.TODAY, auctions = 4, seconds = 1 }, { now = true })
  H.eq(#A.fired, 2)
  H.eq(A.fired[2][1].id, 10620)
  H.eq(A.fired[2][1].side, "above")
end)

test("a fault in the alerts never stops a scan being saved", function()
  local A = load()
  A.Alerts.Set(12359, 9500)
  A.Alerts.Observe = function() error("alerts broke") end
  local stats
  H.nothrows(function()
    A.ScanStore.Save({ ["12359"] = { 9000, 2, 15 } }, { time = T0, day = Fx.TODAY, auctions = 15, seconds = 1 }, { now = true, onDone = function(s) stats = s end })
  end)
  H.truthy(stats, "the scan was saved all the same")
  H.eq(stats.items, 1)
  H.truthy(tostring(A.Alerts.lastError):find("alerts broke", 1, true))
end)

test("Observe takes a key from a scan and looks only at a plain item id", function()
  local A = load()
  A.Alerts.Set(12359, 9500)
  H.eq(A.Alerts.Observe("g:12359:200", 100), nil, "one version of a piece of gear")
  H.eq(A.Alerts.Observe("gr:12359:of the Bear", 100), nil)
  H.eq(A.Alerts.Observe("p:12359", 100), nil, "a pet")
  H.eq(A.Alerts.Observe("abc", 100), nil)
  for _, odd in ipairs({ "0x3047", "1.2359e4", " 12359", "12359 ", "-12359", "12359.0" }) do
    H.eq(A.Alerts.Observe(odd, 100), nil, '"' .. odd .. '" is not an item id as a scan writes one')
  end
  H.eq(A.Alerts.Observe(12359, 100), nil, "a key is text")
  H.eq(A.Alerts.Observe("12359", 9000), "below")
end)

-- ---------------------------------------------------------------------------
-- Reporting
-- ---------------------------------------------------------------------------
test("the debug report says how many alerts there are and how many have gone off", function()
  local A = load()
  H.eq(#A.Alerts.DebugLines() > 0, true)
  A.Alerts.Set(1, 5000)
  A.Alerts.Set(2, 5000)
  A.Alerts.Seen(1, 100)
  local text = table.concat(A.Alerts.DebugLines(), "\n")
  H.truthy(text:find("2 ", 1, true), text)
  H.truthy(text:find("1 ", 1, true), text)
  A.Alerts.lastError = "boom"
  H.truthy(table.concat(A.Alerts.DebugLines(), "\n"):find("boom", 1, true), "a fault is reported")
end)
