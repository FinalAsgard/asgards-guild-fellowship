local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")

local RULES = { twoPartNames = false, homeRealm = "Area52" }
local START = 1790000000

local function load()
    return test.newAddon(
        "Core/NameNormalizer.lua",
        "Core/NoteParser.lua",
        "Core/FellowshipStore.lua",
        "Core/ReconcileEngine.lua",
        "Core/PlayerService.lua",
        "Core/RosterViewModel.lua",
        "Core/PlayerAudit.lua",
        "Core/PlayerPanelViewModel.lua"
    )
end

-- TheTool: Toolbox (main) + Hammer + Wrench; Wrench then leaves and is
-- purged, so the player has a history entry.
local function setup()
    local addon = load()
    local partition = addon.FellowshipStore.Create({ schemaVersion = 1, guilds = {} })
        :Partition({ name = "Knights", realm = "Area52" })
    local normalizer = addon.NameNormalizer.Create(RULES)
    local function members(entries)
        local result = {}
        local index
        for index = 1, #entries do
            result[normalizer:Key(entries[index][1])] = {
                name = entries[index][1], note = entries[index][2], level = entries[index][3],
                online = entries[index][4] == "online", zone = entries[index][4] == "online" and "Dornogal" or nil,
                classToken = entries[index][5],
            }
        end
        return result
    end
    local function scan(entries, mode, now)
        addon.ReconcileEngine.Apply(partition, addon.ReconcileEngine.Plan({
            partition = partition, members = members(entries), normalizer = normalizer,
            rules = RULES, mode = mode or "full", now = now or START,
        }))
    end
    local guild = {
        { "Toolbox-Area52", "@TheTool", 80, nil, "WARRIOR" },
        { "Hammer-Area52", ">Toolbox", 70, "online" },
        { "Wrench-Area52", ">Toolbox", 60 },
    }
    scan(guild, "initial")
    scan({ guild[1], guild[2] }, "full", START + 86400)
    addon.PlayerService.Create(partition):Purge("wrench-area52")
    local playerId = partition:GetCharacter("toolbox-area52").player
    return {
        addon = addon,
        partition = partition,
        playerId = playerId,
        -- `adStats`, when given, answers the panel's ad count line; `wrap`
        -- wraps the bio.
        build = function(adStats, wrap, classColor)
            return addon.PlayerPanelViewModel.Build({
                partition = partition,
                playerId = playerId,
                members = members({ guild[1], guild[2] }),
                normalizer = normalizer,
                adStats = adStats,
                wrap = wrap,
                classColor = classColor,
                formatDate = function(timestamp)
                    return "day " .. (timestamp - START) / 86400
                end,
            })
        end,
    }
end

-- The Profile tab's rows of `kind`, or the Log tab's with `list` "logRows".
local function rowsOf(model, kind, list)
    local rows = model[list or "rows"]
    local found = {}
    local index
    for index = 1, #rows do
        if rows[index].kind == kind then
            table.insert(found, rows[index])
        end
    end
    return found
end

