local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")
local fakeFrames = require("tests.fake_frames")

-- The officers' long-term guild log.
local NOW = 1790000000
local HOUR, DAY = 3600, 86400

local function load()
    return test.newAddon("Core/GuildLog.lua")
end

local function newLog(saved)
    local addon = load()
    saved = saved or {}
    return addon.GuildLog.Create(saved), addon.GuildLog, saved
end

local function age(years, months, days, hours)
    return { years = years, months = months, days = days, hours = hours }
end

-- A raw game log entry, as the WoW adapter reads it.
local function raw(kind, actor, target, rank, ageAgo)
    return { type = kind, actor = actor, target = target, rank = rank, age = ageAgo or age(0, 0, 0, 0) }
end

local RANKS = { "Guild Master", "Officer", "Veteran", "Member", "Initiate" }

local function keyOf(name)
    return name and string.lower(name) or nil
end

local function rankIndexOf(name)
    local index
    for index = 1, #RANKS do
        if RANKS[index] == name then
            return index - 1
        end
    end
    return nil
end

local function fromGame(GuildLog, entries, now)
    return GuildLog.FromGameEntries(entries, now or NOW, keyOf, rankIndexOf)
end

-- Ages ------------------------------------------------------------------------

test.test("relative ages become approximate times, less certain the older they are", function()
    local _, GuildLog = newLog()

    local at, tolerance = GuildLog.AgeToTime(NOW, age(0, 0, 3, 5))
    test.assertEqual(NOW - 3 * DAY - 5 * HOUR, at)
    test.assertEqual(2 * HOUR, tolerance)

    at, tolerance = GuildLog.AgeToTime(NOW, age(1, 2, 0, 0))
    test.assertEqual(NOW - (365 + 60) * DAY, at)
    test.assertEqual(2 * HOUR + 14 * 2 * DAY, tolerance)

    test.assertEqual(NOW, (GuildLog.AgeToTime(NOW, {})))
    test.assertEqual(nil, (GuildLog.AgeToTime(nil, age(0, 0, 1, 0))))
    test.assertEqual(nil, (GuildLog.AgeToTime(NOW, nil)))
end)

-- Each event type ---------------------------------------------------------------

