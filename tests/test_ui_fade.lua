local H = require("harness")
local Boot = require("boot_ui")
local Stub = require("ui_stub")
local test = H.test

-- The window fades while the player moves (UI/Fade.lua): the game says the player's speed (GetUnitSpeed, asked a few times a second),
-- and while it is above 0 and the option is on, the window's opacity eases down to the opacity the player chose; when they stop it
-- eases back to fully opaque.

-- s.speed is what the game says the player's current speed is.
local function setup(o)
  o = o or {}
  local s = { speed = 0, calls = 0 }
  local env = {}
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
