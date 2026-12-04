local H = require("harness")
local Boot = require("boot_ui")
local test = H.test

-- The addon was Auction House To Go (folder AuctionHouseToGo, saved global AHTG_DB, saved file AuctionHouseToGo.lua) and is now
-- Auctionator To Go (folder AuctionatorToGo, saved global ATG_DB, saved file AuctionatorToGo.lua). The game keeps a saved file
-- per addon folder, so the new addon never sees the old file by itself, and an addon cannot read a file. What carries the data
-- across is a second, tiny folder in the same zip, named as the old addon, with a TOC that only declares AHTG_DB: the game loads
-- the old file for it (before our addon, which lists it in OptionalDeps), and the first load adopts that table. These tests
-- stand in for the game, which hands the saved globals over before it fires ADDON_LOADED.
--
-- The old copy (AHTG_DB) is only ever let go once the new table (ATG_DB) is known to come from it, which is what the marker
-- `carriedOver` saved in the data says. A new table with no marker proves nothing: a character on which the stub is switched
-- off (the game keeps that per character) starts a fresh one, and the next character, with the stub on, must still find the
-- old data and use it.

local NAME = "AuctionatorToGo"
local OLD = "AuctionHouseToGo"

local function readAll(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("a")
  f:close()
  return data
end

local function entry(id) return { id = id, kind = "sold", itemID = 5, qty = 1, time = id, source = "mail" } end

local function ledger(n, first)
  local entries = {}
  for i = 1, n do entries[i] = entry((first or 0) + i) end
  return { entries = entries, seq = (first or 0) + n }
end

-- What the game does between sessions: each saved global is written out on its own and read back as a new table, even when two
-- globals pointed at one table.
local function copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = copy(x) end
  return out
end

-- A session: a new game, the saved globals as the last one wrote them, and the addon's load event.
local function session(own, old, setup)
  local A, env = Boot.boot({ raw = true })
  env.ATG_DB, env.AHTG_DB = copy(own), copy(old)
  if setup then setup(env) end
  A.FireEvent("ADDON_LOADED", NAME)
  return A, env
end

-- ---------------------------------------------------------------------------
-- The first load under the new name
-- ---------------------------------------------------------------------------
test("the first load takes the data the old saved file held, and the game will save it under the new name", function()
  local A, env = Boot.boot({ raw = true })
  local old = { version = A.DB_VERSION, settings = { historyRange = 90 }, ledger = { entries = { entry(1), entry(2) }, seq = 2 } }
  env.AHTG_DB = old
  H.eq(env.ATG_DB, nil, "the new saved file has nothing in it yet")
  A.FireEvent("ADDON_LOADED", NAME)
  H.eq(A.Get("historyRange"), 90, "a setting from the old file")
  H.eq(#A.db.ledger.entries, 2, "the sales and purchases from the old file")
  H.truthy(rawequal(env.ATG_DB, A.db), "the global the game saves into AuctionatorToGo.lua is the table the addon works in")
  H.eq(A.db.carriedOver, "AHTG_DB", "saved with the data: this table came from the old file")
end)

test("for that first session the old copy stays where it was, as a second copy", function()
  local A, env = Boot.boot({ raw = true })
  local old = { version = A.DB_VERSION, settings = { historyRange = 90 } }
  env.AHTG_DB = old
  A.FireEvent("ADDON_LOADED", NAME)
  H.truthy(rawequal(env.AHTG_DB, old), "if the new file were not saved, the old one would still have what the addon saw")
end)

test("a first load that fails loses nothing: the new global stays empty and the old data stays in the old one", function()
  local A, env = Boot.boot({ raw = true })
  local old = { version = A.DB_VERSION, settings = { historyRange = 90 } }
  env.AHTG_DB = old
  A.Main.InitModules = function() error("a module that fails while it starts") end
  A.FireEvent("ADDON_LOADED", NAME)
  H.truthy(rawequal(env.AHTG_DB, old), "the old data is still there to be saved")
  H.eq(env.ATG_DB, nil, "and nothing empty was put in the new global to be saved over it")
end)

-- ---------------------------------------------------------------------------
-- Every load after that
-- ---------------------------------------------------------------------------
test("on the next load the new file is what counts, and the old copy is let go", function()
  local A, env = Boot.boot({ raw = true })
  env.ATG_DB = { version = A.DB_VERSION, carriedOver = "AHTG_DB", settings = { historyRange = 30 } }
  env.AHTG_DB = { version = A.DB_VERSION, settings = { historyRange = 90 } }
  A.FireEvent("ADDON_LOADED", NAME)
  H.eq(A.Get("historyRange"), 30, "what the new file says, not the old one")
  H.truthy(rawequal(env.ATG_DB, A.db))
  H.eq(env.AHTG_DB, nil, "the old copy is dropped, so the old file is saved empty and is ignored from here on")
end)

test("with an old file the game did not load there is nothing to let go and nothing to carry", function()
  local A, env = Boot.boot({ raw = true })
  env.ATG_DB = { version = A.DB_VERSION, settings = { historyRange = 30 } }
  A.FireEvent("ADDON_LOADED", NAME)
  H.eq(A.Get("historyRange"), 30)
  H.eq(env.AHTG_DB, nil)
end)

test("a first run with no old file and no new one starts fresh, as before", function()
  local A, env = Boot.boot({ raw = true })
  A.FireEvent("ADDON_LOADED", NAME)
  H.truthy(type(A.db) == "table" and rawequal(env.ATG_DB, A.db))
  H.eq(env.AHTG_DB, nil, "nothing is made up under the old name")
end)

-- ---------------------------------------------------------------------------
-- A new table that did not come from the old file
-- ---------------------------------------------------------------------------
test("a new table made without the stub does not make the old data go: the next character with the stub still finds it", function()
  -- character 1: the stub is off for it, so the game gives no AHTG_DB, and the addon starts a table of its own and saves it
  local _, one = session(nil, nil)
  H.truthy(type(one.ATG_DB) == "table" and one.ATG_DB.carriedOver == nil, "a fresh table, with no marker")
  -- character 2: the stub is on, and the old file holds three sales
  local A, two = session(one.ATG_DB, { version = 3, ledger = ledger(3), settings = { historyRange = 90 } })
  H.eq(#A.db.ledger.entries, 3, "the old data is what the addon works in")
  H.eq(A.Get("historyRange"), 90)
  H.eq(A.db.carriedOver, "AHTG_DB")
  H.truthy(two.AHTG_DB ~= nil, "and the old copy is still there for this session")
end)

test("three sessions in a row, saved and read back each time, keep every sale", function()
  local old = { version = 3, ledger = ledger(3), settings = { historyRange = 90 } }
  local A1, e1 = session(nil, old)                           -- the first load since the rename
  local A2, e2 = session(e1.ATG_DB, e1.AHTG_DB)              -- the next: both files were saved
  H.eq(#A2.db.ledger.entries, 3)
  H.eq(e2.AHTG_DB, nil, "the old copy is let go")
  local A3, e3 = session(e2.ATG_DB, e2.AHTG_DB)              -- and after that: the old file was saved empty
  H.eq(#A3.db.ledger.entries, 3, "still all three")
  H.eq(e3.AHTG_DB, nil)
  H.eq(A3.Get("historyRange"), 90)
end)

test("a character whose new table already holds sales of its own does not lose them, and does not hide the old ones", function()
  -- the new table is bigger: the old data is kept inside it, whole
  local A, env = session({ version = 3, ledger = ledger(5, 100) }, { version = 3, ledger = ledger(2) })
  H.eq(#A.db.ledger.entries, 5, "what the new table has, as it was")
  H.eq(A.db.carriedOver, "AHTG_DB")
  H.eq(#A.db.setAside.ledger.entries, 2, "the old table's two sales are kept, whole, beside it")
  -- the old table is bigger: it is the one worked in, and the new table's sales are kept inside it
  local B = session({ version = 3, ledger = ledger(1, 100) }, { version = 3, ledger = ledger(4) })
  H.eq(#B.db.ledger.entries, 4)
  H.eq(#B.db.setAside.ledger.entries, 1, "the new table's sale is kept, whole, beside it")
end)

test("a watch list or an alert counts as data of its own, not only sales", function()
  local watched = { version = 3, history = { items = {}, viewed = {}, watched = { [19019] = true } } }
  local A = session(watched, { version = 3, ledger = ledger(3) })
  H.eq(#A.db.ledger.entries, 3, "the old ledger is bigger, so it is worked in")
  H.truthy(A.db.setAside and A.db.setAside.history.watched[19019], "and the watch list is kept")
  local B = session({ version = 3, alerts = { realms = { ["Horde - TestRealm"] = { [19019] = { below = 5 } } } } },
                    { version = 3, ledger = ledger(3) })
  H.truthy(B.db.setAside and B.db.setAside.alerts, "an alert is kept too")
end)

test("a table with nothing of the player's in it is not kept beside the old data: it is only replaced", function()
  local A = session({ version = 3, settings = { historyRange = 30 } }, { version = 3, ledger = ledger(3) })
  H.eq(#A.db.ledger.entries, 3)
  H.eq(A.db.setAside, nil)
end)

test("a table that came from the old file is not compared with it again", function()
  local A = session({ version = 3, carriedOver = "AHTG_DB", ledger = ledger(1) }, { version = 3, ledger = ledger(9) })
  H.eq(#A.db.ledger.entries, 1, "the new table is the data")
  H.eq(A.db.setAside, nil)
end)

-- ---------------------------------------------------------------------------
-- The old addon itself still running
-- ---------------------------------------------------------------------------
-- Copying only the new folder over an old installation leaves the old addon's own files in place, loading and using AHTG_DB.
-- Two addons must not work in one table, so the new one leaves it alone, and says why.
test("with the old addon still running, its table is not taken, and the player is told", function()
  local old = { version = 3, ledger = ledger(3) }
  local A, env = session(nil, old, function(e) e.AuctionHouseToGo_Toggle = function() end end)
  H.eq(#env.AHTG_DB.ledger.entries, 3, "the old table is not touched")
  H.eq(#A.db.ledger.entries, 0, "the new addon starts a table of its own")
  H.truthy(A.Main.oldAddonRuns)
  local said = {}
  env.print = function(msg) said[#said + 1] = tostring(msg) end
  A.FireEvent("PLAYER_LOGIN")
  local text = table.concat(said, "\n")
  H.truthy(text:find("Auction House To Go", 1, true) and text:find("AuctionHouseToGo", 1, true), text)
end)

test("an old value that is not a table is not taken, and is left alone", function()
  local A, env = Boot.boot({ raw = true })
  env.AHTG_DB = "damaged"
  A.FireEvent("ADDON_LOADED", NAME)
  H.truthy(type(A.db) == "table" and rawequal(env.ATG_DB, A.db), "a fresh table, not the string")
  H.eq(env.AHTG_DB, "damaged")
end)

test("a new saved value that is not a table does not hide the old data", function()
  local A, env = Boot.boot({ raw = true })
  local old = { version = A.DB_VERSION, settings = { historyRange = 90 } }
  env.ATG_DB = "damaged"
  env.AHTG_DB = old
  A.FireEvent("ADDON_LOADED", NAME)
  H.eq(A.Get("historyRange"), 90, "the old data is taken")
  H.truthy(rawequal(env.ATG_DB, A.db))
end)

test("another addon's load event changes nothing", function()
  local A, env = Boot.boot({ raw = true })
  local old = { version = A.DB_VERSION, settings = { historyRange = 90 } }
  env.AHTG_DB = old
  A.FireEvent("ADDON_LOADED", OLD)
  A.FireEvent("ADDON_LOADED", "SomeOtherAddon")
  H.eq(A.db, nil, "the old folder's own load event is not ours either")
  H.eq(env.ATG_DB, nil)
  H.truthy(rawequal(env.AHTG_DB, old))
end)

-- ---------------------------------------------------------------------------
-- The files that make the game do it
-- ---------------------------------------------------------------------------
local function toc(path)
  local text = readAll(path)
  H.truthy(text, path)
  local fields, files = {}, {}
  for raw in text:gmatch("[^\n]+") do
    local line = raw:gsub("\r", "")
    local key, value = line:match("^## ([%w%-]+): *(.-) *$")
    if key then fields[key] = value elseif line:match("%S") and not line:match("^#") then files[#files + 1] = line end
  end
  return fields, files
end

test("the new addon asks for the saved variable of its own name, and loads after the old folder when it is there", function()
  local fields, files = toc(H.addonDir .. "/" .. NAME .. ".toc")
  H.eq(fields.SavedVariables, "ATG_DB")
  H.truthy(#files > 20, "its own files are listed")
  local optional = {}
  for dep in fields.OptionalDeps:gmatch("[^, ]+") do optional[dep] = true end
  H.truthy(optional[OLD], "OptionalDeps names the old folder: that is what makes the game load its saved file first")
  H.truthy(optional.Auctionator and optional.ZygorGuidesViewerForever, "and the other two are still there")
  H.falsy(fields.Dependencies, "nothing is required: without the old folder the addon starts fresh")
end)

test("the old folder is a stub: a TOC that declares the old saved variable and loads nothing", function()
  local dir = H.root .. "/" .. OLD
  local fields, files = toc(dir .. "/" .. OLD .. ".toc")
  H.eq(fields.SavedVariables, "AHTG_DB", "the variable the old saved file holds")
  H.eq(#files, 0, "no file to run: it only exists for the game to load its saved file")
  H.truthy(fields.Title:find("Auctionator To Go", 1, true), fields.Title)
  H.falsy(fields.Dependencies, "it needs nothing")
  H.falsy(fields.LoadOnDemand, "loaded at start, so the data is there before the new addon starts")
  local main = toc(H.addonDir .. "/" .. NAME .. ".toc")
  H.eq(fields.Interface, main.Interface, "the same game versions as the addon, or the game would flag it out of date")
  H.eq(fields.Version, main.Version, "the same version, so a release changes both together")
end)

test("a stub put over an old installation takes the old key binding away, so it is not defined twice", function()
  -- Unzipping the new release over the old AuctionHouseToGo folder replaces its TOC and its Bindings.xml but not its other
  -- files. A Bindings.xml left behind would define AHTG_TOGGLE again and call a function that no longer exists.
  local xml = readAll(H.root .. "/" .. OLD .. "/Bindings.xml")
  H.truthy(xml, "the stub has a Bindings.xml of its own, to replace the old one")
  H.falsy(xml:find("<Binding ", 1, true), "and it defines no binding")
  local main = readAll(H.addonDir .. "/Bindings.xml")
  H.truthy(main:find('name="AHTG_TOGGLE"', 1, true), "the addon keeps the binding's name: saved key bindings are filed under it")
end)

test("the stub holds nothing else: no code, no textures, nothing that could run or go stale", function()
  local p = io.popen('ls "' .. H.root .. "/" .. OLD .. '"')      -- (ls leaves out dotfiles such as .DS_Store)
  local names = {}
  for line in p:lines() do names[#names + 1] = line end
  p:close()
  table.sort(names)
  H.eq(table.concat(names, ","), "AuctionHouseToGo.toc,Bindings.xml")
end)
