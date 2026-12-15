local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")
local fakeFrames = require("tests.fake_frames")

-- Membership dates: when each character joined, and since when it has held
-- its rank.
local NOW = 1790000000
local HOUR, DAY = 3600, 86400
local OFFICER = "toolbox-area52"
local OTHER_OFFICER = "gm-area52"
local MEMBER = "hammer-area52"

local function load()
    return test.newAddon(
        "Core/NameNormalizer.lua",
        "Core/NoteParser.lua",
        "Core/FellowshipStore.lua",
        "Core/ReconcileEngine.lua",
        "Core/CardStore.lua",
        "Core/GuildLog.lua",
        "Core/MembershipDates.lua"
    )
end

local OFFICERS = { [OFFICER] = true, [OTHER_OFFICER] = true }

local function isOfficer(key)
    return OFFICERS[key] == true
end

local function newDates(saved)
    local addon = load()
    saved = saved or {}
    return addon.MembershipDates.Create(saved, { isOfficer = isOfficer }), addon.MembershipDates, saved
end

-- A log entry, as GuildLog keeps them.
local function logged(kind, character, at, extra)
    local entry = { type = kind, character = character, at = at, tolerance = 2 * HOUR, source = "log" }
    local key, value
    for key, value in pairs(extra or {}) do
        entry[key] = value
    end
    return entry
end

-- Join -------------------------------------------------------------------------

