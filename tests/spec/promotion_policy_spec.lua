local test = require("tests.test_helper")

-- The promotion rules engine's checks, judged through Evaluate and
-- ReadySet.
local NOW = 1790000000
local OFFICER = "toolbox-area52"
local RANKS = { "Guild Master", "Officer", "Veteran", "Member", "Initiate" }

local function isOfficer(key)
    return key == OFFICER
end

local function load()
    return test.newAddon(
        "Core/NameNormalizer.lua",
        "Core/NoteParser.lua",
        "Core/FellowshipStore.lua",
        "Core/CardStore.lua",
        "Core/MembershipDates.lua",
        "Core/RankRequirements.lua",
        "Core/PromotionChecks.lua",
        "Core/PromotionPolicy.lua"
    )
end

-- A guild whose characters (key -> rank) are all in the guild, with the
-- requirements and ticks stores.
local function newGuild(characters)
    local addon = load()
    local partition = addon.FellowshipStore.Create({ schemaVersion = 2, guilds = {} })
        :Partition({ name = "Knights of Camelot", realm = "Area 52" })
    local key, rank
    for key, rank in pairs(characters) do
        partition:RecordCharacter(key, { name = key, rankIndex = rank })
    end
    local requirements = addon.RankRequirements.Create({}, { isOfficer = isOfficer })
    local checks = addon.PromotionChecks.Create({}, {
        isOfficer = isOfficer,
        rankOf = function(character)
            local record = partition:GetCharacter(character)
            return record and partition:IsInGuild(character) and record.rank or nil
        end,
    })
    local dates = addon.MembershipDates.Create({}, { isOfficer = isOfficer })
    return { partition = partition, requirements = requirements, checks = checks, dates = dates, now = NOW,
        rankNames = RANKS }, addon
end

local function statusOf(inputs, addon, key, id)
    local row = addon.PromotionPolicy.Evaluate(inputs, key)
    local index
    for index = 1, #row.items do
        if row.items[index].id == id then
            return row.items[index], row
        end
    end
    return nil, row
end

local function discordCheck(inputs, rank)
    return inputs.requirements:SetAutomated(rank, "discord", true, nil, RANKS[rank + 1], OFFICER, NOW)[1]
end

test.test("the Discord check passes with a name on any of the player's characters", function()
    local inputs, addon = newGuild({ main = 5, alt = 4, solo = 4 })
    local item = discordCheck(inputs, 4)
    inputs.partition:JoinPlayerOf("alt", "main", "manual")
    inputs.partition:SetProfileText("main", "discord", "bolt#1234", NOW - 60, "main")

    local alt = statusOf(inputs, addon, "alt", item.id)
    test.assertTrue(alt.met, "the alt counts the name set on its main")
    test.assertTrue(alt.automated)
    test.assertEqual("bolt#1234", alt.detail)

    local solo = statusOf(inputs, addon, "solo", item.id)
    test.assertFalse(solo.met)
    test.assertEqual("not set", solo.detail)
    inputs.partition:SetProfileText("solo", "discord", "x", NOW, "solo")
    test.assertTrue(statusOf(inputs, addon, "solo", item.id).met, "any name counts, as soon as it's saved")
end)

test.test("the Discord check fails again when the name is cleared or blank", function()
    local inputs, addon = newGuild({ main = 4, alt = 4 })
    local item = discordCheck(inputs, 4)
    inputs.partition:JoinPlayerOf("alt", "main", "manual")
    inputs.partition:SetProfileText("main", "discord", "bolt", NOW - 60, "main")
    test.assertTrue(statusOf(inputs, addon, "main", item.id).met)

    inputs.partition:SetProfileText("alt", "discord", "", NOW, "alt")
    local cleared = statusOf(inputs, addon, "main", item.id)
    test.assertFalse(cleared.met, "the newest change clears it for the whole player")
    test.assertEqual("not set", cleared.detail)
    inputs.partition:SetProfileText("alt", "discord", "   ", NOW + 1, "alt")
    test.assertFalse(statusOf(inputs, addon, "main", item.id).met, "spaces aren't a name")
end)

