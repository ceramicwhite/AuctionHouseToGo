local H = require("harness")
local Fx = require("fixtures")
local test = H.test

-- Auction House To Go's own full scan (Core/Scanner.lua): the game's replicate list read a slice a frame into one lowest price per
-- item, kept by Data/ScanStore.lua. The fake below answers like C_AuctionHouse does: GetReplicateItemInfo(i) (i from 0) returns
-- name, texture, count, quality, usable, level, levelType, minBid, minIncrement, buyoutPrice, bidAmount, highBidder,
-- bidderFullName, owner, ownerFullName, saleStatus, itemID, hasAllInfo.

local FILES = { "Core/Init.lua", "Core/Format.lua", "Data/Adapter.lua", "Data/ScanStore.lua", "Data/Depth.lua", "Core/Export.lua",
  "Core/Scanner.lua" }

local GEAR = { [19019] = 2, [15001] = 4, [20005] = 4, [20006] = 4 }          -- weapon, armor, armor
local LEVEL = { [19019] = 200, [15001] = 100, [20005] = false }    -- 20005 has no item level yet (its data is not loaded)

-- rows: { {itemID =, count =, buyout =}, ... }
local function world(opts)
  opts = opts or {}
  local env = Fx.env({
    time = function(t) if t then return Fx.DAY0 end return opts.clock.now end,
    UnitFactionGroup = function() return "Horde" end,
    GetRealmName = function() return "TestRealm" end,
    C_Timer = opts.timer,
  })
  env.Auctionator, env.AUCTIONATOR_PRICE_DATABASE, env.AUCTIONATOR_SAVEDVARS = nil, nil, nil
  env.AUCTIONATOR_POSTING_HISTORY, env.AUCTIONATOR_SHOPPING_LISTS = nil, nil
  local rows = opts.rows or {}
  local api = Fx.replicateAPI(rows, { explodeAt = opts.explodeAt })
  if not opts.noAPI then env.C_AuctionHouse = api end
  local level = {}
  for id, v in pairs(LEVEL) do level[id] = v end
  env.loaded = {}                                      -- the item ids the addon asked the game to load
  env.C_Item = {
    GetItemInfoInstant = function(id) return id, "t", "s", "", 100000 + id, GEAR[id] or 7, 1 end,
    GetDetailedItemLevelInfo = function(l)
      local id = tonumber(tostring(l):match("item:(%d+)"))
      return level[id] or nil
    end,
    RequestLoadItemDataByID = function(id)
      env.loaded[#env.loaded + 1] = id
      if opts.loads and opts.loads[id] then level[id] = opts.loads[id] end          -- the game has it by the time it is asked again
    end,
  }
  env.AuctionHouseFrame = { IsShown = function() return opts.shown ~= false end }
  env.printed = {}
  env.print = function(msg) env.printed[#env.printed + 1] = msg end
  return env, api, rows
end

local function boot(opts)
  opts = opts or {}
  opts.clock = opts.clock or { now = Fx.NOW }
  opts.timer = opts.timer or H.fakeTimer()
  local env, api, rows = world(opts)
  local A = H.newA(FILES, env)
  A.db = A.InitDB({})
  A.Set("scanMethod", "full")                 -- these tests are of the full-list method (the browse scan's are in test_browsescan.lua)
  A.Depth.Init(A.db)
  A.Scanner.Install()
  return A, env, api, rows, opts.clock, opts.timer
end

local function finish(A, env, timer, rows)
  A.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  timer.flush()
end

-- Runs the next callback queued for the next frame (not the minute-long timeouts).
local function frame(timer)
  for i, item in ipairs(timer.queue) do
    if item.sec == 0 then
      table.remove(timer.queue, i)
      item.fn()
      return true
    end
  end
  return false
end

local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- ---------------------------------------------------------------------------
-- What a scan makes of the list
-- ---------------------------------------------------------------------------
test("a scan keeps the lowest unit price of each item, how many sit at it and how many are listed", function()
  local rows = {
    { itemID = 12359, count = 20, buyout = 220000 },      -- 11,000 each
    { itemID = 12359, count = 5, buyout = 60000 },        -- 12,000 each
    { itemID = 12359, count = 1, buyout = 11000 },        -- 11,000 each: ties the first
    { itemID = 10620, count = 3, buyout = 1000 },         -- 333.33 each: rounds to whole copper
  }
  local A, env, api, _, clock, timer = boot({ rows = rows })
  H.eq(A.Scanner.Start(), "started")
  H.eq(api.requested, 1)
  H.eq(A.Scanner.State(), "waiting")
  finish(A, env, timer)
  H.eq(A.Scanner.State(), "done")
  local s = A.ScanStore.Series("12359")
  H.eq(s.days, { { day = 1005, low = 11000, high = 11000, qty = 26 } })
  local price, atLow, listed = A.Depth.Get("12359")
  H.eq({ price, atLow, listed }, { 11000, 21, 26 })
  H.eq(A.ScanStore.Series("10620").last, 333)
  H.eq(A.ScanStore.LastScan(), clock.now)
  local result = A.Scanner.Result()
  H.eq(result.auctions, 4)
  H.eq(result.items, 2)
  H.eq(result.time, clock.now)
end)

test("gear at or above the item level Auctionator keys on also gets its own key", function()
  local rows = {
    { itemID = 19019, count = 1, buyout = 5000000 },
    { itemID = 15001, count = 1, buyout = 900 },          -- item level 100: below the threshold, plain key only
    { itemID = 20005, count = 1, buyout = 500000 },       -- item level not known yet: plain key only
  }
  local A, env, _, _, _, timer = boot({ rows = rows })
  A.Scanner.Start()
  finish(A, env, timer)
  local keys = A.ScanStore.Keys()
  table.sort(keys)
  H.eq(keys, { "15001", "19019", "20005", "g:19019:200" })
  H.eq(A.ScanStore.Series("g:19019:200").last, 5000000)
end)

test("rows that are not auctions of an item are skipped", function()
  local rows = {
    { itemID = 12359, count = 1, buyout = 11000 },
    { itemID = 82800, count = 1, buyout = 5000 },         -- a battle pet's cage: pets are not indexed
    { itemID = 10620, count = 1, buyout = 0 },            -- bid only, no buyout
    { itemID = 12363, count = 0, buyout = 100 },          -- nothing in the stack
    { itemID = nil, count = 1, buyout = 100 },            -- the game gave no item
    { itemID = 19019, count = 1, buyout = 1e13 },         -- more than the website would take
  }
  local A, env, _, _, _, timer = boot({ rows = rows })
  A.Scanner.Start()
  finish(A, env, timer)
  H.eq(A.ScanStore.Keys(), { "12359" })
  H.eq(A.Scanner.Result().auctions, 1)
  H.eq(A.Scanner.Result().skipped, 5)
end)

test("a long list is read a slice a frame, with progress, and the window is told", function()
  local rows = {}
  for i = 1, 5000 do rows[i] = { itemID = 1000 + (i % 700), count = 1, buyout = 100 + i } end
  local A, env, api, _, _, timer = boot({ rows = rows })
  local seen = {}
  A.Bus.On("SCAN_STATE", function() seen[#seen + 1] = A.Scanner.Progress().fraction end)
  A.Scanner.Start()
  A.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  H.eq(A.Scanner.State(), "reading", "the list has arrived, and nothing is read before the next frame")
  H.eq(api.reads, 0)
  frame(timer)
  H.truthy(api.reads > 0 and api.reads <= 5000, "a slice, not necessarily everything")
  timer.flush()
  H.eq(api.reads, 5000)
  H.eq(A.Scanner.State(), "done")
  H.truthy(#seen >= 3)
  for i = 2, #seen do H.truthy(seen[i] >= seen[i - 1] - 1e-9, "progress only grows") end
  H.near(seen[#seen], 1, 1e-9)
  H.eq(A.ScanStore.Count(), 700)
end)

test("finishing makes the window read the new prices", function()
  local rows = { { itemID = 12359, count = 1, buyout = 11000 } }
  local A, env, _, _, _, timer = boot({ rows = rows })
  local checked
  A.Controller = { CheckForNewData = function(force) checked = force end }
  A.Scanner.Start()
  finish(A, env, timer)
  H.eq(checked, true)
end)

-- ---------------------------------------------------------------------------
-- When it can scan
-- ---------------------------------------------------------------------------
test("it keeps the server's 15 minutes between full scans, and remembers them across a reload", function()
  local rows = { { itemID = 12359, count = 1, buyout = 11000 } }
  local A, env, api, _, clock, timer = boot({ rows = rows })
  H.eq(A.Scanner.Remaining(), 0)
  A.Scanner.Start()
  finish(A, env, timer)
  clock.now = clock.now + 300
  local status, left = A.Scanner.Start()
  H.eq(status, "cooldown")
  H.eq(left, 600)
  H.eq(A.Scanner.Remaining(), 600)
  H.eq(api.requested, 1, "the server was not asked again")
  -- a new session reads the same saved time
  local saved = A.db
  local B = H.newA(FILES, env)
  B.db = saved
  B.Depth.Init(B.db)
  B.Scanner.Install()
  H.eq(B.Scanner.Remaining(), 600)
  clock.now = clock.now + 601
  H.eq(B.Scanner.Start(), "started")
end)

test("gear whose item level the game could not say is asked for, and keyed when the game has it a moment later", function()
  local rows = {
    { itemID = 19019, count = 1, buyout = 5000000 },       -- item level 200, known at once
    { itemID = 20005, count = 2, buyout = 800000 },        -- not loaded yet: it will be 210 once the game has it
    { itemID = 20006, count = 1, buyout = 300000 },        -- never loads
  }
  local A, env, api, _, _, timer = boot({ rows = rows, loads = { [20005] = 210 } })
  A.Scanner.Start()
  A.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  while A.Scanner.State() == "reading" and not A.Scanner.Progress().text:find("Loading", 1, true) do H.truthy(frame(timer)) end
  H.eq(A.Scanner.State(), "reading", "it waits for the game before saving")
  table.sort(env.loaded)
  H.eq(env.loaded, { 20005, 20006 }, "it asked the game for the items it had no level for, once each")
  H.eq(A.ScanStore.Keys(), {}, "nothing is saved yet")
  local wait = timer.queue[#timer.queue]
  H.eq(wait.sec, A.Scanner.LOAD_WAIT)
  timer.flush()
  H.eq(A.Scanner.State(), "done")
  local keys = A.ScanStore.Keys()
  table.sort(keys)
  H.eq(keys, { "19019", "20005", "20006", "g:19019:200", "g:20005:210" })
  H.eq(A.ScanStore.Series("g:20005:210").last, 400000, "the price of one of the two")
  H.eq(A.Scanner.Result().unresolved, 1, "and one it could not key is counted")
end)

test("an Auction House that closes while the scan waits for item data ends the scan", function()
  local rows = { { itemID = 20005, count = 1, buyout = 800000 } }
  local A, env, _, _, _, timer = boot({ rows = rows })
  A.Scanner.Start()
  A.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  while not A.Scanner.Progress().text:find("Loading", 1, true) do H.truthy(frame(timer)) end
  A.FireEvent("AUCTION_HOUSE_CLOSED")
  H.eq(A.Scanner.State(), "failed")
  timer.flush()
  H.eq(A.ScanStore.Keys(), {})
end)

test("a list in which nothing could be priced is not a scan", function()
  local rows = { { itemID = 82800, count = 1, buyout = 5000 }, { itemID = 12359, count = 1, buyout = 0 } }
  local A, env, _, _, _, timer = boot({ rows = rows })
  A.ScanStore.Save({ ["12359"] = { 11000, 1, 1 } }, { time = Fx.NOW - 3600, day = 1005, auctions = 1, seconds = 1 }, { now = true })
  A.Scanner.Start()
  finish(A, env, timer)
  H.eq(A.Scanner.State(), "failed")
  H.truthy(A.Scanner.Message():find("none of them could be priced", 1, true), A.Scanner.Message())
  H.eq(A.ScanStore.LastScan(), Fx.NOW - 3600, "the time of the last real scan stands, so the reminder and the interval still work")
end)

test("a save that raises an error ends the scan instead of leaving it saving for good", function()
  local rows = {}
  for i = 1, 1200 do rows[i] = { itemID = 1000 + i, count = 1, buyout = 100 } end
  local A, env, _, _, _, timer = boot({ rows = rows })
  local calls = 0
  local record = A.Depth.Record
  A.Depth.Record = function(...) calls = calls + 1; if calls == 700 then error("boom") end return record(...) end
  A.Scanner.Start()
  A.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  local ok = pcall(timer.flush)            -- the slice's error reaches the game's error handler, as any timer's would
  H.eq(A.Scanner.State(), "failed")
  H.truthy(A.Scanner.Message():find("boom", 1, true), A.Scanner.Message())
  H.falsy(A.Scanner.Busy())
  H.falsy(A.ScanStore.Saving())
  local _, why = A.Scanner.CanScan()
  H.truthy(why ~= "busy", "another scan is not turned away as busy")
end)

test("erasing the saved scans while one is being saved ends it, and logging out does not bring the prices back", function()
  local rows = {}
  for i = 1, 3000 do rows[i] = { itemID = 1000 + i, count = 1, buyout = 100 } end
  local A, env, _, _, _, timer = boot({ rows = rows })
  A.Scanner.Start()
  A.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  while A.Scanner.State() ~= "saving" do H.truthy(frame(timer)) end
  A.ScanStore.Reset()
  H.eq(A.Scanner.State(), "failed")
  H.truthy(A.Scanner.Message():find("erased", 1, true), A.Scanner.Message())
  A.Scanner.Flush()
  timer.flush()
  H.eq(A.ScanStore.Count(), 0, "what the player erased stays erased")
end)

test("the game's 15 minutes are more than 15 minutes, as Auctionator counts them", function()
  local A, env, api, _, clock, timer = boot({ rows = { { itemID = 12359, count = 1, buyout = 11000 } } })
  A.Scanner.Start()
  finish(A, env, timer)
  clock.now = clock.now + 900
  local status, left = A.Scanner.Start()
  H.eq({ status, left }, { "cooldown", 1 }, "at exactly 15 minutes there is a second to go")
  clock.now = clock.now + 1
  H.eq(A.Scanner.Start(), "started")
  H.eq(api.requested, 2)
end)

test("it says why it cannot scan", function()
  local A, env, _, _, _, timer = boot({ shown = false, rows = { { itemID = 12359, count = 1, buyout = 1 } } })
  H.eq(A.Scanner.Start(), "closed")
  H.falsy(A.Scanner.CanScan())
  local B = boot({ noAPI = true })
  H.falsy(B.Scanner.Supported())
  H.eq(B.Scanner.Start(), "unsupported")
  local C, _, _, _, _, ctimer = boot({ rows = { { itemID = 12359, count = 1, buyout = 1 } } })
  C.Scanner.Start()
  H.eq(C.Scanner.Start(), "busy", "a scan is already under way")
end)

test("a clock that ran backwards leaves a wait of 15 minutes at most", function()
  local A, env, _, _, clock = boot({ rows = { { itemID = 12359, count = 1, buyout = 1 } } })
  A.ScanStore.SetRequested(clock.now + 86400 * 30)
  H.eq(A.Scanner.Remaining(), 900)
end)

test("the automatic scan waits for the player's interval since the last scan, never less than the server's", function()
  local rows = { { itemID = 12359, count = 1, buyout = 11000 } }
  local A, env, _, _, clock, timer = boot({ rows = rows })
  H.truthy(A.Scanner.AutoReady(), "never scanned")
  A.Scanner.Start()
  finish(A, env, timer)
  clock.now = clock.now + 600
  H.falsy(A.Scanner.AutoReady(), "the server's 15 minutes")
  clock.now = clock.now + 400
  H.truthy(A.Scanner.AutoReady())
  A.Set("scanInterval", 60)
  H.falsy(A.Scanner.AutoReady(), "the player's hour")
  clock.now = clock.now + 2600
  H.truthy(A.Scanner.AutoReady())
end)

-- ---------------------------------------------------------------------------
-- When it goes wrong
-- ---------------------------------------------------------------------------
test("a server that never answers ends the wait after a minute, and says so", function()
  local A, env, _, _, clock, timer = boot({ rows = { { itemID = 12359, count = 1, buyout = 1 } } })
  A.Scanner.Start()
  local wait = timer.queue[#timer.queue]
  H.eq(wait.sec, 60)
  wait.fn()
  H.eq(A.Scanner.State(), "failed")
  H.truthy(A.Scanner.Message():find("did not answer", 1, true))
  H.truthy(plain(env.printed[#env.printed]):find("did not answer", 1, true))
  -- the list arriving after that is not a scan nobody asked for
  A.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  timer.flush()
  H.eq(A.ScanStore.Keys(), {})
end)

test("a scan that finished is not disturbed by the timeout of its own wait", function()
  local A, env, _, _, _, timer = boot({ rows = { { itemID = 12359, count = 1, buyout = 11000 } } })
  A.Scanner.Start()
  local wait = timer.queue[#timer.queue]
  finish(A, env, timer)
  wait.fn()
  H.eq(A.Scanner.State(), "done")
end)

test("closing the Auction House stops a scan that is waiting or reading, but not one that is saving", function()
  local rows = {}
  for i = 1, 3000 do rows[i] = { itemID = 1000 + i, count = 1, buyout = 100 } end
  -- waiting
  local A, env, _, _, _, timer = boot({ rows = rows })
  A.Scanner.Start()
  A.FireEvent("AUCTION_HOUSE_CLOSED")
  H.eq(A.Scanner.State(), "failed")
  H.truthy(A.Scanner.Message():find("closed", 1, true))
  -- reading
  local B, benv, bapi, _, _, btimer = boot({ rows = rows })
  B.Scanner.Start()
  B.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  frame(btimer)
  H.eq(B.Scanner.State(), "reading")
  benv.AuctionHouseFrame.IsShown = function() return false end
  B.FireEvent("AUCTION_HOUSE_CLOSED")
  H.eq(B.Scanner.State(), "failed")
  btimer.flush()
  H.eq(B.ScanStore.Keys(), {}, "half a list is not a scan")
  -- saving: everything it needs is in memory already
  local C, cenv, _, _, _, ctimer = boot({ rows = rows })
  C.Scanner.Start()
  C.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  while C.Scanner.State() ~= "saving" do H.truthy(frame(ctimer), "it reached the saving step") end
  cenv.AuctionHouseFrame.IsShown = function() return false end
  C.FireEvent("AUCTION_HOUSE_CLOSED")
  ctimer.flush()
  H.eq(C.Scanner.State(), "done")
  H.eq(C.ScanStore.Count(), 3000)
end)

test("an empty list is no scan, and wipes nothing", function()
  local A, env, _, _, _, timer = boot({ rows = {} })
  A.ScanStore.Save({ ["12359"] = { 11000, 1, 1 } }, { time = Fx.NOW - 3600, day = 1005, auctions = 1, seconds = 1 }, { now = true })
  A.Scanner.Start()
  finish(A, env, timer)
  H.eq(A.Scanner.State(), "failed")
  H.truthy(A.Scanner.Message():find("no auctions", 1, true))
  H.eq(A.ScanStore.LastScan(), Fx.NOW - 3600, "what was there stays")
end)

test("an error while reading ends the scan with a message and does not leave it stuck", function()
  local rows = {}
  for i = 1, 100 do rows[i] = { itemID = 1000 + i, count = 1, buyout = 100 } end
  local A, env, _, _, _, timer = boot({ rows = rows, explodeAt = 50 })
  A.Scanner.Start()
  finish(A, env, timer)
  H.eq(A.Scanner.State(), "failed")
  H.truthy(A.Scanner.Message():find("went away", 1, true))
  H.eq(A.ScanStore.Keys(), {})
end)

test("a refused request ends the scan at once", function()
  local A, env, api = boot({ rows = { { itemID = 12359, count = 1, buyout = 1 } } })
  api.ReplicateItems = function() error("not now") end
  A.Scanner.Start()
  H.eq(A.Scanner.State(), "failed")
  H.truthy(A.Scanner.Message():find("refused", 1, true))
end)

test("Cancel abandons a scan that is waiting or reading, and ignores the list that arrives after", function()
  local A, env, api, _, _, timer = boot({ rows = { { itemID = 12359, count = 1, buyout = 11000 } } })
  A.Scanner.Start()
  A.Scanner.Cancel()
  H.eq(A.Scanner.State(), "idle")
  A.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  timer.flush()
  H.eq(api.reads, 0)
  H.eq(A.ScanStore.Keys(), {})
  H.eq(A.Scanner.Cancel(), false, "nothing to cancel")
end)

test("logging out while a scan is being saved finishes the save first", function()
  local rows = {}
  for i = 1, 3000 do rows[i] = { itemID = 1000 + i, count = 1, buyout = 100 } end
  local A, env, _, _, _, timer = boot({ rows = rows })
  A.Scanner.Start()
  A.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  while A.Scanner.State() ~= "saving" do H.truthy(frame(timer)) end
  H.truthy(A.ScanStore.Count() < 3000, "part way")
  A.Scanner.Flush()
  H.eq(A.ScanStore.Count(), 3000)
  H.eq(A.Scanner.State(), "done")
  A.FireEvent("PLAYER_LOGOUT")
  H.eq(A.db.export.market["1001"], "100|1005,100,100,1", "and the saved-file copy has it")
end)

-- ---------------------------------------------------------------------------
-- What the player is told
-- ---------------------------------------------------------------------------
test("it tells the player when it starts and when it is done", function()
  local rows = { { itemID = 12359, count = 1, buyout = 11000 }, { itemID = 10620, count = 1, buyout = 150 } }
  local A, env, _, _, _, timer = boot({ rows = rows })
  A.Scanner.Start()
  H.truthy(plain(env.printed[#env.printed]):lower():find("scanning", 1, true))
  finish(A, env, timer)
  local last = plain(env.printed[#env.printed])
  H.truthy(last:find("2 items", 1, true), last)
  H.truthy(last:find("2 auctions", 1, true), last)
end)

test("Progress describes each step for the tab", function()
  local rows = { { itemID = 12359, count = 1, buyout = 11000 } }
  local A, env, _, _, _, timer = boot({ rows = rows })
  H.eq(A.Scanner.Progress().state, "idle")
  A.Scanner.Start()
  H.eq(A.Scanner.Progress().state, "waiting")
  H.truthy(A.Scanner.Progress().text:lower():find("waiting", 1, true))
  finish(A, env, timer)
  H.eq(A.Scanner.Progress().state, "done")
  H.near(A.Scanner.Progress().fraction, 1)
end)

test("diagnostics say what the scanner can do", function()
  local A = boot({ rows = {} })
  local text = table.concat(A.Scanner.DebugLines(), "\n")
  H.truthy(text:find("Scanner", 1, true))
  local B = boot({ noAPI = true })
  H.truthy(table.concat(B.Scanner.DebugLines(), "\n"):find("not available", 1, true))
end)
