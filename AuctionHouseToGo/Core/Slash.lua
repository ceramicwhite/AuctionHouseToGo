local ADDON, A = ...

-- /ahtg and the key binding.
local Slash = {}
A.Slash = Slash

SLASH_AHTG1 = "/ahtg"
SLASH_AHTG2 = "/auctionhousetogo"
SlashCmdList["AHTG"] = function(msg) Slash.Handle(msg) end

BINDING_HEADER_AUCTIONHOUSETOGO = "Auction House To Go"
BINDING_NAME_AHTG_TOGGLE = "Toggle the Auction House To Go window"

-- Referenced from Bindings.xml
function AuctionHouseToGo_Toggle()
  A.UI.Window.Toggle()
end

local HELP = {
  "/ahtg - open or close the window",
  "/ahtg search <text> - open it with a search",
  "/ahtg options - open the options",
  "/ahtg scan - scan the Auction House (at an auctioneer)",
  "/ahtg refresh - re-read the saved prices",
  "/ahtg export - show what the next save will contain",
  "/ahtg debug - show which game features were found, in a window you can copy from",
  "/ahtg reset <ledger|inventory|history|items|discovery|searches|zygor|scans> confirm - erase stored data",
  "/ahtg reset window - put the window back in the middle",
}

local RESET_TEXT = {
  ledger = "all recorded sales, purchases and postings",
  inventory = "what every character owns",
  history = "the long-term price history, watch list and viewed items",
  items = "the item name cache (it reloads by itself)",
  discovery = "what Auction House To Go remembers about when items were first seen (the New finds list starts over)",
  searches = "the searches Auction House To Go remembers (Auctionator's own list is not touched)",
  zygor = "the prices Auction House To Go copied from Zygor Guides scans (the scan Zygor holds now is copied again)",
  scans = "the prices Auction House To Go saved from the scans it made itself, and its copy of Auctionator's prices (Auctionator's own are not touched)",
}

function Slash.Handle(msg)
  msg = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local command, rest = msg:match("^(%S+)%s*(.-)$")
  command = command and command:lower() or ""

  if command == "" then
    A.UI.Window.Toggle()
  elseif command == "show" or command == "open" then
    A.UI.Window.Show()
  elseif command == "hide" or command == "close" then
    A.UI.Window.Hide()
  elseif command == "options" or command == "settings" or command == "config" then
    A.UI.Settings.Toggle()
  elseif command == "export" then
    for _, line in ipairs(A.Export.Describe()) do A.Print(line) end
  elseif command == "debug" then
    A.Debug.Show()
  elseif command == "scan" then
    local result, left = A.AutoScan.ScanNow()
    if result ~= "started" then A.Print(A.AutoScan.Explain(result, left)) end
  elseif command == "refresh" or command == "reload" then
    A.Controller.CheckForNewData(true)
  elseif command == "search" then
    A.UI.Window.Show("search")
    A.UI.Window.ExpandResults()
    A.Controller.SetSearchText(rest)
    A.UI.SearchBar.Sync()
    A.Recents.Add(rest)
  elseif command == "reset" then
    local what, confirm = rest:match("^(%S+)%s*(%S*)$")
    what = what and what:lower()
    if what == "window" then
      A.UI.Window.ResetGeometry()
      A.Print("Window position and size reset.")
    elseif what and RESET_TEXT[what] then
      if confirm:lower() == "confirm" then
        A.Main.Reset(what)
        A.Print("Erased " .. RESET_TEXT[what] .. ".")
      else
        A.Print("This erases " .. RESET_TEXT[what] .. ". Type /ahtg reset " .. what .. " confirm to go ahead.")
      end
    else
      A.Print("Usage: /ahtg reset <ledger|inventory|history|items|discovery|searches|zygor|scans|window>")
    end
  else
    for _, line in ipairs(HELP) do A.Print(line) end
  end
end
