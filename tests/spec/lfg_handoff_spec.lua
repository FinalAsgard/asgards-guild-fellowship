local test = require("tests.test_helper")

local function load()
    return test.newAddon("Core/LfgProtocol.lua", "Core/ZoneLevels.lua", "Core/LfgRelevance.lua", "Core/LfgReach.lua",
        "Core/LfgBoard.lua", "Core/LfgHandoff.lua")
end

local function listing(fields)
    local message = {
        v = 1, t = "lfg-listing", k = "dungeon", p = "Deadmines", lo = 15, hi = 22, r = { "healer" },
        s = 2, x = 5, mb = { { n = "Valindra", c = "MAGE", l = 18, r = "dps" }, { n = "Brakk", l = 19 } },
        aj = true, li = "7", g = "Bifrost Wardens",
    }
    local key, value
    for key, value in pairs(fields or {}) do
        message[key] = value
    end
    return message
end

-- The backoff and the cancel ------------------------------------------------------------

test.test("lfg handoff: a heard request waits a random while within the backoff", function()
    local handoff = load().LfgHandoff
    test.assertEqual(handoff.WAIT_LOW, handoff.Create():OnAsk("q1", "Thora", 100, 0))
    local wait = handoff.Create():OnAsk("q1", "Thora", 100, 0.5)
    test.assertTrue(wait > handoff.WAIT_LOW and wait < handoff.WAIT_HIGH)
    test.assertTrue(handoff.Create():OnAsk("q1", "Thora", 100, 0.999) < handoff.WAIT_HIGH)
end)