test.test("an officer's override passes a failed Discord check, and it counts toward ready", function()
    local inputs, addon = newGuild({ quiet = 4, named = 4 })
    local item = discordCheck(inputs, 4)
    inputs.partition:SetProfileText("named", "discord", "named", NOW, "named")

    test.assertTrue(addon.PromotionPolicy.ReadySet(inputs).named, "met, so ready")
    test.assertEqual(nil, addon.PromotionPolicy.ReadySet(inputs).quiet)
    test.assertTrue(inputs.checks:Set("quiet", item, true, "On Discord already", OFFICER, NOW) ~= nil)
    local status, row = statusOf(inputs, addon, "quiet", item.id)
    test.assertTrue(status.met)
    test.assertTrue(status.overridden)
    test.assertEqual("not set", status.detail, "the detail still says what the data shows")
    test.assertTrue(row.ready)
    test.assertTrue(addon.PromotionPolicy.ReadySet(inputs).quiet)

    -- Turning the check off and on again starts it fresh, without the
    -- override.
    inputs.requirements:SetAutomated(4, "discord", false, nil, RANKS[5], OFFICER, NOW + 1)
    local again = inputs.requirements:SetAutomated(4, "discord", true, nil, RANKS[5], OFFICER, NOW + 2)[1]
    test.assertFalse(statusOf(inputs, addon, "quiet", again.id).met)
end)

-- Matching alts ----------------------------------------------------------------

-- A guild of players: each list's first character is the main, the rest
-- its alts (key -> rank, in `ranks`).
local function newPlayers(ranks, players)
    local inputs, addon = newGuild(ranks)
    local index
    for index = 1, #players do
        local others
        for others = 2, #players[index] do
            inputs.partition:JoinPlayerOf(players[index][others], players[index][1], "manual")
        end
    end
    return inputs, addon
end

test.test("an alt below its player's highest rank is matched to that rank", function()
    local inputs, addon = newPlayers({ main = 2, alt = 4, other = 3 }, { { "main", "alt" } })
    local Policy = addon.PromotionPolicy

    test.assertEqual(2, Policy.MatchTarget(inputs, "alt"))
    test.assertEqual(nil, Policy.MatchTarget(inputs, "main"), "the main is at the ceiling")
    test.assertEqual(nil, Policy.MatchTarget(inputs, "other"), "a player with one character")
    test.assertEqual(nil, Policy.MatchTarget(inputs, "nobody"))

    inputs.partition:RecordCharacter("alt", { rankIndex = 2 })
    test.assertEqual(nil, Policy.MatchTarget(inputs, "alt"), "the flag clears once the alt reaches the rank")
end)

test.test("the player's highest character is the one with the top rank, the main on a tie", function()
    -- The main's key sorts after its alts', so it wins a tie by being the
    -- main, not by its name.
    local inputs, addon = newPlayers({ zmain = 3, alt = 1, third = 4, solo = 2 }, { { "zmain", "alt", "third" } })
    local Policy = addon.PromotionPolicy
    local player = inputs.partition:GetCharacter("zmain").player

    local key, rank = Policy.HighestCharacter(inputs.partition, player)
    test.assertEqual("alt", key)
    test.assertEqual(1, rank)

    inputs.partition:RecordCharacter("zmain", { rankIndex = 1 })
    key = Policy.HighestCharacter(inputs.partition, player)
    test.assertEqual("zmain", key, "the main wins a tie")
    test.assertEqual(1, Policy.HighestRank(inputs.partition, player))
end)

test.test("an alt that outranks the main sets the target", function()
    local inputs, addon = newPlayers({ main = 4, alt = 1, third = 3 }, { { "main", "alt", "third" } })

    test.assertEqual(1, addon.PromotionPolicy.MatchTarget(inputs, "main"))
    test.assertEqual(1, addon.PromotionPolicy.MatchTarget(inputs, "third"))
    test.assertEqual(nil, addon.PromotionPolicy.MatchTarget(inputs, "alt"))
end)

