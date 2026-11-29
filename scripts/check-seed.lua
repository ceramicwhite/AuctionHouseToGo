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

-- The seed file is run unsandboxed in every player's game, so it must be data and nothing else. Here it runs with an environment
-- that fails on any global it reads and any global it sets but ALMANAC_SEED, under an instruction limit, and the table it makes
-- may hold only tables, strings, numbers and booleans.
local env = setmetatable({}, {
  __index = function(_, k) error("the seed reads the global " .. tostring(k) .. "; a seed is data only", 2) end,
  __newindex = function(t, k, v)
    if k ~= "ALMANAC_SEED" then error("the seed sets the global " .. tostring(k) .. "; a seed is data only", 2) end
    rawset(t, k, v)
  end,
})
local chunk, err = loadfile(path, "t", env)
if not chunk then fail("it is not Lua: " .. tostring(err)) end
debug.sethook(function() error("the seed runs for too long", 2) end, "", 50000000)
local ok, ran = pcall(chunk)
debug.sethook()
if not ok then fail("it fails when run: " .. tostring(ran)) end

local function dataOnly(v, depth, seen)
  local t = type(v)
  if t == "string" or t == "number" or t == "boolean" then return true end
  if t ~= "table" or depth > 6 or seen[v] then return false end
  seen[v] = true
  for k, x in pairs(v) do
    local kt = type(k)
    if (kt ~= "string" and kt ~= "number") or not dataOnly(x, depth + 1, seen) then return false end
  end
  seen[v] = nil
  return true
end

local A = { env = { time = function() return now or os.time() end } }
A.RegisterEvent = function() end      -- Core/Export.lua listens for the game saving; nothing here does
for _, rel in ipairs({ "Core/Format.lua", "Core/Export.lua", "Data/Seed.lua" }) do
  local f = assert(loadfile(addonDir .. "/" .. rel))
  f("AuctionatorAlmanac", A)
end

local seed = rawget(env, "ALMANAC_SEED")
if not dataOnly(seed, 0, {}) then fail("it holds something that is not plain data (a function, or a table that loops)") end
local today = math.floor(((now or os.time()) - 1577836800) / 86400)      -- Auctionator's day number: days since 2020-01-01
local valid, why = A.Seed.Validate(seed, realm, faction, today)
if not valid then fail(why) end

-- Lua 5.1, the game's, stops a file with more than 262,143 constants in one chunk; every item here brings a key, a price text and a
-- name, and the numbers in its row. This leaves room to spare.
local MAX_ITEMS = 30000
local items = 0
for key, text in pairs(valid.market) do
  local series = A.Export.Unpack(text)
  if not series or #series.days == 0 then fail("the price text for item " .. tostring(key) .. " is damaged") end
  if #series.days > 21 then fail("item " .. tostring(key) .. " has more than 21 days") end
  items = items + 1
end
if items > MAX_ITEMS then fail("it has " .. items .. " items, more than the " .. MAX_ITEMS .. " one file may hold") end
if items < minItems then fail("it has " .. items .. " items, fewer than the " .. minItems .. " required") end
for id, row in pairs(valid.items or {}) do
  if type(id) ~= "number" or id < 1 then fail("an item row has the key " .. tostring(id)) end
  if type(row) ~= "table" or type(row[1]) ~= "string" then fail("item " .. tostring(id) .. " has no name") end
  for i = 2, 9 do
    if row[i] ~= nil and type(row[i]) ~= "number" then fail("item " .. tostring(id) .. " has a field that is not a number") end
  end
end
print(string.format("ok items=%d generatedAt=%d", items, valid.generatedAt))
