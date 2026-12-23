local test = require("tests.test_helper")

-- Officers are current members whose rank is the guild master's, or can view
-- officer notes AND listen to officer chat. Speaking doesn't matter, and a
-- flag the client can't report counts as no.
local RANKS = {
    ["gm-area52"] = 0,
    ["toolbox-area52"] = 1,
    ["hammer-area52"] = 3,
}

-- `flags` maps a rank to { view, listen, speak }; reads counts each rank read.
local function newAuthority(flags, reads)
    local addon = test.newAddon("Core/OfficerAuthority.lua")
    return addon.OfficerAuthority.Create({
        rankOf = function(key)
            return RANKS[key]
        end,
        rankFlags = function(rank)
            if reads ~= nil then
                reads[rank] = (reads[rank] or 0) + 1
            end
            return flags[rank]
        end,
    })
end

local BOTH = { view = true, listen = true, speak = true }

test.test("a rank that views officer notes and listens to officer chat is an officer rank", function()
    local authority = newAuthority({ [1] = BOTH, [3] = { view = false, listen = false, speak = false } })

    test.assertTrue(authority:IsOfficer("toolbox-area52"))
    test.assertFalse(authority:IsOfficer("hammer-area52"))
end)

test.test("view officer notes alone, or listening alone, is not enough; speaking is irrelevant", function()
    local authority = newAuthority({
        [1] = { view = true, listen = false, speak = true },
        [2] = { view = false, listen = true, speak = true },
        [3] = { view = true, listen = true, speak = false },
    })

    test.assertFalse(authority:IsOfficerRank(1))
    test.assertFalse(authority:IsOfficerRank(2))
    test.assertTrue(authority:IsOfficerRank(3))
    -- v1.4.0 counted viewing officer notes alone.
    test.assertTrue(authority:IsOfficerRankV140(1))
    test.assertFalse(authority:IsOfficerRankV140(2))
end)

test.test("a flag the client can't report counts as no", function()
    local authority = newAuthority({
        [1] = { view = true, listen = nil },
        [3] = { view = nil, listen = true },
    })

    test.assertFalse(authority:IsOfficerRank(1))
    test.assertFalse(authority:IsOfficerRank(3))
    test.assertFalse(authority:IsOfficerRank(2))
end)

test.test("the guild master's rank is always an officer rank", function()
    local authority = newAuthority({ [0] = { view = false, listen = false, speak = false } })

    test.assertTrue(authority:IsOfficer("gm-area52"))
end)

test.test("a character outside the guild is never an officer", function()
    local authority = newAuthority({ [1] = BOTH })

    test.assertFalse(authority:IsOfficer("visitor-stormrage"))
    test.assertFalse(authority:IsOfficer(nil))
end)

test.test("a rank the client can't describe is not an officer rank", function()
    local authority = newAuthority({})

    test.assertFalse(authority:IsOfficer("toolbox-area52"))
end)

test.test("each rank's flags are read once until the memo is reset, for members and the live rank alike", function()
    local reads = {}
    local authority = newAuthority({ [1] = BOTH }, reads)

    test.assertTrue(authority:IsOfficer("toolbox-area52"))
    test.assertTrue(authority:IsOfficer("toolbox-area52"))
    test.assertTrue(authority:IsOfficerRank(1))
    test.assertEqual(1, reads[1])
    authority:Reset()
    test.assertTrue(authority:IsOfficerRank(1))
    test.assertEqual(2, reads[1])
end)

test.test("promotion and demotion change authority with nothing to set up", function()
    local addon = test.newAddon("Core/OfficerAuthority.lua")
    local rank = 3
    local authority = addon.OfficerAuthority.Create({
        rankOf = function()
            return rank
        end,
        rankFlags = function(index)
            return { view = index <= 1, listen = index <= 1, speak = index <= 1 }
        end,
    })

    test.assertFalse(authority:IsOfficer("hammer-area52"))
    rank = 1
    test.assertTrue(authority:IsOfficer("hammer-area52"))
    rank = 2
    test.assertFalse(authority:IsOfficer("hammer-area52"))
end)

test.test("a rank read live is judged by the same rule", function()
    local authority = newAuthority({ [1] = BOTH, [3] = { view = false, listen = false, speak = false } })

    test.assertTrue(authority:IsOfficerRank(0))
    test.assertTrue(authority:IsOfficerRank(1))
    test.assertFalse(authority:IsOfficerRank(3))
    test.assertFalse(authority:IsOfficerRank(nil))
end)

test.test("an officer in another linked guild counts, by that guild's word", function()
    local addon = test.newAddon("Core/OfficerAuthority.lua")
    local authority = addon.OfficerAuthority.Create({
        rankOf = function(key)
            return RANKS[key]
        end,
        rankFlags = function(rank)
            return { view = rank == 1, listen = rank == 1, speak = rank == 1 }
        end,
        elsewhere = function(key)
            return key == "warden-area52"
        end,
    })

    test.assertTrue(authority:IsOfficer("warden-area52"))
    test.assertFalse(authority:IsOfficer("visitor-area52"))
    test.assertTrue(authority:IsOfficer("toolbox-area52"))
end)
