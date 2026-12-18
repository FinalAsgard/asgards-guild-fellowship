local test = require("tests.test_helper")

local GUILD = { name = "Knights of Camelot", realm = "Camelot" }

-- A guild:
--   Thunderer (alias): Bolt, a shaman (22, online), with alts Hammer, a
--     paladin (24, online), and Boltalt, a priest (23, offline)
--   Cleric, a priest (20, online), heals
--   Zap, a mage (22, online)
--   Busy, a warrior (25, online), in a listed group on the board
--   Sleepy, a rogue (22, offline), with alt Sleepier (23, offline)
--   Pal, a priest (22, online), in the player's party, with alt Palalt (22,
--     online)
--   Me, a warrior (24, online): the player, with alt Mealt (22, online)
local function newGuild()
    local addon = test.newAddon("Core/FellowshipStore.lua", "Core/GroupFriends.lua", "Core/LfgRelevance.lua",
        "Core/LfgFillCandidates.lua")
    local partition = addon.FellowshipStore.Create({ schemaVersion = 3, guilds = {} }):Partition(GUILD)
    local function add(key, class, level)
        partition:RecordCharacter(key, { name = key:gsub("^%l", string.upper) .. "-Camelot", classToken = class,
            level = level })
    end
    add("bolt", "SHAMAN", 22)
    add("hammer", "PALADIN", 24)
    partition:JoinPlayerOf("hammer", "bolt", "manual")
    add("boltalt", "PRIEST", 23)
    partition:JoinPlayerOf("boltalt", "bolt", "manual")
    partition:SetAlias(partition:GetCharacter("bolt").player, "Thunderer", "manual")
    add("cleric", "PRIEST", 20)
    add("zap", "MAGE", 22)
    add("busy", "WARRIOR", 25)
    add("sleepy", "ROGUE", 22)
    add("sleepier", "MAGE", 23)
    partition:JoinPlayerOf("sleepier", "sleepy", "manual")
    add("pal", "PRIEST", 22)
    add("palalt", "MAGE", 22)
    partition:JoinPlayerOf("palalt", "pal", "manual")
    add("me", "WARRIOR", 24)
    add("mealt", "MAGE", 22)
    partition:JoinPlayerOf("mealt", "me", "manual")
    local members = {}
    local key
    for _, key in ipairs({ "bolt", "hammer", "cleric", "zap", "busy", "pal", "palalt", "me", "mealt" }) do
        members[key] = { online = true, level = partition:GetCharacter(key).level, name = key:gsub("^%l", string.upper) }
    end
    members.sleepy = { online = false, level = 22, name = "Sleepy" }
    members.sleepier = { online = false, level = 23, name = "Sleepier" }
    members.boltalt = { online = false, level = 23, name = "Boltalt" }
    local roles = { cleric = { "healer" }, bolt = { "healer", "dps" }, hammer = { "tank" }, busy = { "tank" } }
    return function(listing, grouped, tiers)
        return addon.LfgFillCandidates.List({
            partition = partition,
            members = members,
            rolesOf = function(key)
                return roles[key] or { "dps" }
            end,
            listing = listing,
            selfKey = "me",
            partyKeys = { "pal" },
            grouped = grouped or { busy = true },
            className = function(classToken)
                return classToken:sub(1, 1) .. classToken:sub(2):lower()
            end,
            tierOf = tiers and function(key)
                return tiers[key]
            end or nil,
        })
    end
end

local function names(rows)
    local result = {}
    local index
    for index = 1, #rows do
        result[index] = rows[index].name .. (rows[index].starred and "*" or "")
            .. (rows[index].kind == "alt" and " (alt)" or "")
            .. (rows[index].inGroup and " (in a group)" or "")
    end
    return table.concat(result, ", ")
end

