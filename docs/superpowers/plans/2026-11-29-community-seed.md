# Community seed Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** A new player downloads a small per-market file from a public release, and the addon shows community prices until the player's own scans take over. A daily job keeps the files current.

**Architecture:** The website builds `Seed.lua` per market (new token-protected routes). A scheduled workflow in this repository fetches them, validates each with the addon's own validator, zips each with a TOC into `AuctionatorAlmanacSeed-<realm>-<faction>.zip`, and uploads changed ones to a rolling `seed-data` release. The addon (`Data/Seed.lua`) loads that load-on-demand folder at login only while the player's own data is thin, and exposes it through a display-only path of the Adapter. The persisting paths (export, long-term history, New finds) keep their old inputs.

**Tech stack:** Lua 5.1 addon with a Lua 5.4 test harness; Next.js 16, Prisma 7, Postgres, Vitest on the website; GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-11-29-community-seed-design.md`

## Global Constraints

- The addon repository is public: no website domain, host accounts, project ids, secrets, personal paths or emails in anything committed. The site's address and token are repository secrets.
- Auctionator stays the only required addon. No seed folder, or a bad one, changes nothing.
- `export.format` stays 1. The export, `History.Snapshot` and `Discovery.Observe` never see seed days.
- Seed price strings are the export's text (`last|day,low,high,qty;...`), plain item keys only, at most 21 days, within the export's bounds.
- No schema change on the website, so no migration runs on deploy.
- The site's pushed commits are built on `origin/main` in their own worktree; another session's unpushed commit on the local `main` is not included.
- Commit trailer: `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`.

## Review Focus

- A seed for the other faction or another realm must be refused and freed from memory.
- A seed day must not become a "first seen" day, the Discovery floor, a long-term history day, or an export row.
- A seed whose strings are malformed, out of order, or over the bounds must be refused whole, not partly used.
- A player with at least `THIN` own keys must never trigger `LoadAddOn`.
- A seed older than 30 days is ignored; one older than 14 days is shown with its age.
- A market with fewer than 500 priced items is never offered by the site; the job never uploads an empty or shrunken seed.
- Token comparison on the site is constant time and a missing `SEED_TOKEN` turns the routes off (404), not open.

## Task 1: Seed module (addon)

**Files:** Create `AuctionatorAlmanac/Data/Seed.lua`, `tests/test_seed.lua`, `tests/seed_sample.lua`. Modify `AuctionatorAlmanac/AuctionatorAlmanac.toc` (add `Data\Seed.lua` after `Data\Zygor.lua`), `AuctionatorAlmanac/Core/Init.lua` (setting `seed = true`).

**Interfaces — Produces** (`A.Seed`):
- `Seed.THIN = 2000`, `Seed.FOLDER = "AuctionatorAlmanacSeed"`, `Seed.STALE_DAYS = 14`, `Seed.MAX_AGE_DAYS = 30`
- `Seed.Validate(tbl, realm, faction, today) -> seed|nil, reason` (checks format 1, realm and faction match, table shapes, every price string through `A.Export.Unpack`, days ascending, plain keys only, age)
- `Seed.Load() -> state, reason` where state is `"loaded" | "thin-not" | "off" | "missing" | "refused"`; calls `C_AddOns.LoadAddOn` (or global `LoadAddOn`) once per session in `pcall`; sets global `ALMANAC_SEED` to nil when refused
- `Seed.Active() -> bool`, `Seed.Keys() -> {key...}`, `Seed.Series(key) -> {key, last, days}|nil`, `Seed.Info(id) -> {name, quality, class, sub, invType, sell, minLevel, ilvl}|nil`, `Seed.Meta() -> {generatedAt, today, items, realm, faction}|nil`, `Seed.DebugLines() -> {string...}`
- Consumes: `A.Export.Unpack`, `A.Adapter.OwnKeyCount()` (Task 2), `A.Adapter.Realm()`, `A.Adapter.Today()`, `A.env.UnitFactionGroup`

- [ ] Write `tests/test_seed.lua` first: valid seed loads; wrong faction, wrong realm, bad format, out-of-order days, `low > high`, a price over the bound, a `g:` key, a seed 31 days old are each refused with a reason; a seed 15 days old loads and is flagged stale; with `THIN` or more own keys `LoadAddOn` is never called; setting `seed = false` never loads; a missing folder (`LoadAddOn` returns false) is state `"missing"` and not an error; `ALMANAC_SEED` is nil after a refusal; `Series` returns the same days as the string; `Info` rows map the positional layout.
- [ ] Run `lua tests/run.lua seed`; expect failures for a missing module.
- [ ] Implement `Data/Seed.lua`; run the tests; expect pass.
- [ ] Commit `feat: a Seed module that loads community prices while a player's own data is thin`.

