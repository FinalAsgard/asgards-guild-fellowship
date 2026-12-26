local test = require("tests.test_helper")

-- Linked guilds' add-ons join one hidden channel; a single guild never
-- does.
local AG, IV = "Knights of Camelot", "Iron Vanguard"

local function setup(options)
    options = options or {}
    local addon = test.newAddon("Core/CardStore.lua", "Core/FellowshipLinks.lua", "Core/CardRules.lua",
        "Core/CardDigest.lua", "Core/CardSync.lua", "Core/FellowshipStore.lua", "Core/MembershipCards.lua",
        "Adapters/Comm.lua", "Core/WhisperGate.lua", "Core/FellowshipNetwork.lua", "Core/PerfCounters.lua")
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
        onChanged = function(saved)
            world.changed = (world.changed or 0) + 1
            world.saved = saved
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

test.test("fellowship network: the probe reports each echoed message's channel facts and verdict", function()
    local world = setup()
    world.link()
    world.network:Refresh()
    local report
    world.network:Probe(function(lines)
        report = lines
    end)
    world.network:Heard(world.sent[1].message, "toolbox-area52", "fellowship", { number = 2, name = "AGFabc" })
    world.network:Heard(world.sent[2].message, "toolbox-area52", "fellowship", { number = 2, name = "AGFabc" })
    world.network:Refused(world.sent[3].message, "toolbox-area52", "public", { number = 3, name = "AGFGreater" })
    world.fire()
    local text = table.concat(report, "\n")
    test.assertContains(text, "2 message(s) - raw event: channel 2, name AGFabc; verdict: Fellowship channel")
    test.assertContains(text, "1 message(s) - raw event: channel 3, name AGFGreater; verdict: public channel")
    test.assertContains(text, "Heard back 2 of them")

    world.network:Probe(function(lines)
        report = lines
    end)
    world.network:Heard(world.sent[41].message, "toolbox-area52", "unknown", {})
    world.fire()
    test.assertContains(table.concat(report, "\n"), "can't tell channels apart")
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

-- Two add-ons hearing the same membership batches: `incremental` applies
-- each batch on its own, `full` applies everything held each time.
local function twoAppliers()
    local incremental, full = setup(), setup()
    local each = { incremental, full }
    local index
    for index = 1, 2 do
        each[index].link()
        each[index].store:Merge(each[index].addon.MembershipCards.RanksCard(IV, { "Leader", "Member" },
            "forge-area52", each[index].now))
        each[index].network:Refresh()
    end
    local pair = { incremental = incremental, full = full }
    -- Both hear `cards`; each applies them its way.
    function pair.hear(cards)
        local world
        for index = 1, 2 do
            world = each[index]
            local card
            for _, card in ipairs(cards) do
                world.store:Merge(card)
            end
        end
        return incremental.network:ApplyCards(cards), full.network:Apply()
    end
    function pair.at(now)
        incremental.now, full.now = now, now
    end
    return pair
end

-- What a world shows of `keys`: their characters, live members and
-- online, one line each.
local function shown(world, keys)
    local lines = {}
    local index
    for index = 1, #keys do
        local key = keys[index]
        local character = world.partition:GetCharacter(key)
        local member = world.network:Members()[key]
        local facts = world.network:FactsOf(key)
        table.insert(lines, table.concat({ key,
            character and table.concat({ tostring(character.guild), tostring(character.rank),
                tostring(character.level), tostring(character.departed), tostring(character.name) }, ",") or "-",
            member and table.concat({ tostring(member.guild), tostring(member.rankIndex), tostring(member.level),
                tostring(member.online), tostring(member.note) }, ",") or "-",
            facts and tostring(facts.online) or "-" }, " "))
    end
    return table.concat(lines, "\n")
end

local memberCards
-- Iron Vanguard's add-on's member card for `key` at `now`.
local function member(key, facts, now)
    memberCards = memberCards or test.newAddon("Core/FellowshipLinks.lua", "Core/MembershipCards.lua").MembershipCards
    local Cards = memberCards
    facts.rankName = facts.rankName or "Member"
    facts.note = facts.note or ""
    return Cards.MemberCard(key, facts, "forge-area52", now)
end

test.test("fellowship network: applying each batch on its own shows the same as applying everything held", function()
    local pair = twoAppliers()
    local keys = { "anvil-area52", "bolt-area52", "cog-area52" }
    local now = pair.incremental.now
    local function same(step)
        test.assertEqual(shown(pair.full, keys), shown(pair.incremental, keys), step)
    end

    local a, b = pair.hear({ member("anvil-area52", { guild = IV, rank = 1, level = 60, online = true, name = "Anvil" },
        now + 1), member("bolt-area52", { guild = IV, rank = 1, level = 58, online = true, name = "Bolt" }, now + 1) })
    test.assertEqual(b, a, "new characters")
    test.assertEqual(2, a)
    same("new characters")

    a, b = pair.hear({ member("anvil-area52", { guild = IV, rank = 1, level = 60, online = false, name = "Anvil" },
        now + 2), member("bolt-area52", { guild = IV, rank = 0, rankName = "Leader", level = 59, online = true,
        name = "Bolt" }, now + 2) })
    test.assertEqual(b, a, "a log-off and a promotion")
    test.assertEqual(1, a)
    same("a log-off and a promotion")

    -- Iron Vanguard says Bolt left.
    local Cards = pair.incremental.addon.MembershipCards
    a, b = pair.hear({ Cards.LeftCard("bolt-area52", { guild = IV, rank = 0, rankName = "Leader", level = 59,
        online = false, note = "", name = "Bolt", left = now + 3 }, "forge-area52", now + 3) })
    test.assertEqual(b, a, "leaving")
    test.assertEqual(1, a)
    same("leaving")
    test.assertEqual(nil, pair.incremental.network:Members()["bolt-area52"])

    -- Anvil joined our guild: our own add-on reports them now.
    a, b = pair.hear({ member("anvil-area52", { guild = AG, rank = 1, level = 60, online = true, name = "Anvil" },
        now + 4) })
    test.assertEqual(b, a, "moving into ours")
    same("moving into ours")
    test.assertEqual(nil, pair.incremental.network:Members()["anvil-area52"])

    -- Nobody's watched Iron Vanguard for a while: a new report of Cog
    -- online still shows them offline.
    pair.at(now + pair.incremental.addon.FellowshipNetwork.WATCH_STALE_SECONDS + 10)
    a, b = pair.hear({ member("cog-area52", { guild = IV, rank = 1, level = 20, online = true, name = "Cog" },
        now + 5) })
    test.assertEqual(b, a, "an unwatched guild")
    same("an unwatched guild")
    test.assertFalse(pair.incremental.network:Members()["cog-area52"].online)

    -- Someone's watching Iron Vanguard again, said in the same batch as
    -- Anvil's return there: Cog, whose own card is unchanged, shows online.
    local watchedAt = now + pair.incremental.addon.FellowshipNetwork.WATCH_STALE_SECONDS + 10
    a, b = pair.hear({ Cards.RanksCard(IV, { "Leader", "Member" }, "forge-area52", watchedAt),
        member("anvil-area52", { guild = IV, rank = 1, level = 60, online = true, name = "Anvil" }, now + 6) })
    test.assertEqual(b, a, "watched again")
    same("watched again")
    test.assertTrue(pair.incremental.network:Members()["cog-area52"].online)
end)

test.test("fellowship network: a batch of only our guild's members skips the apply, unless one was another guild's",
    function()
        local world = setup()
        world.link()
        reportedOnline(world, "anvil-area52", "Anvil")
        world.network:Refresh()
        local counters = world.addon.PerfCounters
        local skipped, batches = counters.Get("membershipAppliesSkipped"), counters.Get("membershipAppliesBatch")
        local members, changed = world.network:Members(), world.changed

        local ours = { member("toolbox-area52", { guild = AG, rank = 0, level = 60, online = true, name = "Toolbox" },
            world.now + 1) }
        world.store:Merge(ours[1])
        test.assertEqual(0, world.network:ApplyCards(ours))
        test.assertEqual(skipped + 1, counters.Get("membershipAppliesSkipped"))
        test.assertEqual(batches, counters.Get("membershipAppliesBatch"))
        test.assertEqual(changed, world.changed, "nothing shown changes")
        test.assertTrue(members == world.network:Members(), "the same members table")

        -- Anvil, known in Iron Vanguard, joined ours.
        local moved = { member("anvil-area52", { guild = AG, rank = 1, level = 60, online = true, name = "Anvil" },
            world.now + 2) }
        world.store:Merge(moved[1])
        world.network:ApplyCards(moved)
        test.assertEqual(skipped + 1, counters.Get("membershipAppliesSkipped"), "not skipped")
        test.assertEqual(batches + 1, counters.Get("membershipAppliesBatch"))
        test.assertEqual(nil, world.network:Members()["anvil-area52"])
        test.assertEqual(nil, world.network:FactsOf("anvil-area52"))
    end)

test.test("fellowship network: online changes redraw without counting as saved-data changes; a level counts", function()
    local world = setup()
    world.link()
    -- Someone's watching Iron Vanguard, so its members' online counts.
    world.store:Merge(world.addon.MembershipCards.RanksCard(IV, { "Leader", "Member" }, "forge-area52", world.now))
    world.network:Refresh()

    local now = world.now
    local batch = { member("anvil-area52", { guild = IV, rank = 1, level = 60, online = true, name = "Anvil" },
        now + 1) }
    world.store:Merge(batch[1])
    test.assertEqual(1, world.network:ApplyCards(batch), "a new character still calls for a rebuild")
    test.assertTrue(world.saved, "and is saved data")

    local members, changed = world.network:Members(), world.changed
    batch = { member("anvil-area52", { guild = IV, rank = 1, level = 60, online = false, name = "Anvil" }, now + 2) }
    world.store:Merge(batch[1])
    test.assertEqual(0, world.network:ApplyCards(batch), "logging off")
    test.assertEqual(changed + 1, world.changed, "shown")
    test.assertFalse(world.saved, "not saved data")
    test.assertFalse(members == world.network:Members(), "a new members table, so the roster draws it")
    test.assertFalse(world.network:Members()["anvil-area52"].online)

    batch = { member("anvil-area52", { guild = IV, rank = 1, level = 61, online = false, name = "Anvil" }, now + 3) }
    world.store:Merge(batch[1])
    -- A level can pick a player's main (the highest in the guild), so it
    -- calls for a rebuild.
    test.assertEqual(1, world.network:ApplyCards(batch), "a level")
    test.assertTrue(world.saved, "saved data")
    test.assertEqual(61, world.partition:GetCharacter("anvil-area52").level)
    test.assertEqual(61, world.network:Members()["anvil-area52"].level)

    -- The same facts again, reported later: nothing to show.
    members, changed = world.network:Members(), world.changed
    batch = { member("anvil-area52", { guild = IV, rank = 1, level = 61, online = false, name = "Anvil" }, now + 4) }
    world.store:Merge(batch[1])
    test.assertEqual(0, world.network:ApplyCards(batch))
    test.assertEqual(changed, world.changed)
    test.assertTrue(members == world.network:Members(), "the same members table")
end)

test.test("fellowship network: another guild's notes count as read again only when one changes", function()
    local world = setup()
    world.link()
    world.network:Refresh()
    local now = world.now
    local function hear(facts, at)
        local batch = { member("anvil-area52", facts, at) }
        world.store:Merge(batch[1])
        world.network:ApplyCards(batch)
    end

    hear({ guild = IV, rank = 1, level = 60, online = true, name = "Anvil", note = "Main" }, now + 1)
    local revision = world.network:NotesRevision()
    hear({ guild = IV, rank = 1, level = 60, online = false, name = "Anvil", note = "Main" }, now + 2)
    test.assertEqual(revision, world.network:NotesRevision(), "logging off")
    hear({ guild = IV, rank = 1, level = 60, online = false, name = "Anvil", note = "Confirm: Kitt" }, now + 3)
    test.assertTrue(world.network:NotesRevision() > revision, "a new note")
end)

test.test("fellowship network: a batch after the linked guilds changed applies everything again", function()
    local world = setup()
    world.link()
    reportedOnline(world, "anvil-area52", "Anvil")
    world.network:Refresh()
    local counters = world.addon.PerfCounters
    local full = counters.Get("membershipApplies")

    -- Unlinked, and nothing refreshed since.
    table.insert(world.cards, world.addon.FellowshipLinks.ListCard(AG, IV, false, "toolbox-area52", 40))
    local batch = { member("bolt-area52", { guild = IV, rank = 1, level = 50, online = true, name = "Bolt" },
        world.now + 1) }
    world.store:Merge(batch[1])
    world.network:ApplyCards(batch)

    test.assertEqual(full + 1, counters.Get("membershipApplies"))
    test.assertEqual(nil, world.network:Members()["anvil-area52"], "nobody's in a linked guild now")
end)