test.test("lfg fill: a dungeon wants the level and an open role", function()
    local list = newGuild()
    local rows = list({ kind = "dungeon", minLevel = 20, maxLevel = 24, openRoles = { "healer" }, size = 2,
        maxSize = 5 })
    test.assertEqual("Bolt, Cleric", names(rows))
    rows = list({ kind = "dungeon", minLevel = 22, maxLevel = 26, openRoles = { "tank" }, size = 2, maxSize = 5 })
    test.assertEqual("Hammer, Busy (in a group)", names(rows))
    test.assertEqual("Thunderer", rows[1].label)
    test.assertEqual("Hammer-Camelot", rows[1].whisper)
    test.assertEqual("PALADIN", rows[1].class)
    test.assertEqual(24, rows[1].level)
end)

test.test("lfg fill: questing, raid and other match any role in the range", function()
    local list = newGuild()
    test.assertEqual("Bolt, Hammer, Zap, Boltalt (alt), Busy (in a group)",
        names(list({ kind = "questing", minLevel = 21, maxLevel = 25, size = 2, maxSize = 5 })))
    test.assertEqual("Bolt, Cleric, Hammer, Zap, Boltalt (alt), Busy (in a group)",
        names(list({ kind = "raid", size = 10, maxSize = 40 })))
    test.assertEqual("Cleric", names(list({ kind = "other", minLevel = 18, maxLevel = 20, size = 1, maxSize = 5 })))
    -- Other with no range fits nobody, and a full party has no room.
    test.assertEqual("", names(list({ kind = "other", size = 1, maxSize = 5 })))
    test.assertEqual("", names(list({ kind = "questing", minLevel = 1, maxLevel = 60, size = 5, maxSize = 5 })))
end)

test.test("lfg fill: the player's characters, the party's players and players with nothing online are left out", function()
    local list = newGuild()
    local rows = list({ kind = "questing", minLevel = 1, maxLevel = 60, size = 2, maxSize = 5 })
    -- No Me or Mealt (the player), no Pal or Palalt (in the party), no
    -- Sleepy or Sleepier (nothing online); Busy, in a listed group, last.
    test.assertEqual("Bolt, Cleric, Hammer, Zap, Boltalt (alt), Busy (in a group)", names(rows))
end)

test.test("lfg fill: offline alts that fit, of players online on another character, come after online rows", function()
    local list = newGuild()
    local listing = { kind = "dungeon", minLevel = 22, maxLevel = 24, openRoles = { "dps" }, size = 2, maxSize = 5,
        label = "The Deadmines" }
    local rows = list(listing)
    -- Boltalt is Thunderer's, online as Bolt, and comes after Zap; Sleepier's
    -- player has nothing online, so it's left out.
    test.assertEqual("Bolt, Zap, Boltalt (alt)", names(rows))
    local alt = rows[3]
    test.assertEqual("bolt", alt.onlineKey)
    test.assertEqual("Bolt", alt.onlineName)
    test.assertEqual("Bolt-Camelot", alt.whisper)
    test.assertEqual("Thunderer", alt.label)
    test.assertEqual(23, alt.level)
    test.assertEqual("Priest", alt.className)
    test.assertEqual("Hi! Would you like to log over to Boltalt? There's a spot in The Deadmines if you're up for it, no worries if not.", alt.message)

    -- An alt whose player is online in a listed group goes last, marked.
    rows = list(listing, { bolt = true })
    test.assertEqual("Zap, Bolt (in a group), Boltalt (alt) (in a group)", names(rows))
end)

test.test("lfg fill: starred friends are marked and go first among the online rows, and among the alts", function()
    local addon = test.newAddon("Core/GroupFriends.lua")
    local GroupFriends = addon.GroupFriends
    local list = newGuild()
    local listing = { kind = "questing", minLevel = 1, maxLevel = 60, size = 2, maxSize = 5 }

    local rows = list(listing, {}, { zap = GroupFriends.FRIEND, boltalt = GroupFriends.TOP,
        cleric = GroupFriends.GROUPED })
    -- A Friend or Top 5 is starred; a Grouped friend isn't.
    test.assertEqual("Zap*, Bolt, Busy, Cleric, Hammer, Boltalt* (alt)", names(rows))
    test.assertTrue(rows[1].starred)
    test.assertFalse(rows[4].starred)
    -- Without tiers, nobody is.
    test.assertEqual("Bolt, Busy, Cleric, Hammer, Zap, Boltalt (alt)", names(list(listing, {})))
end)

