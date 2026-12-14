local test = require("tests.test_helper")

-- Linked guilds' add-ons join one hidden channel; a single guild never
-- does.
local AG, IV = "Knights of Camelot", "Iron Vanguard"

local function setup(options)
    options = options or {}
    local addon = test.newAddon("Core/CardStore.lua", "Core/FellowshipLinks.lua", "Core/CardRules.lua",
        "Core/CardDigest.lua", "Core/CardSync.lua", "Core/FellowshipStore.lua", "Core/MembershipCards.lua",
        "Adapters/Comm.lua", "Core/FellowshipNetwork.lua", "Core/PerfCounters.lua")
    local Links = addon.FellowshipLinks
    local world = {
        addon = addon,
        cards = {},
        officer = options.officer ~= false,
        joined = {},
        left = {},
        timers = {},
        sent = {},
        written = {},
        starts = 0,
        now = 5000,
        ms = 0,
        joinAnswers = options.joinAnswers,
    }
    world.store = addon.CardStore.Create({})
    world.partition = addon.FellowshipStore.Create({ schemaVersion = 1, guilds = {} })
        :Partition({ name = AG, realm = "Area 52" })
    world.comm = {
        UseChannel = function(_, number)
            world.channel = number
        end,
        ChannelPending = function()
            return world.pending == true
        end,
        BroadcastChannel = function(_, message, priority, unpaced)
            table.insert(world.sent, { message = message, priority = priority, unpaced = unpaced })
            return true
        end,
    }
    world.network = addon.FellowshipNetwork.Create({
        comm = world.comm,
        sync = {
            Start = function()
                world.starts = world.starts + 1
            end,
            Restart = function()
                world.restarts = (world.restarts or 0) + 1
            end,
        },
        join = function(name, password)
            table.insert(world.joined, name .. ":" .. password)
            if world.joinAnswers ~= nil then
                return table.remove(world.joinAnswers, 1)
            end
            return 7
        end,
        leave = function(name)
            table.insert(world.left, name)
        end,
        view = function()
            return Links.Resolve(AG, world.cards)
        end,
        store = function()
            return world.store
        end,
        partition = function()
            return world.partition
        end,
        liveMembers = function()
            return world.members or {}
        end,
        isOfficer = function()
            return false
        end,
        selfIsOfficer = function()
            return world.officer
        end,
        selfKey = function()
            return "toolbox-area52"
        end,
        now = function()
            return world.now
        end,
        random = function(low, high)
            world.randomRange = { low, high }
            return low
        end,
        preciseMs = function()
            return world.ms
        end,
        after = function(seconds, callback)
            if world.noTimers then
                return false
            end
            -- The watch tick waits apart: `world.watch()` fires it.
            if seconds == addon.FellowshipNetwork.WATCH_SECONDS then
                world.watchTick = callback
                return true
            end
            table.insert(world.timers, { seconds = seconds, callback = callback })
            return true
        end,
        write = function(cards)
            local index
            for index = 1, #cards do
                table.insert(world.cards, cards[index])
                table.insert(world.written, cards[index])
                world.store:Merge(cards[index])
            end
        end,
        onChanged = function()
            world.changed = (world.changed or 0) + 1
        end,
    })
    function world.link()
        table.insert(world.cards, Links.ListCard(AG, IV, true, "toolbox-area52", 10))
        table.insert(world.cards, Links.ListCard(IV, AG, true, "forge-area52", 20))
    end
    function world.fire()
        local timers = world.timers
        world.timers = {}
        local index
        for index = 1, #timers do
            timers[index].callback()
        end
    end
    -- WATCH_SECONDS pass: the watch tick fires.
    function world.watch()
        local tick = world.watchTick
        world.watchTick = nil
        world.now = world.now + addon.FellowshipNetwork.WATCH_SECONDS
        if tick ~= nil then
            tick()
        end
    end
    return world
end

