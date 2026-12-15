local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")
local fakeFrames = require("tests.fake_frames")

-- Officers' ticks on promotion checklists, and the rules engine that turns
-- requirements and ticks into each character's progress.
local NOW = 1790000000
local OFFICER = "toolbox-area52"
local OTHER_OFFICER = "gm-area52"
local MEMBER = "hammer-area52"
local RANKS = { "Guild Master", "Officer", "Veteran", "Member", "Initiate" }

local function isOfficer(key)
    return key == OFFICER or key == OTHER_OFFICER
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
        "Core/PromotionPolicy.lua",
        "Core/PromotionsViewModel.lua"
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
    local inputs = { partition = partition, requirements = requirements, checks = checks, dates = dates, now = NOW,
        rankNames = RANKS }
    return inputs, addon
end

local function addItem(inputs, rank, label, kind, n)
    local records = inputs.requirements:Add(rank, label, kind or "check", RANKS[rank + 1], OFFICER, NOW, n)
    return records[1]
end

local DAY = 24 * 60 * 60

-- Ticks -------------------------------------------------------------------------

test.test("an officer ticks and unticks a character's item, and a needs-a-note item needs its note", function()
    local inputs = newGuild({ bolt = 4 })
    local plain = addItem(inputs, 4, "Read the rules")
    local noted = addItem(inputs, 4, "Attend an event", "check-note")
    local checks = inputs.checks

    test.assertTrue(checks:Set("bolt", plain, true, nil, OFFICER, NOW) ~= nil)
    test.assertTrue(checks:IsTicked("bolt", plain.id))
    test.assertTrue(checks:Set("bolt", plain, false, nil, OFFICER, NOW) ~= nil)
    test.assertFalse(checks:IsTicked("bolt", plain.id))
    test.assertEqual(NOW + 1, checks:Record("bolt", plain.id).at, "an untick in the same second still wins")

    local records, reason = checks:Set("bolt", noted, true, "  ", OFFICER, NOW)
    test.assertEqual(nil, records)
    test.assertEqual("this item needs a note", reason)
    test.assertEqual(nil, (checks:Set("bolt", noted, true, string.rep("x", 101), OFFICER, NOW)))
    test.assertTrue(checks:Set("bolt", noted, true, "Raid night, Oct 3", OFFICER, NOW) ~= nil)
    test.assertEqual("Raid night, Oct 3", checks:Record("bolt", noted.id).note)
    test.assertEqual(OFFICER, checks:Record("bolt", noted.id).by)
end)

test.test("only officers' ticks are accepted, and the newest wins", function()
    local inputs = newGuild({ bolt = 4 })
    local item = addItem(inputs, 4, "Read the rules")
    local checks = inputs.checks

    local _, reason = checks:Set("bolt", item, true, nil, MEMBER, NOW)
    test.assertEqual("only officers can tick promotion requirements", reason)
    local function record(ticked, at, by)
        return { t = "tick", character = "bolt", rank = 4, item = item.id, ticked = ticked, at = at, by = by }
    end
    test.assertFalse(checks:Apply(record(true, NOW, MEMBER)))
    test.assertTrue(checks:Apply(record(true, NOW + 5, OFFICER)))
    test.assertFalse(checks:Apply(record(false, NOW + 2, OTHER_OFFICER)), "older")
    test.assertTrue(checks:IsTicked("bolt", item.id))
    test.assertTrue(checks:Apply(record(false, NOW + 6, OTHER_OFFICER)))
    test.assertFalse(checks:IsTicked("bolt", item.id))
    test.assertFalse(checks:Apply("junk"))
end)

