local test = require("tests.test_helper")

local GUILD = { name = "Knights of Camelot", realm = "Camelot" }

-- A guild:
--   Bolt, a shaman (22) who heals or deals damage, with alt Hammer, a
--     paladin tank (24)
--   Cleric, a priest (20) who heals
--   Zap, a mage (22) who deals damage
--   Oldie, a mage (40)
--   Me, a warrior (24): the player
-- and three dungeons. Returns a function giving the demand lines for
-- `heard`, and the add-on.
local function newGuild()
    local addon = test.newAddon("Core/FellowshipStore.lua", "Core/DungeonCatalog.lua", "Core/LfgUpFor.lua",
        "Core/LfgDemand.lua")
    local partition = addon.FellowshipStore.Create({ schemaVersion = 3, guilds = {} }):Partition(GUILD)
    local function add(key, class, level)
        partition:RecordCharacter(key, { name = key:gsub("^%l", string.upper) .. "-Camelot", classToken = class,
            level = level })
    end
    add("bolt", "SHAMAN", 22)
    add("hammer", "PALADIN", 24)
    partition:JoinPlayerOf("hammer", "bolt", "manual")
    add("cleric", "PRIEST", 20)
    add("zap", "MAGE", 22)
    add("oldie", "MAGE", 40)
    add("me", "WARRIOR", 24)
    local roles = { bolt = { "healer", "dps" }, hammer = { "tank" }, cleric = { "healer" }, zap = { "dps" },
        oldie = { "dps" }, me = { "tank" } }
    local catalog = addon.DungeonCatalog.Create({
        { id = "dm", name = "The Deadmines", minLevel = 17, maxLevel = 24 },
        { id = "sfk", name = "Shadowfang Keep", minLevel = 18, maxLevel = 26 },
        { id = "strat", name = "Stratholme", minLevel = 58, maxLevel = 60 },
    })
    return function(heard)
        local index
        for index = 1, #heard do
            local character = partition:GetCharacter(heard[index].key)
            heard[index].player = character and character.player or heard[index].key
        end
        return addon.LfgDemand.Lines({
            heard = heard,
            partition = partition,
            members = {},
            rolesOf = function(key)
                return roles[key]
            end,
            classRoles = function()
                return { "dps" }
            end,
            catalog = catalog,
            selfKey = "me",
        })
    end, addon
end

-- Lines as "Name count roles[!]", the roles as their first letters.
local function lineText(lines)
    local parts = {}
    local index
    for index = 1, #lines do
        local line = lines[index]
        parts[index] = line.name .. " " .. line.count .. " " .. (line.roles.tank and "T" or "") ..
            (line.roles.healer and "H" or "") .. (line.roles.dps and "D" or "") .. (line.enough and "!" or "")
    end
    return table.concat(parts, ", ")
end

test.test("demand: a line per dungeon, counting players, with the roles they cover", function()
    local demand = newGuild()
    local lines = demand({
        { key = "bolt", anything = true, alts = true, level = 22 },
        { key = "cleric", dungeons = { "sfk" }, level = 20 },
        { key = "zap", anything = true, level = 22 },
        -- Named, though out of range: counted, covering nothing.
        { key = "oldie", dungeons = { "strat" }, level = 40 },
        -- The player's own: left out.
        { key = "me", anything = true, level = 24 },
    })

    -- Shadowfang Keep: Hammer tanks, Cleric heals, Zap deals damage.
    -- The Deadmines: Bolt (and Hammer) and Zap, but Cleric named only
    -- Shadowfang Keep.
    test.assertEqual("Shadowfang Keep 3 THD!, The Deadmines 2 THD, Stratholme 1 ", lineText(lines))
    test.assertEqual("sfk", lines[1].id)
end)

test.test("demand: one player with many alts counts once, and alts count only when willing", function()
    local demand = newGuild()
    test.assertEqual("The Deadmines 1 HD, Shadowfang Keep 1 HD",
        lineText(demand({ { key = "bolt", anything = true, level = 22 } })))
    test.assertEqual("The Deadmines 1 THD, Shadowfang Keep 1 THD",
        lineText(demand({ { key = "bolt", anything = true, alts = true, level = 22 },
            { key = "bolt", anything = true, alts = true, level = 22 } })))
    -- Nobody available: no lines.
    test.assertEqual(0, #demand({}))
end)

test.test("demand: enough takes a tank, a healer and a DPS from three different players", function()
    local _, addon = newGuild()
    local Enough = addon.LfgDemand.Enough
    -- One druid covers every role, but is one person.
    test.assertFalse(Enough({ { tank = true, healer = true, dps = true } }))
    test.assertFalse(Enough({ { tank = true, healer = true, dps = true }, { tank = true } }))
    test.assertTrue(Enough({ { tank = true, healer = true, dps = true }, { tank = true }, { dps = true } }))
    -- Two healers and a tank: no DPS.
    test.assertFalse(Enough({ { tank = true }, { healer = true }, { healer = true } }))
    test.assertEqual("Enough people are up for Shadowfang Keep \226\128\148 start it?",
        addon.LfgDemand.EnoughText("Shadowfang Keep"))
end)

test.test("demand: runners show apart on a line players are up for, never as players or roles", function()
    local _, addon = newGuild()
    local runners = {
        { key = "oldie", player = "oldie", name = "Oldie", level = 40, covers = { sfk = true, dm = true } },
        -- Only Stratholme, which nobody's up for: no line for it.
        { key = "farshot", player = "farshot", name = "Farshot", level = 60, covers = { strat = true } },
        -- The player's own run: left out.
        { key = "me", player = "me", name = "Me", level = 60, covers = { sfk = true } },
    }
    local heard = { { key = "cleric", dungeons = { "sfk" }, level = 20 } }
    local index
    for index = 1, #heard do
        heard[index].player = heard[index].key
    end
    local lines = addon.LfgDemand.Lines({
        heard = heard,
        partition = nil,
        members = {},
        rolesOf = function()
            return { "healer" }
        end,
        classRoles = function()
            return { "dps" }
        end,
        catalog = addon.DungeonCatalog.Create({
            { id = "dm", name = "The Deadmines", minLevel = 17, maxLevel = 24 },
            { id = "sfk", name = "Shadowfang Keep", minLevel = 18, maxLevel = 26 },
            { id = "strat", name = "Stratholme", minLevel = 58, maxLevel = 60 },
        }),
        selfKey = "me",
        runners = runners,
    })
    test.assertEqual(1, #lines)
    test.assertEqual("sfk", lines[1].id)
    test.assertEqual(1, lines[1].count, "the runner isn't a player")
    test.assertEqual(1, lines[1].runners)
    test.assertFalse(lines[1].roles.tank, "a runner covers no role")
end)
