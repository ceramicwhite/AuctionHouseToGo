#!/usr/bin/env bash
# Fetches every market's seed from the Almanac website, checks each with the addon's own code, and zips the good ones:
#   SEED_URL=<site address> SEED_TOKEN=<token> scripts/build-seeds.sh <out-dir>
# Writes <out-dir>/AuctionatorAlmanacSeed-<realm>-<faction>.zip for each seed that passes, and <out-dir>/built.json describing
# them. A market whose seed cannot be fetched or does not pass is skipped with a warning; the others carry on. Exits non-zero
# when the site cannot be reached at all or nothing passes, so the daily job fails loudly instead of publishing nothing.
# MIN_ITEMS (default 500) is the fewest items a seed may have.
set -euo pipefail

out="${1:?usage: $0 <out-dir>}"
: "${SEED_URL:?SEED_URL is not set}" "${SEED_TOKEN:?SEED_TOKEN is not set}"
min="${MIN_ITEMS:-500}"
root="$(cd "$(dirname "$0")/.." && pwd)"
LUA="${LUA:-$(command -v lua5.4 || command -v lua)}"
base="${SEED_URL%/}"
hash() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
fetch() { curl -fsS --retry 3 --retry-delay 5 --max-time 120 -H "Authorization: Bearer $SEED_TOKEN" "$1" -o "$2"; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$out"
rm -f "$out"/AuctionatorAlmanacSeed-*.zip
echo '[]' > "$out/built.json"

fetch "$base/api/seed/markets" "$work/markets.json" || { echo "::error::could not get the market list from the site" >&2; exit 1; }
jq -e '.markets | type == "array"' "$work/markets.json" >/dev/null || { echo "::error::the market list is not what was expected" >&2; exit 1; }

built=0
while IFS= read -r market; do
  id="$(jq -r '.id' <<<"$market")"
  realm="$(jq -r '.realm' <<<"$market")"
  faction="$(jq -r '.faction' <<<"$market")"
  # What the site says goes into a file name and a URL, so it is checked first: a numeric id, a faction, a realm with something in it.
  if ! [[ "$id" =~ ^[0-9]+$ ]] || { [ "$faction" != "Horde" ] && [ "$faction" != "Alliance" ]; } || [ -z "$realm" ]; then
    echo "::warning::a market entry that is not a market was skipped"
    continue
  fi
  slug="$(printf '%s-%s' "$realm" "$faction" | tr -cs 'A-Za-z0-9' '-' | sed 's/^-//; s/-$//')"
  if [ -e "$out/AuctionatorAlmanacSeed-$slug.zip" ]; then
    echo "::warning::$realm $faction: another market already made $slug; skipped"
    continue
  fi
  file="$work/$id.lua"
  if ! fetch "$base/api/seed?market=$id" "$file"; then
    echo "::warning::$realm $faction: the seed could not be fetched"
    continue
  fi
  if ! result="$("$LUA" "$root/scripts/check-seed.lua" "$file" "$realm" "$faction" "$min" 2>&1)"; then
    echo "::warning::$realm $faction: refused: $result"
    continue
  fi
  items="$(sed -n 's/.*items=\([0-9][0-9]*\).*/\1/p' <<<"$result")"
  generated="$(sed -n 's/.*generatedAt=\([0-9][0-9]*\).*/\1/p' <<<"$result")"
  zip="$out/AuctionatorAlmanacSeed-$slug.zip"
  "$root/scripts/package-seed.sh" "$file" "$realm" "$faction" "$zip" >/dev/null
  jq --arg name "$(basename "$zip")" --arg realm "$realm" --arg faction "$faction" --argjson items "$items" \
     --argjson generated "$generated" --arg dataSha "$(hash "$file")" \
     '. + [{name: $name, realm: $realm, faction: $faction, items: $items, generatedAt: $generated, dataSha: $dataSha}]' \
     "$out/built.json" > "$work/built.json" && mv "$work/built.json" "$out/built.json"
  echo "$realm $faction: $items items"
  built=$((built + 1))
done < <(jq -c '.markets[]' "$work/markets.json")

[ "$built" -gt 0 ] || { echo "::error::no market produced a seed that passed" >&2; exit 1; }
