local test = require("tests.test_helper")

local RETAIL = { twoPartNames = false, homeRealm = "Area52" }
local FOREVER = { twoPartNames = true, homeRealm = "Camelot" }
local START = 1790000000

local function load()
    return test.newAddon(
        "Core/NameNormalizer.lua",
        "Core/NoteParser.lua",
        "Core/FellowshipStore.lua",
        "Core/ReconcileEngine.lua",
        "Core/PlayerService.lua",
        "Core/DiscordBridge.lua",
        "Core/ChatAnnotator.lua"
    )
end

-- A guild scanned from `entries` ({ name, note, level }), with a service
-- and an annotator over its partition.
local function setup(rules, entries)
    local addon = load()
    local partition = addon.FellowshipStore.Create({ schemaVersion = 1, guilds = {} })
        :Partition({ name = "Knights", realm = rules.homeRealm })
    local normalizer = addon.NameNormalizer.Create(rules)
    local world = { addon = addon, partition = partition, normalizer = normalizer }

    function world.scan(members, mode, now)
        local byKey = {}
        local index
        for index = 1, #members do
            byKey[normalizer:Key(members[index][1])] = {
                name = members[index][1], note = members[index][2] or "", level = members[index][3] or 60,
            }
        end
        addon.ReconcileEngine.Apply(partition, addon.ReconcileEngine.Plan({
            partition = partition, members = byKey, normalizer = normalizer,
            rules = rules, mode = mode, now = now or START,
        }))
    end

    world.service = addon.PlayerService.Create(partition, { normalizer = normalizer })
    world.annotator = addon.ChatAnnotator.Create({
        context = function()
            return partition, normalizer
        end,
    })
    world.scan(entries, "initial")
    return world
end

-- Toolbox (alias TheTool) with alts Hammer and Wrench; Anvil (no alias)
-- with alts Tongs and Pliers; Bolt, Élise, and Nail on their own; Saw from
-- another realm as an alt of Toolbox; Screw as an alt of Nail-Stormrage.
local RETAIL_GUILD = {
    { "Toolbox-Area52", "@TheTool", 80 },
    { "Hammer-Area52", ">Toolbox", 70 },
    { "Wrench-Area52", ">Toolbox", 60 },
    { "Anvil-Area52", "", 80 },
    { "Tongs-Area52", ">Anvil", 70 },
    { "Pliers-Area52", ">Anvil", 60 },
    { "Bolt-Area52", "", 80 },
    { "Élise-Area52", "@ÉLISE", 80 },
    { "Saw-Stormrage", ">Toolbox", 50 },
    { "Nail-Stormrage", "", 80 },
    { "Screw-Area52", ">Nail-Stormrage", 40 },
}

local function retail()
    return setup(RETAIL, RETAIL_GUILD)
end

local function assertTag(expectedText, expectedKind, tag, message)
    if expectedText == nil then
        test.assertEqual(nil, tag, message)
        return
    end
    test.assertTrue(type(tag) == "table", (message or "tag") .. " exists")
    test.assertEqual(expectedText, tag.text, message)
    test.assertEqual(expectedKind, tag.kind, message)
end

-- How chat shows a tag: medium blue for an alias, light blue for a main's name.
local function alias(text)
    return "|cff4a90ff[" .. text .. "]|r "
end

local function main(text)
    return "|cff7fd4ff[" .. text .. "]|r "
end

-- The tag rule -----------------------------------------------------------------

test.test("an alt of a player with an alias is tagged with the alias", function()
    local world = retail()
    assertTag("TheTool", "alias", world.service:ChatTag("hammer-area52"))
end)

test.test("a main with an alias is tagged with the alias", function()
    local world = retail()
    assertTag("TheTool", "alias", world.service:ChatTag("toolbox-area52"))
end)

test.test("an alt of a player without an alias is tagged with the main's name", function()
    local world = retail()
    assertTag("Anvil", "main", world.service:ChatTag("tongs-area52"))
end)

