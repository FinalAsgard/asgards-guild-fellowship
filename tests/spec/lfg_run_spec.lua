local test = require("tests.test_helper")

-- Run listings (WoW Forever): their range, what each dungeon costs a
-- passenger, the listing's run kind, and who fits one.
local function load()
    return test.newAddon("Core/LfgProtocol.lua", "Core/DungeonCatalog.lua", "Core/LfgListing.lua",
        "Core/LfgRelevance.lua", "Core/LfgRun.lua", "Core/LfgReach.lua", "Core/LfgBoard.lua")
end

local function catalog(addon)
    return addon.DungeonCatalog.For("forever", nil)
end

local function ids(dungeons)
    local list = {}
    local index
    for index = 1, #dungeons do
        list[index] = dungeons[index].id
    end
    return table.concat(list, ",")
end

test.test("lfg run: WoW Forever offers runs, Retail never does", function()
    local Run = load().LfgRun
    test.assertTrue(Run.Offered("forever"))
    test.assertFalse(Run.Offered("retail"))
    test.assertTrue(Run.AtTop("forever", 60))
    test.assertFalse(Run.AtTop("forever", 59))
    test.assertFalse(Run.AtTop("retail", 90))
end)

test.test("lfg run: No XP at 10+ above a dungeon's highest level, Reduced XP at 10+ above its lowest", function()
    local Run = load().LfgRun
    local dungeon = { minLevel = 30, maxLevel = 35 }
    test.assertEqual(Run.NO_XP, Run.XpLabel(45, dungeon), "exactly 10 above the highest")
    test.assertEqual(Run.NO_XP, Run.XpLabel(60, dungeon))
    test.assertEqual(Run.REDUCED_XP, Run.XpLabel(44, dungeon), "9 above the highest")
    test.assertEqual(Run.REDUCED_XP, Run.XpLabel(40, dungeon), "exactly 10 above the lowest")
    test.assertEqual(nil, Run.XpLabel(39, dungeon), "9 above the lowest")
    test.assertEqual(nil, Run.XpLabel(nil, dungeon))
    test.assertTrue(Run.Offers(40, dungeon))
    test.assertFalse(Run.Offers(39, dungeon))
end)

