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
    -- A contact claim reaches a linked guild's party members too (PRD #550).
    test.assertTrue(reach.Outgoing("lfg-contact", true).fellowship)
    test.assertFalse(reach.Outgoing("lfg-contact", false).fellowship)
    -- The party's other messages stay in the guild.
    test.assertFalse(reach.Outgoing("lfg-slot", true).fellowship)
    test.assertTrue(reach.CarriesGuild("lfg-listing"))
    test.assertTrue(reach.CarriesGuild("lfg-contact"))
    test.assertFalse(reach.CarriesGuild("lfg-ask"))
end)

-- Partners --------------------------------------------------------------------------

local SHARED = { shared = true, on = true, connected = 1, room = true }

local function with(changes)
    local facts = {}
    local key, value
    for key, value in pairs(SHARED) do
        facts[key] = value
    end
    for key, value in pairs(changes) do
        facts[key] = value
    end
    return facts
end

test.test("lfg reach: a listing reaches partners only shared, joined, with a connected partner and room", function()
    local reach = load().LfgReach

    test.assertTrue(reach.Shared(SHARED))
    test.assertFalse(reach.Shared(with({ shared = false })), "Fellowship only")
    test.assertFalse(reach.Shared(with({ on = false })), "the Join switch is off")
    test.assertFalse(reach.Shared(with({ connected = 0 })), "no connected partner")
    test.assertFalse(reach.Shared(with({ room = false })), "the party is full")
    test.assertFalse(reach.Shared(nil))
end)

test.test("lfg reach: partners get the listing, then its end once it's full, ended or Playing; never a party",
    function()
    local reach = load().LfgReach

    test.assertEqual(reach.SEND, reach.ToPartners("lfg-listing", SHARED, false))
    test.assertEqual(reach.SEND, reach.ToPartners("lfg-listing", SHARED, true))
    -- Full, or no longer shared, while partners hold it: they drop it.
    test.assertEqual(reach.END, reach.ToPartners("lfg-listing", with({ room = false }), true))
    test.assertEqual(reach.END, reach.ToPartners("lfg-listing", with({ shared = false }), true))
    test.assertEqual(reach.END, reach.ToPartners("lfg-end", SHARED, true))
    test.assertEqual(reach.END, reach.ToPartners("lfg-party", SHARED, true))
    -- Nothing held: nothing to drop, and a Playing party never goes.
    test.assertEqual(nil, reach.ToPartners("lfg-listing", with({ room = false }), false))
    test.assertEqual(nil, reach.ToPartners("lfg-end", SHARED, false))
    test.assertEqual(nil, reach.ToPartners("lfg-party", SHARED, false))
    -- The party's own messages never.
    test.assertEqual(nil, reach.ToPartners("lfg-contact", SHARED, true))
end)