test.test("any rank change makes a character's ticks stale: ignored, pruned, and never sent", function()
    local inputs = newGuild({ bolt = 4, nail = 4 })
    local item = addItem(inputs, 4, "Read the rules")
    local checks = inputs.checks
    checks:Set("bolt", item, true, nil, OFFICER, NOW)
    checks:Set("nail", item, true, nil, OFFICER, NOW)
    test.assertEqual(2, #checks:Snapshot())

    -- Bolt is promoted (by the add-on or in the game's own UI).
    inputs.partition:RecordCharacter("bolt", { rankIndex = 3 })
    test.assertFalse(checks:IsTicked("bolt", item.id))
    test.assertEqual(1, #checks:Snapshot())
    test.assertFalse(checks:Apply({ t = "tick", character = "bolt", rank = 4, item = item.id, ticked = true,
        at = NOW + 10, by = OFFICER }), "a tick for the old rank arriving late")
    test.assertEqual(1, checks:Prune())
    -- Demoted back: the old ticks don't come back.
    inputs.partition:RecordCharacter("bolt", { rankIndex = 4 })
    test.assertFalse(checks:IsTicked("bolt", item.id))
    test.assertTrue(checks:IsTicked("nail", item.id))
end)

test.test("demoted back to a rank, a character starts its checklist afresh, even where the move wasn't seen",
    function()
    local addon = load()
    local ranks = { bolt = 4, nail = 4 }
    local starts = {}
    local checks = addon.PromotionChecks.Create({}, {
        isOfficer = isOfficer,
        rankOf = function(key)
            return ranks[key]
        end,
        stintStart = function(key)
            return starts[key]
        end,
    })
    local item = { id = "rules", rank = 4, kind = "check" }
    checks:Set("bolt", item, true, nil, OFFICER, NOW)
    checks:Set("nail", item, true, nil, OFFICER, NOW)

    -- This add-on never saw Bolt promoted; the guild log says it was
    -- demoted back to rank 4 a day later, so its old tick is from before.
    starts.bolt = NOW + 24 * 3600
    test.assertFalse(checks:IsTicked("bolt", item.id))
    test.assertTrue(checks:IsTicked("nail", item.id))
    test.assertEqual(1, #checks:Snapshot(), "an old stint's tick is never sent")
    test.assertFalse(checks:Apply({ t = "tick", character = "bolt", rank = 4, item = "rules", ticked = true,
        at = NOW + 60, by = OTHER_OFFICER }), "nor taken from another add-on")
    test.assertEqual(1, checks:Prune())
    test.assertTrue(checks:Set("bolt", item, true, nil, OFFICER, NOW + 25 * 3600) ~= nil)
    test.assertTrue(checks:IsTicked("bolt", item.id), "a tick in the new stint counts")

    -- No sure start (a roster scan's date, or before tracking): only the
    -- rank decides.
    starts.nail = nil
    test.assertTrue(checks:IsTicked("nail", item.id))
end)

-- Snoozes -----------------------------------------------------------------------

-- A snooze record for `character`.
local function snoozeRecord(character, rank, untilTime, at, by)
    return { t = "snooze", character = character, rank = rank, untilTime = untilTime, at = at, by = by }
end

-- A PromotionChecks whose characters (key -> rank) the test sets.
local function snoozeChecks(ranks)
    local addon = load()
    local starts = {}
    local checks = addon.PromotionChecks.Create({}, {
        isOfficer = isOfficer,
        rankOf = function(key)
            return ranks[key]
        end,
        stintStart = function(key)
            return starts[key]
        end,
    })
    return checks, starts
end

test.test("an officer's Not ready snoozes a character, the newest snooze wins, and members are refused", function()
    local checks = snoozeChecks({ bolt = 4 })

    local records, reason = checks:Snooze("bolt", 4, NOW + 7 * DAY, MEMBER, NOW)
    test.assertEqual(nil, records)
    test.assertEqual("only officers can snooze a promotion check", reason)
    test.assertFalse(checks:Apply(snoozeRecord("bolt", 4, NOW + DAY, NOW, MEMBER)), "a member's record")
    test.assertEqual(nil, (checks:Snooze("bolt", 3, NOW + DAY, OFFICER, NOW)), "not its current rank")
    test.assertEqual(nil, (checks:Snooze("bolt", 4, NOW, OFFICER, NOW)), "it has to end later")

    records = checks:Snooze("bolt", 4, NOW + 7 * DAY, OFFICER, NOW)
    test.assertEqual("snooze", records[1].t)
    local snooze = checks:SnoozeOf("bolt")
    test.assertEqual(NOW + 7 * DAY, snooze.untilTime)
    test.assertEqual(OFFICER, snooze.by)
    test.assertTrue(checks:IsSnoozed("bolt", NOW))

    test.assertFalse(checks:Apply(snoozeRecord("bolt", 4, NOW + 90 * DAY, NOW - 5, OTHER_OFFICER)), "older")
    test.assertTrue(checks:Apply(snoozeRecord("bolt", 4, NOW + 3 * DAY, NOW + 5, OTHER_OFFICER)), "newer")
    test.assertEqual(NOW + 3 * DAY, checks:SnoozeOf("bolt").untilTime)
    test.assertEqual(OTHER_OFFICER, checks:SnoozeOf("bolt").by)
    test.assertEqual(nil, checks:SnoozeOf("nail"))
    test.assertFalse(checks:IsSnoozed("nail", NOW))
end)

test.test("a snooze lasts until its end time, not at it", function()
    local checks = snoozeChecks({ bolt = 4 })
    checks:Snooze("bolt", 4, NOW + DAY, OFFICER, NOW)

    test.assertTrue(checks:IsSnoozed("bolt", NOW + DAY - 1))
    test.assertFalse(checks:IsSnoozed("bolt", NOW + DAY))
    test.assertFalse(checks:IsSnoozed("bolt", NOW + DAY + 1))
    test.assertFalse(checks:IsSnoozed("bolt", nil), "no time, no snooze")
end)

test.test("a rank change or new stint makes a snooze stale: ignored, pruned, and never sent", function()
    local ranks = { bolt = 4, nail = 4, rivet = 4 }
    local checks, starts = snoozeChecks(ranks)
    checks:Snooze("bolt", 4, NOW + 7 * DAY, OFFICER, NOW)
    checks:Snooze("nail", 4, NOW + 7 * DAY, OFFICER, NOW)
    checks:Snooze("rivet", 4, NOW + DAY, OFFICER, NOW)
    test.assertEqual(3, #checks:Snapshot())

    -- Bolt is promoted; Nail was demoted back to its rank, unseen here.
    ranks.bolt = 3
    starts.nail = NOW + 60
    test.assertEqual(nil, checks:SnoozeOf("bolt"))
    test.assertFalse(checks:IsSnoozed("nail", NOW + 120))
    test.assertFalse(checks:Apply(snoozeRecord("bolt", 4, NOW + 7 * DAY, NOW + 10, OTHER_OFFICER)),
        "a snooze for the old rank arriving late")
    test.assertEqual(1, #checks:Snapshot(), "only Rivet's is sent")
    test.assertEqual(2, checks:Prune())
    ranks.bolt = 4
    test.assertEqual(nil, checks:SnoozeOf("bolt"), "demoted back: the old snooze doesn't come back")
end)

test.test("an ended snooze stops snoozing but is kept and sent, so an older one can't come back", function()
    local checks = snoozeChecks({ bolt = 4 })
    checks:Snooze("bolt", 4, NOW + 7 * DAY, OTHER_OFFICER, NOW)
    -- A newer, shorter snooze replaces it, and ends.
    test.assertTrue(checks:Apply(snoozeRecord("bolt", 4, NOW + DAY, NOW + 5, OFFICER)))
    test.assertFalse(checks:IsSnoozed("bolt", NOW + 2 * DAY))
    test.assertEqual(0, checks:Prune(), "an ended snooze isn't stale")
    test.assertEqual(1, #checks:Snapshot(), "and is still sent")

    -- An add-on that missed the newer one sends the older, still running.
    test.assertFalse(checks:Apply(snoozeRecord("bolt", 4, NOW + 7 * DAY, NOW, OTHER_OFFICER), true))
    test.assertFalse(checks:IsSnoozed("bolt", NOW + 2 * DAY), "the clock stays back")

    -- And one that missed it learns the newer stamp.
    local other = snoozeChecks({ bolt = 4 })
    other:Apply(snoozeRecord("bolt", 4, NOW + 7 * DAY, NOW, OTHER_OFFICER), true)
    test.assertTrue(other:Apply(checks:Snapshot()[1], true))
    test.assertFalse(other:IsSnoozed("bolt", NOW + 2 * DAY))
end)

test.test("snoozes travel with ticks in the snapshot", function()
    local checks = snoozeChecks({ bolt = 4 })
    local other = snoozeChecks({ bolt = 4 })
    checks:Set("bolt", { id = "rules", rank = 4, kind = "check" }, true, nil, OFFICER, NOW)
    other:Set("bolt", { id = "rules", rank = 4, kind = "check" }, true, nil, OFFICER, NOW)
    checks:Snooze("bolt", 4, NOW + 7 * DAY, OFFICER, NOW)

    local snapshot = checks:Snapshot()
    test.assertEqual(2, #snapshot)
    local index
    for index = 1, #snapshot do
        other:Apply(snapshot[index], true)
    end
    test.assertTrue(other:IsSnoozed("bolt", NOW))
end)

test.test("an add-on that doesn't know snoozes refuses just those records", function()
    local checks = snoozeChecks({ bolt = 4 })
    test.assertFalse(checks:Apply({ t = "nap", character = "bolt", rank = 4, at = NOW, by = OFFICER }, true))
    test.assertFalse(checks:Apply(snoozeRecord("bolt", 4, "soon", NOW, OFFICER), true), "a bad end time")
    test.assertTrue(checks:Apply({ t = "tick", character = "bolt", rank = 4, item = "rules", ticked = true,
        at = NOW, by = OFFICER }, true), "the next record still applies")
end)

-- The rules engine ----------------------------------------------------------------

local function itemOf(row, id)
    local index
    for index = 1, #row.items do
        if row.items[index].id == id then
            return row.items[index]
        end
    end
end

test.test("each character at a rank with requirements gets its next rank, progress, and ready", function()
    local inputs, addon = newGuild({ boss = 0, officer = 1, vet = 2, bolt = 4, nail = 4, rivet = 3 })
    local first = addItem(inputs, 4, "Read the rules")
    local second = addItem(inputs, 4, "Attend an event", "check-note")
    addItem(inputs, 0, "Nothing above the top")
    inputs.checks:Set("bolt", first, true, nil, OFFICER, NOW)
    inputs.checks:Set("bolt", second, true, "Raid", OFFICER, NOW)
    inputs.checks:Set("nail", first, true, nil, OFFICER, NOW)

    local bolt = addon.PromotionPolicy.Evaluate(inputs, "bolt")
    test.assertTrue(bolt.ready)
    test.assertEqual("Initiate", bolt.rankName)
    test.assertEqual("Member", bolt.nextRankName)
    test.assertEqual(2, bolt.met)
    local nail = addon.PromotionPolicy.Evaluate(inputs, "nail")
    test.assertEqual(1, nail.met)
    test.assertEqual(2, nail.total)
    test.assertFalse(nail.ready)
    local ready = addon.PromotionPolicy.ReadySet(inputs)
    test.assertTrue(ready.bolt)
    test.assertEqual(nil, ready.nail)
    test.assertEqual(nil, ready.boss, "the top rank is never ready")
    test.assertEqual(nil, addon.PromotionPolicy.Evaluate(inputs, "boss"))
    test.assertEqual(nil, addon.PromotionPolicy.Evaluate(inputs, "rivet"))
end)

test.test("a player has one rank-up profile, on its highest-ranked character", function()
    local inputs, addon = newGuild({ main = 4, alt = 3, twin = 4, solo = 4 })
    local rules = addItem(inputs, 4, "Read the rules")
    addItem(inputs, 3, "Attend an event")
    inputs.partition:JoinPlayerOf("alt", "main", "manual")
    inputs.partition:JoinPlayerOf("twin", "main", "manual")
    local policy = addon.PromotionPolicy

    test.assertEqual("alt", policy.ProfileOf(inputs.partition, "main"), "the alt outranks the main")
    test.assertEqual("alt", policy.ProfileOf(inputs.partition, "twin"))
    test.assertEqual("solo", policy.ProfileOf(inputs.partition, "solo"), "no player: its own")
    test.assertTrue(policy.Evaluate(inputs, "alt") ~= nil)
    test.assertEqual(nil, policy.Evaluate(inputs, "main"), "the others have no checklist of their own")
    test.assertEqual(nil, policy.Evaluate(inputs, "twin"))

    -- Ticking a follower's item doesn't make it Ready.
    inputs.checks:Set("main", rules, true, nil, OFFICER, NOW)
    test.assertEqual(nil, policy.ReadySet(inputs).main)

    -- On a tie, the main holds it; a character who left doesn't count.
    inputs.partition:MarkDeparted("alt", NOW)
    test.assertEqual("main", policy.ProfileOf(inputs.partition, "twin"))
    test.assertTrue(policy.ReadySet(inputs).main, "the main's ticks now count")
    test.assertEqual(nil, policy.Evaluate(inputs, "twin"))
end)

-- Automated items -------------------------------------------------------------------


test.test("character days in guild count from the join, with before tracking passing and first-seen approximate",
    function()
    local inputs, addon = newGuild({ bolt = 4, nail = 4, rivet = 4, screw = 4 })
    local item = addItem(inputs, 4, "", "char-guild-days", 7)
    test.assertEqual("In the guild 7 days", item.label, "a blank label says what the check is")
    inputs.dates:Offer("bolt", "joined", { time = NOW - 5 * DAY - 60, source = "log" })
    inputs.dates:Offer("nail", "joined", { time = NOW - 9 * DAY, source = "log" })
    inputs.dates:Offer("rivet", "joined", { time = NOW - 2 * DAY, source = "before-tracking" })

    local bolt = itemOf(addon.PromotionPolicy.Evaluate(inputs, "bolt"), item.id)
    test.assertFalse(bolt.met)
    test.assertTrue(bolt.automated)
    test.assertEqual("5 of 7 days", bolt.detail)
    local nail = itemOf(addon.PromotionPolicy.Evaluate(inputs, "nail"), item.id)
    test.assertTrue(nail.met)
    test.assertEqual("9 days (needs 7)", nail.detail)
    local rivet = itemOf(addon.PromotionPolicy.Evaluate(inputs, "rivet"), item.id)
    test.assertTrue(rivet.met)
    test.assertEqual("before tracking", rivet.detail)
    local screw = itemOf(addon.PromotionPolicy.Evaluate(inputs, "screw"), item.id)
    test.assertFalse(screw.met)
    test.assertEqual("join date unknown", screw.detail)
    inputs.dates:Offer("screw", "joined", { time = NOW - 3 * DAY, source = "first-seen" })
    test.assertEqual("3 of 7 days (approx.)", itemOf(addon.PromotionPolicy.Evaluate(inputs, "screw"), item.id).detail)
end)

test.test("player days in guild count from the earliest join among the player's characters still in the guild",
    function()
    local inputs, addon = newGuild({ main = 5, alt = 4, gone = 4 })
    local item = addItem(inputs, 4, "", "player-guild-days", 30)
    inputs.partition:JoinPlayerOf("alt", "main", "manual")
    inputs.partition:JoinPlayerOf("gone", "main", "manual")
    inputs.dates:Offer("alt", "joined", { time = NOW - 1 * DAY, source = "live" })
    inputs.dates:Offer("main", "joined", { time = NOW - 40 * DAY, source = "log" })
    inputs.dates:Offer("gone", "joined", { time = NOW - 400 * DAY, source = "log" })
    inputs.partition:MarkDeparted("gone", NOW)

    local alt = itemOf(addon.PromotionPolicy.Evaluate(inputs, "alt"), item.id)
    test.assertTrue(alt.met)
    test.assertEqual("40 days (needs 30)", alt.detail, "the main's join, not the departed character's")
    inputs.partition:MarkDeparted("main", NOW)
    alt = itemOf(addon.PromotionPolicy.Evaluate(inputs, "alt"), item.id)
    test.assertFalse(alt.met)
    test.assertEqual("1 of 30 days", alt.detail)
    inputs.dates:Offer("alt", "joined", { time = NOW - 1 * DAY, source = "before-tracking" })
    test.assertEqual("1 of 30 days", itemOf(addon.PromotionPolicy.Evaluate(inputs, "alt"), item.id).detail,
        "a before-tracking mark doesn't replace a real join")
end)

test.test("days at rank count only the record for the character's current rank", function()
    local inputs, addon = newGuild({ bolt = 4, nail = 4 })
    local item = addItem(inputs, 4, "", "rank-days", 14)
    inputs.dates:Offer("bolt", "rankSince", { time = NOW - 3 * DAY, rank = 4, source = "log" })
    inputs.dates:Offer("nail", "rankSince", { time = NOW - 30 * DAY, rank = 3, source = "log" })

    local bolt = itemOf(addon.PromotionPolicy.Evaluate(inputs, "bolt"), item.id)
    test.assertFalse(bolt.met)
    test.assertEqual("3 of 14 days", bolt.detail)
    local nail = itemOf(addon.PromotionPolicy.Evaluate(inputs, "nail"), item.id)
    test.assertFalse(nail.met, "a date for another rank doesn't count")
    test.assertEqual("rank date unknown", nail.detail)
    inputs.dates:Offer("nail", "rankSince", { time = NOW - 2 * DAY, rank = 4, source = "seen" })
    test.assertEqual("2 of 14 days (approx.)", itemOf(addon.PromotionPolicy.Evaluate(inputs, "nail"), item.id).detail)
    inputs.dates = addon.MembershipDates.Create({}, {})
    inputs.dates:Offer("bolt", "rankSince", { time = NOW, rank = 4, source = "before-tracking" })
    bolt = itemOf(addon.PromotionPolicy.Evaluate(inputs, "bolt"), item.id)
    test.assertTrue(bolt.met)
    test.assertEqual("before tracking", bolt.detail)
end)

test.test("a level item compares the character's level", function()
    local inputs, addon = newGuild({ bolt = 4, nail = 4, rivet = 4 })
    local item = addItem(inputs, 4, "", "level", 50)
    test.assertEqual("Level 50", item.label)
    inputs.partition:RecordCharacter("bolt", { level = 42 })
    inputs.partition:RecordCharacter("nail", { level = 60 })

    local bolt = itemOf(addon.PromotionPolicy.Evaluate(inputs, "bolt"), item.id)
    test.assertFalse(bolt.met)
    test.assertEqual("level 42 of 50", bolt.detail)
    test.assertEqual("level 60 (needs 50)", itemOf(addon.PromotionPolicy.Evaluate(inputs, "nail"), item.id).detail)
    test.assertEqual("level unknown", itemOf(addon.PromotionPolicy.Evaluate(inputs, "rivet"), item.id).detail)
end)

test.test("the add-on check passes when any of the player's characters was ever heard", function()
    local inputs, addon = newGuild({ main = 5, alt = 4, solo = 4, quiet = 4 })
    local records = inputs.requirements:Add(4, "", "addon", RANKS[5], OFFICER, NOW)
    local item = records[1]
    test.assertEqual(nil, item.n, "a yes or no check, with no number")
    test.assertEqual("Has the Guild Fellowship Addon", item.label)
    inputs.partition:JoinPlayerOf("alt", "main", "manual")
    inputs.dates:Heard("main", NOW - 3 * DAY - 60)
    inputs.dates:Heard("solo", NOW - 45 * DAY)

    local alt = itemOf(addon.PromotionPolicy.Evaluate(inputs, "alt"), item.id)
    test.assertTrue(alt.met, "the alt counts its main's add-on")
    test.assertEqual("seen 3 days ago", alt.detail)
    local solo = itemOf(addon.PromotionPolicy.Evaluate(inputs, "solo"), item.id)
    test.assertTrue(solo.met, "however long ago")
    test.assertEqual("seen 45 days ago", solo.detail)
    local quiet = itemOf(addon.PromotionPolicy.Evaluate(inputs, "quiet"), item.id)
    test.assertFalse(quiet.met)
    test.assertEqual("add-on not seen", quiet.detail)
    inputs.dates:Heard("quiet", NOW)
    test.assertEqual("seen today", itemOf(addon.PromotionPolicy.Evaluate(inputs, "quiet"), item.id).detail)
    inputs.dates:Heard("solo", NOW - DAY)
    test.assertEqual("seen 1 day ago", itemOf(addon.PromotionPolicy.Evaluate(inputs, "solo"), item.id).detail)
end)

-- The list at scale ------------------------------------------------------------------

test.test("a 1,000-character guild's ready flags are worked out within their time budget", function()
    local characters = {}
    local index
    for index = 1, 1000 do
        characters[string.format("char%04d", index)] = 2 + index % 3
    end
    local inputs, addon = newGuild(characters)
    local rank
    for rank = 2, 4 do
        local check = addItem(inputs, rank, "Read the rules")
        addItem(inputs, rank, "", "level", 1)
        local key
        for key in pairs(characters) do
            if characters[key] == rank and tonumber(string.sub(key, 5)) % 4 == 0 then
                inputs.checks:Set(key, check, true, nil, OFFICER, NOW)
            end
        end
    end
    for index = 1, 1000 do
        inputs.partition:RecordCharacter(string.format("char%04d", index), { level = 10 })
    end

    local started = os.clock()
    local ready = addon.PromotionPolicy.ReadySet(inputs)
    local elapsed = os.clock() - started
    local count = 0
    local key
    for key in pairs(ready) do
        count = count + 1
    end
    test.assertEqual(250, count, "every fourth character ticked its item")
    test.assertTrue(elapsed < 1, "took " .. elapsed .. " seconds")
end)

-- In the composed add-on -----------------------------------------------------------

local NAMES = {
    Forever = { "Tool Box", "Hammer Smith", "Bolt Nut" },
    Retail = { "Toolbox-Area52", "Hammer-Area52", "Bolt-Area52" },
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
            { name = names[3], class = "ROGUE", level = 12, rank = 4, rankName = "Initiate", online = false,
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

local function settle(channel, seconds)
    local step
    for step = 1, seconds do
        local index
        for index = 1, #channel.worlds do
            fixtures.runTimers(channel.worlds[index], 1)
        end
        fixtures.deliver(channel)
    end
end

-- The key of the character named `name` in `world`'s roster.
local function keyOf(world, name)
    local _, _, normalizer = world.addon.rosterController:QuietContext()
    return normalizer:Key(name)
end

-- The player panel's Rank tab (promotions.checklist) for the player of
-- the character named `name`, as rows and a header line: each requirement
-- { item, text (its detail), action ("Override" for a failed automated one
-- an officer can override) }, and { text ("Due · 0 of 1", with "Ready for
-- promotion" when it is, or "no requirements"), snooze ("can" for a Due
-- player an officer can snooze, "snoozed"), statusText, key }.
local function panelOf(world, name)
    local _, partition = world.addon.rosterController:QuietContext()
    local key = keyOf(world, name)
    local list = world.addon.promotions.checklist(partition:GetCharacter(key).player)
    if list == nil then
        return {}, nil, key
    end
    local rows, met = {}, 0
    local _, item
    for _, item in ipairs(list.items) do
        if item.state == "met" or item.state == "overridden" or item.state == "ticked" then
            met = met + 1
        end
        table.insert(rows, { item = item.id, text = item.detail,
            action = (list.editable and item.state == "missing") and "Override" or nil })
    end
    local header = { key = list.key, statusText = list.statusText }
    if list.status == "No requirements" then
        header.text = "no requirements"
    else
        header.text = list.statusText .. " · " .. met .. " of " .. #list.items
            .. (list.status == "Ready" and " · Ready for promotion" or "")
    end
    if list.editable and list.status == "Due" then
        header.snooze = "can"
    elseif list.editable and list.status == "Snoozed" then
        header.snooze = "snoozed"
    end
    return rows, header, key
end

-- The checklist row of item `id` in panel `rows`.
local function itemRowOf(rows, id)
    local index
    for index = 1, #rows do
        if rows[index].item == id and not rows[index].noteInput then
            return rows[index]
        end
    end
    return nil
end

-- The newest members' rank, the first Rank management's Requirements tab
-- lists.
local function newest(addon)
    return addon.promotions.rankList()[1].rank
end
for profileIndex = 1, #fixtures.PROFILES do
    local profile = fixtures.PROFILES[profileIndex]
    local names = NAMES[profile]

    test.test(profile .. " an officer ticks a checklist item with a note, and a member's add-on never gets it", function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        local hammer = login(profile, channel, names[2])
        settle(channel, 5)
        local rank = newest(tool.addon)
        local promotions = tool.addon.promotions

        local _, header = panelOf(tool, names[3])
        test.assertContains(header.text, "no requirements")
        test.assertTrue(promotions.add(rank, "Attend an event", true))
        local rows, bolt, boltKey = panelOf(tool, names[3])
        test.assertContains(bolt.text, "0 of 1")
        local item = itemRowOf(rows, promotions.editor(rank).items[1].id)
        local ok, reason = promotions.tick(boltKey, item.item, true, "")
        test.assertFalse(ok)
        test.assertEqual("this item needs a note", reason)
        test.assertTrue(promotions.tick(boltKey, item.item, true, "Raid night"))
        _, bolt = panelOf(tool, names[3])
        test.assertContains(bolt.text, "1 of 1")
        test.assertContains(bolt.text, "Ready for promotion")
        test.assertTrue(promotions.readyKeys()[boltKey])
        settle(channel, 5)

        -- Ticks are officers' eyes only.
        local _, memberPartition = hammer.addon.rosterController:QuietContext()
        test.assertEqual(nil, next(memberPartition:GetPromotionChecks().records), "no tick on a member's add-on")
        test.assertEqual(nil, next(hammer.addon.CardStore.Create(memberPartition:GetCards()).data.tick or {}))
        local refused, why = hammer.addon.promotions.tick(boltKey, item.item, false)
        test.assertFalse(refused)
        test.assertEqual("only officers can tick promotion requirements", why)

        -- Bolt is promoted in the game's own guild window: the next scan
        -- finds the new rank, and its ticks are gone.
        tool.guild.members[3].rank = 3
        tool.guild.members[3].rankName = "Member"
        tool.addon.rosterController:Rescan()
        fixtures.fire(tool, "GUILD_ROSTER_UPDATE")
        fixtures.runTimers(tool, 5)
        _, bolt = panelOf(tool, names[3])
        test.assertContains(bolt.text, "no requirements")
        local _, partition = tool.addon.rosterController:QuietContext()
        test.assertEqual(nil, next(partition:GetPromotionChecks().records or {}), "the stale ticks were pruned")
    end)

    test.test(profile .. " a logged demotion back to a rank resets the checklist, and a scan's date alone doesn't",
        function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        settle(channel, 5)
        local rank = newest(tool.addon)
        local promotions = tool.addon.promotions
        test.assertTrue(promotions.add(rank, "Read the rules", false))
        local boltKey = keyOf(tool, names[3])
        test.assertTrue(promotions.tick(boltKey, promotions.editor(rank).items[1].id, true))
        test.assertContains(select(2, panelOf(tool, names[3])).text, "1 of 1")

        local _, partition = tool.addon.rosterController:QuietContext()
        local dates = tool.addon.MembershipDates.Create(partition:GetMembershipDates())
        local toolKey = tool.addon.rosterController:SelfKey()
        local function rankSince(source, time)
            partition:GetMembershipDates().characters[boltKey].rankSince =
                { time = time, rank = 4, source = source, at = time, by = toolKey }
        end
        -- A roster scan only saw the rank by a later time: the tick stays.
        rankSince("seen", tool.time + 6 * 3600)
        test.assertContains(select(2, panelOf(tool, names[3])).text, "1 of 1")
        -- The guild log says Bolt came back to this rank after the tick:
        -- promoted, then demoted back.
        rankSince("log", tool.time + 6 * 3600)
        test.assertEqual(tool.time + 6 * 3600, dates:RankSince(boltKey, 4).time)
        test.assertContains(select(2, panelOf(tool, names[3])).text, "0 of 1")
        test.assertEqual(nil, promotions.readyKeys()[boltKey])
    end)

    test.test(profile .. " an officer adds a level item, overrides it for a low character, then lowers its level",
        function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        local hammer = login(profile, channel, names[2])
        settle(channel, 5)
        local rank = newest(tool.addon)
        local promotions = tool.addon.promotions

        local ok, reason = promotions.automated(rank, "level", true, "")
        test.assertFalse(ok)
        test.assertEqual("a level needs to be 1 to 100", reason)
        test.assertTrue(promotions.automated(rank, "level", true, "50"))
        local level = promotions.editor(rank).automated[4]
        test.assertTrue(level.enabled)
        test.assertEqual(50, level.n)
        local itemId = level.id
        local rows, bolt, boltKey = panelOf(tool, names[3])
        test.assertContains(bolt.text, "0 of 1")
        local item = itemRowOf(rows, itemId)
        test.assertContains(item.text, "level 12 of 50")
        test.assertEqual("Override", item.action)

        test.assertTrue(promotions.tick(boltKey, itemId, true, "Raid leader on another server"))
        settle(channel, 5)
        test.assertContains(select(2, panelOf(tool, names[3])).text, "1 of 1")
        local _, memberPartition = hammer.addon.rosterController:QuietContext()
        test.assertEqual(nil, next(memberPartition:GetPromotionChecks().records), "overrides are officers' only")

        test.assertTrue(promotions.tick(boltKey, itemId, false))
        test.assertContains(select(2, panelOf(tool, names[3])).text, "0 of 1")
        test.assertTrue(promotions.automated(rank, "level", true, "10"))
        test.assertEqual(10, promotions.editor(rank).automated[4].n)
        test.assertContains(select(2, panelOf(tool, names[3])).text, "1 of 1")
        settle(channel, 5)
        test.assertEqual(10, hammer.addon.promotions.editor(rank).automated[4].n)
    end)

    test.test(profile .. " /agf probe ready counts the ready and says whether the game's roster is followed",
        function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        local hammer = login(profile, channel, names[2])
        settle(channel, 5)
        local rank = newest(tool.addon)
        test.assertTrue(tool.addon.promotions.add(rank, "Read the rules", false))
        local boltKey = keyOf(tool, names[3])
        test.assertTrue(tool.addon.promotions.tick(boltKey, tool.addon.promotions.editor(rank).items[1].id, true))
        tool.messages = {}
        fixtures.slash(tool, "probe ready")
        local printed = table.concat(tool.messages, "\n")
        test.assertContains(printed, "Ready flag probe:")
        test.assertContains(printed, "Ready for promotion: 1")
        test.assertContains(printed, "Guild roster rows followed: no")
        hammer.messages = {}
        fixtures.slash(hammer, "probe ready")
        test.assertContains(table.concat(hammer.messages, "\n"), "Only officers")
    end)

    test.test(profile .. " Snooze puts a Due player off for the rank's length, and Ready still shows",
        function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        local hammer = login(profile, channel, names[2])
        settle(channel, 5)
        local rank = newest(tool.addon)
        local promotions = tool.addon.promotions
        test.assertTrue(promotions.add(rank, "Read the rules", false))
        test.assertTrue(promotions.automated(rank, "char-guild-days", true, "7"))
        test.assertTrue(promotions.snoozeDays(rank, "3"))
        local boltKey = keyOf(tool, names[3])
        local _, partition = tool.addon.rosterController:QuietContext()
        partition:GetMembershipDates().characters[boltKey].joined =
            { time = tool.time - 10 * DAY, source = "log", at = tool.time, by = tool.addon.rosterController:SelfKey() }
        local _, header = panelOf(tool, names[3])
        test.assertEqual("can", header.snooze)
        test.assertEqual(boltKey, header.key)

        local clicked = tool.time
        test.assertTrue(promotions.snooze(boltKey))
        _, header = panelOf(tool, names[3])
        test.assertEqual("snoozed", header.snooze)
        test.assertContains(header.statusText, "Snoozed until ")
        test.assertContains(header.statusText, " by ")

        -- A later change to the length doesn't move the snooze.
        test.assertTrue(promotions.snoozeDays(rank, "30"))
        settle(channel, 5)
        local _, memberPartition = hammer.addon.rosterController:QuietContext()
        test.assertEqual(nil, next(memberPartition:GetPromotionChecks().records), "snoozes are officers' only")
        local refused = hammer.addon.promotions.snooze(boltKey)
        test.assertFalse(refused, "members can't snooze")

        -- Ticking the missing item makes Bolt Ready, snooze or not.
        test.assertTrue(promotions.tick(boltKey, promotions.editor(rank).items[1].id, true))
        test.assertTrue(promotions.readyKeys()[boltKey])
        promotions.tick(boltKey, promotions.editor(rank).items[1].id, false)

        -- When the snooze ends, Bolt is Due again.
        tool.time = clicked + 3 * DAY
        _, header = panelOf(tool, names[3])
        test.assertEqual("can", header.snooze)
    end)

    test.test(profile .. " the add-on check passes for a member whose add-on was heard, and the officer shares it",
        function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        local hammer = login(profile, channel, names[2])
        -- Long enough for both add-ons' login sync to go out.
        settle(channel, 70)
        local rank = newest(tool.addon)
        local promotions = tool.addon.promotions

        rank = rank - 1
        test.assertTrue(promotions.automated(rank, "addon", true))
        test.assertTrue(promotions.editor(rank).automated[5].enabled)
        test.assertContains(select(2, panelOf(tool, names[2])).text, "1 of 1", "the officer heard Hammer's add-on")

        -- Bolt, at another rank, has never been heard.
        rank = rank + 1
        test.assertTrue(promotions.automated(rank, "addon", true))
        local rows = panelOf(tool, names[3])
        test.assertContains(itemRowOf(rows, promotions.editor(rank).automated[5].id).text, "add-on not seen")

        -- The officer's add-on shares what it heard a few minutes later.
        settle(channel, 310)
        local toolKey = tool.addon.rosterController:SelfKey()
        local hammerKey = hammer.addon.rosterController:SelfKey()
        local _, partition = hammer.addon.rosterController:QuietContext()
        local seen = partition:GetMembershipDates().characters[hammerKey].addonSeen
        test.assertEqual(toolKey, seen.by)
        test.assertContains(select(2, panelOf(hammer, names[2])).text, "1 of 1", "the member's own view agrees")
    end)

    test.test(profile .. " the Rank tab works promotions for officers, and a member sees only their own, read-only",
        function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        local hammer = login(profile, channel, names[2])
        settle(channel, 5)
        local rank = newest(tool.addon)
        local promotions = tool.addon.promotions
        test.assertTrue(promotions.add(rank, "Read the rules", false))
        rank = rank - 1
        test.assertTrue(promotions.add(rank, "Help a new member", false))
        settle(channel, 10)
        local _, partition = tool.addon.rosterController:QuietContext()
        local boltKey = keyOf(tool, names[3])
        local boltPlayer = partition:GetCharacter(boltKey).player

        local list = promotions.checklist(boltPlayer)
        test.assertTrue(list.editable)
        test.assertEqual("Read the rules", list.items[1].label)
        test.assertFalse(list.items[1].checked)
        test.assertTrue(promotions.tick(list.key, list.items[1].id, true))
        list = promotions.checklist(boltPlayer)
        test.assertTrue(list.items[1].checked)
        test.assertEqual("Ready", list.status)
        test.assertTrue(promotions.readyKeys()[boltKey])

        -- Members: nothing about others, nor Ready arrows; their own,
        -- read-only.
        settle(channel, 10)
        test.assertEqual(nil, hammer.addon.promotions.readyKeys())
        local _, memberPartition = hammer.addon.rosterController:QuietContext()
        -- Bolt's player as Hammer's own data numbers it.
        local boltOnMember = memberPartition:GetCharacter(keyOf(hammer, names[3]))
        test.assertTrue(boltOnMember ~= nil and boltOnMember.player ~= nil)
        test.assertEqual(nil, hammer.addon.promotions.checklist(boltOnMember.player))
        local own = hammer.addon.promotions.checklist(memberPartition:GetCharacter(keyOf(hammer, names[2])).player)
        test.assertFalse(own.editable)
        test.assertEqual("Help a new member", own.items[1].label)
        test.assertFalse(own.items[1].checked)
        test.assertFalse((hammer.addon.promotions.tick(own.key, own.items[1].id, true)))
    end)
end

-- Officers' promotion caches ---------------------------------------------------

-- `world`'s clock moved on to the start of the next minute, so what follows
-- (a few seconds of timers) stays within one.
local function startOfMinute(world)
    world.time = world.time + 60 - world.time % 60
end

-- `/agf setdate join` for the character named `name`, `days` days ago.
local function setJoined(world, name, days)
    fixtures.slash(world, "setdate join " .. name .. " " .. os.date("!%Y-%m-%d", world.time - days * DAY))
end

for profileIndex = 1, #fixtures.PROFILES do
    local profile = fixtures.PROFILES[profileIndex]
    local names = NAMES[profile]

    test.test(profile .. " an officer's Ready flags and Due list are reused across logins and logouts", function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        local hammer = login(profile, channel, names[2])
        settle(channel, 5)
        local promotions = tool.addon.promotions
        test.assertTrue(promotions.automated(newest(tool.addon), "level", true, "10"))
        local boltKey = keyOf(tool, names[3])
        startOfMinute(tool)
        -- On frames that draw (installed after login, so the fixtures' event
        -- frames keep working).
        fakeFrames.install(tool.environment)
        test.assertTrue(tool.addon.agfWindow:Open("rank"))
        local ready, match, due = promotions.readyKeys(), promotions.matchKeys(), promotions.due()
        test.assertTrue(ready[boltKey])
        test.assertEqual(1, due.ready)
        local badge = tool.addon.agfWindow:Badge("rank").text.text
        local worked = 0
        local dueOf = tool.addon.RankUpViewModel.Due
        tool.addon.RankUpViewModel.Due = function(...)
            worked = worked + 1
            return dueOf(...)
        end

        -- Hammer logs out and Bolt logs in.
        tool.guild.members[2].online = false
        tool.guild.members[3].online = true
        fixtures.fire(tool, "GUILD_ROSTER_UPDATE")
        fixtures.runTimers(tool, 5)
        tool.addon.agfWindow:RefreshBadges()

        test.assertTrue(promotions.readyKeys() == ready, "the same Ready set")
        test.assertTrue(promotions.matchKeys() == match, "the same match set")
        test.assertTrue(promotions.due() == due, "the same Due list")
        test.assertEqual(badge, tool.addon.agfWindow:Badge("rank").text.text)
        test.assertEqual(0, worked, "the Rank badge didn't work the Due list out again")
        -- A search for the text "nil" is its own list, not the unsearched one.
        test.assertTrue(promotions.due("nil") ~= due, "searching \"nil\" isn't searching nothing")
        -- A Missing choice is keyed by what it picks, not by which table holds it.
        local picked = promotions.due(nil, nil, { rank = 1, id = "level", label = "Level" })
        test.assertTrue(promotions.due(nil, nil, { rank = 1, id = "level", label = "Level" }) == picked,
            "the same choice, made again")
        test.assertTrue(promotions.due(nil, nil, { rank = 1, id = "other", label = "Other" }) ~= picked,
            "another choice")

        -- A member's add-on still has none.
        test.assertEqual(nil, hammer.addon.promotions.readyKeys())
        test.assertEqual(nil, hammer.addon.promotions.due())
    end)

    test.test(profile .. " each change the promotion checks read updates the Ready flags and Due list at once",
        function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        settle(channel, 5)
        local rank = newest(tool.addon)
        local promotions = tool.addon.promotions
        local boltKey = keyOf(tool, names[3])
        local function ready()
            return promotions.readyKeys()[boltKey] == true
        end
        test.assertFalse(ready())
        test.assertEqual(0, promotions.due().ready)

        -- A requirement.
        test.assertTrue(promotions.automated(rank, "level", true, "10"))
        test.assertTrue(ready(), "a requirement Bolt meets")
        test.assertEqual(1, promotions.due().ready)
        test.assertTrue(promotions.automated(rank, "level", true, "20"))
        test.assertFalse(ready(), "one Bolt doesn't")

        -- A level.
        tool.guild.members[3].level = 25
        fixtures.fire(tool, "GUILD_ROSTER_UPDATE")
        fixtures.runTimers(tool, 5)
        test.assertTrue(ready(), "Bolt levelled up")

        -- A tick.
        test.assertTrue(promotions.add(rank, "Read the rules", false))
        test.assertFalse(ready())
        local itemId = promotions.editor(rank).items[1].id
        test.assertTrue(promotions.tick(boltKey, itemId, true))
        test.assertTrue(ready(), "ticked")

        -- A membership date.
        test.assertTrue(promotions.automated(rank, "char-guild-days", true, "7"))
        setJoined(tool, names[3], 2)
        test.assertFalse(ready(), "joined 2 days ago")
        setJoined(tool, names[3], 30)
        test.assertTrue(ready(), "joined 30 days ago")

        -- A snooze.
        test.assertTrue(promotions.tick(boltKey, itemId, false))
        test.assertEqual(1, promotions.due().due, "Due: time's up, but not ticked")
        test.assertTrue(promotions.snoozeDays(rank, "3"))
        test.assertTrue(promotions.snooze(boltKey))
        test.assertEqual(0, promotions.due().due)
        test.assertEqual(1, promotions.due().snoozed)

        -- A note.
        local before = promotions.readyKeys()
        tool.guild.members[3].note = "rogue in training"
        fixtures.fire(tool, "GUILD_ROSTER_UPDATE")
        fixtures.runTimers(tool, 5)
        test.assertTrue(promotions.readyKeys() ~= before, "worked out again")

        -- A rank: Bolt is promoted in the game's own guild window.
        tool.guild.members[3].rank = 3
        tool.guild.members[3].rankName = "Member"
        tool.addon.rosterController:Rescan()
        fixtures.fire(tool, "GUILD_ROSTER_UPDATE")
        fixtures.runTimers(tool, 5)
        test.assertEqual(0, promotions.due().snoozed, "a new rank, nothing due")
        test.assertFalse(ready())

        -- A date from the game's guild log: the scan saw Bolt at the new
        -- rank just now, the log says Bolt was promoted 30 days ago.
        test.assertTrue(promotions.automated(rank - 1, "rank-days", true, "7"))
        test.assertFalse(ready(), "at the new rank since just now")
        tool.guildEvents = { { "promote", "Boss", names[3], "Member", 0, 0, 30, 0 } }
        fixtures.fire(tool, "GUILD_EVENT_LOG_UPDATE")
        fixtures.runTimers(tool, 5)
        test.assertTrue(ready(), "promoted 30 days ago")
    end)
end
