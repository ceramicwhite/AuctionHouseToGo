#!/usr/bin/env bash
# Brings this branch's files to the addon's new name (Auction House To Go), by the same rules master was renamed with.
#
# This branch was made before the rename. To land it on master later:
#   1. On this branch: scripts/rename-to-new-name.sh, run the tests, commit.
#   2. git merge master. Both sides made the same renames, so only real differences are left to resolve.
#   3. The website writes the seed file and still names it with the old global and folder. Change both together before
#      this ships: the website's src/lib/seed/build.ts must write AHTG_SEED and say AuctionHouseToGoSeed, or the nightly
#      job's check refuses every seed. The job stops with the last good files in place, so a mismatch is safe, only idle.
#   4. The seed-data release holds zips under the old file names. Delete them once the new ones are published.
#
# Names: AuctionatorAlmanac -> AuctionHouseToGo, ALMANAC_DB/ALMANAC_SEED -> AHTG_DB/AHTG_SEED, /almanac and /alm ->
# /ahtg and /auctionhousetogo, "Auctionator Almanac" -> "Auction House To Go". Another project's folder name,
# AuctionatorAlmanacWeb, is left alone.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

rules="$(mktemp)"
trap 'rm -f "$rules"' EXIT
cat > "$rules" <<'PERL'
s/AuctionatorAlmanacWeb/\x01WEB\x01/g;
s/AuctionatorAlmanacSeed/AuctionHouseToGoSeed/g;
s/AuctionatorAlmanac/AuctionHouseToGo/g;
s/AUCTIONATORALMANAC/AUCTIONHOUSETOGO/g;
s/auctionator-almanac/auction-house-to-go/g;
s/almanac-logo/auction-house-to-go-logo/g;
s/ALMANAC_DB/AHTG_DB/g;
s/ALMANAC_SEED/AHTG_SEED/g;
s/ALMANAC_TOGGLE/AHTG_TOGGLE/g;
s/SLASH_ALMANAC(\d)/SLASH_AHTG$1/g;
s/SlashCmdList\["ALMANAC"\]/SlashCmdList["AHTG"]/g;
s/SlashCmdList\.ALMANAC/SlashCmdList.AHTG/g;
s{"/alm"}{"/auctionhousetogo"}g;
s{`/alm`}{`/auctionhousetogo`}g;
s{(?<![:/])/almanac\b}{/ahtg}g;                  # not the user in a URL like postgres://almanac:...@host/almanac_test
s/Auctionator Almanac/Auction House To Go/g;
s/the Almanac website/the website/g;
s/an Almanac website/a website/g;
s/Almanac website/website/g;
s/Almanac/Auction House To Go/g;
s/the 2 searches almanac/the 2 searches auction house to go/g;
s/\x01WEB\x01/AuctionatorAlmanacWeb/g;
PERL

files=()
while IFS= read -r f; do
  [ "$f" = "scripts/rename-to-new-name.sh" ] && continue
  if grep -Iq . "$f" 2>/dev/null && grep -qi almanac "$f"; then files+=("$f"); fi
done < <(git ls-files)
perl -pi "$rules" "${files[@]}"

[ -d AuctionatorAlmanac ] && git mv AuctionatorAlmanac AuctionHouseToGo
[ -f AuctionHouseToGo/AuctionatorAlmanac.toc ] && git mv AuctionHouseToGo/AuctionatorAlmanac.toc AuctionHouseToGo/AuctionHouseToGo.toc
for f in branding/almanac-logo*; do [ -e "$f" ] && git mv "$f" "${f/almanac-logo/auction-house-to-go-logo}"; done
for f in docs/superpowers/*/*auctionator-almanac*; do [ -e "$f" ] && git mv "$f" "${f/auctionator-almanac/auction-house-to-go}"; done
sed -i.bak 's/function() A.UI.Window.Show() end, { width = 130, height = 24 })/function() A.UI.Window.Show() end, { width = 200, height = 24 })/' AuctionHouseToGo/UI/Settings.lua
rm -f AuctionHouseToGo/UI/Settings.lua.bak

echo "left over, other than the other project's folder name:"
git grep -n -i almanac | sed -E -e 's/AuctionatorAlmanacWeb//g' -e 's/almanac:almanac@//g' -e 's/almanac_(test|dev)//g' | grep -i almanac || echo "  nothing"
