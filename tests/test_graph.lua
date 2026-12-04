local H = require("harness")
local test = H.test

local function load()
  local A = H.newA({ "Core/Init.lua", "Core/Format.lua" }, { date = function(fmt, t) return os.date("!" .. fmt, t) end })
  -- Graph.lua needs the UI namespace; its pure Layout does not touch widgets.
  A.UI = { Theme = { color = setmetatable({}, { __index = function() return { 1, 1, 1, 1 } end }), hex = {} } }
  local f = assert(loadfile(H.addonDir .. "/UI/Graph.lua"))
  H.graphLoader = f
  local ok, err = pcall(f, "AuctionHouseToGo", A)
  if not ok then error(err) end
  return A.UI.Graph, A
end

local function day(d, low, high, qty) return { day = d, low = low, high = high or low, qty = qty } end
local THREE = { day(1000, 100, 120, 10), day(1001, 90, 90, 40), day(1002, 110, 130, 20) }

test("Layout places points across the width and scales prices to the height", function()
  local G = load()
  local L = G.Layout(THREE, { range = 0 }, 300, 100)
  H.eq(#L.points, 3)
  H.near(L.points[1].x, G.PAD)
  H.near(L.points[2].x, 150)
  H.near(L.points[3].x, 300 - G.PAD)
  H.truthy(L.yMin <= 90 and L.yMax >= 130)
  H.truthy(L.points[2].yLow < L.points[1].yLow and L.points[1].yLow < L.points[3].yLow, "lower price, lower point")
  for _, p in ipairs(L.points) do
    H.truthy(p.yLow >= 0 and p.yHigh <= 100 and p.yLow <= p.yHigh, "inside the plot")
  end
  H.eq({ L.points[1].low, L.points[1].high, L.points[1].qty, L.points[1].day }, { 100, 120, 10, 1000 })
end)

test("Layout scales quantity bars to the busiest day and gives missing quantities no bar", function()
  local G = load()
  local L = G.Layout({ day(1, 10, 10, 50), day(2, 10, 10, 25), day(3, 10, 10, nil) }, { range = 0 }, 300, 100)
  H.near(L.points[1].yQty, G.BAR_FRACTION * 100)
  H.near(L.points[2].yQty, G.BAR_FRACTION * 100 / 2)
  H.eq(L.points[3].yQty, 0)
  H.truthy(L.barWidth > 0)
end)

test("a single day is centered and flat prices do not divide by zero", function()
  local G = load()
  local L = G.Layout({ day(1005, 1500000, 1500000, 2) }, { range = 0 }, 300, 100)
  H.near(L.points[1].x, 150)
  H.truthy(L.yMax > L.yMin)
  H.truthy(L.points[1].yLow > 0 and L.points[1].yLow < 100)
  local flat = G.Layout({ day(1, 5, 5), day(2, 5, 5) }, { range = 0 }, 300, 100)
  H.truthy(flat.yMax > flat.yMin)
  for _, t in ipairs(flat.yTicks) do H.truthy(t.y >= 0 and t.y <= 100) end
end)

test("a fixed range spans its whole window even when data covers part of it", function()
  local G = load()
  local days = { day(990, 1, 1), day(1000, 100, 100), day(1004, 110, 110) }
  local L = G.Layout(days, { range = 7, today = 1005 }, 300, 100)
  H.eq(#L.points, 2, "days 1000 and 1004 are inside (999..1005); 990 is not")
  H.eq({ L.points[1].day, L.points[2].day }, { 1000, 1004 })
  H.eq({ L.firstDay, L.lastDay }, { 999, 1005 })
  H.near(L.points[2].x, G.PAD + (1004 - 999) / (1005 - 999) * (300 - 2 * G.PAD))
end)

test("range 0 spans the data and nothing in range gives nil", function()
  local G = load()
  local L = G.Layout({ day(10, 1, 1), day(20, 2, 2) }, { range = 0, today = 100 }, 300, 100)
  H.eq({ L.firstDay, L.lastDay }, { 10, 20 })
  H.eq(G.Layout({ day(10, 1, 1) }, { range = 7, today = 100 }, 300, 100), nil)
  H.eq(G.Layout({}, { range = 0 }, 300, 100), nil)
  H.eq(G.Layout(nil, { range = 0 }, 300, 100), nil)
end)

test("ticks are ascending, labelled, and bounded", function()
  local G = load()
  local L = G.Layout(THREE, { range = 0 }, 300, 100)
  H.eq(#L.yTicks, 4)
  for i = 2, #L.yTicks do
    H.truthy(L.yTicks[i].y > L.yTicks[i - 1].y)
    H.truthy(L.yTicks[i].value > L.yTicks[i - 1].value)
  end
  H.truthy(L.yTicks[1].label:find("c") or L.yTicks[1].label:find("s") or L.yTicks[1].label:find("g"))
  H.truthy(#L.xTicks >= 2 and #L.xTicks <= 5)
  H.near(L.xTicks[1].x, G.PAD)
  H.near(L.xTicks[#L.xTicks].x, 300 - G.PAD)
end)

test("markers are placed at their day, grouped, and clipped to the window", function()
  local G = load()
  local markers = {
    { day = 1001, kind = "sold", text = "Sold 20" },
    { day = 1001, kind = "sold", text = "Sold 5" },
    { day = 1001, kind = "bought", text = "Bought 1" },
    { day = 900, kind = "sold", text = "too old" },
  }
  local L = G.Layout(THREE, { range = 0, markers = markers }, 300, 100)
  H.eq(#L.markers, 2)
  local sold
  for _, m in ipairs(L.markers) do if m.kind == "sold" then sold = m end end
  H.eq(sold.count, 2)
  H.near(sold.x, 150)
  H.eq(#sold.events, 2)
end)

test("NearestPoint finds the closest day to the cursor", function()
  local G = load()
  local L = G.Layout(THREE, { range = 0 }, 300, 100)
  H.eq(G.NearestPoint(L, 0), 1)
  H.eq(G.NearestPoint(L, 140), 2)
  H.eq(G.NearestPoint(L, 290), 3)
  H.eq(G.NearestPoint(L, 9999), 3)
  H.eq(G.NearestPoint(nil, 10), nil)
end)

test("Layout copes with very small plots", function()
  local G = load()
  H.nothrows(function() G.Layout(THREE, { range = 0 }, 20, 10) end)
  H.nothrows(function() G.Layout(THREE, { range = 0 }, 0, 0) end)
end)

-- ---------------------------------------------------------------------------
-- Price alerts on the chart
-- ---------------------------------------------------------------------------
test("Layout puts a price alert's line at its price when that is within the chart", function()
  local G = load()
  local L = G.Layout(THREE, { range = 0, alerts = { below = 100, above = 125 } }, 300, 100)
  H.truthy(L.alerts, "the lines are there")
  H.near(L.alerts.below.y, (100 - L.yMin) / (L.yMax - L.yMin) * 100)
  H.near(L.alerts.above.y, (125 - L.yMin) / (L.yMax - L.yMin) * 100)
  H.eq(L.alerts.below.value, 100)
  H.eq(L.alerts.above.value, 125)
  H.truthy(L.alerts.below.y < L.alerts.above.y, "the lower price is lower down")
end)

test("a price alert outside what the chart shows has no line, and the chart is not stretched to fit it", function()
  local G = load()
  local plain = G.Layout(THREE, { range = 0 }, 300, 100)
  local L = G.Layout(THREE, { range = 0, alerts = { below = 5, above = 100000 } }, 300, 100)
  H.eq(L.alerts, nil, "neither is in range, so there are no lines at all")
  H.eq({ L.yMin, L.yMax }, { plain.yMin, plain.yMax })
  L = G.Layout(THREE, { range = 0, alerts = { below = plain.yMin, above = plain.yMax } }, 300, 100)
  H.truthy(L.alerts.below and L.alerts.above, "the edges are within")
  L = G.Layout(THREE, { range = 0, alerts = { below = 100 } }, 300, 100)
  H.truthy(L.alerts.below)
  H.eq(L.alerts.above, nil, "only the ones set")
  H.eq(G.Layout(THREE, { range = 0 }, 300, 100).alerts, nil, "no alerts, no lines")
  for _, bad in ipairs({ "x", 0 / 0, -5, math.huge }) do
    L = G.Layout(THREE, { range = 0, alerts = { below = bad, above = bad } }, 300, 100)
    H.eq(L.alerts and (L.alerts.below or L.alerts.above), nil, "not a price: " .. tostring(bad))
  end
end)

test("PriceAt gives the price at a height in the chart, the other way round from where a price is drawn", function()
  local G = load()
  local L = G.Layout(THREE, { range = 0 }, 300, 100)
  H.near(G.PriceAt(L, 0), L.yMin)
  H.near(G.PriceAt(L, 100), L.yMax)
  H.near(G.PriceAt(L, 50), (L.yMin + L.yMax) / 2)
  H.near(G.PriceAt(L, -20), L.yMin, 1e-9, "below the chart is its bottom")
  H.near(G.PriceAt(L, 500), L.yMax, 1e-9, "above it is its top")
  H.near(G.PriceAt(L, L.points[2].yLow), 90, 1e-6, "a point's own height gives its price")
  H.eq(G.PriceAt(nil, 10), nil, "no chart")
  H.eq(G.PriceAt(L, "x"), nil)
  H.eq(G.PriceAt(L, 0 / 0), nil)
end)

-- ---------------------------------------------------------------------------
-- Candles
-- ---------------------------------------------------------------------------
-- A day's candle: it closes at the day's lowest price (the price the line shows), opens where the day before closed, and its thin
-- line runs from the day's lowest to its highest price (and out to the open, when that is outside them).
test("a candle opens at the day before's lowest price and closes at the day's own", function()
  local G = load()
  local L = G.Layout(THREE, { range = 0, style = "candles" }, 300, 100)
  H.eq({ L.points[1].open, L.points[1].close, L.points[1].prev, L.points[1].trend }, { 100, 100, nil, "flat" }, "the first day there is has nothing before it")
  H.eq({ L.points[2].open, L.points[2].close, L.points[2].prev, L.points[2].trend }, { 100, 90, 100, "down" })
  H.eq({ L.points[3].open, L.points[3].close, L.points[3].prev, L.points[3].trend }, { 90, 110, 90, "up" })
  H.near(L.points[2].change, -10)
  H.near(L.points[2].changePct, -10)
  H.near(L.points[3].changePct, 20 / 90 * 100)
  H.eq(L.points[1].changePct, nil, "no change from nothing")
end)

test("the first candle of a window opens where the day before the window closed", function()
  local G = load()
  local days = { day(990, 70, 80), day(1000, 100, 100), day(1004, 110, 110) }
  local L = G.Layout(days, { range = 7, today = 1005, style = "candles" }, 300, 100)
  H.eq(#L.points, 2)
  H.eq({ L.points[1].open, L.points[1].prev, L.points[1].trend }, { 70, 70, "up" }, "day 990 is out of the window but it is what 1000 opened at")
  H.eq({ L.points[2].open, L.points[2].prev }, { 100, 100 }, "days with nothing recorded between are skipped over")
end)

test("a day at the same price as the day before is flat", function()
  local G = load()
  local L = G.Layout({ day(1, 50, 50), day(2, 50, 60) }, { range = 0, style = "candles" }, 300, 100)
  H.eq(L.points[2].trend, "flat")
  H.near(L.points[2].change, 0)
  H.near(L.points[2].changePct, 0)
end)

test("a candle's line covers the day's lowest to highest, and the open when it is beyond them", function()
  local G = load()
  local L = G.Layout(THREE, { range = 0, style = "candles" }, 300, 100)
  local p1, p2, p3 = L.points[1], L.points[2], L.points[3]
  H.near(p1.yWickLow, p1.yBodyLow, 1e-9, "closes at its low: nothing below the body")
  H.truthy(p1.yWickHigh > p1.yBodyHigh, "its high is above the body")
  H.near(p2.yWickHigh, p2.yBodyHigh, 1e-9, "opened at 100, its high is 90: the line runs up to the open")
  H.near(p3.yWickHigh, (130 - L.yMin) / (L.yMax - L.yMin) * 100)
  H.near(p3.yBodyLow, (90 - L.yMin) / (L.yMax - L.yMin) * 100)
  H.near(p3.yBodyHigh, (110 - L.yMin) / (L.yMax - L.yMin) * 100)
  for _, p in ipairs(L.points) do
    H.truthy(p.yWickLow <= p.yBodyLow and p.yBodyLow <= p.yBodyHigh and p.yBodyHigh <= p.yWickHigh, "line over body, body ordered")
    H.truthy(p.yWickLow >= 0 and p.yWickHigh <= 100, "inside the plot")
  end
end)

test("the candle chart is scaled to show every open, and the line chart is as it was", function()
  local G = load()
  local days = { day(1, 500, 500), day(2, 100, 120) }          -- opens at 500, far over its own prices
  local line = G.Layout(days, { range = 0 }, 300, 100)
  local plainStyle = G.Layout(days, { range = 0, style = "line" }, 300, 100)
  local candles = G.Layout(days, { range = 0, style = "candles" }, 300, 100)
  H.eq({ plainStyle.yMin, plainStyle.yMax }, { line.yMin, line.yMax }, "no style, and the line style, are the same")
  H.eq(line.style, "line")
  H.eq(candles.style, "candles")
  H.truthy(candles.yMin <= 100 and candles.yMax >= 500)
  H.truthy(candles.points[2].yWickHigh <= 100 and candles.points[2].yBodyHigh <= 100)
  H.truthy(line.points[2].yHigh <= 100)
  H.eq(G.Layout(days, { range = 0, style = "nonsense" }, 300, 100).style, "line", "a style that is not one is the line")
end)

test("a candle is a whole number of pixels wide, inside the plot, and leaves a gap to the next one when there is room", function()
  local G = load()
  local function days(n)
    local out = {}
    for i = 1, n do out[i] = day(1000 + i, 100 + (i % 7), 110 + (i % 5)) end
    return out
  end
  for _, case in ipairs({ { 7, 270 }, { 21, 270 }, { 90, 270 }, { 90, 700 }, { 300, 700 }, { 1, 270 }, { 2, 120 }, { 40, 60 } }) do
    local n, width = case[1], case[2]
    local L = G.Layout(days(n), { range = 0, style = "candles" }, width, 100)
    local label = n .. " days in " .. width
    H.truthy(L.candleWidth >= 1 and L.candleWidth <= G.CANDLE_MAX and L.candleWidth == math.floor(L.candleWidth), "whole pixels, " .. label)
    local previous
    for _, p in ipairs(L.points) do
      H.truthy(p.bodyLeft >= 0 and p.bodyLeft + L.candleWidth <= width, "body inside the plot, " .. label)
      H.truthy(p.wickLeft >= 0 and p.wickLeft + 1 <= width, "line inside the plot, " .. label)
      H.truthy(p.wickLeft >= p.bodyLeft and p.wickLeft < p.bodyLeft + L.candleWidth, "line within the body's width, " .. label)
      if previous and (p.x - previous.x) >= 2 then
        H.truthy(p.bodyLeft >= previous.bodyLeft + L.candleWidth + 1, "a gap between candles, " .. label)
      end
      previous = p
    end
  end
end)

test("candles stay inside a plot whose width is not a whole number of pixels", function()
  local G = load()
  for _, width in ipairs({ 270.6, 333.3, 120.9, 61.5 }) do
    for _, n in ipairs({ 2, 5 }) do
      local days = {}
      for i = 1, n do days[i] = day(1000 + i, 100 + i, 120) end
      local L = G.Layout(days, { range = 0, style = "candles" }, width, 100)
      H.eq(#L.points, n)
      for _, p in ipairs(L.points) do
        H.truthy(p.bodyLeft >= 0 and p.bodyLeft + L.candleWidth <= width, "body inside " .. width .. " with " .. n .. " days: " .. p.bodyLeft .. "+" .. L.candleWidth)
      end
    end
  end
end)

test("a candle is as wide as the room allows, up to the largest", function()
  local G = load()
  local few = G.Layout({ day(1, 10, 10), day(2, 12, 12) }, { range = 0, style = "candles" }, 300, 100)
  H.eq(few.candleWidth, G.CANDLE_MAX)
  local many = {}
  for i = 1, 100 do many[i] = day(i, 10 + i % 3, 20) end
  local L = G.Layout(many, { range = 0, style = "candles" }, 300, 100)
  H.truthy(L.candleWidth < few.candleWidth and L.candleWidth >= 1)
end)

test("a single day is one centred candle that does not divide by zero", function()
  local G = load()
  local L = G.Layout({ day(1005, 1500000, 1500000, 2) }, { range = 0, style = "candles" }, 300, 100)
  H.eq({ L.points[1].open, L.points[1].close, L.points[1].trend }, { 1500000, 1500000, "flat" })
  H.truthy(L.yMax > L.yMin)
  H.truthy(L.points[1].yBodyLow >= 0 and L.points[1].yBodyHigh <= 100)
  H.near(L.points[1].x, 150)
  H.nothrows(function() G.Layout(THREE, { range = 0, style = "candles" }, 20, 10) end)
  H.nothrows(function() G.Layout(THREE, { range = 0, style = "candles" }, 0, 0) end)
end)

test("the line chart's points still carry what a candle needs", function()
  local G = load()
  local L = G.Layout(THREE, { range = 0 }, 300, 100)
  H.eq({ L.points[2].open, L.points[2].close, L.points[2].trend }, { 100, 90, "down" })
end)
