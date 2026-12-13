local test = require("tests.test_helper")
local fakeFrames = require("tests.fake_frames")

-- The Roster page on fake frames, over `count` players held here (default
-- 3): "Player001" and on, the first `online` of them online. Friends are
-- the player ids in `world.friends`. The model keeps the filters it was
-- last given in `world.filters`, and honors the search (on names) and
-- Online only.
local function setup(count, online)
    local addon = test.newAddon("Core/FellowshipStore.lua", "Core/ListWindow.lua", "Core/RosterViewModel.lua", "Core/RosterListModel.lua",
        "Core/LfgHistoryView.lua", "Core/PlayerDetailViewModel.lua", "Core/RankUpViewModel.lua",
        "Adapters/Theme.lua", "Adapters/Widgets.lua", "Adapters/PlayerCards.lua", "Adapters/PlayerDetailPanel.lua",
        "Adapters/RosterPage.lua")
    local environment = fakeFrames.install({})
    local ui = addon.Widgets.Create(environment)
    local content = environment.CreateFrame("Frame")
    local world = { addon = addon, environment = environment, calls = {}, friends = {}, players = {} }
    local index
    for index = 1, count or 3 do
        table.insert(world.players, { playerId = index, name = string.format("Player%03d", index),
            online = index <= (online or 1) })
    end
    world.page = addon.RosterPage.Create(content, ui, {
        model = function(selected, filters)
            world.filters = filters
            local view = { rows = {}, cards = {}, ranks = { { index = 0, name = "Guild Master" },
                { index = 2, name = "Member" } } }
            local _, section
            -- `world.flat` lists everyone in one section, as the model does.
            local sections = world.flat and { { text = "Players" } }
                or { { text = "Online", on = true }, { text = "Offline", on = false } }
            for _, section in ipairs(sections) do
                local cards = {}
                local _, player
                for _, player in ipairs(world.players) do
                    if (section.on == nil or player.online == section.on)
                        and string.find(string.lower(player.name), string.lower(filters.search or ""), 1, true)
                        and (player.online or not filters.onlineOnly)
                    then
                        table.insert(cards, { kind = "player", playerId = player.playerId, name = player.name,
                            sub = "2 characters", online = player.online, star = world.friends[player.playerId],
                            tag = world.tag, classToken = player.classToken,
                            -- `world.guildTags`: linked guilds' pills, by player.
                            guildTag = world.guildTags and world.guildTags[player.playerId] or nil,
                            -- `world.flags`: placement flags, by player.
                            flag = world.flags and world.flags[player.playerId] or nil,
                            -- `world.discord`: the Discord mark's hover, by player.
                            discord = world.discord and world.discord[player.playerId] or nil })
                    end
                end
                -- `world.reverse` sorts each section the other way.
                if world.reverse then
                    local reversed = {}
                    local position
                    for position = #cards, 1, -1 do
                        table.insert(reversed, cards[position])
                    end
                    cards = reversed
                end
                if cards[1] ~= nil then
                    table.insert(view.rows, { kind = "section", text = section.text, count = #cards })
                    local _, card
                    for _, card in ipairs(cards) do
                        table.insert(view.rows, card)
                        table.insert(view.cards, card)
                        if card.playerId == selected then
                            view.selected = selected
                        end
                    end
                end
            end
            view.default = view.cards[1] and view.cards[1].playerId or nil
            -- `world.guilds`: the Guild filter's choices (linked guilds).
            view.guilds = world.guilds
            view.header = #world.players .. " players · " .. (online or 1) .. " online"
            view.sync = "Synced 5 minutes ago"
            return view
        end,
        detail = function(playerId)
            local player = world.players[playerId]
            if player == nil then
                return nil
            end
            local isFriend = world.friends[playerId] == true
            return {
                playerId = playerId,
                header = { name = player.name, mainName = player.name, key = "key" .. playerId,
                    target = player.online and player.name or nil, isFriend = isFriend, canToggle = true,
                    badge = isFriend and { kind = "friend" } or nil,
                    flag = world.flags and world.flags[playerId] or nil },
                characters = { { key = "key" .. playerId, name = player.name, isMain = true,
                    classToken = player.classToken, roles = "Tank, DPS",
                    -- `world.toggles` are player 1's logged-in character's.
                    roleToggles = playerId == 1 and world.toggles or nil } },
                -- `world.groups`: the characters grouped by guild.
                characterGroups = world.groups,
                -- `world.suggested`: player 1's other characters on this
                -- computer.
                suggested = playerId == 1 and world.suggested or nil,
                -- `world.waiting`: player 1's requests waiting for an officer.
                waiting = playerId == 1 and world.waiting or nil,
                -- `world.declared`: whether the main was declared (nil:
                -- not said).
                -- `world.discordAlias` and `world.discordId`: player 1's.
                panel = { main = "key" .. playerId, canMerge = true, declared = world.declared,
                    discordAlias = playerId == 1 and world.discordAlias or nil,
                    discord = playerId == 1 and world.discordId or nil,
                    discordLocked = playerId == 1 and world.discordLocked or nil },
                -- `world.bioRows`: the Bio tab's rows.
                bioRows = world.bioRows,
                tiles = {},
                -- `world.checklist(playerId)` is the Rank tab's, when set.
                rank = world.checklist and world.checklist(playerId) or nil,
            }
        end,
        onRankTick = function(key, item, ticked, note)
            table.insert(world.calls, "tick " .. key .. " " .. item .. " " .. tostring(ticked)
                .. (note and (" " .. note) or ""))
            if world.refuse ~= nil then
                return false, world.refuse
            end
            return true
        end,
        onSnooze = function(key)
            table.insert(world.calls, "snooze " .. key)
            return true
        end,
        onError = function(text)
            world.error = text
        end,
        onWhisper = function(target)
            table.insert(world.calls, "whisper " .. target)
        end,
        onToggleFriend = function(view)
            table.insert(world.calls, "toggle " .. view.playerId)
            world.friends[view.playerId] = not world.friends[view.playerId] or nil
            return true
        end,
        onRescan = function()
            table.insert(world.calls, "rescan")
        end,
        -- `world.officer` gets the tabs; `world.gone` are the departed rows.
        isOfficer = function()
            return world.officer == true
        end,
        departed = function()
            return world.gone or {}
        end,
        -- `world.reviews`: the Discord bridge's merge offers.
        reviews = function()
            return world.reviews or {}
        end,
        onMergeOffer = function(review)
            table.insert(world.calls, "merge offer " .. review.subject)
            world.reviews = {}
        end,
        onSeparate = function(review)
            table.insert(world.calls, "different " .. review.subject)
            world.reviews = {}
        end,
        onPurge = function(key)
            table.insert(world.calls, "purge " .. key)
            local index
            for index = #(world.gone or {}), 1, -1 do
                if world.gone[index].key == key then
                    table.remove(world.gone, index)
                end
            end
        end,
        onPurgeAll = function()
            table.insert(world.calls, "purge all")
            world.gone = {}
        end,
        countsTooltip = function()
            return { "Guild size", "3 players, all known", "5 of 9 characters online" }
        end,
        -- Officers' entries; `world.member` makes the user player 1's.
        menuFor = function(target)
            if target.kind == "player" then
                return { { text = "Set alias...", action = "alias", key = "key" .. target.id },
                    { text = "View player...", action = "view", key = "key" .. target.id } }
            end
            return { { text = "Link as alt of...", action = "setMain", key = target.key },
                { text = "Split off as own player", action = "detach", key = target.key } }
        end,
        canEdit = function(key)
            return not world.member or key == "key1"
        end,
        playerOf = function(key)
            return tonumber(string.match(key, "%d+"))
        end,
        aliasOf = function()
            return "Old"
        end,
        searchPlayers = function(key, query)
            table.insert(world.calls, "search " .. key .. " " .. query)
            if world.searchResults ~= nil then
                return world.searchResults
            end
            return { { id = 2, label = "Twos (Player002)", alias = "Twos", mainName = "Player002", color = "ffc69b6d",
                count = 3, matched = "Alty" } }
        end,
        -- Characters on their own, for Add alt...
        altCandidates = function(playerId, query)
            table.insert(world.calls, "candidates " .. playerId .. " " .. query)
            local found = {}
            local _, entry
            for _, entry in ipairs({
                { key = "flame", name = "Ragnaflame", color = "ff3fc7eb", facts = "70 Mage · Initiate",
                    seen = "Online" },
                { key = "wort", name = "Ragwort", facts = "45 Druid · Initiate", seen = "4 days ago" },
            }) do
                if string.find(string.lower(entry.name), string.lower(query), 1, true) then
                    table.insert(found, entry)
                end
            end
            return found
        end,
        onSetAlias = function(key, text)
            table.insert(world.calls, "alias " .. key .. " " .. text)
        end,
        onSetMain = function(key, playerId)
            table.insert(world.calls, "link " .. key .. " " .. playerId)
        end,
        -- `world.discordTaken` is the Discord ID player 2 has.
        discordOwner = function(_, text)
            if world.discordTaken ~= nil and string.lower(text) == world.discordTaken then
                return { id = 2, label = "Twos" }
            end
            return nil
        end,
        onSetDiscord = function(key, text)
            table.insert(world.calls, "discord " .. key .. " " .. text)
        end,
        onSetProfileText = function(key, field, text)
            table.insert(world.calls, field .. " " .. key .. " " .. text)
        end,
        onMergeInto = function(key, playerId)
            table.insert(world.calls, "merge " .. key .. " " .. playerId)
        end,
        -- `world.moved`: the player changed while the split was asked.
        onDetach = function(key, keep, asked)
            if world.moved then
                world.moved = false
                table.insert(world.calls, "moved " .. key .. " " .. tostring(asked and asked.discordId))
                return false
            end
            table.insert(world.calls, "detach " .. key .. (keep and (" " .. keep) or ""))
        end,
        -- `world.split`: what splitting off asks, for a bridge-anchored
        -- player.
        discordSplit = function()
            return world.split
        end,
        onDeclare = function(key)
            table.insert(world.calls, "declare " .. key)
            world.declared = true
        end,
        onUndoRequest = function(item)
            table.insert(world.calls, "undo " .. item.what)
            local index
            for index = #(world.waiting or {}), 1, -1 do
                if world.waiting[index] == item then
                    table.remove(world.waiting, index)
                end
            end
        end,
        onDismissOwn = function(key)
            table.insert(world.calls, "dismiss " .. key)
            local index
            for index = #(world.suggested or {}), 1, -1 do
                if world.suggested[index].key == key then
                    table.remove(world.suggested, index)
                end
            end
        end,
        onRoleToggle = function(role, on)
            table.insert(world.calls, "role " .. role .. " " .. tostring(on))
            local _, toggle
            for _, toggle in ipairs(world.toggles or {}) do
                if toggle.role == role then
                    toggle.on = on
                end
            end
        end,
    })
    world.page:Refresh()
    return world
end

-- The shown player cards, by name, top to bottom.
local function shownCards(world)
    local cards = {}
    local _, frame
    for _, frame in ipairs(world.page.list:Shown()) do
        if rawget(frame, "entry") ~= nil and frame.shown then
            table.insert(cards, frame)
        end
    end
    table.sort(cards, function(a, b)
        return a.entry.playerId < b.entry.playerId
    end)
    return cards
end

local function cardNamed(world, name)
    local _, card
    for _, card in ipairs(shownCards(world)) do
        if card.name.text == name then
            return card
        end
    end
    return nil
end

local function click(button, which)
    button.scripts.OnClick(button, which)
end

test.test("roster page: players show as cards under their section labels", function()
    local world = setup(3, 1)
    local cards = shownCards(world)

    test.assertEqual(3, #cards)
    test.assertEqual("Player001", cards[1].name.text)
    test.assertEqual("2 characters", cards[1].sub.text)
    local labels = {}
    local _, frame
    for _, frame in ipairs(world.page.list:Shown()) do
        if rawget(frame, "entry") == nil and frame.shown then
            table.insert(labels, frame.label.text)
        end
    end
    table.sort(labels)
    test.assertEqual("OFFLINE · 2, ONLINE · 1", table.concat(labels, ", "))
end)

test.test("roster page: the first player is selected and shown in the player panel", function()
    local world = setup(3, 1)

    test.assertEqual(1, world.page:Selected())
    test.assertTrue(cardNamed(world, "Player001").selected)
    test.assertEqual("Player001", world.page.detail.name.text)
end)

test.test("roster page: clicking a card selects it and shows that player", function()
    local world = setup(3, 1)
    click(cardNamed(world, "Player003"))

    test.assertEqual(3, world.page:Selected())
    test.assertTrue(cardNamed(world, "Player003").selected)
    test.assertFalse(cardNamed(world, "Player001").selected)
    test.assertEqual("Player003", world.page.detail.name.text)
end)

test.test("roster page: the ⋯ menu's Whisper and Invite reach the online player", function()
    local world = setup(3, 1)
    -- No buttons for them on the panel itself.
    test.assertFalse(world.page.detail.whisper.shown)
    test.assertFalse(world.page.detail.invite.shown)
    click(world.page.detail.actions)
    click(world.page.menu.rows[1])

    test.assertEqual("whisper Player001", world.calls[1])
end)

test.test("roster page: Whisper and Invite are greyed out for an offline player", function()
    local world = setup(3, 1)
    world.page:Refresh(2)
    click(world.page.detail.actions)

    test.assertTrue(world.page.menu.rows[1].disabled)
    test.assertTrue(world.page.menu.rows[2].disabled)
    click(world.page.menu.rows[1])
    test.assertEqual(0, #world.calls)
end)

test.test("roster page: the header shows the counts and the sync time, and Rescan rescans", function()
    local world = setup(3, 1)

    test.assertEqual("3 players · 1 online · Synced 5 minutes ago", world.page.counts.text)
    click(world.page.rescan)
    test.assertEqual("rescan", world.calls[1])
end)

test.test("roster page: the star pins the player as a Friend and their card gets the star", function()
    local world = setup(3, 1)
    click(cardNamed(world, "Player002"))
    click(world.page.detail.star)

    test.assertEqual("toggle 2", world.calls[1])
    test.assertEqual(2, world.page:Selected())
    test.assertTrue(cardNamed(world, "Player002").star.shown)
end)

test.test("roster page: 550 players build only the frames the viewport needs", function()
    local world = setup(550, 40)
    local list = world.page.list
    local bound = math.ceil(world.addon.RosterPage.VIEWPORT / world.addon.RosterPage.CARD_HEIGHT) + 1

    test.assertTrue(list:Built("player") <= bound, "built " .. list:Built("player") .. " cards")
    -- Scrolling all the way down refills the same frames.
    local notch
    for notch = 1, 1000 do
        list.scripts.OnMouseWheel(list, -1)
    end
    test.assertTrue(list:Built("player") <= bound, "built " .. list:Built("player") .. " cards")
    test.assertTrue(list:Built("section") <= 2)
    local cards = shownCards(world)
    test.assertEqual("Player550", cards[#cards].name.text)
    -- And back up.
    for notch = 1, 1000 do
        list.scripts.OnMouseWheel(list, 1)
    end
    test.assertEqual(0, list:Offset())
    test.assertEqual("Player001", shownCards(world)[1].name.text)
end)

test.test("roster page: showing a player keeps their card in view", function()
    local world = setup(550, 40)
    world.page:Refresh(300)

    test.assertEqual(300, world.page:Selected())
    test.assertTrue(world.page.list:Offset() > 0)
    test.assertTrue(cardNamed(world, "Player300").selected)
    test.assertEqual("Player300", world.page.detail.name.text)
end)

test.test("roster page: with nobody to show, the panel says so", function()
    local world = setup(0)

    test.assertEqual(nil, world.page:Selected())
    test.assertEqual(world.addon.RosterPage.EMPTY, world.page.detail.hint.text)
    test.assertEqual(0, #shownCards(world))
end)

test.test("roster page: the column starts with no search, by Name, any rank and everyone", function()
    local world = setup(3, 1)

    test.assertEqual("", world.filters.search)
    test.assertEqual("name", world.filters.sort)
    test.assertEqual(nil, world.filters.rank)
    test.assertFalse(world.filters.onlineOnly)
    test.assertEqual("Sort: Name", world.page.sortButton.label.text)
    test.assertEqual("Any rank", world.page.rankButton.label.text)
    test.assertFalse(world.page.onlineSwitch:IsOn())
end)

test.test("roster page: typing a search narrows the list", function()
    local world = setup(3, 1)
    local box = world.page.search.box
    box:SetText("player002")
    box.scripts.OnTextChanged(box, true)

    test.assertEqual("player002", world.filters.search)
    local cards = shownCards(world)
    test.assertEqual(1, #cards)
    test.assertEqual("Player002", cards[1].name.text)
end)

test.test("roster page: Sort opens its choices and picking one re-sorts", function()
    local world = setup(3, 1)
    click(world.page.sortButton)
    local menu = world.page.menu

    test.assertTrue(menu:IsOpen())
    test.assertEqual("Name", menu.rows[1].label.text)
    test.assertEqual("Grouped with", menu.rows[4].label.text)
    click(menu.rows[3])
    test.assertEqual("rank", world.filters.sort)
    test.assertEqual("Sort: Rank", world.page.sortButton.label.text)
end)

test.test("roster page: Rank offers Any rank and each rank, and filters by the one picked", function()
    local world = setup(3, 1)
    click(world.page.rankButton)
    local menu = world.page.menu

    test.assertEqual("Any rank", menu.rows[1].label.text)
    test.assertEqual("Guild Master", menu.rows[2].label.text)
    test.assertEqual("Member", menu.rows[3].label.text)
    click(menu.rows[3])
    test.assertEqual(2, world.filters.rank)
    test.assertEqual("Rank: Member", world.page.rankButton.label.text)

    click(world.page.rankButton)
    click(menu.rows[1])
    test.assertEqual(nil, world.filters.rank)
    test.assertEqual("Any rank", world.page.rankButton.label.text)
end)

test.test("roster page: Online only hides offline players, and a hidden selection moves to the first shown", function()
    local world = setup(3, 1)
    click(cardNamed(world, "Player003"))
    click(world.page.onlineSwitch)

    test.assertTrue(world.filters.onlineOnly)
    test.assertTrue(world.page.onlineSwitch:IsOn())
    test.assertEqual(1, #shownCards(world))
    test.assertEqual(1, world.page:Selected())
    test.assertEqual("Player001", world.page.detail.name.text)
end)

test.test("roster page: the selection stays while its player is still shown", function()
    local world = setup(3, 1)
    click(cardNamed(world, "Player003"))
    local box = world.page.search.box
    box:SetText("3")
    box.scripts.OnTextChanged(box, true)

    test.assertEqual(3, world.page:Selected())
    test.assertTrue(cardNamed(world, "Player003").selected)
    -- Refreshed with the filters still on, it keeps them.
    world.page:Refresh()
    test.assertEqual("3", world.filters.search)
    test.assertEqual(3, world.page:Selected())
end)

-- The labels of the page's open context menu, in order.
local function menuLabels(world)
    local labels = {}
    local _, item
    for _, item in ipairs(world.page.menu.items or {}) do
        table.insert(labels, item.label)
    end
    return table.concat(labels, ", ")
end

test.test("roster page: right-clicking a card lists its actions, and View player... shows that player", function()
    local world = setup(3, 1)
    local card = cardNamed(world, "Player003")
    click(card, "RightButton")

    test.assertEqual("Set alias..., View player...", menuLabels(world))
    test.assertEqual("Player003", world.page.menu.titleText)
    click(world.page.menu.rows[2])
    test.assertEqual(3, world.page:Selected())
    test.assertEqual("Player003", world.page.detail.name.text)
end)

test.test("roster page: Set alias... asks for the alias, starting with the current one", function()
    local world = setup(3, 1)
    click(cardNamed(world, "Player002"), "RightButton")
    click(world.page.menu.rows[1])
    local prompt = world.page.prompt

    test.assertTrue(prompt:IsOpen())
    test.assertEqual("Old", prompt.single:GetValue())
    prompt.single:SetValue("Newname")
    click(prompt.save)
    test.assertFalse(prompt:IsOpen())
    test.assertEqual("alias key2 Newname", world.calls[1])
end)

test.test("roster page: Cancel closes the prompt without saving", function()
    local world = setup(3, 1)
    click(cardNamed(world, "Player002"), "RightButton")
    click(world.page.menu.rows[1])
    click(world.page.prompt.cancel)

    test.assertFalse(world.page.prompt:IsOpen())
    test.assertEqual(0, #world.calls)
end)

test.test("roster page: a character card's Link as alt of... picks the player from a search", function()
    local world = setup(3, 1)
    local card = world.page.detail.characterCards[1]
    click(card, "RightButton")

    test.assertEqual("Link as alt of..., Split off as own player", menuLabels(world))
    click(world.page.menu.rows[1])
    test.assertTrue(world.page:PickerOpen())
    test.assertTrue(world.page.picker.shown)
    test.assertTrue(world.page.detail.shown, "the panel stays, dimmed behind the picker")
    test.assertEqual(world.addon.RosterPage.DIMMED_ALPHA, world.page.side.alpha)
    test.assertEqual("Link as alt of", world.page.picker.title.text)
    test.assertEqual("Link Player001 as an alt of:", world.page.picker.prompt.text)
    test.assertEqual("PLAYERS · 1", world.page.picker.label.text)
    test.assertEqual("Matches aliases, every character's name, Discord aliases and Discord IDs.",
        world.page.picker.footnote.text)
    test.assertEqual("search key1 ", world.calls[1])
    local row = world.page.picker.rows[1]
    -- The alias, the main in class color with the count, and the alt the
    -- search hit.
    test.assertEqual("Twos", row.name.text)
    test.assertEqual("|cffc69b6dPlayer002|r · 3 characters", row.sub.text)
    test.assertEqual("alt: Alty", row.seen.text)
    test.assertTrue(row.scripts.OnClick ~= nil)
    click(row)
    test.assertEqual("link key1 2", world.calls[2])
    test.assertFalse(world.page:PickerOpen())
    test.assertTrue(world.page.detail.shown)
    test.assertEqual(1, world.page.side.alpha)
end)

test.test("roster page: Add alt... shows on players the user may change, and only those", function()
    local world = setup(3, 1)
    local detail = world.page.detail
    test.assertTrue(detail.addAlt.shown, "an officer may change anyone")
    test.assertEqual("Add alt...", detail.addAlt.label.text)

    world.member = true
    click(cardNamed(world, "Player002"))
    test.assertFalse(detail.addAlt.shown, "a member, on someone else's player")
    click(cardNamed(world, "Player001"))
    test.assertTrue(detail.addAlt.shown, "a member, on their own player")

    -- Only on the Characters tab.
    detail:ShowTab("bio")
    test.assertFalse(detail.addAlt.shown)
end)

test.test("roster page: Add alt... picks a character on its own in a popup over the dimmed panel", function()
    local world = setup(3, 1)
    local page, picker = world.page, world.page.picker
    click(page.detail.addAlt)

    test.assertTrue(page:PickerOpen())
    test.assertTrue(picker.shown)
    test.assertTrue(page.detail.shown)
    test.assertEqual(world.addon.RosterPage.DIMMED_ALPHA, page.side.alpha)
    test.assertEqual("Add alt", picker.title.text)
    test.assertEqual("Add a character to Player001's player:", picker.prompt.text)
    test.assertEqual("Search characters", picker.search.placeholder.text)
    test.assertEqual("CHARACTERS ON THEIR OWN · 2", picker.label.text)
    test.assertContains(picker.footnote.text, "right-click it and use Link as alt of...")
    test.assertEqual("candidates 1 ", world.calls[1])
    local row = picker.rows[1]
    test.assertEqual("|cff3fc7ebRagnaflame|r", row.name.text)
    test.assertEqual("70 Mage · Initiate", row.sub.text)
    test.assertEqual("Online", row.seen.text)
    test.assertTrue(row.scripts.OnClick ~= nil, "a row is a Button with OnClick")

    -- The search filters them.
    picker.search.box:SetText("wort")
    picker.search.box.scripts.OnTextChanged(picker.search.box, true)
    test.assertEqual("CHARACTERS ON THEIR OWN · 1", picker.label.text)
    test.assertEqual("Ragwort", picker.rows[1].name.text)
    test.assertFalse(picker.rows[2].shown)

    -- Picking links it to this player, and the picker closes.
    click(picker.rows[1])
    test.assertEqual("link wort 1", world.calls[#world.calls])
    test.assertFalse(page:PickerOpen())
    test.assertFalse(picker.shown)
    test.assertEqual(1, page.side.alpha)
end)

test.test("roster page: the picker's X, Cancel and a click outside close it without picking", function()
    local world = setup(3, 1)
    local page = world.page
    click(page.detail.addAlt)
    click(page.picker.close)
    test.assertFalse(page:PickerOpen())
    test.assertEqual(1, page.side.alpha)

    click(page.detail.addAlt)
    click(page.picker.cancel)
    test.assertFalse(page:PickerOpen())
    test.assertFalse(page.picker.shown)
    test.assertFalse(page.picker.catcher.shown, "nothing left over the page")
    -- Nothing was linked: the candidates were only asked for, once a time.
    test.assertEqual(2, #world.calls)
    test.assertEqual("candidates 1 ", world.calls[1])
    test.assertEqual("candidates 1 ", world.calls[2])

    -- It's a popup: a click anywhere else on the page closes it.
    click(page.detail.addAlt)
    test.assertTrue(page.picker.catcher.shown)
    click(page.picker.catcher)
    test.assertFalse(page:PickerOpen())
    test.assertFalse(page.picker.catcher.shown)
    test.assertEqual(1, page.side.alpha)
    test.assertEqual(3, #world.calls, "still nothing linked")
end)

test.test("roster page: the logged-in character's role toggles are Buttons that save the role", function()
    local world = setup(3, 1)
    world.toggles = { { role = "tank", label = "Tank", on = true }, { role = "dps", label = "DPS", on = false } }
    world.page:Refresh()
    local card = world.page.detail.characterCards[1]

    test.assertEqual("", card.roles.text, "toggles in place of the roles text")
    test.assertTrue(card.toggles[1].shown)
    test.assertEqual("Tank", card.toggles[1].label.text)
    test.assertEqual("green", card.toggles[1].borderColor, "on")
    test.assertEqual("border", card.toggles[2].borderColor, "off")
    test.assertTrue(card.toggles[1].scripts.OnClick ~= nil)

    click(card.toggles[2])
    test.assertEqual("role dps true", world.calls[1])
    test.assertEqual("green", world.page.detail.characterCards[1].toggles[2].borderColor, "redrawn")
    click(world.page.detail.characterCards[1].toggles[1])
    test.assertEqual("role tank false", world.calls[2])

    -- Another player's card: roles as text, no toggles.
    click(cardNamed(world, "Player002"))
    card = world.page.detail.characterCards[1]
    test.assertEqual("Tank, DPS", card.roles.text)
    test.assertFalse(card.toggles[1].shown)
end)

test.test("roster page: your other characters on this computer, with Add as alt and Dismiss", function()
    local world = setup(3, 1)
    local detail = world.page.detail
    test.assertFalse(detail.ownLabel.shown, "hidden with nothing to suggest")

    world.suggested = { { key = "ember", name = "Embervow", color = "ff3fc7eb", facts = "70 Mage · on its own" },
        { key = "quill", name = "Quillwick", facts = "60 Warrior · on its own" } }
    world.page:Refresh()
    test.assertTrue(detail.ownLabel.shown)
    test.assertEqual("YOUR OTHER CHARACTERS ON THIS COMPUTER", detail.ownLabel.text)
    local row = detail.ownRows[1]
    test.assertEqual("|cff3fc7ebEmbervow|r", row.name.text)
    test.assertEqual("70 Mage · on its own", row.facts.text)
    test.assertEqual("Add as alt", row.adopt.label.text)
    test.assertTrue(detail.ownRows[2].shown)

    click(detail.ownRows[2].dismiss)
    test.assertEqual("dismiss quill", world.calls[1])
    test.assertFalse(detail.ownRows[2].shown, "gone from the section")

    click(detail.ownRows[1].adopt)
    test.assertEqual("link ember 1", world.calls[2])

    -- Never on someone else's player.
    click(cardNamed(world, "Player002"))
    test.assertFalse(detail.ownLabel.shown)
    test.assertFalse(detail.ownRows[1].shown)
end)

test.test("roster page: Waiting for an officer lists your requests with Undo", function()
    local world = setup(3, 1)
    local detail = world.page.detail
    test.assertFalse(detail.waitLabel.shown, "hidden with nothing waiting")

    world.waiting = { { character = "key1", what = "link", target = "quill", text = "Quillwick as an alt of Player001",
        ago = "sent 2 hours ago" }, { character = "key1", what = "alias", text = "Alias: Tooly", ago = "sent just now" } }
    world.page:Refresh()
    test.assertTrue(detail.waitLabel.shown)
    test.assertEqual("WAITING FOR AN OFFICER · 2", detail.waitLabel.text)
    test.assertContains(detail.waitRows[1].text.text, "Quillwick as an alt of Player001")
    test.assertContains(detail.waitRows[1].text.text, "sent 2 hours ago")
    test.assertEqual("Undo", detail.waitRows[1].undo.label.text)

    click(detail.waitRows[1].undo)
    test.assertEqual("undo link", world.calls[1])
    test.assertEqual("WAITING FOR AN OFFICER · 1", detail.waitLabel.text, "it leaves the list")
    click(detail.waitRows[1].undo)
    test.assertFalse(detail.waitLabel.shown)

    -- Never on someone else's player.
    world.waiting = { { character = "key1", what = "alias", text = "Alias: Tooly", ago = "" } }
    click(cardNamed(world, "Player002"))
    test.assertFalse(detail.waitLabel.shown)
end)

test.test("roster page: the picker stays open over the panel when the roster changes", function()
    local world = setup(3, 1)
    click(world.page.detail.characterCards[1], "RightButton")
    click(world.page.menu.rows[1])
    world.page:Refresh()

    test.assertTrue(world.page:PickerOpen())
    test.assertTrue(world.page.picker.shown)
    test.assertEqual(world.addon.RosterPage.DIMMED_ALPHA, world.page.side.alpha)
    click(world.page.picker.cancel)
    test.assertFalse(world.page:PickerOpen())
    test.assertFalse(world.page.picker.shown)
    test.assertEqual(1, world.page.side.alpha)
end)

test.test("roster page: the ⋯ menu offers Whisper, Invite, Set alias..., Set Discord... and Merge into player...", function()
    local world = setup(3, 1)
    local actions = world.page.detail.actions

    test.assertTrue(actions.shown)
    click(actions)
    test.assertEqual("Whisper, Invite, Set alias..., Set Discord..., Merge into player...", menuLabels(world))
    click(world.page.menu.rows[5])
    test.assertEqual("Merge into player", world.page.picker.title.text)
    test.assertEqual("Merge Player001 into player:", world.page.picker.prompt.text)
    test.assertTrue(world.page.picker.shown)
    test.assertTrue(world.page.detail.shown, "behind the picker, dimmed")
    test.assertEqual(world.addon.RosterPage.DIMMED_ALPHA, world.page.side.alpha)
    -- Picking merges: the player's main joins the picked player.
    click(world.page.picker.rows[1])
    test.assertEqual("link key1 2", world.calls[#world.calls])
    test.assertFalse(world.page:PickerOpen())
end)

test.test("roster page: Merge into player... finds players by Discord alias or ID too", function()
    local world = setup(3, 1)
    world.searchResults = { { id = 2, label = "Twos", alias = "Twos", mainName = "Player002", count = 1,
        discord = "twosie", discordMatched = true } }
    click(world.page.detail.actions)
    click(world.page.menu.rows[5])

    test.assertEqual("Search by alias, character or Discord", world.page.picker.search.placeholder.text)
    test.assertContains(world.page.picker.footnote.text, "Discord aliases and Discord IDs")
    test.assertEqual("Discord: twosie", world.page.picker.rows[1].seen.text)
end)

test.test("roster page: an officer's Set Discord... has the alias and the Discord ID, and a taken ID asks to merge",
    function()
    local world = setup(3, 1)
    world.officer = true
    world.discordTaken = "twosie"
    world.discordAlias = "Zade"
    world.discordId = "zadethor"
    world.page:Refresh(1)
    local prompt = world.page.prompt
    local function setDiscord(alias, id)
        click(world.page.detail.actions)
        click(world.page.menu.rows[4])
        prompt.single:SetValue(alias)
        prompt.second:SetValue(id)
        prompt:Save()
    end

    click(world.page.detail.actions)
    click(world.page.menu.rows[4])
    test.assertEqual("Discord for Player001", prompt.title.text)
    test.assertEqual("Discord alias", prompt.label.text)
    test.assertContains(prompt.note.text, "Leave empty to clear.")
    test.assertTrue(prompt.note.shown)
    test.assertEqual("Zade", prompt.single:GetValue())
    test.assertEqual("Discord ID (officers)", prompt.secondLabel.text)
    test.assertContains(prompt.secondNote.text, "Unique: one player only. Leave empty to clear.")
    test.assertTrue(prompt.second.shown)
    test.assertEqual("zadethor", prompt.second:GetValue())
    prompt:Close()

    -- Only what changed is saved: the alias, the Discord ID, or both.
    local calls = #world.calls
    setDiscord("Zade", "zadethor")
    test.assertEqual(calls, #world.calls, "nothing changed")
    setDiscord("Zade the Brave", "zadethor")
    test.assertEqual("discordAlias key1 Zade the Brave", world.calls[#world.calls])
    setDiscord("", "")
    test.assertEqual("discordAlias key1 ", world.calls[#world.calls - 1], "both cleared")
    test.assertEqual("discord key1 ", world.calls[#world.calls])

    setDiscord("Zade", "Twosie")
    local confirm = world.page.confirm
    test.assertTrue(confirm:IsOpen())
    test.assertEqual("Discord ID Already Used", confirm.title.text)
    test.assertContains(confirm.text.text, "Twosie is already on Twos's player")
    test.assertContains(confirm.text.text, "Merge Player001 with that player?")
    test.assertContains(confirm.text.text, "Yes: Player001 and all its characters join Twos's player.")
    test.assertContains(confirm.text.text, "No: the Discord ID isn't saved, and nothing merges.")
    -- It wraps across the dialog, its height set for every line.
    test.assertTrue(confirm.text.wordWrap)
    test.assertEqual(1, confirm.text.anchors, "only its top left, so its height isn't pinned")
    test.assertEqual(world.addon.Widgets.PROMPT_WIDTH - 2 * world.addon.Theme.SPACING.l, confirm.text.width)
    test.assertEqual("Yes", confirm.action.labelText)
    test.assertEqual("No", confirm.cancel.labelText)
    -- No: nothing is saved, not even the Discord ID.
    calls = #world.calls
    click(confirm.cancel)
    test.assertEqual(calls, #world.calls)

    -- Yes: the player merges into the one with that Discord ID.
    setDiscord("Zade", "Twosie")
    click(world.page.confirm.action)
    test.assertEqual("merge key1 2", world.calls[#world.calls])

    -- A Discord ID nobody else has is saved at once, capitals and all.
    setDiscord("Zade", "Final Asgard")
    test.assertFalse(world.page.confirm:IsOpen())
    test.assertEqual("discord key1 Final Asgard", world.calls[#world.calls])
end)

test.test("roster page: a Discord ID the bridge locked is greyed out, and only the alias is saved", function()
    local world = setup(3, 1)
    world.officer = true
    world.discordAlias = "Bright"
    world.discordId = "Brightmane"
    world.discordLocked = true
    world.page:Refresh(1)
    local prompt = world.page.prompt
    click(world.page.detail.actions)
    click(world.page.menu.rows[4])

    test.assertTrue(prompt.second.shown)
    test.assertTrue(prompt.second.locked)
    test.assertEqual(world.addon.Widgets.LOCKED_ALPHA, prompt.second.alpha)
    test.assertEqual("Brightmane", prompt.second:GetValue())
    test.assertContains(prompt.secondNote.text, "Set by the Discord bridge")
    -- Typing into it anyway changes nothing.
    prompt.second:SetValue("")
    prompt.single:SetValue("Bright Light")
    prompt:Save()
    test.assertEqual("discordAlias key1 Bright Light", world.calls[#world.calls])
    test.assertEqual(1, #world.calls, "never the Discord ID")

    -- Unlocked again, the box takes typing.
    world.discordLocked = nil
    world.page:Refresh(1)
    click(world.page.detail.actions)
    click(world.page.menu.rows[4])
    test.assertFalse(prompt.second.locked)
    test.assertEqual(1, prompt.second.alpha)
end)

test.test("roster page: a member's Set Discord... edits only their alias and shows the Discord ID", function()
    local world = setup(3, 1)
    world.member = true
    world.discordId = "zadethor"
    world.page:Refresh(1)
    local prompt = world.page.prompt
    click(world.page.detail.actions)
    click(world.page.menu.rows[4])

    test.assertEqual("Your Discord", prompt.title.text)
    test.assertEqual("Discord alias", prompt.label.text)
    test.assertEqual("", prompt.single:GetValue())
    test.assertFalse(prompt.second.shown, "no Discord ID box")
    test.assertEqual("Discord ID: zadethor", prompt.secondLabel.text)
    test.assertEqual("Only officers set the Discord ID. Ask one in Discord.", prompt.secondNote.text)
    prompt.single:SetValue("Zade")
    prompt:Save()
    test.assertEqual("discordAlias key1 Zade", world.calls[#world.calls])
    test.assertEqual(1, #world.calls, "never the Discord ID")
end)

test.test("roster page: the Bio tab's Discord row opens the same Set Discord... popup", function()
    local world = setup(3, 1)
    world.officer = true
    world.discordAlias = "Zade"
    world.bioRows = { { kind = "section", text = "Discord", field = "discord" },
        { kind = "about", text = "Alias: Zade" }, { kind = "about", text = "Discord ID: Not set" } }
    world.page:Refresh(1)
    world.page.detail:ShowTab("bio")
    local edit = world.page.detail.edits[1]
    test.assertTrue(edit.shown)
    test.assertEqual("discord", edit.field)
    click(edit)

    local prompt = world.page.prompt
    test.assertTrue(prompt:IsOpen())
    test.assertEqual("Discord for Player001", prompt.title.text)
    test.assertEqual("Zade", prompt.single:GetValue())
    test.assertTrue(prompt.second.shown)
end)

test.test("roster page: the ⋯ menu offers Declare as main until the main is declared", function()
    local world = setup(3, 1)
    world.declared = false
    world.page:Refresh(1)

    click(world.page.detail.actions)
    test.assertEqual("Whisper, Invite, Set alias..., Set Discord..., Merge into player..., Declare as main",
        menuLabels(world))
    click(world.page.menu.rows[6])
    test.assertEqual("declare key1", world.calls[#world.calls])

    click(world.page.detail.actions)
    test.assertEqual("Whisper, Invite, Set alias..., Set Discord..., Merge into player...", menuLabels(world))
    world.page.menu:Close()

    -- Not on a player the user can't change.
    world.declared = false
    world.member = true
    world.page:Refresh(2)
    click(world.page.detail.actions)
    test.assertEqual("Whisper, Invite", menuLabels(world))
end)

test.test("roster page: on someone else's player, a member's ⋯ has only Whisper and Invite, and there's no Edit", function()
    local world = setup(3, 1)
    world.member = true
    world.page:Refresh(2)

    test.assertTrue(world.page.detail.actions.shown)
    click(world.page.detail.actions)
    test.assertEqual("Whisper, Invite", menuLabels(world))
    world.page.menu:Close()
    world.page.detail:ShowTab("bio")
    test.assertEqual(0, #world.page.detail.edits)

    world.page:Refresh(1)
    click(world.page.detail.actions)
    test.assertEqual("Whisper, Invite, Set alias..., Set Discord..., Merge into player...", menuLabels(world))
end)

test.test("roster page: a card shows its tag after the name", function()
    local world = setup(3, 1)
    world.tag = "Officer"
    world.page:Refresh()

    test.assertEqual("Officer", cardNamed(world, "Player002").tag.text)
    world.tag = nil
    world.page:Refresh()
    test.assertEqual("", cardNamed(world, "Player002").tag.text)
end)

test.test("roster page: a short list has no scroll bar", function()
    local world = setup(3, 1)

    test.assertFalse(world.page.list.bar.shown)
end)

test.test("roster page: a long list has a scroll bar that jumps through it", function()
    local world = setup(550, 40)
    local bar = world.page.list.bar

    test.assertTrue(bar.shown)
    bar.scripts.OnValueChanged(bar, 999999)
    local cards = shownCards(world)
    test.assertEqual("Player550", cards[#cards].name.text)
    bar.scripts.OnValueChanged(bar, 0)
    test.assertEqual(0, world.page.list:Offset())
    test.assertEqual("Player001", shownCards(world)[1].name.text)
end)

-- The shown cards' names in list order (by where each sits).
local function cardOrder(world)
    local cards = {}
    local _, frame
    for _, frame in ipairs(world.page.list:Shown()) do
        if rawget(frame, "entry") ~= nil and frame.shown then
            table.insert(cards, frame)
        end
    end
    local rows = world.page.list:Rows()
    local index = {}
    local position
    for position = 1, #rows do
        local row = rows[position]
        index[row] = position
    end
    table.sort(cards, function(a, b)
        return index[a.entry] < index[b.entry]
    end)
    local names = {}
    local _, card
    for _, card in ipairs(cards) do
        table.insert(names, card.name.text)
    end
    return table.concat(names, ", ")
end

test.test("roster page: a roster update shows what's new without sorting the list again", function()
    local world = setup(3, 3)
    world.flat = true
    world.page:Refresh()
    world.reverse = true
    world.players[2].online = false
    world.page:Update()

    -- Player002 went offline: their dot changes, but nobody moves.
    test.assertEqual("Player001, Player002, Player003", cardOrder(world))
    test.assertFalse(cardNamed(world, "Player002").entry.online)

    -- A sort (or filter, or search) change sorts it again.
    world.page:Refresh()
    test.assertEqual("Player003, Player002, Player001", cardOrder(world))
end)

test.test("roster page: a player new to the list goes after the rest on an update", function()
    local world = setup(3, 3)
    table.insert(world.players, 1, { playerId = 9, name = "Player000", online = true })
    world.players[9] = world.players[1]
    world.page:Update()

    test.assertEqual("Player001, Player002, Player003, Player000", cardOrder(world))
end)

test.test("roster page: a roster update leaves the list where it's scrolled to", function()
    local world = setup(550, 40)
    world.page:Refresh(1)
    world.page.list:ScrollTo(5000)
    local offset = world.page.list:Offset()
    world.page:Update()

    test.assertEqual(offset, world.page.list:Offset())
    test.assertEqual(1, world.page:Selected())
end)

test.test("roster page: under Online only, a player who logs off keeps their card until the list is sorted again", function()
    local world = setup(3, 3)
    world.flat = true
    click(world.page.onlineSwitch)
    world.players[2].online = false
    table.insert(world.players, { playerId = 4, name = "Player004", online = false })
    table.insert(world.players, { playerId = 5, name = "Player005", online = true })
    world.page:Update()

    -- Player002 stays where they were, now offline; only the new online
    -- player is added.
    test.assertEqual("Player001, Player002, Player003, Player005", cardOrder(world))
    test.assertFalse(cardNamed(world, "Player002").entry.online)

    world.page:Refresh()
    test.assertEqual("Player001, Player003, Player005", cardOrder(world))
end)

test.test("roster page: hovering the counts shows the guild's size, characters included", function()
    local world = setup(3, 1)
    local shown = {}
    world.environment.GameTooltip = {
        SetOwner = function() end,
        SetText = function(_, text)
            shown = { text }
        end,
        AddLine = function(_, text)
            table.insert(shown, text)
        end,
        Show = function(self)
            self.open = true
        end,
        Hide = function(self)
            self.open = false
        end,
    }
    local hover = world.page.countsHover
    hover.scripts.OnEnter(hover)

    test.assertTrue(world.environment.GameTooltip.open)
    test.assertEqual("Guild size | 3 players, all known | 5 of 9 characters online", table.concat(shown, " | "))
    hover.scripts.OnLeave(hover)
    test.assertFalse(world.environment.GameTooltip.open)
end)

-- Officers' tabs ---------------------------------------------------------------

-- Two departed characters: Oldalt, whose player still has Player001 in the
-- guild, and Gonzo, whose whole player left.
local function departedRows()
    return {
        { key = "oldalt", name = "Oldalt", level = 30, className = "Mage", color = "ff3fc7eb", player = "Player001",
            left = "Left 2 days ago", remaining = { "Player001" } },
        { key = "gonzo", name = "Gonzo", level = 60, className = "Rogue", player = "Gonzo",
            left = "Left 9 days ago", remaining = {} },
    }
end

-- The shown departed rows, top to bottom.
local function departedShown(world)
    local rows = {}
    local _, frame
    for _, frame in ipairs(world.page.departedList:Shown()) do
        if frame.shown then
            table.insert(rows, frame)
        end
    end
    table.sort(rows, function(a, b)
        return a.entry.key > b.entry.key
    end)
    return rows
end

test.test("roster page: a member gets the roster with no tabs", function()
    local world = setup(3, 1)

    test.assertFalse(world.page.tabs.shown)
    test.assertTrue(world.page.membersBody.shown)
    test.assertFalse(world.page.departedBody.shown)
end)

test.test("roster page: an officer gets Members and Departed tabs, on Members", function()
    local world = setup(3, 1)
    world.officer = true
    world.gone = departedRows()
    world.page:Refresh()
    local tabs = world.page.tabs

    test.assertTrue(tabs.shown)
    test.assertEqual("Members", tabs.tabs[1].label.text)
    test.assertEqual("Departed · 2", tabs.tabs[2].label.text)
    test.assertEqual("Review", tabs.tabs[3].label.text, "nothing to review: no count")
    test.assertEqual("members", tabs:Selected())
    test.assertTrue(world.page.membersBody.shown)

    click(tabs.tabs[2])
    test.assertTrue(world.page.departedBody.shown)
    test.assertFalse(world.page.membersBody.shown)
end)

test.test("roster page: Departed lists each character with its player, when it left and who's still in", function()
    local world = setup(3, 1)
    world.officer = true
    world.gone = departedRows()
    world.page:Refresh()
    click(world.page.tabs.tabs[2])

    test.assertTrue(world.page.departedBody.shown)
    test.assertFalse(world.page.membersBody.shown)
    test.assertEqual("2 characters have left the guild.", world.page.departedSummary.text)
    local rows = departedShown(world)
    test.assertEqual(2, #rows)
    test.assertEqual("|cff3fc7ebOldalt|r  |cff9d9d9dLevel 30 Mage|r", rows[1].name.text)
    test.assertEqual("Player001 · Left 2 days ago · Still in the guild: Player001", rows[1].sub.text)
    test.assertEqual("Gonzo · Left 9 days ago · The whole player left", rows[2].sub.text)
end)

test.test("roster page: Purge purges one departed character and the count follows", function()
    local world = setup(3, 1)
    world.officer = true
    world.gone = departedRows()
    world.page:Refresh()
    click(world.page.tabs.tabs[2])
    click(departedShown(world)[2].purge)

    test.assertEqual("purge gonzo", world.calls[1])
    test.assertEqual(1, #departedShown(world))
    test.assertEqual("Departed · 1", world.page.tabs.tabs[2].label.text)
end)

test.test("roster page: Purge all departed asks first, and Cancel backs out", function()
    local world = setup(3, 1)
    world.officer = true
    world.gone = departedRows()
    world.page:Refresh()
    click(world.page.tabs.tabs[2])
    local purgeAll = world.page.purgeAll

    click(purgeAll)
    test.assertEqual(0, #world.calls)
    test.assertEqual("Purge all 2?", purgeAll.label.text)
    test.assertTrue(world.page.purgeCancel.shown)
    click(world.page.purgeCancel)
    test.assertEqual("Purge all departed", purgeAll.label.text)
    test.assertEqual(0, #world.calls)

    click(purgeAll)
    click(purgeAll)
    test.assertEqual("purge all", world.calls[1])
    test.assertEqual("Departed · 0", world.page.tabs.tabs[2].label.text)
    test.assertTrue(world.page.noDeparted.shown)
    test.assertFalse(purgeAll.active)
end)

test.test("roster page: an officer demoted to member loses the tabs", function()
    local world = setup(3, 1)
    world.officer = true
    world.page:Refresh()
    click(world.page.tabs.tabs[2])
    world.officer = false
    world.page:Refresh()

    test.assertFalse(world.page.tabs.shown)
    test.assertTrue(world.page.membersBody.shown)
    test.assertFalse(world.page.departedBody.shown)
end)

-- The panel's Rank tab --------------------------------------------------------------

-- A Due checklist for the panel: an automated item met, one missing, an
-- officer check and one that needs a note.
local function dueChecklist(editable)
    return function(playerId)
        return {
            playerId = playerId,
            key = "key" .. playerId,
            status = "Due",
            statusText = "Due",
            rankText = "→ Member",
            promoteText = "",
            editable = editable,
            items = {
                { id = "days", label = "In the guild 7 days", state = "met", detail = "30 days (needs 7)" },
                { id = "level", label = "Level 70", state = "missing", detail = "level 66 of 70" },
                { id = "rules", label = "Read the rules", check = true, checked = true, state = "ticked",
                    detail = "by Toolbox" },
                { id = "interview", label = "Interview", check = true, needsNote = true, checked = false,
                    state = "unticked", detail = "" },
            },
        }
    end
end

local function rankTab(world)
    local detail = world.page.detail
    detail.tabs.tabs[5].scripts.OnClick(detail.tabs.tabs[5], "LeftButton")
    return detail
end

test.test("roster page: the panel's Rank tab shows only with a checklist", function()
    local world = setup()
    world.page:Refresh()
    test.assertFalse(world.page.detail.tabs.tabs[5].shown)

    world.checklist = dueChecklist(true)
    world.page:Refresh()
    test.assertTrue(world.page.detail.tabs.tabs[5].shown)
    test.assertEqual("Rank", world.page.detail.tabs.tabs[5].label.text)
end)

test.test("roster page: the Rank tab shows the status, the rank promoted to and each requirement in words", function()
    local world = setup()
    world.checklist = dueChecklist(true)
    world.page:Refresh()
    local detail = rankTab(world)

    test.assertEqual("rank", detail.tabs:Selected())
    test.assertEqual("Due · → Member", detail.lines[1].text)
    local rows = detail.rankRows
    test.assertEqual("In the guild 7 days", rows[1].label.text)
    test.assertEqual("30 days (needs 7)", rows[1].detail.text)
    test.assertEqual("green", rows[1].color)
    test.assertFalse(rows[1].box.shown)
    test.assertEqual("red", rows[2].color)
    test.assertTrue(rows[3].box.shown)
    test.assertTrue(rows[3].box:IsChecked())
    test.assertEqual("by Toolbox", rows[3].detail.text)
    test.assertTrue(detail.snooze.shown)
end)

test.test("roster page: an officer ticks, notes, overrides and snoozes from the Rank tab", function()
    local world = setup()
    world.checklist = dueChecklist(true)
    world.page:Refresh()
    local detail = rankTab(world)
    local rows = detail.rankRows

    rows[3].box.scripts.OnClick(rows[3].box, "LeftButton")
    test.assertEqual("tick key1 rules false", world.calls[#world.calls])

    -- A check that needs a note asks for it first.
    rows[4].box.scripts.OnClick(rows[4].box, "LeftButton")
    test.assertTrue(detail.prompt:IsOpen())
    detail.prompt.single:SetValue("Talked on Discord")
    detail.prompt.save.scripts.OnClick(detail.prompt.save, "LeftButton")
    test.assertEqual("tick key1 interview true Talked on Discord", world.calls[#world.calls])

    -- Right-click a failed automated one to override it.
    rows[2].scripts.OnClick(rows[2], "RightButton")
    test.assertEqual("Override as met...", detail.menu.rows[1].label.text)
    detail.menu.rows[1].scripts.OnClick(detail.menu.rows[1], "LeftButton")
    detail.prompt.single:SetValue("Levels on an alt")
    detail.prompt.save.scripts.OnClick(detail.prompt.save, "LeftButton")
    test.assertEqual("tick key1 level true Levels on an alt", world.calls[#world.calls])

    detail.snooze.scripts.OnClick(detail.snooze, "LeftButton")
    test.assertEqual("snooze key1", world.calls[#world.calls])
    -- Still on the Rank tab, shown again.
    test.assertEqual("rank", detail.tabs:Selected())
end)

test.test("roster page: a refused tick on the Rank tab says why", function()
    local world = setup()
    world.checklist = dueChecklist(true)
    world.page:Refresh()
    local rows = rankTab(world).rankRows
    world.refuse = "only officers can tick promotion requirements"
    rows[3].box.scripts.OnClick(rows[3].box, "LeftButton")

    test.assertEqual("Player001's checklist wasn't changed: only officers can tick promotion requirements.",
        world.error)
end)

test.test("roster page: a member's own Rank tab is read-only", function()
    local world = setup()
    world.checklist = dueChecklist(false)
    world.page:Refresh()
    local detail = rankTab(world)
    local rows = detail.rankRows
    local before = #world.calls

    test.assertEqual("Only officers can change this checklist.", detail.lines[2].text)
    test.assertFalse(detail.snooze.shown)
    rows[3].box.scripts.OnClick(rows[3].box, "LeftButton")
    rows[2].scripts.OnClick(rows[2], "RightButton")
    test.assertFalse(detail.menu:IsOpen())
    test.assertEqual(before, #world.calls)
    test.assertTrue(rows[3].box:IsChecked())
end)

test.test("roster page: opening a player the search hides clears the search, so their card shows", function()
    local world = setup(3, 1)
    local box = world.page.search.box
    box:SetText("player002")
    box.scripts.OnTextChanged(box, true)

    world.page:Refresh(3)
    test.assertEqual("", world.filters.search)
    test.assertEqual("", world.page.search:GetValue())
    test.assertEqual(3, #shownCards(world))
    test.assertEqual(3, world.page:Selected())
end)

test.test("roster page: opening a player the search shows keeps the search", function()
    local world = setup(3, 1)
    local box = world.page.search.box
    box:SetText("player002")
    box.scripts.OnTextChanged(box, true)

    world.page:Refresh(2)
    test.assertEqual("player002", world.filters.search)
    test.assertEqual(1, #shownCards(world))
end)

test.test("roster page: an update keeps Departed's count current from the Members tab", function()
    local world = setup(3, 1)
    world.officer = true
    world.gone = departedRows()
    world.page:Refresh()
    test.assertEqual("Departed · 2", world.page.tabs.tabs[2].label.text)

    table.remove(world.gone, 1)
    world.page:Update()
    test.assertEqual("members", world.page.tabs:Selected())
    test.assertEqual("Departed · 1", world.page.tabs.tabs[2].label.text)
end)

test.test("roster page: an officer demoted during an update loses the tabs and Departed", function()
    local world = setup(3, 1)
    world.officer = true
    world.page:Refresh()
    click(world.page.tabs.tabs[2])
    test.assertTrue(world.page.departedBody.shown)

    world.officer = false
    world.page:Update()
    test.assertFalse(world.page.tabs.shown)
    test.assertFalse(world.page.departedBody.shown)
    test.assertTrue(world.page.membersBody.shown)
end)

test.test("roster page: a card shows the game's class icon in the initial's place, or the initial without one", function()
    local world = setup(3, 3)
    world.environment.CLASS_ICON_TCOORDS = { WARRIOR = { 0, 0.25, 0, 0.25 } }
    world.players[1].classToken = "WARRIOR"
    -- A class the game's table doesn't have, and no class at all.
    world.players[2].classToken = "TINKER"
    world.page:Refresh()

    local warrior = cardNamed(world, "Player001")
    test.assertTrue(warrior.iconShown)
    test.assertTrue(warrior.icon.shown)
    test.assertFalse(warrior.initial.shown)
    local tinker = cardNamed(world, "Player002")
    test.assertFalse(tinker.iconShown)
    test.assertFalse(tinker.icon.shown)
    test.assertTrue(tinker.initial.shown)
    test.assertEqual("P", tinker.initial.text)
    test.assertFalse(cardNamed(world, "Player003").iconShown)
end)

test.test("roster page: without the game's class icon table, cards keep their initials", function()
    local world = setup(1, 1)
    world.players[1].classToken = "WARRIOR"
    world.page:Refresh()

    local card = cardNamed(world, "Player001")
    test.assertFalse(card.icon.shown)
    test.assertTrue(card.initial.shown)
end)

test.test("roster page: the panel's character cards show the game's class icon too", function()
    local world = setup(2, 2)
    world.environment.CLASS_ICON_TCOORDS = { WARRIOR = { 0, 0.25, 0, 0.25 } }
    world.players[1].classToken = "WARRIOR"
    world.page:Refresh()

    local card = world.page.detail.characterCards[1]
    test.assertTrue(card.iconShown)
    test.assertTrue(card.icon.shown)
    test.assertFalse(card.initial.shown)

    -- Another player with no class known: the initial again.
    click(cardNamed(world, "Player002"))
    card = world.page.detail.characterCards[1]
    test.assertFalse(card.iconShown)
    test.assertFalse(card.icon.shown)
    test.assertTrue(card.initial.shown)
end)

test.test("roster page: a verified player's card has no Discord mark", function()
    local world = setup(3, 1)
    world.discord = { [2] = "Verified on Discord · since 2026-11-12" }
    world.page:Refresh()

    test.assertEqual(nil, rawget(cardNamed(world, "Player002"), "discord"), "the Roster's cards never draw one")
end)

test.test("roster page: the Review tab lists the Discord bridge's merge offers, and Different people or Merge "
    .. "settles each", function()
    local world = setup(3, 1)
    world.officer = true
    world.reviews = {
        { subject = "0x1|dawnfall", head = "Brightmane talked from Discord on Dawnfall",
            body = "Dawnfall belongs to Dawn (Dawnfall, Sunmote), but this Discord member is Bright.",
            seen = "Seen by Odda · today 8:27 PM", action = "Merge Dawn into Bright" },
        { subject = "0x2|zadelyn", head = "Zadethor is the Discord ID of two players", body = "...",
            seen = "Seen by Ragna", action = "Merge Zadelyn into Zade" },
    }
    world.page:Refresh()
    local tabs = world.page.tabs
    test.assertEqual("Review · 2", tabs.tabs[3].label.text)

    click(tabs.tabs[3])
    test.assertTrue(world.page.reviewBody.shown)
    test.assertFalse(world.page.membersBody.shown)
    test.assertFalse(world.page.noReviews.shown)
    local first
    local _, frame
    for _, frame in ipairs(world.page.reviewList:Shown()) do
        if frame.entry.subject == "0x1|dawnfall" then
            first = frame
        end
    end
    test.assertEqual("Brightmane talked from Discord on Dawnfall", first.head.text)
    test.assertEqual("Merge Dawn into Bright", first.merge.labelText)
    test.assertEqual("Different people", first.different.labelText)

    click(first.different)
    test.assertEqual("different 0x1|dawnfall", world.calls[#world.calls])
    test.assertEqual("Review", tabs.tabs[3].label.text)
    test.assertTrue(world.page.noReviews.shown)
end)

test.test("roster page: splitting off a character of a bridge-anchored player asks which one is on Discord",
    function()
    local world = setup(3, 1)
    world.officer = true
    world.split = { discordId = "Brightmane", playerName = "Bright",
        playerSub = "Brightmane, Lumashield (stays as is)" }
    world.page:Refresh(1)
    world.page:run({ action = "detach", key = "key9" }, "Dawnfall")

    local confirm = world.page.confirm
    test.assertTrue(confirm:IsOpen())
    test.assertEqual("Which one is Brightmane on Discord?", confirm.title.text)
    test.assertContains(confirm.text.text, "You're splitting Dawnfall off Bright.")
    test.assertEqual("Bright", confirm.choices[1].label.text)
    test.assertEqual("Brightmane, Lumashield (stays as is)", confirm.choices[1].sub.text)
    test.assertEqual("Dawnfall", confirm.choices[2].label.text)
    test.assertEqual("becomes its own player", confirm.choices[2].sub.text)
    test.assertTrue(confirm.choices[1].picked, "the player is picked first")
    test.assertContains(confirm.note.text, "You can still link them by hand.")
    test.assertEqual("Split off", confirm.action.labelText)
    local calls = #world.calls

    -- Cancel splits nothing.
    click(confirm.cancel)
    test.assertEqual(calls, #world.calls)

    -- Picking the character: it keeps the Discord identity.
    world.page:run({ action = "detach", key = "key9" }, "Dawnfall")
    click(confirm.choices[2])
    test.assertTrue(confirm.choices[2].picked)
    test.assertFalse(confirm.choices[1].picked)
    click(confirm.action)
    test.assertEqual("detach key9 character", world.calls[#world.calls])

    world.page:run({ action = "detach", key = "key9" }, "Dawnfall")
    click(confirm.action)
    test.assertEqual("detach key9 player", world.calls[#world.calls])
end)

test.test("roster page: a split asked about a player that changed meanwhile is asked again", function()
    local world = setup(3, 1)
    world.officer = true
    world.split = { discordId = "Brightmane", playerName = "Bright", playerSub = "Brightmane (stays as is)" }
    world.page:Refresh(1)
    world.page:run({ action = "detach", key = "key9" }, "Dawnfall")
    world.moved = true
    click(world.page.confirm.action)

    test.assertEqual("moved key9 Brightmane", world.calls[#world.calls], "nothing split")
    test.assertTrue(world.page.confirm:IsOpen(), "asked again")
    click(world.page.confirm.action)
    test.assertEqual("detach key9 player", world.calls[#world.calls])
end)

test.test("roster page: a member splitting off a character of a bridge-anchored player is told to ask an officer",
    function()
    local world = setup(3, 1)
    world.split = { officersOnly = true, discordId = "Brightmane" }
    world.page:Refresh(1)
    local calls = #world.calls
    world.page:run({ action = "detach", key = "key9" }, "Dawnfall")

    local confirm = world.page.confirm
    test.assertTrue(confirm:IsOpen())
    test.assertEqual("Ask an Officer", confirm.title.text)
    test.assertContains(confirm.text.text, "Only an officer can split it off")
    click(confirm.action)
    test.assertEqual(calls, #world.calls, "nothing split")
end)

test.test("roster page: splitting off a character of a player with no bridge anchor asks nothing", function()
    local world = setup(3, 1)
    world.officer = true
    world.page:Refresh(1)
    world.page:run({ action = "detach", key = "key9" }, "Dawnfall")

    test.assertFalse(world.page.confirm:IsOpen())
    test.assertEqual("detach key9", world.calls[#world.calls])
end)

-- Linked guilds ---------------------------------------------------------------------

test.test("roster page: a single guild has no Guild filter or guild pills", function()
    local world = setup(3, 1)

    test.assertFalse(world.page.guildButton.shown)
    test.assertFalse(cardNamed(world, "Player001").guild.shown)
end)

test.test("roster page: with linked guilds, Guild sits beside Sort and Rank and narrows the list, Former included",
    function()
        local world = setup(3, 1)
        world.guilds = { { name = "Asgard's Guild", tag = "AG" }, { name = "Asgard's Hall", tag = "Hall" } }
        world.page:Refresh()

        test.assertTrue(world.page.guildButton.shown)
        test.assertEqual("Guild: All", world.page.guildButton.label.text)
        test.assertEqual(world.page.sortButton.width, world.page.guildButton.width, "three alike in a row")
        click(world.page.guildButton)
        test.assertEqual("All guilds, Asgard's Guild, Asgard's Hall, Former", menuLabels(world))
        click(world.page.menu.rows[3])
        test.assertEqual("Asgard's Hall", world.filters.guild)
        test.assertEqual("Guild: Hall", world.page.guildButton.label.text)

        click(world.page.guildButton)
        click(world.page.menu.rows[4])
        test.assertTrue(world.filters.former)
        test.assertEqual(nil, world.filters.guild)
        test.assertEqual("Former", world.page.guildButton.label.text)

        click(world.page.guildButton)
        click(world.page.menu.rows[1])
        test.assertEqual(nil, world.filters.former)
        test.assertEqual("Guild: All", world.page.guildButton.label.text)
    end)

test.test("roster page: a Guild filter whose guild is unlinked is cleared, and the list rebuilt without it", function()
    local world = setup(3, 1)
    world.guilds = { { name = "Asgard's Guild", tag = "AG" }, { name = "Asgard's Hall", tag = "Hall" },
        { name = "Valhalla Reserve", tag = "VR" } }
    world.page:Refresh()
    click(world.page.guildButton)
    click(world.page.menu.rows[3])
    test.assertEqual("Asgard's Hall", world.filters.guild)

    -- Hall unlinks; two guilds stay linked.
    world.guilds = { { name = "Asgard's Guild", tag = "AG" }, { name = "Valhalla Reserve", tag = "VR" } }
    world.page:Refresh()
    test.assertEqual(nil, world.filters.guild, "the list was built again without it")
    test.assertEqual("Guild: All", world.page.guildButton.label.text)

    -- Former, and then the last link goes.
    click(world.page.guildButton)
    click(world.page.menu.rows[4])
    test.assertTrue(world.filters.former)
    world.guilds = nil
    world.page:Refresh()
    test.assertEqual(nil, world.filters.former)
    test.assertFalse(world.page.guildButton.shown)
end)

test.test("roster page: an online card's guild pill names the guild they're playing in; offline, none", function()
    local world = setup(3, 2)
    world.guilds = { { name = "Asgard's Guild", tag = "AG" }, { name = "Asgard's Hall", tag = "Hall" } }
    world.guildTags = { [1] = "AG", [2] = "Hall", [3] = "AG" }
    world.page:Refresh()

    local card = cardNamed(world, "Player002")
    test.assertTrue(card.guild.shown)
    test.assertEqual("Hall", card.guild.label.text)
    test.assertTrue(card.scripts.OnClick ~= nil, "rows are Buttons")
    test.assertFalse(cardNamed(world, "Player003").guild.shown, "offline: no pill")
end)

test.test("roster page: the Characters tab groups characters under each guild, greyed ones last", function()
    local world = setup(3, 1)
    local ragna = { key = "key1", name = "Ragnhild", isMain = true }
    local bolt = { key = "key9", name = "Ragbolt" }
    local tail = { key = "key8", name = "Ragtail", greyed = true, status = "Left Asgard's Guild on Dec 2" }
    world.groups = {
        { guild = "Asgard's Guild", label = "Asgard's Guild · Disciple", characters = { ragna } },
        { guild = "Asgard's Hall", label = "Asgard's Hall · Member", characters = { bolt } },
        { label = "Not in a linked guild", characters = { tail } },
    }
    world.page:Refresh()

    local detail = world.page.detail
    test.assertEqual("ASGARD'S GUILD · DISCIPLE", detail.groupLabels[1].text)
    test.assertEqual("ASGARD'S HALL · MEMBER", detail.groupLabels[2].text)
    test.assertEqual("NOT IN A LINKED GUILD", detail.groupLabels[3].text)
    test.assertTrue(detail.groupLabels[3].shown)
    test.assertEqual("Ragbolt", detail.characterCards[2].fields.name)
    local greyed = detail.characterCards[3]
    test.assertEqual(world.addon.PlayerCards.GREYED_ALPHA, greyed.alpha)
    test.assertContains(greyed.sub.text, "Left Asgard's Guild on Dec 2")

    -- Another player without groups: no headings.
    world.groups = nil
    click(cardNamed(world, "Player002"))
    test.assertFalse(detail.groupLabels[1].shown)
    test.assertEqual(1, detail.characterCards[1].alpha)
end)

test.test("roster page: Remove from player takes a greyed character off its player", function()
    local world = setup(3, 1)
    world.page:run({ action = "purge", key = "key8" }, "Ragtail")
    test.assertEqual("purge key8", world.calls[#world.calls])
end)

test.test("roster page: a flagged player's card has a red mark whose tooltip says the rule, and the panel a line",
    function()
        local world = setup(3, 1)
        world.flags = { [2] = "3 alts in Asgard's Guild; Disciple allows 1." }
        world.page:Refresh()

        local card = cardNamed(world, "Player002")
        test.assertTrue(card.flag.shown)
        test.assertEqual("Breaks a placement rule", card.flag.hint.title)
        test.assertEqual("red", card.flag.hint.titleColor)
        test.assertEqual("3 alts in Asgard's Guild; Disciple allows 1.", card.flag.hint.notes[1])
        test.assertFalse(cardNamed(world, "Player003").flag.shown, "no flag, no mark")

        click(card)
        test.assertTrue(world.page.detail.flag.shown)
        test.assertEqual("3 alts in Asgard's Guild; Disciple allows 1.", world.page.detail.flag.text.text)
        click(cardNamed(world, "Player003"))
        test.assertFalse(world.page.detail.flag.shown)
    end)