test.test("the guild master's alts are matched to the rank below the guild master's", function()
    local inputs, addon = newPlayers({ boss = 0, bank = 1, alt = 3 }, { { "boss", "bank", "alt" } })

    test.assertEqual(1, addon.PromotionPolicy.MatchTarget(inputs, "alt"))
    test.assertEqual(nil, addon.PromotionPolicy.MatchTarget(inputs, "bank"), "already as high as alts go")
    test.assertEqual(nil, addon.PromotionPolicy.MatchTarget(inputs, "boss"))
end)

test.test("characters out of the guild neither set the target nor get one", function()
    local inputs, addon = newPlayers({ main = 1, alt = 3, low = 4 }, { { "main", "alt", "low" } })
    inputs.partition:MarkDeparted("main", NOW)

    test.assertEqual(3, addon.PromotionPolicy.MatchTarget(inputs, "low"), "the departed main doesn't count")
    test.assertEqual(nil, addon.PromotionPolicy.MatchTarget(inputs, "alt"))
    test.assertEqual(nil, addon.PromotionPolicy.MatchTarget(inputs, "main"))
end)

test.test("an alt whose rank has no requirements still gets a target", function()
    local inputs, addon = newPlayers({ main = 2, alt = 4 }, { { "main", "alt" } })
    inputs.requirements:Add(3, "Read the rules", "check", RANKS[4], OFFICER, NOW)

    test.assertEqual(nil, addon.PromotionPolicy.Evaluate(inputs, "alt"), "no checklist at the alt's rank")
    test.assertEqual(2, addon.PromotionPolicy.MatchTarget(inputs, "alt"))
end)

test.test("the match set holds every in-guild character with a target", function()
    local inputs, addon = newPlayers({ main = 2, alt = 4, alt2 = 2, boss = 0, bank = 3, solo = 4, gone = 4 },
        { { "main", "alt", "alt2", "gone" }, { "boss", "bank" } })
    inputs.partition:MarkDeparted("gone", NOW)

    local set = addon.PromotionPolicy.MatchSet(inputs)
    local keys = {}
    local key
    for key in pairs(set) do
        table.insert(keys, key)
    end
    table.sort(keys)
    test.assertEqual("alt,bank", table.concat(keys, ","))
    test.assertEqual(2, set.alt)
    test.assertEqual(1, set.bank)
end)

test.test("ranks with matching off are skipped for the next one that's on", function()
    local inputs, addon = newPlayers({ main = 1, alt = 4 }, { { "main", "alt" } })
    local Policy = addon.PromotionPolicy

    inputs.requirements:SetMatchesAlts(1, false, OFFICER, NOW)
    test.assertEqual(2, Policy.MatchTarget(inputs, "alt"), "Officer is off: Veteran is next")
    inputs.requirements:SetMatchesAlts(2, false, OFFICER, NOW)
    test.assertEqual(3, Policy.MatchTarget(inputs, "alt"))
    inputs.requirements:SetMatchesAlts(1, true, OFFICER, NOW + 1)
    test.assertEqual(1, Policy.MatchTarget(inputs, "alt"), "turned back on")
end)

test.test("no flag when every rank in range has matching off", function()
    local inputs, addon = newPlayers({ main = 2, alt = 4, alt2 = 3, other = 1, low = 4 },
        { { "main", "alt", "alt2" }, { "other", "low" } })
    inputs.requirements:SetMatchesAlts(2, false, OFFICER, NOW)
    inputs.requirements:SetMatchesAlts(3, false, OFFICER, NOW)

    test.assertEqual(nil, addon.PromotionPolicy.MatchTarget(inputs, "alt"))
    test.assertEqual(nil, addon.PromotionPolicy.MatchTarget(inputs, "alt2"))
    test.assertEqual(1, addon.PromotionPolicy.MatchTarget(inputs, "low"), "other players' ranks still count")

    local set = addon.PromotionPolicy.MatchSet(inputs)
    test.assertEqual(nil, set.alt)
    test.assertEqual(nil, set.alt2)
    test.assertEqual(1, set.low)
    test.assertEqual(nil, next(set, next(set)), "low is the only one")
end)

