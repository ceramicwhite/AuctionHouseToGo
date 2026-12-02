local ADDON, A = ...

-- The panel beside the game's Auction House: the item view the window has on its right (UI/Detail.lua: the item's name, its prices,
-- and the Price History, My Activity and Where I Own It tabs), attached to the Auction House's right edge while an item is
-- clicked there. It has an x at its top right, and an option turns it off.
--
-- Nothing in the game's Auction House is replaced or called: the game's own functions for picking an item are hooked with
-- hooksecurefunc, which runs after the game's own call and cannot change it (the same way Auctionator's own tabs sit on the
-- Auction House). Everything a hook does is guarded, so a fault here is never an error in the Auction House.
--   AuctionHouseFrame:SelectBrowseResult(browseResult)   a row of the Buy tab's list, and of Auctionator's Shopping tab
--   AuctionHouseFrame:SetPostItem(itemLocation)          an item picked to sell on the game's Sell tab
--   AuctionHouseFrame.AuctionsFrame:SelectItemKey(key)   an item picked in the Auctions tab's list
-- and, on Auctionator's event bus, the picks Auctionator makes without the game's functions: a row of its Shopping tab's results
-- ("buy show item" and "buy show commodity") and an item picked on its Selling tab ("bag_item_clicked").
-- The panel has its own item: it never moves the window's selection, and the window's never moves it. It belongs to the Auction House
-- frame, so it moves with it and goes when it closes; it is put on the Auction House's left instead when there is no room on the right.
local Theme = A.UI.Theme
local C = Theme.color
local AHPanel = {}
A.UI.AHPanel = AHPanel

AHPanel.NAME = "AuctionHouseToGoSidePanel"
AHPanel.WIDTH, AHPanel.GAP = 340, 2              -- the panel's width, and the space between it and the Auction House
AHPanel.RETRY, AHPanel.ATTEMPTS = 0.5, 10        -- seconds between tries at finding the Auction House's frame; how many tries

