local test = require("tests.test_helper")

-- Telling a guild chat line bridged from Discord apart from a normal one,
-- and what `/agf probe discord` prints.
local function load()
    return test.newAddon("Core/DiscordBridge.lua").DiscordBridge
end

local INFO = {
    fromDiscord = true,
    globalName = "FinalAsgard",
    userID = "0x02E1A",
    lastOnlineGUID = "Player-3676-0AB12345",
    lastOnlineName = "Brightmane",
}

local function onRoster(names)
    return function(name)
        return names[name] == true
    end
end

test.test("discord bridge: a discordInfo.fromDiscord line yields the Discord ID, member, linked character and text",
    function()
    local DiscordBridge = load()

    local bridged = DiscordBridge.Classify("hi all", "FinalAsgard", INFO, {
        now = function()
            return 1796400000
        end,
    })

    test.assertEqual("FinalAsgard", bridged.discordId)
    test.assertEqual("0x02E1A", bridged.memberId)
    test.assertEqual("Player-3676-0AB12345", bridged.linkedGuid)
    test.assertEqual("Brightmane", bridged.linkedName)
    test.assertEqual("hi all", bridged.text)
    test.assertEqual(1796400000, bridged.time)
    test.assertEqual(nil, bridged.fallback)
end)

test.test("discord bridge: normal guild lines are ignored", function()
    local DiscordBridge = load()
    local options = { onRoster = onRoster({ ["Hammer-Area52"] = true }) }

    test.assertEqual(nil, DiscordBridge.Classify("hi", "Hammer-Area52", nil, options), "no discordInfo")
    test.assertEqual(nil, DiscordBridge.Classify("hi", "Hammer-Area52", { fromDiscord = false }, options))
    test.assertEqual(nil, DiscordBridge.Classify("hi", "Hammer-Area52", {}, options), "an empty one")
    test.assertEqual(nil, DiscordBridge.Classify("hi", "Stranger", { fromDiscord = false }, options),
        "discordInfo says it isn't bridged, whoever the sender is")
    test.assertEqual(nil, DiscordBridge.Classify("hi", "", { fromDiscord = true }, options),
        "no Discord name to go by")
    test.assertEqual(nil, DiscordBridge.Classify("hi", "?", { fromDiscord = true, globalName = "?" }, options),
        "only hidden names")
end)

