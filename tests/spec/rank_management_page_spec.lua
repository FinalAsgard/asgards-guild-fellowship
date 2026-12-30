local test = require("tests.test_helper")
local fakeFrames = require("tests.fake_frames")

-- The Rank management page on fake frames, over a Due list held here.
local function setup()
    local addon = test.newAddon("Core/ListWindow.lua", "Core/RankUpViewModel.lua", "Core/LfgHistoryView.lua",
        "Adapters/Theme.lua", "Adapters/Widgets.lua", "Adapters/PlayerDetailPanel.lua", "Core/RankRequirements.lua",
        "Adapters/RequirementsEditor.lua", "Adapters/PlacementView.lua",
        "Adapters/RankManagementPage.lua")
    local environment = fakeFrames.install({})
    local ui = addon.Widgets.Create(environment)
    local content = environment.CreateFrame("Frame")
    local world = { addon = addon, searches = {}, snoozed = {}, ranks = {}, ticks = {}, missings = {},
        missingRanks = {}, filters = {}, edits = {}, details = {}, sorts = {}, whispers = {}, invites = {} }
    -- All players, soonest first.
    world.players = {
        { playerId = 1, key = "toolbox", name = "TheTool", status = "Ready", statusText = "Ready",
            rankText = "→ Member" },
        { playerId = 3, key = "nap", name = "Nap", status = "Snoozed", rankText = "→ Member",
            statusText = "Snoozed until 2026-12-04 by Toolbox" },
        { playerId = 4, key = "fresh", name = "Fresh", status = "Not yet", rankText = "→ Member",
            statusText = "Not yet: 5 days" },
        { playerId = 5, key = "boss", name = "Boss", status = "No requirements", statusText = "No requirements" },
    }
    world.rows = {
        { playerId = 1, key = "toolbox", name = "TheTool", status = "Ready", rankText = "→ Member",
            promoteText = "Toolbox, Hammer" },
        { playerId = 2, key = "bolt", name = "Bolt", status = "Due", rankText = "→ Veteran",
            waitingText = "Discord name · Interview" },
    }
    world.page = addon.RankManagementPage.Create(content, ui, {
        model = function(search, rank, missing, sortBy, sortAscending)
            table.insert(world.sorts, sortBy and (sortBy .. (sortAscending and " up" or "")) or "none")
            table.insert(world.searches, search)
            table.insert(world.ranks, rank or "any")
            table.insert(world.missings, missing or "none")
            if rank ~= nil then
                return world.grid(rank)
            end
            local rows = {}
            local _, row
            for _, row in ipairs(world.rows) do
                if string.find(string.lower(row.name), string.lower(search), 1, true) then
                    table.insert(rows, row)
                end
            end
            return { rows = rows, count = #world.rows, footer = "1 Ready · 1 Due · Promotion happens on the guild roster." }
        end,
        onSnooze = function(key)
            table.insert(world.snoozed, key)
            if world.refuse ~= nil then
                return false, world.refuse
            end
            local index
            for index = #world.rows, 1, -1 do
                if world.rows[index].key == key then
                    table.remove(world.rows, index)
                end
            end
            return true
        end,
        onError = function(text)
            world.error = text
        end,
        -- The row menu: TheTool is online as their alt Hammer, the rest offline.
        reach = function(playerId)
            local mains = { "Toolbox", "Bolt", "Nap", "Fresh", "Boss" }
            return { online = playerId == 1 and "Hammer" or nil, main = mains[playerId], snoozeDays = 7 }
        end,
        onWhisper = function(target)
            table.insert(world.whispers, target)
        end,
        onInvite = function(target)
            table.insert(world.invites, target)
        end,
        targets = function()
            return { { text = "All ranks" }, { rank = 3, text = "→ Member" }, { rank = 2, text = "→ Veteran" } }
        end,
        players = function(search, filter)
            table.insert(world.filters, filter)
            local rows = {}
            local _, row
            for _, row in ipairs(world.players) do
                local kept = filter == "all" or (filter == "snoozed" and row.status == "Snoozed")
                    or (filter == "notyet" and row.status == "Not yet")
                if kept and string.find(string.lower(row.name), string.lower(search), 1, true) then
                    table.insert(rows, row)
                end
            end
            return { rows = rows, count = #world.players, snoozed = 1, notYet = 1 }
        end,
        requirements = {
            ranks = function()
                return {
                    { rank = 4, text = "→ Member", count = 0, countText = "None" },
                    { rank = 3, text = "→ Veteran", count = 2, countText = "2 requirements" },
                }
            end,
            view = function(rank)
                table.insert(world.edits, "view " .. rank)
                local automated = {
                    { kind = "char-guild-days", text = "Character days in guild", enabled = rank == 3,
                        n = rank == 3 and 14 or nil, numberText = "Days" },
                    { kind = "addon", text = "Has the Guild Fellowship Addon", enabled = false },
                }
                if world.guildRank ~= nil then
                    table.insert(automated, world.guildRank)
                end
                local items = {}
                if rank == 3 then
                    items = {
                        { id = "rules", label = "Read the rules", kindText = "Checkbox", canUp = false, canDown = true },
                        { id = "interview", label = "Interview", kindText = "Checkbox, needs a note", canUp = true,
                            canDown = false },
                    }
                end
                return { rank = rank, rankText = "Member (rank " .. rank .. ")", nextText = "Promotes to Veteran",
                    automated = automated, items = items, empty = items[1] == nil and "No custom requirements." or nil,
                    matchAlts = rank == 3, snoozeDays = 7 }
            end,
            add = function(rank, label, needsNote)
                table.insert(world.edits, "add " .. rank .. " " .. label .. " " .. tostring(needsNote))
                return true
            end,
            rename = function(rank, id, label)
                table.insert(world.edits, "rename " .. rank .. " " .. id .. " " .. label)
                return true
            end,
            automated = function(rank, kind, enabled, n, inGuild)
                table.insert(world.edits, "automated " .. rank .. " " .. kind .. " " .. tostring(enabled) .. " "
                    .. tostring(n) .. (inGuild and (" " .. inGuild) or ""))
                return world.refuse == nil, world.refuse
            end,
            matchAlts = function(rank, on)
                table.insert(world.edits, "matchAlts " .. rank .. " " .. tostring(on))
                return true
            end,
            snoozeDays = function(rank, days)
                table.insert(world.edits, "snoozeDays " .. rank .. " " .. days)
                return true
            end,
            move = function(rank, id, step)
                table.insert(world.edits, "move " .. rank .. " " .. id .. " " .. step)
                return true
            end,
            delete = function(rank, id)
                table.insert(world.edits, "delete " .. rank .. " " .. id)
                return true
            end,
            onError = function(text)
                world.error = text
            end,
        },
        missing = function(rank)
            table.insert(world.missingRanks, rank or "any")
            if rank == 3 then
                return { { rank = 3, id = "level", label = "Level 70", text = "Level 70" },
                    { rank = 3, id = "rules", label = "Read the rules", text = "Read the rules" } }
            end
            return { { rank = 3, id = "level", label = "Level 70", text = "Level 70 (→ Member)" },
                { rank = 2, id = "raids", label = "Raid ready", text = "Raid ready (→ Veteran)" } }
        end,
        -- The player panel's view: each player's name, and a checklist with
        -- the rules check.
        detail = function(playerId)
            local player
            local _, row
            for _, row in ipairs(world.players) do
                if row.playerId == playerId then
                    player = row
                end
            end
            for _, row in ipairs(world.rows) do
                if row.playerId == playerId then
                    player = row
                end
            end
            if player == nil then
                return nil
            end
            table.insert(world.details, playerId)
            return {
                playerId = playerId,
                header = { name = player.name, mainName = player.name, key = player.key },
                characters = { { key = player.key, name = player.name, isMain = true } },
                tiles = {},
                rank = { key = player.key, status = player.status, statusText = player.status,
                    rankText = player.rankText, promoteText = player.promoteText, editable = true,
                    items = { { id = "rules", label = "Read the rules", check = true,
                        checked = world.checked == true, state = world.checked and "ticked" or "unticked",
                        detail = "" } } },
            }
        end,
        -- Linked guilds: none until a spec sets world.guilds.
        guilds = function()
            return world.guilds, world.picked
        end,
        onPickGuild = function(name)
            world.picked = name
        end,
        onTick = function(key, item, ticked, note)
            table.insert(world.ticks, { key = key, item = item, ticked = ticked, note = note })
            if world.refuse ~= nil then
                return false, world.refuse
            end
            if item == "interview" then
                world.note = ticked and note or nil
            elseif item == "level" then
                world.overridden = ticked
            else
                world.checked = ticked
            end
            return true
        end,
    })
    -- The grid for → Member: an automated column and an officer check.
    function world.grid(rank)
        if rank ~= 3 then
            return { rows = {}, count = 0, footer = "", columns = {} }
        end
        return {
            count = 1,
            footer = "0 Ready · 1 Due",
            columns = {
                { id = "days", label = "In the guild 7 days", check = false },
                { id = "level", label = "Level 70", check = false, numeric = true },
                { id = "rules", label = "Read the rules", check = true },
                { id = "interview", label = "Interview", check = true },
            },
            rows = { { playerId = 2, key = "bolt", name = "Bolt", status = "Due", rankText = "→ Member",
                waitingText = "Level 70 · Read the rules",
                cells = {
                    { id = "days", state = "met", text = "≈44 d" },
                    world.overridden and { id = "level", state = "overridden", text = "met by override" }
                        or { id = "level", state = "missing", text = "level 66" },
                    { id = "rules", check = true, checked = world.checked == true,
                        state = world.checked and "ticked" or "unticked", text = world.checked and "by Toolbox" or "" },
                    { id = "interview", check = true, needsNote = true, checked = world.note ~= nil,
                        state = world.note and "ticked" or "unticked",
                        text = world.note and ("\"" .. world.note .. "\"") or "" },
                } } },
        }
    end
    world.page:Refresh()
    return world
end

-- The shown rows, by player id.
local function shown(world)
    local rows = {}
    local _, frame
    for _, frame in ipairs(world.page.list:Shown()) do
        if frame.shown then
            table.insert(rows, frame)
        end
    end
    table.sort(rows, function(a, b)
        return a.entry.playerId < b.entry.playerId
    end)
    return rows
end

test.test("rank management page: opens on Due, a row per player with the rank promoted to", function()
    local world = setup()
    local rows = shown(world)

    test.assertEqual("due", world.page.tabs:Selected())
    test.assertEqual(2, #rows)
    test.assertEqual("TheTool  |cff9d9d9d→ Member|r", rows[1].name.text)
    test.assertEqual("Ready", rows[1].status.text)
    test.assertEqual("Promote: Toolbox, Hammer", rows[1].sub.text)
    test.assertEqual("Bolt  |cff9d9d9d→ Veteran|r", rows[2].name.text)
    test.assertEqual("Due", rows[2].status.text)
    test.assertEqual("Waiting on: Discord name · Interview", rows[2].sub.text)
    test.assertEqual("1 Ready · 1 Due · Promotion happens on the guild roster.", world.page.footer.text)
    test.assertFalse(world.page.empty.shown)
end)

test.test("rank management page: search narrows the list", function()
    local world = setup()
    local box = world.page.search.box
    box:SetText("bol")
    box.scripts.OnTextChanged(box, true)

    test.assertEqual("bol", world.searches[#world.searches])
    local rows = shown(world)
    test.assertEqual(1, #rows)
    test.assertEqual("Due", rows[1].status.text)

    box:SetText("zzz")
    box.scripts.OnTextChanged(box, true)
    test.assertTrue(world.page.empty.shown)
    test.assertEqual(world.addon.RankManagementPage.NO_MATCHES, world.page.empty.text)
end)

test.test("rank management page: with nobody due, it says so", function()
    local world = setup()
    world.rows = {}
    world.page:Refresh()

    test.assertTrue(world.page.empty.shown)
    test.assertEqual(world.addon.RankManagementPage.EMPTY, world.page.empty.text)
end)

test.test("rank management page: rows have no Snooze; a Due player is snoozed from the panel", function()
    local world = setup()
    local rows = shown(world)
    test.assertEqual(nil, rawget(rows[2], "snooze"))

    -- TheTool is Ready: no Snooze on their panel.
    test.assertFalse(world.page.detail.snooze.shown)
    rows[2].scripts.OnClick(rows[2], "LeftButton")
    local snooze = world.page.detail.snooze
    test.assertTrue(snooze.shown)
    snooze.scripts.OnClick(snooze, "LeftButton")
    test.assertEqual("bolt", world.snoozed[1])
    -- The list is built again without them.
    test.assertEqual(1, #shown(world))
end)

test.test("rank management page: a refused snooze says why", function()
    local world = setup()
    world.refuse = "only officers can snooze a promotion check"
    local row = shown(world)[2]
    row.scripts.OnClick(row, "LeftButton")
    local snooze = world.page.detail.snooze
    snooze.scripts.OnClick(snooze, "LeftButton")

    test.assertEqual("Bolt's snooze wasn't changed: only officers can snooze a promotion check.", world.error)
    test.assertEqual("Bolt", shown(world)[2].entry.name, "still on Due")
end)

test.test("rank management page: an update keeps All players' count current from Due", function()
    local world = setup()
    test.assertEqual("All players (4)", world.page.tabs.tabs[2].label.text)
    table.insert(world.players, { playerId = 6, key = "newbie", name = "Newbie", status = "Not yet",
        statusText = "Not yet: 7 days" })

    world.page:Update()
    test.assertEqual("due", world.page.tabs:Selected())
    test.assertEqual("All players (5)", world.page.tabs.tabs[2].label.text)
end)

test.test("rank management page: a Match row lists the characters to bring up", function()
    local world = setup()
    world.rows = { { playerId = 3, key = "boss", name = "Boss", status = "Match", rankText = "→ Veteran",
        promoteText = "Grunt, Peon" } }
    world.page:Refresh()
    local row = shown(world)[1]

    test.assertEqual("Match", row.status.text)
    test.assertEqual("Boss  |cff9d9d9d→ Veteran|r", row.name.text)
    test.assertEqual("Promote: Grunt, Peon", row.sub.text)
end)

-- Promote to and the grid -----------------------------------------------------------

local function click(button)
    button.scripts.OnClick(button, "LeftButton")
end

local function pick(world, row)
    click(world.page.picker)
    click(world.page.menu.rows[row])
end

test.test("rank management page: Promotions for lists All ranks and the ranks, and picking one asks for that rank", function()
    local world = setup()
    test.assertEqual("Promotions for: All ranks", world.page.picker.label.text)
    test.assertFalse(world.page.header.shown)

    click(world.page.picker)
    local menu = world.page.menu
    test.assertEqual("All ranks", menu.rows[1].label.text)
    test.assertEqual("→ Member", menu.rows[2].label.text)
    test.assertEqual("→ Veteran", menu.rows[3].label.text)
    click(menu.rows[2])

    test.assertEqual(3, world.ranks[#world.ranks])
    test.assertEqual("Promotions for: Member", world.page.picker.label.text)
    test.assertTrue(world.page.header.shown)

    pick(world, 1)
    test.assertEqual("any", world.ranks[#world.ranks])
    test.assertFalse(world.page.header.shown)
    test.assertEqual(2, #shown(world))
end)

test.test("rank management page: a picked rank shows a column per requirement, headed by its label", function()
    local world = setup()
    pick(world, 2)
    local labels = world.page.header.labels

    test.assertEqual("In the guild 7 days", labels[1].text)
    test.assertEqual("Level 70", labels[2].text)
    test.assertEqual("Read the rules", labels[3].text)
    local row = shown(world)[1]
    test.assertEqual("≈44 d", row.cells[1].text.text)
    test.assertTrue(row.cells[1].text.shown)
    test.assertFalse(row.cells[1].box.shown)
    test.assertEqual("level 66", row.cells[2].text.text)
    test.assertTrue(row.cells[3].box.shown)
    test.assertEqual("", row.cells[3].text.text)
    test.assertFalse(row.cells[3].box:IsChecked())
end)

test.test("rank management page: met and missing cells are colored apart", function()
    local world = setup()
    pick(world, 2)
    local row = shown(world)[1]

    test.assertEqual("green", row.cells[1].color)
    test.assertEqual("red", row.cells[2].color)
end)

test.test("rank management page: an officer check ticks and unticks at once, with no confirm", function()
    local world = setup()
    pick(world, 2)
    local box = shown(world)[1].cells[3].box
    click(box)

    test.assertEqual(1, #world.ticks)
    test.assertEqual("bolt", world.ticks[1].key)
    test.assertEqual("rules", world.ticks[1].item)
    test.assertTrue(world.ticks[1].ticked)
    -- Built again from the saved tick.
    box = shown(world)[1].cells[3].box
    test.assertTrue(box:IsChecked())

    click(box)
    test.assertFalse(world.ticks[2].ticked)
    test.assertFalse(shown(world)[1].cells[3].box:IsChecked())
end)

test.test("rank management page: a refused tick says why and leaves the box as it was", function()
    local world = setup()
    pick(world, 2)
    world.refuse = "only officers can tick promotion requirements"
    click(shown(world)[1].cells[3].box)

    test.assertEqual("Bolt's Read the rules wasn't ticked: only officers can tick promotion requirements.",
        world.error)
    test.assertFalse(shown(world)[1].cells[3].box:IsChecked())
end)

test.test("rank management page: a rank nobody is up for says so", function()
    local world = setup()
    pick(world, 3)

    test.assertTrue(world.page.empty.shown)
    test.assertEqual("Nobody is up for → Veteran right now.", world.page.empty.text)
end)

test.test("rank management page: leaving the grid hides the cells", function()
    local world = setup()
    pick(world, 2)
    pick(world, 1)
    local _, row
    for _, row in ipairs(shown(world)) do
        local _, cell
        for _, cell in ipairs(row.cells) do
            test.assertFalse(cell.shown)
        end
    end
end)

-- Notes and overrides ---------------------------------------------------------------

test.test("rank management page: a ticked check shows who ticked it beside the box", function()
    local world = setup()
    pick(world, 2)
    click(shown(world)[1].cells[3].box)
    local cell = shown(world)[1].cells[3]

    test.assertTrue(cell.text.shown)
    test.assertEqual("by Toolbox", cell.text.text)
end)

test.test("rank management page: ticking a check that needs a note asks for it, and Save ticks it with the note", function()
    local world = setup()
    pick(world, 2)
    click(shown(world)[1].cells[4].box)
    local prompt = world.page.prompt

    test.assertTrue(prompt:IsOpen())
    test.assertEqual("Interview for Bolt", prompt.title.text)
    test.assertEqual(0, #world.ticks)
    prompt.single:SetValue("Talked on Discord")
    click(prompt.save)

    test.assertEqual("interview", world.ticks[1].item)
    test.assertTrue(world.ticks[1].ticked)
    test.assertEqual("Talked on Discord", world.ticks[1].note)
    local cell = shown(world)[1].cells[4]
    test.assertTrue(cell.box:IsChecked())
    test.assertEqual("\"Talked on Discord\"", cell.text.text)

    -- Unticking it needs no note.
    click(cell.box)
    test.assertFalse(prompt:IsOpen())
    test.assertFalse(world.ticks[2].ticked)
end)

test.test("rank management page: Cancel on the note leaves the check unticked", function()
    local world = setup()
    pick(world, 2)
    click(shown(world)[1].cells[4].box)
    click(world.page.prompt.cancel)

    test.assertEqual(0, #world.ticks)
    test.assertFalse(shown(world)[1].cells[4].box:IsChecked())
end)

test.test("rank management page: right-clicking a failed automated cell overrides it, with an optional reason", function()
    local world = setup()
    pick(world, 2)
    local cell = shown(world)[1].cells[2]
    cell.scripts.OnClick(cell, "RightButton")
    local menu = world.page.menu

    test.assertTrue(menu:IsOpen())
    test.assertEqual("Override as met...", menu.rows[1].label.text)
    click(menu.rows[1])
    test.assertTrue(world.page.prompt:IsOpen())
    world.page.prompt.single:SetValue("Levels on an alt")
    click(world.page.prompt.save)

    test.assertEqual("level", world.ticks[1].item)
    test.assertTrue(world.ticks[1].ticked)
    test.assertEqual("Levels on an alt", world.ticks[1].note)
    cell = shown(world)[1].cells[2]
    test.assertEqual("met by override", cell.text.text)
    test.assertEqual("gold", cell.color)
end)

test.test("rank management page: Remove override takes the override back", function()
    local world = setup()
    world.overridden = true
    pick(world, 2)
    local cell = shown(world)[1].cells[2]
    cell.scripts.OnClick(cell, "RightButton")

    test.assertEqual("Remove override", world.page.menu.rows[1].label.text)
    click(world.page.menu.rows[1])
    test.assertFalse(world.ticks[1].ticked)
    test.assertEqual("level 66", shown(world)[1].cells[2].text.text)
end)

test.test("rank management page: a met automated cell and a check box have no right-click menu", function()
    local world = setup()
    pick(world, 2)
    local row = shown(world)[1]
    row.cells[1].scripts.OnClick(row.cells[1], "RightButton")
    test.assertFalse(world.page.menu:IsOpen())
    row.cells[3].scripts.OnClick(row.cells[3], "RightButton")
    test.assertFalse(world.page.menu:IsOpen())
end)

-- The Missing filter ----------------------------------------------------------------

local function filter(world, row)
    click(world.page.missingPicker)
    click(world.page.menu.rows[row])
end

test.test("rank management page: Missing lists the picked rank's requirements, or every rank's for Any rank", function()
    local world = setup()
    click(world.page.missingPicker)
    test.assertEqual("any", world.missingRanks[1])
    test.assertEqual("Level 70 (→ Member)", world.page.menu.rows[1].label.text)
    test.assertEqual("Raid ready (→ Veteran)", world.page.menu.rows[2].label.text)

    pick(world, 2)
    click(world.page.missingPicker)
    test.assertEqual(3, world.missingRanks[2])
    test.assertEqual("Level 70", world.page.menu.rows[1].label.text)
    test.assertEqual("Read the rules", world.page.menu.rows[2].label.text)
end)

test.test("rank management page: choosing a Missing requirement filters the list and shows a chip that clears it", function()
    local world = setup()
    test.assertFalse(world.page.chip.shown)
    filter(world, 1)

    test.assertEqual("level", world.missings[#world.missings].id)
    test.assertEqual(3, world.missings[#world.missings].rank)
    test.assertTrue(world.page.chip.shown)
    test.assertEqual("Missing: Level 70 (→ Member)", world.page.chip.label.text)

    click(world.page.chip.clear)
    test.assertEqual("none", world.missings[#world.missings])
    test.assertFalse(world.page.chip.shown)
end)

test.test("rank management page: in the grid the filtered requirement's header is highlighted", function()
    local world = setup()
    pick(world, 2)
    filter(world, 1)
    local labels = world.page.header.labels

    test.assertTrue(labels[2].highlighted)
    test.assertFalse(labels[1].highlighted)
    test.assertFalse(labels[3].highlighted)

    click(world.page.chip.clear)
    test.assertFalse(labels[2].highlighted)
end)

test.test("rank management page: picking another rank drops a filter of a different rank, Any rank keeps it", function()
    local world = setup()
    pick(world, 2)
    filter(world, 2)
    pick(world, 1)
    test.assertEqual("rules", world.missings[#world.missings].id)
    test.assertTrue(world.page.chip.shown)

    pick(world, 3)
    test.assertEqual("none", world.missings[#world.missings])
    test.assertFalse(world.page.chip.shown)
end)

test.test("rank management page: nobody missing the filtered requirement says so", function()
    local world = setup()
    pick(world, 3)
    filter(world, 2)

    test.assertTrue(world.page.empty.shown)
    test.assertEqual("Nobody due is missing that.", world.page.empty.text)
end)

-- All players -----------------------------------------------------------------------

local function allTab(world)
    local tab = world.page.tabs.tabs[2]
    click(tab)
end

local function shownInOrder(world)
    local rows = {}
    local _, frame
    for _, frame in ipairs(world.page.list:Shown()) do
        if frame.shown then
            table.insert(rows, frame)
        end
    end
    return rows
end

test.test("rank management page: the All players tab is labelled with the player count", function()
    local world = setup()
    test.assertEqual("All players (4)", world.page.tabs.tabs[2].label.text)
    test.assertTrue(world.page.picker.shown)
    test.assertFalse(world.page.filterBar.shown)
end)

test.test("rank management page: All players lists every player with its status in words", function()
    local world = setup()
    allTab(world)
    local rows = shownInOrder(world)

    test.assertEqual("all", world.page.tabs:Selected())
    test.assertEqual(4, #rows)
    test.assertEqual("TheTool  |cff9d9d9d→ Member|r", rows[1].name.text)
    test.assertEqual("Ready", rows[1].status.text)
    test.assertEqual("Snoozed", rows[2].status.text)
    test.assertEqual("Snoozed until 2026-12-04 by Toolbox", rows[2].sub.text)
    test.assertEqual("Not yet: 5 days", rows[3].sub.text)
    test.assertEqual("Boss", rows[4].name.text)
    test.assertEqual("No requirements", rows[4].sub.text)
    test.assertEqual("4 players · 1 snoozed · 1 not yet", world.page.footer.text)
    -- Due's controls give way to the status filter.
    test.assertFalse(world.page.picker.shown)
    test.assertFalse(world.page.missingPicker.shown)
    test.assertTrue(world.page.filterBar.shown)
end)

test.test("rank management page: a Not yet player on All players has no Snooze, even for an officer", function()
    local world = setup()
    allTab(world)
    local row = shownInOrder(world)[3]
    test.assertEqual("Not yet", world.players[3].status)
    row.scripts.OnClick(row, "LeftButton")

    test.assertFalse(world.page.detail.snooze.shown)
end)

test.test("rank management page: All players' filter offers All, Snoozed and Not yet", function()
    local world = setup()
    allTab(world)
    local buttons = world.page.filterBar.buttons

    test.assertEqual("All", buttons[1].label.text)
    test.assertEqual("Snoozed", buttons[2].label.text)
    test.assertEqual("Not yet", buttons[3].label.text)
    click(buttons[2])
    test.assertEqual("snoozed", world.filters[#world.filters])
    local rows = shownInOrder(world)
    test.assertEqual(1, #rows)
    test.assertEqual("Nap  |cff9d9d9d→ Member|r", rows[1].name.text)

    click(buttons[3])
    test.assertEqual("Fresh  |cff9d9d9d→ Member|r", shownInOrder(world)[1].name.text)
end)

test.test("rank management page: back on Due, the list is Due's again", function()
    local world = setup()
    allTab(world)
    click(world.page.tabs.tabs[1])

    test.assertEqual(2, #shown(world))
    test.assertTrue(world.page.picker.shown)
    test.assertFalse(world.page.filterBar.shown)
    test.assertEqual("1 Ready · 1 Due · Promotion happens on the guild roster.", world.page.footer.text)
end)

-- Requirements ----------------------------------------------------------------------

local function requirementsTab(world)
    click(world.page.tabs.tabs[3])
    return world.page.editor
end

-- The last change asked for (or "view <rank>" when it's only been shown).
local function lastEdit(world)
    local index
    for index = #world.edits, 1, -1 do
        if string.find(world.edits[index], "view ", 1, true) ~= 1 then
            return world.edits[index]
        end
    end
    return world.edits[#world.edits]
end

test.test("rank management page: Requirements lists the ranks by the rank promoted to, with their counts", function()
    local world = setup()
    local editor = requirementsTab(world)

    test.assertEqual("Requirements", world.page.tabs.tabs[3].label.text)
    test.assertFalse(world.page.search.shown)
    test.assertFalse(world.page.list.shown)
    test.assertEqual("→ Member", editor.rankRows[1].label.text)
    test.assertEqual("None", editor.rankRows[1].count.text)
    test.assertEqual("→ Veteran", editor.rankRows[2].label.text)
    test.assertEqual("2 requirements", editor.rankRows[2].count.text)
    -- It opens on the first rank that has requirements.
    test.assertTrue(editor.rankRows[2].selected)
    test.assertEqual("→ Veteran", editor.title.text)

    click(editor.rankRows[1])
    test.assertTrue(editor.rankRows[1].selected)
    test.assertEqual("view 4", lastEdit(world))
    test.assertEqual("No custom requirements.", editor.noChecks.text)

    -- Back on Due, the list is back.
    click(world.page.tabs.tabs[1])
    test.assertTrue(world.page.search.shown)
    test.assertTrue(world.page.list.shown)
end)

test.test("rank management page: an automated check is a switch with its number", function()
    local world = setup()
    local editor = requirementsTab(world)
    local days, addonCheck = editor.automatedRows[1], editor.automatedRows[2]

    test.assertTrue(days.toggle:IsOn())
    test.assertEqual("Days", days.number.text)
    test.assertEqual(14, days.stepper:GetValue())
    test.assertFalse(addonCheck.stepper.shown, "the add-on check takes no number")

    days.stepper:Step(1)
    test.assertEqual("automated 3 char-guild-days true 15", lastEdit(world))
    click(days.toggle)
    test.assertEqual("automated 3 char-guild-days false 14", lastEdit(world))
    click(addonCheck.toggle)
    test.assertEqual("automated 3 addon true nil", lastEdit(world))

    world.refuse = "only officers can change promotion requirements"
    click(addonCheck.toggle)
    test.assertEqual("The requirements weren't changed: only officers can change promotion requirements.",
        world.error)
end)

test.test("rank management page: a number set while its check is off waits through a refresh for the switch", function()
    local world = setup()
    local editor = requirementsTab(world)
    click(editor.rankRows[1])
    local days = editor.automatedRows[1]
    test.assertFalse(days.toggle:IsOn())
    local start = days.stepper:GetValue()

    days.stepper:Step(1)
    test.assertEqual("view 4", lastEdit(world), "nothing saved while it's off")
    editor:Refresh()
    test.assertEqual(start + 1, days.stepper:GetValue())

    click(days.toggle)
    test.assertEqual("automated 4 char-guild-days true " .. (start + 1), lastEdit(world))
end)

test.test("rank management page: Add saves to the rank shown when it was clicked", function()
    local world = setup()
    local editor = requirementsTab(world)
    click(editor.add)
    editor.rank = 4
    editor.prompt.single:SetValue("Attend an event")
    click(editor.prompt.save)

    test.assertEqual("add 3 Attend an event false", lastEdit(world))
end)

test.test("rank management page: officer checks are added, renamed and reordered", function()
    local world = setup()
    local editor = requirementsTab(world)
    local prompt = editor.prompt

    click(editor.add)
    prompt.single:SetValue("Attend an event")
    prompt.save.scripts.OnClick(prompt.save, "LeftButton")
    test.assertEqual("add 3 Attend an event false", lastEdit(world))
    click(editor.addNote)
    prompt.single:SetValue("Interview")
    prompt.save.scripts.OnClick(prompt.save, "LeftButton")
    test.assertEqual("add 3 Interview true", lastEdit(world))

    local rules = editor.itemRows[1]
    test.assertEqual("Read the rules", rules.label.text)
    test.assertEqual("Checkbox", rules.kind.text)
    test.assertFalse(rules.up.shown, "the first can't go up")
    click(rules.down)
    test.assertEqual("move 3 rules 1", lastEdit(world))
    click(editor.itemRows[2].up)
    test.assertEqual("move 3 interview -1", lastEdit(world))

    click(editor.itemRows[1].rename)
    test.assertEqual("Read the rules", prompt.single:GetValue())
    prompt.single:SetValue("Read the guild rules")
    prompt.save.scripts.OnClick(prompt.save, "LeftButton")
    test.assertEqual("rename 3 rules Read the guild rules", lastEdit(world))
end)

test.test("rank management page: Delete warns that the check's ticks go too, and asks first", function()
    local world = setup()
    local editor = requirementsTab(world)
    local row = editor.itemRows[1]
    local before = #world.edits

    click(row.delete)
    test.assertTrue(row.warning.shown)
    test.assertEqual("Delete \"Read the rules\"? Every tick and note on it is dropped too.", row.warning.text)
    test.assertFalse(row.rename.shown)
    click(row.cancel)
    test.assertFalse(row.warning.shown)
    test.assertFalse(string.find(lastEdit(world), "delete", 1, true) ~= nil)

    click(row.delete)
    click(row.confirm)
    test.assertEqual("delete 3 rules", lastEdit(world))
    test.assertFalse(row.warning.shown)
    test.assertTrue(#world.edits > before)
end)

test.test("rank management page: each rank has its alts switch and its snooze length", function()
    local world = setup()
    local editor = requirementsTab(world)

    test.assertTrue(editor.matchAlts:IsOn())
    test.assertEqual("Alts should match this rank", editor.matchAltsText.text)
    click(editor.matchAlts)
    test.assertEqual("matchAlts 3 false", lastEdit(world))
    test.assertEqual(7, editor.snooze:GetValue())
    editor.snooze:Step(1)
    test.assertEqual("snoozeDays 3 8", lastEdit(world))
end)

-- The player panel beside the list ---------------------------------------------------

test.test("rank management page: Due shows the first row's player beside the list, on the Rank tab", function()
    local world = setup()
    local detail = world.page.detail

    test.assertTrue(world.page.side.shown)
    test.assertEqual(1, world.page:Selected())
    test.assertEqual("TheTool", detail.name.text)
    test.assertEqual("rank", detail.tabs:Selected())
    test.assertTrue(shown(world)[1].selected)
    test.assertFalse(shown(world)[2].selected)
end)

test.test("rank management page: clicking a row shows that player in the panel", function()
    local world = setup()
    click(shown(world)[2])

    test.assertEqual(2, world.page:Selected())
    test.assertEqual("Bolt", world.page.detail.name.text)
    test.assertEqual("rank", world.page.detail.tabs:Selected())
    test.assertFalse(shown(world)[1].selected)
    test.assertTrue(shown(world)[2].selected)
end)

test.test("rank management page: a tick in the panel saves at once and the panel follows", function()
    local world = setup()
    click(shown(world)[2])
    local box = world.page.detail.rankRows[1].box
    test.assertFalse(box:IsChecked())
    click(box)

    test.assertEqual("bolt", world.ticks[1].key)
    test.assertEqual("rules", world.ticks[1].item)
    test.assertTrue(world.ticks[1].ticked)
    test.assertTrue(world.page.detail.rankRows[1].box:IsChecked())
    test.assertEqual("Bolt", world.page.detail.name.text)
end)

test.test("rank management page: the last player snoozed gives way to the one above", function()
    local world = setup()
    click(shown(world)[2])
    click(world.page.detail.snooze)

    test.assertEqual(1, world.page:Selected())
    test.assertEqual("TheTool", world.page.detail.name.text)
end)

-- Two more Due players after Bolt: Cog and Dent.
local function moreDue(world)
    table.insert(world.rows, { playerId = 6, key = "cog", name = "Cog", status = "Due", rankText = "→ Veteran",
        statusText = "Due" })
    table.insert(world.rows, { playerId = 7, key = "dent", name = "Dent", status = "Due", rankText = "→ Veteran",
        statusText = "Due" })
    world.page:Update()
end

test.test("rank management page: snoozing a player selects the next one down, not the top", function()
    local world = setup()
    moreDue(world)
    click(shown(world)[2])
    click(world.page.detail.snooze)
    test.assertEqual("bolt", world.snoozed[1])
    test.assertEqual(6, world.page:Selected(), "Cog, next after Bolt")
    test.assertEqual("Cog", world.page.detail.name.text)

    -- From the menu too.
    world.page:snooze(world.page.view.rows[2])
    test.assertEqual(7, world.page:Selected(), "Dent, next after Cog")
end)

test.test("rank management page: a search that hides the selected player starts at the first match", function()
    local world = setup()
    moreDue(world)
    click(shown(world)[2])
    local box = world.page.search.box
    box:SetText("e")
    box.scripts.OnTextChanged(box, true)
    -- TheTool and Dent match; Dent is next after Bolt, but a search starts
    -- at its top.
    test.assertEqual(1, world.page:Selected())
end)

test.test("rank management page: the grid takes the page's width, without the panel", function()
    local world = setup()
    pick(world, 2)

    test.assertFalse(world.page.side.shown)
    click(world.page.picker)
    click(world.page.menu.rows[1])
    test.assertTrue(world.page.side.shown)
end)

test.test("rank management page: All players has the panel too, and Requirements doesn't", function()
    local world = setup()
    allTab(world)
    test.assertTrue(world.page.side.shown)
    test.assertEqual("TheTool", world.page.detail.name.text)
    click(shownInOrder(world)[2])
    test.assertEqual("Nap", world.page.detail.name.text)

    click(world.page.tabs.tabs[3])
    test.assertFalse(world.page.side.shown)
end)

test.test("rank management page: with nobody listed, the panel says to click a player", function()
    local world = setup()
    world.rows = {}
    world.page:Update()

    test.assertEqual(nil, world.page:Selected())
    test.assertEqual("Click a player to see their checklist.", world.page.detail.hint.text)
end)

test.test("rank management page: Promote to's tooltip says a rank shows the grid", function()
    local world = setup()
    test.assertContains(world.page.picker.hint, "in a grid")
end)

test.test("rank management page: clicking a grid header sorts by it, and again goes back", function()
    local world = setup()
    pick(world, 2)
    local labels = world.page.header.labels
    test.assertEqual("none", world.sorts[#world.sorts])
    test.assertContains(labels[3].sorter.hint, "meet this first")

    click(labels[3].sorter)
    test.assertEqual("rules", world.sorts[#world.sorts])
    test.assertTrue(labels[3].sorted)
    test.assertFalse(labels[2].sorted)

    -- A number goes highest first, then lowest first, then back.
    test.assertContains(labels[2].sorter.hint, "highest first")
    click(labels[2].sorter)
    test.assertEqual("level", world.sorts[#world.sorts])
    test.assertFalse(labels[3].sorted)
    test.assertTrue(labels[2].sorted)

    click(labels[2].sorter)
    test.assertEqual("level up", world.sorts[#world.sorts])
    test.assertTrue(labels[2].sorted)

    click(labels[2].sorter)
    test.assertEqual("none", world.sorts[#world.sorts])
    test.assertFalse(labels[2].sorted)

    -- A check goes straight back to the usual order.
    click(labels[3].sorter)
    click(labels[3].sorter)
    test.assertEqual("none", world.sorts[#world.sorts])
end)

test.test("rank management page: picking another rank drops the sort", function()
    local world = setup()
    pick(world, 2)
    click(world.page.header.labels[3].sorter)
    pick(world, 3)
    test.assertEqual("none", world.sorts[#world.sorts])
end)

-- A grid name opens the player ------------------------------------------------

test.test("rank management page: in the grid, a name is a button; outside it, it isn't", function()
    local world = setup()
    local row = shown(world)[1]
    test.assertFalse(row.nameButton.shown, "All ranks: rows select as before")

    pick(world, 2)
    row = shown(world)[1]
    test.assertTrue(row.nameButton.shown)
    test.assertTrue(row.nameButton.scripts.OnClick ~= nil)
    -- A click elsewhere on a grid row still opens nothing.
    click(row)
    test.assertTrue(world.page.header.shown)
    test.assertFalse(world.page.side.shown)
end)

test.test("rank management page: clicking a grid name shows the list and that player's panel, the rank kept", function()
    local world = setup()
    pick(world, 2)
    local asked = #world.ranks

    local entry = shown(world)[1].entry
    click(shown(world)[1].nameButton)

    test.assertEqual(3, world.ranks[#world.ranks], "the same rank is still picked")
    test.assertTrue(#world.ranks > asked)
    test.assertEqual("Promotions for: Member", world.page.picker.label.text)
    test.assertFalse(world.page.header.shown)
    test.assertTrue(world.page.side.shown)
    test.assertEqual(entry.playerId, world.page:Selected())
    test.assertEqual(entry.name, world.page.detail.name.text)
    test.assertEqual("rank", world.page.detail.tabs:Selected())
    test.assertTrue(world.page.detail.close.shown)
    local row = shown(world)[1]
    test.assertTrue(row.selected)
    test.assertFalse(row.nameButton.shown)
    local _, cell
    for _, cell in ipairs(row.cells) do
        test.assertFalse(cell.shown, "no grid cells beside the panel")
    end
end)

test.test("rank management page: the panel's X brings back the full grid with every requirement column", function()
    local world = setup()
    pick(world, 2)
    click(shown(world)[1].nameButton)

    click(world.page.detail.close)

    test.assertTrue(world.page.header.shown)
    test.assertFalse(world.page.side.shown)
    test.assertEqual("Promotions for: Member", world.page.picker.label.text)
    local labels = world.page.header.labels
    test.assertEqual("In the guild 7 days", labels[1].text)
    test.assertEqual("Level 70", labels[2].text)
    test.assertEqual("Read the rules", labels[3].text)
    test.assertTrue(shown(world)[1].cells[1].shown)
    test.assertTrue(shown(world)[1].nameButton.shown)
    -- Outside the grid the panel has no X.
    pick(world, 1)
    test.assertTrue(world.page.side.shown)
    test.assertFalse(world.page.detail.close.shown)
end)

test.test("rank management page: picking another rank while a grid player is open shows that rank's grid", function()
    local world = setup()
    pick(world, 2)
    click(shown(world)[1].nameButton)

    pick(world, 3)

    test.assertTrue(world.page.header.shown)
    test.assertFalse(world.page.side.shown)
end)

-- The row menu --------------------------------------------------------------------

local function rightClick(button)
    button.scripts.OnClick(button, "RightButton")
end

-- The open menu's item labels, with a divider as "-" and a detail after
-- a colon.
local function menuItems(world)
    local labels = {}
    local _, item
    for _, item in ipairs(world.page.menu.items or {}) do
        if item.divider then
            table.insert(labels, "-")
        else
            table.insert(labels, item.label .. (item.detail and (": " .. item.detail) or "")
                .. (item.disabled and " (greyed)" or ""))
        end
    end
    return table.concat(labels, ", ")
end

-- The menu row labelled `label`.
local function menuRow(world, label)
    local index
    for index = 1, #world.page.menu.rows do
        local row = world.page.menu.rows[index]
        if row.shown and row.label.text == label then
            return row
        end
    end
    return nil
end

test.test("rank management page: right-clicking a Ready player online shows Whisper and Invite, no Snooze", function()
    local world = setup()
    local row = shown(world)[1]

    rightClick(row)

    test.assertTrue(world.page.menu:IsOpen())
    test.assertEqual("TheTool", world.page.menu.title.text)
    test.assertEqual("Online as Hammer · Ready → Member", world.page.menu.subtitle.text)
    test.assertEqual("Whisper, Invite to group", menuItems(world))
    -- A right-click doesn't select the row.
    test.assertEqual(1, world.page:Selected())

    click(menuRow(world, "Whisper"))
    test.assertEqual("Hammer", world.whispers[1])
    rightClick(row)
    click(menuRow(world, "Invite to group"))
    test.assertEqual("Hammer", world.invites[1])
end)

test.test("rank management page: an offline Due player's menu whispers the main, greys Invite, and offers Snooze",
    function()
        local world = setup()
        local row = shown(world)[2]

        rightClick(row)

        test.assertEqual("Bolt", world.page.menu.title.text)
        test.assertEqual("Offline · Due → Veteran", world.page.menu.subtitle.text)
        test.assertEqual("Whisper, Invite to group (greyed), -, Snooze: 7 days", menuItems(world))
        test.assertEqual("7 days", menuRow(world, "Snooze").detail.text)
        click(menuRow(world, "Invite to group"))
        test.assertEqual(0, #world.invites)
        click(menuRow(world, "Whisper"))
        test.assertEqual("Bolt", world.whispers[1])
        -- Selecting it is a left click: the panel still shows TheTool.
        test.assertEqual(1, world.page:Selected())
    end)

test.test("rank management page: the menu's Snooze snoozes the Due player as the panel does, and the list follows",
    function()
        local world = setup()
        rightClick(shown(world)[2])

        click(menuRow(world, "Snooze"))

        test.assertEqual("bolt", world.snoozed[1])
        test.assertEqual(1, #shown(world))
        -- Refused: it says why.
        world.rows[2] = { playerId = 2, key = "bolt", name = "Bolt", status = "Due", rankText = "→ Veteran" }
        world.refuse = "only officers can snooze a promotion check"
        world.page:Update()
        rightClick(shown(world)[2])
        click(menuRow(world, "Snooze"))
        test.assertEqual("Bolt wasn't snoozed: only officers can snooze a promotion check.", world.error)
    end)

test.test("rank management page: All players and grid rows open the menu too", function()
    local world = setup()
    allTab(world)
    rightClick(shownInOrder(world)[2])
    test.assertEqual("Nap", world.page.menu.title.text)
    test.assertEqual("Offline · Snoozed until 2026-12-04 by Toolbox", world.page.menu.subtitle.text)
    test.assertEqual("Whisper, Invite to group (greyed)", menuItems(world))

    click(world.page.tabs.tabs[1])
    pick(world, 2)
    local row = shown(world)[1]
    rightClick(row)
    test.assertEqual("Bolt", world.page.menu.title.text)
    test.assertEqual("Whisper, Invite to group (greyed), -, Snooze: 7 days", menuItems(world))
    -- The name's button opens it too, rather than the player.
    world.page.menu:Close()
    rightClick(row.nameButton)
    test.assertTrue(world.page.menu:IsOpen())
    test.assertTrue(world.page.header.shown, "still the grid")
end)

test.test("rank management page: a row is the name and the rank it's up for, with no Discord mark", function()
    local world = setup()
    world.rows = {
        { playerId = 1, key = "toolbox", name = "TheTool", status = "Ready", rankText = "→ Member",
            promoteText = "Toolbox" },
    }
    world.page:Refresh()
    local rows = shown(world)

    test.assertEqual("TheTool  |cff9d9d9d→ Member|r", rows[1].name.text)
    test.assertEqual(nil, rawget(rows[1], "discord"), "only the player panel's Discord tile shows it")
end)

test.test("rank management page: a Guild picker shows only with 2+ guilds, and picking one starts over on it",
    function()
        local world = setup()
        test.assertFalse(world.page.guildPicker.shown, "one guild: as today")

        world.guilds, world.picked = { "Knights of Camelot", "Iron Vanguard" }, "Knights of Camelot"
        world.page:Refresh()
        test.assertTrue(world.page.guildPicker.shown)
        test.assertEqual("Guild: Knights of Camelot", world.page.guildPicker.label.text)
        pick(world, 2)
        test.assertEqual(3, world.ranks[#world.ranks])

        click(world.page.guildPicker)
        test.assertEqual("Knights of Camelot", world.page.menu.rows[1].label.text)
        test.assertEqual("Iron Vanguard", world.page.menu.rows[2].label.text)
        local asked = #world.ranks
        click(world.page.menu.rows[2])
        test.assertEqual("Iron Vanguard", world.picked)
        test.assertEqual("Guild: Iron Vanguard", world.page.guildPicker.label.text)
        test.assertTrue(#world.ranks > asked, "the list asked again")
        test.assertEqual("any", world.ranks[#world.ranks], "another guild's ranks: the rank picked is dropped")
        test.assertEqual("Promotions for: All ranks", world.page.picker.label.text)

        world.guilds = nil
        world.page:Update()
        test.assertFalse(world.page.guildPicker.shown, "unlinked: hidden again")
    end)

test.test("rank management page: the picked guild unlinking drops its rank filter", function()
    local world = setup()
    world.guilds, world.picked = { "Knights of Camelot", "Iron Vanguard" }, "Iron Vanguard"
    world.page:Refresh()
    pick(world, 2)
    test.assertEqual(3, world.ranks[#world.ranks])

    -- Iron Vanguard unlinks: the page works on our own guild again.
    world.guilds, world.picked = nil, "Knights of Camelot"
    world.page:Update()
    test.assertEqual("any", world.ranks[#world.ranks], "Iron Vanguard's rank isn't ours")
    test.assertEqual("Promotions for: All ranks", world.page.picker.label.text)

    -- A tick in the same guild keeps what's picked.
    pick(world, 2)
    world.page:Update()
    test.assertEqual(3, world.ranks[#world.ranks])
end)

test.test("rank management page: at least rank X in guild G picks a rank and a guild, turning it on", function()
    local world = setup()
    world.guildRank = { kind = "guild-rank", text = "At least rank", enabled = false, n = 3, inGuild = "Asgard's Guild",
        guilds = { "Iron Vanguard", "Asgard's Guild" }, rankText = "Member",
        ranks = { { rank = 0, text = "Thane" }, { rank = 1, text = "Officer" }, { rank = 2, text = "Disciple" },
            { rank = 3, text = "Member" } } }
    local editor = requirementsTab(world)
    local row = editor.automatedRows[3]

    test.assertEqual("At least rank", row.text.text)
    test.assertTrue(row.rankPick.shown)
    test.assertEqual("Member", row.rankPick.label.text)
    test.assertEqual("Asgard's Guild", row.guildPick.label.text)
    test.assertFalse(row.stepper.shown)
    test.assertFalse(editor.automatedRows[1].rankPick.shown, "only on its own line")

    click(row.rankPick)
    test.assertEqual("Disciple", editor.menu.rows[3].label.text)
    click(editor.menu.rows[3])
    test.assertEqual("automated 3 guild-rank true 2 Asgard's Guild", lastEdit(world))

    click(row.guildPick)
    test.assertEqual("Iron Vanguard", editor.menu.rows[1].label.text)
    click(editor.menu.rows[1])
    test.assertEqual("automated 3 guild-rank true nil Iron Vanguard", lastEdit(world), "a new guild's lowest rank")

    click(row.toggle)
    test.assertEqual("automated 3 guild-rank true 3 Asgard's Guild", lastEdit(world))
end)

test.test("rank management page: Placement lists rule breakers across all guilds, and edits a guild's rules",
    function()
        local world = setup()
        test.assertFalse(world.page.tabs.tabs[4].shown, "one guild: no Placement tab")

        local opened, whispered, settings, set = {}, {}, 0, {}
        world.guilds, world.picked = { "Knights of Camelot", "Iron Vanguard" }, "Knights of Camelot"
        world.page.options.placement = nil
        local flaggedFor = {}
        local actions = world.page.placement.actions
        actions.flagged = function(search)
            table.insert(flaggedFor, tostring(world.page.placementGuild) .. "/" .. search)
            local rows = {
                { playerId = 7, name = "Ragna", sub = "Ragnhild · 6 characters", tag = "KOC", rankText = "Disciple",
                    reason = "3 alts in Knights of Camelot; Disciple allows 1", charactersText = "Ragnara, Ragnfire",
                    whisper = "Ragnhild" },
            }
            if world.page.placementGuild == "Iron Vanguard" or search == "zzz" then
                rows = {}
            end
            return { rows = rows, count = #rows }
        end
        actions.rules = function()
            return { guild = "Knights of Camelot", home = "Knights of Camelot", mainInHome = true,
                ranks = { { rank = 0, text = "Guild Master" }, { rank = 1, text = "Disciple", alts = 1 } } }
        end
        actions.setRule = function(rank, field, value)
            table.insert(set, rank .. " " .. field .. " " .. tostring(value))
            return true
        end
        actions.onOpen = function(playerId)
            table.insert(opened, playerId)
        end
        actions.onWhisper = function(target)
            table.insert(whispered, target)
        end
        actions.onSettings = function()
            settings = settings + 1
        end
        world.page:Refresh()
        test.assertTrue(world.page.tabs.tabs[4].shown)

        click(world.page.tabs.tabs[4])
        local view = world.page.placement
        test.assertEqual("Placement · 1", world.page.tabs.tabs[4].label.text)
        test.assertEqual("Guild: All guilds", world.page.guildPicker.label.text, "across all guilds by default")
        test.assertEqual("Breaking a rule · 1", view.segments.buttons[1].label.text)
        local row
        local _, frame
        for _, frame in ipairs(view.list:Shown()) do
            if frame.shown then
                row = frame
            end
        end
        test.assertTrue(row ~= nil, "a row for the flagged player")
        test.assertEqual("Ragna", row.name.text)
        test.assertEqual("KOC", row.tag.text)
        test.assertEqual("Disciple", row.rank.text)
        test.assertEqual("3 alts in Knights of Camelot; Disciple allows 1", row.reason.text)
        click(row.whisper)
        click(row.open)
        test.assertEqual("Ragnhild", whispered[1])
        test.assertEqual(7, opened[1])
        test.assertContains(view.footer.text, "1 player · checked against each guild they're in")

        -- One guild, then All guilds again.
        click(world.page.guildPicker)
        test.assertEqual("All guilds", world.page.menu.rows[1].label.text)
        click(world.page.menu.rows[3])
        test.assertEqual("Guild: Iron Vanguard", world.page.guildPicker.label.text)
        test.assertTrue(view.empty.shown)
        click(world.page.guildPicker)
        click(world.page.menu.rows[1])
        test.assertEqual("Guild: All guilds", world.page.guildPicker.label.text)

        -- A picked guild that's unlinked while two others stay: All guilds.
        click(world.page.guildPicker)
        click(world.page.menu.rows[3])
        world.guilds = { "Knights of Camelot", "Silver Hand" }
        world.page:Update()
        test.assertEqual(nil, world.page.placementGuild)
        test.assertEqual("Guild: All guilds", world.page.guildPicker.label.text)
        test.assertEqual("nil/", flaggedFor[#flaggedFor], "the list built again for All guilds")
        world.guilds = { "Knights of Camelot", "Iron Vanguard" }

        -- Rules: an empty box is no limit.
        click(view.segments.buttons[2])
        test.assertFalse(view.flaggedHost.shown)
        test.assertTrue(view.rulesHost.shown)
        local disciple = view.ruleRows[2]
        test.assertEqual("Disciple", disciple.label.text)
        test.assertEqual("1", disciple.boxes.alts:GetValue())
        test.assertEqual("", disciple.boxes.altDays:GetValue())
        -- A number being typed survives a refresh from elsewhere.
        disciple.boxes.alts:SetValue("2")
        disciple.boxes.alts.box.HasFocus = function()
            return true
        end
        world.page:Update()
        test.assertEqual("2", disciple.boxes.alts:GetValue())
        disciple.boxes.alts.box.HasFocus = nil
        disciple.boxes.alts:SetValue("1")
        -- Focused but untouched while another officer's change arrives:
        -- leaving it saves nothing, and it shows the new rule.
        local before = #set
        disciple.boxes.alts.box.HasFocus = function()
            return true
        end
        local rules = actions.rules
        actions.rules = function()
            local changed = rules()
            changed.ranks[2].alts = 2
            return changed
        end
        world.page:Update()
        test.assertEqual("1", disciple.boxes.alts:GetValue(), "kept while focused")
        disciple.boxes.alts.box.HasFocus = nil
        disciple.boxes.alts.commit()
        test.assertEqual(before, #set, "the other officer's 2 isn't undone")
        test.assertEqual("2", disciple.boxes.alts:GetValue())
        actions.rules = rules
        world.page:Update()
        test.assertEqual("Main must be in the home guild (Knights of Camelot): On", view.homeText.text)
        disciple.boxes.altDays:SetValue("30")
        disciple.boxes.altDays.commit()
        disciple.boxes.alts:SetValue(" ")
        disciple.boxes.alts.commit()
        test.assertEqual("1 altDays 30", set[1])
        test.assertEqual("1 alts nil", set[2])
        click(view.settings)
        test.assertEqual(1, settings)
    end)
