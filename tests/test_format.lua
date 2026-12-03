local H = require("harness")
local test = H.test

local function load(env) return H.newA({ "Core/Init.lua", "Core/Format.lua" }, env).Format end

test("Money formats gold silver copper", function()
  local F = load()
  H.eq(F.Money(11240, { plain = true }), "1g 12s 40c")
  H.eq(F.Money(5, { plain = true }), "5c")
  H.eq(F.Money(0, { plain = true }), "0c")
  H.eq(F.Money(10000, { plain = true }), "1g")
  H.eq(F.Money(10005, { plain = true }), "1g 0s 5c", "middle zero units are kept")
  H.eq(F.Money(-250, { plain = true }), "-2s 50c")
end)

test("Money short keeps the two most significant units", function()
  local F = load()
  H.eq(F.Money(1234567, { plain = true, short = true }), "123g 45s")
  H.eq(F.Money(11240, { plain = true, short = true }), "1g 12s")
  H.eq(F.Money(4550, { plain = true, short = true }), "45s 50c")
  H.eq(F.Money(7, { plain = true, short = true }), "7c")
end)

test("Money colors units and treats nil as a dash", function()
  local F = load()
  H.eq(F.Money(11240), "|cffffd7001g|r |cffc7c7cf12s|r |cffeda55f40c|r")
  H.eq(F.Money(nil), "—")
  H.eq(F.Money(nil, { plain = true }), "—")
  H.eq(F.Money(12.9, { plain = true }), "12c", "fractions floor")
end)

test("Ago formats durations", function()
  local F = load()
  H.eq(F.Ago(45), "45s")
  H.eq(F.Ago(300), "5m")
  H.eq(F.Ago(8040), "2h 14m")
  H.eq(F.Ago(7200), "2h")
  H.eq(F.Ago(93600), "1d 2h")
  H.eq(F.Ago(86400 * 3), "3d")
  H.eq(F.Ago(nil), "never")
  H.eq(F.Ago(-5), "0s", "negative clamps")
end)

test("Freshness buckets", function()
  local F = load()
  H.eq(F.Freshness(3600), "fresh")
  H.eq(F.Freshness(3600 * 7), "ok")
  H.eq(F.Freshness(3600 * 30), "stale")
  H.eq(F.Freshness(3600 * 100), "old")
  H.eq(F.Freshness(nil), "old")
end)

test("Percent formats signed whole percents", function()
  local F = load()
  H.eq(F.Percent(0.083), "+8%")
  H.eq(F.Percent(-0.031), "-3%")
  H.eq(F.Percent(0.001), "0%")
  H.eq(F.Percent(nil), "—")
end)

test("Change colors rises green and falls red", function()
  local F = load()
  H.eq(F.Change(0.083), "|cff5fd35f+8%|r")
  H.eq(F.Change(-0.031), "|cffff6a5a-3%|r")
  H.eq(F.Change(nil), "|cff8a8a8a—|r")
end)

test("Count adds thousands separators", function()
  local F = load()
  H.eq(F.Count(14203), "14,203")
  H.eq(F.Count(999), "999")
  H.eq(F.Count(1234567), "1,234,567")
  H.eq(F.Count(nil), "—")
end)

test("PerDay says a rate in the fewest digits that are true", function()
  local F = load()
  H.eq(F.PerDay(nil), "—", "nothing known")
  H.eq(F.PerDay(0), "0")
  H.eq(F.PerDay(0.04), "<0.1", "something, but less than a tenth")
  H.eq(F.PerDay(0.1), "0.1")
  H.eq(F.PerDay(2.5), "2.5")
  H.eq(F.PerDay(2), "2", "no trailing .0")
  H.eq(F.PerDay(9.96), "10", "rounds up into the whole numbers")
  H.eq(F.PerDay(576.0000000000001), "576")
  H.eq(F.PerDay(1234.5), "1,235")
  H.eq(F.PerDay(-3), "0", "a rate cannot be below nothing")
  H.eq(F.PerDay(0 / 0), "—")
  H.eq(F.PerDay(math.huge), "—")
  H.eq(F.PerDay("12"), "—", "not a number")
end)

