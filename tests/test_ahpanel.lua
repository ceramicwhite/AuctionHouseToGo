local H = require("harness")
local Boot = require("boot_ui")
local Stub = require("ui_stub")
local test = H.test

-- The price history panel beside the Auction House (UI/AHPanel.lua): the item view the window has, attached to the right edge of the
-- game's Auction House while an item is clicked there. The Auction House here is a stub frame with the methods the real one
-- calls when an item is picked (AuctionHouseFrame:SelectBrowseResult, :SetPostItem, AuctionsFrame:SelectItemKey).

local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

local function itemKey(id, level)
  return { itemID = id, itemLevel = level or 0, itemSuffix = 0, battlePetSpeciesID = 0 }
end

-- Auctionator's event bus (Source/Utilities/EventBusMixin.lua).
local function newBus()
  local bus = { registered = {} }
  function bus:Register(listener, names)
    if listener.ReceiveEvent == nil then error("Attempted to register an invalid listener!") end
    for _, name in ipairs(names) do
      self.registered[name] = self.registered[name] or {}
      table.insert(self.registered[name], listener)
    end
    return self
  end
  function bus.fire(name, ...)
    for _, listener in ipairs(bus.registered[name] or {}) do listener:ReceiveEvent(name, ...) end
  end
  return bus
end

