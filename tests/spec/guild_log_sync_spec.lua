local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")

-- The officer channel probe, and the officers' guild log travelling between
-- officers' add-ons (as officer-only cards).
local NOW = 1790000000
local DAY = 86400

local function load()
    return test.newAddon("Core/GuildLog.lua", "Core/GuildLogSync.lua")
end

local function copy(value)
    if type(value) ~= "table" then
        return value
    end
    local result = {}
    local key, inner
    for key, inner in pairs(value) do
        result[key] = copy(inner)
    end
    return result
end

local normalizer = {
    Key = function(_, name)
        return type(name) == "string" and string.lower(name) or nil
    end,
}

-- Add-ons named in `names`, joined by one fake officer channel: what one
-- sends reaches every other (and echoes back to the sender) once deliver
-- runs. Those in `officers` are officers. Background work runs at once;
-- timers wait for `hub:runTimers()`, which fires them one at a time with
-- messages delivered after each, as random delays do.
local function newHub(names, officers)
    local addon = load()
    local hub = { queue = {}, timers = {}, nodes = {}, sent = 0 }
    local officerKeys = {}
    local index
    for index = 1, #officers do
        officerKeys[string.lower(officers[index])] = true
    end
    for index = 1, #names do
        local node = { name = names[index], key = string.lower(names[index]), merged = 0 }
        node.log = addon.GuildLog.Create({})
        local function send(message)
            hub.sent = hub.sent + 1
            table.insert(hub.queue, { from = node, message = copy(message) })
            return true
        end
        node.sync = addon.GuildLogSync.Create({
            probe = send,
            answer = send,
            log = function()
                if officerKeys[node.key] then
                    return node.log, normalizer
                end
                return nil
            end,
            selfKey = function()
                return node.key
            end,
            isOfficer = function(key)
                return officerKeys[key] == true
            end,
            worker = {
                Queue = function(_, work)
                    work()
                end,
            },
        })
        hub.nodes[names[index]] = node
        table.insert(hub.nodes, node)
    end
    function hub:deliver()
        while self.queue[1] ~= nil do
            local item = table.remove(self.queue, 1)
            local nodeIndex
            for nodeIndex = 1, #self.nodes do
                self.nodes[nodeIndex].sync:Receive(copy(item.message), item.from.name)
            end
        end
    end
    function hub:runTimers()
        self:deliver()
        while self.timers[1] ~= nil do
            table.remove(self.timers, 1)()
            self:deliver()
        end
    end
    return hub, addon
end

test.test("a ping is answered by every other officer's add-on that hears it", function()
    local hub, addon = newHub({ "Tool", "Anvil", "Hammer" }, { "Tool", "Anvil" })

    local id, sent = hub.nodes.Tool.sync:Ping()
    hub:deliver()

    test.assertTrue(sent)
    local answers = hub.nodes.Tool.sync:Answers(id)
    test.assertEqual(1, #answers)
    test.assertEqual("Anvil", answers[1])

    local lines = addon.GuildLogSync.ProbeLines(answers, {
        { key = "anvil", name = "Anvil" }, { key = "rivet", name = "Rivet" },
    }, function(name)
        return string.lower(name)
    end)
    test.assertEqual("  Answered: Anvil", lines[2])
    test.assertEqual("  Officers online (by the add-on's officer rule): Anvil, Rivet", lines[3])
    test.assertEqual("  Missed by the officer channel: Rivet", lines[4])
    test.assertEqual("  Answered: nobody", addon.GuildLogSync.ProbeLines({}, {}, string.lower)[2])
end)

-- In the composed add-on -------------------------------------------------------

local NAMES = {
    Forever = { "Tool Box", "Anvil Stone", "Hammer Smith" },
    Retail = { "Toolbox-Area52", "Anvil-Area52", "Hammer-Area52" },
}

local function guild(profile)
    local names = NAMES[profile]
    return {
        name = "Knights of Camelot",
        realm = profile == "Retail" and "Area 52" or "Camelot",
        members = {
            { name = names[1], class = "WARRIOR", level = 60, rank = 1, rankName = "Officer", online = true,
                zone = "Ironforge" },
            { name = names[2], class = "PALADIN", level = 60, rank = 1, rankName = "Officer", online = true,
                zone = "Ironforge" },
            { name = names[3], class = "MAGE", level = 42, rank = 3, rankName = "Member", online = true,
                zone = "Ironforge" },
        },
    }
end

-- Logs `playerName` in on `profile`, on `channel`, with the guild event log
-- empty. `setup(world)` runs before the add-on loads.
local function login(profile, channel, playerName, setup)
    local world = fixtures.newEnvironment(profile, { guild = guild(profile), playerName = playerName })
    world.time = channel.time or world.time
    channel.time = world.time
    if setup ~= nil then
        setup(world)
    end
    fixtures.joinChannel(channel, world)
    fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world)
    return world