test.test("lfg run: all dungeons at the top level; below it, up to level − 11 or the picked ones", function()
    local addon = load()
    local Run, dungeons = addon.LfgRun, catalog(addon)
    test.assertEqual(38, Run.DefaultMaxLevel(49))
    test.assertEqual(1, Run.DefaultMaxLevel(5))

    -- At 60: All dungeons, whatever was chosen.
    local top = Run.Purpose("forever", 60, { maxLevel = 20 }, dungeons)
    test.assertEqual(Run.ALL, top.range)
    test.assertEqual("All dungeons", top.text)
    test.assertEqual(60, top.maxLevel)
    test.assertEqual(#select(2, dungeons:Split(nil)), #Run.Covers(top.range, dungeons))

    -- At 49 with nothing chosen: every dungeon up to level 38.
    local default = Run.Purpose("forever", 49, {}, dungeons)
    test.assertEqual(38, default.range)
    test.assertEqual("Dungeons up to level 38", default.text)
    local covered = Run.Covers(default.range, dungeons)
    local index
    for index = 1, #covered do
        test.assertTrue(covered[index].maxLevel <= 38, covered[index].id)
        test.assertEqual(Run.NO_XP, Run.XpLabel(49, covered[index]), "the default gives No XP: " .. covered[index].id)
    end
    test.assertEqual(38, default.maxLevel)

    -- Picked dungeons: only those.
    local picked = Run.Purpose("forever", 49, { dungeons = { "dm", "sfk" } }, dungeons)
    test.assertEqual("dm,sfk", ids(Run.Covers(picked.range, dungeons)))
    test.assertEqual("The Deadmines, Shadowfang Keep", picked.text)
    test.assertEqual(30, picked.maxLevel)

    -- Picking with nothing picked, nothing covered, or on Retail: no run.
    test.assertEqual(nil, Run.Purpose("forever", 49, { dungeons = {} }, dungeons))
    local none, why = Run.Purpose("forever", 12, {}, dungeons)
    test.assertEqual(nil, none)
    test.assertEqual(Run.NO_DUNGEONS, why)
    test.assertEqual(nil, Run.Purpose("retail", 90, {}, addon.DungeonCatalog.For("retail", nil)))
end)

test.test("lfg run: a runner picks only dungeons they're far enough above", function()
    local addon = load()
    local Run, dungeons = addon.LfgRun, catalog(addon)
    local pickable = Run.Pickable(36, dungeons)
    local index
    for index = 1, #pickable do
        test.assertTrue(36 - pickable[index].minLevel >= Run.XP_GAP, pickable[index].id)
    end
    test.assertTrue(string.find(ids(pickable), "rfc", 1, true) ~= nil)
    test.assertFalse(string.find(ids(pickable), "smcath", 1, true) ~= nil)
    test.assertTrue(Run.IsRange("all"))
    test.assertTrue(Run.IsRange(38))
    test.assertTrue(Run.IsRange({ "dm" }))
    test.assertFalse(Run.IsRange({}))
    test.assertFalse(Run.IsRange(3.5))
    test.assertFalse(Run.IsRange("some"))
end)

test.test("lfg run: the listing's run kind has a runner and 4 passenger seats, no roles, marked no XP", function()
    local addon = load()
    local Run, Listing = addon.LfgRun, addon.LfgListing
    local listing = Listing.Create()
    local purpose = Run.Purpose("forever", 49, {}, catalog(addon))
    test.assertTrue(listing:Start(purpose, "free boots", 0))
    local fields = listing:Announcement({ { name = "Tool", classToken = "WARRIOR", level = 49, isPlayer = true } })
    test.assertEqual("run", fields.k)
    test.assertEqual(5, fields.x, "a runner and 4 passengers")
    test.assertEqual(Run.SEATS + 1, fields.x)
    test.assertEqual(nil, fields.r, "no roles")
    test.assertEqual(38, fields.rr)
    test.assertEqual(1, fields.lo)
    test.assertEqual(38, fields.hi)
    local message = addon.LfgProtocol.Listing(fields)
    test.assertTrue(addon.LfgProtocol.IsValid(message))
    test.assertEqual("Run (no XP): Dungeons up to level 38", Listing.Label(fields.k, fields.p))
    test.assertEqual("Run", Listing.KindLabel("run"))
    test.assertEqual("LF 4 more for Run (no XP): Dungeons up to level 38, whisper me! Note: free boots",
        Listing.GuildLine(fields))

    -- Its range must be one: a run without it, or another kind with it, is dropped.
    message.rr = nil
    test.assertFalse(addon.LfgProtocol.IsValid(message))
    test.assertEqual("bad run", addon.LfgProtocol.Problem(message))
    message.rr = { "dm", 3.5 }
    test.assertFalse(addon.LfgProtocol.IsValid(message))
    message.rr = { 798, 1001 }
    message.cd = 798
    test.assertTrue(addon.LfgProtocol.IsValid(message), "the Dungeon Finder's ids are numbers")
    message.cd = nil
    message.rr = "all"
    test.assertTrue(addon.LfgProtocol.IsValid(message))
    message.k, message.rr = "other", 38
    test.assertFalse(addon.LfgProtocol.IsValid(message))
    -- A run that covers nothing can't be listed.
    local ok, why = Listing.Create():Start({ kind = "run", range = {}, text = "x", maxLevel = 10 }, nil, 0)
    test.assertFalse(ok)
    test.assertEqual(Run.NO_DUNGEONS, why)
    -- No more picks than a listing carries.
    local many = {}
    local index
    for index = 1, addon.LfgProtocol.MOST_DUNGEONS + 1 do
        many[index] = "dm"
    end
    local none, tooMany = Run.Purpose("forever", 49, { dungeons = many }, catalog(addon))
    test.assertEqual(nil, none)
    test.assertEqual(Run.TOO_MANY, tooMany)
    -- Up to a level takes in only dungeons the runner is 10 levels above.
    local high, tooHigh = Run.Purpose("forever", 49, { maxLevel = 60 }, catalog(addon))
    test.assertEqual(nil, high)
    test.assertEqual(Run.TOO_HIGH, tooHigh)
end)

test.test("lfg run: anyone below the highest dungeon it covers fits a run, whatever their roles", function()
    local addon = load()
    local Relevance = addon.LfgRelevance
    local run = { kind = "run", minLevel = 1, maxLevel = 38, size = 1, maxSize = 5 }
    test.assertTrue(Relevance.Fits(run, { level = 20, roles = {} }))
    test.assertTrue(Relevance.Fits(run, { level = 37, roles = { "tank" } }))
    test.assertFalse(Relevance.Fits(run, { level = 38, roles = { "dps" } }), "at its level: nothing to gain")
    test.assertFalse(Relevance.Fits(run, { level = 50, roles = { "healer" } }))
    run.size = 5
    test.assertFalse(Relevance.Fits(run, { level = 20, roles = {} }), "every seat taken")
    test.assertEqual("below 38", addon.LfgRun.RangeText(38))
end)

test.test("lfg run: a passenger may name one of an open run's dungeons they're below", function()
    local addon = load()
    local Run, dungeons = addon.LfgRun, catalog(addon)
    local listing = { kind = "run", runRange = { "rfc", "dm", "sfk" } }
    -- At 20: past Ragefire Chasm (13-18), below the other two.
    test.assertEqual("dm,sfk", ids(Run.AskChoices(listing, dungeons, 20)))
    test.assertEqual("rfc,dm,sfk", ids(Run.AskChoices(listing, dungeons, nil)))
    -- Once the runner chose, or for any other kind: no picker.
    listing.runChosen = "dm"
    test.assertEqual(0, #Run.AskChoices(listing, dungeons, 20))
    test.assertEqual(0, #Run.AskChoices({ kind = "dungeon" }, dungeons, 20))

    -- The menu: any dungeon first, then one per dungeon.
    local asked = {}
    local items = Run.AskItems(Run.AskChoices({ kind = "run", runRange = { "dm" } }, dungeons, 20), function(id)
        table.insert(asked, tostring(id))
    end)
    test.assertEqual(2, #items)
    test.assertEqual("Ask to join (any dungeon)", items[1].label)
    test.assertEqual("Ask for The Deadmines", items[2].label)
    items[1].onClick()
    items[2].onClick()
    test.assertEqual("nil,dm", table.concat(asked, ","))

    -- The pick travels with the ask; a bad one is dropped.
    local Protocol = addon.LfgProtocol
    local ask = Protocol.Ask(nil, 20, "MAGE", nil, "dm")
    test.assertEqual("dm", ask.d)
    test.assertTrue(Protocol.IsValid(ask))
    ask.d = 0
    test.assertFalse(Protocol.IsValid(ask))
    ask.d = 798
    test.assertTrue(Protocol.IsValid(ask), "the Dungeon Finder's ids are numbers")
    test.assertTrue(Protocol.IsValid(Protocol.Ask(nil, 20, "MAGE")))
end)

test.test("lfg run: on the first passenger the runner chooses a dungeon, seeing the picks, or keeps it open", function()
    local addon = load()
    local Run, Listing, dungeons = addon.LfgRun, addon.LfgListing, catalog(addon)
    local purpose = Run.Purpose("forever", 49, { dungeons = { "rfc", "dm", "sfk" } }, dungeons)
    local listing = Listing.Create()
    test.assertTrue(listing:Start(purpose, nil, 0))
    -- Asked only with a passenger, and only until answered.
    test.assertFalse(Run.ShouldAsk(listing:Purpose(), listing:RunAnswered(), 1))
    test.assertTrue(Run.ShouldAsk(listing:Purpose(), listing:RunAnswered(), 2))
    test.assertFalse(Run.ShouldAsk({ kind = "dungeon" }, false, 2))

    local passengers = { { name = "Bolt", level = 20, pick = "sfk" }, { name = "Zap", level = 20 } }
    test.assertEqual("Bolt joined your run. Choose a dungeon?\nBolt: Shadowfang Keep \194\183 Zap: any",
        Run.AskText(passengers, dungeons))
    -- The most picked first; a dungeon nobody's below (Ragefire Chasm) is
    -- left out.
    local choices = Run.Choices(purpose.range, dungeons, passengers)
    test.assertEqual(2, #choices)
    test.assertEqual("Shadowfang Keep \194\183 1 pick", choices[1].label)
    test.assertEqual("The Deadmines", choices[2].label)
    -- Nobody below any: every dungeon it covers.
    test.assertEqual(3, #Run.Choices(purpose.range, dungeons, { { name = "Old", level = 50 } }))

    -- Still open to any: answered, the board unchanged.
    test.assertTrue(listing:ChooseRun(nil))
    test.assertTrue(listing:RunAnswered())
    test.assertFalse(Run.ShouldAsk(listing:Purpose(), listing:RunAnswered(), 3))
    local members = { { name = "Tool", classToken = "WARRIOR", level = 49, isPlayer = true } }
    local fields = listing:Announcement(members)
    test.assertEqual(nil, fields.cd)
    test.assertEqual("Ragefire Chasm, The Deadmines, Shadowfang Keep", fields.p)

    -- Chosen: the board names it, for anyone below it.
    test.assertTrue(listing:ChooseRun(Run.Covered(purpose.range, dungeons, "dm")))
    fields = listing:Announcement(members)
    test.assertEqual("The Deadmines", fields.p)
    test.assertEqual("dm", fields.cd)
    test.assertEqual(26, fields.hi)
    test.assertEqual("dm", listing:RunChosen().id)
    local message = addon.LfgProtocol.Listing(fields)
    test.assertTrue(addon.LfgProtocol.IsValid(message))
    local board = addon.LfgBoard.Create()
    board:OnListing(message, "tool", "Tool-Camelot", 0)
    test.assertEqual("dm", board:Get("tool", 0).runChosen)
    test.assertEqual("Run (no XP): The Deadmines", Listing.Label(fields.k, fields.p))
    -- Only a run carries a chosen dungeon, and it must be an id.
    message.cd = 7.5
    test.assertEqual("bad chosen", addon.LfgProtocol.Problem(message))

    -- Editing the note keeps the choice; a new range opens it again.
    test.assertTrue(listing:Update(Run.Purpose("forever", 49, { dungeons = { "rfc", "dm", "sfk" } }, dungeons),
        "boots"))
    test.assertEqual("dm", listing:RunChosen().id)
    test.assertTrue(listing:Update(Run.Purpose("forever", 49, { dungeons = { "rfc", "sfk", "dm" } }, dungeons),
        "boots"))
    test.assertEqual("dm", listing:RunChosen().id, "the same dungeons in another order")
    test.assertTrue(listing:Update(Run.Purpose("forever", 49, {}, dungeons), nil))
    test.assertEqual(nil, listing:RunChosen())
    test.assertFalse(listing:RunAnswered())
    -- Nothing to choose outside a run.
    local other = Listing.Create()
    other:Start({ kind = "other", text = "Gold" }, nil, 0)
    test.assertFalse(other:ChooseRun(nil))
end)

test.test("lfg run: entering one of its dungeons ends the run, counting it as chosen; it can be listed again", function()
    local addon = load()
    local Run, Listing, dungeons = addon.LfgRun, addon.LfgListing, catalog(addon)
    local range = { "dm", "sfk" }
    test.assertEqual("sfk", Run.Entered(range, dungeons, "sfk").id)
    test.assertEqual(nil, Run.Entered(range, dungeons, "rfc"), "a dungeon the run doesn't cover")
    test.assertEqual(nil, Run.Entered(range, dungeons, nil), "outside a dungeon")
    test.assertEqual("strat", Run.Entered(Run.ALL, dungeons, "strat").id)

    local listing = Listing.Create()
    local purpose = Run.Purpose("forever", 49, { dungeons = range }, dungeons)
    test.assertTrue(listing:Start(purpose, nil, 0))
    listing:ChooseRun(Run.Entered(purpose.range, dungeons, "sfk"))
    listing:End()
    test.assertFalse(listing:IsActive())
    test.assertEqual(nil, listing:RunChosen())
    -- The last run is kept, and listing it again starts open.
    test.assertEqual("dm", listing:LastRun().range[1])
    test.assertEqual("run", listing:LastRun().kind)
    test.assertTrue(listing:Start(listing:LastRun(), nil, 10))
    test.assertFalse(listing:RunAnswered())
end)
