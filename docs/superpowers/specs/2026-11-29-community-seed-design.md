# Community seed: a new player starts with prices already in the addon

Status: approved 2026-11-29, including the public seed release. Plan: `docs/superpowers/plans/2026-11-29-community-seed.md`.

## Intent

A player who has just installed the addon has no price history: Auctionator only knows what they have scanned, so Search, Top 500 and the item pages are empty until they have been to the Auction House and scanned. The website holds the prices of many players' scans. The seed puts a recent slice of that into the addon on day one, so the first thing a new player sees is a working addon.

The player's own scans always win, and the seed stops costing anything once they have enough of their own.

## Goals

- A new player downloads one small file for their realm and faction from this project's releases page, unzips it into the AddOns folder, and sees prices for the items the site knows within seconds of the first login. No sign-in.
- The file is rebuilt every day by a scheduled job, so it is never more than about a day behind the site.
- The seed is never in memory for a player who does not need it, and never in the saved file.
- The seed never travels back to the site. The addon's export, its long-term history and its "New finds" memory must contain only what the player's own scans produced.
- The addon works exactly as before with no seed folder, an empty one, or a seed for a different market.

## Non-goals

- No network access from the game (it has none).
- No seed for gear variants (`g:` and `gr:` keys), no sales, purchases, inventory, character names, watch lists or anything about the players who uploaded.
- No change to how the site ingests uploads, and no change to `format = 1` of the export.
- No seed bundled with real data in this repository. The repository is public; the seed files are built by a job and published as release assets, never committed.

## Anti-goals (what would make it a failure even if it works)

- The site's own prices coming back to it as fresh uploads.
- A seed price shown as if the player had scanned it.
- A bigger saved file, or a slower login, for a player who already has data.

## Constraints

- Lua 5.1 in the game; no file access; a file runs only if a TOC lists it. That is why the seed is a separate folder: a file in the main TOC always loads.
- A load-on-demand folder is read from disk only when the addon calls `C_AddOns.LoadAddOn`. That call has **not** been tried in the Forever client; the first build ends with a check in the game (see Verification).
- Memory grows with days of history. Measured on synthetic data, Lua 5.5 (order of magnitude only): 7,462 items at 21 days is 3.6 MB as one packed string per item, 15 MB as nested tables. At 60 days, 9 MB against 42 MB. The seed uses packed strings and carries 21 days.
- The site's host limits a normal response to 4.5 MB; a streamed response is exempt. A 21-day seed is about 3 MB uncompressed, so it fits either way, but the route streams.
- The addon repository is public: nothing committed names the site's domain, hosting accounts, project ids, secrets or personal paths.
- The addon owns the contract page (`docs/export-contract.md`). The site is built in its own session in its own repository.

## Approaches considered

| | What | Trade-off |
|---|---|---|
| A. Seed bundled in the addon zip | One seed per realm and faction inside the release | Stale on release day, the zip grows with every market, and the public repository would publish contributors' aggregated prices. Rejected. |
| B. Copy once into the saved file | On first run, copy the seed into `ALMANAC_DB` | Simple and survives restarts, but about 3 MB stays in the saved file and in memory forever, makes the uploaded file bigger, and puts seed days in the export. It moves the bloat onto new players. Rejected. |
| **C. Load-on-demand folder, loaded while the player's data is thin** | The site builds a fresh seed for each market every day, and a job publishes it as a small download. The player unzips the one for their market. The addon loads the folder each session only while its own data is thin. Nothing is copied into saved data. | New players carry about 3 MB until their own scans cover enough items, then nothing. Needs a guard so the seed cannot leak into three persisting paths. **Chosen** (the user asked me to pick; this is the pick). |
| E. A daily job puts the seed inside the versioned release (the existing release's zip is replaced each day) | Seed bundled in the addon zip, refreshed on a schedule | The zip that was tested and verified changes without a test run; every player downloads every market's seed (a few MB each) with the addon; addon updaters see the same version change daily. Rejected. The refresh job is kept (see "Daily refresh"), but it publishes to a separate rolling release instead. |
| D. Data in the TOC's metadata, packed (what QuestieDB's baked mode does) | Data in `## X-...` lines read with no file I/O | A TOC line is read only to 1,024 characters, so 3 MB would need thousands of lines, and it depends on newer client features. Rejected for this size. |

## Design

### The seed folder (addon repository)

`AuctionatorAlmanacSeed/` beside `AuctionatorAlmanac/`, in the same release zip:

- `AuctionatorAlmanacSeed.toc`: same `## Interface` line as the main addon, `## LoadOnDemand: 1`, `## Dependencies: AuctionatorAlmanac`, lists `Seed.lua`.
- `Seed.lua`: the data, written by the site (below).

The folder is **not** in the addon's own zip. It is delivered as one zip per market, `AuctionatorAlmanacSeed-<realm>-<faction>.zip`, from the rolling release (see "Daily refresh"), so the addon download stays small and unchanged. With no folder, `C_AddOns.LoadAddOn` fails, and the addon takes that as "no seed" and carries on. A test builds the folder from the fixture and checks the TOC and that the file loads in the harness.

