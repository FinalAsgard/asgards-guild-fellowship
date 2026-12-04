local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")
local fakeFrames = require("tests.fake_frames")

local GUILD = { name = "Knights of Camelot", realm = "Camelot" }
local NOW = 1790000000

local function newHistory()
    local addon = test.newAddon("Core/FellowshipStore.lua", "Core/GroupHistory.lua", "Core/NameNormalizer.lua",
        "Core/RosterViewModel.lua", "Core/PlayerPanelViewModel.lua", "Core/LfgHistoryView.lua")
    local database = { schemaVersion = 3, guilds = {} }
    local partition = addon.FellowshipStore.Create(database):Partition(GUILD)
    return addon, partition, addon.GroupHistory.Create(partition), database
end

-- Recording -----------------------------------------------------------------------

test.test("group history: a party with guildmates is recorded with its time, characters and dungeon", function()
    local _, partition, history = newHistory()

    local entry = history:OnParty({ "hammer", "bolt" }, NOW, "The Deadmines")

    test.assertEqual(NOW, entry.at)
    test.assertEqual("bolt,hammer", table.concat(entry.characters, ","))
    test.assertEqual("The Deadmines", entry.dungeon)
    test.assertEqual(1, #partition:GetGroupHistory())
    -- Without guildmates nothing is recorded.
    test.assertEqual(nil, history:OnParty({}, NOW + 10))
    test.assertEqual(1, #partition:GetGroupHistory())
end)

test.test("group history: the same party is recorded once, and guildmates joining later join its entry", function()
    local _, partition, history = newHistory()
    history:OnParty({ "hammer" }, NOW)

    test.assertEqual(nil, history:OnParty({ "hammer" }, NOW + 60))
    local grown = history:OnParty({ "hammer", "zap" }, NOW + 120, "Shadowfang Keep")

    test.assertEqual(1, #partition:GetGroupHistory())
    test.assertEqual("hammer,zap", table.concat(grown.characters, ","))
    test.assertEqual("Shadowfang Keep", grown.dungeon)
    -- Someone leaving doesn't make it a new party either.
    test.assertEqual(nil, history:OnParty({ "zap" }, NOW + 180))
    test.assertEqual(1, #partition:GetGroupHistory())
end)

test.test("group history: a different party, or the same one after breaking up, is a new entry", function()
    local addon, partition, history = newHistory()
    history:OnParty({ "hammer" }, NOW)

    history:OnParty({ "cleric" }, NOW + 60)
    test.assertEqual(2, #partition:GetGroupHistory())

    history:OnParty({}, NOW + 120)
    history:OnParty({ "cleric" }, NOW + 180)
    test.assertEqual(3, #partition:GetGroupHistory())

    -- A reload inside the same party doesn't count it again.
    local reloaded = addon.GroupHistory.Create(partition)
    test.assertEqual(nil, reloaded:OnParty({ "cleric" }, NOW + 240))
    test.assertEqual(3, #partition:GetGroupHistory())
    -- Long after, the same faces are a new party.
    local later = addon.GroupHistory.Create(partition)
    later:OnParty({ "cleric" }, NOW + addon.GroupHistory.SAME_PARTY_SECONDS + 300)
    test.assertEqual(4, #partition:GetGroupHistory())
end)

-- Counting -------------------------------------------------------------------------

test.test("group history: counted per player across all their characters", function()
    local _, _, history = newHistory()
    history:OnParty({ "hammer" }, NOW)
    history:OnParty({}, NOW + 1)
    history:OnParty({ "bolt", "zap" }, NOW + 86400)
    history:OnParty({}, NOW + 86401)
    history:OnParty({ "zap" }, NOW + 2 * 86400)

    local count, last = history:Stats({ "hammer", "bolt" })
    test.assertEqual(2, count)
    test.assertEqual(NOW + 86400, last)
    test.assertEqual(0, (history:Stats({ "cleric" })))
end)

-- Storage ---------------------------------------------------------------------------

test.test("group history: kept in the guild partition, unreadable entries skipped, never capped", function()
    local addon, partition, _, database = newHistory()
    local stored = database.guilds["Knights of Camelot-Camelot"]

    test.assertTrue(partition:AddGroupHistory({ at = NOW, characters = { "hammer" } }))
    test.assertFalse(partition:AddGroupHistory({ at = "soon", characters = { "hammer" } }))
    table.insert(stored.groupHistory, { at = NOW, characters = "hammer" })
    test.assertEqual(1, #partition:GetGroupHistory())
    test.assertEqual(2, #stored.groupHistory)

    local index
    -- History is never pruned or capped.
    for index = 1, 1500 do
        partition:AddGroupHistory({ at = NOW + index, characters = { "zap" } })
    end
    test.assertEqual(1502, #stored.groupHistory)
end)

test.test("group history: the player renames or deletes a party; its time and who was in it stay", function()
    local addon, partition, _, database = newHistory()
    local stored = database.guilds["Knights of Camelot-Camelot"]
    partition:AddGroupHistory({ at = NOW, characters = { "hammer" } })
    partition:AddGroupHistory({ at = NOW + 60, characters = { "zap" }, dungeon = "The Deadmines" })
    local first, second = partition:GetGroupHistory()[1], partition:GetGroupHistory()[2]

    test.assertTrue(partition:RenameGroupHistory(first, "  Questing in Westfall "))
    test.assertEqual("Questing in Westfall", stored.groupHistory[1].name)
    test.assertEqual(NOW, stored.groupHistory[1].at)
    test.assertEqual("hammer", stored.groupHistory[1].characters[1])
    -- The name shows in place of the dungeon or "Party".
    local page = addon.LfgHistoryView.Create():Page(partition:GetGroupHistory())
    test.assertEqual("Questing in Westfall", page.parties[2].place)
    test.assertEqual(first, page.parties[2].entry)
    test.assertEqual("The Deadmines", page.parties[1].place)
    -- Too long, or not text: refused. Blank clears the name.
    test.assertFalse(partition:RenameGroupHistory(first, string.rep("x", addon.FellowshipStore.PARTY_NAME_MAX + 1)))
    test.assertFalse(partition:RenameGroupHistory(first, nil))
    test.assertTrue(partition:RenameGroupHistory(first, "   "))
    test.assertEqual(nil, stored.groupHistory[1].name)
    -- An entry not in the history isn't renamed.
    test.assertFalse(partition:RenameGroupHistory({ at = NOW, characters = {} }, "Nope"))

    test.assertTrue(partition:RemoveGroupHistory(first))
    test.assertEqual(1, #stored.groupHistory)
    test.assertEqual(second, partition:GetGroupHistory()[1])
    test.assertFalse(partition:RemoveGroupHistory(first))
    -- A deleted party no longer counts toward how often you grouped.
    test.assertEqual(0, (addon.GroupHistory.Create(partition):Stats({ "hammer" })))
end)

test.test("group history: never part of what guild sync passes on", function()
    local addon = test.newAddon("Core/FellowshipStore.lua", "Core/RoleCatalog.lua", "Core/ReconcileEngine.lua",
        "Core/CardStore.lua", "Core/GroupHistory.lua")
    local partition = addon.FellowshipStore.Create({ schemaVersion = 3, guilds = {} }):Partition(GUILD)
    partition:RecordCharacter("hammer", { name = "Hammer", classToken = "PALADIN", level = 24 })
    addon.GroupHistory.Create(partition):OnParty({ "hammer" }, NOW)

    -- Guild sync carries only cards, and no card is about group history.
    test.assertEqual(nil, next(partition:GetCards()))
end)

-- The player panel --------------------------------------------------------------------

test.test("player panel: shows how often you grouped with the player, never included, and when last in the Log", function()
    local addon, partition, history = newHistory()
    partition:RecordCharacter("hammer", { name = "Hammer" })
    partition:RecordCharacter("cleric", { name = "Cleric" })
    history:OnParty({ "hammer" }, NOW)
    local function build(key)
        return addon.PlayerPanelViewModel.Build({
            partition = partition,
            playerId = partition:GetCharacter(key).player,
            normalizer = addon.NameNormalizer.Create({ twoPartNames = false, homeRealm = "Camelot" }),
            grouped = function(keys)
                return history:Stats(keys)
            end,
            formatDate = function() return "2026-10-12" end,
        })
    end

    local hammer = build("hammer")
    test.assertEqual("Grouped together 1 time", hammer.grouped)
    test.assertEqual("Last grouped together on 2026-10-12", hammer.logRows[1].text)
    local cleric = build("cleric")
    test.assertEqual("Grouped together 0 times", cleric.grouped)
    test.assertEqual("empty", cleric.logRows[1].kind, "no last time")
end)

-- The composed add-on -------------------------------------------------------------------

test.test("composed: joining a party with a guildmate records it, once", function()
    local world = fixtures.newEnvironment("Retail")
    local units = {
        player = { name = "Toolbox", guid = "Player-1", class = "WARRIOR", level = 80 },
    }
    local grouped = false
    local environment = world.environment
    environment.UnitExists = function(unit) return units[unit] ~= nil end
    environment.UnitName = function(unit)
        if units[unit] == nil then
            return nil
        end
        return units[unit].name, units[unit].realm
    end
    environment.UnitClass = function(unit) return "x", units[unit] and units[unit].class end
    environment.IsInGroup = function() return grouped end
    local addon = fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world, 60)
    local _, partition = addon.rosterController:QuietContext()

    -- Hammer is the player's own alt (by its note): never counted.
    units.party1 = { name = "Hammer", guid = "Player-2", class = "PALADIN", level = 70 }
    grouped = true
    fixtures.fire(world, "GROUP_ROSTER_UPDATE")
    test.assertEqual(0, #partition:GetGroupHistory())

    -- Visitor, a guildmate from another realm, joins.
    units.party2 = { name = "Visitor", realm = "Stormrage", guid = "Player-3", class = "MAGE", level = 80 }
    fixtures.fire(world, "GROUP_ROSTER_UPDATE")
    fixtures.fire(world, "GROUP_ROSTER_UPDATE")

    local entries = partition:GetGroupHistory()
    test.assertEqual(1, #entries)
    test.assertEqual("visitor-stormrage", entries[1].characters[1])
    test.assertEqual(world.time, entries[1].at)

    -- On the Roster, Visitor's Grouped tab renames the party, then deletes
    -- it once confirmed.
    fakeFrames.install(world.environment)
    local playerId = partition:GetCharacter("visitor-stormrage").player
    test.assertTrue(addon.agfWindow:Open("roster", { player = playerId, tab = "grouped" }))
    local panel = addon.rosterPage.detail
    local row = panel.parties[1]
    test.assertContains(row.title.text, "Party")
    row.scripts.OnClick(row, "RightButton")
    panel.menu.rows[1].scripts.OnClick(panel.menu.rows[1], "LeftButton")
    panel.prompt.single:SetValue("Leveling in Hellfire")
    panel.prompt:Save()
    test.assertEqual("Leveling in Hellfire", partition:GetGroupHistory()[1].name)
    test.assertContains(panel.parties[1].title.text, "Leveling in Hellfire")

    row.scripts.OnClick(row, "RightButton")
    panel.menu.rows[2].scripts.OnClick(panel.menu.rows[2], "LeftButton")
    panel.confirm:Confirm()
    test.assertEqual(0, #partition:GetGroupHistory())
    test.assertFalse(panel.parties[1].shown)
end)
