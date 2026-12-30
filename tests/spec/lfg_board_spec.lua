local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")
local fakeFrames = require("tests.fake_frames")

local function load()
    return test.newAddon("Core/DungeonCatalog.lua", "Core/LfgProtocol.lua", "Core/LfgListing.lua",
        "Core/ZoneLevels.lua", "Core/LfgRelevance.lua", "Core/LfgReach.lua", "Core/LfgBoard.lua")
end

local STRAT = { id = "strat", name = "Stratholme", minLevel = 58, maxLevel = 60 }

-- A valid listing message for a solo player, with `changes` applied.
-- A listing's member list naming `...`, the leader first.
local function partyOf(...)
    local members = {}
    local index
    for index = 1, select("#", ...) do
        members[index] = { n = select(index, ...), c = "WARRIOR", l = 60, r = "dps" }
    end
    return members
end

local function listingMessage(addon, changes)
    local message = addon.LfgProtocol.Listing({
        k = "dungeon", p = "Stratholme", lo = 58, hi = 60, r = { "tank", "healer", "dps" },
        s = 1, x = 5, no = "Live side", mb = { { n = "Tool", c = "WARRIOR", l = 60, r = "dps" } }, aj = true,
    })
    local name, value
    for name, value in pairs(changes or {}) do
        if value == "nil" then
            message[name] = nil
        else
            message[name] = value
        end
    end
    return message
end

-- LfgProtocol -------------------------------------------------------------------

test.test("lfg protocol: a listing and its end are understood", function()
    local addon = load()
    local protocol = addon.LfgProtocol

    test.assertTrue(protocol.IsValid(listingMessage(addon)))
    test.assertTrue(protocol.IsValid(protocol.End()))
    test.assertEqual("lfg-listing", listingMessage(addon).t)
    test.assertTrue(protocol.TYPES["lfg-listing"])
    test.assertTrue(protocol.TYPES["lfg-end"])
    -- Questing, a raid and a free-text purpose carry no roles; a raid
    -- needn't name itself.
    test.assertTrue(protocol.IsValid(listingMessage(addon, { k = "questing", p = "Duskwood", lo = "nil", hi = "nil",
        r = "nil" })))
    test.assertTrue(protocol.IsValid(listingMessage(addon, { k = "raid", p = "nil", lo = "nil", hi = "nil", r = "nil",
        x = 40 })))
    test.assertTrue(protocol.IsValid(listingMessage(addon, { k = "other", p = "Gold run", r = "nil", no = "nil" })))
    -- A full dungeon party has no open roles.
    test.assertTrue(protocol.IsValid(listingMessage(addon, { r = {} })))
end)

test.test("lfg protocol: a listing or end may name the sender's guild; older add-ons ignore it", function()
    local addon = load()
    local protocol = addon.LfgProtocol

    test.assertTrue(protocol.IsValid(listingMessage(addon, { g = "Asgard Hall" })))
    local ended = protocol.End(true)
    ended.g = "Asgard Hall"
    test.assertTrue(protocol.IsValid(ended))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { g = 7 })))
    test.assertEqual("bad guild", protocol.Problem(listingMessage(addon, { g = "" })))
end)

test.test("lfg board: a listing keeps its section and its leader's guild", function()
    local addon = load()
    local board = addon.LfgBoard.Create()

    board:OnListing(listingMessage(addon, { g = "Asgard Hall" }), "Tool-Camelot", "Tool-Camelot", 100, "fellowship",
        "Asgard Hall")
    board:OnListing(listingMessage(addon), "Bolt-Camelot", "Bolt-Camelot", 100)
    test.assertEqual("fellowship", board:Get("Tool-Camelot", 100).scope)
    test.assertEqual("Asgard Hall", board:Get("Tool-Camelot", 100).guild)
    -- Heard with no section: the Fellowship's, guild unknown.
    test.assertEqual("fellowship", board:Get("Bolt-Camelot", 100).scope)
    test.assertEqual(nil, board:Get("Bolt-Camelot", 100).guild)
    -- A linked guild's end removes it as our own guild's does.
    board:OnEnd("Tool-Camelot", false)
    test.assertEqual(nil, board:Get("Tool-Camelot", 100))
    -- A linked guild's Playing party keeps its guild too.
    board:OnParty(addon.LfgProtocol.Party({ { name = "Tool" }, { name = "Zap" } }, "Duskwood"), "Tool-Camelot",
        "Tool-Camelot", 100, "fellowship", "Asgard Hall")
    test.assertEqual("Asgard Hall", board:Parties(100)[1].guild)
    test.assertEqual("fellowship", board:Parties(100)[1].scope)
end)

test.test("lfg protocol: Problem names why a message is ignored, for the probe", function()
    local addon = load()
    local problem = addon.LfgProtocol.Problem

    test.assertEqual(nil, problem(listingMessage(addon)))
    test.assertEqual("version 2", problem(listingMessage(addon, { v = 2 })))
    test.assertEqual("unknown type lfg-new", problem({ v = 1, t = "lfg-new" }))
    test.assertEqual("not a table", problem("lfg-listing"))
    test.assertEqual("bad levels", problem(listingMessage(addon, { lo = 61 })))
    test.assertEqual("bad members", problem(listingMessage(addon, { s = 2 })))
    test.assertEqual("bad members", problem(listingMessage(addon, { mb = { { n = "Tool", l = 0 } } })))
    test.assertEqual("bad note", problem(listingMessage(addon, { no = string.rep("a", 61) })))
    test.assertEqual("bad asks", problem(listingMessage(addon, { aj = "nil" })))
    test.assertEqual("bad fields", problem({ v = 1, t = "lfg-end", lf = false }))
end)

test.test("lfg protocol: unknown versions and types, and malformed fields, are ignored", function()
    local addon = load()
    local protocol = addon.LfgProtocol

    test.assertFalse(protocol.IsValid(listingMessage(addon, { v = 2 })))
    test.assertFalse(protocol.IsValid({ v = 1, t = "lfg-something-new" }))
    test.assertFalse(protocol.IsValid("lfg-listing"))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { k = "pvp" })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { p = "nil" })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { lo = 61 })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { hi = "nil" })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { r = "nil" })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { r = { "dps", "dps" } })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { r = { "bard" } })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { k = "questing", p = "Duskwood" })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { s = 6 })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { s = 0, mb = {} })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { x = 41 })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { s = 2 })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { mb = { { c = "WARRIOR" } } })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { mb = { { n = "Tool", r = "bard" } } })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { no = string.rep("a", 61) })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { aj = "nil" })))
    -- 60 two-byte characters fit.
    test.assertTrue(protocol.IsValid(listingMessage(addon, { no = string.rep("\195\169", 60) })))
end)

test.test("lfg protocol: the old Group Finder's gf- messages are ignored", function()
    local addon = test.newAddon("Core/LfgProtocol.lua")
    -- As older versions still send them.
    local old = { v = addon.LfgProtocol.VERSION, t = "gf-group", dn = "Stratholme", lo = 58, hi = 60,
        s = { { r = "tank" }, { r = "healer" }, { r = "dps" }, { r = "dps" }, { r = "dps" } } }

    test.assertFalse(addon.LfgProtocol.IsValid(old))
    test.assertFalse(addon.LfgProtocol.IsValid({ v = addon.LfgProtocol.VERSION, t = "gf-group-end" }))
    local type_
    for type_ in pairs(addon.LfgProtocol.TYPES) do
        test.assertEqual("lfg-", string.sub(type_, 1, 4))
    end
end)

-- LfgListing ----------------------------------------------------------------------

local ME = { { name = "Tool", classToken = "WARRIOR", level = 60, role = "tank" } }

test.test("lfg listing: Start a group lists the player as a group of one", function()
    local addon = load()
    local listing = addon.LfgListing.Create()
    test.assertEqual(nil, listing:Announcement(ME))

    test.assertTrue(listing:Start({ kind = "dungeon", dungeon = STRAT }, "Live side", 100))

    local fields = listing:Announcement(ME)
    test.assertTrue(listing:IsActive())
    test.assertEqual("dungeon", fields.k)
    test.assertEqual("Stratholme", fields.p)
    test.assertEqual(58, fields.lo)
    test.assertEqual(60, fields.hi)
    -- The tank slot is the player's; the healer and DPS are open.
    test.assertEqual("healer,dps", table.concat(fields.r, ","))
    test.assertEqual(1, fields.s)
    test.assertEqual(5, fields.x)
    test.assertEqual("Live side", fields.no)
    test.assertEqual("Tool", fields.mb[1].n)
    test.assertEqual("tank", fields.mb[1].r)
    test.assertTrue(fields.aj)
    test.assertTrue(addon.LfgProtocol.IsValid(addon.LfgProtocol.Listing(fields)))
end)

test.test("lfg listing: questing is in the current zone, a raid counts players, other is free text", function()
    local addon = load()
    local listing = addon.LfgListing.Create()

    test.assertTrue(listing:Start({ kind = "questing", zone = "Duskwood" }, nil, 0))
    local fields = listing:Announcement(ME)
    test.assertEqual("Duskwood", fields.p)
    test.assertEqual(nil, fields.r)
    test.assertEqual(5, fields.x)
    test.assertEqual("Questing in Duskwood", addon.LfgListing.Label(fields.k, fields.p))

    test.assertTrue(listing:Update({ kind = "raid" }, nil))
    fields = listing:Announcement(ME)
    test.assertEqual(40, fields.x)
    test.assertEqual(nil, fields.p)
    test.assertEqual("Raid", addon.LfgListing.Label(fields.k, fields.p))

    test.assertTrue(listing:Update({ kind = "other", text = "  Gold run  " }, nil))
    fields = listing:Announcement(ME)
    test.assertEqual("Gold run", fields.p)
    test.assertTrue(addon.LfgProtocol.IsValid(addon.LfgProtocol.Listing(fields)))
end)

test.test("lfg listing: a purpose has to say what it's for", function()
    local addon = load()
    local listing = addon.LfgListing.Create()

    local started, reason = listing:Start({ kind = "dungeon" }, nil, 0)
    test.assertFalse(started)
    test.assertEqual("choose a dungeon", reason)
    started, reason = listing:Start({ kind = "questing" }, nil, 0)
    test.assertEqual("your zone isn't known yet", reason)
    started, reason = listing:Start({ kind = "other", text = "   " }, nil, 0)
    test.assertEqual("say what it's for", reason)
    test.assertFalse(listing:IsActive())
    local updated = listing:Update({ kind = "raid" }, nil)
    test.assertFalse(updated)
end)

test.test("lfg listing: the note holds 60 characters, trimmed, and an empty one is none", function()
    local addon = load()
    local listing = addon.LfgListing.Create()

    listing:Start({ kind = "raid" }, string.rep("a", 70), 0)
    test.assertEqual(string.rep("a", 60), listing:Note())
    -- Characters, not bytes: 60 accented letters fit whole.
    listing:Update({ kind = "raid" }, string.rep("\195\169", 65))
    test.assertEqual(string.rep("\195\169", 60), listing:Note())
    listing:Update({ kind = "raid" }, "  3 bosses down  ")
    test.assertEqual("3 bosses down", listing:Note())
    listing:Update({ kind = "raid" }, "   ")
    test.assertEqual(nil, listing:Note())
end)

