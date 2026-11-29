local H = require("harness")
local Stub = require("ui_stub")
local Boot = require("boot_ui")
local Fx = require("fixtures")
local W = require("seed_world")
local test = H.test

local DAY = 86400

local function plain(s)
  s = s:gsub("|c%x%x%x%x%x%x%x%x", "")
  s = s:gsub("|r", "")
  return s
end

-- ---------------------------------------------------------------------------
-- The status strip
-- ---------------------------------------------------------------------------
test("a player with no scan of their own is told the prices are the community seed's, and how old", function()
  local A = W.boot({ empty = true, thin = 1, fixture = { AUCTIONATOR_SAVEDVARS = {} } })
  local text = plain(A.UI.Status.Text())
  H.truthy(text:find("Community seed", 1, true), text)
  H.truthy(text:find("made 1h ago", 1, true), text)
  H.falsy(text:find("No scan recorded yet", 1, true), text)
end)

test("the strip mentions the seed only while it is newer than the player's own scan", function()
  local newer = W.boot()                                   -- seed an hour old, own newest scan two hours old
  H.truthy(plain(newer.UI.Status.Text()):find("Community seed", 1, true))
  local older = W.boot({ seed = W.sample({ generatedAt = Fx.NOW - 5 * DAY }) })
  H.falsy(plain(older.UI.Status.Text()):find("Community seed", 1, true))
  local none = W.boot({ seed = false })
  H.falsy(plain(none.UI.Status.Text()):find("Community seed", 1, true))
end)

-- ---------------------------------------------------------------------------
-- The item page
-- ---------------------------------------------------------------------------
test("an item whose prices include the seed says so under its name, and one that does not is left alone", function()
  local A, env = W.boot()
  local win = Boot.open(A, env)
  A.Controller.Select(880001)
  env.C_Timer.flush()
  Stub.settle(env)
  local note = plain(win.itemView.subtitle:GetText())
  H.truthy(note:lower():find("community seed", 1, true), note)
  A.Controller.Select(12359)
  env.C_Timer.flush()
  Stub.settle(env)
  H.falsy(plain(win.itemView.subtitle:GetText()):lower():find("community seed", 1, true))
end)

-- ---------------------------------------------------------------------------
-- The option and the report
-- ---------------------------------------------------------------------------
test("the option is on by default, says it applies at the next login, and changes the saved setting", function()
  local A = W.boot()
  A.UI.Settings.Toggle()
  local S = A.UI.Settings
  H.truthy(S.seedCheck, "there is an option for it")
  H.truthy(S.seedCheck.check:IsShown(), "on by default")
  local note = plain(S.seedNote:GetText()):lower()
  H.truthy(note:find("next time you log in", 1, true), note)
  H.truthy(note:find("never", 1, true), "says it never goes in the website file")
  S.seedCheck:Click()
  H.eq(A.db.settings.seed, false)
  S.seedCheck:Click()
  H.eq(A.db.settings.seed, true)
end)

test("/almanac debug reports the seed", function()
  local A = W.boot()
  local text = table.concat(A.Debug.Lines(), "\n")
  H.truthy(text:find("Community seed: in use", 1, true), text)
  local B = W.boot({ seed = false })
  H.truthy(table.concat(B.Debug.Lines(), "\n"):find("Community seed: no seed folder installed", 1, true))
end)
