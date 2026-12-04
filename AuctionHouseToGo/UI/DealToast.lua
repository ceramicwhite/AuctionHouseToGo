local ADDON, A = ...

-- Telling the player that a scan found new deals. Data/Deals.lua fires DEALS_FOUND, a list of deals (the most profitable first), when
-- the prices were read again after a scan and some of them are worth a message; this puts that up on the screen, in the same kind of
-- message as the price alerts' (UI/AlertToast.lua): the first few deals, a count of the rest, a click on one opens the item on the Deal
-- Finder page and a right click puts the message away. It hangs under the price alerts' message when that is up, and goes by itself. The option "dealAlerts"
-- turns it off, which Data/Deals.lua heeds by not firing DEALS_FOUND at all.
local Fmt = A.Format
local Toast = A.UI.AlertToast
local Deal = {}
A.UI.DealToast = Deal

Deal.NAME = "AuctionHouseToGoDealToast"
Deal.MAX_ROWS = Toast.MAX_ROWS
Deal.DURATION = 15          -- seconds the message stays: there is more to read in it
Deal.WIDTH = Toast.WIDTH

local KIND_NAME = { flip = "Flip", vendor = "Vendor", rare = "Rare" }

-- "Flip: 10g profit on 4 (+36%)": what the deal pays in all, on how many when that is known, and on what is paid.
local function phrase(deal)
  return (KIND_NAME[deal.kind] or "Deal") .. ": " .. Fmt.Money(deal.total, { plain = true }) .. " profit"
    .. (deal.units and (" on " .. Fmt.Count(deal.units)) or "") .. " (" .. Fmt.Percent(deal.margin) .. ")"
end

Toast.Panel(Deal, {
  page = "finder",            -- a click opens the item among the deals
  title = function(count) return count == 1 and "Deal found" or (count .. " deals found") end,
  fill = function(row, deal)
    row.price:SetText(Fmt.Money(deal.price))
    row.phrase:SetText(phrase(deal))
  end,
  place = function(f)
    f:ClearAllPoints()
    local alerts = Toast.frame
    if alerts and alerts:IsShown() then
      f:SetPoint("TOP", alerts, "BOTTOM", 0, -6)
    else
      f:SetPoint("TOP", UIParent, "TOP", 0, -140)
    end
  end,
})

A.Bus.On("DEALS_FOUND", function(list) Deal.Show(list) end)
