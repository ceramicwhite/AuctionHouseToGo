local H = require("harness")
local Boot = require("boot_ui")
local Fx = require("fixtures")
local Stub = require("ui_stub")
local test = H.test

-- The Auction House To Go tab on the Auction House (UI/ScanTab.lua): where it goes, what it does when it is clicked, and what it
-- shows. The Auction House here is a stub frame with three tabs of the game's own, like the real one's `Tabs`.

local ROWS = {
  { itemID = 12359, count = 20, buyout = 220000 },
  { itemID = 10620, count = 3, buyout = 450 },
}

local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- Auctionator's event bus (Source/Utilities/EventBusMixin.lua) and the names of the events it fires for a scan.
local EVENTS = {
  full = { ScanStart = "replicate_scan_start", ScanProgress = "replicate_scan_progress", ScanComplete = "replicate_scan_complete",
    ScanFailed = "replicate_scan_failed" },
  browse = { ScanStart = "full_incremental_scan_start", ScanProgress = "full_incremental_scan_progress",
    ScanComplete = "full_incremental_scan_complete", ScanFailed = "full_incremental_scan_failed" },
}

local function newBus()
  local bus = { registered = {} }
  function bus:Register(listener, names)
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

-- o.auctionator = true: Auctionator is in the game. o.bus = true: with its event bus. o.lib = true: LibAHTab is loaded (Auctionator brings it).
-- o.noAH = true: there is no Auction House frame.
local function setup(o)
  o = o or {}
  local s = { now = Fx.NOW, rows = ROWS, calls = { select = {}, deselect = {}, resize = {} }, lines = {} }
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
  local A, env = Boot.boot({
    fixture = fixture,
    env = {
      C_AuctionHouse = s.api,
      Enum = { PlayerInteractionType = { Auctioneer = 21 } },
      print = function(msg) s.lines[#s.lines + 1] = plain(tostring(msg)) end,
    },
  })
  s.A, s.env = A, env
  A.Set("scanMethod", "full")                  -- (the tab's tests drive the full-list scan; test_browsescan.lua has the browse scan's)
  if o.auctionator and o.bus then
    s.bus = newBus()
    env.Auctionator.EventBus, env.Auctionator.FullScan = s.bus, { Events = EVENTS.full }
    env.Auctionator.IncrementalScan = { Events = EVENTS.browse }
  end

  if not o.noAH then
    local ahf = env.CreateFrame("Frame", "AuctionHouseFrame", env.UIParent)
    ahf:SetSize(800, 538)          -- the real Auction House's size
    ahf:SetPoint("CENTER", env.UIParent, "CENTER", 0, 0)
    ahf.Tabs, ahf.modes, ahf.titles = {}, {}, {}
    for i = 1, 3 do
      local t = env.CreateFrame("Button", "AuctionHouseFrameTab" .. i, ahf)
      t:SetSize(100, 28)
      t:SetPoint("BOTTOMLEFT", ahf, "BOTTOMLEFT", 10 + (i - 1) * 100, -28)
      ahf.Tabs[i] = t
    end
    function ahf:SetDisplayMode(mode) self.modes[#self.modes + 1] = mode end
    function ahf:SetTitle(t) self.titles[#self.titles + 1] = t end
    s.ahf = ahf
    env.PanelTemplates_TabResize = function(b, padding, width, minWidth) s.calls.resize[#s.calls.resize + 1] = b end
    env.PanelTemplates_SelectTab = function(b) s.calls.select[#s.calls.select + 1] = b end
    env.PanelTemplates_DeselectTab = function(b) s.calls.deselect[#s.calls.deselect + 1] = b end
    env.hooksecurefunc = function(obj, name, fn)
      local original = obj[name]
      obj[name] = function(...)
        local result = original(...)
        fn(...)
        return result
      end
    end
  end

  if o.lib then
    local lib = { ids = {}, order = {} }
    function lib:DoesIDExist(id) return self.ids[id] ~= nil end
    function lib:CreateTab(id, frame, label, header)
      assert(frame.GetObjectType, "an attached frame")
      local button = env.CreateFrame("Button", nil, s.ahf)
      self.ids[id] = { frame = frame, label = label, header = header, button = button }
      self.order[#self.order + 1] = id
      frame:Hide()
    end
    function lib:GetButton(id) return self.ids[id].button end
    function lib:SetSelected(id)
      self.selected = id
      self.ids[id].frame:Show()
    end
    s.lib = lib
    env.LibStub = setmetatable({}, { __call = function(_, name) if name == "LibAHTab-1-0" then return lib end end })
    function s.auctionatorTabs() for _, id in ipairs({ "Shopping", "Selling", "Cancelling", "Auctionator" }) do lib:CreateTab("AuctionatorTabs_" .. id, env.CreateFrame("Frame", nil, s.ahf), id) end end
  end

  -- timers a frame or a few seconds away; not the minute a scan waits for the game's answer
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
  function s.open() A.FireEvent("AUCTION_HOUSE_SHOW"); s.flush() end
  function s.text() return table.concat(s.lines, "\n") end
  function s.tab() return env.AuctionHouseToGoScanTab end
  function s.button() return env.AuctionHouseToGoScanTabButton end
  return s
end

-- ---------------------------------------------------------------------------
-- Where the tab goes
-- ---------------------------------------------------------------------------
test("with no Auctionator the tab is made beside the last of the game's own, in the game's own tab style", function()
  local s = setup()
  H.falsy(s.button(), "not before the Auction House opens")
  s.open()
  local b = s.button()
  H.truthy(b, "the tab's button")
  H.eq(b:GetText(), "AH To Go")
  H.eq(#s.calls.resize, 1, "sized to its text")
  local root = b:GetParent()
  local point, relativeTo, relativePoint = root:GetPoint(1)
  H.eq({ point, relativeTo, relativePoint }, { "TOPLEFT", s.ahf.Tabs[3], "TOPRIGHT" }, "right after the game's last tab")
  H.eq(root:GetParent(), s.ahf)
  H.truthy(s.A.UI.ScanTab.Installed())
  H.falsy(s.tab():IsShown(), "the page shows when the tab is picked")
  H.truthy(table.concat(s.A.Debug.Lines(), "\n"):find("Auction House tab: ok (made by this addon)", 1, true))
end)

test("clicking the tab shows its page the way LibAHTab shows one", function()
  local s = setup()
  s.open()
  s.button().__scripts.OnClick(s.button())
  H.eq(s.ahf.modes[#s.ahf.modes], {}, "the game's own page is cleared")
  H.eq(s.ahf.displayMode, nil)
  H.eq(s.ahf.titles[#s.ahf.titles], "Auction House To Go")
  H.truthy(s.tab():IsShown())
  H.eq(s.calls.select[#s.calls.select], s.button())
  for _, t in ipairs(s.ahf.Tabs) do
    local found = false
    for _, d in ipairs(s.calls.deselect) do if d == t then found = true end end
    H.truthy(found, "the game's own tabs are deselected")
  end
end)

test("switching the tab on while the Auction House is open makes it at once", function()
  local s = setup()
  s.A.Set("scanTab", false)
  s.open()
  H.falsy(s.button())
  s.A.Set("scanTab", true)
  s.flush()
  H.truthy(s.button(), "not only at the next opening")
end)

test("a tab template the game does not have is a message in the diagnostics, not an error from a timer", function()
  local s = setup()
  local create = s.env.CreateFrame
  s.env.CreateFrame = function(kind, name, parent, template)
    if template == "AuctionHouseFrameDisplayModeTabTemplate" then error("unknown template") end
    return create(kind, name, parent, template)
  end
  H.nothrows(function() s.open() end)
  H.falsy(s.A.UI.ScanTab.Installed())
  H.truthy(table.concat(s.A.Debug.Lines(), "\n"):find("unknown template", 1, true))
  local roots = 0
  for _, child in ipairs(s.ahf.__children) do
    if child.__kind == "Frame" and child.__name == nil and #child.__children == 0 then roots = roots + 1 end
  end
  H.truthy(roots <= 1, "ten tries did not leave ten empty frames behind: " .. roots)
end)

test("the page is not redrawn while it is hidden, and is as soon as it is shown", function()
  local s = setup()
  s.A.Set("autoScan", false)
  s.open()
  s.button().__scripts.OnClick(s.button())
  local f = s.tab()
  f:Hide()
  s.A.UI.ScanTab.SetHint("A message")
  s.A.Bus.Fire("SCAN_STATE")
  H.eq(f.status:GetText(), "")
  f:Show()
  H.eq(f.status:GetText(), "A message")
end)

test("the row of the last scan says what a browse scan counts", function()
  local s = setup()
  s.A.Set("scanMethod", "browse")
  s.open()
  s.button().__scripts.OnClick(s.button())
  local f = s.tab()
  H.eq(f.rowNames.auctions:GetText(), "Units listed")
  s.A.Set("scanMethod", "full")
  H.eq(f.rowNames.auctions:GetText(), "Auctions read")
end)

test("the Auction House showing a page of its own sends the tab away", function()
  local s = setup()
  s.open()
  s.button().__scripts.OnClick(s.button())
  H.truthy(s.tab():IsShown())
  local before = #s.calls.deselect
  s.ahf:SetDisplayMode({ "Buy" })
  H.falsy(s.tab():IsShown())
  H.eq(#s.calls.deselect, before + 1)
  s.button().__scripts.OnClick(s.button())
  s.ahf:SetDisplayMode({})
  H.truthy(s.tab():IsShown(), "an empty mode is the tab asking for the game's page to be cleared, not another page")
end)

test("the tab is made once, however many times the Auction House opens", function()
  local s = setup()
  s.open(); s.open(); s.open()
  H.eq(#s.calls.resize, 1)
end)

test("it waits for the Auction House to have its tabs, and tries a few times", function()
  local s = setup()
  s.ahf.Tabs = {}
  s.open()
  H.falsy(s.button())
  H.truthy(table.concat(s.A.Debug.Lines(), "\n"):find("the Auction House has no tabs yet", 1, true))
  s.ahf.Tabs = { s.env.AuctionHouseFrameTab1 }
  s.A.UI.ScanTab.OnOpened()
  s.flush()
  H.truthy(s.button())
end)

test("it does nothing, and says why, when there is no Auction House frame or the client lacks the tab functions", function()
  local s = setup({ noAH = true })
  s.open()
  H.falsy(s.A.UI.ScanTab.Installed())
  local t = setup()
  t.env.hooksecurefunc = nil
  t.open()
  H.falsy(t.A.UI.ScanTab.Installed())
  H.truthy(table.concat(t.A.Debug.Lines(), "\n"):find("this client has no hooksecurefunc", 1, true))
end)

test("it can be switched off, and back on", function()
  local s = setup()
  s.A.Set("scanTab", false)
  s.open()
  H.falsy(s.button())
  H.truthy(table.concat(s.A.Debug.Lines(), "\n"):find("switched off", 1, true))
  s.A.Set("scanTab", true)
  s.open()
  H.truthy(s.button())
  s.A.Set("scanTab", false)
  H.falsy(s.button():IsShown(), "a tab that exists is hidden")
  s.A.Set("scanTab", true)
  H.truthy(s.button():IsShown())
end)

test("with Auctionator and LibAHTab it waits for Auctionator's tabs and is made after them, with the library", function()
  local s = setup({ auctionator = true, lib = true })
  s.A.AutoScan.dismissed = true
  s.A.FireEvent("AUCTION_HOUSE_SHOW")
  s.env.C_Timer.queue[#s.env.C_Timer.queue].fn()          -- (the tab's first try, before Auctionator has its tabs)
  H.eq(#s.lib.order, 0, "not before Auctionator's last tab is there")
  s.auctionatorTabs()
  s.flush()
  H.eq(s.lib.order[5], "AuctionHouseToGoScan", "the fifth tab, after Auctionator's four")
  local made = s.lib.ids.AuctionHouseToGoScan
  H.eq(made.label, "AH To Go")
  H.eq(made.header, "Auction House To Go")
  H.eq(made.frame, s.tab())
  H.falsy(s.button(), "no tab of this addon's own is made beside the library's")
  H.truthy(table.concat(s.A.Debug.Lines(), "\n"):find("made with LibAHTab", 1, true))
end)

test("with LibAHTab but no Auctionator (another addon brought it) the library is used and nothing waits", function()
  local s = setup({ lib = true })
  s.open()
  H.eq(s.lib.order, { "AuctionHouseToGoScan" })
end)

test("if Auctionator never makes its tabs the tab is made anyway after a few tries", function()
  local s = setup({ auctionator = true, lib = true })
  s.A.AutoScan.dismissed = true
  s.open()
  H.eq(s.lib.order, { "AuctionHouseToGoScan" })
end)

-- ---------------------------------------------------------------------------
-- What the page does
-- ---------------------------------------------------------------------------
local function pick(s)
  s.open()
  s.button().__scripts.OnClick(s.button())
  Stub.settle(s.env)
  return s.tab()
end

test("Scan starts the scan, shows its progress, and the prices appear when it is done", function()
  local s = setup()
  s.A.Set("autoScan", false)
  local f = pick(s)
  H.eq(f.title:GetText(), "Auction House To Go")
  H.eq(f.mode:GetText(), "Scanning with Auction House To Go")
  H.eq(f.status:GetText(), "")
  H.truthy(f.timing:GetText():find("Ready", 1, true))
  H.truthy(f.scanButton:IsEnabled())
  H.falsy(f.stopButton:IsShown())
  f.scanButton.__scripts.OnClick(f.scanButton)
  H.eq(s.api.requested, 1)
  H.truthy(f.status:GetText():find("Waiting", 1, true), f.status:GetText())
  H.falsy(f.scanButton:IsEnabled(), "one scan at a time")
  H.eq(f.scanButton.label:GetText(), "Scanning...")
  H.truthy(f.stopButton:IsShown(), "and it can be stopped")
  s.A.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  s.flush()
  H.eq(f.status:GetText(), "Done.")
  H.falsy(f.stopButton:IsShown())
  H.truthy(f.rows.items:GetText():find("2 on TestRealm", 1, true), f.rows.items:GetText())
  H.eq(f.rows.auctions:GetText(), "2")
  H.truthy(f.rows.when:GetText():find("0s ago", 1, true) or f.rows.when:GetText():find("ago", 1, true), f.rows.when:GetText())
  H.truthy(plain(f.rows.when:GetText()):find("Auction House To Go", 1, true))
  H.truthy(f.rows.took:GetText():find("second", 1, true), f.rows.took:GetText())
  H.eq(f.rows.history:GetText(), "21 days")
  H.truthy(f.timing:GetText():find("next full scan in 15:00", 1, true), f.timing:GetText())
  H.falsy(f.scanButton:IsEnabled(), "the game's 15 minutes")
end)

test("the progress bar follows the scan", function()
  local s = setup()
  s.A.Set("autoScan", false)
  local f = pick(s)
  local empty = f.barFill:GetWidth()
  f.scanButton.__scripts.OnClick(f.scanButton)
  s.A.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  s.flush()
  Stub.settle(s.env)
  f.__scripts.OnUpdate(f, 1)               -- a long frame: the bar has caught up
  H.truthy(f.barFill:GetWidth() > empty, "the bar is full at the end")
  H.near(f.barFill:GetWidth(), f.bar:GetWidth() - 2, 1)
end)

test("the cooldown counts down on the page, and the button comes back when it ends", function()
  local s = setup()
  s.A.Set("autoScan", false)
  local f = pick(s)
  f.scanButton.__scripts.OnClick(f.scanButton)
  s.A.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  s.flush()
  s.now = s.now + 100
  f.__scripts.OnUpdate(f, 1)
  H.truthy(f.timing:GetText():find("13:20", 1, true), f.timing:GetText())
  s.now = s.now + 801
  f.__scripts.OnUpdate(f, 1)
  H.truthy(f.scanButton:IsEnabled())
  H.truthy(f.timing:GetText():find("Ready", 1, true))
end)

test("Stop gives up on a scan that is waiting; the game's 15 minutes still count from the request", function()
  local s = setup()
  s.A.Set("autoScan", false)
  local f = pick(s)
  f.scanButton.__scripts.OnClick(f.scanButton)
  f.stopButton.__scripts.OnClick(f.stopButton)
  H.eq(s.A.Scanner.State(), "idle")
  H.eq(f.status:GetText(), "")
  local can, why, left = s.A.Scanner.CanScan()
  H.eq({ can, why, left }, { false, "cooldown", 900 }, "the game took the request, so asking again would be turned away")
  H.falsy(f.scanButton:IsEnabled())
  s.A.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  s.flush()
  H.eq(s.api.reads, 0, "the list that came after was not read")
end)

test("a scan that failed says why on the page, and is cleared when the page is shown again", function()
  local s = setup()
  s.A.Set("autoScan", false)
  local f = pick(s)
  f.scanButton.__scripts.OnClick(f.scanButton)
  s.A.FireEvent("AUCTION_HOUSE_CLOSED")
  H.truthy(f.status:GetText():find("closed", 1, true), f.status:GetText())
  f:Hide(); f:Show()
  H.eq(f.status:GetText(), "")
end)

test("a scan the game would turn away says why under the button", function()
  local s = setup()
  s.A.Set("autoScan", false)
  s.A.ScanStore.SetRequested(s.now - 60)
  local f = pick(s)
  H.falsy(f.scanButton:IsEnabled())
  H.truthy(f.timing:GetText():find("14:00", 1, true), f.timing:GetText())
  s.A.AutoScan.ScanNow()
  f.scanButton.__scripts.OnClick(f.scanButton)       -- (disabled buttons ignore the click in the game; Boot's does too)
  s.api.ReplicateItems = nil
  s.A.ScanStore.SetRequested(nil)
  f.__scripts.OnUpdate(f, 1)
  H.truthy(f.status:GetText():find("no scan", 1, true), "a client with no scan says so: " .. f.status:GetText())
end)

test("the options on the page change the options", function()
  local s = setup()
  local f = pick(s)
  H.eq(s.A.Get("autoScan"), true)
  f.autoCheck.__scripts.OnClick(f.autoCheck)
  H.eq(s.A.Get("autoScan"), false)
  H.eq(s.A.Get("scanReminder"), false, "the reminder starts off")
  f.remindCheck.__scripts.OnClick(f.remindCheck)
  H.eq(s.A.Get("scanReminder"), true)
  f.intervalCycle.__scripts.OnClick(f.intervalCycle)
  H.eq(s.A.Get("scanInterval"), 30)
  f.keepCycle.__scripts.OnClick(f.keepCycle)
  H.eq(s.A.Get("scanKeepDays"), 30, "7, 14, 21, 30: the next after the default 21")
  H.truthy(f.intro:GetText():find("every 15 minutes", 1, true), "the full-list scan's own words (the tests run that method)")
  f.methodCycle.__scripts.OnClick(f.methodCycle)
  H.eq(s.A.Get("scanMethod"), "browse")
  H.truthy(f.intro:GetText():find("item by item", 1, true), f.intro:GetText())
  f.methodCycle.__scripts.OnClick(f.methodCycle)
  H.eq(s.A.Get("scanMethod"), "full")
  H.truthy(f.intervalCycle:IsShown() and f.keepCycle:IsShown())
  H.falsy(f.ownNote:IsShown())
end)

test("the buttons open the window and the options", function()
  local s = setup()
  local f = pick(s)
  f.openButton.__scripts.OnClick(f.openButton)
  H.truthy(s.A.UI.Window.Get():IsShown())
  f.optionsButton.__scripts.OnClick(f.optionsButton)
  H.truthy(s.A.UI.Settings.frame:IsShown())
end)

test("everything on the page fits inside it at the Auction House's size", function()
  local s = setup()
  local f = pick(s)
  H.near(f:GetHeight(), 538 - 103 - 27, 1, "the page is the Auction House's height less the room Auctionator's tabs leave")
  H.near(f:GetWidth(), 800 - 8, 1)
  local flat = Stub.descendants(f, {})
  H.truthy(#flat > 10)
  for _, child in ipairs(flat) do
    if child:IsShown() and child.__kind ~= "Texture" then
      H.truthy(Stub.within(child, f), "inside the page: " .. tostring(child.__name or child.__kind))
    end
  end
  for _, fs in pairs({ f.title, f.mode, f.intro, f.status, f.timing }) do H.truthy(Stub.within(fs, f), "text inside the page") end
  H.falsy(Stub.overlaps(f.scanButton, f.status), "the status is beside the button, not over it")
  H.falsy(Stub.overlaps(f.stopButton, f.status))
  H.falsy(Stub.overlaps(f.intervalCycle, f.keepCycle))
  H.falsy(Stub.overlaps(f.keepCycle, f.methodCycle))
  H.truthy(Stub.within(f.methodCycle, f), "the third option fits on the page")
end)

-- ---------------------------------------------------------------------------
-- With Auctionator
-- ---------------------------------------------------------------------------
test("with Auctionator the button presses its Full Scan, and the page says Auctionator does the scanning", function()
  local s = setup({ auctionator = true, lib = true })
  s.A.AutoScan.dismissed = true
  s.A.Set("autoScan", false)
  local frame = { started = 0, IsAutoscanReady = function() return true end }
  function frame:InitiateScan() self.started = self.started + 1 end
  s.env.Auctionator.State.FullScanFrameRef = frame
  s.env.Auctionator.State.IncrementalScanFrameRef = frame
  s.env.Auctionator.Config.Options.REPLICATE_SCAN = "r"
  local get = s.env.Auctionator.Config.Get
  s.env.Auctionator.Config.Get = function(o) if o == "r" then return true end return get(o) end
  s.A.FireEvent("AUCTION_HOUSE_SHOW")
  s.auctionatorTabs()
  s.flush()
  s.lib:SetSelected("AuctionHouseToGoScan")
  local f = s.tab()
  Stub.settle(s.env)
  H.eq(f.mode:GetText(), "Scanning with Auctionator")
  H.truthy(f.intro:GetText():find("Auctionator does the scanning", 1, true))
  H.truthy(f.bar:IsShown(), "the bar is for Auctionator's progress too")
  H.falsy(f.intervalCycle:IsShown() or f.keepCycle:IsShown() or f.methodCycle:IsShown(), "its interval, history and method are its own")
  H.truthy(f.ownNote:IsShown())
  f.scanButton.__scripts.OnClick(f.scanButton)
  H.eq(frame.started, 1)
  H.eq(s.api.requested, 0)
  H.truthy(f.status:GetText():find("Asked Auctionator to scan", 1, true), f.status:GetText())
  H.truthy(plain(f.rows.when:GetText()):find("browse scan", 1, true), plain(f.rows.when:GetText()))
  H.eq(f.rows.history:GetText(), "21 days")
  s.now = s.now + 10
  f.__scripts.OnUpdate(f, 1)
  H.truthy(f.status:GetText():find("Asked", 1, true), "the message stays a while")
  s.now = s.now + 20
  f.__scripts.OnUpdate(f, 1)
  H.falsy(f.status:GetText():find("Asked", 1, true), "and goes: " .. f.status:GetText())
end)

-- With Auctionator's scan, the tab shows its progress as Auctionator's own tab does (the events are in test_scanprogress.lua)
local function withBus()
  local s = setup({ auctionator = true, lib = true, bus = true })
  s.A.AutoScan.dismissed = true
  s.A.Set("autoScan", false)
  local frame = { started = 0, IsAutoscanReady = function() return true end }
  function frame:InitiateScan() self.started = self.started + 1; if self.onStart then self.onStart() end end
  s.env.Auctionator.State.FullScanFrameRef = frame
  s.env.Auctionator.State.IncrementalScanFrameRef = frame
  s.env.Auctionator.Config.Options.REPLICATE_SCAN = "r"
  local get = s.env.Auctionator.Config.Get
  s.env.Auctionator.Config.Get = function(o) if o == "r" then return true end return get(o) end
  s.frame = frame
  s.A.FireEvent("AUCTION_HOUSE_SHOW")
  s.auctionatorTabs()
  s.flush()
  s.lib:SetSelected("AuctionHouseToGoScan")
  Stub.settle(s.env)
  return s, s.tab()
end

test("the tab shows how far Auctionator's scan has got, and the button waits for it", function()
  local s, f = withBus()
  H.truthy(s.A.AutoScan.listening, "listening since the Auction House opened")
  H.eq(f.status:GetText(), "Press the button to start Auctionator's scan.")
  local empty = f.barFill:GetWidth()
  s.frame.onStart = function() s.bus.fire(EVENTS.full.ScanStart) end
  f.scanButton.__scripts.OnClick(f.scanButton)
  H.eq(s.frame.started, 1)
  H.eq(f.status:GetText(), "Auctionator is scanning: 0%")
  H.falsy(f.scanButton:IsEnabled(), "not while it scans")
  H.eq(f.scanButton.label:GetText(), "Scanning...")
  H.falsy(f.stopButton:IsShown(), "Auctionator's scan is not this addon's to stop")
  s.bus.fire(EVENTS.full.ScanProgress, 0.5)
  H.eq(f.status:GetText(), "Auctionator is scanning: 50%")
  f.__scripts.OnUpdate(f, 1)
  H.near(f.barFill:GetWidth(), math.floor((f.bar:GetWidth() - 2) * 0.5), 1)
  H.truthy(f.barFill:GetWidth() > empty)
  s.bus.fire(EVENTS.full.ScanComplete, {})
  H.eq(f.status:GetText(), "Done.")
  H.truthy(f.scanButton:IsEnabled())
  f.__scripts.OnUpdate(f, 1)
  H.near(f.barFill:GetWidth(), f.bar:GetWidth() - 2, 1)
end)

test("pressing Scan after a scan has ended, when Auctionator turns the request down, says so", function()
  local s, f = withBus()
  s.bus.fire(EVENTS.full.ScanStart)
  s.bus.fire(EVENTS.full.ScanComplete, {})
  H.eq(f.status:GetText(), "Done.")
  f.scanButton.__scripts.OnClick(f.scanButton)                  -- inside Auctionator's 15 minutes: it fires nothing
  H.eq(s.frame.started, 1)
  s.flush()
  H.truthy(f.status:GetText():find("Auctionator did not start a scan", 1, true), f.status:GetText())
  H.truthy(f.scanButton:IsEnabled())
  -- and the same after a scan that failed
  local t, g = withBus()
  t.bus.fire(EVENTS.full.ScanStart)
  t.bus.fire(EVENTS.full.ScanFailed)
  g.scanButton.__scripts.OnClick(g.scanButton)
  t.flush()
  H.truthy(g.status:GetText():find("Auctionator did not start a scan", 1, true), g.status:GetText())
end)

test("a browse scan's progress shows the same way, and a failed one says so", function()
  local s, f = withBus()
  s.bus.fire(EVENTS.browse.ScanStart)
  s.bus.fire(EVENTS.browse.ScanProgress, 0.25)
  H.eq(f.status:GetText(), "Auctionator is scanning: 25%")
  s.bus.fire(EVENTS.browse.ScanFailed)
  H.eq(f.status:GetText(), "Auctionator's scan did not finish.")
  H.truthy(f.scanButton:IsEnabled())
end)

test("a scan Auctionator started by itself (its auto-scan) shows on the page too", function()
  local s, f = withBus()
  s.bus.fire(EVENTS.full.ScanStart)
  s.bus.fire(EVENTS.full.ScanProgress, 0.8)
  H.eq(f.status:GetText(), "Auctionator is scanning: 80%")
  H.falsy(f.scanButton:IsEnabled())
end)

test("the end of a scan is cleared when the page is shown again", function()
  local s, f = withBus()
  s.bus.fire(EVENTS.full.ScanStart)
  s.bus.fire(EVENTS.full.ScanComplete, {})
  H.eq(f.status:GetText(), "Done.")
  f:Hide(); f:Show()
  H.eq(f.status:GetText(), "Press the button to start Auctionator's scan.")
end)

test("when Auctionator turns the request down the page says so, but not when it started", function()
  local s, f = withBus()
  f.scanButton.__scripts.OnClick(f.scanButton)                  -- Auctionator does nothing: no event comes
  H.eq(s.frame.started, 1)
  H.falsy(f.status:GetText():find("did not start", 1, true), "not at once: events may still be on their way")
  s.flush()
  H.truthy(f.status:GetText():find("Auctionator did not start a scan", 1, true), f.status:GetText())
  H.truthy(f.status:GetText():find("15 minutes", 1, true))
  -- and when it does start
  local t, g = withBus()
  t.frame.onStart = function() t.bus.fire(EVENTS.full.ScanStart) end
  g.scanButton.__scripts.OnClick(g.scanButton)
  t.flush()
  H.falsy(g.status:GetText():find("did not start", 1, true), g.status:GetText())
end)

-- ---------------------------------------------------------------------------
-- The bar: smooth, with the percentage on it
-- ---------------------------------------------------------------------------
local function color(texture) return texture.__color end
local function frames(f, n, dt) for _ = 1, n do f.__scripts.OnUpdate(f, dt or 1 / 60) end end
local function full(f) return f.bar:GetWidth() - 2 end

test("the bar glides to the scan's progress instead of jumping", function()
  local s, f = withBus()
  s.bus.fire(EVENTS.full.ScanStart)
  frames(f, 3)
  local before = f.barFill:GetWidth()
  s.bus.fire(EVENTS.full.ScanProgress, 0.6)
  H.eq(f.barFill:GetWidth(), before, "an event alone does not move it: the next frame does")
  local previous = before
  local reached
  for frame = 1, 120 do
    f.__scripts.OnUpdate(f, 1 / 60)
    local w = f.barFill:GetWidth()
    H.truthy(w >= previous - 1e-9, "never backwards on the way up")
    H.truthy(w <= full(f) * 0.6 + 1, "never past where the scan is")
    if frame == 1 then H.truthy(w > before and w < full(f) * 0.6 - 2, "the first frame is part of the way: " .. w) end
    if not reached and w >= full(f) * 0.6 - 1 then reached = frame end
    previous = w
  end
  H.truthy(reached and reached > 3 and reached < 60, "it arrives, in a fraction of a second but not at once: " .. tostring(reached))
end)

test("a long frame, or a slow computer, still ends where the scan is", function()
  local s, f = withBus()
  s.bus.fire(EVENTS.full.ScanStart)
  s.bus.fire(EVENTS.full.ScanProgress, 0.9)
  f.__scripts.OnUpdate(f, 5)
  H.near(f.barFill:GetWidth(), math.floor(full(f) * 0.9), 1)
end)

test("a new scan starts again from the left, not by sliding back", function()
  local s, f = withBus()
  s.bus.fire(EVENTS.full.ScanStart)
  s.bus.fire(EVENTS.full.ScanProgress, 0.95)
  f.__scripts.OnUpdate(f, 5)
  s.bus.fire(EVENTS.full.ScanComplete, {})
  f.__scripts.OnUpdate(f, 5)
  H.near(f.barFill:GetWidth(), full(f), 1, "full when done")
  s.bus.fire(EVENTS.full.ScanStart)              -- the page stays open: the next scan starts
  f.__scripts.OnUpdate(f, 1 / 60)
  H.truthy(f.barFill:GetWidth() <= 2, "at the start at once, not sliding back: " .. f.barFill:GetWidth())
end)

test("showing the page draws the bar where the scan is, without growing from nothing", function()
  local s, f = withBus()
  s.bus.fire(EVENTS.full.ScanStart)
  s.bus.fire(EVENTS.full.ScanProgress, 0.7)
  f:Hide()
  s.bus.fire(EVENTS.full.ScanProgress, 0.8)
  f:Show()
  H.near(f.barFill:GetWidth(), math.floor(full(f) * 0.8), 1)
end)

test("the percentage is on the bar, and says Failed when the scan did", function()
  local s, f = withBus()
  H.eq(f.barText:GetText(), "", "nothing before a scan")
  s.bus.fire(EVENTS.full.ScanStart)
  H.eq(f.barText:GetText(), "0%")
  s.bus.fire(EVENTS.full.ScanProgress, 0.42)
  H.eq(f.barText:GetText(), "42%", "the scan's own figure, not the one the bar is still gliding to")
  s.bus.fire(EVENTS.full.ScanComplete, {})
  H.eq(f.barText:GetText(), "100%")
  s.bus.fire(EVENTS.full.ScanStart)
  s.bus.fire(EVENTS.full.ScanFailed)
  H.eq(f.barText:GetText(), "Failed")
end)

test("the bar is gold while it scans, green when it is done and red when it failed", function()
  local s, f = withBus()
  s.bus.fire(EVENTS.full.ScanStart)
  local running = color(f.barFill)
  s.bus.fire(EVENTS.full.ScanComplete, {})
  local done = color(f.barFill)
  s.bus.fire(EVENTS.full.ScanStart)
  s.bus.fire(EVENTS.full.ScanFailed)
  local failed = color(f.barFill)
  H.truthy(running and done and failed)
  H.truthy(done[2] > done[1] and done[2] > done[3], "green")
  H.truthy(failed[1] > failed[2] and failed[1] > failed[3], "red")
  H.truthy(running[1] > running[3] and running[2] > running[3], "gold: red and green over blue")
end)

test("a bar with nothing to do is not redrawn every frame", function()
  local s, f = withBus()
  f.__scripts.OnUpdate(f, 1)
  local draws = 0
  local setWidth = f.barFill.SetWidth
  f.barFill.SetWidth = function(self, w) draws = draws + 1; return setWidth(self, w) end
  frames(f, 120, 1 / 200)                    -- under a second: the page's once-a-second refresh is not in it
  H.eq(draws, 0)
  s.bus.fire(EVENTS.full.ScanStart)
  s.bus.fire(EVENTS.full.ScanProgress, 0.5)
  frames(f, 3)
  H.truthy(draws > 0, "but it is while a scan runs")
end)

test("a glint moves along the filled part while a scan runs, and only then", function()
  local s, f = withBus()
  H.falsy(f.barGlow:IsShown())
  s.bus.fire(EVENTS.full.ScanStart)
  s.bus.fire(EVENTS.full.ScanProgress, 0.5)
  f.__scripts.OnUpdate(f, 1)
  H.truthy(f.barGlow:IsShown())
  local function left() local _, _, _, x = f.barGlow:GetPoint(1); return x end
  local seen = {}
  for _ = 1, 40 do
    f.__scripts.OnUpdate(f, 1 / 30)
    seen[#seen + 1] = left()
    H.truthy(f.barGlow:GetWidth() <= f.barFill:GetWidth() + 0.5, "inside the filled part")
    H.truthy(left() >= 1 - 1e-9 and left() + f.barGlow:GetWidth() <= 1 + f.barFill:GetWidth() + 0.5, "and never past its end")
  end
  local moved = false
  for i = 2, #seen do if seen[i] ~= seen[1] then moved = true end end
  H.truthy(moved, "it moves")
  s.bus.fire(EVENTS.full.ScanComplete, {})
  f.__scripts.OnUpdate(f, 1)
  H.falsy(f.barGlow:IsShown(), "not on a bar that is done")
end)

test("the bar of this addon's own scan glides and shows its percentage too", function()
  local s = setup()
  s.A.Set("autoScan", false)
  s.open()
  s.button().__scripts.OnClick(s.button())
  Stub.settle(s.env)
  local f = s.tab()
  f.scanButton.__scripts.OnClick(f.scanButton)
  s.A.FireEvent("REPLICATE_ITEM_LIST_UPDATE")
  H.eq(f.barText:GetText(), "2%", "the list has arrived: reading is about to begin")
  s.flush()
  f.__scripts.OnUpdate(f, 1)
  H.eq(f.barText:GetText(), "100%")
  H.near(f.barFill:GetWidth(), full(f), 1)
end)