AHPanel.frame, AHPanel.view = nil, nil
AHPanel.itemID = nil          -- the item the panel shows
AHPanel.hooked = nil          -- once hooked: { browse, post, auctions } (whether each of the game's functions was found)
AHPanel.listening = false     -- on Auctionator's event bus
AHPanel.problem = nil         -- why the hooks could not be made, for /ahtg debug
AHPanel.lastError = nil       -- the last error a hook caught, for /ahtg debug

local generation = 0          -- bumped on each opening and closing, so only the newest wait for the frame goes on
local done = {}               -- [frame][method name] = true once hooked: a hook cannot be taken away, so it is made once

-- Runs fn; an error in it is kept for /ahtg debug and goes no further (this runs inside the game's own calls).
local function guarded(fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok then AHPanel.lastError = tostring(err) end
  return ok
end

-- ---------------------------------------------------------------------------
-- What was clicked
-- ---------------------------------------------------------------------------
-- The item and the version of it a game's item key names: itemID, and for gear itemLevel (its version here is "g:id:level"; the
-- base, with no level, is the id itself). The version is nil when the addon has no prices of that version of its own. Nothing for
-- what the addon does not track (pets, or anything that is not an item).
local function readKey(key)
  if type(key) ~= "table" then return nil end
  local id = tonumber(key.itemID)
  if not id or id <= 0 or id ~= math.floor(id) then return nil end
  if (tonumber(key.battlePetSpeciesID) or 0) > 0 then return nil end
  local level = tonumber(key.itemLevel) or 0
  local want = level > 0 and ("g:" .. id .. ":" .. level) or tostring(id)
  for _, version in ipairs(A.Controller.Variants(id)) do
    if version == want then return id, want end
  end
  return id, nil
end

-- ---------------------------------------------------------------------------
-- The panel
-- ---------------------------------------------------------------------------
local function build(ahf)
  local f = AHPanel.frame
  if not f then
    f = CreateFrame("Frame", AHPanel.NAME, ahf)
    f:SetWidth(AHPanel.WIDTH)
    f:EnableMouse(true)                  -- a click on it is not a click on the world behind
    Theme.Fill(f, C.window)
    Theme.Border(f, C.border, 1)
    f:Hide()
    AHPanel.frame = f                    -- (kept if the view below fails, so the next try does not make a second frame)
  end
  local view = A.UI.Detail.NewView(f, {
    host = f, x = true,
    getItem = function() return AHPanel.itemID end,
    onClose = function() AHPanel.Hide() end,
  })
  view:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
  view:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, 1)
  AHPanel.view = view
end

-- On the Auction House's right edge, as tall as it; on its left when the screen has no room on the right and has on the left.
function AHPanel.Place()
  local f, ahf = AHPanel.frame, A.env.AuctionHouseFrame
  if not (f and type(ahf) == "table") then return end
  local scale = tonumber(ahf:GetEffectiveScale()) or 1
  local screen = A.env.UIParent
  local screenScale = tonumber(screen:GetEffectiveScale()) or 1
  local left, right = tonumber(ahf:GetLeft()), tonumber(ahf:GetRight())
  local screenLeft, screenRight = tonumber(screen:GetLeft()), tonumber(screen:GetRight())
  local onLeft = false
  if left and right and screenLeft and screenRight then
    local need = (AHPanel.WIDTH + AHPanel.GAP) * scale
    onLeft = screenRight * screenScale - right * scale < need and left * scale - screenLeft * screenScale >= need
  end
  f:ClearAllPoints()
  if onLeft then
    f:SetPoint("TOPRIGHT", ahf, "TOPLEFT", -AHPanel.GAP, 0)
    f:SetPoint("BOTTOMRIGHT", ahf, "BOTTOMLEFT", -AHPanel.GAP, 0)
  else
    f:SetPoint("TOPLEFT", ahf, "TOPRIGHT", AHPanel.GAP, 0)
    f:SetPoint("BOTTOMLEFT", ahf, "BOTTOMRIGHT", AHPanel.GAP, 0)
  end
end

-- Show an item in the panel (a version of it, for gear, as the version selector would). Nothing when the option is off.
function AHPanel.Show(id, version)
  if A.Get("ahPanel") == false then return end
  local ahf = A.env.AuctionHouseFrame
  if type(ahf) ~= "table" then return end
  if not (AHPanel.frame and AHPanel.view) then build(ahf) end
  AHPanel.itemID = id
  AHPanel.view.versionHint = version
  AHPanel.Place()
  AHPanel.frame:Show()
  A.UI.Detail.UpdateView(AHPanel.view)
end

function AHPanel.Hide()
  if AHPanel.frame then AHPanel.frame:Hide() end
end

-- An item key of the game's was picked.
function AHPanel.OnKey(key)
  local id, version = readKey(key)
  if id then AHPanel.Show(id, version) end
end

-- ---------------------------------------------------------------------------
-- Hearing the picks
-- ---------------------------------------------------------------------------
-- hooksecurefunc(obj, name, ...) once per function. Returns whether the function is hooked.
local function hookMethod(obj, name, fn)
  if type(obj) ~= "table" or type(obj[name]) ~= "function" then return false end
  done[obj] = done[obj] or {}
  if done[obj][name] then return true end
  if not pcall(A.env.hooksecurefunc, obj, name, function(...) guarded(fn, ...) end) then return false end
  done[obj][name] = true
  return true
end

local function keyOfItem(location)
  local api = A.env.C_AuctionHouse
  if type(location) ~= "table" or type(api) ~= "table" or type(api.GetItemKeyFromItem) ~= "function" then return nil end
  local ok, key = pcall(api.GetItemKeyFromItem, location)
  return ok and key or nil
end

-- One try at hooking the Auction House. Returns "done", "waiting" (its frame is not there yet) or "failed".
function AHPanel.TryInstall()
  local ahf = A.env.AuctionHouseFrame
  if ahf == nil then
    AHPanel.problem = "the Auction House frame is not there yet"
    return "waiting"
  end
  if type(ahf) ~= "table" or type(ahf.GetObjectType) ~= "function" then
    AHPanel.problem = "the Auction House frame is not a frame"
    return "failed"
  end
  if type(A.env.hooksecurefunc) ~= "function" then
    AHPanel.problem = "this client has no hooksecurefunc"
    return "failed"
  end
  local hooked = {
    browse = hookMethod(ahf, "SelectBrowseResult", function(_, result)
      AHPanel.OnKey(type(result) == "table" and result.itemKey or nil)
    end),
    post = hookMethod(ahf, "SetPostItem", function(_, location) AHPanel.OnKey(keyOfItem(location)) end),
    auctions = hookMethod(ahf.AuctionsFrame, "SelectItemKey", function(_, key) AHPanel.OnKey(key) end),
  }
  if not (hooked.browse or hooked.post or hooked.auctions) then
    AHPanel.problem = "the Auction House has none of the functions that pick an item"
    return "failed"
  end
  AHPanel.hooked, AHPanel.problem = hooked, nil
  return "done"
end

-- Auctionator's event bus. What it announces for a pick, and what the pick is made of (Auctionator's own source):
--   "buy show item" and "buy show commodity": a click on a row of its Shopping tab's results, with (rowData, itemKeyInfo);
--       the game's item key is rowData.itemKey
--   "bag_item_clicked": an item picked on its Selling tab (the bag list, or a click in the bags), with a posting item that has
--       itemID, itemLevel and itemLink
-- Its "sell_search_start" is not used: it is also sent when Auctionator refreshes its search or moves to the next item, which
-- are not picks, and a panel the player has closed must stay closed.
local listener = {}
local roleOf = {}          -- [Auctionator's event name] = "row" | "bag"

local function keyOfPosting(info)
  if type(info) ~= "table" then return nil end
  if type(info.itemLink) == "string" and info.itemLink:find("battlepet:", 1, true) then return nil end    -- (a pet in a cage)
  return { itemID = info.itemID, itemLevel = info.itemLevel }
end

function listener:ReceiveEvent(event, data)
  guarded(function()
    local role = roleOf[event]
    if role == "row" then
      AHPanel.OnKey(type(data) == "table" and data.itemKey or nil)
    elseif role == "bag" then
      AHPanel.OnKey(keyOfPosting(data))
    end
  end)
end

-- Registers the listener on Auctionator's event bus for the events this Auctionator has. Safe to call any number of times.
-- Returns whether it is listening: false when this Auctionator has no such bus (or none of the events), which only means its Shopping
-- and Selling tabs do not open the panel.
function AHPanel.ListenToAuctionator()
  if AHPanel.listening then return true end
  local auctionator = A.env.Auctionator
  if type(auctionator) ~= "table" then return false end
  local bus = auctionator.EventBus
  if type(bus) ~= "table" or type(bus.Register) ~= "function" then return false end
  local names, roles = {}, {}
  local function add(group, field, role)
    local events = type(auctionator[group]) == "table" and auctionator[group].Events
    local name = type(events) == "table" and events[field]
    if type(name) == "string" then
      names[#names + 1] = name
      roles[name] = role
    end
  end
  add("Buying", "ShowItemBuy", "row")
  add("Buying", "ShowCommodityBuy", "row")
  add("Selling", "BagItemClicked", "bag")
  if #names == 0 then return false end
  if not pcall(bus.Register, bus, listener, names) then return false end
  roleOf, AHPanel.listening = roles, true
  return true
end

-- ---------------------------------------------------------------------------
-- Start
-- ---------------------------------------------------------------------------
-- The Auction House has opened. The hooks are made at once, so nothing clicked is missed; if its frame is not there yet the try
-- is repeated for a few seconds.
function AHPanel.OnOpened()
  generation = generation + 1
  local mine = generation
  local function attempt(n)
    if mine ~= generation then return end
    AHPanel.ListenToAuctionator()                      -- (in case Auctionator made its event bus after this addon looked)
    if AHPanel.TryInstall() == "waiting" and n < AHPanel.ATTEMPTS then
      A.After(AHPanel.RETRY, function() attempt(n + 1) end)
    end
  end
  attempt(1)
end

-- Closed: the panel goes, and is not there when the Auction House opens again until an item is clicked.
function AHPanel.OnClosed()
  generation = generation + 1
  AHPanel.Hide()
end

function AHPanel.Start()
  A.RegisterEvent("AUCTION_HOUSE_SHOW", function() AHPanel.OnOpened() end)
  -- the newer way the game announces it
  A.RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(_, paneType)
    local enum = A.env.Enum
    local kinds = enum and enum.PlayerInteractionType
    if kinds and paneType ~= nil and paneType == kinds.Auctioneer then AHPanel.OnOpened() end
  end)
  A.RegisterEvent("AUCTION_HOUSE_CLOSED", function() AHPanel.OnClosed() end)
  A.Bus.On("SETTINGS_CHANGED", function(key, value)
    if key == "ahPanel" and value == false then AHPanel.Hide() end
  end)
end

-- Lines for /ahtg debug.
function AHPanel.DebugLines()
  if A.Get("ahPanel") == false then return { "Auction House panel: switched off in the options" } end
  local hooked = AHPanel.hooked
  local line
  if hooked then
    local heard = {}
    if hooked.browse then heard[#heard + 1] = "the Buy tab" end
    if hooked.post then heard[#heard + 1] = "the Sell tab" end
    if hooked.auctions then heard[#heard + 1] = "the Auctions tab" end
    if AHPanel.listening then heard[#heard + 1] = "Auctionator's Shopping and Selling tabs" end
    line = "Auction House panel: ok (it hears " .. table.concat(heard, ", ") .. ")"
  else
    line = "Auction House panel: not hooked yet" .. (AHPanel.problem and (" (" .. AHPanel.problem .. ")")
      or " (it is when the Auction House opens)")
  end
  if AHPanel.lastError then return { line, "Auction House panel: the last error was " .. AHPanel.lastError } end
  return { line }
end
