local test = require("tests.test_helper")

local function load()
    return test.newAddon(
        "Core/NameNormalizer.lua",
        "Core/FellowshipStore.lua",
        "Core/CardStore.lua",
        "Core/RecruitConfig.lua",
        "Core/GreetingLibrary.lua",
        "Core/GreetWeight.lua",
        "Core/GuildGreet.lua",
        "Core/GuildMailComposer.lua",
        "Core/GuildWelcome.lua"
    )
end

local OFFICERS = { ["tool box-camelot"] = true, ["ann bell-camelot"] = true }

-- One officer's add-on: `key` is the logged-in character, and every setting
-- it shares lands in `world.sent` as { name, entry }. `options.partition` shares saved data
-- (a reload); `options.officers` overrides who's an officer.
local function newWelcome(key, options)
    options = options or {}
    local addon = options.addon or load()
    local world = { sent = {}, changes = 0, time = options.time or 1000, timers = {} }
    if options.partition ~= nil then
        world.partition = options.partition
    else
        local store = addon.FellowshipStore.Create({ schemaVersion = 1, guilds = {} })
        world.partition = store:Partition({ name = "Knights", realm = "Camelot" })
    end
    local officers = options.officers or OFFICERS
    world.welcome = addon.GuildWelcome.Create({
        partition = function()
            return world.partition
        end,
        selfKey = function()
            return key
        end,
        isOfficer = function(character)
            return officers[character] == true
        end,
        now = function()
            return world.time
        end,
        shareSetting = function(name, entry)
            table.insert(world.sent, { name = name, entry = entry })
        end,
        onChange = function()
            world.changes = world.changes + 1
        end,
    })
    return addon, world
end

test.test("guild welcome: starts off and empty", function()
    local _, world = newWelcome("tool box-camelot")

    test.assertFalse(world.welcome:IsOn())
    test.assertEqual("", world.welcome:Subject())
    test.assertEqual("", world.welcome:Body())
    test.assertEqual(nil, world.welcome:OnSince())
end)