test.test("a main without an alias gets no tag", function()
    local world = retail()
    assertTag(nil, nil, world.service:ChatTag("anvil-area52"))
    assertTag(nil, nil, world.service:ChatTag("bolt-area52"))
end)

test.test("a tag that repeats the speaker's own name is dropped, ignoring case", function()
    local world = retail()
    test.assertTrue(world.service:SetAlias("bolt-area52", "BOLT"))
    assertTag(nil, nil, world.service:ChatTag("bolt-area52"))
end)

test.test("the own-name comparison folds accented letters too", function()
    local world = retail()
    assertTag(nil, nil, world.service:ChatTag("élise-area52"))
end)

test.test("a character the database doesn't know gets no tag", function()
    local world = retail()
    assertTag(nil, nil, world.service:ChatTag("stranger-area52"))
end)

test.test("when the original main leaves, alts are tagged with the acting main", function()
    local world = retail()
    local remaining = {}
    local index
    for index = 1, #RETAIL_GUILD do
        if RETAIL_GUILD[index][1] ~= "Anvil-Area52" then
            table.insert(remaining, RETAIL_GUILD[index])
        end
    end
    world.scan(remaining, "full", START + 86400)
    -- Tongs is the highest level in-guild alt, so it becomes the acting main.
    assertTag("Tongs", "main", world.service:ChatTag("pliers-area52"))
    assertTag(nil, nil, world.service:ChatTag("tongs-area52"))
end)

test.test("an alias set in the roster shows in the next lookup", function()
    local world = retail()
    assertTag("Anvil", "main", world.service:ChatTag("tongs-area52"))
    test.assertTrue(world.service:SetAlias("tongs-area52", "Smith"))
    assertTag("Smith", "alias", world.service:ChatTag("tongs-area52"))
    assertTag("Smith", "alias", world.service:ChatTag("anvil-area52"))
    test.assertTrue(world.service:SetAlias("tongs-area52", ""))
    assertTag("Anvil", "main", world.service:ChatTag("tongs-area52"))
end)

test.test("a main on another realm is named with its realm", function()
    local world = retail()
    assertTag("Nail-Stormrage", "main", world.service:ChatTag("screw-area52"))
end)

-- The annotator ----------------------------------------------------------------

test.test("guild chat from an alt gets the tag in front of the message", function()
    local world = retail()
    test.assertEqual(alias("TheTool") .. "hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52"))
    test.assertEqual(main("Anvil") .. "hello", world.annotator:Annotate("CHAT_MSG_GUILD", "hello", "Tongs-Area52"))
end)

test.test("a Retail sender matches with or without a realm suffix", function()
    local world = retail()
    test.assertEqual(alias("TheTool") .. "hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer"))
    test.assertEqual(alias("TheTool") .. "hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "hammer-Area52"))
    test.assertEqual(alias("TheTool") .. "hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Saw-Stormrage"))
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Saw"),
        "Saw without its realm is a different character")
end)

test.test("an accented sender is matched", function()
    local world = retail()
    test.assertTrue(world.service:SetAlias("élise-area52", "Lissy"))
    test.assertEqual(alias("Lissy") .. "hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "ÉLISE-Area52"))
end)

test.test("Forever two-part sender names are matched", function()
    local world = setup(FOREVER, {
        { "Tool Box-Camelot", "@TheTool", 80 },
        { "Ham Mer-Camelot", ">Tool Box", 70 },
        { "Wren Ch-Camelot", "", 60 },
        { "Pli Ers-Camelot", ">Wren Ch", 50 },
    })
    test.assertEqual(alias("TheTool") .. "hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Ham Mer"))
    test.assertEqual(alias("TheTool") .. "hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Ham Mer-Camelot"))
    test.assertEqual(main("Wren Ch") .. "hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Pli  Ers"))
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Wren Ch"))
end)

test.test("a speaker with nothing new to show leaves the message unchanged", function()
    local world = retail()
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Anvil-Area52"))
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Stranger-Area52"))
end)

test.test("other chat events are left unchanged", function()
    local world = retail()
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_SAY", "hi", "Hammer-Area52"))
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_WHISPER", "hi", "Hammer-Area52"))
end)

