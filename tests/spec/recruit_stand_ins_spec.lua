local test = require("tests.test_helper")

local function load()
    return test.newAddon("Core/RecruitLedger.lua", "Core/RecruitPolicy.lua", "Core/GuildRecruit.lua",
        "Core/RecruitStandIns.lua")
end

local START = 1790000000

-- The guild's minimum waits: 30 min in a zone's General, 10 in Trade.
local CONFIG = {
    Get = function(_, name)
        return ({ generalGapMinutes = 30, tradeGapMinutes = 10 })[name]
    end,
}

test.test("recruit stand-ins: ads show every look of the Advertised Zones tab", function()
    local addon = load()
    local posters = { { k = "a-realm", n = "Aelin" }, { k = "b-realm", n = "Brom" } }

    local ads = addon.RecruitStandIns.Ads(START, START, posters, CONFIG)

    test.assertEqual(4, #ads)
    test.assertEqual("Trade", ads[1].label)
    test.assertEqual("3 min ago", ads[1].ago)
    test.assertEqual("In 7 min", ads[1].next)
    test.assertEqual("a-realm", ads[1].poster.k)
    test.assertEqual("Stranglethorn Vale General", ads[2].label)
    test.assertEqual("In 18 min", ads[2].next)
    test.assertEqual("b-realm", ads[2].poster.k)
    -- More stand-in posters than guildmates: that ad's poster isn't known.
    test.assertEqual("Tanaris General", ads[3].label)
    test.assertEqual("Due", ads[3].next)
    test.assertEqual(nil, ads[3].poster)
    test.assertEqual("2 h 10 min ago", ads[4].ago)
    test.assertEqual(nil, ads[4].poster)
end)

test.test("recruit stand-ins: ads age from when they were made", function()
    local addon = load()

    local ads = addon.RecruitStandIns.Ads(START, START + 10 * 60, nil, CONFIG)

    test.assertEqual("13 min ago", ads[1].ago)
    test.assertEqual("Due", ads[1].next)
end)

test.test("recruit stand-ins: a stand-in zone turned off with Off here", function()
    local addon = load()

    local zones = addon.RecruitStandIns.OffZones(START)

    test.assertEqual(1, #zones)
    test.assertEqual("Desolace", zones[1].name)
    test.assertTrue(addon.RecruitStandIns.IsStandIn(zones[1].key))
    test.assertFalse(addon.RecruitStandIns.IsStandIn("zone:Desolace"))
end)
