local H = require("harness")
local Stub = require("ui_stub")
local Boot = require("boot_ui")
local test = H.test

-- The Deal Finder page (Window's fourth button, UI/Home.lua): the deal finder's list (Core/Overview.lua, section "finder") on a page of
-- its own, like the Top 500, with a search box, four filters and a header on every column. What the deals are is in test_deals.lua and
-- test_deals_overview.lua; here is how the page works.

Boot.ITEMS[30001] = { name = "Pricey Flip", quality = 3, class = 7, sub = 7, sell = 0 }
Boot.ITEMS[30002] = { name = "Vendor Pearl", quality = 2, class = 7, sub = 7, sell = 4000 }
Boot.ITEMS[30003] = { name = "Lost Sigil", quality = 4, class = 7, sub = 7, sell = 0 }

local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- The rich market of the other Overview tests (two flips in it: Bargain Herb and Falling Cloth), and three more deals: Pricey Flip (a
-- flip), Vendor Pearl (a vendor deal) and Lost Sigil (a rare). Five deals in all.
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

local function openFinder(w, h)
  local A, env = market()
  local win = Boot.open(A, env, w, h)
  win.finderButton:Click()
  Stub.settle(env)
  return A, env, win
end

local function panelOf(A) return A.UI.Home.finder end

local function column(panel, key)
  for i, col in ipairs(panel.table.columns) do
    if col.key == key then return col, i end
  end
end

local function slotOf(panel, id)
  for _, row in ipairs(panel.table.list.rows) do
    if row:IsShown() and row.item and row.item.id == id then return row end
  end
end

local function cell(panel, id, key)
  local _, i = column(panel, key)
  local slot = slotOf(panel, id)
  return slot and plain(slot.cells[i].text:GetText())
end

test("the Deal Finder button opens a page with every deal on it", function()
  local A, env, win = openFinder()
  H.eq(A.UI.Window.mode, "finder")
  H.truthy(win.finderButton.active, "Deal Finder is lit")
  H.falsy(win.overviewButton.active or win.searchButton.active or win.topButton.active)
  local panel = panelOf(A)
  H.truthy(panel.frame:IsVisible())
  H.eq(plain(panel.title:GetText()), "Deal finder")
  H.eq(panel.backButton, nil, "a page of its own: nothing to go back to")
  H.eq(#panel.table.list.data, 5)
  H.eq(plain(panel.count:GetText()), "5 rows")
  H.falsy(win.homeView:IsVisible(), "the overview is not on this page")
  H.eq(panel.table.list.data[1].id, 30003, "the most profit in all first")
end)

test("the deal finder is a page, and not one of the Overview's tables", function()
  local A, env, win = openFinder()
  H.eq(A.Overview.Section("finder").page, "finder")
  for _, def in ipairs(A.Overview.Sections()) do H.truthy(def.key ~= "finder", "not on the overview: " .. def.key) end
  for _, line in ipairs(A.UI.Home.Lines()) do
    H.falsy(line.kind == "title" and line.key == "finder", "the overview has no heading for it")
  end
end)

test("the page's widgets are made the first time it is opened, once", function()
  local A, env = market()
  local win = Boot.open(A, env)
  H.eq(A.UI.Home.finder, nil, "nothing made for a page never opened")
  win.finderButton:Click()
  Stub.settle(env)
  local panel = panelOf(A)
  H.truthy(panel)
  win.overviewButton:Click()
  win.finderButton:Click()
  Stub.settle(env)
  H.eq(panelOf(A), panel, "the same widgets when it is opened again")
end)

test("every column header sorts the list, and clicking it again reverses it", function()
  local A, env, win = openFinder(1400, 800)
  local panel = panelOf(A)
  local def = A.Overview.Section("finder")
  H.eq(#panel.table.columns, #def.columns)
  for i, col in ipairs(def.columns) do
    local header = panel.table.headers[i]
    H.truthy(header:IsShown(), col.title .. " is on the page")
    header:Click()
    Stub.settle(env)
    local key, asc = A.Overview.GetSort("finder")
    H.eq(key, col.key, col.title)
    H.eq(asc, col.defaultAsc ~= false, col.title .. " starts in its natural direction")
    H.truthy(header.arrow.visible, col.title .. " shows it is the sort")
    header:Click()
    H.eq(select(2, A.Overview.GetSort("finder")), not (col.defaultAsc ~= false), col.title .. " flips")
  end
end)

test("the page opens with the most profit in all first, and the headers say so", function()
  local A, env, win = openFinder()
  local panel = panelOf(A)
  H.eq({ A.Overview.GetSort("finder") }, { "total", false })
  local _, i = column(panel, "total")
  H.truthy(panel.table.headers[i].arrow.visible)
end)

-- ---------------------------------------------------------------------------
-- The Confidence column
-- ---------------------------------------------------------------------------
test("a Confidence column says how far a deal can be trusted, as it does on the other tables", function()
  local A, env, win = openFinder(1400, 800)
  local panel = panelOf(A)
  local col, i = column(panel, "conf")
  H.truthy(col, "there is one")
  H.eq(col.title, "Confidence")
  H.truthy(panel.table.headers[i]:IsShown())
  H.eq(plain(panel.table.headers[i].label:GetText()), "Confidence")
  local flip = A.Overview.View("finder")
  for _, row in ipairs(flip) do
    if row.kind == "vendor" then
      H.eq(row.conf, nil, "a vendor pays a fixed price: no market dip to believe in")
      H.eq(cell(panel, row.id, "conf"), "—")
    else
      H.truthy(row.conf and row.conf.score, "a score for " .. row.id)
      H.eq(cell(panel, row.id, "conf"), tostring(row.conf.score))
    end
  end
end)

test("the score is the one the Below their average table gives: the price against the average, in the same market", function()
  local A, env = market()
  local expected = A.Stats.Confidence(A.Controller.Summary(30001), { kind = "deal", newestDay = A.Controller.newestDay })
  local rows = A.Overview.View("finder")
  for _, row in ipairs(rows) do
    if row.id == 30001 then
      H.eq(row.conf.score, expected.score)
      H.eq(row.conf.label, expected.label)
      H.eq(row.conf.reasons, expected.reasons)
    end
  end
end)

test("the Confidence header sorts by the score, with the vendor deals last either way", function()
  local A, env, win = openFinder(1400, 800)
  local panel = panelOf(A)
  local _, i = column(panel, "conf")
  panel.table.headers[i]:Click()
  Stub.settle(env)
  H.eq({ A.Overview.GetSort("finder") }, { "conf", false }, "the best score first")
  local data = panel.table.list.data
  local last, sawBlank = nil, false
  for _, row in ipairs(data) do
    local score = row.conf and row.conf.score
    if score == nil then sawBlank = true else
      H.falsy(sawBlank, "the blanks are last")
      if last then H.truthy(score <= last, "high to low") end
      last = score
    end
  end
  H.truthy(sawBlank, "the vendor deal has no score")
  panel.table.headers[i]:Click()
  Stub.settle(env)
  local sawScore = false
  for n = #panel.table.list.data, 1, -1 do
    local row = panel.table.list.data[n]
    if row.conf == nil then H.falsy(sawScore, "blanks still last when reversed") else sawScore = true end
  end
end)

test("a Confidence filter keeps the deals with a score at that level, and every vendor deal", function()
  local A, env, win = openFinder(1400, 800)
  local panel = panelOf(A)
  local filter = panel.filters.minConf
  H.truthy(filter, "there is one")
  local scores = {}
  for _, row in ipairs(A.Overview.View("finder", { expanded = true })) do scores[#scores + 1] = row.conf and row.conf.score or false end
  local highest = 0
  for _, sc in ipairs(scores) do if sc and sc > highest then highest = sc end end
  A.Overview.SetFilter("finder", "minConf", highest + 1)
  local rows = A.Overview.View("finder", { expanded = true })
  H.eq(#rows, 1, "only the vendor deal is left, which has no market to doubt")
  H.eq(rows[1].kind, "vendor")
  A.Overview.SetFilter("finder", "minConf", 0)
  H.eq(#A.Overview.View("finder", { expanded = true }), 5)
  A.Overview.SetFilter("finder", "minConf", highest)
  local kept = A.Overview.View("finder", { expanded = true })
  for _, row in ipairs(kept) do H.truthy(row.kind == "vendor" or row.conf.score >= highest) end
  H.truthy(#kept >= 2, "the best-scored deal stays, and the vendor deal")
  A.Overview.SetFilter("finder", "minConf", nil)
end)

test("the filter's options are the ones the other tables have", function()
  local A = market()
  local def = A.Overview.Section("finder")
  local conf
  for _, f in ipairs(def.filters) do if f.key == "minConf" then conf = f end end
  H.truthy(conf)
  local values = {}
  for _, o in ipairs(conf.options) do values[#values + 1] = o.value or "any" end
  H.eq(values, { "any", 40, 60, 80 })
end)

test("a deal's tooltip gives its confidence and the reasons for it", function()
  local A = market()
  local def = A.Overview.Section("finder")
  for _, row in ipairs(A.Overview.View("finder")) do
    local text = table.concat(def.tip(row), "\n")
    if row.conf then
      H.truthy(text:find("Confidence " .. row.conf.score .. " (" .. row.conf.label .. ")", 1, true), text)
      for _, reason in ipairs(row.conf.reasons) do H.truthy(text:find(reason, 1, true), "says: " .. reason) end
    else
      H.falsy(text:find("Confidence", 1, true), "a vendor deal has none to give")
      H.truthy(text:find("A vendor pays", 1, true), text)
      H.truthy(text:find("there is no score", 1, true), "it says why there is no score: " .. text)
    end
  end
end)

-- ---------------------------------------------------------------------------
-- Layout
-- ---------------------------------------------------------------------------
local SIZES = { { 960, 540 }, { 1000, 620 }, { 1400, 900 } }

test("the four filters sit apart from each other, inside their row, with the list under them", function()
  local A, env, win = openFinder()
  local panel = panelOf(A)
  local keys = {}
  for _, f in ipairs(A.Overview.Section("finder").filters) do keys[#keys + 1] = f.key end
  H.eq(keys, { "kind", "margin", "rate", "minConf" })
  for _, size in ipairs(SIZES) do
    Stub.resize(env, win, size[1], size[2])
    Stub.settle(env)
    local label = size[1] .. "x" .. size[2]
    for a = 1, #keys do
      local fa = panel.filters[keys[a]]
      H.truthy(fa:IsShown(), keys[a] .. " shown at " .. label)
      H.truthy(Stub.within(fa, panel.filterRow), keys[a] .. " inside its row at " .. label)
      for b = a + 1, #keys do
        H.falsy(Stub.overlaps(fa, panel.filters[keys[b]]), keys[a] .. " and " .. keys[b] .. " overlap at " .. label)
      end
    end
    H.falsy(Stub.overlaps(panel.filterRow, panel.note), "the note is under the filters at " .. label)
    H.falsy(Stub.overlaps(panel.filterRow, panel.table.frame), "so is the list at " .. label)
    H.falsy(Stub.overlaps(panel.searchBox, panel.filterRow), "and the search box is over them at " .. label)
  end
end)

test("no table's filters overlap on its full list: any number of them are laid out apart", function()
  local A, env, win = openFinder()
  local Home = A.UI.Home
  local keys = {}
  for _, def in ipairs(A.Overview.Sections()) do keys[#keys + 1] = def.key end
  for _, key in ipairs(keys) do
    win.overviewButton:Click()
    Home.Expand(key)
    Stub.settle(env)
    local panel = Home.panels[key]
    local def = A.Overview.Section(key)
    local list = {}
    for _, f in ipairs(def.filters or {}) do list[#list + 1] = panel.filters[f.key] end
    for a = 1, #list do
      H.truthy(Stub.within(list[a], panel.filterRow), key .. ": filter " .. a .. " is inside its row")
      for b = a + 1, #list do H.falsy(Stub.overlaps(list[a], list[b]), key .. ": filters " .. a .. " and " .. b .. " overlap") end
    end
    if #list > 0 then H.falsy(Stub.overlaps(panel.filterRow, panel.note), key .. ": the note is under the filters") end
  end
end)

-- A list with `n` filters, built the way every full list is (Home.BuildPanel), on a section made up for the purpose.
local function listWithFilters(A, env, n)
  local win = A.UI.Window.Get()
  win:Show()
  Stub.settle(env)
  local def = {
    key = "made-up", title = "Made up", hint = "", empty = "", filters = {},
    columns = { { key = "item", title = "Item", text = function() return "" end } },
  }
  for i = 1, n do
    def.filters[i] = { key = "f" .. i, title = "Filter " .. i, options = { { label = "Any" }, { value = 1, label = "One" } }, test = function() return true end }
  end
  local section, sort, filter = A.Overview.Section, A.Overview.GetSort, A.Overview.GetFilter
  A.Overview.Section = function(key) if key == "made-up" then return def end return section(key) end
  A.Overview.GetSort = function(key, ...) if key == "made-up" then return "item", true end return sort(key, ...) end
  A.Overview.GetFilter = function(key, ...) if key == "made-up" then return nil end return filter(key, ...) end
  local host = env.CreateFrame("Frame", nil, win.body)
  host:SetPoint("TOPLEFT", win.body, "TOPLEFT", 0, 0)
  host:SetPoint("BOTTOMRIGHT", win.body, "BOTTOMRIGHT", 0, 0)
  local panel = A.UI.Home.BuildPanel("made-up", host, { back = false })
  panel.frame:Show()
  Stub.settle(env)
  return panel, def
end

test("filters go two to a row, a last one on its own takes the whole row, and none overlap, whatever their number", function()
  for n = 1, 6 do
    local A, env = market()
    local panel, def = listWithFilters(A, env, n)
    local lines = math.ceil(n / 2)
    H.near(panel.filterRow:GetHeight(), lines * 24 + (lines - 1) * 2, 0.5, n .. " filters: " .. lines .. " rows tall")
    for a = 1, n do
      local fa = panel.filters["f" .. a]
      H.truthy(Stub.within(fa, panel.filterRow), n .. " filters: " .. a .. " is inside its row")
      H.near(fa:GetHeight(), 24, 0.5)
      for b = a + 1, n do H.falsy(Stub.overlaps(fa, panel.filters["f" .. b]), n .. " filters: " .. a .. " and " .. b .. " overlap") end
    end
    local half = panel.filterRow:GetWidth() / 2
    for a = 1, n do
      local fa = panel.filters["f" .. a]
      if a == n and n % 2 == 1 then
        H.near(fa:GetWidth(), panel.filterRow:GetWidth(), 0.5, n .. " filters: the last one is alone, across the row")
      else
        H.near(fa:GetWidth(), half - 2, 0.5, n .. " filters: " .. a .. " takes half of its row")
      end
    end
    for a = 1, n - 2 do
      H.near(math.abs(panel.filters["f" .. a]:GetTop() - panel.filters["f" .. (a + 2)]:GetTop()), 26, 0.5, n .. " filters: a row of them is 24 tall with 2 between")
    end
    H.falsy(Stub.overlaps(panel.filterRow, panel.note), n .. " filters: the note is under them")
  end
end)

test("a list with no filters has no room set aside for them", function()
  local A, env = market()
  local panel = listWithFilters(A, env, 0)
  H.near(panel.filterRow:GetHeight(), 1, 0.5)
end)

test("the columns that show follow the width, the item's name keeps its room, and Confidence shows beside an open item", function()
  local A, env, win = openFinder(1400, 900)
  local panel = panelOf(A)
  local _, itemIndex = column(panel, "item")
  local function shown(key) local _, i = column(panel, key); return panel.table.headers[i]:IsShown() end
  for _, size in ipairs(SIZES) do
    for _, open in ipairs({ false, true }) do
      Stub.resize(env, win, size[1], size[2])
      A.Controller.Select(open and 30001 or nil)
      Stub.settle(env)
      local label = size[1] .. "x" .. size[2] .. (open and " with an item open" or "")
      H.truthy(panel.table.colW[itemIndex] >= 120, "the item's name has room at " .. label .. ": " .. panel.table.colW[itemIndex])
      for _, key in ipairs({ "price", "kind", "profit", "total" }) do H.truthy(shown(key), key .. " always shows at " .. label) end
    end
  end
  for _, size in ipairs(SIZES) do
    Stub.resize(env, win, size[1], size[2])
    A.Controller.Select(30001)
    A.UI.Window.SetDetailWidth(100000)          -- the divider dragged as far as it goes: the list is as narrow as it is allowed to be
    Stub.settle(env)
    local label = size[1] .. "x" .. size[2]
    H.near(panel.frame:GetWidth(), 360, 4, "the narrowest list at " .. label .. ": " .. panel.frame:GetWidth())
    H.truthy(panel.table.colW[itemIndex] >= 110, "the item's name has room in it at " .. label .. ": " .. panel.table.colW[itemIndex])
    for _, key in ipairs({ "price", "kind", "profit", "total" }) do H.truthy(shown(key), key .. " stays in it at " .. label) end
    for _, key in ipairs({ "margin", "conf", "worth", "units", "rate" }) do H.falsy(shown(key), key .. " steps aside at " .. label) end
  end
  Stub.resize(env, win, 1000, 620)
  A.Controller.Select(nil)
  A.Controller.Select(30001)
  A.UI.Window.SetDetailWidth(360)
  Stub.settle(env)
  H.truthy(shown("conf"), "Confidence shows at the default size with an item open")
  A.Controller.Select(nil)
  Stub.resize(env, win, 1400, 900)
  Stub.settle(env)
  for _, col in ipairs(A.Overview.Section("finder").columns) do H.truthy(shown(col.key), col.key .. " all show when there is room") end
end)

-- ---------------------------------------------------------------------------
-- Working with it
-- ---------------------------------------------------------------------------
test("the search box narrows the list", function()
  local A, env, win = openFinder()
  local panel = panelOf(A)
  panel.searchBox.edit:SetText("pearl")
  Stub.fire(panel.searchBox.edit, "OnTextChanged", true)
  H.eq(#panel.table.list.data, 1)
  H.eq(panel.table.list.data[1].id, 30002)
  H.truthy(plain(panel.count:GetText()):find("1 of 5", 1, true), panel.count:GetText())
  panel.searchBox.edit:SetText("")
  Stub.fire(panel.searchBox.edit, "OnTextChanged", true)
  H.eq(#panel.table.list.data, 5)
end)

test("a click on a deal opens the item beside the list, and the page keeps its room", function()
  local A, env, win = openFinder(1200, 700)
  local panel = panelOf(A)
  local slot = slotOf(panel, 30001)
  H.truthy(slot, "Pricey Flip is in the list")
  slot:Click()
  Stub.settle(env)
  H.eq(A.Controller.state.selected, 30001)
  H.truthy(win.detailPanel:IsShown())
  H.truthy(win.finderPanel:IsShown())
  H.falsy(Stub.overlaps(win.finderPanel, win.detailPanel))
  A.UI.Window.SetMode("search")
  H.eq(A.Controller.state.selected, nil, "the other pages have their own")
  A.UI.Window.SetMode("finder")
  H.eq(A.Controller.state.selected, 30001, "and this page has it when it comes back")
end)

test("the page follows the cut the player chose, drawn at once while it is showing and when it comes back into sight", function()
  local A, env, win = openFinder()
  local panel = panelOf(A)
  H.eq(cell(panel, 20004, "profit"), plain(A.Format.Money(350, { short = true })))
  A.Set("ahCut", 15)
  Stub.settle(env)
  env.C_Timer.flush()
  H.eq(cell(panel, 20004, "profit"), plain(A.Format.Money(250, { short = true })), "showing: redrawn")
  win.overviewButton:Click()
  Stub.settle(env)
  A.Set("ahCut", 5)
  Stub.settle(env)
  win.finderButton:Click()
  Stub.settle(env)
  H.eq(cell(panel, 20004, "profit"), plain(A.Format.Money(350, { short = true })), "out of sight: caught up when shown")
end)

test("the page keeps its search and filters while the player is on another page", function()
  local A, env, win = openFinder()
  local panel = panelOf(A)
  A.Overview.SetFilter("finder", "kind", "vendor")
  panel.searchBox.edit:SetText("pearl")
  Stub.fire(panel.searchBox.edit, "OnTextChanged", true)
  win.topButton:Click()
  Stub.settle(env)
  H.falsy(panel.frame:IsVisible())
  win.finderButton:Click()
  Stub.settle(env)
  H.eq(#panel.table.list.data, 1)
  H.eq(A.Overview.GetFilter("finder", "kind"), "vendor")
end)
