local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")

-- Demo mode (dev build only, for screenshots): the whole add-on on a fake
-- guild, with nothing sent and the real guild's data left alone.

local function login(profile, playerName)
    local channel = fixtures.newChannel()
    local world = fixtures.newEnvironment(profile, {
        addonName = "AsgardsGuildFellowshipDev",
        playerName = playerName,
    })
    fixtures.joinChannel(channel, world)
    fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world)
    world.channel = channel
    return world
end

-- The game answering the add-on's requests for the roster and its log, a
-- couple of minutes of timers.
local function settle(world, rounds)
    local round
    for round = 1, rounds or 20 do
        fixtures.fire(world, "GUILD_ROSTER_UPDATE")
        fixtures.fire(world, "GUILD_EVENT_LOG_UPDATE")
        fixtures.runTimers(world, 15)
    end
end

local function turnOn(world)
    world.addon.router:Execute("demo")
    settle(world)
end

local function partitionOf(world)
    local _, partition = world.addon.rosterController:QuietContext()
    return partition
end

local function count(callback)
    local total = 0
    callback(function()
        total = total + 1
    end)
    return total
end

-- A deep copy for comparing saved data before and after.
local function snapshot(value)
    return fixtures.snapshot(value)
end

local function assertSame(expected, actual, path)
    if type(expected) ~= "table" or type(actual) ~= "table" then
        test.assertEqual(expected, actual, path)
        return
    end
    local key, value
    for key, value in pairs(expected) do
        assertSame(value, actual[key], path .. "." .. tostring(key))
    end
    for key in pairs(actual) do
        test.assertTrue(expected[key] ~= nil, path .. "." .. tostring(key) .. " was added")
    end
end

local PROFILES = {
    { profile = "Retail", player = "Toolbox-Area52", aragorn = "aragorn-area52", strider = "strider-area52" },
    { profile = "Forever", player = "Tool Box", aragorn = "aragorn elessar-camelot", strider = "strider dunadan-camelot" },
}

local index
for index = 1, #PROFILES do
    local case = PROFILES[index]

    test.test(case.profile .. ": demo mode shows the fake guild, with alts, Discord, parties and the user as"
        .. " Guild Master", function()
        local world = login(case.profile, case.player)
        turnOn(world)

        local guild, partition, normalizer = world.addon.rosterController:QuietContext()
        test.assertEqual("The Fellowship of the Addon", guild.name)
        test.assertTrue(world.addon.demoMode:IsOn())
        local characters = count(function(tick)
            partition:EachCharacter(tick)
        end)
        test.assertTrue(characters >= 40 and characters <= 60, "40 to 60 characters, got " .. characters)

        local selfKey = world.addon.rosterController:SelfKey()
        test.assertTrue(selfKey ~= nil, "the user is in the fake guild")
        test.assertTrue(world.addon.rosterController:IsOfficerUser(), "the user is an officer")

        local aragorn = partition:GetCharacter(case.aragorn)
        test.assertTrue(aragorn ~= nil, "Aragorn is in the guild")
        test.assertEqual(aragorn.player, partition:GetCharacter(case.strider).player, "Strider is Aragorn's alt")
        test.assertEqual("strider", (partition:PlayerProfileText(aragorn.player, "discord")))
        test.assertTrue(partition:IsOnCards(), "the official roster is published")
        test.assertTrue(#partition:GetGroupHistory() > 100, "parties with the user")
        test.assertTrue(normalizer ~= nil)
    end)

    test.test(case.profile .. ": nothing is sent or heard in demo mode, and turning it off leaves the real"
        .. " guild's data as it was", function()
        local world = login(case.profile, case.player)
        local realKey = partitionOf(world).key
        local before = snapshot(world.database.guilds[realKey])
        local sentBefore, chatBefore = #world.sentMessages, #world.chat

        turnOn(world)
        world.addon.router:Execute("greettest")
        world.addon.router:Execute("lfgtest")
        world.addon.router:Execute("adstest")
        settle(world, 4)
        -- A fake guildmate logs in, and Greet is pressed on their prompt.
        world.addon.guildGreet:DismissAll()
        world.addon.guildGreet:OnPresence("online", case.profile == "Forever" and "Taika Pirika" or "Taika")
        settle(world, 2)
        local prompts = world.addon.guildGreet.queue:Visible(world.time)
        local promptIndex
        for promptIndex = 1, #prompts do
            world.addon.guildGreet:Greet(prompts[promptIndex].player)
        end
        -- A guildmate's add-on message arrives, and a real guildmate logs in.
        fixtures.fire(world, "CHAT_MSG_SYSTEM", "Hammer has come online.")

        test.assertTrue(#prompts > 0, "greet prompts showed")
        local muted = 0
        local messageIndex
        for messageIndex = 1, #world.messages do
            if string.find(world.messages[messageIndex], "[Demo, not sent] guild chat", 1, true) then
                muted = muted + 1
            end
        end
        test.assertTrue(muted > 0, "a greeting was printed, not posted")
        test.assertEqual(sentBefore, #world.sentMessages, "no add-on message sent")
        test.assertEqual(chatBefore, #world.chat, "no chat line sent")

        world.addon.router:Execute("demo off")
        -- As demo mode ends, before the add-on carries on with the real guild.
        assertSame(before, world.database.guilds[realKey], "real guild")
        settle(world, 2)
        test.assertFalse(world.addon.demoMode:IsOn())
        local guild = world.addon.rosterController:QuietContext()
        test.assertEqual("Knights of Camelot", guild.name, "back on the real guild")
        test.assertTrue(rawget(world.addon.client, "GetGuildMember") == nil, "the client reads the game again")
        test.assertFalse(world.addon.comm.paused, "add-on messages flow again")
    end)
end

test.test("demo mode: the user can switch to a plain member, and back to Guild Master", function()
    local world = login("Retail", "Toolbox-Area52")
    turnOn(world)

    world.addon.demoMode:SetMember(true)
    settle(world, 2)
    test.assertFalse(world.addon.rosterController:IsOfficerUser(), "a member sees the member screens")
    world.addon.demoMode:SetMember(false)
    settle(world, 2)
    test.assertTrue(world.addon.rosterController:IsOfficerUser())
end)

test.test("demo mode: the fake guild is built the same way every time", function()
    local addon = test.newAddon("Demo/DemoGuild.lua")
    local inputs = { client = "retail", realm = "Area 52", self = { name = "Toolbox-Area52", level = 80 },
        now = 1796400000 }
    local first, second = addon.DemoGuild.Build(inputs), addon.DemoGuild.Build(inputs)
    assertSame(first, second, "build")
    local names = {}
    local memberIndex
    for memberIndex = 1, #first.members do
        local name = first.members[memberIndex].name
        test.assertTrue(names[name] == nil, "unique name " .. name)
        names[name] = true
        test.assertTrue(string.len(first.members[memberIndex].note or "") <= 31, name .. "'s note fits")
    end
end)
