local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")

-- Each rank's promotion requirements, and the officers' editor for them.
local NOW = 1790000000
local OFFICER = "toolbox-area52"
local OTHER_OFFICER = "gm-area52"
local MEMBER = "hammer-area52"
local RANKS = { "Guild Master", "Officer", "Veteran", "Member", "Initiate" }

local function load()
    return test.newAddon("Core/CardStore.lua", "Core/RankRequirements.lua", "Core/PromotionsViewModel.lua")
end

local function isOfficer(key)
    return key == OFFICER or key == OTHER_OFFICER
end

local function newRequirements(saved)
    local addon = load()
    return addon.RankRequirements.Create(saved or {}, { isOfficer = isOfficer }), addon
end

local function labels(requirements, rank)
    local list = {}
    local items = requirements:Items(rank)
    local index
    for index = 1, #items do
        list[index] = items[index].label
    end
    return table.concat(list, ",")
end

test.test("every rank starts with no requirements", function()
    local requirements = newRequirements()

    test.assertEqual("", labels(requirements, 3))
    test.assertEqual(0, #requirements:Ranks())
    test.assertEqual(0, #requirements:Snapshot())
    test.assertEqual(nil, requirements:RankName(3))
end)

test.test("an officer adds, renames, reorders, and deletes items", function()
    local requirements, addon = newRequirements()
    local kinds = addon.RankRequirements

    local added = requirements:Add(4, "Attend an event", kinds.KIND_CHECK_NOTE, "Initiate", OFFICER, NOW)
    test.assertEqual(2, #added, "the item and the rank's name")
    requirements:Add(4, "Read the rules", kinds.KIND_CHECK, "Initiate", OFFICER, NOW)
    requirements:Add(4, " Say hi ", kinds.KIND_CHECK, "Initiate", OFFICER, NOW + 1)
    test.assertEqual("Attend an event,Read the rules,Say hi", labels(requirements, 4))
    local items = requirements:Items(4)
    test.assertEqual("check-note", items[1].kind)
    test.assertTrue(items[1].id ~= items[2].id, "ids stay apart within one second")

    test.assertTrue(requirements:Rename(items[2].id, "Read the guild rules", OFFICER, NOW + 2) ~= nil)
    test.assertTrue(requirements:Move(items[3].id, -1, OFFICER, NOW + 3) ~= nil)
    test.assertEqual("Attend an event,Say hi,Read the guild rules", labels(requirements, 4))
    test.assertEqual(nil, (requirements:Move(items[1].id, -1, OFFICER, NOW + 4)))
    test.assertTrue(requirements:Delete(items[1].id, OFFICER, NOW + 5) ~= nil)
    test.assertEqual("Say hi,Read the guild rules", labels(requirements, 4))
    test.assertEqual(4, requirements:Ranks()[1])
    test.assertEqual("Initiate", requirements:RankName(4))
end)

test.test("the newest change wins, with a fixed tie-break, and a delete beats older edits", function()
    local requirements = newRequirements()
    local item = { t = "item", id = "a", rank = 3, label = "First", kind = "check", position = 1, at = NOW, by = OFFICER }

    test.assertTrue(requirements:Apply(item))
    local renamed = { t = "item", id = "a", rank = 3, label = "Second", kind = "check", position = 1, at = NOW + 5,
        by = OFFICER }
    local older = { t = "item", id = "a", rank = 3, label = "Older", kind = "check", position = 1, at = NOW + 2,
        by = OFFICER }
    test.assertTrue(requirements:Apply(renamed))
    test.assertFalse(requirements:Apply(older))
    test.assertEqual("Second", labels(requirements, 3))
    -- Same second: the author settles it, the same way everywhere.
    local tie = { t = "item", id = "a", rank = 3, label = "Tie", kind = "check", position = 1, at = NOW + 5,
        by = OFFICER .. "z" }
    test.assertFalse(requirements:Apply(tie), "not an officer")
    local tieOther = { t = "item", id = "a", rank = 3, label = "Tie", kind = "check", position = 1, at = NOW + 5,
        by = OTHER_OFFICER }
    test.assertEqual(OTHER_OFFICER > OFFICER, requirements:Apply(tieOther))

    local tombstone = { t = "item", id = "a", rank = 3, label = "Second", kind = "check", position = 1, deleted = true,
        at = NOW + 10, by = OFFICER }
    test.assertTrue(requirements:Apply(tombstone))
    test.assertEqual("", labels(requirements, 3))
    test.assertFalse(requirements:Apply({ t = "item", id = "a", rank = 3, label = "Late edit", kind = "check",
        position = 1, at = NOW + 9, by = OTHER_OFFICER }))
    test.assertEqual("", labels(requirements, 3))
    test.assertEqual(1, #requirements:Snapshot(), "the tombstone is kept")
end)

test.test("changes by non-officers, oversized labels, and too many items are refused", function()
    local requirements, addon = newRequirements()
    local long = string.rep("x", addon.RankRequirements.MAX_LABEL + 1)

    local records, reason = requirements:Add(3, "Hi", "check", "Veteran", MEMBER, NOW)
    test.assertEqual(nil, records)
    test.assertEqual("only officers can change promotion requirements", reason)
    test.assertEqual(nil, (requirements:Add(3, long, "check", "Veteran", OFFICER, NOW)))
    test.assertEqual(nil, (requirements:Add(3, "   ", "check", "Veteran", OFFICER, NOW)))
    test.assertEqual(nil, (requirements:Add(3, "Hi", "dance", "Veteran", OFFICER, NOW)))
    test.assertFalse(requirements:Apply({ t = "item", id = "b", rank = 3, label = "Hi", kind = "check", position = 1,
        at = NOW, by = MEMBER }))
    test.assertFalse(requirements:Apply({ t = "item", id = "b", rank = 3, label = long, kind = "check", position = 1,
        at = NOW, by = OFFICER }))
    test.assertFalse(requirements:Apply("junk"))
    local index
    for index = 1, addon.RankRequirements.MAX_ITEMS do
        test.assertTrue(requirements:Add(3, "Item " .. index, "check", "Veteran", OFFICER, NOW + index) ~= nil)
    end
    test.assertEqual(nil, (requirements:Add(3, "One more", "check", "Veteran", OFFICER, NOW + 100)))
end)

test.test("an add-on that doesn't know a kind refuses just that record", function()
    local requirements, addon = newRequirements()
    -- An older add-on, from before the Discord check.
    addon.RankRequirements.KINDS.discord = nil
    addon.RankRequirements.AUTOMATED.discord = nil

    test.assertFalse(requirements:Apply({ t = "item", id = "d", rank = 4, label = "Has a Discord name set",
        kind = "discord", position = 1, at = NOW, by = OFFICER }))
    test.assertTrue(requirements:Apply({ t = "item", id = "c", rank = 4, label = "Read the rules", kind = "check",
        position = 2, at = NOW, by = OFFICER }), "the rest still apply")
    test.assertEqual("Read the rules", labels(requirements, 4))
end)

test.test("the editor warns when the game's rank name no longer matches the one stored", function()
    local requirements, addon = newRequirements()
    requirements:Add(3, "Hi", "check", "Veteran", OFFICER, NOW)

    test.assertFalse(requirements:Mismatch(3, "Veteran"))
    test.assertTrue(requirements:Mismatch(3, "Raider"))
    test.assertFalse(requirements:Mismatch(2, "Anything"), "a rank with no requirements has nothing to warn about")

    local model = addon.PromotionsViewModel.Editor({
        requirements = requirements, rank = 3, rankNames = { "Guild Master", "Officer", "Member", "Raider", "Initiate" },
    })
    test.assertContains(model.mismatch, "\"Veteran\"")
    test.assertContains(model.mismatch, "\"Raider\"")
end)

test.test("the Requirements tab lists each rank by the rank promoted to, the newest members' first", function()
    local requirements, addon = newRequirements()
    requirements:Add(2, "Lead a raid", "check", "Veteran", OFFICER, NOW)
    requirements:SetAutomated(2, "level", true, 60, "Veteran", OFFICER, NOW)
    requirements:Add(4, "Read the rules", "check", "Initiate", OFFICER, NOW)
    local list = addon.PromotionsViewModel.RankList(requirements, RANKS)

    -- The guild master's rank has nothing above it.
    test.assertEqual(4, #list)
    test.assertEqual(4, list[1].rank)
    test.assertEqual("→ Member", list[1].text)
    test.assertEqual("1 requirement", list[1].countText)
    test.assertEqual("→ Veteran", list[2].text)
    test.assertEqual("None", list[2].countText)
    test.assertEqual(0, list[2].count)
    test.assertEqual("→ Officer", list[3].text)
    test.assertEqual("2 requirements", list[3].countText)
    test.assertEqual("→ Guild Master", list[4].text)
end)

test.test("the editor shows the picked rank, what it promotes to, and a clear message when empty", function()
    local requirements, addon = newRequirements()
    local Model = addon.PromotionsViewModel

    local model = Model.Editor({ requirements = requirements, rankNames = RANKS })
    test.assertEqual(4, model.rank, "the newest members' rank first")
    test.assertEqual("Initiate (rank 4)", model.rankText)
    test.assertEqual("Promotes to Member", model.nextText)
    test.assertEqual(Model.NONE_ANYWHERE, model.empty)

    requirements:Add(2, "Lead a raid", "check", "Veteran", OFFICER, NOW)
    requirements:Add(2, "Write a guide", "check-note", "Veteran", OFFICER, NOW + 1)
    model = Model.Editor({ requirements = requirements, rankNames = RANKS })
    test.assertEqual(2, model.rank, "a rank with requirements first")
    test.assertEqual(nil, model.empty)
    test.assertEqual("Lead a raid", model.items[1].label)
    test.assertFalse(model.items[1].canUp)
    test.assertTrue(model.items[1].canDown)
    test.assertEqual("Checkbox, needs a note", model.items[2].kindText)
    test.assertEqual(Model.NONE_HERE, Model.Editor({ requirements = requirements, rank = 3, rankNames = RANKS }).empty)
    test.assertEqual(Model.NO_RANKS, Model.Editor({ requirements = requirements, rankNames = {} }).empty)
end)

test.test("automated items carry their number, which an officer can change", function()
    local requirements, addon = newRequirements()
    local Requirements = addon.RankRequirements

    local _, reason = requirements:Add(4, "", "rank-days", "Initiate", OFFICER, NOW)
    test.assertEqual("a number of days needs to be 1 to 3650", reason)
    test.assertEqual("a level needs to be 1 to 100",
        select(2, requirements:Add(4, "", "level", "Initiate", OFFICER, NOW, 101)))
    local days = requirements:Add(4, "", "char-guild-days", "Initiate", OFFICER, NOW, 7)[1]
    local named = requirements:Add(4, "Two weeks at rank", "rank-days", "Initiate", OFFICER, NOW, 14)[1]
    local player = requirements:Add(4, "", "player-guild-days", "Initiate", OFFICER, NOW, 30)[1]
    local level = requirements:Add(4, "", "level", "Initiate", OFFICER, NOW, 50)[1]
    local plain = requirements:Add(4, "Read the rules", "check", "Initiate", OFFICER, NOW, 9)[1]
    test.assertEqual("In the guild 7 days", days.label)
    test.assertEqual("Player in the guild 30 days", player.label)
    test.assertEqual("Level 50", level.label)
    test.assertEqual(nil, plain.n, "a checkbox has no number")
    test.assertTrue(Requirements.IsAutomated("level"))
    test.assertFalse(Requirements.IsAutomated("check-note"))

    test.assertTrue(requirements:SetNumber(days.id, 10, OFFICER, NOW) ~= nil)
    test.assertEqual(10, requirements:Item(days.id).n)
    test.assertEqual("In the guild 10 days", requirements:Item(days.id).label, "a default label follows the number")
    requirements:SetNumber(named.id, 21, OFFICER, NOW)
    test.assertEqual("Two weeks at rank", requirements:Item(named.id).label, "a label the officer typed stays")
    test.assertEqual("only an automated item has a number", select(2, requirements:SetNumber(plain.id, 3, OFFICER, NOW)))
    test.assertEqual(nil, (requirements:SetNumber(level.id, 0, OFFICER, NOW)))
    test.assertEqual(nil, (requirements:SetNumber(level.id, 60, MEMBER, NOW)), "officers only")

    -- A record without its number, or a checkbox with one, is refused.
    test.assertFalse(Requirements.IsRecord({ t = "item", id = "x", rank = 4, label = "Level", kind = "level",
        position = 9, at = NOW, by = OFFICER }))
    test.assertFalse(Requirements.IsRecord({ t = "item", id = "x", rank = 4, label = "Read", kind = "check", n = 3,
        position = 9, at = NOW, by = OFFICER }))

    local model = addon.PromotionsViewModel.Editor({ requirements = requirements, rank = 4, rankNames = RANKS })
    test.assertEqual(1, #model.items, "only custom requirements are listed as items")
    test.assertEqual("Read the rules", model.items[1].label)
    test.assertFalse(model.items[1].needsNote)
    test.assertEqual(7, #model.automated, "every automatic check is listed, on or off")
    test.assertEqual("char-guild-days", model.automated[1].kind)
    test.assertEqual("Character days in guild", model.automated[1].text)
    test.assertTrue(model.automated[1].enabled)
    test.assertEqual(10, model.automated[1].n)
    test.assertEqual("Days", model.automated[1].numberText)
    test.assertEqual(21, model.automated[3].n)
    test.assertEqual("Level", model.automated[4].numberText)
    test.assertEqual("addon", model.automated[5].kind)
    test.assertEqual("Has the Guild Fellowship Addon", model.automated[5].text)
    test.assertFalse(model.automated[5].enabled)
    test.assertEqual(nil, model.automated[5].numberText, "the add-on check has no number")
    test.assertEqual("discord", model.automated[6].kind)
    test.assertEqual("Has Discord ID", model.automated[6].text)
    test.assertFalse(model.automated[6].enabled)
    test.assertEqual(nil, model.automated[6].numberText, "the Discord check has no number")
    test.assertEqual("discord-verified", model.automated[7].kind, "the Discord linked check is listed last")
    test.assertEqual("Discord linked to Battle.net", model.automated[7].text)
    test.assertEqual(nil, model.automated[7].numberText)
    test.assertEqual("Character days in guild: 10", addon.PromotionsViewModel.KindText(requirements:Item(days.id)))
end)

test.test("automatic checks turn on and off, one per rank, and a checkbox can be made to need a note", function()
    local requirements, addon = newRequirements()

    test.assertEqual("a number of days needs to be 1 to 3650",
        select(2, requirements:SetAutomated(4, "rank-days", true, nil, "Initiate", OFFICER, NOW)))
    local records = requirements:SetAutomated(4, "rank-days", true, 14, "Initiate", OFFICER, NOW)
    test.assertEqual("At this rank 14 days", records[1].label)
    local id = records[1].id
    requirements:SetAutomated(4, "rank-days", true, 30, "Initiate", OFFICER, NOW + 1)
    test.assertEqual(1, #requirements:Items(4), "turning a check on again sets its number")
    test.assertEqual(30, requirements:Item(id).n)
    test.assertEqual(nil, (requirements:SetAutomated(4, "rank-days", true, 30, "Initiate", MEMBER, NOW + 2)))

    local flag = requirements:SetAutomated(4, "addon", true, nil, "Initiate", OFFICER, NOW + 2)[1]
    test.assertEqual(nil, flag.n, "the add-on check takes no number")
    test.assertEqual("Has the Guild Fellowship Addon", flag.label)
    -- One made when it took a number of days still loads.
    test.assertTrue(addon.RankRequirements.IsRecord({ t = "item", id = "old", rank = 4,
        label = "Has the add-on (seen in 30 days)", kind = "addon", n = 30, position = 9, at = NOW, by = OFFICER }))

    local discord = requirements:SetAutomated(4, "discord", true, 30, "Initiate", OFFICER, NOW + 2)[1]
    test.assertEqual(nil, discord.n, "the Discord check takes no number")
    test.assertEqual("Has Discord ID", discord.label)
    test.assertFalse(addon.RankRequirements.IsRecord({ t = "item", id = "d", rank = 4, label = "Discord",
        kind = "discord", n = 30, position = 9, at = NOW, by = OFFICER }), "nor does a record of one")
    test.assertTrue(#requirements:SetAutomated(4, "discord", false, nil, "Initiate", OFFICER, NOW + 3) == 1)
    test.assertEqual(nil, requirements:Item(discord.id), "turning the Discord check off deletes it")

    local linked = requirements:SetAutomated(4, "discord-verified", true, nil, "Initiate", OFFICER, NOW + 3)[1]
    test.assertEqual(nil, linked.n, "the Discord linked check takes no number")
    test.assertEqual("Discord linked to Battle.net", linked.label)

    test.assertTrue(#requirements:SetAutomated(4, "rank-days", false, nil, "Initiate", OFFICER, NOW + 3) == 1)
    test.assertEqual(nil, requirements:Item(id), "turning a check off deletes it")
    test.assertEqual(0, #requirements:SetAutomated(4, "level", false, nil, "Initiate", OFFICER, NOW + 3))

    local plain = requirements:Add(4, "Write a guide", "check", "Initiate", OFFICER, NOW + 4)[1]
    test.assertTrue(requirements:SetNeedsNote(plain.id, true, OFFICER, NOW + 5) ~= nil)
    test.assertEqual("check-note", requirements:Item(plain.id).kind)
    test.assertEqual(0, #requirements:SetNeedsNote(plain.id, true, OFFICER, NOW + 6))
    test.assertEqual("only a checkbox can need a note", select(2, requirements:SetNeedsNote(flag.id, true, OFFICER, NOW)))
end)

test.test("custom requirements move past the automatic checks, which the editor lists apart", function()
    local requirements = newRequirements()
    local first = requirements:Add(4, "Read the rules", "check", "Initiate", OFFICER, NOW)[1]
    requirements:SetAutomated(4, "level", true, 20, "Initiate", OFFICER, NOW + 1)
    local second = requirements:Add(4, "Attend an event", "check", "Initiate", OFFICER, NOW + 2)[1]
    test.assertTrue(requirements:Move(second.id, -1, OFFICER, NOW + 3) ~= nil)
    local items = requirements:Items(4)
    test.assertEqual(second.id, items[1].id, "one click moves it above the next custom requirement")
    test.assertEqual(first.id, items[3].id)
end)

-- Sharing -----------------------------------------------------------------------

-- Add-ons named in `names` on one fake guild channel; timers wait for
-- `hub:runTimers()`, delivering after each.
local function newHub(names)
    local addon = load()
    local hub = { queue = {}, timers = {}, nodes = {}, sent = 0 }
    local index
    for index = 1, #names do
        local node = { key = names[index], saved = {}, changes = 0 }
        node.requirements = function()
            return addon.RankRequirements.Create(node.saved, { isOfficer = isOfficer })
        end
        node.sync = addon.RankRequirements.CreateSync({
            store = node.requirements,
            selfKey = function()
                return node.key
            end,
            senderKey = function(sender)
                return sender
            end,
            isOfficer = isOfficer,
            announce = function(message)
                hub.sent = hub.sent + 1
                table.insert(hub.queue, { from = node.key, message = message })
            end,
            after = function(_, callback)
                table.insert(hub.timers, callback)
                return true
            end,
            onChange = function()
                node.changes = node.changes + 1
            end,
        })
        hub.nodes[names[index]] = node
        table.insert(hub.nodes, node)
    end
    function hub:deliver()
        while self.queue[1] ~= nil do
            local item = table.remove(self.queue, 1)
            local nodeIndex
            for nodeIndex = 1, #self.nodes do
                self.nodes[nodeIndex].sync:OnMessage(item.message, item.from)
            end
        end
    end
    function hub:runTimers()
        self:deliver()
        while self.timers[1] ~= nil do
            table.remove(self.timers, 1)()
            self:deliver()
        end
    end
    return hub
end

-- Matching alts ------------------------------------------------------------------------

test.test("every rank but the guild master's matches alts until an officer turns it off", function()
    local requirements, addon = newRequirements()

    test.assertTrue(requirements:MatchesAlts(1))
    test.assertTrue(requirements:MatchesAlts(4))
    test.assertFalse(requirements:MatchesAlts(0), "no alt is matched to the guild master's rank")
    test.assertEqual(0, #requirements:SetMatchesAlts(2, true, OFFICER, NOW), "already on: nothing to share")

    local records = requirements:SetMatchesAlts(2, false, OFFICER, NOW)
    test.assertEqual(1, #records)
    local record = records[1]
    test.assertEqual("match", record.t)
    test.assertEqual(2, record.rank)
    test.assertEqual(false, record.on)
    test.assertEqual(NOW, record.at)
    test.assertEqual(OFFICER, record.by)
    test.assertFalse(requirements:MatchesAlts(2))
    test.assertTrue(requirements:MatchesAlts(3), "only that rank")

    test.assertTrue(requirements:SetMatchesAlts(2, true, OTHER_OFFICER, NOW)[1].at > NOW, "a later change is newer")
    test.assertTrue(requirements:MatchesAlts(2))
    test.assertEqual(nil, (requirements:SetMatchesAlts(0, false, OFFICER, NOW)))
    test.assertEqual(nil, (requirements:SetMatchesAlts(3, false, MEMBER, NOW)), "members can't change it")
    test.assertTrue(requirements:MatchesAlts(3))

    -- The editor's box follows it.
    local Model = addon.PromotionsViewModel
    test.assertTrue(Model.Editor({ requirements = requirements, rank = 2, rankNames = RANKS }).matchAlts)
    requirements:SetMatchesAlts(3, false, OFFICER, NOW + 5)
    test.assertFalse(Model.Editor({ requirements = requirements, rank = 3, rankNames = RANKS }).matchAlts)
end)

test.test("match records are officer-only and the newest wins", function()
    local requirements, addon = newRequirements()
    local function match(on, at, by)
        return { t = "match", rank = 3, on = on, at = at, by = by }
    end

    test.assertFalse(requirements:Apply(match(false, NOW, MEMBER)), "a member's record is refused")
    test.assertTrue(requirements:MatchesAlts(3))
    test.assertTrue(requirements:Apply(match(false, NOW, OFFICER)))
    test.assertFalse(requirements:MatchesAlts(3))
    test.assertFalse(requirements:Apply(match(true, NOW - 1, OTHER_OFFICER)), "an older change loses")
    test.assertFalse(requirements:MatchesAlts(3))
    test.assertTrue(requirements:Apply(match(true, NOW + 1, OTHER_OFFICER)))
    test.assertTrue(requirements:MatchesAlts(3))

    -- Badly shaped ones are refused.
    test.assertFalse(addon.RankRequirements.IsRecord(match("no", NOW, OFFICER)))
    test.assertFalse(addon.RankRequirements.IsRecord({ t = "match", rank = 0, on = false, at = NOW, by = OFFICER }))
    test.assertFalse(addon.RankRequirements.IsRecord({ t = "match", rank = 3, at = NOW, by = OFFICER }))
end)

test.test("match records are in the snapshot", function()
    local requirements = newRequirements()
    local other = newRequirements()
    requirements:Add(3, "Hi", "check", "Veteran", OFFICER, NOW)
    requirements:SetMatchesAlts(2, false, OFFICER, NOW)

    local snapshot = requirements:Snapshot()
    test.assertEqual(3, #snapshot)
    test.assertEqual("rank,match,item", snapshot[1].t .. "," .. snapshot[2].t .. "," .. snapshot[3].t)
    local index
    for index = 1, #snapshot do
        other:Apply(snapshot[index])
    end
    test.assertFalse(other:MatchesAlts(2))
end)

-- Snooze length -------------------------------------------------------------------

test.test("Not ready snoozes for 7 days until an officer sets 1 to 90 whole days for a rank", function()
    local requirements, addon = newRequirements()

    test.assertEqual(7, requirements:SnoozeDays(3))
    test.assertEqual(0, #requirements:SetSnoozeDays(3, 7, OFFICER, NOW), "already 7: nothing to share")
    local records = requirements:SetSnoozeDays(3, 14, OFFICER, NOW)
    test.assertEqual(1, #records)
    local record = records[1]
    test.assertEqual("snooze", record.t)
    test.assertEqual(3, record.rank)
    test.assertEqual(14, record.days)
    test.assertEqual(NOW, record.at)
    test.assertEqual(OFFICER, record.by)
    test.assertEqual(14, requirements:SnoozeDays(3))
    test.assertEqual(7, requirements:SnoozeDays(2), "only that rank")
    test.assertEqual(1, requirements:SetSnoozeDays(3, 1, OFFICER, NOW)[1].days)
    test.assertEqual(90, requirements:SetSnoozeDays(3, 90, OFFICER, NOW)[1].days)

    local value
    for _, value in ipairs({ 0, 91, 2.5, -3 }) do
        local refused, reason = requirements:SetSnoozeDays(3, value, OFFICER, NOW)
        test.assertEqual(nil, refused, tostring(value) .. " is refused")
        test.assertEqual("a snooze needs to be 1 to 90 whole days", reason)
    end
    test.assertEqual(nil, (requirements:SetSnoozeDays(3, nil, OFFICER, NOW)), "not a number")
    test.assertEqual(nil, (requirements:SetSnoozeDays(3, "10", OFFICER, NOW)), "text isn't a number")
    test.assertEqual(nil, (requirements:SetSnoozeDays(0, 10, OFFICER, NOW)), "not the guild master's rank")
    local refused, reason = requirements:SetSnoozeDays(3, 30, MEMBER, NOW)
    test.assertEqual(nil, refused)
    test.assertEqual("only officers can change promotion requirements", reason)
    test.assertEqual(90, requirements:SnoozeDays(3))

    -- The editor shows it.
    local Model = addon.PromotionsViewModel
    test.assertEqual(90, Model.Editor({ requirements = requirements, rank = 3, rankNames = RANKS }).snoozeDays)
    test.assertEqual(7, Model.Editor({ requirements = requirements, rank = 2, rankNames = RANKS }).snoozeDays)
end)

test.test("snooze records are officer-only, the newest wins, and they're in the snapshot", function()
    local requirements, addon = newRequirements()
    local function snooze(days, at, by)
        return { t = "snooze", rank = 3, days = days, at = at, by = by }
    end

    test.assertFalse(requirements:Apply(snooze(30, NOW, MEMBER)), "a member's record is refused")
    test.assertEqual(7, requirements:SnoozeDays(3))
    test.assertTrue(requirements:Apply(snooze(30, NOW, OFFICER)))
    test.assertFalse(requirements:Apply(snooze(3, NOW - 1, OTHER_OFFICER)), "an older change loses")
    test.assertEqual(30, requirements:SnoozeDays(3))
    test.assertTrue(requirements:Apply(snooze(3, NOW + 1, OTHER_OFFICER)))
    test.assertEqual(3, requirements:SnoozeDays(3))
    test.assertFalse(addon.RankRequirements.IsRecord(snooze(91, NOW, OFFICER)))
    test.assertFalse(addon.RankRequirements.IsRecord(snooze(1.5, NOW, OFFICER)))
    test.assertFalse(addon.RankRequirements.IsRecord({ t = "snooze", rank = 0, days = 7, at = NOW, by = OFFICER }))

    requirements:SetMatchesAlts(2, false, OFFICER, NOW)
    requirements:Add(3, "Hi", "check", "Veteran", OFFICER, NOW)
    local snapshot = requirements:Snapshot()
    test.assertEqual("rank,match,snooze,item",
        snapshot[1].t .. "," .. snapshot[2].t .. "," .. snapshot[3].t .. "," .. snapshot[4].t)
    local other = newRequirements()
    local index
    for index = 1, #snapshot do
        other:Apply(snapshot[index])
    end
    test.assertEqual(3, other:SnoozeDays(3))
end)

-- (An older add-on refuses a snooze record alone, as it does any type it
-- doesn't know: see "records of a type an add-on doesn't know".)
-- In the composed add-on -----------------------------------------------------------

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

-- The newest members' rank, the first the Requirements tab lists.
local function newest(addon)
    return addon.promotions.rankList()[1].rank
end

for profileIndex = 1, #fixtures.PROFILES do
    local profile = fixtures.PROFILES[profileIndex]
    local names = NAMES[profile]

    test.test(profile .. " officers edit requirements in Rank management, and members get them", function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        local hammer = login(profile, channel, names[2])
        settle(channel, 5)

        local model = tool.addon.promotions.editor(newest(tool.addon))
        test.assertEqual(tool.addon.PromotionsViewModel.NONE_ANYWHERE, model.empty)

        test.assertTrue(tool.addon.promotions.add(newest(tool.addon), "Attend an event", true))
        test.assertTrue(tool.addon.promotions.add(newest(tool.addon), "Read the rules", false))
        model = tool.addon.promotions.editor(newest(tool.addon))
        test.assertEqual(2, #model.items)
        test.assertTrue(tool.addon.promotions.move(model.items[2].id, -1))
        model = tool.addon.promotions.editor(newest(tool.addon))
        test.assertEqual("Attend an event", model.items[2].label)
        test.assertTrue(tool.addon.promotions.rename(model.items[2].id, "Attend a guild event"))
        settle(channel, 5)

        local memberView = hammer.addon.promotions.editor(newest(hammer.addon))
        test.assertEqual(model.rank, memberView.rank)
        test.assertEqual("Read the rules", memberView.items[1].label)
        test.assertEqual("Attend a guild event", memberView.items[2].label)
        local ok, reason = hammer.addon.promotions.add(newest(hammer.addon), "Sneaky", false)
        test.assertFalse(ok)
        test.assertEqual("only officers can change promotion requirements", reason)

        test.assertTrue(tool.addon.promotions.delete(memberView.items[1].id))
        settle(channel, 5)
        test.assertEqual(1, #hammer.addon.promotions.editor(newest(hammer.addon)).items)

        -- A member who logs in later catches up.
        channel.time = tool.time
        local late = login(profile, channel, names[2])
        test.assertEqual(0, #late.addon.promotions.editor(newest(late.addon)).items)
        settle(channel, 200)
        test.assertEqual("Attend a guild event", late.addon.promotions.editor(newest(late.addon)).items[1].label)
    end)

    test.test(profile .. " an officer sets the rank's snooze length, and members get it",
        function()
        local channel = fixtures.newChannel()
        local tool = login(profile, channel, names[1])
        local hammer = login(profile, channel, names[2])
        settle(channel, 5)
        local promotions = tool.addon.promotions
        local rank = newest(tool.addon)

        test.assertEqual(7, promotions.editor(rank).snoozeDays)
        test.assertTrue(promotions.snoozeDays(rank, "14"))
        test.assertEqual(14, promotions.editor(rank).snoozeDays)
        local ok, reason = promotions.snoozeDays(rank, "0")
        test.assertFalse(ok)
        test.assertEqual("a snooze needs to be 1 to 90 whole days", reason)
        test.assertFalse((promotions.snoozeDays(rank, "")), "a blank box is refused")
        test.assertEqual(14, promotions.editor(rank).snoozeDays)
        settle(channel, 5)

        test.assertEqual(14, hammer.addon.promotions.editor(newest(hammer.addon)).snoozeDays)
        ok, reason = hammer.addon.promotions.snoozeDays(newest(hammer.addon), "30")
        test.assertFalse(ok)
        test.assertEqual("only officers can change promotion requirements", reason)
    end)
end

test.test("a Discord check made as \"Has a Discord name set\" shows as \"Has Discord ID\", and its card is kept",
    function()
    local addon = test.newAddon("Core/SettingCards.lua", "Core/CardStore.lua", "Core/RankRequirements.lua")
    local requirements = addon.RankRequirements.Create({}, { isOfficer = function()
        return true
    end })
    local old = { t = "item", id = "d1", rank = 4, label = "Has a Discord name set", kind = "discord", position = 5,
        at = 100, by = "toolbox-area52" }
    test.assertTrue(requirements:Apply(old))

    test.assertEqual("Has Discord ID", requirements:Items(4)[1].label)
    test.assertEqual("Has Discord ID", requirements:Item("d1").label)
    test.assertEqual("discord", requirements:Item("d1").kind, "still checks the Discord ID")
    test.assertEqual("Has a Discord name set", old.label, "the record itself is left alone")
    local card = addon.RankRequirements.CardFor(old)
    test.assertEqual("Has a Discord name set", addon.RankRequirements.RecordOf(card).label)

    -- One an officer named themselves keeps its name.
    requirements:Apply({ t = "item", id = "d2", rank = 3, label = "On our Discord", kind = "discord", position = 5,
        at = 100, by = "toolbox-area52" })
    test.assertEqual("On our Discord", requirements:Item("d2").label)
end)

test.test("rank requirements: linked guilds each keep their own, named on their records and cards", function()
    local addon = test.newAddon("Core/SettingCards.lua", "Core/CardStore.lua", "Core/RankRequirements.lua",
        "Core/PromotionsViewModel.lua")
    local Requirements = addon.RankRequirements
    local hall = Requirements.Create({}, { isOfficer = isOfficer, guild = "Iron Vanguard" })
    local records = hall:Add(3, "Raided once", Requirements.KIND_CHECK, "Member", OFFICER, NOW)
    test.assertEqual("Iron Vanguard", records[1].guild)
    local card = Requirements.CardFor(records[1])
    test.assertEqual("Iron Vanguard|item:" .. records[1].id, card.s)
    test.assertEqual("Iron Vanguard", Requirements.GuildOfCard(card))
    test.assertEqual("Iron Vanguard", Requirements.RecordOf(card).guild)

    -- Our guild's, made while only one guild is linked, name none, as
    -- before.
    local ours = Requirements.Create({}, { isOfficer = isOfficer })
    records = ours:Add(3, "Raided once", Requirements.KIND_CHECK, "Member", OFFICER, NOW)
    test.assertEqual(nil, records[1].guild)
    card = Requirements.CardFor(records[1])
    test.assertEqual("item:" .. records[1].id, card.s)
    test.assertEqual(nil, Requirements.GuildOfCard(card))

    -- A card whose subject disagrees with its guild is refused.
    local named = { t = "rank", rank = 3, name = "Member", at = NOW, by = OFFICER, guild = "Iron Vanguard" }
    local forged = Requirements.CardFor(named)
    forged.s = "Knights of Camelot|rank:r3"
    test.assertEqual(nil, Requirements.RecordOf(forged))
    named.guild = "Bad|Guild"
    test.assertFalse(Requirements.IsRecord(named))

    -- The editor names the guild.
    local model = addon.PromotionsViewModel.Editor({ requirements = hall, rank = 3, rankNames = RANKS,
        guild = "Iron Vanguard" })
    test.assertEqual("Promotes to Veteran in Iron Vanguard", model.nextText)
    test.assertEqual(addon.PromotionsViewModel.IN_GUILD, model.guildText)
    test.assertEqual(nil, addon.PromotionsViewModel.Editor({ requirements = hall, rank = 3, rankNames = RANKS })
        .guildText)
end)

test.test("rank requirements: at least rank X in guild G names its guild and rank, and the editor offers it when linked",
    function()
        local addon = test.newAddon("Core/SettingCards.lua", "Core/CardStore.lua", "Core/RankRequirements.lua",
            "Core/PromotionsViewModel.lua")
        local Requirements = addon.RankRequirements
        local Model = addon.PromotionsViewModel
        local hall = Requirements.Create({}, { isOfficer = isOfficer, guild = "Iron Vanguard" })
        local kind = Requirements.KIND_GUILD_RANK

        test.assertEqual("pick a guild", select(2, hall:SetAutomated(3, kind, true, 2, "Member", OFFICER, NOW)))
        local records = hall:SetAutomated(3, kind, true, 2, "Member", OFFICER, NOW, "Asgard's Guild",
            "Disciple in Asgard's Guild")
        local item = hall:ItemOfKind(3, kind)
        test.assertEqual("Asgard's Guild", item.inGuild)
        test.assertEqual(2, item.n)
        test.assertEqual("Disciple in Asgard's Guild", item.label, "what Due's waiting text names")
        test.assertEqual("Asgard's Guild", Requirements.RecordOf(Requirements.CardFor(records[1])).inGuild,
            "it syncs like the rest")

        hall:SetAutomated(3, kind, true, 1, "Member", OFFICER, NOW + 1, "Asgard's Guild", "Officer in Asgard's Guild")
        test.assertEqual(1, hall:ItemOfKind(3, kind).n)
        test.assertEqual("Officer in Asgard's Guild", hall:ItemOfKind(3, kind).label)
        test.assertEqual("a rank needs to be 0 to 9",
            select(2, hall:SetAutomated(3, kind, true, 12, "Member", OFFICER, NOW + 2, "Asgard's Guild")))
        test.assertFalse(Requirements.IsRecord({ t = "item", id = "x", rank = 3, label = "x", kind = kind, n = 1,
            position = 1, at = NOW, by = OFFICER }), "it needs its guild")
        test.assertFalse(Requirements.IsRecord({ t = "item", id = "x", rank = 3, label = "x", kind = "level", n = 1,
            position = 1, at = NOW, by = OFFICER, inGuild = "Asgard's Guild" }), "only it names one")

        -- The editor: only with linked guilds; defaults to the home guild,
        -- else the first other guild; G's own ranks.
        local names = { ["Asgard's Guild"] = { "Thane", "Officer", "Disciple", "Member" }, ["Iron Vanguard"] = RANKS }
        local function editor(requirements, home)
            return Model.Editor({ requirements = requirements, rank = 3, rankNames = RANKS, guild = "Iron Vanguard",
                guilds = { "Iron Vanguard", "Asgard's Guild", "Hall" }, home = home,
                rankNamesIn = function(guild)
                    return names[guild] or {}
                end })
        end
        local function lineOf(model)
            local _, line
            for _, line in ipairs(model.automated) do
                if line.kind == kind then
                    return line
                end
            end
        end
        local fresh = Requirements.Create({}, { isOfficer = isOfficer })
        test.assertEqual(nil, lineOf(Model.Editor({ requirements = fresh, rank = 3, rankNames = RANKS })),
            "one guild: as today")
        local line = lineOf(editor(fresh))
        test.assertFalse(line.enabled)
        test.assertEqual("Asgard's Guild", line.inGuild, "the first other guild")
        test.assertEqual("Member", line.rankText, "its lowest rank to start")
        test.assertEqual("Thane,Officer,Disciple,Member", (function()
            local texts = {}
            local _, choice
            for _, choice in ipairs(line.ranks) do
                table.insert(texts, choice.text)
            end
            return table.concat(texts, ",")
        end)())
        line = lineOf(editor(fresh, "Hall"))
        test.assertEqual("Hall", line.inGuild, "the home guild")
        test.assertEqual(Model.RANKS_UNKNOWN, line.rankText, "Hall's ranks aren't known yet")
        test.assertEqual(0, #line.ranks)

        line = lineOf(editor(hall, "Hall"))
        test.assertTrue(line.enabled)
        test.assertEqual("Asgard's Guild", line.inGuild, "a saved check keeps its guild")
        test.assertEqual("Officer", line.rankText)

        -- Unlinked: the saved check stays, so it can be turned off, with no
        -- guild to pick.
        line = lineOf(Model.Editor({ requirements = hall, rank = 3, rankNames = RANKS }))
        test.assertTrue(line.enabled)
        test.assertEqual("Asgard's Guild", line.inGuild)
        test.assertEqual(nil, line.guilds)
    end)

test.test("rank requirements: placement rules per rank, an empty one no limit, travel on the same cards", function()
    local addon = test.newAddon("Core/SettingCards.lua", "Core/CardStore.lua", "Core/RankRequirements.lua")
    local Requirements = addon.RankRequirements
    local hall = Requirements.Create({}, { isOfficer = isOfficer, guild = "Iron Vanguard" })

    test.assertEqual(nil, next(hall:Placement()), "no limits to start")
    local records = hall:SetPlacement(3, "alts", 1, OFFICER, NOW)
    hall:SetPlacement(3, "mainDays", 120, OFFICER, NOW + 1)
    test.assertEqual(1, hall:Placement()[3].alts)
    test.assertEqual(120, hall:Placement()[3].mainDays)
    test.assertEqual(nil, hall:Placement()[3].altDays)
    local card = Requirements.CardFor(records[1])
    test.assertEqual("Iron Vanguard|place:r3", card.s)
    local other = Requirements.Create({}, { isOfficer = isOfficer })
    test.assertTrue(other:Apply(Requirements.RecordOf(card), true))
    test.assertEqual(1, other:Placement()[3].alts, "it syncs like requirements")

    hall:SetPlacement(3, "alts", nil, OFFICER, NOW + 2)
    hall:SetPlacement(3, "mainDays", nil, OFFICER, NOW + 3)
    test.assertEqual(nil, hall:Placement()[3], "every box empty: no rule")
    test.assertEqual("days need to be 1 to 3650, or empty for no limit",
        select(2, hall:SetPlacement(3, "altDays", 0, OFFICER, NOW + 4)))
    test.assertEqual(nil, hall:SetPlacement(3, "alts", 2, MEMBER, NOW + 5), "officers only")
    test.assertEqual(0, #hall:SetPlacement(3, "alts", nil, OFFICER, NOW + 6), "unchanged: nothing to share")
end)
