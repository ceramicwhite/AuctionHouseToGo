# Changelog

## 2.2.0

- **A price history panel beside the Auction House.** Click an item at the Auction House (in the Buy tab's list, in Auctionator's Shopping results, an item you pick to sell, on the game's Sell tab or Auctionator's Selling tab, or one in your Auctions) and a panel opens on the right edge of its window with that item's details, the same as the window's own: the price history graph, lowest price, average, 7-day change, range, how many are listed and how many at the lowest price, your sales and purchases of it, and where you own it. Gear opens on the version you clicked.
- The **x** at the panel's top right closes it, and picking an item opens it again. It is attached to the Auction House (it moves with it, and is put on its left when the screen has no room on the right), and has its own item, so the window's selection is left alone.
- On by default. Options has a box, *Show a price history panel beside the Auction House*, to turn it off. `/ahtg debug` says whether the panel is hooked into the Auction House.
- **Keep my bags closed when the Auction House opens** (Options, off to start with). The game's own Auction House opens all your bags every time it opens, and has no setting for it; with this on, the bags it opened are closed again. Bags you had open yourself, or that the mailbox or a vendor opened, are left alone.

## 2.1.0

- **Auctionator is optional.** With no Auctionator installed, Auction House To Go scans the Auction House itself, keeps the prices (per faction and realm, day by day, up to 7, 14, 21 or 30 days) and shows them everywhere it showed Auctionator's: search, price history, the Overview, the Top 500, your watchlist. It scans the way Auctionator's own scan does, item by item (the "Browse" method, which can be repeated as often as you like), or, if you choose "Full list" on the tab, takes the game's whole list at once (the game allows one of those every 15 minutes, and Auction House To Go tells you how long is left). With Auctionator installed, Auctionator still does the scanning and nothing about your prices changes.
- **An Auction House To Go tab** on the Auction House, to the right of Auctionator's tabs (or after the game's own tabs without Auctionator), with a **Scan the Auction House** button, a progress bar, how long until the next scan is allowed, how the last scan went (when, auctions read, items priced, time taken), and the options that matter there: scan automatically when the Auction House opens, ask when prices are a day old, how often the automatic scan may run, and how many days of price history to keep. With Auctionator, the button starts Auctionator's scan.
- **Scan progress.** The tab's bar glides with the scan, with the percentage on it, green when it is done and red when it failed, and a glint that moves along it while a scan runs. The strip at the top of the window says "Scanning 42%" while any scan runs, so you can watch it without opening the tab. This works for Auctionator's scans too (its full scan and its browse scan, however they were started).
- **Your last scan is remembered.** The copy of the prices Auction House To Go writes to its saved file at logout now carries the time of the scan behind it. With Auctionator disabled (its own saved data is not loaded then), the last scan and the prices come from that copy, not from an older source such as Zygor's, so your market and when it was scanned are still there. This needs "Include a copy of the prices in the saved file" on in Options, which it is by default.
- **The window fades while you move.** On by default: while you are moving, the window becomes see-through so you can see where you are going, and it comes back when you stop. Turn it off in Options, or set how see-through it gets with the new slider (10% to 100% opaque; 40% to start with).
- **Windows are no longer locked to the screen.** Drag the window, the options or the diagnostics window half way off the screen if you like. A window saved a whole screen or more away (after a change of resolution or screen) is put back in the middle, and `/ahtg reset window` does it by hand.
- **Scan reminder.** When the Auction House opens and no scan has started, a window can offer **Scan Now** if the prices are more than a day old. It is off until you turn on "Ask me to scan when the prices are more than a day old" in Options. Before the first scan on a realm, Auction House To Go says in chat and on the Overview that there are no prices yet.
- New commands: `/ahtg scan` scans from chat, and `/ahtg reset scans confirm` erases the prices Auction House To Go saved from its own scans. `/ahtg debug` says whether the scan and the tab were found and why not.
- Options: "Show the Auction House To Go tab on the Auction House", the scan reminder, and the fade with its slider.
- Wording that assumed Auctionator is installed now says what is true without it.

## 2.0.1

- Clearer wording in Settings and in the `/ahtg` help for the saved-file options.

## 2.0.0

- The addon is now called Auction House To Go: the folder is `AuctionHouseToGo`, and the commands are `/ahtg` and `/auctionhousetogo`.
- Everything else works as it did in 1.8.0.