-- o.late: the Auction House frame is made by the test (s.make) after the opening. o.noHook: a client with no hooksecurefunc.
-- o.bus: Auctionator has an event bus with its Selling tab's events. o.off: the option is switched off before anything happens.
local function setup(o)
  o = o or {}
  local s = { lines = {}, browse = 0, posted = 0, keys = 0 }
  local hook = function(obj, name, fn)
    local original = obj[name]
    obj[name] = function(...)
      local result = original(...)
      fn(...)
      return result
    end
  end
  local env = {
    C_AuctionHouse = { GetItemKeyFromItem = function(location) return location.key end },
    Enum = { PlayerInteractionType = { Auctioneer = 21 } },
    print = function(m) s.lines[#s.lines + 1] = plain(tostring(m)) end,
  }
  if not o.noHook then env.hooksecurefunc = hook end
  local A, e = Boot.boot({ env = env })
  s.A, s.env = A, e
  A.Set("autoScan", false)          -- (the opening of the Auction House starts no scan here, and makes no tab)
  A.Set("scanTab", false)
  if o.off then A.Set("ahPanel", false) end
  if o.bus then
    s.bus = newBus()
    e.Auctionator.EventBus = s.bus
    e.Auctionator.Selling = { Events = { SellSearchStart = "sell_search_start", BagItemClicked = "bag_item_clicked" } }
    e.Auctionator.Buying = { Events = { ShowItemBuy = "buy show item", ShowCommodityBuy = "buy show commodity" } }
  end

  function s.make()
    local ahf = e.CreateFrame("Frame", "AuctionHouseFrame", e.UIParent)
    ahf:SetSize(800, 538)           -- the real Auction House's size
    ahf:SetPoint("CENTER", e.UIParent, "CENTER", 0, 0)
    function ahf:SelectBrowseResult() s.browse = s.browse + 1 end
    function ahf:SetPostItem() s.posted = s.posted + 1 end
    ahf.AuctionsFrame = e.CreateFrame("Frame", nil, ahf)
    function ahf.AuctionsFrame:SelectItemKey() s.keys = s.keys + 1 end
    s.ahf = ahf
    return ahf
  end
  if not o.late then s.make() end

  -- timers a frame or a few seconds away
  function s.flush()
    local queue, again = e.C_Timer.queue, true
    while again do
      again = false
      for i, item in ipairs(queue) do
        if item.sec < 5 then
          table.remove(queue, i)
          item.fn()
          again = true
          break
        end
      end
    end
  end
  function s.settle() s.flush(); Stub.settle(e) end
  function s.open() A.FireEvent("AUCTION_HOUSE_SHOW"); s.flush() end
  function s.click(id, level)
    s.ahf:SelectBrowseResult({ itemKey = itemKey(id, level), minPrice = 100 })
    s.settle()
  end
  function s.panel() return e.AuctionHouseToGoSidePanel end
  function s.view() return A.UI.AHPanel.view end
  function s.text() return table.concat(s.lines, "\n") end
  return s
end

-- ---------------------------------------------------------------------------
-- Opening on a click
-- ---------------------------------------------------------------------------
test("clicking an item in the Auction House opens a panel on its right edge, with that item's header, prices and history", function()
  local s = setup()
  s.open()
  H.eq(s.panel(), nil, "nothing is made until an item is clicked")
  s.click(12359)
  local p, v = s.panel(), s.view()
  H.truthy(p:IsShown())
  H.eq(p:GetParent(), s.ahf, "it belongs to the Auction House: it moves and hides with it")
  H.eq(plain(v.name:GetText()), "Thorium Bar")
  H.eq(plain(v.stat.lowest.value:GetText()), "1g 12s 40c")
  H.eq(#v.history.graph.layout.points, 5, "the price graph is drawn")
  H.truthy(p:GetLeft() >= s.ahf:GetRight(), "beside the Auction House, not over it")
  H.near(p:GetTop(), s.ahf:GetTop(), 0.5, "as tall as it")
  H.near(p:GetBottom(), s.ahf:GetBottom(), 0.5)
  H.eq(p:GetWidth(), s.A.UI.AHPanel.WIDTH)
  H.truthy(p:IsMouseEnabled(), "clicks on it do not reach the world behind")
  H.eq(s.browse, 1, "the game's own call went through")
end)

test("it has tabs for the history, your activity and where you own the item, as the window's panel does", function()
  local s = setup()
  s.open()
  s.click(12359)
  local v = s.view()
  for _, key in ipairs({ "history", "activity", "owned" }) do H.truthy(v.tabs.buttons[key], key) end
  v.tabs:Select("activity")
  s.settle()
  H.truthy(v.activity:IsShown())
  H.falsy(v.history:IsShown())
  H.truthy(Stub.within(v.content, s.panel()))
end)

test("clicking another item shows that one in the same panel", function()
  local s = setup()
  s.open()
  s.click(12359)
  local first, frame = s.view(), s.panel()
  s.click(10620)
  local v = s.view()
  H.truthy(v == first and s.panel() == frame, "the same panel, not a new one")
  H.eq(plain(v.name:GetText()), "Thorium Ore")
  H.eq(plain(v.stat.lowest.value:GetText()), "48s 10c")
  H.eq(#v.history.table.list.data, 2)
end)

test("an item picked to sell, and one picked in My Auctions, open it too", function()
  local s = setup()
  s.open()
  s.ahf:SetPostItem({ key = itemKey(10620) })
  s.settle()
  H.eq(plain(s.view().name:GetText()), "Thorium Ore")
  s.ahf.AuctionsFrame:SelectItemKey(itemKey(12363))
  s.settle()
  H.eq(plain(s.view().name:GetText()), "Arcane Crystal")
  H.eq({ s.posted, s.keys }, { 1, 1 }, "the game's own calls went through")
end)

-- what Auctionator sends for an item picked on its Selling tab: a posting item (Source/Groups/Utilities.lua ToPostingItem)
local function posting(id, level)
  return { itemID = id, itemLevel = level or 0, itemLink = "|cffffffff|Hitem:" .. id .. "::::::::60:::::::::|h[Item]|h|r" }
end

test("an item picked on Auctionator's Selling tab opens it, at the level it has", function()
  local s = setup({ bus = true })
  s.open()
  s.bus.fire("bag_item_clicked", posting(12363))
  s.settle()
  H.eq(plain(s.view().name:GetText()), "Arcane Crystal")
  s.bus.fire("bag_item_clicked", posting(19019, 60))
  s.settle()
  H.eq(s.view().history.variantKey, "g:19019:60")
end)

test("a row clicked in Auctionator's Shopping results opens its item, for an item and for a commodity", function()
  local s = setup({ bus = true })
  s.open()
  s.bus.fire("buy show item", { itemKey = itemKey(19019, 60) }, {})
  s.settle()
  H.eq(plain(s.view().name:GetText()), "Thunderfury")
  H.eq(s.view().history.variantKey, "g:19019:60")
  s.bus.fire("buy show commodity", { itemKey = itemKey(10620) }, { isCommodity = true })
  s.settle()
  H.eq(plain(s.view().name:GetText()), "Thorium Ore")
end)

test("listening to Auctionator is done once, however often the Auction House opens", function()
  local s = setup({ bus = true })
  s.open(); s.open(); s.open()
  for _, name in ipairs({ "bag_item_clicked", "buy show item", "buy show commodity" }) do
    H.eq(#s.bus.registered[name], 1, name)
  end
end)

test("what Auctionator sends that is not a pick is not heard: its search refreshes, junk, and a pet in a cage", function()
  local s = setup({ bus = true })
  s.open()
  H.eq(s.bus.registered["sell_search_start"], nil, "a refresh of its search is not a pick")
  H.nothrows(function()
    s.bus.fire("bag_item_clicked", nil)
    s.bus.fire("bag_item_clicked", "junk")
    s.bus.fire("bag_item_clicked", {})
    s.bus.fire("bag_item_clicked", { itemID = 82800, itemLevel = 0, itemLink = "|Hbattlepet:7:1:2:3:4:5:6|h[Pet]|h" })
    s.bus.fire("buy show item", nil)
    s.bus.fire("buy show item", {})
    s.bus.fire("buy show commodity", { itemKey = "junk" })
  end)
  H.eq(s.panel(), nil)
end)

test("an Auctionator whose selling events are not what they were is simply not listened to", function()
  local s = setup({ bus = true })
  s.env.Auctionator.Selling = nil
  H.nothrows(function() s.open() end)
  local t = setup({ bus = true })
  t.env.Auctionator.EventBus.Register = function() error("a different bus") end
  H.nothrows(function() t.open() end)
  t.click(12359)
  H.eq(plain(t.view().name:GetText()), "Thorium Bar", "the game's own hooks still work")
end)

test("things that are not an item the addon knows are ignored: pets, empty keys, nothing", function()
  local s = setup()
  s.open()
  H.nothrows(function()
    s.ahf:SelectBrowseResult({ itemKey = { itemID = 82800, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 7 } })
    s.ahf:SelectBrowseResult({ itemKey = {} })
    s.ahf:SelectBrowseResult({ itemKey = { itemID = 0 } })
    s.ahf:SelectBrowseResult({ itemKey = "junk" })
    s.ahf:SelectBrowseResult({})
    s.ahf:SelectBrowseResult(nil)
    s.ahf:SetPostItem({})
    s.ahf:SetPostItem({ key = false })
    s.ahf.AuctionsFrame:SelectItemKey(nil)
    s.settle()
  end)
  H.eq(s.panel(), nil, "no panel for any of them")
end)

test("a click on something the addon has no prices for still opens the panel, with dashes", function()
  local s = setup()
  s.open()
  s.click(99999)
  local v = s.view()
  H.truthy(s.panel():IsShown())
  H.eq(plain(v.stat.lowest.value:GetText()), "—")
end)

-- ---------------------------------------------------------------------------
-- Gear: the version that was clicked
-- ---------------------------------------------------------------------------
test("gear opens on the version with the level that was clicked, and a click without one goes back to the base", function()
  local s = setup()
  s.open()
  s.click(19019, 60)
  local v = s.view()
  H.eq(v.history.variantKey, "g:19019:60")
  H.eq(v.history.graph.layout.points[1].low, 5200000, "that version's own prices are drawn")
  s.click(19019, 0)
  H.eq(v.history.variantKey, "19019", "the base again")
  s.click(19019, 99)
  H.eq(v.history.variantKey, "19019", "a level with no prices of its own leaves it as it was")
  s.click(19019, 60)
  s.click(12359)
  H.falsy(v.history.variantCycle:IsShown(), "an item with one version has no selector")
  s.click(19019, 60)
  H.eq(v.history.variantKey, "g:19019:60", "and it opens on the clicked version again")
end)

-- ---------------------------------------------------------------------------
-- Closing, and the option
-- ---------------------------------------------------------------------------
test("the X is at the panel's top right and closes it until the next click", function()
  local s = setup()
  s.open()
  s.click(12359)
  local p, v = s.panel(), s.view()
  H.eq(v.backButton.label:GetText(), "x")
  H.truthy(Stub.within(v.backButton, p))
  H.truthy(v.backButton:GetRight() > p:GetRight() - 20, "at its right edge")
  H.truthy(v.backButton:GetTop() < p:GetTop() + 20, "at its top")
  v.backButton:Click()
  H.falsy(p:IsShown())
  s.A.Bus.Fire("DATA_RELOADED")
  s.A.Bus.Fire("WATCH_CHANGED")
  s.settle()
  H.falsy(p:IsShown(), "new prices do not bring it back")
  s.click(10620)
  H.truthy(p:IsShown())
  H.eq(plain(v.name:GetText()), "Thorium Ore")
end)

test("a panel the player closed stays closed until they pick an item again, in the Auction House or on Auctionator's tabs", function()
  local s = setup({ bus = true })
  s.open()
  s.bus.fire("bag_item_clicked", posting(12359))
  s.settle()
  s.view().backButton:Click()
  s.bus.fire("sell_search_start", itemKey(12359))        -- (Auctionator searches again after a post, and when it refreshes)
  s.A.Bus.Fire("DATA_RELOADED")
  s.settle()
  H.falsy(s.panel():IsShown(), "the x was meant")
  s.bus.fire("bag_item_clicked", posting(12359))
  s.settle()
  H.truthy(s.panel():IsShown(), "picking the item on the Selling tab again opens it")
  s.view().backButton:Click()
  s.bus.fire("buy show item", { itemKey = itemKey(12359) }, {})
  s.settle()
  H.truthy(s.panel():IsShown(), "so does a Shopping row")
  s.view().backButton:Click()
  s.click(12359)
  H.truthy(s.panel():IsShown(), "and a click in the Buy tab")
end)

test("it is on by default, and the option turns it off and on", function()
  local s = setup()
  H.eq(s.A.Get("ahPanel"), true)
  s.open()
  s.click(12359)
  local p = s.panel()
  H.truthy(p:IsShown())
  s.A.Set("ahPanel", false)
  H.falsy(p:IsShown(), "switching it off while it shows closes it")
  s.click(10620)
  H.falsy(p:IsShown(), "and a click opens nothing")
  s.A.Set("ahPanel", true)
  s.click(10620)
  H.truthy(p:IsShown())
  H.eq(plain(s.view().name:GetText()), "Thorium Ore")
end)

test("with the option off from the start, no panel is even made", function()
  local s = setup({ off = true })
  s.open()
  s.click(12359)
  s.ahf:SetPostItem({ key = itemKey(10620) })
  H.eq(s.panel(), nil)
  H.eq(s.A.UI.AHPanel.DebugLines()[1], "Auction House panel: switched off in the options")
end)

test("closing the Auction House hides the panel, and it stays hidden when the Auction House is opened again", function()
  local s = setup()
  s.open()
  s.click(12359)
  s.A.FireEvent("AUCTION_HOUSE_CLOSED")
  H.falsy(s.panel():IsShown())
  s.open()
  H.falsy(s.panel():IsShown(), "no item has been clicked in this visit")
  s.click(12359)
  H.truthy(s.panel():IsShown())
end)

-- ---------------------------------------------------------------------------
-- Where it goes
-- ---------------------------------------------------------------------------
test("with no room on the right of the Auction House the panel goes on its left, and back when there is room again", function()
  local s = setup()
  s.open()
  s.ahf:ClearAllPoints()
  s.ahf:SetPoint("TOPRIGHT", s.env.UIParent, "TOPRIGHT", -10, -100)
  s.click(12359)
  local p = s.panel()
  H.truthy(p:GetRight() <= s.ahf:GetLeft() + 0.5, "on the left")
  H.truthy(p:GetLeft() >= 0, "and on the screen")
  s.ahf:ClearAllPoints()
  s.ahf:SetPoint("CENTER", s.env.UIParent, "CENTER", 0, 0)
  s.click(12359)
  H.truthy(p:GetLeft() >= s.ahf:GetRight() - 0.5, "on the right again")
end)

test("with room on neither side it stays on the right", function()
  local s = setup()
  s.open()
  s.ahf:SetSize(1800, 538)
  s.click(12359)
  H.truthy(s.panel():GetLeft() >= s.ahf:GetRight() - 0.5)
end)

-- ---------------------------------------------------------------------------
-- Its own item, beside the window's
-- ---------------------------------------------------------------------------
test("the panel and the window show different items at once, and clicking in the Auction House does not move the window's", function()
  local s = setup()
  local win = Boot.open(s.A, s.env)
  s.A.Controller.Select(10620)
  s.settle()
  s.open()
  s.click(12359)
  H.eq(s.A.Controller.state.selected, 10620, "the window keeps its own item")
  H.eq(plain(win.itemView.name:GetText()), "Thorium Ore")
  H.eq(plain(s.view().name:GetText()), "Thorium Bar")
  s.A.Controller.Select(12363)
  s.settle()
  H.eq(plain(win.itemView.name:GetText()), "Arcane Crystal")
  H.eq(plain(s.view().name:GetText()), "Thorium Bar", "and the window's choice does not move the panel's")
end)

test("the panel is not redrawn for the window's choices, nor while it is closed", function()
  local s = setup()
  local win = Boot.open(s.A, s.env)
  s.open()
  s.click(12359)
  local history = s.view().history
  local real, drawn = s.A.UI.TabHistory.Update, 0
  s.A.UI.TabHistory.Update = function(view, ...)
    if view == history then drawn = drawn + 1 end
    return real(view, ...)
  end
  s.A.Controller.Select(10620)
  s.settle()
  H.eq(drawn, 0, "the window's selection is not the panel's")
  s.A.Bus.Fire("DATA_RELOADED")
  H.eq(drawn, 1, "new data is")
  s.view().backButton:Click()
  s.A.Bus.Fire("DATA_RELOADED")
  s.A.Bus.Fire("LEDGER_UPDATED")
  H.eq(drawn, 1, "but not while the panel is closed: it is drawn when it opens again")
  s.click(12359)
  H.eq(drawn, 2)
end)

test("the Watch button on the panel watches its own item, and the window's button follows when it shows the same one", function()
  local s = setup()
  local win = Boot.open(s.A, s.env)
  s.A.Controller.Select(12359)
  s.settle()
  s.open()
  s.click(12359)
  local v = s.view()
  H.falsy(s.A.History.IsWatched(12359))
  v.watchButton:Click()
  H.truthy(s.A.History.IsWatched(12359))
  H.eq(v.watchButton.label:GetText(), "Watching")
  H.eq(win.itemView.watchButton.label:GetText(), "Watching", "the window's too")
  s.A.Controller.Select(nil)
  s.settle()
  v.watchButton:Click()
  H.falsy(s.A.History.IsWatched(12359), "with nothing selected in the window it still works")
end)

test("the Link button on the panel links its own item", function()
  local linked = {}
  local s = setup()
  s.env.ChatEdit_InsertLink = function(l) linked[#linked + 1] = l; return true end
  s.open()
  s.click(12359)
  s.view().linkButton:Click()
  H.truthy(linked[1] and linked[1]:find("Hitem:12359", 1, true))
end)

test("new prices from a scan reach the panel while it shows", function()
  local s = setup()
  s.open()
  s.click(12359)
  local v = s.view()
  H.eq(plain(v.stat.quantity.value:GetText()), "44 / —")
  Boot.scan(s.A, s.env, { ["12359"] = { { price = 11240, available = 5 }, { price = 11900, available = 35 } } })
  s.flush()
  H.eq(plain(v.stat.quantity.value:GetText()), "40 / 5")
end)

-- ---------------------------------------------------------------------------
-- Never in the game's way
-- ---------------------------------------------------------------------------
test("the hooks are made once, however often the Auction House opens", function()
  local s = setup()
  local detail = s.A.UI.Detail
  local real, drawn = detail.UpdateView, 0
  detail.UpdateView = function(iv, ...)
    if iv == s.A.UI.AHPanel.view then drawn = drawn + 1 end
    return real(iv, ...)
  end
  s.open(); s.open(); s.open()
  s.click(12359)
  H.eq(drawn, 1, "one click, one draw")
  H.eq(s.browse, 1)
end)

test("an error while the panel draws never reaches the Auction House's own call", function()
  local s = setup()
  s.open()
  s.A.UI.Detail.UpdateView = function() error("a panel that cannot draw") end
  H.nothrows(function() s.ahf:SelectBrowseResult({ itemKey = itemKey(12359) }) end)
  H.nothrows(function() s.ahf:SetPostItem({ key = itemKey(12359) }) end)
  H.nothrows(function() s.ahf.AuctionsFrame:SelectItemKey(itemKey(12359)) end)
  H.eq({ s.browse, s.posted, s.keys }, { 1, 1, 1 })
  H.truthy(s.A.UI.AHPanel.lastError, "kept for /ahtg debug")
end)

test("an Auction House that is made after the first try gets its hooks when it appears", function()
  local s = setup({ late = true })
  s.A.FireEvent("AUCTION_HOUSE_SHOW")          -- (no frame yet: it tries again a moment later)
  H.nothrows(function() s.A.UI.AHPanel.DebugLines() end)
  s.make()
  s.flush()
  s.click(12359)
  H.truthy(s.panel():IsShown())
end)

test("the newer opening event installs the hooks too", function()
  local s = setup()
  s.A.FireEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 21)
  s.flush()
  s.click(12359)
  H.truthy(s.panel():IsShown())
end)

test("a client with no hooksecurefunc gets no panel, and says why in the diagnostics", function()
  local s = setup({ noHook = true })
  H.nothrows(function() s.open() end)
  s.ahf:SelectBrowseResult({ itemKey = itemKey(12359) })
  H.eq(s.panel(), nil)
  local text = table.concat(s.A.Debug.Lines(), "\n")
  H.truthy(text:find("Auction House panel: not hooked", 1, true), text)
  H.truthy(text:find("this client has no hooksecurefunc", 1, true), text)
end)

test("the diagnostics say the panel is hooked once it is", function()
  local s = setup()
  s.open()
  local text = table.concat(s.A.Debug.Lines(), "\n")
  H.truthy(text:find("Auction House panel: ok", 1, true), text)
end)

test("a game with no Auction House frame at all does nothing and breaks nothing", function()
  local s = setup({ late = true })
  H.nothrows(function() s.open() end)
  H.eq(s.panel(), nil)
  local text = table.concat(s.A.UI.AHPanel.DebugLines(), "\n")
  H.truthy(text:find("not hooked", 1, true), text)
end)

test("the room on each side is measured in screen pixels, whatever the Auction House's scale", function()
  local s = setup()
  s.open()
  s.ahf.GetEffectiveScale = function() return 1.5 end          -- the Auction House is drawn half as big again as the screen's own scale
  s.ahf:ClearAllPoints()
  s.ahf:SetPoint("TOPLEFT", s.env.UIParent, "TOPLEFT", 100, -100)
  s.ahf:SetSize(1000, 538)       -- (1500 pixels wide on the screen: right edge at 1650 of 1920, and 342 * 1.5 = 513 would not fit)
  s.click(12359)
  H.truthy(s.panel():GetLeft() >= s.ahf:GetRight() - 0.5, "no room on the left either (150 pixels): it stays on the right")
  s.ahf:ClearAllPoints()
  s.ahf:SetPoint("TOPLEFT", s.env.UIParent, "TOPLEFT", 500, -100)     -- right edge at 750 * ... = 1500 + 750 = 2250: off the screen; 500 * 1.5 = 750 free on the left
  s.click(12359)
  H.truthy(s.panel():GetRight() <= s.ahf:GetLeft() + 0.5, "750 pixels free on the left: it goes there")
end)

test("a panel that failed to build is built again at the next click, not left dead", function()
  local s = setup()
  s.open()
  local real = s.A.UI.Detail.NewView
  local fail = true
  s.A.UI.Detail.NewView = function(...)
    if fail then error("a view that cannot be made") end
    return real(...)
  end
  H.nothrows(function() s.ahf:SelectBrowseResult({ itemKey = itemKey(12359) }) end)
  H.eq(s.view(), nil)
  fail = false
  local frame = s.panel()
  s.click(12359)
  H.truthy(s.view() and s.panel():IsShown())
  H.eq(s.panel(), frame, "into the frame that was already made, not a second")
  H.eq(plain(s.view().name:GetText()), "Thorium Bar")
end)

test("the graph's range is the setting, shared by the panel and the window", function()
  local s = setup()
  local win = Boot.open(s.A, s.env)
  s.A.Controller.Select(12359)
  s.settle()
  s.open()
  s.click(12359)
  H.eq(s.view().history.range, 21)
  s.view().history.rangeButtons[90]:Click()
  H.eq(s.A.Get("historyRange"), 90)
  s.A.Bus.Fire("DATA_RELOADED")
  s.settle()
  H.eq(win.itemView.history.range, 90, "the window follows the next time it draws")
  H.truthy(win.itemView.history.rangeButtons[90].active)
end)

test("the chart in the panel is candles, with its style buttons and caption inside the panel's narrow width, and the style is shared", function()
  local s = setup()
  local win = Boot.open(s.A, s.env)
  s.A.Controller.Select(12359)
  s.settle()
  s.open()
  s.click(12359)
  local p, g = s.panel(), s.view().history.graph
  H.eq(g.layout.style, "candles")
  H.eq(g.bodies.used, 5)
  for name, b in pairs(g.styleButtons) do
    H.truthy(Stub.within(b, p), name .. " button is inside the panel")
    H.falsy(Stub.overlaps(b, g.plot), name .. " button is clear of the plot")
  end
  H.falsy(Stub.overlaps(g.styleButtons.candles, g.styleButtons.line))
  H.truthy(Stub.within(g.caption, p))
  H.falsy(Stub.overlaps(g.caption, g.styleButtons.candles))
  H.falsy(Stub.overlaps(g.styleButtons.candles, s.view().history.rangeRow), "nor over the range buttons")
  H.truthy(g.plot:GetWidth() > 150 and g.plot:GetHeight() >= 60, "a plot worth drawing in")
  g.styleButtons.line:Click()
  H.eq(s.A.Get("chartStyle"), "line")
  s.A.Bus.Fire("DATA_RELOADED")
  s.settle()
  H.eq(win.itemView.history.graph.layout.style, "line", "the window follows the next time it draws")
  H.truthy(win.itemView.history.graph.styleButtons.line.active)
end)

test("the option is in the options dialog, and its box turns the panel off", function()
  local s = setup()
  s.A.UI.Settings.Toggle()
  local S = s.A.UI.Settings
  H.truthy(S.ahPanelCheck.check:IsShown(), "on")
  S.ahPanelCheck:Click()
  H.eq(s.A.Get("ahPanel"), false)
  H.falsy(S.ahPanelCheck.check:IsShown())
  S.ahPanelCheck:Click()
  H.eq(s.A.Get("ahPanel"), true)
end)
