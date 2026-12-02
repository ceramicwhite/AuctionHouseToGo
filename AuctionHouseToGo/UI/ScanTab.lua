local ADDON, A = ...

-- The Auction House To Go tab on the Auction House itself, beside Auctionator's tabs (or after the game's own, with no
-- Auctionator): a Scan button with its progress, how the last scan went, and the options that matter while you are there.
--
-- The scan is Auctionator's when Auctionator is installed (the button presses its Full Scan, Core/AutoScan.lua) and Auction House
-- To Go's own when it is not (Core/Scanner.lua).
--
-- A tab cannot be added to the Auction House with the game's own tab functions without tainting its frames, which breaks the
-- player's bags in combat later. Auctionator's tabs come from LibAHTab, which keeps its tabs in a frame of its own beside
-- the game's. When that library is loaded (Auctionator, or another addon that uses it, loaded it) this tab is made with it, so
-- it lands after Auctionator's four and behaves as they do. When it is not, the same thing is done here in the same way: a
-- frame beside the last of the game's tabs holding a button of the game's own tab template, the Auction House's display mode
-- cleared while this tab shows, and this tab hidden when the Auction House shows one of its own again.
local Theme = A.UI.Theme
local W = A.UI.Widgets
local C = Theme.color
local ScanTab = {}
A.UI.ScanTab = ScanTab

ScanTab.ID = "AuctionHouseToGoScan"
ScanTab.LABEL = "AH To Go"                  -- on the tab
ScanTab.HEADER = "Auction House To Go"      -- the Auction House's title while it shows
ScanTab.DELAY, ScanTab.RETRY, ScanTab.ATTEMPTS = 1, 0.5, 10     -- seconds after opening; seconds between tries; how many tries
ScanTab.HINT_SECONDS = 20                   -- how long a message under the Scan button stays
ScanTab.SILENCE = 1.5                       -- seconds after pressing Scan with Auctionator before it is taken that it did not start
ScanTab.EASE = 10                           -- how fast the bar closes on the scan's progress: a tenth of a second to cover most of a gap
ScanTab.GLINT_SECONDS = 1.6                 -- how long the glint takes to cross the filled part of the bar while a scan runs

local AUCTIONATOR_LAST_TAB = "AuctionatorTabs_Auctionator"     -- LibAHTab's id of the last of Auctionator's tabs
local PAD = 20
local TAB_PADDING, MIN_TAB_WIDTH = 20, 70
local INTRO_BROWSE = "A scan reads what the Auction House lists, item by item, and updates the price of every item. It can be "
  .. "repeated as often as you like."
local INTRO_FULL = "A full scan reads every auction at once and updates the price of every item. The game allows one full scan "
  .. "every 15 minutes."
local INTRO_AUCTIONATOR = "Auctionator does the scanning. The button starts its scan, with its progress shown here, and Auction House "
  .. "To Go shows what it finds."

local generation = 0        -- bumped on each opening, so only the newest wait for Auctionator's tabs goes on
local tab                   -- once the tab exists: { button, select }
ScanTab.problem = nil       -- why the tab could not be made, for /ahtg debug
ScanTab.frame = nil

local function now()
  local t = A.env.time
  return t and t() or 0
end

-- ---------------------------------------------------------------------------
-- Putting a tab on the Auction House
-- ---------------------------------------------------------------------------
local function libAHTab()
  local ls = A.env.LibStub                                  -- a callable table in the game
  if ls == nil then return nil end
  local ok, lib = pcall(ls, "LibAHTab-1-0", true)
  if ok and type(lib) == "table" and type(lib.CreateTab) == "function" and type(lib.DoesIDExist) == "function" then return lib end
  return nil
end

local function createWithLib(lib, frame)
  if lib:DoesIDExist(ScanTab.ID) then return nil, "its id is taken" end
  local ok, err = pcall(lib.CreateTab, lib, ScanTab.ID, frame, ScanTab.LABEL, ScanTab.HEADER)
  if not ok then return nil, tostring(err) end
  return { button = lib:GetButton(ScanTab.ID), select = function() lib:SetSelected(ScanTab.ID) end }
end

