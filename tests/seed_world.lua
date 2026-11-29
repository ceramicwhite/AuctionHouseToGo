-- A seed as the website writes it, for the seed tests. Item 12359 is in Auctionator's fixture (own days 1000-1005);
-- 880001 and 880002 only the seed knows.
local Fx = require("fixtures")
local M = {}

function M.copy(t)
  if type(t) ~= "table" then return t end
  local out = {}
  for k, v in pairs(t) do out[k] = M.copy(v) end
  return out
end

function M.sample(over)
  local seed = {
    format = 1,
    generatedAt = Fx.NOW - 3600,
    realm = "TestRealm",
    faction = "Horde",
    today = 1005,
    market = {
      ["12359"] = "11240|1003,10800,11800,52;1004,11000,11000,30;1005,10900,11240,44",
      ["880001"] = "5000|1004,5000,5000,3;1005,4800,5200,7",
      ["880002"] = "900|1005,900,900,",
    },
    items = {
      [880001] = { "Seed Item", 2, nil, 7, 12, 0, 400, 5, 10 },
    },
  }
  for k, v in pairs(over or {}) do
    if v == false then seed[k] = nil else seed[k] = v end      -- false removes a field
  end
  return seed
end

local Boot = require("boot_ui")

-- opts: seed (table | false for no folder), thin, fixture (Auctionator overrides), empty (an Auctionator database with no prices),
-- reload (default true)
function M.boot(opts)
  opts = opts or {}
  local holder = {}
  local calls = {}
  local env = {
    UnitName = function() return "Thrall" end,
    GetRealmName = function() return "TestRealm" end,
    UnitFactionGroup = function() return "Horde" end,
    GetAddOnMetadata = function(_, field) if field == "Version" then return "1.9.0" end end,
    C_AddOns = {
      LoadAddOn = function(name)
        calls[#calls + 1] = name
        if opts.seed == false then return false, "MISSING" end
        holder.env.ALMANAC_SEED = opts.seed or M.sample()
        return true
      end,
    },
  }
  local A, e = Boot.boot({ env = env, noReload = true, fixture = opts.fixture })
  holder.env = e
  if opts.empty then
    for k in pairs(e.Auctionator.Database.db) do e.Auctionator.Database.db[k] = nil end
  end
  A.Seed.THIN = opts.thin or 7
  if opts.reload ~= false then
    A.Controller.Reload()
    e.C_Timer.flush()
  end
  return A, e, calls
end

return M
