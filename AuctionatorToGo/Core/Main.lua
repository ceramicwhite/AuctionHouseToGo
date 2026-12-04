local ADDON, A = ...

-- Startup orchestration: saved variables on ADDON_LOADED, then wait for
-- Auctionator's database on PLAYER_LOGIN (it deserializes at login, so it may
-- not be ready the instant we are).
local Main = {}
A.Main = Main

local WAIT_STEP = 0.5
local WAIT_ATTEMPTS = 40          -- 20 seconds
local setupDone = false

local function now() return (time and time()) or 0 end

-- Set up saved variables and the modules that keep state in them.
function Main.InitModules(saved)
  A.db = A.InitDB(saved)
  A.Items.Init(A.db)
  A.Ledger.Init(A.db)
  A.Inventory.Init(A.db)
  A.History.Init(A.db)
  A.Discovery.Init(A.db)
  A.Recents.Init(A.db)
  A.Depth.Init(A.db)
  A.Sold.Init(A.db)
  A.Alerts.Init(A.db)
end

-- Event hooks and widgets that exist from login on. Safe to call twice.
function Main.Setup()
  if setupDone then return end
  setupDone = true
  A.Items.Start()
  A.Tracker.Start()
  A.Tooltip.Install()
  A.AutoScan.Start()
  A.AHBags.Start()
  A.Scanner.Install()
  A.UI.ScanTab.Start()
  A.UI.AHPanel.Start()
  A.Depth.Install()
  A.UI.Minimap.Create()
  A.UI.Settings.RegisterWithGame()
  A.Bus.On("DATA_RELOADED", Main.OnDataReloaded)
  A.Bus.On("AH_CLOSED", function()
    -- give Auctionator a moment to finish saving the scan it just made
    A.After(1, function() A.Controller.CheckForNewData(true) end)
    A.After(1, function() Main.SyncZygor() end)         -- and the optional Zygor scan, if one was made
  end)
  A.Bus.On("WINDOW_SHOWN", function() Main.SyncZygor() end)
  A.Bus.On("WINDOW_SHOWN", function() A.Controller.CheckForNewData() end)
  A.Bus.On("WINDOW_SHOWN", function() A.Recents.Sync() end)     -- searches made in Auctionator since last time
end

-- After every (re)load of Auctionator's data: bring in its posting history,
-- trim old ledger entries, and snapshot long-term history for tracked items.
function Main.OnDataReloaded()
  A.Depth.Install()                       -- in case Auctionator made its Database some way the mixin hook did not cover
  A.Depth.Prune(A.Adapter.Today() - A.Adapter.HistoryDays())
  A.Sold.Prune()                          -- days past a week, and items nobody has looked at for as long
  local added = A.Ledger.ImportPosting(A.Adapter)
  local keep = A.Get("ledgerKeepDays")
  local pruned = (keep and keep > 0) and A.Ledger.Prune(keep, now()) or 0
  A.Discovery.Observe(A.Controller.summaries, A.Controller.oldestDay)
  A.Overview.Invalidate("newfinds")       -- anything built before this saw an empty memory
  local tracked = A.History.TrackedIDs({ A.Ledger.ItemSet(), A.Inventory.Totals() })
  A.History.Snapshot(A.Adapter, tracked, A.Adapter.Today(), A.Get("historyKeepDays") or 365)
  if added > 0 or pruned > 0 then A.Bus.Fire("LEDGER_UPDATED") end
end

-- Copy a scan the optional Zygor Guides has made since the last copy (Data/Zygor.lua), and show it. Zygor may still be
-- analyzing its scan when the Auction House closes, so it is asked again every few seconds for a minute. Does nothing,
-- quickly, when Zygor is not installed or has nothing new.
local ZYGOR_RETRY, ZYGOR_ATTEMPTS = 5, 12
function Main.SyncZygor()
  local attempts = 0
  local function try()
    attempts = attempts + 1
    local status = A.Zygor.Sync({ onDone = function() A.Controller.CheckForNewData(true) end })
    if status == "scanning" and attempts < ZYGOR_ATTEMPTS then A.After(ZYGOR_RETRY, try) end
  end
  try()
end

function Main.OnLogin()
  if Main.oldAddonRuns then
    A.Print("The old Auction House To Go is still installed beside this addon (the AuctionHouseToGo folder still has its old files), "
      .. "so both are running, each with its own data, and your data from before the rename has not been carried over. "
      .. "Close the game, delete the AuctionHouseToGo folder, unzip the new download into the AddOns folder again, and log in.")
  end
  local attempts = 0
  local function wait()
    attempts = attempts + 1
    if A.Adapter.IsReady() then
      Main.gaveUp = false
      A.Controller.Reload()
      -- with Auctionator installed this addon makes no scans, so nothing else ages out what an earlier one left
      if A.Adapter.Installed() then A.ScanStore.Age() end
      -- a Zygor scan not copied yet (the first login with it) brings prices in a moment
      local zygorScan = A.Zygor.Enabled() and A.Zygor.Read()
      if A.Controller.NoPrices() and not zygorScan then A.Print(A.Controller.NoPricesMessage()) end
      Main.SyncZygor()
    elseif attempts >= WAIT_ATTEMPTS then
      Main.gaveUp = true
      A.Print("Auctionator's saved prices are not available yet. Check that Auctionator is enabled; Auctionator To Go will try again when you open it.")
    else
      A.After(WAIT_STEP, wait)
    end
  end
  wait()
