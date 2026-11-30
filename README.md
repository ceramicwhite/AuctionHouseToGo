# Auction House To Go

**Browse Auctionator's prices anywhere in the world.** Search every item Auctionator has priced, see its price history, and see what you sold, bought and own, without standing at the Auction House.

Requires the **Auctionator** addon. Made for **WoW Forever**.

![The Overview page: your Watchlist, the biggest movers and the items priced below their average on the left, and the open item's price history on the right.](docs/screenshots/overview.png)

## What it does

Auctionator only shows its data when you are at the Auction House. Auction House To Go opens a window **anywhere** (in a city, on a flight path, in a dungeon) where you can browse everything from your last scan as if you were standing at the counter. It also keeps the history Auctionator does not: what you sold, what you bought, and where every item you own is kept.

Auction House To Go never changes Auctionator's data. It only reads it.

## Features

### Three pages: Overview, Top 500 and Search
The switch in the middle of the title bar flips between them. **Overview** is the page the window opens on: your Watchlist and the other tables across the whole window. **Top 500** is the list of the items that matter most on the auction house (below). **Search** is the item list with the Auction House's categories. On any page, clicking an item opens its details in a panel on the right, and **Close** gives the room back. Each page remembers the item you had open on it.

### Top 500
The same 500 items as the website's Top 500 page: the gear people raid in, the recipes behind it, and the consumables and reagents everyone burns through. Each is priced from this house's scans, with its kind, price, how many are **At lowest** and **On AH**, the 7-day change, how many you own and how fresh the price is. **Every column header sorts**: click once for the natural order (dearest first for prices, most first for counts), again to reverse it. Search the list, show one kind at a time (consumables, reagents, BoE epics, BoE rares, recipes, pets), and hover an item for what it is and why it is on the list. The list ships with the addon; prices are only ever your own scans.

![The Top 500 page: each item with its kind, price, how many are at the lowest price and on the Auction House, the 7-day change, how many you own and how fresh the price is.](docs/screenshots/top-500.png)

### Watch anything with one click
Every item in every list has a **star** left of its icon. Click it and the item is on your Watchlist (the star fills in); click again to take it off. The Watch button on an item's details does the same.

### Search like you are at the Auction House
- Search by name or item ID. Matches appear as you type.
- **It remembers your searches and completes them for you.** Press Enter in the search box, open a result, or pick one from the **v** menu inside the box, and the search is saved. The menu lists your newest twelve, **merged with the recent searches you made in Auctionator**, so a search from its Shopping tab turns up here too. Typing completes from that list (and from the terms in your Auctionator shopping lists), the way Auctionator's own search box does: the completion is highlighted, so keep typing to ignore it, Backspace to remove it, Enter to accept it, Escape to drop it. Options > *Erase search history* clears what Auction House To Go saved; Auctionator's own list is never touched.
- The same category tree as the Auction House, with empty categories hidden.
- Filter by quality, how recently the price was seen, price range, whether the price moved, and "owned only".
- See how many are **On AH** (listed in the latest scan) and how many of those sit **At lowest** (at the lowest price). A big number at the lowest price means that price will hold; one or two means it is about to move. Auctionator does not save the count at the lowest price, so Auction House To Go counts it while Auctionator saves each scan; until an item's first scan with Auction House To Go it shows "—", and On AH shows Auctionator's count for the day, dimmed.
- Click any column header to sort. Right-click or shift-click an item to link it in chat.

![The Search page: a search for "recipe: great", the category tree on the left, the matching items in the middle, and the Recipe: Great Rage Potion's details and price history on the right.](docs/screenshots/search.png)

### Details for every item
- **Price History:** a graph of the daily lowest price with the day's low-to-high band and the quantity on offer. Hover for exact numbers. Your own sales, purchases and postings appear as markers. Ranges: 7 days, 21 days, 90 days, or everything.
- Lowest price now, average, 7-day change, price range, how many are listed and how many at the lowest price, and vendor price.
- **My Activity:** everything you posted, sold, bought, and had expire or be cancelled for that item, with totals and your net.
- **Where I Own It:** every character and location (bags, bank, mail, equipped, active auctions, guild bank and warband bank), how old each snapshot is, and what the stack is worth at the lowest price.
- **Watch** an item to follow it, and **Link** to put it in chat.

### An overview that does the looking for you
The Overview page shows seven tables, **Watchlist first**. **Click any heading to open that table on its own**, with a search box, filters, and every row. Every column header sorts. The page uses the whole window, so the tables show more: how many are **On AH** and **At lowest** for every item, plus the extra columns that used to need the full list. With an item open beside the page, the least important columns step aside first.

- **Watchlist:** the items you watch, and how they have moved since you added them.
- **Biggest movers (7 days):** items whose lowest price changed the most, with a Confidence score (below).
- **Below their average:** items priced well under their recent average, also with Confidence.
- **New finds:** items Auctionator saw for the first time on the last scan, rarest first. Handy for spotting new rare items as they reach the Auction House.
- **Recent activity:** your sales and purchases with how long ago they happened, and how each price compared with the latest scan: `+10%` means you sold it 10% above the current lowest price. Green means it went your way, whether you sold high or bought low.
- **Your inventory:** what you own across your characters, most valuable first.
- **Shopping lists:** your Auctionator shopping lists with current prices.

### Confidence: telling real moves from noise
A price that jumped is only interesting if the jump is real. Auction House To Go scores every mover from 0 to 100 on:

- **Depth:** how many listings the price rests on. One listing can set any price.
- **Signal:** the move compared with how much that item normally swings in a day.
- **History:** how many days of data it has to compare with.
- **Freshness:** whether the price was seen in the newest scan.
- **Size:** whether the move is worth real money, not a few copper.
- **Sanity:** a tenfold jump overnight is usually one odd listing, not a market.

70 and up is high, 40 to 69 is medium, below that is low. Hover a row to see why. Lists are ranked by size of move times confidence, so a clear +30% in a busy market outranks +900% on a single listing, and you can filter to 40+, 60+ or 80+.

New finds has its own confidence: if most of a whole category looks new at once, it was probably just never scanned before, and the score says so.

### It remembers what Auctionator does not
- **Sales** from your Auction House invoice mail, **purchases** from the Auction House (confirmed by the invoice), and **expired and cancelled** auctions.
- **Postings** imported from Auctionator's own posting history.
- **Inventory** for every character, recorded as you open bags, bank and mail.
- **Long-term price history** up to a year for items you own, trade or watch. Auctionator itself keeps about 21 days.

Sales and purchases from before you installed Auction House To Go cannot be recovered.

### Works with Zygor Guides (optional)
If you also run Zygor Guides (Forever), Auction House To Go reads the Auction House scan Zygor saves and uses it beside Auctionator's. Auctionator is still the one addon you need; without Zygor nothing changes.
- Zygor's prices join the same history. Where both have a day, the lowest price, the highest price and the larger count win. Items only Zygor has seen appear too.
- Zygor keeps one snapshot and no history, so each new scan is copied into the addon's own saved data, and the history builds up one day at a time.
- **At lowest** and **On AH** take their counts from Zygor's scan.
- **Weapons and armor are left out.** Zygor does not save the item level or random suffix that tell two of them apart.
- Turn it off in Options, or erase the copy with `/ahtg reset zygor confirm`. Zygor's own data is only read, never written.

### Comfortable to use
- Resize from the bottom-right corner. Everything inside re-lays-out, and the size and position are remembered.
- Drag the divider beside an item's details to resize them, or hide the list beside them with the button on the divider to give the details the whole window.
- Minimap button, key binding, and optional price and ownership lines on item tooltips (off until you turn them on in Options).
- Starts Auctionator's scan for you when the Auction House opens, so there is no Full Scan button to click. On by default; turn it off in Options.
- Saves a copy of Auctionator's prices into its own file when you log out or `/reload`, so you can upload one file to the website. On by default; turn it off in Options.
- Every erase button in Options asks for confirmation and says exactly what will be lost.
- A diagnostics window you can copy from (`/ahtg debug`) shows which game features were found, for bug reports.
- Built to stay smooth with a full realm's worth of prices.

## Getting started
1. Install **Auctionator**, and **Auction House To Go** from the [latest release](https://github.com/ceramicwhite/AuctionHouseToGo/releases/latest): download the zip and unzip it into `World of Warcraft/_forever_/Interface/AddOns`.
2. Visit the Auction House. Auction House To Go asks Auctionator to run its scan for you, no more often than Auctionator's auto-scan interval (15 minutes by default). Prefer to click Full Scan yourself? Turn this off in Options.
3. Type `/ahtg`, click the minimap button, or set a key binding (Options > Key Bindings > AddOns).

Auction House To Go never reads the Auction House itself. It shows your last Auctionator scan, and the strip at the top tells you how old it is. The New finds list needs scans on two different days before it can tell what is new.

## Releasing
Pushing a tag such as `v2.0.0` (the same version as `## Version` in `AuctionHouseToGo.toc`) runs `.github/workflows/release.yml`: it runs the tests, builds the zip with `scripts/package.sh` and publishes a GitHub release with `AuctionHouseToGo-<version>.zip` attached. A tag with a dash in it, such as `v2.1.0-beta.1`, is published as a pre-release. Run the workflow by hand from the Actions tab to get the zip as a build artifact without publishing anything. `.github/workflows/ci.yml` runs the tests on every push to `master` and every pull request.

## Commands
- `/ahtg` opens or closes the window (`/auctionhousetogo` works too)
- `/ahtg search <text>` opens it with a search
- `/ahtg options` opens the options
- `/ahtg refresh` re-reads Auctionator's saved prices
- `/ahtg export` shows what the next save will contain for the website
- `/ahtg debug` opens a report of which game features were found, in a window you can copy from
- `/ahtg reset <ledger|inventory|history|items|discovery|searches|zygor> confirm` erases stored data
- `/ahtg reset window` puts the window back in the middle

## Questions

**Does this replace Auctionator?**
No. Auction House To Go needs Auctionator and shows its data. You still scan, post and buy with Auctionator.

**What is the "website" option?**
When you log out or `/reload`, Auction House To Go copies Auctionator's prices into its own saved file (`WTF\Account\<your account>\SavedVariables\AuctionHouseToGo.lua`) so that one file can be uploaded to a website. Nothing is sent anywhere by the game. The copy makes the file larger; untick "Include prices in the saved file for the website" in Options if you do not use a website.

**A scan started when I opened the Auction House. Why?**
Auction House To Go asked Auctionator to run its normal scan, the same one the Full Scan button runs, and only because one was due. Untick "Scan automatically when the Auction House opens" in Options to stop it. Auction House To Go never changes Auctionator's own settings.

**I scanned on another character. Will Auction House To Go see it?**
Yes, on the same realm or connected realms and the same game account. That character has to log out or reload first, because the game only saves addon data then.

**Why is there no history from before I installed it?**
Auctionator does not record your sales or purchases, so Auction House To Go can only record them from the day it is installed.

**Is my data sent anywhere?**
No. Everything is stored on your computer in the addon's saved variables.

**Something looks wrong or says MISSING.**
The Forever client is still changing. Auction House To Go checks every game feature before using it and quietly does without one that is missing. Type `/ahtg debug` to see which, and paste the report when you report a problem.

## Credits
Auction House To Go reads the prices that [Auctionator](https://www.curseforge.com/wow/addons/auctionator) (by plusmouse and Borjamacare) saves. It is an independent companion addon and is not affiliated with them.
