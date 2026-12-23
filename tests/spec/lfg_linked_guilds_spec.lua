local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")
local fakeFrames = require("tests.fake_frames")

-- Two linked guilds on the Guild LFG Board (PRD #550, issue #557): a
-- two-guild fixture where each add-on runs whole in its own fake client, the
-- guilds are linked, and what goes over the Fellowship's channel travels the
-- real route (the channel's name and password, the raw add-on message event,
-- the Fellowship-channel handler). Guild messages stay in their own guild.

local CAMELOT = "Knights of Camelot"
local VANGUARD = "Iron Vanguard"

local function camelot()
    return {
        name = CAMELOT,
        realm = "Camelot",
        members = {
            { name = "Tool Box", class = "WARRIOR", level = 60, rank = 1, rankName = "Officer",
                online = true, zone = "Ironforge" },
            { name = "Hammer Smith", class = "PALADIN", level = 60, rank = 3, rankName = "Member",
                online = true, zone = "Ironforge" },
            { name = "Zap Arcane", class = "MAGE", level = 60, rank = 3, rankName = "Member",
                online = true, zone = "Ironforge" },
        },
    }
end

local function vanguard()
    return {
        name = VANGUARD,
        realm = "Camelot",
        members = {
            { name = "Anvil Forge", class = "DRUID", level = 60, rank = 1, rankName = "Officer",
                online = true, zone = "Ironforge" },
            { name = "Bolt Thunder", class = "ROGUE", level = 60, rank = 3, rankName = "Member",
                online = true, zone = "Ironforge" },
        },
    }
end

-- Which guild each character is in, to tell a party's guildmates from outsiders.
local GUILD_OF = {
    ["Tool Box"] = CAMELOT, ["Hammer Smith"] = CAMELOT, ["Zap Arcane"] = CAMELOT,
    ["Anvil Forge"] = VANGUARD, ["Bolt Thunder"] = VANGUARD,
}
local CLASS_OF = {
    ["Tool Box"] = "WARRIOR", ["Hammer Smith"] = "PALADIN", ["Zap Arcane"] = "MAGE",
    ["Anvil Forge"] = "DRUID", ["Bolt Thunder"] = "ROGUE",
}

local function login(channel, playerName)
    local guild = GUILD_OF[playerName] == CAMELOT and camelot() or vanguard()
    local world = fixtures.newEnvironment("Forever", { guild = guild, playerName = playerName })
    world.playerLevel = 60
    world.grouped = false
    world.environment.IsInGroup = function() return world.grouped end
    world.environment.IsInRaid = function() return false end
    fixtures.joinChannel(channel, world)
    local addon = fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world)
    fakeFrames.install(world.environment)
    addon.lfgButton:Refresh()
    return world, addon
end

-- The two guilds list each other, as their officers' cards say; the channel
-- is made by Tool's add-on (an officer's) and joined by Anvil's, which is
-- handed its card (card sync over the channel isn't what's under test).
local function linkGuilds(tool, toolAddon, anvil, anvilAddon)
    local Links = toolAddon.FellowshipLinks
    local function storeOf(addon)
        local _, partition = addon.rosterController:QuietContext()
        return addon.CardStore.Create(partition:GetCards())
    end
    local function listBoth(addon)
        local store = storeOf(addon)
        store:Merge(Links.ListCard(CAMELOT, VANGUARD, true, "tool-box-camelot", 10))
        store:Merge(Links.ListCard(VANGUARD, CAMELOT, true, "anvil-forge-camelot", 20))
    end
    listBoth(toolAddon)
    listBoth(anvilAddon)
    toolAddon.fellowship.refresh()
    local made = storeOf(toolAddon):Get(Links.KIND, Links.CHANNEL_SUBJECT)
    test.assertTrue(made ~= nil, "Tool's add-on made the Fellowship's channel")
    test.assertTrue(storeOf(anvilAddon):Merge(made))
    anvilAddon.fellowship.refresh()
    test.assertTrue(toolAddon.fellowship.network:Channel() ~= nil, "Tool is in the Fellowship's channel")
    test.assertTrue(anvilAddon.fellowship.network:Channel() ~= nil, "Anvil is in the Fellowship's channel")
    test.assertTrue(toolAddon.fellowship.network:Linked())
    test.assertTrue(anvilAddon.fellowship.network:Linked())
    -- Their login chatter (cards, membership) is behind them.
    fixtures.runTimers(tool, 60)
    fixtures.runTimers(anvil, 60)
end

