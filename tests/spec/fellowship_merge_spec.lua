local test = require("tests.test_helper")

local function load()
    return test.newAddon("Core/CardStore.lua", "Core/FellowshipLinks.lua", "Core/FellowshipStore.lua",
        "Core/FellowshipMerge.lua")
end

-- A card as CardStore holds it.
local function held(v, t, a)
    return { v = v, t = t, a = a, g = t }
end

-- The Fellowship's partition (Knights of Camelot): Toolbox with alt Hammer
-- (player 1), Wrench (player 2). Origin published at 100.
local function fellowship()
    return {
        characters = {
            ["toolbox-area52"] = { player = 1, name = "Toolbox-Area52", rank = 1 },
            ["hammer-area52"] = { player = 1, name = "Hammer-Area52", rank = 3 },
            ["wrench-area52"] = { player = 2, name = "Wrench-Area52", rank = 3 },
        },
        players = { [1] = { main = "toolbox-area52" }, [2] = { main = "wrench-area52" } },
        nextPlayerId = 3,
        slowModeConfig = { slow = { v = true } },
        cards = {
            origin = { guild = held("toolbox-area52", 100, "toolbox-area52") },
            alias = { ["toolbox-area52"] = held("Tools", 50, "toolbox-area52") },
        },
        guildLog = { entries = { "ours" } },
    }
end

-- A joining guild's partition (Iron Vanguard): Forge with alt Toolbox
-- (player 1: Toolbox is in both), Anvil (player 2, taken in the
-- Fellowship), Ember in Knights (player 5). Origin published at 200.
local function joiner()
    return {
        characters = {
            ["forge-area52"] = { player = 1, name = "Forge-Area52", rank = 1 },
            ["toolbox-area52"] = { player = 1, name = "Toolbox-Area52", rank = 4, guild = "Knights of Camelot" },
            ["anvil-area52"] = { player = 2, name = "Anvil-Area52", rank = 0 },
            ["ember-area52"] = { player = 5, name = "Ember-Area52", rank = 2, guild = "Knights of Camelot" },
        },
        players = {
            [1] = { main = "forge-area52", alias = "Smith" },
            [2] = { main = "anvil-area52", history = { { name = "Old", role = "alt" } } },
            [5] = { main = "ember-area52" },
        },
        nextPlayerId = 6,
        slowModeConfig = { slow = { v = false } },
        friends = { "anvil-area52" },
        cards = {
            origin = { guild = held("anvil-area52", 200, "anvil-area52") },
            alias = {
                ["toolbox-area52"] = held("Old tools", 40, "anvil-area52"),
                ["forge-area52"] = held("Smith", 60, "anvil-area52"),
            },
            setting = { ["recruit|ad"] = held("Join the Hall", 70, "anvil-area52") },
        },
        guildLog = { entries = { "theirs" } },
        recruitConfig = { ad = "Join the Hall" },
        perGuild = { ["Knights of Camelot"] = { guildLog = { entries = { "a guest's copy" } } } },
    }
end

local OPTIONS = { fromKey = "Iron Vanguard-Area52", fromOwner = "Iron Vanguard", intoOwner = "Knights of Camelot" }

local function serialize(value)
    if type(value) ~= "table" then
        return tostring(value)
    end
    local keys = {}
    local key
    for key in pairs(value) do
        table.insert(keys, key)
    end
    table.sort(keys, function(a, b)
        return tostring(a) < tostring(b)
    end)
    local parts = {}
    local index
    for index = 1, #keys do
        table.insert(parts, tostring(keys[index]) .. "=" .. serialize(value[keys[index]]))
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

test.test("fellowship merge: the earliest official roster stays the Fellowship's", function()
    local addon = load()
    local Merge = addon.FellowshipMerge
    test.assertEqual("A", (Merge.Winner("A", fellowship(), "B", joiner())))
    test.assertEqual("B", (Merge.Winner("A", joiner(), "B", fellowship())))
    test.assertEqual("B", (Merge.Winner("A", {}, "B", joiner())), "an origin over none")
    test.assertEqual("A", (Merge.Winner("A", {}, "B", {})), "else the lesser key")
end)