-- LfgWhoMightJoin -------------------------------------------------------------

-- The same guild as newGuild's, with zones: Bolt and Cleric in Duskwood,
-- Zap and Busy in Stormwind City, the rest in Westfall. Returns a function
-- giving Who might join's sections for a listing.
local function whoGuild()
    local addon = test.newAddon("Core/FellowshipStore.lua", "Core/GroupFriends.lua", "Core/LfgRelevance.lua",
        "Core/LfgFillCandidates.lua", "Core/MajorCities.lua", "Core/LfgProtocol.lua", "Core/LfgListing.lua", "Core/LfgUpFor.lua",
        "Core/LfgWhoMightJoin.lua")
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
    add("busy", "WARRIOR", 25)
    add("sleepy", "ROGUE", 22)
    add("sleepier", "MAGE", 23)
    partition:JoinPlayerOf("sleepier", "sleepy", "manual")
    add("me", "WARRIOR", 24)
    local zones = { bolt = "Duskwood", cleric = "Duskwood", zap = "Stormwind City", busy = "Stormwind City" }
    local members = {}
    local _, key
    for _, key in ipairs({ "bolt", "cleric", "zap", "busy", "sleepy", "me" }) do
        members[key] = { online = true, level = partition:GetCharacter(key).level,
            name = key:gsub("^%l", string.upper), zone = zones[key] or "Westfall" }
    end
    members.hammer = { online = false, level = 24, name = "Hammer" }
    members.sleepier = { online = false, level = 23, name = "Sleepier" }
    local roles = { cleric = { "healer" }, bolt = { "healer", "dps" }, hammer = { "tank" }, busy = { "tank" } }
    return function(listing, extra)
        local inputs = {
            partition = partition,
            members = members,
            rolesOf = function(key)
                return roles[key] or { "dps" }
            end,
            listing = listing,
            selfKey = "me",
            partyKeys = {},
            grouped = { busy = true },
            clientId = "forever",
            hasAddon = function(key)
                return key == "cleric"
            end,
            tierOf = function(key)
                return key == "zap" and addon.GroupFriends.TOP or nil
            end,
        }
        local name, value
        for name, value in pairs(extra or {}) do
            inputs[name] = value
        end
        return addon.LfgWhoMightJoin.Sections(inputs), addon, partition
    end
end

