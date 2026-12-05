local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")

-- Role preferences: the first player profile data, written only by the
-- character it describes and synced to the guild.
local GUILD = { name = "Knights of Camelot", realm = "Area 52" }
local RULES = { twoPartNames = false, homeRealm = "Area52" }
local NOW = 1790000000
local OFFICER = "toolbox-area52"
local MEMBER = "hammer-area52"

local function load()
    return test.newAddon(
        "Core/NameNormalizer.lua",
        "Core/NoteParser.lua",
        "Core/FellowshipStore.lua",
        "Core/ReconcileEngine.lua",
        "Core/CardStore.lua",
        "Core/RoleCatalog.lua",
        "Core/PlayerService.lua",
        "Core/ScanScheduler.lua",
        "Core/RosterController.lua"
    )
end

local function newPartition(addon)
    local normalizer = addon.NameNormalizer.Create(RULES)
    local partition = addon.FellowshipStore.Create({ schemaVersion = 3, guilds = {} }):Partition(GUILD)
    partition:RecordCharacter(OFFICER, { name = "Toolbox-Area52", classToken = "WARRIOR", level = 80 })
    partition:RecordCharacter(MEMBER, { name = "Hammer-Area52", classToken = "PALADIN", level = 70 })
    partition:RecordCharacter("wrench-area52", { name = "Wrench-Area52", classToken = "MAGE", level = 70 })
    partition:MarkScanned(NOW)
    return partition, normalizer
end


local function roles(at, by, character, list)
    return { kind = "roles", character = character or by, roles = list or { "tank" }, at = at, by = by }
end

-- Store ---------------------------------------------------------------------