test.test("without a guild context, chat is left unchanged", function()
    local addon = load()
    local annotator = addon.ChatAnnotator.Create({
        context = function()
            return nil
        end,
    })
    test.assertEqual(nil, annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52"))
end)

test.test("a failing context or bad arguments never raise", function()
    local addon = load()
    local annotator = addon.ChatAnnotator.Create({
        context = function()
            error("guild info exploded")
        end,
    })
    test.assertEqual(nil, annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52"))

    local world = retail()
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_GUILD", nil, "Hammer-Area52"))
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_GUILD", "hi", nil))
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_GUILD", "hi", ""))
    test.assertEqual(nil, world.annotator:Annotate(nil, "hi", "Hammer-Area52"))
end)

-- How tags look --------------------------------------------------------------

test.test("alias tags are medium blue and main-name tags light blue, each closed", function()
    local world = retail()
    test.assertEqual("|cff4a90ff[TheTool]|r hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52"))
    test.assertEqual("|cff7fd4ff[Anvil]|r hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Tongs-Area52"))
end)

test.test("a | in an alias is shown literally, not read as an escape code", function()
    local world = retail()
    test.assertTrue(world.service:SetAlias("tongs-area52", "Smith|cffff0000Evil|r"))
    test.assertEqual("|cff4a90ff[Smith||cffff0000Evil||r]|r hi",
        world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Tongs-Area52"))
end)

test.test("a long multi-word alias is shown in full", function()
    local world = retail()
    local long = "The Most Reliable Tool In The Whole Box Of Tools"
    test.assertEqual(48, #long)
    test.assertTrue(world.service:SetAlias("tongs-area52", long))
    test.assertEqual(alias(long) .. "hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Pliers-Area52"))
end)

-- Officer chat and achievements ------------------------------------------------

test.test("party chat tags guildmates like guild chat, the leader's lines too, and nobody else", function()
    local world = retail()
    test.assertEqual(alias("TheTool") .. "inc", world.annotator:Annotate("CHAT_MSG_PARTY", "inc", "Hammer-Area52"))
    test.assertEqual(main("Anvil") .. "pull", world.annotator:Annotate("CHAT_MSG_PARTY_LEADER", "pull", "Tongs-Area52"))
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_PARTY", "hi", "Anvil-Area52"))
    -- Someone from outside the guild: no tag.
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_PARTY", "hi", "Stranger-Area52"))
end)

local ACHIEVEMENT = "%s has earned the achievement |cffffff00|Hachievement:6:0|h[Level 10]|h|r!"

test.test("officer chat is tagged like guild chat", function()
    local world = retail()
    test.assertEqual(alias("TheTool") .. "hi", world.annotator:Annotate("CHAT_MSG_OFFICER", "hi", "Hammer-Area52"))
    test.assertEqual(main("Anvil") .. "hi", world.annotator:Annotate("CHAT_MSG_OFFICER", "hi", "Tongs-Area52"))
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_OFFICER", "hi", "Anvil-Area52"))
end)

test.test("an achievement gets the tag right after the name placeholder", function()
    local world = retail()
    test.assertEqual(
        "%s |cff4a90ff[TheTool]|r has earned the achievement |cffffff00|Hachievement:6:0|h[Level 10]|h|r!",
        world.annotator:Annotate("CHAT_MSG_GUILD_ACHIEVEMENT", ACHIEVEMENT, "Hammer-Area52"))
    test.assertEqual(
        "%s |cff7fd4ff[Anvil]|r has earned the achievement |cffffff00|Hachievement:6:0|h[Level 10]|h|r!",
        world.annotator:Annotate("CHAT_MSG_GUILD_ACHIEVEMENT", ACHIEVEMENT, "Tongs-Area52"))
end)

test.test("only the first placeholder of an achievement gets the tag", function()
    local world = retail()
    test.assertEqual("%s |cff4a90ff[TheTool]|r and %s",
        world.annotator:Annotate("CHAT_MSG_GUILD_ACHIEVEMENT", "%s and %s", "Hammer-Area52"))
end)

test.test("a % in an achievement tag stays literal when the chat frame formats it", function()
    local world = retail()
    test.assertTrue(world.service:SetAlias("tongs-area52", "100%Tank 50%s"))
    local annotated = world.annotator:Annotate("CHAT_MSG_GUILD_ACHIEVEMENT", ACHIEVEMENT, "Tongs-Area52")
    test.assertEqual(
        "[Tongs] |cff4a90ff[100%Tank 50%s]|r has earned the achievement |cffffff00|Hachievement:6:0|h[Level 10]|h|r!",
        string.format(annotated, "[Tongs]"))
    test.assertEqual(alias("100%Tank 50%s") .. "hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Tongs-Area52"))
end)

