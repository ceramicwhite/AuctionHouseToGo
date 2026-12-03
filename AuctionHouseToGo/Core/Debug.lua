local ADDON, A = ...

-- /ahtg debug: which client APIs this build of the game provides, what
-- Auctionator exposed, and how much Auction House To Go has stored. The Forever client is
-- young and its API set is still moving, so this is the first thing to look at
-- when something does not show up.
local Debug = {}
A.Debug = Debug

-- Each entry is a label and the alternatives that satisfy it ("A or B").
local APIS = {
  { "C_Item.GetItemInfo", { "C_Item.GetItemInfo" } },
  { "C_Item.GetItemInfoInstant", { "C_Item.GetItemInfoInstant" } },
  { "C_Item.RequestLoadItemDataByID", { "C_Item.RequestLoadItemDataByID" } },
  { "C_Item.GetItemClassInfo", { "C_Item.GetItemClassInfo", "GetItemClassInfo" } },
  { "C_Item.GetItemSubClassInfo", { "C_Item.GetItemSubClassInfo", "GetItemSubClassInfo" } },
  { "C_Container.GetContainerNumSlots", { "C_Container.GetContainerNumSlots" } },
  { "C_Container.GetContainerItemInfo", { "C_Container.GetContainerItemInfo" } },
  { "GetInventoryItemID", { "GetInventoryItemID" } },
  { "Mail: inbox count", { "C_Mail.GetInboxNumItems", "GetInboxNumItems" } },
  { "Mail: header info", { "C_Mail.GetInboxHeaderInfo", "GetInboxHeaderInfo" } },
  { "Mail: invoice info", { "C_Mail.GetInboxInvoiceInfo", "GetInboxInvoiceInfo" } },
  { "Mail: attachments", { "C_Mail.GetInboxItem", "GetInboxItem" } },
  { "C_AuctionHouse.GetNumOwnedAuctions", { "C_AuctionHouse.GetNumOwnedAuctions" } },
  { "C_AuctionHouse.GetOwnedAuctionInfo", { "C_AuctionHouse.GetOwnedAuctionInfo" } },
  { "C_AuctionHouse.GetAuctionInfoByID", { "C_AuctionHouse.GetAuctionInfoByID" } },
  { "C_AuctionHouse.StartCommoditiesPurchase", { "C_AuctionHouse.StartCommoditiesPurchase" } },
  { "C_AuctionHouse.PlaceBid", { "C_AuctionHouse.PlaceBid" } },
  { "hooksecurefunc", { "hooksecurefunc" } },
  { "TooltipDataProcessor.AddTooltipPostCall", { "TooltipDataProcessor.AddTooltipPostCall" } },
  { "Enum.BagIndex", { "Enum.BagIndex" } },
  { "Enum.BagIndex.AccountBankTab_1 (warband bank)", { "Enum.BagIndex.AccountBankTab_1" } },
  { "Guild bank", { "GetGuildBankItemLink" } },
  { "Settings.RegisterCanvasLayoutCategory", { "Settings.RegisterCanvasLayoutCategory" } },
  { "C_Timer.After", { "C_Timer.After" } },
}

local function resolve(path)
  local value = A.env
  for part in path:gmatch("[^.]+") do
    if type(value) ~= "table" then return nil end
    value = value[part]
  end
  return value
end

