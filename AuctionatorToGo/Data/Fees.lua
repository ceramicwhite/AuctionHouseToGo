local ADDON, A = ...

-- What the Auction House keeps when an auction sells, so that a price can be shown as what it pays. The faction Auction Houses keep
-- 5% of the price; the neutral ones (Booty Bay, Gadgetzan and the like) keep 15%. The game does not say which house a scan came
-- from, so the player says: the `ahCut` setting (Options), 5 to start with. The deposit is not counted: it is given back when
-- the auction sells.
local Fees = {}
A.Fees = Fees

Fees.DEFAULT = 5       -- percent
Fees.CHOICES = { 5, 15 }

-- The cut in whole percent: the player's choice, or 5 for a saved value that is no cut a house has.
function Fees.Percent()
  local pct = A.Get("ahCut")
  for _, choice in ipairs(Fees.CHOICES) do
    if pct == choice then return choice end
  end
  return Fees.DEFAULT
end

-- What a sale at `price` (copper) pays after the cut, rounded down to the copper; nil for what is not a price. Done in whole numbers
-- (price x 95 / 100, not price x 0.95), so a price whose cut is a whole number of copper is not lost to floating point.
function Fees.Net(price)
  if type(price) ~= "number" or price ~= price or price < 0 or price == math.huge then return nil end
  return math.floor(price * (100 - Fees.Percent()) / 100)
end
