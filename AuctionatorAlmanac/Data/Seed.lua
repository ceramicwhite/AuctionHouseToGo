local ADDON, A = ...

-- The community seed: recent prices from the Almanac website, for a player who has little of their own yet. They come in a
-- separate load-on-demand folder (AuctionatorAlmanacSeed, one file per realm and faction) that the player installs. This
-- module is the only code that opens it, and it opens it only while the player's own prices are thin, so a player who has
-- their own data never has the seed in memory, and nothing of it is ever written to the saved file.
--
-- The seed file defines one global, ALMANAC_SEED (docs/export-contract.md, "The seed goes the other way"):
--   { format = 1, generatedAt = <unix>, realm = "...", faction = "Horde"|"Alliance", today = <Auctionator day>,
--     market = { ["19019"] = "last|day,low,high,qty;..." },     -- the export's own text, plain item keys only
--     items = { [19019] = { name, quality, icon, class, sub, invType, sell, minLevel, ilvl } } }
-- The module takes the table, drops the global, and serves it through Data/Adapter.lua's display path only. The export, the
-- long-term history and "New finds" are built from Adapter.Keys and Adapter.GetSeries, which never include it.
local Seed = {}
A.Seed = Seed

Seed.FOLDER = "AuctionatorAlmanacSeed"
Seed.THIN = 2000            -- the seed is opened only while the player has fewer prices than this of their own
Seed.STALE_DAYS = 14        -- older than this is still used, with its age shown
Seed.MAX_AGE_DAYS = 30      -- older than this is not used
local MAX_ID, MAX_DAY = 99999999, 7305
local MAX_NAME = 120
local DAY = 86400

local data              -- the validated seed table, or nil
local count = 0         -- how many items it has prices for
local state, reason     -- what Load decided (see Load); nil until it has run

local function now() return A.env.time and A.env.time() or 0 end