-- Everyone logs in on one channel (the guilds' add-on messages stay in their
-- own guild) and the two guilds are linked.
local function linkedWorld()
    local channel = fixtures.newChannel()
    local names = { "Tool Box", "Hammer Smith", "Zap Arcane", "Anvil Forge" }
    local worlds, addons = {}, {}
    local index
    for index = 1, #names do
        worlds[names[index]], addons[names[index]] = login(channel, names[index])
    end
    local Links = addons["Tool Box"].FellowshipLinks
    local function storeOf(addon)
        local _, partition = addon.rosterController:QuietContext()
        return addon.CardStore.Create(partition:GetCards())
    end
    local function listBoth(addon)
        local store = storeOf(addon)
        store:Merge(Links.ListCard(CAMELOT, VANGUARD, true, "tool-box-camelot", 10))
        store:Merge(Links.ListCard(VANGUARD, CAMELOT, true, "anvil-forge-camelot", 20))
    end
    listBoth(addons["Tool Box"])
    addons["Tool Box"].fellowship.refresh()
    local made = storeOf(addons["Tool Box"]):Get(Links.KIND, Links.CHANNEL_SUBJECT)
    test.assertTrue(made ~= nil, "an officer's add-on made the Fellowship's channel")
    for index = 1, #names do
        local addon = addons[names[index]]
        listBoth(addon)
        test.assertTrue(storeOf(addon):Merge(made) or names[index] == "Tool Box")
        addon.fellowship.refresh()
        test.assertTrue(addon.fellowship.network:Channel() ~= nil, names[index] .. " is in the Fellowship's channel")
        test.assertTrue(addon.fellowship.network:Linked())
    end
    for index = 1, #names do
        fixtures.runTimers(worlds[names[index]], 60)
    end
    fixtures.deliver(channel)
    return channel, worlds, addons
end

-- `world` in a party of `names`, led by `leader`; a character in the other
-- guild isn't a guildmate.
local function partyUp(world, names, leader, silent)
    local units = {}
    local others = 0
    local mine = GUILD_OF[world.playerName]
    local index
    for index = 1, #names do
        local name = names[index]
        local unit
        if name == world.playerName then
            unit = "player"
        else
            others = others + 1
            unit = "party" .. others
        end
        units[unit] = { name = name, guid = "Player-1-" .. name, class = CLASS_OF[name], leader = name == leader,
            outsider = GUILD_OF[name] ~= mine }
    end
    local environment = world.environment
    environment.UnitExists = function(unit) return units[unit] ~= nil end
    environment.UnitName = function(unit) return units[unit] and units[unit].name end
    environment.UnitGUID = function(unit) return units[unit] and units[unit].guid end
    environment.UnitClass = function(unit) return "Localized", units[unit] and units[unit].class, 1 end
    environment.UnitLevel = function() return 60 end
    environment.UnitIsInMyGuild = function(unit) return units[unit] ~= nil and not units[unit].outsider end
    environment.UnitIsGroupLeader = function(unit) return units[unit] ~= nil and units[unit].leader end
    world.grouped = #names > 1
    if not silent then
        fixtures.fire(world, "GROUP_ROSTER_UPDATE")
    end
end

local function click(button)
    button.scripts.OnClick(button, "LeftButton")
end

-- Every message `world` sent as { type, distribution }.
local function sentOf(world)
    local serializer = world.environment.LibStub.libs["AceSerializer-3.0"]
    local list = {}
    local index
    for index = 1, #world.sentMessages do
        local entry = world.sentMessages[index]
        local ok, message = serializer:Deserialize(entry.text)
        if ok and type(message) == "table" then
            table.insert(list, { t = message.t, distribution = entry.distribution, message = message })
        end
    end
    return list
end

-- The channel's messages are paced a gap apart: every client lets a few
-- seconds pass, and what went out is heard, until nothing more is said.
local function settle(channel, worlds)
    local round
    for round = 1, 3 do
        local name
        for name in pairs(worlds) do
            fixtures.runTimers(worlds[name], 4)
        end
        fixtures.deliver(channel)
    end
end

-- Tool lists Stratholme for a party of Tool, Hammer (Camelot) and Anvil
-- (Vanguard), Fellowship-only; Zap (Camelot) watches the board.
local function listedTrio()
    local channel, worlds, addons = linkedWorld()
    local tool, toolAddon = worlds["Tool Box"], addons["Tool Box"]
    local trio = { "Tool Box", "Anvil Forge" }
    partyUp(tool, trio, "Tool Box")
    partyUp(worlds["Anvil Forge"], trio, "Tool Box")
    local button = toolAddon.lfgButton
    click(button.listButton)
    click(button.quick.dungeon)
    click(button.quick.otherDungeon)
    toolAddon.lfgPage.draft.dungeon = toolAddon.DungeonCatalog.For("forever", nil):Get("strat")
    toolAddon.lfgPage.draft.note = "Linked"
    test.assertTrue(toolAddon.lfgPage:Save())
    toolAddon.lfgListing:SetShared(false)
    settle(channel, worlds)
    local name
    for name in pairs(worlds) do
        worlds[name].sentMessages = {}
    end
    return channel, worlds, addons, trio
