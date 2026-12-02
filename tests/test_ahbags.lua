local H = require("harness")
local Boot = require("boot_ui")
local test = H.test

-- "Keep my bags closed when the Auction House opens" (Core/AHBags.lua). The game's own Auction House opens every bag when it
-- opens (AuctionHouseFrame:OnShow calls OpenAllBags(self)); with the option on, the bags that call opened are closed again.
-- The bags here follow the game's own ContainerFrame.lua: OpenAllBags(frame) opens them (and remembers the frame) only when no
-- bag is open, and CloseAllBags(frame) closes them only when that frame was the one that opened them.

local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- o.noOpen: a client with no OpenAllBags. o.noHook: no hooksecurefunc. o.on: the option is on from the start.
local function setup(o)
  o = o or {}
  local s = { bagsOpen = false, openedBy = nil, closes = 0 }
  local env = {
    Enum = { PlayerInteractionType = { Auctioneer = 21 } },
    print = function() end,
  }
  env.InCombatLockdown = function() return s.inCombat == true end
  if not o.noOpen then
    function env.OpenAllBags(frame)
      if s.bagsOpen then return end
      if frame and not s.openedBy then s.openedBy = frame end
      s.bagsOpen = true
    end
  end
  function env.CloseAllBags(frame)
    s.closes = s.closes + 1
    if s.failClose then error("a bag addon broke CloseAllBags") end
    if frame and frame ~= s.openedBy then return false end
    s.openedBy = nil
    local was = s.bagsOpen
    s.bagsOpen = false
    return was
  end
  if not o.noHook then
    env.hooksecurefunc = function(obj, name, fn)
      local original = obj[name]
      obj[name] = function(...)
        local result = original(...)
        fn(...)
        return result
      end
    end
  end
  local A, e = Boot.boot({ env = env })
  s.A, s.env = A, e
  A.Set("autoScan", false)
  A.Set("scanTab", false)
  A.Set("ahPanel", false)
  if o.on then A.Set("keepBagsClosed", true) end
  s.ahf = e.CreateFrame("Frame", "AuctionHouseFrame", e.UIParent)
  -- what the game does when the Auction House opens (Blizzard_AuctionHouseUI/Blizzard_AuctionHouseFrame.lua, OnShow)
  function s.talk() if e.OpenAllBags then e.OpenAllBags(s.ahf) end end
  -- and when it closes (OnHide)
  function s.leave() e.CloseAllBags(s.ahf) end
  return s
end

test("by default the Auction House opens the bags as the game does: nothing is changed", function()
  local s = setup()
  H.eq(s.A.Get("keepBagsClosed"), false, "off until the player turns it on")
  s.talk()
  H.truthy(s.bagsOpen, "the game's own behavior is left alone")
  H.eq(s.closes, 0, "no bag is closed by Auction House To Go")
end)

test("with the option on, the bags the Auction House opened are closed again", function()
  local s = setup({ on = true })
  s.talk()
  H.falsy(s.bagsOpen, "closed")
  H.eq(s.openedBy, nil, "the game forgets the Auction House opened them, as when it closes them itself")
end)

test("bags the player had open already stay open", function()
  local s = setup({ on = true })
  s.env.OpenAllBags(nil)          -- the player pressed B before talking to the auctioneer
  s.talk()
  H.truthy(s.bagsOpen)
end)

test("bags opened for another window (the mailbox, a vendor) are not touched", function()
  local s = setup({ on = true })
  local mail = {}
  s.env.OpenAllBags(mail)
  H.truthy(s.bagsOpen)
  s.env.OpenAllBags(s.ahf)        -- the Auction House opens while they are open: it did not open them
  H.truthy(s.bagsOpen, "still open")
  H.eq(s.openedBy, mail)
end)

test("the option works at once, without a reload, both ways", function()
  local s = setup()
  s.talk()
  H.truthy(s.bagsOpen)
  s.leave()
  H.falsy(s.bagsOpen)
  s.A.Set("keepBagsClosed", true)
  s.talk()
  H.falsy(s.bagsOpen, "on: closed")
  s.A.Set("keepBagsClosed", false)
  s.talk()
  H.truthy(s.bagsOpen, "off again: the game's own behavior")
end)

test("hooked once, however many times it is started", function()
  local s = setup({ on = true })
  s.A.AHBags.Start()
  s.A.AHBags.Start()
  s.talk()
  H.eq(s.closes, 1, "one close for one opening")
end)

test("a fault in the bags' own function is never an error in the Auction House", function()
  local s = setup({ on = true })
  s.failClose = true
  H.nothrows(function() s.talk() end)
  H.truthy(s.A.AHBags.lastError and s.A.AHBags.lastError:find("broke CloseAllBags", 1, true), "it is kept for /ahtg debug")
  H.truthy(table.concat(s.A.AHBags.DebugLines(), "\n"):find("broke CloseAllBags", 1, true))
end)

test("a client without OpenAllBags or hooksecurefunc loads, and /ahtg debug says why", function()
  local noOpen = setup({ on = true, noOpen = true })
  H.nothrows(function() noOpen.talk() end)
  H.truthy(noOpen.A.AHBags.DebugLines()[1]:find("no OpenAllBags", 1, true), noOpen.A.AHBags.DebugLines()[1])
  local noHook = setup({ on = true, noHook = true })
  H.nothrows(function() noHook.talk() end)
  H.truthy(noHook.A.AHBags.DebugLines()[1]:find("no hooksecurefunc", 1, true), noHook.A.AHBags.DebugLines()[1])
  H.truthy(noHook.bagsOpen, "nothing was done")
end)

test("/ahtg debug says what happens to the bags", function()
  local s = setup()
  H.eq(plain(s.A.AHBags.DebugLines()[1]), "Bags at the Auction House: the game opens them (left alone)")
  s.A.Set("keepBagsClosed", true)
  H.eq(plain(s.A.AHBags.DebugLines()[1]), "Bags at the Auction House: kept closed")
  H.truthy(table.concat(s.A.Debug.Lines(), "\n"):find("Bags at the Auction House: kept closed", 1, true), "it is in the report")
end)

test("Options has the box, off to start with", function()
  local s = setup()
  s.A.UI.Settings.Toggle()
  local S = s.A.UI.Settings
  H.falsy(S.keepBagsCheck.check:IsShown(), "off")
  S.keepBagsCheck:Click()
  H.truthy(S.keepBagsCheck.check:IsShown())
  H.eq(s.A.Get("keepBagsClosed"), true)
  s.talk()
  H.falsy(s.bagsOpen, "and it works")
end)

test("in combat nothing is closed: the game's bag frames are not touched by Auction House To Go then", function()
  local s = setup({ on = true })
  s.inCombat = true
  s.talk()
  H.truthy(s.bagsOpen, "left as the game made them")
  H.eq(s.closes, 0, "CloseAllBags was not called")
  s.inCombat = false
  s.leave()
  s.talk()
  H.falsy(s.bagsOpen, "and out of combat it works again")
end)

test("a game with no CloseAllBags is left alone, with no error", function()
  local s = setup({ on = true })
  s.env.CloseAllBags = nil
  H.nothrows(function() s.talk() end)
  H.truthy(s.bagsOpen)
  H.eq(s.A.AHBags.lastError, nil, "not even a fault: there is just nothing to call")
end)

test("Options shows the box ticked when it is on", function()
  local s = setup({ on = true })
  s.A.UI.Settings.Toggle()
  H.truthy(s.A.UI.Settings.keepBagsCheck.check:IsShown())
end)
