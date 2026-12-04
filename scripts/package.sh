#!/usr/bin/env bash
# Builds dist/AuctionatorToGo-<version>.zip: two top-level folders, AuctionatorToGo/ (the addon) and AuctionHouseToGo/ (a stub
# with the addon's old name, so the game reads the old saved file once and the addon can carry it over), ready to unzip into
# World of Warcraft\<flavor>\Interface\AddOns on any OS.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
toc="$root/AuctionatorToGo/AuctionatorToGo.toc"
version="$(sed -n 's/^## Version: *//p' "$toc" | tr -d '\r')"
out="$root/dist/AuctionatorToGo-$version.zip"

# Every file the TOC loads must exist, or the addon would load half-built.
missing=0
while IFS= read -r f; do
  p="${f//\\//}"   # the TOC uses WoW-style backslashes
  [ -f "$root/AuctionatorToGo/$p" ] || { echo "TOC lists a missing file: $f" >&2; missing=1; }
done < <(grep -v '^#' "$toc" | grep -v '^[[:space:]]*$' | tr -d '\r')
[ "$missing" = 0 ] || exit 1

# The stub loads no file, and it is released with the addon: the same version.
stub="$root/AuctionHouseToGo/AuctionHouseToGo.toc"
[ -f "$stub" ] || { echo "the stub's TOC is missing: $stub" >&2; exit 1; }
stub_version="$(sed -n 's/^## Version: *//p' "$stub" | tr -d '\r')"
[ "$stub_version" = "$version" ] || { echo "AuctionHouseToGo.toc says Version $stub_version but AuctionatorToGo.toc says $version" >&2; exit 1; }
if grep -v '^#' "$stub" | grep -q '[^[:space:]]'; then echo "the stub's TOC must not list files" >&2; exit 1; fi

mkdir -p "$root/dist"
rm -f "$out"
(cd "$root" && zip -rqX "$out" AuctionatorToGo AuctionHouseToGo -x '*.DS_Store' -x '*luac.out')
echo "$out"
unzip -l "$out" | tail -1