-- The website names a market by its ruleset, not by the realm name Auctionator gives it, and a seed carries that name (src/lib/ruleset.ts
-- there holds the same rule; docs/export-contract.md here says it too). On the current client Auctionator's market is
-- "<ruleset> <faction>" ("PvP Horde", "HC Alliance"); on older ones the ruleset ends the realm name ("CAMWOW US2 Realm 6 PvP"). The
-- ruleset is PvE, PvP, RP, RP-PvP, Hardcore or Normal; a name with none keeps its name, minus any faction. Whole words only, any case.
local FACTION_WORDS = { "horde", "alliance", "neutral" }
local RULESETS = {                       -- in this order: RP-PvP contains PvP and RP
  { "rp[%s%-]*pvp", "RP-PvP" }, { "pvp", "PvP" }, { "pve", "PvE" }, { "rp", "RP" }, { "hc", "Hardcore" }, { "normal", "Normal" },
}
function Seed.MarketName(realm)
  if type(realm) ~= "string" then return realm end
  local name = realm
  local lower = name:lower():gsub("%s+$", "")
  for _, word in ipairs(FACTION_WORDS) do
    if lower:sub(-#word) == word then
      name = name:gsub("%s+$", ""):sub(1, #lower - #word):gsub("%s+$", "")
      break
    end
  end
  local l = name:lower()
  for _, rule in ipairs(RULESETS) do
    if l:find("%f[%w_]" .. rule[1] .. "%f[^%w_]") then return rule[2] end
  end
  return name == "" and realm or name
end

-- seed, or nil and why not. `realm` is this player's market name (MarketName of their realm) and `faction` their faction; `today` is
-- Auctionator's day number now. The price
-- texts themselves are checked when an item is read (Series), one at a time, so one damaged text costs one item and not a frame
-- at login; the job that publishes seeds checks every text before it publishes one (scripts/check-seed.lua).
function Seed.Validate(seed, realm, faction, today)
  if type(seed) ~= "table" then return nil, "the seed file is not a table" end
  if seed.format ~= 1 then return nil, "the seed has format " .. tostring(seed.format) .. ", which this addon does not read" end
  if seed.realm ~= realm then return nil, "the seed is for realm " .. tostring(seed.realm) .. ", not " .. tostring(realm) end
  if seed.faction ~= faction then return nil, "the seed is for faction " .. tostring(seed.faction) .. ", not " .. tostring(faction) end
  local made = seed.generatedAt
  if type(made) ~= "number" or made <= 0 then return nil, "the seed has no generatedAt time" end
  local day = seed.today
  if type(day) ~= "number" or day < 0 or day > MAX_DAY or day % 1 ~= 0 then return nil, "the seed's today is not a day number" end
  -- Old by the time it was made, or by its newest price: a file made yesterday from a quiet market can hold month-old prices.
  if (now() > 0 and (now() - made) / DAY > Seed.MAX_AGE_DAYS) or (today and today - day > Seed.MAX_AGE_DAYS) then
    return nil, "the seed is older than " .. Seed.MAX_AGE_DAYS .. " days"
  end
  if type(seed.market) ~= "table" then return nil, "the seed's market is not a table" end
  if seed.items ~= nil and type(seed.items) ~= "table" then return nil, "the seed's items is not a table" end
  local n = 0
  for key, text in pairs(seed.market) do
    local id = type(key) == "string" and key:match("^(%d+)$")
    id = id and tonumber(id)
    if not id or id < 1 or id > MAX_ID or type(text) ~= "string" then
      return nil, "the seed has a market key that is not a plain item: " .. tostring(key)
    end
    n = n + 1
  end
  if n == 0 then return nil, "the seed's market is empty" end
  return seed
end

-- "loaded" | "not-needed" (the player has enough of their own) | "off" (the option) | "missing" (no folder, or the game would
-- not load it) | "refused" (the file is not for this player or not usable; the reason is the second result). Runs once per session.
function Seed.Load()
  if state then return state, reason end
  local function done(s, why)
    state, reason = s, why
    return s, why
  end
  if A.Get("seed") == false then return done("off") end
  if A.Adapter.OwnKeyCount() >= Seed.THIN then return done("not-needed") end

  local env = A.env
  local load = (env.C_AddOns and env.C_AddOns.LoadAddOn) or env.LoadAddOn
  if not load then return done("missing", "this game cannot load an add-on on demand") end
  local ok, loaded, why = pcall(load, Seed.FOLDER)
  local table_ = env.ALMANAC_SEED
  env.ALMANAC_SEED = nil                       -- the module keeps the table; the global is not left lying about
  if not ok then return done("missing", "the game refused: " .. tostring(loaded)) end
  if not loaded then return done("missing", why and tostring(why) or "MISSING") end

  local faction = env.UnitFactionGroup and env.UnitFactionGroup("player")
  local seed, problem = Seed.Validate(table_, Seed.MarketName(A.Adapter.Realm()), faction, A.Adapter.Today())
  if not seed then return done("refused", problem) end
  data = seed
  count = 0
  for _ in pairs(seed.market) do count = count + 1 end
  return done("loaded")
end

function Seed.Active() return data ~= nil end

-- { generatedAt, today, items, realm, faction, ageDays, stale } or nil
function Seed.Meta()
  if not data then return nil end
  local age = math.max(0, (now() - data.generatedAt) / DAY, A.Adapter.Today() - data.today)
  return {
    generatedAt = data.generatedAt, today = data.today, items = count, realm = data.realm, faction = data.faction,
    ageDays = age, stale = age > Seed.STALE_DAYS,
  }
end

function Seed.Keys()
  local out = {}
  if not data then return out end
  for key in pairs(data.market) do out[#out + 1] = key end
  return out
end

-- { key, last, days } for one key, or nil when the seed has none or its text is damaged (Export.Unpack holds the same bounds
-- as the website).
function Seed.Series(key)
  local text = data and data.market[key]
  if not text then return nil end
  local parsed = A.Export.Unpack(text)
  if not parsed or #parsed.days == 0 then return nil end
  return { key = key, last = parsed.last, days = parsed.days }
end

-- The item cache's fields for an item the seed knows, or nil. Only for showing something before the game has answered.
function Seed.Info(id)
  local row = data and data.items and data.items[id]
  if type(row) ~= "table" or type(row[1]) ~= "string" then return nil end
  -- The names are other players' text: no colour or link codes (they start with a pipe) and no control characters.
  local name = row[1]:gsub("[%c|]", ""):sub(1, MAX_NAME)
  if name == "" then return nil end
  return {
    id = id, name = name, quality = row[2], icon = row[3], class = row[4], sub = row[5], invType = row[6],
    sell = row[7], minLevel = row[8], ilvl = row[9],
  }
end

function Seed.DebugLines()
  local function date(t) return A.Format.DateTime(t) end
  if state == "loaded" then
    local m = Seed.Meta()
    local line = "Community seed: in use, made " .. date(m.generatedAt) .. ", " .. m.items .. " items for " .. tostring(m.realm)
      .. " " .. tostring(m.faction)
    if m.stale then line = line .. " (older than " .. Seed.STALE_DAYS .. " days: a newer file is available)" end
    return { line }
  elseif state == "not-needed" then
    return { "Community seed: not needed, this character has " .. A.Adapter.OwnKeyCount() .. " prices of its own (it is opened below "
      .. Seed.THIN .. ")" }
  elseif state == "off" then
    return { "Community seed: switched off in the options" }
  elseif state == "missing" then
    if reason == "MISSING" then return { "Community seed: no seed folder installed (" .. Seed.FOLDER .. ")" } end
    return { "Community seed: could not be loaded (" .. tostring(reason) .. ")" }
  elseif state == "refused" then
    return { "Community seed: refused, " .. tostring(reason) }
  end
  return { "Community seed: not checked yet" }
end