-- Time met ----------------------------------------------------------------------

local DAY = 24 * 60 * 60

local function timeItem(inputs, rank, kind, n)
    return inputs.requirements:SetAutomated(rank, kind, true, n, RANKS[rank + 1], OFFICER, NOW)[1]
end

local function manualItem(inputs, rank)
    return inputs.requirements:Add(rank, "Read the rules", "check", RANKS[rank + 1], OFFICER, NOW)[1]
end

test.test("time met needs every time item at the rank met, and leaves out the fully ready", function()
    local inputs, addon = newGuild({ due = 4, early = 4, halfway = 4, ready = 4 })
    timeItem(inputs, 4, "char-guild-days", 7)
    timeItem(inputs, 4, "rank-days", 14)
    local rules = manualItem(inputs, 4)
    local key
    for _, key in ipairs({ "due", "halfway", "ready" }) do
        inputs.dates:Offer(key, "joined", { time = NOW - 30 * DAY, source = "log" })
    end
    inputs.dates:Offer("early", "joined", { time = NOW - 2 * DAY, source = "log" })
    inputs.dates:Offer("due", "rankSince", { time = NOW - 20 * DAY, rank = 4, source = "log" })
    inputs.dates:Offer("early", "rankSince", { time = NOW - 20 * DAY, rank = 4, source = "log" })
    inputs.dates:Offer("halfway", "rankSince", { time = NOW - 3 * DAY, rank = 4, source = "log" })
    inputs.dates:Offer("ready", "rankSince", { time = NOW - 20 * DAY, rank = 4, source = "log" })
    inputs.checks:Set("ready", rules, true, nil, OFFICER, NOW)

    local due = addon.PromotionPolicy.TimeMetSet(inputs)
    test.assertTrue(due.due, "both time items met, the manual one not yet")
    test.assertEqual(nil, due.early, "days at rank met, days in guild not")
    test.assertEqual(nil, due.halfway, "days in guild met, days at rank not")
    test.assertEqual(nil, due.ready, "Ready replaces the timer")
    test.assertTrue(addon.PromotionPolicy.ReadySet(inputs).ready)
end)

test.test("time met counts before-tracking dates, player days and an officer's override", function()
    local inputs, addon = newGuild({ main = 5, alt = 4, veteran = 4, waived = 4, fresh = 4 })
    timeItem(inputs, 4, "player-guild-days", 30)
    manualItem(inputs, 4)
    inputs.partition:JoinPlayerOf("alt", "main", "manual")
    inputs.dates:Offer("main", "joined", { time = NOW - 40 * DAY, source = "log" })
    inputs.dates:Offer("alt", "joined", { time = NOW - DAY, source = "log" })
    inputs.dates:Offer("veteran", "joined", { time = NOW, source = "before-tracking" })
    inputs.dates:Offer("waived", "joined", { time = NOW - DAY, source = "log" })
    inputs.dates:Offer("fresh", "joined", { time = NOW - DAY, source = "log" })
    local item = inputs.requirements:ItemOfKind(4, "player-guild-days")
    inputs.checks:Set("waived", item, true, "Played with us for years", OFFICER, NOW)

    local due = addon.PromotionPolicy.TimeMetSet(inputs)
    test.assertTrue(due.alt, "the player's earliest join counts")
    test.assertTrue(due.veteran, "before tracking passes")
    test.assertTrue(due.waived, "the override counts, as it does for Ready")
    test.assertEqual(nil, due.fresh)
end)

