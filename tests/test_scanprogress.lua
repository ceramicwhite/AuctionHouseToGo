local H = require("harness")
local Boot = require("boot_ui")
local Fx = require("fixtures")
local test = H.test

-- Progress of a scan Auctionator makes (Core/AutoScan.lua). Auctionator fires events on its own event bus as a scan goes: for the
-- full (replicate) scan and for the browse (incremental) scan, a start, a progress with a fraction from 0 to 1, a completion and a
-- failure. Auction House To Go listens to them, and shows the progress on its tab and on the window's status strip, as Auctionator's
-- own tab does. The bus below is shaped like Source/Utilities/EventBusMixin.lua.

local FULL = { ScanStart = "replicate_scan_start", ScanProgress = "replicate_scan_progress",
  ScanComplete = "replicate_scan_complete", ScanFailed = "replicate_scan_failed" }
local BROWSE = { ScanStart = "full_incremental_scan_start", ScanProgress = "full_incremental_scan_progress",
  ScanComplete = "full_incremental_scan_complete", ScanFailed = "full_incremental_scan_failed" }

local function newBus()
  local bus = { registered = {}, calls = 0 }
  function bus:Register(listener, names)
    if listener.ReceiveEvent == nil then error("Attempted to register an invalid listener!") end
    self.calls = self.calls + 1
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

-- Auctionator is installed. o.noBus: this Auctionator has no event bus.
local function setup(o)
  o = o or {}
  local A, env = Boot.boot({ raw = true })
  local a = env.Auctionator
  local bus = newBus()
  if not o.noBus then
    a.EventBus, a.FullScan, a.IncrementalScan = bus, { Events = FULL }, { Events = BROWSE }
  end
  local s = { A = A, env = env, bus = bus, now = Fx.NOW, states = 0 }
  env.time = function() return s.now end
  A.Main.InitModules(nil)
  A.Main.Setup()
  A.Controller.Reload()
  env.C_Timer.flush()
  A.Bus.On("SCAN_STATE", function() s.states = s.states + 1 end)
  return s
end

local function eventCount(bus)
  local n = 0
  for _ in pairs(bus.registered) do n = n + 1 end
  return n
end

-- ---------------------------------------------------------------------------
-- Hearing it
-- ---------------------------------------------------------------------------
test("it listens to both of Auctionator's scans on its event bus, once", function()
  local s = setup()
  H.eq(s.bus.calls, 1)
  H.eq(eventCount(s.bus), 8, "start, progress, complete and failed, for the full scan and the browse scan")
  H.truthy(s.bus.registered[FULL.ScanProgress] and s.bus.registered[BROWSE.ScanProgress])
  H.truthy(s.A.AutoScan.ListenToAuctionator())
  H.eq(s.bus.calls, 1, "asking again does not register again")
end)

test("on the client where Auctionator's legacy source replaces the full scan's event names, those are the ones listened to", function()
  local A, env = Boot.boot({ raw = true })
  local bus = newBus()
  local a = env.Auctionator
  -- Source_LegacyAH/FullScan/Events.lua, which loads after the modern file and replaces its table
  a.EventBus = bus
  a.FullScan = { Events = { ScanStart = "get_all_scan_start", ScanProgress = "get_all_scan_progress",
    ScanComplete = "get_all_scan_complete", ScanFailed = "get_all_scan_failed" } }
  a.IncrementalScan = { Events = BROWSE }
  A.Main.InitModules(nil); A.Main.Setup(); A.Controller.Reload(); env.C_Timer.flush()
  H.truthy(A.AutoScan.listening)
  H.truthy(bus.registered["get_all_scan_progress"], "the names it has now")
  H.falsy(bus.registered["replicate_scan_progress"], "not the modern ones")
  bus.fire("get_all_scan_start")
  bus.fire("get_all_scan_progress", 0.3)
  H.eq(A.AutoScan.Progress().text, "Auctionator is scanning: 30%")
  bus.fire(BROWSE.ScanStart)
  bus.fire(BROWSE.ScanProgress, 0.6)
  H.eq(A.AutoScan.Progress().text, "Auctionator is scanning: 60%", "and the browse scan too")
end)

test("a full scan's progress is followed from its start to its end", function()
  local s = setup()
  H.eq(s.A.AutoScan.Progress().state, "idle")
  H.falsy(s.A.AutoScan.Busy())
  s.bus.fire(FULL.ScanStart)
  local p = s.A.AutoScan.Progress()
  H.eq({ p.state, p.fraction }, { "running", 0 })
  H.truthy(s.A.AutoScan.Busy())
  s.bus.fire(FULL.ScanProgress, 0.42)
  p = s.A.AutoScan.Progress()
  H.near(p.fraction, 0.42)
  H.eq(p.text, "Auctionator is scanning: 42%")
  s.bus.fire(FULL.ScanProgress, 0.99)
  H.eq(s.A.AutoScan.Progress().text, "Auctionator is scanning: 99%")
  s.bus.fire(FULL.ScanComplete, {})
  p = s.A.AutoScan.Progress()
  H.eq({ p.state, p.fraction, p.text }, { "done", 1, "Done." })
  H.falsy(s.A.AutoScan.Busy())
  H.truthy(s.states >= 4, "the window was told each time")
end)

test("a browse scan's progress is followed the same way", function()
  local s = setup()
  s.bus.fire(BROWSE.ScanStart)
  s.bus.fire(BROWSE.ScanProgress, 0.5)
  H.eq(s.A.AutoScan.Progress().text, "Auctionator is scanning: 50%")
  s.bus.fire(BROWSE.ScanComplete, {})
  H.eq(s.A.AutoScan.Progress().state, "done")
end)

