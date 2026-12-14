local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")

local GUILD = { name = "Knights of Camelot", realm = "Area 52" }
local OTHER_GUILD = { name = "Knights of Camelot", realm = "Stormrage" }

local function newStore(database)
    local addon = test.newAddon("Core/FellowshipStore.lua")
    return addon.FellowshipStore.Create(database), addon
end

-- The root the foundation (PRD #2) writes on a fresh install.
local function foundationRoot()
    return { schemaVersion = 1, guilds = {} }
end

local MEMBER = { name = "Toolbox-Area52", classToken = "WARRIOR", level = 80, rankIndex = 1,
    online = true, zone = "Dornogal",
    rankName = "Officer", lastOnline = { 0, 0, 1, 0 } }

test.test("store migrates the foundation's root by creating a partition on first use", function()
    local database = foundationRoot()
    local store = newStore(database)

    local partition = store:Partition(GUILD)

    test.assertTrue(partition ~= nil)
    test.assertEqual(1, database.schemaVersion)
    test.assertEqual("table", type(database.guilds["Knights of Camelot-Area52"]))
    test.assertFalse(partition:HasBeenScanned())
end)

test.test("partitions are per guild name plus realm", function()
    local database = foundationRoot()
    local store = newStore(database)

    store:Partition(GUILD):RecordCharacter("toolbox-area52", MEMBER)
    store:Partition(OTHER_GUILD):RecordCharacter("hammer-stormrage", MEMBER)

    test.assertTrue(database.guilds["Knights of Camelot-Area52"].characters["toolbox-area52"] ~= nil)
    test.assertEqual(nil, database.guilds["Knights of Camelot-Area52"].characters["hammer-stormrage"])
    test.assertTrue(database.guilds["Knights of Camelot-Stormrage"].characters["hammer-stormrage"] ~= nil)
end)

test.test("a character with no relationships becomes the main of its own player", function()
    local store = newStore(foundationRoot())
    local partition = store:Partition(GUILD)

    local first = partition:RecordCharacter("toolbox-area52", MEMBER)
    local second = partition:RecordCharacter("hammer-area52", MEMBER)

    test.assertTrue(first.player ~= second.player)
    test.assertEqual("toolbox-area52", partition:GetPlayer(first.player).main)
    test.assertEqual("hammer-area52", partition:GetPlayer(second.player).main)
    test.assertEqual("roster", first.source)
end)

test.test("only lasting facts are persisted for a character", function()
    local store = newStore(foundationRoot())
    local character = store:Partition(GUILD):RecordCharacter("toolbox-area52", MEMBER)

    local allowed = { class = true, level = true, name = true, note = true, player = true, rank = true,
        source = true }
    local field
    for field in pairs(character) do
        test.assertTrue(allowed[field], "unexpected persisted field " .. tostring(field))
    end
    -- The name is kept exactly as the roster spells it.
    test.assertEqual("Toolbox-Area52", character.name)
    test.assertEqual("WARRIOR", character.class)
    test.assertEqual(80, character.level)
    test.assertEqual(1, character.rank)
end)

test.test("recording a character again refreshes facts without a new player", function()
    local store = newStore(foundationRoot())
    local partition = store:Partition(GUILD)
    local first = partition:RecordCharacter("toolbox-area52", MEMBER)
    local player = first.player

    local again = partition:RecordCharacter("toolbox-area52", { level = 81, classToken = "WARRIOR" })

    test.assertEqual(player, again.player)
    test.assertEqual(81, again.level)
    test.assertEqual(1, again.rank)
end)

test.test("a repeat load of a scanned partition is stable", function()
    local database = foundationRoot()
    local first = newStore(database):Partition(GUILD)
    first:RecordCharacter("toolbox-area52", MEMBER)
    first:RecordCharacter("hammer-area52", MEMBER)
    first:MarkScanned(1790000000)
    local before = fixtures.snapshot(database)

    local again = newStore(database):Partition(GUILD)

    fixtures.assertSameData(before, database)
    test.assertTrue(again:HasBeenScanned())
    test.assertEqual(1790000000, again:GetLastScan())
    -- New players keep counting up after a reload.
    local third = again:RecordCharacter("visitor-area52", MEMBER)
    test.assertEqual(3, third.player)
end)

test.test("unreadable records are quarantined intact and the rest stays usable", function()
    local database = foundationRoot()
    database.guilds["Knights of Camelot-Area52"] = {
        characters = {
            ["toolbox-area52"] = { player = 1, class = "WARRIOR" },
            ["broken-area52"] = "not a record",
            ["orphan-area52"] = { player = 9 },
            ["badlevel-area52"] = { player = 1, level = "eighty" },
            ["badname-area52"] = { player = 1, name = 42 },
        },
        players = {
            [1] = { main = "toolbox-area52" },
            [2] = { alias = "no main" },
        },
        nextPlayerId = 3,
        futureField = { kept = true },
    }

    local partition = newStore(database):Partition(GUILD)
    local data = database.guilds["Knights of Camelot-Area52"]

    test.assertTrue(partition ~= nil)
    test.assertTrue(partition:GetCharacter("toolbox-area52") ~= nil)
    test.assertEqual(nil, partition:GetCharacter("broken-area52"))
    test.assertEqual(nil, partition:GetPlayer(2))
    test.assertEqual(5, #data.quarantine)
    test.assertTrue(data.futureField.kept)
    local quarantined = {}
    local index
    for index = 1, #data.quarantine do
        quarantined[data.quarantine[index].key] = data.quarantine[index]
    end
    test.assertEqual("not a record", quarantined["broken-area52"].record)
    test.assertEqual("character's player is missing", quarantined["orphan-area52"].reason)
    test.assertEqual("eighty", quarantined["badlevel-area52"].record.level)
    test.assertEqual("character name is invalid", quarantined["badname-area52"].reason)
    test.assertEqual("no main", quarantined[2].record.alias)
end)

test.test("a partition of the wrong shape is left unchanged and reported", function()
    local CORRUPT = {
        { name = "not a table", value = "oops" },
        { name = "characters not a table", value = { characters = "oops" } },
        { name = "invalid next player id", value = { nextPlayerId = -1 } },
    }
    local index
    for index = 1, #CORRUPT do
        local database = foundationRoot()
        database.guilds["Knights of Camelot-Area52"] = CORRUPT[index].value
        local before = fixtures.snapshot(database)

        local partition, reason = newStore(database):Partition(GUILD)

        test.assertEqual(nil, partition, CORRUPT[index].name)
        test.assertContains(reason, "left unchanged")
        fixtures.assertSameData(before, database)
    end
end)

-- Note conflicts are retired: a list an earlier build saved is deleted when
-- the guild's data loads, and nothing else changes.
test.test("loading deletes the saved note-conflict list once and leaves the rest untouched", function()
    local database = foundationRoot()
    database.guilds["Knights of Camelot-Area52"] = {
        characters = {
            ["toolbox-area52"] = { player = 1, name = "Toolbox-Area52", note = "0badf00d" },
            ["hammer-area52"] = { player = 1, name = "Hammer-Area52", note = "12345678", source = "manual",
                rejected = { main = "12345678" } },
        },
        players = { [1] = { main = "toolbox-area52", alias = "TheTool", aliasSource = "manual" } },
        nextPlayerId = 2,
        notesWin = true,
        conflicts = {
            { character = "hammer-area52", kind = "main", fingerprint = "12345678",
                suggestion = { main = "toolbox-area52" } },
            { character = "toolbox-area52", kind = "alias", fingerprint = "0badf00d",
                suggestion = { alias = "Tooly" } },
        },
        suggestions = {},
        quarantine = {},
        cards = { origin = { kept = true } },
        futureField = { kept = true },
    }
    local expected = fixtures.snapshot(database)
    expected.guilds["Knights of Camelot-Area52"].conflicts = nil

    local partition = newStore(database):Partition(GUILD)

    test.assertTrue(partition ~= nil)
    fixtures.assertSameData(expected, database)

    -- Loaded again, there's nothing left to delete and nothing else moves.
    newStore(database):Partition(GUILD)
    fixtures.assertSameData(expected, database)
end)

test.test("the store reports unavailable saved data and guild identity", function()
    local partition, reason = newStore(nil):Partition(GUILD)
    test.assertEqual(nil, partition)
    test.assertContains(reason, "saved data is unavailable")

    partition, reason = newStore(foundationRoot()):Partition({ name = "No realm" })
    test.assertEqual(nil, partition)
    test.assertContains(reason, "guild identity is unavailable")
end)

test.test("the player panel's position is saved account-wide and an unusable value is kept", function()
    local database = foundationRoot()
    local store = newStore(database)

    test.assertEqual(nil, store:GetPlayerPanelPosition())
    test.assertTrue(store:SetPlayerPanelPosition({ point = "TOPLEFT", relativePoint = "BOTTOMLEFT", x = 900,
        y = 700, extra = "dropped" }))
    local position = newStore(database):GetPlayerPanelPosition()
    test.assertEqual("TOPLEFT", position.point)
    test.assertEqual("BOTTOMLEFT", position.relativePoint)
    test.assertEqual(900, position.x)
    test.assertEqual(700, position.y)
    test.assertEqual(nil, position.extra)

    database.playerPanel = { point = "TOPLEFT", relativePoint = "BOTTOMLEFT", x = "far", y = 700 }
    test.assertEqual(nil, store:GetPlayerPanelPosition(), "a field of the wrong type")

    database.playerPanel = "corrupt"
    test.assertEqual(nil, store:GetPlayerPanelPosition())
    test.assertFalse(store:SetPlayerPanelPosition({ point = "CENTER", relativePoint = "CENTER", x = 0, y = 0 }))
    test.assertEqual("corrupt", database.playerPanel)
end)

test.test("chat tags are on by default and the choice is saved account-wide", function()
    local database = foundationRoot()
    local store = newStore(database)

    test.assertTrue(store:ChatTagsEnabled())
    test.assertTrue(store:SetChatTagsEnabled(false))
    test.assertFalse(store:ChatTagsEnabled())
    test.assertEqual(false, database.chatTags)

    -- Another session (or character) reading the same saved data.
    test.assertFalse(newStore(database):ChatTagsEnabled())
    test.assertTrue(store:SetChatTagsEnabled(true))
    test.assertTrue(newStore(database):ChatTagsEnabled())
end)

test.test("an unusable chat tags value is left alone and counts as on", function()
    local database = foundationRoot()
    database.chatTags = "corrupt"
    local store = newStore(database)

    test.assertTrue(store:ChatTagsEnabled())
    test.assertFalse(store:SetChatTagsEnabled(false))
    test.assertEqual("corrupt", database.chatTags)
    test.assertFalse(store:SetChatTagsEnabled("off"))
end)

-- Guild sync stamps (schema 2) ------------------------------------------------

test.test("an unstamped main link is the oldest possible and stamps are kept", function()
    local database = foundationRoot()
    local partition = newStore(database):Partition(GUILD)
    partition:RecordCharacter("hammer-area52", MEMBER)

    local at, by = partition:GetMainStamp("hammer-area52")
    test.assertEqual(0, at)
    test.assertEqual(nil, by)

    test.assertTrue(partition:SetMainStamp("hammer-area52", 1790000000, "toolbox-area52"))
    at, by = partition:GetMainStamp("hammer-area52")
    test.assertEqual(1790000000, at)
    test.assertEqual("toolbox-area52", by)
    test.assertEqual(1790000000, database.guilds["Knights of Camelot-Area52"].characters["hammer-area52"].mainAt)

    test.assertFalse(partition:SetMainStamp("hammer-area52", 1.5, "toolbox-area52"))
    test.assertFalse(partition:SetMainStamp("hammer-area52", 1790000001, ""))
    test.assertFalse(partition:SetMainStamp("nobody-area52", 1790000001, "toolbox-area52"))
    test.assertEqual(nil, partition:GetMainStamp("nobody-area52"))
end)

test.test("a stored stamp of the wrong type quarantines its character intact", function()
    local database = foundationRoot()
    database.guilds["Knights of Camelot-Area52"] = {
        characters = {
            ["hammer-area52"] = { player = 1, mainAt = "yesterday" },
            ["wrench-area52"] = { player = 2, mainAt = 1790000000, mainBy = 7 },
            ["toolbox-area52"] = { player = 3, mainAt = 1790000000, mainBy = "toolbox-area52", source = "sync" },
        },
        players = {
            [1] = { main = "hammer-area52" },
            [2] = { main = "wrench-area52" },
            [3] = { main = "toolbox-area52" },
        },
    }

    local partition = newStore(database):Partition(GUILD)

    test.assertEqual(nil, partition:GetCharacter("hammer-area52"))
    test.assertEqual(nil, partition:GetCharacter("wrench-area52"))
    test.assertEqual("sync", partition:GetCharacter("toolbox-area52").source)
    local quarantined = database.guilds["Knights of Camelot-Area52"].quarantine
    test.assertEqual(2, #quarantined)
end)

test.test("an unstamped alias is the oldest possible and stamps are kept with the player", function()
    local database = foundationRoot()
    local partition = newStore(database):Partition(GUILD)
    partition:RecordCharacter("hammer-area52", MEMBER)
    local playerId = partition:GetCharacter("hammer-area52").player

    local at, by = partition:GetAliasStamp("hammer-area52")
    test.assertEqual(0, at)
    test.assertEqual(nil, by)

    test.assertTrue(partition:SetAliasStamp("hammer-area52", 1790000000, "toolbox-area52"))
    at, by = partition:GetAliasStamp("hammer-area52")
    test.assertEqual(1790000000, at)
    test.assertEqual("toolbox-area52", by)
    test.assertEqual(1790000000, database.guilds["Knights of Camelot-Area52"].players[playerId].aliasAt)

    test.assertFalse(partition:SetAliasStamp("hammer-area52", 1.5, "toolbox-area52"))
    test.assertFalse(partition:SetAliasStamp("hammer-area52", 1790000001, ""))
    test.assertFalse(partition:SetAliasStamp("nobody-area52", 1790000001, "toolbox-area52"))
    test.assertEqual(nil, partition:GetAliasStamp("nobody-area52"))
end)

test.test("a stored alias stamp of the wrong type quarantines its player intact", function()
    local database = foundationRoot()
    database.guilds["Knights of Camelot-Area52"] = {
        characters = {
            ["hammer-area52"] = { player = 1 },
            ["wrench-area52"] = { player = 2 },
            ["toolbox-area52"] = { player = 3 },
        },
        players = {
            [1] = { main = "hammer-area52", alias = "Hammer", aliasAt = "yesterday" },
            [2] = { main = "wrench-area52", alias = "Wrench", aliasAt = 1790000000, aliasBy = 7 },
            [3] = { main = "toolbox-area52", alias = "Tools", aliasAt = 1790000000, aliasBy = "toolbox-area52" },
        },
    }

    local partition = newStore(database):Partition(GUILD)

    test.assertEqual(nil, partition:GetPlayer(1))
    test.assertEqual(nil, partition:GetPlayer(2))
    test.assertEqual("Tools", partition:GetPlayer(3).alias)
    local quarantined = database.guilds["Knights of Camelot-Area52"].quarantine
    local players = 0
    local index
    for index = 1, #quarantined do
        if quarantined[index].collection == "players" then
            players = players + 1
        end
    end
    test.assertEqual(2, players)
end)

test.test("an earlier version's don't sync flag loads as it was, and an unusable one quarantines the player", function()
    local database = foundationRoot()
    database.guilds["Knights of Camelot-Area52"] = {
        characters = {
            ["hammer-area52"] = { player = 1 },
            ["toolbox-area52"] = { player = 2 },
        },
        players = {
            [1] = { main = "hammer-area52", noSync = "yes" },
            [2] = { main = "toolbox-area52", noSync = true },
        },
    }

    local partition = newStore(database):Partition(GUILD)

    test.assertEqual(nil, partition:GetPlayer(1))
    test.assertEqual(true, partition:GetPlayer(2).noSync, "kept, unused")
end)

test.test("guild recruit: the ad is account-wide and the opt-in is kept per character", function()
    local database = foundationRoot()
    local store = newStore(database)

    test.assertEqual("", store:RecruitAd())
    test.assertFalse(store:RecruitOptedIn("Toolbox-Area52"))
    test.assertTrue(store:SetRecruitAd("Join us!"))
    test.assertFalse(store:SetRecruitAd(string.rep("x", 256)))
    test.assertTrue(store:SetRecruitOptIn("Toolbox-Area52", true))

    local reloaded = newStore(database)
    test.assertEqual("Join us!", reloaded:RecruitAd())
    test.assertTrue(reloaded:RecruitOptedIn("Toolbox-Area52"))
    test.assertFalse(reloaded:RecruitOptedIn("Hammer-Area52"))
end)

test.test("guild mail: the draft is saved account-wide and read back", function()
    local database = foundationRoot()
    local store = newStore(database)

    test.assertEqual(nil, store:GuildMailDraft())
    test.assertTrue(store:SetGuildMailDraft({
        subject = "Launch night", body = "Hi {name}!", ranks = { 0, 2 },
        mode = "recent", skipDiscord = true, activeOnly = false,
    }))

    local draft = newStore(database):GuildMailDraft()
    test.assertEqual("Launch night", draft.subject)
    test.assertEqual("Hi {name}!", draft.body)
    test.assertEqual("0,2", table.concat(draft.ranks, ","))
    test.assertEqual("recent", draft.mode)
    test.assertTrue(draft.skipDiscord)
    test.assertFalse(draft.activeOnly)
end)

test.test("guild mail: unusable saved draft fields are dropped", function()
    local database = foundationRoot()
    database.guildMail = { subject = 5, body = "Hi", ranks = { 1, "x", 2.5, 3 }, mode = {}, skipDiscord = "yes" }

    local draft = newStore(database):GuildMailDraft()

    test.assertEqual(nil, draft.subject)
    test.assertEqual("Hi", draft.body)
    test.assertEqual("1,3", table.concat(draft.ranks, ","))
    test.assertEqual(nil, draft.mode)
    test.assertEqual(nil, draft.skipDiscord)
end)

test.test("guild mail: an unusable saved draft is left alone", function()
    local database = foundationRoot()
    database.guildMail = "broken"
    local store = newStore(database)

    test.assertEqual(nil, store:GuildMailDraft())
    test.assertFalse(store:SetGuildMailDraft({ subject = "Hi" }))
    test.assertEqual("broken", database.guildMail)
end)

test.test("guild mail: the outbox is saved account-wide, made on first use", function()
    local database = foundationRoot()
    local store = newStore(database)

    local outbox = store:GuildMailOutbox()
    test.assertEqual(0, #outbox)
    table.insert(outbox, { subject = "Hi" })
    test.assertEqual("Hi", newStore(database):GuildMailOutbox()[1].subject)

    database.guildMailOutbox = "broken"
    test.assertEqual(nil, newStore(database):GuildMailOutbox())
    test.assertEqual("broken", database.guildMailOutbox)
end)

test.test("guild recruit: unusable saved recruit state is left alone", function()
    local database = foundationRoot()
    database.recruit = "broken"
    local store = newStore(database)

    test.assertEqual("", store:RecruitAd())
    test.assertFalse(store:SetRecruitAd("Join us!"))
    test.assertFalse(store:SetRecruitOptIn("Toolbox-Area52", true))
    test.assertEqual("broken", database.recruit)
end)

test.test("guild recruit: ad times are kept per guild", function()
    local database = foundationRoot()
    local store = newStore(database)

    store:Partition(GUILD):GetRecruitLedger()["general:map:2339"] = 1790000000

    test.assertEqual(1790000000, newStore(database):Partition(GUILD):GetRecruitLedger()["general:map:2339"])
    test.assertEqual(nil, next(newStore(database):Partition(OTHER_GUILD):GetRecruitLedger()))
end)

test.test("guild recruit: the opt-in is undecided, true or false, and resetting one character leaves the rest", function()
    local database = foundationRoot()
    local store = newStore(database)

    test.assertEqual(nil, store:RecruitOptIn("Toolbox-Area52"))
    test.assertTrue(store:SetRecruitOptIn("Toolbox-Area52", false))
    test.assertTrue(store:SetRecruitOptIn("Hammer-Area52", true))
    test.assertFalse(store:RecruitOptIn("Toolbox-Area52"))
    test.assertFalse(store:RecruitOptedIn("Toolbox-Area52"))
    test.assertTrue(store:RecruitOptedIn("Hammer-Area52"))

    test.assertTrue(store:SetRecruitOptIn("Toolbox-Area52", nil))
    test.assertEqual(nil, store:RecruitOptIn("Toolbox-Area52"))
    test.assertEqual(nil, database.recruit.optIn["Toolbox-Area52"])
    test.assertTrue(store:RecruitOptIn("Hammer-Area52"))
    test.assertFalse(store:SetRecruitOptIn("Toolbox-Area52", "yes"))

    database.recruit.optIn["Toolbox-Area52"] = "maybe"
    test.assertEqual(nil, store:RecruitOptIn("Toolbox-Area52"))
end)

test.test("guild recruit: posting the officer ad is on by default and saved account-wide", function()
    local database = foundationRoot()
    local store = newStore(database)

    test.assertTrue(store:RecruitUseOfficerAd())
    test.assertTrue(store:SetRecruitUseOfficerAd(false))
    test.assertFalse(newStore(database):RecruitUseOfficerAd())
    test.assertFalse(store:SetRecruitUseOfficerAd("no"))
end)

test.test("guild recruit: posting the user's own ad is on by default and saved account-wide", function()
    local database = foundationRoot()
    local store = newStore(database)

    test.assertTrue(store:RecruitUseOwnAd())
    test.assertTrue(store:SetRecruitUseOwnAd(false))
    test.assertFalse(newStore(database):RecruitUseOwnAd())
    test.assertTrue(store:SetRecruitUseOwnAd(true))
    test.assertTrue(newStore(database):RecruitUseOwnAd())
    test.assertFalse(store:SetRecruitUseOwnAd("no"))
    -- An unusable saved value counts as on.
    database.recruit.useOwnAd = "maybe"
    test.assertTrue(newStore(database):RecruitUseOwnAd())
end)

test.test("guild recruit: the user's own timers default to 60 minutes and save account-wide", function()
    local database = foundationRoot()
    local store = newStore(database)

    test.assertEqual(60, store:RecruitMyGap("general"))
    test.assertEqual(60, store:RecruitMyGap("trade"))
    test.assertTrue(store:SetRecruitMyGap("trade", 25))
    test.assertEqual(25, newStore(database):RecruitMyGap("trade"))
    test.assertEqual(60, newStore(database):RecruitMyGap("general"))

    test.assertFalse(store:SetRecruitMyGap("trade", 4))
    test.assertFalse(store:SetRecruitMyGap("trade", 241))
    test.assertFalse(store:SetRecruitMyGap("elsewhere", 30))
    database.recruit.myGeneralGapMinutes = "often"
    test.assertEqual(60, store:RecruitMyGap("general"))
end)

test.test("a partition looks up its players by alias, ignoring case", function()
    local store = newStore(foundationRoot())
    local partition = store:Partition(GUILD)
    partition:RecordCharacter("toolbox-area52", MEMBER)
    partition:RecordCharacter("hammer-area52", MEMBER)
    partition:RecordCharacter("wrench-area52", MEMBER)
    local tool = partition:GetCharacter("toolbox-area52").player
    local hammer = partition:GetCharacter("hammer-area52").player
    partition:SetAlias(tool, "Tool", "manual")
    partition:SetAlias(hammer, "TOOL", "note")
    partition:SetAlias(partition:GetCharacter("wrench-area52").player, "The Tool", "manual")

    local found = partition:PlayersWithAlias("tool")

    test.assertEqual(2, #found)
    test.assertEqual(math.min(tool, hammer), found[1])
    test.assertEqual(math.max(tool, hammer), found[2])
    test.assertEqual(0, #partition:PlayersWithAlias("Nobody"))
    test.assertEqual(0, #partition:PlayersWithAlias(nil))
end)

test.test("an ignored out-of-date note is kept on the character across reloads", function()
    local database = foundationRoot()
    local partition = newStore(database):Partition(GUILD)
    partition:RecordCharacter("hammer-area52", MEMBER)

    test.assertEqual(nil, partition:GetIgnoredNote("hammer-area52"))
    test.assertTrue(partition:IgnoreNote("hammer-area52", "0badf00d", ">Tinker Healer"))
    test.assertFalse(partition:IgnoreNote("nobody-area52", "0badf00d", ">Tinker"))
    test.assertFalse(partition:IgnoreNote("hammer-area52", "", ">Tinker"))

    local reloaded = newStore(database):Partition(GUILD)
    local note, suggested = reloaded:GetIgnoredNote("hammer-area52")
    test.assertEqual("0badf00d", note)
    test.assertEqual(">Tinker Healer", suggested)
    test.assertEqual(0, #(database.guilds["Knights of Camelot-Area52"].quarantine or {}))
end)

test.test("an unreadable ignored note quarantines its character intact", function()
    local database = foundationRoot()
    database.guilds["Knights of Camelot-Area52"] = {
        characters = {
            ["hammer-area52"] = { player = 1, noteIgnored = { note = "0badf00d" } },
            ["toolbox-area52"] = { player = 2, noteIgnored = { note = "0badf00d", suggested = "" } },
        },
        players = {
            [1] = { main = "hammer-area52" },
            [2] = { main = "toolbox-area52" },
        },
    }

    local partition = newStore(database):Partition(GUILD)

    test.assertEqual(nil, partition:GetCharacter("hammer-area52"))
    test.assertEqual("0badf00d", partition:GetIgnoredNote("toolbox-area52"))
    local quarantined = database.guilds["Knights of Camelot-Area52"].quarantine
    test.assertEqual("character ignored note is invalid", quarantined[1].reason)
end)

-- The Friend slots ----------------------------------------------------------------

-- A partition holding characters `keys`, each its own player, and the data
-- behind it.
local function withCharacters(keys)
    local database = foundationRoot()
    local store = newStore(database)
    local partition = store:Partition(GUILD)
    local index
    for index = 1, #keys do
        partition:RecordCharacter(keys[index], { name = keys[index], classToken = "WARRIOR", level = 60 })
    end
    return partition, database.guilds["Knights of Camelot-Area52"]
end

test.test("friend slots: add, remove and replace work by player", function()
    local partition = withCharacters({ "anvil", "bolt", "cog" })
    test.assertEqual(0, #partition:GetFriends())

    test.assertTrue(partition:AddFriend("anvil"))
    test.assertTrue(partition:AddFriend("bolt"))
    test.assertEqual("anvil", partition:GetFriends()[1])
    test.assertEqual("bolt", partition:GetFriends()[2])

    -- Replace keeps the slot's place.
    test.assertTrue(partition:ReplaceFriend(partition:GetCharacter("anvil").player, "cog"))
    test.assertEqual("cog", partition:GetFriends()[1])
    test.assertEqual("bolt", partition:GetFriends()[2])

    test.assertTrue(partition:RemoveFriend(partition:GetCharacter("bolt").player))
    test.assertEqual(1, #partition:GetFriends())
    test.assertFalse(partition:RemoveFriend(partition:GetCharacter("bolt").player))
end)

test.test("friend slots: a 6th friend or the same player twice is refused", function()
    local partition = withCharacters({ "a1", "a2", "a3", "a4", "a5", "a6", "alt" })
    partition:JoinPlayerOf("alt", "a1", "manual")
    local index
    for index = 1, 5 do
        test.assertTrue(partition:AddFriend("a" .. index))
    end

    local added, why = partition:AddFriend("a6")
    test.assertFalse(added)
    test.assertContains(why, "5 friend slots")
    -- The alt belongs to a pinned player.
    added, why = partition:AddFriend("alt")
    test.assertFalse(added)
    test.assertContains(why, "already")
    added = partition:ReplaceFriend(partition:GetCharacter("a2").player, "alt")
    test.assertFalse(added)
    test.assertEqual(5, #partition:GetFriends())
end)

test.test("friend slots: keys follow their player, and two of one player's keys count once", function()
    local partition = withCharacters({ "anvil", "tongs", "bolt" })
    test.assertTrue(partition:AddFriend("anvil"))
    test.assertTrue(partition:AddFriend("tongs"))

    -- tongs is linked to anvil's player: both keys are kept, as one Friend.
    partition:JoinPlayerOf("tongs", "anvil", "manual")
    test.assertEqual(2, #partition:GetFriends())
    test.assertTrue(partition:AddFriend("bolt"))
    test.assertTrue(partition:RemoveFriend(partition:GetCharacter("anvil").player))
    test.assertEqual("bolt", partition:GetFriends()[1])
    test.assertEqual(1, #partition:GetFriends())
end)

test.test("friend slots: a merge frees a slot, and Friends never outnumber the slots", function()
    local partition = withCharacters({ "a1", "a2", "a3", "a4", "a5", "a6" })
    local index
    for index = 1, 5 do
        test.assertTrue(partition:AddFriend("a" .. index))
    end
    -- a2 joins a1's player: one Friend, so a slot opens; a2's pin goes.
    partition:JoinPlayerOf("a2", "a1", "manual")
    test.assertTrue(partition:AddFriend("a6"))
    local keys = partition:GetFriends()
    test.assertEqual(5, #keys)
    test.assertEqual("a1,a3,a4,a5,a6", table.concat(keys, ","))
    -- Five keys: however players are split later, at most five Friends.
    local added, why = partition:AddFriend("a2")
    test.assertFalse(added)
    test.assertContains(why, "already")
end)

test.test("friend slots: unusable saved data reads as none, and bad entries are skipped", function()
    local partition, data = withCharacters({ "anvil" })
    data.friends = "anvil"
    test.assertEqual(0, #partition:GetFriends())
    test.assertTrue(partition:AddFriend("anvil"))
    test.assertEqual(1, #partition:GetFriends())

    data.friends = { 42, "anvil", {} }
    test.assertEqual(1, #partition:GetFriends())
    test.assertEqual("anvil", partition:GetFriends()[1])
    test.assertFalse(partition:AddFriend(nil))
end)

test.test("friend slots: a pinned character who left and was purged keeps its slot", function()
    local partition = withCharacters({ "anvil", "bolt" })
    partition:AddFriend("anvil")
    partition:MarkDeparted("anvil", 1790000000)
    partition:Purge("anvil", 1790000100)

    test.assertEqual("anvil", partition:GetFriends()[1])
    -- Removed by its own key, the player it no longer has.
    test.assertTrue(partition:RemoveFriend("anvil"))
end)

test.test("counting officers as friends is off by default, saved account-wide, and an unusable value is kept", function()
    local database = foundationRoot()
    local store = newStore(database)

    test.assertFalse(store:FriendsCountOfficers())
    test.assertTrue(store:SetFriendsCountOfficers(true))
    test.assertTrue(newStore(database):FriendsCountOfficers(), "kept across a reload")
    test.assertTrue(store:SetFriendsCountOfficers(false))
    test.assertFalse(newStore(database):FriendsCountOfficers())
    test.assertFalse(store:SetFriendsCountOfficers("yes"))

    database.friendsOfficers = "corrupt"
    test.assertFalse(store:FriendsCountOfficers())
    test.assertFalse(store:SetFriendsCountOfficers(true))
    test.assertEqual("corrupt", database.friendsOfficers)
end)

test.test("the Ask to join sound is on by default, saved account-wide, and an unusable value is kept", function()
    local database = foundationRoot()
    local store = newStore(database)

    test.assertTrue(store:LfgAskSound())
    test.assertTrue(store:SetLfgAskSound(false))
    test.assertFalse(newStore(database):LfgAskSound(), "kept across a reload")
    test.assertTrue(store:SetLfgAskSound(true))
    test.assertTrue(newStore(database):LfgAskSound())

    database.lfgAskSound = "corrupt"
    test.assertTrue(store:LfgAskSound())
    test.assertFalse(store:SetLfgAskSound(false))
    test.assertEqual("corrupt", database.lfgAskSound)
end)

test.test("hidden partner guilds and Share new groups with partners are kept account-wide", function()
    local database = foundationRoot()
    local store = newStore(database)

    test.assertEqual(nil, next(store:HiddenGuilds()))
    test.assertTrue(store:SetGuildHidden("Iron Reserve", true, 500))
    test.assertEqual(500, newStore(database):HiddenGuilds()["Iron Reserve"], "kept across a reload")
    test.assertTrue(store:SetGuildHidden("Iron Reserve", false))
    test.assertEqual(nil, store:HiddenGuilds()["Iron Reserve"])
    test.assertFalse(store:SetGuildHidden("", true, 1))
    database.lfgHiddenGuilds = { Good = 5, Bad = "x" }
    test.assertEqual(5, store:HiddenGuilds().Good)
    test.assertEqual(nil, store:HiddenGuilds().Bad, "an unusable entry is skipped")

    test.assertTrue(store:LfgSharePartners())
    test.assertTrue(store:SetLfgSharePartners(false))
    test.assertFalse(newStore(database):LfgSharePartners())
end)

test.test("the nudge switches are on by default, saved account-wide, and an unusable value is kept", function()
    local database = foundationRoot()
    local store = newStore(database)

    test.assertTrue(store:LfgNudgeOpen())
    test.assertTrue(store:LfgNudgeSound())
    test.assertTrue(store:SetLfgNudgeOpen(false))
    test.assertTrue(store:SetLfgNudgeSound(false))
    test.assertFalse(newStore(database):LfgNudgeOpen(), "kept across a reload")
    test.assertFalse(newStore(database):LfgNudgeSound())

    database.lfgNudgeOpen = "corrupt"
    test.assertTrue(store:LfgNudgeOpen())
    test.assertFalse(store:SetLfgNudgeOpen(false))
    test.assertEqual("corrupt", database.lfgNudgeOpen)
end)

-- Linked guilds ----------------------------------------------------------------------

local HALL = { name = "Iron Vanguard", realm = "Area 52" }

-- A store whose Knights of Camelot partition holds `cards` (fellowship
-- cards), as an officer's add-on saved them.
local function linkedStore(cards)
    local database = foundationRoot()
    local addon = test.newAddon("Core/CardStore.lua", "Core/FellowshipLinks.lua", "Core/FellowshipStore.lua",
        "Core/FellowshipMerge.lua", "Core/GreetingLibrary.lua")
    local store = addon.FellowshipStore.Create(database)
    local partition = store:Partition(GUILD)
    partition:RecordCharacter("toolbox-area52", MEMBER)
    local held = addon.CardStore.Create(partition:GetCards())
    local list = cards(addon.FellowshipLinks)
    local index
    for index = 1, #list do
        held:Merge(list[index])
    end
    return addon.FellowshipStore.Create(database), database, addon
end

local function mutual(Links)
    return { Links.ListCard(GUILD.name, HALL.name, true, "toolbox-area52", 10),
        Links.ListCard(HALL.name, GUILD.name, true, "forge-area52", 20) }
end

test.test("a linked guild with no saved data of its own shares the Fellowship's partition", function()
    local store, database, addon = linkedStore(mutual)

    local hall = store:Partition(HALL)
    test.assertEqual("Knights of Camelot-Area52", hall.key)
    test.assertEqual(nil, database.guilds["Iron Vanguard-Area52"], "no partition of its own")
    test.assertEqual("Knights of Camelot-Area52", database.sharedWith["Iron Vanguard-Area52"])
    test.assertTrue(hall:GetCharacter("toolbox-area52") ~= nil, "the Fellowship's characters")

    -- Its characters carry their guild; ours, being the partition's own,
    -- carry nothing new.
    hall:RecordCharacter("forge-area52", { name = "Forge-Area52", level = 80 })
    test.assertEqual("Iron Vanguard", database.guilds["Knights of Camelot-Area52"].characters["forge-area52"].guild)
    test.assertEqual(nil, database.guilds["Knights of Camelot-Area52"].characters["toolbox-area52"].guild)
    test.assertEqual("Iron Vanguard", hall:GuildOf("forge-area52"))
    test.assertEqual("Knights of Camelot", hall:GuildOf("toolbox-area52"))

    -- The next session finds the same partition.
    test.assertEqual("Knights of Camelot-Area52", addon.FellowshipStore.Create(database):Partition(HALL).key)
end)

test.test("a guild only listed one way keeps its own partition; one with data of its own folds in", function()
    local store, database = linkedStore(function(Links)
        return { Links.ListCard(GUILD.name, HALL.name, true, "toolbox-area52", 10) }
    end)
    test.assertEqual("Iron Vanguard-Area52", store:Partition(HALL).key)

    -- With saved data of its own, the two fold into one (FellowshipMerge):
    -- with no official roster on either side, the lesser key's.
    store, database = linkedStore(mutual)
    database.guilds["Iron Vanguard-Area52"] = { characters = {}, players = {} }
    local hall = store:Partition(HALL)
    test.assertEqual("Iron Vanguard-Area52", hall.key)
    test.assertEqual("Knights of Camelot", hall:GuildOf("toolbox-area52"), "Knights' characters folded in")
    test.assertEqual("Iron Vanguard-Area52", database.sharedWith["Knights of Camelot-Area52"])
    test.assertTrue(database.guilds["Knights of Camelot-Area52"].characters["toolbox-area52"] ~= nil,
        "Knights' own data is kept")
end)

test.test("a guild that unlinks goes back to its own partition, with its Friends, parties and settings", function()
    local store, database, addon = linkedStore(mutual)
    local hall = store:Partition(HALL)
    hall:RecordCharacter("forge-area52", { name = "Forge-Area52", level = 80 })
    test.assertTrue(hall:AddFriend("toolbox-area52"))
    test.assertTrue(hall:AddFriend("forge-area52"))
    test.assertTrue(hall:AddGroupHistory({ at = 100, characters = { "forge-area52" } }))
    test.assertTrue(hall:AddGroupHistory({ at = 101, characters = { "toolbox-area52" } }))
    hall:GetRecruitConfig().ad = "Join the Hall"

    -- Iron Vanguard stops listing Knights of Camelot; the next session
    -- splits it off.
    addon.CardStore.Create(hall:GetCards()):Merge(addon.FellowshipLinks.ListCard(HALL.name, GUILD.name, false,
        "forge-area52", 30))
    store = addon.FellowshipStore.Create(database)
    hall = store:Partition(HALL)
    test.assertEqual("Iron Vanguard-Area52", hall.key)
    test.assertEqual(nil, database.sharedWith["Iron Vanguard-Area52"])
    test.assertEqual("forge-area52", table.concat(hall:GetFriends(), ","), "only its own guild's Friends")
    test.assertEqual(1, #hall:GetGroupHistory(), "its own parties")
    test.assertEqual("Join the Hall", hall:GetRecruitConfig().ad)

    -- Knights of Camelot no longer shows Iron Vanguard's Friends, but keeps
    -- them, so linking again brings them back.
    local camelot = store:Partition(GUILD)
    test.assertEqual("toolbox-area52", table.concat(camelot:GetFriends(), ","))
    test.assertTrue(camelot:AddFriend("valindra-area52"))
    test.assertEqual("forge-area52,toolbox-area52,valindra-area52",
        table.concat(database.guilds["Knights of Camelot-Area52"].friends, ","))
    test.assertEqual(2, #database.guilds["Knights of Camelot-Area52"].groupHistory, "nothing deleted")
end)

test.test("in a chain whose first guild left, the guild still sharing its partition splits off with its settings",
    function()
    local SILVER = { name = "Silver Hand", realm = "Area 52" }
    local store, database, addon = linkedStore(function(Links)
        return { Links.ListCard(GUILD.name, HALL.name, true, "toolbox-area52", 10),
            Links.ListCard(HALL.name, GUILD.name, true, "forge-area52", 20),
            Links.ListCard(HALL.name, SILVER.name, true, "forge-area52", 30),
            Links.ListCard(SILVER.name, HALL.name, true, "ember-area52", 40) }
    end)
    store:Partition(HALL)
    store:Partition(SILVER)
    local root = "Knights of Camelot-Area52"
    test.assertEqual(root, database.sharedWith["Silver Hand-Area52"], "all three share the first's partition")
    database.guilds[root].perGuild = database.guilds[root].perGuild or {}
    database.guilds[root].perGuild[SILVER.name] = { recruitStats = { total = 9 } }
    -- Silver Hand's own partition from before it linked, kept as its archive.
    database.guilds["Silver Hand-Area52"] = { characters = {}, players = {}, recruitStats = { total = 1 } }

    -- Knights of Camelot leaves; Iron Vanguard and Silver Hand stay linked.
    local cards = addon.CardStore.Create(database.guilds[root].cards)
    cards:Merge(addon.FellowshipLinks.ListCard(GUILD.name, HALL.name, false, "toolbox-area52", 50))
    cards:Merge(addon.FellowshipLinks.ListCard(HALL.name, GUILD.name, false, "forge-area52", 60))

    -- Iron Vanguard logs in first and wins the fold (the lesser key): Silver
    -- Hand splits off before folding in, bringing its total.
    store = addon.FellowshipStore.Create(database)
    local hall = store:Partition(HALL)
    test.assertTrue(hall.key ~= root, "no longer the departed guild's")
    local again = addon.FellowshipStore.Create(database)
    hall = again:Partition(HALL)
    local silver = again:Partition(SILVER)
    test.assertEqual(hall.key, silver.key, "the two still share one")
    test.assertEqual(9, silver:GetRecruitStats().total, "Silver Hand's settings from the shared time")
end)

test.test("a split makes another partition's note of folding that guild in stale", function()
    local store, database = linkedStore(mutual)
    store:Partition(HALL)
    database.guilds["Ashen Hand-Area52"] = { characters = {}, players = {},
        merged = { ["Iron Vanguard-Area52"] = { at = 1 } } }

    test.assertTrue(store:split(HALL, "Iron Vanguard-Area52", "Knights of Camelot-Area52"))
    local other = database.guilds["Ashen Hand-Area52"]
    test.assertEqual(nil, other.merged["Iron Vanguard-Area52"], "folds it in again")
    test.assertTrue(other.splitOff["Iron Vanguard"], "taking its own settings")
end)

test.test("a split marks every other partition holding the guild's settings", function()
    local store, database = linkedStore(mutual)
    store:Partition(HALL)
    database.guilds["Ashen Hand-Area52"] = { characters = {}, players = {},
        perGuild = { ["Iron Vanguard"] = { recruitStats = { total = 2 } } } }

    test.assertTrue(store:split(HALL, "Iron Vanguard-Area52", "Knights of Camelot-Area52"))
    test.assertTrue(database.guilds["Ashen Hand-Area52"].splitOff["Iron Vanguard"])
    test.assertEqual(nil, database.guilds["Iron Vanguard-Area52"].splitOff, "never its own")
end)

test.test("a split leaves a same-named guild's settings on another realm alone", function()
    local store, database = linkedStore(mutual)
    store:Partition(HALL)
    database.guilds["Ashen Hand-Stormrage"] = { characters = {}, players = {},
        perGuild = { ["Iron Vanguard"] = { recruitStats = { total = 2 } } } }

    test.assertTrue(store:split(HALL, "Iron Vanguard-Area52", "Knights of Camelot-Area52"))
    test.assertEqual(nil, database.guilds["Ashen Hand-Stormrage"].splitOff, "another realm's Iron Vanguard")
end)

test.test("an unlinked guild keeps sharing while the shared partition can't be read", function()
    local store, database, addon = linkedStore(mutual)
    local hall = store:Partition(HALL)
    addon.CardStore.Create(hall:GetCards()):Merge(addon.FellowshipLinks.ListCard(HALL.name, GUILD.name, false,
        "forge-area52", 30))
    database.guilds["Knights of Camelot-Area52"].groupHistory = "bad"

    local again = addon.FellowshipStore.Create(database)
    test.assertEqual(nil, (again:Partition(HALL)))
    test.assertEqual("Knights of Camelot-Area52", database.sharedWith["Iron Vanguard-Area52"], "nothing changed")
    test.assertEqual(nil, database.guilds["Iron Vanguard-Area52"], "no store made for it")
end)

test.test("Friends show at most the slots' worth of players; the rest wait for a free slot", function()
    local store = newStore(foundationRoot())
    local partition = store:Partition(GUILD)
    partition.data.friends = { "a-area52", "b-area52", "c-area52", "d-area52", "e-area52", "f-area52" }
    test.assertEqual("a-area52,b-area52,c-area52,d-area52,e-area52", table.concat(partition:GetFriends(), ","))
    local ok = partition:AddFriend("g-area52")
    test.assertFalse(ok)
    test.assertTrue(partition:RemoveFriend("a-area52"))
    test.assertEqual("b-area52,c-area52,d-area52,e-area52,f-area52", table.concat(partition:GetFriends(), ","))
end)

test.test("each guild keeps its own recruiting, Guild Log, requirements, checks and placement rules", function()
    local store, database = linkedStore(mutual)
    local camelot, hall = store:Partition(GUILD), store:Partition(HALL)

    camelot:GetGuildLog().entries = { "ours" }
    hall:GetGuildLog().entries = { "theirs" }
    camelot:GetRankRequirements().ranks = 1
    hall:GetRecruitConfig().ad = "Join the Hall"
    hall:GetPlacementRules()[3] = { altsInGuild = 1 }

    local saved = database.guilds["Knights of Camelot-Area52"]
    test.assertEqual("ours", saved.guildLog.entries[1], "a single guild's containers stay where they were")
    test.assertEqual("theirs", saved.perGuild["Iron Vanguard"].guildLog.entries[1])
    test.assertEqual("Join the Hall", saved.perGuild["Iron Vanguard"].recruitConfig.ad)
    test.assertEqual(nil, saved.recruitConfig)
    test.assertEqual(nil, hall:GetRankRequirements().ranks)
    test.assertEqual(1, hall:GetPlacementRules()[3].altsInGuild)
    test.assertEqual(nil, camelot:GetPlacementRules()[3])
    test.assertEqual("table", type(hall:GetPromotionChecks()))
    test.assertEqual("table", type(hall:GetRecruitLedger()))
    test.assertEqual("table", type(hall:GetRecruitStats()))
    test.assertEqual("table", type(hall:GetRecruitPosters()))
    test.assertEqual(nil, saved.recruitLedger)
end)

test.test("each guild keeps its own Welcome mail settings and ledger; Friends and greetings are shared", function()
    local store, database, addon = linkedStore(mutual)
    local camelot, hall = store:Partition(GUILD), store:Partition(HALL)

    camelot:GetWelcomeConfig().subject = "Welcome to Camelot"
    hall:GetWelcomeConfig().subject = "Welcome to the Hall"
    hall:GetWelcomeLedger().welcomed["forge-area52"] = { main = "forge-area52", at = 5, by = "smith-area52" }

    local saved = database.guilds["Knights of Camelot-Area52"]
    test.assertEqual("Welcome to Camelot", saved.welcomeConfig.subject)
    test.assertEqual("Welcome to the Hall", saved.perGuild["Iron Vanguard"].welcomeConfig.subject)
    test.assertEqual(nil, camelot:GetWelcomeLedger().welcomed["forge-area52"])
    test.assertEqual(5, hall:GetWelcomeLedger().welcomed["forge-area52"].at)

    test.assertTrue(hall:AddFriend("toolbox-area52"))
    test.assertEqual("toolbox-area52", camelot:GetFriends()[1], "a Friend pinned in one guild")
    test.assertEqual(1, #hall:GetFriends())

    -- A greeting added on a Camelot character is there on a Hall one.
    test.assertEqual(4, addon.GreetingLibrary.Create(store:GetGreetState()):Add("login", "Hail, {name}!"))
    local later = addon.FellowshipStore.Create(database)
    later:Partition(HALL)
    local greetings = addon.GreetingLibrary.Create(later:GetGreetState()):Greetings("login")
    test.assertEqual("Hail, {name}!", greetings[#greetings])
end)

test.test("each guild keeps its own settings, welcomed, Guild Log and tick cards; the rest are shared", function()
    local store, database, addon = linkedStore(mutual)
    local camelot, hall = store:Partition(GUILD), store:Partition(HALL)
    local ours = addon.CardStore.Create(camelot:GetCards())
    local theirs = addon.CardStore.Create(hall:GetCards())

    ours:Write("setting", "recruit|ad", "Join Camelot", "toolbox-area52", 100)
    theirs:Write("setting", "recruit|ad", "Join the Hall", "forge-area52", 50)
    theirs:Write("logentry", "1", "x", "forge-area52", 60)
    theirs:Write("tick", "p|3|a", "1", "forge-area52", 60)
    theirs:Write("welcomed", "anvil-area52", "x", "forge-area52", 60)
    theirs:Write("alias", "toolbox-area52", "Tools", "forge-area52", 70)

    test.assertEqual("Join Camelot", ours:Value("setting", "recruit|ad"), "an older card of theirs never wins")
    test.assertEqual("Join the Hall", theirs:Value("setting", "recruit|ad"))
    test.assertEqual(nil, ours:Get("logentry", "1"))
    test.assertEqual(nil, ours:Get("tick", "p|3|a"))
    test.assertFalse(ours:Holds({ "welcomed" }))
    test.assertEqual("Tools", ours:Value("alias", "toolbox-area52"), "the Fellowship's cards are shared")
    test.assertEqual("Join the Hall", database.guilds["Knights of Camelot-Area52"].perGuild["Iron Vanguard"]
        .cards.setting["recruit|ad"].v)

    -- The next session reads them back the same way.
    local again = addon.FellowshipStore.Create(database):Partition(HALL)
    test.assertEqual("Join the Hall", addon.CardStore.Create(again:GetCards()):Value("setting", "recruit|ad"))
    test.assertEqual("Tools", addon.CardStore.Create(again:GetCards()):Value("alias", "toolbox-area52"))
end)

test.test("rank management reads any linked guild's requirements, and sees one guild's characters at a time",
    function()
        local store = linkedStore(mutual)
        local camelot, hall = store:Partition(GUILD), store:Partition(HALL)
        hall:GetRankRequirements().ranks = 2

        test.assertEqual(2, camelot:GetRankRequirements("Iron Vanguard").ranks, "from either guild")
        test.assertEqual(camelot:GetRankRequirements(), hall:GetRankRequirements("Knights of Camelot"))
        test.assertEqual(camelot:GetPromotionChecks(), hall:GetPromotionChecks("Knights of Camelot"))

        camelot:RecordCharacter("toolbox-area52", { name = "Toolbox-Area52", rankIndex = 1 })
        camelot:RecordCharacter("forge-area52", { name = "Forge-Area52", rankIndex = 0, guild = "Iron Vanguard" })
        local view = camelot:ForGuild("Iron Vanguard")
        test.assertTrue(view:IsInGuild("forge-area52"))
        test.assertFalse(view:IsInGuild("toolbox-area52"), "another guild's character")
        test.assertEqual(0, view:GetCharacter("forge-area52").rank, "everything else is the partition's")
        test.assertTrue(camelot:ForGuild("Knights of Camelot"):IsInGuild("toolbox-area52"))
        test.assertTrue(camelot:IsInGuild("forge-area52"), "the partition itself still sees every guild")
    end)