### The seed file (written by the site, read by the addon)

```lua
ALMANAC_SEED = {
  format = 1,
  generatedAt = <unix seconds>,
  realm = "...", faction = "Horde" | "Alliance" | nil,
  today = <Auctionator day of the newest price in it>,
  market = { ["19019"] = "last|day,low,high,qty;day,low,high,qty", ... },   -- plain item keys only, at most 21 days, ascending
  items = { [19019] = { name, quality, icon, class, subclass, invType, vendorPrice, minLevel, itemLevel }, ... },   -- same row layout as ALMANAC_DB.items
}
```

The price strings are the export's own text, so the addon's `Export.Unpack` reads them and the site's `src/lib/export/pack.ts` writes them. Bounds are the export's (`docs/export-contract.md`). A seed with an unknown `format`, a malformed table, or rows outside the bounds is ignored whole, and `/almanac debug` says why. Delta and base-36 coding would save about a third (2.4 MB against 3.6 MB at 21 days); not in version 1, and `format` lets it come later.

### Loading (addon, `Data/Seed.lua`, a new isolated module like `Data/Zygor.lua`)

1. After Auctionator's data is ready and the player's faction is known, count the keys Auctionator itself has for this house. If the count is at or above `THIN` (2,000 to start), do nothing: the folder is never loaded.
2. Otherwise call `C_AddOns.LoadAddOn("AuctionatorAlmanacSeed")`, once per session, inside `pcall`.
3. If `ALMANAC_SEED` is a valid table for this realm and faction, keep it as the third price source. If not (empty file, other market, bad format), set the global to `nil` so the memory is freed, and record the reason.
4. A setting "Use community seed prices" (on by default) turns step 2 off.

The rule is stateless: it is re-evaluated at each login, so it needs nothing in the saved file. A player with no saved file has an empty Auctionator database and so loads the seed on the first run, which is the case that started this.

### Where seed prices appear, and where they must not

`Data/Adapter.lua` already has the two choke points, `Keys()` and `GetSeries(key)`. The guard is **safe by default**: they keep returning Auctionator's days plus Zygor's, and take an explicit option to include the seed. Only the display paths opt in: the Controller's list summaries and `UI/TabHistory.lua`.

Three persisting paths must never see seed days, and each gets a test:

1. `Core/Export.lua` (`Export.Build`): the export with a seed loaded is identical to the export without.
2. `Tracker/History.lua` (`History.Snapshot`): the long-term copy is unchanged by a seed.
3. `Data/Discovery.lua` (`Discovery.Observe`, called from `Core/Main.lua` with the Controller's summaries): a summary built from seed days alone carries a `seed` mark and is skipped, so seed days never become a "first seen" day.

Merge rule, different from Zygor's: for a day the player has any data for, the player's data stands as it is (the seed's low and high are not mixed in). The seed supplies only the days the player has none for. The price shown (`last`) is the one from the newest day, whichever source has it; on the same day the player's own wins. (Revised while building: a seed that is a day old should not hide behind a player's ten-day-old price.)

### What the player sees

- The status strip says where prices come from, as it already does for Zygor: `(community seed, Nov 29)` while the newest price comes from the seed, and the seed's date in `/almanac debug`.
- An item whose only data is the seed shows a line on its detail page: "Prices from the community seed, last updated Nov 29. Scan the Auction House to replace them."
- A seed generated more than 14 days ago still loads, with its age shown. Older than 30 days it is ignored.
- Item facts (names, quality, class) in the seed fill the item cache only in memory, and only where the game has not yet answered. They are never written to saved data.

### The site (its own repository, its own session)

Built against this page; the site's session owns the code and its contract page (`docs/addon-contract.md` there).

- `GET /api/seed/markets` lists the markets that have prices: id, realm, faction, newest day. `GET /api/seed?market=<id>` returns `Seed.lua` for one, streamed. Both are behind a credential the daily job holds (the same kind of check the CSV routes use), not open to the web.
- Built from `price_days` (the newest 21 days) and `items` for that market. No contributor, upload or ledger table is read. A market with too little to be worth sending (fewer than 500 priced items to start) is left out of the list.
- A section on the upload page for new players that links to the releases page, says which file to take, and gives the path to unzip into, with the existing find-the-folder help.
- A fixture: `scripts/make-fixture.lua` also writes a seed file in the format above, so both repositories test one shape.

### Daily refresh (this repository, `.github/workflows/seed.yml`)

A scheduled workflow (daily, and runnable by hand) keeps a **rolling release** tagged `seed-data`, marked as a pre-release so it is never the repository's "Latest" and never mistaken for an addon version:

1. Ask the site for the market list. The site's address and credential are repository secrets; the workflow file names neither.
2. For each market, fetch its `Seed.lua`, check it parses and has at least the minimum item count, wrap it with the TOC into `AuctionatorAlmanacSeed-<realm>-<faction>.zip`.
3. Compare each zip's checksum with the asset already on the release, and upload only the ones that changed (`gh release upload --clobber`). The release notes carry the build date.
4. Any failure (site unreachable, empty or bad file, fewer markets than before) keeps the existing assets. An empty seed is never uploaded.

GitHub turns off scheduled workflows in a public repository after 60 days with no repository activity (documented by GitHub). GitHub does not say whether a release upload counts as activity, so the workflow includes a keep-alive step (for example a monthly commit to a status file, or `gh workflow enable` from a second trigger) and the first month's runs are checked.

The addon's README and the site's new-player section link to the same `seed-data` release.

### Order of work

1. This repository: contract section "The seed goes the other way" in `docs/export-contract.md`; `Data/Seed.lua` and its tests (load rule, market match, bad data, option off); the three leak guards with their tests; status strip, detail line and `/almanac debug` lines; release.
2. Tell the site's session (a message, and an issue labelled `cross-repo` so it lasts).
3. Site: the two routes, the new-player section, fixture, tests.
4. This repository: the daily workflow and the `seed-data` release, with the site's address and credential added as repository secrets by you.
5. Check in the game: `/almanac debug` reports the seed folder found, loaded, and for which market, on a character with a thin Auctionator database.

Step 1 needs nothing from the site: with no seed folder the addon behaves as before.

## Verification

- Tests as listed above, run in the headless harness. A test that the seed is never loaded for a player with at least `THIN` own keys (the `LoadAddOn` stub is not called).
- Mutation check: remove each of the three leak guards and watch its test fail.
- Not checkable here: `C_AddOns.LoadAddOn` in the Forever client, and the real memory and load time. The release notes will say the seed path has been checked only in the harness until the game check is done.

## Left to the builder

- The value of `THIN` (2,000 is a start; Top 500 coverage is the thing that matters).
- The exact wording of the labels.
- Whether the seed's own keys should be limited to items with a price in the last seven days, to keep the file smaller.
- Delta coding, if the file turns out too large in practice.

## Calls I made (for you to check)

- Load while thin, not first-run-only: a first-run-only seed would be gone from the second login unless it were copied into saved data, which is the bloat this avoids.
- **Needs your yes:** the seed files are public downloads on a public repository's releases page, with no sign-in. They hold aggregated item prices per realm and faction and nothing about the players who uploaded. If you would rather not publish the prices, the fallback is the same file behind the site's sign-in, without the daily job.
- The refresh is a separate rolling release, not a change to a versioned release or the addon zip (your idea, with that one change).
- Seed days never mix with the player's own for the same day.
- Item facts in the seed stay in memory only.
- 21 days, plain items only, no gear variants.
- No agent reviewed this document; I read it as the builder myself.

## Changes made while building (the plan and this page agree on these)

- The load happens in `Controller.Reload`, once a session, after Auctionator is ready and before the list is built, so every path that builds the list decides it (login, window opened late, a forced reload).
- The seed's price texts are checked one at a time when an item is read, not all at login (that would cost a frame); the daily job checks every text before it publishes, so a published file is whole. A damaged text costs its item only.
- `generatedAt` is when the newest of the seed's prices was seen (the maximum `seen_at` of the window's rows: the time the uploader's addon wrote the file). It depends only on the data, so an unchanged market gives an identical file and the job can tell it needs no upload, and an old file uploaded today does not make old prices look new. (My first version used the market's update time, which every upload moves; the review found it.) The addon also counts the age of the newest price day (`today`), and uses the larger of the two ages.
- The job has no keep-alive step. GitHub does not say whether a release upload counts as repository activity, so the workflow header says what to do if it stops (re-enable it; any addon release or commit restarts the clock).
- The folder is not in the addon's own zip at all (no stub): a missing folder is simply "no seed".
- Version 1.9.0 in the TOC; the tag is the owner's to push.

## Found in review and fixed before release

- **The realm did not match.** The seed carries the website's market name ("PvP"), and Auctionator's raw realm is "PvP Horde". Compared as they were, every seed would have been refused. The addon now applies the website's naming rule (`Seed.MarketName`) before comparing, with tests for the same names on both sides.
- Watching a seed-priced item saved the seed's price into `history.watched`, which the website reads. It now saves none. "New finds" listed seed-only items; it now skips them and uses the player's own first and last days for mixed ones, which also keeps those items counting toward the first and last day of the player's data.
- The job's check ran the file with no sandbox. It now fails on any global read or write, an endless loop, a function in the table, more than 30,000 items, or an item row that is not a row. The job has a 15-minute limit and the checkout does not keep credentials.
- Item names are shown without pipes or control characters, the tooltip says "(community)", the item cache asks the seed once per item, and the daily scripts check the site's market list (numeric id, a real faction, a plain file name, no duplicate name) and stop, changing nothing, when they cannot read the index they published before.
- One seed per realm and faction on the site, whatever houses it keeps apart.
