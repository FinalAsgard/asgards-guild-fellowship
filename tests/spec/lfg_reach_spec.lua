local test = require("tests.test_helper")

local function load()
    return test.newAddon("Core/LfgProtocol.lua", "Core/LfgReach.lua")
end

local LINKED = { ["Asgard"] = true, ["Asgard Hall"] = true }

-- Outgoing --------------------------------------------------------------------------

test.test("lfg reach: a message always goes to the guild; listings and ends reach linked guilds too", function()
    local reach = load().LfgReach

    -- A single guild: the guild only, whatever the type.
    local single = reach.Outgoing("lfg-listing", false)
    test.assertTrue(single.guild)
    test.assertFalse(single.fellowship)
    test.assertFalse(reach.Outgoing("lfg-end", false).fellowship)

    -- Linked: listings and their ends go over the Fellowship's channel too.
    test.assertTrue(reach.Outgoing("lfg-listing", true).guild)
    test.assertTrue(reach.Outgoing("lfg-listing", true).fellowship)
    test.assertTrue(reach.Outgoing("lfg-end", true).fellowship)
    -- Playing parties too, never at all for a single guild.
    test.assertTrue(reach.Outgoing("lfg-party", true).fellowship)
    test.assertFalse(reach.Outgoing("lfg-party", false).fellowship)
    -- The party's own messages stay in the guild.
    test.assertFalse(reach.Outgoing("lfg-contact", true).fellowship)
    test.assertFalse(reach.Outgoing("lfg-slot", true).fellowship)
    test.assertTrue(reach.CarriesGuild("lfg-listing"))
    test.assertFalse(reach.CarriesGuild("lfg-ask"))
end)

-- Classify --------------------------------------------------------------------------

test.test("lfg reach: a message from the guild is the Fellowship's, from our guild", function()
    local reach = load().LfgReach
    local facts = { ours = "Asgard", linked = LINKED }

    local scope, guild = reach.Classify({ t = "lfg-listing" }, "AGFLfg", facts)
    test.assertEqual("fellowship", scope)
    test.assertEqual("Asgard", guild)
    -- An older add-on's listing names no guild; a single guild has no links.
    scope, guild = reach.Classify({ t = "lfg-listing" }, "AGFSync", { ours = "Asgard" })
    test.assertEqual("fellowship", scope)
    test.assertEqual("Asgard", guild)
end)

test.test("lfg reach: over the channel, only a linked guild's listing or end is the Fellowship's", function()
    local reach = load().LfgReach
    local facts = { ours = "Asgard", linked = LINKED }
    local channel = reach.ROUTE_CHANNEL

    local scope, guild = reach.Classify({ t = "lfg-listing", g = "Asgard Hall" }, channel, facts)
    test.assertEqual("fellowship", scope)
    test.assertEqual("Asgard Hall", guild)
    test.assertEqual("fellowship", (reach.Classify({ t = "lfg-end", g = "Asgard Hall" }, channel, facts)))
    test.assertEqual("fellowship", (reach.Classify({ t = "lfg-party", g = "Asgard Hall" }, channel, facts)))

    -- Dropped: no guild named, a guild not linked (any more), our own
    -- guild's copy (heard over the guild already), a single guild, and a
    -- type that never goes over the channel.
    test.assertEqual(nil, (reach.Classify({ t = "lfg-listing" }, channel, facts)))
    test.assertEqual(nil, (reach.Classify({ t = "lfg-listing", g = "Strangers" }, channel, facts)))
    test.assertEqual(nil, (reach.Classify({ t = "lfg-listing", g = "Asgard" }, channel, facts)))
    test.assertEqual(nil, (reach.Classify({ t = "lfg-listing", g = "Asgard Hall" }, channel, { ours = "Asgard" })))
    test.assertEqual(nil, (reach.Classify({ t = "lfg-ask", g = "Asgard Hall" }, channel, facts)))
    test.assertEqual(nil, (reach.Classify(nil, channel, facts)))
end)

-- Copies ----------------------------------------------------------------------------

test.test("lfg reach: a message heard by several routes shows once; sent again, it counts again", function()
    local copies = load().LfgReach.Copies(10)

    test.assertTrue(copies:Heard("Tool|listing", "AGFLfg", 100))
    test.assertFalse(copies:Heard("Tool|listing", "AGFSync", 100), "the older add-ons' copy")
    test.assertFalse(copies:Heard("Tool|listing", "channel", 101), "the Fellowship channel's copy")
    -- The same message by the same route again: sent again.
    test.assertTrue(copies:Heard("Tool|listing", "AGFLfg", 102))
    test.assertFalse(copies:Heard("Tool|listing", "channel", 103))
    -- Long after, any route is new.
    test.assertTrue(copies:Heard("Tool|listing", "channel", 200))
    -- Another sender's same message is its own.
    test.assertTrue(copies:Heard("Hammer|listing", "AGFSync", 200))
end)

-- Sections --------------------------------------------------------------------------

test.test("lfg reach: listings split into sections, named only with headings", function()
    local reach = load().LfgReach

    test.assertEqual(0, #reach.Sections({}, true), "no groups, no section")

    local listings = { { id = "a", scope = "fellowship" }, { id = "b" } }
    local sections = reach.Sections(listings, true)
    test.assertEqual(1, #sections)
    test.assertEqual("fellowship", sections[1].scope)
    test.assertEqual("Fellowship", sections[1].label)
    test.assertEqual(2, #sections[1].listings, "a listing with no scope is the Fellowship's")
    test.assertEqual("a", sections[1].listings[1].id)

    -- A single guild: the same groups, no heading.
    sections = reach.Sections(listings, false)
    test.assertEqual(1, #sections)
    test.assertEqual(nil, sections[1].label)
end)
