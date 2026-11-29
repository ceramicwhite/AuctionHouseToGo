# The saved file: what the addon writes and the website reads

The addon and the Almanac website are two repositories with one thing in common: the player's saved file. This page is the contract between them. **The addon writes it, so the addon repository owns this page.** The website's half (what it accepts, what it does when it does not) is `docs/addon-contract.md` in the website repository (checked out beside this one as `../AuctionatorAlmanacWeb`).

If you are a session working on either repository and you are about to change anything described here, read "Changing it" first.

## What travels

A player uploads one file, as it is, from `WTF\Account\<account>\SavedVariables\AuctionatorAlmanac.lua`. It holds one global, `ALMANAC_DB`, written by the game in its usual saved-variables shape. The website never runs the Lua: it reads the file with its own table parser, so only plain data counts (strings, numbers, booleans, tables).

| Key in `ALMANAC_DB` | What it is | Written by | Used by the website for |
|---|---|---|---|
| `export` | The prices block, below | `AuctionatorAlmanac/Core/Export.lua` (at logout and `/reload`) | The market: price history per item |
| `items` | Item facts the game told us, one positional row per item: name, quality, icon, class, subclass, inventory type, vendor price, minimum level, item level | `Data/Items.lua` | Names, types and levels on item pages and lists |
| `ledger.entries` | Sales, purchases, postings, expiries and cancellations | `Tracker/Ledger.lua` | The uploader's own sales and activity |
| `chars`, `guilds`, `warband` | Where the player's items are, by place, with the time each place was last seen | `Tracker/Inventory.lua` | Inventory and "where do I keep it" |
| `history.items`, `history.watched` | Almanac's own long-term daily copies of prices, and the watch list | `Tracker/History.lua` | Fills days the export no longer has; the watchlist |
| `zygor` | Almanac's own copy of the optional Zygor Guides addon's last Auction House scan: per faction and realm, one packed price list per item (the same text as `export.market`), up to 21 days. Weapons and armor are never in it | `Data/Zygor.lua` | Nothing: the website ignores it. Its prices reach the website through `export.market`, merged with Auctionator's. About 3 MB for 7,000 items, in the saved file on top of `export` |
| `discovery.first`, `discovery.floor` | The day each item was first seen, and the earliest day that can be trusted | `Data/Discovery.lua` | "New finds" |

Everything else in `ALMANAC_DB` (settings, search history, UI state) is the addon's own business. It may change freely. The website ignores keys it does not know.

## The prices block, `ALMANAC_DB.export`

```lua
ALMANAC_DB.export = {
  format = 1,                    -- integer; see "Versions"
  generatedAt = <unix seconds>,
  addon = "1.4.0",               -- informational
  realm = "...",
  faction = "Horde" | "Alliance" | nil,
  character = "Name-Realm",
  house = nil,                   -- reserved: "faction" | "neutral"
  today = <Auctionator day>,
  market = { ["19019"] = "last|day,low,high,qty;day,low,high,qty", ["g:123:200"] = "..." },
}
```

- **Price list**: one string per item, `last|day,low,high,qty;...`, days ascending. Prices are whole copper. `qty` may be empty. A day is Auctionator's day number, which counts days from 2020-01-01. One string and not nested tables is deliberate: the file is far smaller and loads fast in the game.
- **Keys** are Auctionator's: `"123"` (plain item), `"g:123:200"` (gear at item level 200), `"gr:123:suffix"` (legacy suffix gear). Any other key is rejected by the site.
- **Bounds the site enforces**: item id 1 to 99,999,999; price up to 100,000,000,000 copper; quantity up to 10,000,000; day 0 to 7305; `low <= high`; days ascending. A row outside them is dropped and counted, and never stored.
- **Market naming**: WoW: Forever has no realms to pick from, so the website groups uploads by `realm` (the ruleset, such as "PvP") and `faction`.
- **Where a price comes from is not recorded.** Almanac reads Auctionator's saved prices and, when the optional Zygor Guides addon is installed, the Auction House scan it saves (`Data/Zygor.lua`), merged day by day with Auctionator's the way two scans on one day merge in Auctionator itself (lowest low, highest high, larger quantity). Items only Zygor has seen are written under plain keys (`"123"`). Zygor stores no item level or suffix, so weapons and armor are never taken from it. All of it is the uploader's own scan, in the same `format = 1`; the website needs nothing new and cannot tell the sources apart.
- A file from before addon 1.3.0 has no `export`. The website still takes the rest of it (sales, inventory, watch list) and stores no prices.