test.test("lfg keep-alive: questing asks every 30 minutes once out of its zone; the rest every hour", function()
    local KeepAlive = test.newAddon("Core/LfgKeepAlive.lua").LfgKeepAlive
    local function due(kind, zone, minutes)
        return KeepAlive.Due({ kind = kind, listedZone = "Duskwood", zone = zone, since = 1000,
            now = 1000 + minutes * 60 })
    end

    -- Questing: only after 30 minutes, and only when the leader left the
    -- zone (or never, while where they are isn't known).
    test.assertFalse(due("questing", "Westfall", 29))
    test.assertTrue(due("questing", "Westfall", 30))
    test.assertFalse(due("questing", "Duskwood", 30))
    test.assertFalse(due("questing", "Duskwood", 600))
    test.assertFalse(due("questing", nil, 90))
    -- Dungeon, raid and other: every hour, wherever they are.
    test.assertFalse(due("dungeon", "Duskwood", 59))
    test.assertTrue(due("dungeon", "Duskwood", 60))
    test.assertTrue(due("raid", nil, 60))
    test.assertTrue(due("other", "Ironforge", 61))
    test.assertEqual(60 * 60, KeepAlive.OCCASIONAL_SECONDS)
    test.assertFalse(KeepAlive.Due({ kind = "dungeon", now = 5000 }))

    test.assertEqual("You're in Westfall, listed for Duskwood.", KeepAlive.Text("Westfall", "Duskwood"))
    test.assertEqual("You're listed for Stratholme.", KeepAlive.Text(nil, "Stratholme"))
end)

test.test("lfg listing: a listing never runs out on its own, and says when it started", function()
    local addon = load()
    local listing = addon.LfgListing.Create()
    test.assertEqual(nil, listing:StartedAt())
    listing:Start({ kind = "raid" }, nil, 1000)
    test.assertEqual(1000, listing:StartedAt())
    test.assertEqual(nil, addon.LfgListing.SOLO_SECONDS)
    test.assertEqual(nil, listing.Expired)
    listing:End()
    test.assertEqual(nil, listing:StartedAt())
    test.assertEqual(nil, listing:Instance())
    -- Two starts in one second are two listings.
    listing:Start({ kind = "raid" }, nil, 1000)
    local first = listing:Instance()
    listing:End()
    listing:Start({ kind = "raid" }, nil, 1000)
    test.assertTrue(listing:Instance() ~= nil and listing:Instance() ~= first)
end)

-- LfgBoard ----------------------------------------------------------------------

test.test("lfg board: keeps each guildmate's listing, newest first", function()
    local addon = load()
    local board = addon.LfgBoard.Create()

    board:OnListing(listingMessage(addon), "tool-camelot", "Tool-Camelot", 100)
    board:OnListing(listingMessage(addon, { k = "other", p = "Gold run", r = "nil", lo = "nil", hi = "nil" }),
        "zap-camelot", "Zap-Camelot", 200)

    local listings = board:Listings(200)
    test.assertEqual(2, #listings)
    test.assertEqual("Zap", listings[1].leader)
    test.assertEqual("Gold run", listings[1].purpose)
    test.assertEqual(nil, listings[1].openRoles)
    test.assertEqual("Tool", listings[2].leader)
    test.assertEqual("Stratholme", listings[2].purpose)
    test.assertEqual("tank,healer,dps", table.concat(listings[2].openRoles, ","))
    test.assertEqual("Live side", listings[2].note)
    test.assertEqual("dps", listings[2].members[1].role)

    -- Heard again, it keeps its place.
    board:OnListing(listingMessage(addon, { no = "Undead side" }), "tool-camelot", "Tool-Camelot", 250)
    listings = board:Listings(250)
    test.assertEqual("Zap", listings[1].leader)
    test.assertEqual("Undead side", listings[2].note)
end)

test.test("lfg board: an end message drops the listing", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    board:OnListing(listingMessage(addon), "tool-camelot", "Tool-Camelot", 100)

    board:OnEnd("tool-camelot")

    test.assertEqual(0, #board:Listings(100))
    test.assertEqual(nil, board:Get("tool-camelot", 100))
end)

test.test("lfg board: a partner's listing lasts longer unheard than a guildmate's", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    board:OnListing(listingMessage(addon), "tool-camelot", "Tool-Camelot", 100)
    board:OnListing(listingMessage(addon, { g = "Bifrost Wardens" }), "valindra-camelot", "Valindra-Camelot", 100,
        addon.LfgReach.PARTNER, "Bifrost Wardens")

    local later = 100 + addon.LfgBoard.STALE_SECONDS
    test.assertEqual(nil, board:Get("tool-camelot", later))
    local partner = board:Get("valindra-camelot", later)
    test.assertEqual("partner", partner.scope)
    test.assertEqual("Bifrost Wardens", partner.guild)
    test.assertEqual(nil, board:Get("valindra-camelot", 100 + addon.LfgReach.PARTNER_STALE_SECONDS))
end)

test.test("lfg listing: shared with partners is set once listed, and goes with the listing", function()
    local addon = load()
    local listing = addon.LfgListing.Create()
    listing:SetShared(true)
    test.assertEqual(nil, listing:Shared(), "nothing listed")

    listing:Start({ kind = "dungeon", dungeon = STRAT }, nil, 100)
    test.assertEqual(nil, listing:Shared(), "not chosen yet")
    listing:SetShared(true)
    test.assertTrue(listing:Shared())
    listing:Update({ kind = "dungeon", dungeon = STRAT }, "Live side")
    test.assertTrue(listing:Shared(), "editing keeps it")
    listing:SetShared(false)
    test.assertFalse(listing:Shared())
    listing:End()
    test.assertEqual(nil, listing:Shared())
    listing:Start({ kind = "dungeon", dungeon = STRAT }, nil, 200)
    test.assertEqual(nil, listing:Shared(), "a new listing chooses again")
end)

test.test("lfg board: a listing not heard from for 5 minutes is dropped", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    board:OnListing(listingMessage(addon), "tool-camelot", "Tool-Camelot", 100)

    test.assertEqual(1, #board:Listings(100 + 5 * 60 - 1))
    test.assertEqual(0, #board:Listings(100 + 5 * 60))
    -- Gone for good: hearing nothing more, it doesn't come back.
    test.assertEqual(0, #board:Listings(100))

    -- Heard again in time, it stays.
    board:OnListing(listingMessage(addon), "tool-camelot", "Tool-Camelot", 1000)
    board:OnListing(listingMessage(addon), "tool-camelot", "Tool-Camelot", 1200)
    test.assertEqual(1, #board:Listings(1000 + 5 * 60))
end)

-- Playing parties ------------------------------------------------------------------

local PARTY = { { name = "Tool", classToken = "WARRIOR", level = 60 }, { name = "Hammer", level = 58 } }

test.test("lfg protocol: an unlisted party is understood, and ignored when malformed", function()
    local addon = load()
    local protocol = addon.LfgProtocol
    local message = protocol.Party(PARTY, "Stratholme")

    test.assertEqual("lfg-party", message.t)
    test.assertEqual(2, message.s)
    test.assertEqual("Hammer", message.mb[2].n)
    test.assertEqual("Stratholme", message.w)
    test.assertTrue(protocol.IsValid(message))
    test.assertTrue(protocol.TYPES["lfg-party"])
    test.assertTrue(protocol.IsValid(protocol.Party(PARTY, nil)), "where it is can be unknown")

    -- A party is two or more, with as many members as it says, and a short place.
    test.assertFalse(protocol.IsValid(protocol.Party({ PARTY[1] }, "Stratholme")))
    message = protocol.Party(PARTY, "Stratholme")
    message.s = 3
    test.assertFalse(protocol.IsValid(message))
    test.assertFalse(protocol.IsValid(protocol.Party(PARTY, string.rep("x", 61))))
    message = protocol.Party(PARTY, "Stratholme")
    message.mb[2].n = ""
    test.assertFalse(protocol.IsValid(message))
    test.assertEqual("bad fields", protocol.Problem(message))
end)

test.test("lfg board: a Playing party shows until it's listed, ends or goes quiet", function()
    local addon = load()
    local protocol = addon.LfgProtocol
    local board = addon.LfgBoard.Create()

    board:OnParty(protocol.Party(PARTY, "Stratholme"), "tool-key", "Tool-Realm", 1000)
    board:OnParty(protocol.Party({ { name = "Anvil" }, { name = "Zap" } }, nil), "anvil-key", "Anvil", 1000)
    local parties = board:Parties(1000)
    test.assertEqual(2, #parties)
    test.assertEqual("Anvil", parties[1].leader)
    test.assertEqual("Tool", parties[2].leader)
    test.assertEqual("Stratholme", parties[2].place)
    test.assertEqual(2, parties[2].size)
    test.assertEqual(58, parties[2].members[2].level)
    test.assertEqual(0, #board:Listings(1000), "a party isn't a listing")

    -- Listed: it's Open, no longer Playing. Stop looking: Playing again.
    board:OnListing(listingMessage(addon), "tool-key", "Tool-Realm", 1010)
    test.assertEqual(1, #board:Parties(1010))
    test.assertEqual(1, #board:Listings(1010))
    board:OnParty(protocol.Party(PARTY, "Stratholme"), "tool-key", "Tool-Realm", 1020)
    test.assertEqual(0, #board:Listings(1020))
    test.assertEqual(2, #board:Parties(1020))

    -- An end takes it off; so does going quiet.
    board:OnEnd("anvil-key", false)
    test.assertEqual(1, #board:Parties(1020))
    test.assertEqual(0, #board:Parties(1020 + addon.LfgBoard.STALE_SECONDS))
end)

test.test("fellowship store: Show my party on the guild's board is on until turned off", function()
    local addon = test.newAddon("Core/FellowshipStore.lua")
    local database = { schemaVersion = 2, guilds = {} }
    local store = addon.FellowshipStore.Create(database)

    test.assertTrue(store:LfgShareParty())
    test.assertTrue(store:SetLfgShareParty(false))
    test.assertFalse(store:LfgShareParty())
    test.assertTrue(store:SetLfgShareParty(true))
    test.assertTrue(store:LfgShareParty())
    test.assertFalse(store:SetLfgShareParty("yes"))
    database.lfgShareParty = "junk"
    test.assertTrue(store:LfgShareParty(), "an unusable value reads as on")
    test.assertFalse(store:SetLfgShareParty(false), "and is left alone")
end)

-- DungeonCatalog search ------------------------------------------------------------

local SAMPLE = {
    { id = "sfk", name = "Shadowfang Keep", minLevel = 22, maxLevel = 30 },
    { id = "dm", name = "The Deadmines", minLevel = 17, maxLevel = 26 },
    { id = "wc", name = "Wailing Caverns", minLevel = 17, maxLevel = 24 },
    { id = "strat", name = "Stratholme", minLevel = 58, maxLevel = 60 },
    { id = "scholo", name = "Scholomance", minLevel = 58, maxLevel = 60 },
}

local function names(list)
    local result = {}
    local index
    for index = 1, #list do
        result[index] = list[index].name
    end
    return table.concat(result, ", ")
end

test.test("dungeon catalog search: with nothing typed, the dungeons that fit your level", function()
    local catalog = load().DungeonCatalog.Create(SAMPLE)

    local fitting, others = catalog:Search("", 23)

    test.assertEqual("Wailing Caverns, The Deadmines, Shadowfang Keep", names(fitting))
    test.assertEqual(0, #others)
end)

test.test("dungeon catalog search: typing searches every dungeon, those that fit first", function()
    local catalog = load().DungeonCatalog.Create(SAMPLE)

    local fitting, others = catalog:Search("S", 23)
    test.assertEqual("Wailing Caverns, The Deadmines, Shadowfang Keep", names(fitting))
    test.assertEqual("Scholomance, Stratholme", names(others))

    fitting, others = catalog:Search(" strat ", 23)
    test.assertEqual(0, #fitting)
    test.assertEqual("Stratholme", names(others))

    fitting, others = catalog:Search("nowhere", 23)
    test.assertEqual(0, #fitting + #others)
end)

-- The composed add-on --------------------------------------------------------------

-- Each client's top level here: its test dungeon fits it.
local TOP_LEVEL = { Forever = 60, Retail = 85 }

-- Bolt Smith is Hammer's alt (Forever's notes link it); Zap is in Ironforge
-- like everyone.
local function guild(profile)
    local top = TOP_LEVEL[profile]
    return {
        name = "Knights of Camelot",
        realm = "Camelot",
        members = {
            { name = "Tool Box", class = "WARRIOR", level = top, rank = 1, rankName = "Officer",
                online = true, zone = "Ironforge" },
            { name = "Hammer Smith", class = "PALADIN", level = top, rank = 3, rankName = "Member",
                online = true, zone = "Ironforge" },
            { name = "Bolt Smith", class = "PRIEST", level = top - 1, rank = 3, rankName = "Member",
                online = false, lastOnline = { 0, 0, 1, 0 }, note = ">Hammer Smith" },
            { name = "Zap Arcane", class = "MAGE", level = 30, rank = 3, rankName = "Member",
                online = true, zone = "Ironforge" },
        },
    }
end

local function login(profile, channel, playerName, level)
    local world = fixtures.newEnvironment(profile, { guild = guild(profile), playerName = playerName })
    world.playerLevel = level or TOP_LEVEL[profile]
    fixtures.joinChannel(channel, world)
    local addon = fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world)
    return world, addon
end

-- Opens the Guild LFG Board on frames that draw (installed after login, so
-- the fixtures' event frames keep working). Returns the page.
local function openBoard(world)
    if world.addon.lfgPage == nil then
        fakeFrames.install(world.environment)
    end
    test.assertTrue(world.addon.agfWindow:Open("lfg"))
    return world.addon.lfgPage
end

local function click(button)
    button.scripts.OnClick(button, "LeftButton")
end

-- Clicks the name `line` on `page`, then the name menu's Whisper.
local function whisperName(page, line)
    click(line)
    test.assertTrue(page.namesMenu:IsOpen())
    test.assertEqual(line.title, page.namesMenu.titleText)
    test.assertEqual("Whisper", page.namesMenu.rows[1].label.text)
    click(page.namesMenu.rows[1])
    test.assertFalse(page.namesMenu:IsOpen())
end

local function type_(field, text)
    field.box:SetText(text)
    field.box.scripts.OnTextChanged(field.box, true)
end

-- The page's dungeon row for `name`, or nil.
local function dungeonRow(page, name)
    local index
    for index = 1, #page.dungeonRows do
        local row = page.dungeonRows[index]
        if row.shown and type(row.dungeon) == "table" and row.dungeon.name == name then
            return row
        end
    end
    return nil
end

-- Lists `world`'s player for its client's DUNGEON with `note` from the board.
local DUNGEON = {
    Forever = { search = "strat", name = "Stratholme" },
    Retail = { search = "windrunner", name = "Windrunner Spire" },
}
local function startDungeon(world, note)
    local page = openBoard(world)
    click(page.startButton)
    type_(page.search, DUNGEON[world.profile].search)
    click(dungeonRow(page, DUNGEON[world.profile].name))
    type_(page.note, note or "")
    click(page.saveButton)
    return page
end

-- How many Guild LFG Board messages wait on `channel`. Each goes out under
-- the board's own prefix and again under the sync prefix for older
-- add-ons; only the first counts.
local function lfgQueued(channel)
    local count = 0
    local index
    for index = 1, #channel.queue do
        local queued = channel.queue[index]
        local serializer = queued.from.environment.LibStub.libs["AceSerializer-3.0"]
        local ok, message = serializer:Deserialize(queued.text)
        if string.sub(queued.prefix, 1, 6) == "AGFLfg" and ok and type(message) == "table"
            and string.sub(tostring(message.t), 1, 4) == "lfg-"
        then
            count = count + 1
        end
    end
    return count
end

local function registerProfileTests(profile)
    test.test(profile .. " Start a group shows you large on Relevant Parties for guildmates who fit", function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, "Tool Box")
        local hammer = login(profile, channel, "Hammer Smith")
        fixtures.deliver(channel)

        local page = startDungeon(tool, "Live side")
        test.assertEqual("view", page:Mode())
        test.assertEqual(DUNGEON[profile].name, page.view.purpose.text)
        test.assertEqual("Live side", page.view.note.text)
        fixtures.deliver(channel)

        -- Hammer, a paladin at the dungeon's level, can heal: relevant.
        local board = openBoard(hammer)
        test.assertEqual("Relevant Parties \194\183 1", board.tabs.tabs[1].label.text)
        test.assertEqual("Other Parties \194\183 0", board.tabs.tabs[3].label.text)
        local card = board.largeCards[1]
        test.assertTrue(card.shown)
        test.assertEqual(DUNGEON[profile].name, card.purpose.text)
        test.assertContains(card.details.text, "1/5")
        test.assertContains(card.members[1].name.text, "Tool")
        test.assertTrue(card.members[1].crown.shown)
        test.assertEqual("Live side", card.note.text)
        test.assertEqual("Whisper Tool Box", card.whisper.label.text)
        -- No game icon for it here: the generic dungeon icon.
        test.assertEqual(hammer.addon.Theme.TEXTURES.dungeon, card.iconTexture)
        local whispered
        hammer.environment.ChatFrame_SendTell = function(name)
            whispered = name
        end
        click(card.whisper)
        test.assertContains(whispered, "Tool")
        whispered = nil
        -- The leader's name opens the name menu, whose Whisper whispers
        -- them.
        click(card.members[1])
        test.assertEqual(nil, whispered)
        click(card.members[1])
        whisperName(board, card.members[1])
        test.assertContains(whispered, "Tool")
        -- Tool's own board doesn't list Tool.
        test.assertEqual(0, #tool.addon.lfgBoard:Listings(tool.time))
    end)

    test.test(profile .. " a listing nothing of yours fits is greyed out on Other Parties", function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, "Tool Box")
        local zap = login(profile, channel, "Zap Arcane", 30)
        startDungeon(tool)
        fixtures.deliver(channel)

        local board = openBoard(zap)
        test.assertEqual("Relevant Parties \194\183 0", board.tabs.tabs[1].label.text)
        test.assertEqual("Other Parties \194\183 1", board.tabs.tabs[3].label.text)
        test.assertEqual("No relevant groups for you right now.", board.emptyText.text)
        click(board.tabs.tabs[3])
        test.assertFalse(board.emptyText.shown)
        local card = board.smallCards[1]
        test.assertTrue(card.shown)
        test.assertTrue(card.greyed)
        test.assertEqual(DUNGEON[profile].name, card.purpose.text)
        test.assertContains(card.leader.name.text, "Tool Box")
        test.assertTrue(card.roleTiles[1].shown)
    end)

    test.test(profile .. " Not looking takes the listing off guildmates' boards", function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, "Tool Box")
        local hammer = login(profile, channel, "Hammer Smith")
        local page = startDungeon(tool)
        fixtures.deliver(channel)
        test.assertEqual(1, #hammer.addon.lfgBoard:Listings(hammer.time))

        click(page.notLookingButton)
        fixtures.deliver(channel)

        test.assertEqual("solo", page:Mode())
        test.assertFalse(tool.addon.lfgListing:IsActive())
        test.assertEqual(0, #hammer.addon.lfgBoard:Listings(hammer.time))
    end)

    test.test(profile .. " a listing is re-sent every minute and lives past 30 minutes alone; an hour on, the" ..
        " leader is asked", function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, "Tool Box")
        local hammer = login(profile, channel, "Hammer Smith")
        startDungeon(tool)
        fixtures.deliver(channel)

        fixtures.runTimers(tool, 60)
        test.assertEqual(1, lfgQueued(channel))
        fixtures.deliver(channel)
        -- Heard every minute, it never goes stale on Hammer's board.
        local minute
        for minute = 2, 59 do
            fixtures.runTimers(tool, 60)
            fixtures.runTimers(hammer, 60)
            fixtures.deliver(channel)
        end
        test.assertTrue(tool.addon.lfgListing:IsActive())
        test.assertEqual(1, #hammer.addon.lfgBoard:Listings(hammer.time))
        test.assertEqual(nil, tool.addon.lfgButton.view.flash)

        -- An hour in: still looking? The icon flashes until answered, and
        -- the listing stays up meanwhile.
        fixtures.runTimers(tool, 60)
        local button = tool.addon.lfgButton
        test.assertTrue(button.view.flash)
        test.assertEqual("gold", button.view.glow)
        test.assertEqual("check", button.view.top.kind)
        local index
        for index = 1, 30 do
            fixtures.runTimers(tool, 60)
            fixtures.runTimers(hammer, 60)
            fixtures.deliver(channel)
        end
        test.assertTrue(tool.addon.lfgListing:IsActive())
        test.assertTrue(button.view.flash)
        test.assertEqual(1, #hammer.addon.lfgBoard:Listings(hammer.time))

        -- Still looking: the flashing stops, and the next check is an hour
        -- away.
        button.options.onStillLooking()
        test.assertEqual(nil, button.view.flash)
        fixtures.runTimers(tool, 59 * 60)
        test.assertEqual(nil, button.view.flash)
        fixtures.runTimers(tool, 60)
        test.assertTrue(button.view.flash)
    end)

    test.test(profile .. " nothing is sent in combat; the listing goes out after", function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, "Tool Box")
        local hammer = login(profile, channel, "Hammer Smith")
        fixtures.deliver(channel)
        tool.inCombat = true

        startDungeon(tool)
        test.assertEqual(0, lfgQueued(channel))
        fixtures.runTimers(tool, 10)
        test.assertEqual(0, lfgQueued(channel))

        tool.inCombat = false
        fixtures.runTimers(tool, 2)
        test.assertEqual(1, lfgQueued(channel))
        fixtures.deliver(channel)
        test.assertEqual(1, #hammer.addon.lfgBoard:Listings(hammer.time))
    end)
end

local index
for index = 1, #fixtures.PROFILES do
    registerProfileTests(fixtures.PROFILES[index])
end

-- The page ------------------------------------------------------------------------

-- Runs (WoW Forever) -------------------------------------------------------------

test.test("Forever a max-level Run covers all dungeons; a guildmate below fits it and asks as usual", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login("Forever", channel, "Tool Box")
    local zap, zapAddon = login("Forever", channel, "Zap Arcane", 30)
    fixtures.deliver(channel)
    local page = openBoard(tool)
    click(page.startButton)
    test.assertEqual(5, #page.kindSelector.buttons)
    test.assertEqual("Run", page.kindSelector.buttons[5].label.text)
    click(page.kindSelector.buttons[5])
    test.assertEqual("run", page.kindSelector:Selected())
    test.assertTrue(page.editor.runAll.shown)
    test.assertEqual("All dungeons", page.editor.runAll.text)
    test.assertFalse(page.runMode.shown)
    test.assertFalse(page.search.shown)
    test.assertTrue(page.editor.runCovers.shown)
    test.assertTrue(page:Save())

    local fields = toolAddon.lfgListing:Announcement({ { name = "Tool", level = 60, isPlayer = true } })
    test.assertEqual("run", fields.k)
    test.assertEqual("all", fields.rr)
    test.assertEqual(5, fields.x)
    fixtures.deliver(channel)

    -- Zap, at 30, sees it among the groups that fit, marked no XP: a
    -- runner and four empty passenger seats, no roles.
    local current = { level = 30, roles = { "dps" } }
    local groups = zapAddon.lfgBoard:Groups(zap.time, current, {})
    test.assertEqual(1, #groups.relevant)
    local run = groups.relevant[1]
    test.assertEqual("Run (no XP): All dungeons", zapAddon.LfgListing.Label(run.kind, run.purpose))
    local tiles = zapAddon.LfgDrawerModel.Tiles(run)
    test.assertEqual(5, #tiles)
    local index
    for index = 1, #tiles do
        test.assertEqual("any", tiles[index].role)
    end
    test.assertTrue(tiles[1].filled)
    test.assertFalse(tiles[2].filled)

    -- Asking to join is the usual flow, with no role to pick, and may name
    -- one of the run's dungeons Zap is below (or any).
    local zapPage = openBoard(zap)
    local card = zapPage.largeCards[1]
    test.assertEqual(run.id, card.listing.id)
    test.assertContains(card.details.text, "below 60")
    click(card.ask)
    test.assertTrue(zapPage.roleMenu:IsOpen())
    local choices = zapAddon.LfgRun.AskChoices(run, zapAddon.DungeonCatalog.For("forever", nil), 30)
    test.assertTrue(choices[1] ~= nil)
    test.assertTrue(30 < choices[1].maxLevel, "only dungeons Zap gains from")
    test.assertEqual("Ask to join (any dungeon)", zapPage.roleMenu.rows[1].label.text)
    test.assertEqual("Ask for " .. choices[1].name, zapPage.roleMenu.rows[2].label.text)
    click(zapPage.roleMenu.rows[2])
    test.assertEqual("pending", zapAddon.lfgBoard:Request(run.id, zap.time).state)
    fixtures.deliver(channel)
    local request = toolAddon.lfgButton.view.requests[1]
    test.assertContains(request.name, "Zap")
    test.assertEqual(nil, request.role, "no role on a run")
    test.assertEqual(choices[1].id, request.dungeon, "Zap's pick")
end)

test.test("Forever a Run below max level: up to level − 11 by default, or picked dungeons with XP labels", function()
    local tool, addon = login("Forever", fixtures.newChannel(), "Tool Box", 49)
    local page = openBoard(tool)
    click(page.startButton)
    click(page.kindSelector.buttons[5])
    test.assertFalse(page.editor.runAll.shown)
    test.assertTrue(page.runMode.shown)
    test.assertEqual("level", page.runMode:Selected())
    test.assertTrue(page.runStepper.shown)
    test.assertEqual(38, page.runStepper:GetValue())
    test.assertContains(page.editor.runCovers.text, "No XP")

    -- Pick dungeons: each row says what it costs a passenger.
    click(page.runMode.buttons[2])
    test.assertTrue(page.search.shown)
    test.assertFalse(page.runStepper.shown)
    local rows = 0
    local _, row
    for _, row in ipairs(page.dungeonRows) do
        rows = rows + (row.shown and 1 or 0)
    end
    test.assertTrue(rows <= addon.LfgBoardPage.DUNGEON_ROWS - 3, "room left for the coverage line")
    type_(page.search, "dead")
    local deadmines
    for _, row in ipairs(page.dungeonRows) do
        if row.shown and row.runDungeon == "dm" then
            deadmines = row
        end
        if row.shown and row.runDungeon then
            test.assertTrue(row.range.text == "No XP" or row.range.text == "Reduced XP", row.label.text)
        end
    end
    test.assertTrue(deadmines ~= nil)
    test.assertEqual("No XP", deadmines.range.text)
    test.assertContains(page.editor.runCovers.text, "pick a dungeon")
    click(deadmines)
    test.assertEqual("green", deadmines.fillColor)
    test.assertEqual("1 dungeon \194\183 1 No XP", page.editor.runCovers.text)
    test.assertTrue(page:Save())
    local purpose = addon.lfgListing:Purpose()
    test.assertEqual("dm", purpose.range[1])
    test.assertEqual("The Deadmines", purpose.text)
end)

test.test("Retail never offers a Run", function()
    local tool = login("Retail", fixtures.newChannel(), "Tool Box")
    local page = openBoard(tool)
    click(page.startButton)
    test.assertEqual(4, #page.kindSelector.buttons)
end)

test.test("lfg page: the editor shows each kind's fields, and Cancel goes back", function()
    local channel = fixtures.newChannel()
    local tool = login("Forever", channel, "Tool Box")
    local page = openBoard(tool)
    test.assertEqual("solo", page:Mode())
    test.assertTrue(page.solo.shown)
    test.assertEqual("No relevant groups for you right now.", page.emptyText.text)
    click(page.tabs.tabs[4])
    test.assertEqual("No parties in your history yet.", page.emptyText.text)

    click(page.startButton)
    test.assertEqual("edit", page:Mode())
    test.assertTrue(page.editor.shown)
    test.assertEqual("dungeon", page.kindSelector:Selected())
    test.assertTrue(page.search.shown)
    test.assertEqual("0/60", page.note.counter.text)
    type_(page.note, "Bring water")
    test.assertEqual("11/60", page.note.counter.text)

    click(page.kindSelector.buttons[2])
    -- Questing starts on the current zone, with Change to search the
    -- zones.
    test.assertFalse(page.search.shown)
    test.assertTrue(page.editor.questing.shown)
    test.assertEqual("Questing in Ironforge", page.editor.questing.text)
    test.assertTrue(page.changeZoneButton.shown)
    test.assertEqual("Ironforge", page.draft.zone.name)
    click(page.changeZoneButton)
    test.assertTrue(page.search.shown)
    test.assertEqual("Search all zones", page.search.placeholder.text)
    test.assertFalse(page.editor.questing.shown)
    test.assertFalse(page.changeZoneButton.shown)
    -- Cancel closes the list, the zone as it was; the search leaves room
    -- for it.
    test.assertTrue(page.cancelZoneButton.shown)
    test.assertEqual(page.search.width + 80 + 8, 320)
    type_(page.search, "dusk")
    click(page.cancelZoneButton)
    test.assertFalse(page.search.shown)
    test.assertFalse(page.cancelZoneButton.shown)
    test.assertEqual("Questing in Ironforge", page.editor.questing.text)
    test.assertEqual("Ironforge", page.draft.zone.name)
    click(page.changeZoneButton)
    test.assertEqual("", page.draft.search)
    click(page.kindSelector.buttons[3])
    test.assertFalse(page.cancelZoneButton.shown)
    test.assertTrue(page.editor.raid.shown)
    click(page.kindSelector.buttons[4])
    test.assertTrue(page.otherText.shown)
    -- Back on Dungeon, the search is full width again.
    click(page.kindSelector.buttons[1])
    test.assertEqual(320, page.search.width)

    click(page.cancelButton)
    test.assertEqual("solo", page:Mode())
    test.assertFalse(tool.addon.lfgListing:IsActive())
end)

test.test("lfg page: your level's dungeons first, typing finds the rest under Other levels", function()
    local channel = fixtures.newChannel()
    local tool = login("Forever", channel, "Tool Box")
    tool.playerLevel = 23
    local page = openBoard(tool)
    click(page.startButton)

    test.assertTrue(dungeonRow(page, "Shadowfang Keep") ~= nil)
    test.assertEqual(nil, dungeonRow(page, "Stratholme"))

    type_(page.search, "s")
    test.assertTrue(dungeonRow(page, "Shadowfang Keep") ~= nil)
    local header
    for index = 1, #page.dungeonRows do
        if page.dungeonRows[index].shown and type(page.dungeonRows[index].dungeon) ~= "table" then
            header = page.dungeonRows[index].label.text
        end
    end
    test.assertEqual("OTHER LEVELS", header)
    type_(page.search, "strat")
    test.assertTrue(dungeonRow(page, "Stratholme") ~= nil)
end)

test.test("lfg page: Save without a dungeon says why, and Edit changes the listing", function()
    local channel = fixtures.newChannel()
    local tool = login("Forever", channel, "Tool Box")
    local page = openBoard(tool)
    click(page.startButton)

    click(page.saveButton)
    test.assertEqual("edit", page:Mode())
    test.assertEqual("Can't save: choose a dungeon.", page.errorText.text)
    test.assertEqual(0, lfgQueued(channel))

    click(page.kindSelector.buttons[4])
    type_(page.otherText, "Gold run")
    click(page.saveButton)
    test.assertEqual("view", page:Mode())
    test.assertEqual("Gold run", page.view.purpose.text)
    test.assertEqual(1, lfgQueued(channel))

    click(page.editButton)
    test.assertEqual("other", page.kindSelector:Selected())
    click(page.kindSelector.buttons[3])
    click(page.saveButton)
    test.assertEqual("Raid", page.view.purpose.text)
    test.assertEqual(2, lfgQueued(channel))
end)

-- The page's zone row for `name`, or nil.
local function zoneRow(page, name)
    local index
    for index = 1, #page.dungeonRows do
        local row = page.dungeonRows[index]
        if row.shown and type(row.zone) == "table" and row.zone.name == name then
            return row
        end
    end
    return nil
end

-- Gives `world`'s client a map tree of zones, with the game's levels for
-- some.
local function zoneTree(world)
    local maps = world.environment.C_Map
    maps.GetMapChildrenInfo = function()
        return {
            { mapID = 1431, name = "Duskwood", mapType = 3 },
            { mapID = 1452, name = "Winterspring", mapType = 3 },
            { mapID = 1455, name = "Ironforge", mapType = 3 },
            { mapID = 1453, name = "Stormwind City", mapType = 3 },
        }
    end
    maps.GetMapLevels = function(mapId)
        if mapId == 1431 then
            return 18, 30
        elseif mapId == 1452 then
            return 55, 60
        end
        return nil
    end
end

-- Keeps only the messages on `channel` whose prefix starts with `prefix`.
local function keepPrefix(channel, prefix)
    local kept = {}
    local index
    for index = 1, #channel.queue do
        if string.sub(channel.queue[index].prefix, 1, #prefix) == prefix then
            table.insert(kept, channel.queue[index])
        end
    end
    channel.queue = kept
end

test.test("Forever a listing goes out under the board's own prefix, clear of sync; older add-ons get a copy", function()
    local channel = fixtures.newChannel()
    local tool = login("Forever", channel, "Tool Box")
    local hammer = login("Forever", channel, "Hammer Smith")
    fixtures.deliver(channel)

    -- Everything under the sync prefix stuck: the board's copy still
    -- arrives.
    startDungeon(tool)
    keepPrefix(channel, "AGFLfg")
    fixtures.deliver(channel)
    test.assertEqual(1, #hammer.addon.lfgBoard:Listings(hammer.time))

    -- Only the copy under the sync prefix (all an older add-on hears)
    -- arrives too, at the next heartbeat.
    local zap = login("Forever", channel, "Zap Arcane", 30)
    fixtures.deliver(channel)
    fixtures.runTimers(tool, 60)
    fixtures.runTimers(hammer, 60)
    keepPrefix(channel, "AGFSync")
    fixtures.deliver(channel)
    test.assertEqual(1, #zap.addon.lfgBoard:Listings(zap.time))

    -- Both copies of a heartbeat count once.
    fixtures.runTimers(tool, 60)
    fixtures.runTimers(hammer, 60)
    fixtures.deliver(channel)
    fixtures.slash(hammer, "probe lfg")
    test.assertContains(table.concat(hammer.messages, "\n"), "Heard: 3, last from Tool Box")

    -- Listed again at once, the same as before, after Not looking: it's
    -- sent again, not a copy, and guildmates see it.
    click(tool.addon.lfgPage.notLookingButton)
    fixtures.deliver(channel)
    test.assertEqual(0, #hammer.addon.lfgBoard:Listings(hammer.time))
    startDungeon(tool)
    fixtures.deliver(channel)
    test.assertEqual(1, #hammer.addon.lfgBoard:Listings(hammer.time))
end)

test.test("Forever Find guildmates lists online guildmates who fit, marking those in a listed group", function()
    local channel = fixtures.newChannel()
    local tool = login("Forever", channel, "Tool Box")
    local hammer = login("Forever", channel, "Hammer Smith")
    login("Forever", channel, "Zap Arcane", 30)
    local invited
    tool.environment.C_PartyInfo = { InviteUnit = function(name) invited = name end }
    local page = startDungeon(tool)
    test.assertTrue(page.listingFindButton.active)
    click(page.listingFindButton)

    -- Hammer fits Stratholme, and so does Bolt, Hammer's offline alt; Zap
    -- (30) doesn't, and Tool is the player.
    test.assertTrue(page.fill.shown)
    test.assertEqual(2, #page.fillCandidates)
    test.assertContains(page.fill.rows[1].name.text, "Hammer")
    test.assertFalse(string.find(page.fill.rows[1].details.text, "In a group", 1, true) ~= nil)
    click(page.fill.rows[1].invite)
    test.assertContains(invited, "Hammer")
    -- The alt: Whisper only, to Hammer, asking to log over.
    local alt = page.fill.rows[2]
    test.assertContains(alt.name.text, "Bolt Smith")
    test.assertContains(alt.name.text, "(59)")
    test.assertContains(alt.details.text, "alt of ")
    test.assertContains(alt.details.text, ", online as Hammer Smith")
    test.assertFalse(alt.invite.shown)
    -- Typed into the chat box for the player to change, never sent.
    local opened, sent
    tool.environment.ChatFrame_OpenChat = function(line) opened = line end
    tool.environment.SendChatMessage = function(_, chatType) sent = chatType end
    if type(tool.environment.C_ChatInfo) == "table" then
        tool.environment.C_ChatInfo.SendChatMessage = function(_, chatType) sent = chatType end
    end
    click(alt.whisper)
    test.assertEqual(nil, sent)
    test.assertContains(opened, "/w Hammer")
    test.assertContains(opened, "Hi! Would you like to log over to Bolt Smith? There's a spot in Stratholme if you're up for it, no worries if not.")
    click(page.backButton)

    -- Hammer lists his own group: still there, marked In a group.
    startDungeon(hammer)
    fixtures.deliver(channel)
    click(page.listingFindButton)
    test.assertContains(page.fill.rows[1].details.text, "In a group")
end)

test.test("Forever Questing picks a zone from the list, and the listing takes its levels", function()
    local channel = fixtures.newChannel()
    local tool = login("Forever", channel, "Tool Box")
    local zap = login("Forever", channel, "Zap Arcane", 30)
    zoneTree(tool)
    local page = openBoard(tool)
    click(page.startButton)
    click(page.kindSelector.buttons[2])

    -- The current zone is chosen; Change opens the list: your level's zones
    -- first, the rest (and zones with no levels) under Other levels.
    test.assertEqual("Ironforge", page.draft.zone.name)
    test.assertFalse(page.dungeonRows[1].shown)
    click(page.changeZoneButton)
    test.assertEqual("Winterspring", page.dungeonRows[1].zone.name)
    test.assertEqual("OTHER LEVELS", page.dungeonRows[2].label.text)
    test.assertEqual("green", page.dungeonRows[4].fillColor)
    test.assertEqual("Ironforge", page.dungeonRows[4].zone.name)
    type_(page.search, "dusk")
    test.assertEqual(nil, zoneRow(page, "Winterspring"))
    test.assertEqual("18" .. "\226\128\147" .. "30", zoneRow(page, "Duskwood").range.text)
    click(zoneRow(page, "Duskwood"))
    -- Picking one closes the list on it.
    test.assertEqual("Duskwood", page.draft.zone.name)
    test.assertFalse(page.search.shown)
    test.assertEqual("Questing in Duskwood (18" .. "\226\128\147" .. "30)", page.editor.questing.text)
    click(page.saveButton)
    fixtures.deliver(channel)

    local listing = zap.addon.lfgBoard:Listings(zap.time)[1]
    test.assertEqual("Duskwood", listing.purpose)
    test.assertEqual(18, listing.minLevel)
    test.assertEqual(30, listing.maxLevel)

    -- Edit starts on the listing's zone; one with no levels takes the
    -- party's, 5 either way.
    click(page.editButton)
    test.assertEqual("Duskwood", page.draft.zone.name)
    click(page.changeZoneButton)
    type_(page.search, "storm")
    click(zoneRow(page, "Stormwind City"))
    click(page.saveButton)
    fixtures.deliver(channel)
    listing = zap.addon.lfgBoard:Listings(zap.time)[1]
    test.assertEqual("Stormwind City", listing.purpose)
    test.assertEqual(55, listing.minLevel)
    test.assertEqual(65, listing.maxLevel)

    fixtures.slash(tool, "probe lfg")
    test.assertContains(table.concat(tool.messages, "\n"),
        "Questing zones: 4 from the game's map tree, 2 with levels from the game.")
end)

test.test("Forever with no zone list, Questing offers the current zone alone", function()
    local channel = fixtures.newChannel()
    local tool = login("Forever", channel, "Tool Box")
    local page = openBoard(tool)
    click(page.startButton)
    click(page.kindSelector.buttons[2])

    test.assertEqual("Ironforge", page.draft.zone.name)
    click(page.changeZoneButton)
    test.assertEqual("OTHER LEVELS", page.dungeonRows[1].label.text)
    test.assertEqual("Ironforge", page.dungeonRows[2].zone.name)
    test.assertFalse(page.dungeonRows[3].shown)
    fixtures.slash(tool, "probe lfg")
    test.assertContains(table.concat(tool.messages, "\n"),
        "Questing zones: none read from the game's map tree; Questing offers your zone only.")
end)

-- LfgRelevance ---------------------------------------------------------------------

-- A board listing of `kind` with `fields` over the defaults.
local function boardListing(kind, fields)
    local listing = { kind = kind, size = 1, maxSize = kind == "raid" and 40 or 5, members = {} }
    if kind == "dungeon" then
        listing.minLevel, listing.maxLevel, listing.openRoles = 58, 60, { "healer", "dps" }
    end
    local name, value
    for name, value in pairs(fields or {}) do
        listing[name] = value
    end
    return listing
end

test.test("lfg relevance: a dungeon fits your level and a role you're willing to play that's open", function()
    local relevance = load().LfgRelevance
    local listing = boardListing("dungeon")

    test.assertTrue(relevance.Fits(listing, { level = 59, roles = { "healer" } }))
    test.assertTrue(relevance.Fits(listing, { level = 60, roles = { "tank", "dps" } }))
    -- Only tank, which is taken.
    test.assertFalse(relevance.Fits(listing, { level = 59, roles = { "tank" } }))
    test.assertFalse(relevance.Fits(listing, { level = 57, roles = { "healer" } }))
    test.assertFalse(relevance.Fits(listing, { level = 61, roles = { "healer" } }))
    -- Full: no room.
    test.assertFalse(relevance.Fits(boardListing("dungeon", { size = 5, openRoles = {} }),
        { level = 59, roles = { "dps" } }))
end)

test.test("lfg relevance: questing fits the zone's levels with room, any role", function()
    local relevance = load().LfgRelevance
    local listing = boardListing("questing", { minLevel = 20, maxLevel = 30 })

    test.assertTrue(relevance.Fits(listing, { level = 25, roles = {} }))
    test.assertFalse(relevance.Fits(listing, { level = 31, roles = { "dps" } }))
    test.assertFalse(relevance.Fits(boardListing("questing", { minLevel = 20, maxLevel = 30, size = 5 }),
        { level = 25, roles = { "dps" } }))
end)

test.test("lfg relevance: a raid fits with no range, else when the range fits; other text only with a range", function()
    local relevance = load().LfgRelevance
    local me = { level = 12, roles = { "dps" } }

    test.assertTrue(relevance.Fits(boardListing("raid"), me))
    test.assertFalse(relevance.Fits(boardListing("raid", { minLevel = 50, maxLevel = 60 }), me))
    test.assertTrue(relevance.Fits(boardListing("raid", { minLevel = 10, maxLevel = 20 }), me))
    test.assertFalse(relevance.Fits(boardListing("raid", { size = 40 }), me))
    -- Free text with no range never counts: it goes to Other Parties.
    test.assertFalse(relevance.Fits(boardListing("other"), me))
    test.assertTrue(relevance.Fits(boardListing("other", { minLevel = 10, maxLevel = 20 }), me))
end)

test.test("lfg board: sorts listings into relevant, alts and other, and counts the relevant", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    board:OnListing(listingMessage(addon), "strat", "Tool-Camelot", 100)
    board:OnListing(listingMessage(addon, { k = "questing", p = "Duskwood", lo = 18, hi = 30, r = "nil" }),
        "dusk", "Zap-Camelot", 200)
    board:OnListing(listingMessage(addon, { k = "other", p = "Gold run", r = "nil", lo = "nil", hi = "nil" }),
        "gold", "Hammer-Camelot", 300)
    local current = { level = 59, roles = { "healer" } }
    local alts = { { name = "Low", level = 12, roles = { "dps" } }, { name = "Mid", level = 25, roles = { "dps" } } }

    local groups = board:Groups(300, current, alts)

    test.assertEqual(1, #groups.relevant)
    test.assertEqual("Stratholme", groups.relevant[1].purpose)
    test.assertEqual(1, #groups.alts)
    test.assertEqual("Duskwood", groups.alts[1].listing.purpose)
    test.assertEqual("Mid", groups.alts[1].alt.name)
    test.assertEqual(1, #groups.other)
    test.assertEqual("Gold run", groups.other[1].purpose)
    test.assertEqual(1, board:RelevantCount(300, current))
    test.assertEqual(0, board:RelevantCount(300, { level = 10, roles = { "dps" } }))
end)

-- ZoneLevels ----------------------------------------------------------------------

test.test("zone levels: the game's range when it has one, else the party's levels 5 either way", function()
    local ZoneLevels = load().ZoneLevels

    local game = ZoneLevels.For({ minLevel = 20, maxLevel = 30 }, { 50 })
    test.assertEqual(20, game.minLevel)
    test.assertEqual(30, game.maxLevel)
    test.assertEqual(ZoneLevels.GAME, game.source)

    local fallback = ZoneLevels.For(nil, { 24, 27, 22 })
    test.assertEqual(17, fallback.minLevel)
    test.assertEqual(32, fallback.maxLevel)
    test.assertEqual(ZoneLevels.FALLBACK, fallback.source)
    -- An unusable game range falls back too; levels never go under 1.
    local low = ZoneLevels.For({ minLevel = 0, maxLevel = 0 }, { 2 })
    test.assertEqual(1, low.minLevel)
    test.assertEqual(ZoneLevels.FALLBACK, low.source)
    test.assertEqual(nil, ZoneLevels.For(nil, {}))
end)

test.test("lfg listing: questing carries the zone's levels", function()
    local addon = load()
    local listing = addon.LfgListing.Create()
    listing:Start({ kind = "questing", zone = "Duskwood", minLevel = 18, maxLevel = 30 }, nil, 0)

    local fields = listing:Announcement(ME)
    test.assertEqual(18, fields.lo)
    test.assertEqual(30, fields.hi)
    test.assertTrue(addon.LfgProtocol.IsValid(addon.LfgProtocol.Listing(fields)))
end)

-- The page's cards --------------------------------------------------------------------

-- A page over fake frames showing `groups`, with `overrides` on its options.
local function pageWith(groups, overrides)
    local addon = test.newAddon("Adapters/Theme.lua", "Adapters/Widgets.lua", "Adapters/LfgBoardPage.lua",
        "Core/DungeonCatalog.lua", "Core/ZoneCatalog.lua", "Core/LfgProtocol.lua", "Core/LfgListing.lua", "Core/LfgRelevance.lua",
        "Core/LfgRun.lua", "Core/LfgFillCandidates.lua", "Core/LfgUpFor.lua", "Core/LfgDemand.lua", "Core/LfgReach.lua",
        "Core/GroupFriends.lua", "Core/LfgHistoryView.lua")
    local environment = fakeFrames.install({})
    local whispered = {}
    local options = {
        listing = addon.LfgListing.Create(),
        members = function() return ME end,
        level = function() return 60 end,
        zone = function() return "Ironforge" end,
        catalog = function() return addon.DungeonCatalog.Create({}) end,
        groups = function() return groups end,
        nearby = function() return nil end,
        classColor = function(classToken) return classToken == "WARRIOR" and "ffc79c6e" or nil end,
        friendTier = function(name)
            return name == "Hammer" and addon.GroupFriends.TOP or (name == "Zap" and addon.GroupFriends.GROUPED or nil)
        end,
        dungeonIcon = function(name)
            return name == "Stratholme" and "Interface\\LFGFrame\\LFGIcon-Stratholme" or nil
        end,
        onWhisper = function(name) table.insert(whispered, name) end,
        onSave = function() return true end,
        onNotLooking = function() end,
    }
    local name, value
    for name, value in pairs(overrides or {}) do
        options[name] = value
    end
    local content = environment.CreateFrame("Frame")
    return addon.LfgBoardPage.Create(content, addon.Widgets.Create(environment), options), whispered
end

local function listingOf(kind, fields)
    local listing = boardListing(kind, fields)
    listing.leader = listing.leader or "Tool"
    listing.sender = listing.sender or "Tool-Camelot"
    return listing
end

test.test("lfg page: Find guildmates shows to the lister, greyed out until the party's listed with room", function()
    local inParty = { inParty = true, isLeader = true, members = {} }
    local page = pageWith({ relevant = {}, alts = {}, other = {} }, {
        party = function() return inParty end,
        fillCandidates = function() return {} end,
    })

    -- Leading an unlisted party: greyed out, and the tooltip says why.
    test.assertEqual("solo", page:Mode())
    test.assertTrue(page.soloFindButton.shown)
    test.assertFalse(page.soloFindButton.active)
    test.assertEqual("Open your party to the guild to find guildmates", page.soloFindButton.reason)
    click(page.soloFindButton)
    test.assertFalse(page.filling == true)
    -- A member of someone else's party doesn't see it.
    inParty.isLeader = false
    page:Refresh()
    test.assertFalse(page.soloFindButton.shown)

    -- Listed with room: enabled. Full: greyed out.
    inParty.isLeader = true
    page.options.listing:Start({ kind = "raid" }, nil, 0)
    page:Refresh()
    test.assertTrue(page.listingFindButton.shown)
    test.assertTrue(page.listingFindButton.active)
    page.options.members = function()
        local full = {}
        local index
        for index = 1, 40 do
            full[index] = { name = "M" .. index, classToken = "MAGE", level = 60, role = "dps" }
        end
        return full
    end
    page:Refresh()
    test.assertFalse(page.listingFindButton.active)

    -- Without the option, no button at all.
    local plain = pageWith({ relevant = {}, alts = {}, other = {} })
    plain.options.listing:Start({ kind = "raid" }, nil, 0)
    plain:Refresh()
    test.assertFalse(plain.listingFindButton.shown)
end)

test.test("lfg page: the Find guildmates panel replaces the list, with Invite, Whisper and Back", function()
    local invited, built = {}, 0
    local page, whispered = pageWith({ relevant = {}, alts = {}, other = {} }, {
        fillCandidates = function()
            built = built + 1
            return {
                { key = "hammer", name = "Hammer", whisper = "Hammer-Camelot", level = 60, class = "PALADIN",
                    label = "Thunderer" },
                { key = "busy", name = "Busy", whisper = "Busy-Camelot", level = 58, class = "WARRIOR",
                    label = "Busy", inGroup = true },
            }
        end,
        onInvite = function(row) table.insert(invited, row.whisper) end,
    })
    page.options.listing:Start({ kind = "dungeon", dungeon = { name = "Stratholme", minLevel = 58, maxLevel = 60 } },
        nil, 0)
    page:Refresh()
    click(page.listingFindButton)

    test.assertTrue(page.filling)
    test.assertTrue(page.fill.shown)
    test.assertFalse(page.tabs.shown)
    test.assertFalse(page.area.shown)
    test.assertEqual("Stratholme" .. " \194\183 " .. "58" .. "\226\128\147" .. "60", page.fill.title.text)
    test.assertEqual("Hammer", page.fill.rows[1].name.text)
    test.assertEqual("Level 60" .. " \194\183 " .. "Thunderer", page.fill.rows[1].details.text)
    test.assertContains(page.fill.rows[2].name.text, "Busy")
    test.assertEqual("Level 58" .. " \194\183 " .. "In a group", page.fill.rows[2].details.text)
    test.assertFalse(page.fill.empty.shown)
    click(page.fill.rows[1].invite)
    click(page.fill.rows[2].whisper)
    test.assertEqual("Hammer-Camelot", invited[1])
    test.assertEqual("Busy-Camelot", whispered[1])

    -- Built on open only: a refresh leaves it as it was.
    page:Refresh()
    test.assertEqual(1, built)
    test.assertTrue(page.fill.shown)

    click(page.backButton)
    test.assertFalse(page.fill.shown)
    test.assertTrue(page.tabs.shown)
    test.assertTrue(page.area.shown)
end)

test.test("lfg page: Relevant Parties opens with the demand summary; an Enough line opens the editor on it",
    function()
        local strat = { id = "strat", name = "Stratholme", minLevel = 58, maxLevel = 60 }
        local lines = {
            { id = "strat", name = "Stratholme", dungeon = strat, count = 3, enough = true,
                roles = { tank = true, healer = true, dps = true } },
            { id = "scholo", name = "Scholomance", count = 1, enough = false,
                roles = { tank = false, healer = true, dps = false } },
        }
        local page = pageWith({ relevant = {}, alts = {}, other = {} }, {
            demand = function() return lines end,
        })
        page:ShowTab("relevant")

        local card = page.demandCard
        test.assertTrue(card.shown)
        test.assertEqual("UP FOR A DUNGEON", card.title.text)
        test.assertEqual("Enough people are up for Stratholme \226\128\148 start it?", card.rows[1].enough.text)
        test.assertEqual("", card.rows[1].label.text)
        test.assertContains(card.rows[1].right.text, "3 players ")
        test.assertEqual("Scholomance", card.rows[2].label.text)
        test.assertContains(card.rows[2].right.text, "1 player ")
        -- Uncovered roles' icons are greyed; a covered one isn't.
        test.assertContains(card.rows[2].right.text, ":110:110:110|t")
        test.assertFalse(string.find(card.rows[1].right.text, ":110:110:110|t", 1, true) ~= nil)
        -- The empty text still says there are no groups, under the card.
        test.assertTrue(page.emptyText.shown)

        -- Not a pop-up: a click on an Enough line opens the editor on it.
        click(card.rows[2])
        test.assertFalse(page.editing == true)
        click(card.rows[1])
        test.assertTrue(page.editing)
        test.assertEqual("Stratholme", page.draft.dungeon.name)

        -- Nobody up for anything: no card.
        lines = {}
        click(page.cancelButton)
        page:ShowTab("relevant")
        test.assertFalse(card.shown)
    end)

test.test("lfg page: Find guildmates puts Up for on top, a card per player opening to characters to invite",
    function()
        local invited = {}
        local hammer = { key = "hammer", name = "Hammer", whisper = "Hammer-Camelot", class = "PALADIN", level = 59,
            online = false, state = "lit", roles = { { role = "tank", state = "lit" } } }
        local bolt = { key = "bolt", name = "Bolt", whisper = "Bolt-Camelot", class = "SHAMAN", level = 58,
            online = true, state = "grayed", roles = { { role = "healer", state = "dimmed" } } }
        local page = pageWith({ relevant = {}, alts = {}, other = {} }, {
            fillCandidates = function()
                return { { key = "zap", name = "Zap", whisper = "Zap-Camelot", level = 60, class = "MAGE",
                    label = "Zap" } },
                    { title = "Up for Stratholme \194\183 1 player", count = 1, entries = {
                        { player = "p1", label = "Thunderer", best = hammer, role = "tank", level = 59,
                            characters = { bolt, hammer } } } }
            end,
            onUpForInvite = function(character) table.insert(invited, character.whisper) end,
        })
        page.options.listing:Start({ kind = "dungeon", dungeon = { name = "Stratholme", minLevel = 58,
            maxLevel = 60 } }, nil, 0)
        page:Refresh()
        click(page.listingFindButton)

        test.assertTrue(page.fill.upForLabel.shown)
        test.assertEqual("UP FOR STRATHOLME \194\183 1 PLAYER", page.fill.upForLabel.text)
        local card = page.upForCards[1]
        test.assertEqual("Thunderer", card.name.text)
        test.assertContains(card.details.text, "Tank \194\183 59")
        test.assertEqual("2 characters", card.count.text)
        test.assertFalse(page.fill.empty.shown)
        test.assertEqual("Zap", page.fill.rows[1].name.text)

        -- Open: Bolt (greyed, no open role) and Hammer; a click invites.
        card.scripts.OnClick(card)
        test.assertTrue(card.lines[2].shown)
        test.assertEqual(0.45, card.lines[1].alpha)
        test.assertContains(card.lines[2].text.text, "Hammer")
        card.lines[2].scripts.OnClick(card.lines[2])
        test.assertEqual("Hammer-Camelot", invited[1])
        card.scripts.OnClick(card)
        test.assertFalse(card.lines[1].shown)
    end)

test.test("lfg page: a large card marks the leader, top friends, members' roles and the game's icon", function()
    local listing = listingOf("dungeon", {
        purpose = "Stratholme", size = 3, note = "3 bosses down",
        members = {
            { name = "Tool", classToken = "WARRIOR", role = "tank" },
            { name = "Hammer", classToken = "PALADIN", role = "dps" },
            { name = "Zap", classToken = "MAGE", role = "dps" },
        },
    })
    local page, whispered = pageWith({ relevant = { listing }, alts = {}, other = {} })
    local card = page.largeCards[1]

    test.assertEqual("Interface\\LFGFrame\\LFGIcon-Stratholme", card.iconTexture)
    test.assertEqual("|cffc79c6eTool|r", card.members[1].name.text)
    test.assertTrue(card.members[1].crown.shown)
    test.assertFalse(card.members[2].crown.shown)
    -- Top 5 get a star; Grouped doesn't.
    test.assertTrue(card.members[2].topFriend)
    test.assertTrue(card.members[2].star.shown)
    test.assertFalse(card.members[3].topFriend)
    test.assertFalse(card.members[3].star.shown)
    test.assertFalse(card.members[4].shown)
    test.assertEqual("3 bosses down", card.note.text)
    -- Each member's role icon is beside their name, and the role tiles on
    -- the right, with their icons, show what's open: tank taken, healer
    -- open, two of three DPS taken.
    test.assertEqual("tank", card.members[1].role)
    test.assertTrue(card.members[1].roleIcon.shown)
    test.assertEqual("dps", card.members[2].role)
    local filled = {}
    local index
    for index = 1, 5 do
        test.assertTrue(card.roleTiles[index].icon.shown)
        filled[index] = card.roleTiles[index].filled and "x" or "o"
    end
    test.assertEqual("xoxxo", table.concat(filled))
    -- Every name opens the name menu; its Whisper whispers that member,
    -- the leader by the name they listed from.
    whisperName(page, card.members[2])
    whisperName(page, card.members[1])
    click(card.whisper)
    test.assertEqual("Hammer,Tool-Camelot,Tool-Camelot", table.concat(whispered, ","))
end)

test.test("lfg page: questing uses person tiles and no role icons, a raid one tile and its count", function()
    local questing = listingOf("questing", { purpose = "Duskwood", size = 2, minLevel = 18, maxLevel = 30,
        members = { { name = "Tool", classToken = "WARRIOR" }, { name = "Zap", classToken = "MAGE" } } })
    local raid = listingOf("raid", { size = 12 })
    local page = pageWith({ relevant = { questing, raid }, alts = {}, other = {} })

    local quest = page.largeCards[1]
    test.assertEqual("Questing in Duskwood", quest.purpose.text)
    test.assertContains(quest.details.text, "18\226\128\14730")
    test.assertContains(quest.details.text, "2/5")
    test.assertFalse(quest.members[1].roleIcon.shown)
    test.assertFalse(quest.members[2].roleIcon.shown)
    test.assertTrue(quest.anyTiles[2].filled)
    test.assertFalse(quest.anyTiles[3].filled)
    test.assertFalse(quest.roleTiles[1].shown)
    -- No dungeon, no icon.
    test.assertFalse(quest.iconTexture)

    local big = page.largeCards[2]
    test.assertEqual("Raid", big.purpose.text)
    test.assertContains(big.details.text, "12 players")
    test.assertTrue(big.raidTile.shown)
    test.assertEqual("12 players", big.count.text)
end)

test.test("lfg page: alts' groups as small cards, the leader's name a menu in class color", function()
    local listing = listingOf("dungeon", { purpose = "Wailing Caverns", minLevel = 17, maxLevel = 24,
        members = { { name = "Tool", classToken = "WARRIOR", role = "tank" } } })
    local page, whispered = pageWith({ relevant = {},
        alts = { { listing = listing, alt = { name = "Bolt", level = 20 } } }, other = {} })

    test.assertFalse(page.emptyText.shown)
    test.assertTrue(page.altsLabel.shown)
    local card = page.smallCards[1]
    test.assertFalse(card.greyed)
    test.assertEqual("Wailing Caverns", card.purpose.text)
    -- The second line: type and levels, then the leader, and nothing
    -- after (the role tiles share the row).
    test.assertEqual("Dungeon \194\183 17\226\128\14724 \194\183 ", card.details.text)
    test.assertEqual("|cffc79c6eTool|r", card.leader.name.text)
    whisperName(page, card.leader)
    test.assertEqual("Tool-Camelot", whispered[1])
    test.assertFalse(page.nearbyCard.shown)
end)

local NEARBY = {
    nearby = function()
        return { zone = "Ironforge", people = {
            { name = "Hammer", whisper = "Hammer-Camelot", level = 24, classToken = "WARRIOR" },
            { name = "Zap", whisper = "Zap-Camelot", level = 60, classToken = "MAGE" },
            { name = "Bolt", whisper = "Bolt-Camelot" },
        } }
    end,
}

test.test("lfg page: the Nearby tab lists guildmates with their levels in a column, each name a menu", function()
    local page, whispered = pageWith({ relevant = {}, alts = {}, other = {} }, NEARBY)

    -- Its own tab, between Relevant Parties and Other Parties, counted.
    test.assertEqual("nearby", page.tabs.tabs[2].id)
    test.assertEqual("Nearby \194\183 3", page.tabs.tabs[2].label.text)
    test.assertEqual("other", page.tabs.tabs[3].id)
    test.assertFalse(page.nearbyCard.shown)
    click(page.tabs.tabs[2])
    local nearby = page.nearbyCard
    test.assertTrue(nearby.shown)
    -- Wider now it has the tab to itself.
    test.assertEqual(320, nearby.width)
    test.assertEqual("NEARBY IN IRONFORGE", nearby.title.text)
    -- One per line, the level left of the name, the name in class color.
    test.assertEqual("24", nearby.rows[1].level.text)
    test.assertTrue(nearby.rows[1].level.shown)
    test.assertEqual("|cffc79c6eHammer|r", nearby.rows[1].name.text)
    test.assertEqual("60", nearby.rows[2].level.text)
    test.assertEqual("Zap", nearby.rows[2].name.text)
    -- An unknown level leaves the column empty, the name still in line.
    test.assertEqual("", nearby.rows[3].level.text)
    whisperName(page, nearby.rows[2])
    test.assertEqual("Zap-Camelot", whispered[1])

    -- Nobody nearby: one line.
    local empty = pageWith({ relevant = {}, alts = {}, other = {} })
    empty:ShowTab("nearby")
    test.assertEqual("Nearby \194\183 0", empty.tabs.tabs[2].label.text)
    test.assertTrue(empty.emptyText.shown)
    test.assertEqual("No guildmates nearby right now.", empty.emptyText.text)
end)


test.test("lfg page: Roles in your party shows each role's icon by the name, read-only", function()
    local page, whispered = pageWith({ relevant = {}, alts = {}, other = {} }, {
        partyRoles = function()
            return {
                { key = "tool", name = "Tool", classToken = "WARRIOR", role = "tank", isPlayer = true },
                { key = "zap", name = "Zap", classToken = "MAGE", role = "dps", whisper = "Zap-Camelot" },
            }
        end,
    })
    page:StartEditing()
    local tool, zap = page.roleRows[1], page.roleRows[2]
    test.assertEqual("|cffc79c6eTool|r", tool.name.text)
    test.assertEqual("tank", tool.role)
    test.assertTrue(tool.roleIcon.shown)
    test.assertEqual("dps", zap.role)
    test.assertFalse(page.roleRows[3].shown)
    -- With no role to set here, a name opens the name menu.
    click(zap)
    test.assertTrue(page.namesMenu:IsOpen())
    click(zap)
    test.assertFalse(page.namesMenu:IsOpen())
    test.assertEqual("ROLES IN YOUR PARTY", page.editor.rolesLabel.text)

    -- Questing shows the party too, by name, with no role icons; a name
    -- opens the name menu, as everywhere.
    click(page.kindSelector.buttons[2])
    test.assertTrue(page.editor.rolesLabel.shown)
    test.assertEqual("YOUR PARTY", page.editor.rolesLabel.text)
    test.assertTrue(tool.shown)
    test.assertEqual("|cffc79c6eTool|r", tool.name.text)
    test.assertFalse(tool.roleIcon.shown)
    test.assertTrue(zap.shown)
    click(zap)
    test.assertTrue(page.namesMenu:IsOpen())
    test.assertEqual("Whisper", page.namesMenu.rows[1].label.text)
    click(page.namesMenu.rows[1])
    test.assertEqual("Zap-Camelot", whispered[1])
    -- The player's own name: Whisper greyed out.
    click(tool)
    test.assertTrue(page.namesMenu.rows[1].disabled)
    -- Raid and Other don't.
    click(page.kindSelector.buttons[3])
    test.assertFalse(page.editor.rolesLabel.shown)
    test.assertFalse(tool.shown)
end)

test.test("lfg page: the name menu closes on a second click, a click outside it, and when its name goes", function()
    local page = pageWith({ relevant = {}, alts = {}, other = {} }, NEARBY)
    page:ShowTab("nearby")
    local row = page.nearbyCard.rows[1]
    click(row)
    test.assertTrue(page.namesMenu:IsOpen())
    test.assertTrue(page.namesMenu.catcher.shown)
    click(row)
    test.assertFalse(page.namesMenu:IsOpen())
    -- A click anywhere outside it.
    click(row)
    click(page.namesMenu.catcher)
    test.assertFalse(page.namesMenu:IsOpen())
    test.assertFalse(page.namesMenu.catcher.shown)
    click(row)
    page:ShowTab("history")
    test.assertFalse(page.namesMenu:IsOpen())
end)

-- The composed add-on: alts, Nearby, questing levels and the probe ------------------

test.test("Forever a group only your alt fits shows under Your alts could join, with Nearby", function()
    local channel = fixtures.newChannel()
    local tool = login("Forever", channel, "Tool Box")
    local hammer = login("Forever", channel, "Hammer Smith", 30)
    startDungeon(tool)
    fixtures.deliver(channel)

    local board = openBoard(hammer)
    test.assertEqual("Relevant Parties \194\183 0", board.tabs.tabs[1].label.text)
    test.assertTrue(board.altsLabel.shown)
    test.assertContains(board.smallCards[1].leader.name.text, "Tool")
    board:ShowTab("nearby")
    test.assertTrue(board.nearbyCard.shown)
    test.assertEqual("NEARBY IN IRONFORGE", board.nearbyCard.title.text)
    local names = {}
    local index
    for index = 1, #board.nearbyCard.rows do
        if board.nearbyCard.rows[index].shown then
            table.insert(names, board.nearbyCard.rows[index].name.text)
        end
    end
    local listed = table.concat(names, ",")
    test.assertContains(listed, "Zap")
    test.assertContains(listed, "Tool")
    -- Each name whispers that character, by the name the guild has saved.
    local whispered
    hammer.environment.ChatFrame_SendTell = function(name)
        whispered = name
    end
    whisperName(board, board.nearbyCard.rows[1])
    test.assertContains(board.nearbyCard.rows[1].name.text, string.match(whispered, "^[^%-]+"))

    -- The LFG button's Show Nearby is handed the same guildmates.
    local nearby = hammer.addon.lfgButton.options.nearby()
    test.assertEqual("Ironforge", nearby.zone)
    test.assertContains(board.nearbyCard.rows[1].name.text, nearby.people[1].name)
end)

test.test("Forever questing is listed in the zone's levels, and the probe says where they came from", function()
    local channel = fixtures.newChannel()
    local tool = login("Forever", channel, "Tool Box")
    local zap = login("Forever", channel, "Zap Arcane", 30)
    local page = openBoard(tool)
    click(page.startButton)
    click(page.kindSelector.buttons[2])
    click(page.saveButton)
    fixtures.deliver(channel)

    -- No zone levels from this client: Tool's level, 5 either way.
    local listing = zap.addon.lfgBoard:Listings(zap.time)[1]
    test.assertEqual("Ironforge", listing.purpose)
    test.assertEqual(55, listing.minLevel)
    test.assertEqual(65, listing.maxLevel)
    fixtures.slash(tool, "probe lfg")
    local printed = table.concat(tool.messages, "\n")
    test.assertContains(printed, "Zone levels in Ironforge: 55-65, the fallback")
    test.assertContains(printed, "Your listing: Questing in Ironforge.")
    -- What went out: valid as sent, and listed by Tool.
    test.assertContains(printed, "As sent: valid; you list it.")
    test.assertContains(printed, "  Sent: 1, last 0s ago (lfg-listing).")

    fixtures.slash(zap, "probe lfg")
    printed = table.concat(zap.messages, "\n")
    test.assertContains(printed, "On the board: 0 relevant, 0 for your alts, 1 other.")
    test.assertContains(printed, "Other, Questing in Ironforge, by Tool Box, 1/5, levels 55-65")
    -- What came in: Tool's listing, none ignored.
    test.assertContains(printed, "Heard: 1, last from Tool Box")
    test.assertFalse(string.find(printed, "ignored", 1, true) ~= nil)

    -- Where the game knows the zone's levels, they're used.
    tool.environment.C_Map.GetMapLevels = function()
        return 25, 35
    end
    tool.messages = {}
    fixtures.slash(tool, "probe lfg")
    test.assertContains(table.concat(tool.messages, "\n"), "Zone levels in Ironforge: 25-35, from the game.")
end)

test.test("Forever questing in Duskwood uses the table's 20-30; the probe prints the raw API and the source", function()
    local channel = fixtures.newChannel()
    local tool = login("Forever", channel, "Tool Box")
    local zap = login("Forever", channel, "Zap Arcane", 25)
    tool.zone = { mapID = 1431, name = "Duskwood" }
    tool.environment.WorldMapFrame = {
        GetMapID = function()
            return 1431
        end,
    }
    local page = openBoard(tool)
    click(page.startButton)
    click(page.kindSelector.buttons[2])
    click(page.saveButton)
    fixtures.deliver(channel)

    -- The game gives no levels here, so the table's range is used.
    local listing = zap.addon.lfgBoard:Listings(zap.time)[1]
    test.assertEqual("Duskwood", listing.purpose)
    test.assertEqual(20, listing.minLevel)
    test.assertEqual(30, listing.maxLevel)
    fixtures.slash(tool, "probe lfg")
    local printed = table.concat(tool.messages, "\n")
    test.assertContains(printed, "Zone levels in Duskwood: 20-30, from the add-on's table")
    test.assertContains(printed, "C_Map.GetMapLevels: missing.")
    test.assertContains(printed, "Our map: 1431.")
    test.assertContains(printed, "World map (WorldMapFrame:GetMapID()): 1431.")
    test.assertContains(printed, "Major city: no.")
    -- This client can't check files, so only the Dungeon Finder's own art
    -- is used, and it has none here.
    test.assertContains(printed, "Dungeon icons: 0 of ")
    test.assertContains(printed, "the client can't check files")

    -- With GetMapLevels, its raw returns for both maps; the game's range
    -- comes first.
    tool.environment.C_Map.GetMapLevels = function(mapId)
        if mapId == 1431 then
            return 18, 30, 0
        end
        error("no levels")
    end
    tool.environment.WorldMapFrame.GetMapID = function()
        return 1429
    end
    tool.messages = {}
    fixtures.slash(tool, "probe lfg")
    printed = table.concat(tool.messages, "\n")
    test.assertContains(printed, "Zone levels in Duskwood: 18-30, from the game.")
    test.assertContains(printed, "C_Map.GetMapLevels: exists.")
    test.assertContains(printed, "Our map: 1431, GetMapLevels returns 18, 30, 0.")
    test.assertContains(printed, "World map (WorldMapFrame:GetMapID()): 1429, GetMapLevels returns error: ")

    -- A city: no range anywhere, so the party's levels; the probe says
    -- it's a city.
    tool.environment.C_Map.GetMapLevels = nil
    tool.zone = { mapID = 1455, name = "Ironforge" }
    tool.messages = {}
    fixtures.slash(tool, "probe lfg")
    printed = table.concat(tool.messages, "\n")
    test.assertContains(printed, "the fallback")
    test.assertContains(printed, "Major city: yes.")
end)

test.test("Forever dungeon cards show the game's art where it loads, else the generic icon", function()
    local channel = fixtures.newChannel()
    local tool = login("Forever", channel, "Tool Box")
    tool.environment.GetFileIDFromPath = function(path)
        if path == "Interface\\LFGFrame\\LFGIcon-Stratholme" then
            return 12345
        end
        return nil
    end

    local options = tool.addon.lfgButton.options
    test.assertEqual("Interface\\LFGFrame\\LFGIcon-Stratholme", options.dungeonIcon("Stratholme"))
    test.assertEqual(nil, options.dungeonIcon("Scholomance"))
    fixtures.slash(tool, "probe lfg")
    local printed = table.concat(tool.messages, "\n")
    test.assertContains(printed, "Dungeon icons: 1 of ")
    test.assertContains(printed, "generic for ")
end)

-- Greetings ---------------------------------------------------------------------

test.test("greetings: the module sits after LFG, with the Greet prompts switch and the category list", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    local window = addon.agfWindow

    test.assertTrue(window:Open("greetings"))
    local order = {}
    local index
    for index = 1, #window.moduleButtons do
        order[index] = window.moduleButtons[index].id
    end
    test.assertEqual("roster,friends,lfg,greater,greetings,recruitment,notes,rank,guildlog,settings",
        table.concat(order, ","))
    test.assertEqual("Greetings", window.pages.greetings.title.text)
    test.assertTrue(window.gear.shown)

    -- The header switch is Show greet prompts.
    local header = window:HeaderSwitch("greetings")
    test.assertTrue(header.frame.shown)
    test.assertEqual("Greet prompts on", header.label.text)
    local page = addon.greetingsPage
    test.assertEqual("greetings", page:Tab())
    test.assertFalse(page.dimmed)
    click(header.switch)
    test.assertFalse(addon.settings:Get("guildGreet"))
    test.assertEqual("Greet prompts off", header.label.text)
    -- Off: the Greetings tab is dimmed, and still there on Settings.
    test.assertTrue(page.dimmed)
    click(page.tabs.tabs[2])
    test.assertEqual("settings", page:Tab())
    test.assertFalse(page.greetingsTab.shown)
    test.assertTrue(header.frame.shown)
    click(page.tabs.tabs[1])
    addon.settings:Set("guildGreet", true)
    test.assertFalse(page.dimmed)

    -- Join first, with the starters; Login's switch is the AddOns option.
    test.assertEqual("join", page.categories:Selected())
    test.assertEqual("Welcome to the guild, {name}!", page.rows[1].text.text)
    click(page.categories.buttons[2])
    test.assertEqual("Someone's first login you see this session.", page.description.text)
    test.assertEqual("Prompt me", page.switchLabel.text)
    test.assertTrue(page.switch:IsOn())
    click(page.switch)
    test.assertFalse(addon.settings:Get("greetCategory:login"))
    test.assertTrue(page.offNote.shown)
    test.assertEqual(addon.GreetingsEditor.OFF_NOTE, page.offNote.text)
    test.assertTrue(page.categories.buttons[2].dotShown)
    addon.settings:Set("greetCategory:login", true)
    test.assertFalse(page.categories.buttons[2].dotShown)
    test.assertFalse(page.offNote.shown)

    -- Welcome back's line has the minutes, and follows them.
    click(page.categories.buttons[3])
    test.assertContains(page.description.text, "more than " .. addon.settings:Get("welcomeBackMinutes") .. " minutes")
    addon.settings:Set("welcomeBackMinutes", 20)
    test.assertEqual("Someone you saw log off comes back after more than 20 minutes away.", page.description.text)

    -- A row shows Edit and 🗑 and its full text while hovered.
    local row = page.rows[1]
    test.assertFalse(row.edit.shown)
    row.scripts.OnEnter(row)
    test.assertTrue(row.edit.shown)
    -- Edit is a word, not an icon, and lights up on mouseover.
    test.assertEqual("Edit", row.edit.label.text)
    row.edit.scripts.OnEnter(row.edit)
    test.assertTrue(row.edit.hovered)
    row.edit.scripts.OnLeave(row.edit)
    test.assertFalse(row.edit.hovered)
    test.assertTrue(row.delete.shown)
    row.scripts.OnLeave(row)
    test.assertFalse(row.delete.shown)

    -- Saved greetings changed while it was away show when it's shown again.
    local greetings = addon.guildGreet:Library():Greetings("welcomeBack")
    addon.guildGreet:Library():Add("welcomeBack", "Back again, {name}?")
    window:ShowPage("lfg")
    window:ShowPage("greetings")
    test.assertEqual("Back again, {name}?", page.rows[#greetings + 1].text.text)
    test.assertTrue(page.rows[#greetings + 1].shown)
end)

test.test("greetings: ✎ edits a greeting in place, + Add a greeting adds one at the bottom", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    local window = addon.agfWindow
    test.assertTrue(window:Open("greetings"))
    local page = addon.greetingsPage
    local library = addon.guildGreet:Library()
    local box = page.edit.input.box
    local function typeText(text)
        box:SetText(text)
        box.scripts.OnTextChanged(box, true)
    end

    -- ✎ on the second Join greeting: the box takes its row's place.
    local row = page.rows[2]
    click(row.edit)
    test.assertTrue(page.edit.shown)
    test.assertFalse(row.shown)
    test.assertEqual("Welcome aboard, {name}! Glad to have you.", box:GetText())
    test.assertEqual("Save", page.edit.save.label.text)
    test.assertFalse(page.edit.save.active)
    typeText("Welcome aboard, {name}!")
    test.assertTrue(page.edit.save.active)
    -- Enter saves.
    box.scripts.OnEnterPressed(box)
    test.assertEqual("Welcome aboard, {name}!", library:Greetings("join")[2])
    test.assertFalse(page.edit.shown)
    test.assertEqual("Welcome aboard, {name}!", page.rows[2].text.text)

    -- + Add a greeting: an empty box at the bottom, Add.
    click(page.add)
    test.assertFalse(page.add.shown)
    test.assertEqual("", box:GetText())
    test.assertEqual("Add", page.edit.save.label.text)
    typeText("Hi {name}, make yourself at home!")
    click(page.edit.save)
    local join = library:Greetings("join")
    test.assertEqual("Hi {name}, make yourself at home!", join[#join])
    test.assertTrue(page.add.shown)

    -- Escape cancels: nothing saved.
    click(page.rows[1].edit)
    typeText("Not this")
    box.scripts.OnEscapePressed(box)
    test.assertFalse(page.edit.shown)
    test.assertEqual("Welcome to the guild, {name}!", library:Greetings("join")[1])

    -- A refused save shows why under the box, for a few seconds.
    click(page.add)
    typeText("Hello {name}")
    local saved = library.state.greetings.join
    library.state.greetings.join = "unreadable"
    click(page.edit.save)
    library.state.greetings.join = saved
    test.assertEqual("Can't save: the saved greetings are unreadable.", page.edit.error.text)
    fixtures.runTimers(world, 1)
    test.assertTrue(page.edit.error.text ~= "")
    fixtures.runTimers(world, 5)
    test.assertEqual("", page.edit.error.text)
    test.assertTrue(page.edit.shown)

    -- A draft is dropped on another tab, another category, or the window closing.
    click(page.tabs.tabs[2])
    click(page.tabs.tabs[1])
    test.assertFalse(page.edit.shown)
    click(page.rows[1].edit)
    click(page.categories.buttons[2])
    test.assertFalse(page.edit.shown)
    click(page.rows[1].edit)
    test.assertTrue(page.edit.shown)
    page.content.scripts.OnHide(page.content)
    test.assertFalse(page.edit.shown)
    test.assertEqual("Hey {name}!", library:Greetings("login")[1])
end)

test.test("greetings: Insert chips and More put placeholders in, and the preview uses the user's names", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    local tooltip = { lines = {} }
    function tooltip.SetOwner() end
    function tooltip.SetText(_, text)
        tooltip.lines = { text }
    end
    function tooltip.AddLine(_, text)
        table.insert(tooltip.lines, text)
    end
    function tooltip.Show()
        tooltip.shown = true
    end
    function tooltip.Hide()
        tooltip.shown = false
    end
    world.environment.GameTooltip = tooltip
    test.assertTrue(addon.agfWindow:Open("greetings"))
    local page = addon.greetingsPage
    local edit = page.edit

    -- The chips are part of the edit box, hidden until it's open.
    test.assertFalse(edit.shown)
    click(page.add)
    test.assertTrue(edit.shown)
    test.assertEqual("{name}", edit.chips[1].label.text)
    test.assertEqual("{character}", edit.chips[3].label.text)
    edit.chips[2].hooks.OnEnter(edit.chips[2])
    test.assertEqual("{main}", tooltip.lines[1])
    test.assertEqual("their main's name, even when they have an alias", tooltip.lines[2])
    edit.chips[2].hooks.OnLeave(edit.chips[2])
    test.assertFalse(tooltip.shown)

    -- A chip goes in at the cursor.
    local box = edit.input.box
    box:SetText("Hi !")
    box.scripts.OnTextChanged(box, true)
    rawset(box, "GetCursorPosition", function()
        return 3
    end)
    click(edit.chips[1])
    test.assertEqual("Hi {name}!", box:GetText())
    test.assertEqual(9, rawget(box, "cursor"))
    -- The preview fills it in with the user's own name.
    local _, partition = addon.rosterController:QuietContext()
    local selfKey = addon.rosterController:SelfKey()
    local names = addon.guildGreet:Names(selfKey, partition:GetCharacter(selfKey).name)
    test.assertEqual("Preview: Hi " .. names.name .. "!", edit.preview.text)

    -- More offers the rare four and the note.
    click(edit.more)
    local menu = edit.moreMenu
    test.assertTrue(menu.open)
    test.assertContains(menu.rows[1].label.text, "{mainFirst}")
    test.assertContains(menu.rows[4].label.text, "{characterLast}")
    test.assertContains(menu.rows[5].label.text, "{mainClass}")
    test.assertContains(menu.rows[6].label.text, "WoW Forever's two-part names")
    rawset(box, "GetCursorPosition", function()
        return 0
    end)
    click(menu.rows[3])
    test.assertEqual("{characterFirst}Hi {name}!", box:GetText())
    test.assertEqual("Preview: " .. names.characterfirst .. "Hi " .. names.name .. "!", edit.preview.text)
end)

test.test("greetings: the preview uses the user's own alias and main, on an alt", function()
    local profile
    for _, profile in ipairs(fixtures.PROFILES) do
        local world, addon = login(profile, fixtures.newChannel(), "Bolt Smith")
        fakeFrames.install(world.environment)
        local _, partition, normalizer = addon.rosterController:QuietContext()
        local playerId = addon.PlayerService.Create(partition, { normalizer = normalizer })
            :PlayerOf(addon.rosterController:SelfKey())
        partition:SetAlias(playerId, "Hammy", "self")
        test.assertTrue(addon.agfWindow:Open("greetings"))
        local page = addon.greetingsPage
        click(page.add)
        local box = page.edit.input.box
        box:SetText("{name} {main} {character}")
        box.scripts.OnTextChanged(box, true)
        -- Retail's one-word names don't link the fixture's ">Hammer Smith"
        -- note, so there Bolt is their own main.
        local main = profile == "Retail" and "Bolt Smith" or "Hammer Smith"
        test.assertEqual("Preview: Hammy " .. normalizer:Display(main) .. " "
            .. normalizer:Display("Bolt Smith"), page.edit.preview.text, profile)
    end
end)

-- Roster ------------------------------------------------------------------------

-- The Roster page's shown card for `name`, or nil.
local function rosterCard(page, name)
    local _, frame
    for _, frame in ipairs(page.list:Shown()) do
        if rawget(frame, "entry") ~= nil and frame.shown and frame.entry.name == name then
            return frame
        end
    end
    return nil
end

-- A GameTooltip that keeps the lines it was given.
local function recordTooltip(environment)
    local tooltip = { lines = {} }
    function tooltip:SetOwner() self.lines = {} end
    function tooltip:SetText(text) self.lines = { text } end
    function tooltip:AddLine(text) table.insert(self.lines, text) end
    function tooltip:Show() self.shown = true end
    function tooltip:Hide() self.shown = false end
    environment.GameTooltip = tooltip
    return tooltip
end

test.test("roster: the sidebar's own name opens your own player at Characters, with a You badge", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    local tooltip = recordTooltip(world.environment)
    local _, partition, normalizer = addon.rosterController:QuietContext()
    local own = partition:GetCharacter(normalizer:Key("Tool Box")).player

    -- Another player is showing on their Grouped tab, under a search that
    -- hides the user's card.
    test.assertTrue(addon.agfWindow:Open("lfg"))
    test.assertTrue(addon.agfWindow:Open("roster"))
    local page = addon.rosterPage
    type_(page.search, "Hammer")
    test.assertEqual(nil, rosterCard(page, "Tool Box"))
    local hammer = rosterCard(page, "Hammer Smith")
    click(hammer)
    page.detail:ShowTab("grouped")
    test.assertFalse(page.detail.you.shown, "no You badge on someone else")
    addon.agfWindow:Open("lfg")

    -- The name is a button with a hover and a tooltip.
    local button = addon.agfWindow.profileButton
    button.scripts.OnEnter(button)
    test.assertEqual("Your profile", tooltip.lines[1])
    test.assertEqual("Your characters, roles and Bio on the Roster.", tooltip.lines[2])
    test.assertEqual("hover", button.fillColor)
    button.scripts.OnLeave(button)
    test.assertEqual("surface", button.fillColor)

    click(button)
    test.assertEqual("roster", addon.agfWindow:Page())
    test.assertEqual(own, page:Selected())
    test.assertEqual("characters", page.detail.tab)
    test.assertTrue(rosterCard(page, "Tool Box") ~= nil, "the search was cleared")
    test.assertTrue(page.detail.view.isSelf)
    test.assertTrue(page.detail.you.shown)
    test.assertEqual("You", page.detail.you.label.text)
end)

test.test("roster: the sidebar's name does nothing while the roster doesn't know your character", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Not Yet")
    fakeFrames.install(world.environment)
    local tooltip = recordTooltip(world.environment)
    test.assertTrue(addon.agfWindow:Open("lfg"))

    local button = addon.agfWindow.profileButton
    button.scripts.OnEnter(button)
    test.assertEqual("Your profile", tooltip.lines[1])
    test.assertContains(tooltip.lines[2], "doesn't know your character yet")

    click(button)
    test.assertEqual("lfg", addon.agfWindow:Page())
    test.assertFalse(addon.agfWindow:OpenProfile())
end)

test.test("roster: Add alt... on your own player adds a character on its own to it", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    test.assertTrue(addon.agfWindow:OpenProfile())
    local page = addon.rosterPage
    local before = #page.detail.view.characters

    click(page.detail.addAlt)
    test.assertTrue(page:PickerOpen())
    local row = page.picker.rows[1]
    test.assertTrue(row ~= nil and row.shown, "the guild has a character on its own")
    local key = row.entry.key
    click(row)

    local _, partition = addon.rosterController:QuietContext()
    test.assertEqual(page:Selected(), partition:GetCharacter(key).player)
    test.assertFalse(page:PickerOpen())
    test.assertEqual(before + 1, #page.detail.view.characters)
end)

test.test("roster: your logged-in character's card has role toggles for its class, saved at once", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    test.assertTrue(addon.agfWindow:OpenProfile())
    local page = addon.rosterPage
    local selfKey = addon.rosterController:SelfKey()
    local card
    local _, candidate
    for _, candidate in ipairs(page.detail.characterCards) do
        if candidate.shown and candidate.fields and candidate.fields.key == selfKey then
            card = candidate
        end
    end
    test.assertTrue(card ~= nil)
    -- A warrior: Tank and DPS, both on until said otherwise.
    test.assertEqual("Tank", card.toggles[1].label.text)
    test.assertEqual("DPS", card.toggles[2].label.text)
    test.assertFalse(card.toggles[3] ~= nil and card.toggles[3].shown)
    test.assertTrue(card.toggles[1].on)

    click(card.toggles[1])
    test.assertFalse(addon.settings:Get("role_tank"))
    local _, partition = addon.rosterController:QuietContext()
    test.assertEqual("dps", table.concat(partition:GetRoles(selfKey), ","), "saved, and what the LFG Board reads")
    test.assertFalse(card.toggles[1].on, "the card shows it")

    -- An alt this account never logged in on has none.
    click(page.detail.addAlt)
    click(page.picker.rows[1])
    local alt
    for _, candidate in ipairs(page.detail.characterCards) do
        if candidate.shown and candidate.fields and candidate.fields.key ~= selfKey then
            test.assertFalse(candidate.toggles[1] ~= nil and candidate.toggles[1].shown)
            alt = alt or candidate.fields.key
        end
    end
    test.assertTrue(alt ~= nil, "Tool Box's player has an alt")

    -- Once it has, the alt's card gets toggles too: a click writes the
    -- alt's own roles card, signed by the logged-in character.
    partition:RecordOwnCharacter(alt, world.now or 1)
    test.assertTrue(addon.agfWindow:OpenProfile())
    local altCard
    for _, candidate in ipairs(page.detail.characterCards) do
        if candidate.shown and candidate.fields and candidate.fields.key == alt then
            altCard = candidate
        end
    end
    test.assertTrue(altCard.toggles[1].shown)
    local first = altCard.toggles[1].role
    test.assertTrue(altCard.toggles[1].on)
    -- Not until both characters' account-mates cards list each other, as
    -- guildmates require.
    click(altCard.toggles[1])
    test.assertTrue(altCard.toggles[1].on, "no proof yet")
    local proof = addon.CardStore.Create({})
    addon.cardSync:Receive({ v = 2, t = "cards", c = {
        proof:Write("mates", selfKey, alt, selfKey, world.now or 1),
        proof:Write("mates", alt, selfKey, alt, world.now or 1),
    } }, "Bolt Thrower")
    fixtures.runTimers(world)
    click(altCard.toggles[1])
    local after = table.concat(partition:GetRoles(alt) or {}, ",")
    test.assertFalse(string.find("," .. after .. ",", "," .. first .. ",", 1, true) ~= nil, first .. " is off")
    local _, by = partition:GetRolesStamp(alt)
    test.assertEqual(selfKey, by)
    test.assertEqual("dps", table.concat(partition:GetRoles(selfKey), ","), "the logged-in character's are untouched")
end)

test.test("roster: your other characters on this computer can be added as alts or dismissed", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    local _, partition = addon.rosterController:QuietContext()
    local selfKey = addon.rosterController:SelfKey()
    local own = partition:GetCharacter(selfKey).player
    -- Two guild characters off your player that this install has logged in
    -- on (a main with alts can't be moved, so none of those).
    local lone = {}
    partition:EachCharacter(function(key, character)
        local player = partition:GetPlayer(character.player)
        local mainWithAlts = player.main == key and partition:CharactersOf(character.player)[2] ~= nil
        if character.player ~= own and partition:IsInGuild(key) and not mainWithAlts then
            table.insert(lone, key)
        end
    end)
    table.sort(lone)
    test.assertTrue(#lone >= 2, "the guild has two characters to suggest")
    partition:RecordOwnCharacter(lone[1], world.time)
    partition:RecordOwnCharacter(lone[2], world.time)
    fakeFrames.install(world.environment)
    test.assertTrue(addon.agfWindow:OpenProfile())
    local detail = addon.rosterPage.detail
    test.assertTrue(detail.ownLabel.shown)
    test.assertEqual(2, #detail.view.suggested)

    local function rowFor(key)
        local _, row
        for _, row in ipairs(detail.ownRows) do
            if row.shown and row.key == key then
                return row
            end
        end
        return nil
    end
    local before = #detail.view.characters
    click(rowFor(lone[1]).adopt)
    test.assertEqual(own, partition:GetCharacter(lone[1]).player)
    test.assertEqual(before + 1, #detail.view.characters, "it moved into the cards")
    test.assertEqual(nil, rowFor(lone[1]))

    click(rowFor(lone[2]).dismiss)
    test.assertTrue(partition:IsOwnCharacterDismissed(lone[2]))
    test.assertFalse(detail.ownLabel.shown, "nothing left to suggest")
    addon.agfWindow:Open("lfg")
    addon.agfWindow:OpenProfile()
    test.assertFalse(detail.ownLabel.shown, "and it stays dismissed")
end)

test.test("roster: the window opens on the Roster, a card per player with the player panel beside it", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)

    test.assertTrue(addon.agfWindow:Open())
    test.assertEqual("roster", addon.agfWindow:Page())
    test.assertEqual("Guild Roster", addon.agfWindow.pages.roster.title.text)
    local page = addon.rosterPage
    test.assertTrue(page ~= nil)
    -- Hammer Smith and the alt Bolt Smith are one card.
    local hammer = rosterCard(page, "Hammer Smith")
    test.assertTrue(hammer ~= nil)
    test.assertEqual(nil, rosterCard(page, "Bolt Smith"))
    test.assertContains(hammer.sub.text, "2 characters")
    test.assertContains(page.counts.text, "players")
    test.assertContains(page.counts.text, "online")

    -- Clicking the card shows Hammer in the player panel, with both
    -- characters in its Characters tab.
    hammer.scripts.OnClick(hammer, "LeftButton")
    test.assertEqual("Hammer Smith", page.detail.name.text)
    test.assertEqual("Characters · 2", page.detail.tabs.tabs[1].label.text)

    -- The star pins Hammer as a Friend, and the card gets the star.
    page.detail.star.scripts.OnClick(page.detail.star, "LeftButton")
    local _, partition = addon.rosterController:QuietContext()
    test.assertEqual(1, #partition:GetFriends())
    test.assertTrue(rosterCard(page, "Hammer Smith").star.shown)

    -- Searching for the alt finds Hammer's card, saying it matched Bolt.
    local box = page.search.box
    box:SetText("bolt")
    box.scripts.OnTextChanged(box, true)
    test.assertEqual("matches Bolt Smith", rosterCard(page, "Hammer Smith").sub.text)
    test.assertEqual(1, #page.view.cards)

    -- Sorted by Rank, the card says Hammer's rank after the name.
    box:SetText("")
    box.scripts.OnTextChanged(box, true)
    page.sortButton.scripts.OnClick(page.sortButton)
    page.menu.rows[3].scripts.OnClick(page.menu.rows[3])
    test.assertEqual("Member", rosterCard(page, "Hammer Smith").tag.text)
    -- Sorted by Grouped with, nobody's been grouped with yet: no counts.
    page.sortButton.scripts.OnClick(page.sortButton)
    page.menu.rows[4].scripts.OnClick(page.menu.rows[4])
    test.assertEqual("grouped", page.sort)
    test.assertEqual("", rosterCard(page, "Hammer Smith").tag.text)
end)

-- The labels of the page's open context menu, in order.
local function menuLabels(page)
    local labels = {}
    local index
    for index = 1, #(page.menu.items or {}) do
        labels[index] = page.menu.items[index].label
    end
    return table.concat(labels, ", ")
end

-- The panel's character card for `name`, or nil.
local function characterCard(page, name)
    local _, card
    for _, card in ipairs(page.detail.characterCards) do
        if card.shown and card.fields ~= nil and card.fields.name == name then
            return card
        end
    end
    return nil
end

-- Opens the Roster on `name`'s player. Returns the page.
local function openRosterOn(addon, name)
    test.assertTrue(addon.agfWindow:Open())
    local page = addon.rosterPage
    local card = rosterCard(page, name)
    card.scripts.OnClick(card, "LeftButton")
    return page
end

test.test("roster: an officer's menus offer every organizing action", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    local page = openRosterOn(addon, "Hammer Smith")

    -- The player card: Set alias... and View player...
    local hammer = rosterCard(page, "Hammer Smith")
    hammer.scripts.OnClick(hammer, "RightButton")
    test.assertEqual("Set alias..., View player...", menuLabels(page))

    -- The alt in the Characters tab: every action that applies.
    local bolt = characterCard(page, "Bolt Smith")
    bolt.scripts.OnClick(bolt, "RightButton")
    test.assertEqual("Link as alt of..., Make this the main, Set alias..., View player..., Split off as own player",
        menuLabels(page))
    -- The main, with an alt, can't join another player.
    local main = characterCard(page, "Hammer Smith")
    main.scripts.OnClick(main, "RightButton")
    test.assertEqual("Set alias..., View player..., Split off as own player", menuLabels(page))

    -- The ⋯ menu: Merge is offered only to a player that's just its main.
    test.assertTrue(page.detail.actions.shown)
    page.detail.actions.scripts.OnClick(page.detail.actions)
    test.assertEqual("Whisper, Invite, Set alias..., Set Discord..., Declare as main", menuLabels(page))
    page.menu:Close()
    local zap = rosterCard(page, "Zap Arcane")
    zap.scripts.OnClick(zap, "LeftButton")
    page.detail.actions.scripts.OnClick(page.detail.actions)
    test.assertEqual("Whisper, Invite, Set alias..., Set Discord..., Merge into player..., Declare as main",
        menuLabels(page))

    -- Declare as main: an officer's is official at once, and the menu
    -- stops offering it.
    page.menu.rows[6].scripts.OnClick(page.menu.rows[6])
    do
        local _, partition, normalizer = addon.rosterController:QuietContext()
        test.assertTrue(partition:IsDeclared(normalizer:Key("Zap Arcane")))
    end
    page.detail.actions.scripts.OnClick(page.detail.actions)
    test.assertEqual("Whisper, Invite, Set alias..., Set Discord..., Merge into player...", menuLabels(page))

    -- Set alias... asks in a prompt, and the card takes the alias.
    page.menu.rows[3].scripts.OnClick(page.menu.rows[3])
    test.assertTrue(page.prompt:IsOpen())
    page.prompt.single:SetValue("Sparky")
    page.prompt.save.scripts.OnClick(page.prompt.save)
    test.assertTrue(rosterCard(page, "Sparky") ~= nil)

    -- Merge into player... picks from a searchable list.
    page.detail.actions.scripts.OnClick(page.detail.actions)
    page.menu.rows[5].scripts.OnClick(page.menu.rows[5])
    test.assertTrue(page:PickerOpen())
    test.assertEqual("Merge into player", page.picker.title.text)
    local box = page.picker.search.box
    box:SetText("hammer")
    box.scripts.OnTextChanged(box, true)
    local row = page.picker.rows[1]
    test.assertTrue(row.shown)
    test.assertEqual("Hammer Smith", row.name.text)
    row.scripts.OnClick(row)
    test.assertFalse(page:PickerOpen())
    -- Zap is one of Hammer's characters now.
    local _, partition, normalizer = addon.rosterController:QuietContext()
    test.assertEqual(partition:GetCharacter(normalizer:Key("Hammer Smith")).player,
        partition:GetCharacter(normalizer:Key("Zap Arcane")).player)
    test.assertEqual(nil, rosterCard(page, "Sparky"))
end)

test.test("roster: a member is offered only what they may do to their own player", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Hammer Smith")
    fakeFrames.install(world.environment)
    local page = openRosterOn(addon, "Zap Arcane")

    -- Someone else's player: only View player..., and no ⋯ or Edit.
    local zap = rosterCard(page, "Zap Arcane")
    zap.scripts.OnClick(zap, "RightButton")
    test.assertEqual("View player...", menuLabels(page))
    page.menu:Close()
    local zapCharacter = characterCard(page, "Zap Arcane")
    zapCharacter.scripts.OnClick(zapCharacter, "RightButton")
    test.assertEqual("View player...", menuLabels(page))
    page.menu:Close()
    page.detail.actions.scripts.OnClick(page.detail.actions)
    test.assertEqual("Whisper, Invite", menuLabels(page))
    page.menu:Close()
    page.detail:ShowTab("bio")
    test.assertFalse(page.detail.edits[1] ~= nil and page.detail.edits[1].shown)

    -- Their own player: the organizing actions on their own characters.
    local hammer = rosterCard(page, "Hammer Smith")
    hammer.scripts.OnClick(hammer, "LeftButton")
    hammer.scripts.OnClick(hammer, "RightButton")
    test.assertEqual("Set alias..., View player...", menuLabels(page))
    page.detail:ShowTab("characters")
    local bolt = characterCard(page, "Bolt Smith")
    bolt.scripts.OnClick(bolt, "RightButton")
    test.assertEqual("Link as alt of..., Make this the main, Set alias..., View player..., Split off as own player",
        menuLabels(page))
    page.menu:Close()

    -- Set Discord... on their own player sets their Discord alias, saved at
    -- once; the Discord ID is an officer's.
    test.assertTrue(page.detail.actions.shown)
    page.detail.actions.scripts.OnClick(page.detail.actions)
    test.assertEqual("Whisper, Invite, Set alias..., Set Discord..., Declare as main", menuLabels(page))
    page.menu.rows[4].scripts.OnClick(page.menu.rows[4])
    test.assertFalse(page.prompt.second.shown)
    page.prompt.single:SetValue("Hammer Time")
    page.prompt.save.scripts.OnClick(page.prompt.save)
    do
        local _, partition, normalizer = addon.rosterController:QuietContext()
        local own = partition:GetCharacter(normalizer:Key("Hammer Smith")).player
        test.assertEqual("Hammer Time", (partition:PlayerProfileText(own, "discordAlias")))
        test.assertEqual(nil, (partition:PlayerProfileText(own, "discord")))
    end

    -- And they edit their own Discord, location and bio from the Bio tab.
    page.detail:ShowTab("bio")
    test.assertEqual("discord", page.detail.edits[1].field)
    local edit = page.detail.edits[2]
    test.assertTrue(edit.shown)
    test.assertEqual("location", edit.field)
    edit.scripts.OnClick(edit)
    test.assertTrue(page.prompt:IsOpen())
    page.prompt.single:SetValue("Lakeshire")
    page.prompt.save.scripts.OnClick(page.prompt.save)
    local _, partition, normalizer = addon.rosterController:QuietContext()
    local player = partition:GetCharacter(normalizer:Key("Hammer Smith")).player
    test.assertEqual("Lakeshire", (partition:PlayerProfileText(player, "location")))
    local bioEdit = page.detail.edits[3]
    test.assertEqual("bio", bioEdit.field)
    bioEdit.scripts.OnClick(bioEdit)
    test.assertTrue(page.prompt.multi.shown)
    page.prompt.multi:SetValue("Heals.\nAlso fishes.")
    page.prompt.save.scripts.OnClick(page.prompt.save)
    test.assertEqual("Heals.\nAlso fishes.", (partition:PlayerProfileText(player, "bio")))
end)

test.test("roster: an officer purges departed characters from the Departed tab; a member has no tabs", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    local _, partition, normalizer = addon.rosterController:QuietContext()
    partition:MarkDeparted(normalizer:Key("Bolt Smith"), (world.environment.time and world.environment.time()) or 0)
    test.assertTrue(addon.agfWindow:Open())
    local page = addon.rosterPage

    test.assertTrue(page.tabs.shown)
    test.assertEqual("Departed · 1", page.tabs.tabs[2].label.text)
    page.tabs.tabs[2].scripts.OnClick(page.tabs.tabs[2])
    local row
    local _, frame
    for _, frame in ipairs(page.departedList:Shown()) do
        if frame.shown then
            row = frame
        end
    end
    test.assertContains(row.name.text, "Bolt Smith")
    test.assertContains(row.sub.text, "Still in the guild: Hammer Smith")
    row.purge.scripts.OnClick(row.purge)
    test.assertEqual(nil, partition:GetCharacter(normalizer:Key("Bolt Smith")))
    test.assertEqual("Departed · 0", page.tabs.tabs[2].label.text)

    local memberWorld, memberAddon = login(profile, fixtures.newChannel(), "Hammer Smith")
    fakeFrames.install(memberWorld.environment)
    test.assertTrue(memberAddon.agfWindow:Open())
    test.assertFalse(memberAddon.rosterPage.tabs.shown)
end)

-- Rank management ---------------------------------------------------------------

test.test("rank management: officers get it under Officer with a count of players due; members don't", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    test.assertTrue(addon.agfWindow:Open())

    test.assertTrue(addon.agfWindow:ModuleShown("rank"))
    test.assertTrue(addon.agfWindow.groupLabels.Officer.shown)
    addon.agfWindow:ShowPage("rank")
    test.assertEqual("rank", addon.agfWindow:Page())
    local page = addon.rankPage
    test.assertTrue(page ~= nil)
    test.assertEqual("due", page.tabs:Selected())
    test.assertContains(page.footer.text, "Promotion happens on the guild roster")

    local memberWorld, memberAddon = login(profile, fixtures.newChannel(), "Hammer Smith")
    fakeFrames.install(memberWorld.environment)
    test.assertTrue(memberAddon.agfWindow:Open())
    test.assertFalse(memberAddon.agfWindow:ModuleShown("rank"))
    memberAddon.agfWindow:ShowPage("rank")
    test.assertEqual("roster", memberAddon.agfWindow:Page())
end)

test.test("rank management: picking a rank shows the grid, and ticking a check saves it at once", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    -- Members (rank 3) need a day in the guild and the rules read.
    local _, partition, normalizer = addon.rosterController:QuietContext()
    local officer = normalizer:Key("Tool Box")
    local requirements = addon.RankRequirements.Create(partition:GetRankRequirements(), {
        isOfficer = function(key)
            return key == officer
        end,
    })
    requirements:SetAutomated(3, "char-guild-days", true, 1, "Member", officer, 1)
    local rules = requirements:Add(3, "Read the rules", "check", "Member", officer, 1)[1]
    test.assertTrue(addon.agfWindow:Open())
    addon.agfWindow:ShowPage("rank")
    local page = addon.rankPage

    page.picker.scripts.OnClick(page.picker, "LeftButton")
    test.assertEqual("All ranks", page.menu.rows[1].label.text)
    local menuRow = page.menu.rows[2]
    test.assertContains(menuRow.label.text, "→ ")
    menuRow.scripts.OnClick(menuRow, "LeftButton")
    test.assertTrue(page.header.shown)
    test.assertEqual("In the guild 1 days", page.header.labels[1].text)
    test.assertEqual("Read the rules", page.header.labels[2].text)

    local row
    local _, frame
    for _, frame in ipairs(page.list:Shown()) do
        if frame.shown and rawget(frame, "entry") ~= nil and frame.entry.name == "Hammer Smith" then
            row = frame
        end
    end
    test.assertTrue(row ~= nil)
    local box = row.cells[2].box
    test.assertFalse(box:IsChecked())
    box.scripts.OnClick(box, "LeftButton")

    -- Saved through the promotion checks, so the rules engine has it:
    -- Hammer is Ready now.
    local saved = partition:GetPromotionChecks()
    local found = false
    local _, record
    for _, record in pairs(saved.records or saved) do
        if type(record) == "table" and record.item == rules.id and record.ticked then
            found = true
        end
    end
    test.assertTrue(found)
    test.assertEqual("Ready", row.entry.status)
    test.assertTrue(row.cells[2].box:IsChecked())
end)

test.test("rank management: a note and an override from the grid save through the promotion checks", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    -- Members (rank 3) need a day in the guild, level 50, and an interview
    -- with a note. Zap Arcane is level 30.
    local _, partition, normalizer = addon.rosterController:QuietContext()
    local officer = normalizer:Key("Tool Box")
    local requirements = addon.RankRequirements.Create(partition:GetRankRequirements(), {
        isOfficer = function(key)
            return key == officer
        end,
    })
    requirements:SetAutomated(3, "char-guild-days", true, 1, "Member", officer, 1)
    requirements:SetAutomated(3, "level", true, 50, "Member", officer, 1)
    requirements:Add(3, "Interview", "check-note", "Member", officer, 1)
    test.assertTrue(addon.agfWindow:Open())
    addon.agfWindow:ShowPage("rank")
    local page = addon.rankPage
    page.picker.scripts.OnClick(page.picker, "LeftButton")
    page.menu.rows[2].scripts.OnClick(page.menu.rows[2], "LeftButton")
    local function zap()
        local _, frame
        for _, frame in ipairs(page.list:Shown()) do
            if frame.shown and rawget(frame, "entry") ~= nil and frame.entry.name == "Zap Arcane" then
                return frame
            end
        end
        return nil
    end
    test.assertEqual("Level 50", page.header.labels[2].text)
    test.assertEqual("level 30", zap().cells[2].text.text)

    -- Override the level, with a reason.
    local cell = zap().cells[2]
    cell.scripts.OnClick(cell, "RightButton")
    page.menu.rows[1].scripts.OnClick(page.menu.rows[1], "LeftButton")
    page.prompt.single:SetValue("Levels on an alt")
    page.prompt.save.scripts.OnClick(page.prompt.save, "LeftButton")
    test.assertEqual("met by override", zap().cells[2].text.text)

    -- Tick the interview, with its note.
    local box = zap().cells[3].box
    box.scripts.OnClick(box, "LeftButton")
    page.prompt.single:SetValue("Talked on Discord")
    page.prompt.save.scripts.OnClick(page.prompt.save, "LeftButton")
    test.assertTrue(zap().cells[3].box:IsChecked())
    test.assertEqual("\"Talked on Discord\"", zap().cells[3].text.text)
    test.assertEqual("Ready", zap().entry.status)

    -- Remove override: Zap is waiting on the level again.
    cell = zap().cells[2]
    cell.scripts.OnClick(cell, "RightButton")
    test.assertEqual("Remove override", page.menu.rows[1].label.text)
    page.menu.rows[1].scripts.OnClick(page.menu.rows[1], "LeftButton")
    test.assertEqual("level 30", zap().cells[2].text.text)
    test.assertEqual("Due", zap().entry.status)
end)

test.test("rank management: the Missing filter keeps the players missing a requirement, and the chip clears it", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    -- Members (rank 3) need a day in the guild and level 50. Zap Arcane is
    -- level 30.
    local _, partition, normalizer = addon.rosterController:QuietContext()
    local officer = normalizer:Key("Tool Box")
    local requirements = addon.RankRequirements.Create(partition:GetRankRequirements(), {
        isOfficer = function(key)
            return key == officer
        end,
    })
    requirements:SetAutomated(3, "char-guild-days", true, 1, "Member", officer, 1)
    requirements:SetAutomated(3, "level", true, 50, "Member", officer, 1)
    -- Due needs a manual step at the rank.
    requirements:Add(3, "Read the rules", "check", "Member", officer, 1)
    test.assertTrue(addon.agfWindow:Open())
    addon.agfWindow:ShowPage("rank")
    local page = addon.rankPage
    local function shownNames()
        local names = {}
        local _, frame
        for _, frame in ipairs(page.list:Shown()) do
            if frame.shown and rawget(frame, "entry") ~= nil then
                table.insert(names, frame.entry.name)
            end
        end
        return table.concat(names, ",")
    end
    test.assertContains(shownNames(), "Hammer Smith")

    page.missingPicker.scripts.OnClick(page.missingPicker, "LeftButton")
    local level
    local _, menuRow
    for _, menuRow in ipairs(page.menu.rows) do
        if menuRow.shown and string.find(menuRow.label.text, "Level 50 (→ ", 1, true) == 1 then
            level = menuRow
        end
    end
    test.assertTrue(level ~= nil)
    level.scripts.OnClick(level, "LeftButton")

    -- Zap is missing level 50; Hammer has it, so he's filtered out.
    test.assertContains(shownNames(), "Zap Arcane")
    test.assertEqual(nil, string.find(shownNames(), "Hammer Smith", 1, true))
    test.assertContains(page.footer.text, "missing: Level 50")
    test.assertTrue(page.chip.shown)

    page.chip.clear.scripts.OnClick(page.chip.clear, "LeftButton")
    test.assertFalse(page.chip.shown)
    test.assertContains(page.footer.text, "Ready")
    test.assertContains(shownNames(), "Hammer Smith")
end)

-- Members (rank 3) need a day in the guild and the rules read; returns the
-- rules item.
local function memberRules(addon)
    local _, partition, normalizer = addon.rosterController:QuietContext()
    local officer = normalizer:Key("Tool Box")
    local requirements = addon.RankRequirements.Create(partition:GetRankRequirements(), {
        isOfficer = function(key)
            return key == officer
        end,
    })
    requirements:SetAutomated(3, "char-guild-days", true, 1, "Member", officer, 1)
    return requirements:Add(3, "Read the rules", "check", "Member", officer, 1)[1]
end

test.test("rank management: a row shows the player beside the list, on the Rank tab, where an officer ticks", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    memberRules(addon)
    test.assertTrue(addon.agfWindow:Open())
    addon.agfWindow:ShowPage("rank")
    local hammer
    local _, frame
    for _, frame in ipairs(addon.rankPage.list:Shown()) do
        if frame.shown and rawget(frame, "entry") ~= nil and frame.entry.name == "Hammer Smith" then
            hammer = frame
        end
    end
    test.assertTrue(hammer ~= nil)
    hammer.scripts.OnClick(hammer, "LeftButton")

    test.assertEqual("rank", addon.agfWindow:Page())
    local detail = addon.rankPage.detail
    test.assertEqual("Hammer Smith", detail.name.text)
    test.assertEqual("rank", detail.tabs:Selected())
    test.assertContains(detail.lines[1].text, "Due")
    local rules = detail.rankRows[2]
    test.assertEqual("Read the rules", rules.label.text)
    rules.box.scripts.OnClick(rules.box, "LeftButton")
    test.assertContains(detail.lines[1].text, "Ready")
    test.assertTrue(detail.rankRows[2].box:IsChecked())
end)

test.test("rank management: the Requirements tab edits a rank's requirements through the saved store", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    test.assertTrue(addon.agfWindow:Open())
    addon.agfWindow:ShowPage("rank")
    local page = addon.rankPage
    page.tabs.tabs[3].scripts.OnClick(page.tabs.tabs[3], "LeftButton")
    local editor = page.editor
    test.assertContains(editor.rankRows[1].label.text, "→ ")
    test.assertEqual("None", editor.rankRows[1].count.text)
    local rank = editor.rankRows[1].rank

    -- Turn on the level check, then add an officer check.
    local level
    local _, row
    for _, row in ipairs(editor.automatedRows) do
        if row.line.kind == "level" then
            level = row
        end
    end
    level.toggle.scripts.OnClick(level.toggle, "LeftButton")
    editor.add.scripts.OnClick(editor.add, "LeftButton")
    editor.prompt.single:SetValue("Read the rules")
    editor.prompt.save.scripts.OnClick(editor.prompt.save, "LeftButton")

    local _, partition = addon.rosterController:QuietContext()
    local requirements = addon.RankRequirements.Create(partition:GetRankRequirements(), {})
    local items = requirements:Items(rank)
    test.assertEqual(2, #items)
    test.assertEqual("level", items[1].kind)
    test.assertEqual("Read the rules", items[2].label)
    test.assertEqual("2 requirements", editor.rankRows[1].count.text)
    test.assertTrue(level.toggle:IsOn())
end)

test.test("rank management: the Friends page's player panel has the Rank tab too", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    memberRules(addon)
    local _, partition, normalizer = addon.rosterController:QuietContext()
    test.assertTrue(addon.agfWindow:Open())
    addon.agfWindow:ShowPage("friends", partition:GetCharacter(normalizer:Key("Hammer Smith")).player)
    local detail = addon.friendsPage.detail

    test.assertEqual("Hammer Smith", detail.name.text)
    test.assertTrue(detail.tabs.tabs[5].shown)
    detail.tabs.tabs[5].scripts.OnClick(detail.tabs.tabs[5], "LeftButton")
    local rules = detail.rankRows[2]
    rules.box.scripts.OnClick(rules.box, "LeftButton")
    test.assertContains(detail.lines[1].text, "Ready")
end)

test.test("rank management: an officer demoted while it's open leaves it, and Friends drops the Rank tab", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    memberRules(addon)
    local _, partition, normalizer = addon.rosterController:QuietContext()
    test.assertTrue(addon.agfWindow:Open())
    addon.agfWindow:ShowPage("rank")
    test.assertEqual("rank", addon.agfWindow:Page())

    -- Demoted: the next roster scan moves the window off Rank management.
    world.officerRanks = { [0] = true }
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world, 5)
    test.assertFalse(addon.agfWindow:ModuleShown("rank"))
    test.assertFalse(addon.agfWindow:Page() == "rank")

    -- Back to officer, on Friends with Hammer's Rank tab: demoted, it goes.
    world.officerRanks = { [0] = true, [1] = true }
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    addon.agfWindow:ShowPage("friends", partition:GetCharacter(normalizer:Key("Hammer Smith")).player)
    local detail = addon.friendsPage.detail
    test.assertTrue(detail.tabs.tabs[5].shown)
    world.officerRanks = { [0] = true }
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world, 5)
    test.assertEqual("Hammer Smith", detail.name.text)
    test.assertFalse(detail.tabs.tabs[5].shown)
end)

test.test("rank management: a member sees their own Rank tab, read-only, and nobody else's", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Hammer Smith")
    fakeFrames.install(world.environment)
    memberRules(addon)
    test.assertTrue(addon.agfWindow:Open())
    local page = addon.rosterPage
    local hammer = rosterCard(page, "Hammer Smith")
    hammer.scripts.OnClick(hammer, "LeftButton")
    local detail = page.detail
    test.assertTrue(detail.tabs.tabs[5].shown)
    detail.tabs.tabs[5].scripts.OnClick(detail.tabs.tabs[5], "LeftButton")
    test.assertEqual("Only officers can change this checklist.", detail.lines[2].text)
    local rules = detail.rankRows[2]
    rules.box.scripts.OnClick(rules.box, "LeftButton")
    test.assertFalse(detail.rankRows[2].box:IsChecked())

    local zap = rosterCard(page, "Zap Arcane")
    zap.scripts.OnClick(zap, "LeftButton")
    test.assertFalse(detail.tabs.tabs[5].shown)
    test.assertEqual("characters", detail.tabs:Selected())
end)

test.test("rank management: All players lists the guild's players, Not yet counting down", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    -- Members (rank 3) need level 50, with no time requirement: Zap Arcane
    -- (level 30) isn't due.
    local _, partition, normalizer = addon.rosterController:QuietContext()
    local officer = normalizer:Key("Tool Box")
    local requirements = addon.RankRequirements.Create(partition:GetRankRequirements(), {
        isOfficer = function(key)
            return key == officer
        end,
    })
    requirements:SetAutomated(3, "level", true, 50, "Member", officer, 1)
    test.assertTrue(addon.agfWindow:Open())
    addon.agfWindow:ShowPage("rank")
    local page = addon.rankPage
    local tab = page.tabs.tabs[2]
    test.assertContains(tab.label.text, "All players (")
    tab.scripts.OnClick(tab, "LeftButton")

    local texts = {}
    local _, frame
    for _, frame in ipairs(page.list:Shown()) do
        if frame.shown and rawget(frame, "entry") ~= nil then
            table.insert(texts, frame.entry.name .. ": " .. frame.entry.statusText)
        end
    end
    test.assertContains(table.concat(texts, ", "), "Zap Arcane: Not yet")
    test.assertContains(page.footer.text, " players · ")
end)

-- Friends -----------------------------------------------------------------------

test.test("friends: the page is built on show, and a pinned Friend is starred", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)

    test.assertTrue(addon.agfWindow:Open("friends"))
    test.assertEqual("friends", addon.agfWindow:Page())
    local page = addon.friendsPage
    test.assertTrue(page ~= nil)
    test.assertTrue(page.cards[1].empty)

    -- Pinning Hammer Smith through the picker: the user isn't offered.
    click(page.cards[1])
    test.assertTrue(page:PickerOpen())
    local hammer, tool
    local index
    for index = 1, #page.picker.rows do
        local row = page.picker.rows[index]
        if row.shown and row.entry.name == "Hammer Smith" then
            hammer = row
        elseif row.shown and row.entry.name == "Tool Box" then
            tool = row
        end
    end
    test.assertEqual(nil, tool)
    click(hammer)
    test.assertEqual("Hammer Smith", page.cards[1].name.text)
    -- The detail panel shows Hammer from saved data and the roster.
    test.assertEqual("Hammer Smith", page.detail.name.text)
    test.assertEqual("Friend", page.detail.badge.text)
    test.assertTrue(page.detail.tiles[1].shown)
    test.assertEqual("Discord", page.detail.view.tiles[1].label)
    -- Its tabs: Hammer and the alt Bolt, and the Log from the old panel.
    test.assertEqual("Characters · 2", page.detail.tabs.tabs[1].label.text)
    local cardName = string.gsub(string.gsub(page.detail.characterCards[1].name.text, "|c%x%x%x%x%x%x%x%x", ""), "|r", "")
    test.assertEqual("Hammer Smith", cardName)
    test.assertTrue(page.detail.view.logRows[1] ~= nil)

    -- Hammer's alt Bolt shares the Friend tier, with Guild Greet's perks.
    local _, partition, normalizer = addon.rosterController:QuietContext()
    test.assertEqual(1, #partition:GetFriends())
    test.assertTrue(addon.guildGreet:HasPerks(normalizer:Key("Bolt Smith")))
    test.assertFalse(addon.guildGreet:HasPerks(normalizer:Key("Zap Arcane")))

    -- Shown again, the page is built again.
    addon.agfWindow:ShowPage("lfg")
    addon.agfWindow:ShowPage("friends")
    test.assertEqual("Hammer Smith", page.cards[1].name.text)
end)

test.test("roster: Open in Guild Fellowship on a guildmate's menu opens the Guild Roster on their player", function()
    local profile = fixtures.PROFILES[1]
    local world = fixtures.newEnvironment(profile, { guild = guild(profile), playerName = "Tool Box" })
    world.playerLevel = TOP_LEVEL[profile]
    local callbacks = {}
    world.environment.Menu = {
        ModifyMenu = function(tag, callback)
            callbacks[tag] = callback
        end,
    }
    fixtures.joinChannel(fixtures.newChannel(), world)
    local addon = fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world)
    fakeFrames.install(world.environment)
    test.assertTrue(callbacks.MENU_UNIT_FRIEND ~= nil)

    local root = { buttons = {} }
    function root:CreateButton(text, onClick)
        table.insert(self.buttons, { text = text, onClick = onClick })
    end
    -- Bolt Smith is Hammer Smith's alt; someone outside the guild gets nothing.
    callbacks.MENU_UNIT_FRIEND(nil, root, { name = "Bolt Smith" })
    callbacks.MENU_UNIT_FRIEND(nil, root, { name = "Nobody Here" })
    test.assertEqual(1, #root.buttons)
    root.buttons[1].onClick()

    test.assertTrue(addon.agfWindow:IsOpen())
    test.assertEqual("roster", addon.agfWindow:Page())
    local _, partition, normalizer = addon.rosterController:QuietContext()
    test.assertEqual(partition:GetCharacter(normalizer:Key("Bolt Smith")).player, addon.rosterPage:Selected())
end)

test.test("greetings: 🗑 asks Delete? first, and an empty category says it won't prompt", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    test.assertTrue(addon.agfWindow:Open("greetings"))
    local page = addon.greetingsPage
    local library = addon.guildGreet:Library()
    click(page.categories.buttons[2])
    local count = #library:Greetings("login")

    -- The first click turns 🗑 into a red Delete?; nothing is deleted.
    local row = page.rows[1]
    row.scripts.OnEnter(row)
    click(row.delete)
    test.assertTrue(row.confirm.shown)
    test.assertFalse(row.delete.shown)
    test.assertEqual("Delete?", row.confirm.label.text)
    test.assertEqual(count, #library:Greetings("login"))
    -- Left alone, it goes back to 🗑 after 5 seconds.
    fixtures.runTimers(world, 6)
    test.assertFalse(row.confirm.shown)
    test.assertEqual(count, #library:Greetings("login"))

    -- A second click deletes.
    click(row.delete)
    click(row.confirm)
    test.assertEqual(count - 1, #library:Greetings("login"))
    test.assertFalse(row.confirm.shown)

    -- Down to the last one, then none.
    while #library:Greetings("login") > 1 do
        library:Remove("login", 1)
    end
    page:Refresh()
    click(page.rows[1].delete)
    test.assertEqual("Delete? (last one)", page.rows[1].confirm.label.text)
    click(page.rows[1].confirm)
    test.assertEqual(0, #library:Greetings("login"))
    test.assertTrue(page.empty.shown)
    test.assertEqual("No Login greetings yet. You won't get login prompts until you add one.", page.empty.text)
    test.assertTrue(page.add.shown)
    test.assertFalse(page.rows[1].shown)
    test.assertTrue(page.categories.buttons[2].dotShown)

    -- Join still has greetings: no empty text there.
    click(page.categories.buttons[1])
    test.assertFalse(page.empty.shown)
end)

test.test("greetings: loading deletes saved Long absence greetings and its switch, and the page shows Friends", function()
    local profile = fixtures.PROFILES[1]
    local database = {
        schemaVersion = 4,
        guilds = {},
        greet = {
            greetings = { login = { "Hi {name}" }, longAbsence = { "Ages, {name}!" } },
            lastUsed = { longAbsence = "Ages, {name}!" },
            categories = { longAbsence = false },
        },
    }
    local world = fixtures.newEnvironment(profile, { guild = guild(profile), playerName = "Tool Box",
        database = database })
    world.playerLevel = TOP_LEVEL[profile]
    fixtures.joinChannel(fixtures.newChannel(), world)
    local addon = fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world)

    local greet = world.database.greet
    test.assertEqual(nil, greet.greetings.longAbsence)
    test.assertEqual(nil, greet.lastUsed.longAbsence)
    test.assertEqual(nil, greet.categories.longAbsence)
    test.assertEqual("Hi {name}", greet.greetings.login[1])

    fakeFrames.install(world.environment)
    test.assertTrue(addon.agfWindow:Open("greetings"))
    local page = addon.greetingsPage
    click(page.categories.buttons[4])
    test.assertEqual("Use for friends", page.switchLabel.text)
    test.assertEqual("There you are, {name}!", page.rows[1].text.text)
end)

test.test("greetings: the gear popup holds the greeting settings, and a banner shows when this character is off", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    local window = addon.agfWindow
    test.assertTrue(window:Open("greetings"))
    local page = addon.greetingsPage

    window.gear.scripts.OnClick(window.gear)
    test.assertEqual("Greetings", window:SettingsPopupTitle())
    test.assertTrue(window.infoIcons.greetCharacter ~= nil)
    test.assertTrue(window.infoIcons.greetInInstances ~= nil)
    test.assertTrue(window:Switches("greetHighlightFriends")[1] ~= nil)
    local _, choices = window:PopupRows("greetFor")
    test.assertEqual("My Friends", choices[1].buttons[3].label.text)
    -- The same setting as the AddOns options.
    click(choices[1].buttons[2])
    test.assertEqual(addon.FellowshipStore.GREET_FOR.grouped, addon.settings:Get("greetFor"))
    local actions = window:PopupRows("greetMove")
    click(actions[1])
    test.assertEqual("Done moving", actions[1].label.text)
    window:Close()
    test.assertFalse(addon.settings:IsActive("greetMove"))

    -- Off on this character: the banner, and Turn on.
    test.assertTrue(window:Open("greetings"))
    test.assertFalse(page.banner.shown)
    local switch = window:Switches("greetCharacter")[1]
    click(switch)
    test.assertFalse(addon.settings:Get("greetCharacter"))
    test.assertTrue(page.banner.shown)
    test.assertEqual("Greet prompts are off on Tool Box. Your other characters still get them.", page.banner.text.text)
    click(page.banner.turnOn)
    test.assertTrue(addon.settings:Get("greetCharacter"))
    test.assertFalse(page.banner.shown)
end)

test.test("greetings: the Settings tab's steppers and Slow mode are the AddOns options' settings", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Tool Box")
    fakeFrames.install(world.environment)
    test.assertTrue(addon.agfWindow:Open("greetings"))
    local page = addon.greetingsPage
    click(page.tabs.tabs[2])
    test.assertEqual("settings", page:Tab())

    local minutes = page.steppers.welcomeBackMinutes
    test.assertEqual(addon.settings:Get("welcomeBackMinutes"), minutes:GetValue())
    local before = minutes:GetValue()
    minutes.plus.scripts.OnMouseDown(minutes.plus)
    minutes.plus.scripts.OnMouseUp(minutes.plus)
    test.assertEqual(addon.Widgets.StepValue(before, 1, 5, 1, 120), addon.settings:Get("welcomeBackMinutes"))
    -- Changed elsewhere: the stepper follows.
    addon.settings:Set("greetCap", 7)
    test.assertEqual(7, page.steppers.greetCap:GetValue())
    local box = page.steppers.welcomeCap.field.box
    box:SetText("4")
    box.scripts.OnEnterPressed(box)
    test.assertEqual(4, addon.settings:Get("welcomeCap"))

    -- Tool Box is an officer: the Slow mode card, not the line.
    test.assertTrue(addon.settings:IsEnabled("greetSlowMode"))
    test.assertTrue(page.officerCard.shown)
    test.assertFalse(page.slowModeLine.shown)
    page.officerCard.slider.slider.scripts.OnValueChanged(page.officerCard.slider.slider, 3, true)
    test.assertEqual(3, addon.settings:Get("greetSlowMode"))
    test.assertEqual("3 min", page.officerCard.slider.text.text)
end)

test.test("greetings: a member who isn't an officer sees one line about the guild's Slow mode", function()
    local profile = fixtures.PROFILES[1]
    local world, addon = login(profile, fixtures.newChannel(), "Hammer Smith")
    fakeFrames.install(world.environment)
    test.assertTrue(addon.agfWindow:Open("greetings"))
    local page = addon.greetingsPage
    click(page.tabs.tabs[2])

    test.assertFalse(addon.settings:IsEnabled("greetSlowMode"))
    test.assertFalse(page.officerCard.shown)
    test.assertTrue(page.slowModeLine.shown)
    test.assertEqual(addon.GreetingsEditor.SlowModeLine(addon.settings:Get("greetSlowMode")), page.slowModeLine.text)
end)

test.test("lfg page: linked guilds' groups sit under a Fellowship heading, each with its guild tag", function()
    local ours = listingOf("dungeon", { id = "Tool", purpose = "Stratholme", guild = "Asgard" })
    local theirs = listingOf("questing", { id = "Bolt", purpose = "Duskwood", leader = "Bolt", guild = "Asgard Hall" })
    local other = listingOf("questing", { id = "Zap", purpose = "Westfall", leader = "Zap", guild = "Asgard Hall" })
    local linked = true
    local page = pageWith({ relevant = { ours, theirs }, alts = {}, other = { other } }, {
        headings = function() return linked end,
        guildTag = function(guild) return ({ ["Asgard"] = "AG", ["Asgard Hall"] = "Hall" })[guild] end,
    })

    test.assertTrue(page.sectionLabels[1].shown)
    test.assertEqual("FELLOWSHIP", page.sectionLabels[1].text)
    test.assertTrue(page.largeCards[1].guild.shown)
    test.assertEqual("AG", page.largeCards[1].guild.label.text)
    test.assertEqual("Hall", page.largeCards[2].guild.label.text)
    page:ShowTab("other")
    test.assertTrue(page.sectionLabels[1].shown)
    test.assertEqual("Hall", page.smallCards[1].guild.label.text)
    -- A linked guild's Playing party under Other Parties, with its tag.
    page.groups.playing = { { id = "Kettle", leader = "Kettle", sender = "Kettle-Camelot", size = 2,
        members = { { name = "Kettle" }, { name = "Brew" } }, place = "Duskwood", guild = "Asgard Hall" } }
    local groupsNow = page.groups
    page.options.groups = function() return groupsNow end
    page:Refresh()
    test.assertTrue(page.playingLabel.shown)
    test.assertEqual("Duskwood", page.smallCards[2].purpose.text)
    test.assertEqual("Hall", page.smallCards[2].guild.label.text)

    -- A single guild: no heading, no tags, as it always was.
    linked = false
    page:ShowTab("relevant")
    test.assertFalse(page.sectionLabels[1].shown)
    test.assertFalse(page.largeCards[1].guild.shown)
    test.assertFalse(page.largeCards[2].guild.shown)
end)

test.test("lfg page: no groups, no Fellowship heading", function()
    local page = pageWith({ relevant = {}, alts = {}, other = {} }, {
        headings = function() return true end,
        guildTag = function() return "AG" end,
    })

    test.assertEqual(nil, page.sectionLabels[1])
    test.assertTrue(page.emptyText.shown)
end)


-- Held slots (Accept on an alt) -------------------------------------------------

test.test("lfg listing: a held slot is announced as a member logging over and counts as filled", function()
    local addon = load()
    local listing = addon.LfgListing.Create()
    listing:Start({ kind = "dungeon", dungeon = STRAT }, nil, 100, true)
    local party = { { name = "Tool", classToken = "WARRIOR", level = 60, role = "tank", isPlayer = true },
        { name = "Zap", classToken = "MAGE", level = 59, role = "dps" } }
    test.assertTrue(listing:HoldSlot({ name = "Ember", role = "healer", classToken = "PRIEST", level = 59 }))
    local fields = listing:Announcement(party)
    test.assertEqual(3, fields.s)
    test.assertEqual("Ember", fields.mb[3].n)
    test.assertEqual(true, fields.mb[3].h)
    test.assertEqual(nil, fields.mb[1].h)
    test.assertEqual(1, #fields.r)
    test.assertEqual("dps", fields.r[1], "the healer slot is held")
    test.assertTrue(addon.LfgProtocol.IsValid(addon.LfgProtocol.Listing(fields)))
    test.assertEqual(1, #listing:HeldSlots())

    -- Once the alt joins, it's one member, not two.
    table.insert(party, { name = "Ember", classToken = "PRIEST", level = 59, role = "healer" })
    fields = listing:Announcement(party)
    test.assertEqual(3, fields.s)
    test.assertEqual(nil, fields.mb[3].h)

    table.remove(party, 3)
    test.assertTrue(listing:ReleaseSlot("Ember"))
    test.assertFalse(listing:ReleaseSlot("Ember"))
    fields = listing:Announcement(party)
    test.assertEqual(2, fields.s)
    test.assertEqual(2, #fields.r)

    listing:HoldSlot({ name = "Ember", role = "healer" })
    listing:End()
    test.assertEqual(0, #listing:HeldSlots())
end)

test.test("lfg listing: only a dungeon listing holds slots", function()
    local addon = load()
    local listing = addon.LfgListing.Create()
    test.assertFalse(listing:HoldSlot({ name = "Ember" }), "not listed")
    listing:Start({ kind = "other", text = "Gold run" }, nil, 100)
    test.assertFalse(listing:HoldSlot({ name = "Ember" }))
    test.assertEqual(1, listing:Announcement({ { name = "Tool", isPlayer = true } }).s)
end)

test.test("lfg listing: a hold needs a seat left, and another dungeon reopens the held slots", function()
    local addon = load()
    local listing = addon.LfgListing.Create()
    listing:Start({ kind = "dungeon", dungeon = STRAT }, nil, 100, true)
    test.assertTrue(listing:HoldSlot({ name = "Ember" }, 4))
    test.assertFalse(listing:HoldSlot({ name = "Mend" }, 4), "four members and Ember's hold fill it")
    test.assertTrue(listing:HoldSlot({ name = "Ember" }, 4), "Ember's again replaces it")
    test.assertEqual(1, #listing:HeldSlots())

    test.assertTrue(listing:Update({ kind = "dungeon", dungeon = STRAT }, "need boots"))
    test.assertEqual(1, #listing:HeldSlots(), "a note-only edit keeps it")
    test.assertTrue(listing:Update({ kind = "dungeon", dungeon = { id = "scholo", name = "Scholomance",
        minLevel = 58, maxLevel = 60 } }, nil))
    test.assertEqual(0, #listing:HeldSlots())
end)

test.test("lfg relevance: a held slot counts as filled on the board", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    local message = listingMessage(addon, { r = { "dps" }, s = 3, mb = {
        { n = "Tool", c = "WARRIOR", l = 60, r = "tank" },
        { n = "Ember", c = "PRIEST", l = 59, r = "healer", h = true },
        { n = "Zap", c = "MAGE", l = 59, r = "dps" },
    } })
    test.assertTrue(addon.LfgProtocol.IsValid(message))
    test.assertFalse(addon.LfgProtocol.IsValid(listingMessage(addon, { mb = { { n = "Tool", h = 1 } } })))
    board:OnListing(message, "tool", "Tool-Camelot", 100)
    local heard = board:Listings(100)[1]
    test.assertEqual(true, heard.members[2].holding)
    test.assertEqual(nil, heard.members[1].holding)
    test.assertEqual(3, heard.size)
    test.assertFalse(addon.LfgRelevance.Fits(heard, { level = 59, roles = { "healer" } }))
    test.assertTrue(addon.LfgRelevance.Fits(heard, { level = 59, roles = { "dps" } }))
end)

-- Party identity (v1.4.1) -------------------------------------------------------

test.test("lfg protocol: pi, di and sh are optional listing fields; pi rides on the end", function()
    local addon = load()
    local protocol = addon.LfgProtocol

    test.assertTrue(protocol.IsValid(listingMessage(addon, { pi = "Tool-Camelot@100", di = "strat", sh = true })))
    test.assertTrue(protocol.IsValid(listingMessage(addon, { di = 12 })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { pi = 7 })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { sh = false })))
    test.assertFalse(protocol.IsValid(listingMessage(addon, { k = "other", p = "Gold", r = "nil", di = "strat" })))
    test.assertEqual("bad party id", protocol.Problem(listingMessage(addon, { pi = "" })))
    test.assertEqual("Tool-Camelot@100", protocol.End(true, "Tool-Camelot@100").pi)
    test.assertTrue(protocol.IsValid(protocol.End(true, "Tool-Camelot@100")))
    test.assertFalse(protocol.IsValid(protocol.End(true, 5)))
end)

test.test("lfg listing: the party ID, dungeon id and shared flag are announced and kept", function()
    local addon = load()
    local listing = addon.LfgListing.Create()
    local members = { { name = "Tool", role = "dps", isPlayer = true } }

    test.assertTrue(listing:Start({ kind = "dungeon", dungeon = { id = "strat", name = "Stratholme",
        minLevel = 58, maxLevel = 60 } }, nil, 100, false, nil, nil, "Tool-Camelot"))
    listing:SetShared(true)
    local fields = listing:Announcement(members)
    test.assertEqual("Tool-Camelot@100", fields.pi)
    test.assertEqual("strat", fields.di)
    test.assertEqual(true, fields.sh)
    test.assertEqual("Tool-Camelot@100", listing:PartyId())
    -- Becoming a party keeps the ID.
    test.assertTrue(listing:Update({ kind = "raid" }, nil))
    test.assertEqual("Tool-Camelot@100", listing:Announcement(members).pi)
    -- A listing taken over keeps the party ID and the shared flag.
    local taken = addon.LfgListing.Create()
    test.assertTrue(taken:Start({ kind = "raid" }, nil, 200, true, nil, { partyId = "Tool-Camelot@100", shared = true },
        "Bolt-Camelot"))
    local carried = taken:Announcement(members)
    test.assertEqual("Tool-Camelot@100", carried.pi)
    test.assertEqual(true, carried.sh)
    -- A fresh start resets both; an unshared listing says nothing of sh.
    test.assertTrue(taken:Start({ kind = "raid" }, nil, 300, true, nil, nil, "Bolt-Camelot"))
    test.assertEqual("Bolt-Camelot@300", taken:PartyId())
    test.assertEqual(nil, taken:Announcement(members).sh)
    -- An id a message can't carry is left off rather than spoiling the listing.
    local odd = addon.LfgListing.Create()
    odd:Start({ kind = "dungeon", dungeon = { id = { 1 }, name = "X", minLevel = 1, maxLevel = 5 } }, nil, 1, false)
    test.assertEqual(nil, odd:Announcement(members).di)
    test.assertTrue(#addon.LfgListing.NewPartyId(string.rep("k", 200), 1234567890) <= 60)
    listing:End()
    test.assertEqual(nil, listing:PartyId())
end)

test.test("lfg board: a takeover for a known party ID updates one entry and keeps listedAt", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    local pi = "Tool-Camelot@100"

    board:OnListing(listingMessage(addon, { pi = pi, di = "strat", sh = true, mb = partyOf("Tool", "Bolt") }),
        "Tool-Camelot", "Tool-Camelot", 100)
    board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Bolt", "Tool") }), "Bolt-Camelot", "Bolt-Camelot",
        250)
    local listings = board:Listings(250)
    test.assertEqual(1, #listings)
    test.assertEqual("Bolt-Camelot", listings[1].id)
    test.assertEqual("Bolt", listings[1].leader)
    test.assertEqual(100, listings[1].listedAt)
    test.assertEqual(pi, listings[1].partyId)
    test.assertEqual(nil, board:Get("Tool-Camelot", 250))
    test.assertEqual(listings[1], board:Get("Bolt-Camelot", 250))
    test.assertEqual(false, listings[1].shared)
    test.assertEqual(nil, listings[1].dungeonId)
    -- The first lister's fields were carried while they listed.
    board:OnListing(listingMessage(addon, { pi = pi, di = "strat", sh = true }), "Bolt-Camelot", "Bolt-Camelot", 260)
    test.assertEqual("strat", board:Get("Bolt-Camelot", 260).dungeonId)
    test.assertEqual(true, board:Get("Bolt-Camelot", 260).shared)
    test.assertEqual(100, board:Get("Bolt-Camelot", 260).listedAt)
end)

test.test("lfg board: an end from a former lister is ignored; a logoff of one doesn't remove the entry", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    local pi = "Tool-Camelot@100"

    board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Tool", "Bolt") }), "Tool-Camelot", "Tool-Camelot",
        100)
    board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Bolt", "Tool") }), "Bolt-Camelot", "Bolt-Camelot",
        110)
    -- The former lister's end (named by the party ID, or by who they are).
    test.assertFalse(board:OnEnd("Tool-Camelot", false, pi))
    test.assertFalse(board:OnEnd("Tool-Camelot", true))
    test.assertEqual(1, #board:Listings(110))
    -- A logoff is looked at the way the add-on does: only a current lister's entry goes.
    test.assertEqual(nil, board:Get("Tool-Camelot", 110))
    test.assertEqual("Bolt-Camelot", board:Get("Bolt-Camelot", 110).id)
    -- The current lister's end removes it, and the ended record is theirs.
    test.assertTrue(board:OnEnd("Bolt-Camelot", true, pi))
    test.assertEqual(0, #board:Listings(110))
    test.assertEqual(pi, board:Ended("Bolt-Camelot").partyId)
    test.assertTrue(board:Gone("Bolt-Camelot"))
    -- Another party's end under the same lister is not this one's.
    board:OnListing(listingMessage(addon, { pi = "Zap-Camelot@5" }), "Zap-Camelot", "Zap-Camelot", 120)
    test.assertFalse(board:OnEnd("Zap-Camelot", false, "Other@1"))
    test.assertEqual(1, #board:Listings(120))
end)

test.test("lfg board: ended records follow the party, and an end that came first keeps listedAt", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    local pi = "Tool-Camelot@100"

    board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Tool", "Bolt") }), "Tool-Camelot", "Tool-Camelot",
        100)
    -- The old leader's end came first (they left the party).
    board:OnEnd("Tool-Camelot", true, pi)
    test.assertEqual(pi, board:Ended("Tool-Camelot").partyId)
    board:OnListing(listingMessage(addon, { pi = pi }), "Bolt-Camelot", "Bolt-Camelot", 300)
    test.assertEqual(100, board:Get("Bolt-Camelot", 300).listedAt)
    test.assertEqual(nil, board:Ended("Tool-Camelot"))
    test.assertEqual(1, #board:Listings(300))
    test.assertTrue(board:HasParty(pi, 300))
    test.assertFalse(board:HasParty("nope", 300))
end)

test.test("lfg board: only a member of a party's listing takes it over by its party ID", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    local pi = "Tool-Camelot@100"
    board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Tool", "Bolt", "Spark") }), "Tool-Camelot",
        "Tool-Camelot", 100)
    board:Ask("Tool-Camelot", "dps", 100)

    -- A guildmate who was never in it: refused, and the Ask stays with Tool.
    test.assertFalse(board:MayList(pi, "Zap-Camelot", "Zap-Camelot", 110))
    test.assertFalse(board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Zap", "Tool") }), "Zap-Camelot",
        "Zap-Camelot", 110))
    test.assertFalse(board:OnListing(listingMessage(addon, { pi = pi, ct = true, mb = partyOf("Tool", "Zap") }),
        "Zap-Camelot", "Zap-Camelot", 111))
    test.assertEqual("Tool-Camelot", board:Party(pi, 111).id)
    test.assertEqual(nil, board:Get("Zap-Camelot", 111))
    test.assertEqual(addon.LfgBoard.PENDING, board:Request("Tool-Camelot").state)
    test.assertFalse(board:OnEnd("Zap-Camelot", false, pi), "nor can they end it")

    -- Spark leaves; Tool's next announcement no longer names him.
    board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Tool", "Bolt") }), "Tool-Camelot", "Tool-Camelot",
        120)
    test.assertFalse(board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Spark", "Tool") }),
        "Spark-Camelot", "Spark-Camelot", 121), "a former member is refused")
    -- Flint joins; once named, he can lead it.
    board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Tool", "Bolt", "Flint") }), "Tool-Camelot",
        "Tool-Camelot", 130)
    test.assertTrue(board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Flint", "Tool", "Bolt") }),
        "Flint-Camelot", "Flint-Camelot", 131))
    test.assertEqual("Flint-Camelot", board:Party(pi, 131).id)
    test.assertEqual(addon.LfgBoard.PENDING, board:Request("Flint-Camelot").state)
    -- The new lister's own heartbeat always counts.
    test.assertTrue(board:MayList(pi, "Flint-Camelot", "Flint-Camelot", 140))
    -- Held as the party was, a listing still shows Bolt, who left, marked
    -- lf; and a slot held for an alt logging over (h) isn't a member yet.
    local held = partyOf("Flint", "Tool", "Bolt", "Alt")
    held[3].lf = true
    held[4].h = true
    test.assertTrue(addon.LfgProtocol.IsValid(listingMessage(addon, { pi = pi, mb = held, s = 4 })))
    board:OnListing(listingMessage(addon, { pi = pi, mb = held, s = 4 }), "Flint-Camelot", "Flint-Camelot", 150)
    test.assertFalse(board:MayList(pi, "Bolt-Camelot", "Bolt-Camelot", 151))
    test.assertFalse(board:MayList(pi, "Alt-Camelot", "Alt-Camelot", 151))
    test.assertTrue(board:MayList(pi, "Tool-Camelot", "Tool-Camelot", 151))
end)

test.test("lfg board: a namesake from another realm can't take a party over, or end its card by naming a member", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    local pi = "Tool-Camelot@100"
    -- Bolt is on Tool's realm; Hammer is from Avalon (the listing says so).
    local members = partyOf("Tool", "Bolt", "Hammer")
    members[3].rm = "Avalon"
    test.assertTrue(addon.LfgProtocol.IsValid(listingMessage(addon, { pi = pi, mb = members, s = 3 })))
    board:OnListing(listingMessage(addon, { pi = pi, mb = members, s = 3 }), "Tool-Camelot", "Tool-Camelot", 100)

    -- Same name, other realm: refused, whichever side the realm is on.
    test.assertFalse(board:MayList(pi, "Bolt-Avalon", "Bolt-Avalon", 110))
    test.assertFalse(board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Bolt", "Tool") }), "Bolt-Avalon",
        "Bolt-Avalon", 110))
    test.assertFalse(board:MayList(pi, "Hammer-Camelot", "Hammer-Camelot", 110))
    test.assertFalse(board:MayList(pi, "Hammer-Elsewhere", "Hammer-Elsewhere", 110))
    test.assertEqual("Tool-Camelot", board:Party(pi, 111).id)
    test.assertFalse(board:OnEnd("Bolt-Avalon", false, pi), "nor can they end it")
    test.assertEqual("Tool-Camelot", board:Party(pi, 111).id)
    -- The real ones pass, realm folded and spaces dropped.
    test.assertTrue(board:MayList(pi, "bolt-camelot", "Bolt-Camelot", 110))
    test.assertTrue(board:MayList(pi, "Hammer-Avalon", "Hammer-Avalon", 110))
    test.assertTrue(board:MayList(pi, "hammer-avalon", "Hammer-Avalon", 110))
    -- A two-part name isn't its first name.
    local two = partyOf("Wand", "Hammer Smith")
    board:OnListing(listingMessage(addon, { pi = "Wand-Camelot@200", mb = two }), "Wand-Camelot", "Wand-Camelot", 120)
    test.assertFalse(board:MayList("Wand-Camelot@200", "Hammer-Camelot", "Hammer-Camelot", 121))
    test.assertTrue(board:MayList("Wand-Camelot@200", "Hammer Smith-Camelot", "Hammer Smith-Camelot", 121))

    -- A party its leader ended by leaving is guarded the same way.
    test.assertTrue(board:OnEnd("Tool-Camelot", true, pi))
    test.assertFalse(board:MayList(pi, "Bolt-Avalon", "Bolt-Avalon", 130))
    test.assertTrue(board:MayList(pi, "Bolt-Camelot", "Bolt-Camelot", 130))
    test.assertTrue(board:MayList(pi, "Hammer-Avalon", "Hammer-Avalon", 130))
end)

test.test("lfg board: a listing with no realm (an older client's) hands off in-realm and never defaults to the asker's realm", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    local pi = "Tool-Camelot@100"
    -- No member has rm, as an older client sends it.
    local plain = partyOf("Tool", "Bolt", "Hammer")
    test.assertTrue(addon.LfgProtocol.IsValid(listingMessage(addon, { pi = pi, mb = plain, s = 3 })))
    board:OnListing(listingMessage(addon, { pi = pi, mb = plain, s = 3 }), "Tool-Camelot", "Tool-Camelot", 100)

    -- A same-realm member takes over, live or after the leader leaves.
    test.assertTrue(board:MayList(pi, "Bolt-Camelot", "Bolt-Camelot", 110))
    -- A forger on another realm naming a member gets no default from
    -- its own realm: a missing rm means the lister's realm, not the asker's.
    test.assertFalse(board:MayList(pi, "Bolt-Evil", "Bolt-Evil", 110))
    test.assertFalse(board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Bolt", "Tool") }), "Bolt-Evil",
        "Bolt-Evil", 110))
    test.assertFalse(board:OnEnd("Bolt-Evil", false, pi))
    test.assertEqual("Tool-Camelot", board:Party(pi, 111).id)
    test.assertTrue(board:OnEnd("Tool-Camelot", true, pi))
    test.assertTrue(board:MayList(pi, "Bolt-Camelot", "Bolt-Camelot", 120))
    test.assertFalse(board:MayList(pi, "Bolt-Evil", "Bolt-Evil", 120))
end)

test.test("lfg board: a party's Asks move on only to a new lister of the same name and realm", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    local pi = "Tool-Camelot@100"
    board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Tool", "Bolt") }), "Tool-Camelot", "Tool-Camelot", 100)
    board:Ask("Tool-Camelot", "dps", 100)
    test.assertFalse(board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Bolt", "Tool") }), "Bolt-Avalon",
        "Bolt-Avalon", 110))
    test.assertEqual(addon.LfgBoard.PENDING, board:Request("Tool-Camelot").state)
    test.assertTrue(board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Bolt", "Tool") }), "Bolt-Camelot",
        "Bolt-Camelot", 120))
    test.assertEqual(addon.LfgBoard.PENDING, board:Request("Bolt-Camelot").state)
end)

test.test("lfg board: a party whose leader left goes on only with a member of its listing", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    local pi = "Tool-Camelot@100"
    board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Tool", "Bolt") }), "Tool-Camelot", "Tool-Camelot",
        100)
    test.assertTrue(board:OnEnd("Tool-Camelot", true, pi))

    test.assertFalse(board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Zap") }), "Zap-Camelot",
        "Zap-Camelot", 110))
    test.assertEqual(0, #board:Listings(110))
    test.assertTrue(board:OnListing(listingMessage(addon, { pi = pi, mb = partyOf("Bolt") }), "Bolt-Camelot",
        "Bolt-Camelot", 120))
    test.assertEqual(100, board:Party(pi, 120).listedAt)
    -- A party gone quiet is nobody's to guard: its ID can be listed again.
    test.assertTrue(board:MayList(pi, "Zap-Camelot", "Zap-Camelot", 120 + addon.LfgBoard.STALE_SECONDS))
end)

test.test("lfg board: v1.4.0-shaped listings (no party ID) still key by sender", function()
    local addon = load()
    local board = addon.LfgBoard.Create()

    board:OnListing(listingMessage(addon), "Tool-Camelot", "Tool-Camelot", 100)
    board:OnListing(listingMessage(addon), "Bolt-Camelot", "Bolt-Camelot", 100)
    test.assertEqual(2, #board:Listings(100))
    board:OnListing(listingMessage(addon, { no = "Again" }), "Tool-Camelot", "Tool-Camelot", 160)
    test.assertEqual(2, #board:Listings(100))
    test.assertEqual(100, board:Get("Tool-Camelot", 160).listedAt)
    test.assertEqual(nil, board:Get("Tool-Camelot", 160).partyId)
    -- v1.4.0 never says whether it's shared: unknown, not "no".
    test.assertEqual(nil, board:Get("Tool-Camelot", 160).shared)
    -- A lister who starts sending a party ID (an upgrade mid-listing) keeps one entry.
    board:OnListing(listingMessage(addon, { pi = "Tool-Camelot@100", mb = { { n = "Tool", c = "WARRIOR", l = 60, r = "dps" }, { n = "Zap", c = "MAGE", l = 60, r = "dps" } } }), "Tool-Camelot", "Tool-Camelot", 170)
    test.assertEqual(false, board:Get("Tool-Camelot", 170).shared)
    test.assertEqual(2, #board:Listings(170))
    test.assertEqual(100, board:Get("Tool-Camelot", 170).listedAt)
    board:OnEnd("Bolt-Camelot", true)
    test.assertEqual(1, #board:Listings(170))
    test.assertEqual("Bolt-Camelot", board:Ended("Bolt-Camelot").id)
    -- A request to the old lister goes on with the new one.
    board:Ask("Tool-Camelot", "dps", 170)
    board:OnListing(listingMessage(addon, { pi = "Tool-Camelot@100" }), "Zap-Camelot", "Zap-Camelot", 175)
    test.assertEqual(nil, board:Request("Tool-Camelot", 175))
    test.assertEqual("pending", board:Request("Zap-Camelot", 175).state)
    -- A Playing party replaces the lister's listing.
    board:OnParty(addon.LfgProtocol.Party({ { name = "Zap" }, { name = "Bolt" } }, "Duskwood"), "Zap-Camelot",
        "Zap-Camelot", 180)
    test.assertEqual(0, #board:Listings(180))
end)

test.test("lfg board: a pending request moves on with the party even over the new lister's old answer", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    -- Zap declined an earlier ask of mine.
    board:Ask("Zap-Camelot", "dps", 50)
    board:OnAnswer("Zap-Camelot", "declined")
    board:OnListing(listingMessage(addon, { pi = "Tool-Camelot@100", mb = { { n = "Tool", c = "WARRIOR", l = 60, r = "dps" }, { n = "Zap", c = "MAGE", l = 60, r = "dps" } } }), "Tool-Camelot", "Tool-Camelot", 100)
    board:Ask("Tool-Camelot", "dps", 110)
    board:OnListing(listingMessage(addon, { pi = "Tool-Camelot@100" }), "Zap-Camelot", "Zap-Camelot", 120)
    test.assertEqual("pending", board:Request("Zap-Camelot", 120).state)
    test.assertEqual(nil, board:Request("Tool-Camelot", 120))
    -- A pending one the new lister already holds stays.
    board:OnListing(listingMessage(addon, { pi = "Bolt-Camelot@1", mb = { { n = "Bolt", c = "MAGE", l = 60, r = "dps" }, { n = "Hammer", c = "WARRIOR", l = 60, r = "tank" } } }), "Bolt-Camelot", "Bolt-Camelot", 130)
    board:OnAnswer("Zap-Camelot", "declined")
    board:Ask("Bolt-Camelot", "dps", 131)
    board:Ask("Hammer-Camelot", "tank", 131)
    test.assertTrue(board:OnListing(listingMessage(addon, { pi = "Bolt-Camelot@1" }), "Hammer-Camelot", "Hammer-Camelot", 140))
    test.assertEqual("tank", board:Request("Hammer-Camelot", 140).role)
end)

-- Stray asks, nudge replies and the contact claim (PRD #550, issue #557) --------------

test.test("lfg protocol: the answer moved names the party's lister; the contact claim may name its guild", function()
    local protocol = load().LfgProtocol

    test.assertTrue(protocol.IsValid(protocol.Answer(protocol.MOVED, "Hammer-Camelot")))
    test.assertFalse(protocol.IsValid(protocol.Answer(protocol.MOVED)))
    test.assertFalse(protocol.IsValid(protocol.Answer(protocol.MOVED, "")))
    -- The old answers take no `to`, and v1.4.0 never knew moved.
    test.assertTrue(protocol.IsValid(protocol.Answer("invited")))
    test.assertFalse(protocol.IsValid(protocol.Answer("invited", "Hammer-Camelot")))
    test.assertEqual(nil, protocol.ANSWERS.moved)
    test.assertEqual("bad fields", protocol.Problem(protocol.Answer(protocol.MOVED)))

    local claim = protocol.Contact("Anvil Forge")
    test.assertTrue(protocol.IsValid(claim))
    claim.g = "Knights of Camelot"
    test.assertTrue(protocol.IsValid(claim))
    claim.g = 7
    test.assertFalse(protocol.IsValid(claim))
end)

test.test("lfg reach: the contact claim is routed over the Fellowship channel from a linked guild only", function()
    local reach = load().LfgReach
    local facts = { ours = "Asgard", linked = { Asgard = true, ["Asgard Hall"] = true } }
    local claim = { v = 1, t = "lfg-contact", ld = "Anvil", g = "Asgard Hall" }

    local scope, guild = reach.Classify(claim, reach.ROUTE_CHANNEL, facts)
    test.assertEqual(reach.FELLOWSHIP, scope)
    test.assertEqual("Asgard Hall", guild)
    claim.g = "Asgard"
    test.assertEqual(nil, reach.Classify(claim, reach.ROUTE_CHANNEL, facts), "our own guild's copy comes by the guild")
    claim.g = "Strangers"
    test.assertEqual(nil, reach.Classify(claim, reach.ROUTE_CHANNEL, facts))
    claim.g = nil
    test.assertEqual(nil, reach.Classify(claim, reach.ROUTE_CHANNEL, facts))
    -- Never to partners, and never an end for them.
    test.assertEqual(nil, reach.ToPartners("lfg-contact", { shared = true, on = true, connected = 1, room = true }, true))
    test.assertEqual(nil, reach.Classify(claim, reach.ROUTE_GREATER, facts))
end)

test.test("lfg board: a pending Ask to join follows the party to its new lister, once or twice at most", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    board:Ask("tool", "healer", 100, "strat")
    test.assertEqual(nil, board:OnMoved("zap", "hammer"), "no request of the answerer's")
    test.assertEqual(nil, board:OnMoved("tool", "tool"))

    local request = board:OnMoved("tool", "hammer")
    test.assertEqual("healer", request.role)
    test.assertEqual("strat", request.dungeon)
    test.assertEqual("pending", board:Request("hammer", 101).state)
    test.assertEqual("pending", board:Request("tool", 101).state, "the card the board still holds stays pending")
    -- Asked once of the same lister; answered once by whoever answers.
    test.assertEqual(nil, board:OnMoved("tool", "hammer"))
    test.assertTrue(board:OnAnswer("hammer", "invited"))
    test.assertEqual("accepted", board:Request("tool", 101).state)
    test.assertEqual(nil, board:OnMoved("tool", "bolt"), "an answered request doesn't move")

    -- A board that already moved the request to the new lister still asks them.
    local late = addon.LfgBoard.Create()
    late:Ask("tool", "dps", 100)
    late.requests.hammer = late.requests.tool
    late.requests.tool = nil
    late.requests.hammer.movedFrom = "tool"
    test.assertEqual("dps", late:OnMoved("tool", "hammer").role)
    -- Passed on again and again, it stops.
    local hops = addon.LfgBoard.Create()
    hops:Ask("a", "dps", 100)
    test.assertTrue(hops:OnMoved("a", "b") ~= nil)
    test.assertTrue(hops:OnMoved("b", "c") ~= nil)
    test.assertEqual(nil, hops:OnMoved("c", "d"))
end)

test.test("lfg board: a contact's listing never takes the party back from the leader who lists it now", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    local contact = listingMessage(addon, { pi = "tool@1", ct = true, mb = partyOf("Anvil", "Tool") })
    local leader = listingMessage(addon, { pi = "tool@1", mb = partyOf("Anvil", "Tool") })
    board:OnListing(contact, "tool", "Tool", 100)
    board:OnListing(leader, "anvil", "Anvil", 110)
    test.assertEqual("anvil", board:Listings(111)[1].id)
    -- The contact's copy arrives late, over another route: the leader's stays.
    board:OnListing(contact, "tool", "Tool", 112)
    local listings = board:Listings(113)
    test.assertEqual(1, #listings)
    test.assertEqual("anvil", listings[1].id)
    test.assertFalse(listings[1].contact)
    test.assertFalse(board:OnEnd("tool", false, "tool@1"), "the contact's end changes nothing either")
    test.assertEqual(1, #board:Listings(114))
    -- Once the leader's listing has gone quiet, the contact's counts again.
    board:OnListing(contact, "tool", "Tool", 112 + addon.LfgBoard.STALE_SECONDS)
    test.assertEqual("tool", board:Listings(113 + addon.LfgBoard.STALE_SECONDS)[1].id)
    -- A contact's listing is still the party's when no leader's is there.
    local fresh = addon.LfgBoard.Create()
    fresh:OnListing(contact, "tool", "Tool", 100)
    test.assertTrue(fresh:Listings(101)[1].contact)
end)

test.test("lfg board: the entry now listing a party is found for a nudge reply, even after the lead passed", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    board:OnListing(listingMessage(addon, { pi = "tool@1", li = "i1", mb = partyOf("Tool", "Hammer") }), "tool",
        "Tool-Camelot", 100)
    local nudged = board:Listings(101)[1]
    board:OnListing(listingMessage(addon, { pi = "tool@1", li = "i1" }), "hammer", "Hammer-Camelot", 110)
    local current = board:Current(nudged, 111)
    test.assertEqual("Hammer-Camelot", current.sender)
    test.assertEqual("i1", current.instance)
    -- Ended, or gone stale: nothing; a listing with no party ID is its lister's.
    test.assertEqual(nil, board:Current(nudged, 111 + addon.LfgBoard.STALE_SECONDS))
    board:OnListing(listingMessage(addon), "zap", "Zap-Camelot", 200)
    test.assertEqual("Zap-Camelot", board:Current(board:Get("zap", 201), 201).sender)
    board:OnEnd("zap", false)
    test.assertEqual(nil, board:Current({ id = "zap" }, 202))
end)

test.test("lfg nudge policy: a group is the same appearance when its lead passes", function()
    local addon = test.newAddon("Core/LfgReach.lua", "Core/LfgNudgePolicy.lua")
    local policy = addon.LfgNudgePolicy.Create()
    local facts = { fits = true, own = false, enabled = true, now = 100 }
    local before = { id = "tool", partyId = "tool@1", listedAt = 50, scope = "fellowship" }
    local after = { id = "hammer", partyId = "tool@1", listedAt = 50, scope = "fellowship" }
    test.assertEqual(addon.LfgNudgePolicy.NOW, policy:Decide(before, facts))
    policy:Nudged(before)
    test.assertEqual(addon.LfgNudgePolicy.NEVER, policy:Decide(after, facts))
    policy:Ignore(after)
    test.assertEqual(addon.LfgNudgePolicy.NEVER, policy:Decide(before, facts))
    -- A listing with no party ID is its lister's, as ever.
    test.assertEqual(addon.LfgNudgePolicy.NOW, policy:Decide({ id = "zap", listedAt = 50 }, facts))
end)

test.test("lfg board: a pending request never moves to a non-member's listing of the party's ID", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    board:OnListing(listingMessage(addon, { pi = "Tool-Camelot@100" }), "Tool-Camelot", "Tool-Camelot", 100)
    board:Ask("Tool-Camelot", "dps", 110)
    board:OnListing(listingMessage(addon, { pi = "Tool-Camelot@100" }), "Zap-Camelot", "Zap-Camelot", 120)
    test.assertEqual(nil, board:Request("Zap-Camelot", 120), "the request didn't follow a stranger")
    -- A Moved answer can't pull a request the board never moved from the answerer.
    local late = addon.LfgBoard.Create()
    late:Ask("tool", "dps", 100)
    late.requests.hammer = late.requests.tool
    late.requests.tool = nil
    test.assertEqual(nil, late:OnMoved("tool", "hammer"))
end)
