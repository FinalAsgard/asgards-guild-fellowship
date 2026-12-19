local test = require("tests.test_helper")

local GUILD = { name = "Knights of Camelot", realm = "Camelot" }

-- A catalog of two dungeons, by id.
local CATALOG = {
    dungeons = { [1] = { id = 1, name = "Shadowfang Keep" }, [2] = { id = 2, name = "The Deadmines" } },
    Get = function(self, id)
        return self.dungeons[id]
    end,
}

local CLASS_ROLES = { WARRIOR = { "tank", "dps" }, PRIEST = { "healer", "dps" }, MAGE = { "dps" } }

-- A guild:
--   Thunderer (alias): Bolt, a shaman (22) who heals or deals damage, with
--     alts Hammer, a paladin tank (24), and Boltalt, a priest (30)
--   Cleric, a priest (20)
--   Zap, a mage (22), with alt Zapalt, a warrior (24)
--   Oldie, a mage (40)
--   Lowbie, a warrior (10), with alt Lowalt, a warrior (22)
--   Pal, a priest (22), in the player's party
--   Me, a warrior (24): the player
-- Returns a function giving the Up for section for `heard` and `listing`.
local function newGuild()
    local addon = test.newAddon("Core/FellowshipStore.lua", "Core/LfgUpFor.lua")
    local partition = addon.FellowshipStore.Create({ schemaVersion = 3, guilds = {} }):Partition(GUILD)
    local function add(key, class, level)
        partition:RecordCharacter(key, { name = key:gsub("^%l", string.upper) .. "-Camelot", classToken = class,
            level = level })
    end
    add("bolt", "SHAMAN", 22)
    add("hammer", "PALADIN", 24)
    partition:JoinPlayerOf("hammer", "bolt", "manual")
    add("boltalt", "PRIEST", 30)
    partition:JoinPlayerOf("boltalt", "bolt", "manual")
    partition:SetAlias(partition:GetCharacter("bolt").player, "Thunderer", "manual")
    add("cleric", "PRIEST", 20)
    add("zap", "MAGE", 22)
    add("zapalt", "WARRIOR", 24)
    partition:JoinPlayerOf("zapalt", "zap", "manual")
    add("oldie", "MAGE", 40)
    add("lowbie", "WARRIOR", 10)
    add("lowalt", "WARRIOR", 22)
    partition:JoinPlayerOf("lowalt", "lowbie", "manual")
    add("pal", "PRIEST", 22)
    add("me", "WARRIOR", 24)
    local members = {}
    local _, key
    for _, key in ipairs({ "bolt", "hammer", "boltalt", "cleric", "zap", "zapalt", "oldie", "lowbie", "lowalt", "pal",
        "me" }) do
        members[key] = { online = key ~= "hammer" and key ~= "boltalt", level = partition:GetCharacter(key).level,
            name = key:gsub("^%l", string.upper) }
    end
    local roles = { bolt = { "healer", "dps" }, hammer = { "tank" }, boltalt = { "healer" }, cleric = { "healer" },
        zap = { "dps" }, zapalt = { "tank" }, oldie = { "dps" }, lowbie = { "tank" }, lowalt = { "tank" } }
    local function playerOf(key)
        local character = partition:GetCharacter(key)
        return character and character.player or key
    end
    return function(heard, listing, extra)
        local index
        for index = 1, #heard do
            heard[index].player = heard[index].player or playerOf(heard[index].key)
            heard[index].dungeons = heard[index].dungeons or {}
        end
        local inputs = {
            heard = heard,
            partition = partition,
            members = members,
            rolesOf = function(key)
                return roles[key]
            end,
            classRoles = function(classToken)
                return CLASS_ROLES[classToken] or {}
            end,
            listing = listing,
            catalog = CATALOG,
            selfKey = "me",
            partyKeys = { "pal" },
        }
        local name, value
        for name, value in pairs(extra or {}) do
            inputs[name] = value
        end
        return addon.LfgUpFor.Section(inputs), addon
    end
end

local SFK = { kind = "dungeon", purpose = "Shadowfang Keep", minLevel = 18, maxLevel = 26,
    openRoles = { "tank", "healer" } }

-- Entries as "Label (role level)", a grayed one with " grayed".
local function entryText(section)
    local parts = {}
    local index
    for index = 1, #section.entries do
        local entry = section.entries[index]
        parts[index] = entry.label .. " (" .. tostring(entry.role) .. " " .. tostring(entry.level) .. ")" ..
            (entry.grayed and " grayed" or "")
    end
    return table.concat(parts, ", ")
