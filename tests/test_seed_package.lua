local H = require("harness")
local Fx = require("fixtures")
local W = require("seed_world")
local test = H.test

-- scripts/check-seed.lua and scripts/package-seed.sh are what the daily job runs on every seed before it publishes one.

local LUA = arg and arg[-1] or "lua"

local function sh(command)
  local p = io.popen(command .. " 2>&1")
  local out = p:read("*a")
  local ok = p:close()
  return ok == true or ok == 0, out
end

local function quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

local function serialize(v)
  if type(v) == "table" then
    local parts = {}
    for k, x in pairs(v) do parts[#parts + 1] = "[" .. serialize(k) .. "]=" .. serialize(x) end
    return "{" .. table.concat(parts, ",") .. "}"
  elseif type(v) == "string" then
    return string.format("%q", v)
  end
  return tostring(v)
end

local function tmp()
  local name = os.tmpname()
  os.remove(name)
  os.execute("mkdir -p " .. quote(name))
  return name
end

local function writeSeed(dir, seed)
  local path = dir .. "/Seed.lua"
  local f = assert(io.open(path, "w"))
  f:write("ALMANAC_SEED = " .. serialize(seed) .. "\n")
  f:close()
  return path
end

local function check(path, realm, faction, min)
  return sh(table.concat({ LUA, quote(H.root .. "/scripts/check-seed.lua"), quote(path), quote(realm), quote(faction), tostring(min or 1), tostring(Fx.NOW) }, " "))
end

test("check-seed accepts a seed for the market and counts its items", function()
  local dir = tmp()
  local ok, out = check(writeSeed(dir, W.sample()), "TestRealm", "Horde")
  H.truthy(ok, out)
  H.truthy(out:find("ok items=3", 1, true), out)
end)

test("check-seed refuses a seed for another market, a damaged price, too few items, and a file that is not Lua", function()
  local dir = tmp()
  local ok, out = check(writeSeed(dir, W.sample()), "TestRealm", "Alliance")
  H.falsy(ok)
  H.truthy(out:find("faction", 1, true), out)

  local bad = W.sample()
  bad.market["880002"] = "900|1005,900"
  ok, out = check(writeSeed(dir, bad), "TestRealm", "Horde")
  H.falsy(ok)
  H.truthy(out:find("880002", 1, true), out)

  ok, out = check(writeSeed(dir, W.sample()), "TestRealm", "Horde", 500)
  H.falsy(ok)
  H.truthy(out:find("fewer than the 500", 1, true), out)

  local tooLong = W.sample()
  local days = {}
  for d = 1, 22 do days[d] = (980 + d) .. ",100,100,1" end
  tooLong.market["880002"] = "100|" .. table.concat(days, ";")
  ok, out = check(writeSeed(dir, tooLong), "TestRealm", "Horde")
  H.falsy(ok)
  H.truthy(out:find("more than 21 days", 1, true), out)

  local f = assert(io.open(dir .. "/Seed.lua", "w"))
  f:write("this is not lua (")
  f:close()
  ok, out = check(dir .. "/Seed.lua", "TestRealm", "Horde")
  H.falsy(ok)
  H.truthy(out:find("not Lua", 1, true), out)
end)

test("package-seed makes a zip with one folder: the TOC the game reads and the seed, which still checks out", function()
  local dir = tmp()
  local zip = dir .. "/out/seed.zip"
  local ok, out = sh(table.concat({ quote(H.root .. "/scripts/package-seed.sh"), quote(writeSeed(dir, W.sample())), quote("TestRealm"), quote("Horde"), quote(zip) }, " "))
  H.truthy(ok, out)
  local _, listing = sh("unzip -Z1 " .. quote(zip))
  local names = {}
  for line in listing:gmatch("[^\r\n]+") do names[#names + 1] = line end
  table.sort(names)
  H.eq(names, { "AuctionatorAlmanacSeed/", "AuctionatorAlmanacSeed/AuctionatorAlmanacSeed.toc", "AuctionatorAlmanacSeed/Seed.lua" })
  local _, toc = sh("unzip -p " .. quote(zip) .. " AuctionatorAlmanacSeed/AuctionatorAlmanacSeed.toc")
  H.truthy(toc:find("## LoadOnDemand: 1", 1, true), toc)
  H.truthy(toc:find("## Dependencies: AuctionatorAlmanac\n", 1, true), toc)
  H.truthy(toc:find("## X-Realm: TestRealm", 1, true), toc)
  H.truthy(toc:find("## X-Faction: Horde", 1, true), toc)
  local f = assert(io.open(H.addonDir .. "/AuctionatorAlmanac.toc"))
  local main = f:read("*a")
  f:close()
  local interface = main:match("## Interface: *([^\r\n]+)")
  H.truthy(toc:find("## Interface: " .. interface, 1, true), "the addon's own Interface line")
  H.truthy(toc:find("\nSeed.lua", 1, true), "lists the file")
  sh("unzip -oq " .. quote(zip) .. " -d " .. quote(dir .. "/x"))
  ok, out = check(dir .. "/x/AuctionatorAlmanacSeed/Seed.lua", "TestRealm", "Horde")
  H.truthy(ok, out)
end)

test("package-seed keeps line breaks in a realm name out of the TOC", function()
  local dir = tmp()
  local zip = dir .. "/seed.zip"
  local ok, out = sh(table.concat({ quote(H.root .. "/scripts/package-seed.sh"), quote(writeSeed(dir, W.sample())), quote("Test\n## Dependencies: Evil"), quote("Horde"), quote(zip) }, " "))
  H.truthy(ok, out)
  local _, toc = sh("unzip -p " .. quote(zip) .. " AuctionatorAlmanacSeed/AuctionatorAlmanacSeed.toc")
  local deps = 0
  for line in toc:gmatch("[^\r\n]+") do
    if line:find("^## Dependencies:") then deps = deps + 1 end
  end
  H.eq(deps, 1, "only the real Dependencies line")
end)

local function writeText(dir, text)
  local f = assert(io.open(dir .. "/Seed.lua", "w"))
  f:write(text)
  f:close()
  return dir .. "/Seed.lua"
end

test("check-seed refuses a file that is more than data: a global read, a global set, a function, a loop that never ends", function()
  local dir = tmp()
  local good = "ALMANAC_SEED = " .. serialize(W.sample()) .. "\n"
  local ok, out = check(writeText(dir, 'if SendChatMessage then SendChatMessage("hi", "SAY") end\n' .. good), "TestRealm", "Horde")
  H.falsy(ok)
  H.truthy(out:find("reads the global SendChatMessage", 1, true), out)

  ok, out = check(writeText(dir, good .. "OTHER = 1\n"), "TestRealm", "Horde")
  H.falsy(ok)
  H.truthy(out:find("sets the global OTHER", 1, true), out)

  local withFunction = W.sample()
  withFunction.hook = function() end
  ok, out = check(writeText(dir, "ALMANAC_SEED = " .. serialize(W.sample()):gsub("}$", ",hook=function() end}")), "TestRealm", "Horde")
  H.falsy(ok)
  H.truthy(out:find("not plain data", 1, true), out)

  ok, out = check(writeText(dir, "while true do end\n" .. good), "TestRealm", "Horde")
  H.falsy(ok)
  H.truthy(out:find("too long", 1, true), out)
end)

test("check-seed refuses a seed whose newest price is old, more items than one file may hold, and item rows that are not rows", function()
  local dir = tmp()
  local ok, out = check(writeSeed(dir, W.sample({ today = 1005 - 40 })), "TestRealm", "Horde")
  H.falsy(ok)
  H.truthy(out:find("30 days", 1, true), out)

  local many = W.sample()
  for i = 1, 30001 do many.market[tostring(i)] = "1|1000,1,1," end
  ok, out = check(writeSeed(dir, many), "TestRealm", "Horde")
  H.falsy(ok)
  H.truthy(out:find("more than the 30000", 1, true), out)

  local bad = W.sample()
  bad.items[880001] = { "Name", "high" }
  ok, out = check(writeSeed(dir, bad), "TestRealm", "Horde")
  H.falsy(ok)
  H.truthy(out:find("not a number", 1, true), out)
end)