test.test("discord bridge: a line as the client sends it reads the Discord ID from its sender", function()
    local DiscordBridge = load()
    -- From /agf probe discord in game (#462): the text and globalName are
    -- hidden as "?", and userID is 1 for everyone.
    local info = {
        fromDiscord = true,
        globalName = "?",
        userID = 1,
        lastOnlineGUID = "Player-6925-01753F92",
        lastOnlineName = "Stormblessed Zelwindran",
    }

    local bridged = DiscordBridge.Classify("?", "FinalAsgard", info, {})

    test.assertEqual("FinalAsgard", bridged.discordId, "the sender, not the hidden globalName")
    test.assertEqual("name:finalasgard", bridged.memberId, "made from the Discord ID, not userID 1")
    test.assertEqual("Player-6925-01753F92", bridged.linkedGuid)
    test.assertEqual("Stormblessed Zelwindran", bridged.linkedName)
    test.assertEqual("name:thatone", DiscordBridge.Classify("?", "Thatone", info, {}).memberId,
        "someone else is another member, though both say userID 1")
    test.assertEqual("FinalAsgard", DiscordBridge.Classify("?", "?", {
        fromDiscord = true, globalName = "FinalAsgard", userID = 1,
    }, {}).discordId, "globalName when the sender is hidden")
end)

test.test("discord bridge: the fallback is only for lines without discordInfo from a sender off the roster", function()
    local DiscordBridge = load()
    local options = { onRoster = onRoster({ ["Hammer-Area52"] = true }) }

    local bridged = DiscordBridge.Classify("hello", "Zelwindran", nil, options)
    test.assertEqual("Zelwindran", bridged.discordId)
    test.assertEqual("hello", bridged.text)
    test.assertTrue(bridged.fallback)
    test.assertEqual(nil, bridged.memberId, "no member ID")
    test.assertEqual(nil, bridged.linkedName, "no linked character")
    test.assertEqual(nil, bridged.linkedGuid)
    test.assertEqual("Zelwindran", DiscordBridge.Classify("hello", "Zelwindran", {}, options).discordId,
        "an empty discordInfo")

    test.assertEqual(nil, DiscordBridge.Classify("hello", "Hammer-Area52", nil, options), "a roster sender")
    test.assertEqual(nil, DiscordBridge.Classify("hello", "Zelwindran", nil, {}), "nobody to ask about the roster")
    test.assertEqual(nil, DiscordBridge.Classify("hello", "Zelwindran", nil, { onRoster = function() end }),
        "a roster that isn't known")
end)

test.test("discord bridge: secret or missing values mean not bridged, never an error", function()
    local DiscordBridge = load()
    local secret = {}
    local function isSecret(value)
        return value == secret
    end
    local function with(field, value)
        local info = {}
        local key
        for key in pairs(INFO) do
            info[key] = INFO[key]
        end
        info[field] = value
        return info
    end

    test.assertEqual(nil, DiscordBridge.Classify(secret, "FinalAsgard", INFO, { isSecret = isSecret }))
    test.assertEqual(nil, DiscordBridge.Classify("hi", secret, INFO, { isSecret = isSecret }))
    test.assertEqual(nil, DiscordBridge.Classify("hi", "FinalAsgard", secret, { isSecret = isSecret }))
    test.assertEqual(nil, DiscordBridge.Classify("hi", "FinalAsgard", with("fromDiscord", secret),
        { isSecret = isSecret }))
    test.assertEqual("FinalAsgard", DiscordBridge.Classify("hi", "FinalAsgard", with("globalName", secret),
        { isSecret = isSecret }).discordId, "a secret globalName isn't needed")
    test.assertEqual(nil, DiscordBridge.Classify("hi", "?", with("globalName", secret), { isSecret = isSecret }))
    test.assertEqual(nil, DiscordBridge.Classify(nil, "FinalAsgard", INFO, {}))
    test.assertEqual(nil, DiscordBridge.Classify("hi", nil, INFO, {}))
    test.assertEqual(nil, DiscordBridge.Classify("hi", "FinalAsgard", INFO, { isSecret = function()
        error("no secrets API")
    end }))

    -- A secret linked character is left out; the line is still bridged.
    local bridged = DiscordBridge.Classify("hi", "FinalAsgard", with("lastOnlineName", secret),
        { isSecret = isSecret })
    test.assertEqual("FinalAsgard", bridged.discordId)
    test.assertEqual(nil, bridged.linkedName)
end)

test.test("discord bridge: the probe prints every argument, with discordInfo field by field", function()
    local DiscordBridge = load()
    local secret = {}
    local info = { fromDiscord = true, globalName = "FinalAsgard", userID = secret, extra = 7 }
    local arguments = { "hi", "FinalAsgard", n = 18 }
    arguments[11] = 501
    arguments[18] = info

    local lines = DiscordBridge.ProbeLines(arguments, function(value)
        return value == secret
    end)

    test.assertEqual('1: "hi"', lines[1])
    test.assertEqual('2: "FinalAsgard"', lines[2])
    test.assertEqual("3: nil", lines[3])
    test.assertEqual("11: 501", lines[11])
    test.assertEqual("18 discordInfo:", lines[18])
    test.assertEqual("    fromDiscord = true", lines[19])
    test.assertEqual('    globalName = "FinalAsgard"', lines[20])
    test.assertEqual("    userID = <secret>", lines[21])
    test.assertEqual("    lastOnlineGUID = nil", lines[22])
    test.assertEqual("    lastOnlineName = nil", lines[23])
    test.assertEqual("    extra = 7", lines[24], "fields it doesn't know yet too")

    -- Fewer arguments still reach the 18th, as nil.
    lines = DiscordBridge.ProbeLines({ "hi", "Hammer", n = 2 })
    test.assertEqual(18, #lines)
    test.assertEqual("18 discordInfo: nil", lines[18])
end)

test.test("discord bridge: the probe covers the next five guild lines, then stops until started again", function()
    local DiscordBridge = load()
    local probe = DiscordBridge.CreateProbe()

    test.assertEqual(nil, probe:Take({ "hi", "Hammer", n = 2 }), "not started")
    probe:Start()
    local index
    for index = 1, 5 do
        local lines = probe:Take({ "line " .. index, "Hammer", n = 2 })
        test.assertEqual("Guild line " .. index .. " of 5:", lines[1])
        test.assertEqual('  1: "line ' .. index .. '"', lines[2])
    end
    test.assertFalse(probe:IsArmed())
    test.assertEqual(nil, probe:Take({ "line 6", "Hammer", n = 2 }))
    probe:Start()
    test.assertEqual("Guild line 1 of 5:", probe:Take({ "again", "Hammer", n = 2 })[1])
end)