end

-- what: ledger | inventory | history | items | discovery | searches | zygor | scans | sold | alerts
function Main.Reset(what)
  if what == "ledger" then
    A.Ledger.Reset()
    A.Bus.Fire("LEDGER_UPDATED")
  elseif what == "inventory" then
    A.Inventory.Reset()
    A.Bus.Fire("INVENTORY_UPDATED")
  elseif what == "history" then
    A.History.Reset()
    A.Controller.CheckForNewData(true)
  elseif what == "items" then
    A.Items.Reset()
    A.Controller.CheckForNewData(true)
  elseif what == "discovery" then
    A.Discovery.Reset()
    A.Controller.CheckForNewData(true)
  elseif what == "searches" then
    A.Recents.Clear()
  elseif what == "scans" then
    A.ScanStore.Reset()
    A.Controller.CheckForNewData(true)
  elseif what == "sold" then
    A.Sold.Reset()
    A.Bus.Fire("SOLD_UPDATED")
  elseif what == "alerts" then
    A.Alerts.Reset()                      -- (tells the lists, by ALERTS_CHANGED)
  elseif what == "zygor" then
    A.Zygor.Reset()
    A.Controller.CheckForNewData(true)
    Main.SyncZygor()                      -- the scan Zygor holds now is copied again
  else
    return false
  end
  return true
end

-- ---------------------------------------------------------------------------
-- Which saved table the addon works in
-- ---------------------------------------------------------------------------
-- The game fills ATG_DB from AuctionatorToGo.lua just before ADDON_LOADED. Before the addon was renamed the saved variable was
-- AHTG_DB in AuctionHouseToGo.lua, a file the game reads now only because a stub folder of that name ships beside this addon
-- (its TOC declares AHTG_DB and loads nothing, and ours lists it in OptionalDeps, so the game loads it first). Whether the
-- stub is on is the game's per-character choice, so on a given login AHTG_DB can be missing although the old file is full,
-- and a new ATG_DB can have been made by a character that never saw the old data. The old copy is therefore only let go when
-- the new table is known to come from it: that is the marker `carriedOver`, saved with the data when it is taken over.

local function ledgerCount(db)
  local ledger = type(db) == "table" and db.ledger
  return type(ledger) == "table" and type(ledger.entries) == "table" and #ledger.entries or 0
end

-- Does a table hold anything the player made that cannot be made again: sales and purchases, a watch list, an alert?
local function hasPlayersData(db)
  if ledgerCount(db) > 0 then return true end
  local history, alerts = db.history, db.alerts
  if type(history) == "table" and type(history.watched) == "table" and next(history.watched) ~= nil then return true end
  if type(alerts) == "table" and type(alerts.realms) == "table" and next(alerts.realms) ~= nil then return true end
  return false
end

-- own: what the game read for ATG_DB. old: what it read for AHTG_DB. oldRuns: the old addon itself is loaded.
-- Returns { base = the table to work in (nil: start a new one), adopted = it came from the old table (or took its place),
-- setAside = a table that held data of its own and is kept whole inside base, release = let AHTG_DB go }.
function Main.ChooseSaved(own, old, oldRuns)
  own = type(own) == "table" and own or nil
  old = type(old) == "table" and old or nil
  if oldRuns then old = nil end                      -- two addons must not work in one table
  if not old then return { base = own } end
  if own and own.carriedOver then return { base = own, release = true } end
  if not own or not hasPlayersData(own) then return { base = old, adopted = true } end
  -- both hold data the player made: work in the bigger, and keep the other, whole, inside it
  if ledgerCount(old) > ledgerCount(own) then return { base = old, adopted = true, setAside = own } end
  return { base = own, adopted = true, setAside = old }
end

-- Set before AHTG_DB is let go and after the table is built, so a start that fails half way leaves the old data where it was.
A.RegisterEvent("ADDON_LOADED", function(_, name)
  if name ~= ADDON then return end
  Main.oldAddonRuns = type(AuctionHouseToGo_Toggle) == "function"    -- only the old addon's own code defines it; the stub never does
  local pick = Main.ChooseSaved(ATG_DB, AHTG_DB, Main.oldAddonRuns)
  Main.InitModules(pick.base)
  if pick.adopted then
    A.db.carriedOver = "AHTG_DB"
    A.db.setAside = pick.setAside
  end
  ATG_DB = A.db
  if pick.release then AHTG_DB = nil end
  Main.Setup()
end)

A.RegisterEvent("PLAYER_LOGIN", function() Main.OnLogin() end)