test("a scan that failed says so, and is not still counted as running", function()
  local s = setup()
  s.bus.fire(FULL.ScanStart)
  s.bus.fire(FULL.ScanProgress, 0.2)
  s.bus.fire(FULL.ScanFailed)
  local p = s.A.AutoScan.Progress()
  H.eq({ p.state, p.text }, { "failed", "Auctionator's scan did not finish." })
  H.falsy(s.A.AutoScan.Busy())
end)

test("a scan that is over is cleared when the player looks again, and a running one is not", function()
  local s = setup()
  s.bus.fire(FULL.ScanStart)
  s.A.AutoScan.Acknowledge()
  H.eq(s.A.AutoScan.Progress().state, "running", "a scan under way is not cleared")
  s.bus.fire(FULL.ScanComplete, {})
  s.A.AutoScan.Acknowledge()
  H.eq(s.A.AutoScan.Progress().state, "idle")
  s.bus.fire(FULL.ScanStart)
  s.bus.fire(FULL.ScanFailed)
  s.A.AutoScan.Acknowledge()
  H.eq(s.A.AutoScan.Progress().state, "idle")
end)

test("a scan nothing more was heard of for two minutes is not shown as running for ever", function()
  local s = setup()
  s.bus.fire(FULL.ScanStart)
  s.bus.fire(FULL.ScanProgress, 0.3)
  s.now = s.now + 100
  H.eq(s.A.AutoScan.Progress().state, "running")
  s.now = s.now + 30
  H.eq(s.A.AutoScan.Progress().state, "idle", "Auctionator would have said if it had failed")
  H.falsy(s.A.AutoScan.Busy())
  s.bus.fire(FULL.ScanProgress, 0.6)
  H.eq(s.A.AutoScan.Progress().state, "running", "and a scan that turns out to be going is shown again")
end)

test("when a scan finishes the window reads the new prices, a moment after, outside Auctionator's own call", function()
  local s = setup()
  local checked = 0
  s.A.Controller.CheckForNewData = function(force) if force then checked = checked + 1 end end
  s.bus.fire(FULL.ScanStart)
  s.bus.fire(FULL.ScanComplete, {})
  H.eq(checked, 0, "not inside the event")
  s.env.C_Timer.flush()
  H.eq(checked, 1)
end)

-- ---------------------------------------------------------------------------
-- Never in Auctionator's way
-- ---------------------------------------------------------------------------
test("nothing the listener does can raise an error inside Auctionator's scan", function()
  local s = setup()
  s.A.Controller.CheckForNewData = function() error("boom") end
  s.A.Bus.On("SCAN_STATE", function() error("a window that cannot draw") end)
  H.nothrows(function()
    s.bus.fire(FULL.ScanStart)
    s.bus.fire(FULL.ScanProgress, 0.3)
    s.bus.fire(FULL.ScanProgress, "junk")
    s.bus.fire(FULL.ScanProgress, nil)
    s.bus.fire(FULL.ScanProgress, 0 / 0)
    s.bus.fire(FULL.ScanProgress, {})
  end)
  H.near(s.A.AutoScan.Progress().fraction, 0.3, 1e-9, "garbage does not move the bar")
  H.nothrows(function() s.bus.fire(FULL.ScanComplete) end)
  H.eq(s.A.AutoScan.Progress().state, "done", "and it still heard the end")
  s.env.time = function() error("no clock") end
  H.nothrows(function() s.bus.fire(FULL.ScanStart) end, "not even when the game's own functions fail")
end)

test("a fraction outside 0 to 1 is held to it", function()
  local s = setup()
  s.bus.fire(FULL.ScanStart)
  s.bus.fire(FULL.ScanProgress, 7)
  H.eq(s.A.AutoScan.Progress().fraction, 1)
  s.bus.fire(FULL.ScanProgress, -2)
  H.eq(s.A.AutoScan.Progress().fraction, 0)
end)

test("an Auctionator with no event bus, or an event table that is not what it was, is simply not listened to", function()
  local s = setup({ noBus = true })
  H.falsy(s.A.AutoScan.ListenToAuctionator())
  H.eq(s.A.AutoScan.Progress().state, "idle")
  local t = setup()
  t.env.Auctionator.EventBus.Register = function() error("a different bus") end
  t.A.AutoScan.listening = false
  H.nothrows(function() H.falsy(t.A.AutoScan.ListenToAuctionator()) end)
end)

test("with no Auctionator the progress is the own scanner's", function()
  local s = setup()
  s.env.Auctionator = false
  H.eq(s.A.AutoScan.Backend(), "own")
  H.eq(s.A.AutoScan.Progress().state, s.A.Scanner.Progress().state)
  H.eq(s.A.AutoScan.Busy(), s.A.Scanner.Busy())
end)

-- ---------------------------------------------------------------------------
-- On the window's status strip
-- ---------------------------------------------------------------------------
test("the window's status strip says how far a scan has got", function()
  local s = setup()
  local win = Boot.open(s.A, s.env)
  local function strip() return (win.statusRight:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  H.falsy(strip():find("Scanning", 1, true))
  s.bus.fire(FULL.ScanStart)
  s.bus.fire(FULL.ScanProgress, 0.42)
  H.eq(strip(), "Scanning 42%")
  s.bus.fire(FULL.ScanComplete, {})
  H.falsy(strip():find("Scanning", 1, true), strip())
end)
