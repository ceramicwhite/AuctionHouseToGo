local H = require("harness")
local Boot = require("boot_ui")
local Fx = require("fixtures")
local test = H.test

-- The whole addon with no Auctionator in the game: it scans by itself (Core/Scanner.lua), keeps what it saw (Data/ScanStore.lua)
-- and shows it like any other prices.

local ROWS = {
  { itemID = 12359, count = 20, buyout = 220000 },      -- Thorium Bar, 11,000 each
  { itemID = 12359, count = 5, buyout = 60000 },
  { itemID = 10620, count = 3, buyout = 450 },          -- Thorium Ore, 150 each
  { itemID = 19019, count = 1, buyout = 5000000 },      -- Thunderfury
}

local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- True when the text sends the player to the other addon. The addon's own name, Auctionator To Go, has the word in it, so
-- that name is taken out first: what is looked for is the word anywhere else.
local function namesAuctionator(text)
  return text:gsub("Auctionator To Go", ""):find("Auctionator", 1, true) ~= nil
end

-- o.rows: what the Auction House lists. o.auctionator = true keeps Auctionator in the game.
local function setup(o)
  o = o or {}
  local s = { now = Fx.NOW, rows = o.rows or ROWS, shown = true, lines = {} }
  local fixture = {
    time = function(t) if t then return Fx.DAY0 end return s.now end,
    UnitFactionGroup = function() return "Horde" end,
    GetRealmName = function() return "TestRealm" end,
  }
  if not o.auctionator then
    for _, name in ipairs({ "Auctionator", "AUCTIONATOR_PRICE_DATABASE", "AUCTIONATOR_SAVEDVARS", "AUCTIONATOR_SHOPPING_LISTS",
      "AUCTIONATOR_POSTING_HISTORY", "AUCTIONATOR_RECENT_SEARCHES" }) do
      fixture[name] = false
    end
  end
  s.api = Fx.replicateAPI(s.rows)
  if o.browse then                                    -- the game answers browse scans too
    s.pages = o.pages or { { { itemKey = Fx.itemKey(12359), minPrice = 11000, totalQuantity = 25 },
      { itemKey = Fx.itemKey(10620), minPrice = 150, totalQuantity = 3 } } }
    s.browse = Fx.browseAPI(s.pages)
    for k, v in pairs(s.browse) do s.api[k] = v end
  end
  local A, env = Boot.boot({
    fixture = fixture,
    saved = o.saved,
    env = {
      C_AuctionHouse = s.api,
      Enum = { PlayerInteractionType = { Auctioneer = 21 } },
      print = function(msg) s.lines[#s.lines + 1] = plain(tostring(msg)) end,
    },
  })
  s.A, s.env = A, env
  A.Set("scanMethod", o.browse and "browse" or "full")     -- (most of these drive the full-list scan; the browse scan's own are in test_browsescan.lua)
  if not o.reminderDefault then A.Set("scanReminder", true) end      -- (off until the player turns it on)
  env.AuctionHouseFrame = { IsShown = function() return s.shown end }
  -- runs the timers a frame or a few seconds away, and not the minute a scan waits for the game's answer (the fake timer
  -- would run that at once, as if the game never answered)
  function s.flush()
    local queue, again = env.C_Timer.queue, true
    while again do
      again = false
      for i, item in ipairs(queue) do
        if item.sec < 5 then          -- not the 5 s watch of a browse scan (it keeps itself going) nor the minute-long timeouts
          table.remove(queue, i)
          item.fn()
          again = true
          break
        end
      end
    end
  end
  function s.open() s.shown = true; A.FireEvent("AUCTION_HOUSE_SHOW") end
  function s.close() s.shown = false; A.FireEvent("AUCTION_HOUSE_CLOSED") end
  function s.text() return table.concat(s.lines, "\n") end
  -- the game answers the scan, and the addon reads and saves the list
  function s.answer() A.FireEvent("REPLICATE_ITEM_LIST_UPDATE"); s.flush() end
  return s
end

local function reminder(s)
  local dlg = s.A.UI.Widgets.confirmFrame
  return (dlg and dlg:IsShown()) and dlg or nil
end

-- ---------------------------------------------------------------------------
-- Starting up with nothing to read
-- ---------------------------------------------------------------------------
test("with no Auctionator it starts ready, with no prices, and says how to get them", function()
  local s = setup()
  local A = s.A
  H.falsy(A.Adapter.Installed())
  H.truthy(A.Controller.ready, "nothing to wait for")
  H.truthy(A.Controller.NoPrices())
  local message = A.Controller.NoPricesMessage()
  H.truthy(message:find("ATG tab", 1, true), message)
  H.falsy(namesAuctionator(message), "it does not send the player to an addon they do not have")
end)

test("login does not wait for, or complain about, an Auctionator that is not there", function()
  local s = setup()
  s.A.Main.OnLogin()
  s.flush()
  H.falsy(s.A.Main.gaveUp)
  H.truthy(s.text():find("not been scanned", 1, true), s.text())
  H.falsy(s.text():find("not available yet", 1, true))
end)

test("the window, the status strip and the empty list say what to do, without naming Auctionator", function()
  local s = setup()
  local win = Boot.search(s.A, s.env)
  local status = plain(win.statusText:GetText())
  H.falsy(status:find("Waiting for Auctionator", 1, true), status)
  H.truthy(status:find("No scan recorded yet", 1, true), status)
  H.truthy(win.emptyText:IsShown())
  local empty = plain(win.emptyText:GetText())
  H.truthy(empty:find("Scan", 1, true) and not namesAuctionator(empty), empty)
end)

-- ---------------------------------------------------------------------------
-- Scanning, start to finish
-- ---------------------------------------------------------------------------
test("opening the Auction House scans it, and the prices appear in the addon", function()
  local s = setup()
  s.open()
  H.eq(s.api.requested, 0, "not at once")
  s.flush()
  H.eq(s.api.requested, 1, "the scan Auctionator's Full Scan button would have run, asked of the game")
  H.eq(s.A.AutoScan.last, "started")
  s.answer()
  H.eq(s.A.Scanner.State(), "done")
  H.eq(s.A.Controller.PriceOf(12359), 11000)
  H.eq(s.A.Controller.PriceOf(10620), 150)
  H.eq(s.A.Controller.PriceOf(19019), 5000000)
  H.eq(s.A.Controller.pricedCount, 3)
  H.falsy(s.A.Controller.NoPrices())
  local scan = s.A.Controller.LastScan()
  H.eq(scan.kind, "ahtg")
  H.eq(scan.time, Fx.NOW)
  local onAH, atLow, fromScan = s.A.Controller.Depth(12359)
  H.eq({ onAH, atLow, fromScan }, { 25, 20, true }, "the count at the lowest price comes from the scan")
  H.truthy(s.text():find("Scan done: 3 items priced from 4 auctions", 1, true), s.text())
end)

test("with the default method, opening the Auction House starts a browse scan, and the prices appear when the game has answered", function()
  local s = setup({ browse = true })
  s.open()
  s.flush()
  H.eq(s.browse.queries, 1, "the scan Auctionator's own default scan makes, asked of the game")
  H.eq(s.api.requested, 0, "and not the full list")
  H.eq(s.A.AutoScan.last, "started")
  s.browse.deliver(s.A)
  s.flush()
  H.eq(s.A.Scanner.State(), "done")
  H.eq(s.A.Controller.PriceOf(12359), 11000)
  H.eq(s.A.Controller.PriceOf(10620), 150)
  local scan = s.A.Controller.LastScan()
  H.eq({ scan.time, scan.kind }, { Fx.NOW, "ahtg" })
  H.truthy(s.text():find("Scan done: 2 items priced (28 listed)", 1, true), s.text())
end)

test("Scan Now and /atg scan start a browse scan too, and the reminder asks for one", function()
  local s = setup({ browse = true })
  s.A.Set("autoScan", false)
  s.open()
  s.flush()
  local dlg = reminder(s)
  H.truthy(dlg, "no prices: the reminder shows")
  dlg.confirmButton:Click()
  H.eq(s.browse.queries, 1)
  s.browse.deliver(s.A)
  H.eq(s.A.Scanner.State(), "done")
  s.A.Slash.Handle("scan")
  H.eq(s.browse.queries, 2, "no wait between browse scans")
end)

test("no reminder asks for a scan the auto-scan has just started", function()
  local s = setup()
  s.open()
  s.flush()
  H.falsy(reminder(s))
end)

test("with auto-scan off the player is asked, in words that do not name Auctionator, and Scan Now scans", function()
  local s = setup()
  s.A.Set("autoScan", false)
  s.open()
  s.flush()
  local dlg = reminder(s)
  H.truthy(dlg, "no prices at all: the reminder shows")
  local text = dlg.message:GetText()
  H.truthy(text:find("has not been scanned on this realm", 1, true), text)
  H.falsy(namesAuctionator(text), text)
  H.eq(s.api.requested, 0)
  dlg.confirmButton:Click()
  H.eq(s.api.requested, 1)
  s.answer()
  H.eq(s.A.Controller.PriceOf(12359), 11000)
end)

test("at its default the reminder does not ask, with no prices at all or with old ones", function()
  local s = setup({ reminderDefault = true })
  H.eq(s.A.Get("scanReminder"), false)
  s.A.Set("autoScan", false)
  s.open()
  s.flush()
  H.falsy(reminder(s))
  H.eq(s.api.requested, 0)
end)

test("the reminder can be switched off", function()
  local s = setup()
  s.A.Set("autoScan", false)
  s.A.Set("scanReminder", false)
  s.open()
  s.flush()
  H.falsy(reminder(s))
  H.eq(s.api.requested, 0)
end)

test("Scan Now that the game would turn away says why, and with how long to wait", function()
  local s = setup()
  s.A.Set("autoScan", false)
  s.open()
  s.flush()
  s.A.AutoScan.ScanNow()
  s.answer()
  s.now = s.now + 300
  s.A.ScanStore.Reset()                         -- so the reminder has something to say again
  s.A.AutoScan.dismissed = false
  s.open()
  s.flush()
  local dlg = reminder(s)
  H.truthy(dlg)
  dlg.confirmButton:Click()
  H.truthy(s.text():find("next can start in 10:00", 1, true), s.text())
  H.eq(s.api.requested, 1, "the game was not asked a second time")
end)

test("the automatic scan keeps the player's interval, and waits for the server's 15 minutes at least", function()
  local s = setup()
  s.open(); s.flush(); s.answer()
  H.eq(s.api.requested, 1)
  s.now = s.now + 1000                            -- more than the server's 15 minutes
  s.A.Set("scanInterval", 60)
  s.open(); s.flush()
  H.eq(s.api.requested, 1, "the player asked for an hour")
  s.now = s.now + 3600
  s.open(); s.flush()
  H.eq(s.api.requested, 2)
end)

test("a scan that was asked for by hand does not start a second one when the Auction House opens", function()
  local s = setup()
  s.shown = true
  H.eq(s.A.AutoScan.ScanNow(), "started")
  s.open(); s.flush()
  H.eq(s.api.requested, 1)
end)

test("/atg scan scans, and says why when it cannot", function()
  local s = setup()
  s.shown = false
  s.A.Slash.Handle("scan")
  H.truthy(s.text():find("Open the Auction House first", 1, true), s.text())
  s.shown = true
  s.A.Slash.Handle("scan")
  H.eq(s.api.requested, 1)
  s.A.Slash.Handle("scan")
  H.truthy(s.text():find("already running", 1, true), s.text())
end)

test("a client with no full scan says so instead of failing", function()
  local s = setup()
  s.env.C_AuctionHouse = nil
  s.A.Set("autoScan", false)
  H.eq(s.A.AutoScan.ScanNow(), "unsupported")
  s.A.Slash.Handle("scan")
  H.truthy(s.text():find("no scan that Auctionator To Go can use", 1, true), s.text())
  s.open(); s.flush()
  H.eq(s.A.AutoScan.last, nil, "auto-scan is off here")
  s.A.Set("autoScan", true)
  s.open(); s.flush()
  H.eq(s.A.AutoScan.last, "unsupported")
end)

-- ---------------------------------------------------------------------------
-- What it leaves behind
-- ---------------------------------------------------------------------------
test("the scan is in the saved file's prices block and in the addon's own saved data", function()
  local s = setup()
  s.open(); s.flush(); s.answer()
  local A = s.A
  A.FireEvent("PLAYER_LOGOUT")
  H.truthy(A.db.export, "the saved-file copy was built without Auctionator")
  H.eq(A.db.export.market["12359"], "11000|1005,11000,11000,25")
  H.truthy(A.db.scan.realms["Horde - TestRealm Horde"]["12359"])
  H.eq(A.db.scan.requestedAt, Fx.NOW)
end)

test("the scan survives a reload of the game", function()
  local s = setup()
  s.open(); s.flush(); s.answer()
  local saved = s.A.db
  local again = setup({ saved = saved })
  H.eq(again.A.Controller.PriceOf(12359), 11000)
  H.eq(again.A.Controller.LastScan().kind, "ahtg")
  H.eq(again.A.Scanner.Remaining(), 900, "and so does the game's 15 minutes")
end)

test("/atg reset scans erases the prices it saved", function()
  local s = setup()
  s.open(); s.flush(); s.answer()
  s.A.Slash.Handle("reset scans")
  H.eq(s.A.Controller.PriceOf(12359), 11000, "asks first")
  s.A.Slash.Handle("reset scans confirm")
  s.flush()
  H.eq(s.A.Controller.PriceOf(12359), nil)
  H.truthy(s.A.Controller.NoPrices())
end)

test("diagnostics describe the own scan and do not call a missing Auctionator a fault", function()
  local s = setup()
  local text = table.concat(s.A.Debug.Lines(), "\n")
  H.truthy(text:find("Auctionator: not installed (optional", 1, true), text)
  H.truthy(text:find("Scanner: Auctionator To Go's own", 1, true), text)
  H.truthy(text:find("Own scan: none saved", 1, true), text)
  H.falsy(text:find("Count at lowest price: MISSING", 1, true), "the count at the lowest price comes from its own scans")
  H.falsy(text:find("Auctionator scan frame", 1, true), "there is no Auctionator scan frame to be missing")
  s.open(); s.flush(); s.answer()
  H.truthy(table.concat(s.A.Debug.Lines(), "\n"):find("Own scan: 3 items", 1, true))
end)

test("the own-scan diagnostics line counts units listed for a browse scan and auctions for a full-list one", function()
  local s = setup()
  s.open(); s.flush(); s.answer()
  local line = s.A.ScanStore.DebugLine()
  H.truthy(line:find("auctions", 1, true), line)
  H.falsy(line:find("units listed", 1, true), line)
  s.A.Set("scanMethod", "browse")
  line = s.A.ScanStore.DebugLine()
  H.truthy(line:find("units listed", 1, true), line)
  H.falsy(line:find("auctions", 1, true), line)
end)

-- ---------------------------------------------------------------------------
-- With Auctionator it is still Auctionator that scans
-- ---------------------------------------------------------------------------
test("with Auctionator installed, login trims the prices an earlier own scan left", function()
  local s = setup({ auctionator = true })
  s.A.db.scan = { realms = { ["Horde - TestRealm"] = { ["777"] = "50|900,50,50,1" } }, scans = {}, runs = {} }   -- (with Auctionator the realm is its)
  H.truthy(s.A.ScanStore.Series("777"))
  s.A.Main.OnLogin()
  s.env.C_Timer.flush()
  H.eq(s.A.ScanStore.Series("777"), nil, "day 900 is far outside Auctionator's 21 days")
end)

test("Auctionator's scan is in the saved market, and with Auctionator disabled that is the last scan and the prices, not Zygor's", function()
  local s = setup({ auctionator = true })
  s.A.FireEvent("PLAYER_LOGOUT")
  H.truthy(s.A.db.export and s.A.db.export.market["12359"], "written at logout")
  H.eq(s.A.db.export.lastScan, Fx.NOW - 7200)
  -- Zygor's copy, hours older, is in the saved data too
  s.A.db.zygor = { realms = { ["Horde - TestRealm Horde"] = { ["12359"] = "9000|1004,9000,9000,5" } },
    scans = { ["Horde - TestRealm Horde"] = Fx.NOW - 17 * 3600 }, seen = {} }
  -- the market was written for Auctionator's name of it, which the game names the same way
  s.A.db.export.realm = "TestRealm Horde"
  -- the next session, with Auctionator disabled
  local t = setup({ saved = s.A.db })
  local scan = t.A.Controller.LastScan()
  H.eq({ scan.time, scan.kind }, { Fx.NOW - 7200, "kept" }, "the scan Auctionator made, not Zygor's from 17 hours before")
  H.eq(t.A.Controller.PriceOf(12359), 11240, "and its prices")
  H.truthy(t.A.Controller.pricedCount >= 4, "the items only Auctionator had are still there: " .. t.A.Controller.pricedCount)
  local win = Boot.search(t.A, t.env)
  local status = plain(win.statusText:GetText())
  H.truthy(status:find("saved scan", 1, true), status)
  H.falsy(status:find("zygor", 1, true), status)
end)

test("with Auctionator installed the scan is Auctionator's, never this addon's own", function()
  local s = setup({ auctionator = true })
  H.eq(s.A.AutoScan.Backend(), "auctionator")
  local scanFrame = { started = 0, IsAutoscanReady = function() return true end }
  function scanFrame:InitiateScan() self.started = self.started + 1 end
  s.env.Auctionator.State.FullScanFrameRef = scanFrame
  s.env.Auctionator.State.IncrementalScanFrameRef = scanFrame
  s.env.Auctionator.Config.Options.REPLICATE_SCAN = "r"
  local get = s.env.Auctionator.Config.Get
  s.env.Auctionator.Config.Get = function(o) if o == "r" then return true end return get(o) end
  s.open(); s.flush()
  H.eq(scanFrame.started, 1)
  H.eq(s.api.requested, 0, "the game was not asked by this addon")
end)