test.test("lfg handoff: the wait over, the request is answered once", function()
    local state = load().LfgHandoff.Create()
    state:OnAsk("q1", "Thora", 100, 0.2)
    -- The same request heard again (the Fellowship channel's copy) waits no
    -- second time.
    test.assertEqual(nil, state:OnAsk("q1", "Thora", 101, 0.2))
    test.assertEqual("Thora", state:Take("q1"))
    test.assertEqual(nil, state:Take("q1"))
    test.assertEqual(nil, state:OnAsk("q1", "Thora", 120, 0.2), "answered already")
end)

test.test("lfg handoff: another add-on's claim cancels ours", function()
    local state = load().LfgHandoff.Create()
    state:OnAsk("q1", "Thora", 100, 0.9)
    state:OnAsk("q2", "Brynja", 100, 0.9)
    state:OnClaim("q1")
    test.assertEqual(nil, state:Take("q1"), "someone else answered")
    test.assertEqual("Brynja", state:Take("q2"), "another request still answered")
    -- A claim heard before the request itself still keeps us quiet.
    state:OnClaim("q3")
    test.assertEqual(nil, state:OnAsk("q3", "Ivar", 101, 0))
end)

-- Packing and merging ---------------------------------------------------------------

test.test("lfg handoff: only partner listings are handed over, with how long ago they were heard", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    board:OnListing(listing(), "valindra-camelot", "Valindra-Camelot", 100, addon.LfgReach.PARTNER, "Bifrost Wardens")
    board:OnListing(listing({ g = "Asgard" }), "thora-camelot", "Thora", 150, addon.LfgReach.FELLOWSHIP, "Asgard")

    local entries = addon.LfgHandoff.Pack(board:Listings(160), 160)
    test.assertEqual(1, #entries)
    test.assertEqual("Valindra-Camelot", entries[1].sd)
    test.assertEqual(60, entries[1].ag)
    -- The message is the listing as it was heard, and a valid one.
    test.assertEqual(addon.LfgProtocol.Fingerprint(listing()), addon.LfgProtocol.Fingerprint(entries[1].m))
    test.assertTrue(addon.LfgProtocol.IsValid(addon.LfgProtocol.Partners("q1", entries)))
    test.assertEqual(0, #addon.LfgHandoff.Pack({}, 160))
end)

test.test("lfg handoff: handed-over listings keep their remaining freshness and expire normally", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    local stale = addon.LfgReach.PARTNER_STALE_SECONDS
    local place = function(message, sender)
        return string.lower(sender), addon.LfgReach.PARTNER, message.g
    end
    local taken = addon.LfgHandoff.Merge(board, {
        { m = listing(), sd = "Valindra-Camelot", ag = 100 },
        { m = listing({ li = "8" }), sd = "Old-Camelot", ag = stale },
    }, 1000, place)

    test.assertEqual(1, taken, "a listing already stale is dropped")
    local merged = board:Get("valindra-camelot", 1000)
    test.assertEqual(900, merged.heardAt)
    test.assertEqual(addon.LfgReach.PARTNER, merged.scope)
    test.assertEqual("Bifrost Wardens", merged.guild)
    test.assertTrue(board:Get("valindra-camelot", 900 + stale - 1) ~= nil)
    test.assertEqual(nil, board:Get("valindra-camelot", 900 + stale))
end)

test.test("lfg handoff: a merge never replaces a listing heard more recently, and drops what place refuses", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    board:OnListing(listing({ no = "fresh" }), "valindra-camelot", "Valindra-Camelot", 990, addon.LfgReach.PARTNER,
        "Bifrost Wardens")
    local place = function(message, sender)
        if message.g == "Hidden Guild" then
            return nil
        end
        return string.lower(sender), addon.LfgReach.PARTNER, message.g
    end
    local taken = addon.LfgHandoff.Merge(board, {
        { m = listing({ no = "old" }), sd = "Valindra-Camelot", ag = 100 },
        { m = listing({ g = "Hidden Guild" }), sd = "Hidden-Camelot", ag = 5 },
    }, 1000, place)

    test.assertEqual(0, taken)
    test.assertEqual("fresh", board:Get("valindra-camelot", 1000).note)
    test.assertEqual(nil, board:Get("hidden-camelot", 1000))
end)

test.test("lfg handoff: a listing heard live, or seen ending, since login is never replaced by a copy", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    local place = function(message, sender)
        return string.lower(sender), addon.LfgReach.PARTNER, message.g
    end
    -- Heard live at 990; the copy's age (packed before its whisper's
    -- transit) would make it look newer.
    board:OnListing(listing({ no = "live" }), "valindra-camelot", "Valindra-Camelot", 990, addon.LfgReach.PARTNER,
        "Bifrost Wardens")
    board:OnListing(listing(), "brakk-camelot", "Brakk-Camelot", 990, addon.LfgReach.PARTNER, "Bifrost Wardens")
    board:OnEnd("brakk-camelot")
    local taken = addon.LfgHandoff.Merge(board, {
        { m = listing({ no = "copy" }), sd = "Valindra-Camelot", ag = 1 },
        { m = listing(), sd = "Brakk-Camelot", ag = 1 },
    }, 1000, place)

    test.assertEqual(0, taken)
    test.assertEqual("live", board:Get("valindra-camelot", 1000).note)
    test.assertEqual(nil, board:Get("brakk-camelot", 1000), "ended stays ended")
    -- Listed again live, it's back as usual.
    board:OnListing(listing(), "brakk-camelot", "Brakk-Camelot", 1001, addon.LfgReach.PARTNER, "Bifrost Wardens")
    test.assertFalse(board:Gone("brakk-camelot"))
end)

test.test("lfg handoff: an expired copy never blocks a fresher one", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    local stale = addon.LfgReach.PARTNER_STALE_SECONDS
    local place = function(message, sender)
        return string.lower(sender), addon.LfgReach.PARTNER, message.g
    end
    test.assertEqual(1, addon.LfgHandoff.Merge(board, { { m = listing(), sd = "Valindra-Camelot", ag = stale - 1 } },
        1000, place))
    test.assertEqual(1, addon.LfgHandoff.Merge(board, { { m = listing({ no = "fresh" }), sd = "Valindra-Camelot", ag = 1 } },
        1002, place))
    test.assertEqual("fresh", board:Get("valindra-camelot", 1002).note)
end)

test.test("lfg board: partner groups from guilds no longer connected are dropped", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    board:OnListing(listing(), "valindra-camelot", "Valindra-Camelot", 100, addon.LfgReach.PARTNER, "Bifrost Wardens")
    board:OnListing(listing({ g = "Brass Ravens" }), "ivar-camelot", "Ivar-Camelot", 100, addon.LfgReach.PARTNER,
        "Brass Ravens")
    board:OnListing(listing({ g = "Asgard" }), "thora-camelot", "Thora", 100, addon.LfgReach.FELLOWSHIP, "Asgard")

    test.assertFalse(board:KeepPartners({ ["Bifrost Wardens"] = true, ["Brass Ravens"] = true }))
    test.assertTrue(board:KeepPartners({ ["Bifrost Wardens"] = true }))
    test.assertEqual(nil, board:Get("ivar-camelot", 100))
    test.assertTrue(board:Get("valindra-camelot", 100) ~= nil)
    -- Off the Greater channel: every partner group goes, the Fellowship's stay.
    test.assertTrue(board:KeepPartners({}))
    test.assertEqual(nil, board:Get("valindra-camelot", 100))
    test.assertTrue(board:Get("thora-camelot", 100) ~= nil)
end)

test.test("lfg handoff: the messages validate, and a bad entry spoils the answer", function()
    local protocol = load().LfgProtocol
    test.assertTrue(protocol.IsValid(protocol.PartnersAsk("q1")))
    test.assertTrue(protocol.IsValid(protocol.PartnersTaken("q1")))
    test.assertFalse(protocol.IsValid(protocol.PartnersAsk(nil)))
    test.assertTrue(protocol.IsValid(protocol.Partners("q1", {})))
    test.assertFalse(protocol.IsValid(protocol.Partners("q1", { { m = listing({ k = "nope" }), sd = "V", ag = 1 } })))
    test.assertFalse(protocol.IsValid(protocol.Partners("q1", { { m = listing(), sd = "V", ag = -1 } })))
    test.assertFalse(protocol.IsValid(protocol.Partners("q1", { { m = { t = "lfg-end", v = 1 }, sd = "V", ag = 1 } })))
end)

test.test("lfg handoff: the party ID, dungeon id and shared flag survive packing, and a known party isn't merged twice", function()
    local addon = load()
    local board = addon.LfgBoard.Create()
    local partner = addon.LfgReach.PARTNER
    board:OnListing(listing({ pi = "Valindra-Camelot@5", di = "dm", sh = true }), "valindra-camelot",
        "Valindra-Camelot", 100, partner, "Bifrost Wardens")
    local entries = addon.LfgHandoff.Pack(board:Listings(100), 100)
    test.assertEqual("Valindra-Camelot@5", entries[1].m.pi)
    test.assertEqual("dm", entries[1].m.di)
    test.assertEqual(true, entries[1].m.sh)
    -- Another lister of the same party is already on the board: not taken again.
    local other = addon.LfgBoard.Create()
    other:OnListing(listing({ pi = "Valindra-Camelot@5" }), "brakk-camelot", "Brakk-Camelot", 100, partner,
        "Bifrost Wardens")
    local taken = addon.LfgHandoff.Merge(other, entries, 100, function(message, sender)
        return string.lower(sender), partner, message.g
    end)
    test.assertEqual(0, taken)
    test.assertEqual(1, #other:Listings(100))
end)