test.test("days remaining per time item, and the most of them for the status", function()
    local inputs, addon = newGuild({ early = 4, guessed = 4, veteran = 4, unknown = 4, waived = 4, done = 4 })
    local joined = timeItem(inputs, 4, "char-guild-days", 7)
    local atRank = timeItem(inputs, 4, "rank-days", 14)
    local rules = manualItem(inputs, 4)
    inputs.dates:Offer("early", "joined", { time = NOW - 2 * DAY, source = "log" })
    inputs.dates:Offer("early", "rankSince", { time = NOW - 10 * DAY, rank = 4, source = "log" })
    inputs.dates:Offer("guessed", "joined", { time = NOW - 3 * DAY, source = "first-seen" })
    inputs.dates:Offer("veteran", "joined", { time = NOW, source = "before-tracking" })
    inputs.dates:Offer("veteran", "rankSince", { time = NOW - 20 * DAY, rank = 4, source = "log" })
    inputs.dates:Offer("waived", "joined", { time = NOW - DAY, source = "log" })
    inputs.dates:Offer("waived", "rankSince", { time = NOW - 20 * DAY, rank = 4, source = "log" })
    inputs.checks:Set("waived", joined, true, nil, OFFICER, NOW)
    inputs.dates:Offer("done", "joined", { time = NOW - 30 * DAY, source = "log" })
    inputs.dates:Offer("done", "rankSince", { time = NOW - 30 * DAY, rank = 4, source = "log" })

    local item, status = statusOf(inputs, addon, "early", joined.id)
    test.assertEqual(5, item.remaining)
    test.assertEqual(4, (statusOf(inputs, addon, "early", atRank.id)).remaining)
    test.assertEqual(nil, (statusOf(inputs, addon, "early", rules.id)).remaining, "not a time item")
    test.assertEqual(5, status.remaining, "the last time item still open")

    -- An approximate date counts from that date; an unknown one says nothing.
    item, status = statusOf(inputs, addon, "guessed", joined.id)
    test.assertEqual(4, item.remaining)
    test.assertEqual(nil, status.remaining, "the unknown rank date may hold it longer: no countdown")
    test.assertEqual(nil, (statusOf(inputs, addon, "guessed", atRank.id)).remaining)

    -- Before tracking, an override, and met all have none to go.
    test.assertEqual(nil, (select(2, statusOf(inputs, addon, "veteran", joined.id))).remaining)
    test.assertEqual(nil, (statusOf(inputs, addon, "waived", joined.id)).remaining)
    test.assertEqual(nil, (select(2, statusOf(inputs, addon, "waived", joined.id))).remaining)
    test.assertEqual(nil, (select(2, statusOf(inputs, addon, "done", joined.id))).remaining)
    test.assertEqual(nil, (select(2, statusOf(inputs, addon, "unknown", joined.id))).remaining)
end)

test.test("time met ignores other kinds, and a rank with no time item never shows it", function()
    local inputs, addon = newGuild({ timed = 4, untimed = 3 })
    timeItem(inputs, 4, "char-guild-days", 7)
    timeItem(inputs, 4, "level", 60)
    timeItem(inputs, 4, "discord")
    timeItem(inputs, 4, "addon")
    manualItem(inputs, 4)
    timeItem(inputs, 3, "level", 60)
    manualItem(inputs, 3)
    inputs.dates:Offer("timed", "joined", { time = NOW - 10 * DAY, source = "log" })
    inputs.dates:Offer("untimed", "joined", { time = NOW - 10 * DAY, source = "log" })

    local due = addon.PromotionPolicy.TimeMetSet(inputs)
    test.assertTrue(due.timed, "level, Discord, add-on and manual items don't count")
    test.assertEqual(nil, due.untimed, "no time item at the rank")
end)

