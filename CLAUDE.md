# Auction House To Go (the addon)

A World of Warcraft addon for the WoW: Forever client: it browses Auctionator's saved prices (or its own scan's, with no Auctionator installed) from anywhere, remembers your sales and your searches, and writes the file the website ingests. Plain Lua, no libraries. Public repository: `ceramicwhite/AuctionHouseToGo`, branch `master`.

## Layout

- `AuctionHouseToGo/` is the addon (TOC, `Core/`, `Data/`, `Tracker/`, `UI/`, `Media/`). Its `README.md` is the reference that ships in the zip; the CurseForge page is the repository's root `README.md`.
- `Auctionator/` is a reference copy of Auctionator, for reading only. It is git-ignored. Never edit it, and never read Auctionator's saved variables for writing: the addon's adapter (`Data/Adapter.lua`) only reads them.
- `Data/Adapter.lua` is the only file that knows how Auctionator stores prices, and `Data/Zygor.lua` the only one that knows Zygor Guides' saved scan. Zygor is an optional extra source of prices, and so is the addon's own scan (`Data/ScanStore.lua`, made by `Core/Scanner.lua`, shown on the Auction House by `UI/ScanTab.lua`): the Adapter merges every source that has `Keys()`, `Series(key)` and `LastScan()` (`Adapter.Sources()`). **No addon is required**: the TOC lists Auctionator and Zygor under `OptionalDeps`. With Auctionator installed it does the scanning (the tab's button and the auto-scan press its Full Scan, `Core/AutoScan.lua`) and `Core/Scanner.lua` is never used; without it the addon scans by itself and `Adapter.IsReady()` is true at once. Nothing may need Zygor, and a weapon or armor is never taken from it. The own scan has two methods (`scanMethod`): "browse" (the default, Auctionator's own default scan: `SendBrowseQuery`, pages by `RequestMoreBrowseResults`, messages only when `IsThrottledMessageSystemReady`) and "full" (`ReplicateItems`; the Forever client never answered it when it was tried). `Data/Kept.lua` reads the addon's own saved-file market (`AHTG_DB.export`, with its `lastScan`) back as a source when Auctionator is not installed, because a disabled addon's saved data is not loaded: it keeps nothing of its own (a second copy of the market would double the saved file). The scan, the tab and the progress follow Auctionator's own code for this client (LibAHTab, its event bus, its browse scan) and have only been checked against the test stand-ins: say so. Fake-timer tests must not run a browse scan's 5 s watch until the queue is empty: it re-arms itself.
- `UI/AHPanel.lua` is the panel on the right edge of the game's `AuctionHouseFrame` (`ahPanel` option, on by default): a second copy of the window's item view (`Detail.NewView`, each view with its own item), shown for the item picked in the Auction House. It hooks `AuctionHouseFrame:SelectBrowseResult`, `:SetPostItem` and `.AuctionsFrame:SelectItemKey` with `hooksecurefunc` (once each; every hook is guarded) and listens on Auctionator's event bus to the picks it makes itself (`Buying.Events.ShowItemBuy`/`ShowCommodityBuy` for Shopping rows, `Selling.Events.BagItemClicked` for its Selling tab; not `SellSearchStart`, which is also sent on refreshes). Like the tab, it follows the game's own code (Blizzard_AuctionHouseUI) and has only been checked against test stand-ins: say so.
- `Core/AHBags.lua` is the `keepBagsClosed` option (off by default). The game's own `AuctionHouseFrame:OnShow` calls `OpenAllBags(self)`, so the bags open whenever the Auction House does, with or without this addon (Blizzard has no setting for it). With the option on, `hooksecurefunc(_G, "OpenAllBags")` calls `CloseAllBags(AuctionHouseFrame)` afterwards, which the game itself only honours for bags that frame opened (bags the player, the mailbox or a vendor opened stay open). Checked only against test stand-ins: say so.
- `tests/` runs the real addon in a plain Lua harness with a widget stub (`ui_stub.lua`, `boot_ui.lua`). `scripts/` has `package.sh` (the release zip), `make-fixture.lua` (see below), `make-top500.lua` (see below) and `build-media.sh`. `docs/` has specs, plans, research and `screenshots/` (the pictures in the root `README.md`; retake them after a visible UI change, keeping the file names).

## Commands

- `lua tests/run.lua`: all tests. CI uses Lua 5.4. Run them before every commit.
- `scripts/package.sh`: builds `dist/AuctionHouseToGo-<version>.zip`.
- Release: bump `## Version` in `AuctionHouseToGo.toc` (and the `addon = "x.y.z"` comment in `Core/Export.lua`), add a `## x.y.z` entry to `AuctionHouseToGo/CHANGELOG.md` (a test asks for it; it is the changelog CurseForge shows, so it never names the website), commit, then push a tag `vX.Y.Z` that equals it. `.github/workflows/release.yml` runs the tests and publishes the GitHub release. CurseForge's packager, fired by a webhook on the same tag push, builds its own zip from `.pkgmeta` (a tag with `beta` or `alpha` in it is filed as that).

## How we work here

- Write the test first and watch it fail. New UI behaviour goes in the widget stub's terms, so the tests run outside the game.
- Commit messages: `feat:`, `fix:`, `docs:`, `ci:` or `chore:`, then what and why, ending with the co-author trailer the session was given. Do not commit or push unless asked.
- This repository is **public**. Nothing committed here may name the website's domain, hosting accounts, project ids, secrets, or personal paths and emails. Use relative paths such as `../AuctionatorAlmanacWeb`.
- The game cannot be run from here. A change that only a stub has checked is not verified in the client: say so.

## The website next door

The website (`../AuctionatorAlmanacWeb`, a separate private repository, Next.js and Postgres) ingests the file this addon saves. The two share exactly one thing, and it is written down in **`docs/export-contract.md`**. Read it before touching `Core/Export.lua`, the saved-variables layout (`AHTG_DB`), or anything the table in that page lists.

- A change that only **adds** to the file needs no website change first. A change that renames, removes or reinterprets something the website reads, or raises `format`, needs the website deployed first. See "Changing it" in the contract.
- When the saved file changes, regenerate the website's fixtures: `lua scripts/make-fixture.lua ../AuctionatorAlmanacWeb/tests/fixtures`, and run the website's tests. Do not edit the website repository's files from an addon session except those generated fixtures. Its own session owns the rest.
- The Top 500 page's item list is the website's, copied into `Data/Top500.lua` by `lua scripts/make-top500.lua ../AuctionatorAlmanacWeb`. Rerun it when the website's list changes; never edit the copy by hand. See "The Top 500 list goes the other way" in the contract page.
- Tell the website's session when its side must change: a message by session name, or an issue labelled `cross-repo` (durable).

## Several sessions at once

Two sessions on one checkout share one working tree and one git index, and they overwrite each other. So:

- A second session on the addon works in its own worktree and branch: `git worktree add ../AuctionatorHistory-<topic> -b <topic>`. It merges to `master` through git when done.
- Before committing, run `git status`. If you see staged or modified files you did not touch, they belong to another session: do not add them, do not revert them. Commit only your own paths with `git commit -m "..." -- <paths>`. Never `git add -A`, `git commit -a`, `git stash`, `git reset --hard` or `git checkout .` in a checkout another session may be using.
- Facts both repositories' sessions need belong in `docs/export-contract.md` or in an issue, not in one session's memory.
