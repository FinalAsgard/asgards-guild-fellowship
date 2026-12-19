local test = require("tests.test_helper")

-- "I'm available": the player's own availability, the ones heard from
-- guildmates, their messages, who hears them, and the keep-alive check.
local function load()
    return test.newAddon("Core/LfgProtocol.lua", "Core/LfgReach.lua", "Core/LfgBoard.lua", "Core/DungeonCatalog.lua",
        "Core/LfgKeepAlive.lua", "Core/LfgAvailability.lua")
end

local NOW = 1790000000

-- The player's own ----------------------------------------------------------------

test.test("lfg availability: one a player; posting again replaces it, Stop ends it", function()
    local addon = load()
    local own = addon.LfgAvailability.Create()
    test.assertFalse(own:IsActive())
    test.assertEqual(nil, own:Message(20, "MAGE"))

    test.assertTrue(own:Post({ dungeons = { "dm", "sfk" }, note = "  need the boots ", alts = true }, NOW))
    test.assertTrue(own:IsActive())
    test.assertEqual(NOW, own:StartedAt())
    local choice = own:Choice()
    test.assertEqual("dm,sfk", table.concat(choice.dungeons, ","))
    test.assertEqual("need the boots", choice.note)
    test.assertTrue(choice.alts)
    test.assertFalse(choice.share, "partners don't see it unless asked")
    local first = own:Instance()

    -- Again: it replaces the first, as a new post.
    test.assertTrue(own:Post({ anything = true, dungeons = { "dm" }, share = true }, NOW + 60))
    choice = own:Choice()
    test.assertTrue(choice.anything)
    test.assertEqual(0, #choice.dungeons, "anything names no dungeons")
    test.assertEqual(nil, choice.note)
    test.assertTrue(own:Shared())
    test.assertEqual(NOW + 60, own:StartedAt())
    test.assertTrue(own:Instance() ~= first)

    test.assertTrue(own:End())
    test.assertFalse(own:IsActive())
    test.assertFalse(own:End(), "already off")
end)

test.test("lfg availability: it needs a dungeon or anything in range, at most 20, and a short note", function()
    local addon = load()
    local Availability = addon.LfgAvailability
    local own = Availability.Create()
    local ok, why = own:Post({ dungeons = {} }, NOW)
    test.assertFalse(ok)
    test.assertEqual(Availability.NO_CHOICE, why)
    local many = {}
    local index
    for index = 1, 21 do
        many[index] = "d" .. index
    end
    ok, why = own:Post({ dungeons = many }, NOW)
    test.assertFalse(ok)
    test.assertEqual(Availability.TOO_MANY, why)
    ok, why = own:Post({ anything = true, note = string.rep("x", 61) }, NOW)
    test.assertFalse(ok)
    test.assertEqual(Availability.LONG_NOTE, why)
    test.assertFalse(own:IsActive())
end)

test.test("lfg availability: it ends on joining any party or logging out, never on its own", function()
    local Availability = load().LfgAvailability
    test.assertTrue(Availability.Ends({ grouped = true }))
    test.assertTrue(Availability.Ends({ loggedOut = true }))
    test.assertFalse(Availability.Ends({}))
end)

test.test("lfg availability: its message, and the strip's words for it", function()
    local addon = load()
    local own = addon.LfgAvailability.Create()
    own:Post({ dungeons = { "dm", "zz" }, note = "boots", alts = true, share = true }, NOW)
    local message = own:Message(20, "MAGE")
    test.assertTrue(addon.LfgProtocol.IsValid(message))
    test.assertEqual("lfg-avail", message.t)
    test.assertEqual("dm,zz", table.concat(message.d, ","))
    test.assertEqual(nil, message.an)
    test.assertEqual("boots", message.no)
    test.assertTrue(message.al and message.sh)
    test.assertEqual(20, message.l)
    test.assertEqual("MAGE", message.c)

    local catalog = addon.DungeonCatalog.For("forever", nil)
    test.assertEqual("The Deadmines, zz", addon.LfgAvailability.Label(own:Choice(), catalog))
    test.assertEqual(addon.LfgAvailability.ANYTHING_TEXT, addon.LfgAvailability.Label({ anything = true }, catalog))

    own:Post({ anything = true }, NOW)
    message = own:Message(nil, nil)
    test.assertTrue(addon.LfgProtocol.IsValid(message))
    test.assertTrue(message.an)
    test.assertEqual(nil, message.d)
    test.assertEqual(nil, message.al)
    test.assertEqual(nil, message.sh)
end)

test.test("lfg availability: the form offers the dungeons any of the player's characters fit", function()
    local addon = load()
    local catalog = addon.DungeonCatalog.For("forever", nil)
    local offered = addon.LfgAvailability.Dungeons(catalog, { 15, 19 })
    local ids = {}
    local index
    for index = 1, #offered do
        ids[offered[index].id] = true
        local fits = catalog:Fits(offered[index].id, 15) or catalog:Fits(offered[index].id, 19)
        test.assertTrue(fits, offered[index].id .. " fits a character")
    end
    test.assertTrue(ids.rfc, "Ragefire Chasm for the 15")
    test.assertTrue(ids.dm, "The Deadmines for the 19")
    test.assertTrue(ids.sfk == nil, "Shadowfang Keep fits neither")
    test.assertEqual(0, #addon.LfgAvailability.Dungeons(catalog, {}))
    test.assertEqual(0, #addon.LfgAvailability.Dungeons(nil, { 20 }))
end)

-- Heard from guildmates -------------------------------------------------------------

local function message(addon, fields)
    return addon.LfgProtocol.Available(fields)
end

test.test("lfg availability: heard ones are one a player, and go on end, logging off or going stale", function()
    local addon = load()
    local heard = addon.LfgAvailability.Heard()
    heard:OnPost(message(addon, { d = { "dm" }, no = "boots" }), "hammer-a", "Hammer-A", "p1", NOW)
    heard:OnPost(message(addon, { an = true, al = true }), "tool-a", "Tool-A", "p2", NOW + 5)
    local list = heard:List(NOW + 10)
    test.assertEqual(2, #list)
    test.assertEqual("Hammer", list[1].name)
    test.assertEqual("dm", list[1].dungeons[1])
    test.assertEqual("boots", list[1].note)
    test.assertTrue(list[2].anything and list[2].alts)

    -- Heard again: when it was posted stays.
    heard:OnPost(message(addon, { d = { "dm" } }), "hammer-a", "Hammer-A", "p1", NOW + 30)
    test.assertEqual(NOW, heard:Get("hammer-a", NOW + 30).postedAt)

    -- Hammer's alt posts: it replaces Hammer's, the same player's.
    heard:OnPost(message(addon, { d = { "sfk" } }), "nail-a", "Nail-A", "p1", NOW + 40)
    test.assertEqual(nil, heard:Get("hammer-a", NOW + 40))
    test.assertEqual("sfk", heard:Get("nail-a", NOW + 40).dungeons[1])
    test.assertEqual(2, #heard:List(NOW + 40))

    -- Ended (Stop, a party, or logging off).
    test.assertTrue(heard:OnEnd("tool-a"))
    test.assertFalse(heard:OnEnd("tool-a"))
    test.assertFalse(heard:OnEnd(nil))
    -- Unheard for the board's stale time: gone.
    test.assertTrue(heard:Get("nail-a", NOW + 40 + addon.LfgBoard.STALE_SECONDS - 1) ~= nil)
    test.assertEqual(0, #heard:List(NOW + 40 + addon.LfgBoard.STALE_SECONDS))
end)

test.test("lfg availability: a partner's lasts the partners' stale time, and goes when they disconnect", function()
    local addon = load()
    local heard = addon.LfgAvailability.Heard()
    heard:OnPost(message(addon, { an = true, sh = true }), "far-b", "Far-B", nil, NOW, addon.LfgReach.PARTNER,
        "Far Guild")
    test.assertEqual("far-b", heard:Get("far-b", NOW).player, "a stranger is their own player")
    test.assertTrue(heard:Get("far-b", NOW + addon.LfgBoard.STALE_SECONDS) ~= nil)
    test.assertEqual(nil, heard:Get("far-b", NOW + addon.LfgReach.PARTNER_STALE_SECONDS))

    heard:OnPost(message(addon, { an = true, sh = true }), "far-b", "Far-B", nil, NOW, addon.LfgReach.PARTNER,
        "Far Guild")
    test.assertFalse(heard:KeepPartners({ ["Far Guild"] = true }))
    test.assertTrue(heard:KeepPartners({}))
    test.assertEqual(0, #heard:List(NOW))
end)

-- Messages --------------------------------------------------------------------------

test.test("lfg availability: its messages are checked, and bad shapes or other versions are dropped", function()
    local addon = load()
    local Protocol = addon.LfgProtocol
    local function valid(fields)
        local built = Protocol.Available(fields)
        return Protocol.IsValid(built)
    end
    test.assertTrue(valid({ d = { "dm" } }))
    test.assertTrue(valid({ an = true, no = "boots", al = true, sh = true, l = 20, c = "MAGE", g = "Asgard" }))
    test.assertFalse(valid({}), "neither dungeons nor anything")
    test.assertFalse(valid({ an = true, d = { "dm" } }), "both")
    test.assertFalse(valid({ an = false }))
    test.assertFalse(valid({ d = {} }))
    test.assertFalse(valid({ d = "dm" }))
    test.assertTrue(valid({ d = { 798, 1001 } }), "the Dungeon Finder's ids are numbers")
    test.assertFalse(valid({ d = { "dm", 0 } }))
    test.assertFalse(valid({ d = { "dm", 4.5 } }))
    test.assertFalse(valid({ d = { "dm", true } }))
    local many = {}
    local index
    for index = 1, Protocol.MOST_DUNGEONS + 1 do
        many[index] = "d" .. index
    end
    test.assertFalse(valid({ d = many }))
    test.assertFalse(valid({ an = true, no = string.rep("x", 61) }))
    test.assertFalse(valid({ an = true, al = false }))
    test.assertFalse(valid({ an = true, sh = "yes" }))
    test.assertFalse(valid({ an = true, l = 0 }))
    test.assertTrue(Protocol.IsValid(Protocol.AvailableEnd()))
    local ended = Protocol.AvailableEnd()
    ended.g = 5
    test.assertFalse(Protocol.IsValid(ended))

    -- Another version, or an add-on that doesn't know the type: dropped.
    local future = Protocol.Available({ an = true })
    future.v = 2
    test.assertFalse(Protocol.IsValid(future))
    test.assertEqual("version 2", Protocol.Problem(future))
    test.assertEqual(nil, Protocol.Problem(Protocol.Available({ an = true })))
    test.assertEqual("bad fields", Protocol.Problem(Protocol.Available({})))
end)

-- Reach -----------------------------------------------------------------------------

test.test("lfg availability: it reaches the guild and linked guilds always, partners only when shared", function()
    local Reach = load().LfgReach
    test.assertTrue(Reach.Outgoing("lfg-avail", false).guild)
    test.assertFalse(Reach.Outgoing("lfg-avail", false).fellowship)
    test.assertTrue(Reach.Outgoing("lfg-avail", true).fellowship)
    test.assertTrue(Reach.Outgoing("lfg-avail-end", true).fellowship)
    test.assertTrue(Reach.CarriesGuild("lfg-avail"))

    local shared = { on = true, shared = true, joined = true, connected = 1 }
    test.assertEqual(Reach.SEND, Reach.AvailabilityToPartners(shared, false))
    local function with(name, value)
        local facts = {}
        local key, held
        for key, held in pairs(shared) do
            facts[key] = held
        end
        facts[name] = value
        return facts
    end
    test.assertEqual(nil, Reach.AvailabilityToPartners(with("shared", false), false), "not shared")
    test.assertEqual(nil, Reach.AvailabilityToPartners(with("joined", false), false), "the Join switch is off")
    test.assertEqual(nil, Reach.AvailabilityToPartners(with("connected", 0), false), "no partner connected")
    -- Partners hold it, and it ended or stopped being shared: its end.
    test.assertEqual(Reach.END, Reach.AvailabilityToPartners(with("on", false), true))
    test.assertEqual(Reach.END, Reach.AvailabilityToPartners(with("shared", false), true))

    -- Heard: from the guild it's ours; from a partner only when shared.
    local facts = { ours = "Asgard", linked = { Asgard = true }, partners = { ["Far Guild"] = true } }
    test.assertEqual(Reach.FELLOWSHIP, Reach.Classify({ t = "lfg-avail" }, nil, facts))
    test.assertEqual(Reach.PARTNER, Reach.Classify({ t = "lfg-avail", sh = true, g = "Far Guild" },
        Reach.ROUTE_GREATER, facts))
    test.assertEqual(nil, Reach.Classify({ t = "lfg-avail", g = "Far Guild" }, Reach.ROUTE_GREATER, facts))
    test.assertEqual(Reach.PARTNER, Reach.Classify({ t = "lfg-avail-end", g = "Far Guild" }, Reach.ROUTE_GREATER,
        facts))
end)

-- Keep-alive ------------------------------------------------------------------------

test.test("lfg availability: \"still available?\" comes on the dungeon listing's cadence", function()
    local KeepAlive = load().LfgKeepAlive
    local kind = KeepAlive.AVAILABLE
    test.assertEqual(KeepAlive.Interval("dungeon"), KeepAlive.Interval(kind))
    test.assertFalse(KeepAlive.Due({ kind = kind, since = NOW, now = NOW + KeepAlive.Interval(kind) - 1 }))
    test.assertTrue(KeepAlive.Due({ kind = kind, since = NOW, now = NOW + KeepAlive.Interval(kind) }))
    test.assertTrue(KeepAlive.Due({ kind = kind, since = NOW, now = NOW + 10 * KeepAlive.Interval(kind) }),
        "it waits, never ends")
    test.assertEqual("You're available for The Deadmines.", KeepAlive.AvailableText("The Deadmines"))
end)

-- New listings for an available player ------------------------------------------

test.test("lfg availability: a listing matches the dungeons named, or anything a character's level fits", function()
    local addon = load()
    local Availability = addon.LfgAvailability
    local catalog = addon.DungeonCatalog.For("forever", nil)
    local strat = { kind = "dungeon", purpose = "Stratholme", minLevel = 58, maxLevel = 60 }
    local deadmines = { kind = "dungeon", purpose = "The Deadmines", minLevel = 17, maxLevel = 26 }
    local named = { dungeons = { "strat" } }
    test.assertTrue(Availability.Matches(named, strat, { 60 }, catalog))
    test.assertFalse(Availability.Matches(named, deadmines, { 20 }, catalog))

    local anything = { anything = true }
    test.assertTrue(Availability.Matches(anything, strat, { 60 }, catalog))
    test.assertFalse(Availability.Matches(anything, deadmines, { 60 }, catalog))
    -- An alt's level counts when it's among the levels (willing to switch).
    test.assertTrue(Availability.Matches(anything, deadmines, { 60, 20 }, catalog))
    -- Only dungeon listings: availability is for dungeons.
    test.assertFalse(Availability.Matches(anything, { kind = "questing", purpose = "Duskwood", minLevel = 20,
        maxLevel = 30 }, { 25 }, catalog))
    test.assertFalse(Availability.Matches(nil, strat, { 60 }, catalog))
end)

test.test("lfg availability: each new matching listing is told about once, never those already there", function()
    local Availability = load().LfgAvailability
    local watch = Availability.Watch()
    local old = { id = "tool", listedAt = 100, kind = "dungeon" }
    local new = { id = "zap", listedAt = 200, kind = "dungeon" }
    local other = { id = "bolt", listedAt = 210, kind = "dungeon" }
    watch:Seen({ old })
    local function matches(listing)
        return listing.id ~= "bolt"
    end
    local fresh = watch:New({ old, new, other }, matches)
    test.assertEqual(1, #fresh)
    test.assertEqual("zap", fresh[1].id)
    -- Heard again on its keep-alive: nothing new.
    test.assertEqual(0, #watch:New({ old, new, other }, matches))
    -- Listed again later: a new listing.
    test.assertEqual(1, #watch:New({ { id = "zap", listedAt = 900, kind = "dungeon" } }, matches))
    test.assertEqual("Zap's group for Stratholme is looking, and you're available for it.",
        Availability.NudgeLine({ leader = "Zap", purpose = "Stratholme" }))
end)
