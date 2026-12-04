local H = require("harness")
local Boot = require("boot_ui")
local test = H.test

-- The deal finder on the Overview (Core/Overview.lua, section "finder"): the deals of Data/Deals.lua as a table, most profit first, with
-- filters for the kind of deal, the margin and how many sell a day.

Boot.ITEMS[30001] = { name = "Pricey Flip", quality = 3, class = 7, sub = 7, sell = 0 }
Boot.ITEMS[30002] = { name = "Vendor Pearl", quality = 2, class = 7, sub = 7, sell = 4000 }
Boot.ITEMS[30003] = { name = "Lost Sigil", quality = 4, class = 7, sub = 7, sell = 0 }

local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

local function ids(rows)
  local out = {}
  for i, r in ipairs(rows) do out[i] = r.id end
  return out
end

local function row(rows, id)
  for _, r in ipairs(rows) do if r.id == id then return r end end
end

local function column(A, colKey)
  for _, col in ipairs(A.Overview.Section("finder").columns) do
    if col.key == colKey then return col end
  end
end

-- The rich market of the other Overview tests (two flips in it: Bargain Herb at 600 and Falling Cloth at 700, each against a usual
-- 1,000), and three more: Pricey Flip (a flip of 25,000 each), Vendor Pearl (3,000 for what a vendor pays 4,000) and Lost Sigil (a rare).
local function market()
  local A, env = Boot.rich()
  local realm = env.AUCTIONATOR_PRICE_DATABASE.TestRealm
  Boot.put(realm, 30001, Boot.withLast({ 100000, 101000, 99000, 100500, 99500, 101000, 100000 }, 70000), 30)
  Boot.put(realm, 30002, { 3000 }, 30)
  Boot.put(realm, 30003, { 600000, 600000, 600000, 600000 }, 2, 450000)
  A.Controller.Reload()
  env.C_Timer.flush()
  A.Overview.Invalidate()
  return A, env
end