end

-- Lets `seconds` pass on every world, delivering messages as they go.
local function settle(channel, seconds)
    local step
    for step = 1, seconds do
        local index
        for index = 1, #channel.worlds do
            fixtures.runTimers(channel.worlds[index], 1)
        end
        fixtures.deliver(channel)
    end
end

local function storedEntries(world)
    local _, partition = world.addon.rosterController:QuietContext()
    local saved = partition.data.guildLog
    return saved and saved.entries or {}
end

local function sentOn(world, distribution)
    local count = 0
    local index
    for index = 1, #world.sentMessages do
        if world.sentMessages[index].distribution == distribution then
            count = count + 1
        end
    end
    return count
end

for profileIndex = 1, #fixtures.PROFILES do
    local profile = fixtures.PROFILES[profileIndex]
    local names = NAMES[profile]

    test.test(profile .. " an entry one officer records reaches the other officer online, and no member", function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        local anvil = login(profile, channel, names[2])
        local hammer = login(profile, channel, names[3])
        settle(channel, 120)

        fixtures.fire(tool, "CHAT_MSG_SYSTEM", "Bolt has joined the guild.")
        settle(channel, 5)

        test.assertEqual(1, #storedEntries(anvil))
        test.assertEqual("Bolt", storedEntries(anvil)[1].name)
        test.assertEqual(0, #storedEntries(hammer))
        test.assertTrue(sentOn(tool, "OFFICER") >= 1, "sent to the officer channel")
        test.assertEqual(0, sentOn(tool, "WHISPER"))
        -- Anvil's add-on saw the join too: still one entry each.
        fixtures.fire(anvil, "CHAT_MSG_SYSTEM", "Bolt has joined the guild.")
        settle(channel, 5)
        test.assertEqual(1, #storedEntries(anvil))
        test.assertEqual(1, #storedEntries(tool))
    end)

    test.test(profile .. " an officer who logs in later catches up on what was recorded meanwhile", function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        settle(channel, 120)
        fixtures.fire(tool, "CHAT_MSG_SYSTEM", "Bolt has joined the guild.")
        tool.time = tool.time + 60
        fixtures.fire(tool, "CHAT_MSG_SYSTEM", "Nail has left the guild.")
        settle(channel, 5)

        channel.time = tool.time
        local anvil = login(profile, channel, names[2])
        test.assertEqual(0, #storedEntries(anvil))
        settle(channel, 120)

        test.assertEqual(2, #storedEntries(anvil))
        test.assertEqual(2, #storedEntries(tool))
    end)

    test.test(profile .. " without officer chat, no rank is an officer and nothing is sent or whispered", function()
        local channel = fixtures.newChannel()
        local function noOfficerChat(world)
            world.officerChatRanks = {}
        end
        local tool = login(profile, channel, names[1], noOfficerChat)
        local anvil = login(profile, channel, names[2], noOfficerChat)
        local hammer = login(profile, channel, names[3], noOfficerChat)
        settle(channel, 120)

        fixtures.fire(tool, "CHAT_MSG_SYSTEM", "Bolt has joined the guild.")
        settle(channel, 5)

        test.assertEqual(0, #storedEntries(anvil))
        test.assertEqual(0, #storedEntries(hammer))
        test.assertEqual(0, sentOn(tool, "OFFICER"))
        test.assertEqual(0, sentOn(tool, "WHISPER"))
    end)

    test.test(profile .. " /agf probe officer shows who answered next to the officers online", function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        local anvil = login(profile, channel, names[2])
        settle(channel, 120)

        tool.messages = {}
        fixtures.slash(tool, "probe officer")
        settle(channel, 10)
        local printed = table.concat(tool.messages, "\n")
        test.assertContains(printed, "Answered: " .. names[2])
        test.assertContains(printed, "Missed by the officer channel: nobody")

        -- An officer whose rank can't listen to officer chat is missed.
        anvil.officerChatRanks = { [0] = true }
        tool.officerChatRanks = { [0] = true, [1] = true }
        tool.messages = {}
        fixtures.slash(tool, "probe officer")
        settle(channel, 10)
        printed = table.concat(tool.messages, "\n")
        test.assertContains(printed, "Answered: nobody")
        test.assertContains(printed, "Missed by the officer channel: " .. names[2])

        local hammer = login(profile, channel, names[3])
        hammer.messages = {}
        fixtures.slash(hammer, "probe officer")
        test.assertContains(table.concat(hammer.messages, "\n"), "Only officers can probe the officer channel.")
    end)
end

test.test("promotion ticks reach other officers live and through catch-up, never the guild channel or a member",
    function()
        local names = NAMES.Retail
        local channel = fixtures.newChannel()
        local tool = login("Retail", channel, names[1])
        local hammer = login("Retail", channel, names[3])
        settle(channel, 120)
        local promotions = tool.addon.promotions
        test.assertTrue(promotions.add(3, "Attend an event", false))
        local itemId = promotions.editor(3).items[1].id
        test.assertTrue(promotions.tick("hammer-area52", itemId, true, ""))
        settle(channel, 5)

        -- An officer logging in later catches up on it.
        local anvil = login("Retail", channel, names[2])
        settle(channel, 300)
        local function checksOf(world)
            local _, partition = world.addon.rosterController:QuietContext()
            return world.addon.PromotionChecks.Create(partition:GetPromotionChecks(), {
                rankOf = function(key)
                    local character = partition:GetCharacter(key)
                    return character and character.rank
                end,
            })
        end
        test.assertTrue(checksOf(anvil):IsTicked("hammer-area52", itemId), "through catch-up")
        test.assertFalse(checksOf(hammer):IsTicked("hammer-area52", itemId), "never on a member's add-on")

        -- Live, and a snooze too.
        test.assertTrue(promotions.snooze("hammer-area52"))
        settle(channel, 5)
        test.assertTrue(checksOf(anvil):SnoozeOf("hammer-area52") ~= nil, "live")

        -- Officer-only cards never go out on the guild channel.
        local serializer = tool.environment.LibStub.libs["AceSerializer-3.0"]
        local index, cardIndex
        for index = 1, #tool.sentMessages do
            local sent = tool.sentMessages[index]
            local _, message = serializer:Deserialize(sent.text)
            for cardIndex = 1, #(type(message) == "table" and message.c or {}) do
                if message.c[cardIndex].k == "tick" or message.c[cardIndex].k == "logentry" then
                    test.assertTrue(sent.distribution ~= "GUILD", "an officer-only card on " .. sent.distribution)
                end
            end
            test.assertFalse(type(message) == "table" and (message.t == "ticks" or message.t == "ticks-ask"
                or message.t == "logdigest" or message.t == "logentries"), "no old ticks or log messages")
        end

        -- A tick for another rank (Hammer promoted) is stale: ignored here.
        local _, partition = anvil.addon.rosterController:QuietContext()
        partition:GetCharacter("hammer-area52").rank = 2
        test.assertFalse(checksOf(anvil):IsTicked("hammer-area52", itemId), "a stale tick is ignored")
    end)

-- The officer rule, in the composed add-on ----------------------------------------

for profileIndex = 1, #fixtures.PROFILES do
    local profile = fixtures.PROFILES[profileIndex]
    local names = NAMES[profile]

    test.test(profile .. " a member who can view officer notes but not listen never gets officer-only data",
        function()
            local channel = fixtures.newChannel()
            local function hammerViewsNotes(world)
                world.officerRanks = { [0] = true, [1] = true, [3] = true }
                world.officerChatRanks = { [0] = true, [1] = true }
            end
            local tool = login(profile, channel, names[1], hammerViewsNotes)
            local hammer = login(profile, channel, names[3], hammerViewsNotes)
            settle(channel, 120)

            fixtures.fire(tool, "CHAT_MSG_SYSTEM", "Bolt has joined the guild.")
            settle(channel, 300)

            test.assertEqual(1, #storedEntries(tool))
            test.assertEqual(0, #storedEntries(hammer))
            test.assertFalse(hammer.addon.officerAuthority:IsOfficer("hammer-area52"))
            test.assertEqual(0, sentOn(tool, "WHISPER"))
        end)

    test.test(profile .. " a whispered officer-tier message counts only from an officer to an officer", function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        settle(channel, 120)
        local heard = {}
        local receive = tool.addon.cardSync.Receive
        tool.addon.cardSync.Receive = function(self, message, sender, officerChannel)
            table.insert(heard, { sender = sender, officer = officerChannel })
            return receive(self, message, sender, officerChannel)
        end
        local serializer = tool.environment.LibStub.libs["AceSerializer-3.0"]
        local text = serializer:Serialize({ v = tool.addon.CardSync.PROTOCOL, t = tool.addon.CardSync.TYPE_DIGEST,
            tier = tool.addon.CardRules.OFFICER_TIER })
        -- Hammer's rank can't view officer notes: not an officer.
        tool.commHandlers.AGFSync("AGFSync", text, "WHISPER", names[3])
        -- Anvil's rank is an officer rank: a v1.4.0 officer's whisper still counts.
        tool.commHandlers.AGFSync("AGFSync", text, "WHISPER", names[2])
        test.assertEqual(2, #heard)
        test.assertFalse(heard[1].officer)
        test.assertTrue(heard[2].officer)
    end)

    test.test(profile .. " /agf probe ranks prints every rank and who counts as an officer, sending nothing",
        function()
            local channel = fixtures.newChannel()
            local function viewOnlyForRankTwo(world)
                world.officerRanks = { [0] = true, [1] = true, [2] = true }
                world.officerChatRanks = { [0] = true, [1] = true }
            end
            local tool = login(profile, channel, names[1], viewOnlyForRankTwo)
            local anvil = login(profile, channel, names[2], viewOnlyForRankTwo)
            settle(channel, 120)
            local before = #tool.sentMessages

            tool.messages = {}
            fixtures.slash(tool, "probe ranks")
            local printed = table.concat(tool.messages, "\n")

            test.assertContains(printed, "This character: rank 1 Officer; view officer notes yes, listen to officer chat yes,"
                .. " speak in officer chat yes.")
            test.assertContains(printed, "Rank 2 Veteran: view officer notes yes, listen no, speak no; officer now no,"
                .. " under v1.4.0 yes")
            test.assertContains(printed, "Rank 4 Initiate: view officer notes no, listen no, speak no; officer now no,"
                .. " under v1.4.0 no")
            test.assertContains(printed, "Online members counted as officers: 1.")
            test.assertContains(printed, "This version whispers officer data to nobody.")
            test.assertFalse(string.find(printed, "Warning", 1, true) ~= nil)
            test.assertEqual(before, #tool.sentMessages)
            test.assertTrue(anvil ~= nil)
        end)
end

test.test("probe ranks warns when every rank reports the same flags, and names who v1.4.0 whispered", function()
    local addon = test.newAddon("Core/OfficerAuthority.lua")
    local authority = addon.OfficerAuthority.Create({
        rankOf = function()
            return nil
        end,
        rankFlags = function(rank)
            if rank == 2 then
                return { view = true, listen = false, speak = false }
            end
            return { view = false, listen = false, speak = false }
        end,
    })
    local same = addon.OfficerAuthority.Create({
        rankOf = function()
            return nil
        end,
        rankFlags = function()
            return { view = false, listen = false, speak = false }
        end,
    })

    local lines = addon.OfficerAuthority.ProbeLines(authority, {
        selfRank = 1, rankNames = { "GM", "Officer", "Veteran" },
        online = { { name = "Hammer", rank = 2 } },
    })
    test.assertContains(table.concat(lines, "\n"), "v1.4.0 would whisper officer data to: Hammer.")
    test.assertFalse(string.find(table.concat(lines, "\n"), "Warning", 1, true) ~= nil)

    lines = addon.OfficerAuthority.ProbeLines(same, { selfRank = 1, rankNames = { "GM", "Officer" }, online = {} })
    test.assertContains(table.concat(lines, "\n"), "Warning: every rank reports the same flags")
end)