The code is the final word on field shapes. The addon side is `AuctionatorAlmanac/Core/Export.lua` and the modules in the table. The website side is `src/lib/export/` (`normalize.ts`, `pack.ts`, `types.ts`) in the website repository.

## Versions

- `format` is an integer and the website **refuses any value it does not know**, with the message "This file has export format N, which this site does not understand yet." So bumping `format` makes every upload from the new addon fail until the website has been deployed with support for it. Do not bump it for a change that only adds.
- **Adding** a key or a section is not a format change: the website ignores what it does not know, and an old addon simply does not write it. Add to the addon first, release it, then teach the website to read it.
- **Never** rename, remove or change the meaning of a key the website reads without a format bump. Players keep old addon versions for months, so the website reads every addon version still in the wild. Old files keep arriving.
- Do not rely on `addon` for logic. It is recorded, and the website's README states the oldest addon whose files carry prices (1.3.0).

## Changing it

1. **Additive change** (a new field or section): change the addon, add or extend the test in `tests/test_export.lua` (or the module's own test), and regenerate the website's fixtures (below). Then the website can read the new field in its own repository, in its own session, with its own tests. Neither side waits for the other to merge.
2. **Breaking change** (`format` goes up, or a key the website reads changes meaning): the website goes first. Deploy a website that accepts both the old and the new format, confirm it is live, and only then release the addon that writes the new one. Drop the old format on the website only when nobody still uploads it. Say so in the website's contract page when you do.
3. **Tell the other repository's session.** Either send it a message (sessions on one machine can message each other by name) or open an issue labelled `cross-repo` in the repository that has to react. A message is gone when the session ends; an issue is not.
4. **Update this page and the website's `docs/addon-contract.md`** in the same piece of work.

## Regenerating the website's fixtures

The website's tests read saved files that the addon's own test harness writes, so the two cannot quietly drift apart. From this repository's root:

```sh
lua scripts/make-fixture.lua ../AuctionatorAlmanacWeb/tests/fixtures
```

It boots the real addon with a generated market, records sales, purchases, inventory and a watch list through the addon's own modules, lets it write its export block, and writes `AuctionatorAlmanac.lua` and `AuctionatorAlmanac.small.lua` (with `.meta.json` files holding the counts). The output is seeded and reproducible. Then run the website's tests (`npx vitest run tests/export tests/ingest tests/upload`). A failure there means the change was not additive.

## The Top 500 list goes the other way

The addon's Top 500 page shows the same items as the website's. The list lives in the website (`src/lib/top/data.ts`, with the notes in `src/lib/top/notes.ts`) and the addon carries a copy, `AuctionatorAlmanac/Data/Top500.lua`, written from it by:

```sh
lua scripts/make-top500.lua ../AuctionatorAlmanacWeb
```

The script reads only those two files and stops on any line it cannot read. When the website changes its list, run it here, run the tests, and release the addon; until then the addon shows the old list, which harms nothing. If the website changes how those files are written, change the script with it. Prices never travel this way: the addon prices the list from its own scans.

## The seed goes the other way

A new player has no price history, so the addon can start them with prices from the website: a recent slice of other players' uploads for the player's realm and faction. The website writes the file and the addon reads it, so this page owns the format (like the Top 500 list above, and unlike the saved file). The website's half is `docs/addon-contract.md` in its repository.

**Delivery.** The addon's own zip does not carry any. A scheduled workflow in this repository (`.github/workflows/seed.yml`) asks the website for each market's seed every day, checks each with `scripts/check-seed.lua` (which runs the addon's own `Data/Seed.lua` and the export's `Unpack` over every price text), wraps it with `scripts/package-seed.sh` in a load-on-demand folder, and uploads the zips whose data changed to a rolling pre-release called `seed-data`. A player installs the zip for their realm and faction next to the addon. The website's address and token are repository secrets, never in a committed file.

**The folder.** `AuctionatorAlmanacSeed/` holds `AuctionatorAlmanacSeed.toc` (the addon's `## Interface` line, `## LoadOnDemand: 1`, `## Dependencies: AuctionatorAlmanac`) and `Seed.lua`.

**The file.** `Seed.lua` sets one global:

```lua
ALMANAC_SEED = {
  format = 1,
  generatedAt = <unix seconds>,   -- when the newest of its prices was seen: the time the uploader's addon wrote the file that held them
  realm = "PvP", faction = "Horde" | "Alliance",   -- the market's name (below), not Auctionator's raw realm name
  today = <Auctionator day of the newest price in it>,
  market = { ["19019"] = "last|day,low,high,qty;day,low,high,qty", ... },
  items = { [19019] = { name, quality, icon, class, subclass, invType, vendorPrice, minLevel, itemLevel }, ... },
}
```

- Price texts are the export's own (`last|day,low,high,qty;...`, days ascending, the same bounds), plain item keys only (no `g:` or `gr:`), at most 21 days. `items` rows have the layout of `ALMANAC_DB.items`; `icon` is `nil` (the website does not have it).
- `realm` is the market's **name**, the way the website names it: by its ruleset (PvE, PvP, RP, RP-PvP, Hardcore, Normal). Auctionator's raw realm name is "<ruleset> <faction>" on the current client ("PvP Horde", "HC Alliance") and ends with the ruleset on older ones ("CAMWOW US2 Realm 6 PvP"). The addon applies the website's rule to the player's raw name before comparing (`Seed.MarketName`, whole words, any case: strip a trailing Horde, Alliance or Neutral, then the first of RP-PvP, PvP, PvE, RP, HC (Hardcore), Normal found; a name with no ruleset keeps its name). The website's side is `src/lib/ruleset.ts`; both have tests for the same names, and the two must change together.
- Nothing about who uploaded, and nothing from a player's ledger, inventory or watch list.
- The file must be **data only**: it runs unsandboxed in the player's game. The job's check runs it with no globals (a read or write of any global but `ALMANAC_SEED` fails), under an instruction limit, and refuses a table that holds a function or loops. It also refuses more than 30,000 items, since Lua 5.1 (the game's) stops a file with more than 262,143 constants in one chunk.
- Item names are other players' text. `Seed.Info` removes pipes (colour and link codes) and control characters and cuts a name to 120 characters.
- An unknown `format`, a seed for another market or faction, one with a market key that is not a plain item, or one more than 30 days old is refused whole by `Seed.Validate`. Old is counted by the time the file's newest price was seen *and* by the day of that price (`today`), whichever is greater: a file made yesterday from a quiet market can hold month-old prices. Past 14 days the seed still loads, shown with its age. A damaged price text costs only its item.

**What the addon does with it** (`Data/Seed.lua`, shown through `Data/Adapter.lua`'s `DisplayKeys` and `DisplaySeries` only):

- It opens the folder at login (`Controller.Reload`, once a session) only while the player has fewer than `Seed.THIN` (2,000) price keys of their own, and only if the option is on. A player with enough data never has the seed in memory.
- The player's own day always stands; the seed adds only days the player has none for; the price shown is from the newest day, the player's own on a tie.
- A summary that used a seed day carries `ownFirstDay` and `ownLastDay` (nil for an item that is all seed). Those, not the seed's days, set the first and last day of the player's data and feed "New finds"; an item that is all seed is never a new find. Watching a seed-priced item saves no price. The tooltip and detail page say when a price is the community's.
- **It never leaves the window.** `Adapter.Keys` and `Adapter.GetSeries` never include the seed, so the export (`export.market`), the long-term history (`History.Snapshot`) and "New finds" (`Discovery.Observe`) are built from the player's own scans only. A summary that used a seed day is marked `seed`, skipped by Discovery, and does not set the newest or oldest day of the player's data. Nothing of the seed is written to `ALMANAC_DB`. A test per path (`tests/test_seed_display.lua`) fails if one of them starts to read it.
- Item names from the seed are shown only until the game answers, and are never saved.

**Changing it.** Adding a field is free on both sides (each ignores what it does not know). A new `format` needs the website to write both until the addon that reads the new one is out; the addon refuses a format it does not know and shows the reason in `/almanac debug`.
