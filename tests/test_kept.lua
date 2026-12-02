local H = require("harness")
local Fx = require("fixtures")
local test = H.test

-- Auction House To Go's own copy of Auctionator's prices (Data/Kept.lua). Auctionator's saved data is not loaded at all when
-- the addon is disabled, so without a copy of its own the addon would show only what Zygor had, hours older, and call that the last
-- scan. The copy is made after Auctionator's scans, and is the source of prices and of the last-scan time when Auctionator is gone.

local FILES = { "Core/Init.lua", "Core/Format.lua", "Data/Adapter.lua", "Data/Zygor.lua", "Data/ScanStore.lua", "Data/Kept.lua",
  "Data/Depth.lua", "Core/Export.lua" }

local clock

-- o.auctionator = false: the game with Auctionator disabled. o.db: the addon's saved data to start from.
local function world(o)
  o = o or {}
  clock = { now = o.now or Fx.NOW }
  local env = Fx.env({
    time = function(t) if t then return Fx.DAY0 end return clock.now end,
    UnitFactionGroup = function() return "Horde" end,
    GetRealmName = function() return "TestRealm" end,
    C_Timer = o.timer,
  })
  if o.auctionator == false then
    for _, name in ipairs({ "Auctionator", "AUCTIONATOR_PRICE_DATABASE", "AUCTIONATOR_SAVEDVARS", "AUCTIONATOR_SHOPPING_LISTS",
      "AUCTIONATOR_POSTING_HISTORY" }) do
      env[name] = false
    end
    -- the game names the market by the realm, as Auctionator did (a retail-style client, so the name has no faction in it)
    env.WOW_PROJECT_ID, env.WOW_PROJECT_MAINLINE = 1, 1
    env.GetNormalizedRealmName = function() return "TestRealm" end
    env.GetAutoCompleteRealms = function() return {} end
  end
  return env
end

local function load(o)
  o = o or {}
  local env = world(o)
  local A = H.newA(FILES, env)
  A.db = o.db or A.InitDB({})
  A.Depth.Init(A.db)
  return A, env
end

-- Two games with one saved file: the first with Auctionator, the second without it.
local function twoSessions()
  local A = load()
  H.eq(A.Kept.Sync({ now = true }), "done")
  local B = load({ auctionator = false, db = A.db })
  return A, B
end

test("after Auctionator's scan its prices are copied into the addon's own saved data", function()
  local A = load()
  H.eq(A.db.kept, nil, "nothing before there is a scan")
  H.eq(A.Kept.Sync({ now = true }), "done")
  local bucket = A.db.kept.realms["Horde - TestRealm"]
  H.truthy(bucket and bucket["12359"] and bucket["10620"], "the keys Auctionator has")
  H.falsy(bucket["garbage"] or bucket["abc:5"] or bucket["p:1234"], "and none of the junk")
  H.eq(A.db.kept.scans["Horde - TestRealm"], Fx.NOW - 7200, "stamped with the time of Auctionator's newest scan")
end)

test("the copy is not used while Auctionator is there: its own data is the live one", function()
  local A = load()
  A.Kept.Sync({ now = true })
  H.eq(A.Kept.Keys(), {})
  H.eq(A.Kept.Series("12359"), nil)
  H.eq(A.Kept.LastScan(), nil)
  local before = #A.Adapter.Keys()
  H.eq(before, 6, "six keys: Auctionator's, none twice")
end)

