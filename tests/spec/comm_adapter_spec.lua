local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")

-- The comm adapter never raises, and does nothing when it can't work.
local function build(options)
    local world = fixtures.newEnvironment("Retail", options)
    local addon = test.newAddon("Adapters/ClientProfile.lua", "Adapters/WoW.lua", "Adapters/Comm.lua", "Core/WhisperGate.lua")
    local client = addon.Compatibility.Create(world.environment)
    return world, addon.Comm.Create(client, "AGFSync")
end

test.test("without the comm libraries, sync stays off quietly", function()
    local world, comm = build({ missingLibraries = { "AceComm-3.0" } })

    test.assertFalse(comm:Start(function() end))
    test.assertFalse(comm:Broadcast({ v = 1 }))
    test.assertEqual(0, #world.sentMessages)
end)

test.test("only guild messages that deserialize to a table are passed on", function()
    local world, comm = build()
    local received = {}
    test.assertTrue(comm:Start(function(message, sender)
        table.insert(received, { message = message, sender = sender })
    end))
    local handler = world.commHandlers.AGFSync
    local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")

    handler("AGFSync", serializer:Serialize({ v = 1 }), "WHISPER", "Hammer-Area52")
    handler("AGFSync", "garbage", "GUILD", "Hammer-Area52")
    handler("AGFSync", serializer:Serialize("text"), "GUILD", "Hammer-Area52")
    handler("AGFSync", serializer:Serialize({ v = 1 }), "GUILD", "Hammer-Area52")

    test.assertEqual(1, #received)
    test.assertEqual(1, received[1].message.v)
    test.assertEqual("Hammer-Area52", received[1].sender)
end)

test.test("whispers go to one character at BULK, and whispered messages only to the whisper receiver", function()
    local world, comm = build()
    local guild, whispered = {}, {}
    test.assertTrue(comm:Start(function(message)
        table.insert(guild, message)
    end, function(message, sender)
        table.insert(whispered, { message = message, sender = sender })
    end))
    local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")

    test.assertTrue(comm:Whisper({ v = 1, t = "gm-near" }, "Hammer-Area52"))
    local sent = world.sentMessages[1]
    test.assertEqual("WHISPER", sent.distribution)
    test.assertEqual("Hammer-Area52", sent.recipient)
    test.assertEqual("BULK", sent.priority)
    test.assertFalse(comm:Whisper({ v = 1 }, ""))

    world.commHandlers.AGFSync("AGFSync", serializer:Serialize({ v = 1, t = "gm-near" }), "WHISPER", "Hammer-Area52")
    test.assertEqual(0, #guild)
    test.assertEqual(1, #whispered)
    test.assertEqual("gm-near", whispered[1].message.t)
    test.assertEqual("Hammer-Area52", whispered[1].sender)
end)

test.test("officer channel messages go out at BULK, and only to the officer receiver", function()
    local world, comm = build()
    local guild, officer = {}, {}
    test.assertTrue(comm:Start(function(message)
        table.insert(guild, message)
    end, nil, function(message, sender)
        table.insert(officer, { message = message, sender = sender })
    end))
    local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")

    test.assertTrue(comm:SendOfficers({ v = 1, t = "logping" }))
    test.assertEqual("OFFICER", world.sentMessages[1].distribution)
    test.assertEqual("BULK", world.sentMessages[1].priority)
    test.assertFalse(comm:SendOfficers("text"))

    world.commHandlers.AGFSync("AGFSync", serializer:Serialize({ v = 1, t = "logping" }), "OFFICER", "Anvil-Area52")
    test.assertEqual(0, #guild)
    test.assertEqual(1, #officer)
    test.assertEqual("Anvil-Area52", officer[1].sender)
end)

test.test("every add-on message heard, on any channel, reports its sender first", function()
    local world, comm = build()
    local heard, guild = {}, {}
    comm:OnHeard(function(sender)
        table.insert(heard, sender)
        error("a failing hook doesn't stop the message")
    end)
    comm:Start(function(message)
        table.insert(guild, message)
    end)
    local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")
    local handler = world.commHandlers.AGFSync

    handler("AGFSync", serializer:Serialize({ v = 1 }), "GUILD", "Hammer-Area52")
    handler("AGFSync", serializer:Serialize({ v = 1 }), "WHISPER", "Anvil-Area52")
    handler("AGFSync", serializer:Serialize({ v = 1 }), "OFFICER", "Tongs-Area52")
    handler("AGFSync", "garbage", "GUILD", "Bolt-Area52")
    handler("AGFSync", serializer:Serialize("text"), "GUILD", "Bolt-Area52")

    test.assertEqual(3, #heard, "only messages that are really this add-on's")
    test.assertEqual("Hammer-Area52", heard[1])
    test.assertEqual("Anvil-Area52", heard[2], "even on a channel with no receiver")
    test.assertEqual("Tongs-Area52", heard[3])
    test.assertEqual(1, #guild)
end)

test.test("a whisper that fails returns false without raising", function()
    local world, comm = build()
    comm:Start(function() end)
    world.whisperFails = true

    test.assertFalse(comm:Whisper({ v = 1 }, "Hammer-Area52"))
    test.assertTrue(comm:Broadcast({ v = 1 }))
end)

test.test("a receiver that raises doesn't break the channel", function()
    local world, comm = build()
    comm:Start(function()
        error("receiver failed")
    end)
    local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")

    world.commHandlers.AGFSync("AGFSync", serializer:Serialize({ v = 1 }), "GUILD", "Hammer-Area52")
end)

test.test("rank permissions come from the rank flags, or nil when the client can't say", function()
    local world, comm = build()

    test.assertTrue(comm:RankCanViewOfficerNotes(1))
    test.assertFalse(comm:RankCanViewOfficerNotes(3))
    test.assertEqual(nil, comm:RankCanViewOfficerNotes(nil))
    test.assertTrue(comm:RankHasFlag(1, 4))
    test.assertFalse(comm:RankHasFlag(3, 3))

    world.environment.C_GuildInfo.GuildControlGetRankFlags = function()
        error("not allowed")
    end
    test.assertEqual(nil, comm:RankCanViewOfficerNotes(1))
    world.environment.C_GuildInfo.GuildControlGetRankFlags = nil
    test.assertEqual(nil, comm:RankCanViewOfficerNotes(1))
end)

test.test("the player is busy in combat, and on Retail in boss encounters and keystone runs", function()
    local world, comm = build()
    test.assertFalse(comm:IsBusy())

    world.inCombat = true
    test.assertTrue(comm:IsBusy())
    world.inCombat = false
    world.inEncounter = true
    test.assertTrue(comm:IsBusy())
    world.inEncounter = false
    world.inKeystone = true
    test.assertTrue(comm:IsBusy())
    world.inKeystone = false
    test.assertFalse(comm:IsBusy())
end)

test.test("a client without encounter or keystone checks is busy only in combat, and a failing check is ignored", function()
    local world, comm = build()
    world.environment.IsEncounterInProgress = nil
    world.environment.C_ChallengeMode = nil
    world.inEncounter = true
    world.inKeystone = true
    test.assertFalse(comm:IsBusy())

    world.environment.InCombatLockdown = function()
        error("not now")
    end
    test.assertFalse(comm:IsBusy())
end)

test.test("live messages go under the live prefix at NORMAL, with a copy under the sync prefix", function()
    local world = fixtures.newEnvironment("Retail")
    local addon = test.newAddon("Adapters/ClientProfile.lua", "Adapters/WoW.lua", "Adapters/Comm.lua", "Core/WhisperGate.lua")
    local comm = addon.Comm.Create(addon.Compatibility.Create(world.environment), "AGFSync", "AGFLive")
    local guild, officer, whispered = {}, {}, {}
    test.assertTrue(comm:Start(function(message)
        table.insert(guild, message)
    end, function(message)
        table.insert(whispered, message)
    end, function(message)
        table.insert(officer, message)
    end))
    local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")

    test.assertTrue(comm:BroadcastLive({ v = 1, t = "greeted" }))
    test.assertEqual(2, #world.sentMessages)
    test.assertEqual("AGFLive", world.sentMessages[1].prefix)
    test.assertEqual("NORMAL", world.sentMessages[1].priority)
    test.assertEqual("GUILD", world.sentMessages[1].distribution)
    test.assertEqual("AGFSync", world.sentMessages[2].prefix, "older add-ons still hear it")
    test.assertEqual("NORMAL", world.sentMessages[2].priority)

    test.assertTrue(comm:SendOfficers({ v = 1, t = "logping" }, true))
    test.assertEqual("AGFLive", world.sentMessages[3].prefix)
    test.assertEqual("OFFICER", world.sentMessages[3].distribution)
    test.assertTrue(comm:Whisper({ v = 1, t = "logpong" }, "Anvil-Area52", true))
    test.assertEqual("AGFLive", world.sentMessages[5].prefix)
    test.assertEqual("Anvil-Area52", world.sentMessages[5].recipient)

    -- Sync traffic stays under the sync prefix alone.
    test.assertTrue(comm:Broadcast({ v = 1 }))
    test.assertEqual(6, #world.sentMessages, "the whisper went once, with no copy")
    test.assertEqual("AGFSync", world.sentMessages[6].prefix)
    test.assertEqual("BULK", world.sentMessages[6].priority)

    -- Both prefixes reach the same receivers.
    world.commHandlers.AGFLive("AGFLive", serializer:Serialize({ v = 1, t = "greeted" }), "GUILD", "Hammer-Area52")
    world.commHandlers.AGFLive("AGFLive", serializer:Serialize({ v = 1, t = "logping" }), "OFFICER", "Anvil-Area52")
    world.commHandlers.AGFLive("AGFLive", serializer:Serialize({ v = 1, t = "logpong" }), "WHISPER", "Anvil-Area52")
    test.assertEqual(1, #guild)
    test.assertEqual(1, #officer)
    test.assertEqual(1, #whispered)
end)

test.test("Guild LFG Board messages go under the LFG prefix at NORMAL, with a copy under the sync prefix", function()
    local world = fixtures.newEnvironment("Retail")
    local addon = test.newAddon("Adapters/ClientProfile.lua", "Adapters/WoW.lua", "Adapters/Comm.lua", "Core/WhisperGate.lua")
    local comm = addon.Comm.Create(addon.Compatibility.Create(world.environment), "AGFSync", "AGFLive", "AGFLfg")
    local guild, whispered = {}, {}
    test.assertTrue(comm:Start(function(message)
        table.insert(guild, message)
    end, function(message)
        table.insert(whispered, message)
    end))
    local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")

    test.assertTrue(comm:BroadcastLfg({ v = 1, t = "lfg-listing" }))
    test.assertEqual(2, #world.sentMessages)
    test.assertEqual("AGFLfg", world.sentMessages[1].prefix)
    test.assertEqual("NORMAL", world.sentMessages[1].priority)
    test.assertEqual("GUILD", world.sentMessages[1].distribution)
    test.assertEqual("AGFSync", world.sentMessages[2].prefix, "older add-ons still hear it")
    test.assertTrue(comm:WhisperLfg({ v = 1, t = "lfg-ask" }, "Anvil-Area52"))
    test.assertEqual("AGFLfg", world.sentMessages[3].prefix)
    test.assertEqual("WHISPER", world.sentMessages[3].distribution)
    test.assertEqual("Anvil-Area52", world.sentMessages[3].recipient)
    test.assertTrue(comm:WhisperedRecently("Anvil-Area52"))
    -- Live messages keep the live prefix.
    test.assertTrue(comm:BroadcastLive({ v = 1, t = "greeted" }))
    test.assertEqual("AGFLive", world.sentMessages[4].prefix)

    world.commHandlers.AGFLfg("AGFLfg", serializer:Serialize({ v = 1, t = "lfg-listing" }), "GUILD", "Hammer-Area52")
    world.commHandlers.AGFLfg("AGFLfg", serializer:Serialize({ v = 1, t = "lfg-ask" }), "WHISPER", "Hammer-Area52")
    test.assertEqual(1, #guild)
    test.assertEqual(1, #whispered)

    -- Without the LFG prefix, they go live.
    local fallback = addon.Comm.Create(addon.Compatibility.Create(world.environment), "AGFSync", "AGFLive")
    fallback:Start(function() end)
    test.assertTrue(fallback:BroadcastLfg({ v = 1 }))
    test.assertEqual("AGFLive", world.sentMessages[#world.sentMessages - 1].prefix)
end)

test.test("without a live prefix, live messages go under the sync prefix at NORMAL", function()
    local world, comm = build()
    comm:Start(function() end)

    test.assertTrue(comm:BroadcastLive({ v = 1 }))
    test.assertEqual(1, #world.sentMessages)
    test.assertEqual("AGFSync", world.sentMessages[1].prefix)
    test.assertEqual("NORMAL", world.sentMessages[1].priority)
end)

test.test("every message sent carries the add-on's release version, and each one heard passes its sender's on", function()
    local world, comm = build()
    local heard = {}
    comm:OnHeard(function(sender, version)
        table.insert(heard, { sender = sender, version = version })
    end)
    test.assertTrue(comm:Start(function() end))
    local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")
    local function sentMessage(index)
        local _, message = serializer:Deserialize(world.sentMessages[index].text)
        return message
    end

    -- No version set (a Dev build): messages go out as they are.
    test.assertTrue(comm:Broadcast({ v = 1, t = "x" }))
    test.assertEqual(nil, sentMessage(1).av)

    comm:SetVersion("v1.0.0")
    local message = { v = 1, t = "x" }
    test.assertTrue(comm:Broadcast(message))
    test.assertEqual("v1.0.0", sentMessage(2).av)
    test.assertEqual(1, sentMessage(2).v)
    test.assertEqual(nil, message.av, "the caller's table is left alone")
    test.assertTrue(comm:Whisper({ v = 1 }, "Hammer-Area52"))
    test.assertEqual("v1.0.0", sentMessage(3).av)

    world.commHandlers.AGFSync("AGFSync", serializer:Serialize({ v = 1, av = "v1.1.0" }), "GUILD", "Anvil-Area52")
    world.commHandlers.AGFSync("AGFSync", serializer:Serialize({ v = 1 }), "GUILD", "Bolt-Area52")
    world.commHandlers.AGFSync("AGFSync", serializer:Serialize({ v = 1, av = 7 }), "GUILD", "Rust-Area52")
    test.assertEqual("Anvil-Area52", heard[1].sender)
    test.assertEqual("v1.1.0", heard[1].version)
    test.assertEqual(nil, heard[2].version)
    test.assertEqual(nil, heard[3].version, "a version that isn't text counts as none")
end)

test.test("the Fellowship channel: joined hidden, sends there paced, and its messages reach only the channel receiver",
    function()
        local world, comm = build()
        local client = comm.client
        local guild, channel = {}, {}
        test.assertTrue(comm:Start(function(message)
            table.insert(guild, message)
        end, nil, nil, function(message, sender)
            table.insert(channel, { message = message, sender = sender })
        end))
        local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")

        -- Not in a channel: nothing goes out.
        test.assertFalse(comm:HasChannel())
        test.assertFalse(comm:BroadcastChannel({ v = 2 }))
        test.assertEqual(0, #world.sentMessages)

        local number = client:JoinHiddenChannel("AGFabc123", "secret")
        test.assertEqual(2, number, "the next free channel number")
        test.assertEqual("secret", world.passwords.AGFabc123)
        test.assertEqual(number, client:JoinHiddenChannel("AGFabc123", "secret"), "joined once")
        comm:UseChannel(number)
        test.assertTrue(comm:HasChannel())

        test.assertTrue(comm:BroadcastChannel({ v = 2, n = 1 }))
        test.assertTrue(comm:BroadcastChannel({ v = 2, n = 2 }))
        test.assertEqual(1, #world.sentMessages, "the second waits its turn")
        test.assertEqual("CHANNEL", world.sentMessages[1].distribution)
        test.assertEqual(number, world.sentMessages[1].recipient)
        test.assertEqual("BULK", world.sentMessages[1].priority)
        fixtures.runTimers(world, 0.25)
        test.assertEqual(2, #world.sentMessages)

        -- The probe's messages go out at once.
        test.assertTrue(comm:BroadcastChannel({ v = 2, n = 3 }, "ALERT", true))
        test.assertTrue(comm:BroadcastChannel({ v = 2, n = 4 }, "ALERT", true))
        test.assertEqual(4, #world.sentMessages)
        test.assertEqual("ALERT", world.sentMessages[4].priority)

        world.commHandlers.AGFSync("AGFSync", serializer:Serialize({ v = 2 }), "CHANNEL", "Forge-Area52")
        test.assertEqual(0, #channel, "handled one frame later")
        fixtures.runTimers(world, 0)
        test.assertEqual(0, #guild)
        test.assertEqual(1, #channel)
        test.assertEqual("Forge-Area52", channel[1].sender)

        test.assertTrue(client:LeaveChannel("AGFabc123"))
        test.assertFalse(client:LeaveChannel("AGFabc123"), "already left")
        comm:UseChannel(nil)
        test.assertFalse(comm:BroadcastChannel({ v = 2 }))
    end)

test.test("the Greater channel: its own prefix, only to its channel, heard only by its receiver", function()
    local world = fixtures.newEnvironment("Retail")
    local addon = test.newAddon("Adapters/ClientProfile.lua", "Adapters/WoW.lua", "Adapters/Comm.lua", "Core/WhisperGate.lua")
    local client = addon.Compatibility.Create(world.environment)
    local comm = addon.Comm.Create(client, "AGFSync", nil, nil, "AGFGreater")
    local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")
    local guild, channel, greater = {}, {}, {}
    test.assertTrue(comm:Start(function(message)
        table.insert(guild, message)
    end, nil, nil, function(message)
        table.insert(channel, message)
    end, function(message, sender)
        table.insert(greater, { message = message, sender = sender })
    end))

    -- Not in the public channel: nothing goes out.
    test.assertFalse(comm:BroadcastGreater({ v = 1 }))
    comm:UseGreaterChannel(client:JoinHiddenChannel("AGFGreater"))
    test.assertTrue(comm:BroadcastGreater({ v = 1, n = 1 }))
    test.assertEqual(1, #world.sentMessages)
    test.assertEqual("AGFGreater", world.sentMessages[1].prefix)
    test.assertEqual("CHANNEL", world.sentMessages[1].distribution)

    -- Heard under the Greater prefix on a channel: only the Greater receiver.
    world.commHandlers.AGFGreater("AGFGreater", serializer:Serialize({ v = 1 }), "CHANNEL", "Stranger-Area52")
    test.assertEqual(1, #greater)
    test.assertEqual("Stranger-Area52", greater[1].sender)
    -- Under the Greater prefix anywhere else: nobody.
    world.commHandlers.AGFGreater("AGFGreater", serializer:Serialize({ v = 1 }), "GUILD", "Stranger-Area52")
    test.assertEqual(0, #guild)
    test.assertEqual(1, #greater)
    -- The Fellowship's channel receiver never hears the Greater prefix.
    test.assertEqual(0, #channel)

    comm:UseGreaterChannel(nil)
    test.assertFalse(comm:BroadcastGreater({ v = 1 }))
end)

test.test("the Fellowship channel: an LFG message waits only behind others above BULK, not a sync's backlog",
    function()
        local world, comm = build()
        local client = comm.client
        local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")
        test.assertTrue(comm:Start(function() end, nil, nil, function() end))
        comm:UseChannel(client:JoinHiddenChannel("AGFabc123", "secret"))

        test.assertTrue(comm:BroadcastChannel({ v = 2, n = 1 }))
        test.assertTrue(comm:BroadcastChannel({ v = 2, n = 2 }))
        test.assertTrue(comm:BroadcastChannel({ v = 2, n = 3 }))
        test.assertTrue(comm:BroadcastChannel({ v = 2, n = "lfg1" }, "NORMAL"))
        test.assertTrue(comm:BroadcastChannel({ v = 2, n = "lfg2" }, "NORMAL"))
        local index
        for index = 1, 4 do
            fixtures.runTimers(world, 0.25)
        end
        local order = {}
        for index = 1, #world.sentMessages do
            local _, message = serializer:Deserialize(world.sentMessages[index].text)
            order[index] = tostring(message.n)
        end
        test.assertEqual("1,lfg1,lfg2,2,3", table.concat(order, ","))
        test.assertEqual("NORMAL", world.sentMessages[2].priority)
    end)


-- A comm adapter with a whisper gate, whose online check answers from `online`.
local function whisperBuild(options)
    local world = fixtures.newEnvironment("Retail", options)
    local addon = test.newAddon("Adapters/ClientProfile.lua", "Adapters/WoW.lua", "Adapters/Comm.lua",
        "Core/WhisperGate.lua")
    local comm = addon.Comm.Create(addon.Compatibility.Create(world.environment), "AGFSync", "AGFLive", "AGFLfg")
    comm:Start(function() end)
    return world, comm
end

local function whispersTo(world, name)
    local count = 0
    local index
    for index = 1, #world.sentMessages do
        if world.sentMessages[index].distribution == "WHISPER" and world.sentMessages[index].recipient == name then
            count = count + 1
        end
    end
    return count
end

test.test("a whisper goes once, under the live or LFG prefix only", function()
    local world, comm = whisperBuild()
    test.assertTrue(comm:WhisperLfg({ v = 1, t = "lfg-ask" }, "Hammer-Area52"))
    test.assertTrue(comm:Whisper({ v = 1, t = "partners" }, "Anvil-Area52", true))
    test.assertEqual(2, #world.sentMessages)
    test.assertEqual("AGFLfg", world.sentMessages[1].prefix)
    test.assertEqual("AGFLive", world.sentMessages[2].prefix)
end)

test.test("a whisper to a known-offline player is not sent, and the probe counts it", function()
    local world, comm = whisperBuild()
    local online = {}
    comm:SetOnlineCheck(function(name)
        return online[name]
    end)
    online["Hammer-Area52"] = false
    local sent, why = comm:WhisperLfg({ v = 1, t = "lfg-ask" }, "Hammer-Area52")
    test.assertFalse(sent)
    test.assertEqual("offline", why)
    test.assertEqual(0, #world.sentMessages)
    test.assertContains(table.concat(comm:WhisperProbeLines(), "\n"), "0 sent, 1 held back as offline")

    -- Reported online again by the roster: it goes.
    online["Hammer-Area52"] = true
    test.assertTrue(comm:WhisperLfg({ v = 1, t = "lfg-ask" }, "Hammer-Area52"))
    test.assertEqual(1, #world.sentMessages)

    -- A presence line saying they're offline holds them back too.
    comm:MarkOffline("Anvil")
    test.assertFalse(comm:WhisperLfg({ v = 1, t = "lfg-ask" }, "Anvil-Area52"))
    comm:MarkOnline("Anvil-Area52")
    test.assertTrue(comm:WhisperLfg({ v = 1, t = "lfg-ask" }, "Anvil-Area52"))
end)

test.test("the check runs when the message is handed over, not when it was queued", function()
    local world, comm = whisperBuild()
    world.progressDelayed = true
    local online = true
    comm:SetOnlineCheck(function()
        return online
    end)
    test.assertTrue(comm:WhisperLfg({ v = 1, t = "lfg-ask" }, "Hammer-Area52"))
    test.assertTrue(comm:WhisperLfg({ v = 1, t = "lfg-answer" }, "Hammer-Area52"), "waits its turn")
    test.assertEqual(1, whispersTo(world, "Hammer-Area52"))
    online = false
    world.flushProgress()
    test.assertEqual(1, whispersTo(world, "Hammer-Area52"), "they logged off while it waited")
end)

test.test("the next whisper goes only after the last part of the one before, and the hide window follows sent parts",
    function()
        local world, comm = whisperBuild()
        world.progressDelayed = true
        world.commParts = 3
        test.assertTrue(comm:WhisperLfg({ v = 1, t = "lfg-ask" }, "Hammer-Area52"))
        test.assertTrue(comm:WhisperLfg({ v = 1, t = "lfg-answer" }, "Hammer-Area52"))
        test.assertEqual(1, whispersTo(world, "Hammer-Area52"))
        test.assertFalse(comm:WhisperedRecently("Hammer"), "no part has gone out yet")
        test.assertFalse(comm:WhisperedAnyRecently())

        -- It waited minutes behind sync traffic; the window starts when parts go out.
        fixtures.runTimers(world, 300)
        world.flushProgress()
        test.assertEqual(2, whispersTo(world, "Hammer-Area52"))
        test.assertTrue(comm:WhisperedRecently("Hammer"))
        test.assertTrue(comm:WhisperedRecently("Hammer-Area52"))
        test.assertTrue(comm:WhisperedAnyRecently())
        fixtures.runTimers(world, 59)
        test.assertTrue(comm:WhisperedRecently("Hammer"))
        fixtures.runTimers(world, 2)
        test.assertFalse(comm:WhisperedRecently("Hammer"))
    end)

test.test("No player named drops the target's queue, holds them back and purges their library pipe", function()
    local world, comm = whisperBuild()
    -- A ChatThrottleLib of the recognized shape, holding 3 parts for Hammer and 2 for Anvil.
    local function pipe(name, parts)
        local made = { name = name }
        local index
        for index = 1, parts do
            made[index] = { "part" }
        end
        return made
    end
    local bulk = { ByName = {}, Ring = {} }
    local normal = { ByName = {}, Ring = {} }
    local hammer = pipe("AGFLfgWHISPERHammer-Area52", 3)
    local anvil = pipe("AGFLfgWHISPERAnvil-Area52", 2)
    hammer.next, hammer.prev = anvil, anvil
    anvil.next, anvil.prev = hammer, hammer
    normal.ByName[hammer.name] = hammer
    normal.ByName[anvil.name] = anvil
    normal.Ring.pos = hammer
    world.environment.ChatThrottleLib = { Prio = { BULK = bulk, NORMAL = normal } }

    world.progressDelayed = true
    test.assertTrue(comm:WhisperLfg({ v = 1, t = "lfg-ask" }, "Hammer-Area52"))
    test.assertTrue(comm:WhisperLfg({ v = 1, t = "lfg-answer" }, "Hammer-Area52"))
    test.assertTrue(comm:WhisperLfg({ v = 1, t = "lfg-ask" }, "Anvil-Area52"))
    world.flushProgress()
    world.pendingProgress = {}

    test.assertTrue(comm:NotFound("Hammer"), "it answers our whisper")
    test.assertEqual(nil, normal.ByName["AGFLfgWHISPERHammer-Area52"])
    test.assertEqual(anvil, normal.Ring.pos, "the ring moved on")
    test.assertEqual(anvil, anvil.next)
    test.assertEqual(anvil, normal.ByName["AGFLfgWHISPERAnvil-Area52"], "others are left alone")
    local text = table.concat(comm:WhisperProbeLines(), "\n")
    test.assertContains(text, "3 parts purged from the library queue")
    -- Held back for the hold, and the queued second message never goes.
    test.assertFalse(comm:WhisperLfg({ v = 1, t = "lfg-ask" }, "Hammer-Area52"))
    test.assertEqual(2, whispersTo(world, "Hammer-Area52"))
end)

test.test("an unrecognized library shape falls back to the per-target queue alone", function()
    local world, comm = whisperBuild()
    world.environment.ChatThrottleLib = { Prio = { BULK = { Queue = {} } } }
    world.progressDelayed = true
    test.assertTrue(comm:WhisperLfg({ v = 1, t = "lfg-ask" }, "Hammer-Area52"))
    test.assertTrue(comm:WhisperLfg({ v = 1, t = "lfg-answer" }, "Hammer-Area52"))
    test.assertTrue(comm:WhisperLfg({ v = 1, t = "lfg-reply" }, "Hammer-Area52"))
    world.flushProgress()
    test.assertEqual(2, whispersTo(world, "Hammer-Area52"))
    test.assertTrue(comm:NotFound("Hammer-Area52"))
    world.flushProgress()
    test.assertEqual(2, whispersTo(world, "Hammer-Area52"), "what waited was dropped")
    test.assertContains(table.concat(comm:WhisperProbeLines(), "\n"), "1 dropped after an error, 0 parts purged")

    -- No library at all.
    local other, bare = whisperBuild()
    bare:WhisperLfg({ v = 1, t = "lfg-ask" }, "Anvil-Area52")
    test.assertTrue(bare:NotFound("Anvil-Area52"))
    test.assertEqual(1, #other.sentMessages)
end)

test.test("a No player named line for a whisper the player typed is never hidden", function()
    local _, comm = whisperBuild()
    test.assertFalse(comm:WhisperedRecently("Typed"))
    test.assertFalse(comm:NotFound("Typed"))
    comm:WhisperLfg({ v = 1, t = "lfg-ask" }, "Hammer-Area52")
    test.assertFalse(comm:WhisperedRecently("Typed"))
end)

-- Source check: which channel a sync-prefix message came on (#506) -------------

-- A comm with the Fellowship's channel (number 2) and the Greater Fellowship's
-- (number 3) joined, and what each receiver heard.
local function channels()
    local world = fixtures.newEnvironment("Retail")
    local addon = test.newAddon("Adapters/ClientProfile.lua", "Adapters/WoW.lua", "Adapters/Comm.lua", "Core/WhisperGate.lua")
    local client = addon.Compatibility.Create(world.environment)
    local comm = addon.Comm.Create(client, "AGFSync", nil, nil, "AGFGreater")
    local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")
    local heard = { fellowship = {}, greater = {}, refused = {} }
    test.assertTrue(comm:Start(function() end, nil, nil, function(message, sender, _, verdict, facts)
        table.insert(heard.fellowship, { message = message, sender = sender, verdict = verdict, facts = facts })
    end, function(message, sender, lookup)
        table.insert(heard.greater, { message = message, sender = sender, lookup = lookup })
    end, function(message, sender, _, verdict)
        table.insert(heard.refused, { message = message, sender = sender, verdict = verdict })
    end))
    comm:UseChannel(client:JoinHiddenChannel("AGFfellow", "secret"))
    comm:UseGreaterChannel(client:JoinHiddenChannel("AGFGreater"))
    local function arrive(prefix, sender, number, name, message)
        if number ~= nil or name ~= nil then
            fixtures.fire(world, "CHAT_MSG_ADDON", prefix, "text", "CHANNEL", sender, "", 0, number, name, 0)
        end
        world.commHandlers[prefix](prefix, serializer:Serialize(message or { v = 2 }), "CHANNEL", sender)
        fixtures.runTimers(world, 0)
    end
    return world, comm, heard, arrive
end

test.test("channel source: a sync-prefix message on the Greater channel is refused, one on the Fellowship's is taken",
    function()
        local _, _, heard, arrive = channels()
        arrive("AGFSync", "Stranger-Area52", 3, "AGFGreater")
        test.assertEqual(0, #heard.fellowship)
        test.assertEqual("public", heard.refused[1].verdict)

        arrive("AGFSync", "Friend-Area52", 2, "AGFfellow")
        test.assertEqual(1, #heard.fellowship)
        test.assertEqual("fellowship", heard.fellowship[1].verdict)
        test.assertEqual(2, heard.fellowship[1].facts.number)
        -- The name alone is enough when the number is missing.
        arrive("AGFSync", "Friend-Area52", nil, "AGFfellow")
        test.assertEqual(2, #heard.fellowship)
        test.assertEqual("fellowship", heard.fellowship[2].verdict)
        -- Without case, and with a channel number in front.
        arrive("AGFSync", "Friend-Area52", nil, "2. agffellow")
        test.assertEqual(3, #heard.fellowship)
        test.assertEqual("fellowship", heard.fellowship[3].verdict)
    end)

test.test("channel source: the Greater prefix is handled as before, immediately", function()
    local _, _, heard, arrive = channels()
    arrive("AGFGreater", "Stranger-Area52", 3, "AGFGreater", { v = 1 })
    test.assertEqual(1, #heard.greater)
    local verdict, facts = heard.greater[1].lookup()
    test.assertEqual("public", verdict)
    test.assertEqual(3, facts.number)
    test.assertEqual(0, #heard.fellowship)
    test.assertEqual(0, #heard.refused)
end)

test.test("channel source: a sender seen on another channel is ignored on the Fellowship's for the session", function()
    local _, _, heard, arrive = channels()
    arrive("AGFSync", "Planter-Area52", 3, "AGFGreater")
    arrive("AGFSync", "Planter-Area52", 2, "AGFfellow")
    test.assertEqual(0, #heard.fellowship)
    test.assertEqual("tainted", heard.refused[2].verdict)
    -- Others are unaffected, and the Greater prefix never taints.
    arrive("AGFGreater", "Honest-Area52", 3, "AGFGreater", { v = 1 })
    arrive("AGFSync", "Honest-Area52", 2, "AGFfellow")
    test.assertEqual(1, #heard.fellowship)
end)

test.test("channel source: another add-on's prefix on another channel never taints the sender", function()
    local world, _, heard, arrive = channels()
    fixtures.fire(world, "CHAT_MSG_ADDON", "OtherAddon", "text", "CHANNEL", "Peer-Area52", "", 0, 5, "Trade", 0)
    arrive("AGFSync", "Peer-Area52", 2, "AGFfellow")
    test.assertEqual(1, #heard.fellowship)
    test.assertEqual(0, #heard.refused)
end)

test.test("channel source: with no channel facts, everything heard on a channel is taken, as today", function()
    local world, _, heard, arrive = channels()
    arrive("AGFSync", "Stranger-Area52", nil, nil)
    test.assertEqual(1, #heard.fellowship)
    test.assertEqual("unknown", heard.fellowship[1].verdict)
    -- Facts the client hides count as none.
    fixtures.fire(world, "CHAT_MSG_ADDON", "AGFSync", "t", "CHANNEL", "Other-Area52", "", 0, 0, "", 0)
    arrive("AGFSync", "Other-Area52", nil, nil)
    test.assertEqual(2, #heard.fellowship)
end)