## Task 2: Adapter display path and the leak guards (addon)

**Files:** Modify `AuctionatorAlmanac/Data/Adapter.lua`, `AuctionatorAlmanac/Core/Controller.lua`, `AuctionatorAlmanac/Data/Discovery.lua`, `AuctionatorAlmanac/Core/Main.lua`, `AuctionatorAlmanac/Data/Items.lua`. Test `tests/test_seed.lua` (section "seed never leaves").

**Interfaces:**
- `Adapter.OwnKeyCount() -> number` (Auctionator's plus Zygor's, the same set as `Adapter.Keys()`)
- `Adapter.DisplayKeys()`, `Adapter.DisplaySeries(key)`: `Keys`/`GetSeries` plus the seed; own days stand, seed adds only days the player has none for; `last` from the newest day (own wins a tie); the series carries `seed = <number of seed days used>`
- `Adapter.BuildIndex()` indexes `DisplayKeys()`. `Adapter.Keys()` and `Adapter.GetSeries()` are unchanged.
- `Controller` summaries get `seed = true` when the series used any seed day; `newestDay` and `oldestDay` ignore such summaries; `Discovery.Observe` skips them.
- `Items.Get(id)` falls back to `A.Seed.Info(id)` (not cached, not saved) when the cache has no row.
- `Main.OnLogin` calls `A.Seed.Load()` once Auctionator is ready and before `Controller.Reload()`.

- [ ] Tests first: with a seed loaded, `Export.Build()` equals the export without it; `History.Snapshot` leaves `history.items` unchanged; `Discovery.Observe` leaves `discovery.first` and `floor` unchanged and `Controller.newestDay` is nil for a player whose only prices are the seed; the seed's item appears in `Controller.ids` with `summary.seed`; an own price on the same day wins; a newer seed day moves `last`.
- [ ] Run, expect failures. Implement. Run, expect pass.
- [ ] Mutation check: remove each of the three guards (Export untouched path, History untouched path, `Discovery` skip, `oldestDay` exclusion) and watch its test fail.
- [ ] Commit `feat: show seed prices without letting them reach the export, history or New finds`.

## Task 3: What the player sees (addon)

**Files:** Modify `UI/Status.lua`, `UI/Detail.lua`, `UI/Settings.lua`, `Core/Debug.lua`, `Core/Slash.lua` (nothing to reset; help text only). Test `tests/test_ui_*.lua` additions.

- [ ] Tests first: status strip shows `community seed, <date>` while the newest price is the seed's and not otherwise; the tooltip lists the seed's date and size; the detail page shows the "Prices from the community seed" line only for an item whose series used seed days; the options window has the "Use community prices to start" checkbox, which writes `seed` and says it applies at the next login; `/almanac debug` gains "Seed: ..." lines (found/loaded/refused and why, items, generated date, age).
- [ ] Implement; run all tests; commit `feat: label community prices in the window and report them in /almanac debug`.

## Task 4: Packaging, validation and the daily job (addon)

**Files:** Create `scripts/package-seed.sh`, `scripts/check-seed.lua`, `.github/workflows/seed.yml`, `tests/test_seed_package.lua`.

