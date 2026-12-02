local H = require("harness")
local Fx = require("fixtures")
local test = H.test

-- The saved market read back without Auctionator (Data/Kept.lua). Auctionator's saved data is not loaded at all when the addon is
-- disabled, so without this the addon would show only what Zygor had, hours older, as the last scan. The saved-file copy the addon
-- writes at every logout carries the market and the time of its newest scan, and this is a source of prices that reads it. It keeps
-- nothing of its own.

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

-- Two games with one saved file: the first with Auctionator (and the logout that writes the file), the second without it.
local function twoSessions()
  local A = load()
  H.eq(A.Export.Write(), "written")
  local B = load({ auctionator = false, db = A.db })
  return A, B
end

test("the saved-file block says when the newest scan behind its prices was made", function()
  local A = load()
  H.eq(A.Export.Build().lastScan, Fx.NOW - 7200, "Auctionator's browse scan, the newest of its scans")
end)

test("with Auctionator disabled the saved market gives the prices and the last scan, over Zygor's older one", function()
  local A, B = twoSessions()
  H.falsy(B.Adapter.Installed())
  local keys = B.Adapter.Keys()
  table.sort(keys)
  H.eq(keys, { "10620", "12359", "12363", "19019", "g:19019:60", "gr:15001:of the Eagle" })
  local s = B.Adapter.GetSeries("12359")
  H.eq(s.last, 11240)
  H.eq(#s.days, 5)
  local scan = B.Adapter.LastScan()
  H.eq({ scan.time, scan.kind }, { Fx.NOW - 7200, "kept" }, "the time of the scan Auctionator made, not of an older source")
end)

test("it keeps nothing of its own: no table of its own in the saved data", function()
  local A, B = twoSessions()
  B.Adapter.Keys()
  B.Adapter.GetSeries("12359")
  H.eq(B.db.kept, nil)
  H.eq(A.db.kept, nil)
end)

test("it is not used while Auctionator is there: its own data is the live one", function()
  local A = load()
  A.Export.Write()
  H.eq(A.Kept.Keys(), {})
  H.eq(A.Kept.Series("12359"), nil)
  H.eq(A.Kept.LastScan(), nil)
  H.eq(#A.Adapter.Keys(), 6, "six keys: Auctionator's, none twice")
end)

test("the saved market of another realm or faction is not used", function()
  local A, B = twoSessions()
  B.db.export.realm = "SomewhereElse"
  H.eq(B.Kept.Series("12359"), nil)
  H.eq(B.Adapter.LastScan().kind, nil)
  B.db.export.realm = "TestRealm"
  B.db.export.faction = "Alliance"
  H.eq(B.Kept.Series("12359"), nil, "a Horde player is not shown an Alliance market")
  B.db.export.faction = "Horde"
  H.truthy(B.Kept.Series("12359"))
end)

test("when the game gives no realm name the market of this faction is used, and no other", function()
  local A, B = twoSessions()
  B.env.GetNormalizedRealmName = function() return nil end
  B.env.GetRealmName = function() return "" end
  H.eq(B.Adapter.Realm(), nil)
  H.truthy(B.Kept.Series("12359"))
  B.db.export.faction = "Alliance"
  H.eq(B.Kept.Series("12359"), nil)
end)

test("an old saved block with no scan time still gives its prices, and no last scan", function()
  local A, B = twoSessions()
  B.db.export.lastScan = nil
  H.truthy(B.Kept.Series("12359"))
  H.eq(B.Kept.LastScan(), nil)
end)

test("nothing is read when there is no saved block: the option that writes it is off, or nothing has been saved yet", function()
  local A = load()
  local B = load({ auctionator = false, db = A.db })
  H.eq(B.Kept.Keys(), {})
  H.eq(B.Adapter.Keys(), {})
  A.Set("siteExport", false)
  A.Export.Write()
  local C = load({ auctionator = false, db = A.db })
  H.eq(C.Kept.Series("12359"), nil)
  H.nothrows(function() C.Kept.DebugLine() end)
end)

test("a scan of the addon's own after that is the newest, and merges day by day with the saved market", function()
  local A, B = twoSessions()
  B.ScanStore.Save({ ["12359"] = { 10000, 2, 9 } }, { time = Fx.NOW, day = 1005, auctions = 1, seconds = 1 }, { now = true })
  local scan = B.Adapter.LastScan()
  H.eq({ scan.time, scan.kind }, { Fx.NOW, "ahtg" })
  local s = B.Adapter.GetSeries("12359")
  H.eq(s.last, 10000)
  H.eq(s.days[#s.days], { day = 1005, low = 10000, high = 11240, qty = 44 })
end)

test("a Zygor scan made hours before the saved market's scan loses to it, and one made after wins", function()
  local A, B = twoSessions()
  B.db.zygor = { realms = { ["Horde - TestRealm"] = { ["12359"] = "9000|1005,9000,9000,5" } },
    scans = { ["Horde - TestRealm"] = Fx.NOW - 17 * 3600 }, seen = {} }
  local scan = B.Adapter.LastScan()
  H.eq({ scan.time, scan.kind }, { Fx.NOW - 7200, "kept" })
  H.eq(B.Adapter.GetSeries("12359").last, 11240)
  B.db.zygor.scans["Horde - TestRealm"] = Fx.NOW - 60
  H.eq(B.Adapter.LastScan().kind, "zygor")
end)

test("prices older than the history window are not shown from it", function()
  local A, B = twoSessions()
  B.db.export.market["777"] = "50|900,50,50,1"             -- a day long ago
  local found = false
  for _, k in ipairs(B.Adapter.Keys()) do if k == "777" then found = true end end
  H.falsy(found, "its newest day is outside the window")
  H.eq(B.Kept.Series("777"), nil)
end)

test("the next logout without Auctionator writes the market again from it, so nothing is lost and old days go", function()
  local A, B = twoSessions()
  local original = A.db.export.market["12359"]
  B.db.export.market["777"] = "50|900,50,50,1"
  H.eq(B.Export.Write(), "written")
  H.eq(B.db.export.market["12359"], original, "the same prices, written again")
  H.eq(B.db.export.market["777"], nil, "the day that left the window is not carried on")
  H.eq(B.db.export.lastScan, Fx.NOW - 7200, "and the scan it is of")
  H.eq(B.db.export.realm, "TestRealm")
end)

test("diagnostics say what is saved and from when, and whether it is in use", function()
  local A, B = twoSessions()
  H.truthy(A.Kept.DebugLine():find("6 items", 1, true), A.Kept.DebugLine())
  local line = B.Kept.DebugLine()
  H.truthy(line:find("in use", 1, true), line)
  B.db.export.realm = "Other"
  H.truthy(B.Kept.DebugLine():find("NOT in use", 1, true))
end)
