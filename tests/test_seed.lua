local H = require("harness")
local Fx = require("fixtures")
local test = H.test

-- The community seed (Data/Seed.lua): prices from the website, in a load-on-demand folder the addon opens only while the
-- player's own prices are thin. The seed's own file is `ALMANAC_SEED = { ... }`; here the folder's loader is a stub that
-- sets that global the way the game would when it runs the file.

local DAY = 86400

local W = require("seed_world")
local sample, copy = W.sample, W.copy

local FILES = { "Core/Init.lua", "Core/Format.lua", "Data/Adapter.lua", "Data/Seed.lua", "Core/Export.lua" }

-- opts: seed (the table the folder defines; false = no folder), settings, own (THIN override), calls (a table to log into)
local function world(opts)
  opts = opts or {}
  local calls = opts.calls or {}
  local env = Fx.env({
    UnitFactionGroup = function() return "Horde" end,
    GetRealmName = function() return "TestRealm" end,
  })
  local function loader(name)
    calls[#calls + 1] = name
    if opts.throws then error("boom") end
    if opts.seed == false then return false, "MISSING" end
    env.ALMANAC_SEED = opts.seed == nil and sample() or opts.seed
    return true
  end
  env.C_AddOns = { LoadAddOn = loader }
  if opts.realm then env.Auctionator.State.CurrentRealm = opts.realm end
  local A = H.newA(FILES, env)
  A.db = A.InitDB({})
  for k, v in pairs(opts.settings or {}) do A.db.settings[k] = v end
  if opts.thin then A.Seed.THIN = opts.thin end
  return A, env, calls
end

-- ---------------------------------------------------------------------------
-- Checking a seed
-- ---------------------------------------------------------------------------
test("Validate accepts a seed made for this realm and faction", function()
  local A = world()
  local seed, why = A.Seed.Validate(sample(), "TestRealm", "Horde", 1005)
  H.truthy(seed, why)
end)

test("Validate refuses each way a seed can be wrong, with a reason", function()
  local A = world()
  local function refused(seed, contains)
    local got, why = A.Seed.Validate(seed, "TestRealm", "Horde", 1005)
    H.falsy(got, "expected a refusal")
    H.truthy(type(why) == "string" and why:find(contains, 1, true), "reason was: " .. tostring(why))
  end
  refused(nil, "not a table")
  refused("text", "not a table")
  refused(sample({ format = 2 }), "format")
  refused(sample({ format = false }), "format")
  refused(sample({ faction = "Alliance" }), "faction")
  refused(sample({ faction = false }), "faction")
  refused(sample({ realm = "Elsewhere" }), "realm")
  refused(sample({ market = "x" }), "market")
  refused(sample({ market = {} }), "empty")
  refused(sample({ generatedAt = "yesterday" }), "generatedAt")
  refused(sample({ today = 99999 }), "today")
  refused(sample({ market = { ["g:19019:60"] = "1|1,1,1," } }), "key")
  refused(sample({ market = { ["12359"] = 5 } }), "key")
  refused(sample({ market = { ["0"] = "1|1,1,1," } }), "key")
  refused(sample({ items = "x" }), "items")
end)

test("a seed more than 30 days old is refused, and one more than 14 days old is flagged stale", function()
  local A = world()
  local old = sample({ generatedAt = Fx.NOW - 31 * DAY })
  local got, why = A.Seed.Validate(old, "TestRealm", "Horde", 1005)
  H.falsy(got)
  H.truthy(why:find("30 days", 1, true), why)
  local aging = sample({ generatedAt = Fx.NOW - 15 * DAY })
  H.truthy(A.Seed.Validate(aging, "TestRealm", "Horde", 1005))
end)

-- ---------------------------------------------------------------------------
-- Deciding whether to load it
-- ---------------------------------------------------------------------------
test("a player with little of their own data loads the seed folder, once, and the global is cleared", function()
  local A, env, calls = world({ thin = 7 })     -- the fixture has six keys of its own
  local state = A.Seed.Load()
  H.eq(state, "loaded")
  H.eq(calls, { "AuctionatorAlmanacSeed" })
  H.truthy(A.Seed.Active())
  H.eq(env.ALMANAC_SEED, nil, "the global is not left behind")
  H.eq(A.Seed.Load(), "loaded")
  H.eq(#calls, 1, "the folder is asked for once per session")
  local meta = A.Seed.Meta()
  H.eq(meta.items, 3)
  H.eq(meta.realm, "TestRealm")
  H.eq(meta.today, 1005)
  H.falsy(meta.stale)
end)

test("a player with enough prices of their own never opens the folder", function()
  local A, _, calls = world({ thin = 6 })
  H.eq(A.Seed.Load(), "not-needed")
  H.eq(#calls, 0)
  H.falsy(A.Seed.Active())
end)

test("the option can turn the seed off", function()
  local A, _, calls = world({ thin = 7, settings = { seed = false } })
  H.eq(A.Seed.Load(), "off")
  H.eq(#calls, 0)
  H.falsy(A.Seed.Active())
end)

test("with no seed folder installed, or a game that fails to load it, nothing changes", function()
  local A = world({ thin = 7, seed = false })
  local state, why = A.Seed.Load()
  H.eq(state, "missing")
  H.truthy(why)
  H.falsy(A.Seed.Active())
  local B = world({ thin = 7, throws = true })
  H.eq(B.Seed.Load(), "missing")
  H.falsy(B.Seed.Active())
end)

test("a seed for another faction is refused and nothing of it is kept", function()
  local A, env = world({ thin = 7, seed = sample({ faction = "Alliance" }) })
  local state, why = A.Seed.Load()
  H.eq(state, "refused")
  H.truthy(why:find("faction", 1, true), why)
  H.falsy(A.Seed.Active())
  H.eq(env.ALMANAC_SEED, nil)
  H.eq(A.Seed.Keys(), {})
  H.eq(A.Seed.Series("880001"), nil)
  H.eq(A.Seed.Meta(), nil)
end)

test("a stale seed still loads and says so", function()
  local A = world({ thin = 7, seed = sample({ generatedAt = Fx.NOW - 15 * DAY }) })
  H.eq(A.Seed.Load(), "loaded")
  H.truthy(A.Seed.Meta().stale)
end)

-- ---------------------------------------------------------------------------
-- Which market the player is in
-- ---------------------------------------------------------------------------
test("MarketName names a market the way the website does: by its ruleset, with the faction dropped", function()
  local A = world()
  local name = A.Seed.MarketName
  -- the current client: Auctionator's market is "<ruleset> <faction>"
  H.eq(name("PvP Horde"), "PvP")
  H.eq(name("PvE Alliance"), "PvE")
  H.eq(name("RPPvP Horde"), "RP-PvP")
  H.eq(name("RP Alliance"), "RP")
  H.eq(name("HC Horde"), "Hardcore")
  H.eq(name("PvPHorde"), "PvP")
  H.eq(name("RPPvPAlliance"), "RP-PvP")
  H.eq(name("PvENeutral"), "PvE")
  -- older clients end the realm name with the ruleset
  H.eq(name("CAMWOW US2 Realm 6 PvP"), "PvP")
  H.eq(name("CAMWOW US2 Realm 2 Normal"), "Normal")
  H.eq(name("CAMWOW US2 Realm 4 rp-pvp"), "RP-PvP")
  H.eq(name("realm 6 pve"), "PvE")
  -- no ruleset: the name stays, minus any faction; whole words only
  H.eq(name("Frostmourne Horde"), "Frostmourne")
  H.eq(name("Horde"), "Horde")
  H.eq(name("Normalton"), "Normalton")
  H.eq(name("PvPlayers"), "PvPlayers")
  H.eq(name("Fixtureland"), "Fixtureland")
  H.eq(name("Hardcore"), "Hardcore", "a market name is its own name")
  H.eq(name("RP-PvP"), "RP-PvP")
  H.eq(name(""), "")
end)

test("a seed for the market's name is taken by a player whose realm is the raw Auctionator name", function()
  local A = world({ thin = 7, realm = "PvP Horde", seed = sample({ realm = "PvP" }) })
  H.eq(A.Seed.Load(), "loaded")
  local B = world({ thin = 7, realm = "HC Horde", seed = sample({ realm = "Hardcore" }) })
  H.eq(B.Seed.Load(), "loaded")
  local C = world({ thin = 7, realm = "PvE Horde", seed = sample({ realm = "PvP" }) })
  local state, why = C.Seed.Load()
  H.eq(state, "refused")
  H.truthy(why:find("realm", 1, true), why)
end)

-- ---------------------------------------------------------------------------
-- How old it is
-- ---------------------------------------------------------------------------
test("the age of the prices counts the day of the newest price as well as the time the file was made", function()
  local A = world()
  -- made an hour ago, but its newest price is 31 days old: the file's date says nothing about its prices
  local got, why = A.Seed.Validate(sample({ today = 1005 - 31 }), "TestRealm", "Horde", 1005)
  H.falsy(got)
  H.truthy(why:find("30 days", 1, true), why)
  local B = world({ thin = 7, seed = sample({ today = 1005 - 15 }) })
  H.eq(B.Seed.Load(), "loaded")
  H.truthy(B.Seed.Meta().stale, "its newest price is 15 days old")
  H.near(B.Seed.Meta().ageDays, 15, 0.01)
end)

-- ---------------------------------------------------------------------------
-- Reading it
-- ---------------------------------------------------------------------------
test("Keys and Series give the days of the seed's own text", function()
  local A = world({ thin = 7 })
  A.Seed.Load()
  local keys = A.Seed.Keys()
  table.sort(keys)
  H.eq(keys, { "12359", "880001", "880002" })
  local s = A.Seed.Series("880001")
  H.eq(s.key, "880001")
  H.eq(s.last, 5000)
  H.eq(s.days, { { day = 1004, low = 5000, high = 5000, qty = 3 }, { day = 1005, low = 4800, high = 5200, qty = 7 } })
  H.eq(A.Seed.Series("880002").days[1].qty, nil, "an empty quantity is unknown")
  H.eq(A.Seed.Series("99999"), nil)
end)

test("one damaged price text costs only that item", function()
  local seed = sample()
  seed.market["880002"] = "900|1005,900"          -- not four fields
  local A = world({ thin = 7, seed = seed })
  H.eq(A.Seed.Load(), "loaded")
  H.eq(A.Seed.Series("880002"), nil)
  H.truthy(A.Seed.Series("880001"))
end)

test("Info maps the seed's item rows to the item cache's fields", function()
  local A = world({ thin = 7 })
  A.Seed.Load()
  local info = A.Seed.Info(880001)
  H.eq(info.name, "Seed Item")
  H.eq(info.quality, 2)
  H.eq(info.class, 7)
  H.eq(info.sub, 12)
  H.eq(info.invType, 0)
  H.eq(info.sell, 400)
  H.eq(info.minLevel, 5)
  H.eq(info.ilvl, 10)
  H.eq(A.Seed.Info(880002), nil)
end)

test("an item name from the seed cannot carry colour or link codes or control characters", function()
  local seed = sample()
  seed.items[880002] = { "|cffff0000Red|r |Hitem:1:0|h[x]|h\nline", 1 }
  seed.items[880003] = { "|||", 1 }
  seed.items[880004] = { string.rep("x", 500), 1 }
  local A = world({ thin = 7, seed = seed })
  A.Seed.Load()
  H.falsy(A.Seed.Info(880002).name:find("[%c|]"), "no pipes and no control characters")
  H.eq(A.Seed.Info(880003), nil, "a name that is nothing after that is no name")
  H.eq(#A.Seed.Info(880004).name, 120, "and a long one is cut")
end)

test("DebugLines say what happened in each case", function()
  local function lines(opts)
    local A = world(opts)
    A.Seed.Load()
    return table.concat(A.Seed.DebugLines(), "\n")
  end
  H.truthy(lines({ thin = 7 }):find("in use", 1, true))
  H.truthy(lines({ thin = 6 }):find("not needed", 1, true))
  H.truthy(lines({ thin = 7, settings = { seed = false } }):find("switched off", 1, true))
  H.truthy(lines({ thin = 7, seed = false }):find("no seed folder", 1, true))
  H.truthy(lines({ thin = 7, seed = sample({ faction = "Alliance" }) }):find("refused", 1, true))
  local A = world({ thin = 7 })
  H.truthy(table.concat(A.Seed.DebugLines(), "\n"):find("not checked", 1, true))
end)

