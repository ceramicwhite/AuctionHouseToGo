local H = require("harness")
local W = require("seed_world")
local test = H.test

-- scripts/build-seeds.sh and scripts/publish-seeds.sh are the daily job. Here they run against a fake `curl` (which serves files
-- from a folder instead of the website) and a fake `gh` (which keeps a release in a folder), so what they decide is tested
-- without a network or a GitHub account.

local TODAY = math.floor((os.time() - 1577836800) / 86400)      -- Auctionator's day number, as the checks use it

local function quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

local function sh(command)
  local p = io.popen(command .. " 2>&1")
  local out = p:read("*a")
  local ok = p:close()
  return ok == true or ok == 0, out
end

local function tmp()
  local name = os.tmpname()
  os.remove(name)
  os.execute("mkdir -p " .. quote(name))
  return name
end

local function write(path, text)
  os.execute("mkdir -p " .. quote(path:match("^(.*)/[^/]*$")))
  local f = assert(io.open(path, "w"))
  f:write(text)
  f:close()
end

local function read(path)
  local f = io.open(path)
  if not f then return nil end
  local t = f:read("*a")
  f:close()
  return t
end

local function serialize(v)
  if type(v) == "table" then
    local parts = {}
    for k, x in pairs(v) do parts[#parts + 1] = "[" .. serialize(k) .. "]=" .. serialize(x) end
    return "{" .. table.concat(parts, ",") .. "}"
  elseif type(v) == "string" then
    return string.format("%q", v)
  end
  return tostring(v)
end

-- A fake website in <root>/site: markets.json, and one Lua file per market id.
local function site(markets)
  local root = tmp()
  local list = {}
  for i, m in ipairs(markets) do
    local seed = m.seed or W.sample({ generatedAt = os.time() - 3600, today = TODAY, realm = m.realm, faction = m.faction })
    write(root .. "/site/api/seed/" .. i .. ".lua", "ALMANAC_SEED = " .. serialize(seed) .. "\n")
    list[#list + 1] = string.format('{"id":%d,"realm":"%s","faction":"%s","newestDay":1005,"items":3}', i, m.realm, m.faction)
  end
  write(root .. "/site/api/seed/markets.json", '{"markets":[' .. table.concat(list, ",") .. "]}")
  write(root .. "/bin/curl", [[#!/usr/bin/env bash
out=""; url=""; token=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2;;
    -H) token="$2"; shift 2;;
    --retry|--retry-delay|--max-time) shift 2;;
    -*) shift;;
    *) url="$1"; shift;;
  esac
done
[ "$token" = "Authorization: Bearer secret" ] || { echo "no token" >&2; exit 22; }
case "$url" in
  */api/seed/markets) cp "$FAKE_SITE/api/seed/markets.json" "$out";;
  */api/seed\?market=*) id="${url##*market=}"; [ -f "$FAKE_SITE/api/seed/$id.lua" ] || exit 22; cp "$FAKE_SITE/api/seed/$id.lua" "$out";;
  *) exit 22;;
esac
]])
  os.execute("chmod +x " .. quote(root .. "/bin/curl"))
  return root
end

local function build(root, extra)
  return sh(table.concat({
    "PATH=" .. quote(root .. "/bin") .. ":$PATH", "FAKE_SITE=" .. quote(root .. "/site"), "SEED_URL=https://example.invalid",
    "SEED_TOKEN=secret", "MIN_ITEMS=1", extra or "", quote(H.root .. "/scripts/build-seeds.sh"), quote(root .. "/out"),
  }, " "))
end

test("build-seeds zips each market that passes and warns about the one that does not", function()
  local bad = W.sample({ generatedAt = os.time() - 3600, today = TODAY, faction = "Alliance" })
  bad.market["880002"] = "900|1005,900"
  local root = site({ { realm = "TestRealm", faction = "Horde" }, { realm = "TestRealm", faction = "Alliance", seed = bad } })
  local ok, out = build(root)
  H.truthy(ok, out)
  H.truthy(out:find("TestRealm Alliance: refused", 1, true), out)
  local built = read(root .. "/out/built.json")
  H.truthy(built:find("AuctionatorAlmanacSeed-TestRealm-Horde.zip", 1, true), built)
  H.falsy(built:find("Alliance", 1, true), built)
  H.truthy(read(root .. "/out/AuctionatorAlmanacSeed-TestRealm-Horde.zip"))
  H.falsy(read(root .. "/out/AuctionatorAlmanacSeed-TestRealm-Alliance.zip"))
end)

test("build-seeds fails when nothing passes, when the site is wrong, or when the token is missing", function()
  local bad = W.sample({ generatedAt = os.time() - 3600, today = TODAY })
  bad.faction = "Alliance"
  local root = site({ { realm = "TestRealm", faction = "Horde", seed = bad } })
  local ok, out = build(root)
  H.falsy(ok, out)
  H.truthy(out:find("no market produced a seed", 1, true), out)
  ok, out = build(root, "SEED_TOKEN=wrong")
  H.falsy(ok, out)
  H.truthy(out:find("could not get the market list", 1, true), out)
end)

