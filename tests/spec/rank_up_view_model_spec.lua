local test = require("tests.test_helper")

-- The Rank management page's Due list, from the promotion rules engine.
local NOW = 1790000000
local DAY = 24 * 60 * 60
local OFFICER = "officer"
local RANKS = { "Guild Master", "Officer", "Veteran", "Member", "Initiate" }

local function isOfficer(key)
    return key == OFFICER
end

-- A guild with Initiates (rank 4) needing 7 days in the guild and Read the
-- rules to become Members, and Members (rank 3) needing 7 days to become
-- Veterans. `characters` maps key -> { rank, days in the guild }.
local function newGuild(characters)
    local addon = test.newAddon("Core/NameNormalizer.lua", "Core/NoteParser.lua", "Core/FellowshipStore.lua",
        "Core/CardStore.lua", "Core/MembershipDates.lua", "Core/RankRequirements.lua", "Core/PromotionChecks.lua",
        "Core/PromotionPolicy.lua", "Core/RankUpViewModel.lua")
    local partition = addon.FellowshipStore.Create({ schemaVersion = 2, guilds = {} })
        :Partition({ name = "Knights of Camelot", realm = "Area 52" })
    local requirements = addon.RankRequirements.Create({}, { isOfficer = isOfficer })
    local checks = addon.PromotionChecks.Create({}, {
        isOfficer = isOfficer,
        rankOf = function(character)
            local record = partition:GetCharacter(character)
            return record and partition:IsInGuild(character) and record.rank or nil
        end,
    })
    local dates = addon.MembershipDates.Create({}, { isOfficer = isOfficer })
    local key, facts
    for key, facts in pairs(characters) do
        partition:RecordCharacter(key, { name = key, rankIndex = facts[1] })
        dates:Offer(key, "joined", { time = NOW - facts[2] * DAY, source = "log" })
    end
    requirements:SetAutomated(4, "char-guild-days", true, 7, RANKS[5], OFFICER, NOW)
    local rules = requirements:Add(4, "Read the rules", "check", RANKS[5], OFFICER, NOW)
    requirements:SetAutomated(3, "char-guild-days", true, 7, RANKS[4], OFFICER, NOW)
    local world = {
        addon = addon,
        inputs = { partition = partition, requirements = requirements, checks = checks, dates = dates, now = NOW,
            rankNames = RANKS },
        rules = rules[1],
    }
    function world.due(search)
        world.inputs.search = search
        return addon.RankUpViewModel.Due(world.inputs)
    end
    return world
end

local function names(view)
    local list = {}
    local index
    for index = 1, #view.rows do
        list[index] = view.rows[index].name .. " " .. view.rows[index].status
    end
    return table.concat(list, ", ")
end

local function rowOf(view, name)
    local index
    for index = 1, #view.rows do
        if view.rows[index].name == name then
            return view.rows[index]
        end
    end
    return nil
end

test.test("rank up view model: Due lists only players whose time is met, Ready first", function()
    local world = newGuild({ ready = { 4, 30 }, waiting = { 4, 30 }, early = { 4, 2 }, steady = { 3, 30 } })
    world.inputs.checks:Set("ready", world.rules, true, nil, OFFICER, NOW)
    local view = world.due()

    test.assertEqual("ready Ready, steady Ready, waiting Due", names(view))
    test.assertEqual(2, view.ready)
    test.assertEqual(1, view.due)
    test.assertEqual(3, view.count)
end)

test.test("rank up view model: a row names the rank promoted to, never current to next", function()
    local world = newGuild({ waiting = { 4, 30 }, steady = { 3, 30 } })
    local view = world.due()

    test.assertEqual("→ Member", rowOf(view, "waiting").rankText)
    test.assertEqual("Member", rowOf(view, "waiting").rankName)
    test.assertEqual(3, rowOf(view, "waiting").rank)
    test.assertEqual("→ Veteran", rowOf(view, "steady").rankText)
end)

test.test("rank up view model: a Due row says what it's waiting on", function()
    local world = newGuild({ waiting = { 4, 30 } })
    local row = rowOf(world.due(), "waiting")

    test.assertEqual("Read the rules", row.waitingText)
    test.assertEqual(nil, row.promote)
end)

test.test("rank up view model: a Ready row lists the characters to promote", function()
    local world = newGuild({ ready = { 4, 30 } })
    world.inputs.checks:Set("ready", world.rules, true, nil, OFFICER, NOW)
    local row = rowOf(world.due(), "ready")

    test.assertEqual("ready", row.promoteText)
    test.assertEqual(nil, row.waiting)
end)