-- whoGuild's guild linked with Asgard Hall: Anvil (Hall, a paladin, 23,
-- online in Duskwood), Forge (Hall, a warrior, 22, online in Stormwind
-- City), Sleepy's alt Sleepiest in the Hall (24, offline), and Stranger, a
-- partner guild's player (online in Duskwood) the partition happens to know.
local function linkedWhoGuild()
    local addon = test.newAddon("Core/FellowshipStore.lua", "Core/GroupFriends.lua", "Core/LfgRelevance.lua",
        "Core/LfgFillCandidates.lua", "Core/MajorCities.lua", "Core/LfgProtocol.lua", "Core/LfgListing.lua", "Core/LfgUpFor.lua",
        "Core/LfgWhoMightJoin.lua")
    local partition = addon.FellowshipStore.Create({ schemaVersion = 3, guilds = {} }):Partition(GUILD)
    local function add(key, class, level, guild)
        partition:RecordCharacter(key, { name = key:gsub("^%l", string.upper) .. "-Camelot", classToken = class,
            level = level, guild = guild })
    end
    add("bolt", "SHAMAN", 22)
    add("sleepy", "ROGUE", 22)
    add("me", "WARRIOR", 24)
    add("anvil", "PALADIN", 23, "Asgard Hall")
    add("forge", "WARRIOR", 22, "Asgard Hall")
    add("sleepiest", "MAGE", 24, "Asgard Hall")
    partition:JoinPlayerOf("sleepiest", "sleepy", "manual")
    add("stranger", "ROGUE", 24, "Strangers")
    partition:SetLinkedGuilds({ ["Knights of Camelot"] = true, ["Asgard Hall"] = true })
    local members = {
        bolt = { online = true, level = 22, name = "Bolt", zone = "Duskwood" },
        sleepy = { online = true, level = 22, name = "Sleepy", zone = "Westfall" },
        me = { online = true, level = 24, name = "Me", zone = "Duskwood" },
        anvil = { online = true, level = 23, name = "Anvil", zone = "Duskwood" },
        forge = { online = true, level = 22, name = "Forge", zone = "Stormwind City" },
        sleepiest = { online = false, level = 24, name = "Sleepiest" },
        stranger = { online = true, level = 24, name = "Stranger", zone = "Duskwood" },
    }
    return function(listing, asked)
        return addon.LfgWhoMightJoin.Sections({
            partition = partition,
            members = members,
            rolesOf = function()
                return { "dps" }
            end,
            listing = listing,
            selfKey = "me",
            partyKeys = {},
            grouped = {},
            clientId = "forever",
            asked = asked,
        })
    end
end

-- Sections as "Title: A, B | Title: C".
local function sectionText(sections)
    local parts = {}
    local index
    for index = 1, #sections do
        parts[index] = sections[index].title .. ": " .. names(sections[index].rows)
    end
    return table.concat(parts, " | ")
end

test.test("who might join: questing lists the zone, then a city at the right level, never alts", function()
    local who = whoGuild()
    local questing = { kind = "questing", purpose = "Duskwood", minLevel = 20, maxLevel = 30, size = 1, maxSize = 5,
        label = "Questing in Duskwood" }

    local sections = who(questing)
    -- Sleepy is in Westfall (neither); Hammer and Sleepier are alts.
    test.assertEqual("In Duskwood: Bolt, Cleric | In a city, level 20\226\128\14730: Zap*, Busy (in a group)",
        sectionText(sections))
    test.assertEqual("zone", sections[1].id)
    test.assertEqual("Stormwind City", sections[2].rows[1].zone)
    -- The add-on, asked and replies ride on each row.
    test.assertTrue(sections[1].rows[2].hasAddon)
    test.assertFalse(sections[1].rows[1].hasAddon)
    sections = who(questing, { asked = { bolt = true }, replyOf = function(key)
        return key == "cleric" and "busy" or nil
    end })
    test.assertTrue(sections[1].rows[1].asked)
    test.assertEqual("busy", sections[1].rows[2].reply)
    -- Out of range: a level 40 zone has nobody.
    test.assertEqual("", sectionText(who({ kind = "questing", purpose = "Duskwood", minLevel = 40, maxLevel = 50,
        size = 1, maxSize = 5 })))
end)

