local ADDON, A = ...

-- Starts Auctionator's scan for you when the Auction House opens, so you do not have to click
-- Full Scan on its tab.
--
-- It presses the same internal button the Full Scan button does (Auctionator's own scan frame,
-- with its progress bar, throttling and saving), and only when Auctionator itself says a scan is
-- due: Auctionator's autoscan interval (15 minutes by default) and the server's own limit on
-- full scans both still apply. Nothing of Auctionator's is changed: its settings are never
-- written, so Auctionator's own "autoscan" option keeps meaning what the player set it to.
--
-- When no scan started (auto-scan off, or Auctionator would not) and the newest prices are more than a day old, it asks
-- instead: a window with Scan Now, which presses the Full Scan button, and Dismiss, which quiets it until the next login.
local AutoScan = {}
A.AutoScan = AutoScan

AutoScan.DELAY = 3         -- seconds after opening. Auctionator builds its frames as the window shows and
                           -- its own autoscan (if the player turned it on) fires at 2s; this comes after.
AutoScan.RETRY = 1         -- Auctionator may not have built its frames yet: look again this often...
AutoScan.ATTEMPTS = 8      -- ...this many times, then give up for this visit
AutoScan.last = nil        -- what the most recent check found, for /ahtg debug
AutoScan.STALE = 24 * 3600 -- prices older than this (seconds) are worth a reminder to scan
AutoScan.dismissed = false -- the player dismissed the reminder this session

local generation = 0
local openedAt = 0         -- when the Auction House last opened
local reminder             -- the reminder's options while it is on screen

local function now()
  local t = A.env.time
  return t and t() or 0
end

local function inCombat()
  local f = A.env.InCombatLockdown
  return f and f() and true or false
end

-- How old this realm's prices are, in seconds, or nil when it has none. Auctionator keeps one time per kind of scan for
-- the whole account, so a scan on another realm would make this one look fresh: this realm's newest price day caps it.
-- That day's prices may be from as late as its end, so the end is used, and a scan yesterday evening is not a day old.
local function priceAge()
  local C = A.Controller
  if C.NoPrices() then return nil end
  local t = C.LastScan().time
  if C.newestDay then
    local dayEnd = A.Adapter.DayToTime(C.newestDay + 1)
    if not t or t > dayEnd then t = dayEnd end
  end
  return t and now() - t
end

-- The scan frame Auctionator's Full Scan button would use: the full (replicate) scan frame when
-- Auctionator is set to that, otherwise the browse scan frame. Returns frame|nil, "full"|"browse"|nil.
function AutoScan.Frame()
  local auctionator = A.env.Auctionator
  local state = type(auctionator) == "table" and auctionator.State
  if type(state) ~= "table" then return nil, nil end
  local replicate = false
  local config = auctionator.Config
  if type(config) == "table" and type(config.Get) == "function"
    and type(config.Options) == "table" and config.Options.REPLICATE_SCAN then
    local ok, value = pcall(config.Get, config.Options.REPLICATE_SCAN)
    replicate = ok and value and true or false
  end
  return replicate and state.FullScanFrameRef or state.IncrementalScanFrameRef, replicate and "full" or "browse"
end

-- state: "ok" | "not built" (Auctionator makes the frame when the Auction House first opens) |
--        "unsupported" (a version of Auctionator without the functions used) | "no auctionator"
function AutoScan.Status()
  local frame, mode = AutoScan.Frame()
  if mode == nil then return { state = "no auctionator" } end
  if type(frame) ~= "table" then return { state = "not built", mode = mode } end
  if type(frame.IsAutoscanReady) ~= "function" or type(frame.InitiateScan) ~= "function" then
    return { state = "unsupported", mode = mode }
  end
  return { state = "ok", mode = mode }
end

-- One attempt. Returns "started", "not ready" (a scan is not due), "waiting" (Auctionator has not
-- built its frames yet), "unsupported" or "failed".
function AutoScan.TryStart()
  local status = AutoScan.Status()
  if status.state == "no auctionator" or status.state == "not built" then return "waiting" end
  if status.state == "unsupported" then return "unsupported" end
  local frame = AutoScan.Frame()
  local ok, ready = pcall(frame.IsAutoscanReady, frame)
  if not ok then return "unsupported" end
  if not ready then return "not ready" end
  if not pcall(frame.InitiateScan, frame) then return "failed" end
  return "started"
