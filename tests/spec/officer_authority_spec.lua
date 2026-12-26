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

test.test("a pass over thousands of cards reads each rank's flags once; a reset reads them again", function()
    local reads = {}
    local authority = newAuthority({ [1] = BOTH, [3] = { view = true, listen = false } }, reads)
    local index
    for index = 1, 3000 do
        authority:IsOfficer(index % 2 == 0 and "toolbox-area52" or "hammer-area52")
    end
    test.assertEqual(1, reads[1])
    test.assertEqual(1, reads[3])

    -- GUILD_RANKS_UPDATE and a scan's start reset the memo: a changed flag counts at once.
    authority:Reset()
    authority:IsOfficer("hammer-area52")
    test.assertEqual(2, reads[3])
end)

test.test("a rank's changed flag takes effect on the next check after a reset", function()
    local flags = { [3] = { view = true, listen = false } }
    local authority = newAuthority(flags)
    test.assertFalse(authority:IsOfficer("hammer-area52"))
    flags[3] = BOTH
    test.assertFalse(authority:IsOfficer("hammer-area52"), "kept until reset")
    authority:Reset()
    test.assertTrue(authority:IsOfficer("hammer-area52"))
end)

test.test("the pass context reaches rankOf, and rank-flag reads are counted", function()
    local addon = test.newAddon("Core/PerfCounters.lua", "Core/OfficerAuthority.lua")
    local seen
    local authority = addon.OfficerAuthority.Create({
        rankOf = function(_, context)
            seen = context
            return 1
        end,
        rankFlags = function()
            return BOTH
        end,
    })
    local context = { guild = "g" }
    test.assertTrue(authority:IsOfficer("toolbox-area52", context))
    test.assertEqual(context, seen)
    authority:IsOfficer("toolbox-area52", context)
    test.assertEqual(1, addon.PerfCounters.Get("rankFlagReads"))
    addon.PerfCounters.Max("longestStepMs", 4.5)
    addon.PerfCounters.Max("longestStepMs", 2)
    test.assertEqual(4.5, addon.PerfCounters.Get("longestStepMs"))
end)

local function addon_probe(authority, scan)
    local addon = test.newAddon("Core/OfficerAuthority.lua")
    return addon.OfficerAuthority.ProbeLines(authority, { selfRank = 0, rankNames = { "GM", "Officer" }, online = {},
        lastScan = scan })
end

test.test("the ranks probe shows the last finished scan's counters and what was held back", function()
    local authority = newAuthority({ [0] = BOTH, [1] = BOTH })
    local function lastLines(scan)
        local lines = addon_probe(authority, scan)
        return lines[#lines - 1], lines[#lines]
    end
    local first, second = lastLines({ flagReads = 2, steps = 5, longestMs = 3.25, held = nil })
    test.assertEqual("Last finished scan: 2 rank-flag reads, 5 orphan-check steps, longest step 3.2 ms.", first)
    test.assertEqual("Last finished scan: adoption and note handling not held back.", second)
    _, second = lastLines({ flagReads = 1, steps = 1, longestMs = 0, held = "combat" })
    test.assertEqual("Last finished scan: adoption and note handling held back (in combat); they run once it ends.",
        second)
    _, second = lastLines({ held = "instance" })
    test.assertContains(second, "in an instance")
end)
