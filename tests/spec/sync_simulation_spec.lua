local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")
local fakeFrames = require("tests.fake_frames")

-- Several add-on users in one guild, each running the whole add-on in its
-- own fake client, joined by one fake guild add-on channel.

-- Nobody's note says anything, so every relationship comes from sync.
local function guild(realm)
    return {
        name = "Knights of Camelot",
        realm = realm or "Area 52",
        members = {
            { name = "Grandmaster-Area52", class = "WARRIOR", level = 80, rank = 0, rankName = "Guild Master",
                online = true, zone = "Dornogal" },
            { name = "Toolbox-Area52", class = "WARRIOR", level = 80, rank = 1, rankName = "Officer",
                online = true, zone = "Dornogal" },
            { name = "Hammer-Area52", class = "PALADIN", level = 70, rank = 3, rankName = "Member",
                online = true, zone = "Dornogal" },
            { name = "Wrench-Area52", class = "MAGE", level = 60, rank = 3, rankName = "Member",
                online = true, zone = "Dornogal" },
        },
    }
end

-- Logs `playerName` in on a fresh install (or `options.database`), lets the
-- first scan finish, and
-- opens the roster window so organizing works.
local function login(channel, playerName, options)
    options = options or {}
    local world = fixtures.newEnvironment(options.profile or "Retail", {
        addonName = options.addonName,
        database = options.database,
        guild = options.guild or guild(),
        playerName = playerName,
    })
    -- Joined first, so anything sent while logging in is heard.
    fixtures.joinChannel(channel, world)
    fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world)
    -- Guild Recruit's own messages at login (an officer asks for the
    -- recruiting settings) aren't sync traffic, so these specs don't count
    -- them.
    local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")
    local kept = {}
    local index
    for index = 1, #world.sentMessages do
        local _, message = serializer:Deserialize(world.sentMessages[index].text)
        if type(message) ~= "table" or world.addon.GuildRecruit.TYPES[message.t] == nil then
            table.insert(kept, world.sentMessages[index])
        end
    end
    world.sentMessages = kept
    local controller = world.addon.rosterController
    if options.openRoster ~= false then
        test.assertTrue(controller:UseCurrentGuild(), playerName .. " opens the roster")
    end
    return world
end

local function partitionOf(world)
    local _, partition = world.addon.rosterController:QuietContext()
    return partition
end

local function mainOf(world, key)
    local partition = partitionOf(world)
    return partition:GetPlayer(partition:GetCharacter(key).player).main
end

local function playerIdOf(world, key)
    return partitionOf(world):GetCharacter(key).player
end

-- `world` links `alt` as an alt of `main`'s player, through the roster's
-- "Link as alt of..." action. Its user plays both: this install has
-- logged in on them, so a member may link them too.
local function linkAlt(world, alt, main)
    local partition = partitionOf(world)
    partition:RecordOwnCharacter(alt, 1)
    partition:RecordOwnCharacter(main, 1)
    test.assertTrue(world.addon.rosterController:SetMainPlayer(alt, playerIdOf(world, main)))
end

local function aliasOf(world, key)
    local partition = partitionOf(world)
    return partition:GetPlayer(partition:GetCharacter(key).player).alias
end

-- The roster row labeled `label` in `world`'s open window, or nil.
-- The Guild Roster in `world`'s window, opened when it isn't.
local function rosterPage(world)
    if not world.addon.agfWindow:IsOpen() then
        fakeFrames.install(world.environment)
        world.addon.agfWindow:Open("roster")
    end
    return world.addon.rosterPage
end

-- The Guild Roster's card with alias `alias` for the player whose main is
-- `mainName`, or nil.
local function rosterCard(world, alias, mainName)
    local cards = rosterPage(world).view.cards or {}
    local index
    for index = 1, #cards do
        if cards[index].alias == alias and cards[index].mainName == mainName then
            return cards[index]
        end
    end
    return nil
end

local function decode(world, sent)
    local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")
    local ok, message = serializer:Deserialize(sent.text)
    test.assertTrue(ok, "a sent message deserializes")
    return message
end

-- What `world` sent over guild sync v1, leaving out v2's cards (CardSync),
-- which travel alongside until v1 is retired.
local function v1Sent(world)
    local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")
    local sent = {}
    local index
    for index = 1, #world.sentMessages do
        local _, message = serializer:Deserialize(world.sentMessages[index].text)
        if type(message) ~= "table" or message.v ~= world.addon.CardSync.PROTOCOL then
            table.insert(sent, world.sentMessages[index])
        end
    end
    return sent
end


-- Isolation ---------------------------------------------------------------------

test.test("an officer demoted to a member rank no longer has authority", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")
    member.officerRanks[1] = nil

    linkAlt(officer, "hammer-area52", "toolbox-area52")
    fixtures.deliver(channel)

    local store = member.addon.CardStore.Create(partitionOf(member):GetCards())
    test.assertEqual(nil, store:Get("belongs", "hammer-area52"), "a non-officer's card is refused")
end)

