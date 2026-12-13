local test = require("tests.test_helper")

-- Which players break a linked guild's placement rule for their rank there.
local AG, HALL, THIRD = "Asgard's Guild", "Asgard's Hall", "Third Guild"
local NAMES = {
    [AG] = { "Thane", "Officer", "Disciple", "Initiate" },
    [HALL] = { "Warden", "Member", "Recruit" },
    [THIRD] = { "Boss", "Grunt" },
}

-- A Fellowship: characters as { key, guild, rank, player = main's key }
-- (no player: its own main), offline days by key.
local function fellowship(characters, offline)
    local addon = test.newAddon("Core/FellowshipStore.lua", "Core/RankRequirements.lua", "Core/PromotionPolicy.lua",
        "Core/PlacementPolicy.lua")
    local partition = addon.FellowshipStore.Create({ schemaVersion = 2, guilds = {} })
        :Partition({ name = AG, realm = "Area 52" })
    local index
    for index = 1, #characters do
        local character = characters[index]
        partition:RecordCharacter(character[1], { name = character[1], rankIndex = character[3], guild = character[2] })
    end
    for index = 1, #characters do
        if characters[index].player ~= nil then
            partition:JoinPlayerOf(characters[index][1], characters[index].player, "manual")
        end
    end
    local inputs = {
        partition = partition,
        guilds = { AG, HALL, THIRD },
        rules = {},
        rulesOf = function(guild)
            return nil
        end,
        rankNamesIn = function(guild)
            return NAMES[guild] or {}
        end,
        offlineDays = function(key)
            return (offline or {})[key]
        end,
    }
    inputs.rulesOf = function(guild)
        return inputs.rules[guild]
    end
    return inputs, addon.PlacementPolicy, addon
end

local function reasons(Policy, inputs)
    local list = {}
    local flags = Policy.Flags(inputs)
    local index
    for index = 1, #flags do
        table.insert(list, flags[index].guild .. ": " .. flags[index].reason)
    end
    return table.concat(list, "\n"), flags
end

test.test("placement: too many alts in a guild, judged on the player's highest rank there", function()
    local inputs, Policy = fellowship({
        { "ragna", AG, 2 }, { "ragnara", AG, 3, player = "ragna" }, { "ragnfire", AG, 3, player = "ragna" },
        { "ragnwood", AG, 3, player = "ragna" }, { "ragnhall", HALL, 1, player = "ragna" },
    })
    inputs.rules[AG] = { [2] = { alts = 1 }, [3] = { alts = 5 } }
    local text, flags = reasons(Policy, inputs)
    test.assertEqual(AG .. ": 3 alts in " .. AG .. "; Disciple allows 1", text, "the main isn't an alt")
    test.assertEqual("Disciple", flags[1].rankName)
    test.assertEqual(2, flags[1].rank)
    test.assertEqual(Policy.RULE_ALTS, flags[1].rule)
    test.assertEqual("ragnara, ragnfire, ragnwood", flags[1].charactersText)

    inputs.rules[AG][2].alts = 3
    test.assertEqual("", (reasons(Policy, inputs)), "at the limit is fine")
end)

test.test("placement: an empty rule, or a rank with none, is no limit", function()
    local inputs, Policy = fellowship({
        { "boss", AG, 0 }, { "bank1", AG, 1, player = "boss" }, { "bank2", AG, 1, player = "boss" },
    }, { boss = 400, bank1 = 400, bank2 = 400 })
    inputs.rules[AG] = { [1] = { alts = 0, altDays = 1, mainDays = 1 }, [0] = {} }
    test.assertEqual("", (reasons(Policy, inputs)), "the Guild Master's rank has no rules")
    inputs.rules[AG] = nil
    test.assertEqual("", (reasons(Policy, inputs)))
end)

test.test("placement: an alt or the main offline too long; unknown days never flag", function()
    local inputs, Policy = fellowship({
        { "corvin", AG, 3 }, { "corvash", AG, 3, player = "corvin" }, { "corvy", AG, 3, player = "corvin" },
        { "pebbles", AG, 3 }, { "nobody", AG, 3 },
    }, { corvin = 2, corvash = 47, corvy = 31, pebbles = 130 })
    inputs.rules[AG] = { [3] = { altDays = 30, mainDays = 120 } }
    local text, flags = reasons(Policy, inputs)
    test.assertEqual(AG .. ": 2 alts offline up to 47 days; Initiate allows 30\n"
        .. AG .. ": Main offline 130 days; Initiate allows 120", text)
    test.assertEqual("corvash (offline 47 days), corvy (offline 31 days)", flags[1].charactersText)
    test.assertEqual(Policy.RULE_MAIN_OFFLINE, flags[2].rule)

    inputs.rules[AG][3].altDays = 40
    test.assertEqual(AG .. ": An alt offline 47 days; Initiate allows 40", (string.match(reasons(Policy, inputs),
        "^[^\n]*")))
end)

test.test("placement: a main must be in the home guild only with the switch on and a home set", function()
    local inputs, Policy = fellowship({
        { "thanegrim", HALL, 1 }, { "thanealt", AG, 3, player = "thanegrim" }, { "homey", AG, 2 },
    })
    test.assertEqual("", (reasons(Policy, inputs)), "off")
    inputs.mainInHome = true
    test.assertEqual("", (reasons(Policy, inputs)), "no home guild")
    inputs.home = AG
    local text, flags = reasons(Policy, inputs)
    test.assertEqual(HALL .. ": Main is in " .. HALL .. "; mains belong in the home guild", text)
    test.assertEqual("Member", flags[1].rankName, "their rank in the guild the main is in")
    test.assertEqual("thanegrim", flags[1].charactersText)
    inputs.mainInHome = false
    test.assertEqual("", (reasons(Policy, inputs)))
end)

test.test("placement: a player is judged against each guild they have characters in", function()
    local inputs, Policy = fellowship({
        { "ragna", AG, 2 }, { "a1", AG, 3, player = "ragna" }, { "a2", AG, 3, player = "ragna" },
        { "h1", HALL, 2, player = "ragna" }, { "h2", HALL, 1, player = "ragna" }, { "h3", HALL, 2, player = "ragna" },
        { "t1", THIRD, 1, player = "ragna" },
    }, { h1 = 90 })
    inputs.rules[AG] = { [2] = { alts = 1 } }
    -- In the Hall the player's highest rank is Member (1).
    inputs.rules[HALL] = { [1] = { alts = 2, altDays = 60 }, [2] = { alts = 0 } }
    inputs.rules[THIRD] = { [1] = { alts = 1 } }
    local text, flags = reasons(Policy, inputs)
    test.assertEqual(AG .. ": 2 alts in " .. AG .. "; Disciple allows 1\n"
        .. HALL .. ": 3 alts in " .. HALL .. "; Member allows 2\n"
        .. HALL .. ": An alt offline 90 days; Member allows 60", text)
    local players, count = Policy.Players(flags)
    test.assertEqual(1, count)
    test.assertTrue(players[flags[1].playerId])

    -- A guild that isn't linked any more isn't judged.
    inputs.guilds = { AG }
    test.assertEqual(AG .. ": 2 alts in " .. AG .. "; Disciple allows 1", (reasons(Policy, inputs)))
end)

test.test("placement: the Roster mark's words and the player panel's line", function()
    local inputs, Policy = fellowship({
        { "ragna", AG, 2 }, { "a1", AG, 3, player = "ragna" }, { "a2", AG, 3, player = "ragna" },
        { "pebbles", AG, 3 },
    }, { ragna = 200, pebbles = 1 })
    inputs.rules[AG] = { [2] = { alts = 1, mainDays = 120 } }
    local byPlayer = {}
    local flags = Policy.Flags(inputs)
    local index
    for index = 1, #flags do
        byPlayer[flags[index].playerId] = byPlayer[flags[index].playerId] or {}
        table.insert(byPlayer[flags[index].playerId], flags[index])
    end
    local ragna = flags[1].playerId
    test.assertEqual("2 alts in " .. AG .. "; Disciple allows 1.\nMain offline 200 days; Disciple allows 120.",
        Policy.FlagText(byPlayer, ragna))
    test.assertEqual("2 alts in " .. AG .. "; Disciple allows 1. An officer picks which one moves. "
        .. "Main offline 200 days; Disciple allows 120. An officer decides what to do.",
        Policy.PanelLine(byPlayer, ragna))
    test.assertEqual(nil, Policy.FlagText(byPlayer, ragna + 100))
    test.assertEqual(nil, Policy.PanelLine(nil, ragna), "a member: no flags at all")
end)
