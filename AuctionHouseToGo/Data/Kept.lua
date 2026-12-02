local ADDON, A = ...

-- The market the addon last wrote to its saved file, read back when Auctionator is not installed. A disabled addon's saved data is not
-- loaded at all, so started with Auctionator disabled this addon would see only what Zygor had (hours older) and call that the
-- last scan, and every item only Auctionator knew would be gone. The saved-file copy (Core/Export.lua) is written at every logout
-- from everything the addon knows, Auctionator's prices included, and carries the time of the newest scan behind it
-- (AHTG_DB.export.lastScan), so it is the addon's own record of the last scan: this module is a source of prices that reads it. It
-- keeps nothing of its own (a second copy of the market would double the saved file, and the game's saved-variable files have a
-- limit on how many different values one can hold).
--
-- It is read only without Auctionator: while Auctionator is there its own data is the live one. It is read only for the market it is
-- of (the realm and faction the block was written for), never another's. It needs "Include a copy of the prices in the saved file" on
-- in Options, since that is what writes the block. Each logout rewrites the block from the sources, this one among them, with the days
-- past the history window dropped, so nothing in it outlives the window.
local Kept = {}
A.Kept = Kept
Kept.name = "kept"           -- what Adapter.LastScan calls it

local function active() return not A.Adapter.Installed() end

-- The saved-file block, if it is of this player's market.
local function block()
  local e = A.db and A.db.export
  if type(e) ~= "table" or type(e.market) ~= "table" then return nil end
  local realm = A.Adapter.Realm()
  if realm ~= nil and e.realm ~= realm then return nil end
  local faction = A.env.UnitFactionGroup and A.env.UnitFactionGroup("player")
  if faction and e.faction and e.faction ~= faction then return nil end
  return e
end

local function cutoff() return A.Adapter.Today() - A.Adapter.HistoryDays() end

function Kept.Keys()
  local out = {}
  if not active() then return out end
  local e = block()
  if not e then return out end
  local limit = cutoff()
  for key, text in pairs(e.market) do
    -- the newest day is read from the text: a key with nothing inside the window is not offered
    local newest = type(text) == "string" and tonumber(text:match(";(%d+),[^;]*$") or text:match("|(%d+),[^;]*$"))
    if newest and newest > limit then out[#out + 1] = key end
  end
  return out
end

function Kept.Series(key)
  if not active() then return nil end
  local e = block()
  local series = e and e.market[key] and A.Export.Unpack(e.market[key])
  if not series then return nil end
  A.Export.TrimDays(series, cutoff())
  if #series.days == 0 then return nil end
  series.key = key
  return series
end

-- The time of the newest scan the saved block is of; nil with Auctionator there, or when the block does not say.
function Kept.LastScan()
  if not active() then return nil end
  local e = block()
  return e and tonumber(e.lastScan) or nil
end

-- One line for /ahtg debug.
function Kept.DebugLine()
  local e = A.db and A.db.export
  if type(e) ~= "table" or type(e.market) ~= "table" then
    return "Saved market: none yet (it is written when you log out or /reload)"
  end
  local count = 0
  for _ in pairs(e.market) do count = count + 1 end
  local state = active() and (block() and ", in use: Auctionator is not installed" or ", NOT in use: it is of another market") or ""
  return string.format("Saved market: %d items for %s, as of the scan of %s%s", count, tostring(e.realm),
    tonumber(e.lastScan) and A.Format.DateTime(tonumber(e.lastScan)) or "an unknown time", state)
end
