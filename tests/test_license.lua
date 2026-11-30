local H = require("harness")
local test = H.test

-- The addon is MIT licensed. The one condition of that license is that the notice goes with every copy, and a player's
-- copy is the release zip, which holds only the addon's folder. So the license is in the repository's root (where GitHub
-- looks for it) and again in the addon's folder (which the zip carries), and the two must be the same text.

local function readAll(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("a")
  f:close()
  return data
end

test("the repository has the MIT license, with a copyright line and the grant", function()
  local text = readAll(H.root .. "/LICENSE")
  H.truthy(text, "LICENSE in the repository's root")
  H.truthy(text:find("^MIT License\n\nCopyright %(c%) %d%d%d%d %S"), "the title, then a copyright line with a year and a holder")
  H.truthy(text:find("Permission is hereby granted, free of charge", 1, true), "the grant")
  H.truthy(text:find("The above copyright notice and this permission notice shall be included in all", 1, true), "the condition")
  H.truthy(text:find('THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND', 1, true), "the disclaimer")
end)

test("the addon's folder carries the same license, so the release zip does", function()
  local root = readAll(H.root .. "/LICENSE")
  local addon = readAll(H.addonDir .. "/LICENSE")
  H.truthy(addon, "LICENSE in the addon's folder")
  H.truthy(root == addon, "the two copies are the same text")
end)

test("the TOC and the README say MIT", function()
  local toc = readAll(H.addonDir .. "/AuctionHouseToGo.toc")
  H.eq(toc:match("\n## X%-License: ([^\r\n]+)"), "MIT")
  local readme = readAll(H.root .. "/README.md")
  H.truthy(readme:find("MIT license", 1, true), "the README names the license")
end)
