local test = require("tests.test_helper")

local function load()
    return test.newAddon(
        "Core/NameNormalizer.lua",
        "Core/FellowshipStore.lua",
        "Core/CardStore.lua",
        "Core/SettingCards.lua",
        "Core/RecruitConfig.lua",
        "Core/SlowModeConfig.lua"
    )
end

local OFFICERS = { ["tool box-camelot"] = true, ["ann bell-camelot"] = true }

-- One add-on: `key` is the logged-in character, and every change it shares
-- lands in `world.sent` as a setting card. `options.partition` shares saved
-- data (a reload).
local function newConfig(key, options)
    options = options or {}
    local addon = options.addon or load()
    local world = { sent = {}, changes = 0, time = options.time or 1000 }
    if options.partition ~= nil then
        world.partition = options.partition
    else
        world.database = { schemaVersion = 1, guilds = {} }
        local store = addon.FellowshipStore.Create(world.database)
        world.partition = store:Partition({ name = "Knights", realm = "Camelot" })
    end
    world.config = addon.SlowModeConfig.Create({
        partition = function()
            return world.partition
        end,
        selfKey = function()
            return key
        end,
        isOfficer = function(character)
            return OFFICERS[character] == true
        end,
        now = function()
            return world.time
        end,
        shareSetting = function(name, entry)
            table.insert(world.sent, addon.RecruitConfig.CardFor(addon.SlowModeConfig.SCOPE, name, entry))
        end,
        onChange = function()
            world.changes = world.changes + 1
        end,
    })
    return addon, world
end

-- What a setting card holds: its name and entry.
local function entryOf(addon, card)
    local _, name, entry = addon.RecruitConfig.EntryOf(card)
    return name, entry
end

test.test("slow mode config: off (0) until an officer changes it, from 0 to 15 minutes", function()
    local addon, world = newConfig("bob ward-camelot")

    test.assertEqual(0, world.config:Minutes())
    -- Reading it saves nothing (it's read on every prompt redraw).
    test.assertEqual(nil, world.partition:PeekSlowModeConfig())
    -- Outside a guild too.
    world.partition = nil
    test.assertEqual(0, world.config:Minutes())
    test.assertEqual(0, addon.SlowModeConfig.SETTINGS.slowModeMinutes.min)
    test.assertEqual(15, addon.SlowModeConfig.SETTINGS.slowModeMinutes.max)
end)

test.test("slow mode config: an officer's change is saved per guild, shared, and lasts across a reload", function()
    local addon, world = newConfig("tool box-camelot")

    test.assertTrue(world.config:SetMinutes(5))

    test.assertEqual(5, world.config:Minutes())
    test.assertEqual(1, world.changes)
    local card = world.sent[#world.sent]
    test.assertEqual("setting", card.k)
    test.assertEqual("slowmode:slowModeMinutes", card.s)
    local _, entry = entryOf(addon, card)
    test.assertEqual(5, entry.value)
    test.assertEqual("tool box-camelot", entry.by)

    local _, reloaded = newConfig("tool box-camelot", { addon = addon, partition = world.partition })
    test.assertEqual(5, reloaded.config:Minutes())

    -- Setting the value it already has changes and sends nothing.
    local sent = #world.sent
    test.assertTrue(world.config:SetMinutes(5))
    test.assertEqual(sent, #world.sent)

    -- Back to 0 turns it off, and that's shared too.
    test.assertTrue(world.config:SetMinutes(0))
    test.assertEqual(0, world.config:Minutes())
    test.assertEqual(0, select(2, entryOf(addon, world.sent[#world.sent])).value)
end)

test.test("slow mode config: the saved partition with the new container passes the schema check", function()
    local addon, world = newConfig("tool box-camelot")
    world.config:SetMinutes(7)

    local again = addon.FellowshipStore.Create(world.database)
    local partition = again:Partition({ name = "Knights", realm = "Camelot" })

    test.assertTrue(partition ~= nil)
    test.assertEqual(7, partition:GetSlowModeConfig().slowModeMinutes.value)
end)

test.test("slow mode config: only whole numbers from 0 to 15 are accepted", function()
    local _, world = newConfig("tool box-camelot")

    local bad = { -1, 16, 2.5, "5", true }
    local index
    for index = 1, #bad do
        local ok, reason = world.config:SetMinutes(bad[index])
        test.assertEqual(nil, ok)
        test.assertEqual("it must be a whole number from 0 to 15", reason)
    end
    test.assertTrue(world.config:SetMinutes(15))
    test.assertTrue(world.config:SetMinutes(0))
end)

test.test("slow mode config: only officers can change it", function()
    local _, world = newConfig("bob ward-camelot")

    local ok, reason = world.config:SetMinutes(5)

    test.assertEqual(nil, ok)
    test.assertEqual("only officers can change it", reason)
    test.assertEqual(0, world.config:Minutes())
    test.assertEqual(0, #world.sent)
end)

test.test("slow mode config: a change heard as a card applies when in range and newer", function()
    local addon, officer = newConfig("tool box-camelot", { time = 2000 })
    local _, member = newConfig("bob ward-camelot", { addon = addon })
    officer.config:SetMinutes(5)
    local name, entry = entryOf(addon, officer.sent[#officer.sent])

    -- Out of range or not whole is refused.
    test.assertFalse(member.config:Apply(name, { value = 16, at = 3000, by = "tool box-camelot" }))
    test.assertFalse(member.config:Apply(name, { value = 7.5, at = 3000, by = "tool box-camelot" }))
    test.assertEqual(0, member.config:Minutes())

    test.assertTrue(member.config:Apply(name, entry))
    test.assertEqual(5, member.config:Minutes())
    test.assertEqual(1, member.changes)

    -- An older change loses; a newer one wins.
    test.assertFalse(member.config:Apply(name, { value = 10, at = 1500, by = "ann bell-camelot" }))
    test.assertEqual(5, member.config:Minutes())
    test.assertTrue(member.config:Apply(name, { value = 10, at = 2500, by = "ann bell-camelot" }))
    test.assertEqual(10, member.config:Minutes())
end)

test.test("slow mode config: two officers' changes at the same moment settle on one value everywhere", function()
    local addon, first = newConfig("tool box-camelot", { time = 1000 })
    local _, second = newConfig("ann bell-camelot", { addon = addon, time = 1000 })
    first.config:SetMinutes(3)
    second.config:SetMinutes(12)

    first.config:Apply(entryOf(addon, second.sent[#second.sent]))
    second.config:Apply(entryOf(addon, first.sent[#first.sent]))

    test.assertEqual(first.config:Minutes(), second.config:Minutes())
end)
