local H = require("harness")
local Boot = require("boot_ui")
local Fx = require("fixtures")
local test = H.test

-- The message about new deals (UI/DealToast.lua): put up when a scan finds deals (Data/Deals.lua fires DEALS_FOUND), made of the same
-- piece as the price alerts' message (UI/AlertToast.lua, tested in test_alerts_ui.lua), and below it when both are up.

Boot.ITEMS[30001] = { name = "Pricey Flip", quality = 3, class = 7, sub = 7, sell = 0 }
Boot.ITEMS[30004] = { name = "Vendor Pearl", quality = 2, class = 7, sub = 7, sell = 4000 }

local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- The game, started; the message's own timer (what takes it down) is kept apart in env.heldTimers, so a flush after a scan does not take
-- down what the scan showed.
local function world()
  local A, env = Boot.boot()
  env.C_Timer.queue = {}
  local timer, held = env.C_Timer, {}
  local after = timer.After
  timer.After = function(sec, fn)
    if sec == A.UI.DealToast.DURATION or sec == A.UI.AlertToast.DURATION then held[#held + 1] = { sec = sec, fn = fn } else after(sec, fn) end
  end
  env.heldTimers = held
  return A, env
end

local FLIP = { id = 30001, kind = "flip", price = 70000, worth = 100000, profit = 25000, margin = 25000 / 70000, units = 4, total = 100000 }
local VENDOR = { id = 30004, kind = "vendor", price = 3000, worth = 4000, profit = 1000, margin = 1000 / 3000, units = 60, total = 60000 }
local RARE = { id = 12363, kind = "rare", price = 450000, worth = 600000, profit = 120000, margin = 120000 / 450000, total = 120000 }

test("the deal message is part of the addon, and its window is not made until there is a deal", function()
  local A, env, leaks = Boot.boot()
  for _, name in ipairs(leaks) do H.falsy(name:find("Deal"), "no globals at load: " .. name) end
  H.truthy(A.UI.DealToast)
  H.eq(A.UI.DealToast.frame, nil)
  H.eq(A.UI.DealToast.NAME, "AuctionHouseToGoDealToast")
  H.truthy(A.UI.DealToast.NAME ~= A.UI.AlertToast.NAME, "a window of its own")
end)

test("deals found are put up with the item, what it costs and what the deal is worth", function()
  local A = world()
  A.Bus.Fire("DEALS_FOUND", { FLIP, VENDOR })
  local f = A.UI.DealToast.frame
  H.truthy(f and f:IsShown())
  H.eq(plain(f.title:GetText()), "2 deals found")
  H.eq(plain(f.rows[1].name:GetText()), "Pricey Flip")
  H.eq(plain(f.rows[1].price:GetText()), plain(A.Format.Money(70000)), "what it costs")
  H.eq(plain(f.rows[1].phrase:GetText()), "Flip: 10g profit on 4 (" .. plain(A.Format.Percent(25000 / 70000)) .. ")")
  H.eq(plain(f.rows[2].name:GetText()), "Vendor Pearl")
  H.eq(plain(f.rows[2].phrase:GetText()), "Vendor: 6g profit on 60 (" .. plain(A.Format.Percent(1000 / 3000)) .. ")")
  H.falsy(f.rows[3]:IsShown(), "no more rows than deals")
  A.Bus.Fire("DEALS_FOUND", { RARE })
  H.eq(plain(f.title:GetText()), "Deal found", "one is one")
  H.eq(plain(f.rows[1].phrase:GetText()), "Rare: 12g profit (" .. plain(A.Format.Percent(120000 / 450000)) .. ")", "with no count at the price, no count is said")
  H.falsy(f.rows[2]:IsShown(), "the other row is put away")
end)

test("a long list shows the first few and counts the rest", function()
  local A = world()
  local list = {}
  for i = 1, A.UI.DealToast.MAX_ROWS + 3 do list[i] = FLIP end
  A.Bus.Fire("DEALS_FOUND", list)
  local f = A.UI.DealToast.frame
  for i = 1, A.UI.DealToast.MAX_ROWS do H.truthy(f.rows[i]:IsShown(), "row " .. i) end
  H.eq(plain(f.more:GetText()), "and 3 more")
  H.truthy(f.more:IsShown())
  H.eq(plain(f.title:GetText()), (A.UI.DealToast.MAX_ROWS + 3) .. " deals found")
  A.Bus.Fire("DEALS_FOUND", { FLIP })
  H.falsy(f.more:IsShown())
end)

test("it goes away by itself, and a newer message is not taken down by an older one's timer", function()
  local A, env = world()
  A.Bus.Fire("DEALS_FOUND", { FLIP })
  local first = env.heldTimers[1]
  H.eq(A.UI.DealToast.DURATION, 15, "fifteen seconds: there is more to read in it")
  H.eq(first.sec, A.UI.DealToast.DURATION)
  A.Bus.Fire("DEALS_FOUND", { VENDOR })
  first.fn()
  H.truthy(A.UI.DealToast.frame:IsShown(), "the newer message stays")
  env.heldTimers[2].fn()
  H.falsy(A.UI.DealToast.frame:IsShown(), "and goes with its own timer")
end)

test("a click on a deal opens the item on the Deal Finder page, a right click puts the message away", function()
  local A, env = world()
  A.Bus.Fire("DEALS_FOUND", { FLIP })
  local f = A.UI.DealToast.frame
  f.rows[1]:GetScript("OnClick")(f.rows[1], "LeftButton")
  H.eq(A.Controller.state.selected, 30001, "the item is open in the window")
  H.truthy(A.UI.Window.Get():IsShown())
  H.eq(A.UI.Window.mode, "finder", "among the deals, where it was found")
  H.truthy(f:IsShown(), "and the message stays")
  f.rows[1]:GetScript("OnClick")(f.rows[1], "RightButton")
  H.falsy(f:IsShown())
  A.Bus.Fire("DEALS_FOUND", { FLIP })
  f.close:GetScript("OnClick")(f.close)
  H.falsy(f:IsShown(), "so does the close button")
  H.nothrows(function() A.UI.DealToast.Hide() end)
end)

test("a click on a deal with the window already open on another page brings the Deal Finder page up", function()
  local A, env = world()
  A.UI.Window.Show("top")
  H.eq(A.UI.Window.mode, "top")
  A.Bus.Fire("DEALS_FOUND", { FLIP })
  local f = A.UI.DealToast.frame
  f.rows[1]:GetScript("OnClick")(f.rows[1], "LeftButton")
  H.eq(A.UI.Window.mode, "finder")
  H.eq(A.Controller.state.selected, 30001)
end)

test("a click on a price alert still opens the item where the window was, not on the Deal Finder page", function()
  local A, env = world()
  A.UI.Window.Show("top")
  A.UI.AlertToast.Show({ { id = 30001, side = "below", price = 10900, limit = 11000 } })
  local f = A.UI.AlertToast.frame
  f.rows[1]:GetScript("OnClick")(f.rows[1], "LeftButton")
  H.eq(A.UI.Window.mode, "top", "an alert is not about a deal")
  H.eq(A.Controller.state.selected, 30001)
end)

test("with the game's Auction House open a click on a deal opens the item in its panel, as an alert's does", function()
  local A, env = world()
  local shown
  A.UI.AHPanel.Show = function(id) shown = id end
  env.AuctionHouseFrame = { IsShown = function() return true end }
  A.Bus.Fire("DEALS_FOUND", { FLIP })
  local f = A.UI.DealToast.frame
  f.rows[1]:GetScript("OnClick")(f.rows[1], "LeftButton")
  H.eq(shown, 30001)
  H.falsy(A.UI.Window.Get():IsShown(), "the window is not opened over the Auction House")
end)

test("the message about deals is the price alerts' under it when both are up, and at the top when it is alone", function()
  local A, env = world()
  A.Bus.Fire("DEALS_FOUND", { FLIP })
  local alone = A.UI.DealToast.frame
  local point, relative, relPoint, x, y = alone:GetPoint()
  H.eq({ point, relative, relPoint, x, y }, { "TOP", env.UIParent, "TOP", 0, -140 })
  A.UI.AlertToast.Show({ { id = 12359, side = "below", price = 10900, limit = 11000 } })
  A.Bus.Fire("DEALS_FOUND", { FLIP })
  point, relative, relPoint, x, y = alone:GetPoint()
  H.eq(point, "TOP")
  H.eq(relative, A.UI.AlertToast.frame, "hung from the alert message")
  H.eq(relPoint, "BOTTOM")
  H.truthy(y < 0, "with a gap")
  A.UI.AlertToast.Hide()
  A.Bus.Fire("DEALS_FOUND", { FLIP })
  H.eq(select(2, alone:GetPoint()), env.UIParent, "back at the top when the alert is gone")
end)

test("nothing that is not a list of deals puts up a message", function()
  local A = world()
  H.nothrows(function()
    A.Bus.Fire("DEALS_FOUND", nil)
    A.Bus.Fire("DEALS_FOUND", {})
    A.Bus.Fire("DEALS_FOUND", "deals")
  end)
  H.eq(A.UI.DealToast.frame, nil)
end)

-- ---------------------------------------------------------------------------
-- From a scan to the screen
-- ---------------------------------------------------------------------------
test("a scan that finds a deal puts up the message, and the option takes it away", function()
  local A, env = world()
  local realm = env.AUCTIONATOR_PRICE_DATABASE.TestRealm
  local TEN_GOLD = { 100000, 101000, 99000, 100500, 99500, 101000, 100000 }
  Boot.put(realm, 30001, Boot.withLast(TEN_GOLD, 100000), 30)
  A.Controller.Reload()
  env.C_Timer.flush()
  H.eq(A.UI.DealToast.frame, nil, "nothing at login")

  Boot.put(realm, 30001, Boot.withLast(TEN_GOLD, 70000), 30)
  Boot.scan(A, env, { ["30001"] = { { price = 70000, available = 4 } } })
  env.AUCTIONATOR_SAVEDVARS.TimeOfLastBrowseScan = Fx.NOW - 60
  A.Controller.CheckForNewData()
  env.C_Timer.flush()
  local f = A.UI.DealToast.frame
  H.truthy(f and f:IsShown(), "the scan found Pricey Flip: 25,000 on each of 4")
  H.eq(plain(f.rows[1].name:GetText()), "Pricey Flip")

  f:Hide()
  A.Set("dealAlerts", false)
  Boot.put(realm, 30001, Boot.withLast(TEN_GOLD, 100000), 30)
  env.AUCTIONATOR_SAVEDVARS.TimeOfLastBrowseScan = Fx.NOW - 30
  A.Controller.CheckForNewData()
  env.C_Timer.flush()
  Boot.put(realm, 30001, Boot.withLast(TEN_GOLD, 70000), 30)
  Boot.scan(A, env, { ["30001"] = { { price = 70000, available = 4 } } })
  env.AUCTIONATOR_SAVEDVARS.TimeOfLastBrowseScan = Fx.NOW - 10
  A.Controller.CheckForNewData()
  env.C_Timer.flush()
  H.falsy(f:IsShown(), "with the option off it is not shown")
end)
