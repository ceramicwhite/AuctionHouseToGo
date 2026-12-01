local H = require("harness")
local Boot = require("boot_ui")
local test = H.test

-- A stand-in for one of Auctionator's scan frames (the thing its Full Scan button presses).
local function scanFrame(ready)
  local f = { ready = ready ~= false, started = 0, asked = 0 }
  function f:IsAutoscanReady() self.asked = self.asked + 1; return self.ready end
  function f:InitiateScan() self.started = self.started + 1 end
  return f
end

-- Boots the whole addon with Auctionator's scan frames and an open Auction House.
-- o.replicate: Auctionator's "full (replicate) scan" setting; o.frames = false: Auctionator has not built them yet.
local function setup(o)
  o = o or {}
  local A, env = Boot.boot({ env = { Enum = { PlayerInteractionType = { Auctioneer = 21, Banker = 8 } } } })
  A.Set("scanReminder", true)   -- (it is off until the player turns it on; most of these tests are about it)
  A.Set("scanTab", false)       -- these tests count the timers the auto-scan sets; the Auction House tab (UI/ScanTab.lua) has its own
  local s = { A = A, env = env, full = scanFrame(), browse = scanFrame(), ah = { shown = true }, sets = {}, replicate = o.replicate }
  local auctionator = env.Auctionator
  if o.frames ~= false then
    auctionator.State.FullScanFrameRef = s.full
    auctionator.State.IncrementalScanFrameRef = s.browse
  end
  auctionator.Config.Options.REPLICATE_SCAN = "replicate_scan_3"
  local original = auctionator.Config.Get
  auctionator.Config.Get = function(option)
    if option == "replicate_scan_3" then return s.replicate end
    return original(option)
  end
  auctionator.Config.Set = function(...) s.sets[#s.sets + 1] = { ... } end     -- Auction House To Go must never call this
  env.AuctionHouseFrame = { IsShown = function() return s.ah.shown end }
  function s.open() A.FireEvent("AUCTION_HOUSE_SHOW") end
  function s.close() s.ah.shown = false; A.FireEvent("AUCTION_HOUSE_CLOSED") end
  return s
end

-- ---------------------------------------------------------------------------
-- When it scans
-- ---------------------------------------------------------------------------
test("opening the Auction House starts the same scan the Full Scan button would", function()
  local s = setup({ replicate = true })
  s.open()
  H.eq(s.full.started, 0, "not instantly: Auctionator is still setting up")
  s.env.C_Timer.flush()
  H.eq(s.full.started, 1, "a full (replicate) scan when Auctionator is set to those")
  H.eq(s.browse.started, 0)
end)

test("with Auctionator on its browse scan, that is the one it starts", function()
  local s = setup({ replicate = false })
  s.open()
  s.env.C_Timer.flush()
  H.eq(s.browse.started, 1)
  H.eq(s.full.started, 0)
end)

test("it waits until after Auctionator's own two-second autoscan could have run", function()
  local s = setup()
  s.open()
  local first = s.env.C_Timer.queue[1]
  H.truthy(first and first.sec >= 3, "first check after " .. tostring(first and first.sec) .. "s")
end)

test("it only scans when Auctionator says a scan is due", function()
  local s = setup({ replicate = true })
  s.full.ready = false                       -- scanned recently, or its interval has not passed
  s.open()
  s.env.C_Timer.flush()
  H.eq(s.full.started, 0)
  H.truthy(s.full.asked >= 1, "it did ask")
  H.eq(s.A.AutoScan.last, "not ready")
end)

test("it does not scan again if Auctionator's own autoscan already did", function()
  local s = setup({ replicate = true })
  -- Auctionator's autoscan ran at 2s, which makes its own frame report "not ready" afterwards
  s.A.env.C_Timer.After(0, function() s.full.ready = false end)
  s.open()
  s.env.C_Timer.flush()
  H.eq(s.full.started, 0)
end)

test("a later visit scans again once a scan is due", function()
  local s = setup({ replicate = true })
  s.open(); s.env.C_Timer.flush()
  H.eq(s.full.started, 1)
  s.full.ready = false
  s.open(); s.env.C_Timer.flush()
  H.eq(s.full.started, 1, "too soon")
  s.full.ready = true
  s.open(); s.env.C_Timer.flush()
  H.eq(s.full.started, 2)
end)

-- ---------------------------------------------------------------------------
-- The switch
-- ---------------------------------------------------------------------------
test("it is on by default, and switching it off stops it", function()
  local s = setup({ replicate = true })
  H.eq(s.A.Get("autoScan"), true)
  s.A.Set("autoScan", false)
  s.open(); s.env.C_Timer.flush()
  H.eq(s.full.started, 0)
  H.eq(s.full.asked, 0, "does not even ask Auctionator")
  s.A.Set("autoScan", true)
  s.open(); s.env.C_Timer.flush()
  H.eq(s.full.started, 1)
end)

test("switching it off while a check is waiting also stops it", function()
  local s = setup({ replicate = true })
  s.open()
  s.A.Set("autoScan", false)
  s.env.C_Timer.flush()
  H.eq(s.full.started, 0)
end)

-- ---------------------------------------------------------------------------
-- Not scanning a closed Auction House
-- ---------------------------------------------------------------------------
test("closing the Auction House before the check cancels it", function()
  local s = setup({ replicate = true })
  s.open()
  s.close()
  s.env.C_Timer.flush()
  H.eq(s.full.started, 0)
end)

test("it checks the Auction House is still on screen before scanning", function()
  local s = setup({ replicate = true })
  s.open()
  s.ah.shown = false
  s.env.C_Timer.flush()
  H.eq(s.full.started, 0)
end)

-- ---------------------------------------------------------------------------
-- Auctionator not ready yet
-- ---------------------------------------------------------------------------
test("if Auctionator has not built its scan frames yet it tries again shortly, then scans", function()
  local s = setup({ replicate = true, frames = false })
  s.open()
  s.env.C_Timer.flush(1)
  H.eq(s.full.started, 0)
  H.eq(s.A.AutoScan.last, "waiting")
  H.eq(#s.env.C_Timer.queue, 1, "another try is queued")
  s.env.Auctionator.State.FullScanFrameRef = s.full
  s.env.C_Timer.flush(1)
  H.eq(s.full.started, 1)
end)

test("it gives up after a few tries instead of waiting forever", function()
  local s = setup({ replicate = true, frames = false })
  s.open()
  local ran = s.env.C_Timer.flush()
  H.truthy(ran <= s.A.AutoScan.ATTEMPTS + 2, "stopped after " .. ran .. " timer runs")
  H.eq(#s.env.C_Timer.queue, 0)
  H.eq(s.A.AutoScan.last, "waiting")
end)

test("it stops retrying when the Auction House closes meanwhile", function()
  local s = setup({ replicate = true, frames = false })
  s.open()
  s.env.C_Timer.flush(1)
  s.close()
  s.env.C_Timer.flush()
  H.eq(s.full.started, 0)
  H.eq(#s.env.C_Timer.queue, 0)
end)

-- ---------------------------------------------------------------------------
-- Once per opening
-- ---------------------------------------------------------------------------
test("two open events for the same visit start one scan", function()
  local s = setup({ replicate = true })
  s.open()
  s.open()
  s.A.FireEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 21)
  s.env.C_Timer.flush()
  H.eq(s.full.started, 1)
end)

test("the interaction-manager event opens it too, but only for the Auction House", function()
  local s = setup({ replicate = true })
  s.A.FireEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 8)      -- a banker, not the Auction House
  s.env.C_Timer.flush()
  H.eq(s.full.started, 0)
  s.A.FireEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 21)
  s.env.C_Timer.flush()
  H.eq(s.full.started, 1)
end)

-- ---------------------------------------------------------------------------
-- Safety
-- ---------------------------------------------------------------------------
test("Auction House To Go never writes to Auctionator's settings", function()
  local s = setup({ replicate = true })
  s.open(); s.env.C_Timer.flush()
  s.A.Set("autoScan", false)
  s.A.Set("autoScan", true)
  H.eq(#s.sets, 0)
  H.eq(s.env.Auctionator.Config.Options.AUTOSCAN, nil, "and it never touches Auctionator's own autoscan option")
end)

test("a failing scan call or a broken frame does not break Auction House To Go", function()
  local s = setup({ replicate = true })
  function s.full:InitiateScan() error("boom") end
  s.open()
  H.nothrows(function() s.env.C_Timer.flush() end)
  H.eq(s.A.AutoScan.last, "failed")
  local t = setup({ replicate = true })
  function t.full:IsAutoscanReady() error("boom") end
  t.open()
  H.nothrows(function() t.env.C_Timer.flush() end)
  H.eq(t.A.AutoScan.last, "unsupported")
end)

test("a version of Auctionator without these scan frames is left alone", function()
  local s = setup({ replicate = true })
  s.env.Auctionator.State.FullScanFrameRef = { }       -- no methods
  s.open()
  H.nothrows(function() s.env.C_Timer.flush() end)
  H.eq(s.A.AutoScan.last, "unsupported")
end)

test("with Auctionator missing or oddly shaped nothing happens and nothing errors", function()
  local s = setup({ replicate = true })
  s.env.Auctionator.State = nil
  s.open()
  H.nothrows(function() s.env.C_Timer.flush() end)
  s.env.Auctionator = nil
  s.open()
  H.nothrows(function() s.env.C_Timer.flush() end)
  H.eq(s.full.started, 0)
end)

test("the scan request is made through Auctionator's own frame, not by calling the game directly", function()
  local s = setup({ replicate = true })
  local called = false
  s.env.C_AuctionHouse = { ReplicateItems = function() called = true end }
  s.open(); s.env.C_Timer.flush()
  H.falsy(called, "Auctionator's frame does the scan, with its progress bar and saving")
end)

-- ---------------------------------------------------------------------------
-- Telling the player and the debug report
-- ---------------------------------------------------------------------------
test("the debug report says whether auto-scan is on and whether Auctionator's frames were found", function()
  local s = setup({ replicate = true })
  local text = table.concat(s.A.Debug.Lines(), "\n")
  H.truthy(text:find("Auto-scan: on", 1, true), text)
  H.truthy(text:find("full scan", 1, true), text)
  s.A.Set("autoScan", false)
  H.truthy(table.concat(s.A.Debug.Lines(), "\n"):find("Auto-scan: off", 1, true))
  local t = setup({ frames = false })
  H.truthy(table.concat(t.A.Debug.Lines(), "\n"):find("not built yet", 1, true))
end)

-- ---------------------------------------------------------------------------
-- Reminding to scan when the prices are more than a day old
-- ---------------------------------------------------------------------------
local Fx = require("fixtures")
local DAY = 86400

-- Auctionator's newest scan was `age` seconds ago.
local function lastScanned(s, age)
  s.env.AUCTIONATOR_SAVEDVARS.TimeOfLastBrowseScan = Fx.NOW - age
  s.env.AUCTIONATOR_SAVEDVARS.TimeOfLastReplicateScan = nil
end

-- Auctionator has never scanned this realm: no scan times and no prices.
local function neverScanned(A, env)
  local realm = env.AUCTIONATOR_PRICE_DATABASE.TestRealm
  for k in pairs(realm) do realm[k] = nil end
  env.AUCTIONATOR_SAVEDVARS.TimeOfLastBrowseScan = nil
  env.AUCTIONATOR_SAVEDVARS.TimeOfLastReplicateScan = nil
  A.Controller.Reload()
  env.C_Timer.flush()
end

-- The reminder window, when it is on screen.
local function reminder(s)
  local dlg = s.A.UI.Widgets.confirmFrame
  return (dlg and dlg:IsShown()) and dlg or nil
end

local function printed(env)
  local lines = {}
  env.print = function(msg) lines[#lines + 1] = tostring(msg) end
  return function() return table.concat(lines, "\n") end
end

test("a day after the last scan, opening the Auction House offers to scan", function()
  local s = setup({ replicate = true })
  s.A.Set("autoScan", false)
  lastScanned(s, 2 * DAY + 3 * 3600)
  s.open()
  H.falsy(reminder(s), "not before Auctionator has set up its frames")
  s.env.C_Timer.flush()
  local dlg = reminder(s)
  H.truthy(dlg, "the reminder shows")
  local text = dlg.message:GetText()
  H.truthy(text:find("2d 3h ago", 1, true), text)
  H.eq(dlg.confirmButton.label:GetText(), "Scan Now")
  H.eq(dlg.cancelButton.label:GetText(), "Dismiss")
  H.eq(s.full.started, 0, "asking is not scanning")
end)

test("Scan Now presses Auctionator's Full Scan button", function()
  local s = setup({ replicate = true })
  s.full.ready = false              -- Auctionator's auto-scan interval says not yet, so the auto-scan held off
  lastScanned(s, 2 * DAY)
  s.open(); s.env.C_Timer.flush()
  H.eq(s.full.started, 0)
  reminder(s).confirmButton:Click()
  H.eq(s.full.started, 1, "the scan the Full Scan button starts")
  H.falsy(reminder(s))
end)

test("with Auctionator on its browse scan, Scan Now starts that one", function()
  local s = setup({ replicate = false })
  s.A.Set("autoScan", false)
  lastScanned(s, 2 * DAY)
  s.open(); s.env.C_Timer.flush()
  reminder(s).confirmButton:Click()
  H.eq(s.browse.started, 1)
  H.eq(s.full.started, 0)
end)

test("no reminder while the last scan is less than a day old", function()
  local s = setup({ replicate = true })
  s.A.Set("autoScan", false)
  lastScanned(s, DAY - 60)
  s.open(); s.env.C_Timer.flush()
  H.falsy(reminder(s))
end)

test("no reminder when the auto-scan has just started a scan", function()
  local s = setup({ replicate = true })
  lastScanned(s, 3 * DAY)
  s.open(); s.env.C_Timer.flush()
  H.eq(s.full.started, 1)
  H.falsy(reminder(s))
end)

test("no reminder when Auctionator's own auto-scan has just started one", function()
  local s = setup({ replicate = true })
  lastScanned(s, 3 * DAY)
  -- Auctionator's autoscan ran at 2s: its frame is no longer due, and its scan time is now
  s.A.env.C_Timer.After(0, function()
    s.full.ready = false
    s.env.AUCTIONATOR_SAVEDVARS.TimeOfLastReplicateScan = Fx.NOW
  end)
  s.open(); s.env.C_Timer.flush()
  H.eq(s.full.started, 0)
  H.falsy(reminder(s))
end)

test("Dismiss closes it, scans nothing, and it stays away for the rest of the session", function()
  local s = setup({ replicate = true })
  s.A.Set("autoScan", false)
  lastScanned(s, 2 * DAY)
  s.open(); s.env.C_Timer.flush()
  reminder(s).cancelButton:Click()
  H.falsy(reminder(s))
  H.eq(s.full.started, 0)
  s.close(); s.ah.shown = true
  s.open(); s.env.C_Timer.flush()
  H.falsy(reminder(s), "not again until the next login")
end)

test("closing the Auction House takes the reminder away without counting as Dismiss", function()
  local s = setup({ replicate = true })
  s.A.Set("autoScan", false)
  lastScanned(s, 2 * DAY)
  s.open(); s.env.C_Timer.flush()
  H.truthy(reminder(s))
  s.close()
  H.falsy(reminder(s), "no Scan Now for an Auction House that is not there")
  s.ah.shown = true
  s.open(); s.env.C_Timer.flush()
  H.truthy(reminder(s), "it asks again on the next visit")
end)

test("while the auto-scan is still waiting for Auctionator it does not remind; once it gives up, it does", function()
  local s = setup({ replicate = true, frames = false })
  lastScanned(s, 2 * DAY)
  s.open()
  s.env.C_Timer.flush(2)
  H.falsy(reminder(s), "still trying to start the scan itself")
  s.env.C_Timer.flush()
  H.truthy(reminder(s), "it could not, so it offers the button")
end)

test("if Auctionator's scan cannot be started, Scan Now says how to scan by hand", function()
  local s = setup({ replicate = true, frames = false })
  s.A.Set("autoScan", false)
  lastScanned(s, 2 * DAY)
  local chat = printed(s.env)
  s.open(); s.env.C_Timer.flush()
  H.nothrows(function() reminder(s).confirmButton:Click() end)
  H.truthy(chat():find("Full Scan", 1, true), chat())
end)

test("before Auctionator's first scan the reminder says there are no prices yet", function()
  local s = setup({ replicate = true })
  s.A.Set("autoScan", false)
  neverScanned(s.A, s.env)
  s.open(); s.env.C_Timer.flush()
  local dlg = reminder(s)
  H.truthy(dlg)
  H.truthy(dlg.message:GetText():find("has not scanned the Auction House", 1, true), dlg.message:GetText())
end)

-- ---------------------------------------------------------------------------
-- Before the first scan
-- ---------------------------------------------------------------------------
test("logging in before Auctionator has scanned says the Auction House needs a scan first", function()
  local A, env = Boot.boot()
  neverScanned(A, env)
  local chat = printed(env)
  A.Main.OnLogin(); env.C_Timer.flush()
  H.truthy(chat():find("has not scanned the Auction House", 1, true), chat())
end)

test("logging in with prices says nothing about scanning", function()
  local A, env = Boot.boot()
  local chat = printed(env)
  A.Main.OnLogin(); env.C_Timer.flush()
  H.falsy(chat():find("scanned", 1, true), chat())
end)

test("the Overview page leads with the need to scan while there are no prices", function()
  local A, env = Boot.boot()
  H.falsy(A.UI.Home.Lines()[1].text:find("has not scanned", 1, true), "the usual hint with prices")
  neverScanned(A, env)
  local first = A.UI.Home.Lines()[1].text
  H.truthy(first:find("has not scanned the Auction House", 1, true), first)
end)

-- ---------------------------------------------------------------------------
-- Review fixes: per-realm age, combat, other questions, Escape
-- ---------------------------------------------------------------------------
local Stub = require("ui_stub")

-- This realm's prices end on `day`: one item, priced that day only. Auctionator's scan times are left alone, as they are
-- shared by every realm on the account.
local function realmUpTo(A, env, day)
  local realm = env.AUCTIONATOR_PRICE_DATABASE.TestRealm
  for k in pairs(realm) do realm[k] = nil end
  local d = tostring(day)
  realm["12359"] = { m = 11000, h = { [d] = 11000 }, l = {}, a = { [d] = 5 } }
  A.Controller.Reload()
  env.C_Timer.flush()
end

test("on a realm Auctionator never scanned, the reminder says so even after a fresh scan on another realm", function()
  local s = setup({ replicate = true })
  s.A.Set("autoScan", false)
  local realm = s.env.AUCTIONATOR_PRICE_DATABASE.TestRealm
  for k in pairs(realm) do realm[k] = nil end
  s.A.Controller.Reload(); s.env.C_Timer.flush()
  lastScanned(s, 7200)                     -- the account-wide scan time: another realm, two hours ago
  s.open(); s.env.C_Timer.flush()
  local dlg = reminder(s)
  H.truthy(dlg, "no prices here, whatever the other realm did")
  H.truthy(dlg.message:GetText():find("has not scanned the Auction House on this realm", 1, true), dlg.message:GetText())
end)

test("the reminder goes by this realm's newest prices, not only the account-wide scan time", function()
  local s = setup({ replicate = true })
  s.A.Set("autoScan", false)
  realmUpTo(s.A, s.env, Fx.TODAY - 10)
  lastScanned(s, 7200)
  s.open(); s.env.C_Timer.flush()
  local dlg = reminder(s)
  H.truthy(dlg)
  -- day 995 ended 9 days and 12 hours before noon on day 1005
  H.truthy(dlg.message:GetText():find("9d 12h ago", 1, true), dlg.message:GetText())
end)

test("prices from yesterday evening are not called a day old", function()
  local s = setup({ replicate = true })
  s.A.Set("autoScan", false)
  realmUpTo(s.A, s.env, Fx.TODAY - 1)
  lastScanned(s, 20 * 3600)
  s.open(); s.env.C_Timer.flush()
  H.falsy(reminder(s))
end)

test("no reminder when Auctionator's own auto-scan started one this visit, even if this realm's prices are old", function()
  local s = setup({ replicate = true })
  realmUpTo(s.A, s.env, Fx.TODAY - 10)
  lastScanned(s, 3 * DAY)
  s.A.env.C_Timer.After(0, function()
    s.full.ready = false
    s.env.AUCTIONATOR_SAVEDVARS.TimeOfLastReplicateScan = Fx.NOW
  end)
  s.open(); s.env.C_Timer.flush()
  H.falsy(reminder(s))
end)

test("no reminder in combat", function()
  local s = setup({ replicate = true })
  s.A.Set("autoScan", false)
  lastScanned(s, 2 * DAY)
  s.env.InCombatLockdown = function() return true end
  s.open(); s.env.C_Timer.flush()
  H.falsy(reminder(s))
end)

test("the reminder never replaces a question already on screen", function()
  local s = setup({ replicate = true })
  s.A.Set("autoScan", false)
  lastScanned(s, 2 * DAY)
  local erased = 0
  s.A.UI.Widgets.Confirm({ title = "Erase?", message = "Gone for good.", onConfirm = function() erased = erased + 1 end })
  s.open(); s.env.C_Timer.flush()
  local dlg = s.A.UI.Widgets.confirmFrame
  H.truthy(dlg:IsShown())
  H.eq(dlg.title:GetText(), "Erase?", "the earlier question stays")
  dlg.confirmButton:Click()
  H.eq(erased, 1, "and its button still does what it said")
end)

test("closing the Auction House leaves a different question alone", function()
  local s = setup({ replicate = true })
  s.A.Set("autoScan", false)
  lastScanned(s, 2 * DAY)
  s.open(); s.env.C_Timer.flush()
  H.truthy(reminder(s))
  s.A.UI.Widgets.Confirm({ title = "Erase?", message = "Gone for good.", onConfirm = function() end })
  s.close()
  local dlg = s.A.UI.Widgets.confirmFrame
  H.truthy(dlg:IsShown(), "the other question is not the reminder")
  H.eq(dlg.title:GetText(), "Erase?")
end)

test("Escape counts as Dismiss", function()
  local s = setup({ replicate = true })
  s.A.Set("autoScan", false)
  lastScanned(s, 2 * DAY)
  s.open(); s.env.C_Timer.flush()
  Stub.fire(reminder(s), "OnKeyDown", "ESCAPE")
  H.falsy(reminder(s))
  H.eq(s.full.started, 0)
  s.close(); s.ah.shown = true
  s.open(); s.env.C_Timer.flush()
  H.falsy(reminder(s), "not again this session")
end)