-- The same as LibAHTab does for one tab, for a game with no LibAHTab loaded.
local function createOwn(frame)
  local env = A.env
  local ahf = env.AuctionHouseFrame
  local tabs = ahf.Tabs
  if type(tabs) ~= "table" or #tabs == 0 then return nil, "the Auction House has no tabs yet" end
  for _, name in ipairs({ "PanelTemplates_TabResize", "PanelTemplates_SelectTab", "PanelTemplates_DeselectTab", "hooksecurefunc" }) do
    if type(env[name]) ~= "function" then return nil, "this client has no " .. name end
  end
  if type(ahf.SetDisplayMode) ~= "function" or type(ahf.SetTitle) ~= "function" then
    return nil, "the Auction House frame has no SetDisplayMode or SetTitle"
  end
  local project = env.WOW_PROJECT_ID
  local offset = (project ~= env.WOW_PROJECT_MAINLINE and project ~= env.WOW_PROJECT_CAMELOT) and -14 or 3

  local root = ScanTab.root                       -- one for every try: a try that fails halfway leaves nothing new behind
  if not root then
    root = CreateFrame("Frame", nil, ahf)
    ScanTab.root = root
    root:SetSize(10, 10)
    root:SetPoint("TOPLEFT", tabs[#tabs], "TOPRIGHT")
  end
  local button = CreateFrame("Button", "AuctionHouseToGoScanTabButton", root, "AuctionHouseFrameDisplayModeTabTemplate")
  button:SetText(ScanTab.LABEL)
  env.PanelTemplates_TabResize(button, TAB_PADDING, nil, MIN_TAB_WIDTH)
  button:SetPoint("TOPLEFT", root, "TOPLEFT", offset, 0)
  button:SetHitRectInsets((math.abs(offset) - 3) / 2, (math.abs(offset) - 3) / 2, 0, 0)
  env.PanelTemplates_DeselectTab(button)
  frame:Hide()

  local function select()
    ahf:SetDisplayMode({})
    ahf.displayMode = nil
    for _, other in ipairs(ahf.Tabs) do env.PanelTemplates_DeselectTab(other) end
    env.PanelTemplates_SelectTab(button)
    ahf:SetTitle(ScanTab.HEADER)
    frame:Show()
  end
  button:SetScript("OnClick", select)
  -- the Auction House showing a page of its own: this one steps aside
  env.hooksecurefunc(ahf, "SetDisplayMode", function(_, mode)
    if mode ~= nil and #mode > 0 then
      frame:Hide()
      env.PanelTemplates_DeselectTab(button)
    end
  end)
  return { button = button, select = select }
end

-- One try at adding the tab. Returns "done" | "off" (switched off in the options) | "waiting" (the Auction House, or
-- Auctionator's tabs that this one goes after, are not there yet) | "failed". `final`: the last try, which does not wait
-- for Auctionator's tabs.
function ScanTab.TryInstall(final)
  if tab then return "done" end
  if A.Get("scanTab") == false then return "off" end
  local ahf = A.env.AuctionHouseFrame
  if type(ahf) ~= "table" or type(ahf.GetObjectType) ~= "function" then return "waiting" end     -- not there, or not a frame
  local lib = libAHTab()
  if A.Adapter.Installed() and not final then
    -- Auctionator builds its four tabs as the Auction House opens, the last one being its own: ours goes after them
    if not (lib and lib:DoesIDExist(AUCTIONATOR_LAST_TAB)) then return "waiting" end
  end
  local frame = ScanTab.Build()
  local made, why
  if lib then
    made, why = createWithLib(lib, frame)
  else
    local ok, result, reason = pcall(createOwn, frame)          -- (this runs from a timer: an error here would be shown to the player)
    if ok then made, why = result, reason else made, why = nil, tostring(result) end
  end
  if not made then
    ScanTab.problem = why
    return final and "failed" or "waiting"
  end
  ScanTab.problem = nil
  tab = made
  ScanTab.Refresh()
  return "done"
end

-- The Auction House has opened: put the tab there if it is not already, trying again for a few seconds while the Auction
-- House or Auctionator is still setting up.
function ScanTab.OnOpened()
  generation = generation + 1
  local mine = generation
  if tab or A.Get("scanTab") == false then
    ScanTab.SyncVisible()
    return
  end
  local function attempt(n)
    if mine ~= generation or tab then return end
    local result = ScanTab.TryInstall(n >= ScanTab.ATTEMPTS)
    if result == "waiting" and n < ScanTab.ATTEMPTS then A.After(ScanTab.RETRY, function() attempt(n + 1) end) end
  end
  A.After(ScanTab.DELAY, function() attempt(1) end)
end

function ScanTab.Installed() return tab ~= nil end

-- The tab's button follows the option: hidden when it is switched off, there again when it is switched on.
function ScanTab.SyncVisible()
  if tab and tab.button then tab.button:SetShown(A.Get("scanTab") ~= false) end
end

-- ---------------------------------------------------------------------------
-- What the tab shows
-- ---------------------------------------------------------------------------
local INTERVALS = { { value = 15, label = "15 minutes" }, { value = 30, label = "30 minutes" }, { value = 60, label = "1 hour" },
  { value = 180, label = "3 hours" } }
local METHODS = { { value = "browse", label = "Browse" }, { value = "full", label = "Full list" } }
local KEEP = { { value = 7, label = "7 days" }, { value = 14, label = "14 days" }, { value = 21, label = "21 days" },
  { value = 30, label = "30 days" } }

local function section(parent, y, text)
  local fs = Theme.Text(parent, "goldSmall", "LEFT")
  fs:SetPoint("TOPLEFT", parent, "TOPLEFT", PAD, y)
  fs:SetText(text)
  local rule = parent:CreateTexture(nil, "BORDER")
  rule:SetPoint("TOPLEFT", parent, "TOPLEFT", PAD, y - 16)
  rule:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -PAD, y - 16)
  rule:SetHeight(1)
  Theme.SetColor(rule, C.borderDim)
  return y - 24
end

local KIND = { ahtg = "Auction House To Go", kept = "Auction House To Go (saved copy)", zygor = "Zygor Guides", data = "newest price data", full = "full scan",
  browse = "browse scan" }
local FRESH = { fresh = "good", ok = "bright", stale = "amber", old = "bad" }

local function clock(seconds)
  seconds = math.max(0, math.ceil(seconds))
  return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function duration(seconds)
  seconds = math.floor(seconds or 0)
  if seconds < 60 then return seconds .. (seconds == 1 and " second" or " seconds") end
  return math.floor(seconds / 60) .. " min " .. seconds % 60 .. " s"
end

local function onScan()
  -- a scan that ended is over: if Auctionator now turns the request down and fires nothing, the page must not go on showing the end
  -- of the last one, or the "did not start" message would never come
  A.AutoScan.Acknowledge()
  local result, left = A.AutoScan.ScanNow()
  if result == "started" then
    ScanTab.SetHint(nil)                      -- the progress shows in the bar
    if A.AutoScan.Backend() ~= "own" then
      if A.AutoScan.listening then
        -- Auctionator says it has started by firing an event; if none comes, it turned the request down (its full scan can run
        -- once every 15 minutes) and said so in chat
        A.After(ScanTab.SILENCE, function()
          if A.AutoScan.Progress().state == "idle" then
            ScanTab.SetHint("Auctionator did not start a scan. It says why in chat: its full scan can run once every 15 minutes.")
            ScanTab.Refresh()
          end
        end)
      else
        ScanTab.SetHint("Asked Auctionator to scan. Its progress, or when it can scan next, shows on its tabs and in chat.")
      end
    end
  else
    ScanTab.SetHint(A.AutoScan.Explain(result, left))
  end
  ScanTab.Refresh()
end

local hint                  -- { text, expires }: a message that stays under the Scan button for a while

-- The bar: where the scan is (target), where the bar has got to (shown, which glides toward it a frame at a time, so the bar does not
-- jump with each event), and where the glint is on its way along the filled part.
local barTarget, barShown, glintAt, barState = 0, 0, 0, "idle"
local ACTIVE = { running = true, waiting = true, reading = true, saving = true }     -- the states of a scan that is under way
local BAR_RUNNING = { 0.82, 0.62, 0.10, 1 }
local GLINT = { 1, 1, 1, 0.22 }

local function paintBar(f)
  local width = math.max(0, (f.bar:GetWidth() or 0) - 2)
  local w = math.max(1, math.floor(width * barShown))
  f.barFill:SetWidth(w)
  if ACTIVE[barState] and w >= 8 then
    local glow = math.min(48, w)
    local x = 1 + math.floor((w - glow) * glintAt)
    f.barGlow:ClearAllPoints()
    f.barGlow:SetPoint("TOPLEFT", f.bar, "TOPLEFT", x, -1)
    f.barGlow:SetPoint("BOTTOMLEFT", f.bar, "BOTTOMLEFT", x, 1)
    f.barGlow:SetWidth(glow)
    f.barGlow:Show()
  else
    f.barGlow:Hide()
  end
end

-- One frame of the bar (`dt` seconds): it closes on the scan's progress, and the glint moves on. A scan that starts over (the
-- progress is behind the bar) starts from the left at once instead of sliding back.
function ScanTab.Animate(dt)
  local f = ScanTab.frame
  if not f then return end
  if not ACTIVE[barState] and barShown == barTarget then return end    -- nothing to catch up on: Refresh draws the bar, once a second
  dt = tonumber(dt) or 0
  if barTarget < barShown - 0.02 then
    barShown = barTarget
  else
    local gap = barTarget - barShown
    if math.abs(gap) < 0.0005 then barShown = barTarget else barShown = barShown + gap * math.min(1, dt * ScanTab.EASE) end
  end
  glintAt = (glintAt + dt / ScanTab.GLINT_SECONDS) % 1
  paintBar(f)
end

function ScanTab.SetHint(text)
  hint = text and { text = text, expires = now() + ScanTab.HINT_SECONDS } or nil
end

-- The frame with everything on it, made once and parented to the Auction House (it is shown by the tab, not before).
function ScanTab.Build()
  if ScanTab.frame then return ScanTab.frame end
  local ahf = A.env.AuctionHouseFrame
  local f = CreateFrame("Frame", "AuctionHouseToGoScanTab", ahf)
  ScanTab.frame = f
  -- the same room Auctionator's tabs take: under the Auction House's search row, above its bottom edge
  f:SetPoint("TOPLEFT", ahf, "TOPLEFT", 4, -103)
  f:SetPoint("BOTTOMRIGHT", ahf, "BOTTOMRIGHT", -4, 27)
  Theme.Fill(f, C.window)
  Theme.Border(f, C.border, 1)

  -- The page is 408 pixels high in the Auction House (see the anchors above), and 792 wide: everything below is within the top 390.
  f.title = Theme.Text(f, "title", "LEFT")
  f.title:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -14)
  f.title:SetText(ScanTab.HEADER)
  f.mode = Theme.Text(f, "small", "RIGHT")
  f.mode:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, -18)

  f.intro = Theme.Text(f, "dim", "LEFT")
  f.intro:SetWordWrap(true)
  f.intro:SetJustifyV("TOP")
  f.intro:SetHeight(28)
  f.intro:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -40)
  f.intro:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, -40)

  f.scanButton = W.Button(f, "Scan the Auction House", onScan, { width = 240, height = 30 })
  f.scanButton:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -74)
  f.stopButton = W.Button(f, "Stop", function() A.Scanner.Cancel() end, { width = 60, height = 30 })
  f.stopButton:SetPoint("LEFT", f.scanButton, "RIGHT", 6, 0)
  f.status = Theme.Text(f, "normal", "LEFT")
  f.status:SetPoint("LEFT", f.stopButton, "RIGHT", 12, 0)
  f.status:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)

  f.bar = CreateFrame("Frame", nil, f)
  f.bar:SetHeight(18)
  f.bar:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -108)
  f.bar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, -108)
  Theme.Fill(f.bar, C.track)
  Theme.Border(f.bar, C.borderDim, 1)
  f.barFill = f.bar:CreateTexture(nil, "ARTWORK")
  f.barFill:SetPoint("TOPLEFT", f.bar, "TOPLEFT", 1, -1)
  f.barFill:SetPoint("BOTTOMLEFT", f.bar, "BOTTOMLEFT", 1, 1)
  f.barFill:SetWidth(1)
  Theme.SetColor(f.barFill, BAR_RUNNING)
  f.barGlow = f.bar:CreateTexture(nil, "ARTWORK", nil, 1)  -- a lighter band (over the fill, whichever was made first) that sweeps along the filled part while a scan runs
  Theme.SetColor(f.barGlow, GLINT)
  f.barGlow:Hide()
  f.barText = Theme.Text(f.bar, "small", "CENTER")        -- the percentage, on the bar
  f.barText:SetPoint("CENTER", f.bar, "CENTER", 0, 0)
  f.barText:SetTextColor(C.bright[1], C.bright[2], C.bright[3], 1)
  f.barText:SetShadowColor(0, 0, 0, 1)
  f.barText:SetShadowOffset(1, -1)
  f.timing = Theme.Text(f, "small", "LEFT")
  f.timing:SetHeight(14)
  f.timing:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -131)
  f.timing:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, -131)

  local y = section(f, -150, "Last scan")
  f.rows, f.rowNames = {}, {}
  for _, def in ipairs({ { "when", "When" }, { "auctions", "Auctions read" }, { "items", "Items priced" }, { "took", "Took" },
    { "history", "Price history" } }) do
    local name = Theme.Text(f, "dim", "LEFT")
    name:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, y)
    name:SetText(def[2])
    local value = Theme.Text(f, "normal", "LEFT")
    value:SetPoint("TOPLEFT", f, "TOPLEFT", PAD + 130, y)
    value:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, y)
    f.rows[def[1]] = value
    f.rowNames[def[1]] = name
    y = y - 16
  end

  y = section(f, y - 6, "Options")
  f.autoCheck = W.Checkbox(f, "Scan automatically when the Auction House opens",
    function() return A.Get("autoScan") ~= false end, function(v) A.Set("autoScan", v) end, { width = 420 })
  f.autoCheck:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, y)
  y = y - 22
  f.remindCheck = W.Checkbox(f, "Ask me to scan when the prices are more than a day old",
    function() return A.Get("scanReminder") == true end, function(v) A.Set("scanReminder", v) end, { width = 420 })
  f.remindCheck:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, y)
  y = y - 26
  f.intervalCycle = W.Cycle(f, "Auto-scan no more than every", INTERVALS, function(v) A.Set("scanInterval", v) end,
    { width = 280, height = 22, plain = true })
  f.intervalCycle:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, y)
  f.keepCycle = W.Cycle(f, "Keep history for", KEEP, function(v) A.Set("scanKeepDays", v) end,
    { width = 190, height = 22, plain = true })
  f.keepCycle:SetPoint("LEFT", f.intervalCycle, "RIGHT", 8, 0)
  f.methodCycle = W.Cycle(f, "Scan method", METHODS, function(v) A.Set("scanMethod", v) end,
    { width = 220, height = 22, plain = true })
  f.methodCycle:SetPoint("LEFT", f.keepCycle, "RIGHT", 8, 0)
  f.ownNote = Theme.Text(f, "dim", "LEFT")
  f.ownNote:SetWordWrap(true)
  f.ownNote:SetJustifyV("TOP")
  f.ownNote:SetHeight(26)
  f.ownNote:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, y)
  f.ownNote:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, y)
  f.ownNote:SetText("Auctionator keeps its own auto-scan interval and price history: set them in its options.")
  y = y - 32

  f.openButton = W.Button(f, "Open Auction House To Go", function() A.UI.Window.Show() end, { width = 200, height = 24 })
  f.openButton:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, y)
  f.optionsButton = W.Button(f, "All options", function() A.UI.Settings.Toggle() end, { width = 110, height = 24 })
  f.optionsButton:SetPoint("LEFT", f.openButton, "RIGHT", 8, 0)

  local elapsed = 0
  f:SetScript("OnUpdate", function(_, dt)
    ScanTab.Animate(dt)
    elapsed = elapsed + dt
    if elapsed >= 1 then
      elapsed = 0
      ScanTab.Refresh()
    end
  end)
  f:SetScript("OnShow", function()
    A.AutoScan.Acknowledge()
    ScanTab.Refresh()
    barShown = barTarget                 -- drawn where the scan is, not grown from nothing
    paintBar(f)
  end)
  f:Hide()
  return f