end

-- What the Full Scan button does, on request (Scan Now): it does not wait for Auctionator's auto-scan interval, which
-- only the automatic scan keeps to. Auctionator still turns down a full scan the server would (once per 15 minutes),
-- and says so. Returns "started", or why not: "no auctionator", "not built", "unsupported" or "failed".
function AutoScan.ScanNow()
  local status = AutoScan.Status()
  if status.state ~= "ok" then return status.state end
  local frame = AutoScan.Frame()
  if not pcall(frame.InitiateScan, frame) then return "failed" end
  return "started"
end

-- After the auto-scan has had its turn (`result`): unless a scan started, offer one when this realm's prices are more
-- than a day old, or there are none.
function AutoScan.Remind(result)
  if result == "started" or AutoScan.dismissed or not A.Controller.ready then return end
  if inCombat() then return end                            -- not a window to answer mid-fight
  local dlg = A.UI.Widgets.confirmFrame
  if dlg and dlg:IsShown() then return end                 -- never replace a question already on screen
  local scan = A.Controller.LastScan().time
  if scan and scan >= openedAt then return end             -- a scan started this visit (Auctionator's own auto-scan too)
  local age = priceAge()
  if age and age < AutoScan.STALE then return end
  reminder = {
    title = "Scan the Auction House",
    message = age and ("The prices in Auction House To Go are from a scan " .. A.Format.Ago(age) .. " ago. "
        .. "Scan now to bring them up to date.")
      or ("Auctionator has not scanned the Auction House on this realm yet, so Auction House To Go has no prices to show. "
        .. "Scan now to get them."),
    confirmLabel = "Scan Now",
    cancelLabel = "Dismiss",
    danger = false,
    onConfirm = function()
      if AutoScan.ScanNow() ~= "started" then
        A.Print("Auctionator's scan could not be started from here. Press Full Scan on Auctionator's tab of the Auction House.")
      end
    end,
    onCancel = function() AutoScan.dismissed = true end,   -- Dismiss, or Escape
  }
  A.UI.Widgets.Confirm(reminder)
end

local function auctionHouseOpen()
  local frame = A.env.AuctionHouseFrame
  if frame == nil then return true end
  local ok, shown = pcall(frame.IsShown, frame)
  return ok and shown and true or false
end

-- The Auction House has just opened. Several events announce this, so each call replaces the
-- last: only the newest pending check runs, which keeps it to one scan (or one reminder) per visit.
function AutoScan.OnOpened()
  generation = generation + 1
  openedAt = now()
  local mine = generation
  local function attempt(n)
    if mine ~= generation then return end
    if not auctionHouseOpen() then return end          -- closed again, nothing to scan
    local result = "off"
    if A.Get("autoScan") ~= false then                 -- read each time: it may be switched off while waiting
      result = AutoScan.TryStart()
      AutoScan.last = result
      if result == "waiting" and n < AutoScan.ATTEMPTS then
        A.After(AutoScan.RETRY, function() attempt(n + 1) end)
        return
      end
    end
    AutoScan.Remind(result)
  end
  A.After(AutoScan.DELAY, function() attempt(1) end)
end

function AutoScan.OnClosed()
  generation = generation + 1      -- cancels any check still waiting
  -- no Scan Now for an Auction House that is gone; this is not a Dismiss, so the next visit asks again
  local dlg = A.UI.Widgets.confirmFrame
  if reminder and dlg and dlg.pending == reminder then
    dlg.pending = nil
    dlg:Hide()
  end
  reminder = nil
end

function AutoScan.Start()
  A.RegisterEvent("AUCTION_HOUSE_SHOW", function() AutoScan.OnOpened() end)
  -- the newer way the game announces it; also what Auctionator itself listens to
  A.RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(_, paneType)
    local enum = A.env.Enum
    local kinds = enum and enum.PlayerInteractionType
    if kinds and paneType ~= nil and paneType == kinds.Auctioneer then AutoScan.OnOpened() end
  end)
  A.RegisterEvent("AUCTION_HOUSE_CLOSED", function() AutoScan.OnClosed() end)
end