test("ParseMoney reads what a player types as a price, in copper", function()
  local F = load()
  H.eq(F.ParseMoney("12g 50s 3c"), 125003)
  H.eq(F.ParseMoney("12g50s3c"), 125003, "no spaces needed")
  H.eq(F.ParseMoney("  12G 50S  "), 125000, "any case, any padding")
  H.eq(F.ParseMoney("5s"), 500)
  H.eq(F.ParseMoney("40c"), 40)
  H.eq(F.ParseMoney("7g 3c"), 70003, "a unit may be left out")
  H.eq(F.ParseMoney("150s"), 15000, "silver past 99 carries into gold")
  H.eq(F.ParseMoney("1,250g"), 12500000, "thousands separators are ignored")
  H.eq(F.ParseMoney("1,250,000g"), 12500000000)
  H.eq(F.ParseMoney("12"), 120000, "a bare number is gold")
  H.eq(F.ParseMoney("12.5"), 125000, "with decimals")
  H.eq(F.ParseMoney("0.5g"), 5000)
  H.eq(F.ParseMoney("1.23456g"), 12346, "rounded to the copper")
  H.eq(F.ParseMoney(".5"), 5000)
  H.eq(F.ParseMoney(F.Money(125003, { plain = true })), 125003, "what Money writes, it reads back")
  H.eq(F.ParseMoney(F.Money(10005, { plain = true })), 10005, "including a middle zero")
end)

test("ParseMoney refuses what is not a price", function()
  local F = load()
  for _, text in ipairs({ "", "   ", "abc", "g", "12x", "12g 50", "-5g", "0", "0g", "0c", "12g 12g", "50s 12g", "1.5g 20s", "12 g 5",
      "1e3", "12g,", "1..5g", "5.g", "12,3456g", "1,2,3g", "12g50s3c9" }) do
    H.eq(F.ParseMoney(text), nil, "not a price: " .. text)
  end
  H.eq(F.ParseMoney(nil), nil)
  H.eq(F.ParseMoney(12), nil, "only text is read")
  H.eq(F.ParseMoney({}), nil)
end)

test("ParseMoney stops at the most the game can hold", function()
  local F = load()
  H.eq(F.ParseMoney("10000000g"), 100000000000, "the game's own limit is a price")
  H.eq(F.ParseMoney("10000001g"), nil, "one gold more is not")
  H.eq(F.ParseMoney("99999999999999999999g"), nil, "nor is a number too big to hold")
end)

test("Date drops the leading zero", function()
  local F = load({ date = function() return "Nov 08" end })
  H.eq(F.Date(1), "Nov 8")
end)

test("Quality colors", function()
  local F = load()
  local r, g, b, hex = F.QualityColor(1)
  H.eq(hex, "ffffff")
  H.eq(select(4, F.QualityColor(2)), "1eff00")
  H.eq(select(4, F.QualityColor(3)), "0070dd")
  H.eq(select(4, F.QualityColor(4)), "a335ee")
  H.eq(select(4, F.QualityColor(99)), "ffffff", "unknown falls back to white")
  H.eq(select(4, F.QualityColor(nil)), "ffffff")
  H.near(select(2, F.QualityColor(2)), 1)
  H.eq(F.ColorName("Thorium Bar", 2), "|cff1eff00Thorium Bar|r")
end)

test("AgoShort keeps minutes under an hour, then only the biggest unit", function()
  local F = load()
  local h, d = 3600, 86400
  local cases = {
    { 0, "now" }, { 30, "now" }, { 59, "now" },
    { 60, "1m" }, { 45 * 60, "45m" }, { h - 1, "59m" },
    { h, "1h" }, { 15 * h + 20 * 60, "15h" }, { d - 1, "23h" },
    { d, "1d" }, { 2 * d + 3 * h, "2d" }, { 6 * d + 23 * h, "6d" },
    { 7 * d, "1w" }, { 15 * d, "2w" }, { 29 * d, "4w" },
    { 30 * d, "1mo" }, { 95 * d, "3mo" }, { 364 * d, "11mo" },
    { 365 * d, "1y" }, { 800 * d, "2y" },
  }
  for _, c in ipairs(cases) do
    H.eq(F.AgoShort(c[1]), c[2], c[1] .. " seconds")
  end
end)

test("AgoShort never shows a second unit and copes with odd input", function()
  local F = load()
  for _, seconds in ipairs({ 61, 3601, 90000, 700000, 5000000, 40000000 }) do
    H.falsy(F.AgoShort(seconds):find(" ", 1, true), "no spaces: " .. F.AgoShort(seconds))
  end
  H.eq(F.AgoShort(-500), "now", "a clock a little ahead is just now")
  H.eq(F.AgoShort(nil), "never")
  H.eq(F.AgoShort(12.9 * 3600), "12h", "rounds down")
end)

test("Ago, used elsewhere, is unchanged", function()
  local F = load()
  H.eq(F.Ago(15 * 3600 + 20 * 60), "15h 20m")
end)