test.test("time met leaves out snoozed characters until the snooze ends, and Ready ignores snoozes", function()
    local inputs, addon = newGuild({ snoozed = 4, done = 4, other = 4 })
    timeItem(inputs, 4, "char-guild-days", 7)
    local rules = manualItem(inputs, 4)
    local key
    for _, key in ipairs({ "snoozed", "done", "other" }) do
        inputs.dates:Offer(key, "joined", { time = NOW - 30 * DAY, source = "log" })
        inputs.checks:Snooze(key, 4, NOW + 7 * DAY, OFFICER, NOW)
    end
    inputs.checks:Set("done", rules, true, nil, OFFICER, NOW)

    local due = addon.PromotionPolicy.TimeMetSet(inputs)
    test.assertEqual(nil, due.snoozed, "snoozed: no timer")
    test.assertTrue(addon.PromotionPolicy.ReadySet(inputs).done, "a snoozed character who meets everything is Ready")
    test.assertEqual(nil, addon.PromotionPolicy.ReadySet(inputs).snoozed)

    inputs.now = NOW + 7 * DAY
    due = addon.PromotionPolicy.TimeMetSet(inputs)
    test.assertTrue(due.snoozed, "the timer comes back when the snooze ends")
    test.assertTrue(due.other)
    test.assertEqual(nil, due.done, "Ready still replaces the timer")
end)

test.test("linked guilds: a player is judged on their highest character in the guild being worked on", function()
    -- The main is an officer (rank 1) in another linked guild; here the
    -- player's characters are rank 3 and 4.
    local inputs, addon = newPlayers({ main = 1, alt = 3, low = 4 }, { { "main", "alt", "low" } })
    local Policy = addon.PromotionPolicy
    local partition = inputs.partition
    partition:RecordCharacter("main", { name = "main", rankIndex = 1, guild = "Iron Vanguard" })
    local player = partition:GetCharacter("main").player

    test.assertEqual(1, Policy.HighestRank(partition, player), "across every guild, ranks would be mixed")
    inputs.partition = partition:ForGuild("Knights of Camelot")
    local key, rank = Policy.HighestCharacter(inputs.partition, player)
    test.assertEqual("alt", key)
    test.assertEqual(3, rank)
    test.assertEqual(3, Policy.MatchTarget(inputs, "low"), "matched to this guild's highest, not the other's")
    test.assertEqual(nil, Policy.MatchTarget(inputs, "main"), "not this guild's to promote")

    inputs.partition = partition:ForGuild("Iron Vanguard")
    key, rank = Policy.HighestCharacter(inputs.partition, player)
    test.assertEqual("main", key)
    test.assertEqual(1, rank)
end)

test.test("linked guilds: at least rank X in guild G is judged on the player's highest character in G", function()
    -- Here (Knights of Camelot) the player has main and alt; in Iron
    -- Vanguard, their bank alt.
    local inputs, addon = newPlayers({ main = 3, alt = 4, bank = 2, solo = 3 }, { { "main", "alt", "bank" } })
    local Policy = addon.PromotionPolicy
    local partition = inputs.partition
    partition:RecordCharacter("bank", { name = "bank", rankIndex = 2, guild = "Iron Vanguard" })
    local names = { ["Iron Vanguard"] = { "Warlord", "Captain", "Disciple", "Recruit" } }
    inputs.rankNamesIn = function(guild)
        return names[guild] or {}
    end
    inputs.partition = partition:ForGuild("Knights of Camelot")
    local item = { id = "g", kind = "guild-rank", n = 2, inGuild = "Iron Vanguard", label = "Disciple in Iron Vanguard" }
    local judge = Policy.STATUS["guild-rank"]

    local met, detail = judge(inputs, "main", item, partition:GetCharacter("main"))
    test.assertTrue(met)
    test.assertEqual("Disciple in Iron Vanguard", detail)

    item.n = 1
    met, detail = judge(inputs, "main", item, partition:GetCharacter("main"))
    test.assertFalse(met, "Disciple is below Captain")
    test.assertEqual("Disciple in Iron Vanguard (needs Captain)", detail)

    met, detail = judge(inputs, "solo", item, partition:GetCharacter("solo"))
    test.assertFalse(met)
    test.assertEqual("no character in Iron Vanguard", detail)

    -- A guild whose rank list isn't known yet: still judged, by number.
    names["Iron Vanguard"] = nil
    item.n = 2
    met, detail = judge(inputs, "main", item, partition:GetCharacter("main"))
    test.assertTrue(met)
    test.assertEqual("Rank 2 in Iron Vanguard", detail)
end)