function Debug.Lines()
  local lines = {}
  local function add(text) lines[#lines + 1] = text end

  local getMeta = (A.env.C_AddOns and A.env.C_AddOns.GetAddOnMetadata) or A.env.GetAddOnMetadata
  local version = getMeta and getMeta(ADDON, "Version") or "?"
  add("Auction House To Go " .. tostring(version))
  if A.env.GetBuildInfo then
    local gameVersion, build, _, toc = A.env.GetBuildInfo()
    add("Game " .. tostring(gameVersion) .. " build " .. tostring(build) .. " interface " .. tostring(toc))
  end

  add("— Client APIs —")
  for _, def in ipairs(APIS) do
    local ok = false
    for _, path in ipairs(def[2]) do
      if resolve(path) ~= nil then ok = true; break end
    end
    add(def[1] .. ": " .. (ok and "ok" or "MISSING"))
  end

  add("— Prices —")
  if A.Adapter.Installed() then
    add("Auctionator: " .. (A.Adapter.IsReady() and "ready" or "NOT ready"))
  else
    add("Auctionator: not installed (optional: Auction House To Go makes its own scan)")
  end
  add("Realm: " .. tostring(A.Adapter.Realm()))
  add("  the game's own names: realm " .. tostring(A.env.GetRealmName and A.env.GetRealmName()) .. ", faction "
    .. tostring(A.env.UnitFactionGroup and A.env.UnitFactionGroup("player")))
  local regional = A.env.RegionalUniqueNamesEnabled
  local rules = A.env.C_GameRules
  add("  unique names: " .. (regional and tostring(regional()) or "no such function")
    .. ", normalized realm " .. tostring(A.env.GetNormalizedRealmName and A.env.GetNormalizedRealmName())
    .. ", game rules " .. (rules and rules.IsGameRuleActive and A.env.Enum and A.env.Enum.GameRule and "found" or "not found")
    .. ", project " .. tostring(A.env.WOW_PROJECT_ID))
  add("Items priced: " .. A.Controller.pricedCount)
  add("History window: " .. A.Adapter.HistoryDays() .. " days")
  local scan = A.Adapter.LastScan(A.Controller.newestDay)
  add("Last scan: " .. (scan.time and (A.Format.DateTime(scan.time) .. " (" .. tostring(scan.kind) .. ")") or "none"))
  add("Auto-scan: " .. (A.Get("autoScan") == false and "off" or "on")
    .. (A.AutoScan.last and (" (last check: " .. A.AutoScan.last .. ")") or ""))
  add(A.Export.DebugLine())
  for _, line in ipairs(A.Zygor.DebugLines()) do add(line) end
  add(A.ScanStore.DebugLine())
  add(A.Kept.DebugLine())
  for _, line in ipairs(A.Scanner.DebugLines()) do add(line) end
  for _, line in ipairs(A.UI.ScanTab.DebugLines()) do add(line) end
  for _, line in ipairs(A.UI.AHPanel.DebugLines()) do add(line) end
  for _, line in ipairs(A.AHBags.DebugLines()) do add(line) end
  local scanFrame = A.AutoScan.Status()
  local scanName = scanFrame.mode == "full" and "full scan" or "browse scan"
  if scanFrame.state == "ok" and scanFrame.mode == "own" then
    add("Scanner: Auction House To Go's own (no Auctionator)")
  elseif scanFrame.state == "ok" then
    add("Auctionator scan frame: ok (" .. scanName .. ")")
  elseif scanFrame.state == "not built" then
    add("Auctionator scan frame: not built yet (Auctionator makes it when the Auction House first opens)")
  elseif scanFrame.state == "unsupported" and scanFrame.mode == "own" then
    add("Scanner: MISSING (this client has no C_AuctionHouse.ReplicateItems; Auction House To Go cannot scan)")
  elseif scanFrame.state == "unsupported" then
    add("Auctionator scan frame: MISSING the functions Auction House To Go uses (" .. scanName .. ")")
  else
    add("Auctionator scan frame: MISSING (Auctionator not found)")
  end
  local depth = A.Depth.Status()
  if not A.Adapter.Installed() then
    add("Count at lowest price: ok (counted from the scans Auction House To Go makes)")
  elseif depth == "ok" then
    add("Count at lowest price: ok (Auction House To Go reads each scan Auctionator saves)")
  elseif depth == "waiting" then
    add("Count at lowest price: waiting for Auctionator to load its price database")
  else
    add("Count at lowest price: MISSING (no Auctionator.Database:ProcessScan to listen to; the At lowest column stays empty)")
  end

  add("— Auction House To Go data —")
  local have, total = A.Items.Progress()
  add("Item names cached: " .. have .. " / " .. total)
  add("Ledger entries: " .. #A.db.ledger.entries)
  local chars = 0
  for _ in pairs(A.db.chars) do chars = chars + 1 end
  add("Characters tracked: " .. chars)
  local ext = 0
  for _ in pairs(A.db.history.items) do ext = ext + 1 end
  add("Items with long-term history: " .. ext)
  add("Items remembered for New finds: " .. A.Discovery.Count())
  add("Items with a count at their lowest price: " .. A.Depth.Count())
  for _, line in ipairs(A.Sold.DebugLines()) do add(line) end
  for _, line in ipairs(A.Alerts.DebugLines()) do add(line) end
  return lines
end

function Debug.Print()
  for _, line in ipairs(Debug.Lines()) do A.Print(line) end
end

-- The report in a window the player can copy from (see UI/DebugWindow.lua). If the window cannot be made, it goes to chat.
function Debug.Show()
  local window = A.UI and A.UI.DebugWindow
  local ok = window and pcall(window.Show, "Auction House To Go diagnostics", table.concat(Debug.Lines(), "\n"))
  if not ok then Debug.Print() end
end