test.test("who might join: a dungeon lists those online now, then those on an alt; other groups list nobody",
    function()
        local who = whoGuild()
        local dungeon = { kind = "dungeon", purpose = "Shadowfang Keep", minLevel = 18, maxLevel = 26, size = 2,
            maxSize = 5, openRoles = { "tank", "healer" }, label = "Shadowfang Keep" }

        local sections = who(dungeon)
        -- Tank or healer: Bolt and Cleric heal, Busy tanks (in a group, last);
        -- Hammer, Bolt's alt, tanks.
        test.assertEqual("Online now: Bolt, Cleric, Busy (in a group) | Online on an alt: Hammer (alt)",
            sectionText(sections))
        test.assertEqual("healer,dps", table.concat(sections[1].rows[1].roles, ","))

        test.assertEqual(0, #who({ kind = "other", purpose = "Ony first", size = 1, maxSize = 5 }))
        test.assertEqual(0, #who({ kind = "raid", size = 1, maxSize = 40 }))
    end)

test.test("who might join: Up for comes first on a dungeon, and its players aren't repeated below", function()
    local who = whoGuild()
    local dungeon = { kind = "dungeon", purpose = "Shadowfang Keep", minLevel = 18, maxLevel = 26, size = 2,
        maxSize = 5, openRoles = { "tank", "healer" }, label = "Shadowfang Keep" }
    local _, _, partition = who(dungeon)
    local upFor = { title = "Up for Shadowfang Keep \194\183 1 player", count = 1,
        entries = { { player = partition:GetCharacter("bolt").player, label = "Thunderer", name = "Thunderer" } } }

    local sections = who(dungeon, { upFor = upFor })
    -- Bolt's player is in Up for: neither Bolt nor Hammer, the alt, again.
    test.assertEqual("Up for Shadowfang Keep \194\183 1 player: Thunderer | Online now: Cleric, Busy (in a group)",
        sectionText(sections))
    test.assertEqual("upfor", sections[1].id)

    -- Nobody up for it: no section, and everyone as before.
    sections = who(dungeon, { upFor = { title = "Up for Shadowfang Keep \194\183 0 players", count = 0,
        entries = {} } })
    test.assertEqual("online", sections[1].id)
    -- A questing listing never has one.
    sections = who({ kind = "questing", purpose = "Duskwood", minLevel = 20, maxLevel = 30, size = 1, maxSize = 5,
        label = "Questing in Duskwood" }, { upFor = upFor })
    test.assertEqual("zone", sections[1].id)
end)

test.test("who might join: the whisper asks about the group, or to log over to an alt", function()
    local _, addon = whoGuild()({ kind = "other", size = 1, maxSize = 5 })
    local WhoMightJoin = addon.LfgWhoMightJoin
    test.assertEqual("Hey! I'm questing in Duskwood, want to group up?",
        WhoMightJoin.Whisper({ kind = "questing", purpose = "Duskwood" }, { kind = "online", name = "Bolt" }))
    test.assertEqual("Hey! We're putting together a group for Shadowfang Keep, want to join?",
        WhoMightJoin.Whisper({ kind = "dungeon", purpose = "Shadowfang Keep" }, { kind = "online", name = "Bolt" }))
    test.assertContains(WhoMightJoin.Whisper({ kind = "dungeon", purpose = "Shadowfang Keep" },
        { kind = "alt", name = "Hammer" }), "log over to Hammer")
end)

test.test("who might join: linked guilds' members are nearby, in a city, or could switch; partners never",
    function()
        local who = linkedWhoGuild()

        local questing = who({ kind = "questing", purpose = "Duskwood", minLevel = 20, maxLevel = 30, size = 1,
            maxSize = 5, label = "Questing in Duskwood" })
        test.assertEqual("In Duskwood: Anvil, Bolt | In a city, level 20\226\128\14730: Forge", sectionText(questing))
        -- Whispered by their saved name, and greyed out once asked.
        test.assertEqual("Anvil-Camelot", questing[1].rows[1].whisper)
        test.assertTrue(who({ kind = "questing", purpose = "Duskwood", minLevel = 20, maxLevel = 30, size = 1,
            maxSize = 5 }, { anvil = true })[1].rows[1].asked)

        -- Sleepy, online in our guild, could switch to Sleepiest in the Hall.
        local dungeon = who({ kind = "dungeon", purpose = "Shadowfang Keep", minLevel = 18, maxLevel = 26, size = 2,
            maxSize = 5, openRoles = { "dps" }, label = "Shadowfang Keep" })
        test.assertEqual("Online now: Anvil, Bolt, Forge, Sleepy | Online on an alt: Sleepiest (alt)",
            sectionText(dungeon))
        test.assertEqual("Sleepy-Camelot", dungeon[2].rows[1].whisper)
    end)
