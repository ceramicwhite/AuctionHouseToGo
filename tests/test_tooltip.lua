local H = require("harness")
local Fx = require("fixtures")
local Boot = require("boot_ui")
local Stub = require("ui_stub")
local test = H.test

-- What an item tooltip says about selling: the Auction House pays the lowest price less its cut, a vendor pays in full, and the
-- one that pays more is marked. Core/Tooltip.lua, with the cut itself in Data/Fees.lua.

local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- Every line as "left | right" (plain text), with whether the line is marked as the better way.
local function rows(lines)
  local out = {}
  for _, l in ipairs(lines) do out[#out + 1] = { text = plain(l.left) .. (l.right and (" | " .. plain(l.right)) or ""), good = l.good and true or false } end
  return out
end

local function find(lines, needle)
  for _, r in ipairs(rows(lines)) do
    if r.text:find(needle, 1, true) then return r end
  end
end

local function fakeTooltip(owner)
  local t = { lines = {}, owner = owner }
  function t:GetOwner() return self.owner end
  function t:AddLine(text, r, g, b) self.lines[#self.lines + 1] = { left = plain(text), color = { r, g, b } } end
  function t:AddDoubleLine(l, r, lr, lg, lb, rr, rg, rb)
    self.lines[#self.lines + 1] = { left = plain(l), right = plain(r), leftColor = { lr, lg, lb }, rightColor = { rr, rg, rb } }
  end
  return t
end

-- ---------------------------------------------------------------------------
-- The cut
-- ---------------------------------------------------------------------------
local function fees(settings)
  local A = H.newA({ "Core/Init.lua", "Data/Fees.lua" }, Fx.env({}))
  A.db = A.InitDB({})
  for k, v in pairs(settings or {}) do A.db.settings[k] = v end
  return A.Fees
end

test("the Auction House keeps 5% to start with, and 15% when the player says it is a neutral one", function()
  H.eq(fees().Percent(), 5)
  H.eq(fees({ ahCut = 15 }).Percent(), 15)
  for _, bad in ipairs({ 0, 7, -5, 100, "15", 0 / 0, math.huge }) do
    H.eq(fees({ ahCut = bad }).Percent(), 5, "not a cut it can be: " .. tostring(bad))
  end
end)

test("what a sale pays is the price less the cut, rounded down, with no error from floating point", function()
  local F = fees()
  H.eq(F.Net(10000), 9500)
  H.eq(F.Net(11240), 10678)
  H.eq(F.Net(1), 0)
  H.eq(F.Net(0), 0)
  H.eq(F.Net(99), 94, "94.05 rounds down")
  H.eq(fees({ ahCut = 15 }).Net(10000), 8500)
  for price = 1, 2000 do
    local times = price * 95                       -- whole numbers: nothing to go wrong in the division below
    H.eq(F.Net(price), (times - times % 100) / 100, "price " .. price)
  end
  H.eq(F.Net(nil), nil)
  H.eq(F.Net(-3), nil)
  H.eq(F.Net("12"), nil)
  H.eq(F.Net(0 / 0), nil)
  H.eq(F.Net(math.huge), nil)
end)

-- ---------------------------------------------------------------------------
-- The lines
-- ---------------------------------------------------------------------------
-- Thorium Bar 12359: the lowest price is 1g 12s 40c, a vendor pays 4s.
local function world()
  local A = Boot.boot()
  A.db.settings.tooltips = true
  return A
end

test("the Auction House pays the lowest price less the cut, a vendor pays in full, and the better one is marked", function()
  local A = world()
  local lines = A.Tooltip.LinesFor(12359)
  local ah = find(lines, "Auction House, after the 5% cut")
  local vendor = find(lines, "Vendor")
  H.truthy(ah, "an Auction House line")
  H.truthy(vendor, "a vendor line")
  H.truthy(ah.text:find("1g 6s 78c", 1, true), ah.text)
  H.truthy(vendor.text:find("4s", 1, true), vendor.text)
  H.eq(ah.good, true, "11240 less 5% beats 400")
  H.eq(vendor.good, false)
  H.truthy(find(lines, "lowest price"), "the lowest price line is still there")
end)

test("a vendor can pay more than the Auction House", function()
  local A = world()
  A.Items.Ensure(12359).sell = 20000
  local lines = A.Tooltip.LinesFor(12359)
  H.eq(find(lines, "Vendor").good, true)
  H.eq(find(lines, "Auction House, after").good, false)
end)

test("nothing is marked when both pay the same, or when there is only one way", function()
  local A = world()
  A.Items.Ensure(12359).sell = 10678
  local lines = A.Tooltip.LinesFor(12359)
  H.eq(find(lines, "Vendor").good, false)
  H.eq(find(lines, "Auction House, after").good, false, "a tie is no better")
  A.Items.Ensure(12359).sell = 0
  lines = A.Tooltip.LinesFor(12359)
  H.eq(find(lines, "Vendor"), nil, "a vendor that does not buy it has no line")
  H.eq(find(lines, "Auction House, after").good, false, "nothing to compare it with")
end)

test("an item with only a vendor price still says what a vendor pays", function()
  local A = world()
  A.Controller.summaries[12359] = nil
  local lines = A.Tooltip.LinesFor(12359)
  H.truthy(find(lines, "Vendor"))
  H.eq(find(lines, "Auction House, after"), nil)
  H.eq(find(lines, "lowest price"), nil)
  H.eq(find(lines, "Vendor").good, false)
end)

test("a price that pays nothing after the cut is not a line, and a vendor price that is secret is not read", function()
  local A = world()
  A.Controller.summaries[12359].last = 1
  local lines = A.Tooltip.LinesFor(12359)
  H.eq(find(lines, "Auction House, after"), nil, "1 copper less its cut is nothing")
  H.truthy(find(lines, "Vendor"))
  A.env.issecretvalue = function(v) return v == 400 end
  H.eq(find(A.Tooltip.LinesFor(12359), "Vendor"), nil, "the vendor's price is secret")
end)

test("an item nobody knows has no lines at all", function()
  local A = world()
  H.eq(A.Tooltip.LinesFor(99999), {})
  H.eq(A.Tooltip.LinesFor(99999, 20), {})
end)

test("a stack is worth its count times each, and the line says how many", function()
  local A = world()
  local lines = A.Tooltip.LinesFor(12359, 20)
  local ah = find(lines, "Auction House, after the 5% cut")
  H.truthy(ah.text:find("x20", 1, true), ah.text)
  H.truthy(ah.text:find("21g 35s 60c", 1, true), "10678 x 20 = 213560: " .. ah.text)
  local vendor = find(lines, "Vendor")
  H.truthy(vendor.text:find("80s", 1, true), "400 x 20 = 8000: " .. vendor.text)
  local one = find(A.Tooltip.LinesFor(12359, 1), "Vendor")
  H.falsy(one.text:find("x1", 1, true), "no count shown for a single one")
end)

test("the cut in the line is the cut the player set", function()
  local A = world()
  A.db.settings.ahCut = 15
  local ah = find(A.Tooltip.LinesFor(12359), "Auction House, after the 15% cut")
  H.truthy(ah, "named")
  H.truthy(ah.text:find("95s 54c", 1, true), "11240 less 15% is 9554: " .. ah.text)
end)

test("each kind of line can be turned off on its own", function()
  local A = world()
  local function has(needle) return find(A.Tooltip.LinesFor(12359), needle) ~= nil end
  A.Inventory.EnsureChar({ name = "Thornwick", realm = "Whitemane" })
  A.Inventory.SetLocation("Thornwick-Whitemane", "bags", { [12359] = 6 }, 1)
  H.truthy(has("lowest price") and has("Vendor") and has("you own"), "all three to start with")
  A.db.settings.tooltipPrice = false
  H.falsy(has("lowest price"))
  H.truthy(has("Vendor") and has("you own"))
  A.db.settings.tooltipPrice = true
  A.db.settings.tooltipCashOut = false
  H.falsy(has("Vendor") or has("Auction House, after"))
  H.truthy(has("lowest price") and has("you own"))
  A.db.settings.tooltipCashOut = true
  A.db.settings.tooltipOwned = false
  H.falsy(has("you own") or has("Thornwick"))
  H.truthy(has("lowest price") and has("Vendor"))
end)

test("a saved file from before gets the new settings turned on, and the old one is kept", function()
  local A = Boot.boot({ raw = true })
  local db = A.InitDB({ version = 3, settings = { tooltips = true } })
  H.eq(db.settings.tooltips, true)
  H.eq(db.settings.tooltipPrice, true)
  H.eq(db.settings.tooltipCashOut, true)
  H.eq(db.settings.tooltipOwned, true)
  H.eq(db.settings.ahCut, 5)
end)

-- ---------------------------------------------------------------------------
-- On the tooltip
-- ---------------------------------------------------------------------------
local function hook(A)
  local captured
  A.env.Enum = { TooltipDataType = { Item = 0 }, BagIndex = {}, AuctionStatus = { Active = 0 } }
  A.env.TooltipDataProcessor = { AddTooltipPostCall = function(_, fn) captured = fn end }
  H.truthy(A.Tooltip.Install())
  return captured
end

local GREEN = { 0.37, 0.83, 0.37 }

test("the better way is drawn in green and the other is not", function()
  local A = world()
  local fn = hook(A)
  local tip = fakeTooltip()
  fn(tip, { id = 12359 })
  local ah, vendor
  for _, l in ipairs(tip.lines) do
    if l.left:find("Auction House, after", 1, true) then ah = l end
    if l.left:find("Vendor", 1, true) then vendor = l end
  end
  H.truthy(ah and vendor)
  H.near(ah.leftColor[2], GREEN[2], 0.01)
  H.near(ah.rightColor[2], GREEN[2], 0.01)
  H.near(ah.leftColor[1], GREEN[1], 0.01)
  H.truthy(vendor.leftColor[1] > 0.6 and vendor.leftColor[2] > 0.6, "not green: " .. table.concat(vendor.leftColor, ","))
end)

test("the count in a bag slot is the stack the tooltip is for", function()
  local A = world()
  local fn = hook(A)
  local function lineOf(tip) for _, l in ipairs(tip.lines) do if l.left:find("Vendor", 1, true) then return l end end end

  local tip = fakeTooltip({ count = 5 })
  fn(tip, { id = 12359 })
  H.truthy(lineOf(tip).left:find("x5", 1, true), lineOf(tip).left)
  H.truthy(lineOf(tip).right:find("20s", 1, true), "400 x 5")

  A.env.C_Container = { GetContainerItemInfo = function(bag, slot) if bag == 2 and slot == 7 then return { stackCount = 12 } end end }
  tip = fakeTooltip({ GetBagID = function() return 2 end, GetID = function() return 7 end })
  fn(tip, { id = 12359 })
  H.truthy(lineOf(tip).left:find("x12", 1, true), "from the bag slot: " .. lineOf(tip).left)

  for _, bad in ipairs({ 0, -4, 2.5, 0 / 0, math.huge, 100000, "7", true }) do
    tip = fakeTooltip({ count = bad })
    fn(tip, { id = 12359 })
    H.falsy(lineOf(tip).left:find(" x", 1, true), "a count that cannot be a stack is one item: " .. tostring(bad))
  end

  tip = fakeTooltip({ GetBagID = function() error("no such bag") end, GetID = function() return 1 end })
  H.nothrows(function() fn(tip, { id = 12359 }) end)
  H.truthy(lineOf(tip), "still says what it can")

  A.env.issecretvalue = function(v) return v == 9 end
  tip = fakeTooltip({ count = 9 })
  fn(tip, { id = 12359 })
  H.falsy(lineOf(tip).left:find(" x", 1, true), "a secret count is not read")
end)

-- ---------------------------------------------------------------------------
-- Options
-- ---------------------------------------------------------------------------
test("the options have a check for each kind of line and a choice for the cut", function()
  local A, env = Boot.boot()
  A.UI.Settings.Toggle()
  local S = A.UI.Settings
  for _, pair in ipairs({ { S.tooltipPriceCheck, "tooltipPrice" }, { S.tooltipCashOutCheck, "tooltipCashOut" }, { S.tooltipOwnedCheck, "tooltipOwned" } }) do
    local check, key = pair[1], pair[2]
    H.truthy(check, key .. " has a check")
    H.truthy(check.check:IsShown(), key .. " starts on")
    check:Click()
    H.eq(A.db.settings[key], false)
    check:Click()
    H.eq(A.db.settings[key], true)
  end
  H.truthy(S.cutCycle, "a choice for the cut")
  H.eq(A.db.settings.ahCut, 5)
  H.eq(S.cutCycle.value, 5)
  H.eq(S.cutCycle.label:GetText(), "Auction House cut: 5%", "short enough for the button")
  S.cutCycle:Click()
  H.eq(S.cutCycle.label:GetText(), "Auction House cut: 15% (neutral house)")
  H.eq(A.db.settings.ahCut, 15, "choosing it sets it")
  S.cutCycle:Click()
  H.eq(A.db.settings.ahCut, 5, "and it goes round")
  A.db.settings.ahCut = 15
  S.Toggle()
  S.Toggle()
  H.eq(S.cutCycle.value, 15, "shown as it is set")
  for _, pair in ipairs({ { S.tooltipPriceCheck, "tooltipPrice" }, { S.tooltipCashOutCheck, "tooltipCashOut" }, { S.tooltipOwnedCheck, "tooltipOwned" } }) do
    A.db.settings[pair[2]] = false
    S.Toggle()
    S.Toggle()
    H.falsy(pair[1].check:IsShown(), pair[2] .. " shown as it is set")
  end
end)

test("the options dialog still fits the screen with the new controls, and none overlap", function()
  local A, env = Boot.boot()
  A.UI.Settings.Toggle()
  local S = A.UI.Settings
  H.truthy(Stub.within(S.frame, env.UIParent))
  local controls = { S.minimapCheck, S.tooltipCheck, S.tooltipPriceCheck, S.tooltipCashOutCheck, S.tooltipOwnedCheck, S.cutCycle, S.fadeCheck, S.fadeSlider,
    S.rangeCycle, S.ledgerCycle, S.historyCycle, S.diagnosticsButton }
  for i, c in ipairs(controls) do
    H.truthy(Stub.within(c, S.frame), "control " .. i .. " inside the dialog")
    for j = i + 1, #controls do
      H.falsy(Stub.overlaps(c, controls[j]), "controls " .. i .. " and " .. j .. " overlap")
    end
  end
end)

test("the options dialog shrinks to fit a screen that is too short for it, and is full size otherwise", function()
  local A, env = Boot.boot()
  local S = A.UI.Settings
  S.Toggle()
  local scale
  S.frame.SetScale = function(_, v) scale = v end
  local function reopen(height)
    env.UIParent.__h = height
    S.Toggle()
    S.Toggle()
  end
  reopen(1080)
  H.eq(scale, 1)
  reopen(600)
  H.truthy(scale < 1 and scale >= 0.5, "shrunk: " .. tostring(scale))
  H.near(scale * S.frame:GetHeight(), 580, 1, "what is left fits within the screen")
  reopen(1080)
  H.eq(scale, 1, "and back")
end)

-- GetItemInfo's 11th return is what a vendor pays; the clients this addon targets keep the function in C_Item (the plain global is
-- gone from the newest, and Data/Items.lua already uses C_Item's).
local function oddThing(id) if id == 88888 then return "Odd Thing", "link", 1, 1, 1, "t", "s", 20, "", 1, 250 end end

test("an item this addon has not met still says what a vendor pays, without saving anything", function()
  local A = world()
  local known = A.env.C_Item.GetItemInfo
  A.env.C_Item.GetItemInfo = function(id)
    if id == 88888 then return oddThing(id) end
    return known(id)
  end
  H.eq(A.env.GetItemInfo, nil, "a client with no global GetItemInfo")
  local lines = A.Tooltip.LinesFor(88888)
  H.truthy(find(lines, "Vendor"), "asked the game")
  H.truthy(find(lines, "Vendor").text:find("2s 50c", 1, true), find(lines, "Vendor").text)
  H.eq(A.Items.Get(88888), nil, "and kept nothing of it")
  H.eq(A.db.items[88888], nil)
  A.env.C_Item.GetItemInfo = function() error("the item API is down") end
  H.eq(A.Tooltip.LinesFor(88888), {}, "an API that fails is no vendor price")
  A.env.C_Item.GetItemInfo = function() return "x", "l", 1, 1, 1, "t", "s", 20, "", 1, "free" end
  H.eq(A.Tooltip.LinesFor(88888), {}, "nor is a price that is not a number")
end)

test("a client that still has only the global GetItemInfo is asked that", function()
  local A = world()
  A.env.C_Item = nil
  A.env.GetItemInfo = oddThing
  local lines = A.Tooltip.LinesFor(88888)
  H.truthy(find(lines, "Vendor") and find(lines, "Vendor").text:find("2s 50c", 1, true), "asked the global")
  A.env.GetItemInfo = function() error("the item API is down") end
  H.eq(A.Tooltip.LinesFor(88888), {})
  A.env.GetItemInfo = nil
  H.eq(A.Tooltip.LinesFor(88888), {}, "and a client with neither says nothing rather than failing")
end)

test("a vendor price that is a secret value is not used", function()
  local A = world()
  A.Items.Ensure(12359).sell = 777
  A.env.issecretvalue = function(v) return v == 777 end
  H.eq(find(A.Tooltip.LinesFor(12359), "Vendor"), nil)
  H.truthy(find(A.Tooltip.LinesFor(12359), "Auction House, after"), "the rest still shows")
end)

-- ---------------------------------------------------------------------------
-- A stack
-- ---------------------------------------------------------------------------
test("the cut comes off the whole stack's price, as the game takes it, not off each one", function()
  local A = world()
  A.Controller.summaries[12359].last = 5                  -- 5 copper each
  A.Items.Ensure(12359).sell = 4
  local lines = A.Tooltip.LinesFor(12359, 20)
  local ah, vendor = find(lines, "Auction House, after"), find(lines, "Vendor")
  H.truthy(ah.text:find("95c", 1, true), "100 copper less 5%: " .. ah.text)
  H.truthy(vendor.text:find("80c", 1, true), vendor.text)
  H.eq(ah.good, true, "95 beats 80, though per item the two look equal")
  H.eq(vendor.good, false)
  A.Controller.summaries[12359].last = 1
  H.eq(find(A.Tooltip.LinesFor(12359, 1), "Auction House, after"), nil, "one at a copper pays nothing after the cut, so no line")
  lines = A.Tooltip.LinesFor(12359, 20)
  H.truthy(find(lines, "Auction House, after").text:find("19c", 1, true), "but twenty at a copper each pay 19")
end)

test("the amount of the better way is drawn in the same green as its label", function()
  local A = world()
  local lines = A.Tooltip.LinesFor(12359)
  local ah, vendor
  for _, l in ipairs(lines) do
    if l.left:find("Auction House, after", 1, true) then ah = l end
    if l.left == "Vendor" then vendor = l end
  end
  H.truthy(ah.good and not vendor.good)
  H.falsy(ah.right:find("|c", 1, true), "no coin colours in it, which would override the green: " .. ah.right)
  H.truthy(vendor.right:find("|c", 1, true), "the other keeps its gold, silver and copper")
end)