test.test("fellowship merge: characters are unique by key, and player IDs are re-issued only when taken", function()
    local addon = load()
    local into, from = fellowship(), joiner()
    local summary = addon.FellowshipMerge.Merge(into, from, OPTIONS)

    test.assertEqual(3, summary.characters)
    test.assertEqual(2, summary.players)
    test.assertEqual(1, summary.reissued)
    -- Toolbox is the Fellowship's record; Forge, Toolbox's player's alt in
    -- the joiner, joins the Fellowship's player 1.
    test.assertEqual(1, into.characters["toolbox-area52"].rank)
    test.assertEqual(nil, into.characters["toolbox-area52"].guild)
    test.assertEqual(1, into.characters["forge-area52"].player)
    test.assertEqual("Iron Vanguard", into.characters["forge-area52"].guild)
    test.assertEqual("toolbox-area52", into.players[1].main)
    -- Anvil's player 2 is taken: a new ID, with its history.
    local anvil = into.characters["anvil-area52"].player
    test.assertEqual(3, anvil)
    test.assertEqual("anvil-area52", into.players[anvil].main)
    test.assertEqual("Old", into.players[anvil].history[1].name)
    test.assertEqual(2, into.characters["wrench-area52"].player, "the Fellowship's player 2 is untouched")
    -- Ember's player 5 is free: kept. Ember is in the Fellowship's guild.
    test.assertEqual(5, into.characters["ember-area52"].player)
    test.assertEqual(nil, into.characters["ember-area52"].guild)
    test.assertEqual(6, into.nextPlayerId)
end)

test.test("fellowship merge: cards merge as cards do, the joiner's guild-only ones under its guild", function()
    local addon = load()
    local into = fellowship()
    addon.FellowshipMerge.Merge(into, joiner(), OPTIONS)

    test.assertEqual(100, into.cards.origin.guild.t, "the earliest origin stays")
    test.assertEqual("Tools", into.cards.alias["toolbox-area52"].v, "the newer alias stays")
    test.assertEqual("Smith", into.cards.alias["forge-area52"].v)
    test.assertEqual(nil, into.cards.setting, "the joiner's guild ad isn't the Fellowship's")
    test.assertEqual("Join the Hall", into.perGuild["Iron Vanguard"].cards.setting["recruit|ad"].v)
end)

test.test("fellowship merge: per-guild data goes under the joiner's guild; its other settings are archived", function()
    local addon = load()
    local into, from = fellowship(), joiner()
    local before = serialize(from)
    addon.FellowshipMerge.Merge(into, from, OPTIONS)

    local own = into.perGuild["Iron Vanguard"]
    test.assertEqual("theirs", own.guildLog.entries[1])
    test.assertEqual("Join the Hall", own.recruitConfig.ad)
    test.assertEqual("ours", into.guildLog.entries[1], "the Fellowship's own log stays where it was")
    test.assertEqual(nil, into.perGuild["Knights of Camelot"], "a guest copy of ours never replaces ours")
    test.assertEqual(true, into.slowModeConfig.slow.v, "the Fellowship's guild keeps its Slow mode")
    test.assertEqual(false, own.slowModeConfig.slow.v, "the joiner's under its guild")
    test.assertEqual(nil, into.friends)
    test.assertEqual(before, serialize(from), "the joiner's own data is left exactly as it was")
    test.assertEqual("Iron Vanguard", into.merged["Iron Vanguard-Area52"].guild)
end)

test.test("fellowship merge: merging twice changes nothing", function()
    local addon = load()
    local into, from = fellowship(), joiner()
    addon.FellowshipMerge.Merge(into, from, OPTIONS)
    local once = serialize(into)

    test.assertEqual(nil, addon.FellowshipMerge.Merge(into, from, OPTIONS))
    test.assertEqual(once, serialize(into))
end)