test.test("profile store: role preferences are kept on the character with their stamp", function()
    local addon = load()
    local partition = newPartition(addon)

    test.assertEqual(nil, partition:GetRoles(MEMBER))
    test.assertEqual(0, (partition:GetRolesStamp(MEMBER)))
    test.assertTrue(partition:SetRoles(MEMBER, { "tank", "dps" }, NOW, MEMBER))

    test.assertEqual("tank,dps", table.concat(partition:GetRoles(MEMBER), ","))
    local at, by = partition:GetRolesStamp(MEMBER)
    test.assertEqual(NOW, at)
    test.assertEqual(MEMBER, by)
    -- An empty list is "none", and still a choice.
    test.assertTrue(partition:SetRoles(MEMBER, {}, NOW + 1, MEMBER))
    test.assertEqual(0, #partition:GetRoles(MEMBER))
    test.assertFalse(partition:SetRoles(MEMBER, { "bard" }, NOW, MEMBER))
    test.assertFalse(partition:SetRoles(MEMBER, { "tank", "tank" }, NOW, MEMBER))
    test.assertFalse(partition:SetRoles("nobody-area52", { "tank" }, NOW, "nobody-area52"))
    test.assertEqual(nil, partition:GetRolesStamp("nobody-area52"))
end)

test.test("profile store: a character with unreadable role preferences is set aside intact", function()
    local addon = load()
    local database = {
        schemaVersion = 3,
        guilds = {
            ["Knights of Camelot-Area52"] = {
                characters = {
                    [MEMBER] = { player = 1, roles = { "bard" } },
                    [OFFICER] = { player = 2, roles = { "tank" }, rolesAt = NOW, rolesBy = OFFICER },
                },
                players = { [1] = { main = MEMBER }, [2] = { main = OFFICER } },
                nextPlayerId = 3,
            },
        },
    }

    local partition = addon.FellowshipStore.Create(database):Partition(GUILD)

    test.assertEqual(nil, partition:GetCharacter(MEMBER))
    test.assertEqual("tank", partition:GetRoles(OFFICER)[1])
    local quarantined = database.guilds["Knights of Camelot-Area52"].quarantine[1]
    test.assertEqual("character role preferences are invalid", quarantined.reason)
    test.assertEqual("bard", quarantined.record.roles[1])
end)

test.test("profile store: saved data from schema 2 migrates to schema 3 without losing anything", function()
    local partitionKey = "Knights of Camelot-Camelot"
    local database = {
        schemaVersion = 2,
        guilds = {
            [partitionKey] = {
                characters = {
                    ["tool box"] = { player = 1, name = "Tool Box", class = "WARRIOR", mainAt = 5, mainBy = "tool box" },
                },
                players = { [1] = { main = "tool box", alias = "TheTool", aliasAt = 6, aliasBy = "tool box" } },
                nextPlayerId = 2,
            },
        },
    }
    local before = fixtures.snapshot(database)
    local world = fixtures.newEnvironment("Forever", { database = database })
    fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")

    test.assertEqual(4, world.database.schemaVersion)
    local character = world.database.guilds[partitionKey].characters["tool box"]
    test.assertEqual("Tool Box", character.name)
    test.assertEqual(5, character.mainAt)
    test.assertEqual("TheTool", world.database.guilds[partitionKey].players[1].alias)
    test.assertEqual(before.guilds[partitionKey].players[1].aliasAt,
        world.database.guilds[partitionKey].players[1].aliasAt)
end)

-- RoleCatalog preferences -----------------------------------------------------

test.test("role preferences default to the class's roles until the character sets its own", function()
    local addon = load()
    local partition = newPartition(addon)
    local catalog = addon.RoleCatalog.For("retail")

    test.assertEqual("tank,healer,dps", table.concat(catalog:PreferencesOf(partition, MEMBER), ","))
    test.assertEqual("dps", table.concat(catalog:PreferencesOf(partition, "wrench-area52"), ","))
    partition:SetRoles(MEMBER, { "dps", "tank" }, NOW, MEMBER)
    test.assertEqual("tank,dps", table.concat(catalog:PreferencesOf(partition, MEMBER), ","))
    test.assertEqual(nil, catalog:PreferencesOf(partition, "nobody-area52"))
    test.assertEqual("Tank, DPS", addon.RoleCatalog.Describe({ "dps", "tank" }))
    test.assertEqual("None", addon.RoleCatalog.Describe({}))
end)

-- The player panel ------------------------------------------------------------

test.test("player panel: each character shows its role preferences", function()
    local addon = test.newAddon("Core/NameNormalizer.lua", "Core/FellowshipStore.lua", "Core/RosterViewModel.lua",
        "Core/PlayerPanelViewModel.lua", "Core/RoleCatalog.lua")
    local partition = addon.FellowshipStore.Create({ schemaVersion = 3, guilds = {} }):Partition(GUILD)
    partition:RecordCharacter(MEMBER, { name = "Hammer-Area52", classToken = "PALADIN" })
    partition:SetRoles(MEMBER, { "healer" }, NOW, MEMBER)
    local catalog = addon.RoleCatalog.For("retail")

    local model = addon.PlayerPanelViewModel.Build({
        partition = partition,
        playerId = partition:GetCharacter(MEMBER).player,
        normalizer = addon.NameNormalizer.Create(RULES),
        rolesOf = function(key)
            return addon.RoleCatalog.Describe(catalog:PreferencesOf(partition, key))
        end,
    })

    local row
    local index
    for index = 1, #model.rows do
        if model.rows[index].kind == "character" then
            row = model.rows[index]
        end
    end
    test.assertEqual("Healer", row.roles)
end)

-- Settings, in the composed add-on --------------------------------------------

local function loggedIn(profile)
    local world = fixtures.newEnvironment(profile)
    local addon = fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    -- The roster is scanned, so the logged-in character is known.
    addon.rosterController:Rescan()
    fixtures.runTimers(world, 60)
    return world, addon
end

local function registerProfileTests(profile)
    test.test(profile .. " role preferences: the logged-in character's default to its class and can be turned off", function()
        local world, addon = loggedIn(profile)
        local settings = addon.settings
        -- The first member is a warrior: tank and DPS, never healer.
        -- Changed on the Roster card's role toggles only: no settings
        -- panel shows them.
        test.assertFalse(settings:IsShown("role_tank"))
        test.assertFalse(settings:IsShown("role_healer"))
        test.assertFalse(settings:IsShown("role_dps"))
        test.assertTrue(settings:Get("role_tank"))
        test.assertTrue(settings:Get("role_dps"))

        world.sentMessages = {}
        test.assertTrue(settings:Set("role_tank", false))

        test.assertFalse(settings:Get("role_tank"))
        test.assertTrue(settings:Get("role_dps"))
        local selfKey = addon.rosterController:SelfKey()
        local _, partition = addon.rosterController:QuietContext()
        test.assertEqual("dps", table.concat(partition:GetRoles(selfKey), ","))
        -- The change went to the guild as a card, in the character's own name.
        local serializer = world.environment.LibStub.libs["AceSerializer-3.0"]
        local _, card = serializer:Deserialize(world.sentMessages[#world.sentMessages].text)
        test.assertEqual("cards", card.t)
        test.assertEqual("roles", card.c[1].k)
        test.assertEqual(selfKey, card.c[1].a)
        test.assertEqual("dps", card.c[1].v)

        test.assertTrue(settings:Set("role_tank", true))
        test.assertEqual("tank,dps", table.concat(partition:GetRoles(selfKey), ","))
    end)
end

registerProfileTests("Forever")
registerProfileTests("Retail")

-- Discord, location and bio ------------------------------------------------------

local function text(kind, at, by, character, value)
    return { kind = kind, character = character or by, text = value, at = at, by = by }
end

-- Hammer and Wrench, one player with Hammer as main.
local function onePlayer(partition)
    partition:JoinPlayerOf("wrench-area52", MEMBER, "manual")
end

test.test("profile store: Discord, location and bio are kept on the character with their stamp", function()
    local addon = load()
    local partition = newPartition(addon)

    test.assertEqual(nil, partition:GetProfileText(MEMBER, "discord"))
    test.assertEqual(0, (partition:GetProfileStamp(MEMBER, "discord")))
    test.assertTrue(partition:SetProfileText(MEMBER, "discord", "hammer#1", NOW, MEMBER))
    test.assertEqual("hammer#1", partition:GetProfileText(MEMBER, "discord"))
    local at, by = partition:GetProfileStamp(MEMBER, "discord")
    test.assertEqual(NOW, at)
    test.assertEqual(MEMBER, by)

    -- Longest values: 32, 40 and 500 bytes; one more is refused.
    test.assertTrue(partition:SetProfileText(MEMBER, "discord", string.rep("d", 32), NOW, MEMBER))
    test.assertFalse(partition:SetProfileText(MEMBER, "discord", string.rep("d", 33), NOW, MEMBER))
    test.assertTrue(partition:SetProfileText(MEMBER, "location", string.rep("l", 40), NOW, MEMBER))
    test.assertFalse(partition:SetProfileText(MEMBER, "location", string.rep("l", 41), NOW, MEMBER))
    test.assertTrue(partition:SetProfileText(MEMBER, "bio", string.rep("b", 500), NOW, MEMBER))
    test.assertFalse(partition:SetProfileText(MEMBER, "bio", string.rep("b", 501), NOW, MEMBER))
    test.assertFalse(partition:SetProfileText(MEMBER, "pronouns", "they", NOW, MEMBER))

    -- Empty clears: the player then has no value.
    test.assertTrue(partition:SetProfileText(MEMBER, "discord", "", NOW + 1, MEMBER))
    test.assertEqual(nil, (partition:PlayerProfileText(partition:GetCharacter(MEMBER).player, "discord")))
end)

test.test("profile store: a character with an unreadable bio is set aside intact", function()
    local addon = load()
    local database = { schemaVersion = 4, guilds = { ["Knights of Camelot-Area52"] = {
        characters = { [MEMBER] = { player = 1, name = "Hammer-Area52", bio = string.rep("b", 501) } },
        players = { [1] = { main = MEMBER } },
        nextPlayerId = 2,
    } } }

    local partition = addon.FellowshipStore.Create(database):Partition(GUILD)

    test.assertEqual(nil, partition:GetCharacter(MEMBER))
    local quarantined = database.guilds["Knights of Camelot-Area52"].quarantine[1]
    test.assertEqual("character bio is invalid", quarantined.reason)
    test.assertEqual(501, #quarantined.record.bio)
end)

test.test("profile store: the player's value is the newest across its characters", function()
    local addon = load()
    local partition = newPartition(addon)
    onePlayer(partition)
    local playerId = partition:GetCharacter(MEMBER).player

    partition:SetProfileText(MEMBER, "location", "Ohio", NOW, MEMBER)
    partition:SetProfileText("wrench-area52", "location", "Ohio, evenings", NOW + 10, "wrench-area52")
    test.assertEqual("Ohio, evenings", (partition:PlayerProfileText(playerId, "location")))
end)

test.test("player panel: shows the player's Discord in the header, and location and bio on the Bio tab", function()
    local addon = test.newAddon("Core/NameNormalizer.lua", "Core/FellowshipStore.lua", "Core/RosterViewModel.lua",
        "Core/PlayerPanelViewModel.lua")
    local partition = addon.FellowshipStore.Create({ schemaVersion = 4, guilds = {} }):Partition(GUILD)
    partition:RecordCharacter(MEMBER, { name = "Hammer-Area52", classToken = "PALADIN" })
    local playerId = partition:GetCharacter(MEMBER).player
    local discord
    local function build()
        local model = addon.PlayerPanelViewModel.Build({
            partition = partition, playerId = playerId, normalizer = addon.NameNormalizer.Create(RULES),
        })
        discord = model.discord
        local lines = {}
        local index
        for index = 1, #model.bioRows do
            local row = model.bioRows[index]
            if row.kind == "about" or row.kind == "section" then
                table.insert(lines, row.text)
            end
        end
        return lines
    end

    test.assertEqual("Discord,Location,Bio", table.concat(build(), ","))

    partition:SetProfileText(MEMBER, "discord", "hammer#1", NOW, MEMBER)
    partition:SetProfileText(MEMBER, "bio", "I heal dungeons most evenings and love a good keystone run with friends",
        NOW, MEMBER)
    local lines = build()
    test.assertEqual("hammer#1", discord)
    test.assertEqual("Discord", lines[1])
    test.assertEqual("Alias: Not set", lines[2])
    test.assertEqual("Discord ID: hammer#1", lines[3])
    test.assertEqual("Location", lines[4])
    test.assertEqual("Bio", lines[5])
    -- No location; the bio is wrapped to the panel.
    test.assertEqual("I heal dungeons most evenings and love a good", lines[6])
    test.assertEqual("keystone run with friends", lines[7])
    test.assertEqual(7, #lines)

    -- A line break the player typed starts a new line.
    partition:SetProfileText(MEMBER, "bio", "Healer.\nEvenings only.", NOW + 1, MEMBER)
    lines = build()
    test.assertEqual("Healer.", lines[6])
    test.assertEqual("Evenings only.", lines[7])
end)