test.test("each game log type becomes an event with its character, actor, and ranks", function()
    local _, GuildLog = newLog()

    local events = fromGame(GuildLog, {
        raw("join", "Bolt", nil, nil, age(0, 0, 5, 0)),
        raw("invite", "Toolbox", "Bolt", nil, age(0, 0, 5, 1)),
        raw("promote", "Toolbox", "Bolt", "Veteran", age(0, 0, 2, 0)),
        raw("demote", "Boss", "Bolt", "Member", age(0, 0, 1, 0)),
        raw("remove", "Boss", "Bolt", nil, age(0, 0, 0, 3)),
        raw("quit", "Wrench", nil, nil, age(0, 0, 0, 1)),
        raw("unknown", "Wrench"),
        raw("join", nil),
    })

    test.assertEqual(6, #events)
    test.assertEqual("join", events[1].type)
    test.assertEqual("bolt", events[1].character)
    test.assertEqual(nil, events[1].actor)
    -- On the hour.
    test.assertEqual(math.floor((NOW - 5 * DAY) / HOUR) * HOUR, events[1].at)
    test.assertEqual("log", events[1].source)
    test.assertEqual("invite", events[2].type)
    test.assertEqual("bolt", events[2].character)
    test.assertEqual("toolbox", events[2].actor)
    test.assertEqual("promote", events[3].type)
    test.assertEqual("toolbox", events[3].actor)
    test.assertEqual(2, events[3].toRank)
    test.assertEqual(3, events[3].fromRank)
    test.assertEqual("Veteran", events[3].rankName)
    test.assertEqual("demote", events[4].type)
    test.assertEqual(3, events[4].toRank)
    test.assertEqual(2, events[4].fromRank)
    test.assertEqual("kick", events[5].type)
    test.assertEqual("bolt", events[5].character)
    test.assertEqual("boss", events[5].actor)
    test.assertEqual("leave", events[6].type)
    test.assertEqual("wrench", events[6].character)

    -- A rank name that isn't a rank now keeps the name, without indexes.
    local renamed = fromGame(GuildLog, { raw("promote", "Toolbox", "Bolt", "Old rank") })[1]
    test.assertEqual("Old rank", renamed.rankName)
    test.assertEqual(nil, renamed.toRank)
    test.assertEqual(nil, renamed.fromRank)
end)

test.test("each entry is described in words", function()
    local _, GuildLog = newLog()
    local function name(index)
        return RANKS[index + 1]
    end

    test.assertEqual("Joined", GuildLog.Describe({ type = "join" }, name))
    test.assertEqual("Invited", GuildLog.Describe({ type = "invite" }, name))
    test.assertEqual("Left", GuildLog.Describe({ type = "leave" }, name))
    test.assertEqual("Kicked", GuildLog.Describe({ type = "kick" }, name))
    test.assertEqual("Promoted to Veteran", GuildLog.Describe({ type = "promote", toRank = 2 }, name))
    test.assertEqual("Demoted to Old rank", GuildLog.Describe({ type = "demote", rankName = "Old rank" }, name))
end)

-- Recording and merging --------------------------------------------------------

test.test("events are recorded with every field and listed newest first", function()
    local log, GuildLog = newLog()

    test.assertEqual(3, log:RecordBatch(fromGame(GuildLog, {
        raw("invite", "Toolbox", "Bolt", nil, age(0, 0, 5, 0)),
        raw("promote", "Toolbox", "Bolt", "Veteran", age(0, 0, 2, 0)),
        raw("join", "Wrench", nil, nil, age(0, 0, 3, 0)),
    })))

    local entries = log:Entries()
    test.assertEqual("promote", entries[1].type)
    test.assertEqual("join", entries[2].type)
    test.assertEqual("invite", entries[3].type)
    test.assertEqual("toolbox", entries[3].actor)
    test.assertEqual(2, #log:EntriesFor("bolt"))
    test.assertEqual("promote", log:EntriesFor("bolt")[1].type)
end)

test.test("the same events read again are stored once", function()
    local log, GuildLog = newLog()
    local read = {
        raw("join", "Bolt", nil, nil, age(0, 0, 5, 3)),
        raw("promote", "Toolbox", "Bolt", "Veteran", age(0, 1, 2, 0)),
    }
    log:RecordBatch(fromGame(GuildLog, read))

    -- An hour later the ages have moved on, and the game rounds them.
    local later = {
        raw("join", "Bolt", nil, nil, age(0, 0, 5, 4)),
        raw("promote", "Toolbox", "Bolt", "Veteran", age(0, 1, 2, 1)),
    }
    test.assertEqual(0, log:RecordBatch(fromGame(GuildLog, later, NOW + HOUR + 1200)))
    -- A month later the promotion reads "2 months ago" on a 31-day month.
    test.assertEqual(0, log:RecordBatch(fromGame(GuildLog, {
        raw("promote", "Toolbox", "Bolt", "Veteran", age(0, 2, 3, 0)),
    }, NOW + 32 * DAY)))

    test.assertEqual(2, #log:Entries())
end)

test.test("an event seen live and then read from the game log is stored once, keeping the live time", function()
    local log, GuildLog = newLog()

    test.assertTrue(log:RecordLive(GuildLog.JOIN, "bolt", NOW - 1200))
    test.assertEqual(0, log:RecordBatch(fromGame(GuildLog, { raw("join", "Bolt", nil, nil, age(0, 0, 0, 0)) })))

    local entries = log:Entries()
    test.assertEqual(1, #entries)
    test.assertEqual(NOW - 1200, entries[1].at)
    test.assertEqual("live", entries[1].source)
end)

test.test("a join and a leave seen live and then read from the game log in one hour are stored once each", function()
    local log, GuildLog = newLog()
    test.assertTrue(log:RecordLive(GuildLog.JOIN, "bolt", NOW - 1200))
    test.assertTrue(log:RecordLive(GuildLog.LEAVE, "bolt", NOW - 1140))
    local added = log:RecordBatch(fromGame(GuildLog, {
        raw("join", "Bolt", nil, nil, age(0, 0, 0, 0)),
        raw("quit", "Bolt", nil, nil, age(0, 0, 0, 0)),
    }))
    test.assertEqual(0, added, "the read repeats both")
    test.assertEqual(2, #log:Entries())
end)

test.test("a read fills in an entry seen live, and a later live sighting keeps the earlier details", function()
    local log, GuildLog = newLog()
    log:RecordBatch(fromGame(GuildLog, { raw("invite", "Toolbox", "Bolt", nil, age(0, 0, 0, 1)) }))
    log:RecordBatch({ { type = "invite", character = "bolt", at = NOW - HOUR + 300, source = "live" } })

    local entries = log:Entries()
    test.assertEqual(1, #entries)
    test.assertEqual("toolbox", entries[1].actor)
end)

test.test("events from two officers' reads with different actors stay separate", function()
    local log, GuildLog = newLog()
    log:RecordBatch(fromGame(GuildLog, { raw("promote", "Toolbox", "Bolt", "Veteran", age(0, 0, 1, 0)) }))

    test.assertEqual(1, log:RecordBatch(fromGame(GuildLog, {
        raw("promote", "Boss", "Bolt", "Veteran", age(0, 0, 1, 0)),
    })))
end)

test.test("a leave and a rejoin stay separate entries, from one read and seen live", function()
    local log, GuildLog = newLog()

    -- One read with a join, a leave, and a second join within the hour.
    test.assertEqual(3, log:RecordBatch(fromGame(GuildLog, {
        raw("join", "Bolt", nil, nil, age(0, 0, 0, 1)),
        raw("quit", "Bolt", nil, nil, age(0, 0, 0, 1)),
        raw("join", "Bolt", nil, nil, age(0, 0, 0, 0)),
    })))
    -- Read again later: still three.
    test.assertEqual(0, log:RecordBatch(fromGame(GuildLog, {
        raw("join", "Bolt", nil, nil, age(0, 0, 0, 2)),
        raw("quit", "Bolt", nil, nil, age(0, 0, 0, 2)),
        raw("join", "Bolt", nil, nil, age(0, 0, 0, 1)),
    }, NOW + HOUR)))
    test.assertEqual(3, #log:EntriesFor("bolt"))

    -- Seen live: a join, a leave ten minutes later, and a rejoin.
    test.assertTrue(log:RecordLive(GuildLog.JOIN, "wrench", NOW))
    test.assertTrue(log:RecordLive(GuildLog.LEAVE, "wrench", NOW + 600))
    test.assertTrue(log:RecordLive(GuildLog.JOIN, "wrench", NOW + 1200))
    test.assertEqual(3, #log:EntriesFor("wrench"))
end)

test.test("entries are kept forever, in the saved table, and load again", function()
    local log, GuildLog, saved = newLog()
    local events = {}
    local index
    for index = 1, 3000 do
        table.insert(events, { type = "join", character = "c" .. index, at = NOW - index * 10 * 365 * DAY,
            source = "log" })
    end

    test.assertEqual(3000, log:RecordBatch(events))
    test.assertEqual(3000, #saved.entries)

    local again = GuildLog.Create(saved)
    test.assertEqual(3000, #again:Entries())
    -- Loaded entries still merge repeats.
    test.assertEqual(0, again:RecordBatch({ { type = "join", character = "c1", at = NOW - 10 * 365 * DAY } }))
end)

test.test("unusable events and saved entries are left out", function()
    local log = newLog({ entries = { { type = "join" }, "junk" } })

    test.assertEqual(0, log:RecordBatch({
        { type = "dance", character = "bolt", at = NOW },
        { type = "join", at = NOW },
        { type = "join", character = "bolt" },
        "junk",
    }))
    test.assertEqual(0, #log:Entries())
end)

-- The feed (GuildLogView) ---------------------------------------------------------

-- The log's rows as the Guild Log page and the panel's Log tab read them,
-- with characters "c1".."c9" known (c9 has left: unknown), "boss" an
-- officer whose player goes by "Big Boss", and dates in UTC.
local function feedOf(entries, filters)
    local addon = test.newAddon("Core/GuildLog.lua", "Core/GuildLogView.lua")
    local known = {
        c1 = { name = "Ashka", color = "ff33b39a", playerId = 1 },
        c2 = { name = "Lumashield", color = "fff48cba", alias = "Brightmane", playerId = 2 },
        c3 = { name = "Ragmeat", color = "ffaad372", playerId = 3, alias = "Ragmeat" },
        boss = { name = "Ragnhild", color = "ffc69b6d", alias = "Ragna", playerId = 4 },
    }
    local log = addon.GuildLog.Create({})
    log:RecordBatch(entries)
    return addon.GuildLogView.Build({
        entries = log:Entries(),
        filters = filters,
        characterOf = function(key)
            return known[key]
        end,
        rankName = function(index)
            return ({ [1] = "Officer", [3] = "Member", [4] = "Initiate" })[index]
        end,
        dateOf = function(at)
            local parts = os.date("!*t", at)
            return { year = parts.year, month = parts.month, day = parts.day, hour = parts.hour, min = parts.min }
        end,
        now = NOW,
    }), addon
end

-- An entry's sentence as plain text, names marked: [known] and {unknown}.
local function sentence(row)
    local parts = {}
    local _, segment
    for _, segment in ipairs(row.segments) do
        if segment.kind == "name" then
            table.insert(parts, "[" .. segment.text .. (segment.alias and (" (" .. segment.alias .. ")") or "") .. "]")
        elseif segment.kind == "unknown" then
            table.insert(parts, "{" .. segment.text .. "}")
        else
            table.insert(parts, segment.text)
        end
    end
    return table.concat(parts)
end

test.test("the feed groups entries by day, newest first, with each day's count", function()
    local feed = feedOf({
        { type = "join", character = "c1", at = NOW - HOUR, source = "live" },
        { type = "join", character = "c2", at = NOW - 2 * HOUR, source = "live" },
        { type = "leave", character = "c3", at = NOW - DAY, source = "live" },
        { type = "join", character = "c1", at = NOW - 3 * DAY, source = "log", tolerance = DAY },
        { type = "join", character = "c2", at = NOW - 40 * DAY, source = "live" },
    })

    local labels = {}
    local _, row
    for _, row in ipairs(feed.rows) do
        if row.kind == "day" then
            table.insert(labels, row.label .. " (" .. row.count .. ")")
        end
    end
    test.assertEqual("Today (2 entries), Yesterday · Sep 20 (1 entry), About 3 days ago · Sep 18 (1 entry), "
        .. "Aug 12 (1 entry)", table.concat(labels, ", "))
    test.assertEqual(5, feed.shown)
    test.assertEqual(5, feed.total)
    -- Exact times for live entries; a rough date, and the tag, from the
    -- game's log.
    test.assertEqual("1:13 PM", feed.rows[2].time)
    test.assertFalse(feed.rows[2].fromLog)
    test.assertEqual("~ Sep 18", feed.rows[7].time)
    test.assertTrue(feed.rows[7].fromLog)
    -- Each entry's date, for a list without day headings (the panel's
    -- Log tab): today's with its time, older ones by day.
    test.assertEqual("Today 1:13 PM", feed.rows[2].date)
    test.assertEqual("Sep 20", feed.rows[5].date)
    test.assertEqual("~ Sep 18", feed.rows[7].date)
    test.assertEqual("Aug 12", feed.rows[9].date)
end)

test.test("every event type reads as a sentence, with aliases, ranks and unknown characters", function()
    local feed = feedOf({
        { type = "join", character = "c1", at = NOW - 1 },
        { type = "invite", character = "c1", actor = "boss", at = NOW - 2 },
        { type = "leave", character = "c9", name = "Hollowpine", at = NOW - 3 },
        { type = "kick", character = "c3", actor = "boss", at = NOW - 4 },
        { type = "promote", character = "c2", actor = "boss", toRank = 3, at = NOW - 5 },
        { type = "demote", character = "c3", actor = "gone", actorName = "Oldboss", toRank = 4, at = NOW - 6 },
        { type = "promote", character = "c1", rankName = "Veteran", at = NOW - 7 },
    })
    local lines = {}
    local index
    for index = 2, #feed.rows do
        lines[index - 1] = sentence(feed.rows[index])
    end

    test.assertEqual("[Ashka] joined the guild", lines[1])
    test.assertEqual("[Ragnhild (Ragna)] invited [Ashka]", lines[2])
    test.assertEqual("{Hollowpine} left the guild", lines[3])
    test.assertEqual("[Ragnhild (Ragna)] kicked [Ragmeat] from the guild", lines[4], "an alias like the name isn't shown")
    test.assertEqual("[Ragnhild (Ragna)] promoted [Lumashield (Brightmane)] to Member", lines[5])
    test.assertEqual("{Oldboss} demoted [Ragmeat] to Initiate", lines[6])
    test.assertEqual("[Ashka] was promoted to Veteran", lines[7])
    -- The verb carries its type, for its color; a known name its player.
    local segments = feed.rows[3].segments
    test.assertEqual("verb", segments[3].kind)
    test.assertEqual("invite", segments[3].eventType)
    test.assertEqual(4, segments[1].playerId)
    test.assertEqual("invite", feed.rows[3].eventType)
end)

test.test("Show keeps one event type, range a time span, and search a set of characters or actors", function()
    local entries = {
        { type = "join", character = "c1", at = NOW - DAY },
        { type = "promote", character = "c2", actor = "boss", toRank = 3, at = NOW - 10 * DAY },
        { type = "kick", character = "c3", actor = "boss", at = NOW - 100 * DAY },
    }
    local function shown(filters)
        local feed = feedOf(entries, filters)
        local list = {}
        local _, row
        for _, row in ipairs(feed.rows) do
            if row.kind == "entry" then
                table.insert(list, row.entry.type)
            end
        end
        return table.concat(list, ","), feed
    end

    test.assertEqual("join,promote,kick", (shown(nil)))
    test.assertEqual("promote", (shown({ show = "promote" })))
    test.assertEqual("join,promote", (shown({ from = NOW - 30 * DAY })))
    test.assertEqual("join", (shown({ characters = { c1 = true } })))
    -- The officer who acted is found too.
    test.assertEqual("promote,kick", (shown({ characters = { boss = true } })))
    local list, feed = shown({ show = "leave" })
    test.assertEqual("", list)
    test.assertEqual(0, feed.shown)
    test.assertEqual(3, feed.total)
    test.assertEqual(nil, feed.rows[1])
end)

test.test("each rank is named once per build, and without the calendar rows keep their timestamp", function()
    local addon = test.newAddon("Core/GuildLog.lua", "Core/GuildLogView.lua")
    local asked = 0
    local feed = addon.GuildLogView.Build({
        entries = {
            { type = "promote", character = "c1", toRank = 3, at = NOW - 1 },
            { type = "promote", character = "c2", toRank = 3, at = NOW - 2 },
            { type = "demote", character = "c3", toRank = 4, rankName = "Initiate", at = NOW - 3 },
        },
        characterOf = function()
            return nil
        end,
        rankName = function(index)
            asked = asked + 1
            return index == 3 and "Member" or nil
        end,
        now = NOW,
    })

    test.assertEqual(2, asked, "rank 3 once, rank 4 once")
    test.assertContains(sentence(feed.rows[3]), "to Member")
    test.assertContains(sentence(feed.rows[4]), "to Initiate", "the entry's own name when the rank's unknown")
    test.assertEqual("Earlier", feed.rows[1].label)
    test.assertEqual(tostring(NOW - 1), feed.rows[2].time)
    test.assertEqual(tostring(NOW - 1), feed.rows[2].date)
end)

test.test("the feed holds the whole log, however long, with nothing paged away", function()
    local entries = {}
    local index
    for index = 1, 3000 do
        table.insert(entries, { type = "join", character = "c" .. index, at = NOW - index * HOUR })
    end
    local feed = feedOf(entries)
    test.assertEqual(3000, feed.shown)
    local count = 0
    local _, row
    for _, row in ipairs(feed.rows) do
        if row.kind == "entry" then
            count = count + 1
        end
    end
    test.assertEqual(3000, count)
end)

-- The probe ---------------------------------------------------------------------

test.test("the probe lists each call, the entry count, the oldest age, and the first entries raw", function()
    local _, GuildLog = newLog()
    local calls = {
        { name = "QueryGuildEventLog", present = true },
        { name = "GetNumGuildEvents", present = true },
        { name = "GetGuildEventInfo", present = true },
    }
    local entries = {}
    local index
    for index = 1, 7 do
        table.insert(entries, raw("join", "C" .. index, nil, nil, age(0, 0, index, 0)))
    end
    entries[2] = raw("promote", "Toolbox", "Bolt", "Veteran", age(1, 2, 3, 4))

    local lines = GuildLog.ProbeLines(calls, entries, 5)

    test.assertEqual("QueryGuildEventLog: yes", lines[1])
    test.assertEqual("Entries: 7", lines[4])
    test.assertEqual("Oldest entry: 1y 2m 3d 4h ago", lines[5])
    test.assertEqual("2: type=promote actor=Toolbox target=Bolt rank=Veteran age=1y 2m 3d 4h", lines[7])
    test.assertEqual(10, #lines)

    calls[3].present = false
    lines = GuildLog.ProbeLines(calls, nil, 5)
    test.assertEqual("GetGuildEventInfo: missing", lines[3])
    test.assertContains(lines[4], "can't be read")
end)

-- The WoW adapter ----------------------------------------------------------------

local function newClient(world)
    local addon = test.newAddon("Adapters/ClientProfile.lua", "Adapters/WoW.lua")
    return addon.Compatibility.Create(world.environment)
end

local profileIndex
for profileIndex = 1, #fixtures.PROFILES do
    local profile = fixtures.PROFILES[profileIndex]

    test.test(profile .. " adapter requests and reads the guild event log", function()
        local world = fixtures.newEnvironment(profile)
        local client = newClient(world)
        world.guildEvents = {
            { "invite", "Toolbox", "Bolt", nil, 0, 0, 5, 2 },
            { "promote", "Toolbox", "Bolt", "Veteran", 1, 2, 3, 4 },
            { "quit", "Wrench", nil, nil, nil, nil, 1, nil },
        }
        local updates = 0

        test.assertTrue(client:HasGuildEventLog())
        test.assertTrue(client:ObserveGuildEventLog(function()
            updates = updates + 1
        end))
        test.assertTrue(client:RequestGuildEventLog())
        test.assertEqual(1, world.eventLogRequests)
        fixtures.fire(world, "GUILD_EVENT_LOG_UPDATE")
        test.assertEqual(1, updates)

        local entries = client:ReadGuildEventLog()
        test.assertEqual(3, #entries)
        test.assertEqual("invite", entries[1].type)
        test.assertEqual("Toolbox", entries[1].actor)
        test.assertEqual("Bolt", entries[1].target)
        test.assertEqual(5, entries[1].age.days)
        test.assertEqual(2, entries[1].age.hours)
        test.assertEqual("Veteran", entries[2].rank)
        test.assertEqual(1, entries[2].age.years)
        test.assertEqual(nil, entries[3].target)
        test.assertEqual(0, entries[3].age.years)
        local calls = client:GuildEventLogCalls()
        test.assertTrue(calls.QueryGuildEventLog)
        test.assertTrue(calls.GetGuildEventInfo)
    end)

    test.test(profile .. " adapter without the guild event log reports it unavailable, without errors", function()
        local world = fixtures.newEnvironment(profile, { eventLog = false })
        local client = newClient(world)

        test.assertFalse(client:HasGuildEventLog())
        test.assertFalse(client:RequestGuildEventLog())
        test.assertFalse(client:ObserveGuildEventLog(function() end))
        local entries, reason = client:ReadGuildEventLog()
        test.assertEqual(nil, entries)
        test.assertEqual("unavailable", reason)
        test.assertFalse(client:GuildEventLogCalls().GetNumGuildEvents)
    end)

    test.test(profile .. " adapter reports joins and leaves from system messages", function()
        local world = fixtures.newEnvironment(profile)
        local client = newClient(world)
        local heard = {}
        client:ObservePresence(function(kind, name)
            table.insert(heard, kind .. ":" .. name)
        end)

        fixtures.fire(world, "CHAT_MSG_SYSTEM", "Bolt has joined the guild.")
        fixtures.fire(world, "CHAT_MSG_SYSTEM", "Bolt has left the guild.")

        test.assertEqual("join:Bolt,leave:Bolt", table.concat(heard, ","))
    end)
end

-- In the composed add-on -------------------------------------------------------

local function loggedIn(profile, options)
    options = options or {}
    local world = fixtures.newEnvironment(profile, { playerName = options.playerName, eventLog = options.eventLog })
    if options.setup ~= nil then
        options.setup(world)
    end
    local addon = fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world)
    return world, addon
end

local function storedLog(addon)
    local _, partition = addon.rosterController:QuietContext()
    return partition.data.guildLog
end

local MEMBERS = { Forever = "Hammer Smith", Retail = "Hammer-Area52" }

local function click(button)
    button.scripts.OnClick(button, "LeftButton")
end

-- Opens the new window's Guild Log page on frames that draw (installed
-- after login, so the fixtures' event frames keep working).
local function openLog(world, addon)
    if addon.guildLogPage == nil then
        fakeFrames.install(world.environment)
    end
    test.assertTrue(addon.agfWindow:Open("guildlog"))
    return addon.guildLogPage
end

-- The feed's entries as sentences, top to bottom.
local function sentences(feed)
    local list = {}
    local _, row
    for _, row in ipairs(feed.rows) do
        if row.kind == "entry" then
            table.insert(list, sentence(row))
        end
    end
    return list
end

-- The shown entry frames on the page, top to bottom.
local function entryFrames(page)
    local frames = {}
    local _, frame
    for _, frame in ipairs(page.list:Shown()) do
        if rawget(frame, "names") ~= nil and frame.shown then
            table.insert(frames, frame)
        end
    end
    return frames
end

for profileIndex = 1, #fixtures.PROFILES do
    local profile = fixtures.PROFILES[profileIndex]

    test.test(profile .. " an officer's add-on records the game log and live joins and leaves, and lists them", function()
        local world, addon = loggedIn(profile, { setup = function(world)
            world.guildEvents = { { "invite", "Boss", "Bolt", nil, 0, 0, 2, 0 }, { "join", "Bolt", nil, nil, 0, 0, 2, 0 } }
        end })
        test.assertTrue(world.eventLogRequests >= 1, "the officer's add-on asked for the log")

        fixtures.fire(world, "GUILD_EVENT_LOG_UPDATE")
        world.time = world.time + 60
        fixtures.fire(world, "CHAT_MSG_SYSTEM", "Wrench has joined the guild.")
        world.time = world.time + 60
        fixtures.fire(world, "CHAT_MSG_SYSTEM", "Wrench has left the guild.")
        -- The same log read again adds nothing.
        fixtures.fire(world, "GUILD_EVENT_LOG_UPDATE")

        test.assertEqual(4, #storedLog(addon).entries)
        local feed = addon.rosterController:GuildLogFeed()
        local lines = sentences(feed)
        test.assertEqual(4, #lines)
        test.assertContains(lines[1], "left the guild")
        test.assertContains(lines[2], "joined the guild")
        test.assertContains(lines[3], "joined the guild")
        test.assertContains(lines[4], "invited")
        test.assertContains(lines[4], "{Boss}", "an officer the roster doesn't know is grey text")
        test.assertTrue(feed.rows[#feed.rows].fromLog, "the game's log gives only a rough date")
        test.assertEqual("day", feed.rows[1].kind)

        local page = openLog(world, addon)
        test.assertEqual("Showing 4 of 4 entries", page.counts.text)
        test.assertTrue(addon.agfWindow:ModuleShown("guildlog"))
    end)

    test.test(profile .. " re-reading the game log for hours sends no new log or date cards, and dates stay put",
        function()
            local event
            local function ages(world)
                local hours = math.floor((world.time - event) / HOUR)
                local days = math.floor(hours / 24)
                world.guildEvents = {
                    { "promote", "Boss", "Bolt", "Member", 0, 0, days, hours % 24 },
                    { "join", "Bolt", nil, nil, 0, 0, days + 1, hours % 24 },
                }
            end
            local world, addon = loggedIn(profile, { setup = function(world)
                event = math.floor(world.time / HOUR) * HOUR - 2 * DAY + 40 * 60
                ages(world)
            end })
            fixtures.fire(world, "GUILD_EVENT_LOG_UPDATE")
            fixtures.runTimers(world)
            local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")
            local function cardsSent()
                local count = 0
                local index
                for index = 1, #world.sentMessages do
                    local _, message = serializer:Deserialize(world.sentMessages[index].text)
                    local cards = type(message) == "table" and message.c or {}
                    local cardIndex
                    for cardIndex = 1, #cards do
                        if cards[cardIndex].k == "logentry" or cards[cardIndex].k == "date" then
                            count = count + 1
                        end
                    end
                end
                return count
            end
            local _, partition = addon.rosterController:QuietContext()
            local function datesNow()
                return addon.SettingCards.Pack(partition:GetMembershipDates().characters or {})
            end
            local sent, dates = cardsSent(), datesNow()
            test.assertEqual(2, #storedLog(addon).entries)

            -- Every 10 minutes for a day, the ages moving on.
            local step
            for step = 1, 144 do
                world.time = world.time + 600
                ages(world)
                fixtures.fire(world, "GUILD_EVENT_LOG_UPDATE")
            end
            fixtures.runTimers(world)
            test.assertEqual(2, #storedLog(addon).entries)
            test.assertEqual(sent, cardsSent(), "nothing shared again")
            test.assertEqual(dates, datesNow())
        end)

    test.test(profile .. " the Guild Log searches characters, aliases and officers, and filters by Show and Range",
        function()
        local world, addon = loggedIn(profile)
        local _, partition, normalizer = addon.rosterController:QuietContext()
        local keys = {}
        partition:EachCharacter(function(key)
            table.insert(keys, key)
        end)
        table.sort(keys)
        local toolbox = partition:GetPlayer(partition:GetCharacter(addon.rosterController:SelfKey()).player)
        local alt
        local index
        for index = 1, #keys do
            if keys[index] ~= toolbox.main and partition:GetCharacter(keys[index]).player
                == partition:GetCharacter(toolbox.main).player
            then
                alt = keys[index]
            end
        end
        local other
        for index = 1, #keys do
            if keys[index] ~= toolbox.main and keys[index] ~= alt then
                other = keys[index]
            end
        end
        fixtures.fire(world, "CHAT_MSG_SYSTEM", "Bolt has joined the guild.")
        local log = select(1, addon.rosterController.guildLog())
        log:RecordBatch({
            { type = "join", character = alt, at = world.time - 2 * DAY },
            { type = "promote", character = other, actor = toolbox.main, toRank = 1, at = world.time - 20 * DAY },
            { type = "kick", character = other, at = world.time - 100 * DAY },
        })
        local controller = addon.rosterController
        local function types()
            local feed = controller:GuildLogFeed()
            local list = {}
            local _, row
            for _, row in ipairs(feed.rows) do
                if row.kind == "entry" then
                    table.insert(list, row.entry.type)
                end
            end
            return table.concat(list, ","), feed
        end
        local otherName = normalizer:Display(partition:GetCharacter(other).name)

        local all, feed = types()
        test.assertEqual("join,join,promote,kick", all)
        test.assertEqual(4, feed.total)

        -- The alias finds the whole player, and the officer who acted.
        controller:SetGuildLogSearch(toolbox.alias)
        test.assertEqual("join,promote", (types()))
        controller:SetGuildLogSearch(string.lower(otherName))
        test.assertEqual("promote,kick", (types()))
        -- A character the roster doesn't know is found by its logged name.
        controller:SetGuildLogSearch("bol")
        test.assertEqual("join", (types()))
        controller:SetGuildLogSearch("")

        controller:SetGuildLogShow("promote")
        test.assertEqual("promote", (types()))
        controller:SetGuildLogShow(nil)
        controller:SetGuildLogRange(30)
        test.assertEqual("join,join,promote", (types()))
        controller:SetGuildLogRange(7)
        test.assertEqual("join,join", (types()))
        controller:SetGuildLogRange(nil)

        -- On the page: the dropdowns set the same filters.
        local page = openLog(world, addon)
        test.assertEqual("Showing 4 of 4 entries", page.counts.text)
        test.assertContains(page.showButton.label.text, "All events")
        test.assertContains(page.rangeButton.label.text, "All time")
        click(page.showButton)
        local menu = page.menu
        test.assertEqual("All events", menu.rows[1].label.text)
        test.assertEqual(9, #menu.items, "All events and each of the eight types")
        test.assertContains(menu.rows[6].label.text, "Promoted")
        test.assertContains(menu.rows[6].label.text, "|T", "each type has its color dot")
        click(menu.rows[6])
        test.assertEqual("Showing 1 of 4 entries", page.counts.text)
        test.assertContains(page.showButton.label.text, "Promoted")
        click(page.showButton)
        click(page.menu.rows[1])
        click(page.rangeButton)
        test.assertEqual("Last 7 days", page.menu.rows[2].label.text)
        click(page.menu.rows[2])
        test.assertEqual("Showing 2 of 4 entries", page.counts.text)
        test.assertContains(page.rangeButton.label.text, "Last 7 days")
        page.search.box:SetText("zzz")
        page.search.box.scripts.OnTextChanged(page.search.box, true)
        test.assertEqual("Showing 0 of 4 entries", page.counts.text)
        test.assertTrue(page.empty.shown)
    end)

    test.test(profile .. " the Guild Log goes back to the top on new filters, and keeps its place on new entries",
        function()
        local world, addon = loggedIn(profile)
        local key = addon.rosterController:SelfKey()
        local entries = {}
        local index
        for index = 1, 60 do
            table.insert(entries, { type = "join", character = key, at = world.time - index * HOUR })
        end
        local log = select(1, addon.rosterController.guildLog())
        log:RecordBatch(entries)
        local page = openLog(world, addon)
        test.assertEqual(0, page.list:Offset())

        page.list:ScrollTo(300)
        page:Refresh()
        test.assertEqual(300, page.list:Offset(), "the same filters keep the place")

        addon.rosterController:SetGuildLogRange(7)
        page:Refresh()
        test.assertEqual(0, page.list:Offset())
    end)

    test.test(profile .. " a name in the Guild Log opens that player on the Roster; one it doesn't know is grey text",
        function()
        local world, addon = loggedIn(profile)
        local _, partition = addon.rosterController:QuietContext()
        local selfKey = addon.rosterController:SelfKey()
        local log = select(1, addon.rosterController.guildLog())
        log:RecordBatch({
            { type = "promote", character = selfKey, actor = "gone-key", actorName = "Oldboss", toRank = 1,
                at = world.time - HOUR },
        })
        local page = openLog(world, addon)
        local frame = entryFrames(page)[1]
        test.assertEqual(1, frame.shownNames, "only the known character is a Button")
        local button = frame.names[1]
        test.assertTrue(button.scripts.OnClick ~= nil)
        test.assertContains(frame.words[1].text, "Oldboss")
        test.assertContains(frame.words[1].text, "|cff858c8a", "grey")

        click(button)
        test.assertEqual("roster", addon.agfWindow:Page())
        test.assertEqual(partition:GetCharacter(selfKey).player, addon.rosterPage:Selected())
    end)

    test.test(profile .. " each Guild Log row is placed before it's filled, so even a new row has its width",
        function()
        local world, addon = loggedIn(profile)
        local log = select(1, addon.rosterController.guildLog())
        log:RecordBatch({
            { type = "join", character = addon.rosterController:SelfKey(), at = world.time - 3 * DAY,
                source = "log", tolerance = DAY },
        })
        local fill = addon.GuildLogPage.FillEntry
        local anchors = {}
        addon.GuildLogPage.FillEntry = function(frame, row, compact)
            table.insert(anchors, rawget(frame, "anchors") or 0)
            return fill(frame, row, compact)
        end

        openLog(world, addon)

        test.assertTrue(anchors[1] ~= nil, "the page filled a row")
        local index
        for index = 1, #anchors do
            test.assertTrue(anchors[index] > 0, "row " .. index .. " was placed before its fill")
        end
        addon.GuildLogPage.FillEntry = fill
    end)

    test.test(profile .. " a sentence too long for its row stops short of the game's log tag", function()
        local world, addon = loggedIn(profile)
        local selfKey = addon.rosterController:SelfKey()
        local log = select(1, addon.rosterController.guildLog())
        log:RecordBatch({
            { type = "promote", character = selfKey, actor = "gone-key", actorName = "Oldboss", toRank = 1,
                at = world.time - 3 * DAY, source = "log", tolerance = DAY },
        })
        local page = openLog(world, addon)
        local frame = entryFrames(page)[1]
        local row = page.list:Rows()[2]
        test.assertTrue(row.fromLog)
        test.assertTrue(frame.tag.shown)
        -- A 300-wide row, a 100-wide tag label, and every piece 80 wide,
        -- or as wide as it's been cut to (the client measures it so).
        local function wide(widget, width)
            rawset(widget, "GetStringWidth", function(self)
                local cut = rawget(self, "width")
                return (cut ~= nil and cut > 0) and math.min(cut, width) or width
            end)
        end
        local rowWidth = 300
        rawset(frame, "GetWidth", function()
            return rowWidth
        end)
        wide(frame.tag.label, 100)
        local index
        for index = 1, frame.shownWords do
            wide(frame.words[index], 80)
        end
        wide(frame.names[1].label, 80)

        addon.GuildLogPage.FillEntry(frame, row)

        -- "Oldboss" fits; the space after it is cut short with "..."; the
        -- rest is hidden.
        local Theme = addon.Theme
        local x = frame.timeWidth + addon.GuildLogPage.DOT_SIZE + Theme.SPACING.m
        local limit = 300 - (100 + 2 * Theme.SPACING.s) - Theme.SPACING.s
        test.assertTrue(frame.words[1].shown)
        test.assertEqual(0, frame.words[1].width)
        test.assertTrue(frame.words[2].shown)
        test.assertEqual(limit - x - 80, frame.words[2].width)
        test.assertFalse(frame.words[2].wordWrap)
        test.assertFalse(frame.names[1].shown)
        test.assertFalse(frame.words[3].shown)

        -- Filled again in a wider row, the space is measured whole, not at
        -- its old cut width: it fits, and "promoted" is cut instead.
        local tagWidth = 100 + 2 * Theme.SPACING.s
        rowWidth = x + 200 + tagWidth + Theme.SPACING.s
        addon.GuildLogPage.FillEntry(frame, row)

        test.assertEqual(0, frame.words[2].width)
        test.assertTrue(frame.words[3].shown)
        test.assertEqual(40, frame.words[3].width)
        test.assertFalse(frame.words[3].wordWrap)
        test.assertFalse(frame.names[1].shown)
    end)

    test.test(profile .. " an officer's panel Log tab lists the player's Guild Log entries, and opens the page",
        function()
        local world, addon = loggedIn(profile)
        local controller = addon.rosterController
        local _, partition = controller:QuietContext()
        local selfKey = controller:SelfKey()
        local playerId = partition:GetCharacter(selfKey).player
        local player = partition:GetPlayer(playerId)
        local keys = partition:CharactersOf(playerId)
        test.assertTrue(keys[2] ~= nil, "the officer's player has an alt")
        local other
        partition:EachCharacter(function(key, character)
            if character.player ~= playerId and partition:IsInGuild(key) then
                other = other or key
            end
        end)
        local log = select(1, controller.guildLog())
        log:RecordBatch({
            { type = "join", character = keys[2], at = world.time - 2 * DAY },
            -- As the officer who acted, the player's character counts too.
            { type = "promote", character = other, actor = keys[1], toRank = 1, at = world.time - 20 * DAY },
            { type = "kick", character = "someone-else", name = "Someoneelse", at = world.time - 30 * DAY },
        })

        local own = controller:PlayerGuildLog(playerId)
        test.assertEqual(2, own.count)
        test.assertEqual("join", own.entries[1].entry.type, "newest first")
        test.assertEqual("promote", own.entries[2].entry.type)
        test.assertTrue(own.search ~= nil and own.search ~= "", "a search for the player")
        if player.alias ~= nil and player.alias ~= "" then
            test.assertEqual(player.alias, own.search)
        end

        fakeFrames.install(world.environment)
        test.assertTrue(addon.agfWindow:Open("roster", { player = playerId, tab = "log" }))
        local panel = addon.rosterPage.detail
        test.assertEqual("log", panel.tab)
        test.assertTrue(panel.logLabel.shown)
        test.assertEqual("GUILD LOG · 2 ENTRIES, ALL CHARACTERS", panel.logLabel.text)
        test.assertTrue(panel.logEntries[1].shown)
        test.assertTrue(panel.logEntries[2].shown)
        test.assertFalse(panel.logEntries[1].tag.shown, "no tag in the panel")
        local words = {}
        local index
        for index = 1, panel.logEntries[1].shownWords do
            table.insert(words, panel.logEntries[1].words[index].text)
        end
        test.assertContains(table.concat(words), "|cff6fcf8ejoined", "the page's verb colors")
        test.assertTrue(panel.logEntries[2].names[1].scripts.OnClick ~= nil, "names are Buttons")

        -- A name opens its player on the Roster.
        click(panel.logEntries[2].names[2])
        test.assertEqual(partition:GetCharacter(other).player, addon.rosterPage:Selected())

        -- Open in Guild Log: the page, searched for the player.
        addon.rosterPage:Focus(playerId, "log")
        test.assertTrue(panel.openLog.shown)
        click(panel.openLog)
        test.assertEqual("guildlog", addon.agfWindow:Page())
        test.assertEqual(own.search, controller:GuildLogFilters().search)
        test.assertContains(addon.guildLogPage.counts.text, "Showing ")
    end)

    test.test(profile .. " new entries show on the open Guild Log page", function()
        local world, addon = loggedIn(profile)
        local page = openLog(world, addon)
        local before = page.counts.text
        world.time = world.time + 60
        fixtures.fire(world, "CHAT_MSG_SYSTEM", "Wrench has joined the guild.")
        test.assertTrue(page.counts.text ~= before, "the count moved")
        local frame = entryFrames(page)[1]
        local words = {}
        local index
        for index = 1, frame.shownWords do
            table.insert(words, frame.words[index].text)
        end
        test.assertContains(table.concat(words), "joined")
    end)

    test.test(profile .. " a member's add-on never records or stores the guild log, and has no Guild Log", function()
        local world, addon = loggedIn(profile, { playerName = MEMBERS[profile], setup = function(world)
            world.guildEvents = { { "join", "Bolt", nil, nil, 0, 0, 2, 0 } }
        end })

        fixtures.fire(world, "GUILD_EVENT_LOG_UPDATE")
        fixtures.fire(world, "CHAT_MSG_SYSTEM", "Wrench has joined the guild.")
        fixtures.slash(world, "probe log")

        test.assertEqual(nil, storedLog(addon))
        test.assertEqual(0, world.eventLogRequests)
        test.assertEqual(nil, addon.rosterController:GuildLogFeed())
        test.assertContains(world.messages[#world.messages], "Only officers")
        fakeFrames.install(world.environment)
        test.assertTrue(addon.agfWindow:Open("roster"))
        test.assertFalse(addon.agfWindow:ModuleShown("guildlog"))

        -- The panel's Log tab has no Guild Log section for a member.
        local _, partition = addon.rosterController:QuietContext()
        local playerId = partition:GetCharacter(addon.rosterController:SelfKey()).player
        test.assertEqual(nil, addon.rosterController:PlayerGuildLog(playerId))
        addon.rosterPage:Focus(playerId, "log")
        local panel = addon.rosterPage.detail
        test.assertEqual("log", panel.tab)
        test.assertEqual(nil, panel.view.guildLog)
        test.assertFalse(panel.logLabel.shown)
        test.assertFalse(panel.openLog.shown)
        test.assertEqual(nil, panel.logEntries[1])
    end)

    test.test(profile .. " the Guild Log goes from the sidebar on demotion, without a reload", function()
        local world, addon = loggedIn(profile)
        openLog(world, addon)
        test.assertTrue(addon.agfWindow:ModuleShown("guildlog"))
        test.assertTrue(addon.agfWindow.buttonFor.guildlog.shown)

        world.guild.members[1].rank = 3
        world.guild.members[1].rankName = "Member"
        fixtures.fire(world, "GUILD_ROSTER_UPDATE")
        fixtures.runTimers(world, 1)

        -- The open page and its sidebar button go at once.
        test.assertFalse(addon.agfWindow.buttonFor.guildlog.shown)
        test.assertTrue(addon.agfWindow:Page() ~= "guildlog")
        test.assertFalse(addon.agfWindow:ModuleShown("guildlog"))
        addon.agfWindow:Open("roster")
        test.assertFalse(addon.agfWindow.buttonFor.guildlog.shown)
    end)

    test.test(profile .. " without the game's event log, live joins are still recorded and the probe says so", function()
        local world, addon = loggedIn(profile, { eventLog = false })

        fixtures.fire(world, "CHAT_MSG_SYSTEM", "Wrench has joined the guild.")
        fixtures.slash(world, "probe log")
        fixtures.runTimers(world, 5)

        test.assertEqual(1, #storedLog(addon).entries)
        local printed = table.concat(world.messages, "\n")
        test.assertContains(printed, "QueryGuildEventLog: missing")
        test.assertContains(printed, "can't be read")
    end)

    test.test(profile .. " /agf probe log prints the calls, the count, the oldest age, and the first entries", function()
        local world = loggedIn(profile, { setup = function(world)
            world.guildEvents = { { "promote", "Boss", "Bolt", "Veteran", 0, 3, 1, 2 } }
        end })

        fixtures.slash(world, "probe log")
        fixtures.runTimers(world, 5)

        local printed = table.concat(world.messages, "\n")
        test.assertContains(printed, "GetGuildEventInfo: yes")
        test.assertContains(printed, "Entries: 1")
        test.assertContains(printed, "Oldest entry: 0y 3m 1d 2h ago")
        test.assertContains(printed, "1: type=promote actor=Boss target=Bolt rank=Veteran")
    end)
end

-- Sharing between officers ------------------------------------------------------

local MONTH = 30 * DAY

test.test("another officer's entries merge without duplicates, and both logs settle on the same entries", function()
    local mine, GuildLog = newLog()
    local theirs = GuildLog.Create({})
    -- Both read the same invite from the game log an hour apart; each
    -- also saw something the other didn't.
    mine:RecordBatch(fromGame(GuildLog, { raw("invite", "Boss", "Bolt", nil, age(0, 0, 3, 0)) }, NOW))
    theirs:RecordBatch(fromGame(GuildLog, { raw("invite", "Boss", "Bolt", nil, age(0, 0, 3, 0)) }, NOW + HOUR))
    mine:RecordLive("join", "nail", NOW - DAY, "Nail")
    theirs:RecordLive("leave", "anvil", NOW - 2 * DAY, "Anvil")

    local added, changed = mine:Merge(theirs:Entries())
    test.assertEqual(1, added)
    test.assertEqual(3, #mine:Entries())
    test.assertTrue(#changed >= 1)
    theirs:Merge(mine:Entries())
    test.assertEqual(3, #theirs:Entries())
    -- Merging the same entries again changes nothing.
    local again, unchanged = mine:Merge(theirs:Entries())
    test.assertEqual(0, again)
    test.assertEqual(0, #unchanged)
end)

test.test("a more precise time from another officer replaces a vaguer one", function()
    local mine, GuildLog = newLog()
    mine:RecordBatch(fromGame(GuildLog, { raw("join", "Bolt", nil, nil, age(0, 2, 0, 0)) }, NOW))
    local entry = mine:EntriesFor("bolt")[1]
    local exact = NOW - 61 * DAY

    local added = mine:Merge({ { type = "join", character = "bolt", at = exact, tolerance = 2 * HOUR, source = "live" } })
    test.assertEqual(0, added)
    test.assertEqual(exact, entry.at)
    test.assertEqual("live", entry.source)
end)

-- Drift: the game gives ages in whole hours, so each read places an event a
-- little differently.

-- The game's age of an event at `at`, read at `now`: whole days and hours.
local function ageAt(now, at)
    local hours = math.floor((now - at) / HOUR)
    return age(0, 0, math.floor(hours / 24), hours % 24)
end

-- What an officer shares of `entries`: each one's card ID.
local function cardIds(GuildLog, entries, into)
    local index
    for index = 1, #entries do
        into["e" .. GuildLog.HashOf(entries[index])] = true
    end
end

local function sorted(set)
    local list = {}
    local key
    for key in pairs(set) do
        table.insert(list, key)
    end
    table.sort(list)
    return table.concat(list, " ")
end

test.test("reading the same game log over and over settles on the first read's entry, sharing nothing new", function()
    local log, GuildLog = newLog()
    -- Promoted 40 minutes past an hour, three days ago.
    local event = math.floor(NOW / HOUR) * HOUR - 3 * DAY + 40 * 60
    local function read(now)
        return log:RecordBatch(fromGame(GuildLog, {
            raw("promote", "Toolbox", "Bolt", "Veteran", ageAt(now, event)),
            raw("join", "Nail", nil, nil, ageAt(now, event - 5 * DAY)),
        }, now))
    end
    local shared = {}
    local added, changed = read(NOW)
    test.assertEqual(2, added)
    cardIds(GuildLog, changed, shared)
    local first = sorted(shared)
    local times = {}
    local index
    for index = 1, 2 do
        times[index] = log:Entries()[index].at
        test.assertEqual(0, times[index] % HOUR, "on the hour")
    end

    -- Read every 7 minutes for two days, across every hour's boundary.
    local now
    for now = NOW + 420, NOW + 2 * DAY, 420 do
        added, changed = read(now)
        test.assertEqual(0, added)
        test.assertEqual(0, #changed, "nothing changed at " .. (now - NOW))
    end
    test.assertEqual(2, #log:Entries())
    test.assertEqual(times[1], log:Entries()[1].at)
    test.assertEqual(times[2], log:Entries()[2].at)
    test.assertEqual(first, sorted(shared))
end)

test.test("two officers reading the same log at different times settle on the same entry and cards", function()
    local _, GuildLog = newLog()
    local logs = { GuildLog.Create({}), GuildLog.Create({}) }
    -- The cards an officer's log holds now.
    local function held(officer)
        local ids = {}
        cardIds(GuildLog, logs[officer]:Entries(), ids)
        return sorted(ids)
    end
    local event = math.floor(NOW / HOUR) * HOUR - 2 * DAY + 40 * 60
    -- Each officer reads and shares what changed; the other hears it when
    -- `heard`, else later (deliver).
    local waiting = { {}, {} }
    local function deliver()
        local officer
        for officer = 1, 2 do
            logs[3 - officer]:Merge(waiting[officer])
            waiting[officer] = {}
        end
    end
    local function read(officer, now, heard)
        local _, changed = logs[officer]:RecordBatch(fromGame(GuildLog, {
            raw("promote", "Toolbox", "Bolt", "Veteran", ageAt(now, event)),
        }, now))
        local cards = {}
        cardIds(GuildLog, changed, cards)
        local index
        for index = 1, #changed do
            table.insert(waiting[officer], changed[index])
        end
        if heard ~= false then
            deliver()
        end
        local count = 0
        local _
        for _ in pairs(cards) do
            count = count + 1
        end
        return count
    end
    -- Both read before hearing each other: the first late in the event's
    -- age-hour, the second early in it, so an hour apart.
    test.assertEqual(1, read(1, event + 50 * HOUR + 30 * 60, false))
    test.assertEqual(1, read(2, event + 51 * HOUR + 5 * 60, false))
    test.assertTrue(logs[1]:Entries()[1].at ~= logs[2]:Entries()[1].at, "two placings")
    test.assertTrue(held(1) ~= held(2), "two cards")
    deliver()
    local settled = logs[1]:Entries()[1].at
    test.assertEqual(settled, logs[2]:Entries()[1].at)
    test.assertEqual(held(1), held(2))
    test.assertTrue(settled < event, "the earlier of the two hours")
    test.assertTrue(event - settled < HOUR)

    -- Reading on, both ways round, shares nothing more.
    local now
    for now = event + 52 * HOUR, event + 80 * HOUR, 900 do
        test.assertEqual(0, read(1, now))
        test.assertEqual(0, read(2, now + 450))
    end
    test.assertEqual(settled, logs[1]:Entries()[1].at)
    test.assertEqual(settled, logs[2]:Entries()[1].at)
    test.assertEqual(1, #logs[1]:Entries())
    test.assertEqual(1, #logs[2]:Entries())
end)

test.test("a live sighting still beats a game-log time, and a read never moves a live time", function()
    local log, GuildLog = newLog()
    log:RecordBatch(fromGame(GuildLog, { raw("join", "Bolt", nil, nil, age(0, 0, 0, 1)) }))
    local exact = NOW - HOUR - 600
    local _, changed = log:RecordLive(GuildLog.JOIN, "bolt", exact, "Bolt")
    test.assertEqual(1, #changed)
    test.assertEqual(exact, log:Entries()[1].at)
    test.assertEqual("live", log:Entries()[1].source)
    _, changed = log:RecordBatch(fromGame(GuildLog, { raw("join", "Bolt", nil, nil, age(0, 0, 0, 2)) },
        NOW + HOUR))
    test.assertEqual(0, #changed)
    test.assertEqual(exact, log:Entries()[1].at)
end)

test.test("entries from another officer that aren't entries are dropped, and odd fields are left out", function()
    local log, GuildLog = newLog()
    local long = string.rep("x", 65)

    local added = log:Merge({
        "junk",
        { type = "dance", character = "bolt", at = NOW },
        { type = "join", character = long, at = NOW },
        { type = "join", character = "bolt", at = "soon" },
        { type = "promote", character = "nail", at = NOW, toRank = 99, name = long, actor = 5, tolerance = -1,
            source = "rumour" },
    })
    test.assertEqual(1, added)
    local entry = log:EntriesFor("nail")[1]
    test.assertEqual(nil, entry.toRank)
    test.assertEqual(nil, entry.name)
    test.assertEqual(nil, entry.actor)
    test.assertEqual(2 * HOUR, entry.tolerance)
    test.assertEqual("live", entry.source)
    test.assertEqual(0, (log:Merge("junk")))
end)

test.test("a Discord ID the bridge replaced is recorded, shared and read as a sentence", function()
    local addon = test.newAddon("Core/GuildLog.lua", "Core/SettingCards.lua", "Core/GuildLogView.lua")
    local log = addon.GuildLog.Create({})
    local event = { type = addon.GuildLog.DISCORD, character = "kitt-area52", name = "Kitt",
        from = "zadethor", to = "Brightmane", at = NOW, tolerance = addon.GuildLog.LIVE_TOLERANCE,
        source = addon.GuildLog.SOURCE_LIVE }

    local added = log:RecordBatch({ event })
    test.assertEqual(1, added)
    -- Another change to the same player soon after is its own entry.
    added = log:RecordBatch({ { type = "discord", character = "kitt-area52", from = "Brightmane", to = "Bright2",
        at = NOW + 60, tolerance = addon.GuildLog.LIVE_TOLERANCE, source = addon.GuildLog.SOURCE_LIVE } })
    test.assertEqual(1, added)
    test.assertEqual(0, (log:RecordBatch({ event })), "the same change read again is stored once")

    local entry = log:Entries()[2]
    local card = addon.GuildLog.CardFor(entry, "toolbox-area52", NOW)
    local back = addon.GuildLog.EntryOf(card)
    test.assertEqual("zadethor", back.from)
    test.assertEqual("Brightmane", back.to)
    test.assertEqual("Discord ID changed", addon.GuildLog.Describe(back))

    local segments = addon.GuildLogView.Sentence(back, function(key)
        return key == "kitt-area52" and { name = "Kitt", playerId = 1 } or nil
    end)
    local words = {}
    local index
    for index = 1, #segments do
        table.insert(words, segments[index].text)
    end
    test.assertEqual("Kitt's Discord ID was changed by the Discord bridge from zadethor to Brightmane",
        table.concat(words))
end)

test.test("a Discord ID changed back to an earlier name is its own entry", function()
    local addon = test.newAddon("Core/GuildLog.lua", "Core/SettingCards.lua", "Core/GuildLogView.lua")
    local log = addon.GuildLog.Create({})
    local function change(from, to, at)
        return { type = addon.GuildLog.DISCORD, character = "kitt-area52", from = from, to = to, at = at,
            tolerance = addon.GuildLog.LIVE_TOLERANCE, source = addon.GuildLog.SOURCE_LIVE }
    end

    test.assertEqual(1, (log:RecordBatch({ change("zadethor", "Brightmane", NOW) })))
    test.assertEqual(1, (log:RecordBatch({ change("Brightmane", "Bright2", NOW + 60) })))
    test.assertEqual(1, (log:RecordBatch({ change("Bright2", "Brightmane", NOW + 120) })), "back to Brightmane")
    test.assertEqual(3, #log:Entries())
    -- Another officer's add-on recording the first change: the same entry.
    test.assertEqual(0, (log:RecordBatch({ change("zadethor", "Brightmane", NOW + 5) })))
end)

test.test("a Discord ID change back, read before the change between, is still its own entry", function()
    local addon = test.newAddon("Core/GuildLog.lua", "Core/SettingCards.lua", "Core/GuildLogView.lua")
    local log = addon.GuildLog.Create({})
    local function change(from, to, at)
        return { type = addon.GuildLog.DISCORD, character = "kitt-area52", from = from, to = to, at = at,
            tolerance = addon.GuildLog.LIVE_TOLERANCE, source = addon.GuildLog.SOURCE_LIVE }
    end

    test.assertEqual(1, (log:RecordBatch({ change("zadethor", "Brightmane", NOW) })))
    test.assertEqual(1, (log:RecordBatch({ change("Bright2", "Brightmane", NOW + 120) })), "arrived early")
    test.assertEqual(1, (log:RecordBatch({ change("Brightmane", "Bright2", NOW + 60) })))
    test.assertEqual(3, #log:Entries())
end)

test.test("an alt the Discord bridge linked reads as a sentence", function()
    local addon = test.newAddon("Core/GuildLog.lua", "Core/SettingCards.lua", "Core/GuildLogView.lua")
    local entry = { type = addon.GuildLog.DISCORD_LINK, character = "zelbank", actor = "zel", to = "Zelwindran",
        at = NOW, tolerance = addon.GuildLog.LIVE_TOLERANCE, source = addon.GuildLog.SOURCE_LIVE }
    local back = addon.GuildLog.EntryOf(addon.GuildLog.CardFor(entry, "toolbox-area52", NOW))
    test.assertEqual("Zelwindran", back.to)
    test.assertEqual("Linked by the Discord bridge", addon.GuildLog.Describe(back))

    local segments = addon.GuildLogView.Sentence(back, function(key)
        return { name = key == "zel" and "Zel" or "Zelbank", playerId = 1 }
    end)
    local words = {}
    local index
    for index = 1, #segments do
        table.insert(words, segments[index].text)
    end
    test.assertEqual("Bridge: Zelbank linked to Zel (same Battle.net as Zelwindran)", table.concat(words))
end)

-- Compaction ----------------------------------------------------------------------

local function compactLoad()
    return test.newAddon("Core/GuildLog.lua", "Core/SettingCards.lua", "Core/CardStore.lua", "Core/CardRules.lua",
        "Core/PerfCounters.lua")
end

-- One event's records, as add-ons before v1.3.1 shared them: the first
-- read's card, copies from later reads, one copy holding a fact the first
-- lacks, and a live sighting without the actor.
local function promotionCards(GuildLog)
    local q = math.floor(NOW / HOUR) * HOUR - 3 * DAY
    local function entry(fields)
        local record = { type = "promote", character = "bolt", actor = "toolbox", toRank = 2, fromRank = 3,
            rankName = "Veteran", name = "Bolt", tolerance = 2 * HOUR, source = "log", at = q }
        local field, value
        -- `false` leaves the field out.
        for field, value in pairs(fields) do
            if value == false then
                record[field] = nil
            else
                record[field] = value
            end
        end
        return record
    end
    local function card(fields, author)
        return GuildLog.CardFor(entry(fields), author or "toolbox", NOW)
    end
    return {
        kept = card({}),
        copy = card({ at = q + HOUR }, "boss"),
        lesser = card({ at = q + HOUR + 1800, rankName = false, name = false }),
        richer = card({ at = q + 1800, actorName = "Toolbox" }, "boss"),
        live = card({ at = q + 600, source = "live", actor = false, fromRank = false, toRank = false,
            rankName = false }),
        other = GuildLog.CardFor({ type = "join", character = "nail", at = q, tolerance = 2 * HOUR, source = "log" },
            "toolbox", NOW),
        later = card({ at = q + 2 * DAY }),
    }
end

-- Every entry `log` holds, field by field.
local function logText(log)
    local lines = {}
    local entries = log:Entries()
    local index
    for index = 1, #entries do
        local fields = {}
        local field, value
        for field, value in pairs(entries[index]) do
            table.insert(fields, field .. "=" .. tostring(value))
        end
        table.sort(fields)
        table.insert(lines, table.concat(fields, ","))
    end
    table.sort(lines)
    return table.concat(lines, "\n")
end

-- The log an officer's add-on builds from `cards`, one heard at a time.
local function logFrom(GuildLog, cards)
    local log = GuildLog.Create({})
    local index
    for index = 1, #cards do
        log:Merge({ GuildLog.EntryOf(cards[index]) })
    end
    return log
end

local function heldSubjects(store)
    local subjects = {}
    store:Each("logentry", function(card)
        table.insert(subjects, card.s)
    end)
    table.sort(subjects)
    return table.concat(subjects, " ")
end

test.test("compaction keeps the better-time card and every card holding a fact, and drops only bare copies", function()
    local addon = compactLoad()
    local GuildLog = addon.GuildLog
    local cards = promotionCards(GuildLog)
    local order = { cards.kept, cards.copy, cards.lesser, cards.richer, cards.live, cards.other, cards.later }
    local store = addon.CardStore.Create({})
    local index
    for index = 1, #order do
        test.assertTrue(store:Merge(order[index]))
    end
    local before = logText(logFrom(GuildLog, order))

    test.assertEqual(2, GuildLog.CompactAll(store))
    test.assertEqual(nil, store:Get("logentry", cards.copy.s), "a copy at a worse time")
    test.assertEqual(nil, store:Get("logentry", cards.lesser.s), "one holding less")
    test.assertTrue(store:Get("logentry", cards.kept.s) ~= nil, "the better time")
    test.assertTrue(store:Get("logentry", cards.richer.s) ~= nil, "a copy holding a fact the better one lacks")
    test.assertTrue(store:Get("logentry", cards.live.s) ~= nil, "the live sighting, without the actor")
    test.assertTrue(store:Get("logentry", cards.other.s) ~= nil, "another character's")
    test.assertTrue(store:Get("logentry", cards.later.s) ~= nil, "another promotion, days apart")
    test.assertEqual(2, addon.PerfCounters.Get("logCompacted"))

    -- The Guild Log built from what's left reads the same, field for field.
    local left = {}
    store:Each("logentry", function(card)
        table.insert(left, card)
    end)
    table.sort(left, function(a, b)
        return a.s < b.s
    end)
    test.assertEqual(before, logText(logFrom(GuildLog, left)))
    -- Compacting again drops nothing.
    test.assertEqual(0, GuildLog.CompactAll(store))
end)

test.test("every add-on compacts the same cards the same way, in whatever order they arrived", function()
    local addon = compactLoad()
    local GuildLog = addon.GuildLog
    local cards = promotionCards(GuildLog)
    local all = { cards.kept, cards.copy, cards.lesser, cards.richer, cards.live, cards.other, cards.later }
    local expected
    local seedNumber
    for seedNumber = 1, 20 do
        math.randomseed(seedNumber)
        local store = addon.CardStore.Create({})
        local order = {}
        local index
        for index = 1, #all do
            table.insert(order, math.random(#order + 1), all[index])
        end
        -- Compacted as each arrives, as an officer's add-on does.
        for index = 1, #order do
            if not GuildLog.Compacted(store, order[index]) then
                store:Merge(order[index])
                GuildLog.Compact(store, GuildLog.EntryOf(order[index]).character)
            end
        end
        local result = heldSubjects(store)
        expected = expected or result
        test.assertEqual(expected, result, "seed " .. seedNumber)
    end
end)

test.test("a dropped copy sent again is refused, and a card holding something new isn't", function()
    local addon = compactLoad()
    local GuildLog = addon.GuildLog
    local cards = promotionCards(GuildLog)
    local store = addon.CardStore.Create({})
    store:Merge(cards.kept)
    store:Merge(cards.copy)
    GuildLog.CompactAll(store)
    local rules = addon.CardRules.Create({
        isOfficer = function()
            return true
        end,
        now = function()
            return NOW
        end,
        compacted = function(card)
            return GuildLog.Compacted(store, card)
        end,
    })

    local ok, why = rules:Judge(cards.copy)
    test.assertFalse(ok)
    test.assertEqual(addon.CardRules.REFUSED_COMPACTED, why)
    test.assertTrue(rules:Judge(cards.richer), "holds the actor's name")
    test.assertTrue(rules:Judge(cards.later), "another event")
    test.assertTrue(rules:Judge(cards.kept), "the kept card itself")
end)

-- A join, a leave and a rejoin of Nail's, at `times`, read from the game log
-- (`source` "log", tolerance two hours) or seen live.
local function rejoinCards(GuildLog, source, times)
    local tolerance = source == "log" and 2 * HOUR or nil
    local function card(kind, at)
        return GuildLog.CardFor({ type = kind, character = "nail", name = "Nail", at = at, tolerance = tolerance,
            source = source }, "toolbox", NOW)
    end
    return { card("join", times[1]), card("leave", times[2]), card("join", times[3]) }
end

test.test("a rejoin with the leave between is never a copy of the join, read from the game log or live", function()
    local addon = compactLoad()
    local GuildLog = addon.GuildLog
    local q = math.floor(NOW / HOUR) * HOUR - 3 * DAY
    local cases = {
        log = rejoinCards(GuildLog, "log", { q + 2 * HOUR, q + 3 * HOUR, q + 4 * HOUR }),
        live = rejoinCards(GuildLog, "live", { NOW - 120, NOW - 60, NOW }),
    }
    local source, cards
    for source, cards in pairs(cases) do
        local store = addon.CardStore.Create({})
        local index
        for index = 1, #cards do
            test.assertFalse(GuildLog.Compacted(store, cards[index]), source .. " card " .. index)
            test.assertTrue(store:Merge(cards[index]))
        end
        test.assertEqual(0, GuildLog.CompactAll(store), source)
        test.assertEqual(3, #logFrom(GuildLog, cards):Entries(), source .. ": the log keeps all three")
    end
end)

test.test("a leave seen live keeps two joins read hours apart separate once its read is compacted away", function()
    local addon = compactLoad()
    local GuildLog = addon.GuildLog
    local q = math.floor(NOW / HOUR) * HOUR - 3 * DAY
    local function card(kind, at, source)
        return GuildLog.CardFor({ type = kind, character = "nail", name = "Nail", at = at, source = source,
            tolerance = source == "log" and 2 * HOUR or nil }, "toolbox", NOW)
    end
    local join, rejoin = card("join", q, "log"), card("join", q + 2 * HOUR, "log")
    local store = addon.CardStore.Create({})
    local index
    local cards = { join, card("leave", q + HOUR, "log"), rejoin, card("leave", q + HOUR + 60, "live") }
    for index = 1, #cards do
        test.assertTrue(store:Merge(cards[index]))
    end

    test.assertEqual(1, GuildLog.CompactAll(store), "the read leave goes, the live one holding it all")
    test.assertEqual(0, GuildLog.CompactAll(store), "the live leave still separates the joins")
    test.assertTrue(store:Get("logentry", join.s) ~= nil)
    test.assertTrue(store:Get("logentry", rejoin.s) ~= nil)
    test.assertFalse(GuildLog.Compacted(store, rejoin), "the rejoin sent again isn't a copy")

    -- A log holding the join and the live leave records a read rejoin as new.
    local log = GuildLog.Create({})
    log:RecordBatch({ GuildLog.EntryOf(join) })
    test.assertTrue(log:RecordLive(GuildLog.LEAVE, "nail", q + HOUR + 60))
    test.assertEqual(1, log:RecordBatch({ GuildLog.EntryOf(rejoin) }))
end)

test.test("two joins read two hours apart are two events, though the leave seen live is in the first one's hour", function()
    local addon = compactLoad()
    local GuildLog = addon.GuildLog
    local q = math.floor(NOW / HOUR) * HOUR - 3 * DAY
    local function card(kind, at, source)
        return GuildLog.CardFor({ type = kind, character = "nail", name = "Nail", at = at, source = source,
            tolerance = source == "log" and 2 * HOUR or nil }, "toolbox", NOW)
    end
    local join, rejoin = card("join", q, "log"), card("join", q + 2 * HOUR, "log")
    local store = addon.CardStore.Create({})
    local index
    local cards = { join, card("leave", q + HOUR, "log"), rejoin, card("leave", q + HOUR - 60, "live") }
    for index = 1, #cards do
        test.assertTrue(store:Merge(cards[index]))
    end

    test.assertEqual(1, GuildLog.CompactAll(store), "the read leave goes, the live one holding it all")
    test.assertEqual(0, GuildLog.CompactAll(store), "the joins stay two")
    test.assertTrue(store:Get("logentry", rejoin.s) ~= nil)
    test.assertFalse(GuildLog.Compacted(store, rejoin), "the rejoin sent again isn't a copy")

    local log = GuildLog.Create({})
    log:RecordBatch({ GuildLog.EntryOf(join) })
    test.assertTrue(log:RecordLive(GuildLog.LEAVE, "nail", q + HOUR - 60))
    test.assertEqual(1, log:RecordBatch({ GuildLog.EntryOf(rejoin) }), "a read rejoin is recorded as new")
end)

test.test("log entry cards merged in catch-up's order keep a rejoin, whatever order they were held in", function()
    local addon = test.newAddon("Core/GuildLog.lua", "Core/SettingCards.lua", "Core/CardStore.lua",
        "Core/CardRules.lua", "Core/PerfCounters.lua", "Core/CardDigest.lua", "Core/CardSync.lua")
    local GuildLog = addon.GuildLog
    local cards = rejoinCards(GuildLog, "live", { NOW - 120, NOW - 60, NOW })
    -- Every order the sender might list them in (catch-up lists by subject).
    local orders = { { 1, 2, 3 }, { 1, 3, 2 }, { 2, 1, 3 }, { 2, 3, 1 }, { 3, 1, 2 }, { 3, 2, 1 } }
    local index
    for index = 1, #orders do
        local listed = {}
        local at
        for at = 1, 3 do
            listed[at] = cards[orders[index][at]]
        end
        local store = addon.CardStore.Create({})
        local ordered = addon.CardSync.InMergeOrder(listed)
        for at = 1, #ordered do
            -- Judged, merged and compacted one by one, as an officer's add-on does.
            if not GuildLog.Compacted(store, ordered[at]) then
                store:Merge(ordered[at])
                GuildLog.Compact(store, "nail")
            end
        end
        test.assertEqual(3, #store:List({ "logentry" }), table.concat(orders[index], ","))
    end
end)

-- Catch-up's conversions -------------------------------------------------------

-- The kinds catch-up's conversions make cards of.
local CONVERTED_KINDS = { "logentry", "date", "rankreq", "tick", "setting", "welcomed" }

-- Every converted kind's cards in `cards` (a partition's saved cards), as
-- subject -> value per kind, packed to compare.
local function convertedValues(addon, cards)
    local values = {}
    local index
    for index = 1, #CONVERTED_KINDS do
        local kind = CONVERTED_KINDS[index]
        values[kind] = {}
        local subject, held
        for subject, held in pairs(cards[kind] or {}) do
            values[kind][subject] = held.v
        end
    end
    return addon.SettingCards.Pack(values)
end

-- How many cards catch-up's conversions make while `run` runs.
local function cardsMade(addon, run)
    local made = 0
    local modules = { addon.GuildLog, addon.MembershipDates, addon.RankRequirements, addon.PromotionChecks,
        addon.RecruitConfig, addon.GuildWelcome }
    local originals = {}
    local index
    for index = 1, #modules do
        originals[index] = modules[index].CardFor
        modules[index].CardFor = function(...)
            made = made + 1
            return originals[index](...)
        end
    end
    run()
    for index = 1, #modules do
        modules[index].CardFor = originals[index]
    end
    return made
end

for profileIndex = 1, #fixtures.PROFILES do
    local profile = fixtures.PROFILES[profileIndex]

    test.test(profile .. " catch-up converts an officer's older data once, and again only what changed", function()
        local world, addon = loggedIn(profile, { setup = function(world)
            world.guildEvents = {
                { "promote", "Boss", "Bolt", "Member", 0, 0, 2, 3 },
                { "join", "Bolt", nil, nil, 0, 0, 3, 3 },
            }
        end })
        fixtures.fire(world, "GUILD_EVENT_LOG_UPDATE")
        fixtures.runTimers(world)
        local guild, partition = addon.rosterController:QuietContext()
        local selfKey = addon.rosterController:SelfKey()
        local cards = partition:GetCards()
        local prepare = addon.cardSync.prepare
        prepare()
        local held = convertedValues(addon, cards)
        test.assertTrue(next(cards.logentry or {}) ~= nil, "the log is held as cards")
        test.assertTrue(next(cards.date or {}) ~= nil, "so are its dates")

        -- Nothing changed: nothing is made, and nothing changes.
        test.assertEqual(0, cardsMade(addon, prepare))
        test.assertEqual(0, cardsMade(addon, addon.cardSync.onCaughtUp))
        test.assertEqual(held, convertedValues(addon, cards))

        -- Each source changed (as older data would be, with no card of its
        -- own): converted on the next run.
        local function isOfficer()
            return true
        end
        local entry = { type = "join", character = "anvil-area52", name = "Anvil", at = world.time,
            tolerance = addon.GuildLog.LIVE_TOLERANCE, source = addon.GuildLog.SOURCE_LIVE }
        addon.GuildLog.Create(storedLog(addon)):Merge({ entry })
        addon.RankRequirements.Create(partition:GetRankRequirements(guild.name), { isOfficer = isOfficer })
            :Add(3, "Read the rules", "check", "Veteran", selfKey, world.time)
        addon.RecruitConfig.Create(partition:GetRecruitConfig(), { isOfficer = isOfficer })
            :Set("guildAd", "Knights of Camelot are recruiting", world.time, selfKey)
        local dates = addon.MembershipDates.Create(partition:GetMembershipDates(), { isOfficer = isOfficer })
        local fact = dates:Facts()[1]
        local moved = {}
        local field, value
        for field, value in pairs(fact) do
            moved[field] = value
        end
        moved.character = "anvil-area52"
        dates:Apply(moved)
        test.assertTrue(cardsMade(addon, prepare) > 0)
        test.assertTrue(cards.logentry[addon.GuildLog.SubjectFor(entry)] ~= nil, "the new log entry")
        test.assertTrue(next(cards.rankreq or {}) ~= nil, "the requirement")
        test.assertTrue((cards.setting or {})["recruit:guildAd"] ~= nil, "the setting")
        test.assertTrue(cards.date[addon.MembershipDates.CardFor(moved).s] ~= nil, "the date")
        test.assertEqual(0, cardsMade(addon, prepare), "and only once")
        -- A welcome alone, too.
        local member
        partition:EachCharacter(function(key)
            member = member or key
        end)
        test.assertTrue(addon.guildWelcome:MarkWelcomed(member, world.time, selfKey))
        prepare()
        test.assertTrue((cards.welcomed or {})[member] ~= nil, "the welcome")

        -- In a new session, with none of those cards held, the same cards
        -- are made again.
        held = convertedValues(addon, cards)
        local index
        for index = 1, #CONVERTED_KINDS do
            cards[CONVERTED_KINDS[index]] = nil
        end
        addon.promotions.converted = setmetatable({}, { __mode = "k" })
        prepare()
        test.assertEqual(held, convertedValues(addon, cards))
    end)
end