test.test("a message from guild sync v1, or of a type this version doesn't know, is ignored without errors",
    function()
        local channel = fixtures.newChannel()
        local officer = login(channel, "Toolbox-Area52")
        local member = login(channel, "Wrench-Area52")
        local printed = #member.messages

        officer.addon.comm:Broadcast({
            v = 1,
            t = "facts",
            facts = {
                { kind = "main", character = "hammer-area52", main = "toolbox-area52", at = officer.time,
                    by = "toolbox-area52" },
            },
        })
        officer.addon.comm:Broadcast({ v = 2, t = "something new" })
        fixtures.deliver(channel)

        test.assertEqual("hammer-area52", mainOf(member, "hammer-area52"))
        test.assertEqual(printed, #member.messages)
    end)

test.test("production and development builds never exchange data", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local devMember = login(channel, "Wrench-Area52", { addonName = "AsgardsGuildFellowshipDev" })

    linkAlt(officer, "hammer-area52", "toolbox-area52")
    fixtures.deliver(channel)

    local store = devMember.addon.CardStore.Create(partitionOf(devMember):GetCards())
    test.assertEqual(nil, store:Get("belongs", "hammer-area52"))
    test.assertEqual("AGFSyncDev", devMember.addon.Identity.commPrefix)
end)

test.test("only guild sync v2 messages are sent", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Hammer-Area52")
    local round
    for round = 1, 10 do
        fixtures.runTimers(officer, 30)
        fixtures.runTimers(member, 30)
        fixtures.deliver(channel)
    end
    linkAlt(officer, "wrench-area52", "toolbox-area52")
    test.assertTrue(officer.addon.rosterController:SetAlias("toolbox-area52", "Tools"))
    test.assertTrue(member.addon.rosterController:SetAlias("hammer-area52", "Hammy"))
    fixtures.deliver(channel)

    -- The one-shot pings (greeted, advertised), LFG and map locations stay
    -- as they are; everything that syncs data is protocol 2.
    local SYNC_V1 = { facts = true, suggest = true, reqs = true, ["reqs-ask"] = true,
        ticks = true, ["ticks-ask"] = true, config = true, ["ask-config"] = true, ["welcome-config"] = true,
        ["ask-welcome-config"] = true, welcomed = true, logdigest = true, logentries = true,
        ["slowmode-config"] = true, ["ask-slowmode-config"] = true,
        resync = true, ["resync-ask"] = true }
    local worlds = { officer, member }
    local index, sentIndex
    for index = 1, #worlds do
        for sentIndex = 1, #worlds[index].sentMessages do
            local message = decode(worlds[index], worlds[index].sentMessages[sentIndex])
            test.assertFalse(SYNC_V1[message.t] == true, "sent " .. tostring(message.t))
            if message.t == "cards" or message.t == "digest" then
                test.assertEqual(2, message.v)
            end
        end
    end
end)

-- Catching up at login -------------------------------------------------------

local function logOff(channel, world)
    local index
    for index = #channel.worlds, 1, -1 do
        if channel.worlds[index] == world then
            table.remove(channel.worlds, index)
        end
    end
    world.channel = nil
end


test.test("probe greet counts the guildmates online whose add-on was heard this session, and the user", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    local wrench = login(channel, "Wrench-Area52")
    local function probed()
        local printed = #hammer.messages
        fixtures.slash(hammer, "probe greet")
        return table.concat(hammer.messages, "\n", printed + 1)
    end
    test.assertTrue(string.find(probed(), "counting you: 1", 1, true) ~= nil)

    -- Toolbox and Wrench announce; Grandmaster is online without the add-on.
    fixtures.runTimers(officer, 60)
    fixtures.runTimers(wrench, 60)
    fixtures.deliver(channel)
    hammer.addon.guildGreet.store():SetGreetWeight({ weight = 2, at = hammer.time })

    local shown = probed()
    test.assertTrue(string.find(shown, "counting you: 3", 1, true) ~= nil, shown)
    test.assertTrue(string.find(shown, "New prompts wait 5.0 seconds longer", 1, true) ~= nil, shown)

    -- Wrench goes into a dungeon: no longer counted, so no extra wait.
    wrench.inInstance = "party"
    fixtures.runTimers(wrench, 30)
    fixtures.deliver(channel)
    shown = probed()
    test.assertTrue(string.find(shown, "counting you: 2", 1, true) ~= nil, shown)
    test.assertTrue(string.find(shown, "No extra wait", 1, true) ~= nil, shown)

    -- A reload forgets who was heard until they're heard again.
    local reloaded = login(channel, "Hammer-Area52", { database = hammer.database })
    local printed = #reloaded.messages
    fixtures.slash(reloaded, "probe greet")
    shown = table.concat(reloaded.messages, "\n", printed + 1)
    test.assertTrue(string.find(shown, "counting you: 1", 1, true) ~= nil, shown)
end)

-- `name` leaves `world`'s guild, and a full scan of its roster notices.
local function leaveGuild(world, name)
    local members = world.guild.members
    local index
    for index = #members, 1, -1 do
        if members[index].name == name then
            table.remove(members, index)
        end
    end
    world.addon.rosterController.scheduler:RequestFull(true)
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world, 1000)
end

-- What `/agf sync` printed in `world`.
local function syncStatus(world)
    local printed = #world.messages
    fixtures.slash(world, "sync")
    local lines = {}
    local index
    for index = printed + 1, #world.messages do
        table.insert(lines, world.messages[index])
    end
    return table.concat(lines, "\n")
end

test.test("/agf sync and the Guild Roster show when this client last synced", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Hammer-Area52")
    local page = rosterPage(member)

    local status = syncStatus(member)
    test.assertContains(status, "Not synced yet.")
    test.assertEqual("Not synced yet · 0 requests waiting · No official roster yet", page.view.sync)
    test.assertContains(status, "Requests waiting for an officer's add-on: 0.")
    test.assertContains(status, "Your guild has no official roster yet.")

    linkAlt(officer, "wrench-area52", "toolbox-area52")
    fixtures.deliver(channel)
    page:Update()
    test.assertEqual("Synced just now · 0 requests waiting · No official roster yet", page.view.sync,
        "the Roster updates as data arrives")
    member.time = member.time + 300
    test.assertContains(syncStatus(member), "Synced 5 minutes ago.")

    member.inCombat = true
    test.assertContains(syncStatus(member), "Guild sync is paused while you're in combat")
end)

-- Guild sync v2 ------------------------------------------------------------------

test.test("an officer's roster edit travels as a card, and a member on cards builds its roster from it", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")
    fixtures.deliver(channel)
    -- The member's guild already has its official roster (see Migration),
    -- and the member's own old link isn't on any card.
    partitionOf(member):GetCards().origin = { guild = { v = "grandmaster-area52", t = 1, a = "grandmaster-area52",
        g = 1 } }
    partitionOf(member):JoinPlayerOf("grandmaster-area52", "wrench-area52", "manual")

    linkAlt(officer, "hammer-area52", "toolbox-area52")
    fixtures.deliver(channel)

    local store = member.addon.CardStore.Create(partitionOf(member):GetCards())
    test.assertEqual("toolbox-area52", store:Value("belongs", "hammer-area52"))
    test.assertEqual("toolbox-area52", mainOf(member, "hammer-area52"))
    test.assertEqual("grandmaster-area52", mainOf(member, "grandmaster-area52"), "no card links the guild master")
    test.assertEqual("toolbox-area52", partitionOf(member):GetPlayer(playerIdOf(member, "hammer-area52")).identity)
end)

