#!/usr/bin/env bash
# Puts the zips scripts/build-seeds.sh made on the rolling release `seed-data` of this repository, replacing only the ones whose
# data changed since the last run:
#   GH_TOKEN=<token> scripts/publish-seeds.sh <dir with built.json and the zips>
# The release is a pre-release so it is never the repository's "Latest" (which is the addon). `seed-index.json` on the release
# remembers what was published last time. A zip is not uploaded when it would shrink an earlier one to under 70% of its items
# (a half-empty database must not replace a good seed), and nothing is ever deleted: a market the site stops listing keeps its
# last file, which the addon ignores once it is 30 days old.
set -euo pipefail

dir="${1:?usage: $0 <dir>}"
tag="seed-data"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

if ! gh release view "$tag" >/dev/null 2>&1; then
  gh release create "$tag" --prerelease --latest=false --title "Community seed (updated daily)" \
    --notes "Starting prices for Auctionator Almanac. Pick the file for your realm and faction." >/dev/null
fi
# What was published last time. No index on the release is a first run; an index that cannot be read is not: carrying on would
# switch the shrink guard off and rewrite the index without the other markets, so the run stops instead.
if gh release view "$tag" --json assets --jq '.assets[].name' | grep -qx 'seed-index.json'; then
  gh release download "$tag" -p seed-index.json -O "$work/prev.json" >/dev/null || { echo "::error::could not read the published seed index; nothing was changed" >&2; exit 1; }
else
  echo '{"files":{}}' > "$work/prev.json"
fi
cp "$work/prev.json" "$work/index.json"

changed=0
while IFS= read -r entry; do
  name="$(jq -r '.name' <<<"$entry")"
  items="$(jq -r '.items' <<<"$entry")"
  sha="$(jq -r '.dataSha' <<<"$entry")"
  prevItems="$(jq -r --arg n "$name" '.files[$n].items // 0' "$work/prev.json")"
  prevSha="$(jq -r --arg n "$name" '.files[$n].dataSha // ""' "$work/prev.json")"
  if [ "$sha" = "$prevSha" ]; then echo "$name: unchanged"; continue; fi
  if [ "$prevItems" -gt 0 ] && [ $((items * 100)) -lt $((prevItems * 70)) ]; then
    echo "::warning::$name: $items items against $prevItems published; not replaced"
    continue
  fi
  gh release upload "$tag" "$dir/$name" --clobber >/dev/null
  jq --arg n "$name" --argjson e "$entry" '.files[$n] = ($e | del(.name))' "$work/index.json" > "$work/next.json" && mv "$work/next.json" "$work/index.json"
  echo "$name: published ($items items)"
  changed=$((changed + 1))
done < <(jq -c '.[]' "$dir/built.json")

if [ "$changed" -gt 0 ]; then
  jq --argjson now "$(date -u +%s)" '.builtAt = $now' "$work/index.json" > "$work/next.json" && mv "$work/next.json" "$work/index.json"
  cp "$work/index.json" "$work/seed-index.json"
  gh release upload "$tag" "$work/seed-index.json" --clobber >/dev/null
  {
    echo "Starting prices for Auctionator Almanac, built from the Almanac website's uploads. Updated daily, when a market's prices changed."
    echo
    echo "Download the zip for your realm and faction, unzip it into \`World of Warcraft/<flavor>/Interface/AddOns\`, and log in. It is opened only while you have few prices of your own, and nothing in it is written to your saved file or your website upload. Needs Auctionator Almanac 1.9.0 or newer."
    echo
    echo "| File | Items | Prices as of |"
    echo "|---|---|---|"
    jq -r '.files | to_entries | sort_by(.key)[] | "| \(.key) | \(.value.items) | \(.value.generatedAt | strftime("%Y-%m-%d")) UTC |"' "$work/index.json"
  } > "$work/notes.md"
  gh release edit "$tag" --notes-file "$work/notes.md" >/dev/null
fi
echo "published $changed file(s)"