end

-- A character's line as "Name level state [role:state ...]".
local function characterText(character)
    local roles = {}
    local index
    for index = 1, #character.roles do
        roles[index] = character.roles[index].role .. ":" .. character.roles[index].state
    end
    return character.name .. " " .. tostring(character.level) .. " " .. character.state .. " [" ..
        table.concat(roles, " ") .. "]"
end

test.test("up for: those who named the dungeon, and anything players with a character in range", function()
    local upFor = newGuild()
    local section = upFor({
        { key = "bolt", name = "Bolt", anything = true, alts = true, level = 22, postedAt = 10 },
        { key = "cleric", name = "Cleric", dungeons = { 1 }, level = 20, postedAt = 30 },
        { key = "zap", name = "Zap", anything = true, level = 22, postedAt = 5 },
        -- Named it, though out of range: shown, grayed.
        { key = "oldie", name = "Oldie", dungeons = { 1, 2 }, level = 40, postedAt = 1 },
        -- Another dungeon, or anything out of range: left out.
        { key = "lowbie", name = "Lowbie", dungeons = { 2 }, level = 10, postedAt = 2 },
        -- The player's own, and the party's: left out.
        { key = "me", name = "Me", anything = true, level = 24, postedAt = 3 },
        { key = "pal", name = "Pal", anything = true, level = 22, postedAt = 4 },
    }, SFK)

    -- Fitting first; then those who named it; then oldest post. Zap is in
    -- range but deals damage, and the party needs a tank or a healer.
    test.assertEqual("Cleric (healer 20), Thunderer (healer 22), Oldie (nil 40) grayed, Zap (nil 22) grayed",
        entryText(section))
    test.assertEqual(4, section.count)
    test.assertEqual("Up for Shadowfang Keep \194\183 4 players", section.title)
    test.assertEqual("Up for Shadowfang Keep \194\183 1 player", newGuild()({
        { key = "cleric", name = "Cleric", dungeons = { 1 }, level = 20, postedAt = 30 } }, SFK).title)
end)

test.test("up for: a dungeon listing only", function()
    local upFor = newGuild()
    local heard = { { key = "bolt", name = "Bolt", anything = true, level = 22, postedAt = 10 } }
    test.assertEqual(nil, (upFor(heard, { kind = "questing", purpose = "Duskwood", minLevel = 20, maxLevel = 30 })))
    test.assertEqual(nil, (upFor(heard, nil)))
    test.assertEqual(0, upFor({}, SFK).count)
end)