test.test("a member who logs in after an officer's card catches up through a guildmate, and probe sync shows it",
    function()
        local channel = fixtures.newChannel()
        local officer = login(channel, "Toolbox-Area52")
        local hammer = login(channel, "Hammer-Area52")
        linkAlt(officer, "hammer-area52", "toolbox-area52")
        fixtures.deliver(channel)
        logOff(channel, officer)

        local wrench = login(channel, "Wrench-Area52")
        local store = wrench.addon.CardStore.Create(partitionOf(wrench):GetCards())
        test.assertEqual(nil, store:Value("belongs", "hammer-area52"))
        local round
        for round = 1, 6 do
            fixtures.runTimers(wrench, 30)
            fixtures.deliver(channel)
            fixtures.runTimers(hammer, 5)
            fixtures.deliver(channel)
        end
        test.assertEqual("toolbox-area52", store:Value("belongs", "hammer-area52"), "relayed by Hammer")

        local printed = #wrench.messages
        fixtures.slash(wrench, "probe sync")
        local lines = {}
        local index
        for index = printed + 1, #wrench.messages do
            table.insert(lines, wrench.messages[index])
        end
        local text = table.concat(lines, "\n")
        test.assertContains(text, "Guild sync v2 probe:")
        test.assertContains(text, "Tier 1: 1 card")
        test.assertContains(text, "Origin: none, the guild has no official roster yet")
        test.assertContains(text, "Waiting requests: 0")
    end)

test.test("the first officer's add-on to catch up publishes the official roster, and members follow it", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")
    -- The officer's own v1 roster, from before guild sync v2.
    partitionOf(officer):JoinPlayerOf("hammer-area52", "toolbox-area52", "manual")
    local round
    for round = 1, 8 do
        fixtures.runTimers(officer, 15)
        fixtures.runTimers(member, 15)
        fixtures.deliver(channel)
    end

    local store = member.addon.CardStore.Create(partitionOf(member):GetCards())
    test.assertEqual("toolbox-area52", store:Get("origin", "guild").a)
    test.assertEqual("toolbox-area52", store:Value("belongs", "hammer-area52"))
    test.assertEqual("toolbox-area52", mainOf(member, "hammer-area52"))
    test.assertContains(syncStatus(member), "Your guild has an official roster.")
end)

test.test("a member's alias shows waiting, an officer's add-on saves it, and the member is told", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")
    local round
    for round = 1, 8 do
        fixtures.runTimers(officer, 15)
        fixtures.runTimers(member, 15)
        fixtures.deliver(channel)
    end
    local page = rosterPage(member)

    test.assertTrue(member.addon.rosterController:SetAlias("wrench-area52", "Sparky"))
    test.assertEqual("Sparky", aliasOf(member, "wrench-area52"))
    test.assertContains(syncStatus(member), "Requests waiting for an officer's add-on: 1.")
    page:Update()
    local card = rosterCard(member, "Sparky", "Wrench")
    test.assertEqual("Sparky ⏳", card.name, "marked on the member's own roster")

    local printed = #member.messages
    for round = 1, 4 do
        fixtures.deliver(channel)
        fixtures.runTimers(officer, 2)
        fixtures.runTimers(member, 2)
    end
    local store = officer.addon.CardStore.Create(partitionOf(officer):GetCards())
    test.assertEqual("Sparky", store:Value("alias", "wrench-area52"))
    test.assertEqual("toolbox-area52", store:Get("alias", "wrench-area52").a)
    local told = {}
    local index
    for index = printed + 1, #member.messages do
        table.insert(told, member.messages[index])
    end
    test.assertContains(table.concat(told, "\n"), "Saved to the guild: Alias: Sparky.")
    test.assertContains(syncStatus(member), "Requests waiting for an officer's add-on: 0.")
    page:Update()
    test.assertEqual("Sparky", rosterCard(member, "Sparky", "Wrench").name, "official now")

    -- An officer's own edit is direct: no request.
    local sent = #officer.sentMessages
    test.assertTrue(officer.addon.rosterController:SetAlias("toolbox-area52", "The Tool"))
    for index = sent + 1, #officer.sentMessages do
        local message = decode(officer, officer.sentMessages[index])
        local cardIndex
        for cardIndex = 1, #(message.c or {}) do
            test.assertFalse(message.c[cardIndex].k == "request", "no request from an officer")
        end
    end
    test.assertEqual("The Tool", store:Value("alias", "toolbox-area52"))
end)

test.test("on cards, an officer's add-on applies a note changed after launch, and shows the note to clear", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")
    -- A note from before launch is never a request.
    officer.guild.members[3].note = "Alias: Hammy"
    member.guild.members[3].note = "Alias: Hammy"
    fixtures.fire(officer, "GUILD_ROSTER_UPDATE")
    fixtures.fire(member, "GUILD_ROSTER_UPDATE")
    local round
    for round = 1, 8 do
        fixtures.runTimers(officer, 15)
        fixtures.runTimers(member, 15)
        fixtures.deliver(channel)
    end
    local store = officer.addon.CardStore.Create(partitionOf(officer):GetCards())
    -- v1 read it into the roster before launch, so it's official as
    -- converted roster data; as a request it was skipped.
    test.assertEqual(officer.addon.CardRules.CONVERTED_TIME, store:Get("alias", "hammer-area52").t)
    test.assertContains(store:Value("receipt", "hammer-area52|alias|note"), "skipped:")

    -- Wrench writes a request in their own note.
    officer.guild.members[4].note = "Raids Fridays. Alias: Sparky"
    member.guild.members[4].note = "Raids Fridays. Alias: Sparky"
    fixtures.fire(officer, "GUILD_ROSTER_UPDATE")
    fixtures.fire(member, "GUILD_ROSTER_UPDATE")
    for round = 1, 4 do
        fixtures.runTimers(officer, 15)
        fixtures.runTimers(member, 15)
        fixtures.deliver(channel)
    end

    test.assertEqual("Sparky", store:Value("alias", "wrench-area52"))
    test.assertEqual("Sparky", aliasOf(member, "wrench-area52"))
    test.assertEqual(officer.addon.CardRules.CONVERTED_TIME, store:Get("alias", "hammer-area52").t,
        "the launch note never applies as a request")
    test.assertEqual(nil, officer.addon.guildNoteOverlay.rowFor("Hammer-Area52"), "nothing to clear")
    local row = officer.addon.guildNoteOverlay.rowFor("Wrench-Area52")
    test.assertEqual("Note should now read: Raids Fridays.", row.label .. row.suggested)
    test.assertContains(table.concat(row.problems, "\n"), "alias: Sparky - saved to the guild")
    test.assertEqual(nil, member.addon.guildNoteOverlay.rowFor("Wrench-Area52"), "members see nothing")
    -- Only officers' add-ons write receipts.
    local memberStore = member.addon.CardStore.Create(partitionOf(member):GetCards())
    memberStore:Each("receipt", function(card)
        test.assertEqual("toolbox-area52", card.a)
    end)
end)

