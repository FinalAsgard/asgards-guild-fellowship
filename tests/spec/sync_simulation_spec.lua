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

local function newWindow()
    local window = { shown = false }
    function window:IsShown()
        return self.shown
    end
    function window:Show()
        self.shown = true
    end
    function window:Hide()
        self.shown = false
    end
    function window:SetTitle() end
    function window:SetConflicts(rows)
        self.conflicts = rows
        return true
    end
    function window:ShowReview(model)
        self.review = model
        return true
    end
    function window:HideReview()
        self.review = nil
    end
    return window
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
    controller.createWindow = function()
        return newWindow()
    end
    if options.openRoster ~= false then
        test.assertTrue(controller:Toggle(), playerName .. " opens the roster")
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

test.test("an officer's edit reaches every online member and only sends main links", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    local wrench = login(channel, "Wrench-Area52")
    -- The officer's first scan shared the guild's tracking-start mark.
    fixtures.deliver(channel)
    officer.sentMessages = {}

    linkAlt(officer, "hammer-area52", "toolbox-area52")
    fixtures.deliver(channel)

    test.assertEqual("toolbox-area52", mainOf(hammer, "hammer-area52"))
    test.assertEqual("toolbox-area52", mainOf(wrench, "hammer-area52"))
    test.assertEqual("toolbox-area52", mainOf(officer, "hammer-area52"))

    test.assertEqual(1, #v1Sent(officer))
    local sent = v1Sent(officer)[1]
    test.assertEqual("AGFSync", sent.prefix)
    test.assertEqual("GUILD", sent.distribution)
    test.assertEqual("BULK", sent.priority)
    local message = decode(officer, sent)
    test.assertEqual(1, message.v)
    test.assertEqual("facts", message.t)
    local key
    for key in pairs(message) do
        test.assertTrue(key == "v" or key == "t" or key == "facts", "message field " .. tostring(key))
    end
    -- Hammer's former single-character player and the officer's player.
    test.assertEqual(2, #message.facts)
    local index
    for index = 1, #message.facts do
        for key in pairs(message.facts[index]) do
            test.assertTrue(key == "kind" or key == "character" or key == "main" or key == "at" or key == "by",
                "fact field " .. tostring(key))
        end
        test.assertEqual("toolbox-area52", message.facts[index].by)
    end
end)

test.test("make this the main and detach reach members too", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")
    linkAlt(officer, "hammer-area52", "toolbox-area52")
    linkAlt(officer, "wrench-area52", "toolbox-area52")
    fixtures.deliver(channel)

    test.assertTrue(officer.addon.rosterController:MakeMain("hammer-area52"))
    fixtures.deliver(channel)
    test.assertEqual("hammer-area52", mainOf(member, "toolbox-area52"))
    test.assertEqual("hammer-area52", mainOf(member, "wrench-area52"))

    test.assertTrue(officer.addon.rosterController:Detach("wrench-area52"))
    fixtures.deliver(channel)
    test.assertEqual("wrench-area52", mainOf(member, "wrench-area52"))
    test.assertEqual(1, #partitionOf(member):CharactersOf(playerIdOf(member, "wrench-area52")))
    test.assertEqual("hammer-area52", mainOf(member, "toolbox-area52"))
end)

test.test("a member's own edit is only a suggestion, and facts by a non-officer or from the future are ignored", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    local wrench = login(channel, "Wrench-Area52")

    linkAlt(hammer, "wrench-area52", "hammer-area52")
    test.assertEqual(1, #v1Sent(hammer))
    test.assertEqual("suggest", decode(hammer, v1Sent(hammer)[1]).t)
    -- And a guild sync v2 link request, for account mates to prove.
    local request = decode(hammer, hammer.sentMessages[#hammer.sentMessages]).c[1]
    test.assertEqual("request", request.k)
    test.assertEqual("hammer-area52|link|wrench-area52", request.s)
    test.assertEqual("wrench-area52=hammer-area52", request.v)
    test.assertEqual("hammer-area52", mainOf(hammer, "wrench-area52"))
    fixtures.deliver(channel)
    test.assertEqual("wrench-area52", mainOf(officer, "wrench-area52"), "a suggestion changes nothing by itself")

    hammer.addon.comm:Broadcast({
        v = 1,
        t = "facts",
        facts = {
            -- A member naming themselves as author has no authority.
            { kind = "main", character = "wrench-area52", main = "hammer-area52", at = hammer.time, by = "hammer-area52" },
            -- An officer's name on a fact dated a day ahead would beat
            -- every real edit until then.
            { kind = "main", character = "wrench-area52", main = "hammer-area52", at = hammer.time + 86400,
                by = "toolbox-area52" },
        },
    })
    fixtures.deliver(channel)

    test.assertEqual("wrench-area52", mainOf(wrench, "wrench-area52"))
    test.assertEqual("wrench-area52", mainOf(officer, "wrench-area52"))
end)

test.test("when two officers disagree, the newest edit wins everywhere", function()
    local channel = fixtures.newChannel()
    local leader = login(channel, "Grandmaster-Area52")
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")

    -- The guild master's edit is newer, but it's sent and delivered first.
    leader.time = leader.time + 60
    linkAlt(leader, "hammer-area52", "grandmaster-area52")
    linkAlt(officer, "hammer-area52", "toolbox-area52")
    fixtures.deliver(channel)

    test.assertEqual("grandmaster-area52", mainOf(leader, "hammer-area52"))
    test.assertEqual("grandmaster-area52", mainOf(officer, "hammer-area52"))
    test.assertEqual("grandmaster-area52", mainOf(member, "hammer-area52"))
end)

test.test("an officer demoted to a member rank no longer has authority", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")
    member.officerRanks[1] = nil

    linkAlt(officer, "hammer-area52", "toolbox-area52")
    fixtures.deliver(channel)

    test.assertEqual("hammer-area52", mainOf(member, "hammer-area52"))
end)

test.test("a message from another protocol version is ignored without errors", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")
    local printed = #member.messages

    officer.addon.comm:Broadcast({
        v = 2,
        t = "facts",
        facts = {
            { kind = "main", character = "hammer-area52", main = "toolbox-area52", at = officer.time, by = "toolbox-area52" },
        },
    })
    officer.addon.comm:Broadcast({ v = 1, t = "something new" })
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

    test.assertEqual("hammer-area52", mainOf(devMember, "hammer-area52"))
    test.assertEqual("AGFSyncDev", devMember.addon.Identity.commPrefix)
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

-- Lets a minute pass for `world`, so its announcement goes out.
local function announce(world)
    local sent = #v1Sent(world)
    fixtures.runTimers(world, 60)
    local v1 = v1Sent(world)
    test.assertEqual(sent + 1, #v1, "one announcement")
    test.assertEqual("digest", decode(world, v1[#v1]).t)
end

-- The messages `world` sent from the `from`-th on, decoded.
local function sentSince(world, from)
    local messages = {}
    local index
    for index = from + 1, #world.sentMessages do
        table.insert(messages, decode(world, world.sentMessages[index]))
    end
    return messages
end

test.test("an officer's edit reaches a member who logs in after the officer logged off", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    linkAlt(officer, "hammer-area52", "toolbox-area52")
    officer.addon.rosterController:SetAlias("hammer-area52", "The Tool")
    fixtures.deliver(channel)
    logOff(channel, officer)

    local wrench = login(channel, "Wrench-Area52")
    test.assertEqual(0, #wrench.sentMessages, "nothing is sent at login")
    test.assertEqual("hammer-area52", mainOf(wrench, "hammer-area52"))
    announce(wrench)
    fixtures.deliver(channel)
    -- Hammer, a member, answers after a short random wait.
    fixtures.runTimers(hammer, 5)
    fixtures.deliver(channel)

    test.assertEqual("toolbox-area52", mainOf(wrench, "hammer-area52"))
    test.assertEqual("The Tool", aliasOf(wrench, "hammer-area52"))
    test.assertTrue(rosterCard(wrench, "The Tool", "Toolbox") ~= nil, "the roster shows the relayed data")
    local v1 = v1Sent(hammer)
    local reply = decode(hammer, v1[#v1])
    test.assertEqual("facts", reply.t)
    test.assertEqual("wrench-area52", reply.re)
end)

test.test("members who already agree exchange only the announcement", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    local wrench = login(channel, "Wrench-Area52")
    linkAlt(officer, "hammer-area52", "toolbox-area52")
    fixtures.deliver(channel)
    local before = { #v1Sent(officer), #v1Sent(hammer), #v1Sent(wrench) }

    announce(hammer)
    fixtures.deliver(channel)
    fixtures.runTimers(officer, 5)
    fixtures.runTimers(wrench, 5)
    fixtures.deliver(channel)

    test.assertEqual(before[1], #v1Sent(officer))
    test.assertEqual(before[2] + 1, #v1Sent(hammer))
    test.assertEqual(before[3], #v1Sent(wrench))
end)

test.test("one answer is sent per announcement, whoever sends it", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    local wrench = login(channel, "Wrench-Area52")
    linkAlt(officer, "wrench-area52", "toolbox-area52")
    fixtures.deliver(channel)
    logOff(channel, officer)
    local before = { #hammer.sentMessages, #wrench.sentMessages }

    local leader = login(channel, "Grandmaster-Area52")
    announce(leader)
    fixtures.deliver(channel)
    -- Whoever's wait ends first answers; the other hears it and stays quiet.
    fixtures.runTimers(hammer, 5)
    fixtures.deliver(channel)
    fixtures.runTimers(wrench, 5)
    fixtures.deliver(channel)

    local replies = 0
    local index
    local messages = sentSince(hammer, before[1])
    for index = 1, #messages do
        replies = replies + ((messages[index].v == 1 and messages[index].re == "grandmaster-area52") and 1 or 0)
    end
    messages = sentSince(wrench, before[2])
    for index = 1, #messages do
        replies = replies + ((messages[index].v == 1 and messages[index].re == "grandmaster-area52") and 1 or 0)
    end
    test.assertEqual(1, replies)
    test.assertEqual("toolbox-area52", mainOf(leader, "wrench-area52"))
end)

test.test("a relayed answer naming a non-officer author or dated in the future is refused", function()
    local channel = fixtures.newChannel()
    local hammer = login(channel, "Hammer-Area52")
    local wrench = login(channel, "Wrench-Area52")

    announce(wrench)
    hammer.addon.comm:Broadcast({
        v = 1,
        t = "facts",
        re = "wrench-area52",
        buckets = { 1 },
        facts = {
            { kind = "main", character = "wrench-area52", main = "hammer-area52", at = hammer.time, by = "hammer-area52" },
            { kind = "alias", character = "wrench-area52", alias = "Forged", at = hammer.time + 86400,
                by = "toolbox-area52" },
        },
    })
    fixtures.deliver(channel)

    test.assertEqual("wrench-area52", mainOf(wrench, "wrench-area52"))
    test.assertEqual(nil, aliasOf(wrench, "wrench-area52"))
end)

-- Forgeries ---------------------------------------------------------------------

-- `world` sends a facts message claiming `facts`, as a forger would.
local function relay(world, facts)
    world.addon.comm:Broadcast({ v = 1, t = "facts", facts = facts })
end

test.test("a forged relay is corrected for every member once the officer it names is online", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    local wrench = login(channel, "Wrench-Area52")
    linkAlt(officer, "wrench-area52", "toolbox-area52")
    fixtures.deliver(channel)
    logOff(channel, officer)

    -- With the officer away, Hammer relays an edit in the officer's name.
    relay(hammer, { { kind = "main", character = "wrench-area52", main = "hammer-area52", at = hammer.time + 10,
        by = "toolbox-area52" } })
    fixtures.deliver(channel)
    test.assertEqual("hammer-area52", mainOf(wrench, "wrench-area52"), "nobody can tell yet")

    -- The officer comes back: their announcement shows Wrench's data differs,
    -- Wrench's answer carries the forgery, and the officer corrects it.
    fixtures.joinChannel(channel, officer)
    officer.time = wrench.time + 60
    local printed = #officer.messages
    officer.addon.syncSession:Announce()
    fixtures.deliver(channel)
    fixtures.runTimers(hammer, 5)
    fixtures.runTimers(wrench, 5)
    fixtures.deliver(channel)
    fixtures.runTimers(officer, 5)
    fixtures.deliver(channel)

    test.assertEqual("toolbox-area52", mainOf(wrench, "wrench-area52"))
    test.assertEqual("toolbox-area52", mainOf(hammer, "wrench-area52"))
    test.assertEqual("toolbox-area52", mainOf(officer, "wrench-area52"))
    local warned = false
    local index
    for index = printed + 1, #officer.messages do
        warned = warned or string.find(officer.messages[index], "in your name that you never made", 1, true) ~= nil
    end
    test.assertTrue(warned, "the officer is warned")
    local log = partitionOf(officer):GetForgeries()
    test.assertEqual(1, #log)
    test.assertTrue(log[1].relayedBy == "hammer-area52" or log[1].relayedBy == "wrench-area52",
        "logged with the character that relayed it")
end)

test.test("a forged relay while the officer is online is corrected at once", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    local wrench = login(channel, "Wrench-Area52")
    test.assertTrue(officer.addon.rosterController:SetAlias("toolbox-area52", "The Tool"))
    fixtures.deliver(channel)

    relay(hammer, { { kind = "alias", character = "toolbox-area52", alias = "Fool", at = hammer.time + 10,
        by = "toolbox-area52" } })
    fixtures.deliver(channel)
    fixtures.deliver(channel)

    test.assertEqual("The Tool", aliasOf(wrench, "toolbox-area52"))
    test.assertEqual("The Tool", aliasOf(officer, "toolbox-area52"))
    local log = partitionOf(officer):GetForgeries()
    test.assertEqual("hammer-area52", log[1].relayedBy)

    -- The officer can see what was caught.
    local printed = #officer.messages
    fixtures.slash(officer, "probe forgeries")
    local shown = table.concat(officer.messages, "\n", printed + 1)
    test.assertTrue(string.find(shown, "from hammer-area52: alias of toolbox-area52, alias \"Fool\"", 1, true)
        ~= nil, shown)
end)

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
    announce(officer)
    announce(wrench)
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

test.test("a member's acting main for the officer's linked player isn't taken for a forgery", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local wrench = login(channel, "Wrench-Area52")
    linkAlt(officer, "hammer-area52", "grandmaster-area52")
    test.assertTrue(officer.addon.rosterController:SetAlias("grandmaster-area52", "Gramps"))
    fixtures.deliver(channel)
    logOff(channel, officer)

    -- While the officer is away, the main leaves and Wrench's add-on makes
    -- the alt the acting main.
    leaveGuild(wrench, "Grandmaster-Area52")
    test.assertEqual("hammer-area52", mainOf(wrench, "hammer-area52"))

    -- The officer is back before their own scan noticed: Wrench's answer
    -- carries the officer's stamps with the acting main.
    fixtures.joinChannel(channel, officer)
    officer.time = wrench.time + 60
    local printed = #officer.messages
    officer.addon.syncSession:Announce()
    local round
    for round = 1, 4 do
        fixtures.deliver(channel)
        fixtures.runTimers(wrench, 5)
        fixtures.runTimers(officer, 5)
    end

    local index
    for index = printed + 1, #officer.messages do
        test.assertEqual(nil, string.find(officer.messages[index], "never made", 1, true), "no forgery warning")
    end
    test.assertEqual(nil, partitionOf(officer):GetForgeries())
    test.assertEqual("hammer-area52", mainOf(wrench, "hammer-area52"), "the acting main isn't reverted")
    test.assertEqual("Gramps", aliasOf(wrench, "hammer-area52"))
end)

-- Aliases ---------------------------------------------------------------------

test.test("an officer's alias shows in members' roster and chat tags", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")
    linkAlt(officer, "hammer-area52", "toolbox-area52")

    test.assertTrue(officer.addon.rosterController:SetAlias("hammer-area52", "The Tool"))
    fixtures.deliver(channel)

    test.assertEqual("The Tool", aliasOf(member, "hammer-area52"))
    test.assertTrue(rosterCard(member, "The Tool", "Toolbox") ~= nil, "the roster shows the synced alias")
    local tag = member.addon.chatAnnotator:TagFor("Hammer-Area52")
    test.assertEqual("The Tool", tag.text)
    test.assertEqual("alias", tag.kind)

    local v1 = v1Sent(officer)
    local sent = decode(officer, v1[#v1])
    test.assertEqual(1, #sent.facts)
    test.assertEqual("alias", sent.facts[1].kind)
    test.assertEqual("toolbox-area52", sent.facts[1].character)
    test.assertEqual("The Tool", sent.facts[1].alias)
end)

test.test("an officer clearing an alias clears it for members", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")
    officer.addon.rosterController:SetAlias("hammer-area52", "Hammy")
    fixtures.deliver(channel)
    test.assertEqual("Hammy", aliasOf(member, "hammer-area52"))

    test.assertTrue(officer.addon.rosterController:SetAlias("hammer-area52", ""))
    fixtures.deliver(channel)

    test.assertEqual(nil, aliasOf(member, "hammer-area52"))
    test.assertEqual(nil, member.addon.chatAnnotator:TagFor("Hammer-Area52"))
end)

test.test("a member's own alias is only a suggestion", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")

    test.assertTrue(member.addon.rosterController:SetAlias("wrench-area52", "Sparky"))
    fixtures.deliver(channel)

    local v1 = v1Sent(member)
    test.assertEqual(1, #v1)
    test.assertEqual("suggest", decode(member, v1[1]).t)
    -- And a guild sync v2 request, in the member's name.
    local request = decode(member, member.sentMessages[#member.sentMessages])
    test.assertEqual("request", request.c[1].k)
    test.assertEqual("wrench-area52|alias", request.c[1].s)
    test.assertEqual("wrench-area52=Sparky", request.c[1].v)
    test.assertEqual("Sparky", aliasOf(member, "wrench-area52"))
    test.assertEqual(nil, aliasOf(officer, "wrench-area52"))
end)

test.test("when two officers set different aliases, the newest wins everywhere", function()
    local channel = fixtures.newChannel()
    local leader = login(channel, "Grandmaster-Area52")
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")

    leader.time = leader.time + 60
    leader.addon.rosterController:SetAlias("hammer-area52", "Newer")
    officer.addon.rosterController:SetAlias("hammer-area52", "Older")
    fixtures.deliver(channel)

    test.assertEqual("Newer", aliasOf(leader, "hammer-area52"))
    test.assertEqual("Newer", aliasOf(officer, "hammer-area52"))
    test.assertEqual("Newer", aliasOf(member, "hammer-area52"))
end)

test.test("an alias set after a main change lands on the right player", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52")
    linkAlt(officer, "hammer-area52", "toolbox-area52")
    fixtures.deliver(channel)

    test.assertTrue(officer.addon.rosterController:MakeMain("hammer-area52"))
    test.assertTrue(officer.addon.rosterController:SetAlias("toolbox-area52", "Smith"))
    fixtures.deliver(channel)

    test.assertEqual("hammer-area52", mainOf(member, "toolbox-area52"))
    test.assertEqual("Smith", aliasOf(member, "toolbox-area52"))
    test.assertEqual("Smith", aliasOf(member, "hammer-area52"))
    test.assertEqual(nil, aliasOf(member, "wrench-area52"))
end)

test.test("a member holding a stale link doesn't hand one player's alias to another, or pass it on", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local stale = login(channel, "Hammer-Area52")
    local wrench = login(channel, "Wrench-Area52")
    fixtures.deliver(channel)
    -- On Hammer's install, Wrench wrongly sits in the Grandmaster's player.
    partitionOf(stale):JoinPlayerOf("wrench-area52", "grandmaster-area52", "manual")

    -- The officer names Wrench's player and links Hammer to it, then names
    -- the Grandmaster's. Hammer's link (named before Wrench's) arrives first.
    test.assertTrue(officer.addon.rosterController:SetAlias("wrench-area52", "Wrenchy"))
    linkAlt(officer, "hammer-area52", "wrench-area52")
    officer.time = officer.time + 60
    test.assertTrue(officer.addon.rosterController:SetAlias("grandmaster-area52", "Gramps"))
    fixtures.deliver(channel)

    -- The Grandmaster's player is left alone; Wrench and Hammer are a
    -- player of their own.
    test.assertEqual("wrench-area52", mainOf(stale, "hammer-area52"))
    test.assertEqual("grandmaster-area52", mainOf(stale, "grandmaster-area52"))
    test.assertEqual("Gramps", aliasOf(stale, "grandmaster-area52"))
    test.assertTrue(aliasOf(stale, "wrench-area52") ~= "Gramps", "the Grandmaster's alias stays with them")

    -- Hammer's next sync catches up on Wrench's alias, and passes nothing
    -- wrong on.
    announce(stale)
    fixtures.deliver(channel)
    fixtures.runTimers(officer, 5)
    fixtures.runTimers(wrench, 5)
    fixtures.deliver(channel)
    fixtures.deliver(channel)
    test.assertEqual("Wrenchy", aliasOf(stale, "wrench-area52"))
    test.assertEqual("Wrenchy", aliasOf(wrench, "wrench-area52"))
    test.assertEqual("Gramps", aliasOf(wrench, "grandmaster-area52"))
    test.assertEqual("Wrenchy", aliasOf(officer, "wrench-area52"))

    -- Probing the player shows its alias's stamp and what changed.
    local printed = #stale.messages
    fixtures.slash(stale, "probe player Wrenchy")
    local shown = table.concat(stale.messages, "\n", printed + 1)
    test.assertTrue(string.find(shown, 'Player Wrench, alias "Wrenchy"', 1, true) ~= nil, shown)
    test.assertTrue(string.find(shown, "Alias stamped", 1, true) ~= nil, shown)
    test.assertTrue(string.find(shown, 'Alias changed from none to "Wrenchy", by Toolbox (guild sync)', 1, true)
        ~= nil, shown)
end)

test.test("a link an older version's takeover changed under the officer's stamp is corrected at the next sync", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local stale = login(channel, "Hammer-Area52")
    fixtures.deliver(channel)
    linkAlt(officer, "wrench-area52", "toolbox-area52")
    fixtures.deliver(channel)
    test.assertEqual("toolbox-area52", mainOf(stale, "wrench-area52"))
    -- On Hammer's install an older version moved Wrench into the
    -- Grandmaster's player, keeping the officer's stamp on the link: the
    -- officer's data isn't newer, so newest-wins never fixes it.
    partitionOf(stale):JoinPlayerOf("wrench-area52", "grandmaster-area52", "sync")
    local at, by = partitionOf(stale):GetMainStamp("wrench-area52")
    test.assertEqual(partitionOf(officer):GetMainStamp("wrench-area52"), at)
    test.assertEqual("toolbox-area52", by)

    -- Hammer's next catch-up: the officer answers, Hammer sends back its
    -- different copy under the same stamp, and the officer, whose ledger
    -- says what it wrote, sends its link again, stamped newer.
    local printed = #officer.messages
    announce(stale)
    fixtures.deliver(channel)
    fixtures.runTimers(officer, 5)
    fixtures.deliver(channel)
    fixtures.deliver(channel)
    fixtures.runTimers(officer, 5)
    fixtures.deliver(channel)

    test.assertEqual("toolbox-area52", mainOf(stale, "wrench-area52"))
    test.assertEqual("toolbox-area52", mainOf(officer, "wrench-area52"))
    test.assertTrue((partitionOf(stale):GetMainStamp("wrench-area52")) > at)
    -- It isn't reported as a forgery.
    local shown = table.concat(officer.messages, "\n", printed + 1)
    test.assertTrue(string.find(string.lower(shown), "forg", 1, true) == nil, shown)
end)

-- Upgrading from before sync --------------------------------------------------

-- Saved data from before guild sync (schema 1): Hammer linked to Toolbox
-- and the player named "Tools" by hand, Wrench seeded from the roster.
local function legacyDatabase()
    return {
        schemaVersion = 1,
        guilds = {
            ["Knights of Camelot-Area52"] = {
                characters = {
                    ["toolbox-area52"] = { player = 1, source = "roster" },
                    ["hammer-area52"] = { player = 1, source = "manual" },
                    ["wrench-area52"] = { player = 2, source = "roster" },
                },
                players = {
                    [1] = { main = "toolbox-area52", alias = "Tools", aliasSource = "manual" },
                    [2] = { main = "wrench-area52" },
                },
                nextPlayerId = 3,
            },
        },
    }
end

test.test("an upgraded officer's edits from before sync reach members", function()
    local channel = fixtures.newChannel()
    local member = login(channel, "Wrench-Area52")
    local officer = login(channel, "Toolbox-Area52", { database = legacyDatabase() })
    fixtures.deliver(channel)

    test.assertEqual(4, officer.database.schemaVersion)
    test.assertEqual("toolbox-area52", mainOf(member, "hammer-area52"))
    test.assertEqual("Tools", aliasOf(member, "hammer-area52"))
    local at, by = partitionOf(officer):GetMainStamp("hammer-area52")
    test.assertEqual(officer.time, at)
    test.assertEqual("toolbox-area52", by)
    test.assertEqual(0, (partitionOf(officer):GetMainStamp("wrench-area52")))

    -- Only once: the next scan finds nothing left to upgrade.
    local sent = #officer.sentMessages
    officer.addon.rosterController:OnScanFinished({}, { mode = "incremental", newCharacters = 0 })
    test.assertEqual(sent, #officer.sentMessages)
end)

test.test("an upgraded member's edits from before sync stay local and unofficial", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Wrench-Area52", { database = legacyDatabase() })
    fixtures.deliver(channel)

    test.assertEqual(0, #member.sentMessages)
    test.assertEqual("toolbox-area52", mainOf(member, "hammer-area52"))
    test.assertEqual("Tools", aliasOf(member, "hammer-area52"))
    test.assertEqual(0, (partitionOf(member):GetMainStamp("hammer-area52")))
    test.assertEqual(0, (partitionOf(member):GetAliasStamp("hammer-area52")))
    test.assertEqual("hammer-area52", mainOf(officer, "hammer-area52"))
end)

test.test("saved data from a newer add-on is never upgraded or sent", function()
    local channel = fixtures.newChannel()
    local database = legacyDatabase()
    database.schemaVersion = 5
    local officer = login(channel, "Toolbox-Area52", { database = database, openRoster = false })

    test.assertEqual(0, #officer.sentMessages)
    test.assertEqual(5, officer.database.schemaVersion)
    test.assertEqual(nil, officer.database.guilds["Knights of Camelot-Area52"].characters["hammer-area52"].mainAt)
end)

-- Don't sync -------------------------------------------------------------------

test.test("a don't-sync mark from an earlier version is cleared at the next announcement, rejoining officer data",
    function()
        local channel = fixtures.newChannel()
        local officer = login(channel, "Toolbox-Area52")
        local member = login(channel, "Wrench-Area52")
        -- An earlier version kept this player as the member's own.
        local hammerPlayer = playerIdOf(member, "hammer-area52")
        partitionOf(member):SetNoSync(hammerPlayer, true)

        linkAlt(officer, "hammer-area52", "toolbox-area52")
        officer.addon.rosterController:SetAlias("hammer-area52", "The Tool")
        fixtures.deliver(channel)
        test.assertEqual("hammer-area52", mainOf(member, "hammer-area52"), "still kept until the mark is cleared")

        -- The member's next announcement clears it and asks the guild.
        announce(member)
        test.assertFalse(partitionOf(member):IsNoSync(hammerPlayer))
        fixtures.deliver(channel)
        fixtures.runTimers(officer, 5)
        fixtures.deliver(channel)

        test.assertEqual("toolbox-area52", mainOf(member, "hammer-area52"))
        test.assertEqual("The Tool", aliasOf(member, "hammer-area52"))
    end)

-- Suggestions -------------------------------------------------------------------

local function queuedSuggestion(world, character, kind)
    local conflicts = partitionOf(world):GetConflicts() or {}
    local index
    for index = 1, #conflicts do
        if conflicts[index].from ~= nil and conflicts[index].character == character
            and conflicts[index].kind == kind
        then
            return conflicts[index]
        end
    end
    return nil
end

-- The conflict window's row about `character` of `kind`; members'
-- suggestions are found inside their player's bundle.
local function conflictRow(world, character, kind)
    local rows = world.addon.rosterController.window.conflicts or {}
    local index, itemIndex
    for index = 1, #rows do
        local row = rows[index]
        if row.character == character and row.kind == kind then
            return row
        end
        for itemIndex = 1, #(row.items or {}) do
            if row.items[itemIndex].character == character and row.items[itemIndex].kind == kind then
                return row.items[itemIndex]
            end
        end
    end
    return nil
end

local function pendingOf(world)
    return partitionOf(world):GetSuggestions()
end

test.test("a member's edit is suggested to officers, and approving it spreads to everyone", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    local wrench = login(channel, "Wrench-Area52")

    linkAlt(hammer, "wrench-area52", "hammer-area52")
    fixtures.deliver(channel)

    -- Applied on the member's side at once; only a suggestion elsewhere.
    test.assertEqual("hammer-area52", mainOf(hammer, "wrench-area52"))
    test.assertEqual("wrench-area52", mainOf(wrench, "wrench-area52"))
    test.assertEqual("wrench-area52", mainOf(officer, "wrench-area52"))
    test.assertTrue(#pendingOf(hammer) > 0, "the member keeps it pending")
    test.assertEqual(nil, queuedSuggestion(wrench, "wrench-area52", "suggested main"), "members don't queue it")
    local row = conflictRow(officer, "wrench-area52", "suggested main")
    test.assertTrue(row ~= nil, "the officer's queue shows it")
    test.assertEqual("Suggested by Hammer", row.source)
    test.assertEqual("Alt of Hammer", row.suggests)
    test.assertTrue(row.canAccept)

    test.assertTrue(officer.addon.rosterController:AcceptConflict("wrench-area52", "suggested main"))
    fixtures.deliver(channel)

    test.assertEqual("hammer-area52", mainOf(officer, "wrench-area52"))
    test.assertEqual("hammer-area52", mainOf(wrench, "wrench-area52"))
    test.assertEqual("hammer-area52", mainOf(hammer, "wrench-area52"))
    test.assertEqual(nil, queuedSuggestion(officer, "wrench-area52", "suggested main"))
    local at, by = partitionOf(wrench):GetMainStamp("wrench-area52")
    test.assertEqual("toolbox-area52", by, "official under the approver's name")
    test.assertTrue(at > 0)
    test.assertEqual(0, #pendingOf(hammer))
end)

test.test("the first officer's decision clears the suggestion from the other officers' queues", function()
    local channel = fixtures.newChannel()
    local leader = login(channel, "Grandmaster-Area52")
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    test.assertTrue(hammer.addon.rosterController:SetAlias("hammer-area52", "Hammy"))
    fixtures.deliver(channel)
    test.assertTrue(queuedSuggestion(leader, "hammer-area52", "suggested alias") ~= nil)
    test.assertTrue(queuedSuggestion(officer, "hammer-area52", "suggested alias") ~= nil)

    test.assertTrue(officer.addon.rosterController:RejectConflict("hammer-area52", "suggested alias"))
    fixtures.deliver(channel)

    test.assertEqual(nil, queuedSuggestion(officer, "hammer-area52", "suggested alias"))
    test.assertEqual(nil, queuedSuggestion(leader, "hammer-area52", "suggested alias"))
    test.assertFalse(leader.addon.rosterController:AcceptConflict("hammer-area52", "suggested alias"))
    test.assertEqual(nil, aliasOf(leader, "hammer-area52"))
    test.assertEqual(nil, aliasOf(hammer, "hammer-area52"), "the member's alias reverts")
    test.assertEqual(0, #pendingOf(hammer))
end)

test.test("a member sees their pending suggestions, and a rejected one reverts their edit", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    linkAlt(hammer, "wrench-area52", "hammer-area52")
    fixtures.deliver(channel)

    local row = conflictRow(hammer, "wrench-area52", "suggested main")
    test.assertTrue(row ~= nil and row.pending, "the member's conflict panel lists it as pending")
    test.assertEqual("Alt of Hammer", row.suggests)
    test.assertEqual("Your suggestion", row.source)
    test.assertFalse(row.canAccept)

    test.assertTrue(officer.addon.rosterController:RejectConflict("wrench-area52", "suggested main"))
    fixtures.deliver(channel)

    -- Back to what notes and the roster say, the same as everyone else.
    test.assertEqual("wrench-area52", mainOf(hammer, "wrench-area52"))
    test.assertEqual("wrench-area52", mainOf(officer, "wrench-area52"))
    test.assertEqual(0, #pendingOf(hammer))
    test.assertEqual(nil, conflictRow(hammer, "wrench-area52", "suggested main"), "no longer listed")
    test.assertEqual(0, (partitionOf(hammer):GetMainStamp("wrench-area52")))
end)

test.test("a rejected suggestion reverts to the officers' data, which then matches everywhere", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    -- The officer made Wrench a player of its own. (A character on another
    -- organized player is never a member's to suggest moving.)
    linkAlt(officer, "wrench-area52", "toolbox-area52")
    test.assertTrue(officer.addon.rosterController:Detach("wrench-area52"))
    test.assertTrue(officer.addon.rosterController:SetAlias("hammer-area52", "Hammer Time"))
    fixtures.deliver(channel)
    hammer.time = officer.time + 60
    linkAlt(hammer, "wrench-area52", "hammer-area52")
    test.assertTrue(hammer.addon.rosterController:SetAlias("hammer-area52", "Hams"))
    fixtures.deliver(channel)
    test.assertEqual("hammer-area52", mainOf(hammer, "wrench-area52"))
    test.assertEqual("Hams", aliasOf(hammer, "hammer-area52"))

    test.assertTrue(officer.addon.rosterController:RejectAllConflicts())
    fixtures.deliver(channel)

    test.assertEqual("wrench-area52", mainOf(hammer, "wrench-area52"))
    test.assertEqual("Hammer Time", aliasOf(hammer, "hammer-area52"))
    test.assertEqual(0, #pendingOf(hammer))
    local _, by = partitionOf(hammer):GetMainStamp("wrench-area52")
    test.assertEqual("toolbox-area52", by, "the officer's fact again")
    -- Both hold the same officer data, so catching up has nothing to send.
    local before = #officer.sentMessages
    announce(hammer)
    fixtures.deliver(channel)
    test.assertEqual(before, #officer.sentMessages)
end)

test.test("accepting all says how many suggestions were left undecided, and why", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    test.assertTrue(hammer.addon.rosterController:SetAlias("hammer-area52", "Hammy"))
    fixtures.deliver(channel)
    -- A don't-sync mark an earlier version left, not yet cleared.
    test.assertTrue(partitionOf(officer):SetNoSync(playerIdOf(officer, "hammer-area52"), true))
    local printed = #officer.messages

    test.assertTrue(officer.addon.rosterController:AcceptAllConflicts())

    test.assertTrue(queuedSuggestion(officer, "hammer-area52", "suggested alias") ~= nil, "still queued")
    local said = {}
    local index
    for index = printed + 1, #officer.messages do
        table.insert(said, officer.messages[index])
    end
    said = table.concat(said, "\n")
    test.assertTrue(string.find(said, "1 suggestion wasn't decided: it can't be applied here", 1, true) ~= nil, said)
end)

test.test("a member's suggestions wait until an officer is online", function()
    local channel = fixtures.newChannel()
    local hammer = login(channel, "Hammer-Area52")
    hammer.guild.members[1].online = false
    hammer.guild.members[2].online = false
    -- The game's roster says so with a roster update.
    fixtures.fire(hammer, "GUILD_ROSTER_UPDATE")

    linkAlt(hammer, "wrench-area52", "hammer-area52")
    test.assertEqual(0, #v1Sent(hammer), "no officer online: nothing sent")
    test.assertTrue(#pendingOf(hammer) > 0)

    -- An officer logs in, and their announcement shows they're online.
    local officer = login(channel, "Toolbox-Area52")
    announce(officer)
    fixtures.deliver(channel)

    test.assertTrue(queuedSuggestion(officer, "wrench-area52", "suggested main") ~= nil)
end)

test.test("a member's edit stays until a newer officer edit about the same thing arrives", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    linkAlt(hammer, "wrench-area52", "hammer-area52")
    fixtures.deliver(channel)

    -- An officer edit from before the member's: the member's edit stays.
    officer.time = hammer.time - 60
    linkAlt(officer, "wrench-area52", "toolbox-area52")
    fixtures.deliver(channel)
    test.assertEqual("hammer-area52", mainOf(hammer, "wrench-area52"))
    test.assertTrue(#pendingOf(hammer) > 0)

    -- A newer one wins, and settles the suggestion it overtakes.
    officer.time = hammer.time + 60
    test.assertTrue(officer.addon.rosterController:Detach("wrench-area52"))
    fixtures.deliver(channel)
    test.assertEqual("wrench-area52", mainOf(hammer, "wrench-area52"))
    local index
    for index = 1, #pendingOf(hammer) do
        test.assertTrue(pendingOf(hammer)[index].character ~= "wrench-area52", "the overtaken suggestion is gone")
    end
    test.assertEqual(nil, queuedSuggestion(officer, "wrench-area52", "suggested main"))
end)

-- WoW Forever: names are "First Last" and the roster gives no realm, while
-- the game reports the logged-in character by first name only.
local function foreverGuild()
    return {
        name = "Knights of Camelot",
        realm = "Classic Beta PvE",
        members = {
            { name = "Grand Master", class = "WARRIOR", level = 60, rank = 0, rankName = "Guild Master",
                online = true, zone = "Ironforge" },
            { name = "Tool Box", class = "WARRIOR", level = 60, rank = 1, rankName = "Officer",
                online = true, zone = "Ironforge" },
            { name = "Hammer Smith", class = "PALADIN", level = 50, rank = 3, rankName = "Member",
                online = true, zone = "Ironforge" },
            { name = "Wrench Bolt", class = "MAGE", level = 40, rank = 3, rankName = "Member",
                online = true, zone = "Ironforge" },
        },
    }
end

local function foreverLogin(channel, playerName)
    return login(channel, playerName, { profile = "Forever", guild = foreverGuild() })
end

local TOOL, HAMMER, WRENCH = "tool box-classicbetapve", "hammer smith-classicbetapve", "wrench bolt-classicbetapve"

test.test("on WoW Forever, an officer known only by first name is recognized and their edits sync", function()
    local channel = fixtures.newChannel()
    local officer = foreverLogin(channel, "Tool Box")
    local member = foreverLogin(channel, "Wrench Bolt")
    test.assertEqual(TOOL, officer.addon.syncSession.selfKey())

    linkAlt(officer, HAMMER, TOOL)
    officer.addon.rosterController:SetAlias(HAMMER, "The Tool")
    fixtures.deliver(channel)

    test.assertEqual(TOOL, mainOf(member, HAMMER))
    test.assertEqual("The Tool", aliasOf(member, HAMMER))
    local _, by = partitionOf(member):GetMainStamp(HAMMER)
    test.assertEqual(TOOL, by)
end)

test.test("on WoW Forever, members catch up and suggest with two-part names", function()
    local channel = fixtures.newChannel()
    local officer = foreverLogin(channel, "Tool Box")
    local hammer = foreverLogin(channel, "Hammer Smith")
    linkAlt(officer, HAMMER, TOOL)
    fixtures.deliver(channel)
    logOff(channel, officer)

    local wrench = foreverLogin(channel, "Wrench Bolt")
    announce(wrench)
    fixtures.deliver(channel)
    fixtures.runTimers(hammer, 5)
    fixtures.deliver(channel)
    test.assertEqual(TOOL, mainOf(wrench, HAMMER))

    -- A member's suggestion reaches an officer under the member's key.
    local leader = foreverLogin(channel, "Grand Master")
    linkAlt(wrench, WRENCH, HAMMER)
    fixtures.deliver(channel)
    local conflicts = partitionOf(leader):GetConflicts()
    local found
    local index
    for index = 1, #conflicts do
        if conflicts[index].character == WRENCH and conflicts[index].kind == "suggested main" then
            found = conflicts[index]
        end
    end
    test.assertTrue(found ~= nil, "the suggestion is queued")
    test.assertEqual(WRENCH, found.from)
end)

test.test("on WoW Forever, a first name shared by two roster members is matched by GUID", function()
    local channel = fixtures.newChannel()
    local guild = foreverGuild()
    table.insert(guild.members, { name = "Tool Maker", class = "MAGE", level = 30, rank = 3,
        rankName = "Member", online = false })
    local officer = login(channel, "Tool Box", { profile = "Forever", guild = guild })

    test.assertEqual(TOOL, officer.addon.syncSession.selfKey())

    -- Without GUIDs, a shared first name can't be told apart.
    officer.environment.UnitGUID = nil
    officer.addon.rosterController.selfKeyCache = nil
    test.assertEqual(nil, officer.addon.syncSession.selfKey())
end)

test.test("sync pauses in combat and boss encounters, and catches up once they end", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local member = login(channel, "Hammer-Area52")
    local pause = member.addon.SyncSession.PAUSE_SECONDS

    -- The member is fighting when the officer's edit arrives.
    member.inCombat = true
    linkAlt(officer, "wrench-area52", "toolbox-area52")
    fixtures.deliver(channel)
    fixtures.runTimers(member, 10)
    test.assertEqual("wrench-area52", mainOf(member, "wrench-area52"), "nothing is worked on in combat")
    member.inCombat = false
    fixtures.runTimers(member, pause)
    test.assertEqual("toolbox-area52", mainOf(member, "wrench-area52"))

    -- The officer edits during a boss encounter.
    local sent = #officer.sentMessages
    officer.inEncounter = true
    test.assertTrue(officer.addon.rosterController:Detach("wrench-area52"))
    fixtures.runTimers(officer, 10)
    test.assertEqual(sent, #officer.sentMessages, "nothing is sent during an encounter")
    officer.inEncounter = false
    fixtures.runTimers(officer, pause)
    fixtures.deliver(channel)
    -- The v1 facts and the v2 card.
    test.assertEqual(sent + 2, #officer.sentMessages)
    test.assertEqual("wrench-area52", mainOf(member, "wrench-area52"))
end)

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
    test.assertContains(status, "Guild sync is running. Not synced yet.")
    test.assertContains(status, "None of your suggestions are waiting for an officer.")
    test.assertEqual("Not synced yet · 0 requests waiting · No official roster yet", page.view.sync)
    test.assertContains(status, "Requests waiting for an officer's add-on: 0.")
    test.assertContains(status, "Your guild has no official roster yet.")

    linkAlt(officer, "wrench-area52", "toolbox-area52")
    fixtures.deliver(channel)
    test.assertEqual("Synced just now · 0 requests waiting · No official roster yet", page.view.sync,
        "the Roster updates as data arrives")
    member.time = member.time + 300
    test.assertContains(syncStatus(member), "Guild sync is running. Synced 5 minutes ago.")
    test.assertFalse(string.find(syncStatus(officer), "suggestions", 1, true) ~= nil, "an officer has none")

    -- A member's edit waits for an officer, and sync pauses in combat.
    logOff(channel, officer)
    linkAlt(member, "wrench-area52", "hammer-area52")
    member.inCombat = true
    status = syncStatus(member)
    test.assertContains(status, "Guild sync is paused while you're in combat")
    test.assertContains(status, "1 suggestion of yours is waiting for an officer.")
end)

-- Bundles: the member's side ---------------------------------------------------

local function messagesOf(world)
    return table.concat(world.messages, "\n")
end

test.test("a member undoes a pending change: their roster goes back and officers drop it", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    linkAlt(hammer, "wrench-area52", "hammer-area52")
    test.assertTrue(hammer.addon.rosterController:SetAlias("hammer-area52", "Hammers"))
    fixtures.deliver(channel)
    test.assertTrue(queuedSuggestion(officer, "wrench-area52", "suggested main") ~= nil)

    test.assertTrue(hammer.addon.syncSession:Undo("wrench-area52", "main"))
    fixtures.deliver(channel)

    test.assertEqual("wrench-area52", mainOf(hammer, "wrench-area52"))
    test.assertEqual(nil, queuedSuggestion(officer, "wrench-area52", "suggested main"))
    -- The other change still waits.
    test.assertTrue(queuedSuggestion(officer, "hammer-area52", "suggested alias") ~= nil)
    test.assertEqual(1, #pendingOf(hammer))
    test.assertEqual("Hammers", aliasOf(hammer, "hammer-area52"))
end)

test.test("a member changing something back to the officers' value drops it, here and in officers' queues", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    linkAlt(hammer, "wrench-area52", "hammer-area52")
    fixtures.deliver(channel)
    test.assertEqual(1, #pendingOf(hammer))

    -- Split off again: back to how officers have it.
    test.assertTrue(hammer.addon.rosterController:Detach("wrench-area52"))
    fixtures.deliver(channel)

    test.assertEqual(0, #pendingOf(hammer))
    test.assertEqual(nil, queuedSuggestion(officer, "wrench-area52", "suggested main"))
end)

test.test("a member hears each decision; a denial rolls back only that change", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    linkAlt(hammer, "wrench-area52", "hammer-area52")
    test.assertTrue(hammer.addon.rosterController:SetAlias("hammer-area52", "Hammers"))
    fixtures.deliver(channel)

    test.assertTrue(officer.addon.rosterController:AcceptConflict("hammer-area52", "suggested alias"))
    fixtures.deliver(channel)
    test.assertContains(messagesOf(hammer), "An officer approved your change: Alias: Hammers.")

    test.assertTrue(officer.addon.rosterController:RejectConflict("wrench-area52", "suggested main"))
    fixtures.deliver(channel)
    test.assertContains(messagesOf(hammer), "An officer denied your change: Wrench as an alt of Hammer.")
    test.assertEqual("wrench-area52", mainOf(hammer, "wrench-area52"))
    test.assertEqual("Hammers", aliasOf(hammer, "hammer-area52"))
    test.assertEqual(0, #pendingOf(hammer))
end)

-- Bundles: the officer's side --------------------------------------------------

local function bundleRows(world)
    local rows = world.addon.rosterController.window.conflicts or {}
    local bundles = {}
    local index
    for index = 1, #rows do
        if rows[index].kind == "bundle" then
            table.insert(bundles, rows[index])
        end
    end
    return bundles
end

test.test("an officer sees one bundle per member's player, reviews it, and approves it all at once", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    local wrench = login(channel, "Wrench-Area52")
    linkAlt(hammer, "wrench-area52", "hammer-area52")
    test.assertTrue(hammer.addon.rosterController:SetAlias("hammer-area52", "Hammers"))
    test.assertTrue(wrench.addon.rosterController:SetAlias("wrench-area52", "Wrenches"))
    fixtures.deliver(channel)

    local bundles = bundleRows(officer)
    test.assertEqual(2, #bundles)
    local hammers = bundles[1].name == "Hammer" and bundles[1] or bundles[2]
    test.assertEqual(2, hammers.count)
    test.assertEqual("2 changes", hammers.changes)
    -- A bundle counts once, for the button and the minimap tooltip.
    test.assertEqual(2, officer.addon.rosterController:PendingConflictCount())

    test.assertTrue(officer.addon.rosterController:ReviewBundle(hammers.group))
    local review = officer.addon.rosterController.window.review
    test.assertEqual("Review: Hammer", review.title)
    test.assertEqual("Suggested by Hammer", review.suggestedBy)
    local hammerBlock = review.players[1]
    test.assertEqual("Alts: none", hammerBlock.before[4].text)
    test.assertEqual("removed", hammerBlock.before[4].mark)
    test.assertEqual("Alias: Hammers", hammerBlock.after[2].text)
    test.assertEqual("added", hammerBlock.after[2].mark)
    test.assertEqual("Alt: Wrench", hammerBlock.after[4].text)
    test.assertEqual(2, #review.items)

    test.assertEqual(2, officer.addon.rosterController:DecideBundle(hammers.group, true))
    fixtures.deliver(channel)

    test.assertEqual("hammer-area52", mainOf(officer, "wrench-area52"))
    test.assertEqual("Hammers", aliasOf(officer, "hammer-area52"))
    test.assertEqual("hammer-area52", mainOf(hammer, "wrench-area52"))
    test.assertEqual(0, #pendingOf(hammer))
    -- Wrench is Hammer's now, so Wrench's own change joins Hammer's bundle,
    -- which stays under review with just that left.
    test.assertEqual(1, #bundleRows(officer))
    test.assertEqual(hammers.group, bundleRows(officer)[1].group)
    review = officer.addon.rosterController.window.review
    test.assertEqual(1, #review.items)
    test.assertContains(review.items[1].text, "Wrenches")
    test.assertEqual(1, officer.addon.rosterController:DecideBundle(hammers.group, false))
    fixtures.deliver(channel)
    test.assertEqual(nil, officer.addon.rosterController.window.review)
    test.assertEqual(0, #bundleRows(officer))
end)

test.test("deny all rolls back every change in the bundle on the member's side, and nothing else", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")
    linkAlt(hammer, "wrench-area52", "hammer-area52")
    test.assertTrue(hammer.addon.rosterController:SetAlias("hammer-area52", "Hammers"))
    fixtures.deliver(channel)

    local group = bundleRows(officer)[1].group
    test.assertEqual(2, officer.addon.rosterController:DecideBundle(group, false))
    fixtures.deliver(channel)

    test.assertEqual("wrench-area52", mainOf(hammer, "wrench-area52"))
    test.assertEqual(nil, aliasOf(hammer, "hammer-area52"))
    test.assertEqual(0, #pendingOf(hammer))
    test.assertEqual(0, #bundleRows(officer))
end)

-- Declared mains ------------------------------------------------------------------

test.test("an officer's declared main reaches everyone; a member's waits in their bundle for review", function()
    local channel = fixtures.newChannel()
    local officer = login(channel, "Toolbox-Area52")
    local hammer = login(channel, "Hammer-Area52")

    test.assertTrue(officer.addon.rosterController:SetDeclared("toolbox-area52", true))
    fixtures.deliver(channel)
    test.assertTrue(partitionOf(hammer):IsDeclared("toolbox-area52"))

    -- Not the main: refused.
    linkAlt(hammer, "wrench-area52", "hammer-area52")
    test.assertFalse(hammer.addon.rosterController:SetDeclared("wrench-area52", true))
    test.assertTrue(hammer.addon.rosterController:SetDeclared("hammer-area52", true))
    fixtures.deliver(channel)
    test.assertTrue(partitionOf(hammer):IsDeclared("hammer-area52"))
    test.assertFalse(partitionOf(officer):IsDeclared("hammer-area52"))

    local group = bundleRows(officer)[1].group
    officer.addon.rosterController:ReviewBundle(group)
    local review = officer.addon.rosterController.window.review
    test.assertEqual("Main: Hammer (declared)", review.players[1].after[1].text)
    test.assertEqual("added", review.players[1].after[1].mark)
    local found
    local index
    for index = 1, #review.items do
        if review.items[index].kind == "suggested declared" then
            found = review.items[index].text
        end
    end
    test.assertEqual("Hammer: Not declared → Declared main", found)

    officer.addon.rosterController:DecideBundle(group, true)
    fixtures.deliver(channel)
    test.assertTrue(partitionOf(officer):IsDeclared("hammer-area52"))
    test.assertEqual(0, #pendingOf(hammer))
    test.assertContains(messagesOf(hammer), "Hammer declared as main")
end)

-- `base` with notes: the officer's says `@Tinker`, and Hammer and Wrench
-- point at that alias.
local function aliasNotes(base, mainName, hammerName, wrenchName)
    local index
    for index = 1, #base.members do
        local member = base.members[index]
        if member.name == mainName then
            member.note = "@Tinker"
        elseif member.name == hammerName then
            member.note = ">Tinker"
        elseif member.name == wrenchName then
            member.note = "Healer >tinker"
        end
    end
    return base
end

local ALIAS_SYNC = {
    { profile = "Retail", guild = function()
        return aliasNotes(guild(), "Toolbox-Area52", "Hammer-Area52", "Wrench-Area52")
    end, officer = "Toolbox-Area52", member = "Wrench-Area52",
        main = "toolbox-area52", hammer = "hammer-area52", wrench = "wrench-area52" },
    { profile = "Forever", guild = function()
        return aliasNotes(foreverGuild(), "Tool Box", "Hammer Smith", "Wrench Bolt")
    end, officer = "Tool Box", member = "Wrench Bolt", main = TOOL, hammer = HAMMER, wrench = WRENCH },
}

local aliasIndex
for aliasIndex = 1, #ALIAS_SYNC do
    local case = ALIAS_SYNC[aliasIndex]
    test.test(case.profile .. ": >Alias links agree everywhere and follow a synced main change", function()
        local channel = fixtures.newChannel()
        local officer = login(channel, case.officer, { profile = case.profile, guild = case.guild() })
        local member = login(channel, case.member, { profile = case.profile, guild = case.guild() })
        fixtures.deliver(channel)

        local world
        for _, world in ipairs({ officer, member }) do
            test.assertEqual(case.main, mainOf(world, case.hammer))
            test.assertEqual(case.main, mainOf(world, case.wrench))
            test.assertEqual("Tinker", aliasOf(world, case.main))
            test.assertEqual(0, #partitionOf(world):GetConflicts())
        end

        test.assertTrue(officer.addon.rosterController:MakeMain(case.hammer))
        fixtures.deliver(channel)
        for _, world in ipairs({ officer, member }) do
            test.assertEqual(case.hammer, mainOf(world, case.wrench))
            test.assertEqual(case.hammer, mainOf(world, case.main))
        end

        -- A rescan of every note finds the alias notes still agree.
        test.assertTrue(member.addon.rosterController:Rescan())
        fixtures.runTimers(member)
        test.assertEqual(case.hammer, mainOf(member, case.wrench))
        test.assertEqual(0, #partitionOf(member):GetConflicts())
    end)
end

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