test.test("a join comes from the log when known, else from when the add-on first saw the character", function()
    local dates, MembershipDates = newDates()
    dates:ObserveScan({ bolt = 3 }, NOW - 10 * DAY)
    dates:ObserveScan({ bolt = 3, nail = 4 }, NOW - 5 * DAY)

    test.assertEqual("first-seen", dates:Joined("nail").source)
    test.assertEqual(NOW - 5 * DAY, dates:Joined("nail").time)
    test.assertEqual("2026-01-01 (approx.)", MembershipDates.Describe(dates:Joined("nail"), function()
        return "2026-01-01"
    end))

    local facts = dates:FromLog({ logged("join", "nail", NOW - 8 * DAY) }, OFFICER, NOW)
    test.assertEqual(1, #facts)
    test.assertEqual("log", dates:Joined("nail").source)
    test.assertEqual(NOW - 8 * DAY, dates:Joined("nail").time)
    test.assertEqual(OFFICER, facts[1].by)
    -- Seeing the character again changes nothing.
    dates:ObserveScan({ bolt = 3, nail = 4 }, NOW)
    test.assertEqual("log", dates:Joined("nail").source)
end)

test.test("among records of one join, officer-set beats log, log beats live, live beats first-seen", function()
    local _, MembershipDates = newDates()
    local function replaces(heldSource, newSource, heldTime, newTime)
        return MembershipDates.Replaces("joined", { time = heldTime or NOW, source = heldSource },
            { time = newTime or NOW, source = newSource, at = NOW, by = OFFICER })
    end

    test.assertTrue(replaces("first-seen", "live", NOW, NOW - DAY))
    test.assertTrue(replaces("live", "log", NOW, NOW - HOUR))
    test.assertFalse(replaces("log", "live", NOW, NOW - HOUR))
    test.assertTrue(replaces("log", "officer", NOW, NOW - 3 * DAY))
    test.assertFalse(replaces("officer", "log", NOW, NOW - HOUR))
    test.assertFalse(replaces("live", "first-seen", NOW, NOW + HOUR))
    -- Two reads of one join settle on the earlier.
    test.assertTrue(replaces("log", "log", NOW, NOW - HOUR))
    test.assertFalse(replaces("log", "log", NOW - HOUR, NOW))
end)

test.test("a rejoin restarts the join, whether logged or seen by a roster scan", function()
    local dates = newDates()
    dates:ObserveScan({ bolt = 3 }, NOW - 100 * DAY)
    dates:FromLog({ logged("join", "nail", NOW - 60 * DAY) }, OFFICER, NOW - 60 * DAY)
    dates:SetByOfficer("bolt", "joined", NOW - 400 * DAY, nil, OFFICER, NOW - 50 * DAY)

    -- Nail rejoins: logged.
    dates:FromLog({ logged("join", "nail", NOW - 2 * DAY) }, OFFICER, NOW)
    test.assertEqual(NOW - 2 * DAY, dates:Joined("nail").time)
    -- Bolt leaves and comes back while nobody logged it: a scan finds it
    -- gone, then back.
    dates:ObserveScan({ nail = 4 }, NOW - DAY)
    dates:ObserveScan({ nail = 4, bolt = 4 }, NOW)
    test.assertEqual(NOW, dates:Joined("bolt").time)
    test.assertEqual("first-seen", dates:Joined("bolt").source)
end)

-- Before tracking ----------------------------------------------------------------

test.test("the first scan sets the tracking mark and marks everyone present before tracking", function()
    local dates, MembershipDates = newDates()

    test.assertTrue(dates:ObserveScan({ bolt = 3, nail = 4 }, NOW - 10 * DAY))
    test.assertFalse(dates:ObserveScan({ bolt = 3, nail = 4, rivet = 4 }, NOW))

    test.assertEqual(NOW - 10 * DAY, dates:TrackingStart())
    test.assertEqual("before-tracking", dates:Joined("bolt").source)
    test.assertEqual("before-tracking", dates:RankSince("bolt", 3).source)
    test.assertEqual("before tracking", MembershipDates.Describe(dates:Joined("bolt"), tostring))
    test.assertEqual("first-seen", dates:Joined("rivet").source)

    -- A logged join replaces the mark, even an old one.
    dates:FromLog({ logged("join", "bolt", NOW - 300 * DAY) }, OFFICER, NOW)
    test.assertEqual("log", dates:Joined("bolt").source)
    -- A before-tracking mark never replaces a known date.
    test.assertFalse(MembershipDates.Replaces("joined", { time = NOW, source = "first-seen" },
        { time = NOW - DAY, source = "before-tracking" }))

    -- The officer shares the mark they set; the earliest mark wins.
    local fact = dates:StampTracking(OFFICER, NOW)
    test.assertEqual("tracking", fact.kind)
    test.assertEqual(NOW - 10 * DAY, fact.time)
    test.assertTrue(dates:Wins({ kind = "tracking", character = OTHER_OFFICER, time = NOW - 20 * DAY, at = NOW,
        by = OTHER_OFFICER }))
    test.assertFalse(dates:Wins({ kind = "tracking", character = OTHER_OFFICER, time = NOW - 5 * DAY, at = NOW,
        by = OTHER_OFFICER }))
end)

-- Rank since -----------------------------------------------------------------------

test.test("rank-since comes from logged promotions and demotions, or from a scan that sees the rank change", function()
    local dates = newDates()
    dates:ObserveScan({ bolt = 4 }, NOW - 30 * DAY)

    -- A scan sees Bolt promoted to rank 3.
    dates:ObserveScan({ bolt = 3 }, NOW - 5 * DAY)
    test.assertEqual("seen", dates:RankSince("bolt", 3).source)
    test.assertEqual(NOW - 5 * DAY, dates:RankSince("bolt", 3).time)
    test.assertEqual(nil, dates:RankSince("bolt", 4))

    -- The log says when it really happened.
    dates:FromLog({ logged("promote", "bolt", NOW - 6 * DAY, { toRank = 3, actor = "boss" }) }, OFFICER, NOW)
    test.assertEqual("log", dates:RankSince("bolt", 3).source)
    test.assertEqual(NOW - 6 * DAY, dates:RankSince("bolt", 3).time)
    -- An older change to another rank doesn't replace it.
    dates:FromLog({ logged("promote", "bolt", NOW - 20 * DAY, { toRank = 4 }) }, OFFICER, NOW)
    test.assertEqual(3, dates:RankSince("bolt").rank)
    -- A newer demotion does.
    dates:FromLog({ logged("demote", "bolt", NOW - DAY, { toRank = 4 }) }, OFFICER, NOW)
    test.assertEqual(NOW - DAY, dates:RankSince("bolt", 4).time)
end)

-- Set by hand ----------------------------------------------------------------------

test.test("officers can set join and rank-since dates by hand; others can't", function()
    local dates = newDates()
    dates:FromLog({ logged("join", "bolt", NOW - 3 * DAY) }, OFFICER, NOW - DAY)

    local fact, reason = dates:SetByOfficer("bolt", "joined", NOW - 2 * DAY, nil, MEMBER, NOW)
    test.assertEqual(nil, fact)
    test.assertEqual("only officers can set dates", reason)

    fact = dates:SetByOfficer("bolt", "joined", NOW - 5 * DAY, nil, OFFICER, NOW)
    test.assertEqual("officer", fact.source)
    test.assertEqual(NOW - 5 * DAY, dates:Joined("bolt").time)
    fact = dates:SetByOfficer("bolt", "rankSince", NOW - 4 * DAY, 3, OTHER_OFFICER, NOW)
    test.assertEqual(3, fact.rank)
    test.assertEqual(NOW - 4 * DAY, dates:RankSince("bolt", 3).time)
    test.assertEqual(nil, (dates:SetByOfficer("bolt", "joined", NOW + DAY, nil, OFFICER, NOW)))
    -- A later read of the same join leaves the officer's date alone.
    dates:FromLog({ logged("join", "bolt", NOW - 3 * DAY) }, OFFICER, NOW)
    test.assertEqual("officer", dates:Joined("bolt").source)
end)

-- Earliest join ----------------------------------------------------------------------

test.test("the player's earliest current join is the earliest of its characters, before tracking first", function()
    local dates = newDates()
    dates:ObserveScan({ main = 1 }, NOW - 100 * DAY)
    dates:ObserveScan({ main = 1, alt = 4, alt2 = 4 }, NOW - 3 * DAY)
    dates:FromLog({ logged("join", "alt2", NOW - 50 * DAY) }, OFFICER, NOW)

    local earliest = dates:EarliestJoin({ "alt", "alt2" })
    test.assertEqual(NOW - 50 * DAY, earliest.time)
    test.assertFalse(earliest.approximate)
    test.assertTrue(dates:EarliestJoin({ "alt", "main" }).beforeTracking)
    test.assertTrue(dates:EarliestJoin({ "alt" }).approximate)
    test.assertEqual(nil, dates:EarliestJoin({ "nobody" }))
end)

test.test("dates typed by hand are read as midnight UTC", function()
    local _, MembershipDates = newDates()

    test.assertEqual(0, MembershipDates.ParseDate("1970-01-01"))
    test.assertEqual(951782400, MembershipDates.ParseDate("2000-02-29"))
    test.assertEqual(nil, MembershipDates.ParseDate("2001-02-29"))
    test.assertEqual(nil, MembershipDates.ParseDate("yesterday"))
end)

-- Add-on seen --------------------------------------------------------------------

test.test("every add-on keeps when it last heard each character; an officer's shares it about once a day", function()
    local dates, MembershipDates, saved = newDates()

    test.assertEqual(nil, dates:LastHeard({ "bolt" }))
    test.assertTrue(dates:Heard("bolt", NOW - 3 * DAY))
    test.assertFalse(dates:Heard("bolt", NOW - 4 * DAY), "an older hearing changes nothing")
    test.assertEqual(NOW - 3 * DAY, dates:LastHeard({ "bolt" }))
    test.assertEqual(nil, saved.characters.bolt.addonSeen, "what this add-on heard stays local")
    test.assertEqual(0, #dates:Facts())

    -- An officer's add-on makes it a fact the first time, then not again
    -- until it's a day newer than what the guild has.
    local fact = dates:ShareHeard("bolt", OFFICER, NOW - 3 * DAY)
    test.assertEqual("addonSeen", fact.kind)
    test.assertEqual(NOW - 3 * DAY, fact.time)
    test.assertEqual(OFFICER, fact.by)
    dates:Heard("bolt", NOW - 3 * DAY + HOUR)
    test.assertEqual(nil, dates:ShareHeard("bolt", OFFICER, NOW - 3 * DAY + HOUR))
    dates:Heard("bolt", NOW)
    test.assertEqual(NOW, dates:ShareHeard("bolt", OFFICER, NOW).time)
    test.assertEqual(nil, dates:ShareHeard("nail", OFFICER, NOW), "never heard")
    test.assertEqual(1, #dates:Facts())

    -- Player-wide: the newest of the characters given, heard here or shared.
    dates:Apply({ kind = "addonSeen", character = "nail", time = NOW + 60, source = "heard", at = NOW + 60,
        by = OTHER_OFFICER })
    test.assertEqual(NOW + 60, dates:LastHeard({ "bolt", "nail" }))
    test.assertEqual(NOW, dates:LastHeard({ "bolt", "rivet" }))
    test.assertTrue(MembershipDates.Replaces("addonSeen", { time = NOW, source = "heard" },
        { time = NOW + 1, source = "heard" }))
    test.assertFalse(MembershipDates.Replaces("addonSeen", { time = NOW, source = "heard" },
        { time = NOW - 1, source = "heard", at = NOW + 5, by = OFFICER }), "the newest time wins, not the stamp")
end)

test.test("the log records each promotion: when, to which rank, and by whom", function()
    local dates = newDates()

    -- One recorded by an older version's Promote button still loads, and
    -- the log's record of the same promotion doesn't replace it; a later
    -- one, done in the game's guild window, does.
    dates:Apply({ kind = "lastPromotion", character = "bolt", time = NOW, rank = 3,
        promoter = OFFICER, source = "addon", at = NOW, by = OFFICER })
    test.assertEqual(3, dates:LastPromotion("bolt").rank)
    local facts = dates:FromLog({ logged("promote", "bolt", NOW - 600, { actor = OTHER_OFFICER, toRank = 3 }) },
        OTHER_OFFICER, NOW)
    test.assertEqual(1, #facts, "only the rank date")
    test.assertEqual("rankSince", facts[1].kind)
    test.assertEqual(OFFICER, dates:LastPromotion("bolt").promoter)
    facts = dates:FromLog({ logged("promote", "bolt", NOW + 10 * DAY, { actor = OTHER_OFFICER, toRank = 2 }) },
        OTHER_OFFICER, NOW + 10 * DAY)
    test.assertEqual(2, #facts)
    test.assertEqual(OTHER_OFFICER, dates:LastPromotion("bolt").promoter)
    test.assertEqual("log", dates:LastPromotion("bolt").source)
    test.assertEqual(2, dates:LastPromotion("bolt").rank)
    -- A logged promotion with nobody named, and a demotion, aren't promotions to record.
    facts = dates:FromLog({ logged("promote", "nail", NOW, { toRank = 3 }),
        logged("demote", "rivet", NOW, { actor = OFFICER, toRank = 4 }) }, OFFICER, NOW)
    test.assertEqual(nil, dates:LastPromotion("nail"))
    test.assertEqual(nil, dates:LastPromotion("rivet"))
end)

-- In the composed add-on -------------------------------------------------------------

local NAMES = {
    Forever = { "Tool Box", "Hammer Smith" },
    Retail = { "Toolbox-Area52", "Hammer-Area52" },
}

local function guild(profile)
    local names = NAMES[profile]
    return {
        name = "Knights of Camelot",
        realm = profile == "Retail" and "Area 52" or "Camelot",
        members = {
            { name = names[1], class = "WARRIOR", level = 60, rank = 1, rankName = "Officer", online = true,
                zone = "Ironforge" },
            { name = names[2], class = "MAGE", level = 42, rank = 3, rankName = "Member", online = true,
                zone = "Ironforge" },
        },
    }
end

local function login(profile, channel, playerName)
    local world = fixtures.newEnvironment(profile, { guild = guild(profile), playerName = playerName })
    world.time = channel.time or world.time
    channel.time = world.time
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

-- Delivers messages and runs every world's timers until both settle.
local function settle(channel)
    local round
    for round = 1, 5 do
        fixtures.deliver(channel)
        local index
        for index = 1, #channel.worlds do
            fixtures.runTimers(channel.worlds[index])
        end
    end
end

local function datesIn(world)
    local _, partition = world.addon.rosterController:QuietContext()
    return world.addon.MembershipDates.Create(partition:GetMembershipDates())
end

local function keyOf(world, name)
    local _, _, normalizer = world.addon.rosterController:QuietContext()
    return normalizer:Key(name)
end

-- The Guild Roster's player panel for `name`'s player, as `world` sees it:
-- its Last online tile's hover text (with the join date), and its Log
-- tab's lines.
local function panelOf(world, name)
    fakeFrames.install(world.environment)
    local _, partition = world.addon.rosterController:QuietContext()
    world.addon.agfWindow:Open("roster", partition:GetCharacter(keyOf(world, name)).player)
    local view = world.addon.rosterPage.detail.view
    local joined
    local _, tile
    for _, tile in ipairs(view.tiles) do
        if tile.id == "lastOnline" then
            joined = tile.hint
        end
    end
    local lines = {}
    local row
    for _, row in ipairs(view.logRows or {}) do
        table.insert(lines, row.text or "")
    end
    -- Wrapped lines, joined again.
    return joined, table.concat(lines, " ")
end

for profileIndex = 1, #fixtures.PROFILES do
    local profile = fixtures.PROFILES[profileIndex]
    local names = NAMES[profile]

    test.test(profile .. " an officer's logged join and hand-set dates reach a member's add-on", function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        local hammer = login(profile, channel, names[2])
        settle(channel)
        local hammerKey = keyOf(tool, names[2])
        test.assertEqual("before-tracking", datesIn(hammer):Joined(hammerKey).source)
        test.assertTrue(datesIn(hammer):TrackingStart() ~= nil)

        -- The officer's add-on sees Hammer leave and rejoin.
        fixtures.fire(tool, "CHAT_MSG_SYSTEM", (profile == "Retail" and "Hammer" or "Hammer Smith") ..
            " has left the guild.")
        tool.time = tool.time + 600
        hammer.time = tool.time
        fixtures.fire(tool, "CHAT_MSG_SYSTEM", (profile == "Retail" and "Hammer" or "Hammer Smith") ..
            " has joined the guild.")
        settle(channel)
        test.assertEqual("live", datesIn(hammer):Joined(hammerKey).source)
        test.assertEqual(tool.time, datesIn(hammer):Joined(hammerKey).time)

        fixtures.slash(tool, "setdate rank " .. names[2] .. " 2026-01-15")
        settle(channel)
        local since = datesIn(hammer):RankSince(hammerKey, 3)
        test.assertEqual("officer", since.source)
        test.assertEqual(1768435200, since.time)

        -- A member can't set dates.
        hammer.messages = {}
        fixtures.slash(hammer, "setdate join " .. names[1] .. " 2026-01-15")
        test.assertContains(table.concat(hammer.messages, "\n"), "Only officers can set dates.")
    end)

    test.test(profile .. " the officer's player panel shows the earliest join, and each character's dates", function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        local hammer = login(profile, channel, names[2])
        settle(channel)

        -- The earliest join on the Last online tile's hover, and each
        -- character's dates in the Log.
        local joined, log = panelOf(tool, names[2])
        test.assertContains(joined, "Joined guild: Before tracking")
        test.assertContains(log, "joined before tracking, at this rank since before tracking")
        -- A member gets neither.
        joined, log = panelOf(hammer, names[2])
        test.assertContains(joined, "Joined guild: Not set")
        test.assertFalse(string.find(log, "joined before tracking", 1, true) ~= nil)
    end)

    test.test(profile .. " the officer's add-on-seen dates go out together, in one message", function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        local hammer = login(profile, channel, names[2])
        settle(channel)
        local serializer = tool.environment.LibStub:GetLibrary("AceSerializer-3.0")
        local function dateMessages()
            local found = {}
            local index
            for index = 1, #tool.sentMessages do
                local _, message = serializer:Deserialize(tool.sentMessages[index].text)
                local cards = type(message) == "table" and message.c or {}
                local cardIndex
                for cardIndex = 1, #cards do
                    if cards[cardIndex].k == "date" then
                        table.insert(found, cards)
                        break
                    end
                end
            end
            return found
        end
        -- The member's add-on catches up, so the officer's hears it.
        fixtures.runTimers(hammer, 60)
        fixtures.deliver(channel)
        test.assertTrue(#hammer.sentMessages > 0, "the member's add-on spoke")
        local before = #dateMessages()
        local counted = tool.addon.PerfCounters.Get("dateMessagesSent")

        -- The flush, a few minutes after hearing both add-ons.
        fixtures.runTimers(tool, 300)

        local sent = dateMessages()
        test.assertEqual(before + 1, #sent, "one message")
        test.assertEqual(counted + 1, tool.addon.PerfCounters.Get("dateMessagesSent"))
        local seen = {}
        local index
        for index = 1, #sent[#sent] do
            seen[sent[#sent][index].s] = true
        end
        test.assertTrue(seen["addonSeen:" .. keyOf(tool, names[1]) .. ":" .. keyOf(tool, names[1])],
            "the officer's own")
        test.assertTrue(seen["addonSeen:" .. keyOf(tool, names[2]) .. ":" .. keyOf(tool, names[1])], "the member's")

        -- The member's add-on settles them as the officer's did.
        fixtures.deliver(channel)
        local key = keyOf(tool, names[2])
        test.assertEqual(datesIn(tool):FactOf(key, "addonSeen").time, datesIn(hammer):FactOf(key, "addonSeen").time)
    end)

    test.test(profile .. " a heard date that changes a settled date refreshes the promotion views", function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        local hammer = login(profile, channel, names[2])
        settle(channel)
        local overlay = hammer.addon.guildNoteOverlay
        local refresh = overlay.Refresh
        local refreshed = 0
        overlay.Refresh = function(...)
            refreshed = refreshed + 1
            return refresh(...)
        end

        fixtures.slash(tool, "setdate join " .. names[2] .. " 2026-01-15")
        fixtures.deliver(channel)
        test.assertEqual(1768435200, datesIn(hammer):Joined(keyOf(hammer, names[2])).time)
        test.assertTrue(refreshed > 0, "the settled join changed")
        overlay.Refresh = refresh
    end)
end