test.test("a new officer whose guild's only officer left is asked once to adopt, and one click does it", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Hammer-Area52")
    fakeFrames.install(member.environment)
    partitionOf(officer):JoinPlayerOf("wrench-area52", "toolbox-area52", "manual")
    local round
    for round = 1, 8 do
        fixtures.runTimers(officer, 15)
        fixtures.runTimers(member, 15)
        fixtures.deliver(channel)
    end
    local store = member.addon.CardStore.Create(partitionOf(member):GetCards())
    test.assertEqual("toolbox-area52", store:Get("belongs", "wrench-area52").a)

    -- The officer (and the guild master) leave; Hammer is made an officer.
    logOff(channel, officer)
    local hammer
    local index
    for index = 1, #member.guild.members do
        if member.guild.members[index].name == "Hammer-Area52" then
            hammer = member.guild.members[index]
        end
    end
    hammer.rank = 1
    hammer.rankName = "Officer"
    leaveGuild(member, "Grandmaster-Area52")
    leaveGuild(member, "Toolbox-Area52")
    for round = 1, 6 do
        fixtures.runTimers(member, 15)
        fixtures.deliver(channel)
    end

    local prompt = member.addon.adoptPrompt
    test.assertTrue(prompt:IsShown(), "asked to adopt")
    prompt:Answer(true)
    test.assertFalse(prompt:IsShown())
    local adopted = store:Get("belongs", "wrench-area52")
    test.assertEqual("hammer-area52", adopted.a)
    test.assertEqual("toolbox-area52", adopted.d)
    -- Once: a later scan doesn't ask again.
    fixtures.fire(member, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(member, 1000)
    test.assertFalse(prompt:IsShown())
end)

test.test("an officer's requirement edit goes out as a card, and the old ask and answer are never sent", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Hammer-Area52")
    local round
    for round = 1, 10 do
        fixtures.runTimers(officer, 30)
        fixtures.runTimers(member, 30)
        fixtures.deliver(channel)
    end

    local ok, why = officer.addon.promotions.add(3, "Raid twice", false)
    test.assertTrue(ok, tostring(why))
    fixtures.deliver(channel)

    local function sentTypes(world)
        local types = {}
        local index
        for index = 1, #world.sentMessages do
            local message = decode(world, world.sentMessages[index])
            types[message.t] = true
            local cardIndex
            for cardIndex = 1, #(message.c or {}) do
                types["card:" .. message.c[cardIndex].k] = true
            end
        end
        return types
    end
    local sent = sentTypes(officer)
    test.assertTrue(sent["card:rankreq"], "a requirement card")
    test.assertFalse(sent["reqs"] == true or sent["reqs-ask"] == true, "no old requirements messages")
    test.assertFalse(sentTypes(member)["reqs-ask"] == true, "members don't ask either")
    local requirements = member.addon.RankRequirements.Create(partitionOf(member):GetRankRequirements())
    test.assertEqual("Raid twice", requirements:Items(3)[1].label)
end)

test.test("a batch with no roster cards refreshes the views without rebuilding; a roster card rebuilds", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Hammer-Area52")
    local round
    for round = 1, 10 do
        fixtures.runTimers(officer, 30)
        fixtures.runTimers(member, 30)
        fixtures.deliver(channel)
    end
    local counters, controller = member.addon.PerfCounters, member.addon.rosterController
    test.assertTrue(member.addon.RosterCards.Create(partitionOf(member), member.addon.CardStore.Create(
        partitionOf(member):GetCards())):Active(), "the member's roster is built from cards")
    local rebuilds, skipped = counters.Get("rosterRebuilds"), counters.Get("rebuildsSkipped")
    local revision = controller.dataRevision

    -- A requirement card can't change the roster.
    test.assertTrue(officer.addon.promotions.add(3, "Raid twice", false))
    fixtures.deliver(channel)

    local requirements = member.addon.RankRequirements.Create(partitionOf(member):GetRankRequirements())
    test.assertEqual("Raid twice", requirements:Items(3)[1].label, "stored")
    test.assertEqual(rebuilds, counters.Get("rosterRebuilds"), "no rebuild")
    test.assertEqual(skipped + 1, counters.Get("rebuildsSkipped"))
    test.assertTrue(controller.dataRevision > revision, "the views refresh")

    -- A roster card rebuilds, and the Log credits its author and relay.
    linkAlt(officer, "wrench-area52", "toolbox-area52")
    fixtures.deliver(channel)

    test.assertEqual(rebuilds + 1, counters.Get("rosterRebuilds"))
    test.assertEqual("toolbox-area52", mainOf(member, "wrench-area52"))
    local changes = partitionOf(member):GetChanges(playerIdOf(member, "wrench-area52"))
    local entry = changes[#changes]
    test.assertTrue(entry ~= nil, "logged")
    test.assertEqual("toolbox-area52", entry.by)
    test.assertEqual("sync", entry.via)
    test.assertEqual("Toolbox-Area52", entry.relay)
end)

test.test("the Welcome mail and who was welcomed travel as officer cards, with no old config or welcomed sent", function()
    local channel = fixtures.newChannel()
    local leader = login(channel, "Grandmaster-Area52")
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Hammer-Area52")
    fixtures.deliver(channel)

    test.assertTrue(officer.addon.guildWelcome:Set({ subject = "Welcome!", body = "Hi there", on = true }))
    test.assertTrue(officer.addon.guildWelcome:Welcomed("wrench-area52", officer.time))
    fixtures.deliver(channel)

    test.assertEqual("Welcome!", member.addon.guildWelcome:Subject(), "carried to a member")
    test.assertEqual("Hi there", leader.addon.guildWelcome:Body())
    test.assertTrue(leader.addon.guildWelcome:IsOn())
    test.assertTrue(leader.addon.guildWelcome:IsWelcomed("wrench-area52"), "not welcomed again by another officer")
    local types = {}
    local index
    for index = 1, #officer.sentMessages do
        types[decode(officer, officer.sentMessages[index]).t] = true
    end
    test.assertFalse(types["welcome-config"] == true, "no welcome-config")
    test.assertFalse(types["welcomed"] == true, "no welcomed message")
    test.assertTrue(types["cards"])
end)

test.test("discord: a bridged guild line verifies its player, the officer's add-on anchors and locks it, "
    .. "and a new Discord name replaces it in the Guild Log", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")
    -- Caught up, with the official roster published.
    local round
    for round = 1, 8 do
        fixtures.runTimers(officer, 15)
        fixtures.runTimers(member, 15)
        fixtures.deliver(channel)
    end
    local function bridged(world, name)
        fixtures.fire(world, "CHAT_MSG_GUILD", "hi from Discord", name, "", "", "", "", 0, 0, "", 0, 900, "", 0,
            false, false, false, false, { fromDiscord = true, globalName = name, userID = "0x02E1A",
                lastOnlineGUID = "Player-1", lastOnlineName = "Hammer-Area52" })
    end

    -- A member's add-on sees it first; the officer's applies the anchor.
    bridged(member, "FinalAsgard")
    fixtures.deliver(channel)
    fixtures.runTimers(officer, 5)
    fixtures.deliver(channel)
    local _, partition = officer.addon.rosterController:QuietContext()
    local hammer = partition:GetCharacter("hammer-area52").player
    test.assertEqual("FinalAsgard", (partition:PlayerProfileText(hammer, "discord")))
    local memberPartition = partitionOf(member)
    test.assertEqual("FinalAsgard",
        (memberPartition:PlayerProfileText(memberPartition:GetCharacter("hammer-area52").player, "discord")),
        "the member's add-on hears it back")
    test.assertTrue(officer.addon.rosterController:SetDiscord("hammer-area52", "Typed") == false,
        "the ID is locked")

    -- The member changes their Discord name.
    bridged(officer, "FinalAsgard2")
    test.assertEqual("FinalAsgard2", (partition:PlayerProfileText(hammer, "discord")))
    local log = officer.addon.rosterController:PlayerGuildLog(partition:GetCharacter("hammer-area52").player)
    local found = false
    local index
    for index = 1, #(log and log.entries or {}) do
        local entry = log.entries[index].entry
        if entry.type == "discord" and entry.from == "FinalAsgard" and entry.to == "FinalAsgard2" then
            found = true
        end
    end
    test.assertTrue(found, "the Guild Log says so")
end)

test.test("discord: the officer's add-on links a lone character the anchored member is seen on, and logs it",
    function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")
    local round
    for round = 1, 8 do
        fixtures.runTimers(officer, 15)
        fixtures.runTimers(member, 15)
        fixtures.deliver(channel)
    end
    local function bridged(world, linked)
        fixtures.fire(world, "CHAT_MSG_GUILD", "hi", "FinalAsgard", "", "", "", "", 0, 0, "", 0, 900, "", 0,
            false, false, false, false, { fromDiscord = true, globalName = "FinalAsgard", userID = "0x02E1A",
                lastOnlineGUID = "Player-1", lastOnlineName = linked })
    end
    bridged(officer, "Hammer-Area52")
    local partition = partitionOf(officer)
    local hammer = partition:GetCharacter("hammer-area52").player

    -- Seen next on Wrench, alone in its own player.
    bridged(member, "Wrench-Area52")
    fixtures.deliver(channel)
    fixtures.runTimers(officer, 5)
    fixtures.deliver(channel)
    test.assertEqual(hammer, partition:GetCharacter("wrench-area52").player, "linked as an alt")
    test.assertEqual("hammer-area52", partition:GetPlayer(hammer).main, "the main never changes")
    test.assertEqual(hammer, partitionOf(member):GetCharacter("wrench-area52").player, "everyone hears it")
    local log = officer.addon.rosterController:PlayerGuildLog(hammer)
    local found = false
    local index
    for index = 1, #(log and log.entries or {}) do
        local entry = log.entries[index].entry
        if entry.type == "discord-link" and entry.character == "wrench-area52" then
            found = true
        end
    end
    test.assertTrue(found, "the Guild Log says so")
end)

test.test("discord: splitting a bridge-linked alt off moves the Discord identity to the side the officer picks",
    function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")
    local round
    for round = 1, 8 do
        fixtures.runTimers(officer, 15)
        fixtures.runTimers(member, 15)
        fixtures.deliver(channel)
    end
    local function bridged(world, linked)
        fixtures.fire(world, "CHAT_MSG_GUILD", "hi", "FinalAsgard", "", "", "", "", 0, 0, "", 0, 900, "", 0,
            false, false, false, false, { fromDiscord = true, globalName = "FinalAsgard", userID = "0x02E1A",
                lastOnlineGUID = "Player-1", lastOnlineName = linked })
    end
    bridged(officer, "Hammer-Area52")
    bridged(officer, "Wrench-Area52")
    local partition = partitionOf(officer)
    test.assertEqual(partition:GetCharacter("hammer-area52").player, partition:GetCharacter("wrench-area52").player)

    fakeFrames.install(officer.environment)
    test.assertTrue(officer.addon.agfWindow:Open())
    local page = officer.addon.rosterPage
    local asked = page.options.discordSplit("wrench-area52")
    test.assertEqual("FinalAsgard", asked.discordId)
    page.options.onDetach("wrench-area52", "character")
    fixtures.deliver(channel)

    local wrench = partition:GetCharacter("wrench-area52").player
    local hammer = partition:GetCharacter("hammer-area52").player
    test.assertFalse(wrench == hammer)
    test.assertEqual("FinalAsgard", (partition:PlayerProfileText(wrench, "discord")))
    test.assertEqual(nil, (partition:PlayerProfileText(hammer, "discord")))
    local memberPartition = partitionOf(member)
    test.assertEqual("FinalAsgard", (memberPartition:PlayerProfileText(
        memberPartition:GetCharacter("wrench-area52").player, "discord")), "everyone hears it")

    -- Seen on Wrench again: no re-link.
    bridged(officer, "Wrench-Area52")
    test.assertFalse(partition:GetCharacter("wrench-area52").player == partition:GetCharacter("hammer-area52").player)
end)

test.test("discord: an officer demoted after the split question splits nothing, and is asked again", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")
    local round
    for round = 1, 8 do
        fixtures.runTimers(officer, 15)
        fixtures.runTimers(member, 15)
        fixtures.deliver(channel)
    end
    local function bridged(linked)
        fixtures.fire(officer, "CHAT_MSG_GUILD", "hi", "FinalAsgard", "", "", "", "", 0, 0, "", 0, 900, "", 0,
            false, false, false, false, { fromDiscord = true, globalName = "FinalAsgard", userID = "0x02E1A",
                lastOnlineGUID = "Player-1", lastOnlineName = linked })
    end
    bridged("Hammer-Area52")
    bridged("Wrench-Area52")
    local partition = partitionOf(officer)
    local hammer = partition:GetCharacter("hammer-area52").player
    test.assertEqual(hammer, partition:GetCharacter("wrench-area52").player)
    fakeFrames.install(officer.environment)
    test.assertTrue(officer.addon.agfWindow:Open())
    local page = officer.addon.rosterPage
    test.assertEqual("FinalAsgard", page.options.discordSplit("wrench-area52").discordId)

    officer.addon.officerAuthority.IsOfficer = function()
        return false
    end
    test.assertFalse(page.options.onDetach("wrench-area52", "character"))

    test.assertEqual(hammer, partition:GetCharacter("wrench-area52").player, "nothing splits")
    test.assertTrue(page.options.discordSplit("wrench-area52").officersOnly, "asked again, they're told to ask one")
end)

-- Linked guilds ---------------------------------------------------------------------

local function ironVanguard()
    return {
        name = "Iron Vanguard",
        realm = "Area 52",
        members = {
            { name = "Anvil-Area52", class = "WARRIOR", level = 80, rank = 0, rankName = "Warlord",
                online = true, zone = "Dornogal" },
            { name = "Forge-Area52", class = "MAGE", level = 80, rank = 1, rankName = "Captain",
                online = true, zone = "Dornogal" },
            { name = "Ember-Area52", class = "PALADIN", level = 70, rank = 3, rankName = "Recruit",
                online = true, zone = "Dornogal" },
        },
    }
end

-- `step` seconds a round (15 by default); a short step lets a catch-up's
-- replies arrive inside its answer window.
local function settle(channel, worlds, rounds, step)
    local round, index
    for round = 1, rounds or 8 do
        for index = 1, #worlds do
            fixtures.runTimers(worlds[index], step or 15)
        end
        fixtures.deliver(channel)
    end
end

-- Every character's guild, and whether it's in one, as `world` holds them:
-- "key=guild" for the in-guild ones, sorted.
local function fellowshipRoster(world)
    local partition = partitionOf(world)
    local lines = {}
    partition:EachCharacter(function(key, character)
        if character.departed == nil then
            table.insert(lines, key .. "=" .. tostring(partition:GuildOf(key)))
        end
    end)
    table.sort(lines)
    return table.concat(lines, ", ")
end

local function moveCharacter(name, from, to)
    local index
    for index = #from.guild.members, 1, -1 do
        if from.guild.members[index].name == name then
            table.insert(to.guild.members, table.remove(from.guild.members, index))
        end
    end
end

test.test("linked guilds: two guilds' add-ons meet on the Fellowship channel, end with the same roster, unlink "
    .. "and link again",
    function()
        local channel = fixtures.newChannel()
        -- Guild A's officer, and guild B's, on their own accounts; and B's
        -- Guild Master on A's officer's account (an officer with a character
        -- in each guild), through whom the two first meet.
        local a = login(channel, "Toolbox-Area52")
        local b = login(channel, "Forge-Area52", { guild = ironVanguard() })
        local bridge = login(channel, "Anvil-Area52", { guild = ironVanguard(), database = a.database })
        local worlds = { a, b, bridge }
        settle(channel, worlds)
        test.assertEqual(nil, a.addon.fellowship.network:Channel(), "a single guild never joins a channel")
        -- A requirement A's officer set before linking, naming no guild.
        test.assertTrue(a.addon.promotions.add(2, "Raid before linking", false))

        test.assertTrue(a.addon.fellowship.add("Iron Vanguard"))
        test.assertTrue(b.addon.fellowship.add("Knights of Camelot"))
        settle(channel, worlds, 2)
        -- Next time A's officer's add-on looks (a scan), it finds B's listing
        -- on its account.
        a.addon.fellowship.refresh()
        bridge.addon.fellowship.refresh()
        settle(channel, worlds, 2)
        a.addon.fellowship.refresh()
        b.addon.fellowship.refresh()
        settle(channel, worlds, 90, 2)

        local joined = a.addon.fellowship.network:Channel()
        test.assertTrue(joined ~= nil, "A joined the Fellowship's channel")
        test.assertEqual(joined, b.addon.fellowship.network:Channel(), "B joined the same one")
        test.assertEqual(joined, bridge.addon.fellowship.network:Channel())
        test.assertTrue(a.passwords[joined] ~= nil, "with its password")
        -- B's officer sees A's requirement from before the link.
        local labels = {}
        b.addon.promotions.picked = "Knights of Camelot"
        local items = b.addon.promotions.editor(2).items
        b.addon.promotions.picked = nil
        local itemIndex
        for itemIndex = 1, #items do
            table.insert(labels, items[itemIndex].label)
        end
        test.assertEqual("Raid before linking", table.concat(labels, ","))

        -- Each guild's membership went out as it linked; one that went out
        -- before the other guild joined the channel came by catching up.
        local expected = "anvil-area52=Iron Vanguard, ember-area52=Iron Vanguard, forge-area52=Iron Vanguard, "
            .. "grandmaster-area52=Knights of Camelot, hammer-area52=Knights of Camelot, "
            .. "toolbox-area52=Knights of Camelot, wrench-area52=Knights of Camelot"
        test.assertEqual(expected, fellowshipRoster(a))
        test.assertEqual(expected, fellowshipRoster(b))
        local page = rosterPage(a)
        page:Update()
        test.assertContains(page.view.header, "7 players in 2 guilds")
        -- Each card carries its guild's tag; the Guild filter lists both.
        local tags = {}
        local cardIndex
        for cardIndex = 1, #page.view.cards do
            tags[page.view.cards[cardIndex].mainName] = page.view.cards[cardIndex].guildTag
        end
        test.assertEqual("IV", tags.Forge)
        test.assertEqual("KOC", tags.Toolbox)
        test.assertEqual(2, #page.view.guilds)

        -- A player is one player across guilds: B's officer names Forge's
        -- player, and A's add-on takes it from an officer of a linked guild.
        test.assertTrue(b.addon.rosterController:UseCurrentGuild())
        test.assertTrue(b.addon.rosterController:SetAlias("forge-area52", "Smith"))
        settle(channel, worlds, 2)
        test.assertEqual("Smith", aliasOf(a, "forge-area52"))

        -- A note in B naming a main in A: B's officer's add-on links it, and
        -- A takes the link from an officer of a linked guild. A member of
        -- B is no officer here.
        -- Toolbox's note in A confirms it, as alt links from notes need.
        local index
        for index = 1, #b.guild.members do
            if b.guild.members[index].name == "Ember-Area52" then
                b.guild.members[index].note = ">Toolbox"
            end
        end
        for index = 1, #a.guild.members do
            if a.guild.members[index].name == "Toolbox-Area52" then
                a.guild.members[index].note = "Confirm: Ember"
            end
        end
        leaveGuild(a, "Nobody-Area52")
        settle(channel, worlds, 4)
        leaveGuild(b, "Nobody-Area52")
        settle(channel, worlds, 4)
        test.assertEqual(mainOf(a, "toolbox-area52"), mainOf(a, "ember-area52"), "Ember is Toolbox's alt in A")
        test.assertTrue(a.addon.officerAuthority:IsOfficer("forge-area52"), "B's officer counts in A")
        test.assertFalse(a.addon.officerAuthority:IsOfficer("ember-area52"), "B's member doesn't")
        test.assertFalse(b.addon.officerAuthority:IsOfficer("hammer-area52"),
            "A's member isn't judged by B's ranks")

        -- Rank management works on one guild at a time: A's officer picks
        -- B and adds a requirement to B's Recruits. It reaches B's add-ons
        -- over the channel, in B's requirements alone.
        local promotions = a.addon.promotions
        local function names(view)
            local list = {}
            local rowIndex
            for rowIndex = 1, #view.rows do
                table.insert(list, view.rows[rowIndex].name)
            end
            table.sort(list)
            return table.concat(list, ",")
        end
        local function countAt(addon, rank)
            local ranks = addon.promotions.rankList() or {}
            local rankIndex
            for rankIndex = 1, #ranks do
                if ranks[rankIndex].rank == rank then
                    return ranks[rankIndex].count
                end
            end
            return nil
        end
        test.assertFalse(string.find(names(promotions.players("", "all")), "Smith", 1, true) ~= nil,
            "our guild's players only")
        promotions.picked = "Iron Vanguard"
        -- Forge goes by Smith; Ember is Toolbox's alt, so Toolbox's player
        -- is up in B too, judged on Ember.
        test.assertEqual("Anvil,Smith,Toolbox", names(promotions.players("", "all")))
        test.assertEqual("Promotes to Veteran in Iron Vanguard", promotions.editor(3).nextText)
        test.assertTrue(promotions.add(3, "Raided once", false))
        -- At least rank X in guild G: Ember's player (Toolbox, an officer in
        -- A) meets "Officer in Knights of Camelot", not the Guild Master's.
        local ranksOfA = a.addon.promotions.rankNamesOf("Knights of Camelot", true)
        test.assertTrue(promotions.automated(3, "guild-rank", true, 1, "Knights of Camelot"))
        local function guildRankItem()
            local status = a.addon.PromotionPolicy.Evaluate(promotions.inputs(true), "ember-area52")
            local itemIndex
            for itemIndex = 1, #status.items do
                if status.items[itemIndex].kind == "guild-rank" then
                    return status.items[itemIndex]
                end
            end
        end
        test.assertEqual(ranksOfA[2] .. " in Knights of Camelot", guildRankItem().label)
        test.assertTrue(guildRankItem().met)
        test.assertTrue(promotions.automated(3, "guild-rank", true, 0, "Knights of Camelot"))
        test.assertFalse(guildRankItem().met)
        test.assertEqual(ranksOfA[1] .. " in Knights of Camelot", guildRankItem().label, "Due's waiting text")
        -- Placement: B's Recruits may have no alts there; Toolbox's player
        -- has Ember. The flag is worked out, never stored.
        test.assertEqual(0, promotions.placement("", nil).count)
        test.assertTrue(promotions.setPlacement(3, "alts", 0))
        local ranksOfB = promotions.rankNamesOf("Iron Vanguard", false)
        local placed = promotions.placement("", nil)
        test.assertEqual(1, placed.count)
        test.assertEqual("1 alt in Iron Vanguard; " .. ranksOfB[4] .. " allows 0", placed.rows[1].reason)
        test.assertEqual("IV", placed.rows[1].tag)
        test.assertEqual(0, promotions.placement("", "Knights of Camelot").count)
        test.assertEqual(0, promotions.placement("nobody", nil).count)
        test.assertEqual(0, promotions.placementRules().ranks[4].alts)
        -- While browsing, A's officer sees the flag on the Roster; a member
        -- of A on the same account sees none.
        local function flagOf(world)
            local cards = rosterPage(world).view.cards or {}
            local cardIndex
            for cardIndex = 1, #cards do
                if cards[cardIndex].mainName == "Toolbox" then
                    return cards[cardIndex].flag
                end
            end
        end
        rosterPage(a):Update()
        test.assertEqual("1 alt in Iron Vanguard; " .. ranksOfB[4] .. " allows 0.", flagOf(a))
        local member = login(channel, "Hammer-Area52", { database = a.database })
        test.assertTrue(member.addon.fellowship.roster() ~= nil, "linked there too")
        test.assertEqual(nil, flagOf(member), "only officers see flags")
        promotions.picked = nil
        test.assertEqual(0, countAt(a.addon, 3), "not in our guild's requirements")
        settle(channel, worlds, 4)
        test.assertEqual(2, countAt(b.addon, 3), "B's add-on has both")
        test.assertFalse(promotions.onRankPage(promotions.snooze, "hammer-area52") == nil)
        promotions.picked = "Iron Vanguard"
        local ok, why = promotions.onRankPage(promotions.snooze, "ember-area52")
        promotions.picked = nil
        test.assertFalse(ok)
        test.assertContains(why, "log in to a character in Iron Vanguard")

        -- Ember moves from B to A: B's add-ons see it leave, then A's see it
        -- arrive.
        moveCharacter("Ember-Area52", b, a)
        bridge.guild.members = b.guild.members
        leaveGuild(b, "Nobody-Area52")
        leaveGuild(bridge, "Nobody-Area52")
        settle(channel, worlds, 2)
        test.assertFalse(string.find(fellowshipRoster(b), "ember", 1, true) ~= nil, "gone from B for now")
        fixtures.runTimers(a, 60)
        leaveGuild(a, "Nobody-Area52")
        settle(channel, worlds, 4)
        expected = "anvil-area52=Iron Vanguard, ember-area52=Knights of Camelot, forge-area52=Iron Vanguard, "
            .. "grandmaster-area52=Knights of Camelot, hammer-area52=Knights of Camelot, "
            .. "toolbox-area52=Knights of Camelot, wrench-area52=Knights of Camelot"
        test.assertEqual(expected, fellowshipRoster(a))
        test.assertEqual(expected, fellowshipRoster(b))
        -- `/agf probe channel` measures the channel: its messages come back.
        local printed = #a.messages
        fixtures.slash(a, "probe channel")
        fixtures.deliver(channel)
        fixtures.runTimers(a, a.addon.FellowshipNetwork.PROBE_SECONDS)
        local probe = table.concat(a.messages, "\n", printed + 1)
        test.assertContains(probe, "sent " .. a.addon.FellowshipNetwork.PROBE_COUNT .. " probe messages")
        test.assertContains(probe, "Heard back " .. a.addon.FellowshipNetwork.PROBE_COUNT .. " of them")

        -- B's officer unlinks A. Both sides keep everything; the other
        -- guild's characters are Not in a linked guild, and the channel is
        -- left.
        local function inGuild(world)
            local partition, keys, count = partitionOf(world), {}, 0
            partition:EachCharacter(function(key)
                count = count + 1
                if partition:IsInGuild(key) then
                    table.insert(keys, key)
                end
            end)
            table.sort(keys)
            return table.concat(keys, ","), count
        end
        local _, heldByA = inGuild(a)
        local _, heldByB = inGuild(b)
        test.assertTrue(b.addon.fellowship.list("Knights of Camelot", false))
        settle(channel, worlds, 2)
        for worldIndex = 1, #worlds do
            worlds[worldIndex].addon.fellowship.refresh()
        end
        settle(channel, worlds, 4)
        test.assertEqual(nil, a.addon.fellowship.roster(), "A is a single guild again")
        test.assertEqual(nil, b.addon.fellowship.roster())
        test.assertEqual(nil, a.addon.fellowship.network:Channel(), "A left the channel")
        test.assertEqual(nil, b.addon.fellowship.network:Channel(), "B left it")
        local ofA, countA = inGuild(a)
        local ofB, countB = inGuild(b)
        test.assertEqual("ember-area52,grandmaster-area52,hammer-area52,toolbox-area52,wrench-area52", ofA)
        test.assertEqual("anvil-area52,forge-area52", ofB)
        test.assertEqual(heldByA, countA, "A deleted nothing")
        test.assertEqual(heldByB, countB, "B deleted nothing")
        test.assertEqual("Smith", aliasOf(a, "forge-area52"), "B's player keeps its alias in A")
        test.assertEqual("Iron Vanguard", partitionOf(a):GuildOf("forge-area52"))
        page = rosterPage(a)
        page:Update()
        test.assertFalse(string.find(page.view.header, "guilds", 1, true) ~= nil, "no Fellowship count")

        -- Listed again: the same characters come back, none twice. (The
        -- worlds' clocks ran apart above; servers agree on the time.)
        local latest = 0
        for worldIndex = 1, #worlds do
            latest = math.max(latest, worlds[worldIndex].time)
        end
        for worldIndex = 1, #worlds do
            fixtures.runTimers(worlds[worldIndex], latest - worlds[worldIndex].time)
        end
        test.assertTrue(b.addon.fellowship.list("Knights of Camelot", true))
        settle(channel, worlds, 2)
        for worldIndex = 1, #worlds do
            worlds[worldIndex].addon.fellowship.refresh()
        end
        -- Each catches up afresh on the channel; nothing is published by
        -- hand.
        settle(channel, worlds, 90, 2)
        test.assertTrue(a.addon.fellowship.network:Channel() ~= nil, "back on the channel")
        test.assertEqual(expected, fellowshipRoster(a))
        test.assertEqual(expected, fellowshipRoster(b))
        ofA, countA = inGuild(a)
        test.assertEqual(heldByA, countA, "no duplicates")
        test.assertEqual(7, select(2, string.gsub(ofA, "[^,]+", "")), "every character counts again")
        test.assertEqual("Smith", aliasOf(a, "forge-area52"))
        test.assertEqual(mainOf(a, "toolbox-area52"), mainOf(a, "ember-area52"), "links kept through it all")

        for worldIndex = 1, #worlds do
            local index
            for index = 1, #worlds[worldIndex].messages do
                test.assertFalse(string.find(worlds[worldIndex].messages[index], "failed", 1, true) ~= nil,
                    worlds[worldIndex].messages[index])
            end
        end
    end)

-- Guild Log compaction ------------------------------------------------------------

test.test("two officers' add-ons compact Guild Log copies and end with the same officers' checksums", function()
    local channel = fixtures.newChannel()
    local gm = login(channel, "Grandmaster-Area52")
    local tool = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    settle(channel, { gm, tool, hammer }, 20, 30)

    -- Copies of one promotion, as add-ons before v1.3.1 shared them: each
    -- officer holds some.
    local GuildLog = gm.addon.GuildLog
    local _, _, normalizer = gm.addon.rosterController:QuietContext()
    local wrench, gmKey, toolKey = normalizer:Key("Wrench-Area52"), normalizer:Key("Grandmaster-Area52"),
        normalizer:Key("Toolbox-Area52")
    local q = math.floor(gm.time / 3600) * 3600 - 3 * 86400
    local function card(at, author, extra)
        local entry = { type = "promote", character = wrench, actor = toolKey, toRank = 2, fromRank = 3,
            rankName = "Veteran", at = at, tolerance = 7200, source = "log" }
        local field, value
        for field, value in pairs(extra or {}) do
            entry[field] = value
        end
        return GuildLog.CardFor(entry, author, q + 3 * 3600)
    end
    local kept = card(q, toolKey)
    local copied = card(q + 3600, gmKey)
    local lesser = GuildLog.CardFor({ type = "promote", character = wrench, actor = toolKey, toRank = 2,
        at = q + 7200, tolerance = 7200, source = "log" }, toolKey, q + 3 * 3600)
    local richer = card(q + 1800, gmKey, { actorName = "Toolbox-Area52" })
    local function hold(world, cards)
        local store = world.addon.CardStore.Create(partitionOf(world):GetCards())
        local index
        for index = 1, #cards do
            test.assertTrue(store:Merge(cards[index]))
        end
    end
    hold(gm, { kept, copied, richer })
    hold(tool, { copied, lesser })

    -- Both reload, compact what they hold, and catch up with each other.
    logOff(channel, gm)
    logOff(channel, tool)
    gm = login(channel, "Grandmaster-Area52", { database = gm.database })
    tool = login(channel, "Toolbox-Area52", { database = tool.database })
    -- A second at a time, so each answer is heard within its window.
    settle(channel, { gm, tool, hammer }, 400, 1)

    local function officersDigest(world)
        local store = world.addon.CardStore.Create(partitionOf(world):GetCards())
        local digest = world.addon.CardDigest.Of(store:List({ "logentry", "tick" }))
        return table.concat(digest.piles, ",")
    end
    local function holds(world, held)
        return world.addon.CardStore.Create(partitionOf(world):GetCards()):Get("logentry", held.s) ~= nil
    end
    test.assertEqual(officersDigest(gm), officersDigest(tool))
    local _, world
    for _, world in ipairs({ gm, tool }) do
        test.assertTrue(holds(world, kept), "the better time")
        test.assertTrue(holds(world, richer), "the copy with the actor's name")
        test.assertFalse(holds(world, copied), "a bare copy")
        test.assertFalse(holds(world, lesser), "a copy holding less")
    end
    test.assertTrue(gm.addon.PerfCounters.Get("logCompacted") >= 1)
    -- A member's add-on never holds the officers' cards.
    test.assertEqual(nil, next(partitionOf(hammer):GetCards().logentry or {}))
end)
