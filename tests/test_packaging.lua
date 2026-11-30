local H = require("harness")
local test = H.test

-- CurseForge's packager builds the zip from the repository at each tag, following .pkgmeta. This repository keeps the addon in
-- a folder of its own, so .pkgmeta has to say three things: the zip's folder is AuctionHouseToGo, the nested addon folder is
-- moved up into it, and everything else at the repository's root stays out. (The packager skips dotfiles by itself.)

local function readAll(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("a")
  f:close()
  return data
end

-- The little part of YAML .pkgmeta uses here: "key: value", "key:" then "  - item", "key:" then "  sub: value".
local function parsePkgmeta(text)
  local out = { ignore = {}, moves = {}, changelog = {} }
  local section
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    if not line:match("^%s*#") and line:match("%S") then
      local key, value = line:match("^(%S[^:]*):%s*(.-)%s*$")
      if key then
        section = key
        if value ~= "" then out[key] = value end
      elseif section == "ignore" then
        local item = line:match("^%s+%-%s+(.-)%s*$")
        if item then out.ignore[#out.ignore + 1] = item end
      elseif section == "move-folders" then
        local from, to = line:match("^%s+([^:]+):%s*(.-)%s*$")
        if from then out.moves[from] = to end
      elseif section == "manual-changelog" then
        local k, v = line:match("^%s+([^:]+):%s*(.-)%s*$")
        if k then out.changelog[k] = v end
      end
    end
  end
  return out
end

local function pkgmeta()
  local text = readAll(H.root .. "/.pkgmeta")
  H.truthy(text, ".pkgmeta in the repository's root")
  return parsePkgmeta(text)
end

test(".pkgmeta names the zip's folder and moves the nested addon folder up into it", function()
  local meta = pkgmeta()
  H.eq(meta["package-as"], "AuctionHouseToGo")
  H.eq(meta.moves["AuctionHouseToGo/AuctionHouseToGo"], "AuctionHouseToGo")
end)

test(".pkgmeta leaves out everything at the root that is not the addon", function()
  local meta = pkgmeta()
  local ignored = {}
  for _, item in ipairs(meta.ignore) do ignored[item] = true end
  local p = io.popen('cd "' .. H.root .. '" && git ls-files | cut -d/ -f1 | sort -u')
  local missing, seen = {}, 0
  for entry in p:lines() do
    seen = seen + 1
    local isDotfile = entry:sub(1, 1) == "."
    if entry ~= "AuctionHouseToGo" and not isDotfile and not ignored[entry] then missing[#missing + 1] = entry end
  end
  p:close()
  H.truthy(seen > 5, "listed the repository's files")
  H.eq(table.concat(missing, ", "), "", "root entries that would end up in the CurseForge zip")
  H.falsy(ignored["AuctionHouseToGo"], "the addon itself is not ignored")
end)

test("the changelog CurseForge shows is written by hand, and covers this version", function()
  local meta = pkgmeta()
  H.eq(meta.changelog.filename, "AuctionHouseToGo/CHANGELOG.md")
  H.eq(meta.changelog["markup-type"], "markdown")
  local log = readAll(H.root .. "/" .. meta.changelog.filename)
  H.truthy(log, "the changelog file")
  local toc = readAll(H.addonDir .. "/AuctionHouseToGo.toc")
  local version = toc:match("\n## Version: *([^\r\n]+)")
  H.truthy(version, "the TOC's version")
  H.truthy(log:find("\n## " .. version:gsub("%p", "%%%0") .. "\n"), "a '## " .. version .. "' entry in the changelog")
end)
