local H = require("harness")
local Boot = require("boot_ui")
local Stub = require("ui_stub")
local test = H.test

-- The window fades while the player moves (UI/Fade.lua): the game says the player's speed (GetUnitSpeed, asked a few times a second),
-- and while it is above 0 and the option is on, the window's opacity eases down to the opacity the player chose; when they stop it
-- eases back to fully opaque. A player carried on a flight path (UnitOnTaxi) is going fast but is not moving themselves, so the
-- window does not fade for it.

-- s.speed is what the game says the player's current speed is, and s.taxi whether it says the player is on a flight path (what it
-- answers is whatever s.taxi is, so 1 and nil can be tried as well as true and false). o.noTaxi leaves UnitOnTaxi out of the game, as a
-- game without it would, and o.taxiExplodes makes it raise an error.
local function setup(o)
  o = o or {}
  local s = { speed = 0, calls = 0, taxi = false, taxiAsked = {} }
  local env = {}
  if not o.noTaxi then
    env.UnitOnTaxi = function(unit)
      s.taxiAsked[#s.taxiAsked + 1] = unit
      if o.taxiExplodes then error("no such unit") end
      return s.taxi
    end
  end
  if not o.noSpeed then
    env.GetUnitSpeed = function(unit)
      s.calls = s.calls + 1
      if o.explode then error("no such unit") end
      return s.speed, 7, 7, 4.7
    end
  end
  local A, e = Boot.boot({ env = env })
  s.A, s.env = A, e
  s.win = A.UI.Window.Get()
  function s.open() s.win:Show(); Stub.settle(e) end
  function s.frames(n, dt)
    local t = A.UI.Fade.ticker
    for _ = 1, n do t.__scripts.OnUpdate(t, dt or 1 / 60) end
  end
  function s.alpha() return s.win:GetAlpha() end
  return s
end

test("the options start with the fade on at 40%", function()
  local s = setup()
  H.eq(s.A.db.settings.fadeWhileMoving, true)
  H.eq(s.A.db.settings.fadeOpacity, 0.4)
end)

test("a window that is open and a player who stands still: fully opaque", function()
  local s = setup()
  s.open()
  s.frames(120)
  H.eq(s.alpha(), 1)
end)

test("when the player moves the window eases down to the chosen opacity, and not below it", function()
  local s = setup()
  s.open()
  s.speed = 7
  local previous, first = 1, nil
  for frame = 1, 180 do
    s.frames(1)
    local a = s.alpha()
    H.truthy(a <= previous + 1e-9, "only ever down while it fades")
    H.truthy(a >= 0.4 - 1e-9, "never past the chosen opacity")
    if frame == 12 then first = a end
    previous = a
  end
  H.near(s.alpha(), 0.4, 0.01)
  H.truthy(first < 1 and first > 0.45, "it glides: part of the way after a fifth of a second (" .. tostring(first) .. ")")
end)

test("when the player stops it eases back to fully opaque", function()
  local s = setup()
  s.open()
  s.speed = 7
  s.frames(180)
  s.speed = 0
  local previous = s.alpha()
  for _ = 1, 180 do
    s.frames(1)
    H.truthy(s.alpha() >= previous - 1e-9, "only ever up")
    previous = s.alpha()
  end
  H.eq(s.alpha(), 1)
end)

test("the opacity is the player's choice, and changes at once while they move", function()
  local s = setup()
  s.open()
  s.speed = 7
  s.A.Set("fadeOpacity", 0.7)
  s.frames(180)
  H.near(s.alpha(), 0.7, 0.01)
  s.A.Set("fadeOpacity", 0.2)
  s.frames(180)
  H.near(s.alpha(), 0.2, 0.01)
end)

test("a nonsense opacity is held to what makes sense: never invisible, never more than opaque", function()
  local s = setup()
  s.open()
  s.speed = 7
  s.A.Set("fadeOpacity", 0.01)
  s.frames(240)
  H.near(s.alpha(), 0.1, 0.01, "at least 10%: a window you cannot see cannot be got back")
  s.A.Set("fadeOpacity", 5)
  s.frames(240)
  H.near(s.alpha(), 1, 0.01)
  s.A.Set("fadeOpacity", "junk")
  s.frames(240)
  H.near(s.alpha(), 0.4, 0.01, "the default")
end)

test("switched off, it never fades, and a window that is faded comes back", function()
  local s = setup()
  s.open()
  s.A.Set("fadeWhileMoving", false)
  s.speed = 7
  s.frames(240)
  H.eq(s.alpha(), 1)
  s.A.Set("fadeWhileMoving", true)
  s.frames(240)
  H.near(s.alpha(), 0.4, 0.01)
  s.A.Set("fadeWhileMoving", false)
  s.frames(240)
  H.eq(s.alpha(), 1)
end)

test("the game is asked how fast the player moves a few times a second, not every frame", function()
  local s = setup()
  s.open()
  local before = s.calls
  s.frames(60, 1 / 60)                    -- one second
  local asked = s.calls - before
  H.truthy(asked >= 8 and asked <= 12, "about ten times: " .. asked)
end)

test("a game with no GetUnitSpeed, or one that raises an error, simply never fades", function()
  local s = setup({ noSpeed = true })
  s.open()
  s.frames(60)
  H.eq(s.alpha(), 1)
  local t = setup({ explode = true })
  t.open()
  t.speed = 7
  H.nothrows(function() t.frames(60) end)
  H.eq(t.alpha(), 1)
end)

test("a speed the game gives in a form that cannot be compared is no speed, and raises no error", function()
  local s = setup()
  s.open()
  s.env.GetUnitSpeed = function() return {} end
  H.nothrows(function() s.frames(60) end)
  H.eq(s.alpha(), 1)
  s.env.GetUnitSpeed = function() return nil end
  H.nothrows(function() s.frames(60) end)
  H.eq(s.alpha(), 1)
end)

test("a window that is already where it should be is not told its opacity again every frame", function()
  local s = setup()
  s.open()
  s.speed = 7
  s.frames(240)
  local sets = 0
  local original = s.win.SetAlpha
  s.win.SetAlpha = function(self, a) sets = sets + 1; return original(self, a) end
  s.frames(120)
  H.eq(sets, 0)
  s.speed = 0
  s.frames(240)
  H.truthy(sets > 0 and sets < 240, "it is told while it moves: " .. sets)
  H.eq(s.alpha(), 1)
end)

test("a window shown while the player is moving is faded from the start, and not when they are still", function()
  local s = setup()
  s.speed = 7
  s.open()
  H.near(s.alpha(), 0.4, 0.001, "no fade-in from fully opaque on opening")
  s.win:Hide()
  s.speed = 0
  s.win:Show()
  H.eq(s.alpha(), 1)
end)

test("the ticker is a child of the window, so it only runs while the window is open", function()
  local s = setup()
  H.eq(s.A.UI.Fade.ticker:GetParent(), s.win)
end)

-- ---------------------------------------------------------------------------
-- A flight path
-- ---------------------------------------------------------------------------
test("on a flight path the window stays fully opaque, though the game says the player is going fast", function()
  local s = setup()
  s.open()
  s.speed = 14
  s.taxi = true
  s.frames(240)
  H.eq(s.alpha(), 1)
  H.eq(s.taxiAsked[1], "player", "it is the player who is asked about")
end)

test("a window opened on a flight path is opaque from the start", function()
  local s = setup()
  s.speed = 14
  s.taxi = true
  s.open()
  H.eq(s.alpha(), 1, "no fade on opening")
  s.frames(60)
  H.eq(s.alpha(), 1)
end)

test("getting on a flight path while faded brings the window back, and getting off while still moving fades it again", function()
  local s = setup()
  s.open()
  s.speed = 7
  s.frames(180)
  H.near(s.alpha(), 0.4, 0.01, "running to the flight master")
  s.taxi = true
  s.speed = 14
  s.frames(180)
  H.eq(s.alpha(), 1, "in the air")
  s.taxi = false
  s.speed = 7
  s.frames(180)
  H.near(s.alpha(), 0.4, 0.01, "landed and running")
  s.speed = 0
  s.frames(180)
  H.eq(s.alpha(), 1)
end)

test("the game's older answer for a flight path, 1, counts as one, and nothing else does", function()
  local s = setup()
  s.open()
  s.speed = 7
  s.taxi = 1
  s.frames(180)
  H.eq(s.alpha(), 1, "1 is on a flight path")
  for _, notTaxi in ipairs({ false, "no", 0, {} }) do
    s.taxi = notTaxi
    s.frames(180)
    H.near(s.alpha(), 0.4, 0.01, "not on one: " .. type(notTaxi))
    s.taxi = 1
    s.frames(180)
  end
  s.taxi = nil
  s.frames(180)
  H.near(s.alpha(), 0.4, 0.01, "nil is not on one")
end)

test("a game with no UnitOnTaxi, or one that raises an error from it, still fades as before", function()
  local s = setup({ noTaxi = true })
  s.open()
  s.speed = 7
  H.nothrows(function() s.frames(180) end)
  H.near(s.alpha(), 0.4, 0.01)
  local t = setup({ taxiExplodes = true })
  t.open()
  t.speed = 7
  H.nothrows(function() t.frames(180) end)
  H.near(t.alpha(), 0.4, 0.01)
end)

test("a flight path is only asked about while the player is going somewhere, and not every frame", function()
  local s = setup()
  s.open()
  s.frames(60)
  H.eq(#s.taxiAsked, 0, "standing still: nothing to ask")
  s.speed = 7
  s.frames(60, 1 / 60)                    -- one second
  H.truthy(#s.taxiAsked >= 8 and #s.taxiAsked <= 12, "about ten times a second: " .. #s.taxiAsked)
end)

test("the player on a flight path who has the fade switched off still sees a fully opaque window, and it still comes back", function()
  local s = setup()
  s.open()
  s.A.Set("fadeWhileMoving", false)
  s.speed = 14
  s.taxi = true
  s.frames(180)
  H.eq(s.alpha(), 1)
  s.A.Set("fadeWhileMoving", true)
  s.frames(180)
  H.eq(s.alpha(), 1, "turned on in the air: still opaque")
  s.taxi = false
  s.frames(180)
  H.near(s.alpha(), 0.4, 0.01)
end)
