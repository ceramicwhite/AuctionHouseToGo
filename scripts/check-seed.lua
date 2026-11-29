-- Checks one seed file the way the addon will read it, before anyone downloads it.
--   lua scripts/check-seed.lua <Seed.lua> <realm> <faction> [min-items] [now]
-- Exits 0 and prints "ok items=<n> generatedAt=<unix>" when the file is a seed for that realm and faction that the addon's own
-- Data/Seed.lua accepts, every item's price text passes the website's bounds (Core/Export.lua's Unpack), and it has at least
-- min-items items (default 1). Exits 1 and says why when not. `now` is for tests; it defaults to the clock.
local here = (arg[0]:match("^(.*)/[^/]*$")) or "."
local addonDir = here .. "/../AuctionatorAlmanac"

local path, realm, faction, minItems, now = arg[1], arg[2], arg[3], tonumber(arg[4]) or 1, tonumber(arg[5])
if not (path and realm and faction) then
  io.stderr:write("usage: lua scripts/check-seed.lua <Seed.lua> <realm> <faction> [min-items] [now]\n")
  os.exit(2)
end

local function fail(why)
  io.stderr:write("seed refused: " .. why .. "\n")
  os.exit(1)
end

-- The seed file runs with nothing but a table to put ALMANAC_SEED in, as in the game.
local env = {}
local chunk, err = loadfile(path, "t", env)
if not chunk then fail("it is not Lua: " .. tostring(err)) end
local ok, ran = pcall(chunk)
if not ok then fail("it fails when run: " .. tostring(ran)) end

local A = { env = { time = function() return now or os.time() end } }
A.RegisterEvent = function() end      -- Core/Export.lua listens for the game saving; nothing here does
for _, rel in ipairs({ "Core/Format.lua", "Core/Export.lua", "Data/Seed.lua" }) do
  local f = assert(loadfile(addonDir .. "/" .. rel))
  f("AuctionatorAlmanac", A)
end

local seed = env.ALMANAC_SEED
local day = type(seed) == "table" and seed.today or nil
local valid, why = A.Seed.Validate(seed, realm, faction, day)
if not valid then fail(why) end

local items = 0
for key, text in pairs(valid.market) do
  local series = A.Export.Unpack(text)
  if not series or #series.days == 0 then fail("the price text for item " .. tostring(key) .. " is damaged") end
  if #series.days > 21 then fail("item " .. tostring(key) .. " has more than 21 days") end
  items = items + 1
end
if items < minItems then fail("it has " .. items .. " items, fewer than the " .. minItems .. " required") end
for id in pairs(valid.items or {}) do
  if type(id) ~= "number" or id < 1 then fail("an item row has the key " .. tostring(id)) end
end
print(string.format("ok items=%d generatedAt=%d", items, valid.generatedAt))
