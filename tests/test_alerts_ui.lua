local H = require("harness")
local Boot = require("boot_ui")
local Stub = require("ui_stub")
local test = H.test

-- Price alerts as the player meets them (Data/Alerts.lua is tested in test_alerts.lua): how they are told (UI/AlertToast.lua: chat, a message
-- on screen, a sound), how they are set (UI/AlertEditor.lua, from the item view's Alert button and from a click on its price chart),
-- and where they are listed (the Overview). Thorium Bar 12359 is 1g 12s 40c, Thorium Ore 10620 is 48s 10c.

local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- The game, started, with chat captured and a sound kit; `said` is what was printed, `sounds` what was played.
local function world(o)
  o = o or {}
  local A, env = Boot.boot(o.boot)
  local said, sounds = {}, {}
  env.print = function(m) said[#said + 1] = plain(tostring(m)) end
  if o.sound ~= false then
    env.SOUNDKIT = { UI_BNET_TOAST = 18019, RAID_WARNING = 8959 }
    env.PlaySound = function(id) sounds[#sounds + 1] = id end
  end
  A.Alerts.Reset()
  env.C_Timer.queue = {}
  -- The fake timers run everything queued when they are flushed, however long it was set for; the message's own timer (what takes it
  -- down) is kept apart, so a flush after a scan does not take down what the scan showed.
  local timer, held = env.C_Timer, {}
  local after = timer.After
  timer.After = function(sec, fn)
    if sec == A.UI.AlertToast.DURATION then held[#held + 1] = fn else after(sec, fn) end
  end
  env.heldTimers = held
  return A, env, said, sounds
end

local function open(o)
  local A, env, said, sounds = world(o)
  local win = Boot.open(A, env)
  return A, env, win, said, sounds
end

local function choose(A, env, id)
  A.Controller.Select(id)
  env.C_Timer.flush()
  Stub.settle(env)
end

local function contains(text, needle) return text:find(needle, 1, true) ~= nil end

-- ---------------------------------------------------------------------------
-- The game with alerts in it
-- ---------------------------------------------------------------------------
test("alerts are part of the addon: saved defaults, settings and the pieces", function()
  local A, env, leaks = Boot.boot()
  for _, name in ipairs(leaks) do H.falsy(name:find("Alert"), "the alert pieces make no globals at load: " .. name) end
  H.truthy(A.Alerts and A.UI.AlertToast and A.UI.AlertEditor)
  H.eq(A.db.alerts, { realms = {} })
  for _, key in ipairs({ "alertChat", "alertToast", "alertSound" }) do
    H.eq(A.db.settings[key], true, key .. " starts on")
  end
  local old = A.InitDB({ version = 3, settings = { tooltips = true }, ledger = { entries = {}, seq = 0 } })
  H.eq(old.alerts, { realms = {} }, "a saved file from before gets them")
  H.eq(old.settings.alertChat, true)
  H.eq(old.settings.tooltips, true, "and keeps its own")
  H.eq(old.version, 3, "the saved file's version has not changed")
end)

test("the alerts are loaded with the saved file, and a damaged one is cleaned up", function()
  local first = Boot.boot()
  local market = first.ScanStore.Bucket()
  local B = Boot.boot({ saved = { alerts = { realms = { [market] = {
    [12359] = { below = 9000, hit = "below" },
    [10620] = { below = "cheap" },
    [12363] = { below = 5000, above = 4000 },
  } } } } })
  H.eq(B.Alerts.List(), { 12359 }, "the one that is an alert")
  local below, above, hit = B.Alerts.Get(12359)
  H.eq(below, 9000)
  H.eq(above, nil)
  H.eq(hit, "below", "with what it had told")
end)

-- ---------------------------------------------------------------------------
-- Being told
-- ---------------------------------------------------------------------------
test("a scan that finds the price at the line says so in chat, on screen and with a sound", function()
  local A, env, said, sounds = world()
  A.Alerts.Set(12359, 11000)
  Boot.scan(A, env, { ["12359"] = { { price = 10900, available = 5 }, { price = 11900, available = 35 } } })
  H.eq(#said, 1)
  H.truthy(contains(said[1], "Price alert:"), said[1])
  H.truthy(contains(said[1], A.UI.Results.ItemLink(12359)) or contains(said[1], "Thorium Bar"), "the item, as a link: " .. said[1])
  H.truthy(contains(said[1], "1g 9s"), "the price: " .. said[1])
  H.truthy(contains(said[1], "at or below your 1g 10s alert"), said[1])
  H.truthy(A.UI.AlertToast.frame:IsShown(), "on screen")
  H.eq(sounds, { 18019 }, "and a sound, once")
end)

test("the chat line says which way the price crossed", function()
  local A = world()
  local lines = A.UI.AlertToast.Lines({
    { id = 12359, side = "below", price = 10900, limit = 11000 },
    { id = 10620, side = "above", price = 5200, limit = 5000 },
  })
  H.eq(#lines, 2)
  H.truthy(contains(plain(lines[1]), "Price alert: "), plain(lines[1]))
  H.truthy(contains(plain(lines[1]), " is 1g 9s, at or below your 1g 10s alert."), plain(lines[1]))
  H.truthy(contains(plain(lines[2]), " is 52s, at or above your 50s alert."), plain(lines[2]))
end)

test("a long list of alerts is cut short in chat and says how many were left out", function()
  local A = world()
  local list = {}
  for i = 1, 7 do list[i] = { id = 12359, side = "below", price = 100 + i, limit = 200 } end
  local lines = A.UI.AlertToast.Lines(list)
  H.eq(#lines, A.UI.AlertToast.MAX_CHAT + 1)
  H.truthy(contains(plain(lines[#lines]), "and 2 more price alerts"), plain(lines[#lines]))
  list[7] = nil
  lines = A.UI.AlertToast.Lines(list)
  H.truthy(contains(plain(lines[#lines]), "and 1 more price alert,"), "one is not plural: " .. plain(lines[#lines]))
  H.eq(#A.UI.AlertToast.Lines({ list[1] }), 1, "one is one line")
  H.eq(#A.UI.AlertToast.Lines({}), 0)
end)

test("each way of being told can be turned off", function()
  local A, env, said, sounds = world()
  A.Alerts.Set(12359, 11000)
  local scan = function(price) Boot.scan(A, env, { ["12359"] = { { price = price, available = 5 } } }) end
  A.db.settings.alertChat = false
  scan(10900)
  H.eq(#said, 0, "not in chat")
  H.truthy(A.UI.AlertToast.frame:IsShown())
  H.eq(#sounds, 1)
  A.UI.AlertToast.Hide()
  A.Alerts.Set(12359, 11000)
  A.db.settings.alertChat, A.db.settings.alertToast = true, false
  scan(10900)
  H.eq(#said, 1)
  H.falsy(A.UI.AlertToast.frame and A.UI.AlertToast.frame:IsShown(), "not on screen")
  H.eq(#sounds, 2)
  A.Alerts.Set(12359, 11000)
  A.db.settings.alertToast, A.db.settings.alertSound = true, false
  scan(10900)
  H.eq(#sounds, 2, "not with a sound")
  H.eq(#said, 2)
  A.Alerts.Set(12359, 11000)
  A.db.settings.alertChat, A.db.settings.alertToast = false, false
  scan(10900)
  H.eq(#said, 2, "and with all three off it is silent")
  H.eq(select(3, A.Alerts.Get(12359)), "below", "though the alert still counts as gone off")
end)

test("the sound is the game's toast sound, falls back to its alert sound, and never breaks anything", function()
  local A, env, _, sounds = world()
  A.UI.AlertToast.Sound()
  H.eq(sounds, { 18019 })
  env.SOUNDKIT = { RAID_WARNING = 8959 }
  A.UI.AlertToast.Sound()
  H.eq(sounds, { 18019, 8959 })
  env.SOUNDKIT = {}
  A.UI.AlertToast.Sound()
  H.eq(#sounds, 2, "no sound known: none")
  env.SOUNDKIT = nil
  H.nothrows(function() A.UI.AlertToast.Sound() end)
  env.SOUNDKIT = { UI_BNET_TOAST = 18019 }
  env.PlaySound = function() error("no sound") end
  H.nothrows(function() A.UI.AlertToast.Sound() end)
  env.PlaySound = nil
  H.nothrows(function() A.UI.AlertToast.Sound() end)
end)

test("what went off is shown on screen: the item, its price and the line it crossed", function()
  local A, env = world()
  A.UI.AlertToast.Show({ { id = 12359, side = "below", price = 10900, limit = 11000 }, { id = 10620, side = "above", price = 5200, limit = 5000 } })
  local f = A.UI.AlertToast.frame
  H.truthy(f:IsShown())
  H.eq(plain(f.title:GetText()), "2 price alerts")
  H.eq(plain(f.rows[1].name:GetText()), "Thorium Bar")
  H.eq(plain(f.rows[1].price:GetText()), "1g 9s")
  H.eq(plain(f.rows[1].phrase:GetText()), "at or below 1g 10s")
  H.eq(plain(f.rows[2].name:GetText()), "Thorium Ore")
  H.eq(plain(f.rows[2].phrase:GetText()), "at or above 50s")
  H.truthy(f.rows[1]:IsShown() and f.rows[2]:IsShown())
  H.falsy(f.rows[3] and f.rows[3]:IsShown(), "only as many rows as alerts")
  H.falsy(f.more:IsShown())
  H.truthy(Stub.within(f, env.UIParent), "on the screen")
  A.UI.AlertToast.Show({ { id = 12359, side = "below", price = 10900, limit = 11000 } })
  H.eq(plain(f.title:GetText()), "Price alert", "one alert, one: the same frame shows what is newest")
  H.falsy(f.rows[2]:IsShown())
end)

test("a long list on screen shows the first few and counts the rest", function()
  local A = world()
  local list = {}
  for i = 1, 6 do list[i] = { id = 12359, side = "below", price = 100 + i, limit = 200 } end
  A.UI.AlertToast.Show(list)
  local f = A.UI.AlertToast.frame
  H.eq(plain(f.title:GetText()), "6 price alerts")
  for i = 1, A.UI.AlertToast.MAX_ROWS do H.truthy(f.rows[i]:IsShown(), "row " .. i) end
  H.falsy(f.rows[A.UI.AlertToast.MAX_ROWS + 1] and f.rows[A.UI.AlertToast.MAX_ROWS + 1]:IsShown())
  H.truthy(f.more:IsShown())
  H.eq(plain(f.more:GetText()), "and 2 more")
end)

test("the message goes away by itself, and a newer one is not taken down by an older one's timer", function()
  local A, env = world()
  local held = env.heldTimers
  local one = { { id = 12359, side = "below", price = 10900, limit = 11000 } }
  A.UI.AlertToast.Show(one)
  local f = A.UI.AlertToast.frame
  A.UI.AlertToast.Show(one)
  H.eq(#held, 2, "each message set its own timer")
  held[1]()
  H.truthy(f:IsShown(), "the first message's time is up, but the second is newer")
  held[2]()
  H.falsy(f:IsShown(), "and goes when its own is")
end)

test("a click on an alert opens the item; a right click puts the message away", function()
  local A, env = world()
  A.UI.AlertToast.Show({ { id = 12359, side = "below", price = 10900, limit = 11000 }, { id = 10620, side = "below", price = 100, limit = 200 } })
  local f = A.UI.AlertToast.frame
  Stub.fire(f.rows[2], "OnClick", "LeftButton")
  H.eq(A.Controller.state.selected, 10620, "that row's item")
  H.truthy(A.UI.Window.Get():IsShown(), "in the window")
  H.truthy(f:IsShown(), "the message stays, for the other items")
  Stub.fire(f.rows[1], "OnClick", "LeftButton")
  H.eq(A.Controller.state.selected, 12359)
  Stub.fire(f.rows[1], "OnClick", "RightButton")
  H.falsy(f:IsShown(), "put away")
  H.eq(A.Controller.state.selected, 12359, "without opening anything")
  A.UI.AlertToast.Show({ { id = 12359, side = "below", price = 10900, limit = 11000 } })
  Stub.fire(f, "OnMouseUp", "RightButton")
  H.falsy(f:IsShown(), "a right click anywhere on it")
end)

test("with the game's Auction House open, the item opens in the panel beside it; otherwise in the window", function()
  local A, env = world()
  local shown
  A.UI.AHPanel.Show = function(id) shown = id end
  env.AuctionHouseFrame = { IsShown = function() return true end }
  A.UI.AlertToast.Open(10620)
  H.eq(shown, 10620)
  H.eq(A.Controller.state.selected, nil, "the window is left alone")
  A.db.settings.ahPanel = false
  A.UI.AlertToast.Open(12359)
  H.eq(A.Controller.state.selected, 12359, "with the panel turned off: the window")
  A.db.settings.ahPanel = true
  shown = nil
  env.AuctionHouseFrame = { IsShown = function() return false end }
  A.UI.AlertToast.Open(10620)
  H.eq(shown, nil, "an Auction House that is closed has no panel to show")
  H.eq(A.Controller.state.selected, 10620)
end)

test("a fault in telling the player does not reach the scan, or the other ways of telling", function()
  local A, env, said, sounds = world()
  A.Alerts.Set(12359, 11000)
  A.UI.Results.ItemLink = function() error("no link") end
  H.nothrows(function() Boot.scan(A, env, { ["12359"] = { { price = 10900, available = 5 } } }) end)
  H.eq(select(3, A.Alerts.Get(12359)), "below", "the alert was still counted")
  H.eq(#said, 0, "chat could not be told")
  H.truthy(A.UI.AlertToast.frame:IsShown(), "but the screen was")
  H.eq(#sounds, 1, "and the sound played")
end)

-- ---------------------------------------------------------------------------
-- Setting an alert
-- ---------------------------------------------------------------------------
test("the editor opens for an item, with its price now, and nothing in the boxes of an item with no alert", function()
  local A, env = world()
  local E = A.UI.AlertEditor
  E.Open(12359)
  H.truthy(E.frame:IsShown())
  H.eq(E.itemID, 12359)
  H.truthy(contains(plain(E.title:GetText()), "Thorium Bar"), plain(E.title:GetText()))
  H.truthy(contains(plain(E.now:GetText()), "1g 12s 40c"), plain(E.now:GetText()))
  H.eq(E.belowBox:GetText(), "")
  H.eq(E.aboveBox:GetText(), "")
  H.falsy(E.removeButton:IsEnabled(), "nothing to remove")
  H.eq(E.error:GetText(), "")
  H.truthy(Stub.within(E.frame, env.UIParent), "on the screen")
  H.truthy(E.frame:IsClampedToScreen())
  local special = false
  for _, name in ipairs(env.UISpecialFrames) do if name == E.NAME then special = true end end
  H.truthy(special, "Escape closes it")
end)

test("an item that has an alert shows it, in the way it is typed", function()
  local A, env = world()
  A.Alerts.Set(12359, 10000, 125003)
  A.UI.AlertEditor.Open(12359)
  local E = A.UI.AlertEditor
  H.eq(E.belowBox:GetText(), "1g")
  H.eq(E.aboveBox:GetText(), "12g 50s 3c")
  H.truthy(E.removeButton:IsEnabled())
end)

test("saving sets the alert, closes the editor and says what it will do", function()
  local A, env, said = world()
  local E = A.UI.AlertEditor
  E.Open(12359)
  E.belowBox:SetText("1g")
  E.aboveBox:SetText("2g 50s")
  E.saveButton:Click()
  local below, above = A.Alerts.Get(12359)
  H.eq(below, 10000)
  H.eq(above, 25000)
  H.falsy(E.frame:IsShown())
  H.eq(#said, 1)
  H.truthy(contains(said[1], "at or below 1g, at or above 2g 50s"), said[1])
  H.falsy(contains(said[1], "scan will tell"), "the price is not at either line: " .. said[1])
end)

-- (not "the next scan": a high price is called only by a scan that has seen every listing, and the price now may be one that alerts
-- do not look at)
test("an alert set where the price already is says a scan will tell", function()
  local A, env, said = world()
  local E = A.UI.AlertEditor
  E.Open(12359)
  E.belowBox:SetText("2g")
  E.saveButton:Click()
  H.truthy(contains(said[1], "It is 1g 12s 40c now"), said[1])
  H.truthy(contains(said[1], "a scan will tell you"), said[1])
  H.falsy(contains(said[1], "next scan"), said[1])
end)

test("a price that cannot be read, or lines that cannot be right, are explained and nothing is saved", function()
  local A, env, said = world()
  local E = A.UI.AlertEditor
  E.Open(12359)
  E.belowBox:SetText("abc")
  E.saveButton:Click()
  H.truthy(E.frame:IsShown(), "stays open")
  H.truthy(contains(plain(E.error:GetText()), '"abc"'), plain(E.error:GetText()))
  H.truthy(contains(plain(E.error:GetText()), "12g 50s"), "with an example: " .. plain(E.error:GetText()))
  H.falsy(A.Alerts.Has(12359))

  E.belowBox:SetText("3g")
  E.aboveBox:SetText("2g")
  E.saveButton:Click()
  H.truthy(contains(plain(E.error:GetText()), "under"), plain(E.error:GetText()))
  H.falsy(A.Alerts.Has(12359))

  E.belowBox:SetText("")
  E.aboveBox:SetText("")
  E.saveButton:Click()
  H.truthy(contains(plain(E.error:GetText()), "one or both"), plain(E.error:GetText()))

  E.belowBox:SetText("1g")
  E.aboveBox:SetText("x")
  E.saveButton:Click()
  H.truthy(contains(plain(E.error:GetText()), '"x"'), "the box that is wrong")
  H.eq(#said, 0, "nothing was said in chat")

  E.aboveBox:SetText("")
  E.saveButton:Click()
  H.eq(E.error:GetText(), "")
  H.eq((A.Alerts.Get(12359)), 10000)
end)

test("an error is gone when the editor is opened again", function()
  local A, env = world()
  local E = A.UI.AlertEditor
  E.Open(12359)
  E.belowBox:SetText("abc")
  E.saveButton:Click()
  E.Open(10620)
  H.eq(E.error:GetText(), "")
  H.eq(E.belowBox:GetText(), "", "and the boxes are the new item's")
  H.eq(E.itemID, 10620)
end)

test("an error stays while the boxes are filled in by code, and goes when the player types", function()
  local A, env = world()
  local E = A.UI.AlertEditor
  E.Open(12359)
  E.saveButton:Click()
  H.truthy(contains(plain(E.error:GetText()), "one or both"))
  E.belowBox:SetText("1g")
  H.truthy(E.error:GetText() ~= "", "text put in by code is not the player correcting it")
  Stub.fire(E.belowBox.edit, "OnTextChanged", true)
  H.eq(E.error:GetText(), "", "typing is")
end)

test("opening the editor again clears an error, even when its boxes end up as they were", function()
  local A, env = world()
  local E = A.UI.AlertEditor
  E.Open(12359)
  E.saveButton:Click()
  H.truthy(E.error:GetText() ~= "")
  E.Open(12359)
  H.eq(E.error:GetText(), "")
end)

test("removing takes the alert away and says so", function()
  local A, env, said = world()
  A.Alerts.Set(12359, 10000)
  local E = A.UI.AlertEditor
  E.Open(12359)
  E.removeButton:Click()
  H.falsy(A.Alerts.Has(12359))
  H.falsy(E.frame:IsShown())
  H.truthy(contains(said[1], "removed"), said[1])
end)

test("cancel closes the editor and changes nothing", function()
  local A, env, said = world()
  A.Alerts.Set(12359, 10000)
  local E = A.UI.AlertEditor
  E.Open(12359)
  E.belowBox:SetText("5g")
  E.cancelButton:Click()
  H.falsy(E.frame:IsShown())
  H.eq((A.Alerts.Get(12359)), 10000)
  H.eq(#said, 0)
end)

test("Enter in a box saves", function()
  local A, env = world()
  local E = A.UI.AlertEditor
  E.Open(12359)
  E.belowBox:SetText("90s")
  Stub.fire(E.belowBox.edit, "OnEnterPressed")
  H.eq((A.Alerts.Get(12359)), 9000)
  H.falsy(E.frame:IsShown())
end)

test("Enter saves when the box it is pressed in is the empty one", function()
  local A, env = world()
  local E = A.UI.AlertEditor
  E.Open(12359)
  E.aboveBox:SetText("2g")
  Stub.fire(E.belowBox.edit, "OnEnterPressed")
  H.eq(select(2, A.Alerts.Get(12359)), 20000, "an alert for a high price only")
  H.falsy(E.frame:IsShown())
  E.Open(12359)
  E.aboveBox:SetText("")
  Stub.fire(E.aboveBox.edit, "OnEnterPressed")
  H.truthy(E.frame:IsShown(), "two empty boxes are not saved")
  H.eq(E.error:GetText(), "Enter a price in one or both boxes.")
end)

test("a click on the chart offers the price clicked, on the side of the price now it falls on", function()
  local A, env = world()
  local E = A.UI.AlertEditor
  E.Open(12359, { price = 9000 })
  H.eq(E.belowBox:GetText(), "90s", "under the price now: at or below")
  H.eq(E.aboveBox:GetText(), "")
  E.Open(12359, { price = 13000 })
  H.eq(E.aboveBox:GetText(), "1g 30s", "over it: at or above")
  H.eq(E.belowBox:GetText(), "")
  A.Alerts.Set(12359, 5000)
  E.Open(12359, { price = 13000 })
  H.eq(E.belowBox:GetText(), "50s", "the other line is kept")
  H.eq(E.aboveBox:GetText(), "1g 30s")
  E.Open(12359, { price = 11240 })
  H.eq(E.belowBox:GetText(), "1g 12s", "a price that is the price now is a low price, and it was rounded")
  H.eq(E.aboveBox:GetText(), "")
end)

test("a price from a click is rounded to three digits, and never to nothing", function()
  local A = world()
  local E = A.UI.AlertEditor
  H.eq(E.RoundPrice(11237), 11200)
  H.eq(E.RoundPrice(8432100), 8430000)
  H.eq(E.RoundPrice(999), 999)
  H.eq(E.RoundPrice(1000), 1000)
  H.eq(E.RoundPrice(1234567), 1230000)
  H.eq(E.RoundPrice(0.4), 1, "at least a copper")
  H.eq(E.RoundPrice(12.6), 13)
  H.eq(E.RoundPrice(A.Alerts.MAX_PRICE * 2), A.Alerts.MAX_PRICE, "and never more than the most there can be")
  H.eq(E.RoundPrice(math.huge), A.Alerts.MAX_PRICE, "an infinite price is held to the most there can be, not looped over")
  H.eq(E.RoundPrice(-math.huge), 1, "and a negative one is the least there can be")
  H.eq(E.RoundPrice(-5), 1)
  H.eq(E.RoundPrice(0 / 0), nil)
  H.eq(E.RoundPrice("x"), nil)
end)

test("a click on a chart for an item with no price now offers a low price", function()
  local A, env = world()
  local E = A.UI.AlertEditor
  E.Open(88888, { price = 5000 })
  H.eq(E.belowBox:GetText(), "50s")
  H.truthy(contains(plain(E.now:GetText()), "—") or E.now:GetText() == "", "no price to say")
end)

test("there is one editor: opening it for another item moves it", function()
  local A, env = world()
  local E = A.UI.AlertEditor
  E.Open(12359)
  local frame = E.frame
  E.Open(10620)
  H.truthy(frame == E.frame)
  H.truthy(contains(plain(E.title:GetText()), "Thorium Ore"), plain(E.title:GetText()))
  E.Close()
  H.falsy(frame:IsShown())
  H.nothrows(function() E.Close() end)
end)

-- ---------------------------------------------------------------------------
-- The item view
-- ---------------------------------------------------------------------------
test("the item view has an Alert button that shows whether the item has an alert, and opens the editor", function()
  local A, env, win = open()
  choose(A, env, 12359)
  local iv = win.itemView
  H.truthy(iv.alertButton, "a button")
  H.eq(plain(iv.alertButton.label:GetText()), "Alert")
  H.falsy(iv.alertButton.active)
  H.truthy(contains(iv.alertButton.tip, "price alert"), iv.alertButton.tip)
  iv.alertButton:Click()
  H.truthy(A.UI.AlertEditor.frame:IsShown())
  H.eq(A.UI.AlertEditor.itemID, 12359, "for the item the view shows")
  A.Alerts.Set(12359, 10000, 20000)
  H.eq(plain(iv.alertButton.label:GetText()), "Alert on")
  H.truthy(iv.alertButton.active)
  H.truthy(contains(iv.alertButton.tip, "at or below 1g, at or above 2g"), iv.alertButton.tip)
  A.Alerts.Clear(12359)
  H.eq(plain(iv.alertButton.label:GetText()), "Alert")
  H.falsy(iv.alertButton.active)
end)

test("the button follows the item the view shows", function()
  local A, env, win = open()
  A.Alerts.Set(10620, 1000)
  choose(A, env, 12359)
  H.eq(plain(win.itemView.alertButton.label:GetText()), "Alert")
  choose(A, env, 10620)
  H.eq(plain(win.itemView.alertButton.label:GetText()), "Alert on")
end)

test("the Auction House panel's view has the button too, for its own item", function()
  local A, env, win = open()
  local item = 10620
  local iv = A.UI.Detail.NewView(env.UIParent, { host = env.UIParent, getItem = function() return item end, onClose = function() end, x = true })
  iv:SetSize(340, 600)
  A.UI.Detail.UpdateView(iv)
  H.truthy(iv.alertButton)
  iv.alertButton:Click()
  H.eq(A.UI.AlertEditor.itemID, 10620)
  H.truthy(Stub.within(iv.alertButton, iv.header), "inside the header")
  H.falsy(Stub.overlaps(iv.alertButton, iv.watchButton))
  H.falsy(Stub.overlaps(iv.alertButton, iv.linkButton))
end)

test("the button does not run into the other buttons in the window's view either", function()
  local A, env, win = open()
  choose(A, env, 12359)
  local iv = win.itemView
  H.falsy(Stub.overlaps(iv.alertButton, iv.watchButton))
  H.falsy(Stub.overlaps(iv.alertButton, iv.linkButton))
  H.truthy(Stub.within(iv.alertButton, iv.header))
end)

-- ---------------------------------------------------------------------------
-- The chart
-- ---------------------------------------------------------------------------
test("the price chart draws the item's alerts, and a click on it opens the editor at that price", function()
  local A, env, win = open()
  choose(A, env, 12359)
  local graph = win.itemView.history.graph
  H.eq(graph.opts.alerts, nil, "no alert, no lines")
  A.Alerts.Set(12359, 10800, 11900)
  env.C_Timer.flush()
  Stub.settle(env)
  H.eq(graph.opts.alerts.below, 10800)
  H.eq(graph.opts.alerts.above, 11900)
  H.truthy(graph.layout.alerts and graph.layout.alerts.below, "drawn where it falls within the chart")
  H.truthy(graph.onClick, "the chart takes a click")
  H.truthy(contains(graph.clickHint, "alert"), graph.clickHint)
  graph.onClick(11700)
  H.truthy(A.UI.AlertEditor.frame:IsShown())
  H.eq(A.UI.AlertEditor.itemID, 12359)
  H.eq(A.UI.AlertEditor.aboveBox:GetText(), "1g 17s", "11700 is over the price now")
  A.Alerts.Clear(12359)
  H.eq(graph.opts.alerts, nil, "the lines go with the alert")
end)

test("an item that already has an alert shows its lines when it is opened", function()
  local A, env, win = open()
  A.Alerts.Set(12359, 10800, 11900)
  choose(A, env, 12359)
  local graph = win.itemView.history.graph
  H.eq(graph.opts.alerts.below, 10800)
  H.eq(graph.opts.alerts.above, 11900)
  choose(A, env, 10620)
  H.eq(graph.opts.alerts, nil, "another item has none")
end)

-- An alert is for the item: its lowest price over every version. A chart of one version is another series, so the item's lines do
-- not belong on it and a price clicked there is not the item's.
test("the chart of one version of a piece of gear draws no alert lines and takes no click for one", function()
  local A, env, win = open()
  A.Alerts.Set(19019, 4000000, 6000000)
  choose(A, env, 19019)
  local view = win.itemView.history
  local graph = view.graph
  H.truthy(graph.opts.alerts, "the item's own chart has the lines")
  H.truthy(graph.onClick, "and takes a click")
  A.UI.TabHistory.Update(view, 19019, "g:19019:60")
  H.eq(view.variantKey, "g:19019:60")
  H.eq(graph.opts.alerts, nil, "a version is another series")
  H.eq(graph.onClick, nil)
  A.Alerts.Clear(19019)
  A.Alerts.Set(19019, 4000000, 6000000)
  env.C_Timer.flush()
  Stub.settle(env)
  H.eq(graph.opts.alerts, nil, "a change to the alert does not bring them onto it")
  A.UI.TabHistory.Update(view, 19019, "19019")
  H.truthy(graph.opts.alerts, "the base version is the item's own chart")
  H.truthy(graph.onClick)
end)

test("a click on the chart itself opens the editor for the item, at the price clicked", function()
  local A, env, win = open()
  choose(A, env, 12359)
  local graph = win.itemView.history.graph
  local plot, layout = graph.plot, graph.layout
  plot.GetBottom = function() return 200 end
  env.GetCursorPosition = function() return 400, 200 + layout.H * 0.9 end
  Stub.fire(plot, "OnMouseUp", "LeftButton")
  local E = A.UI.AlertEditor
  H.truthy(E.frame and E.frame:IsShown(), "the editor opened")
  H.eq(E.itemID, 12359)
  H.eq(E.aboveBox:GetText() ~= "" or E.belowBox:GetText() ~= "", true, "with the price clicked in one of its boxes")
end)

test("a click on the plot reports the price at the height clicked", function()
  local A, env, win = open()
  choose(A, env, 12359)
  local graph = win.itemView.history.graph
  local got
  graph.onClick = function(price) got = price end
  local plot = graph.plot
  plot.GetBottom = function() return 200 end
  local layout = graph.layout
  H.truthy(layout)
  env.GetCursorPosition = function() return 400, 200 + layout.H / 2 end
  Stub.fire(plot, "OnMouseUp", "LeftButton")
  H.near(got, (layout.yMin + layout.yMax) / 2, 1e-6, "half way up")
  got = nil
  Stub.fire(plot, "OnMouseUp", "RightButton")
  H.eq(got, nil, "only a left click")
  graph.onClick = nil
  H.nothrows(function() Stub.fire(plot, "OnMouseUp", "LeftButton") end)
end)

-- ---------------------------------------------------------------------------
-- The Overview
-- ---------------------------------------------------------------------------
test("the Overview lists the alerts, with the price now and whether each has gone off", function()
  local A, env, win = open()
  local O = A.Overview
  local def = O.Section("alerts")
  H.truthy(def, "a section")
  H.eq(def.title, "Price alerts")
  H.eq(#O.Rows("alerts"), 0)
  H.truthy(contains(def.empty, "Alert"), def.empty)
  A.Alerts.Set(12359, 11000, 20000)
  A.Alerts.Set(10620, nil, 4000)
  A.Alerts.Seen(10620, 4500)
  A.Alerts.Announce()
  local rows = O.Rows("alerts")
  H.eq(#rows, 2, "rebuilt when an alert is set")
  local byId = {}
  for _, row in ipairs(rows) do byId[row.id] = row end
  H.eq(byId[12359].price, 11240)
  H.eq(byId[12359].below, 11000)
  H.eq(byId[12359].above, 20000)
  H.eq(byId[12359].hit, nil)
  H.eq(byId[10620].hit, "above")
  local text = {}
  for _, col in ipairs(def.columns) do
    text[col.key] = col.text
    H.eq(type(col.value), "function", col.key .. " can be sorted")
  end
  H.truthy(text.item and text.price and text.below and text.above and text.status)
  H.eq(plain(text.below(byId[12359])), "1g 10s")
  H.eq(plain(text.above(byId[12359])), "2g")
  H.eq(plain(text.below(byId[10620])), "—", "no low price set")
  H.eq(plain(text.above(byId[10620])), "40s")
  H.eq(plain(text.status(byId[12359])), "Watching")
  H.eq(plain(text.status(byId[10620])), "Hit high")
  local statusColumn
  for _, col in ipairs(def.columns) do if col.key == "status" then statusColumn = col end end
  H.eq(statusColumn.value({ hit = "below" }), 1, "gone off at the low price first")
  H.eq(statusColumn.value({ hit = "above" }), 2)
  H.eq(statusColumn.value({}), 3, "then the ones still watching")
  A.Alerts.Set(12359, 12000)
  A.Alerts.Seen(12359, 11000)
  A.Alerts.Announce()
  byId = {}
  for _, row in ipairs(O.Rows("alerts")) do byId[row.id] = row end
  H.eq(plain(text.status(byId[12359])), "Hit low")
  A.Alerts.Clear(10620)
  H.eq(#O.Rows("alerts"), 1)
end)

test("the alerts are on the Overview page, and follow a change to them", function()
  local A, env, win = open()
  local function lines() return A.UI.Home.Lines() end
  local titled
  for _, line in ipairs(lines()) do
    if line.kind == "title" and line.key == "alerts" then titled = line end
  end
  H.truthy(titled, "it is drawn with the others")
  H.eq(titled.text, "Price alerts")
  local function rowsOf()
    local out = {}
    for _, line in ipairs(lines()) do
      if line.kind == "row" and line.key == "alerts" then out[#out + 1] = line.row end
    end
    return out
  end
  H.eq(#rowsOf(), 0)
  A.Alerts.Set(12359, 11000)
  Stub.settle(env)
  H.eq(#rowsOf(), 1, "after one is set")
  local shown = false
  for _, line in ipairs(win.homeList.data) do
    if line.kind == "row" and line.key == "alerts" and line.row.id == 12359 then shown = true end
  end
  H.truthy(shown, "and the list on the page is redrawn")
  A.Alerts.Clear(12359)
  Stub.settle(env)
  H.eq(#rowsOf(), 0)
end)

-- ---------------------------------------------------------------------------
-- Options, commands, reports
-- ---------------------------------------------------------------------------
test("the options say how an alert tells the player", function()
  local A, env = Boot.boot()
  A.UI.Settings.Toggle()
  local S = A.UI.Settings
  for _, pair in ipairs({ { S.alertChatCheck, "alertChat" }, { S.alertToastCheck, "alertToast" }, { S.alertSoundCheck, "alertSound" } }) do
    local check, key = pair[1], pair[2]
    H.truthy(check, key .. " has a check")
    H.truthy(check.check:IsShown(), key .. " starts on")
    check:Click()
    H.eq(A.db.settings[key], false)
    check:Click()
    H.eq(A.db.settings[key], true)
  end
  for _, pair in ipairs({ { S.alertChatCheck, "alertChat" }, { S.alertToastCheck, "alertToast" }, { S.alertSoundCheck, "alertSound" } }) do
    A.db.settings[pair[2]] = false
    S.Toggle()
    S.Toggle()
    H.falsy(pair[1].check:IsShown(), pair[2] .. " shown as it is set")
  end
  H.truthy(Stub.within(S.frame, env.UIParent), "the dialog still fits the screen")
  local controls = { S.fadeSlider, S.alertChatCheck, S.alertToastCheck, S.alertSoundCheck, S.rangeCycle, S.diagnosticsButton }
  for i, c in ipairs(controls) do
    H.truthy(Stub.within(c, S.frame), "control " .. i .. " inside the dialog")
    for j = i + 1, #controls do H.falsy(Stub.overlaps(c, controls[j]), "controls " .. i .. " and " .. j .. " overlap") end
  end
end)

test("/ahtg alerts lists them, and says how to set one when there are none", function()
  local A, env, said = world()
  A.Slash.Handle("alerts")
  H.eq(#said, 1)
  H.truthy(contains(said[1], "no price alerts"), said[1])
  H.truthy(contains(said[1], "Alert"), "how to set one: " .. said[1])
  A.Alerts.Set(12359, 10000, 20000)
  A.Alerts.Set(10620, nil, 9000)
  A.Alerts.Seen(10620, 9500)
  said = {}
  env.print = function(m) said[#said + 1] = plain(tostring(m)) end
  A.Slash.Handle("alerts")
  H.eq(#said, 3, "a line for the header and one for each")
  H.truthy(contains(said[1], "2 price alerts"), said[1])
  H.truthy(contains(said[2], "Thorium Ore"), said[2])
  H.truthy(contains(said[2], "at or above 90s"), said[2])
  H.truthy(contains(said[2], "gone off"), "which has: " .. said[2])
  H.truthy(contains(said[3], "Thorium Bar") and contains(said[3], "at or below 1g, at or above 2g"), said[3])
  H.falsy(contains(said[3], "gone off"))
end)

test("the help lists /ahtg alerts, and the reset can erase the alerts", function()
  local A, env, said = world()
  A.Slash.Handle("help")
  local help = table.concat(said, "\n")
  H.truthy(contains(help, "/ahtg alerts"), help)
  H.truthy(contains(help, "alerts"), "the reset list")
  A.Alerts.Set(12359, 10000)
  said = {}
  env.print = function(m) said[#said + 1] = plain(tostring(m)) end
  A.Slash.Handle("reset alerts")
  H.truthy(A.Alerts.Has(12359), "asks first")
  H.truthy(contains(said[1], "price alerts"), said[1])
  A.Slash.Handle("reset alerts confirm")
  H.falsy(A.Alerts.Has(12359))
  H.eq(A.Main.Reset("alerts"), true)
end)

test("the debug report says how many alerts there are", function()
  local A = world()
  A.Alerts.Set(12359, 10000)
  local text = table.concat(A.Debug.Lines(), "\n")
  H.truthy(contains(text, "Price alerts"), text)
end)

test("the alerts are kept per faction and realm: the Overview and the list show this market's", function()
  local A, env = open()
  A.Alerts.Set(12359, 10000)
  H.eq(#A.Overview.Rows("alerts"), 1)
  local bucket = A.ScanStore.Bucket
  A.ScanStore.Bucket = function() return "Alliance - Somewhere" end
  H.eq(A.Alerts.Has(12359), false, "another market has none of these")
  A.Alerts.Set(10620, 1000)
  H.eq(A.Alerts.List(), { 10620 })
  A.ScanStore.Bucket = bucket
  H.eq(A.Alerts.List(), { 12359 }, "and this one is as it was")
end)