test("the deal finder is a section of its own page, not one of the eight on the overview", function()
  local A = Boot.rich()
  local keys = {}
  for _, def in ipairs(A.Overview.Sections()) do keys[#keys + 1] = def.key end
  H.eq(keys, { "watchlist", "alerts", "movers", "deals", "newfinds", "activity", "inventory", "shopping" })
  local def = A.Overview.Section("finder")
  H.eq(def.page, "finder")
  H.eq(def.title, "Deal finder")
  H.eq({ A.Overview.GetSort("finder") }, { "total", false }, "the most profit first")
  H.truthy(def.empty:find("deal", 1, true))
end)

test("it lists every deal, the most profit in all first, with what each is", function()
  local A = market()
  local rows = A.Overview.View("finder")
  H.eq(ids(rows), { 30003, 30001, 30002, 20004, 20003 }, "Lost Sigil, Pricey Flip, Vendor Pearl, Bargain Herb, Falling Cloth")
  local sigil = row(rows, 30003)
  H.eq(sigil.kind, "rare")
  H.eq(sigil.price, 450000)
  H.eq(sigil.worth, 600000)
  H.eq(sigil.profit, 570000 - 450000)
  local flip = row(rows, 30001)
  H.eq({ flip.kind, flip.price, flip.worth, flip.profit }, { "flip", 70000, 100000, 25000 })
  local vendor = row(rows, 30002)
  H.eq({ vendor.kind, vendor.price, vendor.worth, vendor.profit }, { "vendor", 3000, 4000, 1000 })
  H.eq(row(rows, 20004).kind, "flip", "Bargain Herb")
  H.eq(row(rows, 20004).profit, 350)
  H.eq(row(rows, 12359), nil, "Thorium Bar is at its price")
  H.eq(row(rows, 20002), nil, "Thin Spike is over its price")
end)

test("each column shows its figure, and a blank where it is not known", function()
  local A = market()
  local flip = row(A.Overview.View("finder"), 30001)
  H.eq(plain(column(A, "kind").text(flip)), "Flip")
  H.eq(plain(column(A, "kind").text(row(A.Overview.View("finder"), 30002))), "Vendor")
  H.eq(plain(column(A, "kind").text(row(A.Overview.View("finder"), 30003))), "Rare")
  H.eq(plain(column(A, "price").text(flip)), plain(A.Format.Money(70000, { short = true })))
  H.eq(plain(column(A, "worth").text(flip)), plain(A.Format.Money(100000, { short = true })))
  H.eq(plain(column(A, "profit").text(flip)), plain(A.Format.Money(25000, { short = true })))
  H.eq(plain(column(A, "margin").text(flip)), plain(A.Format.Percent(25000 / 70000)))
  H.eq(plain(column(A, "units").text(flip)), "—", "how many are at that price is not known without a scan")
  H.eq(plain(column(A, "total").text(flip)), plain(A.Format.Money(25000, { short = true })), "so the total is for one")
  H.eq(plain(column(A, "rate").text(flip)), "—", "and how many sell a day is not known yet")
  for _, key in ipairs({ "kind", "price", "worth", "profit", "margin", "total" }) do
    H.eq(type(column(A, key).value(flip)), "number", key .. " sorts by a number")
  end
  H.eq(column(A, "units").value(flip), nil, "an unknown count sorts last")
  H.eq(column(A, "rate").value(flip), nil)
end)

test("units come from the scan that set the price, and the total is the profit on all of them", function()
  local A, env = market()
  Boot.scan(A, env, { ["30001"] = { { price = 70000, available = 4 }, { price = 80000, available = 9 } } })
  local flip = row(A.Overview.View("finder"), 30001)
  H.eq(flip.units, 4)
  H.eq(flip.total, 100000)
  H.eq(plain(column(A, "units").text(flip)), "4")
  H.eq(A.Overview.View("finder")[1].id, 30003, "Lost Sigil is still first: 120,000 for one")
  H.eq(A.Overview.View("finder")[2].id, 30001)
end)

test("how many sell a day is shown for the flips that have a figure", function()
  local A, env = market()
  A.Sold.ForItem = function(id) if id == 20004 then return 6.34 elseif id == 20003 then return 0.4 elseif id == 30001 then return 12 end end
  A.Overview.Invalidate("finder")
  local rows = A.Overview.View("finder")
  H.eq(plain(column(A, "rate").text(row(rows, 20004))), "6.3")
  H.eq(plain(column(A, "rate").text(row(rows, 20003))), "0.4")
  H.eq(plain(column(A, "rate").text(row(rows, 30001))), "12")
  H.eq(plain(column(A, "rate").text(row(rows, 30002))), "—")
end)

test("the filters narrow the list: the kind of deal, the margin, and how many sell a day", function()
  local A = market()
  A.Sold.ForItem = function(id) if id == 20004 then return 6 elseif id == 20003 then return 0.5 elseif id == 30001 then return 2 end end
  A.Overview.Invalidate("finder")
  local Ov = A.Overview
  local function shown() return ids(Ov.View("finder", { expanded = true })) end
  H.eq(#shown(), 5)

  Ov.SetFilter("finder", "kind", "flip")
  H.eq(shown(), { 30001, 20004, 20003 })
  Ov.SetFilter("finder", "kind", "vendor")
  H.eq(shown(), { 30002 })
  Ov.SetFilter("finder", "kind", "rare")
  H.eq(shown(), { 30003 })
  Ov.SetFilter("finder", "kind", nil)

  Ov.SetFilter("finder", "margin", 0.5)
  H.eq(shown(), { 20004 }, "only Bargain Herb pays 50% (350 on 600): Pricey Flip pays 36%, Vendor Pearl 33%, Falling Cloth 36%")
  Ov.SetFilter("finder", "margin", 0.3)
  H.eq(shown(), { 30001, 30002, 20004, 20003 }, "Lost Sigil pays 27% (120,000 on 450,000)")
  Ov.SetFilter("finder", "margin", nil)

  Ov.SetFilter("finder", "rate", 1)
  H.eq(shown(), { 30003, 30001, 30002, 20004 }, "Falling Cloth sells half a day, which is under 1: a vendor deal and a rare are not asked how many sell")
  Ov.SetFilter("finder", "rate", 5)
  H.eq(shown(), { 30003, 30002, 20004 }, "Pricey Flip sells 2 a day, under 5")
  Ov.SetFilter("finder", "rate", nil)
  H.eq(#shown(), 5)
end)

test("a flip with no figure for how many sell is not kept by a filter that asks for some", function()
  local A = market()
  A.Overview.SetFilter("finder", "rate", 1)
  local kinds = {}
  for _, r in ipairs(A.Overview.View("finder", { expanded = true })) do kinds[r.id] = r.kind end
  H.eq(kinds, { [30003] = "rare", [30002] = "vendor" }, "the flips have no figure")
end)

test("the compact table keeps to the top of the same order and ignores the filters", function()
  local A = market()
  A.Overview.SetFilter("finder", "kind", "vendor")
  local rows, total = A.Overview.Compact("finder")
  H.eq(total, 5, "the filters belong to the full list")
  H.eq(ids(rows), { 30003, 30001, 30002, 20004, 20003 })
end)

test("the cut the player chose is in the profit, and the list follows the choice", function()
  local A = market()
  H.eq(row(A.Overview.View("finder"), 20004).profit, 350)
  A.Set("ahCut", 15)
  local herb = row(A.Overview.View("finder"), 20004)
  H.eq(herb.profit, 250, "850 after a 15% cut, less 600")
  H.eq(row(A.Overview.View("finder"), 30001).profit, 15000)
  A.Set("ahCut", 5)
  H.eq(row(A.Overview.View("finder"), 20004).profit, 350)
  H.eq(A.Overview.Lead("finder")[1]:find("5%", 1, true) ~= nil, true, "and the section says which cut it counts")
  A.Set("ahCut", 15)
  H.eq(A.Overview.Lead("finder")[1]:find("15%", 1, true) ~= nil, true)
end)

test("what a scan found about the market, and what sold, bring the list up to date", function()
  local A, env = market()
  local first = A.Overview.Rows("finder")
  H.eq(A.Overview.Rows("finder"), first, "built once")
  Boot.scan(A, env, { ["30001"] = { { price = 70000, available = 3 } } })
  H.truthy(A.Overview.Rows("finder") ~= first, "the counts at the lowest price have changed")
  local second = A.Overview.Rows("finder")
  A.Bus.Fire("SOLD_UPDATED")
  H.truthy(A.Overview.Rows("finder") ~= second, "so have the numbers sold")
end)

test("each row says what the deal is in its tooltip", function()
  local A = market()
  local def = A.Overview.Section("finder")
  local rows = A.Overview.View("finder")
  local flip = table.concat(def.tip(row(rows, 30001)), "\n")
  H.truthy(flip:find("Usually 10g", 1, true), flip)
  H.truthy(flip:find("5% cut", 1, true), flip)
  H.truthy(flip:find("2g 50s", 1, true), flip)
  local vendor = table.concat(def.tip(row(rows, 30002)), "\n")
  H.truthy(vendor:find("vendor", 1, true), vendor)
  H.truthy(vendor:find("no cut", 1, true), vendor)
  local rare = table.concat(def.tip(row(rows, 30003)), "\n")
  H.truthy(rare:find("seldom", 1, true), rare)
end)

-- ---------------------------------------------------------------------------
-- The edges of the filters, the figures in a tooltip, and what keeps the list up to date
-- ---------------------------------------------------------------------------
local function filter(A, key)
  for _, f in ipairs(A.Overview.Section("finder").filters) do
    if f.key == key then return f end
  end
end

test("each filter keeps a row that is exactly at its figure", function()
  local A = Boot.rich()
  local margin, rate, conf, kind = filter(A, "margin"), filter(A, "rate"), filter(A, "minConf"), filter(A, "kind")
  H.truthy(margin.test({ margin = 0.5 }, 0.5), "50% is 50%+")
  H.falsy(margin.test({ margin = 0.4999 }, 0.5))
  H.truthy(rate.test({ kind = "flip", rate = 5 }, 5), "5 a day is 5+")
  H.falsy(rate.test({ kind = "flip", rate = 4.9 }, 5))
  H.falsy(rate.test({ kind = "flip" }, 1), "a flip with no figure")
  H.truthy(rate.test({ kind = "rare" }, 20) and rate.test({ kind = "vendor", rate = 0 }, 20), "a rare and a vendor deal are not asked")
  H.truthy(conf.test({ conf = { score = 60 } }, 60), "60 is 60+")
  H.falsy(conf.test({ conf = { score = 59 } }, 60))
  H.truthy(conf.test({}, 80), "a vendor deal has no score and stays")
  H.truthy(kind.test({ kind = "rare" }, "rare"))
  H.falsy(kind.test({ kind = "flip" }, "rare"))
end)

test("a rate of ten a day is shown as 10, and under ten to a place", function()
  local A, env = market()
  A.Sold.ForItem = function(id) if id == 30001 then return 10 elseif id == 20004 then return 9.95 end end
  A.Overview.Invalidate("finder")
  local rows = A.Overview.View("finder")
  H.eq(plain(column(A, "rate").text(row(rows, 30001))), "10")
  H.eq(plain(column(A, "rate").text(row(rows, 20004))), "9.9", "9.95 to one place")
end)

test("a section with no deals has no line about the cut", function()
  local A = Boot.boot({ noReload = true })
  H.eq(#A.Overview.View("finder"), 0)
  H.eq(A.Overview.Lead("finder"), {})
  local B = market()
  H.eq(#B.Overview.Lead("finder"), 1)
end)

test("a new count of what is at the lowest price brings the list up to date", function()
  local A = market()
  local first = A.Overview.Rows("finder")
  H.eq(A.Overview.Rows("finder"), first)
  A.Bus.Fire("DEPTH_UPDATED")
  H.truthy(A.Overview.Rows("finder") ~= first)
end)

test("the tooltip gives what a flip is resold for after the cut, how many are at the price and how many sell a day", function()
  local A, env = market()
  Boot.scan(A, env, { ["30001"] = { { price = 70000, available = 4 } } })
  A.Sold.ForItem = function(id) if id == 30001 then return 6.34 end end
  A.Overview.Invalidate("finder")
  local def = A.Overview.Section("finder")
  local rows = A.Overview.View("finder")
  local flip = table.concat(def.tip(row(rows, 30001)), "\n")
  H.truthy(flip:find("9g 50s after the 5% cut", 1, true), flip)
  H.truthy(flip:find("Paying 7g earns 2g 50s each, 10g on the 4 at that price", 1, true), flip)
  H.truthy(flip:find("About 6.3 sell a day.", 1, true), flip)
  local rare = table.concat(def.tip(row(rows, 30003)), "\n")
  H.falsy(rare:find("sell a day", 1, true), "a rare is not asked how many sell: " .. rare)
  H.truthy(rare:find("Usually 60g", 1, true), rare)
  local vendor = table.concat(def.tip(row(rows, 30002)), "\n")
  H.falsy(vendor:find("sell a day", 1, true), vendor)
end)