test.test("manual flag: true for a checkbox or a checkbox with a note, false for every automatic kind", function()
    local inputs, addon = newGuild({ plain = 4, noted = 3, auto = 2, empty = 1 })
    manualItem(inputs, 4)
    inputs.requirements:Add(3, "Interview", "check-note", RANKS[4], OFFICER, NOW)
    local kind
    for _, kind in ipairs({ "char-guild-days", "player-guild-days", "rank-days", "level", "discord",
        "discord-verified", "addon" }) do
        timeItem(inputs, 2, kind, 5)
    end

    test.assertTrue(addon.PromotionPolicy.Summarize(inputs, "plain").manual)
    test.assertTrue(addon.PromotionPolicy.Evaluate(inputs, "plain").manual)
    test.assertTrue(addon.PromotionPolicy.Summarize(inputs, "noted").manual)
    test.assertFalse(addon.PromotionPolicy.Summarize(inputs, "auto").manual)
    test.assertFalse(addon.PromotionPolicy.Evaluate(inputs, "auto").manual)
    -- A rank with no items has no status at all.
    test.assertEqual(nil, addon.PromotionPolicy.Summarize(inputs, "empty"))
end)

test.test("time met leaves out ranks with only automatic items, which go straight to Ready", function()
    local inputs, addon = newGuild({ waiting = 4, done = 4, mixed = 3 })
    timeItem(inputs, 4, "char-guild-days", 7)
    timeItem(inputs, 4, "discord")
    timeItem(inputs, 3, "char-guild-days", 7)
    timeItem(inputs, 3, "level", 60)
    manualItem(inputs, 3)
    inputs.dates:Offer("waiting", "joined", { time = NOW - 30 * DAY, source = "log" })
    inputs.dates:Offer("done", "joined", { time = NOW - 30 * DAY, source = "log" })
    inputs.dates:Offer("mixed", "joined", { time = NOW - 30 * DAY, source = "log" })
    inputs.partition:SetProfileText("done", "discord", "done#1234", NOW - 60, "done")

    local due = addon.PromotionPolicy.TimeMetSet(inputs)
    test.assertEqual(nil, due.waiting, "time met, Discord not, and nothing for an officer to check")
    test.assertEqual(nil, due.done, "every item met: Ready, not Due")
    test.assertTrue(addon.PromotionPolicy.ReadySet(inputs).done)
    test.assertTrue(due.mixed, "a rank with a manual item behaves as before")
end)

test.test("overriding a failed automatic item doesn't make a rank manual", function()
    local inputs, addon = newGuild({ solo = 4 })
    local discord = timeItem(inputs, 4, "discord")
    timeItem(inputs, 4, "char-guild-days", 7)
    inputs.dates:Offer("solo", "joined", { time = NOW - 30 * DAY, source = "log" })
    inputs.checks:Set("solo", discord, true, "Verified in person", OFFICER, NOW)

    test.assertFalse(addon.PromotionPolicy.Summarize(inputs, "solo").manual)
    test.assertEqual(nil, addon.PromotionPolicy.TimeMetSet(inputs).solo)
    test.assertTrue(addon.PromotionPolicy.ReadySet(inputs).solo, "the override still meets the item")
end)

test.test("a snoozed player on a manual rank is still left out of time met", function()
    local inputs, addon = newGuild({ held = 4 })
    timeItem(inputs, 4, "char-guild-days", 7)
    manualItem(inputs, 4)
    inputs.dates:Offer("held", "joined", { time = NOW - 30 * DAY, source = "log" })
    test.assertTrue(addon.PromotionPolicy.TimeMetSet(inputs).held)
    inputs.checks:Snooze("held", 4, NOW + 3 * DAY, OFFICER, NOW)
    test.assertEqual(nil, addon.PromotionPolicy.TimeMetSet(inputs).held)
end)
