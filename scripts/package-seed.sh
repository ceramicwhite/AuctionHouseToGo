#!/usr/bin/env bash
# Wraps one seed file in the load-on-demand folder the addon opens, as a zip ready to unzip into Interface/AddOns:
#   scripts/package-seed.sh <Seed.lua> <realm> <faction> <out.zip>
# The folder is AuctionatorAlmanacSeed/ holding AuctionatorAlmanacSeed.toc and Seed.lua. The TOC's Interface line is the
# addon's own, so the seed loads on the same clients.
set -euo pipefail

[ "$#" -eq 4 ] || { echo "usage: $0 <Seed.lua> <realm> <faction> <out.zip>" >&2; exit 2; }
seed="$1"; realm="$2"; faction="$3"; out="$4"
root="$(cd "$(dirname "$0")/.." && pwd)"
toc="$root/AuctionatorAlmanac/AuctionatorAlmanac.toc"
[ -f "$seed" ] || { echo "no such file: $seed" >&2; exit 1; }

interface="$(sed -n 's/^## Interface: *//p' "$toc" | tr -d '\r')"
[ -n "$interface" ] || { echo "the addon's TOC has no Interface line" >&2; exit 1; }
# A text with no line breaks or control characters, so the TOC cannot be bent by a realm name.
clean() { printf '%s' "$1" | tr -d '\000-\037\177'; }
realm="$(clean "$realm")"; faction="$(clean "$faction")"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
dir="$work/AuctionatorAlmanacSeed"
mkdir -p "$dir"
cp "$seed" "$dir/Seed.lua"
cat > "$dir/AuctionatorAlmanacSeed.toc" <<TOC
## Interface: $interface
## Title: Auctionator Almanac Seed ($realm $faction)
## Notes: Starting prices for Auctionator Almanac, from other players' scans. Loaded only while your own data is thin.
## Author: jazzy
## Version: $(date -u +%Y.%m.%d)
## Dependencies: AuctionatorAlmanac
## LoadOnDemand: 1
## X-Realm: $realm
## X-Faction: $faction

Seed.lua
TOC

mkdir -p "$(dirname "$out")"
out="$(cd "$(dirname "$out")" && pwd)/$(basename "$out")"
rm -f "$out"
(cd "$work" && zip -rqX "$out" AuctionatorAlmanacSeed -x '*.DS_Store')
echo "$out"
