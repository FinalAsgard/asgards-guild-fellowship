local test = require("tests.test_helper")
local fakeFrames = require("tests.fake_frames")

-- The Greater Fellowship: partner guilds (PartnerLinks), the public
-- channel's presence (GreaterFellowshipNetwork) and the page's rows
-- (GreaterFellowshipViewModel, GreaterFellowshipPage).
local AG, HALL = "Asgard's Guild", "Asgard's Hall"
local BW, BR, SC, IV = "Bifrost Wardens", "Bifrost Reserve", "Silver Covenant", "Iron Vanguard"

local function load()
    return test.newAddon("Core/CardStore.lua", "Core/FellowshipLinks.lua", "Core/PartnerLinks.lua", "Core/LfgReach.lua",
        "Core/FellowshipNetwork.lua", "Core/GreaterFellowshipNetwork.lua", "Core/GreaterFellowshipViewModel.lua")
end

-- Our Fellowship: Asgard's Guild linked with Asgard's Hall.
local VIEW = { ours = AG, linked = { [AG] = true, [HALL] = true } }

local function statuses(state)
    local parts = {}
    local index
    for index = 1, #state.partners do
        local row = state.partners[index]
        parts[index] = row.name .. "=" .. row.status .. "(" .. table.concat(row.guilds, ",") .. ")"
    end
    return table.concat(parts, " ")
end

-- PartnerLinks ------------------------------------------------------------------

test.test("partner links: the Join switch and partner listings are fellowship cards", function()
    local addon = load()
    local Links, Partners = addon.FellowshipLinks, addon.PartnerLinks

    test.assertTrue(Links.IsValid(Partners.GreaterCard(true, "me", 10)))
    test.assertTrue(Links.IsValid(Partners.PartnerCard(BW, true, "me", 10)))
    test.assertTrue(Links.IsValid(Partners.PartnerCard(BW, false, "me", 10)), "a tombstone")
    test.assertFalse(Links.IsValid({ k = "fellowship", s = "partner:" .. BW, v = "yes", t = 1, a = "me", g = 1 }))
    test.assertFalse(Links.IsValid({ k = "fellowship", s = "partner:a|b", v = "1", t = 1, a = "me", g = 1 }))
    -- They don't change who's linked.
    local view = Links.Resolve(AG, { Partners.PartnerCard(BW, true, "me", 10) })
    test.assertEqual(1, view.linkedCount)
end)