end

-- Brings every line of the tab up to date with the scan and the saved prices. Cheap: it is called once a second while shown.
function ScanTab.Refresh()
  local f = ScanTab.frame
  if not f or not f:IsShown() then return end         -- (showing the page refreshes it: OnShow)
  local own = A.AutoScan.Backend() == "own"
  local Fmt = A.Format

  f.mode:SetText(own and "Scanning with Auction House To Go" or "Scanning with Auctionator")
  f.intro:SetText(not own and INTRO_AUCTIONATOR or (A.Scanner.Method() == "full" and INTRO_FULL or INTRO_BROWSE))

  -- the button, the status beside it and the bar
  local progress = A.AutoScan.Progress()                 -- (Auctionator's, or this addon's own)
  local busy = A.AutoScan.Busy()
  local can, why, left = not busy, nil, nil
  if own then can, why, left = A.Scanner.CanScan() end
  f.scanButton:SetEnabled(can)
  f.scanButton:SetLabel(busy and "Scanning..." or "Scan the Auction House")
  if hint and hint.expires <= now() then hint = nil end
  local status
  if hint then
    status = hint.text
  elseif progress.state ~= "idle" then
    status = progress.text
  elseif own and why == "unsupported" then
    status = A.AutoScan.Explain("unsupported")
  elseif own then
    status = ""
  else
    status = "Press the button to start Auctionator's scan."
  end
  f.status:SetText(status)
  f.stopButton:SetShown(own and (progress.state == "waiting" or progress.state == "reading"))
  barTarget = math.min(1, math.max(0, tonumber(progress.fraction) or 0))
  barState = progress.state
  local percent = ""
  if progress.state == "failed" then
    percent = "Failed"
  elseif progress.state ~= "idle" then
    percent = math.floor(barTarget * 100 + 1e-6) .. "%"
  end
  f.barText:SetText(percent)
  Theme.SetColor(f.barFill, progress.state == "done" and C.good or progress.state == "failed" and C.bad or BAR_RUNNING)
  paintBar(f)
  if own then
    local text
    if why == "cooldown" then
      text = "The game allows the next full scan in " .. clock(left) .. "."
    elseif can then
      text = "Ready to scan."
    end
    f.timing:SetText(text or "")
  else
    f.timing:SetText("")
  end

  -- how the last scan went
  local last = A.Controller.LastScan()
  local rows = f.rows
  if last.time then
    local age = math.max(0, now() - last.time)
    rows.when:SetText(Theme.Colorize(Fmt.Ago(age), Theme.hex[FRESH[Fmt.Freshness(age)]])
      .. " ago  (" .. Fmt.DateTime(last.time) .. (last.kind and (", " .. (KIND[last.kind] or last.kind)) or "") .. ")")
  else
    rows.when:SetText(Theme.Colorize("No scan recorded yet", Theme.hex.amber))
  end
  f.rowNames.auctions:SetText(own and A.Scanner.Method() == "browse" and "Units listed" or "Auctions read")   -- (a browse result is an item and its quantity)
  local run = own and A.ScanStore.Summary() or nil
  rows.auctions:SetText(run and run.auctions and Fmt.Count(run.auctions) or Theme.Colorize("—", Theme.hex.dim))
  rows.items:SetText(Fmt.Count(A.Controller.pricedCount or 0) .. " on " .. tostring(A.Controller.Realm() or "this realm"))
  rows.took:SetText(run and run.seconds and duration(run.seconds) or Theme.Colorize("—", Theme.hex.dim))
  rows.history:SetText(A.Adapter.HistoryDays() .. " days")

  -- the options only Auction House To Go's own scanner has
  f.intervalCycle:SetShown(own)
  f.keepCycle:SetShown(own)
  f.methodCycle:SetShown(own)
  f.ownNote:SetShown(not own)
  f.intervalCycle:SetValue(A.Get("scanInterval"))
  f.keepCycle:SetValue(A.Get("scanKeepDays"))
  f.methodCycle:SetValue(A.Scanner.Method())
  f.autoCheck:Refresh()
  f.remindCheck:Refresh()