test.test("an achievement without a name placeholder is left unchanged", function()
    local world = retail()
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_GUILD_ACHIEVEMENT",
        "Hammer has earned the achievement [Level 10]!", "Hammer-Area52"))
end)

test.test("an achievement by a speaker with nothing new to show is left unchanged", function()
    local world = retail()
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_GUILD_ACHIEVEMENT", ACHIEVEMENT, "Anvil-Area52"))
end)

test.test("tags are added to guild, officer, achievement and party events only", function()
    local world = retail()
    local expected = { CHAT_MSG_GUILD = true, CHAT_MSG_OFFICER = true, CHAT_MSG_GUILD_ACHIEVEMENT = true,
        CHAT_MSG_PARTY = true, CHAT_MSG_PARTY_LEADER = true }
    local events = world.addon.ChatAnnotator.EVENTS
    test.assertEqual(5, #events)
    local index
    for index = 1, #events do
        test.assertTrue(expected[events[index]], events[index] .. " is expected")
    end
    local other = { "CHAT_MSG_SAY", "CHAT_MSG_RAID", "CHAT_MSG_ACHIEVEMENT", "CHAT_MSG_CHANNEL" }
    for index = 1, #other do
        test.assertEqual(nil, world.annotator:Annotate(other[index], "%s hi", "Hammer-Area52"), other[index])
    end
end)

-- Values the client hides from add-ons ---------------------------------------

-- An annotator over `world` whose client hides the values in `secrets`, and
-- that counts how often it reads the guild context.
local function hiding(world, secrets)
    local annotator = { contextReads = 0 }
    annotator.annotator = world.addon.ChatAnnotator.Create({
        context = function()
            annotator.contextReads = annotator.contextReads + 1
            return world.partition, world.normalizer
        end,
        isSecret = function(value)
            return secrets[value] == true
        end,
    })
    return annotator
end

test.test("a hidden message is left unchanged without being looked at", function()
    local world = retail()
    local probe = hiding(world, { ["hi"] = true, ["%s has earned"] = true })
    test.assertEqual(nil, probe.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52"))
    test.assertEqual(nil, probe.annotator:Annotate("CHAT_MSG_GUILD_ACHIEVEMENT", "%s has earned", "Hammer-Area52"))
    test.assertEqual(0, probe.contextReads, "no lookup for a hidden message")
end)

test.test("a hidden sender is left unchanged without being normalized", function()
    local world = retail()
    local probe = hiding(world, { ["Hammer-Area52"] = true })
    test.assertEqual(nil, probe.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52"))
    test.assertEqual(nil, probe.annotator:Annotate("CHAT_MSG_OFFICER", "hi", "Hammer-Area52"))
    test.assertEqual(0, probe.contextReads, "no lookup for a hidden sender")
end)

test.test("once nothing is hidden, tags come back", function()
    local world = retail()
    local secrets = { ["Hammer-Area52"] = true }
    local probe = hiding(world, secrets)
    test.assertEqual(nil, probe.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52"))
    secrets["Hammer-Area52"] = nil
    test.assertEqual(alias("TheTool") .. "hi", probe.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52"))
end)

test.test("without a secret check, chat is tagged normally", function()
    local world = retail()
    local annotator = world.addon.ChatAnnotator.Create({
        context = function()
            return world.partition, world.normalizer
        end,
    })
    test.assertEqual(alias("TheTool") .. "hi", annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52"))
end)

test.test("a secret check that errors leaves the line unchanged and never raises", function()
    local world = retail()
    local annotator = world.addon.ChatAnnotator.Create({
        context = function()
            return world.partition, world.normalizer
        end,
        isSecret = function()
            error("secret check exploded")
        end,
    })
    test.assertEqual(nil, annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52"))
end)

-- Turning tags off ----------------------------------------------------------------

test.test("with tags off, every tagged channel is left unchanged", function()
    local world = retail()
    local on = false
    local annotator = world.addon.ChatAnnotator.Create({
        context = function()
            return world.partition, world.normalizer
        end,
        enabled = function()
            return on
        end,
    })
    test.assertEqual(nil, annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52"))
    test.assertEqual(nil, annotator:Annotate("CHAT_MSG_OFFICER", "hi", "Hammer-Area52"))
    test.assertEqual(nil, annotator:Annotate("CHAT_MSG_GUILD_ACHIEVEMENT", ACHIEVEMENT, "Hammer-Area52"))
    on = true
    test.assertEqual(alias("TheTool") .. "hi", annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52"))
end)

test.test("a setting that can't be read leaves the line unchanged", function()
    local world = retail()
    local annotator = world.addon.ChatAnnotator.Create({
        context = function()
            return world.partition, world.normalizer
        end,
        enabled = function()
            error("setting exploded")
        end,
    })
    test.assertEqual(nil, annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52"))
end)

-- Choosing tag colors -----------------------------------------------------------

test.test("tags are drawn in the colors the player chose, each kind its own", function()
    local world = retail()
    local chosen = { alias = "ffd100", main = "ff7fbf" }
    local annotator = world.addon.ChatAnnotator.Create({
        context = function()
            return world.partition, world.normalizer
        end,
        colorFor = function(kind)
            return chosen[kind]
        end,
    })
    test.assertEqual("|cffffd100[TheTool]|r hi", annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52"))
    test.assertEqual("|cffff7fbf[Anvil]|r hi", annotator:Annotate("CHAT_MSG_OFFICER", "hi", "Tongs-Area52"))
    test.assertEqual("%s |cffffd100[TheTool]|r has earned the achievement |cffffff00|Hachievement:6:0|h[Level 10]|h|r!",
        annotator:Annotate("CHAT_MSG_GUILD_ACHIEVEMENT", ACHIEVEMENT, "Hammer-Area52"))
end)

test.test("no chosen color, an unusable one, or a failing lookup falls back to the default", function()
    local world = retail()
    local answers = { function() return nil end, function() return "not a color" end,
        function() error("colors exploded") end }
    local index
    for index = 1, #answers do
        local annotator = world.addon.ChatAnnotator.Create({
            context = function()
                return world.partition, world.normalizer
            end,
            colorFor = answers[index],
        })
        test.assertEqual(alias("TheTool") .. "hi", annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52"))
    end
end)

test.test("the colors offered include both defaults", function()
    local addon = load()
    local offered = {}
    local index
    for index = 1, #addon.ChatAnnotator.SWATCHES do
        offered[addon.ChatAnnotator.SWATCHES[index].color] = true
    end
    test.assertTrue(offered[addon.ChatAnnotator.COLORS.alias])
    test.assertTrue(offered[addon.ChatAnnotator.COLORS.main])
end)

test.test("tag colors are saved account-wide, and an unusable saved value is ignored and kept", function()
    local addon = test.newAddon("Core/FellowshipStore.lua")
    local database = { schemaVersion = 2, guilds = {} }
    local store = addon.FellowshipStore.Create(database)

    test.assertEqual(nil, store:ChatTagColor("alias"))
    test.assertTrue(store:SetChatTagColor("alias", "FFD100"))
    test.assertEqual("ffd100", store:ChatTagColor("alias"))
    test.assertEqual(nil, store:ChatTagColor("main"))
    test.assertFalse(store:SetChatTagColor("alias", "gold"))
    test.assertFalse(store:SetChatTagColor("speaker", "ffd100"))
    test.assertEqual("ffd100", store:ChatTagColor("alias"))

    database.chatTagColors.main = 42
    test.assertEqual(nil, store:ChatTagColor("main"))
    database.chatTagColors = "corrupt"
    test.assertEqual(nil, store:ChatTagColor("alias"))
    test.assertFalse(store:SetChatTagColor("alias", "ffffff"))
    test.assertEqual("corrupt", database.chatTagColors)
end)

-- Working tags out once --------------------------------------------------------

-- An annotator over `world` that counts its guild context reads, with
-- `revision` (a table whose `value` changes when aliases may have).
local function counting(world, revision, options)
    options = options or {}
    local probe = { contextReads = 0 }
    probe.annotator = world.addon.ChatAnnotator.Create({
        context = function()
            probe.contextReads = probe.contextReads + 1
            return world.partition, world.normalizer
        end,
        revision = revision and function()
            return revision.value
        end or nil,
        enabled = options.enabled,
        isSecret = options.isSecret,
        colorFor = options.colorFor,
    })
    return probe
end

test.test("a chat line shown in three chat tabs is worked out once", function()
    local world = retail()
    local probe = counting(world)

    local index
    for index = 1, 3 do
        test.assertEqual(alias("TheTool") .. "hi", probe.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52", 41))
    end

    test.assertEqual(1, probe.contextReads)
    -- The next line is its own.
    probe.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52", 42)
    test.assertEqual(2, probe.contextReads)
end)

test.test("a speaker's tag is kept until aliases or mains may have changed", function()
    local world = retail()
    local revision = { value = 1 }
    local probe = counting(world, revision)

    probe.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52", 1)
    probe.annotator:Annotate("CHAT_MSG_GUILD", "again", "Hammer-Area52", 2)
    test.assertEqual(1, probe.contextReads, "the second line reuses the tag")

    -- A new alias, by hand or through guild sync.
    world.partition:SetAlias(world.partition:GetCharacter("toolbox-area52").player, "Tools", "manual")
    revision.value = 2
    test.assertEqual(alias("Tools") .. "more", probe.annotator:Annotate("CHAT_MSG_GUILD", "more", "Hammer-Area52", 3))
    test.assertEqual(2, probe.contextReads)
end)

test.test("turning tags off applies to the next line, even one seen before", function()
    local world = retail()
    local on = true
    local probe = counting(world, { value = 1 }, { enabled = function()
        return on
    end })
    test.assertEqual(alias("TheTool") .. "hi", probe.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52", 7))

    on = false

    test.assertEqual(nil, probe.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52", 7))
    test.assertEqual(nil, probe.annotator:Annotate("CHAT_MSG_GUILD", "next", "Hammer-Area52", 8))
end)

test.test("a hidden line ID is never used, and the line is left unchanged", function()
    local world = retail()
    local probe = counting(world, { value = 1 }, { isSecret = function(value)
        return value == 99
    end })

    test.assertEqual(nil, probe.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52", 99))
    test.assertEqual(0, probe.contextReads)
end)

test.test("the chat filter passes the line ID through, so every chat tab after the first reuses the line", function()
    local fixtures = require("tests.client_fixtures")
    local world = fixtures.newEnvironment("Retail", {})
    local filters = {}
    world.environment.ChatFrame_AddMessageEventFilter = function(event, filter)
        filters[event] = filters[event] or {}
        table.insert(filters[event], filter)
    end
    local addon = fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world)
    local before = addon.PerfCounters.Get("chatTagHits")
    local worked = addon.PerfCounters.Get("chatTags")

    local tab
    for tab = 1, 3 do
        local filter = filters.CHAT_MSG_GUILD[1]
        -- message, sender, language, channel, target, flags, zone, number,
        -- channel name, unused, then the line's ID.
        filter({}, "CHAT_MSG_GUILD", "hi", "Hammer-Area52", "", "", "", "", 0, 0, "", 0, 501)
    end

    test.assertEqual(worked + 1, addon.PerfCounters.Get("chatTags"))
    test.assertEqual(before + 2, addon.PerfCounters.Get("chatTagHits"))
end)

-- Lines bridged from Discord ---------------------------------------------------

local function bridgedInfo(fields)
    local info = { fromDiscord = true, globalName = "FinalAsgard", userID = "0x02E1A",
        lastOnlineGUID = "Player-3676-0AB12345" }
    local key, value
    for key, value in pairs(fields or {}) do
        info[key] = value
    end
    return info
end

test.test("a bridged line from a linked character in our data gets that player's alias tag", function()
    local world = retail()

    test.assertEqual(alias("TheTool") .. "hi from Discord", world.annotator:Annotate("CHAT_MSG_GUILD",
        "hi from Discord", "FinalAsgard", nil, bridgedInfo({ lastOnlineName = "Hammer-Area52" })))
    test.assertEqual(alias("TheTool") .. "hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "FinalAsgard", nil,
        bridgedInfo({ lastOnlineName = "Toolbox" })), "the main itself, without its realm")
    test.assertEqual(main("Anvil") .. "hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "FinalAsgard", nil,
        bridgedInfo({ lastOnlineName = "Anvil-Area52" })), "no alias: the main's name, even from the main")
end)

test.test("a bridged line from a member anchored to a player gets that player's tag first", function()
    local world = retail()
    local anvil = world.partition:GetCharacter("anvil-area52").player
    local annotator = world.addon.ChatAnnotator.Create({
        context = function()
            return world.partition, world.normalizer
        end,
        anchorOf = function(memberId)
            return memberId == "0x02E1A" and anvil or nil
        end,
    })

    -- Toolbox's alt was last online on the account, but the member is
    -- Anvil's.
    test.assertEqual(main("Anvil") .. "hi", annotator:Annotate("CHAT_MSG_GUILD", "hi", "FinalAsgard", nil,
        bridgedInfo({ lastOnlineName = "Hammer-Area52" })))
    test.assertEqual(alias("TheTool") .. "hi", annotator:Annotate("CHAT_MSG_GUILD", "hi", "FinalAsgard", nil,
        bridgedInfo({ userID = "0xOTHER", lastOnlineName = "Hammer-Area52" })), "another member")
end)

test.test("a bridged line whose linked character is unknown is tagged by the matching Discord ID", function()
    local world = retail()
    world.partition:SetProfileText("tongs-area52", "discord", "finalasgard ", START, "tongs-area52")

    test.assertEqual(main("Anvil") .. "hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "FinalAsgard", nil,
        bridgedInfo({ lastOnlineName = "Stranger-Area52" })), "case and spaces ignored")
    test.assertEqual(main("Anvil") .. "hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "FinalAsgard", nil,
        bridgedInfo()), "no linked character at all")
end)

test.test("a bridged line the add-on can't place is left untouched", function()
    local world = retail()

    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "FinalAsgard", nil,
        bridgedInfo({ lastOnlineName = "Stranger-Area52" })))
    -- Nor the sender's own tag: a bridged line's sender isn't a character.
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52", nil, bridgedInfo()))
    -- A tag that repeats the Discord name is dropped.
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "TheTool", nil,
        bridgedInfo({ lastOnlineName = "Hammer-Area52" })))
    -- Only guild chat comes from the bridge.
    test.assertEqual(alias("TheTool") .. "hi", world.annotator:Annotate("CHAT_MSG_OFFICER", "hi", "Hammer-Area52",
        nil, bridgedInfo({ lastOnlineName = "Nail-Stormrage" })))
end)

test.test("a line without discordInfo from someone off the roster is tagged by the matching Discord ID", function()
    local world = retail()
    world.partition:SetProfileText("bolt-area52", "discord", "Zelwindran", START, "bolt-area52")

    test.assertEqual(main("Bolt") .. "hello", world.annotator:Annotate("CHAT_MSG_GUILD", "hello", "Zelwindran"))
    test.assertEqual(main("Bolt") .. "hello", world.annotator:Annotate("CHAT_MSG_GUILD", "hello", "Zelwindran", nil,
        {}), "an empty discordInfo")
    test.assertEqual(nil, world.annotator:Annotate("CHAT_MSG_GUILD", "hello", "Nobody"), "no Discord ID matches")
    -- A guildmate is never taken for the bridge.
    world.partition:SetProfileText("bolt-area52", "discord", "Hammer-Area52", START + 1, "bolt-area52")
    test.assertEqual(alias("TheTool") .. "hi", world.annotator:Annotate("CHAT_MSG_GUILD", "hi", "Hammer-Area52"))
end)

test.test("a bridged line with secret values is left untouched, never with an error", function()
    local world = retail()
    local secret = {}
    local annotator = world.addon.ChatAnnotator.Create({
        context = function()
            return world.partition, world.normalizer
        end,
        isSecret = function(value)
            return value == secret
        end,
    })

    test.assertEqual(nil, annotator:Annotate("CHAT_MSG_GUILD", "hi", "FinalAsgard", nil, secret))
    test.assertEqual(nil, annotator:Annotate("CHAT_MSG_GUILD", "hi", "FinalAsgard", nil,
        bridgedInfo({ fromDiscord = secret, lastOnlineName = "Hammer-Area52" })))
    test.assertEqual(nil, annotator:Annotate("CHAT_MSG_GUILD", "hi", "FinalAsgard", nil,
        bridgedInfo({ globalName = secret, lastOnlineName = "Hammer-Area52" })))
end)

test.test("the chat filter passes a guild line's discordInfo through", function()
    local fixtures = require("tests.client_fixtures")
    local world = fixtures.newEnvironment("Retail", {})
    local filters = {}
    world.environment.ChatFrame_AddMessageEventFilter = function(event, filter)
        filters[event] = filters[event] or {}
        table.insert(filters[event], filter)
    end
    local addon = fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world)
    local _, partition = addon.rosterController:QuietContext()
    partition:SetAlias(partition:GetCharacter("hammer-area52").player, "Hammy", "manual")

    -- message, sender, then arguments 3 to 17, then discordInfo.
    local ok, text = filters.CHAT_MSG_GUILD[1]({}, "CHAT_MSG_GUILD", "hi", "FinalAsgard", "", "", "", "", 0, 0, "",
        0, 777, "", 0, false, false, false, false, bridgedInfo({ lastOnlineName = "Hammer-Area52" }))

    test.assertFalse(ok)
    test.assertEqual(alias("Hammy") .. "hi", text)
end)

test.test("/agf probe discord prints every argument of the next five guild lines, discordInfo expanded", function()
    local fixtures = require("tests.client_fixtures")
    local world = fixtures.newEnvironment("Retail", {})
    fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world)
    local function line(text, info)
        fixtures.fire(world, "CHAT_MSG_GUILD", text, "FinalAsgard", "", "", "", "", 0, 0, "", 0, 900, "", 0,
            false, false, false, false, info)
    end

    local printed = #world.messages
    line("before the probe")
    test.assertEqual(printed, #world.messages, "nothing printed before it's asked for")

    fixtures.slash(world, "probe discord")
    local shown = table.concat(world.messages, "\n", printed + 1)
    test.assertContains(shown, "Discord probe: printing every argument of the next 5 guild chat lines")
    line("from Discord", bridgedInfo({ lastOnlineName = "Hammer-Area52" }))
    shown = table.concat(world.messages, "\n", printed + 1)
    test.assertContains(shown, "Guild line 1 of 5:")
    test.assertContains(shown, '1: "from Discord"')
    test.assertContains(shown, "18 discordInfo:")
    test.assertContains(shown, "fromDiscord = true")
    test.assertContains(shown, 'lastOnlineName = "Hammer-Area52"')

    local index
    for index = 2, 6 do
        line("line " .. index)
    end
    shown = table.concat(world.messages, "\n", printed + 1)
    test.assertContains(shown, "Guild line 5 of 5:")
    test.assertTrue(string.find(shown, '"line 6"', 1, true) == nil, "the sixth line isn't printed")
end)
