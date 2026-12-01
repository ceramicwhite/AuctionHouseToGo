local H = require("harness")
local Boot = require("boot_ui")
local test = H.test

-- The addon's name is spelled in many places that only agree by being typed the same way: the folder, the TOC, the saved
-- variable, texture paths, the key binding, the release workflow. The game finds none of them by looking: a wrong one is
-- a silent no-op (an addon that does not load, a binding that does nothing, a texture that is a green square). These
-- tests make the places check each other.

local NAME = "AuctionHouseToGo"

local function readAll(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("a")
  f:close()
  return data
end

local function exists(path)
  local f = io.open(path, "rb")
  if f then f:close() return true end
  return false
end

local function list(cmd)
  local out = {}
  local p = io.popen(cmd)
  for line in p:lines() do out[#out + 1] = line end
  p:close()
  return out
end

test("the folder, the TOC and the saved variable are named for each other", function()
  H.eq(H.addonDir:match("([^/]+)$"), NAME, "the addon folder")
  local toc = readAll(H.addonDir .. "/" .. NAME .. ".toc")
  H.truthy(toc, "the TOC has the folder's name, which is how the game finds it")
  H.truthy(toc:find("## Title: Auction House To Go", 1, true))
  H.eq(toc:match("\n## SavedVariables: ([^\r\n]+)"), "AHTG_DB", "the saved variable, whole")
  H.falsy(toc:find("## Dependencies:", 1, true), "no addon is required: Auction House To Go scans by itself without Auctionator")
  H.truthy(toc:match("\n## OptionalDeps:[^\r\n]*Auctionator"), "and it loads after Auctionator when it is there")
end)

-- The game fills the TOC's saved variable just before it tells the addon it loaded, and saves whatever that global holds
-- at logout. The test harness skips that event, so no other test would notice the addon reading or writing a global
-- the TOC does not name: every player's data would quietly start over.
test("loading hands the game's saved table to the addon, and gives the addon's table back to be saved", function()
  local A, env = Boot.boot({ raw = true })
  env.AHTG_DB = { version = A.DB_VERSION, settings = { historyRange = 90 } }
  A.FireEvent("ADDON_LOADED", "SomeOtherAddon")
  H.eq(A.db, nil, "another addon's load event is not ours")
  A.FireEvent("ADDON_LOADED", NAME)
  H.eq(A.Get("historyRange"), 90, "what the game had saved is what the addon starts from")
  H.truthy(rawequal(env.AHTG_DB, A.db), "the global the game saves is the table the addon works in")
end)

-- The first run ever: the game has no saved file, so the global is nil and the addon makes the table. Unless it puts that
-- table into the global, the game has nothing to save, and nothing the player does is ever kept.
test("on a first run the addon's new table is put where the game will save it", function()
  local A, env = Boot.boot({ raw = true })
  H.eq(env.AHTG_DB, nil, "no saved file yet")
  A.FireEvent("ADDON_LOADED", NAME)
  H.truthy(type(A.db) == "table" and rawequal(env.AHTG_DB, A.db), "the new table is the global")
end)

test("both chat commands reach the same handler", function()
  local _, env = Boot.boot()
  H.eq(env.SLASH_AHTG1, "/ahtg")
  H.eq(env.SLASH_AHTG2, "/auctionhousetogo")
  H.eq(type(env.SlashCmdList.AHTG), "function")
end)

test("the key binding has a label, a header and a function to call", function()
  local _, env = Boot.boot()
  local xml = readAll(H.addonDir .. "/Bindings.xml")
  local binding, header = xml:match('<Binding name="([%w_]+)" header="([%w_]+)"')
  H.eq(binding, "AHTG_TOGGLE")
  H.eq(type(env["BINDING_NAME_" .. binding]), "string")
  H.eq(type(env["BINDING_HEADER_" .. header]), "string")
  H.eq(type(env[xml:match("([%w_]+)%(%)")]), "function", "the function the binding calls")
end)

test("every texture the addon names is a file in its folder, under the name the game passes in", function()
  -- the TOC icon is the one literal path; the Lua files build theirs from the addon name the game hands them
  local toc = readAll(H.addonDir .. "/" .. NAME .. ".toc")
  local folder, rel = toc:match("## IconTexture: Interface\\AddOns\\([%w_]+)\\([%w_%-%.\\]+)")
  H.eq(folder, NAME, "the TOC icon path")
  H.truthy(exists(H.addonDir .. "/" .. rel:gsub("\\", "/")), "no file for " .. tostring(rel))

  local seen = 0
  for _, path in ipairs(list('find "' .. H.addonDir .. '" -name "*.lua"')) do
    for file in readAll(path):gmatch('"\\\\Media\\\\([%w_%-%.]+)"') do
      seen = seen + 1
      H.truthy(exists(H.addonDir .. "/Media/" .. file), path .. " names Media/" .. file .. ", which is not there")
    end
  end
  H.truthy(seen >= 3, "found the star and minimap paths (" .. seen .. ")")

  local A = Boot.boot()
  H.eq(A.UI.Widgets.STAR_ON, "Interface\\AddOns\\" .. NAME .. "\\Media\\star.tga")
end)

test("the release workflow and the package script look for the folder that exists", function()
  for _, rel in ipairs({ ".github/workflows/release.yml", "scripts/package.sh" }) do
    local text = readAll(H.root .. "/" .. rel)
    H.truthy(text, rel)
    H.truthy(text:find(NAME .. "/" .. NAME .. ".toc", 1, true), rel .. " names the TOC by its path")
  end
  H.truthy(exists(H.root .. "/" .. NAME .. "/" .. NAME .. ".toc"))
end)