test.test("fellowship merge: a guild with data of its own that links is folded in, and its data kept", function()
    local addon = load()
    local Links = addon.FellowshipLinks
    local ours, theirs = fellowship(), joiner()
    ours.cards.fellowship = {}
    local cards = addon.CardStore.Create(ours.cards)
    cards:Merge(Links.ListCard("Knights of Camelot", "Iron Vanguard", true, "toolbox-area52", 110))
    cards:Merge(Links.ListCard("Iron Vanguard", "Knights of Camelot", true, "forge-area52", 120))
    local database = { schemaVersion = 1, guilds = {
        ["Knights of Camelot-Area52"] = ours,
        ["Iron Vanguard-Area52"] = theirs,
    } }
    -- What it holds (loading it fills in its empty lists, as for any
    -- guild).
    local function data(partition)
        return serialize({ partition.characters, partition.players, partition.cards, partition.guildLog,
            partition.recruitConfig, partition.slowModeConfig, partition.friends, partition.perGuild })
    end
    local before = data(theirs)

    local hall = addon.FellowshipStore.Create(database):Partition({ name = "Iron Vanguard", realm = "Area 52" })

    test.assertEqual("Knights of Camelot-Area52", hall.key, "Knights published first")
    test.assertEqual("Knights of Camelot-Area52", database.sharedWith["Iron Vanguard-Area52"])
    test.assertEqual("Iron Vanguard", hall:GuildOf("forge-area52"))
    test.assertEqual("Join the Hall", hall:GetRecruitConfig().ad, "its recruiting, under its guild")
    test.assertEqual(before, data(database.guilds["Iron Vanguard-Area52"]), "kept as it was")

    -- The next session, from either guild, finds the one partition.
    local again = addon.FellowshipStore.Create(database)
    test.assertEqual("Knights of Camelot-Area52", again:Partition({ name = "Iron Vanguard", realm = "Area 52" }).key)
    test.assertEqual("Knights of Camelot-Area52", again:Partition({ name = "Knights of Camelot", realm = "Area 52" }).key)
    test.assertEqual(3, database.guilds["Knights of Camelot-Area52"].merged["Iron Vanguard-Area52"].characters,
        "merged once")
end)

test.test("fellowship merge: three linked guilds with data of their own fold into the earliest, once", function()
    local addon = load()
    local Links = addon.FellowshipLinks
    local A, B, C = "Knights of Camelot", "Iron Vanguard", "Silver Hand"
    local function partition(origin, character)
        return {
            characters = { [character] = { player = 1, name = character, rank = 1 } },
            players = { [1] = { main = character } },
            nextPlayerId = 2,
            cards = { origin = { guild = held(character, origin, character) } },
        }
    end
    local a, b, c = partition(200, "toolbox-area52"), partition(300, "forge-area52"), partition(100, "silver-area52")
    a.cards.fellowship = {}
    local cards = addon.CardStore.Create(a.cards)
    cards:Merge(Links.ListCard(A, B, true, "toolbox-area52", 110))
    cards:Merge(Links.ListCard(B, A, true, "forge-area52", 120))
    cards:Merge(Links.ListCard(A, C, true, "toolbox-area52", 130))
    cards:Merge(Links.ListCard(C, A, true, "silver-area52", 140))
    local database = { schemaVersion = 1, guilds = {
        [A .. "-Area52"] = a, [B .. "-Area52"] = b, [C .. "-Area52"] = c,
    } }

    local used = addon.FellowshipStore.Create(database):Partition({ name = A, realm = "Area 52" })

    test.assertEqual(C .. "-Area52", used.key, "Silver Hand published first")
    local merged = database.guilds[C .. "-Area52"].merged
    test.assertTrue(merged[A .. "-Area52"] ~= nil)
    test.assertTrue(merged[B .. "-Area52"] ~= nil)
    test.assertEqual(3, (function()
        local count = 0
        used:EachCharacter(function()
            count = count + 1
        end)
        return count
    end)())

    -- Next session, from each guild: the same partition, and nothing folds
    -- into itself.
    local again = addon.FellowshipStore.Create(database)
    local guild
    for _, guild in ipairs({ A, B, C }) do
        test.assertEqual(C .. "-Area52", again:Partition({ name = guild, realm = "Area 52" }).key)
    end
    test.assertEqual(nil, merged[C .. "-Area52"], "never its own merge source")
    test.assertEqual(nil, database.guilds[C .. "-Area52"].perGuild[C])
end)