- `check-seed.lua <Seed.lua> <realm> <faction>`: loads the file in the harness with the real `A.Seed.Validate` and exits non-zero with the reason; prints `items=<n> generatedAt=<t>`.
- `package-seed.sh <Seed.lua> <realm> <faction> <out.zip>`: writes `AuctionatorAlmanacSeed/AuctionatorAlmanacSeed.toc` (Interface line copied from the main TOC, `LoadOnDemand: 1`, `Dependencies: AuctionatorAlmanac`, `Notes` with market and date) and `Seed.lua` into one top-level folder.
- `seed.yml`: `schedule` (daily), `workflow_dispatch` with `dry_run`; secrets `SEED_URL`, `SEED_TOKEN`; list markets, fetch, check each, zip, compare SHA-256 with the asset on release `seed-data`, upload changed with `--clobber`, never upload empty or fewer-than-before; keep-alive step; release created as a pre-release if absent.
- [ ] Test first: the check script accepts `tests/seed_sample.lua` and rejects a damaged copy; the packaged zip has one top-level folder, the TOC fields, and a `Seed.lua` that loads.
- [ ] Implement; run; commit `ci: a daily job that publishes each market's seed to a rolling release`.

## Task 5: Contract, docs, version (addon)

- [ ] `docs/export-contract.md`: section "The seed goes the other way" (format, bounds, who writes it, never travels back). README (the CurseForge page): a short "Starting prices" section. Spec status. Bump `## Version` to 1.9.0 and the `addon =` comment in `Core/Export.lua`; no tag is pushed until the owner says.
- [ ] Run the whole suite; commit `docs: the seed contract, the player-facing README section, version 1.9.0`.

## Task 6: The website builds seeds (private repository, own worktree on `origin/main`)

**Files:** Create `src/lib/seed/build.ts`, `src/lib/seed/auth.ts`, `src/app/api/seed/markets/route.ts`, `src/app/api/seed/route.ts`, `tests/seed/build.test.ts`, `tests/app/seed-routes.test.ts`. Modify `docs/addon-contract.md`, `docs/OPERATIONS.md`, `src/app/upload/page.tsx` (new-player section).

**Interfaces:**
- `luaString(s: string): string` escapes `\`, `"`, newlines, control characters
- `seedMarkets(db): Promise<SeedMarket[]>` for markets with a faction, house not neutral, at least `MIN_ITEMS = 500` priced plain items in the newest 21 days: `{ id, realm, faction, newestDay, items }`
- `buildSeed(db, marketId, now): Promise<ReadableStream<Uint8Array> | null>` streams the file; `seedFileName(m)`
- `seedAuthorized(req): boolean`: `Authorization: Bearer <SEED_TOKEN>`, constant time; `false` when the variable is unset
- `GET /api/seed/markets` -> `{ markets: [...] }`; `GET /api/seed?market=<id>` -> attachment `Seed.lua`; both `404` when `SEED_TOKEN` is unset, `401` on a wrong token, `Cache-Control: no-store`

- [ ] Tests first (Vitest, `TEST_DATABASE_URL=postgres://almanac:almanac@localhost:54329/almanac_test`): output parses with the site's own Lua table parser and every price string passes `unpackSeries`; only plain keys and 21 days; items row layout; no contributor, upload or ledger data in the text (search for the uploader's name); escaping round-trips a name with quotes, backslashes and a newline; markets below 500 items and neutral or faction-less markets are not listed; auth: unset 404, missing 401, wrong 401, right 200; unknown market 404; the response is a stream.
- [ ] Implement; run the targeted tests, then the whole suite, typecheck, lint, build.
- [ ] Commit `feat: build per-market seed files for the daily publishing job`.

## Task 7: Review, fix, push, wire up

- [ ] Whole suites on both sides (addon `lua tests/run.lua`; site tests, `tsc`, lint, build).
- [ ] Code review by a Sonnet 5.5 agent on both diffs; verify each finding against the code; fix the real ones; re-run the gates.
- [ ] Push the addon `master`. Set `SEED_TOKEN` on the website's production environment (the Almanac project only), push the site's `main` from the worktree (fast-forward onto `origin/main`), watch the deploy. Set `SEED_URL` and `SEED_TOKEN` as secrets on the addon repository. Run the job once as a dry run, then once for real, and check the release and one zip.
- [ ] Not done without the owner's word: tagging `v1.9.0`.
