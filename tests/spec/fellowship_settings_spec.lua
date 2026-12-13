local test = require("tests.test_helper")
local fakeFrames = require("tests.fake_frames")

-- Settings › Fellowship on fake frames, over guild cards held here.
local AG, HALL, VR, BW = "Asgard's Guild", "Asgard's Hall", "Valhalla Reserve", "Bifrost Wardens"

local function setup(canEdit)
    local addon = test.newAddon("Core/CardStore.lua", "Core/FellowshipLinks.lua", "Adapters/Theme.lua",
        "Adapters/Widgets.lua", "Adapters/FellowshipSettings.lua")
    local Links = addon.FellowshipLinks
    local environment = fakeFrames.install({})
    local ui = addon.Widgets.Create(environment)
    local content = environment.CreateFrame("Frame")
    local world = { addon = addon, canEdit = canEdit ~= false, now = 1000, calls = {} }
    world.cards = {
        Links.ListCard(AG, HALL, true, "brightmane", 10), Links.ListCard(HALL, AG, true, "warden", 20),
        Links.ListCard(AG, VR, true, "brightmane", 30), Links.ListCard(BW, AG, true, "bw", 40),
    }
    local function write(card)
        world.now = world.now + 1
        table.insert(world.cards, card)
    end
    world.tab = addon.FellowshipSettings.Create(content, ui, {
        view = function()
            local view = Links.Resolve(AG, world.cards)
            view.canEdit = world.canEdit
            view.players = 552
            return view
        end,
        onAdd = function(name)
            table.insert(world.calls, "add " .. name)
            write(Links.ListCard(AG, name, true, "me", world.now))
            return true
        end,
        onRemove = function(name)
            table.insert(world.calls, "remove " .. name)
            write(Links.ListCard(AG, name, false, "me", world.now))
        end,
        onListBack = function(name)
            table.insert(world.calls, "list back " .. name)
            write(Links.ListCard(AG, name, true, "me", world.now))
        end,
        onHome = function(name)
            table.insert(world.calls, "home " .. tostring(name))
            write(Links.HomeCard(name, "me", world.now))
        end,
        onTag = function(name, tag)
            table.insert(world.calls, "tag " .. name .. " " .. tag)
            write(Links.TagCard(name, tag, "me", world.now))
        end,
        onMainInHome = function(on)
            table.insert(world.calls, "main in home " .. tostring(on))
            write(Links.MainInHomeCard(on, "me", world.now))
        end,
        formatDate = function(time)
            return "day " .. time
        end,
        nameOf = function(key)
            return string.upper(key)
        end,
    })
    world.texts = environment.pages[1].texts
    return world
end

local function rowOf(world, name)
    local rows = world.tab:Rows()
    local index
    for index = 1, #rows do
        if rows[index].guild == name then
            return rows[index]
        end
    end
    return nil
end