test.test("the panel shows the alias, acting main and alts, and the Log tab the history", function()
    local state = setup()

    local model = state.build()

    test.assertEqual("TheTool (Toolbox)", model.label)
    test.assertEqual("TheTool", model.alias)
    test.assertEqual("toolbox-area52", model.main)
    local characters = rowsOf(model, "character")
    test.assertEqual(2, #characters)
    test.assertTrue(characters[1].isMain)
    test.assertEqual("Toolbox", characters[1].name)
    test.assertEqual("Hammer", characters[2].name)
    test.assertEqual("Online, Dornogal", characters[2].status)
    test.assertEqual(0, #rowsOf(model, "history"), "history isn't on the Profile tab")
    local history = rowsOf(model, "history", "logRows")
    test.assertEqual(1, #history)
    -- Shown as the roster spells it, without the home realm.
    test.assertEqual("Wrench", history[1].name)
    test.assertEqual("Alt", history[1].role)
    test.assertEqual("left the guild, purged", history[1].reason)
    test.assertEqual("until day 1", history[1].dates)
end)

test.test("character rows carry the class for the name's color, and Discord is on the Bio tab", function()
    local state = setup()
    state.partition:SetProfileText("toolbox-area52", "discord", "tool#1", 1, "toolbox-area52")

    local model = state.build(nil, nil, function(classToken)
        return classToken == "WARRIOR" and "ffc69b6d" or nil
    end)

    test.assertEqual("tool#1", model.discord)
    local characters = rowsOf(model, "character")
    test.assertEqual("ffc69b6d", characters[1].color)
    test.assertEqual(nil, characters[2].color, "no class known")
    test.assertEqual(nil, model.discordAlias)
    local about = rowsOf(model, "about", "bioRows")
    test.assertEqual(2, #about, "only Discord was set")
    test.assertEqual("Alias: Not set", about[1].text)
    test.assertEqual("Discord ID: tool#1", about[2].text)
end)

test.test("panel rows offer the same actions as the right-click menu", function()
    local state = setup()

    local characters = rowsOf(state.build(), "character")

    test.assertFalse(characters[1].canMakeMain)
    test.assertTrue(characters[1].canDetach)
    test.assertTrue(characters[2].canMakeMain)
    test.assertTrue(characters[2].canDetach)
    -- With alts, the player can't be merged into another.
    test.assertFalse(state.build().canMerge)
end)

test.test("a player with no alts or history says so", function()
    local addon = load()
    local partition = addon.FellowshipStore.Create({ schemaVersion = 1, guilds = {} })
        :Partition({ name = "Knights", realm = "Area52" })
    partition:RecordCharacter("solo-area52", { name = "Solo" })

    local model = addon.PlayerPanelViewModel.Build({
        partition = partition,
        playerId = partition:GetCharacter("solo-area52").player,
        normalizer = addon.NameNormalizer.Create(RULES),
    })

    test.assertEqual("No alts", rowsOf(model, "empty")[1].text)
    local logEmpties = rowsOf(model, "empty", "logRows")
    test.assertEqual("Nothing logged yet", logEmpties[1].text)
    test.assertEqual("No changes logged yet", logEmpties[2].text)
    test.assertEqual("No former characters", logEmpties[3].text)
    test.assertFalse(rowsOf(model, "character")[1].canDetach)
    test.assertTrue(model.canMerge)
end)

test.test("an out-of-guild main shows in history with its date", function()
    local state = setup()
    state.partition:AddHistory(state.playerId, { name = "Bigmain", role = "main", since = START + 2 * 86400,
        reason = "out of guild" })

    local history = rowsOf(state.build(), "history", "logRows")

    test.assertEqual("Bigmain", history[1].name)
    test.assertEqual("Main", history[1].role)
    test.assertEqual("not in the guild", history[1].reason)
    test.assertEqual("since day 2", history[1].dates)
end)

test.test("the panel says when the player is the user's own, through any of their characters", function()
    local addon = load()
    local partition = addon.FellowshipStore.Create({ schemaVersion = 1, guilds = {} })
        :Partition({ name = "Knights", realm = "Area52" })
    partition:RecordCharacter("toolbox-area52", { name = "Toolbox" })
    partition:RecordCharacter("hammer-area52", { name = "Hammer" })
    partition:RecordCharacter("visitor-area52", { name = "Visitor" })
    partition:JoinPlayerOf("hammer-area52", "toolbox-area52", "manual")
    local function build(key, selfKey)
        return addon.PlayerPanelViewModel.Build({
            partition = partition,
            playerId = partition:GetCharacter(key).player,
            normalizer = addon.NameNormalizer.Create(RULES),
            selfKey = selfKey,
        })
    end

    test.assertTrue(build("toolbox-area52", "hammer-area52").isSelf, "logged in on an alt")
    test.assertTrue(build("toolbox-area52", "toolbox-area52").isSelf)
    test.assertFalse(build("visitor-area52", "hammer-area52").isSelf, "someone else")
    test.assertFalse(build("toolbox-area52", "stranger-area52").isSelf, "a character the roster doesn't know")
    test.assertFalse(build("toolbox-area52", nil).isSelf)
end)

test.test("Add alt offers only characters on their own, with level, class, rank and last seen", function()
    local addon = load()
    local partition = addon.FellowshipStore.Create({ schemaVersion = 1, guilds = {} })
        :Partition({ name = "Knights", realm = "Area52" })
    local key
    for _, key in ipairs({ "toolbox-area52", "hammer-area52", "flame-area52", "wort-area52", "named-area52",
        "gone-area52", "pair-area52", "pairalt-area52" })
    do
        partition:RecordCharacter(key, { name = string.gsub(key, "%-area52", ""), classToken = "MAGE", level = 70 })
    end
    partition:JoinPlayerOf("hammer-area52", "toolbox-area52", "manual")
    partition:JoinPlayerOf("pairalt-area52", "pair-area52", "manual")
    partition:SetAlias(partition:GetCharacter("named-area52").player, "Named", "manual")
    partition:MarkDeparted("gone-area52", START)
    local inputs = {
        partition = partition,
        playerId = partition:GetCharacter("toolbox-area52").player,
        normalizer = addon.NameNormalizer.Create(RULES),
        members = {
            ["flame-area52"] = { name = "Flame-Area52", level = 70, classToken = "MAGE", rankName = "Initiate",
                online = true },
            ["wort-area52"] = { name = "Wort-Area52", level = 45, classToken = "DRUID", rankName = "Initiate",
                lastOnline = { days = 4 } },
        },
        className = function(token)
            return token == "MAGE" and "Mage" or "Druid"
        end,
        classColor = function(token)
            return token == "MAGE" and "ff3fc7eb" or nil
        end,
    }

    local all = addon.PlayerPanelViewModel.AltCandidates(inputs, "")
    local names = {}
    local _, entry
    for _, entry in ipairs(all) do
        table.insert(names, entry.name)
    end
    -- Not the player's own, not another player's alt or a named player,
    -- and not a character that left.
    test.assertEqual("Flame, Wort", table.concat(names, ", "))
    test.assertEqual("70 Mage · Initiate", all[1].facts)
    test.assertEqual("ff3fc7eb", all[1].color)
    test.assertEqual("Online", all[1].seen)
    test.assertEqual("45 Druid · Initiate", all[2].facts)
    test.assertEqual("4 days ago", all[2].seen)

    test.assertEqual("Wort", addon.PlayerPanelViewModel.AltCandidates(inputs, "WOR")[1].name)
    test.assertEqual(nil, addon.PlayerPanelViewModel.AltCandidates(inputs, "zzz")[1])

    -- A member gets only characters the add-on knows are theirs.
    inputs.known = function(characterKey)
        return characterKey == "wort-area52"
    end
    all = addon.PlayerPanelViewModel.AltCandidates(inputs, "")
    test.assertEqual(1, #all)
    test.assertEqual("wort-area52", all[1].key)
end)

test.test("the panel is gone when its player no longer exists", function()
    local state = setup()

    local model = state.addon.PlayerPanelViewModel.Build({
        partition = state.partition,
        playerId = 999,
        normalizer = state.addon.NameNormalizer.Create(RULES),
    })

    test.assertEqual(nil, model)
end)

-- Controller: editing a player, as the Guild Roster's panel does ------------

-- `options.onDiscordChanged` as for the controller; `options.profile` the
-- client (Retail by default); `options.officer` makes the user, logged in
-- on the guild's first member, an officer.
local function controllerSetup(_, options)
    options = options or {}
    local world = fixtures.newEnvironment(options.profile or "Retail")
    world.environment.date = function(format, timestamp)
        return os.date("!" .. format, timestamp)
    end
    local addon = test.newAddon(
        "Adapters/ClientProfile.lua",
        "Adapters/WoW.lua",
        "Core/NameNormalizer.lua",
        "Core/NoteParser.lua",
        "Core/FellowshipStore.lua",
        "Core/ReconcileEngine.lua",
        "Core/PlayerService.lua",
        "Core/RosterViewModel.lua",
        "Core/PlayerPanelViewModel.lua",
        "Core/ScanScheduler.lua",
        "Core/RosterController.lua"
    )
    local client = addon.Compatibility.Create(world.environment)
    local database = { schemaVersion = 1, guilds = {} }
    local window = { shown = false }
    function window:IsShown() return self.shown end
    function window:Show() self.shown = true end
    function window:Hide() self.shown = false end
    function window:SetTitle() end
    local controller = addon.RosterController.Create({
        client = client,
        nameRules = client:GetClientProfile().nameRules,
        getDatabase = function() return database end,
        onDiscordChanged = options.onDiscordChanged,
        isDiscordLocked = options.isDiscordLocked,
        onProfileTextChanged = options.onProfileTextChanged,
        isOfficer = function() return options.officer == true end,
    })
    controller:OnSavedDataReady()
    controller:OnRosterUpdate()
    fixtures.runTimers(world)
    controller:UseCurrentGuild()
    return controller, window, client, addon
end

test.test("edits from the panel are manual", function()
    local controller = controllerSetup()
    local partition = controller.current.partition
    local player = partition:GetCharacter("toolbox-area52").player

    controller:SetAlias("toolbox-area52", "Tool Time")
    test.assertEqual("Tool Time", partition:GetPlayer(player).alias)
    test.assertEqual("manual", partition:GetPlayer(player).aliasSource)

    controller:MakeMain("hammer-area52")
    test.assertEqual("hammer-area52", partition:GetPlayer(player).main)
end)

test.test("set discord: an officer's Discord ID goes to guild sync", function()
    local edits = {}
    local controller = controllerSetup(nil, {
        officer = true,
        onDiscordChanged = function(key, text)
            table.insert(edits, { key = key, text = text })
            return { {} }
        end,
    })

    test.assertTrue(controller:SetDiscord("toolbox-area52", "Final Asgard"))

    test.assertEqual(1, #edits)
    test.assertEqual("toolbox-area52", edits[1].key)
    test.assertEqual("Final Asgard", edits[1].text, "capitals and spaces kept")
end)

local profile
for _, profile in ipairs({ "Forever", "Retail" }) do
    -- The second and third members: an alt of the user's player, and
    -- someone else's.
    local alt = fixtures.GUILDS[profile].members[2].name
    local other = fixtures.GUILDS[profile].members[3].name

    test.test(profile .. ": a member may edit only their own player's alias and Discord alias", function()
        local edits = 0
        local aliases = {}
        local controller, _, client = controllerSetup(nil, { profile = profile,
            onDiscordChanged = function()
                edits = edits + 1
                return { {} }
            end,
            onProfileTextChanged = function(_, kind, text)
                table.insert(aliases, kind .. "=" .. text)
                return { {} }
            end })
        local printed
        client.Print = function(_, message) printed = message end
        local _, partition, normalizer = controller:QuietContext()
        local otherKey = normalizer:Key(other)

        test.assertTrue(controller:CanEditPlayer(normalizer:Key(alt)), "their own player")
        test.assertTrue(controller:SetProfileText(normalizer:Key(alt), "discordAlias", "Tool Time"))
        test.assertEqual("discordAlias=Tool Time", table.concat(aliases, ","))
        test.assertFalse(controller:SetDiscord(normalizer:Key(alt), "tool"), "not even their own Discord ID")
        test.assertContains(printed, "only officers can set a Discord ID")

        test.assertFalse(controller:CanEditPlayer(otherKey), "someone else's player")
        test.assertFalse(controller:SetDiscord(otherKey, "spam#1"))
        test.assertFalse(controller:SetProfileText(otherKey, "discordAlias", "Spam"))
        test.assertContains(printed, "That Discord alias wasn't saved")
        test.assertFalse(controller:SetAlias(otherKey, "Spam"))
        test.assertEqual(0, edits, "no Discord ID sent")
        test.assertEqual(1, #aliases, "nothing sent for someone else")
        test.assertEqual(nil, partition:GetPlayer(partition:GetCharacter(otherKey).player).alias)
        test.assertContains(printed, "members can only change their own player")
    end)

    test.test(profile .. ": an officer may edit any player's alias and Discord", function()
        local edits = 0
        local controller = controllerSetup(nil, { profile = profile, officer = true,
            onDiscordChanged = function()
                edits = edits + 1
                return { {} }
            end })
        local _, _, normalizer = controller:QuietContext()
        local otherKey = normalizer:Key(other)

        test.assertTrue(controller:CanEditPlayer(otherKey))
        test.assertTrue(controller:SetDiscord(otherKey, "visitor#1"))
        test.assertTrue(controller:SetAlias(otherKey, "Visi"))
        test.assertEqual(1, edits)
    end)

    test.test(profile .. ": the location and bio are editable for their own player, or by an officer",
        function()
        local sent = {}
        local function record(key, kind, text)
            table.insert(sent, kind .. "=" .. text)
            return { {} }
        end
        local controller, _, client = controllerSetup(nil, { profile = profile,
            onProfileTextChanged = record })
        local printed
        client.Print = function(_, message) printed = message end
        local _, _, normalizer = controller:QuietContext()
        local otherKey = normalizer:Key(other)
        local own = normalizer:Key(alt)

        test.assertTrue(controller:SetProfileText(own, "location", "Ohio"))
        test.assertTrue(controller:SetProfileText(own, "bio", "Healer"))
        test.assertFalse(controller:SetProfileText(otherKey, "bio", "Spam"))
        test.assertEqual("location=Ohio,bio=Healer", table.concat(sent, ","))
        test.assertContains(printed, "That bio wasn't saved: members can only change their own player")

        local officer = controllerSetup(nil, { profile = profile, officer = true, onProfileTextChanged = record })
        test.assertTrue(officer:SetProfileText(otherKey, "bio", "Raider"))
        test.assertEqual("bio=Raider", sent[3])

        -- 251 accented letters fit 500 letters but not 500 bytes.
        test.assertFalse(controller:SetProfileText(own, "bio", string.rep("\195\169", 251)))
        test.assertContains(printed, "longer than 500 bytes")
        test.assertEqual(3, #sent, "nothing sent")
    end)
end

test.test("set discord: a Discord ID another player has isn't saved", function()
    local other = fixtures.GUILDS.Retail.members[3].name
    do
        local officer = true
        local edits = 0
        local controller, _, client = controllerSetup(nil, { officer = officer,
            onDiscordChanged = function()
                edits = edits + 1
                return { {} }
            end })
        local printed
        client.Print = function(_, message) printed = message end
        local _, partition, normalizer = controller:QuietContext()
        local otherKey = normalizer:Key(other)
        partition:SetProfileText(otherKey, "discord", "Visi#1", 100, otherKey)
        -- An alias is no Discord ID, and may be shared.
        partition:SetProfileText(otherKey, "discordAlias", "Zade", 100, otherKey)
        test.assertEqual(nil, controller:DiscordOwner("toolbox-area52", "Zade"))
        local otherPlayer = partition:GetCharacter(otherKey).player

        -- Ignoring case and spaces at either end.
        test.assertEqual(otherPlayer, controller:DiscordOwner("toolbox-area52", " visi#1 ").id)
        test.assertFalse(controller:SetDiscord("toolbox-area52", "VISI#1"))
        test.assertEqual(0, edits)
        test.assertContains(printed, "wasn't saved: it's already on")
        test.assertContains(printed, "can only be on one player")
        -- The player that has it may set it again, and anyone may set another.
        test.assertEqual(nil, controller:DiscordOwner(otherKey, "visi#1"))
        test.assertEqual(nil, controller:DiscordOwner("toolbox-area52", ""))
        test.assertTrue(controller:SetDiscord("toolbox-area52", "tool#1"))
        test.assertEqual(1, edits)
    end
end)

test.test("search players: the pickers match a player's Discord alias and Discord ID", function()
    local controller = controllerSetup(nil, { officer = true })
    local _, partition, normalizer = controller:QuietContext()
    local otherKey = normalizer:Key(fixtures.GUILDS.Retail.members[3].name)
    partition:SetProfileText(otherKey, "discord", "Visi#1", 100, otherKey)
    partition:SetProfileText(otherKey, "discordAlias", "Zelwindran", 100, otherKey)

    local found = controller:SearchPlayers("toolbox-area52", "visi#")
    test.assertEqual(1, #found)
    test.assertEqual(partition:GetCharacter(otherKey).player, found[1].id)
    test.assertTrue(found[1].discordMatched)
    test.assertEqual("Visi#1", found[1].discord)
    test.assertFalse(found[1].aliasMatched)

    found = controller:SearchPlayers("toolbox-area52", "windr")
    test.assertEqual(1, #found)
    test.assertTrue(found[1].discordMatched)
    test.assertEqual("Zelwindran", found[1].discord, "the alias that matched")
end)

test.test("merge into: an officer moves a whole player, alts first; a member can't", function()
    local controller = controllerSetup(nil, { officer = true })
    local _, partition, normalizer = controller:QuietContext()
    local altKey = normalizer:Key(fixtures.GUILDS.Retail.members[2].name)
    local otherKey = normalizer:Key(fixtures.GUILDS.Retail.members[3].name)
    local otherPlayer = partition:GetCharacter(otherKey).player
    test.assertEqual(partition:GetCharacter("toolbox-area52").player, partition:GetCharacter(altKey).player)

    test.assertTrue(controller:MergeInto("toolbox-area52", otherPlayer))
    test.assertEqual(otherPlayer, partition:GetCharacter("toolbox-area52").player)
    test.assertEqual(otherPlayer, partition:GetCharacter(altKey).player)
    test.assertEqual(otherKey, partition:GetPlayer(otherPlayer).main)

    local member, _, memberClient = controllerSetup(nil, {})
    local printed
    memberClient.Print = function(_, message) printed = message end
    local _, memberPartition, memberNormalizer = member:QuietContext()
    local memberOther = memberPartition:GetCharacter(memberNormalizer:Key(fixtures.GUILDS.Retail.members[3].name)).player
    test.assertFalse(member:MergeInto("toolbox-area52", memberOther))
    test.assertContains(printed, "only officers can merge players")
end)

test.test("set discord: a Discord ID the bridge locked can't be typed over or cleared", function()
    local edits = 0
    local controller, _, client = controllerSetup(nil, { officer = true,
        onDiscordChanged = function()
            edits = edits + 1
            return { {} }
        end,
        isDiscordLocked = function(key)
            return key == "toolbox-area52"
        end })
    local printed
    client.Print = function(_, message) printed = message end

    test.assertFalse(controller:SetDiscord("toolbox-area52", "Typed"))
    test.assertFalse(controller:SetDiscord("toolbox-area52", ""))
    test.assertEqual(0, edits)
    test.assertContains(printed, "it was set by the Discord bridge")
    test.assertTrue(controller:SetDiscord("hammer-area52", "Hammer"), "another player's isn't locked")
end)

test.test("set discord: an edit that couldn't be saved is reported", function()
    local controller, _, client = controllerSetup(nil, {
        onDiscordChanged = function() return nil end,
    })
    local printed
    client.Print = function(_, message) printed = message end

    test.assertFalse(controller:SetDiscord("hammer-area52", "tool#1"))

    test.assertTrue(string.find(printed, "wasn't saved", 1, true) ~= nil)
end)

test.test("dates are formatted by the client", function()
    local _, _, client = controllerSetup()

    test.assertEqual("2026-09-21", client:FormatDate(1790000000))
    test.assertEqual("", client:FormatDate(nil))
end)

test.test("player panel: the ad record leads the Log tab, which says so when there's nothing, then History", function()
    local state = setup()
    local asked
    local model = state.build(function(keys)
        asked = keys
        return "Advertised: 12 (3 in last 30 days)"
    end)

    test.assertEqual("log", model.logRows[1].kind)
    test.assertEqual("Advertised: 12 (3 in last 30 days)", model.logRows[1].text)
    test.assertEqual("section", model.rows[1].kind, "nothing logged on the Profile tab")
    -- Every one of the player's characters is asked about.
    test.assertEqual(2, #asked)

    -- Nothing logged: the note, then the Changes and History sections.
    local function onlyEmpty(built)
        return built.logRows[1].kind == "empty" and built.logRows[1].text == "Nothing logged yet"
            and built.logRows[2].kind == "section" and built.logRows[2].text == "Changes"
            and built.logRows[4].kind == "section" and built.logRows[4].text == "History"
    end
    test.assertTrue(onlyEmpty(state.build(function()
        return nil
    end)))
    test.assertTrue(onlyEmpty(state.build()))
    test.assertTrue(onlyEmpty(state.build(function() error("boom") end)))
end)

test.test("player panel: long Log lines wrap instead of being cut off", function()
    local state = setup()
    local long = "Advertised: 12 (3 in last 30 days) in Trade, General and every city channel there is"

    local model = state.build(function()
        return long
    end)

    local lines = rowsOf(model, "log", "logRows")
    test.assertTrue(#lines > 1)
    local index
    for index = 1, #lines do
        test.assertTrue(#lines[index].text <= state.addon.PlayerPanelViewModel.BIO_LINE)
    end
end)

test.test("the bio wraps at spaces to a measured width, never inside a character", function()
    local addon = load()
    -- Each byte measures 5 wide, as in a fixed-width font.
    local function measure(text)
        return #text * 5
    end

    local lines = addon.PlayerPanelViewModel.Wrap("I heal dungeons most evenings", 60, measure)
    test.assertEqual("I heal", lines[1])
    test.assertEqual("dungeons", lines[2])
    test.assertEqual("most", lines[3])
    test.assertEqual("evenings", lines[4])

    -- A word wider than a line is split, keeping each character whole.
    lines = addon.PlayerPanelViewModel.Wrap("ééééé", 20, measure)
    test.assertEqual("éé", lines[1])
    test.assertEqual("éé", lines[2])
    test.assertEqual("é", lines[3])

    -- Malformed text (a byte no character starts with) still gets split,
    -- one byte at a time, never looping forever.
    lines = addon.PlayerPanelViewModel.Wrap("\128\128\128\128\128", 10, measure)
    test.assertEqual("\128\128", lines[1])
    test.assertEqual("\128\128", lines[2])
    test.assertEqual("\128", lines[3])
end)

test.test("a blank line typed in the bio stays; one at the very end doesn't", function()
    local addon = load()
    local lines = addon.PlayerPanelViewModel.Wrap("Healer.\n\nEvenings only.\n", 48)
    test.assertEqual(3, #lines)
    test.assertEqual("Healer.", lines[1])
    test.assertEqual("", lines[2])
    test.assertEqual("Evenings only.", lines[3])
end)

test.test("the panel model wraps the bio with the window's wrapper when given", function()
    local state = setup()
    state.partition:SetProfileText("toolbox-area52", "bio", "Raid lead on weekends", START, "toolbox-area52")

    local model = state.build(nil, function(text)
        return { "[" .. text .. "]" }
    end)

    local about = rowsOf(model, "about", "bioRows")
    test.assertEqual("[Raid lead on weekends]", about[1].text)

    -- The location is wrapped too.
    state.partition:SetProfileText("toolbox-area52", "location", "Stormwind", START, "toolbox-area52")
    about = rowsOf(state.build(nil, function(text)
        return { "[" .. text .. "]" }
    end), "about", "bioRows")
    test.assertEqual("[Stormwind]", about[1].text)
    test.assertEqual("[Raid lead on weekends]", about[2].text)
end)

test.test("the Bio tab shows Discord, Location and Bio headings, each Not set until the player sets it", function()
    local state = setup()

    local model = state.build()
    local function texts(rows)
        local found = {}
        local index
        for index = 1, #rows do
            table.insert(found, rows[index].kind .. ":" .. rows[index].text .. ":" .. tostring(rows[index].field))
        end
        return table.concat(found, "|")
    end
    test.assertEqual("section:Discord:discord|empty:Not set:nil|section:Location:location|empty:Not set:nil"
        .. "|section:Bio:bio|empty:Not set:nil", texts(model.bioRows))
    test.assertEqual(nil, model.location)
    test.assertEqual(nil, model.bio)
    test.assertEqual(0, #rowsOf(model, "about"), "the Profile tab has no About section")

    state.partition:SetProfileText("toolbox-area52", "location", "Stormwind", START, "toolbox-area52")
    state.partition:SetProfileText("toolbox-area52", "bio", "Tank", START, "toolbox-area52")
    model = state.build()
    test.assertEqual("section:Discord:discord|empty:Not set:nil|section:Location:location|about:Stormwind:nil"
        .. "|section:Bio:bio|about:Tank:nil", texts(model.bioRows))
    test.assertEqual("Stormwind", model.location)
    test.assertEqual("Tank", model.bio)

    -- Cleared reads as not set.
    state.partition:SetProfileText("toolbox-area52", "location", "", START + 1, "toolbox-area52")
    model = state.build()
    test.assertEqual(nil, model.location)
    test.assertEqual("empty", model.bioRows[2].kind)
end)

test.test("player panel: the Log tab lists the player's logged changes, newest first, with who made them", function()
    local addon = load()
    local partition = addon.FellowshipStore.Create({ schemaVersion = 1, guilds = {} })
        :Partition({ name = "Knights", realm = "Area52" })
    partition:RecordCharacter("zoll-area52", { name = "Zoll" })
    partition:RecordCharacter("toolbox-area52", { name = "Toolbox" })
    local id = partition:GetCharacter("zoll-area52").player
    partition:LogChange(id, { at = 100, kind = "alias", from = "", to = "Zoll", by = "toolbox-area52", via = "local" })
    partition:LogChange(id, { at = 200, kind = "discord", from = "zoll", to = "ognomicus", by = "toolbox-area52",
        via = "sync" })

    local model = addon.PlayerPanelViewModel.Build({
        partition = partition,
        playerId = id,
        normalizer = addon.NameNormalizer.Create(RULES),
        wrap = function(text)
            return { text }
        end,
    })

    local texts = {}
    local index
    for index = 1, #model.logRows do
        if model.logRows[index].kind == "log" then
            table.insert(texts, model.logRows[index].text)
        end
    end
    test.assertEqual('200: Discord ID changed from "zoll" to "ognomicus", by Toolbox (guild sync)', texts[1])
    test.assertEqual('100: Alias changed from none to "Zoll", by Toolbox (here)', texts[2])
    -- With changes logged, no "nothing logged" line contradicts them.
    for index = 1, #model.logRows do
        test.assertTrue(model.logRows[index].kind ~= "empty" or model.logRows[index].text == "No former characters",
            model.logRows[index].text)
    end
end)