test.test("up for: one entry per player, its characters under it, alts only when willing", function()
    local upFor = newGuild()
    local section = upFor({
        { key = "bolt", name = "Bolt", anything = true, alts = true, level = 22, postedAt = 10 } }, SFK)

    test.assertEqual(1, section.count)
    local entry = section.entries[1]
    -- The posting one first, then those that fit, then the rest.
    test.assertEqual("Bolt 22 lit [healer:lit dps:dimmed]", characterText(entry.characters[1]))
    test.assertEqual("Hammer 24 lit [tank:lit]", characterText(entry.characters[2]))
    test.assertEqual("Boltalt 30 grayed [healer:lit]", characterText(entry.characters[3]))
    test.assertTrue(entry.characters[1].online)
    test.assertFalse(entry.characters[2].online)
    test.assertFalse(entry.characters[3].inRange)
    test.assertEqual("Hammer-Camelot", entry.characters[2].whisper)

    -- Not willing to switch: only the character that posted.
    section = upFor({ { key = "bolt", name = "Bolt", anything = true, level = 22, postedAt = 10 } }, SFK)
    test.assertEqual(1, #section.entries[1].characters)
    -- Zap's alt tanks, but Zap won't switch: grayed, on Zap alone.
    section = upFor({ { key = "zap", name = "Zap", anything = true, level = 22, postedAt = 10 } }, SFK)
    test.assertEqual(1, #section.entries[1].characters)
    test.assertTrue(section.entries[1].grayed)
end)

test.test("up for: an anything player counts through an alt only when willing to switch", function()
    local upFor = newGuild()
    -- Lowbie (10) is out of range; Lowalt (22) is in.
    local section = upFor({ { key = "lowbie", name = "Lowbie", anything = true, alts = true, level = 10,
        postedAt = 1 } }, SFK)
    test.assertEqual("Lowbie (tank 22)", entryText(section))
    test.assertEqual("lowalt", section.entries[1].best.key)
    test.assertEqual("Lowbie 10 grayed [tank:lit]", characterText(section.entries[1].characters[1]))

    test.assertEqual(0, upFor({ { key = "lowbie", name = "Lowbie", anything = true, level = 10, postedAt = 1 } },
        SFK).count)
end)

test.test("up for: a filled role is dimmed; no open role, or out of range, grays the character", function()
    local upFor = newGuild()
    local heard = { { key = "bolt", name = "Bolt", dungeons = { 1 }, alts = true, level = 22, postedAt = 10 } }

    -- The party has its healer: Bolt's heals dim, and Bolt (healer or DPS)
    -- has nothing open, so Hammer the tank is the best fit.
    local entry = upFor(heard, { kind = "dungeon", purpose = "Shadowfang Keep", minLevel = 18, maxLevel = 26,
        openRoles = { "tank", "dps" } }).entries[1]
    test.assertEqual("Bolt 22 lit [healer:dimmed dps:lit]", characterText(entry.characters[1]))
    entry = upFor(heard, { kind = "dungeon", purpose = "Shadowfang Keep", minLevel = 18, maxLevel = 26,
        openRoles = { "tank" } }).entries[1]
    test.assertEqual("Bolt 22 grayed [healer:dimmed dps:dimmed]", characterText(entry.characters[1]))
    test.assertEqual("hammer", entry.best.key)
    test.assertEqual("tank", entry.role)
    test.assertEqual(24, entry.level)

    -- Nothing open at all: every character grayed, the entry too, its best
    -- fit the one that posted.
    entry = upFor(heard, { kind = "dungeon", purpose = "Shadowfang Keep", minLevel = 18, maxLevel = 26,
        openRoles = {} }).entries[1]
    test.assertTrue(entry.grayed)
    test.assertEqual("bolt", entry.best.key)
    test.assertEqual(nil, entry.role)
end)

test.test("up for: a partner's player shows on the character that posted, its roles from its class", function()
    local upFor = newGuild()
    local section = upFor({ { key = "stranger-other", name = "Stranger", sender = "Stranger-Other",
        anything = true, alts = true, level = 22, classToken = "WARRIOR", postedAt = 1 } }, SFK)

    test.assertEqual("Stranger (tank 22)", entryText(section))
    test.assertEqual("Stranger 22 lit [tank:lit dps:dimmed]", characterText(section.entries[1].characters[1]))
    test.assertEqual("Stranger-Other", section.entries[1].characters[1].whisper)
end)

test.test("up for: a willing stand-in's alts come from altsOf", function()
    local upFor = newGuild()
    local section = upFor({ { key = "standin-avail", name = "Tankard", sender = "Tankard-StandIn",
        anything = true, alts = true, level = 22, classToken = "MAGE", postedAt = 1 } }, SFK, {
        altsOf = function(entry)
            return { { key = entry.key .. "-alt", name = "Tankardalt", class = "WARRIOR", level = 23,
                roles = { "tank" } } }
        end,
    })
    local entry = section.entries[1]
    test.assertEqual("Tankard 22 grayed [dps:dimmed]", characterText(entry.characters[1]))
    test.assertEqual("Tankardalt 23 lit [tank:lit]", characterText(entry.characters[2]))
    test.assertEqual("tank", entry.role)
end)

test.test("up for: Players gives the shown players as a set", function()
    local upFor = newGuild()
    local section, loaded = upFor({ { key = "bolt", name = "Bolt", anything = true, level = 22, postedAt = 10 },
        { key = "cleric", name = "Cleric", dungeons = { 1 }, level = 20, postedAt = 30 } }, SFK)
    local players = loaded.LfgUpFor.Players(section)
    local count = 0
    local _
    for _ in pairs(players) do
        count = count + 1
    end
    test.assertEqual(2, count)
    test.assertTrue(players[section.entries[1].player])
    test.assertEqual(0, next(loaded.LfgUpFor.Players(nil)) == nil and 0 or 1)
end)

test.test("up for stand-ins: one more who named the listed dungeon, and a willing stand-in's alts", function()
    local addon = test.newAddon("Core/LfgProtocol.lua", "Core/LfgStandIns.lua")
    local StandIns = addon.LfgStandIns
    local plain = StandIns.Availabilities(22, nil)
    local listed = StandIns.Availabilities(22, nil, "strat")
    test.assertEqual(#plain + 1, #listed)
    test.assertEqual("strat", listed[#listed].message.d[1])
    test.assertTrue(listed[#listed].message.al)

    local alts = StandIns.Alts({ key = listed[#listed].key, name = "Quickstep", alts = true, level = 22 })
    test.assertEqual(2, #alts)
    test.assertEqual(21, alts[1].level, "a level down, so it fits at the level cap too")
    test.assertEqual(59, StandIns.Alts({ key = listed[#listed].key, name = "Quickstep", alts = true,
        level = 60 })[1].level)
    test.assertEqual("tank", alts[1].roles[1])
    test.assertEqual(37, alts[2].level)
    -- Not willing, or not a stand-in: none.
    test.assertEqual(0, #StandIns.Alts({ key = listed[#listed].key, name = "Quickstep", level = 22 }))
    test.assertEqual(0, #StandIns.Alts({ key = "bolt", name = "Bolt", alts = true, level = 22 }))
end)

test.test("up for runners: grayed and last, only for dungeons their run covers, never counted", function()
    local upFor = newGuild()
    local runners = {
        { key = "oldie", player = "oldie", name = "Oldie", class = "MAGE", level = 40, covers = { [1] = true } },
        -- Covers The Deadmines only: not on Shadowfang Keep's list.
        { key = "runner2", player = "runner2", name = "Farshot", class = "HUNTER", level = 60,
            covers = { [2] = true } },
        -- The player's own run: left out.
        { key = "me", player = "me", name = "Me", level = 60, covers = { [1] = true } },
    }
    local section = upFor({ { key = "cleric", name = "Cleric", dungeons = { 1 }, level = 20, postedAt = 30 } }, SFK,
        { runners = runners })
    test.assertEqual("Cleric (healer 20), Oldie (nil 40) grayed", entryText(section))
    test.assertEqual(1, section.count, "runners don't count")
    test.assertEqual("Up for Shadowfang Keep \194\183 1 player", section.title)
    local runner = section.entries[2]
    test.assertTrue(runner.runner)
    test.assertEqual("Available for a run-through \226\128\148 no XP for your party.", runner.hint)
    test.assertEqual(0, #runner.characters)

    -- One already up for it as a player shows once, as a player.
    section = upFor({ { key = "oldie", name = "Oldie", dungeons = { 1 }, level = 40, postedAt = 10 } }, SFK,
        { runners = runners })
    test.assertEqual(1, #section.entries)
    test.assertEqual(nil, section.entries[1].runner)
end)

test.test("up for runners: a run with a seat left, covering its dungeons, or only the one its runner chose", function()
    local addon = test.newAddon("Core/LfgProtocol.lua", "Core/DungeonCatalog.lua", "Core/LfgListing.lua",
        "Core/LfgRun.lua", "Core/LfgUpFor.lua")
    local catalog = addon.DungeonCatalog.For("forever", nil)
    local function run(fields)
        local listing = { kind = "run", id = "tool", leader = "Tool", size = 1, maxSize = 5, runRange = { "dm", "sfk" },
            members = { { name = "Tool", classToken = "WARRIOR", level = 60 } } }
        local name, value
        for name, value in pairs(fields or {}) do
            listing[name] = value
        end
        return listing
    end
    local runners = addon.LfgUpFor.Runners({ run(), { kind = "dungeon", size = 1, maxSize = 5 } }, catalog, nil)
    test.assertEqual(1, #runners)
    test.assertEqual("Tool", runners[1].name)
    test.assertEqual(60, runners[1].level)
    test.assertTrue(runners[1].covers.dm)
    test.assertTrue(runners[1].covers.sfk)
    test.assertEqual(nil, runners[1].covers.rfc)
    -- Chosen: only that one.
    runners = addon.LfgUpFor.Runners({ run({ runChosen = "sfk" }) }, catalog, nil)
    test.assertEqual(nil, runners[1].covers.dm)
    test.assertTrue(runners[1].covers.sfk)
    -- Full: gone.
    test.assertEqual(0, #addon.LfgUpFor.Runners({ run({ size = 5 }) }, catalog, nil))
    test.assertEqual(0, #addon.LfgUpFor.Runners(nil, catalog, nil))
end)