test.test("partner links: a partner waits until its presence lists one of our guilds, then it's connected",
    function()
        local Partners = load().PartnerLinks
        local cards = { Partners.GreaterCard(true, "brightmane", 5), Partners.PartnerCard(BW, true, "brightmane", 10) }

        local state = Partners.Resolve(VIEW, cards, {})
        test.assertTrue(state.on)
        test.assertEqual("Bifrost Wardens=waiting(Bifrost Wardens)", statuses(state))
        test.assertEqual(10, state.partners[1].listedAt)
        test.assertEqual("brightmane", state.partners[1].listedBy)
        test.assertEqual(0, state.connected)

        -- Their presence, not listing us yet: still waiting.
        state = Partners.Resolve(VIEW, cards, { { guilds = { BW }, partners = { SC } } })
        test.assertEqual("Bifrost Wardens=waiting(Bifrost Wardens)", statuses(state))

        -- Listing our linked guild (not the one we're logged into): connected.
        state = Partners.Resolve(VIEW, cards, { { guilds = { BW }, partners = { HALL } } })
        test.assertEqual("Bifrost Wardens=connected(Bifrost Wardens)", statuses(state))
        test.assertEqual(1, state.connected)
        test.assertEqual(BW, state.listed[1])
    end)

test.test("partner links: a partner is a whole Fellowship, its linked guilds on one row", function()
    local Partners = load().PartnerLinks
    local cards = { Partners.PartnerCard(BR, true, "me", 10), Partners.PartnerCard(BW, true, "me", 11),
        Partners.PartnerCard(SC, true, "me", 12) }
    local presences = { { guilds = { BW, BR }, partners = { AG } } }

    local state = Partners.Resolve(VIEW, cards, presences)

    -- Bifrost's two guilds make one connected row; Silver Covenant waits.
    test.assertEqual("Bifrost Reserve=connected(Bifrost Reserve,Bifrost Wardens) Silver Covenant=waiting(Silver Covenant)",
        statuses(state))
    test.assertEqual(1, state.connected)
end)

test.test("partner links: a Fellowship listing us that we don't list is incoming; our own is never a partner",
    function()
        local Partners = load().PartnerLinks
        local presences = {
            { guilds = { IV, "Iron Reserve" }, partners = { AG } },
            { guilds = { HALL }, partners = { BW } },
            { guilds = { SC }, partners = { BW } },
        }

        local state = Partners.Resolve(VIEW, { Partners.PartnerCard(HALL, true, "me", 10) }, presences)

        test.assertEqual(0, #state.partners, "a linked guild can't be a partner")
        test.assertEqual(1, #state.incoming)
        test.assertEqual("Iron Reserve", state.incoming[1].name)
        test.assertEqual("Iron Reserve,Iron Vanguard", table.concat(state.incoming[1].guilds, ","))
    end)

test.test("partner links: removing from either side disconnects both, the newest card winning", function()
    local Partners = load().PartnerLinks
    local cards = { Partners.PartnerCard(BW, true, "me", 10) }
    local theyListUs = { { guilds = { BW }, partners = { AG } } }
    test.assertEqual(1, Partners.Resolve(VIEW, cards, theyListUs).connected)

    -- We remove them: no row, and they no longer show as connected to us.
    table.insert(cards, Partners.PartnerCard(BW, false, "officer2", 20))
    local state = Partners.Resolve(VIEW, cards, theyListUs)
    test.assertEqual(0, #state.partners)
    test.assertEqual(0, #state.listed)
    -- An older listing heard late doesn't bring them back.
    table.insert(cards, Partners.PartnerCard(BW, true, "me", 15))
    test.assertEqual(0, #Partners.Resolve(VIEW, cards, theyListUs).partners)

    -- Listed again, but they removed us: back to waiting.
    table.insert(cards, Partners.PartnerCard(BW, true, "me", 30))
    state = Partners.Resolve(VIEW, cards, { { guilds = { BW }, partners = {} } })
    test.assertEqual("Bifrost Wardens=waiting(Bifrost Wardens)", statuses(state))
    -- And the switch is off until an officer turns it on.
    test.assertFalse(state.on)
end)

test.test("partner links: Ignore moves a request to the Ignored list; Accept from either lists it", function()
    local Partners = load().PartnerLinks
    local presences = { { guilds = { IV, "Iron Reserve" }, partners = { AG }, heard = 50 } }
    local cards = {}

    local state = Partners.Resolve(VIEW, cards, presences)
    test.assertEqual(1, #state.incoming)
    test.assertEqual(50, state.incoming[1].heard)
    test.assertEqual(0, #state.ignored)

    -- Ignoring either of its guilds ignores the whole Fellowship's request.
    table.insert(cards, Partners.IgnoredCard(IV, true, "officer2", 60))
    test.assertTrue(load().FellowshipLinks.IsValid(Partners.IgnoredCard(IV, true, "officer2", 60)))
    state = Partners.Resolve(VIEW, cards, presences)
    test.assertEqual(0, #state.incoming)
    test.assertEqual(1, #state.ignored)
    test.assertEqual(IV, state.ignored[1].name)
    test.assertEqual("Iron Reserve,Iron Vanguard", table.concat(state.ignored[1].guilds, ","))
    test.assertEqual(60, state.ignored[1].ignoredAt)
    -- Still ignored with nobody hearing them.
    test.assertEqual(IV, Partners.Resolve(VIEW, cards, {}).ignored[1].name)

    -- Accepted: listed, so connected, and off the Ignored list.
    table.insert(cards, Partners.PartnerCard(IV, true, "me", 70))
    state = Partners.Resolve(VIEW, cards, presences)
    test.assertEqual(0, #state.ignored)
    test.assertEqual("Iron Vanguard=connected(Iron Reserve,Iron Vanguard)", statuses(state))
end)

-- GreaterFellowshipNetwork --------------------------------------------------------

-- A network over fake parts: `world.officer`, `world.cards` and the clock.
local function network()
    local addon = load()
    local world = { addon = addon, officer = true, now = 1000, sent = {}, joined = {}, timers = {}, changed = 0 }
    world.cards = { addon.PartnerLinks.GreaterCard(true, "me", 1) }
    world.comm = {
        UseGreaterChannel = function(_, number)
            world.number = number
        end,
        BroadcastGreater = function(_, message)
            if world.number == nil then
                return false
            end
            table.insert(world.sent, message)
            return true
        end,
    }
    world.net = addon.GreaterFellowshipNetwork.Create({
        comm = world.comm,
        channel = "AGFGreater",
        join = function(name)
            table.insert(world.joined, "join " .. name)
            return 7
        end,
        leave = function(name)
            table.insert(world.joined, "leave " .. name)
        end,
        links = function()
            return VIEW
        end,
        partners = function()
            return addon.PartnerLinks.Resolve(VIEW, world.cards, world.net:Presences())
        end,
        selfIsOfficer = function()
            return world.officer
        end,
        now = function()
            return world.now
        end,
        random = function(low)
            return low
        end,
        after = function(seconds, callback)
            if world.noTimers then
                return false
            end
            table.insert(world.timers, { at = world.now + seconds, callback = callback })
            return true
        end,
        onChanged = function()
            world.changed = world.changed + 1
        end,
    })
    -- Runs the timers due by `world.now`.
    function world.run(seconds)
        world.now = world.now + seconds
        local due = {}
        local kept = {}
        local index
        for index = 1, #world.timers do
            table.insert(world.timers[index].at <= world.now and due or kept, world.timers[index])
        end
        world.timers = kept
        for index = 1, #due do
            due[index].callback()
        end
    end
    return world
end

test.test("greater network: joins the public channel with the switch on, leaves it when off", function()
    local world = network()

    world.net:Refresh()
    test.assertEqual("join AGFGreater", table.concat(world.joined, ","))
    test.assertEqual(7, world.number)
    test.assertEqual("AGFGreater", world.net:Channel())

    table.insert(world.cards, world.addon.PartnerLinks.GreaterCard(false, "me", 2))
    world.net:Refresh()
    test.assertEqual("join AGFGreater,leave AGFGreater", table.concat(world.joined, ","))
    test.assertEqual(nil, world.number)
    test.assertEqual(nil, world.net:Channel())
end)

test.test("greater network: nothing goes out until a partner is listed, and never from a member", function()
    local world = network()
    world.net:Refresh()
    world.run(3600)
    test.assertEqual(0, #world.sent, "joined, listening only")

    world.officer = false
    table.insert(world.cards, world.addon.PartnerLinks.PartnerCard(BW, true, "me", 3))
    world.net:Refresh()
    world.run(3600)
    test.assertEqual(0, #world.sent, "a member's add-on never sends presence")

    world.officer = true
    world.net:Refresh()
    world.run(5)
    test.assertEqual(1, #world.sent, "an officer's goes out soon after the change")
    local presence = world.sent[1]
    test.assertEqual("gf-presence", presence.t)
    test.assertEqual(AG .. "," .. HALL, table.concat(presence.g, ","))
    test.assertEqual(BW, table.concat(presence.p, ","))
    test.assertTrue(world.addon.GreaterFellowshipNetwork.IsPresence(presence))
end)

test.test("greater network: an officer skips its turn when another add-on sent our presence recently", function()
    local addon = load()
    local Network = addon.GreaterFellowshipNetwork
    local timing = { now = 2000, signature = "A>B" }

    test.assertTrue(Network.Due(timing))
    timing.heardAt, timing.heardSignature = 1900, "A>B"
    test.assertFalse(Network.Due(timing), "heard ours 100 seconds ago")
    timing.heardSignature = "A>B|C"
    test.assertTrue(Network.Due(timing), "heard an older partner list")
    timing.heardSignature, timing.heardAt = "A>B", 2000 - Network.PRESENCE_SECONDS
    test.assertTrue(Network.Due(timing), "heard it a round ago")
    timing.heardAt, timing.sentAt, timing.sentSignature = nil, 1990, "A>B"
    test.assertFalse(Network.Due(timing), "sent it itself just now")

    -- In the network: our presence heard from another officer's add-on
    -- holds ours back.
    local world = network()
    table.insert(world.cards, addon.PartnerLinks.PartnerCard(BW, true, "me", 3))
    world.net:Refresh()
    world.net:Heard({ v = 1, t = "gf-presence", g = { HALL, AG }, p = { BW } })
    world.run(Network.CHANGE_MAX_SECONDS)
    test.assertEqual(0, #world.sent, "the change was sent by another add-on")
    test.assertEqual(0, #world.net:Presences(), "our own isn't a partner's")
    -- Nobody else sent it for a round: our turn.
    world.run(Network.PRESENCE_SECONDS)
    test.assertEqual(1, #world.sent)
end)

test.test("greater network: the probe sends a burst, counts what comes back, and reports the pacing", function()
    local world = network()
    local Network = world.addon.GreaterFellowshipNetwork
    local reports = {}
    local function report(lines)
        table.insert(reports, table.concat(lines, "\n"))
    end

    -- Not joined: refused with a clear line.
    world.net:Probe(report)
    test.assertContains(reports[1], "Not in the Greater Fellowship channel")
    test.assertEqual(0, #world.sent)

    world.net:Refresh()
    world.net:Probe(report)
    test.assertEqual(Network.PROBE_COUNT, #world.sent)
    world.net:Probe(report)
    test.assertContains(reports[2], "already running")
    -- All but one come back, plus someone else's probe, which doesn't count.
    local index
    for index = 1, Network.PROBE_COUNT - 1 do
        world.net:Heard(world.sent[index])
    end
    world.net:Heard({ v = 1, t = "gf-probe", p = "someone else's", n = 1 })
    test.assertEqual(0, #world.net:Presences(), "a probe is never a presence")
    world.run(Network.PROBE_SECONDS)

    local result = reports[3]
    test.assertContains(result, "sent " .. Network.PROBE_COUNT .. " probe messages at once")
    test.assertContains(result, "Heard back " .. (Network.PROBE_COUNT - 1) .. " of them in " .. Network.PROBE_SECONDS
        .. " seconds")
    test.assertContains(result, "Current pacing: shared listings again every 5 minutes, dropped after 12;"
        .. " presence every 10-15 minutes, dropped after 35.")
end)

test.test("greater network: the probe reports each echoed message's channel facts and verdict", function()
    local world = network()
    local reports = {}
    world.net:Refresh()
    world.net:Probe(function(lines)
        table.insert(reports, table.concat(lines, "\n"))
    end)
    world.net:Heard(world.sent[1], nil, function()
        return "public", { number = 3, name = "AGFGreater" }
    end)
    world.net:Heard(world.sent[2], nil, function()
        return "public", { number = 3, name = "AGFGreater" }
    end)
    world.run(world.addon.GreaterFellowshipNetwork.PROBE_SECONDS)
    test.assertContains(reports[1], "2 message(s) - raw event: channel 3, name AGFGreater; verdict: public channel")

    world.net:Probe(function(lines)
        table.insert(reports, table.concat(lines, "\n"))
    end)
    world.net:Heard(world.sent[#world.sent], nil, function()
        return "unknown", {}
    end)
    world.run(world.addon.GreaterFellowshipNetwork.PROBE_SECONDS)
    test.assertContains(reports[2], "can't tell channels apart")
end)

test.test("greater network: a presence handed over at login keeps its age and never replaces a newer one", function()
    local world = network()
    local Network = world.addon.GreaterFellowshipNetwork
    world.net:Refresh()

    world.net:Heard({ v = 1, t = "gf-presence", g = { BW }, p = { AG } }, world.now - 600)
    test.assertEqual(world.now - 600, world.net:Presences()[1].heard)
    world.run(Network.PRESENCE_STALE_SECONDS - 600)
    test.assertEqual(0, #world.net:Presences(), "stale on the same clock it was heard on")

    world.net:Heard({ v = 1, t = "gf-presence", g = { BW }, p = { AG } })
    world.net:Heard({ v = 1, t = "gf-presence", g = { BW, BR }, p = {} }, world.now - 60)
    test.assertEqual(AG, table.concat(world.net:Presences()[1].partners, ","), "the one heard live is newer")
    -- Our own, handed over, doesn't count as heard from another add-on.
    world.net:Heard({ v = 1, t = "gf-presence", g = { AG }, p = { BW } }, world.now - 60)
    test.assertEqual(1, #world.net:Presences())
end)

test.test("greater network: another Fellowship's presence replaces its last, and goes stale", function()
    local world = network()
    local Network = world.addon.GreaterFellowshipNetwork
    world.net:Refresh()

    world.net:Heard({ v = 1, t = "gf-presence", g = { BW }, p = {} })
    world.net:Heard({ v = 1, t = "gf-presence", g = { BW, BR }, p = { AG } })
    world.net:Heard({ v = 1, t = "gf-presence", g = { BW, BR }, p = { AG } })
    world.net:Heard({ v = 1, t = "gf-presence", g = { "bad|name" }, p = {} })
    world.net:Heard({ v = 2, t = "gf-presence", g = { SC }, p = {} })
    local presences = world.net:Presences()
    test.assertEqual(1, #presences)
    test.assertEqual(BR .. "," .. BW, table.concat(presences[1].guilds, ","))
    test.assertEqual(2, world.changed, "the same presence again changes nothing")

    world.now = world.now + Network.PRESENCE_STALE_SECONDS
    test.assertEqual(0, #world.net:Presences())
end)

test.test("greater network: removing the last partner sends one presence with none, then goes quiet", function()
    local world = network()
    local Network = world.addon.GreaterFellowshipNetwork
    table.insert(world.cards, world.addon.PartnerLinks.PartnerCard(BW, true, "me", 3))
    world.net:Refresh()
    world.run(Network.CHANGE_MAX_SECONDS)
    test.assertEqual(1, #world.sent)

    table.insert(world.cards, world.addon.PartnerLinks.PartnerCard(BW, false, "me", 4))
    world.net:Refresh()
    world.run(Network.CHANGE_MAX_SECONDS)
    test.assertEqual(2, #world.sent, "the withdrawal goes out soon")
    test.assertEqual(0, #world.sent[2].p)
    test.assertTrue(Network.IsPresence(world.sent[2]))
    world.run(3600)
    test.assertEqual(2, #world.sent, "then nothing, as before any partner was listed")
end)

test.test("greater network: a presence going stale tells the page; one heard again stays", function()
    local world = network()
    local Network = world.addon.GreaterFellowshipNetwork
    world.net:Refresh()
    world.net:Heard({ v = 1, t = "gf-presence", g = { BW }, p = { AG } })
    test.assertEqual(1, world.changed)
    world.run(600)
    world.net:Heard({ v = 1, t = "gf-presence", g = { BW }, p = { AG } })
    world.run(Network.PRESENCE_STALE_SECONDS - 600 + 1)
    test.assertEqual(1, world.changed, "heard again: still there")
    test.assertEqual(1, #world.net:Presences())
    world.run(600)
    test.assertEqual(2, world.changed, "gone, and the page is told")
    test.assertEqual(0, #world.net:Presences())
end)

test.test("greater network: switched off while a join is on its way, it leaves the channel", function()
    local world = network()
    world.net.options.join = function(name)
        table.insert(world.joined, "join " .. name)
        return nil
    end
    world.net:Refresh()
    table.insert(world.cards, world.addon.PartnerLinks.GreaterCard(false, "me", 2))
    world.net:Refresh()
    test.assertEqual("join AGFGreater,leave AGFGreater", table.concat(world.joined, ","))
    world.run(3600)
    test.assertEqual("join AGFGreater,leave AGFGreater", table.concat(world.joined, ","), "and stays out")
end)

test.test("greater network: an expiry is still told when a read saw it stale first", function()
    local world = network()
    local Network = world.addon.GreaterFellowshipNetwork
    world.net:Refresh()
    world.net:Heard({ v = 1, t = "gf-presence", g = { BW }, p = { AG } })
    world.now = world.now + Network.PRESENCE_STALE_SECONDS
    test.assertEqual(0, #world.net:Presences(), "the LFG tick reads it stale")
    world.run(1)
    test.assertEqual(2, world.changed, "the expiry still tells the page")
end)

test.test("greater network: the same presence heard again after it went stale tells the page", function()
    local world = network()
    local Network = world.addon.GreaterFellowshipNetwork
    world.net:Refresh()
    world.net:Heard({ v = 1, t = "gf-presence", g = { BW }, p = { AG } })
    world.now = world.now + Network.PRESENCE_STALE_SECONDS
    test.assertEqual(0, #world.net:Presences(), "the page reads it stale")
    world.net:Heard({ v = 1, t = "gf-presence", g = { BW }, p = { AG } })
    test.assertEqual(2, world.changed, "back: the page is told")
    test.assertEqual(1, #world.net:Presences())
end)

test.test("greater network: heard presences expire on time, with one timer however many are heard", function()
    local world = network()
    local Network = world.addon.GreaterFellowshipNetwork
    -- A member's add-on: no turns of its own, so every timer is expiry's.
    world.officer = false
    world.net:Refresh()
    local stale = Network.PRESENCE_STALE_SECONDS

    world.net:Heard({ v = 1, t = "gf-presence", g = { BW }, p = {} })
    world.run(100)
    world.net:Heard({ v = 1, t = "gf-presence", g = { BR }, p = {} })
    world.run(100)
    world.net:Heard({ v = 1, t = "gf-presence", g = { SC }, p = {} })
    -- Bifrost Wardens' heard again, many times over.
    local index
    for index = 1, 20 do
        world.net:Heard({ v = 1, t = "gf-presence", g = { BW }, p = {} })
    end
    test.assertEqual(1, #world.timers, "one timer")
    test.assertEqual(3, #world.net:Presences())

    -- The second goes stale first now: dropped on time, the page told.
    local changed = world.changed
    world.run(stale - 101)
    test.assertEqual(3, #world.net:Presences(), "not a second early")
    test.assertEqual(changed, world.changed)
    world.run(2)
    test.assertEqual(2, #world.net:Presences())
    test.assertEqual(changed + 1, world.changed)
    test.assertEqual(1, #world.timers, "still one timer, for the next")

    world.run(100)
    test.assertEqual(0, #world.net:Presences(), "the last two, heard at the same moment, go together")
    test.assertEqual(changed + 2, world.changed)
    test.assertEqual(0, #world.timers, "nothing left to look at")
end)

test.test("greater network: a presence handed over, heard earlier, still expires on time", function()
    local world = network()
    local Network = world.addon.GreaterFellowshipNetwork
    world.officer = false
    world.net:Refresh()

    world.net:Heard({ v = 1, t = "gf-presence", g = { BW }, p = {} })
    world.net:Heard({ v = 1, t = "gf-presence", g = { BR }, p = {} }, world.now - 600)
    local changed = world.changed
    world.run(Network.PRESENCE_STALE_SECONDS - 600 + 1)
    test.assertEqual(changed + 1, world.changed, "the page told when the handed one went, on its own clock")
    test.assertEqual(1, #world.net:Presences())
    test.assertEqual(BW, world.net:Presences()[1].guilds[1])
    world.run(600)
    test.assertEqual(0, #world.net:Presences())
end)

test.test("greater network: a sooner timer that can't be set leaves the one already set working", function()
    local world = network()
    local Network = world.addon.GreaterFellowshipNetwork
    world.officer = false
    world.net:Refresh()

    world.net:Heard({ v = 1, t = "gf-presence", g = { BW }, p = {} })
    test.assertEqual(1, #world.timers)
    world.noTimers = true
    world.net:Heard({ v = 1, t = "gf-presence", g = { BR }, p = {} }, world.now - 600)
    world.noTimers = false
    local changed = world.changed
    world.run(Network.PRESENCE_STALE_SECONDS + 1)
    test.assertEqual(0, #world.net:Presences())
    test.assertEqual(changed + 1, world.changed, "the first timer still expires them, and says so")
end)

test.test("greater network: our presence put back after another add-on changed it goes out soon", function()
    local world = network()
    local Network = world.addon.GreaterFellowshipNetwork
    table.insert(world.cards, world.addon.PartnerLinks.PartnerCard(BW, true, "me", 3))
    world.net:Refresh()
    world.run(Network.CHANGE_MAX_SECONDS)
    test.assertEqual(1, #world.sent)
    -- Another officer's add-on says we list nobody; then ours lists BW again.
    world.net:Heard({ v = 1, t = "gf-presence", g = { HALL, AG }, p = {} })
    world.net:Refresh()
    world.run(Network.CHANGE_MAX_SECONDS)
    test.assertEqual(2, #world.sent, "not held back as a repeat of what we sent before")
    test.assertEqual(BW, table.concat(world.sent[2].p, ","))
end)

-- GreaterFellowshipViewModel ------------------------------------------------------

local function state(addon)
    local Partners = addon.PartnerLinks
    return Partners.Resolve(VIEW, { Partners.GreaterCard(true, "me", 1), Partners.PartnerCard(BW, true, "brightmane", 10),
        Partners.PartnerCard(SC, true, "thorgrim", 12), Partners.IgnoredCard("Dawnward Company", true, "me", 14) }, {
        { guilds = { BW, BR }, partners = { AG } },
        { guilds = { IV, "Iron Reserve" }, partners = { HALL }, heard = 13 },
    })
end

local function build(addon, canEdit)
    return addon.GreaterFellowshipViewModel.Build({
        state = state(addon),
        canEdit = canEdit,
        formatDate = function(time)
            return "Dec " .. time
        end,
        nameOf = function(key)
            return key:gsub("^%l", string.upper)
        end,
    })
end

test.test("greater view: officers see every partner with its status, the switch, Add and Remove", function()
    local addon = load()

    local view = build(addon, true)

    test.assertTrue(view.canEdit)
    test.assertTrue(view.on)
    test.assertEqual(nil, view.intro)
    test.assertEqual("Two Fellowships connect once each adds the other.", view.legend)
    test.assertEqual(2, #view.partners)
    test.assertEqual(BW, view.partners[1].name)
    test.assertEqual("With Bifrost Reserve \194\183 added Dec 10 by Brightmane", view.partners[1].sub)
    test.assertEqual("Connected", view.partners[1].statusText)
    test.assertEqual("green", view.partners[1].dot)
    test.assertTrue(view.partners[1].canRemove)
    test.assertEqual("Added Dec 12 by Thorgrim", view.partners[2].sub)
    test.assertEqual("Waiting for them to add you", view.partners[2].statusText)
    test.assertEqual("gold", view.partners[2].dot)
end)

test.test("greater view: officers see each request and the Ignored requests", function()
    local addon = load()

    local view = build(addon, true)

    test.assertEqual(1, #view.requests)
    test.assertEqual("Iron Reserve", view.requests[1].name)
    test.assertEqual("Iron Reserve added you as a partner", view.requests[1].title)
    test.assertEqual("With Iron Vanguard \194\183 Dec 13", view.requests[1].sub)
    test.assertEqual("gold", view.requests[1].dot)
    test.assertEqual("Ignored requests (1)", view.ignoredLabel)
    test.assertEqual("Dawnward Company", view.ignored[1].name)
    test.assertEqual("Ignored Dec 14", view.ignored[1].sub)
end)

test.test("greater view: everyone sees the guilds hidden on their account, by name", function()
    local addon = load()
    local inputs = {
        state = state(addon),
        canEdit = false,
        formatDate = function(time)
            return "Dec " .. time
        end,
        hidden = { ["Iron Reserve"] = 12, ["Dawnward Company"] = 11 },
    }

    local view = addon.GreaterFellowshipViewModel.Build(inputs)
    test.assertEqual("Hidden on your account", view.hiddenHeading)
    test.assertEqual("Right-click a partner group to hide its guild.", view.hiddenLegend)
    test.assertEqual(2, #view.hidden)
    test.assertEqual("Dawnward Company", view.hidden[1].name)
    test.assertEqual("Hidden Dec 11 \194\183 their groups don't show for you", view.hidden[1].sub)
    inputs.canEdit = true
    test.assertEqual(2, #addon.GreaterFellowshipViewModel.Build(inputs).hidden, "officers too")
    inputs.hidden = nil
    test.assertEqual(0, #addon.GreaterFellowshipViewModel.Build(inputs).hidden)
end)

test.test("greater view: members see the connected partners read-only", function()
    local addon = load()

    local view = build(addon, false)

    test.assertFalse(view.canEdit)
    test.assertEqual(addon.GreaterFellowshipViewModel.MEMBER_INTRO, view.intro)
    test.assertEqual("Officers manage partners.", view.legend)
    test.assertEqual(1, #view.partners)
    test.assertEqual("With Bifrost Reserve \194\183 partner since Dec 10", view.partners[1].sub)
    test.assertFalse(view.partners[1].canRemove)
    test.assertEqual(0, #view.requests, "members never see requests")
    test.assertEqual(0, #view.ignored)
    test.assertEqual(nil, view.ignoredLabel)

    -- Nothing joined, no partners: say so.
    local empty = addon.GreaterFellowshipViewModel.Build({ state = addon.PartnerLinks.Resolve(VIEW, {}, {}) })
    test.assertEqual(addon.GreaterFellowshipViewModel.MEMBER_OFF, empty.intro)
    test.assertEqual("No partner guilds yet.", empty.empty)
    test.assertEqual(nil, addon.GreaterFellowshipViewModel.Build({}), "outside a guild")
end)

-- GreaterFellowshipPage -----------------------------------------------------------

local function page(canEdit)
    local addon = test.newAddon("Core/CardStore.lua", "Core/FellowshipLinks.lua", "Core/PartnerLinks.lua",
        "Core/GreaterFellowshipViewModel.lua", "Adapters/Theme.lua", "Adapters/Widgets.lua",
        "Adapters/GreaterFellowshipPage.lua")
    local environment = fakeFrames.install({})
    local ui = addon.Widgets.Create(environment)
    local content = environment.CreateFrame("Frame")
    local world = { calls = {} }
    world.page = addon.GreaterFellowshipPage.Create(content, ui, {
        view = function()
            return build(addon, canEdit)
        end,
        onSwitch = function(on)
            table.insert(world.calls, "switch " .. tostring(on))
        end,
        onAdd = function(name)
            table.insert(world.calls, "add " .. name)
            return true
        end,
        onRemove = function(name)
            table.insert(world.calls, "remove " .. name)
        end,
        onAccept = function(name)
            table.insert(world.calls, "accept " .. name)
        end,
        onIgnore = function(name)
            table.insert(world.calls, "ignore " .. name)
        end,
    })
    return world
end

test.test("greater page: an officer's rows, the switch, Add partner and Remove", function()
    local world = page(true)
    local rows = world.page:Rows()

    test.assertEqual(2, #rows)
    test.assertEqual(BW, rows[1].name:GetText())
    test.assertEqual("Connected", rows[1].status:GetText())
    test.assertTrue(rows[1].remove.shown)
    test.assertTrue(world.page.switch.shown)
    test.assertTrue(world.page.inputRow.shown)

    world.page.nameBox:SetValue(IV)
    world.page:Add()
    test.assertEqual("add " .. IV, world.calls[1])
    test.assertEqual("", world.page.nameBox:GetValue())
end)

test.test("greater page: a member sees the connected partners, no controls", function()
    local world = page(false)
    local rows = world.page:Rows()

    test.assertEqual(1, #rows)
    test.assertFalse(rows[1].remove.shown)
    test.assertFalse(world.page.switch.shown)
    test.assertFalse(world.page.inputRow.shown)
    test.assertTrue(world.page.intro.shown)
end)

test.test("greater page: an officer's request has Ignore and Accept; Ignored requests opens on a click", function()
    local world = page(true)

    local requests = world.page:Requests()
    test.assertEqual(1, #requests)
    test.assertEqual("Iron Reserve added you as a partner", requests[1].title:GetText())
    requests[1].ignore.scripts.OnClick(requests[1].ignore)
    requests[1].accept.scripts.OnClick(requests[1].accept)
    test.assertEqual("ignore Iron Reserve,accept Iron Reserve", table.concat(world.calls, ","))

    -- Collapsed until clicked.
    test.assertTrue(world.page.ignoredToggle.shown)
    test.assertEqual(0, #world.page:IgnoredRows())
    world.page.ignoredToggle.scripts.OnClick(world.page.ignoredToggle)
    local ignored = world.page:IgnoredRows()
    test.assertEqual(1, #ignored)
    test.assertEqual("Dawnward Company", ignored[1].name:GetText())
    ignored[1].accept.scripts.OnClick(ignored[1].accept)
    test.assertEqual("accept Dawnward Company", world.calls[3])
end)

test.test("greater page: a member sees no requests and no Ignored list", function()
    local world = page(false)

    test.assertEqual(0, #world.page:Requests())
    test.assertFalse(world.page.requestsHeading.shown)
    test.assertFalse(world.page.ignoredToggle.shown)
end)