test("with Auctionator disabled the copy gives the prices and the last scan, over Zygor's older one", function()
  local A, B = twoSessions()
  H.falsy(B.Adapter.Installed())
  local keys = B.Adapter.Keys()
  table.sort(keys)
  H.eq(keys, { "10620", "12359", "12363", "19019", "g:19019:60", "gr:15001:of the Eagle" })
  local s = B.Adapter.GetSeries("12359")
  H.eq(s.last, 11240)
  H.eq(#s.days, 5)
  local scan = B.Adapter.LastScan()
  H.eq(scan.time, Fx.NOW - 7200, "the time of the scan Auctionator made, not of an older source")
  H.eq(scan.kind, "kept")
end)

test("the copy's scan beats a Zygor scan made hours before it, and loses to a newer one", function()
  local A, B = twoSessions()
  B.db.zygor = { realms = { ["Horde - TestRealm"] = { ["12359"] = "9000|1005,9000,9000,5" } },
    scans = { ["Horde - TestRealm"] = Fx.NOW - 17 * 3600 }, seen = {} }
  local scan = B.Adapter.LastScan()
  H.eq({ scan.time, scan.kind }, { Fx.NOW - 7200, "kept" })
  H.eq(B.Adapter.GetSeries("12359").last, 11240, "the later scan sets the price")
  B.db.zygor.scans["Horde - TestRealm"] = Fx.NOW - 60
  H.eq(B.Adapter.LastScan().kind, "zygor")
end)

test("a scan made by the addon itself after that is the newest", function()
  local A, B = twoSessions()
  B.ScanStore.Save({ ["12359"] = { 10000, 2, 9 } }, { time = Fx.NOW, day = 1005, auctions = 1, seconds = 1 }, { now = true })
  local scan = B.Adapter.LastScan()
  H.eq({ scan.time, scan.kind }, { Fx.NOW, "ahtg" })
  local s = B.Adapter.GetSeries("12359")
  H.eq(s.last, 10000)
  H.eq(s.days[#s.days], { day = 1005, low = 10000, high = 11240, qty = 44 }, "merged day by day with the copy")
end)

test("prices older than the history window are not shown from the copy, and are not carried on", function()
  local A = load()
  A.Kept.Sync({ now = true })
  A.db.kept.realms["Horde - TestRealm"]["777"] = "50|900,50,50,1"             -- a day long ago
  local B = load({ auctionator = false, db = A.db })
  local keys = B.Adapter.Keys()
  local found = false
  for _, k in ipairs(keys) do if k == "777" then found = true end end
  H.falsy(found, "its newest day is outside the window")
  H.eq(B.Kept.Series("777"), nil)
end)

test("the copy is replaced by the next one, so what Auctionator dropped is dropped", function()
  local A = load()
  A.Kept.Sync({ now = true })
  A.env.AUCTIONATOR_SAVEDVARS.TimeOfLastBrowseScan = Fx.NOW - 60          -- Auctionator scans again...
  A.env.Auctionator.Database.db["10620"] = nil                              -- ...and no longer has this item
  H.eq(A.Kept.Sync({ now = true }), "done")
  H.eq(A.db.kept.realms["Horde - TestRealm"]["10620"], nil)
  H.truthy(A.db.kept.realms["Horde - TestRealm"]["12359"])
  H.eq(A.db.kept.scans["Horde - TestRealm"], Fx.NOW - 60)
end)

test("nothing is copied twice for the same scan", function()
  local A = load()
  H.eq(A.Kept.Sync({ now = true }), "done")
  H.eq(A.Kept.Sync({ now = true }), "unchanged")
  H.eq(A.Kept.Sync(), "unchanged")
end)

test("nothing is copied when Auctionator is not there, or its data is not loaded yet", function()
  local B = load({ auctionator = false })
  H.eq(B.Kept.Sync({ now = true }), "off")
  H.eq(B.db.kept, nil)
  local C = load()
  C.env.Auctionator.State.Loaded = false
  H.eq(C.Kept.Sync({ now = true }), "off")
end)

test("an Auctionator with no scan time to date the copy by is not copied", function()
  local A = load()
  A.env.AUCTIONATOR_SAVEDVARS = {}
  H.eq(A.Kept.Sync({ now = true }), "unchanged")
  H.eq(A.db.kept, nil)
end)

test("a copy of a big market is made a slice a frame, and a save at logout finishes it", function()
  local timer = H.fakeTimer()
  local A = load({ timer = timer })
  for id = 30000, 31999 do
    A.env.Auctionator.Database.db[tostring(id)] = { m = id, h = { ["1005"] = id }, l = {}, a = { ["1005"] = 3 } }
  end
  H.eq(A.Kept.Sync(), "started")
  H.truthy(A.Kept.Syncing())
  H.eq(A.db.kept, nil, "nothing is in the saved data until it is whole")
  A.Kept.Flush()
  H.falsy(A.Kept.Syncing())
  H.truthy(A.db.kept.realms["Horde - TestRealm"]["31999"])
  timer.flush()
  H.eq(A.db.kept.scans["Horde - TestRealm"], Fx.NOW - 7200)
end)

test("a market the game names differently the next time is still found, when it is the only one of this faction", function()
  local A = load()
  A.Kept.Sync({ now = true })
  local B = load({ auctionator = false, db = A.db })
  B.env.GetNormalizedRealmName = function() return "OtherName" end
  H.truthy(B.Kept.Series("12359"), "one market kept for Horde: it is the one")
  A.db.kept.realms["Horde - Second"] = { ["12359"] = "1|1005,1,1,1" }
  H.eq(B.Kept.Series("12359"), nil, "two of them: no guessing")
end)

test("erasing the saved scans erases the copy too", function()
  local A = load()
  A.Kept.Sync({ now = true })
  A.Kept.Reset()
  H.eq(A.db.kept.realms, {})
  H.eq(A.db.kept.scans, {})
end)

test("the saved-file copy is built from the kept copy when Auctionator is disabled", function()
  local A, B = twoSessions()
  local block = B.Export.Build()
  H.truthy(block, "a block, from the copy")
  H.eq(block.market["12359"], A.db.kept.realms["Horde - TestRealm"]["12359"])
end)

test("diagnostics say what is kept and from when", function()
  local A = load()
  H.truthy(A.Kept.DebugLine():find("none", 1, true))
  A.Kept.Sync({ now = true })
  local line = A.Kept.DebugLine()
  H.truthy(line:find("6 items", 1, true), line)
end)
