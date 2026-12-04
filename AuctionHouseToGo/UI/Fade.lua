local ADDON, A = ...

-- The window fades while the player moves, so the world can be seen through it, and comes back when they stop. On by default;
-- the options turn it off and choose how transparent it gets (fadeWhileMoving, fadeOpacity).
--
-- The game says how fast the player is going (GetUnitSpeed, 0 when standing still). It is asked a few times a second, not every
-- frame, and the window's opacity eases toward where it should be, so it glides instead of flicking. Everything is guarded: a
-- game without GetUnitSpeed, or one that raises an error from it, simply means the window never fades. A player carried on a flight
-- path (UnitOnTaxi) goes fast without moving themselves, so the window stays opaque for that: it is a time to read it, not to see
-- through it.
local Fade = {}
A.UI.Fade = Fade

Fade.DEFAULT = 0.4      -- how opaque the window is while the player moves, until they choose
Fade.MIN = 0.1          -- the least the player can choose: a window that cannot be seen cannot be got back
Fade.POLL = 0.1         -- seconds between asking the game how fast the player is going
Fade.EASE = 8           -- how fast the opacity closes on where it should be: a bit over a tenth of a second to cover most of a gap
Fade.ticker = nil       -- the frame that runs it, a child of the window so it only runs while the window is open

local moving = false    -- what the game last said
local alpha = 1         -- the opacity the window should have now
local applied = nil     -- the opacity the window was last given (the game keeps opacity in single precision, so it is not read back to compare)
local sincePoll = 0

function Fade.Enabled() return A.Get("fadeWhileMoving") ~= false end

-- How opaque the window is while the player moves: the player's choice held to what makes sense, else the default.
function Fade.Opacity()
  local value = tonumber(A.Get("fadeOpacity"))
  if not value or value ~= value then return Fade.DEFAULT end
  return math.min(1, math.max(Fade.MIN, value))
end

-- Whether the game says the player is being carried on a flight path (it answers true, or 1 in older games). Guarded like the speed: a
-- game without UnitOnTaxi, or one that raises an error from it or gives an answer that cannot be compared, is "not on one".
function Fade.OnTaxi()
  local taxi = A.env.UnitOnTaxi
  if type(taxi) ~= "function" then return false end
  local ok, on = pcall(function()
    local answer = taxi("player")
    return answer == true or answer == 1
  end)
  return ok and on == true
end

-- Whether the player is moving themselves: going somewhere, and not on a flight path. The flight path is only asked about when the
-- speed is above 0.
function Fade.IsMoving()
  local speed = A.env.GetUnitSpeed
  if type(speed) ~= "function" then return false end
  -- the comparison is inside the guard too: a value that cannot be compared raises an error there, and means "not moving"
  local ok, going = pcall(function() return speed("player") > 0 end)
  return ok and going == true and not Fade.OnTaxi()
end

-- The opacity the window should have now.
function Fade.Target()
  if not moving or not Fade.Enabled() then return 1 end
  return Fade.Opacity()
end

-- The window has just been opened: it is drawn as it should be at once, not faded in from fully opaque.
function Fade.Reset(win)
  moving = Fade.IsMoving()
  sincePoll = 0
  alpha = Fade.Target()
  win:SetAlpha(alpha)
  applied = alpha
end

-- One frame (`dt` seconds).
function Fade.Step(win, dt)
  dt = tonumber(dt) or 0
  sincePoll = sincePoll + dt
  if sincePoll >= Fade.POLL then
    sincePoll = 0
    moving = Fade.IsMoving()
  end
  local target = Fade.Target()
  local gap = target - alpha
  if math.abs(gap) < 0.005 then alpha = target else alpha = alpha + gap * math.min(1, dt * Fade.EASE) end
  if applied ~= alpha then
    win:SetAlpha(alpha)
    applied = alpha
  end
end

A.UI.Window.AddBuilder(function(win)
  local ticker = CreateFrame("Frame", nil, win)
  Fade.ticker = ticker
  ticker:SetScript("OnUpdate", function(_, dt) Fade.Step(win, dt) end)
  A.Bus.On("WINDOW_SHOWN", function() Fade.Reset(win) end)
end)
