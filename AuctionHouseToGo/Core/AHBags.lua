local ADDON, A = ...

-- "Keep my bags closed when the Auction House opens" (off to start with).
--
-- Auction House To Go does not open your bags: the game's own Auction House does, every time it opens (its OnShow calls
-- OpenAllBags(self), and the game has no setting to stop it). With the option on, the call is hooked with hooksecurefunc, which runs
-- after it, and the bags it opened are closed again with the game's own CloseAllBags(AuctionHouseFrame).
-- CloseAllBags(frame) closes the bags only when that frame is the one that opened them, so bags you had open yourself (or that the
-- mailbox or a vendor opened) stay open, and nothing else is touched. The option is read on each opening, so it takes effect at once.
local AHBags = {}
A.AHBags = AHBags

AHBags.hooked = false
AHBags.problem = nil      -- why it could not be hooked, for /ahtg debug
AHBags.lastError = nil    -- the last fault in a hook, for /ahtg debug (it is never raised in the Auction House)

local function keepClosed(frame)
  if A.Get("keepBagsClosed") ~= true then return end
  local env = A.env
  if frame == nil or frame ~= env.AuctionHouseFrame or type(env.CloseAllBags) ~= "function" then return end
  -- Hiding the game's bag frames from an addon is something the game may refuse in combat: leave them as the game made them.
  if type(env.InCombatLockdown) == "function" and env.InCombatLockdown() then return end
  env.CloseAllBags(frame)
end

function AHBags.Start()
  if AHBags.hooked then return end
  local env = A.env
  if type(env.hooksecurefunc) ~= "function" then
    AHBags.problem = "this client has no hooksecurefunc"
  elseif type(env.OpenAllBags) ~= "function" then
    AHBags.problem = "this client has no OpenAllBags"
  elseif not pcall(env.hooksecurefunc, env, "OpenAllBags", function(frame)
    local ok, err = pcall(keepClosed, frame)
    if not ok then AHBags.lastError = tostring(err) end
  end) then
    AHBags.problem = "OpenAllBags could not be hooked"
  else
    AHBags.hooked, AHBags.problem = true, nil
  end
end

-- Lines for /ahtg debug.
function AHBags.DebugLines()
  local line
  if not AHBags.hooked then
    line = "Bags at the Auction House: not hooked (" .. (AHBags.problem or "it is hooked at login") .. ")"
  elseif A.Get("keepBagsClosed") == true then
    line = "Bags at the Auction House: kept closed"
  else
    line = "Bags at the Auction House: the game opens them (left alone)"
  end
  if AHBags.lastError then return { line, "Bags at the Auction House: the last error was " .. AHBags.lastError } end
  return { line }
end