-- A release kept in a folder.
local function fakeGh(root)
  write(root .. "/bin/gh", [[#!/usr/bin/env bash
state="$FAKE_RELEASE"; mkdir -p "$state/assets"
echo "$*" >> "$state/calls.log"
case "$1 $2" in
  "release view")
    [ -f "$state/exists" ] || exit 1
    case "$*" in *--json*) ls "$state/assets" 2>/dev/null;; esac;;
  "release create") touch "$state/exists";;
  "release download")
    out=""; while [ "$#" -gt 0 ]; do [ "$1" = "-O" ] && out="$2"; shift; done
    [ -f "$state/fail-download" ] && exit 1
    [ -f "$state/assets/seed-index.json" ] || exit 1; cp "$state/assets/seed-index.json" "$out";;
  "release upload") shift 3; tag_done=0
    for a in "$@"; do case "$a" in --clobber) ;; *) cp "$a" "$state/assets/$(basename "$a")";; esac; done;;
  "release edit") while [ "$#" -gt 0 ]; do [ "$1" = "--notes-file" ] && cp "$2" "$state/notes.md"; shift; done;;
esac
]])
  os.execute("chmod +x " .. quote(root .. "/bin/gh"))
end

local function publish(root)
  return sh(table.concat({ "PATH=" .. quote(root .. "/bin") .. ":$PATH", "FAKE_RELEASE=" .. quote(root .. "/release"), quote(H.root .. "/scripts/publish-seeds.sh"), quote(root .. "/out") }, " "))
end

test("publish-seeds uploads what is new, skips what has not changed, and lists the files in the notes", function()
  local root = site({ { realm = "TestRealm", faction = "Horde" } })
  H.truthy(build(root))
  fakeGh(root)
  local ok, out = publish(root)
  H.truthy(ok, out)
  H.truthy(out:find("published (3 items)", 1, true), out)
  H.truthy(read(root .. "/release/assets/AuctionatorAlmanacSeed-TestRealm-Horde.zip"))
  local index = read(root .. "/release/assets/seed-index.json")
  H.truthy(index:find("dataSha", 1, true), index)
  H.truthy(read(root .. "/release/notes.md"):find("AuctionatorAlmanacSeed-TestRealm-Horde.zip", 1, true))
  H.truthy(read(root .. "/release/calls.log"):find("--prerelease", 1, true), "created as a pre-release")
  H.truthy(read(root .. "/release/calls.log"):find("--latest=false", 1, true))
  os.remove(root .. "/release/calls.log")
  ok, out = publish(root)                          -- the same data again
  H.truthy(ok, out)
  H.truthy(out:find("unchanged", 1, true), out)
  H.falsy((read(root .. "/release/calls.log") or ""):find("release upload", 1, true), "nothing uploaded")
end)

test("publish-seeds will not replace a good seed with one that has under 70% of its items", function()
  local root = site({ { realm = "TestRealm", faction = "Horde" } })
  H.truthy(build(root))
  fakeGh(root)
  H.truthy(publish(root))
  -- the release remembers 100 items; today's build has 3
  local f = read(root .. "/release/assets/seed-index.json"):gsub('"items":%s*3', '"items": 100'):gsub('"dataSha":%s*"%x+"', '"dataSha": "old"')
  write(root .. "/release/assets/seed-index.json", f)
  local before = read(root .. "/release/assets/AuctionatorAlmanacSeed-TestRealm-Horde.zip")
  local ok, out = publish(root)
  H.truthy(ok, out)
  H.truthy(out:find("not replaced", 1, true), out)
  H.eq(read(root .. "/release/assets/AuctionatorAlmanacSeed-TestRealm-Horde.zip"), before)
end)

test("publish-seeds stops, and changes nothing, when it cannot read the index it published before", function()
  local root = site({ { realm = "TestRealm", faction = "Horde" } })
  H.truthy(build(root))
  fakeGh(root)
  H.truthy(publish(root))
  write(root .. "/release/fail-download", "")
  os.remove(root .. "/release/calls.log")
  local before = read(root .. "/release/assets/seed-index.json")
  local ok, out = publish(root)
  H.falsy(ok, out)
  H.truthy(out:find("could not read the published seed index", 1, true), out)
  H.eq(read(root .. "/release/assets/seed-index.json"), before)
  H.falsy((read(root .. "/release/calls.log") or ""):find("release upload", 1, true), "nothing uploaded")
end)

test("build-seeds skips entries that are not markets, and keeps a realm name with a line break from making a file name with one", function()
  local list = {
    { realm = "Odd\nrealm", faction = "Horde" },
    { realm = "TestRealm", faction = "Alliance" },
  }
  local root = site(list)
  -- the third and fourth entries are made by hand: a non-numeric id and a faction that is not one
  write(root .. "/site/api/seed/markets.json", '{"markets":[{"id":1,"realm":"Odd\\nrealm","faction":"Horde"},{"id":2,"realm":"TestRealm","faction":"Alliance"},{"id":"../x","realm":"R","faction":"Horde"},{"id":4,"realm":"R","faction":"Both"}]}')
  local ok, out = build(root)
  H.truthy(ok, out)
  local _, names = sh("ls " .. quote(root .. "/out"))
  for line in names:gmatch("[^\n]+") do
    if line:find("%.zip$") then H.truthy(line:find("^AuctionatorAlmanacSeed%-[%w%-]+%.zip$"), "a plain file name: " .. line) end
  end
  H.truthy(out:find("not a market was skipped", 1, true), out)
  H.truthy(read(root .. "/out/AuctionatorAlmanacSeed-Odd-realm-Horde.zip"), "the odd realm still gets a plain file name: " .. names)
end)