test.test("fellowship split: a party the archive holds takes the shared copy's later members", function()
    local Merge = load().FellowshipMerge
    local shared = fellowship()
    shared.characters["forge-area52"] = { player = 3, name = "Forge-Area52", guild = "Iron Vanguard" }
    shared.groupHistory = {
        { at = 100, characters = { "forge-area52", "toolbox-area52" }, dungeon = "Deadmines" },
        { at = 300, characters = { "forge-area52" } },
        { at = 400, characters = { "wrench-area52" } },
    }
    local archive = { groupHistory = { { at = 100, characters = { "forge-area52" } } } }

    Merge.Split(shared, archive, { guild = "Iron Vanguard", fromKey = "Iron Vanguard-Area52", slots = 5 })
    test.assertEqual(2, #archive.groupHistory, "only its own parties")
    test.assertEqual(2, #archive.groupHistory[1].characters, "the archived party took its later members")
    test.assertEqual("Deadmines", archive.groupHistory[1].dungeon)
    test.assertEqual(300, archive.groupHistory[2].at)
end)

test.test("fellowship split: a party both copies hold keeps the members and dungeon of each", function()
    local Merge = load().FellowshipMerge
    local shared = fellowship()
    shared.characters["forge-area52"] = { player = 3, name = "Forge-Area52", guild = "Iron Vanguard" }
    shared.groupHistory = { { at = 100, characters = { "forge-area52", "toolbox-area52" } } }
    local archive = { groupHistory = { { at = 100, characters = { "forge-area52", "wrench-area52" },
        dungeon = "Deadmines" } } }

    Merge.Split(shared, archive, { guild = "Iron Vanguard", fromKey = "Iron Vanguard-Area52", slots = 5 })
    test.assertEqual("forge-area52,toolbox-area52,wrench-area52",
        table.concat(archive.groupHistory[1].characters, ","))
    test.assertEqual("Deadmines", archive.groupHistory[1].dungeon, "the archive's dungeon stays")
end)

test.test("fellowship split: a guild that split off still brings its own settings back through another winner",
    function()
    local Merge = load().FellowshipMerge
    local shared = fellowship()
    shared.perGuild = { ["Iron Vanguard"] = { recruitStats = { total = 2 } } }
    local archive = {}
    Merge.Split(shared, archive, { guild = "Iron Vanguard", fromKey = OPTIONS.fromKey, slots = 5 })
    archive.recruitStats.total = 3

    -- The partition it left folds into an older one, then it links there.
    local older = { characters = {}, players = {} }
    Merge.Merge(older, shared, { fromKey = "Knights of Camelot-Area52", fromOwner = "Knights of Camelot",
        intoOwner = "Ashen Hand" })
    test.assertEqual(2, older.perGuild["Iron Vanguard"].recruitStats.total, "the kept copy came along")
    archive.characters, archive.players = {}, {}
    Merge.Merge(older, archive, { fromKey = OPTIONS.fromKey, fromOwner = "Iron Vanguard", intoOwner = "Ashen Hand" })
    test.assertEqual(3, older.perGuild["Iron Vanguard"].recruitStats.total, "its newer total")
end)

test.test("fellowship split: an older shared party one of its characters joined later comes back, in time order",
    function()
    local Merge = load().FellowshipMerge
    local shared = fellowship()
    shared.characters["forge-area52"] = { player = 3, name = "Forge-Area52", guild = "Iron Vanguard" }
    shared.groupHistory = { { at = 100, characters = { "forge-area52", "toolbox-area52" } } }
    local archive = { groupHistory = { { at = 200, characters = { "forge-area52" } } } }

    Merge.Split(shared, archive, { guild = "Iron Vanguard", fromKey = "Iron Vanguard-Area52", slots = 5 })
    test.assertEqual(2, #archive.groupHistory)
    test.assertEqual(100, archive.groupHistory[1].at)
    test.assertEqual(200, archive.groupHistory[2].at)
end)

test.test("fellowship split: its characters' membership dates come back, the newer of each kind", function()
    local addon = test.newAddon("Core/CardStore.lua", "Core/FellowshipLinks.lua", "Core/FellowshipStore.lua",
        "Core/FellowshipMerge.lua", "Core/MembershipDates.lua")
    local shared = fellowship()
    shared.characters["forge-area52"] = { player = 3, name = "Forge-Area52", guild = "Iron Vanguard" }
    shared.characters["anvil-area52"] = { player = 4, name = "Anvil-Area52", guild = "Iron Vanguard" }
    shared.membershipDates = { characters = {
        ["forge-area52"] = { addonSeen = { time = 500 } },
        ["anvil-area52"] = { addonSeen = { time = 400 } },
        ["toolbox-area52"] = { addonSeen = { time = 400 } },
    } }
    local archive = { membershipDates = { characters = { ["forge-area52"] = { addonSeen = { time = 300 } } } } }

    addon.FellowshipMerge.Split(shared, archive, { guild = "Iron Vanguard", fromKey = "Iron Vanguard-Area52",
        slots = 5 })
    local dates = archive.membershipDates.characters
    test.assertEqual(500, dates["forge-area52"].addonSeen.time, "the newer date")
    test.assertEqual(400, dates["anvil-area52"].addonSeen.time, "one it didn't have")
    test.assertEqual(nil, dates["toolbox-area52"], "not another guild's")
end)

test.test("fellowship merge: a guild's kept settings give way to its newer ones arriving from another partition",
    function()
    local Merge = load().FellowshipMerge
    local older = fellowship()
    older.perGuild = { ["Iron Vanguard"] = { recruitStats = { total = 2 } } }
    older.splitOff = { ["Iron Vanguard"] = true }
    local joiner = { characters = {}, players = {}, perGuild = { ["Iron Vanguard"] = { recruitStats = { total = 3 } } } }

    Merge.Merge(older, joiner, { fromKey = "Ashen Hand-Area52", fromOwner = "Ashen Hand",
        intoOwner = "Knights of Camelot" })
    test.assertEqual(3, older.perGuild["Iron Vanguard"].recruitStats.total)
    test.assertEqual(nil, older.splitOff["Iron Vanguard"], "now current")
end)

test.test("fellowship split: a character's last-heard time takes the later, beside its dates", function()
    local addon = test.newAddon("Core/CardStore.lua", "Core/FellowshipLinks.lua", "Core/FellowshipStore.lua",
        "Core/FellowshipMerge.lua", "Core/MembershipDates.lua")
    local shared = fellowship()
    shared.characters["forge-area52"] = { player = 3, name = "Forge-Area52", guild = "Iron Vanguard" }
    shared.membershipDates = { characters = { ["forge-area52"] = { heard = 900, left = 950 } } }
    local archive = { membershipDates = { characters = { ["forge-area52"] = { heard = 300 } } } }

    addon.FellowshipMerge.Split(shared, archive, { guild = "Iron Vanguard", fromKey = "Iron Vanguard-Area52",
        slots = 5 })
    test.assertEqual(900, archive.membershipDates.characters["forge-area52"].heard)
    test.assertEqual(950, archive.membershipDates.characters["forge-area52"].left, "where it had none")
end)

test.test("fellowship merge: the earliest tracking mark is kept", function()
    local Merge = load().FellowshipMerge
    local into = fellowship()
    local joiner = { characters = {}, players = {}, membershipDates = { characters = {}, tracking = { time = 50 } } }
    Merge.Merge(into, joiner, OPTIONS)
    test.assertEqual(50, into.membershipDates.tracking.time, "taken where there was none")

    into = fellowship()
    into.membershipDates = { characters = {}, tracking = { time = 40 } }
    Merge.Merge(into, joiner, OPTIONS)
    test.assertEqual(40, into.membershipDates.tracking.time, "the earlier stays")
end)

test.test("fellowship merge: a split mark stays with the older copy, never on current settings", function()
    local Merge = load().FellowshipMerge
    local current = fellowship()
    current.perGuild = { ["Iron Vanguard"] = { recruitStats = { total = 3 } } }
    local left = { characters = {}, players = {}, perGuild = { ["Iron Vanguard"] = { recruitStats = { total = 2 } } },
        splitOff = { ["Iron Vanguard"] = true } }

    Merge.Merge(current, left, { fromKey = "Ashen Hand-Area52", fromOwner = "Ashen Hand",
        intoOwner = "Knights of Camelot" })
    test.assertEqual(3, current.perGuild["Iron Vanguard"].recruitStats.total)
    test.assertEqual(nil, (current.splitOff or {})["Iron Vanguard"], "its current copy isn't marked")

    local empty = fellowship()
    Merge.Merge(empty, left, { fromKey = "Ashen Hand-Area52", fromOwner = "Ashen Hand",
        intoOwner = "Knights of Camelot" })
    test.assertTrue(empty.splitOff["Iron Vanguard"], "the older copy it took is marked")
end)

test.test("fellowship split: a guild that relinks brings its newer per-guild settings back", function()
    local Merge = load().FellowshipMerge
    local shared = fellowship()
    shared.perGuild = { ["Iron Vanguard"] = { recruitStats = { total = 2 } } }
    shared.merged = { [OPTIONS.fromKey] = { at = 1 } }
    local archive = {}
    Merge.Split(shared, archive, { guild = "Iron Vanguard", fromKey = OPTIONS.fromKey, slots = 5 })
    test.assertEqual(2, archive.recruitStats.total)

    -- Standalone, it records more; then links again.
    archive.recruitStats.total = 3
    archive.characters, archive.players = {}, {}
    test.assertTrue(Merge.Merge(shared, archive, OPTIONS) ~= nil, "merged again after the split")
    test.assertEqual(3, shared.perGuild["Iron Vanguard"].recruitStats.total, "its newer total, not the kept one")
end)

