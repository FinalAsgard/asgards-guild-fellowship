local test = require("tests.test_helper")
local fakeFrames = require("tests.fake_frames")

local contains = fakeFrames.contains

-- The Friends page on fake frames, over a list of pinned players held here.
-- Each player is { playerId, key, name }; `pinned` lists those pinned.
local function setup(pinnedNames)
    local addon = test.newAddon("Core/FellowshipStore.lua", "Core/GroupFriends.lua", "Core/LfgHistoryView.lua", "Core/PlayerDetailViewModel.lua",
        "Adapters/Theme.lua", "Adapters/Widgets.lua", "Adapters/PlayerCards.lua", "Adapters/PlayerDetailPanel.lua",
        "Adapters/FriendsPage.lua")
    local environment = fakeFrames.install({})
    local ui = addon.Widgets.Create(environment)
    local content = environment.CreateFrame("Frame")
    local world = { addon = addon, content = content, calls = {}, players = {}, pinned = {}, shown = {} }
    local _, name
    for _, name in ipairs({ "Anvil", "Bolt", "Cog" }) do
        world.players[name] = { playerId = string.byte(name), key = string.lower(name), name = name,
            mainName = name, level = 60, className = "Warrior", online = name == "Bolt", left = false, status = "",
            target = name == "Bolt" and "Bolt-Area52" or nil }
    end
    for _, name in ipairs(pinnedNames or {}) do
        table.insert(world.pinned, world.players[name])
    end
    local function find(playerId)
        local index
        for index = 1, #world.pinned do
            if world.pinned[index].playerId == playerId then
                return index
            end
        end
        return nil
    end
    world.page = addon.FriendsPage.Create(content, ui, {
        model = function(selected)
            local view = { friends = {}, empty = 5 - #world.pinned, full = #world.pinned >= 5, mostGrouped = {} }
            local _, entry
            for _, entry in ipairs(world.most or {}) do
                if find(entry.playerId) == nil then
                    local card = {}
                    local field, value
                    for field, value in pairs(entry) do
                        card[field] = value
                    end
                    card.countText = "Grouped together 7 times"
                    table.insert(view.mostGrouped, card)
                    if entry.playerId == selected then
                        view.selected = selected
                    end
                end
            end
            local index
            for index = 1, #world.pinned do
                view.friends[index] = world.pinned[index]
                if world.pinned[index].playerId == selected then
                    view.selected = selected
                end
            end
            if world.officers ~= nil then
                view.officers = {}
                for _, entry in ipairs(world.officers) do
                    if find(entry.playerId) == nil then
                        table.insert(view.officers, entry)
                        if entry.playerId == selected then
                            view.selected = selected
                        end
                    end
                end
            end
            view.default = view.friends[1] and view.friends[1].playerId or nil
            return view
        end,
        picker = function(query)
            local rows = {}
            local _, player
            for _, player in ipairs({ world.players.Anvil, world.players.Bolt, world.players.Cog }) do
                if find(player.playerId) == nil and string.find(string.lower(player.name), string.lower(query), 1, true)
                then
                    local row = {}
                    local field, value
                    for field, value in pairs(player) do
                        row[field] = value
                    end
                    row.alts, row.grouped = 0, "Never grouped"
                    table.insert(rows, row)
                end
            end
            return rows
        end,
        onAdd = function(key)
            table.insert(world.calls, "add " .. key)
            local _, player
            for _, player in pairs(world.players) do
                if player.key == key then
                    table.insert(world.pinned, player)
                end
            end
            return true
        end,
        onRemove = function(playerId)
            table.insert(world.calls, "remove " .. playerId)
            table.remove(world.pinned, find(playerId))
        end,
        onRenameParty = function(entry, name)
            table.insert(world.calls, "rename " .. entry.id .. " " .. name)
        end,
        onDeleteParty = function(entry)
            table.insert(world.calls, "delete " .. entry.id)
        end,
        -- The detail view, as PlayerDetailViewModel builds it.
        detail = function(playerId, shown)
            table.insert(world.shown, shown or 0)
            local _, player
            for _, player in pairs(world.players) do
                if player.playerId == playerId and not world.gone then
                    local isFriend = find(playerId) ~= nil
                    local full = #world.pinned >= 5
                    return {
                        playerId = playerId,
                        header = {
                            name = player.name,
                            mainName = player.name,
                            facts = "Level 60 Warrior",
                            status = player.online and "Online, Ironforge" or "Last online 2 days ago",
                            target = player.online and (player.name .. "-Area52") or nil,
                            key = player.key,
                            badge = isFriend and { kind = "friend" } or nil,
                            isFriend = isFriend,
                            full = full,
                            canToggle = isFriend or not full,
                        },
                        characters = {
                            { name = player.name, isMain = true, level = 60, className = "Warrior",
                                status = "Online", roles = "Tank", online = player.characterOnline ~= false },
                            { name = player.name .. "alt", isMain = false, level = 20, className = "Priest",
                                status = "Offline" },
                        },
                        bioRows = {
                            { kind = "section", text = "Location" },
                            { kind = "empty", text = "Not set" },
                            { kind = "section", text = "Bio" },
                            { kind = "about", text = "Likes boats" },
                        },
                        grouped = {
                            parties = world.parties or {},
                            more = world.groupedMore == true,
                            total = #(world.parties or {}),
                            empty = "You haven't grouped with " .. player.name .. " yet",
                        },
                        logRows = {
                            { kind = "log", text = "Posted 3 ads" },
                            { kind = "section", text = "History" },
                            { kind = "history", name = "Oldie", role = "Alt", dates = "until 1", reason = "left the guild" },
                        },
                        shown = shown,
                        tiles = {
                            { label = "Discord", value = world.discordValue or "Not set",
                                notSet = world.discordValue == nil, verified = world.discordVerified },
                            { label = "Grouped", value = "3 times", notSet = false },
                            { label = "Last grouped", value = "2026-11-01", notSet = false },
                            { label = "Last online", value = "Unknown", notSet = true },
                        },
                    }
                end
            end
            return nil
        end,
        formatDate = function(at)
            return "day " .. at
        end,
        onWhisper = function(target)
            table.insert(world.calls, "whisper " .. target)
        end,
        onInvite = function(target)
            table.insert(world.calls, "invite " .. target)
        end,
        onReplace = function(playerId, key)
            table.insert(world.calls, "replace " .. playerId .. " " .. key)
            local _, player
            for _, player in pairs(world.players) do
                if player.key == key then
                    world.pinned[find(playerId)] = player
                end
            end
            return true
        end,
    })
    world.page:Refresh()
    return world
end

local function click(button, which)
    button.scripts.OnClick(button, which)
end

-- The picker row showing `name`, or nil.
local function pickerRow(world, name)
    local index
    for index = 1, #world.page.picker.rows do
        local row = world.page.picker.rows[index]
        if row.shown and row.entry and row.entry.name == name then
            return row
        end
    end
    return nil
end

test.test("friends page: Friends show as cards, then + Add a friend for each open slot", function()
    local world = setup({ "Anvil", "Bolt" })
    local cards = world.page.cards

    test.assertEqual("Anvil", cards[1].name.text)
    test.assertEqual("Bolt", cards[2].name.text)
    test.assertTrue(cards[1].star.shown)
    test.assertTrue(cards[3].empty)
    test.assertEqual("+ Add a friend", cards[3].emptyText.text)
    test.assertTrue(cards[5].shown)
    -- The first Friend is selected, and the right side shows them.
    test.assertEqual(world.players.Anvil.playerId, world.page:Selected())
    test.assertTrue(cards[1].selected)
    test.assertEqual("Anvil", world.page.detail.name.text)
    test.assertFalse(world.page:PickerOpen())
end)

test.test("friends page: with no Friends, the right side says how to add them", function()
    local world = setup({})

    test.assertEqual(nil, world.page:Selected())
    test.assertEqual(world.addon.FriendsPage.EMPTY, world.page.detail.hint.text)
    test.assertTrue(world.page.cards[1].empty)
end)

test.test("friends page: + Add a friend opens Choose a friend, and picking fills the slot", function()
    local world = setup({ "Anvil" })
    click(world.page.cards[2])

    test.assertTrue(world.page:PickerOpen())
    test.assertTrue(world.page.picker.shown)
    test.assertFalse(world.page.detail.shown)
    test.assertEqual(nil, pickerRow(world, "Anvil"))
    test.assertTrue(pickerRow(world, "Cog") ~= nil)

    -- Typing narrows the list.
    world.page.picker.search.box:SetText("bo")
    world.page.picker.search.box.scripts.OnTextChanged(world.page.picker.search.box, true)
    test.assertEqual(nil, pickerRow(world, "Cog"))

    click(pickerRow(world, "Bolt"))
    test.assertEqual("add bolt", world.calls[1])
    test.assertFalse(world.page:PickerOpen())
    test.assertEqual("Bolt", world.page.cards[2].name.text)
    test.assertEqual(world.players.Bolt.playerId, world.page:Selected())
end)

test.test("friends page: a search shows its matches from the top, even after scrolling down", function()
    local world = setup({ "Anvil" })
    local area = world.page.picker.area
    rawset(area, "SetVerticalScroll", function(self, offset)
        rawset(self, "scrolled", offset)
    end)
    click(world.page.cards[2])
    test.assertEqual(0, rawget(area, "scrolled"))

    area:SetVerticalScroll(400)
    world.page.picker.search.box:SetText("bo")
    world.page.picker.search.box.scripts.OnTextChanged(world.page.picker.search.box, true)
    test.assertEqual(0, rawget(area, "scrolled"))
    test.assertTrue(pickerRow(world, "Bolt") ~= nil)

    -- Opened again: back at the top too.
    click(world.page.picker.cancel)
    area:SetVerticalScroll(400)
    click(world.page.cards[2])
    test.assertEqual(0, rawget(area, "scrolled"))
end)

test.test("friends page: a picker card found by an alt names it on a third line, and is taller", function()
    local world = setup({ "Anvil" })
    local rows = world.page.options.picker
    world.page.options.picker = function(query)
        -- "alt" finds everyone, the first by an alt.
        local result = rows(query == "alt" and "" or query)
        if query == "alt" then
            result[1].matchedAlts = { "Altiron" }
        end
        return result
    end
    click(world.page.cards[2])
    local first = world.page.picker.rows[1]
    test.assertFalse(first.alt.shown)
    local short = rawget(first, "height")

    world.page.picker.search.box:SetText("alt")
    world.page.picker.search.box.scripts.OnTextChanged(world.page.picker.search.box, true)
    test.assertTrue(first.alt.shown)
    test.assertContains(first.alt.text, "Alt: ")
    test.assertContains(first.alt.text, "Altiron")
    test.assertEqual(short + world.addon.FriendsPage.ALT_LINE_HEIGHT, rawget(first, "height"))
end)

test.test("friends page: Cancel backs out of Choose a friend without changing anything", function()
    local world = setup({ "Anvil" })
    click(world.page.cards[2])
    click(world.page.picker.cancel)

    test.assertFalse(world.page:PickerOpen())
    test.assertTrue(world.page.detail.shown)
    test.assertEqual(0, #world.calls)
end)

test.test("friends page: an update waits while the picker's open, and Cancel shows it", function()
    local world = setup({ "Anvil" })
    click(world.page.cards[2])
    local built = #world.shown
    world.page:Update()
    test.assertEqual(built, #world.shown, "the covered panel isn't built")

    click(world.page.picker.cancel)
    test.assertEqual(built + 1, #world.shown)
    test.assertTrue(world.page.detail.shown)
end)

test.test("friends page: hovering a Friend shows the X, which removes them", function()
    local world = setup({ "Anvil", "Bolt" })
    local card = world.page.cards[1]
    test.assertFalse(card.remove.shown)

    card.scripts.OnEnter(card)
    test.assertTrue(card.remove.shown)
    card.scripts.OnLeave(card)
    test.assertFalse(card.remove.shown)
    -- Empty slots have no X.
    world.page.cards[3].scripts.OnEnter(world.page.cards[3])
    test.assertFalse(world.page.cards[3].remove.shown)

    click(card.remove)
    test.assertEqual("remove " .. world.players.Anvil.playerId, world.calls[1])
    test.assertEqual("Bolt", world.page.cards[1].name.text)
    test.assertTrue(world.page.cards[2].empty)
end)

test.test("friends page: right-clicking a Friend offers Replace... and Remove friend", function()
    local world = setup({ "Anvil", "Bolt" })
    click(world.page.cards[1], "RightButton")

    local menu = world.page.menu
    test.assertTrue(menu:IsOpen())
    test.assertEqual("Replace…", menu.rows[3].label.text)
    test.assertEqual("Remove friend", menu.rows[4].label.text)
    test.assertTrue(contains(world.content.texts, "Anvil"))

    click(menu.rows[3])
    test.assertTrue(world.page:PickerOpen())
    click(pickerRow(world, "Cog"))
    test.assertEqual("replace " .. world.players.Anvil.playerId .. " cog", world.calls[1])
    test.assertEqual("Cog", world.page.cards[1].name.text)

    click(world.page.cards[2], "RightButton")
    click(menu.rows[4])
    test.assertEqual("remove " .. world.players.Bolt.playerId, world.calls[2])
    -- An empty slot has no menu.
    click(world.page.cards[3], "RightButton")
    test.assertFalse(menu:IsOpen())
end)

test.test("friends page: a Friend who left the guild is greyed out, with no star", function()
    local world = setup({ "Anvil" })
    world.players.Anvil.left = true
    world.players.Anvil.status = "Left the guild"
    world.page:Refresh()

    local card = world.page.cards[1]
    test.assertEqual("Left the guild", card.sub.text)
    test.assertFalse(card.star.shown)
end)

test.test("friends page: Most grouped shows its cards with counts, or a hint with no history", function()
    local world = setup({ "Anvil" })
    test.assertTrue(world.page.noHistory.shown)
    test.assertFalse(world.page.mostCards[1].shown)

    world.most = { world.players.Cog }
    world.page:Refresh()
    local card = world.page.mostCards[1]
    test.assertFalse(world.page.noHistory.shown)
    test.assertEqual("Cog", card.name.text)
    -- The online dot, with the party count on hover.
    test.assertTrue(card.dot.shown)
    test.assertEqual("", card.count.text)
    test.assertEqual("Grouped together 7 times", card.hint)
    test.assertTrue(card.star.shown)
    test.assertEqual(nil, rawget(card, "remove"))

    click(card)
    test.assertEqual(world.players.Cog.playerId, world.page:Selected())
    test.assertEqual("Cog", world.page.detail.name.text)
end)

test.test("friends page: leaving Replace… by clicking a card drops it, so Add as friend fills an open slot", function()
    local world = setup({ "Anvil" })
    world.most = { world.players.Cog }
    world.page:Refresh()
    local menu = world.page.menu

    click(world.page.cards[1], "RightButton")
    click(menu.rows[3])
    test.assertTrue(world.page:PickerOpen())
    -- Back to Anvil's detail without choosing anyone.
    click(world.page.cards[1])
    test.assertFalse(world.page:PickerOpen())
    click(world.page.mostCards[1], "RightButton")
    click(menu.rows[3])
    test.assertEqual("add cog", world.calls[1])
end)

test.test("friends page: right-clicking a Most grouped card offers Add as friend, greyed out when the slots are full", function()
    local world = setup({ "Anvil" })
    world.most = { world.players.Cog }
    world.page:Refresh()
    local menu = world.page.menu

    click(world.page.mostCards[1], "RightButton")
    test.assertEqual("Add as friend", menu.rows[3].label.text)
    test.assertFalse(menu.rows[3].disabled)
    click(menu.rows[3])
    test.assertEqual("add cog", world.calls[1])
    test.assertEqual(world.players.Cog.playerId, world.page:Selected())
    -- Cog is a Friend now, so Most grouped is empty again.
    test.assertTrue(world.page.noHistory.shown)

    -- With every slot taken, the entry is greyed out and does nothing.
    local full = setup({ "Anvil", "Bolt" })
    local _, name
    for _, name in ipairs({ "X1", "X2", "X3" }) do
        table.insert(full.pinned, { playerId = name, key = name, name = name, mainName = name, left = false,
            status = "", online = false })
    end
    full.most = { full.players.Cog }
    full.page:Refresh()
    click(full.page.mostCards[1], "RightButton")
    test.assertTrue(full.page.menu.rows[3].disabled)
    click(full.page.menu.rows[3])
    test.assertEqual(0, #full.calls)
    test.assertTrue(full.page.menu:IsOpen())
end)

test.test("friends page: Friend and Most grouped menus start with Whisper and Invite, greyed out while offline", function()
    local world = setup({ "Bolt", "Anvil" })
    world.most = { world.players.Cog }
    world.page:Refresh()
    local menu = world.page.menu

    -- Bolt is online.
    test.assertEqual("Bolt", world.page.cards[1].name.text)
    click(world.page.cards[1], "RightButton")
    test.assertEqual("Whisper", menu.rows[1].label.text)
    test.assertEqual("Invite", menu.rows[2].label.text)
    test.assertFalse(menu.rows[1].disabled)
    click(menu.rows[1])
    click(world.page.cards[1], "RightButton")
    click(menu.rows[2])
    test.assertEqual("whisper Bolt-Area52", world.calls[1])
    test.assertEqual("invite Bolt-Area52", world.calls[2])

    -- Cog, in Most grouped, is offline.
    click(world.page.mostCards[1], "RightButton")
    test.assertEqual("Whisper", menu.rows[1].label.text)
    test.assertTrue(menu.rows[1].disabled)
    test.assertTrue(menu.rows[2].disabled)
    click(menu.rows[1])
    test.assertEqual(2, #world.calls)
end)

test.test("friends page: the detail panel shows the header, badge and tiles; Whisper and Invite reach the online character", function()
    local world = setup({ "Anvil", "Bolt" })
    local detail = world.page.detail

    test.assertEqual("Anvil", detail.name.text)
    test.assertEqual("Friend", detail.badge.text)
    test.assertTrue(detail.badge.shown)
    test.assertTrue(string.find(detail.sub.text, "Last online 2 days ago", 1, true) ~= nil)
    test.assertFalse(detail.whisper.active)
    test.assertFalse(detail.invite.active)
    click(detail.whisper)
    test.assertEqual(0, #world.calls)
    test.assertEqual("DISCORD", detail.tiles[1].label.text)
    test.assertEqual("Not set", detail.tiles[1].value.text)
    test.assertTrue(detail.tiles[1].notSet)
    test.assertEqual("3 times", detail.tiles[2].value.text)
    test.assertFalse(detail.tiles[2].notSet)

    click(world.page.cards[2])
    test.assertEqual("Bolt", detail.name.text)
    test.assertTrue(world.page.cards[2].selected)
    test.assertFalse(world.page.cards[1].selected)
    test.assertTrue(detail.whisper.active)
    click(detail.whisper)
    click(detail.invite)
    test.assertEqual("whisper Bolt-Area52", world.calls[1])
    test.assertEqual("invite Bolt-Area52", world.calls[2])
end)

test.test("friends page: the star button removes a Friend, or adds a Most grouped player, who stays selected", function()
    local world = setup({ "Anvil" })
    world.most = { world.players.Cog }
    world.page:Refresh()

    click(world.page.mostCards[1])
    test.assertFalse(world.page.detail.badge.shown)
    click(world.page.detail.star)
    test.assertEqual("add cog", world.calls[1])
    test.assertEqual(world.players.Cog.playerId, world.page:Selected())
    test.assertEqual("Friend", world.page.detail.badge.text)

    click(world.page.detail.star)
    test.assertEqual("remove " .. world.players.Cog.playerId, world.calls[2])
    -- Cog is back in Most grouped, still selected.
    test.assertEqual(world.players.Cog.playerId, world.page:Selected())
    test.assertEqual("Cog", world.page.mostCards[1].name.text)
end)

test.test("friends page: the star button does nothing when every slot is taken and the player isn't a Friend", function()
    local world = setup({ "Anvil", "Bolt" })
    local _, name
    for _, name in ipairs({ "X1", "X2", "X3" }) do
        table.insert(world.pinned, { playerId = name, key = name, name = name, mainName = name, left = false,
            status = "", online = false })
    end
    world.most = { world.players.Cog }
    world.page:Refresh()

    click(world.page.mostCards[1])
    test.assertEqual("Cog", world.page.detail.name.text)
    click(world.page.detail.star)
    test.assertEqual(0, #world.calls)
end)

test.test("friends page: a Friend whose player is gone still shows their name, with the star to remove them", function()
    local world = setup({ "Anvil" })
    world.gone = true
    world.players.Anvil.left = true
    world.players.Anvil.status = "Left the guild"
    world.page:Refresh()

    test.assertEqual("Anvil", world.page.detail.name.text)
    test.assertTrue(string.find(world.page.detail.sub.text, "Left the guild", 1, true) ~= nil)
    test.assertFalse(world.page.detail.tiles[1].shown)
    click(world.page.detail.star)
    test.assertEqual("remove " .. world.players.Anvil.playerId, world.calls[1])
end)

test.test("friends page: the online character's card glows gold, and a reused card follows its character", function()
    local world = setup({ "Anvil" })
    local detail = world.page.detail
    local main, alt = detail.characterCards[1], detail.characterCards[2]

    test.assertTrue(main.glow.texture.shown, "online: glows")
    test.assertEqual("gold", main.glow.color)
    test.assertEqual("gold", main.borderColor, "online: a gold edge, which the list can't clip")
    test.assertFalse(alt.glow.texture.shown, "offline: no glow")
    test.assertEqual("border", alt.borderColor, "offline: the faint edge")

    -- They go offline: the same card, drawn again, stops glowing.
    world.players.Anvil.characterOnline = false
    world.page:Refresh()
    test.assertTrue(detail.characterCards[1] == main, "the card is reused")
    test.assertFalse(main.glow.texture.shown)
    test.assertEqual("border", main.borderColor)

    -- A greyed card never glows.
    main:ShowCharacter({ name = "Anvil", online = true, greyed = true })
    test.assertFalse(main.glow.texture.shown)
    test.assertEqual("border", main.borderColor)
end)

test.test("friends page: a character with a guild note shows its icon, with the note on hover", function()
    local world = setup({ "Anvil" })
    local card = world.page.detail.characterCards[1]
    test.assertFalse(card.note.shown, "no note: no icon")

    card:ShowCharacter({ name = "Anvil", level = 30, className = "Shaman", status = "3 days ago",
        note = "Raid lead, ask about Tuesday" })
    test.assertTrue(card.note.shown)
    test.assertEqual("Raid lead, ask about Tuesday", card.note.hint)
    test.assertEqual("Level 30 Shaman · 3 days ago", card.sub.text)

    -- A reused card for a character without one drops it.
    card:ShowCharacter({ name = "Bolt", note = "" })
    test.assertFalse(card.note.shown)
    test.assertEqual(nil, rawget(card.note, "hint"))
end)

test.test("friends page: the detail tabs draw Characters, Bio, Grouped with Show more, and Log", function()
    local world = setup({ "Anvil" })
    local detail = world.page.detail

    -- Characters is first: a card each, the main with its MAIN badge.
    test.assertEqual("characters", detail.tabs:Selected())
    test.assertEqual("Characters · 2", detail.tabs.tabs[1].label.text)
    test.assertEqual("Bio", detail.tabs.tabs[2].label.text)
    test.assertEqual("Grouped · 0", detail.tabs.tabs[3].label.text)
    test.assertEqual("Log", detail.tabs.tabs[4].label.text)
    -- The fifth, Rank, shows only with a checklist.
    test.assertEqual(5, #detail.tabs.tabs)
    test.assertFalse(detail.tabs.tabs[5].shown)
    local main, alt = detail.characterCards[1], detail.characterCards[2]
    test.assertEqual("Anvil", main.name.text)
    test.assertTrue(main.main.shown)
    test.assertFalse(alt.main.shown)
    test.assertEqual("Level 60 Warrior · Online", main.sub.text)
    test.assertEqual("Tank", main.roles.text)

    click(detail.tabs.tabs[2])
    test.assertFalse(main.shown)
    test.assertEqual("LOCATION", detail.lines[1].text)
    test.assertEqual("Not set", detail.lines[2].text)
    test.assertEqual("Likes boats", detail.lines[4].text)

    click(detail.tabs.tabs[3])
    test.assertEqual("You haven't grouped with Anvil yet", detail.lines[1].text)
    test.assertFalse(detail.more.shown)

    world.parties = {
        { at = 300, place = "Deadmines", members = { { name = "Anvil", theirs = true }, { name = "Bolt" } } },
        { at = 100, members = { { name = "Anvil", theirs = true } } },
    }
    world.groupedMore = true
    world.page:Refresh()
    test.assertEqual("grouped", detail.tabs:Selected())
    test.assertEqual("Grouped · 2", detail.tabs.tabs[3].label.text)
    test.assertEqual("day 300 · Deadmines", detail.parties[1].title.text)
    test.assertEqual("day 100 · Party", detail.parties[2].title.text)
    test.assertTrue(string.find(detail.parties[1].members.text, "|cffd9b038Anvil|r, Bolt", 1, true) ~= nil)
    test.assertTrue(detail.more.shown)
    click(detail.more)
    test.assertEqual(40, world.shown[#world.shown])

    click(detail.tabs.tabs[4])
    test.assertEqual("Posted 3 ads", detail.lines[1].text)
    test.assertEqual("HISTORY", detail.lines[2].text)
    test.assertEqual("Oldie · Alt · until 1 · left the guild", detail.lines[3].text)
    test.assertFalse(detail.parties[1].shown)
end)

test.test("friends page: right-clicking a Grouped party renames it, or deletes it once confirmed", function()
    local world = setup({ "Anvil" })
    local detail = world.page.detail
    world.parties = {
        { at = 300, place = "Party", entry = { id = "p1" }, members = { { name = "Anvil", theirs = true } } },
    }
    world.page:Refresh()
    click(detail.tabs.tabs[3])
    local row = detail.parties[1]
    -- The row is a Button; a left click does nothing.
    row.scripts.OnClick(row, "LeftButton")
    test.assertFalse(detail.menu.shown == true)

    row.scripts.OnClick(row, "RightButton")
    local menu = detail.menu
    test.assertTrue(menu.shown)
    test.assertEqual("day 300 · Party", menu.title.text)
    test.assertEqual("Rename...", menu.rows[1].label.text)
    test.assertEqual("Delete...", menu.rows[2].label.text)

    -- Rename... asks for the name, starting from what it shows now.
    click(menu.rows[1])
    test.assertTrue(detail.prompt:IsOpen())
    test.assertEqual("Party", detail.prompt.single:GetValue())
    detail.prompt.single:SetValue("Scarlet Monastery run")
    detail.prompt:Save()
    test.assertEqual("rename p1 Scarlet Monastery run", world.calls[#world.calls])

    -- Delete... asks first; Cancel deletes nothing.
    row.scripts.OnClick(row, "RightButton")
    click(menu.rows[2])
    test.assertTrue(detail.confirm:IsOpen())
    test.assertEqual("Delete this party?", detail.confirm.title.text)
    test.assertContains(detail.confirm.text.text, "day 300 · Party")
    test.assertEqual("Delete", detail.confirm.action.labelText)
    local calls = #world.calls
    click(detail.confirm.cancel)
    test.assertFalse(detail.confirm:IsOpen())
    test.assertEqual(calls, #world.calls)

    row.scripts.OnClick(row, "RightButton")
    click(menu.rows[2])
    click(detail.confirm.action)
    test.assertEqual("delete p1", world.calls[#world.calls])
    test.assertFalse(detail.confirm:IsOpen())
end)

test.test("friends page: another player's Grouped tab starts at its first page", function()
    local world = setup({ "Anvil", "Bolt" })
    world.groupedMore = true
    world.page:Refresh()
    -- Show more, on the Grouped tab where it shows.
    click(world.page.detail.tabs.tabs[3])
    test.assertTrue(world.page.detail.more.shown)
    click(world.page.detail.more)
    test.assertEqual(40, world.shown[#world.shown])

    click(world.page.cards[2])
    test.assertEqual(0, world.shown[#world.shown])
end)

test.test("friends page: opened on a player with no card, none is selected and the star offers to add them", function()
    local world = setup({ "Anvil" })
    world.page:Refresh(world.players.Cog.playerId)

    test.assertEqual(world.players.Cog.playerId, world.page:Selected())
    test.assertEqual("Cog", world.page.detail.name.text)
    test.assertFalse(world.page.cards[1].selected)
    test.assertFalse(world.page.detail.badge.shown)
    click(world.page.detail.star)
    test.assertEqual("add cog", world.calls[1])
    test.assertEqual("Cog", world.page.cards[2].name.text)
    test.assertTrue(world.page.cards[2].selected)

    -- Opened on a Friend, their card is selected.
    world.page:Refresh(world.players.Anvil.playerId)
    test.assertTrue(world.page.cards[1].selected)
    test.assertEqual("Anvil", world.page.detail.name.text)
    -- A player who's gone shows the empty side.
    world.gone = true
    world.page:Refresh("nobody")
    test.assertEqual(nil, world.page:Selected())
end)

test.test("friends page: the player panel has no ⋯ actions button", function()
    local world = setup({ "Anvil" })

    test.assertEqual(nil, rawget(world.page.detail, "actions"))
end)

test.test("friends page: the Officers section shows under Most grouped with while officers count, its cards selectable",
    function()
        local world = setup({ "Anvil" })
        test.assertFalse(world.page.officersLabel.shown)
        local short = world.page.list.height

        world.officers = { world.players.Bolt, world.players.Cog }
        world.page:Refresh()

        test.assertTrue(world.page.officersLabel.shown)
        test.assertEqual("OFFICERS · 2", world.page.officersLabel.text)
        local card = world.page.officerCards[1]
        test.assertEqual("Bolt", card.name.text)
        test.assertTrue(card.dot.shown)
        test.assertFalse(card.star.shown, "an officer isn't a starred Friend")
        -- The column's list grows to hold them, and scrolls.
        test.assertTrue(world.page.list.height > short)
        test.assertTrue(world.page.column.scripts.OnMouseWheel ~= nil)

        click(card)
        test.assertEqual(world.players.Bolt.playerId, world.page:Selected())
        test.assertEqual("Bolt", world.page.detail.name.text)
        -- Right-clicked, it offers Add as friend, as Most grouped does.
        click(world.page.officerCards[2], "RightButton")
        test.assertEqual("Add as friend", world.page.menu.rows[3].label.text)
        click(world.page.menu.rows[3])
        test.assertEqual("add cog", world.calls[1])
        test.assertEqual("Anvil, Cog", world.pinned[1].name .. ", " .. world.pinned[2].name)

        -- Turned off again: the section goes.
        world.officers = nil
        world.page:Refresh()
        test.assertFalse(world.page.officersLabel.shown)
        test.assertFalse(world.page.officerCards[1].shown)
        test.assertEqual(short, world.page.list.height)
    end)

-- "Count guild officers as friends", in the composed add-on ----------------

local fixtures = require("tests.client_fixtures")

-- Visitor logged in on Retail, with TheTool an officer only on their alt
-- Hammer (the main Toolbox is a member rank).
local function visitor()
    local world = fixtures.newEnvironment("Retail", { playerName = "Visitor-Stormrage" })
    world.guild.members[1].rank, world.guild.members[1].rankName = 3, "Member"
    world.guild.members[2].rank, world.guild.members[2].rankName = 1, "Officer"
    local addon = fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world)
    return world, addon
end

test.test("friends: the gear popup's Count guild officers as friends is off by default, saved, and lists officers",
    function()
        local world, addon = visitor()
        fakeFrames.install(world.environment)
        test.assertTrue(addon.agfWindow:Open("friends"))
        test.assertEqual(nil, addon.friendsPage.view.officers)
        test.assertFalse(addon.settings:Get("friendsOfficers"))

        addon.agfWindow:ToggleSettingsPopup()
        local switch = addon.agfWindow:Switches("friendsOfficers")[1]
        test.assertFalse(switch:IsOn())
        switch.scripts.OnClick(switch)

        test.assertTrue(world.database.friendsOfficers)
        test.assertTrue(addon.rosterController:Store():FriendsCountOfficers())
        -- The open page follows at once: TheTool is an officer by an alt.
        local officers = addon.friendsPage.view.officers
        test.assertEqual(1, #officers)
        test.assertEqual("TheTool", officers[1].name)
        test.assertTrue(addon.friendsPage.officersLabel.shown)

        switch.scripts.OnClick(switch)
        test.assertFalse(world.database.friendsOfficers)
        test.assertEqual(nil, addon.friendsPage.view.officers)
    end)

test.test("friends: officers get Friends greetings and highlighting only while they count as friends", function()
    local world, addon = visitor()
    local hammer = "hammer-area52"
    local toolbox = "toolbox-area52"
    test.assertEqual(nil, addon.guildGreet:FriendTier(toolbox))

    test.assertTrue(addon.settings:Set("friendsOfficers", true))
    -- Either character of the officer's player.
    test.assertEqual(addon.GroupFriends.FRIEND, addon.guildGreet:FriendTier(toolbox))
    test.assertEqual(addon.GroupFriends.FRIEND, addon.guildGreet:FriendTier(hammer))
    -- A member who isn't an officer stays as they were.
    test.assertEqual(nil, addon.guildGreet:FriendTier("visitor-stormrage"))

    test.assertTrue(addon.settings:Set("friendsOfficers", false))
    test.assertEqual(nil, addon.guildGreet:FriendTier(toolbox))
    test.assertTrue(world.database.friendsOfficers == false)
end)

test.test("friends page: a verified player's Discord tile ends with the Discord bubble, not a check mark", function()
    local world = setup({ "Anvil", "Bolt" })
    world.discordValue = "Zelwindran"
    world.discordVerified = true
    world.page:Refresh()

    local value = world.page.detail.tiles[1].value.text
    test.assertTrue(string.find(value, "Zelwindran |T", 1, true) == 1, "the bubble follows the Discord name")
    test.assertTrue(string.find(value, "Textures\\Discord", 1, true) ~= nil, "the Discord bubble's texture")
    test.assertTrue(string.find(value, "CheckBox", 1, true) == nil, "no check mark")

    world.discordVerified = false
    world.page:Refresh()
    test.assertEqual("Zelwindran", world.page.detail.tiles[1].value.text, "nothing while unverified")
end)