test.test("fellowship settings: each guild shows its tag, status and the line under its name", function()
    local world = setup()
    local rows = world.tab:Rows()

    test.assertEqual(4, #rows)
    test.assertEqual(AG, rows[1].name.text)
    test.assertEqual("This guild · 552 players", rows[1].sub.text)
    test.assertEqual("Linked", rows[1].status.text)
    test.assertEqual("AG", rows[1].tag.label.text)
    test.assertEqual("Linked", rowOf(world, HALL).status.text)
    test.assertEqual("Waiting for them to list you", rowOf(world, VR).status.text)
    test.assertEqual("Listed day 30 by BRIGHTMANE", rowOf(world, VR).sub.text)
    test.assertEqual("They listed you", rowOf(world, BW).status.text)
    test.assertEqual("Listed you day 40", rowOf(world, BW).sub.text)
    test.assertTrue(fakeFrames.contains(world.texts, "GUILDS IN THE FELLOWSHIP"))
    test.assertTrue(fakeFrames.contains(world.texts, "Two guilds link once each lists the other."))
    test.assertTrue(fakeFrames.contains(world.texts, "Add guild"))
    test.assertTrue(fakeFrames.contains(world.texts, "Guild name, exactly as in game"))
    test.assertTrue(fakeFrames.contains(world.texts, "Main must be in the home guild"))
end)

test.test("fellowship settings: remove asks first, and only guilds we list have it; + lists back", function()
    local world = setup()

    test.assertFalse(rowOf(world, AG).remove.shown, "never our own guild")
    test.assertTrue(rowOf(world, HALL).remove.shown)
    test.assertTrue(rowOf(world, VR).remove.shown)
    test.assertFalse(rowOf(world, BW).remove.shown)
    test.assertTrue(rowOf(world, BW).listBack.shown)
    test.assertFalse(rowOf(world, HALL).listBack.shown)

    local remove = rowOf(world, HALL).remove
    remove.scripts.OnClick(remove)
    test.assertEqual(0, #world.calls, "nothing until confirmed")
    test.assertEqual("Remove Asgard's Hall?", world.tab.confirm.title.text)
    test.assertTrue(string.find(world.tab.confirm.text.text, "for everyone in both", 1, true) ~= nil)
    test.assertTrue(string.find(world.tab.confirm.text.text, "Nothing is deleted.", 1, true) ~= nil)
    world.tab.confirm:Confirm()
    test.assertEqual("remove " .. HALL, world.calls[1])
    test.assertEqual("They listed you", rowOf(world, HALL).status.text)

    local back = rowOf(world, BW).listBack
    back.scripts.OnClick(back)
    test.assertEqual("list back " .. BW, world.calls[2])
    test.assertEqual("Linked", rowOf(world, BW).status.text)
end)

test.test("fellowship settings: Add guild lists the typed name and clears the box", function()
    local world = setup()
    world.tab.nameBox:SetValue("Iron Vanguard")

    world.tab.add.scripts.OnClick(world.tab.add)

    test.assertEqual("add Iron Vanguard", world.calls[1])
    test.assertEqual("", world.tab.nameBox:GetValue())
    test.assertEqual("Waiting for them to list you", rowOf(world, "Iron Vanguard").status.text)
end)

test.test("fellowship settings: one linked guild can be home, clicked again to clear; the switch needs it", function()
    local world = setup()
    local hall = rowOf(world, HALL).radio

    test.assertTrue(hall.shown)
    test.assertFalse(rowOf(world, VR).radio.shown, "only linked guilds can be home")
    -- No home: the switch does nothing.
    world.tab.mainInHome.scripts.OnClick(world.tab.mainInHome)
    test.assertEqual(0, #world.calls)
    test.assertFalse(world.tab.mainInHome:IsOn())

    hall.scripts.OnClick(hall)
    test.assertEqual("home " .. HALL, world.calls[1])
    test.assertTrue(rowOf(world, HALL).radio.on)
    world.tab.mainInHome.scripts.OnClick(world.tab.mainInHome)
    test.assertEqual("main in home true", world.calls[2])
    test.assertTrue(world.tab.mainInHome:IsOn())

    hall = rowOf(world, HALL).radio
    hall.scripts.OnClick(hall)
    test.assertEqual("home nil", world.calls[3])
    test.assertFalse(world.tab.mainInHome:IsOn(), "no home, so the rule is off")
end)

test.test("fellowship settings: an officer edits a guild's tag", function()
    local world = setup()
    local tag = rowOf(world, HALL).tag

    tag.scripts.OnClick(tag)
    test.assertEqual("Tag for Asgard's Hall", world.tab.prompt.title.text)
    world.tab.prompt.field:SetValue("Hall")
    world.tab.prompt:Save()

    test.assertEqual("tag " .. HALL .. " Hall", world.calls[1])
    test.assertEqual("Hall", rowOf(world, HALL).tag.label.text)
end)

test.test("fellowship settings: members see it read-only", function()
    local world = setup(false)

    test.assertFalse(world.tab.inputRow.shown)
    test.assertFalse(rowOf(world, HALL).remove.shown)
    test.assertFalse(rowOf(world, BW).listBack.shown)
    local hall = rowOf(world, HALL).radio
    hall.scripts.OnClick(hall)
    local tag = rowOf(world, HALL).tag
    tag.scripts.OnClick(tag)
    world.tab.mainInHome.scripts.OnClick(world.tab.mainInHome)
    test.assertEqual(0, #world.calls)
    test.assertTrue(fakeFrames.contains(world.texts,
        "Officers of any linked guild can change these. Members see this tab read-only."))
end)

test.test("fellowship settings: alone, our guild isn't linked yet and nothing can be home", function()
    local world = setup()
    world.cards = {}
    world.tab:Refresh()

    test.assertEqual(1, #world.tab:Rows())
    test.assertEqual("Not linked yet", rowOf(world, AG).status.text)
    local radio = rowOf(world, AG).radio
    radio.scripts.OnClick(radio)
    test.assertEqual(0, #world.calls)
end)

-- In the composed add-on --------------------------------------------------------

local fixtures = require("tests.client_fixtures")

local function loggedIn(profile, playerName)
    local world = fixtures.newEnvironment(profile, { playerName = playerName })
    local addon = fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    addon.rosterController:Rescan()
    fixtures.runTimers(world, 60)
    fakeFrames.install(world.environment)
    addon.agfWindow:Open("settings")
    addon.agfWindow:showSettingsTab("fellowship")
    local guild, partition = addon.rosterController:QuietContext()
    return world, addon, guild, partition
end

local function registerProfileTests(profile)
    test.test(profile .. " Settings › Fellowship: an officer lists a guild, as a card sent to the guild", function()
        local world, addon, guild, partition = loggedIn(profile)
        local tab = addon.fellowship.tab
        test.assertEqual(1, #tab:Rows())
        test.assertEqual("Not linked yet", tab:Rows()[1].status.text)

        world.sentMessages = {}
        tab.nameBox:SetValue("Iron Vanguard")
        tab.add.scripts.OnClick(tab.add)

        local held = partition:GetCards().fellowship["list:" .. guild.name .. "|Iron Vanguard"]
        test.assertEqual("1", held.v)
        test.assertTrue(#world.sentMessages > 0, "sent like any officer setting")
        test.assertEqual("Waiting for them to list you", tab:Rows()[2].status.text)
        -- Removed and listed again within the same second: each counts.
        test.assertTrue(addon.fellowship.list("Iron Vanguard", false))
        test.assertEqual("", partition:GetCards().fellowship["list:" .. guild.name .. "|Iron Vanguard"].v)
        test.assertTrue(addon.fellowship.list("Iron Vanguard", true))
        test.assertEqual("1", partition:GetCards().fellowship["list:" .. guild.name .. "|Iron Vanguard"].v)

        -- The other guild's officer listed us back (its saved data on this
        -- account): linked.
        local suffix = string.sub(partition.key, #guild.name + 1)
        world.database.guilds["Iron Vanguard" .. suffix] = { cards = { fellowship = {
            ["list:Iron Vanguard|" .. guild.name] = { v = "1", t = 1000, a = "warden" .. suffix, g = 1000 },
        } } }
        addon.agfWindow:showSettingsTab("fellowship")
        test.assertEqual("Linked", tab:Rows()[1].status.text)
        test.assertEqual("Linked", tab:Rows()[2].status.text)
        -- A guild of the same name on another realm isn't ours to link.
        world.database.guilds["Iron Vanguard-Elsewhere"] = { cards = { fellowship = {
            ["list:Iron Vanguard|Somebody Else"] = { v = "1", t = 1000, a = "x-elsewhere", g = 1000 },
        } } }
        tab:Refresh()
        test.assertEqual(2, #tab:Rows())
        -- Two other guilds this account has saved form a Fellowship of
        -- their own: their channel isn't ours.
        local Links = addon.FellowshipLinks
        local function own(guildName, other, extra)
            local cards = { [Links.ListSubject(guildName, other)] = { v = "1", t = 1000, a = "x" .. suffix, g = 1000 } }
            local subject, held
            for subject, held in pairs(extra or {}) do
                cards[subject] = held
            end
            world.database.guilds[guildName .. suffix] = { cards = { fellowship = cards } }
        end
        own("Silver Hand", "Gold Hand", { channel = { v = "AGFother:pw", t = 9000, a = "x" .. suffix, g = 9000 } })
        own("Gold Hand", "Silver Hand")
        test.assertEqual(nil, addon.fellowship.links().channel)
        test.assertEqual(2, addon.fellowship.links().linkedCount)
    end)

    test.test(profile .. " Settings › Fellowship: a member sees it read-only and can't list a guild", function()
        local playerName = profile == "Forever" and "Hammer Smith" or "Hammer-Area52"
        local world, addon, guild, partition = loggedIn(profile, playerName)
        local tab = addon.fellowship.tab

        test.assertFalse(tab.inputRow.shown)
        test.assertFalse(addon.fellowship.add("Iron Vanguard"))
        test.assertEqual(nil, partition:GetCards().fellowship)
        test.assertEqual(guild.name, tab:Rows()[1].name.text)
    end)
end

local index
for index = 1, #fixtures.PROFILES do
    registerProfileTests(fixtures.PROFILES[index])
end