end

-- ---------------------------------------------------------------------------
-- Start
-- ---------------------------------------------------------------------------
function ScanTab.Start()
  A.RegisterEvent("AUCTION_HOUSE_SHOW", function() ScanTab.OnOpened() end)
  -- the newer way the game announces it; also what Auctionator itself listens to
  A.RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(_, paneType)
    local enum = A.env.Enum
    local kinds = enum and enum.PlayerInteractionType
    if kinds and paneType ~= nil and paneType == kinds.Auctioneer then ScanTab.OnOpened() end
  end)
  for _, event in ipairs({ "SCAN_STATE", "DATA_UPDATED", "SETTINGS_CHANGED" }) do
    A.Bus.On(event, function(key, value)
      if event == "SETTINGS_CHANGED" then
        ScanTab.SyncVisible()
        -- switched on while the Auction House is open: make the tab now, not at the next opening
        if key == "scanTab" and value ~= false and not tab then
          local ahf = A.env.AuctionHouseFrame
          if type(ahf) == "table" and type(ahf.IsShown) == "function" and ahf:IsShown() then ScanTab.OnOpened() end
        end
      end
      ScanTab.Refresh()
    end)
  end
end

-- Lines for /ahtg debug.
function ScanTab.DebugLines()
  if A.Get("scanTab") == false then return { "Auction House tab: switched off in the options" } end
  if tab then
    return { "Auction House tab: ok (" .. (libAHTab() and "made with LibAHTab" or "made by this addon") .. ")" }
  end
  return { "Auction House tab: not made yet" .. (ScanTab.problem and (" (" .. ScanTab.problem .. ")") or
    " (it is made when the Auction House opens)") }
end