test.test("guild welcome: an officer's change is saved, shared, and lasts across a reload", function()
    local addon, world = newWelcome("tool box-camelot")

    test.assertTrue(world.welcome:Set({ subject = "Welcome, {name}!", body = "Join our Discord." }))
    test.assertEqual("Welcome, {name}!", world.welcome:Subject())
    -- One officer card per setting changed.
    test.assertEqual(2, #world.sent)
    local body
    local index
    for index = 1, #world.sent do
        if world.sent[index].name == "body" then
            body = world.sent[index].entry
        end
    end
    test.assertEqual("Join our Discord.", body.value)
    test.assertEqual("tool box-camelot", body.by)
    test.assertEqual(1, world.changes)

    -- Setting the same text again changes nothing and sends nothing.
    test.assertTrue(world.welcome:Set({ subject = "Welcome, {name}!" }))
    test.assertEqual(2, #world.sent)

    local _, after = newWelcome("tool box-camelot", { addon = addon, partition = world.partition })
    test.assertEqual("Join our Discord.", after.welcome:Body())
end)

test.test("guild welcome: the time it was switched on is kept, and forgotten when it's off", function()
    local _, world = newWelcome("tool box-camelot", { time = 5000 })

    world.welcome:Set({ on = true })
    test.assertTrue(world.welcome:IsOn())
    test.assertEqual(5000, world.welcome:OnSince())
    world.time = 6000
    world.welcome:Set({ on = true })
    test.assertEqual(5000, world.welcome:OnSince())
    world.welcome:Set({ on = false })
    test.assertEqual(nil, world.welcome:OnSince())
    world.time = 7000
    world.welcome:Set({ on = true })
    test.assertEqual(7000, world.welcome:OnSince())
end)

test.test("guild welcome: only officers change it, and only to text that fits a mail", function()
    local _, member = newWelcome("cog wheel-camelot")
    local saved, reason = member.welcome:Set({ subject = "Hi" })
    test.assertEqual(nil, saved)
    test.assertEqual("only officers can change it", reason)

    local _, world = newWelcome("tool box-camelot")
    saved, reason = world.welcome:Set({ subject = string.rep("a", 65) })
    test.assertEqual(nil, saved)
    test.assertEqual("it can't be set to that", reason)
    test.assertEqual(nil, (world.welcome:Set({ on = "yes" })))
    test.assertTrue(world.welcome:Set({ subject = string.rep("a", 64), body = string.rep("b", 500) }))
    test.assertEqual(0, #member.sent)
end)

-- Newcomers -------------------------------------------------------------------

local DAY = 24 * 60 * 60

-- An officer's add-on in a guild with Tool Box (the officer) and Ann Bell,
-- welcome mail switched on at 1000. `world.joined(name)` and
-- `world.scan(names)` stand in for the join message and a roster scan.
local function newGuild()
    local addon, world = newWelcome("tool box-camelot", { time = 1000 })
    local partition = world.partition
    partition:RecordCharacter("tool box-camelot", { name = "Tool Box", rankIndex = 1 })
    partition:RecordCharacter("ann bell-camelot", { name = "Ann Bell", rankIndex = 2 })
    world.welcome.keyOf = function(rawName)
        return string.lower(rawName) .. "-camelot"
    end
    world.welcome:Set({ on = true })
    function world.joined(name)
        return world.welcome:OnJoined(name)
    end
    -- Records the characters, then tells the welcome about them.
    function world.scan(names)
        local keys = {}
        local index
        for index = 1, #names do
            local key = string.lower(names[index]) .. "-camelot"
            partition:RecordCharacter(key, { name = names[index], rankIndex = 3 })
            table.insert(keys, key)
        end
        return world.welcome:OnScan(keys)
    end
    return addon, world
end

test.test("guild welcome newcomers: someone who joins is due 24 hours after being first seen", function()
    local _, world = newGuild()
    world.time = 2000

    test.assertTrue(world.joined("Zed Stone"))
    world.scan({ "Zed Stone" })
    test.assertEqual(2000, world.partition:GetWelcomeLedger().seen["zed stone-camelot"])
    test.assertEqual(0, #world.welcome:Due(2000 + DAY - 1))
    test.assertEqual("zed stone-camelot", table.concat(world.welcome:Due(2000 + DAY), ","))
end)

test.test("guild welcome newcomers: a scan notes new characters, but not the guild's first scan", function()
    -- Everyone in this scan is new to the add-on: it's the first look.
    local _, fresh = newWelcome("tool box-camelot", { time = 1000 })
    fresh.welcome:Set({ on = true })
    fresh.partition:RecordCharacter("tool box-camelot", { name = "Tool Box", rankIndex = 1 })
    test.assertEqual(0, fresh.welcome:OnScan({ "tool box-camelot" }))

    local _, world = newGuild()
    world.time = 3000
    test.assertEqual(2, world.scan({ "Zed Stone", "Bo Reed" }))
    test.assertEqual(2, #world.welcome:Due(3000 + DAY))
end)

test.test("guild welcome newcomers: nobody is noted while it's off, or before it was switched on", function()
    local _, world = newGuild()
    world.welcome:Set({ on = false })
    world.time = 2000
    test.assertFalse(world.joined("Zed Stone"))
    test.assertEqual(0, world.scan({ "Zed Stone" }))

    world.welcome:Set({ on = true })
    world.time = 2500
    -- Zed is known now: the rejoin message doesn't make Zed new.
    test.assertFalse(world.joined("Zed Stone"))
    test.assertEqual(0, #world.welcome:Due(2500 + 2 * DAY))
end)

test.test("guild welcome newcomers: someone the add-on already knew is rejoining, not new", function()
    local _, world = newGuild()
    world.partition:MarkDeparted("ann bell-camelot", 1500)
    world.time = 2000

    test.assertFalse(world.joined("Ann Bell"))
    test.assertEqual(0, #world.welcome:Due(2000 + DAY))
end)

test.test("guild welcome newcomers: an alt linked during the wait is skipped for good", function()
    local _, world = newGuild()
    world.time = 2000
    world.scan({ "Cog Wheel" })
    world.partition:JoinPlayerOf("cog wheel-camelot", "ann bell-camelot", "note")

    test.assertEqual(0, #world.welcome:Due(2000 + DAY))
    test.assertEqual(nil, world.partition:GetWelcomeLedger().seen["cog wheel-camelot"])
end)

test.test("guild welcome newcomers: a member's new alt never gets it, even after the member left", function()
    local _, world = newGuild()
    world.partition:MarkDeparted("ann bell-camelot", 1500)
    world.time = 2000
    world.scan({ "Cog Wheel" })
    world.partition:JoinPlayerOf("cog wheel-camelot", "ann bell-camelot", "note")

    test.assertEqual(0, #world.welcome:Due(2000 + DAY))
end)

test.test("guild welcome newcomers: a new player with two new characters gets one, on their main", function()
    local _, world = newGuild()
    world.time = 2000
    world.scan({ "Zed Stone" })
    world.time = 2100
    world.scan({ "Bo Stone" })
    world.partition:JoinPlayerOf("zed stone-camelot", "bo stone-camelot", "note")

    -- Bo is the main; Bo was seen later, so it's due a little later.
    test.assertEqual(0, #world.welcome:Due(2000 + DAY))
    test.assertEqual("bo stone-camelot", table.concat(world.welcome:Due(2100 + DAY), ","))

    -- Once Bo is welcomed, Zed is done too.
    test.assertTrue(world.welcome:MarkWelcomed("bo stone-camelot", 2100 + DAY, "tool box-camelot"))
    test.assertEqual(0, #world.welcome:Due(2100 + 2 * DAY))
    test.assertEqual(nil, world.partition:GetWelcomeLedger().seen["zed stone-camelot"])
end)

test.test("guild welcome newcomers: without a main, the first seen of a new player's characters gets it", function()
    local _, world = newGuild()
    world.time = 2000
    world.scan({ "Zed Stone" })
    world.time = 2100
    world.scan({ "Bo Stone" })
    world.partition:JoinPlayerOf("bo stone-camelot", "zed stone-camelot", "note")
    local zed = world.partition:GetCharacter("zed stone-camelot")
    world.partition:GetPlayer(zed.player).main = nil

    test.assertEqual("zed stone-camelot", table.concat(world.welcome:Due(2100 + DAY), ","))
end)

test.test("guild welcome newcomers: someone who leaves before they're due is dropped", function()
    local _, world = newGuild()
    world.time = 2000
    world.scan({ "Zed Stone" })
    world.partition:MarkDeparted("zed stone-camelot", 2500)

    test.assertEqual(0, #world.welcome:Due(2000 + DAY))
    test.assertEqual(nil, world.partition:GetWelcomeLedger().seen["zed stone-camelot"])
end)

test.test("guild welcome newcomers: a welcome is recorded with its player, when and by whom, and kept", function()
    local addon, world = newGuild()
    world.time = 2000
    world.scan({ "Zed Stone" })
    world.welcome:MarkWelcomed("zed stone-camelot", 2000 + DAY, "tool box-camelot")

    local _, after = newWelcome("tool box-camelot", { addon = addon, partition = world.partition })
    test.assertTrue(after.welcome:IsWelcomed("zed stone-camelot"))
    local record = world.partition:GetWelcomeLedger().welcomed["zed stone-camelot"]
    test.assertEqual("zed stone-camelot", record.main)
    test.assertEqual(2000 + DAY, record.at)
    test.assertEqual("tool box-camelot", record.by)
    test.assertEqual(0, #after.welcome:Due(2000 + 2 * DAY))
    -- A welcomed character joining again isn't new.
    world.partition:MarkDeparted("zed stone-camelot", 9000)
    test.assertFalse(world.joined("Zed Stone"))
end)

test.test("guild welcome newcomers: a new player's alt leaving doesn't cost the player their welcome", function()
    local _, world = newGuild()
    world.time = 2000
    world.scan({ "Zed Stone", "Bo Stone" })
    world.partition:JoinPlayerOf("bo stone-camelot", "zed stone-camelot", "note")
    world.partition:MarkDeparted("bo stone-camelot", 2500)

    -- Asked twice: the alt that left is remembered, not taken for an old member.
    test.assertEqual(0, #world.welcome:Due(2100))
    test.assertEqual("zed stone-camelot", table.concat(world.welcome:Due(2000 + DAY), ","))
end)

-- The whole add-on --------------------------------------------------------------

local fixtures = require("tests.client_fixtures")

test.test("guild welcome newcomers: a roster scan in the running add-on notes someone new", function()
    local world = fixtures.newEnvironment("Retail", {
        guild = {
            name = "Knights of Camelot",
            realm = "Area 52",
            members = {
                { name = "Toolbox-Area52", class = "WARRIOR", level = 80, rank = 1, rankName = "Officer",
                    online = true, zone = "Dornogal" },
                { name = "Hammer-Area52", class = "PALADIN", level = 70, rank = 3, rankName = "Member",
                    online = true, zone = "Dornogal" },
            },
        },
        playerName = "Toolbox",
    })
    fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world, 5)
    local welcome = world.addon.guildWelcome
    test.assertTrue(welcome:Set({ subject = "Welcome!", on = true }))

    table.insert(world.guild.members, { name = "Newbie-Area52", class = "MAGE", level = 10, rank = 4,
        rankName = "Initiate", online = true, zone = "Dornogal" })
    fixtures.slash(world, "rescan")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world, 5)

    local _, partition = world.addon.rosterController:QuietContext()
    local seen = partition:GetWelcomeLedger().seen
    local keys = {}
    local key
    for key in pairs(seen) do
        table.insert(keys, key)
    end
    test.assertEqual(1, #keys)
    test.assertContains(keys[1], "newbie")
end)