test.test("fellowship network: a single guild never makes or joins a channel", function()
    local world = setup()
    world.network:Refresh()

    test.assertEqual(0, #world.written)
    test.assertEqual(0, #world.joined)
    test.assertEqual(nil, world.network:Channel())
    test.assertEqual(nil, world.network:GuildCount())
    world.members = { ["toolbox-area52"] = { name = "Toolbox-Area52", online = true } }
    world.network:Publish(true)
    test.assertEqual(0, #world.written, "no membership cards either")
end)

test.test("fellowship network: once linked, an officer's add-on makes the channel and joins it hidden", function()
    local world = setup()
    world.link()
    world.network:Refresh()

    test.assertEqual(1, #world.written)
    test.assertEqual("channel", world.written[1].s)
    test.assertEqual(world.written[1].v, world.joined[1], "joined with the card's name and password")
    test.assertEqual(7, world.channel)
    test.assertEqual(1, world.starts, "the channel's card sync starts")
    test.assertEqual(2, world.network:GuildCount())

    world.network:Refresh()
    test.assertEqual(1, #world.joined, "joined once")
    test.assertEqual(1, #world.written, "made once")
end)

test.test("fellowship network: a member's add-on waits for the channel, retries while joining, and leaves on unlink",
    function()
        local world = setup({ officer = false, joinAnswers = { nil, 3 } })
        world.link()
        world.network:Refresh()
        test.assertEqual(0, #world.written, "only an officer's add-on makes one")
        test.assertEqual(0, #world.joined)

        table.insert(world.cards, world.addon.FellowshipLinks.ChannelCard("AGFhall", "pw", "forge-area52", 30))
        world.network:Refresh()
        test.assertEqual(1, #world.joined)
        test.assertEqual(nil, world.network:Channel(), "the client is still joining")
        test.assertEqual(1, #world.timers)
        world.fire()
        test.assertEqual("AGFhall", world.network:Channel())
        test.assertEqual(3, world.channel)

        -- Unlinked: the channel is left.
        table.insert(world.cards, world.addon.FellowshipLinks.ListCard(IV, AG, false, "forge-area52", 40))
        world.network:Refresh()
        test.assertEqual("AGFhall", world.left[1])
        test.assertEqual(nil, world.channel)
        test.assertEqual(nil, world.network:Channel())
    end)

test.test("fellowship network: our guild's membership goes out when linked, and online changes after a short wait",
    function()
        local world = setup()
        world.link()
        world.network:Refresh()
        world.members = {
            ["toolbox-area52"] = { name = "Toolbox-Area52", rankIndex = 1, rankName = "Officer", level = 80,
                online = true, note = "" },
        }
        world.network:Publish(true)
        test.assertEqual("member", world.written[2].k)
        test.assertEqual("ranks", world.written[3].k)

        world.members["toolbox-area52"].online = false
        world.now = world.now + 1
        world.network:Publish(false)
        test.assertEqual(3, #world.written, "not at once")
        world.now = world.now + 20
        world.fire()
        test.assertEqual(4, #world.written)
        test.assertFalse(world.addon.MembershipCards.Held(world.store, "toolbox-area52").online)
    end)

test.test("fellowship network: a scanned guild that becomes linked publishes its membership at once", function()
    local world = setup()
    world.members = {
        ["toolbox-area52"] = { name = "Toolbox-Area52", rankIndex = 1, rankName = "Officer", level = 80,
            online = true, note = "" },
    }
    world.network:Refresh()
    test.assertEqual(0, #world.written, "alone, nothing")

    world.link()
    world.network:Refresh()
    test.assertEqual("channel", world.written[1].s)
    test.assertEqual("member", world.written[2].k, "no waiting for the next scan")
end)

test.test("fellowship network: an unlink still going out is sent before the channel is left", function()
    local world = setup()
    world.link()
    world.network:Refresh()
    local joined = world.network:Channel()

    table.insert(world.cards, world.addon.FellowshipLinks.ListCard(AG, IV, false, "toolbox-area52", 40))
    world.pending = true
    world.network:Refresh()
    test.assertEqual(joined, world.network:Channel(), "still in it while the unlink waits its turn")
    test.assertEqual(0, #world.left)
    test.assertEqual(nil, world.network:GuildCount(), "unlinked here at once")
    world.network:Refresh()
    test.assertEqual(1, #world.timers, "one wait at a time")

    world.pending = false
    world.fire()
    test.assertEqual(joined, world.left[1])
    test.assertEqual(nil, world.network:Channel())
end)

test.test("fellowship network: linking again while an unlink waits to go out publishes membership", function()
    local world = setup()
    world.members = {
        ["toolbox-area52"] = { name = "Toolbox-Area52", rankIndex = 1, rankName = "Officer", level = 80,
            online = true, note = "" },
    }
    world.network:Refresh()
    world.link()
    world.network:Refresh()
    local joined = world.network:Channel()

    table.insert(world.cards, world.addon.FellowshipLinks.ListCard(AG, IV, false, "toolbox-area52", 40))
    world.pending = true
    world.network:Refresh()
    -- Unlinked here, so a change now isn't published.
    world.members["toolbox-area52"].level = 81
    world.network:Publish(true)
    local written = #world.written

    table.insert(world.cards, world.addon.FellowshipLinks.ListCard(AG, IV, true, "toolbox-area52", 50))
    world.network:Refresh()
    test.assertEqual(joined, world.network:Channel(), "never left")
    test.assertEqual("member", world.written[written + 1].k, "membership goes out again")
    test.assertEqual(written + 1, #world.written, "our word we're watching is still fresh: not said again")
end)

-- Iron Vanguard's add-on reported `key` online at the world's time, and
-- that it's watching its roster.
local function reportedOnline(world, key, name)
    local Cards = world.addon.MembershipCards
    world.store:Merge(Cards.MemberCard(key, { guild = IV, rank = 1, rankName = "Member", level = 60,
        online = true, note = "", name = name }, "forge-area52", world.now))
    world.store:Merge(Cards.RanksCard(IV, { "Leader", "Member" }, "forge-area52", world.now))
end

test.test("fellowship network: a guild nobody's watched for a while shows everyone offline", function()
    local world = setup()
    world.link()
    reportedOnline(world, "anvil-area52", "Anvil")
    world.network:Refresh()
    test.assertTrue(world.network:Members()["anvil-area52"].online)

    -- Ten minutes on, Iron Vanguard's word is still fresh enough.
    world.watch()
    world.watch()
    test.assertTrue(world.network:Members()["anvil-area52"].online)
    -- Fifteen: nobody's there to say who logged off.
    world.watch()
    test.assertFalse(world.network:Members()["anvil-area52"].online)
    test.assertFalse(world.network:FactsOf("anvil-area52").online)
    test.assertEqual("Member", world.network:Members()["anvil-area52"].rankName, "the rest stays as it was")

    -- Someone in Iron Vanguard watches again.
    world.store:Merge(world.addon.MembershipCards.RanksCard(IV, { "Leader", "Member" }, "forge-area52", world.now))
    world.network:Apply()
    test.assertTrue(world.network:Members()["anvil-area52"].online)
end)

test.test("fellowship network: each membership apply counts once for /agf perf", function()
    local world = setup()
    world.link()
    local counters = world.addon.PerfCounters
    local before = counters.Get("membershipApplies")

    world.network:Apply()
    world.network:Apply()

    test.assertEqual(before + 2, counters.Get("membershipApplies"))
end)

test.test("fellowship network: an apply counts the characters it added or changed, never just who's online", function()
    local world = setup()
    world.link()
    test.assertEqual(1, world.network:Refresh(), "linking changes which guilds count")
    test.assertEqual(0, world.network:Apply(), "nothing new")

    reportedOnline(world, "anvil-area52", "Anvil")
    test.assertEqual(1, world.network:Apply(), "a new character")

    local Cards = world.addon.MembershipCards
    world.now = world.now + 1
    world.store:Merge(Cards.MemberCard("anvil-area52", { guild = IV, rank = 1, rankName = "Member", level = 60,
        online = false, note = "", name = "Anvil" }, "forge-area52", world.now))
    local changed = world.changed
    test.assertEqual(0, world.network:Apply(), "logging off isn't a change")
    test.assertEqual((changed or 0) + 1, world.changed, "though it's still shown")

    world.store:Merge(Cards.MemberCard("anvil-area52", { guild = IV, rank = 0, rankName = "Leader", level = 60,
        online = false, note = "", name = "Anvil" }, "forge-area52", world.now + 1))
    test.assertEqual(1, world.network:Apply(), "a promotion is")
end)

test.test("fellowship network: our guild's rank list goes out at once and every few minutes, as word we're watching",
    function()
        local world = setup()
        -- Our rank list, from an earlier session.
        world.store:Merge(world.addon.MembershipCards.RanksCard(AG, { "Leader", "Officer" }, "forge-area52",
            world.now - 1000))
        world.link()
        world.network:Refresh()
        local ranks = world.store:Get("ranks", AG)
        test.assertEqual(world.now, ranks.t)
        test.assertEqual("toolbox-area52", ranks.a)
        test.assertEqual("Leader,Officer", table.concat(world.addon.MembershipCards.RanksOf(world.store, AG), ","),
            "the list as it was")

        local at = world.now
        world.watch()
        test.assertEqual(at + world.addon.FellowshipNetwork.WATCH_SECONDS, world.store:Get("ranks", AG).t)
        test.assertEqual("ranks", world.written[#world.written].k)
        test.assertTrue(world.watchTick ~= nil, "and again after that")
    end)

test.test("fellowship network: linking again says at once that we're watching", function()
    local world = setup()
    world.store:Merge(world.addon.MembershipCards.RanksCard(AG, { "Leader", "Officer" }, "forge-area52",
        world.now - 1000))
    world.link()
    world.network:Refresh()
    table.insert(world.cards, world.addon.FellowshipLinks.ListCard(AG, IV, false, "toolbox-area52", 40))
    world.network:Refresh()

    -- Long enough unlinked that our old word has gone stale.
    world.now = world.now + 20 * 60
    table.insert(world.cards, world.addon.FellowshipLinks.ListCard(AG, IV, true, "toolbox-area52", 50))
    world.network:Refresh()
    test.assertEqual(world.now, world.store:Get("ranks", AG).t, "no waiting for the next tick")
end)

test.test("fellowship network: this install's other characters never show online elsewhere", function()
    local world = setup()
    world.link()
    world.partition:RecordOwnCharacter("toolalt-area52", 100)
    reportedOnline(world, "toolalt-area52", "Toolalt")
    reportedOnline(world, "anvil-area52", "Anvil")
    world.network:Refresh()
    test.assertFalse(world.network:Members()["toolalt-area52"].online, "only the one logged in can be")
    test.assertTrue(world.network:Members()["anvil-area52"].online)
end)

test.test("fellowship network: leaving gives up waiting after a while", function()
    local world = setup()
    world.link()
    world.network:Refresh()
    table.insert(world.cards, world.addon.FellowshipLinks.ListCard(AG, IV, false, "toolbox-area52", 40))
    world.pending = true
    world.network:Refresh()
    local round
    for round = 1, world.addon.FellowshipNetwork.LEAVE_TRIES do
        world.fire()
    end
    test.assertEqual(nil, world.network:Channel())
    test.assertEqual(1, #world.left)
end)

test.test("fellowship network: joining the channel again catches up afresh", function()
    local world = setup()
    world.link()
    world.network:Refresh()
    test.assertEqual(1, world.starts)

    table.insert(world.cards, world.addon.FellowshipLinks.ListCard(IV, AG, false, "forge-area52", 40))
    world.network:Refresh()
    test.assertEqual(nil, world.network:Channel())
    table.insert(world.cards, world.addon.FellowshipLinks.ListCard(IV, AG, true, "forge-area52", 50))
    world.network:Refresh()
    test.assertTrue(world.network:Channel() ~= nil)
    test.assertEqual(1, world.starts)
    test.assertEqual(1, world.restarts, "a new catch-up for the new session")
end)

test.test("fellowship network: with no timer, a join is retried on the next refresh and a roster update goes out now",
    function()
        local world = setup({ joinAnswers = { nil, 4 } })
        world.noTimers = true
        world.link()
        world.network:Refresh()
        test.assertEqual(nil, world.network:Channel())
        world.network:Refresh()
        test.assertEqual(2, #world.joined, "tried again, not stuck waiting for a timer that never runs")
        test.assertEqual(4, world.channel)

        world.members = {
            ["toolbox-area52"] = { name = "Toolbox-Area52", rankIndex = 1, rankName = "Officer", level = 80,
                online = true, note = "" },
        }
        world.network:Publish(true)
        local written = #world.written
        world.members["toolbox-area52"].online = false
        world.now = world.now + 1
        world.network:Publish(false)
        test.assertEqual(written + 1, #world.written, "published rather than dropped")
    end)

test.test("fellowship network: the probe sends at once, counts its own messages coming back, and reports", function()
    local world = setup()
    local report
    world.network:Probe(function(lines)
        report = lines
    end)
    test.assertContains(report[1], "Not in a Fellowship channel")

    world.link()
    world.network:Refresh()
    report = nil
    world.network:Probe(function(lines)
        report = lines
    end)
    local count = world.addon.FellowshipNetwork.PROBE_COUNT
    test.assertEqual(count, #world.sent)
    test.assertTrue(world.sent[1].unpaced)
    local index
    for index = 1, 30 do
        world.ms = index * 100
        world.network:Heard(world.sent[index].message, "toolbox-area52")
    end
    world.network:Heard(world.sent[31].message, "someone-else")
    world.fire()

    test.assertContains(report[1], "sent " .. count .. " probe messages")
    test.assertContains(report[2], "Heard back 30 of them")
    test.assertContains(report[3], "after 3.0 seconds: about 10.0 messages a second")
end)

-- Publishing after roster updates ------------------------------------------------

local ANVIL = "anvil-area52"

-- `world` linked, with Toolbox and Anvil in our guild's roster and its
-- membership published.
local function publishedGuild(world)
    world.link()
    world.network:Refresh()
    world.members = {
        ["toolbox-area52"] = { name = "Toolbox-Area52", rankIndex = 1, rankName = "Officer", level = 80,
            online = true, note = "" },
        [ANVIL] = { name = "Anvil-Area52", rankIndex = 2, rankName = "Member", level = 70, online = false,
            note = "" },
    }
    world.network:Publish(true)
end

test.test("fellowship network: after a roster update, membership goes out within the wait, from one add-on only",
    function()
        local first, second = setup(), setup()
        publishedGuild(first)
        publishedGuild(second)
        local written = { #first.written, #second.written }

        -- Anvil logs in: both add-ons see the same roster update.
        first.members[ANVIL].online = true
        second.members[ANVIL].online = true
        first.now, second.now = first.now + 60, second.now + 60
        first.network:Publish(false)
        second.network:Publish(false)
        test.assertEqual(written[1], #first.written, "nothing at once")
        test.assertEqual(1, #first.timers)
        test.assertEqual(first.randomRange[1], first.timers[1].seconds)
        test.assertEqual(5, first.randomRange[1])
        test.assertEqual(30, first.randomRange[2])
        -- More updates in the wait don't wait again.
        first.network:Publish(false)
        test.assertEqual(1, #first.timers)

        -- The first add-on's wait ends first; its cards reach the second.
        first.fire()
        test.assertEqual(written[1] + 1, #first.written, "Anvil's card")
        local index
        for index = written[1] + 1, #first.written do
            second.store:Merge(first.written[index])
        end
        second.fire()
        test.assertEqual(written[2], #second.written, "already held: nothing new")
        test.assertTrue(second.addon.MembershipCards.Held(second.store, ANVIL).online)
    end)

test.test("fellowship network: an unlinked guild publishes nothing and waits for nothing on roster updates",
    function()
        local world = setup()
        world.network:Refresh()
        world.members = {
            ["toolbox-area52"] = { name = "Toolbox-Area52", rankIndex = 1, rankName = "Officer", level = 80,
                online = true, note = "" },
        }
        world.network:Publish(false)
        test.assertEqual(0, #world.timers)
        test.assertEqual(0, #world.written)
    end)

test.test("fellowship network: our word we're watching isn't said while a guildmate's is fresh", function()
    local world = setup()
    world.link()
    world.network:Refresh()
    local Cards = world.addon.MembershipCards
    local watch = world.addon.FellowshipNetwork.WATCH_SECONDS

    -- A guildmate's add-on said it a minute before our tick.
    world.store:Merge(Cards.RanksCard(AG, { "Leader", "Officer" }, "forge-area52", world.now + watch - 60))
    local written = #world.written
    world.watch()
    test.assertEqual(written, #world.written, "not said again")
    test.assertEqual("forge-area52", world.store:Get("ranks", AG).a)
    test.assertTrue(world.watchTick ~= nil, "the tick goes on")

    -- Nobody's said it since: the next tick does.
    world.watch()
    test.assertEqual("ranks", world.written[#world.written].k)
    test.assertEqual("toolbox-area52", world.store:Get("ranks", AG).a)
    test.assertEqual(world.now, world.store:Get("ranks", AG).t)
end)