test.test("rank up view model: a player with characters at different ranks is judged on the highest", function()
    -- High and Mid are Members, Low an Initiate, all one player: it's
    -- judged on High, the main among its highest-ranked.
    local world = newGuild({ high = { 3, 30 }, low = { 4, 1 }, mid = { 3, 1 } })
    world.inputs.partition:JoinPlayerOf("low", "high", "manual")
    world.inputs.partition:JoinPlayerOf("mid", "high", "manual")
    local view = world.due()

    test.assertEqual(1, #view.rows)
    local row = view.rows[1]
    test.assertEqual("high", row.key)
    test.assertEqual("→ Veteran", row.rankText)
    test.assertEqual("Ready", row.status)
    -- Every character below Veteran is promoted, the low alt too.
    test.assertEqual("high, low, mid", table.concat((function()
        local sorted = {}
        local index
        for index = 1, #row.promote do
            sorted[index] = row.promote[index]
        end
        table.sort(sorted)
        return sorted
    end)(), ", "))
end)

test.test("rank up view model: an alt already at the rank promoted to isn't listed to promote", function()
    local world = newGuild({ high = { 3, 30 }, twin = { 3, 1 } })
    world.inputs.partition:JoinPlayerOf("twin", "high", "manual")
    world.inputs.partition:SetMain(world.inputs.partition:GetCharacter("high").player, "high")
    -- The Members become Veterans: both are below Veteran.
    test.assertEqual(2, #world.due().rows[1].promote)

    local veteran = newGuild({ high = { 3, 30 }, vet = { 2, 1 } })
    veteran.inputs.partition:JoinPlayerOf("high", "vet", "manual")
    -- Judged on the Veteran, whose rank has no requirements: no Ready or Due
    -- row, but High is brought up to match.
    local view = veteran.due()
    test.assertEqual(1, #view.rows)
    test.assertEqual("Match", view.rows[1].status)
    test.assertEqual("high", view.rows[1].promoteText)
end)

test.test("rank up view model: a snoozed player isn't due, but a ready one still shows", function()
    local world = newGuild({ ready = { 4, 30 }, waiting = { 4, 30 } })
    world.inputs.checks:Set("ready", world.rules, true, nil, OFFICER, NOW)
    world.inputs.checks:Snooze("waiting", 4, NOW + 7 * DAY, OFFICER, NOW)
    world.inputs.checks:Snooze("ready", 4, NOW + 7 * DAY, OFFICER, NOW)
    local view = world.due()

    test.assertEqual("ready Ready", names(view))
    test.assertEqual(0, view.due)
    test.assertEqual(1, view.snoozed)
end)

test.test("rank up view model: search narrows the list by alias or character name, keeping the counts", function()
    local world = newGuild({ ready = { 4, 30 }, waiting = { 4, 30 }, alt = { 4, 1 } })
    world.inputs.partition:JoinPlayerOf("alt", "waiting", "manual")
    world.inputs.partition:SetAlias(world.inputs.partition:GetCharacter("ready").player, "Speedy", "manual")
    world.inputs.checks:Set("ready", world.rules, true, nil, OFFICER, NOW)

    test.assertEqual("Speedy Ready", names(world.due("speed")))
    test.assertEqual("waiting Due", names(world.due(" ALT ")))
    local none = world.due("zzz")
    test.assertEqual(0, #none.rows)
    test.assertEqual(2, none.count)
end)

test.test("rank up view model: the footer counts Ready and Due and says where promotion happens", function()
    local world = newGuild({ ready = { 4, 30 }, waiting = { 4, 30 }, other = { 4, 30 } })
    world.inputs.checks:Set("ready", world.rules, true, nil, OFFICER, NOW)

    test.assertEqual("1 Ready · 2 Due · Promotion happens on the guild roster, where the Ready arrow shows.",
        world.due().footer)
end)

test.test("rank up view model: nobody up for a rank leaves an empty list", function()
    local world = newGuild({ early = { 4, 1 } })
    local view = world.due()

    test.assertEqual(0, #view.rows)
    test.assertEqual("0 Ready · 0 Due · Promotion happens on the guild roster, where the Ready arrow shows.",
        view.footer)
end)

-- Snoozes and Match -------------------------------------------------------------

test.test("rank up view model: the footer counts snoozed players", function()
    local world = newGuild({ a = { 4, 30 }, b = { 4, 30 }, c = { 4, 30 } })
    world.inputs.checks:Snooze("a", 4, NOW + 7 * DAY, OFFICER, NOW)
    world.inputs.checks:Snooze("b", 4, NOW + 7 * DAY, OFFICER, NOW)
    local view = world.due()

    test.assertEqual("c Due", names(view))
    test.assertEqual(2, view.snoozed)
    test.assertEqual("0 Ready · 1 Due · 2 snoozed · Promotion happens on the guild roster, where the Ready arrow shows.",
        view.footer)
end)

test.test("rank up view model: a snooze that ended puts the player back on Due", function()
    local world = newGuild({ a = { 4, 30 } })
    world.inputs.checks:Snooze("a", 4, NOW - 1, OFFICER, NOW - 8 * DAY)

    test.assertEqual("a Due", names(world.due()))
    test.assertEqual(0, world.due().snoozed)
end)

test.test("rank up view model: alts below their player's rank show as Match with the characters to bring up", function()
    -- Boss is a Veteran (no requirements at rank 2); Grunt and Peon, its
    -- alts, are a Member and an Initiate.
    local world = newGuild({ boss = { 2, 30 }, grunt = { 3, 1 }, peon = { 4, 1 } })
    world.inputs.partition:JoinPlayerOf("grunt", "boss", "manual")
    world.inputs.partition:JoinPlayerOf("peon", "boss", "manual")
    local view = world.due()

    test.assertEqual("boss Match", names(view))
    local row = view.rows[1]
    test.assertEqual("→ Veteran", row.rankText)
    test.assertEqual("grunt, peon", row.promoteText)
    test.assertEqual(1, view.match)
    test.assertEqual(1, view.count)
    test.assertEqual("0 Ready · 1 Match · 0 Due · Promotion happens on the guild roster, where the Ready arrow shows.",
        view.footer)
end)

test.test("rank up view model: no Match for a rank whose alts needn't match", function()
    local world = newGuild({ boss = { 2, 30 }, grunt = { 3, 1 } })
    world.inputs.partition:JoinPlayerOf("grunt", "boss", "manual")
    world.inputs.requirements:SetMatchesAlts(2, false, OFFICER, NOW)

    test.assertEqual(0, #world.due().rows)
end)

test.test("rank up view model: Match comes after Ready and before Due, and a snooze hides it", function()
    local world = newGuild({ ready = { 4, 30 }, waiting = { 4, 30 }, boss = { 2, 30 }, grunt = { 3, 1 } })
    world.inputs.partition:JoinPlayerOf("grunt", "boss", "manual")
    world.inputs.checks:Set("ready", world.rules, true, nil, OFFICER, NOW)

    test.assertEqual("ready Ready, boss Match, waiting Due", names(world.due()))
    world.inputs.checks:Snooze("boss", 2, NOW + 7 * DAY, OFFICER, NOW)
    local view = world.due()
    test.assertEqual("ready Ready, waiting Due", names(view))
    test.assertEqual(1, view.snoozed, "the hidden Match counts as snoozed")
end)

test.test("rank up view model: a player not yet due still gets a Match row for alts behind", function()
    -- Lead is a Member a day in, with an Initiate alt: not due Veteran, but
    -- the alt is brought up to Member.
    local world = newGuild({ lead = { 3, 1 }, alt = { 4, 1 } })
    world.inputs.partition:JoinPlayerOf("alt", "lead", "manual")
    local view = world.due()

    test.assertEqual("lead Match", names(view))
    test.assertEqual("→ Member", view.rows[1].rankText)
    test.assertEqual("alt", view.rows[1].promoteText)
end)

-- The rank grid ------------------------------------------------------------------

local function cellOf(row, label, view)
    local index
    for index = 1, #view.columns do
        if view.columns[index].label == label then
            return row.cells[index]
        end
    end
    return nil
end

test.test("rank up view model: the Promotions for picker lists All ranks and each rank with requirements, by the rank promoted to", function()
    local world = newGuild({})
    local targets = world.addon.RankUpViewModel.Targets(world.inputs)

    test.assertEqual(3, #targets)
    test.assertEqual("All ranks", targets[1].text)
    test.assertEqual(nil, targets[1].rank)
    -- The newest members' rank first: Initiates become Members.
    test.assertEqual("→ Member", targets[2].text)
    test.assertEqual(3, targets[2].rank)
    test.assertEqual("→ Veteran", targets[3].text)
    test.assertEqual(2, targets[3].rank)
end)

test.test("rank up view model: picking a rank keeps only the players up for it, with one column per requirement in order", function()
    local world = newGuild({ ready = { 4, 30 }, waiting = { 4, 30 }, steady = { 3, 30 }, boss = { 2, 30 },
        grunt = { 3, 1 } })
    world.inputs.partition:JoinPlayerOf("grunt", "boss", "manual")
    world.inputs.checks:Set("ready", world.rules, true, nil, OFFICER, NOW)
    world.inputs.rank = 3
    local view = world.due()

    test.assertEqual("ready Ready, waiting Due", names(view))
    test.assertEqual(2, #view.columns)
    test.assertEqual("In the guild 7 days", view.columns[1].label)
    test.assertFalse(view.columns[1].check)
    test.assertEqual("Read the rules", view.columns[2].label)
    test.assertTrue(view.columns[2].check)
    test.assertEqual(2, #view.rows[1].cells)
    test.assertEqual("1 Ready · 1 Due · Promotion happens on the guild roster, where the Ready arrow shows.",
        view.footer)

    world.inputs.rank = nil
    local any = world.due()
    test.assertEqual(nil, any.columns)
    test.assertEqual(nil, any.rows[1].cells)
end)

test.test("rank up view model: grid cells for every requirement kind", function()
    local world = newGuild({ alt = { 4, 30 } })
    local addon, inputs = world.addon, world.inputs
    local requirements, partition = inputs.requirements, inputs.partition
    partition:RecordCharacter("lead", { name = "lead", rankIndex = 4, level = 66 })
    partition:JoinPlayerOf("alt", "lead", "manual")
    requirements:SetAutomated(4, "player-guild-days", true, 30, RANKS[5], OFFICER, NOW)
    requirements:SetAutomated(4, "rank-days", true, 7, RANKS[5], OFFICER, NOW)
    requirements:SetAutomated(4, "level", true, 70, RANKS[5], OFFICER, NOW)
    requirements:SetAutomated(4, "addon", true, nil, RANKS[5], OFFICER, NOW)
    requirements:SetAutomated(4, "discord", true, nil, RANKS[5], OFFICER, NOW)
    requirements:SetAutomated(4, "discord-verified", true, nil, RANKS[5], OFFICER, NOW)
    requirements:Add(4, "Interview", "check-note", RANKS[5], OFFICER, NOW)
    -- Lead's join date is approximate. (A Due player's time is always met:
    -- one not met keeps them off the list.)
    inputs.dates:Offer("lead", "joined", { time = NOW - 44 * DAY, source = "first-seen" })
    inputs.dates:Offer("lead", "rankSince", { time = NOW - 10 * DAY, rank = 4, source = "log" })
    inputs.checks:Set("lead", world.rules, true, nil, OFFICER, NOW)
    inputs.rank = 3
    local view = world.due()
    local row = view.rows[1]
    local Model = addon.RankUpViewModel

    test.assertEqual(9, #view.columns)
    local days = cellOf(row, "In the guild 7 days", view)
    test.assertEqual(Model.MET, days.state)
    test.assertEqual("≈44 d", days.text)
    local player = cellOf(row, "Player in the guild 30 days", view)
    test.assertEqual(Model.MET, player.state)
    test.assertEqual("≈44 d", player.text)
    local rank = cellOf(row, "At this rank 7 days", view)
    test.assertEqual(Model.MET, rank.state)
    test.assertEqual("10 d", rank.text)
    local level = cellOf(row, "Level 70", view)
    test.assertEqual(Model.MISSING, level.state)
    test.assertEqual("level 66", level.text)
    local seen = cellOf(row, "Has the Guild Fellowship Addon", view)
    test.assertEqual(Model.MISSING, seen.state)
    test.assertEqual("not seen", seen.text)
    local discord = cellOf(row, "Has Discord ID", view)
    test.assertEqual(Model.MISSING, discord.state)
    test.assertEqual("not set", discord.text)
    local linked = cellOf(row, "Discord linked to Battle.net", view)
    test.assertEqual(Model.MISSING, linked.state)
    test.assertEqual("not seen", linked.text)
    local rules = cellOf(row, "Read the rules", view)
    test.assertTrue(rules.check)
    test.assertTrue(rules.checked)
    test.assertEqual(Model.TICKED, rules.state)
    local interview = cellOf(row, "Interview", view)
    test.assertTrue(interview.check)
    test.assertFalse(interview.checked)
    test.assertEqual(Model.UNTICKED, interview.state)

    -- Seen on sync, with a Discord name, and an officer's override on the
    -- level.
    inputs.dates:Heard("alt", NOW - 3 * DAY)
    partition:SetProfileText("lead", "discord", "lead#1234", NOW, "lead")
    inputs.checks:Set("lead", requirements:ItemOfKind(4, "level"), true, "Levels on the alt", OFFICER, NOW)
    -- And verified by the Discord bridge.
    inputs.discord = function(playerId)
        if playerId == partition:GetCharacter("lead").player then
            return { verified = true, first = { at = NOW - 2 * DAY } }
        end
        return { verified = false }
    end
    view = world.due()
    row = view.rows[1]
    test.assertEqual("seen 3 d ago", cellOf(row, "Has the Guild Fellowship Addon", view).text)
    test.assertEqual(Model.MET, cellOf(row, "Has the Guild Fellowship Addon", view).state)
    test.assertEqual("lead#1234", cellOf(row, "Has Discord ID", view).text)
    test.assertEqual(Model.MET, cellOf(row, "Discord linked to Battle.net", view).state)
    test.assertEqual("verified", cellOf(row, "Discord linked to Battle.net", view).text)
    test.assertEqual(Model.OVERRIDDEN, cellOf(row, "Level 70", view).state)
    test.assertEqual("met by override", cellOf(row, "Level 70", view).text)
    test.assertEqual("Levels on the alt", cellOf(row, "Level 70", view).note)
    test.assertEqual("officer", cellOf(row, "Level 70", view).by)

    -- An unknown date: the time isn't met, so Lead is off the list, and
    -- the cell would say so.
    test.assertEqual("unknown", select(3, addon.PromotionPolicy.STATUS["rank-days"](
        { dates = { RankSince = function() end }, now = NOW }, "lead", { n = 7 }, { rank = 4 })))
end)

test.test("rank up view model: a kind the grid doesn't know is still a column", function()
    local world = newGuild({ waiting = { 4, 30 } })
    local addon = world.addon
    -- A kind #352 might add: automated, judged by its own rule.
    local Requirements = addon.RankRequirements
    local isAutomated = Requirements.IsAutomated
    Requirements.IsAutomated = function(kind)
        return kind == "future" or isAutomated(kind)
    end
    addon.PromotionPolicy.STATUS.future = function()
        return true, "sighted on Discord", "sighted"
    end
    local items = world.inputs.requirements:Items(4)
    local itemsOf = world.inputs.requirements.Items
    world.inputs.requirements.Items = function(self, rank)
        local list = itemsOf(self, rank)
        if rank == 4 then
            table.insert(list, { id = "future-1", label = "Seen on Discord", kind = "future" })
        end
        return list
    end
    world.inputs.rank = 3
    local view = world.due()
    Requirements.IsAutomated = isAutomated

    test.assertEqual(#items + 1, #view.columns)
    test.assertEqual("Seen on Discord", view.columns[#view.columns].label)
    local cell = view.rows[1].cells[#view.columns]
    test.assertEqual(addon.RankUpViewModel.MET, cell.state)
    test.assertEqual("sighted", cell.text)
end)

test.test("rank up view model: a ticked check shows its note, else who ticked it", function()
    local world = newGuild({ waiting = { 4, 30 } })
    local inputs = world.inputs
    local interview = inputs.requirements:Add(4, "Interview", "check-note", RANKS[5], OFFICER, NOW)[1]
    inputs.rank = 3
    local view = world.due()
    local row = view.rows[1]

    test.assertTrue(cellOf(row, "Interview", view).needsNote)
    test.assertFalse(cellOf(row, "Read the rules", view).needsNote)
    test.assertEqual("", cellOf(row, "Interview", view).text)

    inputs.checks:Set("waiting", world.rules, true, nil, OFFICER, NOW)
    inputs.checks:Set("waiting", interview, true, "Talked on Discord", OFFICER, NOW)
    view = world.due()
    row = view.rows[1]
    test.assertEqual("by officer", cellOf(row, "Read the rules", view).text)
    test.assertEqual("\"Talked on Discord\"", cellOf(row, "Interview", view).text)
    test.assertEqual("Talked on Discord", cellOf(row, "Interview", view).note)

    -- Unticked, it says nothing.
    inputs.checks:Set("waiting", world.rules, false, nil, OFFICER, NOW + 1)
    view = world.due()
    test.assertEqual("", cellOf(view.rows[1], "Read the rules", view).text)
end)

-- The Missing filter ----------------------------------------------------------------

local function choiceOf(choices, text)
    local index
    for index = 1, #choices do
        if choices[index].text == text then
            return choices[index]
        end
    end
    return nil
end

test.test("rank up view model: Missing lists the picked rank's requirements, or every rank's for Any rank", function()
    local world = newGuild({})
    world.inputs.rank = 3
    local choices = world.addon.RankUpViewModel.MissingChoices(world.inputs)

    test.assertEqual(2, #choices)
    test.assertEqual("In the guild 7 days", choices[1].text)
    test.assertEqual("Read the rules", choices[2].text)
    test.assertEqual(world.rules.id, choices[2].id)
    test.assertEqual(3, choices[2].rank)

    world.inputs.rank = nil
    choices = world.addon.RankUpViewModel.MissingChoices(world.inputs)
    test.assertEqual(3, #choices)
    -- The newest members' rank first, each named by the rank promoted to.
    test.assertEqual("In the guild 7 days (→ Member)", choices[1].text)
    test.assertEqual("Read the rules (→ Member)", choices[2].text)
    test.assertEqual("Read the rules", choices[2].label)
    test.assertEqual("In the guild 7 days (→ Veteran)", choices[3].text)
    test.assertEqual(2, choices[3].rank)
end)

test.test("rank up view model: Missing keeps the Due players missing it, counted out of everyone up for the rank", function()
    local world = newGuild({ ready = { 4, 30 }, waiting = { 4, 30 }, other = { 4, 30 }, early = { 4, 2 },
        steady = { 3, 30 }, boss = { 2, 30 }, grunt = { 3, 1 } })
    world.inputs.partition:JoinPlayerOf("grunt", "boss", "manual")
    world.inputs.checks:Set("ready", world.rules, true, nil, OFFICER, NOW)
    world.inputs.missing = choiceOf(world.addon.RankUpViewModel.MissingChoices(world.inputs),
        "Read the rules (→ Member)")
    local view = world.due()

    -- No Ready, no Match, nobody up for another rank.
    test.assertEqual("other Due, waiting Due", names(view))
    test.assertEqual(2, view.missing.count)
    test.assertEqual(3, view.missing.of)
    test.assertEqual("2 of 3 players due → Member are missing: Read the rules · Promotion happens on the guild "
        .. "roster, where the Ready arrow shows.", view.footer)

    -- The same with the rank picked, and the counts ignore the search.
    world.inputs.rank = 3
    view = world.due("oth")
    test.assertEqual("other Due", names(view))
    test.assertEqual(2, view.missing.count)
    test.assertEqual(3, view.missing.of)
end)

test.test("rank up view model: Missing for one player says is, and a met requirement leaves nobody", function()
    local world = newGuild({ waiting = { 4, 30 } })
    local choices = world.addon.RankUpViewModel.MissingChoices(world.inputs)
    world.inputs.missing = choiceOf(choices, "Read the rules (→ Member)")

    test.assertEqual("1 of 1 player due → Member is missing: Read the rules · Promotion happens on the guild "
        .. "roster, where the Ready arrow shows.", world.due().footer)

    world.inputs.missing = choiceOf(choices, "In the guild 7 days (→ Member)")
    local view = world.due()
    test.assertEqual("", names(view))
    test.assertEqual(0, view.missing.count)
    test.assertEqual(1, view.missing.of)
end)

-- All players -----------------------------------------------------------------------

local function all(world, filter, search)
    world.inputs.filter = filter
    world.inputs.search = search
    return world.addon.RankUpViewModel.All(world.inputs)
end

local function statuses(view)
    local list = {}
    local index
    for index = 1, #view.rows do
        list[index] = view.rows[index].name .. ": " .. view.rows[index].statusText
    end
    return table.concat(list, ", ")
end

test.test("rank up view model: All players lists every player with its status in words, soonest first", function()
    -- Veteran is rank 2, with no requirements; Boss is too, with an
    -- Initiate alt to bring up.
    local world = newGuild({ ready = { 4, 30 }, waiting = { 4, 30 }, snoozy = { 4, 30 }, early = { 4, 2 },
        newest = { 4, 0 }, vet = { 2, 30 }, boss = { 2, 30 }, grunt = { 4, 30 } })
    world.inputs.partition:JoinPlayerOf("grunt", "boss", "manual")
    world.inputs.checks:Set("ready", world.rules, true, nil, OFFICER, NOW)
    world.inputs.checks:Snooze("snoozy", 4, NOW + 3 * DAY, OFFICER, NOW)
    local view = all(world)

    test.assertEqual("ready: Ready, boss: Match, waiting: Due, snoozy: Snoozed for 3 more days by officer,"
        .. " early: Not yet: 5 days, newest: Not yet: 7 days, vet: No requirements", statuses(view))
    test.assertEqual(7, view.count)
    test.assertEqual(1, view.snoozed)
    test.assertEqual(2, view.notYet)
    test.assertEqual("→ Member", view.rows[1].rankText)
    test.assertEqual("→ Veteran", view.rows[2].rankText)
    test.assertEqual(nil, view.rows[7].rankText)
    test.assertEqual(5, view.rows[5].days)
end)

test.test("rank up view model: Not yet counts down to the last time requirement still open", function()
    -- Members need 7 days in the guild and, here, 20 days at the rank.
    local world = newGuild({ lead = { 3, 10 } })
    world.inputs.requirements:SetAutomated(3, "rank-days", true, 20, RANKS[4], OFFICER, NOW)
    world.inputs.dates:Offer("lead", "rankSince", { time = NOW - 6 * DAY, rank = 3, source = "log" })

    test.assertEqual("lead: Not yet: 14 days", statuses(all(world)))

    world.inputs.dates:Offer("lead", "rankSince", { time = NOW - 19 * DAY, rank = 3, source = "log" })
    test.assertEqual("lead: Not yet: 1 day", statuses(all(world)))
end)

test.test("rank up view model: a snoozed row says when the snooze ends and who snoozed", function()
    local world = newGuild({ snoozy = { 4, 30 } })
    world.inputs.checks:Snooze("snoozy", 4, NOW + 7 * DAY, OFFICER, NOW)
    world.inputs.dateText = function(time)
        return "day " .. math.floor((time - NOW) / DAY)
    end
    local row = all(world).rows[1]

    test.assertEqual("Snoozed until day 7 by officer", row.statusText)
    test.assertEqual(NOW + 7 * DAY, row.untilTime)
    test.assertEqual("officer", row.snoozedBy)
end)

test.test("rank up view model: All players' filter keeps Snoozed or Not yet, and the counts stay", function()
    local world = newGuild({ waiting = { 4, 30 }, snoozy = { 4, 30 }, early = { 4, 2 }, vet = { 2, 30 } })
    world.inputs.checks:Snooze("snoozy", 4, NOW + 3 * DAY, OFFICER, NOW)

    test.assertEqual("snoozy Snoozed", names(all(world, "snoozed")))
    test.assertEqual("early Not yet", names(all(world, "notyet")))
    local view = all(world, "all", "wait")
    test.assertEqual("waiting Due", names(view))
    test.assertEqual(4, view.count)
    test.assertEqual(1, view.snoozed)
    test.assertEqual(1, view.notYet)
end)

test.test("rank up view model: a snooze on an all-automatic rank's player changes nothing: row, filter and footer agree", function()
    -- Members (rank 3) need only days in the guild: automatic, so never Due.
    -- A stale snooze (or one synced from v1.4.1) must not show them Snoozed.
    local world = newGuild({ lead = { 3, 1 }, waiting = { 4, 30 } })
    world.inputs.checks:Snooze("lead", 3, NOW + 7 * DAY, OFFICER, NOW)

    local view = all(world)
    test.assertEqual("waiting: Due, lead: Not yet: 6 days", statuses(view))
    test.assertEqual("", names(all(world, "snoozed")))
    test.assertEqual(0, view.snoozed)
    local due = world.due()
    test.assertEqual(0, due.snoozed)
    test.assertEqual(1, due.count, "the sidebar badge counts the one Due player")
    test.assertEqual("0 Ready · 1 Due · Promotion happens on the guild roster, where the Ready arrow shows.",
        due.footer)
    -- Their panel's Rank tab says Not yet, so it offers no Snooze.
    test.assertEqual("Not yet", world.addon.RankUpViewModel.Checklist(world.inputs,
        world.inputs.partition:GetCharacter("lead").player).status)
    -- The stored snooze is left alone.
    test.assertTrue(world.inputs.checks:IsSnoozed("lead", NOW))
end)

-- The player panel's checklist ------------------------------------------------------

local function checklist(world, key)
    return world.addon.RankUpViewModel.Checklist(world.inputs,
        world.inputs.partition:GetCharacter(key).player)
end

test.test("rank up view model: a checklist has the status, the rank promoted to and every requirement in words", function()
    local world = newGuild({ waiting = { 4, 30 } })
    local list = checklist(world, "waiting")

    test.assertEqual("Due", list.status)
    test.assertEqual("→ Member", list.rankText)
    test.assertEqual("waiting", list.key)
    test.assertEqual(2, #list.items)
    test.assertEqual("In the guild 7 days", list.items[1].label)
    test.assertEqual("30 days (needs 7)", list.items[1].detail)
    test.assertEqual("met", list.items[1].state)
    test.assertEqual("Read the rules", list.items[2].label)
    test.assertTrue(list.items[2].check)
    test.assertFalse(list.items[2].checked)
    test.assertEqual("", list.promoteText)

    world.inputs.checks:Set("waiting", world.rules, true, nil, OFFICER, NOW)
    list = checklist(world, "waiting")
    test.assertEqual("Ready", list.status)
    test.assertEqual("by officer", list.items[2].detail)
    test.assertEqual("officer", list.items[2].by)
    test.assertEqual("waiting", list.promoteText)
end)

test.test("rank up view model: a checklist shows an override with its reason, and Not yet with its days", function()
    local world = newGuild({ early = { 4, 2 } })
    local joined = world.inputs.requirements:ItemOfKind(4, "char-guild-days")
    local list = checklist(world, "early")
    test.assertEqual("Not yet: 5 days", list.statusText)
    test.assertEqual("missing", list.items[1].state)
    test.assertEqual("2 of 7 days", list.items[1].detail)

    world.inputs.checks:Set("early", joined, true, "Played on another server", OFFICER, NOW)
    list = checklist(world, "early")
    test.assertEqual("overridden", list.items[1].state)
    test.assertEqual("met by override · Played on another server", list.items[1].detail)
    test.assertEqual("Due", list.status)
end)

test.test("rank up view model: a checklist for Match lists the alts, and no requirements has no items", function()
    local world = newGuild({ boss = { 2, 30 }, grunt = { 4, 1 }, vet = { 2, 30 } })
    world.inputs.partition:JoinPlayerOf("grunt", "boss", "manual")
    local list = checklist(world, "boss")

    test.assertEqual("Match", list.status)
    test.assertEqual("grunt", list.promoteText)
    test.assertEqual(0, #list.items)
    test.assertEqual("No requirements", checklist(world, "vet").status)
    test.assertEqual(nil, world.addon.RankUpViewModel.Checklist(world.inputs, "nobody"))
end)

test.test("rank up view model: a column with a number sorts by it, highest first, or lowest first", function()
    local world = newGuild({ alpha = { 4, 30 }, beta = { 4, 10 }, gamma = { 4, 50 } })
    world.inputs.rank = 3
    local days = world.inputs.requirements:ItemOfKind(4, "char-guild-days")
    local view = world.due()
    test.assertTrue(view.columns[1].numeric, "days in the guild is a number")
    test.assertFalse(view.columns[2].numeric, "a check isn't")

    world.inputs.sortBy = days.id
    test.assertEqual("gamma Due, alpha Due, beta Due", names(world.due()))
    test.assertEqual(50, rowOf(world.due(), "gamma").cells[1].value)
    world.inputs.sortAscending = true
    test.assertEqual("beta Due, alpha Due, gamma Due", names(world.due()))
end)

test.test("rank up view model: sorting the grid by a column puts the players who meet it first", function()
    local world = newGuild({ alpha = { 4, 30 }, beta = { 4, 30 }, gamma = { 4, 30 }, zed = { 4, 30 } })
    local requirements, checks = world.inputs.requirements, world.inputs.checks
    local interview = requirements:Add(4, "Interview", "check", RANKS[5], OFFICER, NOW)[1]
    -- Zed has everything; Gamma has read the rules but has no interview.
    checks:Set("zed", world.rules, true, nil, OFFICER, NOW)
    checks:Set("zed", interview, true, nil, OFFICER, NOW)
    checks:Set("gamma", world.rules, true, nil, OFFICER, NOW)
    world.inputs.rank = 3

    test.assertEqual("zed Ready, alpha Due, beta Due, gamma Due", names(world.due()))
    world.inputs.sortBy = world.rules.id
    test.assertEqual("zed Ready, gamma Due, alpha Due, beta Due", names(world.due()))
    test.assertTrue(rowOf(world.due(), "gamma").cells[2].met)
    test.assertFalse(rowOf(world.due(), "alpha").cells[2].met)
    world.inputs.sortBy = interview.id
    test.assertEqual("zed Ready, alpha Due, beta Due, gamma Due", names(world.due()))

    -- Without a picked rank there are no columns to sort by.
    world.inputs.rank = nil
    world.inputs.sortBy = world.rules.id
    test.assertEqual("zed Ready, alpha Due, beta Due, gamma Due", names(world.due()))
end)

test.test("rank up view model: Discord linked to Battle.net counts for Due and sorts its column",
    function()
    local world = newGuild({ linked = { 4, 30 }, unlinked = { 4, 30 } })
    local inputs = world.inputs
    local partition = inputs.partition
    local linked = partition:GetCharacter("linked").player
    inputs.requirements:SetAutomated(4, "discord-verified", true, nil, RANKS[5], OFFICER, NOW)
    inputs.checks:Set("linked", world.rules, true, nil, OFFICER, NOW)
    inputs.checks:Set("unlinked", world.rules, true, nil, OFFICER, NOW)
    inputs.discord = function(playerId)
        return { verified = playerId == linked, first = { at = NOW - DAY } }
    end

    local view = world.due()
    test.assertEqual("linked Ready, unlinked Due", names(view), "only the verified player is ready")
    local waiting = view.rows[2].waitingText
    test.assertContains(waiting, "Discord linked to Battle.net")

    -- Its grid column sorts the players who meet it to the top.
    inputs.rank = 3
    local column
    local index
    for index, column in ipairs(world.due().columns) do
        if column.kind == "discord-verified" then
            inputs.sortBy = column.id
        end
    end
    test.assertTrue(inputs.sortBy ~= nil)
    view = world.due()
    test.assertEqual("linked", view.rows[1].name)
end)

-- Due only for ranks with a manual step ---------------------------------------------

-- Members (rank 3) in the fixture need 7 days only. Add Discord and level, so
-- that their time can be met with other items still open.
local function automaticMembers(world)
    world.inputs.requirements:SetAutomated(3, "discord", true, nil, RANKS[4], OFFICER, NOW)
    world.inputs.requirements:SetAutomated(3, "level", true, 60, RANKS[4], OFFICER, NOW)
end

test.test("rank up view model: a player on an all-automatic rank is never Due, only Ready", function()
    local world = newGuild({ steady = { 3, 30 }, waiting = { 4, 30 } })
    automaticMembers(world)
    local view = world.due()

    -- steady's time is met but Discord and level aren't: nothing to check.
    test.assertEqual("waiting Due", names(view))
    test.assertEqual(0, view.ready)
    test.assertEqual(1, view.due)
    test.assertEqual(1, view.count)
    test.assertEqual(nil, rowOf(view, "steady"))
end)

test.test("rank up view model: an all-automatic rank shows Ready once every item is met", function()
    local world = newGuild({ steady = { 3, 30 } })
    world.inputs.requirements:SetAutomated(3, "level", true, 60, RANKS[4], OFFICER, NOW)
    world.inputs.checks:Set("steady", world.inputs.requirements:ItemOfKind(3, "level"), true, "Checked", OFFICER, NOW)
    local view = world.due()

    test.assertEqual("steady Ready", names(view))
    test.assertEqual(1, view.ready)
    test.assertEqual(0, view.due)
end)

test.test("rank up view model: All players still shows an all-automatic rank's progress, as Not yet", function()
    local world = newGuild({ steady = { 3, 30 }, fresh = { 3, 2 } })
    automaticMembers(world)

    test.assertEqual("fresh: Not yet: 5 days, steady: Not yet", statuses(all(world)))
    test.assertEqual(2, all(world).notYet)
end)

test.test("rank up view model: adding a manual item moves a player onto Due at once", function()
    local world = newGuild({ steady = { 3, 30 } })
    automaticMembers(world)
    test.assertEqual("", names(world.due()))

    world.inputs.requirements:Add(3, "Read the rules", "check", RANKS[4], OFFICER, NOW)
    test.assertEqual("steady Due", names(world.due()))
    test.assertEqual("steady: Due", statuses(all(world)))
end)

test.test("rank up view model: Match rows are unchanged on an all-automatic rank", function()
    local world = newGuild({ boss = { 3, 30 }, grunt = { 4, 30 } })
    automaticMembers(world)
    world.inputs.partition:JoinPlayerOf("grunt", "boss", "manual")
    local view = world.due()

    test.assertEqual("boss Match", names(view))
    test.assertEqual(1, view.match)
    test.assertEqual(0, view.due)
end)