test.test("lfg reach: a shared listing goes to partners when it changes, else on the slow keep-alive", function()
    local reach = load().LfgReach
    local keepAlive = reach.PARTNER_KEEPALIVE_SECONDS

    test.assertTrue(reach.PartnersDue("a", nil, 100), "new")
    local last = { fingerprint = "a", at = 100 }
    test.assertFalse(reach.PartnersDue("a", last, 160), "the guild's heartbeat, unchanged")
    test.assertTrue(reach.PartnersDue("b", last, 160), "changed")
    test.assertTrue(reach.PartnersDue("a", last, 100 + keepAlive), "the keep-alive")
    -- A partner's listing outlasts a few missed keep-alives.
    test.assertTrue(reach.PARTNER_STALE_SECONDS > 2 * keepAlive)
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

test.test("lfg reach: over the Greater channel, a connected partner's open listing or its end is a partner's",
    function()
    local reach = load().LfgReach
    local facts = { ours = "Asgard", linked = LINKED, partners = { ["Bifrost Wardens"] = true, ["Iron Reserve"] = true } }
    local greater = reach.ROUTE_GREATER
    local open = { t = "lfg-listing", g = "Iron Reserve", s = 3, x = 5 }

    local scope, guild = reach.Classify(open, greater, facts)
    test.assertEqual("partner", scope)
    test.assertEqual("Iron Reserve", guild)
    test.assertEqual("partner", (reach.Classify({ t = "lfg-end", g = "Bifrost Wardens" }, greater, facts)))
    test.assertTrue(reach.IsGreater("lfg-listing"))
    test.assertFalse(reach.IsGreater("gf-presence"))

    -- Dropped: a full listing, a Playing party, a guild not connected, our
    -- own or a linked guild, no guild, and no connected partner at all.
    test.assertEqual(nil, (reach.Classify({ t = "lfg-listing", g = "Iron Reserve", s = 5, x = 5 }, greater, facts)))
    test.assertEqual(nil, (reach.Classify({ t = "lfg-party", g = "Iron Reserve", s = 2 }, greater, facts)))
    test.assertEqual(nil, (reach.Classify({ t = "lfg-listing", g = "Strangers", s = 1, x = 5 }, greater, facts)))
    test.assertEqual(nil, (reach.Classify({ t = "lfg-listing", g = "Asgard", s = 1, x = 5 }, greater, facts)))
    test.assertEqual(nil, (reach.Classify({ t = "lfg-listing", g = "Asgard Hall", s = 1, x = 5 }, greater, facts)))
    test.assertEqual(nil, (reach.Classify({ t = "lfg-listing", s = 1, x = 5 }, greater, facts)))
    test.assertEqual(nil, (reach.Classify(open, greater, { ours = "Asgard", linked = LINKED })))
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

test.test("lfg reach: partners' groups come after the Fellowship's, and both sections are named", function()
    local reach = load().LfgReach
    local listings = { { id = "p", scope = "partner" }, { id = "a", scope = "fellowship" } }

    -- A single guild with partners' groups: both headings.
    local sections = reach.Sections(listings, false)
    test.assertEqual(2, #sections)
    test.assertEqual("Fellowship", sections[1].label)
    test.assertEqual("a", sections[1].listings[1].id)
    test.assertEqual("Partners", sections[2].label)
    test.assertEqual("p", sections[2].listings[1].id)
    -- Only partners' groups: only their heading.
    sections = reach.Sections({ { id = "p", scope = "partner" } }, false)
    test.assertEqual(1, #sections)
    test.assertEqual("Partners", sections[1].label)
end)

test.test("lfg reach: a guildmate, a linked guild or, while shared, a connected partner may ask to join", function()
    local reach = load().LfgReach
    local base = { ours = "Asgard", linked = LINKED, partners = { ["Iron Reserve"] = true }, shared = true }
    local function asker(changes)
        local facts = {}
        local key, value
        for key, value in pairs(base) do
            facts[key] = value
        end
        for key, value in pairs(changes) do
            facts[key] = value
        end
        return reach.Asker(facts)
    end

    test.assertTrue((asker({ inGuild = true })))
    test.assertEqual(nil, select(2, asker({ inGuild = true })), "ours: no guild on the toast")
    test.assertTrue((asker({ guild = "Asgard Hall" })))
    test.assertEqual(nil, select(2, asker({ guild = "Asgard Hall" })), "a linked guild is ours too")
    local allowed, guild = asker({ guild = "Iron Reserve" })
    test.assertTrue(allowed)
    test.assertEqual("Iron Reserve", guild)

    -- Refused: a partner while it's kept to the Fellowship, a stranger, no
    -- guild named, and someone claiming our guild who isn't in it.
    test.assertFalse((asker({ guild = "Iron Reserve", shared = false })))
    test.assertFalse((asker({ guild = "Strangers" })))
    test.assertFalse((asker({})))
    test.assertFalse((asker({ guild = "Asgard" })))
end)

test.test("lfg reach: a partner guild the player hid is dropped over the Greater channel", function()
    local reach = load().LfgReach
    local facts = { ours = "Asgard", linked = LINKED, partners = { ["Iron Reserve"] = true, ["Bifrost Wardens"] = true },
        hidden = { ["Iron Reserve"] = 100 } }

    test.assertEqual(nil, (reach.Classify({ t = "lfg-listing", g = "Iron Reserve", s = 1, x = 5 }, reach.ROUTE_GREATER,
        facts)))
    test.assertEqual("partner", (reach.Classify({ t = "lfg-listing", g = "Bifrost Wardens", s = 1, x = 5 },
        reach.ROUTE_GREATER, facts)))
end)

