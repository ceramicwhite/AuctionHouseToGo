local H = require("harness")
local Fx = require("fixtures")
local test = H.test

-- Auction House To Go's own browse scan (Core/Scanner.lua, method "browse"): the same scan Auctionator's default scan makes. It sends an
-- empty browse query, takes the first page of results when the game says so, asks for more until the game says it has them all, and
-- keeps each item's lowest price and how many are listed. It is the default method: on the Forever client the full-list scan (the
-- other method) was not answered, and the browse scan is what Auctionator's own scan uses there.

local FILES = { "Core/Init.lua", "Core/Format.lua", "Data/Adapter.lua", "Data/ScanStore.lua", "Data/Depth.lua", "Core/Export.lua",
  "Core/Scanner.lua" }

local GEAR = { [19019] = 2, [15001] = 4 }

local function item(id, price, qty, level, pet)
  return { itemKey = Fx.itemKey(id, level, pet), minPrice = price, totalQuantity = qty }
end

-- o.pages: what the Auction House will send, page by page. o.noAPI: a client without the browse functions.
local function boot(o)
  o = o or {}
  local clock = { now = Fx.NOW }
  local timer = H.fakeTimer()
  local env = Fx.env({
    time = function(t) if t then return Fx.DAY0 end return clock.now end,
    UnitFactionGroup = function() return "Horde" end,
    GetRealmName = function() return "TestRealm" end,
    C_Timer = timer,
  })
  for _, name in ipairs({ "Auctionator", "AUCTIONATOR_PRICE_DATABASE", "AUCTIONATOR_SAVEDVARS", "AUCTIONATOR_SHOPPING_LISTS",
    "AUCTIONATOR_POSTING_HISTORY" }) do
    env[name] = false
  end
  local api = Fx.browseAPI(o.pages or { { item(12359, 11000, 40) } })
  if not o.noAPI then env.C_AuctionHouse = api end
  env.C_Item = { GetItemInfoInstant = function(id) return id, "t", "s", "", 100000 + id, GEAR[id] or 7, 1 end }
  env.AuctionHouseFrame = { IsShown = function() return o.shown ~= false end }
  env.printed = {}
  env.print = function(msg) env.printed[#env.printed + 1] = msg end
  local A = H.newA(FILES, env)
  A.db = A.InitDB({})
  A.Depth.Init(A.db)
  A.Scanner.Install()
  return A, env, api, clock, timer
end

-- Runs the timers that are queued now and a short way off (the 0.2 s throttle polls, the 5 s watch), once: what they queue in turn waits
-- for the next call. (The fake timer ignores durations, so running until the queue is empty would never end: the watch keeps itself going.)
local function flush(timer, upTo)
  upTo = upTo or 10
  local batch = {}
  for _, item_ in ipairs(timer.queue) do
    if item_.sec <= upTo then batch[#batch + 1] = item_ end
  end
  for _, item_ in ipairs(batch) do
    for i, queued in ipairs(timer.queue) do
      if queued == item_ then table.remove(timer.queue, i) break end
    end
    item_.fn()
  end
end

local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

test("browse is the method unless the player chose the other", function()
  local A = boot()
  H.eq(A.Scanner.Method(), "browse")
  A.Set("scanMethod", "full")
  H.eq(A.Scanner.Method(), "full")
  A.Set("scanMethod", "junk")
  H.eq(A.Scanner.Method(), "browse")
end)

test("starting sends an empty browse query, with no cooldown of the game's to keep", function()
  local A, env, api = boot()
  H.eq(A.Scanner.Start(), "started")
  H.eq(api.queries, 1)
  H.eq(api.lastQuery, { searchString = "", sorts = {}, filters = {}, itemClassFilters = {} })
  H.eq(A.Scanner.State(), "waiting")
  H.eq(A.ScanStore.Requested(), nil, "no replicate request: nothing for the game's 15 minutes to count from")
  H.eq(A.Scanner.Remaining(), 0)
end)

test("a scan whose results all come at once keeps each item's lowest price and how many are listed", function()
  local pages = { {
    item(12359, 11000, 40), item(10620, 150, 300), item(12363, 1500000, 2),
  } }
  local A, env, api, clock, timer = boot({ pages = pages })
  A.Scanner.Start()
  api.deliver(A)
  H.eq(A.Scanner.State(), "done")
  local s = A.ScanStore.Series("12359")
  H.eq(s.days, { { day = 1005, low = 11000, high = 11000, qty = 40 } })
  H.eq(A.ScanStore.Series("10620").last, 150)
  H.eq(api.more, 0, "the game had it all: nothing more was asked for")
  local result = A.Scanner.Result()
  H.eq({ result.items, result.auctions }, { 3, 342 })
  H.eq(A.ScanStore.LastScan(), Fx.NOW)
  H.truthy(plain(env.printed[#env.printed]):find("3 items", 1, true), env.printed[#env.printed])
end)

test("when the game has more it is asked for, page after page, until it says it has sent all", function()
  local pages = {
    { item(12359, 11000, 40), item(10620, 150, 300) },
    { item(12363, 1500000, 2) },
    { item(19019, 5000000, 1) },
  }
  local A, env, api, _, timer = boot({ pages = pages })
  A.Scanner.Start()
  api.deliver(A)
  H.eq(A.Scanner.State(), "reading")
  H.eq(api.more, 1)
  api.deliver(A)
  H.eq(api.more, 2)
  H.eq(A.Scanner.State(), "reading")
  api.deliver(A)
  H.eq(api.more, 2, "nothing more once it has sent all")
  H.eq(A.Scanner.State(), "done")
  H.eq(A.ScanStore.Count(), 4)
end)

test("a variant keeps its own key, and the base key has the lowest of all of them", function()
  local pages = { {
    item(19019, 5000000, 1, 200), item(19019, 4000000, 2, 180), item(19019, 9000000, 1, 100),
    item(15001, 900, 3, 100),
  } }
  local A, env, api = boot({ pages = pages })
  A.Scanner.Start()
  api.deliver(A)
  local keys = A.ScanStore.Keys()
  table.sort(keys)
  H.eq(keys, { "15001", "19019", "g:19019:180", "g:19019:200" }, "item level 100 is below the level a gear key needs")
  H.eq(A.ScanStore.Series("19019").last, 4000000, "the cheapest variant")
  H.eq(A.ScanStore.Series("g:19019:200").last, 5000000)
end)

test("pets, empty stacks and rows with no price are left out", function()
  local pages = { {
    item(12359, 11000, 40),
    item(82800, 5000, 1, 0, 1234),            -- a battle pet
    item(10620, 150, 0),                      -- nothing listed
    item(12363, 0, 5),                        -- no price
    { itemKey = { itemID = 19019 }, minPrice = "x", totalQuantity = 2 },
    "junk",
  } }
  local A, env, api = boot({ pages = pages })
  A.Scanner.Start()
  api.deliver(A)
  H.eq(A.ScanStore.Keys(), { "12359" })
end)

test("the count at the lowest price is not recorded: a browse result does not say it", function()
  local A, env, api = boot()
  A.Scanner.Start()
  api.deliver(A)
  H.eq(A.Depth.Get("12359"), nil, "a count that is not known is not claimed")
  H.truthy(A.ScanStore.Series("12359"))
end)

test("the game's own searches are not mistaken for the scan: results before the query was sent are ignored", function()
  local A, env, api = boot()
  api.shown = 1
  A.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")          -- someone browsing, no scan asked for
  H.eq(A.Scanner.State(), "idle")
  H.eq(A.ScanStore.Count(), 0)
end)

test("results that arrive before the scan's own query is sent are someone else's, even with the scan waiting", function()
  local A, env, api, _, timer = boot({ pages = { { item(12359, 11000, 40) } } })
  api.ready = false
  A.Scanner.Start()                               -- waiting for the game's message system: nothing sent yet
  api.shown = 1
  A.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
  H.eq(A.Scanner.State(), "waiting", "not taken for the scan's answer")
  H.eq(A.ScanStore.Count(), 0)
end)

test("while the game's message system is busy nothing is sent, and it is sent as soon as it is ready", function()
  local A, env, api, _, timer = boot()
  api.ready = false
  A.Scanner.Start()
  flush(timer, 1)
  H.eq(api.queries, 0)
  H.eq(A.Scanner.State(), "waiting")
  api.ready = true
  flush(timer, 1)
  H.eq(api.queries, 1)
end)

test("asking for more results waits for the message system too", function()
  local pages = { { item(12359, 11000, 40) }, { item(10620, 150, 3) } }
  local A, env, api, _, timer = boot({ pages = pages })
  A.Scanner.Start()
  api.ready = false
  api.deliver(A)
  flush(timer, 1)
  H.eq(api.more, 0)
  api.ready = true
  flush(timer, 1)
  H.eq(api.more, 1)
  api.deliver(A)
  H.eq(A.Scanner.State(), "done")
end)

test("a game that never answers ends the scan after thirty seconds of silence, and says so", function()
  local A, env, api, clock, timer = boot()
  A.Scanner.Start()
  clock.now = clock.now + 20
  flush(timer, 5)
  H.eq(A.Scanner.State(), "waiting", "not yet")
  clock.now = clock.now + 20
  flush(timer, 5)
  H.eq(A.Scanner.State(), "waiting", "the first thirty seconds: the query is sent once more (see the test of that)")
  clock.now = clock.now + 31
  flush(timer, 5)
  H.eq(A.Scanner.State(), "failed")
  H.truthy(A.Scanner.Message():find("did not answer", 1, true), A.Scanner.Message())
end)

test("each answer from the game starts the thirty seconds again", function()
  local pages = { { item(12359, 11000, 40) }, { item(10620, 150, 3) } }
  local A, env, api, clock, timer = boot({ pages = pages })
  A.Scanner.Start()
  clock.now = clock.now + 25
  api.deliver(A)
  clock.now = clock.now + 25
  flush(timer, 5)
  H.eq(A.Scanner.State(), "reading", "fifty seconds in all, but never thirty without a word")
end)

test("closing the Auction House ends a browse scan that is waiting or reading", function()
  local pages = { { item(12359, 11000, 40) }, { item(10620, 150, 3) } }
  local A, env, api = boot({ pages = pages })
  A.Scanner.Start()
  A.FireEvent("AUCTION_HOUSE_CLOSED")
  H.eq(A.Scanner.State(), "failed")
  local B, benv, bapi = boot({ pages = pages })
  B.Scanner.Start()
  bapi.deliver(B)
  B.FireEvent("AUCTION_HOUSE_CLOSED")
  H.eq(B.Scanner.State(), "failed")
  H.truthy(B.Scanner.Message():find("closed", 1, true))
end)

test("a browse failure from the game ends the scan", function()
  local A, env, api = boot()
  A.Scanner.Start()
  A.FireEvent("AUCTION_HOUSE_BROWSE_FAILURE")
  H.eq(A.Scanner.State(), "failed")
  H.truthy(A.Scanner.Message():find("did not", 1, true), A.Scanner.Message())
end)

test("a refused query ends the scan at once", function()
  local A, env, api = boot()
  api.SendBrowseQuery = function() error("not now") end
  A.Scanner.Start()
  H.eq(A.Scanner.State(), "failed")
  H.truthy(A.Scanner.Message():find("refused", 1, true), A.Scanner.Message())
end)

test("a list in which nothing could be priced is not a scan", function()
  local A, env, api = boot({ pages = { { item(82800, 5000, 1, 0, 9), item(10620, 150, 0) } } })
  A.ScanStore.Save({ ["12359"] = { 11000, 1, 1 } }, { time = Fx.NOW - 3600, day = 1005, auctions = 1, seconds = 1 }, { now = true })
  A.Scanner.Start()
  api.deliver(A)
  H.eq(A.Scanner.State(), "failed")
  H.eq(A.ScanStore.LastScan(), Fx.NOW - 3600)
end)

test("there is no wait between browse scans, and Cancel gives one up", function()
  local A, env, api = boot()
  A.Scanner.Start()
  api.deliver(A)
  H.eq(A.Scanner.State(), "done")
  H.eq(A.Scanner.Start(), "started", "another at once")
  H.eq(A.Scanner.Cancel(), true)
  H.eq(A.Scanner.State(), "idle")
  api.shown = 0
  api.deliver(A)
  H.eq(A.Scanner.State(), "idle", "what comes after is not a scan")
end)

test("progress grows with the items read, against what is known of the market, and never reaches the saving part early", function()
  local pages, ids = {}, {}
  for p = 1, 4 do
    pages[p] = {}
    for i = 1, 100 do pages[p][i] = item(p * 1000 + i, 100, 1) end
  end
  local A, env, api = boot({ pages = pages })
  local known = {}
  for id = 1, 400 do known[tostring(id)] = "1|1004,1,1,1" end
  A.db.scan = { realms = { ["Horde - TestRealm Horde"] = known }, scans = {}, runs = {} }
  local seen = {}
  A.Bus.On("SCAN_STATE", function() seen[#seen + 1] = A.Scanner.Progress().fraction end)
  A.Scanner.Start()
  for _ = 1, 4 do api.deliver(A) end
  H.eq(A.Scanner.State(), "done")
  H.truthy(#seen >= 5)
  for i = 2, #seen do H.truthy(seen[i] >= seen[i - 1] - 1e-9, "never backwards: " .. i) end
  H.near(seen[#seen], 1, 1e-9)
  local mid
  local B, benv, bapi = boot({ pages = pages })
  B.db.scan = { realms = { ["Horde - TestRealm Horde"] = known }, scans = {}, runs = {} }
  B.Scanner.Start()
  bapi.deliver(B)
  local p = B.Scanner.Progress()
  H.truthy(p.state == "reading" and p.fraction > 0.02 and p.fraction < 0.7, "part way while it reads: " .. tostring(p.fraction))
  H.truthy(p.text:find("100", 1, true), p.text)
end)

test("a client without the browse functions says so", function()
  local A = boot({ noAPI = true })
  H.falsy(A.Scanner.Supported())
  H.eq(A.Scanner.Start(), "unsupported")
  H.truthy(table.concat(A.Scanner.DebugLines(), "\n"):find("not available", 1, true))
end)

test("diagnostics say which method, whether the game has it, and how the events were taken", function()
  local A = boot()
  local text = table.concat(A.Scanner.DebugLines(), "\n")
  H.truthy(text:find("browse", 1, true), text)
  H.truthy(text:find("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", 1, true), text)
end)

-- ---------------------------------------------------------------------------
-- From the review of the browse scan
-- ---------------------------------------------------------------------------
test("logging out while a browse scan is being saved finishes the save without inventing a count at the lowest price", function()
  local many = {}
  for i = 1, 700 do many[i] = item(2000 + i, 100, 7) end
  local A, env, api, _, timer = boot({ pages = { many } })
  A.Scanner.Start()
  api.deliver(A)
  H.eq(A.Scanner.State(), "saving", "part way: a slice a frame")
  A.Scanner.Flush()
  H.eq(A.ScanStore.Count(), 700)
  H.eq(A.Depth.Get("2001"), nil, "seven were listed, but not how many at the lowest price: nothing is claimed")
end)

test("a stray answer to a full-list request does not take over a browse scan that is waiting", function()
  local A, env, api = boot()
  A.Scanner.Start()
  A.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  H.eq(A.Scanner.State(), "waiting")
  api.deliver(A)
  H.eq(A.Scanner.State(), "done")
end)

test("a refused query is reported as a failure by Start itself, so the automatic scan and Scan Now do not call it started", function()
  local A, env, api = boot()
  api.SendBrowseQuery = function() error("not now") end
  H.eq(A.Scanner.Start(), "failed")
end)

test("the first page is the first page, however long, and only later lists that long are not new searches", function()
  local many = {}
  for i = 1, 501 do many[i] = item(3000 + i, 100, 2) end
  local A, env, api, _, timer = boot({ pages = { many } })
  A.Scanner.Start()
  api.deliver(A)
  flush(timer, 1)                                  -- (501 keys are saved a slice of 500 at a time)
  H.eq(A.Scanner.State(), "done", "a first page of 501 rows is taken")
  H.eq(A.ScanStore.Count(), 501)
  local B, benv, bapi = boot({ pages = { { item(12359, 11000, 40) }, { item(10620, 150, 3) } } })
  B.Scanner.Start()
  bapi.deliver(B)
  bapi.shown = 2
  local big = {}
  for i = 1, 501 do big[i] = item(4000 + i, 100, 1) end
  bapi.GetBrowseResults = function() return big end
  B.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
  H.eq(B.Scanner.State(), "reading", "a long list after the first is the game's list growing, not a new search")
end)

test("a new first batch in the middle of the scan starts the tally over, so nothing is counted twice", function()
  local p1 = { item(12359, 11000, 40) }
  local A, env, api = boot({ pages = { p1, { item(10620, 150, 3) } } })
  A.Scanner.Start()
  api.deliver(A)
  A.FireEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")      -- the game sends the first page again
  api.deliver(A)
  H.eq(A.Scanner.State(), "done")
  H.eq(A.Scanner.Result().auctions, 43, "40 and 3, once each")
end)

test("a page that never comes is asked for once more before the scan is given up", function()
  local A, env, api, clock, timer = boot({ pages = { { item(12359, 11000, 40) }, { item(10620, 150, 3) } } })
  A.Scanner.Start()
  clock.now = clock.now + 31
  flush(timer, 5)
  H.eq(A.Scanner.State(), "waiting", "the first silence: the query is sent again, once")
  H.eq(api.queries, 2)
  clock.now = clock.now + 31
  flush(timer, 5)
  H.eq(A.Scanner.State(), "failed")
  -- and later in the scan: the next page is asked for again
  local B, benv, bapi, bclock, btimer = boot({ pages = { { item(12359, 11000, 40) }, { item(10620, 150, 3) } } })
  B.Scanner.Start()
  bapi.deliver(B)
  H.eq(bapi.more, 1)
  bclock.now = bclock.now + 31
  flush(btimer, 5)
  H.eq(bapi.more, 2)
  H.eq(B.Scanner.State(), "reading")
  bapi.deliver(B)
  H.eq(B.Scanner.State(), "done", "and when it comes the scan goes on")
end)

test("a count at the lowest price from before is not shown against a browse scan's new total", function()
  local A, env, api = boot({ pages = { { item(12359, 11000, 50) } } })
  A.Depth.Record("12359", 11000, 3, 40, 1004, true)
  H.eq(A.Depth.Get("12359"), 11000)
  A.Scanner.Start()
  api.deliver(A)
  H.eq(A.Depth.Get("12359"), nil, "the old count described a scan that is not the latest")
end)

test("the summary calls a browse scan's figure what it is: units listed, not auctions", function()
  local A, env, api = boot({ pages = { { item(12359, 11000, 40), item(10620, 150, 300) } } })
  A.Scanner.Start()
  api.deliver(A)
  local said = plain(env.printed[#env.printed])
  H.truthy(said:find("2 items priced", 1, true) and said:find("340 listed", 1, true), said)
  H.falsy(said:find("auctions", 1, true), said)
end)