end

local function oneCard(world, addon, leader)
    local listings = addon.lfgBoard:Listings(world.time)
    test.assertEqual(1, #listings, world.playerName .. " sees one card")
    test.assertEqual(leader, listings[1].leader)
    return listings[1]
end

test.test("Forever a party passed to a linked guild's leader: the contact claim travels the Fellowship channel, the leader lists it, one card",
    function()
        local channel, worlds, addons, trio = listedTrio()
        local tool, toolAddon = worlds["Tool Box"], addons["Tool Box"]
        local anvil, anvilAddon = worlds["Anvil Forge"], addons["Anvil Forge"]
        local zap, zapAddon = worlds["Zap Arcane"], addons["Zap Arcane"]
        local partyId = toolAddon.lfgListing:PartyId()
        -- The linked guild's board shows Tool's listing, heard over the channel.
        local seen = oneCard(anvil, anvilAddon, "Tool Box")
        test.assertEqual(CAMELOT, seen.guild)
        test.assertEqual(partyId, seen.partyId)

        -- Tool passes the lead to Anvil, a Vanguard member.
        partyUp(anvil, trio, "Anvil Forge")
        partyUp(tool, trio, "Anvil Forge")
        test.assertTrue(toolAddon.lfgTrigger:Contact() ~= nil, "Tool stays on as the contact")
        test.assertTrue(toolAddon.lfgListing:IsActive())
        -- Tool's claim goes to the guild and, as the same message, over the Fellowship's channel.
        settle(channel, worlds)
        local claims = {}
        local entry
        for _, entry in ipairs(sentOf(tool)) do
            if entry.t == "lfg-contact" then
                table.insert(claims, entry.distribution)
                test.assertEqual(CAMELOT, entry.message.g, "it names Tool's guild, so receivers can route it")
            end
        end
        table.sort(claims)
        test.assertEqual("CHANNEL,GUILD,GUILD", table.concat(claims, ","))

        -- Anvil, who leads, took no contact from the claim it heard over the channel.
        test.assertEqual(nil, anvilAddon.lfgTrigger:Contact(), "a leader takes no contact")
        -- Anvil lists the party under its ID; Tool, hearing it over the channel, withdraws.
        test.assertTrue(anvilAddon.lfgListing:IsActive())
        test.assertEqual(partyId, anvilAddon.lfgListing:PartyId())
        test.assertFalse(toolAddon.lfgListing:IsActive(), "the contact withdraws once the leader lists it")
        test.assertEqual(nil, toolAddon.lfgTrigger:Contact())
        settle(channel, worlds)
        local card = oneCard(zap, zapAddon, "Anvil Forge")
        test.assertEqual(partyId, card.partyId)
        test.assertEqual(VANGUARD, card.guild)
        test.assertFalse(card.contact)
        test.assertEqual(0, #anvilAddon.lfgBoard:Listings(anvil.time), "the leader's own board shows no card of the party")
        oneCard(tool, toolAddon, "Anvil Forge")
    end)

test.test("Forever a guildmate in the party finds the linked leader's listing as the party's once the contact withdrew",
    function()
        local channel, worlds, addons = listedTrio()
        local hammer, hammerAddon = worlds["Hammer Smith"], addons["Hammer Smith"]
        local trio = { "Tool Box", "Hammer Smith", "Anvil Forge" }
        -- Hammer joined the party after it was listed.
        partyUp(hammer, trio, "Tool Box")
        partyUp(worlds["Tool Box"], trio, "Tool Box")
        partyUp(worlds["Anvil Forge"], trio, "Tool Box")
        settle(channel, worlds)
        partyUp(worlds["Anvil Forge"], trio, "Anvil Forge")
        partyUp(hammer, trio, "Anvil Forge")
        partyUp(worlds["Tool Box"], trio, "Anvil Forge")
        settle(channel, worlds)
        local anvilAddon = addons["Anvil Forge"]
        test.assertTrue(anvilAddon.lfgListing:IsActive())
        test.assertFalse(addons["Tool Box"].lfgListing:IsActive())
        test.assertFalse(hammerAddon.lfgListing:IsActive())
        local board = hammerAddon.lfgBoard:Listings(hammer.time)
        test.assertEqual(1, #board)
        test.assertEqual("Anvil Forge", board[1].leader)
        -- Hammer's own role in the party reads from that listing.
        test.assertTrue(hammerAddon.agfWindow:Open("lfg"))
        local mine = hammerAddon.lfgPage.options.myRole()
        test.assertTrue(mine ~= nil, "the party's listing is found, though the old contact is gone")
        test.assertEqual("PALADIN", mine.classToken)
    end)
