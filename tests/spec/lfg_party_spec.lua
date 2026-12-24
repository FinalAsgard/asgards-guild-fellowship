local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")
local fakeFrames = require("tests.fake_frames")

-- LfgTrigger -------------------------------------------------------------------------

local function newTrigger()
    local addon = test.newAddon("Core/LfgTrigger.lua")
    return addon.LfgTrigger.Create(), addon.LfgTrigger
end

-- The actions `actions` names, joined.
local function names(actions)
    local list = {}
    local index
    for index = 1, #actions do
        list[index] = actions[index].action
    end
    return table.concat(list, ",")
end

local SOLO = { inGroup = false }
-- A party update. Auto-list is on, and the purpose can't be guessed, so the
-- player would be asked what it's for, unless `fields` says otherwise.
local function party(fields)
    local facts = { inGroup = true, isLeader = false, isRaid = false, leaderKey = "tool", listed = false,
        autoList = true, canGuess = false }
    local name, value
    for name, value in pairs(fields or {}) do
        facts[name] = value
    end
    return facts
end

test.test("lfg trigger: a party formed by my invite asks what it's for; a solo listing carries over", function()
    local trigger = newTrigger()
    trigger:Observe(SOLO, 0)

    test.assertEqual("ask", names(trigger:Observe(party({ isLeader = true, leaderKey = "me" }), 0)))
    test.assertTrue(trigger:Asking())

    trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    test.assertEqual("joined", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", listed = true }), 0)))
    test.assertFalse(trigger:Asking())
end)

test.test("lfg trigger: turning Auto-list off drops a waiting purpose question, so an outsider asks nothing", function()
    local trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    test.assertEqual("ask", names(trigger:Observe(party({ isLeader = true, leaderKey = "me" }), 0)))
    test.assertEqual("", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", autoList = false,
        outsiders = 1 }), 1)))
    test.assertFalse(trigger:Asking())
end)

test.test("lfg trigger: joining someone else's party ends a solo listing, and asks nothing", function()
    local trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    test.assertEqual("end", names(trigger:Observe(party({ listed = true }), 0)))

    trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    test.assertEqual("", names(trigger:Observe(party(), 0)))
end)

test.test("lfg trigger: made leader, I take over a listed party quietly, else I'm asked", function()
    local trigger = newTrigger()
    trigger:Observe(party(), 0)
    local listed = { id = "tool", purpose = "Stratholme" }
    local actions = trigger:Observe(party({ isLeader = true, leaderKey = "me", listingOf = function(key)
        return key == "tool" and listed or nil
    end }), 0)
    test.assertEqual("takeOver", names(actions))
    test.assertEqual(listed, actions[1].listing)
    test.assertFalse(trigger:Asking())

    trigger = newTrigger()
    trigger:Observe(party(), 0)
    test.assertEqual("ask", names(trigger:Observe(party({ isLeader = true, leaderKey = "me",
        listingOf = function() return nil end }), 0)))
end)

test.test("lfg trigger: handing the lead on, becoming a raid, and the party ending", function()
    local trigger = newTrigger()
    trigger:Observe(party({ isLeader = true, leaderKey = "me", listed = true }), 0)

    test.assertEqual("raid", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", listed = true,
        isRaid = true }), 0)))
    test.assertEqual("handOff", names(trigger:Observe(party({ isRaid = true, listed = true }), 0)))
    test.assertEqual("end", names(trigger:Observe({ inGroup = false, listed = true }, 0)))
    -- Not listed, nothing to end.
    trigger:Observe(party(), 0)
    test.assertEqual("", names(trigger:Observe(SOLO, 0)))
end)

test.test("lfg trigger: Not looking snoozes this party; the next party asks again", function()
    local trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    trigger:Observe(party({ isLeader = true, leaderKey = "me" }), 0)
    trigger:NotLooking()
    test.assertFalse(trigger:Asking())

    -- Lead handed away and back in the same party: still not asked.
    trigger:Observe(party(), 10)
    test.assertEqual("", names(trigger:Observe(party({ isLeader = true, leaderKey = "me" }), 20)))

    trigger:Observe(SOLO, 30)
    test.assertEqual("ask", names(trigger:Observe(party({ isLeader = true, leaderKey = "me" }), 40)))
end)

test.test("lfg trigger: don't ask for 30 minutes covers new parties until then", function()
    local trigger, LfgTrigger = newTrigger()
    trigger:Observe(SOLO, 0)
    trigger:Observe(party({ isLeader = true, leaderKey = "me" }), 0)
    trigger:Snooze(100)

    trigger:Observe(SOLO, 200)
    test.assertEqual("", names(trigger:Observe(party({ isLeader = true, leaderKey = "me" }), 300)))
    trigger:Observe(SOLO, 400)
    test.assertEqual("ask", names(trigger:Observe(party({ isLeader = true, leaderKey = "me" }),
        100 + LfgTrigger.SNOOZE_SECONDS)))
end)

-- LfgListing: party roles and sizes ------------------------------------------------------

local function newListing()
    return test.newAddon("Core/LfgProtocol.lua", "Core/LfgListing.lua", "Core/RoleCatalog.lua")
end

test.test("lfg listing: a dungeon role is the game's, else the player's own, else the class's first", function()
    local addon = newListing()
    local roles = addon.RoleCatalog.For("forever")
    local members = {
        { key = "a", classToken = "WARRIOR", assignedRole = "dps", role = "tank" },
        { key = "b", classToken = "PALADIN" },
        { key = "c", classToken = "MAGE" },
        { key = "d", classToken = "PRIEST", role = "dps" },
        { key = "e", classToken = "DRUID" },
    }
    local filled = addon.LfgListing.FillRoles(members, function(token)
        return roles:RolesFor(token)
    end)

    -- The game's role (set in its party menu) wins; a player's own willing
    -- role comes before the class's first.
    test.assertEqual("dps", filled[1].role)
    test.assertEqual(roles:RolesFor("PALADIN")[1], filled[2].role)
    test.assertEqual("dps", filled[3].role)
    test.assertEqual("dps", filled[4].role)
    test.assertEqual("tank", filled[5].role)
    test.assertEqual(nil, members[2].role)
end)

test.test("lfg listing: a dungeon party is 1 tank, 1 healer, 3 DPS; questing 5 of any; a raid its players", function()
    local addon = newListing()
    local listing = addon.LfgListing.Create()
    local party = {
        { name = "Tool", role = "tank" }, { name = "Zap", role = "dps" }, { name = "Spark", role = "dps" },
    }
    listing:Start({ kind = "dungeon", dungeon = { name = "Stratholme", minLevel = 58, maxLevel = 60 } }, nil, 0, true)

    local fields = listing:Announcement(party)
    test.assertEqual(3, fields.s)
    test.assertEqual("healer,dps", table.concat(fields.r, ","))
    party[4] = { name = "Bolt", role = "dps" }
    test.assertEqual("healer", table.concat(listing:Announcement(party).r, ","))

    listing:Update({ kind = "questing", zone = "Duskwood" }, nil)
    fields = listing:Announcement(party)
    test.assertEqual(4, fields.s)
    test.assertEqual(5, fields.x)
    test.assertEqual(nil, fields.r)

    listing:Update({ kind = "raid" }, nil)
    local raid = {}
    local index
    for index = 1, 12 do
        raid[index] = { name = "Raider" .. index }
    end
    fields = listing:Announcement(raid)
    test.assertEqual(12, fields.s)
    test.assertEqual(40, fields.x)
    test.assertTrue(addon.LfgProtocol.IsValid(addon.LfgProtocol.Listing(fields)))
end)

-- The composed add-on ----------------------------------------------------------------

local function guild()
    return {
        name = "Knights of Camelot",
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

local function login(channel, playerName, addonName)
    local world = fixtures.newEnvironment("Forever", { guild = guild(), playerName = playerName,
        addonName = addonName })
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
    local index
    for index = #world.messages, 1, -1 do
        table.remove(world.messages, index)
    end
    fakeFrames.install(world.environment)
    addon.lfgButton:Refresh()
    return world, addon
end

local CHARACTERS = {
    ["Tool Box"] = { class = "WARRIOR" },
    ["Hammer Smith"] = { class = "PALADIN" },
    ["Zap Arcane"] = { class = "MAGE" },
    -- Not in the guild.
    ["Stranger Danger"] = { class = "ROGUE", outsider = true },
}

-- Puts `world` in a party of `names` (the player among them), led by
-- `leader`. Party members carry the first word of their name, unless
-- `world.fullNames` is set: then each carries the name their add-on sends
-- as, as in the game, which the board's party-ID check (only a listed member
-- takes a listing over) needs.
local function partyUp(world, names, leader)
    local units = {}
    local others = 0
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
        units[unit] = { name = world.fullNames and name or string.match(name, "^(%S+)"), guid = "Player-1-" .. name,
            class = CHARACTERS[name].class, leader = name == leader,
            outsider = CHARACTERS[name].outsider == true }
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
    fixtures.fire(world, "GROUP_ROSTER_UPDATE")
end

-- Party members carry their full names in each of these worlds.
local function fullNames(...)
    local worlds = { ... }
    local index
    for index = 1, #worlds do
        worlds[index].fullNames = true
    end
end

-- Turns Auto-list my parties on for `addon`'s player.
local function autoList(addon)
    test.assertTrue(addon.settings:Set("lfgAutoList", true))
end

-- `world`'s zone can't be read, so the add-on can't guess what a party's for.
local function noZone(world)
    world.environment.GetRealZoneText = function() return "" end
    world.environment.GetZoneText = function() return "" end
end

local function leaveParty(world)
    world.grouped = false
    world.environment.UnitExists = function(unit) return unit == "player" end
    world.environment.UnitIsGroupLeader = function() return false end
    fixtures.fire(world, "GROUP_ROSTER_UPDATE")
end

local function click(button)
    button.scripts.OnClick(button, "LeftButton")
end

-- The leader lists the party on the board's editor: the drawer's question
-- (or List your party) opens the quick start, whose Dungeon, then Other…,
-- opens the full board's dungeon search.
local function listOnBoard(button)
    click(button.listButton)
    test.assertTrue(button:QuickStartOpen())
    click(button.quick.dungeon)
    click(button.quick.otherDungeon)
end

local function roleRow(page, name)
    local index
    for index = 1, #page.roleRows do
        if page.roleRows[index].shown and page.roleRows[index].memberName == name then
            return page.roleRows[index]
        end
    end
    return nil
end

-- The game's party menu gives `name` (a unit's name) the role `role`
-- ("TANK", "HEALER" or "DAMAGER") on `world`'s client.
local function setGameRole(world, name, role)
    world.gameRoles = world.gameRoles or {}
    world.gameRoles[name] = role
    local environment = world.environment
    environment.UnitGroupRolesAssigned = function(unit)
        local unitName = environment.UnitName and environment.UnitName(unit)
        return unitName and world.gameRoles[unitName] or "NONE"
    end
end

test.test("Forever with Auto-list off, forming a party lists nothing and asks nothing", function()
    local channel = fixtures.newChannel()
    local tool, addon = login(channel, "Tool Box")
    local zap = login(channel, "Zap Arcane")
    test.assertFalse(addon.settings:Get("lfgAutoList"))
    setGameRole(tool, "Hammer", "HEALER")
    setGameRole(tool, "Tool", "TANK")

    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    fixtures.deliver(channel)

    test.assertFalse(addon.lfgButton:DrawerOpen())
    test.assertFalse(addon.lfgTrigger:Asking())
    test.assertFalse(addon.lfgListing:IsActive())
    test.assertEqual(nil, zap.addon.lfgBoard:Listings(zap.time)[1])
    -- The drawer just shows the party, unlisted, with each member's role
    -- on the tiles.
    addon.lfgButton:OpenDrawer()
    local drawer = addon.lfgButton.drawer
    test.assertEqual("YOUR PARTY", drawer.heading.text)
    test.assertEqual("Playing", drawer.party.text)
    test.assertContains(drawer.partyDetails.text, "not on the board")
    local shown = {}
    local index
    for index = 1, 5 do
        local slot = drawer.slot.tileSlots[index]
        test.assertTrue(slot.shown)
        shown[index] = slot.data.role .. (slot.data.filled and "+" or "-")
    end
    -- Tank and Healer taken, the three DPS open; the player's own glows.
    test.assertEqual("tank+,healer+,dps-,dps-,dps-", table.concat(shown, ","))
    test.assertEqual("white", drawer.slot.tileSlots[1].glow.color)
    test.assertEqual(nil, drawer.slot.tileSlots[2].glow.color)
    -- The leader may list it: List your party.
    test.assertTrue(addon.lfgButton.listPartyButton.shown)
    test.assertFalse(addon.lfgButton.whoButton.shown)
end)

test.test("Forever an unlisted party whose roles don't fit the role row shows a person tile per member", function()
    local channel = fixtures.newChannel()
    local tool, addon = login(channel, "Tool Box")
    setGameRole(tool, "Hammer", "TANK")
    setGameRole(tool, "Tool", "TANK")

    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    fixtures.deliver(channel)

    addon.lfgButton:OpenDrawer()
    local drawer = addon.lfgButton.drawer
    test.assertEqual("Playing", drawer.party.text)
    -- Two tanks would fill only one Tank tile, so every member gets a
    -- plain tile of their own instead.
    local shown = {}
    local index
    for index = 1, 5 do
        local slot = drawer.slot.tileSlots[index]
        test.assertTrue(slot.shown)
        shown[index] = slot.data.role .. (slot.data.filled and "+" or "-")
    end
    test.assertEqual("any+,any+,any-,any-,any-", table.concat(shown, ","))
end)

test.test("Forever with Auto-list on, forming a party lists it at once for what it looks like it's for", function()
    local channel = fixtures.newChannel()
    local tool, addon = login(channel, "Tool Box")
    local zap = login(channel, "Zap Arcane")
    autoList(addon)

    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    fixtures.deliver(channel)

    test.assertFalse(addon.lfgButton:DrawerOpen())
    test.assertTrue(addon.lfgListing:IsActive())
    test.assertTrue(addon.lfgListing:Guessed())
    local heard = zap.addon.lfgBoard:Listings(zap.time)[1]
    test.assertEqual("questing", heard.kind)
    test.assertEqual("Ironforge", heard.purpose)
    test.assertEqual(2, heard.size)
end)

test.test("Forever with Auto-list on and nothing to guess, forming a party asks; listing it goes through the board",
    function()
    local channel = fixtures.newChannel()
    local tool, addon = login(channel, "Tool Box")
    local zap = login(channel, "Zap Arcane")
    autoList(addon)
    noZone(tool)

    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")

    local button = addon.lfgButton
    test.assertTrue(button:DrawerOpen())
    test.assertEqual("OPEN TO THE GUILD?", button.drawer.heading.text)
    test.assertTrue(button.listButton.shown)
    listOnBoard(button)

    local page = addon.lfgPage
    test.assertTrue(addon.agfWindow:IsOpen())
    test.assertEqual("edit", page:Mode())
    -- Roles in your party: each member's role icon by their name, the
    -- role the game's party menu gave them.
    local toolRow = roleRow(page, "Tool")
    local hammerRow = roleRow(page, "Hammer")
    test.assertTrue(toolRow ~= nil and hammerRow ~= nil)
    test.assertTrue(toolRow.roleIcon.shown)
    setGameRole(tool, "Hammer", "HEALER")
    page:Refresh()
    test.assertEqual("healer", roleRow(page, "Hammer").role)

    page.draft.dungeon = addon.DungeonCatalog.For("forever", nil):Get("strat")
    test.assertTrue(page:Save())
    fixtures.deliver(channel)

    local heard = zap.addon.lfgBoard:Listings(zap.time)[1]
    test.assertEqual(2, heard.size)
    test.assertEqual("Stratholme", heard.purpose)
    test.assertEqual("tank", heard.members[1].role)
    test.assertEqual("healer", heard.members[2].role)
    test.assertEqual("dps", table.concat(heard.openRoles, ","))
    -- Asked once: the drawer no longer asks.
    test.assertFalse(addon.lfgTrigger:Asking())
end)

test.test("Forever closing the drawer on the question is Not looking; the snooze skips the next party", function()
    local channel = fixtures.newChannel()
    local tool, addon = login(channel, "Tool Box")
    autoList(addon)
    noZone(tool)

    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    click(addon.lfgButton.drawerClose)
    test.assertFalse(addon.lfgTrigger:Asking())
    test.assertFalse(addon.lfgListing:IsActive())
    fixtures.deliver(channel)
    test.assertEqual(0, #channel.queue)

    leaveParty(tool)
    partyUp(tool, { "Tool Box", "Zap Arcane" }, "Tool Box")
    test.assertTrue(addon.lfgButton:DrawerOpen())
    click(addon.lfgButton.snoozeButton)
    leaveParty(tool)
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    test.assertFalse(addon.lfgButton:DrawerOpen())
    test.assertFalse(addon.lfgTrigger:Asking())
end)

test.test("Forever a solo listing becomes the party's when someone joins, and ends when it disbands", function()
    local channel = fixtures.newChannel()
    local tool, addon = login(channel, "Tool Box")
    local zap = login(channel, "Zap Arcane")
    test.assertTrue(addon.agfWindow:Open("lfg"))
    addon.lfgPage:StartEditing()
    addon.lfgPage.draft.dungeon = addon.DungeonCatalog.For("forever", nil):Get("strat")
    test.assertTrue(addon.lfgPage:Save())
    fixtures.deliver(channel)

    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    fixtures.deliver(channel)

    test.assertFalse(addon.lfgButton:DrawerOpen())
    test.assertEqual(2, zap.addon.lfgBoard:Listings(zap.time)[1].size)

    leaveParty(tool)
    fixtures.deliver(channel)
    test.assertFalse(addon.lfgListing:IsActive())
    test.assertEqual(0, #zap.addon.lfgBoard:Listings(zap.time))
end)

test.test("Forever in someone else's party, its listing is read-only on the board and the drawer", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    partyUp(hammer, { "Tool Box", "Hammer Smith" }, "Tool Box")
    test.assertFalse(addon.lfgButton:DrawerOpen())
    listOnBoard(toolAddon.lfgButton)
    toolAddon.lfgPage.draft.kind = "raid"
    test.assertTrue(toolAddon.lfgPage:Save())
    fixtures.deliver(channel)

    test.assertTrue(addon.agfWindow:Open("lfg"))
    local page = addon.lfgPage
    test.assertEqual("member", page:Mode())
    test.assertEqual("Raid", page.view.purpose.text)
    test.assertContains(page.view.details.text, "led by Tool Box")
    test.assertFalse(page.editButton.shown)
    test.assertFalse(page.notLookingButton.shown)
    -- A member can't list the party.
    local saved, reason = addon.lfgPage.options.onSave({ kind = "raid" }, nil)
    test.assertFalse(saved)
    test.assertEqual("only your party's leader can list it", reason)
end)

test.test("Forever made leader of a listed party, I take its listing over quietly", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    local zap = login(channel, "Zap Arcane")
    fullNames(tool, hammer)
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    partyUp(hammer, { "Tool Box", "Hammer Smith" }, "Tool Box")
    listOnBoard(toolAddon.lfgButton)
    toolAddon.lfgPage.draft.dungeon = toolAddon.DungeonCatalog.For("forever", nil):Get("strat")
    toolAddon.lfgPage.draft.note = "Live side"
    test.assertTrue(toolAddon.lfgPage:Save())
    fixtures.deliver(channel)

    -- Tool hands Hammer the lead.
    partyUp(hammer, { "Tool Box", "Hammer Smith" }, "Hammer Smith")
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Hammer Smith")
    test.assertFalse(addon.lfgButton:DrawerOpen())
    test.assertTrue(addon.lfgListing:IsActive())
    test.assertEqual("Live side", addon.lfgListing:Note())
    fixtures.runTimers(tool, 5)
    fixtures.deliver(channel)

    test.assertFalse(toolAddon.lfgListing:IsActive())
    local listings = zap.addon.lfgBoard:Listings(zap.time)
    test.assertEqual(1, #listings)
    test.assertEqual("Hammer Smith", listings[1].leader)
    test.assertEqual("Stratholme", listings[1].purpose)
end)

-- Auto-list, filling up, and the hidden button -----------------------------------------

test.test("lfg trigger: with Auto-list off, a new party, the lead, or one led from outside lists and asks nothing", function()
    local off = { autoList = false, canGuess = true }
    local function with(fields)
        local facts = party(off)
        local name, value
        for name, value in pairs(fields) do
            facts[name] = value
        end
        return facts
    end
    local trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    test.assertEqual("", names(trigger:Observe(with({ isLeader = true, leaderKey = "me", size = 2 }), 0)))
    test.assertFalse(trigger:Asking())

    -- Made leader of an unlisted party.
    trigger = newTrigger()
    trigger:Observe(with({ size = 3 }), 0)
    test.assertEqual("", names(trigger:Observe(with({ isLeader = true, leaderKey = "me", size = 3,
        listingOf = function() return nil end }), 0)))

    -- Outsiders, or led from outside the guild.
    trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    test.assertEqual("", names(trigger:Observe(with({ isLeader = true, leaderKey = "me", size = 2, outsiders = 1 }),
        0)))
    trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    test.assertEqual("", names(trigger:Observe(with({ leaderKey = "stranger", guildLed = false, size = 2 }), 0)))

    -- The button hidden: no reminder either.
    trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    test.assertEqual("", names(trigger:Observe(with({ isLeader = true, leaderKey = "me", hidden = true }), 0)))

    -- Takeovers and the rest don't depend on it.
    trigger = newTrigger()
    trigger:Observe(with({}), 0)
    local listed = { id = "tool", purpose = "Stratholme" }
    test.assertEqual("takeOver", names(trigger:Observe(with({ isLeader = true, leaderKey = "me",
        listingOf = function() return listed end }), 0)))
    trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    test.assertEqual("joined", names(trigger:Observe(with({ isLeader = true, leaderKey = "me", listed = true }), 0)))
end)

test.test("lfg trigger: with Auto-list on, a party is listed at once for the guessed purpose, unless Not looking", function()
    local trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    test.assertEqual("autoList", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", size = 2,
        canGuess = true }), 0)))
    test.assertFalse(trigger:Asking())

    -- Made leader of an unlisted party: listed too.
    trigger = newTrigger()
    trigger:Observe(party({ size = 3 }), 0)
    test.assertEqual("autoList", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", size = 3,
        canGuess = true, listingOf = function() return nil end }), 0)))

    -- Not looking (or ending its listing) holds it back for this party only.
    trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    trigger:Observe(party({ isLeader = true, leaderKey = "me", size = 2, canGuess = true }), 0)
    trigger:NotLooking()
    trigger:Observe(party({ size = 2 }), 10)
    test.assertEqual("", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", size = 2,
        canGuess = true }), 20)))
    trigger:Observe(SOLO, 30)
    test.assertEqual("autoList", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", size = 2,
        canGuess = true }), 40)))

    -- "Don't ask for 30 minutes" holds back questions, not the listing itself.
    trigger:Snooze(50)
    trigger:Observe(SOLO, 60)
    test.assertEqual("autoList", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", size = 2,
        canGuess = true }), 70)))
    trigger:Observe(SOLO, 80)
    test.assertEqual("", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", size = 2 }), 90)))

    -- With outsiders it still asks whether to list it.
    trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    test.assertEqual("gate", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", size = 2,
        outsiders = 1, canGuess = true }), 0)))
end)

test.test("lfg trigger: the party filling up lists and asks nothing, Auto-list on or off", function()
    local _, on
    for _, on in ipairs({ true, false }) do
        local trigger = newTrigger()
        trigger:Observe(party({ isLeader = true, leaderKey = "me", size = 4, guildmates = 3, autoList = on }), 0)
        test.assertEqual("", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", size = 5,
            guildmates = 4, autoList = on, canGuess = true }), 0)))
        trigger = newTrigger()
        trigger:Observe(party({ size = 4, guildmates = 2, autoList = on }), 0)
        test.assertEqual("", names(trigger:Observe(party({ size = 5, guildmates = 2, autoList = on }), 0)))
    end
end)

test.test("lfg trigger: with the button hidden nothing is listed; Auto-list on gets a reminder", function()
    local trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    test.assertEqual("remind", names(trigger:Observe(party({ isLeader = true, leaderKey = "me",
        size = 2, guildmates = 1, hidden = true, canGuess = true }), 0)))
    test.assertFalse(trigger:Asking())

    trigger = newTrigger()
    trigger:Observe(party({ size = 3, hidden = true }), 0)
    test.assertEqual("remind", names(trigger:Observe(party({ isLeader = true, leaderKey = "me",
        size = 3, hidden = true, listingOf = function() return nil end }), 0)))
end)

test.test("lfg listing: the guess is the dungeon, else questing here; a guess follows into a dungeon", function()
    local addon = newListing()
    local LfgListing = addon.LfgListing
    local strat = { name = "Stratholme", minLevel = 58, maxLevel = 60 }

    test.assertEqual("dungeon", LfgListing.Guess(strat, "Eastern Plaguelands", nil).kind)
    local questing = LfgListing.Guess(nil, "Duskwood", { minLevel = 18, maxLevel = 30 })
    test.assertEqual("Duskwood", questing.zone)
    test.assertEqual(18, questing.minLevel)
    test.assertEqual(nil, LfgListing.Guess(nil, nil, nil))

    local listing = LfgListing.Create()
    listing:Start(questing, nil, 0, true, true)
    test.assertTrue(listing:Guessed())
    test.assertTrue(listing:EnteredDungeon(strat))
    test.assertEqual("Stratholme", listing:Purpose().dungeon.name)
    test.assertFalse(listing:EnteredDungeon(strat))

    -- Set by hand: left alone.
    listing:Update(questing, nil)
    test.assertFalse(listing:Guessed())
    test.assertFalse(listing:EnteredDungeon(strat))
    test.assertEqual("questing", listing:Purpose().kind)
end)

CHARACTERS["Spark Arcane"] = { class = "MAGE" }
CHARACTERS["Bolt Smith"] = { class = "PRIEST" }

local FIVE = { "Tool Box", "Hammer Smith", "Zap Arcane", "Spark Arcane", "Bolt Smith" }

test.test("Forever a full party with guildmates isn't listed with Auto-list off", function()
    local channel = fixtures.newChannel()
    local tool, addon = login(channel, "Tool Box")
    local hammer = login(channel, "Hammer Smith")
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    partyUp(tool, FIVE, "Tool Box")
    fixtures.deliver(channel)

    test.assertFalse(addon.lfgTrigger:Asking())
    test.assertFalse(addon.lfgListing:IsActive())
    test.assertEqual(nil, hammer.addon.lfgBoard:Listings(hammer.time)[1])
end)

test.test("Forever an auto-listed party fills up with nothing more asked, and its guess follows it into a dungeon",
    function()
    local channel = fixtures.newChannel()
    local tool, addon = login(channel, "Tool Box")
    local hammer = login(channel, "Hammer Smith")
    autoList(addon)
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    test.assertTrue(addon.lfgListing:Guessed())

    partyUp(tool, FIVE, "Tool Box")
    fixtures.deliver(channel)

    test.assertFalse(addon.lfgTrigger:Asking())
    test.assertTrue(addon.lfgListing:Guessed())
    local heard = hammer.addon.lfgBoard:Listings(hammer.time)[1]
    test.assertEqual("questing", heard.kind)
    test.assertEqual("Ironforge", heard.purpose)
    test.assertEqual(5, heard.size)

    tool.environment.GetInstanceInfo = function()
        return "Stratholme", "party"
    end
    fixtures.fire(tool, "ZONE_CHANGED_NEW_AREA")
    fixtures.deliver(channel)
    heard = hammer.addon.lfgBoard:Listings(hammer.time)[1]
    test.assertEqual("dungeon", heard.kind)
    test.assertEqual("Stratholme", heard.purpose)
end)

test.test("Forever a purpose set by hand stays when the party enters a dungeon", function()
    local channel = fixtures.newChannel()
    local tool, addon = login(channel, "Tool Box")
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    listOnBoard(addon.lfgButton)
    addon.lfgPage.draft.kind = "raid"
    test.assertTrue(addon.lfgPage:Save())

    tool.environment.GetInstanceInfo = function()
        return "Stratholme", "party"
    end
    fixtures.fire(tool, "ZONE_CHANGED_NEW_AREA")

    test.assertEqual("raid", addon.lfgListing:Purpose().kind)
end)

test.test("Forever a questing listing stays in its zone when the leader moves; nothing is asked", function()
    local channel = fixtures.newChannel()
    local tool, addon = login(channel, "Tool Box")
    local hammer = login(channel, "Hammer Smith")
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    listOnBoard(addon.lfgButton)
    addon.lfgPage.draft.kind = "questing"
    test.assertTrue(addon.lfgPage:Save())
    addon.lfgButton:CloseDrawer(true)
    fixtures.deliver(channel)

    -- Another zone, a building, a dungeon: no question, no change.
    local _, place
    for _, place in ipairs({ "Dun Morogh", "Wetlands", "The Great Forge" }) do
        tool.zone = { name = place, mapID = tool.zone.mapID }
        fixtures.fire(tool, "ZONE_CHANGED_NEW_AREA")
        fixtures.fire(tool, "ZONE_CHANGED_INDOORS")
        test.assertFalse(addon.lfgButton:DrawerOpen())
        test.assertEqual("Ironforge", addon.lfgListing:Purpose().zone)
    end
    tool.inInstance = "party"
    tool.zone = { name = "Stratholme", mapID = tool.zone.mapID }
    fixtures.fire(tool, "ZONE_CHANGED_NEW_AREA")
    test.assertFalse(addon.lfgButton:DrawerOpen())
    fixtures.deliver(channel)
    test.assertEqual("Ironforge", hammer.addon.lfgBoard:Listings(hammer.time)[1].purpose)
    -- The drawer has no zone question to show.
    test.assertEqual(nil, addon.LfgDrawerModel.ZONE)
    test.assertEqual(nil, addon.LfgButton.ZONE_TEXT)
end)

test.test("Forever with the button hidden, a new party is never listed; Auto-list on says why", function()
    local channel = fixtures.newChannel()
    local tool, addon = login(channel, "Tool Box")
    local hammer = login(channel, "Hammer Smith")
    addon.settings:Set("lfgButton", false)
    test.assertFalse(addon.lfgButton:IsShowing())

    -- Auto-list off: nothing at all.
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    fixtures.deliver(channel)
    test.assertFalse(addon.lfgListing:IsActive())
    test.assertEqual(nil, tool.messages[1])
    leaveParty(tool)

    -- On: still nothing listed, but a line says why, and how to list it.
    autoList(addon)
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    fixtures.deliver(channel)

    test.assertFalse(addon.lfgButton:DrawerOpen())
    test.assertFalse(addon.lfgTrigger:Asking())
    test.assertFalse(addon.lfgListing:IsActive())
    test.assertContains(tool.messages[#tool.messages],
        "Your party wasn't listed on the Guild LFG Board: your LFG button is hidden. Type /agf lfg to list it.")
    test.assertEqual(0, #hammer.addon.lfgBoard:Listings(hammer.time))
end)

-- Parties led from outside the guild ----------------------------------------------------

test.test("lfg trigger: a party with players outside the guild asks first whether to list it", function()
    local trigger, LfgTrigger = newTrigger()
    trigger:Observe(SOLO, 0)
    test.assertEqual(LfgTrigger.GATE, names(trigger:Observe(party({ isLeader = true, leaderKey = "me",
        outsiders = 1, size = 2 }), 0)))
    test.assertTrue(trigger:Asking())
    test.assertTrue(trigger:Gating())

    -- No: nothing more is asked in this party, even made leader again.
    trigger:NotLooking()
    trigger:Observe(party({ outsiders = 1, size = 2 }), 10)
    test.assertEqual("", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", outsiders = 1,
        size = 2 }), 20)))
    test.assertFalse(trigger:Asking())

    -- Made leader of an unlisted party with an outsider in it: asked first.
    trigger = newTrigger()
    trigger:Observe(party({ outsiders = 1, size = 2 }), 0)
    test.assertEqual("gate", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", outsiders = 1,
        size = 2, listingOf = function() return nil end }), 0)))
end)

test.test("lfg trigger: a party with outsiders is never listed quietly", function()
    local trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    test.assertEqual("", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", outsiders = 1,
        size = 2, hidden = true }), 0)))

    trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    trigger:Observe(party({ isLeader = true, leaderKey = "me", size = 2, outsiders = 1 }), 0)
    test.assertEqual("", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", size = 5,
        guildmates = 1, outsiders = 3 }), 0)))
    test.assertTrue(trigger:Gating())
end)

test.test("lfg trigger: led from outside the guild, its guildmates are asked; the first yes is contact", function()
    local trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    test.assertEqual("gate", names(trigger:Observe(party({ leaderKey = "stranger", guildLed = false,
        outsiders = 1, selfKey = "me", present = { "me", "zap" } }), 0)))

    -- I say yes.
    trigger:Claim("me")
    test.assertEqual("me", trigger:Contact())
    test.assertFalse(trigger:Asking())

    -- Someone else said yes first: they're contact, and I'm not asked.
    trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    trigger:Observe(party({ leaderKey = "stranger", guildLed = false, outsiders = 1, selfKey = "me",
        present = { "me", "zap" } }), 0)
    test.assertFalse(trigger:Claimed("zap", "me"))
    test.assertEqual("zap", trigger:Contact())
    test.assertFalse(trigger:Asking())

    -- Both at once: the lower key keeps it.
    trigger:Claim("me")
    test.assertFalse(trigger:Claimed("zap", "me"))
    test.assertEqual("me", trigger:Contact())
    test.assertTrue(trigger:Claimed("amy", "me"))
    test.assertEqual("amy", trigger:Contact())

    -- Hidden button: never asked.
    trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    test.assertEqual("", names(trigger:Observe(party({ leaderKey = "stranger", guildLed = false, outsiders = 1,
        selfKey = "me", present = { "me" }, hidden = true }), 0)))
end)

test.test("lfg trigger: handing the lead to someone outside the guild keeps me on as contact", function()
    local trigger = newTrigger()
    trigger:Observe(party({ isLeader = true, leaderKey = "me", listed = true, selfKey = "me" }), 0)
    test.assertEqual("claim", names(trigger:Observe(party({ leaderKey = "stranger", guildLed = false,
        outsiders = 1, listed = true, selfKey = "me", present = { "me" } }), 0)))
    test.assertEqual("me", trigger:Contact())
    -- Nothing changes while I'm still there.
    test.assertEqual("", names(trigger:Observe(party({ leaderKey = "stranger", guildLed = false,
        outsiders = 1, listed = true, selfKey = "me", present = { "me" } }), 0)))
end)

test.test("lfg trigger: when the contact or guild leader goes, the first guildmate left takes it over", function()
    local listed = { id = "tool", purpose = "Stratholme" }
    local function listingOf(key)
        return key == "tool" and listed or nil
    end
    local function led(fields)
        local facts = party({ leaderKey = "stranger", guildLed = false, outsiders = 1, selfKey = "me",
            listingOf = listingOf })
        local name, value
        for name, value in pairs(fields) do
            facts[name] = value
        end
        return facts
    end

    -- The contact (tool) leaves; I'm first of those left.
    local trigger = newTrigger()
    trigger:Observe(led({ present = { "me", "tool" } }), 0)
    trigger:Claimed("tool", "me")
    local actions = trigger:Observe(led({ present = { "me", "zap" } }), 10)
    test.assertEqual("takeOver,claim", names(actions))
    test.assertEqual(listed, actions[1].listing)
    test.assertEqual("me", trigger:Contact())

    -- Someone else is first: they take it, I do nothing.
    trigger = newTrigger()
    trigger:Observe(led({ present = { "me", "tool" } }), 0)
    trigger:Claimed("tool", "me")
    test.assertEqual("", names(trigger:Observe(led({ present = { "amy", "me" } }), 10)))
    test.assertEqual("amy", trigger:Contact())

    -- The guild leader logs off (the lead stays with them): taken over too.
    trigger = newTrigger()
    trigger:Observe(party({ leaderKey = "tool", selfKey = "me", present = { "me", "tool" } }), 0)
    test.assertEqual("takeOver,claim", names(trigger:Observe(led({ leaderKey = "tool", outsiders = 0,
        present = { "me" } }), 10)))

    -- Nothing was listed: nothing to take over, and nobody's asked again.
    trigger = newTrigger()
    trigger:Observe(led({ present = { "me", "tool" } }), 0)
    trigger:Claimed("tool", "me")
    test.assertEqual("", names(trigger:Observe(led({ present = { "me" }, listingOf = function() return nil end }),
        10)))
end)

-- LfgProtocol and LfgBoard: contacts ---------------------------------------------------

test.test("lfg protocol: contact claims, contact listings and ends by leaving are validated", function()
    local addon = test.newAddon("Core/LfgProtocol.lua")
    local protocol = addon.LfgProtocol
    test.assertTrue(protocol.IsValid(protocol.Contact("Stranger")))
    test.assertFalse(protocol.IsValid(protocol.Contact(nil)))
    test.assertFalse(protocol.IsValid(protocol.Contact("")))
    test.assertFalse(protocol.IsValid(protocol.Contact(string.rep("a", protocol.TEXT_LETTERS + 1))))
    test.assertFalse(protocol.IsValid(protocol.Contact(7)))

    test.assertTrue(protocol.IsValid(protocol.End(true)))
    test.assertEqual(true, protocol.End(true).lf)
    test.assertEqual(nil, protocol.End().lf)
    local bad = protocol.End()
    bad.lf = "yes"
    test.assertFalse(protocol.IsValid(bad))

    local listing = protocol.Listing({ k = "raid", s = 1, x = 40, mb = { { n = "Tool" } }, aj = true, ct = true })
    test.assertTrue(protocol.IsValid(listing))
    listing.ct = false
    test.assertFalse(protocol.IsValid(listing))
end)

test.test("lfg board: a listing ended by leaving is kept for a guildmate to take over", function()
    local addon = test.newAddon("Core/LfgProtocol.lua", "Core/LfgRelevance.lua", "Core/LfgReach.lua", "Core/LfgBoard.lua")
    local board = addon.LfgBoard.Create()
    local message = addon.LfgProtocol.Listing({ k = "raid", s = 2, x = 40,
        mb = { { n = "Stranger" }, { n = "Tool" } }, aj = true, ct = true })
    board:OnListing(message, "tool", "Tool-Camelot", 0)
    test.assertTrue(board:Get("tool", 0).contact)
    board:OnEnd("tool", true)
    test.assertEqual(nil, board:Get("tool", 0))
    test.assertEqual("Tool", board:Ended("tool").leader)

    -- Heard again, it's live; ended plainly, it's gone for good.
    board:OnListing(message, "tool", "Tool-Camelot", 10)
    test.assertEqual(nil, board:Ended("tool"))
    board:OnEnd("tool")
    test.assertEqual(nil, board:Ended("tool"))
end)

test.test("lfg listing: a listing announced by its contact says so", function()
    local addon = test.newAddon("Core/LfgProtocol.lua", "Core/LfgListing.lua")
    local listing = addon.LfgListing.Create()
    listing:Start({ kind = "raid" }, nil, 0, true)
    test.assertEqual(true, listing:Announcement({ { name = "Stranger", isPlayer = false },
        { name = "Tool", isPlayer = true } }).ct)
    test.assertEqual(nil, listing:Announcement({ { name = "Tool", isPlayer = true } }).ct)
end)

test.test("Forever a party led from outside the guild: the first guildmate to say yes is its contact", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    local zap = login(channel, "Zap Arcane")
    autoList(toolAddon)
    autoList(addon)
    local members = { "Stranger Danger", "Tool Box", "Hammer Smith" }
    partyUp(tool, members, "Stranger Danger")
    partyUp(hammer, members, "Stranger Danger")

    -- Both guildmates are asked whether to list it.
    local button = toolAddon.lfgButton
    test.assertTrue(button:DrawerOpen())
    test.assertEqual(toolAddon.LfgButton.GATE_TEXT, button.drawer.question.text)
    test.assertEqual("Yes", button.listButton.label.text)
    test.assertFalse(button.snoozeButton.shown)
    test.assertTrue(addon.lfgTrigger:Gating())

    -- Tool says yes first, and lists it as its contact.
    listOnBoard(button)
    fixtures.deliver(channel)
    test.assertFalse(addon.lfgTrigger:Asking())
    test.assertEqual("edit", toolAddon.lfgPage:Mode())
    toolAddon.lfgPage.draft.kind = "raid"
    test.assertTrue(toolAddon.lfgPage:Save())
    fixtures.deliver(channel)

    local heard = zap.addon.lfgBoard:Listings(zap.time)[1]
    test.assertTrue(heard.contact)
    test.assertEqual("Tool Box", heard.leader)
    test.assertEqual("Stranger", heard.members[1].name)
    test.assertTrue(zap.addon.agfWindow:Open("lfg"))
    local card = zap.addon.lfgPage.largeCards[1]
    test.assertContains(card.details.text, "contact Tool Box")
    test.assertEqual("Whisper Tool Box", card.whisper.label.text)
    -- Whisper goes to the contact, who speaks for the party; the leader's
    -- own name (its menu) whispers the leader.
    test.assertEqual("Stranger", card.members[1].whisper)

    -- Hammer sees it read-only, named by its contact, and can't edit it.
    test.assertTrue(addon.agfWindow:Open("lfg"))
    test.assertEqual("member", addon.lfgPage:Mode())
    test.assertContains(addon.lfgPage.view.details.text, "contact Tool Box")
    local saved = addon.lfgPage.options.onSave({ kind = "raid" }, nil)
    test.assertFalse(saved)
end)

test.test("Forever with Auto-list off, a party led from outside the guild asks its guildmates nothing", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local members = { "Stranger Danger", "Tool Box", "Hammer Smith" }
    partyUp(tool, members, "Stranger Danger")

    test.assertFalse(toolAddon.lfgButton:DrawerOpen())
    test.assertFalse(toolAddon.lfgTrigger:Asking())
    test.assertFalse(toolAddon.lfgListing:IsActive())
end)

test.test("Forever when the contact leaves, a guildmate still in the party takes the listing over", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    local zap = login(channel, "Zap Arcane")
    autoList(toolAddon)
    autoList(addon)
    fullNames(tool, hammer)
    local members = { "Stranger Danger", "Tool Box", "Hammer Smith" }
    partyUp(tool, members, "Stranger Danger")
    partyUp(hammer, members, "Stranger Danger")
    listOnBoard(toolAddon.lfgButton)
    fixtures.deliver(channel)
    toolAddon.lfgPage.draft.kind = "raid"
    toolAddon.lfgPage.draft.note = "Come along"
    test.assertTrue(toolAddon.lfgPage:Save())
    fixtures.deliver(channel)

    leaveParty(tool)
    fixtures.deliver(channel)
    partyUp(hammer, { "Stranger Danger", "Hammer Smith" }, "Stranger Danger")
    fixtures.deliver(channel)

    test.assertTrue(addon.lfgListing:IsActive())
    test.assertEqual("Come along", addon.lfgListing:Note())
    local listings = zap.addon.lfgBoard:Listings(zap.time)
    test.assertEqual(1, #listings)
    test.assertEqual("Hammer Smith", listings[1].leader)
    test.assertTrue(listings[1].contact)

    -- With no guildmate left, the listing goes with the last one.
    leaveParty(hammer)
    fixtures.deliver(channel)
    test.assertEqual(0, #zap.addon.lfgBoard:Listings(zap.time))
end)

test.test("Forever when a listed guild leader logs off, a guildmate in the party takes the listing over", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    local zap = login(channel, "Zap Arcane")
    autoList(toolAddon)
    autoList(addon)
    fullNames(tool, hammer)
    local members = { "Tool Box", "Hammer Smith", "Stranger Danger" }
    partyUp(tool, members, "Tool Box")
    partyUp(hammer, members, "Tool Box")
    -- The leader is asked first whether to list a party with an outsider.
    test.assertTrue(toolAddon.lfgTrigger:Gating())
    listOnBoard(toolAddon.lfgButton)
    toolAddon.lfgPage.draft.kind = "raid"
    test.assertTrue(toolAddon.lfgPage:Save())
    fixtures.deliver(channel)
    test.assertEqual(1, #zap.addon.lfgBoard:Listings(zap.time))

    -- Tool logs off, still leading.
    hammer.environment.UnitIsConnected = function(unit) return unit ~= "party1" end
    fixtures.fire(hammer, "CHAT_MSG_SYSTEM", "Tool Box has gone offline.")
    fixtures.fire(zap, "CHAT_MSG_SYSTEM", "Tool Box has gone offline.")
    fixtures.deliver(channel)

    test.assertTrue(addon.lfgListing:IsActive())
    test.assertEqual(hammer.addon.rosterController:SelfKey(), addon.lfgTrigger:Contact())
    local listings = zap.addon.lfgBoard:Listings(zap.time)
    test.assertEqual(1, #listings)
    test.assertEqual("Hammer Smith", listings[1].leader)
    test.assertTrue(listings[1].contact)
end)

-- Ask to join --------------------------------------------------------------------------

-- Tool lists Stratholme alone; Hammer opens the board.
local function listedStrat(channel)
    local tool, toolAddon = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    test.assertTrue(toolAddon.agfWindow:Open("lfg"))
    toolAddon.lfgPage:StartEditing()
    toolAddon.lfgPage.draft.dungeon = toolAddon.DungeonCatalog.For("forever", nil):Get("strat")
    test.assertTrue(toolAddon.lfgPage:Save())
    fixtures.deliver(channel)
    test.assertTrue(addon.agfWindow:Open("lfg"))
    return tool, toolAddon, hammer, addon
end

test.test("Forever Ask to join reaches the leader as a request under the drawer; Invite invites", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = listedStrat(channel)
    local invited
    tool.environment.C_PartyInfo = { InviteUnit = function(name) invited = name end }
    test.assertFalse(toolAddon.lfgButton:DrawerOpen())

    local card = addon.lfgPage.largeCards[1]
    test.assertTrue(card.ask.shown)
    test.assertEqual("Ask to join", card.ask.label.text)
    click(card.ask)
    -- The paladin could heal or DPS: a menu picks.
    test.assertTrue(addon.lfgPage.roleMenu:IsOpen())
    click(addon.lfgPage.roleMenu.rows[1])
    test.assertEqual("pending", addon.lfgBoard:Request(card.listing.id, hammer.time).state)
    addon.lfgPage:Refresh()
    test.assertEqual("Asked \194\183 pending", card.ask.label.text)
    fixtures.deliver(channel)

    -- The leader's drawer opens with the request under it.
    local button = toolAddon.lfgButton
    test.assertTrue(button:DrawerOpen())
    local toast = button.toasts[1]
    test.assertTrue(toast.shown)
    test.assertContains(toast.name.text, "Hammer")
    test.assertEqual("Healer, 60", toast.details.text)
    -- Nothing was invited by itself.
    test.assertEqual(nil, invited)

    click(toast.invite)
    test.assertEqual("Hammer Smith", string.match(invited, "^[^%-]+"))
    test.assertFalse(toast.shown)
    fixtures.deliver(channel)
    test.assertEqual("accepted", addon.lfgBoard:Request(card.listing.id, hammer.time).state)
    addon.lfgPage:Refresh()
    test.assertEqual("Invited", card.ask.label.text)
end)

test.test("Forever Decline tells the asker no", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = listedStrat(channel)
    local card = addon.lfgPage.largeCards[1]
    click(card.ask)
    click(addon.lfgPage.roleMenu.rows[2])
    fixtures.deliver(channel)
    test.assertEqual("DPS, 60", toolAddon.lfgButton.toasts[1].details.text)

    click(toolAddon.lfgButton.toasts[1].decline)
    fixtures.deliver(channel)
    test.assertEqual("declined", addon.lfgBoard:Request(card.listing.id, hammer.time).state)
end)

test.test("Forever a leader with the LFG button hidden is whispered instead, and takes no asks", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = listedStrat(channel)
    toolAddon.lfgButton.options.onHide()
    fixtures.deliver(channel)

    addon.lfgPage:Refresh()
    local card = addon.lfgPage.largeCards[1]
    test.assertFalse(card.ask.shown)
    test.assertTrue(card.whisper.shown)
    test.assertEqual("Whisper Tool Box", card.whisper.label.text)

    -- An ask sent anyway goes nowhere.
    addon.lfgPage.options.onAsk(card.listing, "healer")
    fixtures.deliver(channel)
    test.assertFalse(toolAddon.lfgButton:DrawerOpen())
end)

-- Records each sound `world`'s client is asked to play.
local function listenForSounds(world)
    world.sounds = {}
    world.environment.PlaySound = function(kit, channel)
        table.insert(world.sounds, tostring(kit) .. "@" .. tostring(channel))
        return world.soundMissing ~= true
    end
    world.environment.PlaySoundFile = function(file, channel)
        table.insert(world.sounds, file .. "@" .. tostring(channel))
        return true
    end
end

test.test("Forever a new Ask to join plays the ready-check sound, over every window, and asked again is quiet",
    function()
        local channel = fixtures.newChannel()
        local tool, toolAddon, hammer, addon = listedStrat(channel)
        listenForSounds(tool)
        test.assertTrue(toolAddon.settings:Get("lfgAskSound"))
        local card = addon.lfgPage.largeCards[1]
        click(card.ask)
        click(addon.lfgPage.roleMenu.rows[1])
        fixtures.deliver(channel)

        -- Forever's client names no SOUNDKIT: the ready check's own id.
        test.assertEqual("8960@Master", table.concat(tool.sounds, ","))
        local toast = toolAddon.lfgButton.toasts[1]
        test.assertTrue(toast.shown)
        test.assertEqual("DIALOG", toast.strata, "above the AGF window's HIGH")

        -- The same asker asking again replaces their request, without a sound.
        addon.lfgPage.options.onAsk(card.listing, "healer")
        fixtures.deliver(channel)
        test.assertEqual(1, #tool.sounds)
    end)

test.test("Forever with the sound switched off in the LFG gear popup, a new Ask to join is silent", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = listedStrat(channel)
    listenForSounds(tool)
    toolAddon.agfWindow:Open("lfg")
    toolAddon.agfWindow:ToggleSettingsPopup()
    local switch = toolAddon.agfWindow:Switches("lfgAskSound")[1]
    test.assertTrue(switch:IsOn())
    switch.scripts.OnClick(switch)
    test.assertFalse(toolAddon.settings:Get("lfgAskSound"))
    test.assertEqual(false, tool.database.lfgAskSound, "saved, so it survives a reload")

    local card = addon.lfgPage.largeCards[1]
    click(card.ask)
    click(addon.lfgPage.roleMenu.rows[1])
    fixtures.deliver(channel)

    test.assertTrue(toolAddon.lfgButton.toasts[1].shown)
    test.assertEqual(0, #tool.sounds)
end)

test.test("Forever an unanswered request expires after two minutes, and the asker hears so", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = listedStrat(channel)
    local card = addon.lfgPage.largeCards[1]
    click(card.ask)
    click(addon.lfgPage.roleMenu.rows[1])
    fixtures.deliver(channel)
    local toast = toolAddon.lfgButton.toasts[1]
    test.assertTrue(toast.shown)

    fixtures.runTimers(tool, toolAddon.LfgRequests.EXPIRE_SECONDS)
    test.assertFalse(toast.shown)
    fixtures.deliver(channel)
    test.assertEqual("expired", addon.lfgBoard:Request(card.listing.id, hammer.time).state)
end)

test.test("Forever an ask for a role that's taken is declined with role filled", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = listedStrat(channel)
    -- The warrior leads as the tank; the tank slot isn't open.
    local listing = addon.lfgPage.largeCards[1].listing
    test.assertEqual("healer,dps", table.concat(listing.openRoles, ","))
    addon.lfgPage.options.onAsk(listing, "tank")
    fixtures.deliver(channel)
    test.assertEqual(nil, toolAddon.lfgButton.toasts[1])
    fixtures.deliver(channel)
    local request = addon.lfgBoard:Request(listing.id, hammer.time)
    test.assertEqual("declined", request.state)
    test.assertTrue(request.roleFilled)
end)

test.test("Forever in Do Not Disturb, Ask to join requests are declined without a prompt", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = listedStrat(channel)
    test.assertTrue(toolAddon.settings:Set("dnd", true))
    local card = addon.lfgPage.largeCards[1]
    click(card.ask)
    click(addon.lfgPage.roleMenu.rows[1])
    fixtures.deliver(channel)
    test.assertFalse(toolAddon.lfgButton:DrawerOpen())
    test.assertEqual(nil, toolAddon.lfgButton.toasts[1])
    fixtures.deliver(channel)
    test.assertEqual("declined", addon.lfgBoard:Request(card.listing.id, hammer.time).state)
end)

test.test("Forever an invite the game refuses keeps the request, to try again", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = listedStrat(channel)
    tool.environment.C_PartyInfo = { InviteUnit = function() error("refused") end }
    local card = addon.lfgPage.largeCards[1]
    click(card.ask)
    click(addon.lfgPage.roleMenu.rows[1])
    fixtures.deliver(channel)
    local toast = toolAddon.lfgButton.toasts[1]

    click(toast.invite)
    test.assertTrue(toast.shown)
    test.assertContains(tool.messages[#tool.messages], "Couldn't invite Hammer")
    fixtures.deliver(channel)
    test.assertEqual("pending", addon.lfgBoard:Request(card.listing.id, hammer.time).state)
end)

test.test("Forever an ask whispered from outside the guild never reaches the leader", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, _, addon = listedStrat(channel)
    click(addon.lfgPage.largeCards[1].ask)
    click(addon.lfgPage.roleMenu.rows[1])
    -- Hammer's ask, whispered instead by someone outside the guild.
    local index
    for index = 1, #channel.queue do
        local message = channel.queue[index]
        if message.distribution == "WHISPER" then
            tool.commHandlers[message.prefix](message.prefix, message.text, "WHISPER", "Stranger Danger")
        end
    end
    test.assertFalse(toolAddon.lfgButton:DrawerOpen())
    test.assertEqual(nil, toolAddon.lfgButton.toasts[1])
    -- The same ask from Hammer gets through.
    fixtures.deliver(channel)
    test.assertTrue(toolAddon.lfgButton.toasts[1].shown)
end)

test.test("Forever the roles the game's party menu gives go out with the listing", function()
    local channel = fixtures.newChannel()
    local tool, addon = login(channel, "Tool Box")
    local zap = login(channel, "Zap Arcane")
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    setGameRole(tool, "Hammer", "DAMAGER")
    listOnBoard(addon.lfgButton)
    local page = addon.lfgPage
    test.assertEqual("dps", roleRow(page, "Hammer").role)
    page.draft.dungeon = addon.DungeonCatalog.For("forever", nil):Get("strat")
    test.assertTrue(page:Save())
    fixtures.deliver(channel)
    test.assertEqual("dps", zap.addon.lfgBoard:Listings(zap.time)[1].members[2].role)
end)

-- Someone left --------------------------------------------------------------------------

local function fullParty(fields)
    return party(fields and fields or { isLeader = true, leaderKey = "me", listed = true, size = 5, guildmates = 4 })
end

test.test("lfg trigger: someone leaving a full, listed party opens the slot, which waits for an answer",
    function()
        local trigger = newTrigger()
        trigger:Observe(fullParty(), 0)
        test.assertFalse(trigger:SlotOpen())

        local four = fullParty()
        four.size = 4
        test.assertEqual("slotOpen", names(trigger:Observe(four, 10)))
        test.assertTrue(trigger:SlotOpen())
        -- No popup: nothing is asked.
        test.assertFalse(trigger:Asking())

        -- Unanswered, it stays open: nothing posts it on a timer.
        test.assertEqual("", names(trigger:Observe(four, 10 + 60 * 60)))
        test.assertTrue(trigger:SlotOpen())
        test.assertEqual(nil, trigger.SlotDue)
    end)

test.test("lfg trigger: another leaving or the party disbanding while it's open keeps the slot off", function()
    local trigger = newTrigger()
    trigger:Observe(fullParty(), 0)
    local four = fullParty()
    four.size = 4
    trigger:Observe(four, 0)
    local three = fullParty()
    three.size = 3
    test.assertEqual("", names(trigger:Observe(three, 20)))
    test.assertFalse(trigger:SlotOpen())

    trigger = newTrigger()
    trigger:Observe(fullParty(), 0)
    trigger:Observe(four, 0)
    test.assertEqual("end", names(trigger:Observe({ inGroup = false, listed = true }, 20)))
    test.assertFalse(trigger:SlotOpen())
end)

test.test("lfg trigger: Yes posts the open slot, No keeps it off; filling up again closes the question", function()
    local trigger = newTrigger()
    local four = fullParty()
    four.size = 4
    trigger:Observe(fullParty(), 0)
    trigger:Observe(four, 0)
    test.assertTrue(trigger:SlotAnswered(false))
    test.assertFalse(trigger:SlotOpen())
    test.assertFalse(trigger:SlotAnswered(true))

    trigger = newTrigger()
    trigger:Observe(fullParty(), 0)
    trigger:Observe(four, 0)
    test.assertTrue(trigger:SlotAnswered(true))
    test.assertFalse(trigger:SlotOpen())

    trigger = newTrigger()
    trigger:Observe(fullParty(), 0)
    trigger:Observe(four, 0)
    test.assertEqual("", names(trigger:Observe(fullParty(), 5)))
    test.assertFalse(trigger:SlotOpen())
end)

test.test("lfg trigger: a guildmate in the party is asked too, when the party's listed; an unlisted one isn't",
    function()
        local trigger = newTrigger()
        local listed = { id = "tool" }
        local member = party({ size = 5, guildmates = 4, listingOf = function(key)
            return key == "tool" and listed or nil
        end })
        trigger:Observe(member, 0)
        member.size = 4
        test.assertEqual("slotOpen", names(trigger:Observe(member, 0)))

        trigger = newTrigger()
        local unlisted = party({ size = 5, guildmates = 4 })
        trigger:Observe(unlisted, 0)
        unlisted.size = 4
        test.assertEqual("", names(trigger:Observe(unlisted, 0)))
        test.assertFalse(trigger:SlotOpen())
    end)

test.test("lfg trigger: with the button hidden, the leader gets a reminder and nothing is posted", function()
    local trigger = newTrigger()
    local hidden = fullParty()
    hidden.hidden = true
    trigger:Observe(hidden, 0)
    hidden.size = 4
    test.assertEqual("slotRemind", names(trigger:Observe(hidden, 0)))
    test.assertFalse(trigger:SlotOpen())

    -- A member who isn't the lister: not even a reminder.
    trigger = newTrigger()
    local member = party({ size = 5, guildmates = 4, hidden = true, listingOf = function()
        return { id = "tool" }
    end })
    trigger:Observe(member, 0)
    member.size = 4
    test.assertEqual("", names(trigger:Observe(member, 0)))
end)

test.test("lfg trigger: no slot opens in a raid, a party that wasn't full, or one the player said Not looking to",
    function()
        local trigger = newTrigger()
        local four = fullParty()
        four.size = 4
        local three = fullParty()
        three.size = 3
        trigger:Observe(four, 0)
        test.assertEqual("", names(trigger:Observe(three, 0)))

        trigger = newTrigger()
        local raid = fullParty()
        raid.isRaid, raid.size = true, 10
        trigger:Observe(raid, 0)
        raid.size = 9
        test.assertEqual("", names(trigger:Observe(raid, 0)))

        trigger = newTrigger()
        trigger:Observe(fullParty(), 0)
        trigger:NotLooking()
        test.assertEqual("", names(trigger:Observe(four, 0)))
    end)

test.test("lfg drawer model: an open slot glows orange and asks to fill it, under the party's questions", function()
    local addon = test.newAddon("Core/LfgProtocol.lua", "Core/LfgListing.lua", "Core/LfgReach.lua", "Core/LfgDrawerModel.lua")
    local model = addon.LfgDrawerModel.Create()
    local info = { label = "Stratholme", kind = "dungeon", size = 5, maxSize = 5, slotRole = "dps" }
    local view = model:Update({ party = info, slotOpen = true })
    test.assertEqual("orange", view.glow)
    test.assertEqual("slot", view.top.kind)
    test.assertEqual("dps", view.top.party.slotRole)
    test.assertEqual("ask", model:Update({ party = info, slotOpen = true, ask = true }).top.kind)
    view = model:Update({ party = info })
    test.assertEqual(nil, view.glow)
    test.assertEqual("party", view.top.kind)
end)

test.test("lfg trigger: an outsider joining while I'm asked what the party's for asks whether to list it", function()
    local trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    trigger:Observe(party({ isLeader = true, leaderKey = "me", size = 2, guildmates = 1 }), 0)
    test.assertFalse(trigger:Gating())
    test.assertEqual("gate", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", size = 3,
        guildmates = 1, outsiders = 1 }), 5)))
    test.assertTrue(trigger:Gating())

    -- A question already put away isn't asked again.
    trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    trigger:Observe(party({ isLeader = true, leaderKey = "me", size = 2, guildmates = 1 }), 0)
    trigger:NotLooking()
    test.assertEqual("", names(trigger:Observe(party({ isLeader = true, leaderKey = "me", size = 3,
        guildmates = 1, outsiders = 1 }), 5)))
    test.assertFalse(trigger:Asking())
end)

test.test("lfg trigger: refilling while handing the lead on leaves no slot open", function()
    local trigger = newTrigger()
    local four = fullParty()
    four.size = 4
    trigger:Observe(fullParty(), 0)
    trigger:Observe(four, 0)
    test.assertTrue(trigger:SlotOpen())
    test.assertEqual("handOff", names(trigger:Observe(party({ size = 5, guildmates = 4, listed = true }), 5)))
    test.assertFalse(trigger:SlotOpen())
end)

test.test("lfg trigger: a slot waits while the button's hidden, and is asked about again when it's back",
    function()
        local trigger = newTrigger()
        local hidden = fullParty()
        hidden.hidden = true
        trigger:Observe(hidden, 0)
        hidden.size = 4
        trigger:Observe(hidden, 0)
        test.assertFalse(trigger:SlotOpen())
        test.assertTrue(trigger:Resume(30))
        test.assertTrue(trigger:SlotOpen())

        -- Hidden while it's open: it waits instead of posting.
        trigger = newTrigger()
        local four = fullParty()
        four.size = 4
        trigger:Observe(fullParty(), 0)
        trigger:Observe(four, 0)
        trigger:Pause()
        test.assertFalse(trigger:SlotOpen())
        test.assertTrue(trigger:Resume(200))
        test.assertTrue(trigger:SlotOpen())

        -- No is never asked again.
        trigger = newTrigger()
        trigger:Observe(fullParty(), 0)
        trigger:Observe(four, 0)
        trigger:SlotAnswered(false)
        test.assertFalse(trigger:Resume(10))
        test.assertFalse(trigger:SlotOpen())

        -- While it waits, a guildmate's No keeps it off, and their Yes
        -- posts nothing.
        trigger = newTrigger()
        hidden = fullParty()
        hidden.hidden = true
        trigger:Observe(hidden, 0)
        hidden.size = 4
        trigger:Observe(hidden, 0)
        test.assertFalse(trigger:SlotAnswered(true))
        test.assertTrue(trigger:SlotAnswered(false))
        test.assertFalse(trigger:Resume(10))

        -- Another leaving while it waits keeps it off too.
        trigger = newTrigger()
        hidden = fullParty()
        hidden.hidden = true
        trigger:Observe(hidden, 0)
        hidden.size = 4
        trigger:Observe(hidden, 0)
        hidden.size = 3
        trigger:Observe(hidden, 5)
        test.assertFalse(trigger:Resume(10))
        test.assertFalse(trigger:SlotOpen())
    end)

test.test("lfg trigger: two claims at once settle on the lower key for everyone in the party", function()
    local trigger = newTrigger()
    trigger:Observe(SOLO, 0)
    trigger:Observe(party({ leaderKey = "stranger", guildLed = false, outsiders = 1, selfKey = "me",
        present = { "amy", "me", "zap" } }), 0)
    -- A third guildmate hears amy's claim, then zap's.
    trigger:Claimed("amy", "me")
    trigger:Claimed("zap", "me")
    test.assertEqual("amy", trigger:Contact())
end)

test.test("lfg listing: a full dungeon party asks for no roles", function()
    local listing = newListing().LfgListing.Create()
    listing:Start({ kind = "dungeon", dungeon = { name = "Stratholme", minLevel = 58, maxLevel = 60 } }, nil, 0, true)
    local dps = {}
    local index
    for index = 1, 5 do
        dps[index] = { name = "Dps" .. index, role = "dps" }
    end
    local fields = listing:Announcement(dps)
    test.assertEqual(0, #fields.r)
    test.assertEqual(nil, newListing().LfgListing.GuildLine(fields))
end)

test.test("lfg board: a listing's end takes the player's answered request with it", function()
    local addon = test.newAddon("Core/LfgReach.lua", "Core/LfgBoard.lua")
    local board = addon.LfgBoard.Create()
    board:Ask("tool", "healer", 0)
    board:OnAnswer("tool", "declined")
    test.assertEqual("declined", board:Request("tool", 10).state)
    board:OnEnd("tool", false)
    test.assertEqual(nil, board:Request("tool", 20))
end)

test.test("lfg drawer model: a group that appears in combat pulses once combat's over", function()
    local addon = test.newAddon("Core/LfgProtocol.lua", "Core/LfgListing.lua", "Core/LfgReach.lua", "Core/LfgDrawerModel.lua")
    local model = addon.LfgDrawerModel.Create()
    local groups = { relevant = { { id = "tool", listedAt = 1 } } }
    local view = model:Update({ groups = groups, combat = true })
    test.assertEqual(0, #view.fresh)
    test.assertEqual(nil, view.glow)
    view = model:Update({ groups = groups })
    test.assertEqual(1, #view.fresh)
    test.assertEqual("gold", view.glow)
    -- Once.
    test.assertEqual(0, #model:Update({ groups = groups }).fresh)
end)

test.test("lfg listing: held as the party was until the slot's posted, then as it is with the open role", function()
    local listing = newListing().LfgListing.Create()
    local strat = { kind = "dungeon", dungeon = { name = "Stratholme", minLevel = 58, maxLevel = 60 } }
    test.assertTrue(listing:Start(strat, nil, 0, true))
    local function member(name, role)
        return { name = name, role = role }
    end
    local five = { member("Tool", "tank"), member("Hammer", "healer"), member("Zap", "dps"), member("Spark", "dps"),
        member("Bolt", "dps") }
    local four = { five[1], five[2], five[3], five[4] }
    listing:Hold(five)
    test.assertTrue(listing:Held())
    local fields = listing:Announcement(four)
    test.assertEqual(5, fields.s)
    test.assertEqual(0, #fields.r)
    -- Bolt, who left, is still shown, marked as gone; the rest aren't.
    test.assertEqual("Bolt", fields.mb[5].n)
    test.assertEqual(true, fields.mb[5].lf)
    test.assertEqual(nil, fields.mb[2].lf)

    listing:Post("healer")
    test.assertFalse(listing:Held())
    fields = listing:Announcement(four)
    test.assertEqual(4, fields.s)
    test.assertEqual("healer", table.concat(fields.r, ","))

    -- Filling up again lets go of a hold.
    listing:Hold(five)
    test.assertEqual(5, listing:Announcement(five).s)
    test.assertFalse(listing:Held())
end)

test.test("lfg protocol: the answer to fill the empty slot", function()
    local addon = test.newAddon("Core/LfgProtocol.lua")
    local Protocol = addon.LfgProtocol
    test.assertTrue(Protocol.IsValid(Protocol.Slot(true)))
    test.assertTrue(Protocol.IsValid(Protocol.Slot(false)))
    test.assertFalse(Protocol.Slot(false).y)
    test.assertFalse(Protocol.IsValid({ v = Protocol.VERSION, t = Protocol.TYPE_SLOT }))
end)

CHARACTERS["Flint Smith"] = { class = "WARRIOR" }

local FULL = { "Tool Box", "Hammer Smith", "Spark Arcane", "Bolt Smith", "Flint Smith" }
local BOLT_LEFT = { "Tool Box", "Hammer Smith", "Spark Arcane", "Flint Smith" }

-- Tool leads a full party in Stratholme, auto-listed; Hammer is in it.
-- With `named`, party members carry their full names (fullNames).
local function fullStrat(channel, named)
    local tool, toolAddon = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    if named then
        fullNames(tool, hammer)
    end
    autoList(toolAddon)
    tool.environment.GetInstanceInfo = function()
        return "Stratholme", "party"
    end
    partyUp(tool, FULL, "Tool Box")
    fixtures.deliver(channel)
    test.assertEqual("Stratholme", addon.lfgBoard:Listings(hammer.time)[1].purpose)
    partyUp(hammer, FULL, "Tool Box")
    return tool, toolAddon, hammer, addon
end

-- Long past any answer: nothing posts a slot on a timer.
local LONG = 60 * 60

local function boltLeaves(...)
    local worlds = { ... }
    local index
    for index = 1, #worlds do
        partyUp(worlds[index], BOLT_LEFT, "Tool Box")
    end
end

test.test("Forever someone leaving a full party glows orange and asks to fill the slot, which waits for a Yes",
    function()
        local channel = fixtures.newChannel()
        local tool, toolAddon, hammer, addon = fullStrat(channel)
        boltLeaves(tool, hammer)
        fixtures.deliver(channel)

        local button = toolAddon.lfgButton
        test.assertEqual("orange", button.view.glow)
        test.assertEqual("orange", addon.lfgButton.view.glow)
        -- No popup.
        test.assertFalse(button:DrawerOpen())
        button:OpenDrawer()
        test.assertEqual("Someone left \226\128\148 fill the empty slot?", button.drawer.question.text)
        -- Bolt, a priest, was listed as the healer.
        test.assertEqual("Stratholme \194\183 needs Healer", button.drawer.slotDetails.text)
        test.assertEqual("Yes", button.listButton.label.text)
        test.assertEqual("No", button.notLookingButton.label.text)
        test.assertFalse(button.snoozeButton.shown)
        addon.lfgButton:OpenDrawer()
        test.assertEqual("Stratholme \194\183 needs Healer", addon.lfgButton.drawer.slotDetails.text)
        -- Closing the drawer isn't an answer.
        button:CloseDrawer()
        test.assertTrue(toolAddon.lfgTrigger:SlotOpen())
        -- Still listed as it was.
        test.assertEqual(5, addon.lfgBoard:Listings(hammer.time)[1].size)

        -- Unanswered, it stays open and off the board.
        fixtures.runTimers(tool, LONG)
        fixtures.deliver(channel)
        test.assertTrue(toolAddon.lfgTrigger:SlotOpen())
        test.assertEqual("orange", toolAddon.lfgButton.view.glow)
        test.assertEqual(5, addon.lfgBoard:Listings(hammer.time)[1].size)
        button:OpenDrawer()
        click(button.listButton)
        fixtures.deliver(channel)
        local heard = addon.lfgBoard:Listings(hammer.time)[1]
        test.assertEqual(4, heard.size)
        test.assertEqual("healer", table.concat(heard.openRoles, ","))
        -- The slot's orange is gone; an hour on, the keep-alive check
        -- flashes gold instead.
        test.assertEqual("gold", button.view.glow)
        test.assertTrue(button.view.flash)
    end)

test.test("Forever a finished run's leader leaving hands the listing on without posting the slots", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = fullStrat(channel, true)
    local zap = login(channel, "Zap Arcane")
    -- The run's over: Bolt leaves, nobody answers, then Tool leaves too.
    boltLeaves(tool, hammer)
    fixtures.deliver(channel)
    leaveParty(tool)
    fixtures.deliver(channel)
    partyUp(hammer, { "Hammer Smith", "Spark Arcane", "Flint Smith" }, "Hammer Smith")
    fixtures.deliver(channel)
    fixtures.runTimers(hammer, LONG)
    fixtures.deliver(channel)

    test.assertTrue(addon.lfgListing:IsActive())
    local listings = zap.addon.lfgBoard:Listings(zap.time)
    test.assertEqual(1, #listings)
    test.assertEqual("Hammer Smith", listings[1].leader)
    test.assertEqual(5, listings[1].size, "as the old listing showed: no slot posted")
    test.assertEqual("", table.concat(listings[1].openRoles, ","))

    -- Yes posts the party as it is now.
    addon.lfgButton:OpenDrawer()
    click(addon.lfgButton.listButton)
    fixtures.deliver(channel)
    test.assertEqual(3, zap.addon.lfgBoard:Listings(zap.time)[1].size)
end)

test.test("Forever the lead passed after someone left: the new leader leads the held listing, asked for the right role",
    function()
        local channel = fixtures.newChannel()
        local tool, toolAddon, hammer, addon = fullStrat(channel, true)
        local zap = login(channel, "Zap Arcane")
        -- Bolt, the healer, leaves; then Tool passes the lead to Hammer and stays.
        boltLeaves(tool, hammer)
        fixtures.deliver(channel)
        partyUp(tool, BOLT_LEFT, "Hammer Smith")
        partyUp(hammer, BOLT_LEFT, "Hammer Smith")
        fixtures.runTimers(tool, 5)
        fixtures.deliver(channel)

        local heard = zap.addon.lfgBoard:Listings(zap.time)[1]
        test.assertEqual("Hammer Smith", heard.leader)
        test.assertFalse(heard.contact, "Hammer leads it; he isn't a go-between")
        test.assertEqual("Hammer Smith", heard.members[1].name, "listed first")
        test.assertEqual(5, heard.size, "still as it was listed")

        test.assertTrue(addon.lfgTrigger:SlotOpen())
        addon.lfgButton:OpenDrawer()
        test.assertEqual("Stratholme \194\183 needs Healer", addon.lfgButton.drawer.slotDetails.text)
        click(addon.lfgButton.listButton)
        fixtures.deliver(channel)
        heard = zap.addon.lfgBoard:Listings(zap.time)[1]
        test.assertEqual(4, heard.size)
        test.assertEqual("healer", table.concat(heard.openRoles, ","))
    end)

test.test("Forever a taken-over held listing keeps each member's realm, as the old lister's bare names meant it",
    function()
        local channel = fixtures.newChannel()
        local tool, toolAddon, hammer, addon = fullStrat(channel, true)
        local zap = login(channel, "Zap Arcane")
        boltLeaves(tool, hammer)
        fixtures.deliver(channel)
        partyUp(tool, BOLT_LEFT, "Hammer Smith")
        partyUp(hammer, BOLT_LEFT, "Hammer Smith")
        fixtures.runTimers(tool, 5)
        fixtures.deliver(channel)

        local heard = zap.addon.lfgBoard:Listings(zap.time)[1]
        test.assertEqual(5, heard.size, "still held as it was listed")
        local index
        for index = 1, #heard.members do
            test.assertEqual("camelot", heard.members[index].realm,
                heard.members[index].name .. " is named for the old lister's realm")
        end
    end)

test.test("Forever a leader leaving a full run hands it on as full, asking the new leader about the slot", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = fullStrat(channel)
    local zap = login(channel, "Zap Arcane")
    leaveParty(tool)
    fixtures.deliver(channel)
    partyUp(hammer, { "Hammer Smith", "Spark Arcane", "Bolt Smith", "Flint Smith" }, "Hammer Smith")
    fixtures.deliver(channel)
    fixtures.runTimers(hammer, LONG)
    fixtures.deliver(channel)

    test.assertTrue(addon.lfgTrigger:SlotOpen())
    local heard = zap.addon.lfgBoard:Listings(zap.time)[1]
    test.assertEqual("Hammer Smith", heard.leader)
    test.assertEqual(5, heard.size)
    test.assertEqual("", table.concat(heard.openRoles, ","))
end)

test.test("Forever no slot is posted when another member leaves while it's open", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = fullStrat(channel)
    boltLeaves(tool)
    partyUp(tool, { "Tool Box", "Hammer Smith", "Spark Arcane" }, "Tool Box")
    test.assertEqual(nil, toolAddon.lfgButton.view.glow)
    fixtures.runTimers(tool, LONG)
    fixtures.deliver(channel)
    test.assertEqual(5, addon.lfgBoard:Listings(hammer.time)[1].size)
end)

test.test("Forever No keeps the slot off the board, and a guildmate's answer is everyone's", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = fullStrat(channel)
    boltLeaves(tool, hammer)
    local button = toolAddon.lfgButton
    button:OpenDrawer()
    click(button.notLookingButton)
    fixtures.deliver(channel)
    test.assertFalse(addon.lfgTrigger:SlotOpen())
    test.assertEqual(nil, addon.lfgButton.view.glow)
    fixtures.runTimers(tool, LONG)
    fixtures.deliver(channel)
    test.assertEqual(5, addon.lfgBoard:Listings(hammer.time)[1].size)
    -- Still listed.
    test.assertTrue(toolAddon.lfgListing:IsActive())

    -- Hammer, not the leader, says Yes: the leader posts it.
    channel = fixtures.newChannel()
    tool, toolAddon, hammer, addon = fullStrat(channel)
    boltLeaves(tool, hammer)
    addon.lfgButton:OpenDrawer()
    click(addon.lfgButton.listButton)
    fixtures.deliver(channel)
    test.assertFalse(toolAddon.lfgTrigger:SlotOpen())
    fixtures.deliver(channel)
    test.assertEqual(4, addon.lfgBoard:Listings(hammer.time)[1].size)
end)

test.test("Forever with the button hidden, someone leaving only reminds the leader, and nothing is posted", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = fullStrat(channel)
    toolAddon.settings:Set("lfgButton", false)
    boltLeaves(tool)
    test.assertContains(tool.messages[#tool.messages],
        "Someone left your party. Type /agf lfg to fill the empty slot on the Guild LFG Board.")
    test.assertEqual(nil, toolAddon.lfgButton.view.glow)
    fixtures.runTimers(tool, LONG)
    fixtures.deliver(channel)
    test.assertEqual(5, addon.lfgBoard:Listings(hammer.time)[1].size)
end)

test.test("Forever a posted open slot reaches a guildmate who fits it with the count and the gold glow", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = fullStrat(channel)
    local zap, zapAddon = login(channel, "Zap Arcane")
    -- Nudges off: the glow is the only signal.
    zapAddon.settings:Set("lfgNudgeOpen", false)
    fixtures.deliver(channel)
    test.assertEqual(0, zapAddon.lfgButton.view.count)
    -- Spark, a mage, leaves: a DPS slot, which Zap fits.
    partyUp(tool, { "Tool Box", "Hammer Smith", "Bolt Smith", "Flint Smith" }, "Tool Box")
    toolAddon.lfgButton:OpenDrawer()
    click(toolAddon.lfgButton.listButton)
    fixtures.deliver(channel)
    test.assertEqual(1, zapAddon.lfgButton.view.count)
    test.assertEqual("gold", zapAddon.lfgButton.view.glow)
end)

test.test("Forever a slot that opened while the button was hidden is offered when it's shown again", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = fullStrat(channel)
    toolAddon.settings:Set("lfgButton", false)
    boltLeaves(tool)
    test.assertFalse(toolAddon.lfgTrigger:SlotOpen())

    fixtures.slash(tool, "lfg")
    test.assertTrue(toolAddon.lfgTrigger:SlotOpen())
    test.assertEqual("orange", toolAddon.lfgButton.view.glow)
    test.assertTrue(toolAddon.lfgButton:DrawerOpen())
    -- Still waiting for an answer, however long: Yes posts it.
    fixtures.runTimers(tool, LONG)
    fixtures.deliver(channel)
    test.assertEqual(5, addon.lfgBoard:Listings(hammer.time)[1].size)
    click(toolAddon.lfgButton.listButton)
    fixtures.deliver(channel)
    test.assertEqual(4, addon.lfgBoard:Listings(hammer.time)[1].size)
end)

test.test("Forever a role the game's party menu changes is the one whoever leaves leaves open", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = fullStrat(channel)
    test.assertTrue(toolAddon.agfWindow:Open("lfg"))
    local page = toolAddon.lfgPage
    page:StartEditing()
    setGameRole(tool, "Hammer", "HEALER")
    page.draft.dungeon = toolAddon.DungeonCatalog.For("forever", nil):Get("strat")
    test.assertTrue(page:Save())

    partyUp(tool, { "Tool Box", "Spark Arcane", "Bolt Smith", "Flint Smith" }, "Tool Box")
    toolAddon.lfgButton:OpenDrawer()
    test.assertEqual("Stratholme \194\183 needs Healer", toolAddon.lfgButton.drawer.slotDetails.text)
end)

test.test("Forever hiding the button while a slot is open keeps it off the board", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = fullStrat(channel)
    boltLeaves(tool)
    test.assertTrue(toolAddon.lfgTrigger:SlotOpen())
    toolAddon.settings:Set("lfgButton", false)
    fixtures.runTimers(tool, LONG)
    fixtures.deliver(channel)
    test.assertEqual(5, addon.lfgBoard:Listings(hammer.time)[1].size)
end)

-- Roles chosen on the board -------------------------------------------------------------

test.test("lfg listing: a role chosen on the board wins over the game's, the player's and the class's", function()
    local LfgListing = newListing().LfgListing
    local function rolesFor()
        return { "tank", "dps" }
    end
    local filled = LfgListing.FillRoles({
        { key = "a", classToken = "WARRIOR", chosen = "dps", assignedRole = "tank" },
        { key = "b", classToken = "WARRIOR", assignedRole = "tank", role = "dps" },
        { key = "c", classToken = "WARRIOR", role = "dps" },
        { key = "d", classToken = "WARRIOR" },
    }, rolesFor)
    test.assertEqual("dps,tank,dps,tank", filled[1].role .. "," .. filled[2].role .. "," .. filled[3].role .. ","
        .. filled[4].role)
end)

test.test("lfg protocol: a member's own role is understood, and nothing else in its place", function()
    local addon = test.newAddon("Core/LfgProtocol.lua")
    local protocol = addon.LfgProtocol
    test.assertTrue(protocol.IsValid(protocol.Role("healer")))
    test.assertFalse(protocol.IsValid(protocol.Role("bard")))
    test.assertFalse(protocol.IsValid({ v = 1, t = protocol.TYPE_ROLE }))
    -- The lister's refusal: the role back, marked refused.
    test.assertEqual(true, protocol.Role("healer", true).rf)
    test.assertEqual(nil, protocol.Role("healer").rf)
    test.assertTrue(protocol.IsValid(protocol.Role("healer", true)))
    test.assertFalse(protocol.IsValid({ v = 1, t = protocol.TYPE_ROLE, r = "healer", rf = "no" }))
    -- Each request is numbered, and its refusal names it.
    test.assertEqual(3, protocol.Role("healer", true, 3).q)
    test.assertTrue(protocol.IsValid(protocol.Role("healer", false, 3)))
    test.assertFalse(protocol.IsValid({ v = 1, t = protocol.TYPE_ROLE, r = "healer", q = 0 }))
    test.assertFalse(protocol.IsValid({ v = 1, t = protocol.TYPE_ROLE, r = "healer", q = "3" }))
end)

-- Tool leads Tool and Hammer, listed for Stratholme by hand; Hammer's add-on
-- sees the same party. Zap is in the guild, watching the board.
local function partyStrat(channel)
    local tool, toolAddon = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    local zap, zapAddon = login(channel, "Zap Arcane")
    local members = { "Tool Box", "Hammer Smith" }
    partyUp(tool, members, "Tool Box")
    partyUp(hammer, members, "Tool Box")
    test.assertTrue(toolAddon.agfWindow:Open("lfg"))
    toolAddon.lfgPage:StartEditing()
    toolAddon.lfgPage.draft.dungeon = toolAddon.DungeonCatalog.For("forever", nil):Get("strat")
    test.assertTrue(toolAddon.lfgPage:Save())
    fixtures.deliver(channel)
    return tool, toolAddon, hammer, addon, zap, zapAddon
end

local function heardRole(world, addon, name)
    local listing = addon.lfgBoard:Listings(world.time)[1]
    local index
    for index = 1, #listing.members do
        if listing.members[index].name == name then
            return listing.members[index].role
        end
    end
    return nil
end

test.test("Forever the leader sets any member's role in the editor, over the game's party menu", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon, zap, zapAddon = partyStrat(channel)
    -- The game's party menu says DPS; nobody uses it.
    setGameRole(tool, "Hammer", "DAMAGER")

    local page = toolAddon.lfgPage
    page:StartEditing()
    local row = roleRow(page, "Hammer")
    click(row)
    test.assertTrue(page.roleMenu:IsOpen())
    -- A paladin: tank, healer or DPS.
    local labels = {}
    local index
    for index = 1, #page.roleMenu.items do
        labels[index] = page.roleMenu.items[index].label
    end
    test.assertContains(table.concat(labels, ","), "Healer")
    test.assertContains(table.concat(labels, ","), "DPS (current)")
    local healer
    for index = 1, #page.roleMenu.items do
        if page.roleMenu.items[index].label == "Healer" then
            healer = page.roleMenu.rows[index]
        end
    end
    click(healer)
    fixtures.deliver(channel)
    test.assertEqual("healer", heardRole(zap, zapAddon, "Hammer"))
    test.assertEqual("healer", roleRow(page, "Hammer").role)

    -- Hammer leaves and comes back: the choice went with him, so the
    -- game's role shows again.
    partyUp(tool, { "Tool Box", "Zap Arcane" }, "Tool Box")
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    fixtures.deliver(channel)
    test.assertEqual("dps", heardRole(zap, zapAddon, "Hammer"))
end)

test.test("Forever a member sets their own role from the party's listing, and the leader's listing shows it", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon, zap, zapAddon = partyStrat(channel)
    test.assertTrue(addon.agfWindow:Open("lfg"))
    local page = addon.lfgPage
    test.assertEqual("member", page:Mode())
    test.assertTrue(page.myRoleButton.shown)
    test.assertContains(page.myRoleButton.label.text, "My role: ")

    click(page.myRoleButton)
    local healer
    local index
    for index = 1, #page.roleMenu.items do
        if page.roleMenu.items[index].label == "Healer" then
            healer = page.roleMenu.rows[index]
        end
    end
    click(healer)
    test.assertEqual("My role: Healer", page.myRoleButton.label.text)
    fixtures.deliver(channel)
    fixtures.deliver(channel)
    test.assertEqual("healer", heardRole(zap, zapAddon, "Hammer"))

    -- A member can't set anyone else's: the leader's row does nothing.
    test.assertFalse(page.options.canSetRole({ name = "Tool", isPlayer = false }))
end)

test.test("Forever a member's role choice the leader refuses falls back to the listing's, and says so", function()
    local channel = fixtures.newChannel()
    local _, toolAddon, hammer, addon = partyStrat(channel)
    test.assertTrue(addon.agfWindow:Open("lfg"))
    local page = addon.lfgPage
    local before = page.myRoleButton.label.text

    -- Hammer asks to heal while the leader's listing has no room for it:
    -- the leader whispers back that it's refused, at once.
    click(page.myRoleButton)
    local index
    for index = 1, #page.roleMenu.items do
        if page.roleMenu.items[index].label == "Healer" then
            click(page.roleMenu.rows[index])
        end
    end
    test.assertEqual("My role: Healer", page.myRoleButton.label.text)
    -- Someone took the healer's place on the leader's side first.
    local choices = toolAddon.LfgRoleChange.Choices
    toolAddon.LfgRoleChange.Choices = function() return {} end
    fixtures.deliver(channel)
    fixtures.deliver(channel)
    toolAddon.LfgRoleChange.Choices = choices
    test.assertEqual(before, page.myRoleButton.label.text)
    local said = table.concat(hammer.messages, "\n")
    test.assertContains(said, "didn't go through")
end)

-- Picks `label` on `page`'s My role menu.
local function pickMyRole(page, label)
    click(page.myRoleButton)
    local index
    for index = 1, #page.roleMenu.items do
        if page.roleMenu.items[index].label == label then
            click(page.roleMenu.rows[index])
            return
        end
    end
    page.roleMenu:Close()
end

test.test("Forever a refusal of an older role request doesn't undo the newer one", function()
    local channel = fixtures.newChannel()
    local _, toolAddon, hammer, addon = partyStrat(channel)
    test.assertTrue(addon.agfWindow:Open("lfg"))
    local page = addon.lfgPage

    -- Hammer asks Healer, DPS, then Healer again before any lands; the
    -- leader refuses the first and takes the others. The first's refusal
    -- names Healer, but not the latest request.
    pickMyRole(page, "Healer")
    pickMyRole(page, "DPS")
    pickMyRole(page, "Healer")
    local choices = toolAddon.LfgRoleChange.Choices
    local calls = 0
    toolAddon.LfgRoleChange.Choices = function(...)
        calls = calls + 1
        if calls == 1 then
            return {}
        end
        return choices(...)
    end
    fixtures.deliver(channel)
    fixtures.deliver(channel)
    toolAddon.LfgRoleChange.Choices = choices
    test.assertEqual("My role: Healer", page.myRoleButton.label.text)
    test.assertFalse(string.find(table.concat(hammer.messages, "\n"), "didn't go through", 1, true) ~= nil)
end)

test.test("Forever a role choice the listing showed gives way to the leader's later change, board open or not",
    function()
        local channel = fixtures.newChannel()
        local _, toolAddon, _, addon, zap, zapAddon = partyStrat(channel)
        -- From the drawer, with the board never opened.
        test.assertEqual(nil, addon.lfgPage)
        addon.lfgButton.options.onSetRole({ key = "player", isPlayer = true, classToken = "PALADIN",
            role = "dps" }, "healer")
        fixtures.deliver(channel)
        fixtures.deliver(channel)
        -- The listing took it, with the board still never built.
        test.assertEqual(nil, addon.lfgPage)
        test.assertEqual("healer", heardRole(zap, zapAddon, "Hammer"))

        -- The leader moves Hammer to DPS.
        local toolPage = toolAddon.lfgPage
        toolPage:StartEditing()
        click(roleRow(toolPage, "Hammer"))
        local index
        for index = 1, #toolPage.roleMenu.items do
            if toolPage.roleMenu.items[index].label == "DPS" then
                click(toolPage.roleMenu.rows[index])
            end
        end
        test.assertTrue(toolPage:Save())
        fixtures.deliver(channel)

        test.assertTrue(addon.agfWindow:Open("lfg"))
        test.assertEqual("My role: DPS", addon.lfgPage.myRoleButton.label.text)
    end)

-- The drawer's tile slot showing `name`, or nil.
local function drawerTile(addon, name)
    local slots = addon.lfgButton.drawer.slot.tileSlots
    local index
    for index = 1, #slots do
        if slots[index].shown and slots[index].data ~= nil and slots[index].data.who == name then
            return slots[index]
        end
    end
    return nil
end

-- Clicks `slot`'s tile, then picks `label` from the role menu when it
-- opened. True when it did.
local function pickDrawerRole(addon, slot, label)
    local tile = slot.tiles[slot.data.role]
    tile.scripts.OnMouseUp(tile)
    local menu = addon.lfgButton.roleMenu
    if not menu:IsOpen() then
        return false
    end
    local index
    for index = 1, #menu.items do
        if menu.items[index].label == label then
            click(menu.rows[index])
            return true
        end
    end
    menu:Close()
    return false
end

test.test("Forever in the drawer, the leader changes anyone's role and a member only their own; the board shows it",
    function()
        local channel = fixtures.newChannel()
        local tool, toolAddon, hammer, addon, zap, zapAddon = partyStrat(channel)

        toolAddon.lfgButton:OpenDrawer()
        local hammerTile = drawerTile(toolAddon, "Hammer")
        test.assertTrue(hammerTile ~= nil)
        test.assertEqual("white", drawerTile(toolAddon, "Tool").glow.color)
        test.assertTrue(pickDrawerRole(toolAddon, hammerTile, "Healer"))
        fixtures.deliver(channel)
        test.assertEqual("healer", heardRole(zap, zapAddon, "Hammer"))

        -- Hammer, a member: his own tile, not the leader's.
        addon.lfgButton:OpenDrawer()
        test.assertEqual("Stratholme", addon.lfgButton.drawer.party.text)
        test.assertFalse(addon.lfgButton.editListingButton.shown)
        test.assertFalse(pickDrawerRole(addon, drawerTile(addon, "Tool"), "Healer"))
        local own = drawerTile(addon, "Hammer")
        test.assertEqual("white", own.glow.color)
        -- Only the roles still open that a paladin plays: Tool has the
        -- tank's place.
        local tile = own.tiles[own.data.role]
        tile.scripts.OnMouseUp(tile)
        local labels = {}
        local index
        for index = 1, #addon.lfgButton.roleMenu.items do
            labels[index] = addon.lfgButton.roleMenu.items[index].label
        end
        addon.lfgButton.roleMenu:Close()
        test.assertEqual("Healer (current),DPS", table.concat(labels, ","))
        test.assertTrue(pickDrawerRole(addon, own, "DPS"))
        fixtures.deliver(channel)
        fixtures.deliver(channel)
        test.assertEqual("dps", heardRole(zap, zapAddon, "Hammer"))
    end)

test.test("lfg role change: the lister changes anyone's role, a member their own, to open roles their class plays",
    function()
        local addon = test.newAddon("Core/LfgProtocol.lua", "Core/LfgListing.lua", "Core/LfgRoleChange.lua")
        local RoleChange = addon.LfgRoleChange
        local function rolesFor(classToken)
            return ({ WARRIOR = { "tank", "dps" }, PRIEST = { "healer", "dps" }, MAGE = { "dps" } })[classToken]
        end
        local members = {
            { key = "tool", classToken = "WARRIOR", role = "tank", isPlayer = true },
            { key = "zap", classToken = "MAGE", role = "dps" },
            { key = "bolt", classToken = "PRIEST", role = "dps" },
            { key = "kip", classToken = "PRIEST", role = "dps" },
        }
        local function choices(target)
            local found = {}
            local index
            for index, choice in ipairs(RoleChange.Choices(members, target, rolesFor)) do
                found[index] = choice.role .. (choice.current and "*" or "")
            end
            return table.concat(found, ",")
        end

        -- Three DPS already: Bolt can only heal, or stay.
        test.assertEqual("healer,dps*", choices(members[3]))
        -- Tool's tank place is his; DPS is full.
        test.assertEqual("tank*", choices(members[1]))
        -- A class the roles don't know: every open role (Tool has the
        -- tank's place).
        test.assertEqual("healer,dps*", choices({ key = "zap", role = "dps" }))

        -- The board's My role names the player "player": still the
        -- player, so their own place isn't counted as someone else's.
        local priest = {
            { key = "Player-1", classToken = "PRIEST", role = "healer", isPlayer = true },
            { key = "zap", classToken = "MAGE", role = "dps" },
        }
        local found = {}
        for _, choice in ipairs(RoleChange.Choices(priest, { key = "player", classToken = "PRIEST", role = "dps",
            isPlayer = true }, rolesFor)) do
            table.insert(found, choice.role .. (choice.current and "*" or ""))
        end
        test.assertEqual("healer,dps*", table.concat(found, ","))

        -- The lister changes anyone's; a member only their own.
        test.assertTrue(RoleChange.CanChange(members[3], true))
        test.assertFalse(RoleChange.CanChange(members[3], false))
        test.assertTrue(RoleChange.CanChange(members[1], false))

        local changed = RoleChange.Change(members, members[3], "healer", true, rolesFor)
        test.assertEqual("healer", changed[3].role)
        test.assertEqual("dps", members[3].role)
        local refused, reason = RoleChange.Change(members, members[3], "healer", false, rolesFor)
        test.assertEqual(nil, refused)
        test.assertEqual(RoleChange.NOT_YOURS, reason)
        refused, reason = RoleChange.Change(members, members[2], "healer", true, rolesFor)
        test.assertEqual(RoleChange.CLASS, reason)
        refused, reason = RoleChange.Change(members, members[3], "tank", true, rolesFor)
        test.assertEqual(RoleChange.CLASS, reason)
        changed = RoleChange.Change(members, members[3], "healer", true, rolesFor)
        refused, reason = RoleChange.Change(changed, changed[4], "healer", true, rolesFor)
        test.assertEqual(RoleChange.TAKEN, reason)
    end)

test.test("lfg quick start: questing here in its range, the dungeons that fit, and why questing can't list", function()
    local addon = test.newAddon("Core/DungeonCatalog.lua", "Core/LfgQuickStart.lua")
    local QuickStart = addon.LfgQuickStart
    local dungeons = addon.DungeonCatalog.Create({
        { id = "dm", name = "The Deadmines", minLevel = 17, maxLevel = 26 },
        { id = "sfk", name = "Shadowfang Keep", minLevel = 22, maxLevel = 30 },
        { id = "strat", name = "Stratholme", minLevel = 58, maxLevel = 60 },
    })

    local choices = QuickStart.Choices({ level = 23, zone = { name = "Duskwood", minLevel = 20, maxLevel = 30 },
        dungeons = dungeons })
    test.assertEqual("Duskwood", choices.questing.zone)
    test.assertEqual(23, choices.level)
    test.assertEqual("The Deadmines,Shadowfang Keep", choices.dungeons[1].name .. "," .. choices.dungeons[2].name)
    test.assertEqual(2, #choices.dungeons)
    test.assertEqual(nil, choices.reason)

    -- Questing's purpose carries the range for the listing to take.
    local purpose = QuickStart.Questing(choices.questing)
    test.assertEqual("questing", purpose.kind)
    test.assertEqual("Duskwood", purpose.zone)
    test.assertEqual(20, purpose.game.minLevel)
    test.assertEqual(30, purpose.game.maxLevel)
    -- No range: the listing takes the party's levels.
    test.assertEqual(nil, QuickStart.Questing({ zone = "Ironforge" }).game)
    local dungeon = QuickStart.Dungeon(choices.dungeons[1])
    test.assertEqual("dungeon", dungeon.kind)
    test.assertEqual("The Deadmines", dungeon.dungeon.name)
    test.assertEqual(17, dungeon.dungeon.minLevel)

    -- No zone known: nothing to quest in, and why.
    choices = QuickStart.Choices({ level = 23, dungeons = dungeons })
    test.assertEqual(nil, choices.questing)
    test.assertEqual(QuickStart.NO_ZONE, choices.reason)
    local missing, reason = QuickStart.Questing(nil)
    test.assertEqual(nil, missing)
    test.assertEqual(QuickStart.NO_ZONE, reason)
    -- No level: no dungeons to fit.
    test.assertEqual(0, #QuickStart.Choices({ dungeons = dungeons }).dungeons)
end)

-- Ask in guild --------------------------------------------------------------------------

test.test("lfg listing: the Ask in guild line names a dungeon's open roles, else the players needed", function()
    local LfgListing = newListing().LfgListing
    test.assertEqual("LF healer and 2 DPS for Stratholme (58\226\128\14760), whisper me!", LfgListing.GuildLine({
        k = "dungeon", p = "Stratholme", lo = 58, hi = 60, s = 2, x = 5, r = { "healer", "dps" },
        mb = { { n = "Tool", r = "tank" }, { n = "Zap", r = "dps" } },
    }))
    test.assertEqual("LF tank, healer and DPS for Stratholme (58\226\128\14760), whisper me!", LfgListing.GuildLine({
        k = "dungeon", p = "Stratholme", lo = 58, hi = 60, s = 3, x = 5, r = { "tank", "healer", "dps" },
        mb = { { n = "A", r = "dps" }, { n = "B", r = "dps" } },
    }))
    test.assertEqual("LF 3 more for Questing in Ironforge (1\226\128\14760), whisper me!", LfgListing.GuildLine({
        k = "questing", p = "Ironforge", lo = 1, hi = 60, s = 2, x = 5, mb = {},
    }))
    test.assertEqual("LF 1 more for Ony first, whisper me!", LfgListing.GuildLine({
        k = "other", p = "Ony first", s = 4, x = 5, mb = {},
    }))
    test.assertEqual("LF 39 more for Raid, whisper me!", LfgListing.GuildLine({ k = "raid", s = 1, x = 40, mb = {} }))
    -- Nobody needed: no line.
    test.assertEqual(nil, LfgListing.GuildLine({ k = "dungeon", p = "Stratholme", s = 5, x = 5, r = {}, mb = {} }))
    test.assertEqual(nil, LfgListing.GuildLine({ k = "other", p = "x", s = 5, x = 5, mb = {} }))
end)

test.test("Forever Ask in guild types the line into guild chat and never sends it", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = listedStrat(channel)
    local opened, sent
    tool.environment.ChatFrameUtil = nil
    tool.environment.ChatFrame_OpenChat = function(line) opened = line end
    tool.environment.SendChatMessage = function(text) sent = text end
    local button = toolAddon.lfgPage.askGuildButton
    test.assertTrue(button.shown)
    click(button)
    test.assertContains(opened, "/g LF healer and 3 DPS for Stratholme (")
    test.assertContains(opened, "), whisper me!")
    test.assertEqual(nil, sent)
end)

test.test("lfg listing: the Ask in guild line ends with the listing's note, shortened to fit one message", function()
    local LfgListing = newListing().LfgListing
    local fields = { k = "other", p = "Ony first", s = 4, x = 5, mb = {}, no = "  bring a key  " }
    test.assertEqual("LF 1 more for Ony first, whisper me! Note: bring a key", LfgListing.GuildLine(fields))
    fields.no = ""
    test.assertEqual("LF 1 more for Ony first, whisper me!", LfgListing.GuildLine(fields))
    -- Letters of several bytes each: the note is cut at a whole letter.
    fields.no = string.rep("\226\130\172", 80)
    local line = LfgListing.GuildLine(fields)
    test.assertTrue(#line <= LfgListing.CHAT_BYTES)
    -- Long enough that it was cut.
    test.assertTrue(#line < #"LF 1 more for Ony first, whisper me! Note: " + 80 * 3)
    test.assertContains(line, "whisper me! Note: \226\130\172")
    test.assertEqual(0, (#line - #"LF 1 more for Ony first, whisper me! Note: ") % 3)
    -- Nobody needed: still no line, note or not.
    fields.s = 5
    test.assertEqual(nil, LfgListing.GuildLine(fields))
end)

test.test("Forever the drawer's Ask in guild types my listed party's line, with its note, while slots are open", function()
    local channel = fixtures.newChannel()
    local tool, addon = login(channel, "Tool Box")
    local opened
    tool.environment.ChatFrameUtil = nil
    tool.environment.ChatFrame_OpenChat = function(line) opened = line end
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    local button = addon.lfgButton
    listOnBoard(button)
    local page = addon.lfgPage
    page.draft.dungeon = addon.DungeonCatalog.For("forever", nil):Get("strat")
    page.draft.note = "Live side, have key"
    test.assertTrue(page:Save())

    button:OpenDrawer()
    test.assertEqual("YOUR PARTY", button.drawer.heading.text)
    test.assertTrue(button.askGuildButton.shown)
    click(button.askGuildButton)
    test.assertContains(opened, "/g LF ")
    test.assertContains(opened, " for Stratholme (")
    test.assertContains(opened, "whisper me! Note: Live side, have key")
    test.assertFalse(button:DrawerOpen())
    -- The board's Ask in guild says the same.
    opened = nil
    click(page.askGuildButton)
    test.assertContains(opened, "whisper me! Note: Live side, have key")
end)

test.test("Forever the drawer has no Ask in guild for a party that isn't listed", function()
    local channel = fixtures.newChannel()
    local tool, addon = login(channel, "Tool Box")
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    local button = addon.lfgButton
    click(button.notLookingButton)

    button:OpenDrawer()
    test.assertEqual("YOUR PARTY", button.drawer.heading.text)
    test.assertFalse(button.askGuildButton.shown)
end)

test.test("Forever a high-level guildmate sees a low-level party's dungeon under Other Parties", function()
    local channel = fixtures.newChannel()
    local tool, addon = login(channel, "Tool Box")
    local zap, zapAddon = login(channel, "Zap Arcane")
    tool.playerLevel = 20
    tool.environment.UnitLevel = function() return 20 end
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    tool.environment.UnitLevel = function() return 20 end
    listOnBoard(addon.lfgButton)
    local page = addon.lfgPage
    page.draft.dungeon = addon.DungeonCatalog.For("forever", nil):Get("dm")
    local saved, reason = page:Save()
    test.assertTrue(saved, reason)
    fixtures.deliver(channel)

    local groups = zapAddon.lfgBoard:Groups(zap.time, { level = 60, roles = { "dps" } }, {})
    test.assertEqual(0, #groups.relevant)
    test.assertEqual(1, #groups.other)
    test.assertEqual("The Deadmines", groups.other[1].purpose)
    test.assertTrue(zapAddon.agfWindow:Open("lfg"))
    zapAddon.lfgPage:ShowTab("other")
    test.assertContains(zapAddon.lfgPage.tabs.tabs[3].label.text, "1")
end)

-- History -------------------------------------------------------------------------------

test.test("lfg history view: newest first, 20 at a time, guildmates with their friend tier", function()
    local addon = test.newAddon("Core/GroupFriends.lua", "Core/LfgHistoryView.lua")
    local view = addon.LfgHistoryView.Create()
    local entries = {}
    local index
    for index = 1, 45 do
        entries[index] = { at = index * 100, characters = { "hammer", "gone", "zap" },
            dungeon = index == 45 and "Stratholme" or nil }
    end
    local names = { hammer = "Hammer", zap = "Zap" }
    local function member(key)
        return names[key] and { name = names[key], whisper = names[key] .. "-Camelot", classToken = "MAGE" } or nil
    end
    local tiers = { hammer = addon.GroupFriends.TOP, zap = addon.GroupFriends.GROUPED }
    local function tierOf(key)
        return tiers[key]
    end

    local page = view:Page(entries, member, tierOf)
    test.assertEqual(20, #page.parties)
    test.assertTrue(page.more)
    test.assertEqual(45, page.total)
    test.assertEqual(4500, page.parties[1].at)
    test.assertEqual("Stratholme", page.parties[1].place)
    test.assertEqual(2600, page.parties[20].at)
    -- A guildmate no longer known is left out.
    test.assertEqual(2, #page.parties[1].members)
    local hammer, zap = page.parties[1].members[1], page.parties[1].members[2]
    test.assertEqual("Hammer-Camelot", hammer.whisper)
    test.assertEqual(addon.GroupFriends.TOP, hammer.tier)
    test.assertTrue(hammer.friend)
    test.assertFalse(zap.friend)

    view:More()
    test.assertEqual(40, #view:Page(entries, member, tierOf).parties)
    view:More()
    page = view:Page(entries, member, tierOf)
    test.assertEqual(45, #page.parties)
    test.assertFalse(page.more)
    test.assertEqual(100, page.parties[45].at)
    view:Reset()
    test.assertEqual(20, #view:Page(entries, member, tierOf).parties)

    -- Frequent is a friend too; nothing at all is an empty page.
    tiers.zap = addon.GroupFriends.FREQUENT
    test.assertTrue(view:Page(entries, member, tierOf).parties[1].members[2].friend)
    page = view:Page({}, member, tierOf)
    test.assertEqual(0, #page.parties)
    test.assertFalse(page.more)
end)

test.test("Forever the History tab lists my parties with stars and name menus, 20 at a time with Show more", function()
    local channel = fixtures.newChannel()
    local tool, addon = login(channel, "Tool Box")
    local _, partition = addon.rosterController:QuietContext()
    local hammerKey
    partition:EachCharacter(function(key, character)
        if string.match(character.name or "", "^Hammer") then
            hammerKey = key
        end
    end)
    test.assertTrue(hammerKey ~= nil)
    local whispered
    tool.environment.ChatFrame_SendTell = function(name) whispered = name end
    tool.environment.ChatFrameUtil = nil

    test.assertTrue(addon.agfWindow:Open("lfg"))
    local page = addon.lfgPage
    page:ShowTab("history")
    test.assertTrue(page.emptyText.shown)
    test.assertEqual("No parties in your history yet.", page.emptyText.text)

    local index
    for index = 1, 25 do
        test.assertTrue(partition:AddGroupHistory({ at = 1700000000 + index * 3600, characters = { hammerKey },
            dungeon = index == 25 and "Stratholme" or nil }))
    end
    page:ShowTab("history")
    test.assertFalse(page.emptyText.shown)
    local shown = 0
    for index = 1, #page.historyRows do
        if page.historyRows[index].shown then
            shown = shown + 1
        end
    end
    test.assertEqual(20, shown)
    local row = page.historyRows[1]
    test.assertContains(row.title.text, "Stratholme")
    local member = row.members[1]
    test.assertContains(member.name.text, "Hammer")
    -- 25 parties together, and nobody grouped with more: a top group
    -- friend, starred.
    test.assertTrue(member.star.shown)
    -- No Whisper button: the name opens the name menu, whose Whisper
    -- whispers them.
    test.assertEqual("string", type(member.whisper))
    click(member)
    test.assertTrue(page.namesMenu:IsOpen())
    test.assertContains(page.namesMenu.titleText, "Hammer")
    click(page.namesMenu.rows[1])
    test.assertContains(whispered, "Hammer")

    test.assertTrue(page.moreButton.shown)
    click(page.moreButton)
    test.assertTrue(page.historyRows[25].shown)
    test.assertFalse(page.moreButton.shown)
end)

-- Replacing the Group Finder ----------------------------------------------------------

test.test("Forever group history records the dungeon the party is listed for, for the lister and the member", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = listedStrat(channel)

    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    partyUp(hammer, { "Tool Box", "Hammer Smith" }, "Tool Box")
    fixtures.deliver(channel)

    local _, toolPartition = toolAddon.rosterController:QuietContext()
    test.assertEqual("Stratholme", toolPartition:GetGroupHistory()[1].dungeon)
    local _, hammerPartition = addon.rosterController:QuietContext()
    test.assertEqual("Stratholme", hammerPartition:GetGroupHistory()[1].dungeon)
end)

test.test("Forever an older version's Group Finder messages are ignored", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = listedStrat(channel)
    hammer.sentMessages = {}

    toolAddon.comm:Broadcast({ v = 1, t = "gf-ask" }, toolAddon.Comm.PRIORITY_NORMAL)
    toolAddon.comm:Broadcast({ v = 1, t = "gf-group-end" }, toolAddon.Comm.PRIORITY_NORMAL)
    fixtures.deliver(channel)
    fixtures.runTimers(hammer, 10)

    -- No reply, and the listing is still on the board.
    test.assertEqual(0, #hammer.sentMessages)
    test.assertTrue(addon.lfgBoard:Get("tool box-camelot", hammer.time) ~= nil)
end)

-- /agfdev lfgtest ------------------------------------------------------------------------

test.test("Forever /agfdev lfgtest shows every look with stand-ins, and nothing about them is sent", function()
    local channel = fixtures.newChannel()
    local world, addon = login(channel, "Tool Box", "AsgardsGuildFellowshipDev")
    local invited
    world.environment.C_PartyInfo = { InviteUnit = function(name) invited = name end }
    world.sentMessages = {}

    fixtures.slash(world, "lfgtest")

    test.assertContains(table.concat(world.messages, "\n"), "stand-in listings are on your Guild LFG Board")
    -- The slot question glows orange and opens the drawer, with the request
    -- under it.
    local button = addon.lfgButton
    test.assertTrue(button:DrawerOpen())
    test.assertEqual("orange", button.view.glow)
    test.assertEqual("Yes", button.listButton.label.text)
    test.assertContains(button.toasts[1].name.text, "Brightleaf")
    test.assertEqual("Healer, 24", button.toasts[1].details.text)
    -- The board: relevant (with a note, a raid and, on Forever, a run),
    -- greyed and full ones.
    test.assertTrue(addon.agfWindow:Open("lfg"))
    local current = { level = 60, roles = { "tank", "dps" } }
    -- The stand-ins who are available give the demand summary lines.
    addon.lfgPage:ShowTab("relevant")
    test.assertTrue(addon.lfgPage.demandCard.shown)
    test.assertTrue(addon.lfgPage.demandCard.rows[1].shown)
    -- The stand-in runs show apart on it, grayed, with what a run-through costs.
    test.assertContains(addon.lfgPage.demandCard.rows[1].right.text, "runner")
    test.assertEqual(addon.LfgUpFor.RUNNER_TEXT, addon.lfgPage.demandCard.rows[1].hint)
    local groups = addon.lfgBoard:Groups(world.time, current, {})
    test.assertEqual(5, #groups.relevant)
    test.assertEqual(2, #groups.other)
    local run, chosen
    local _, relevant
    for _, relevant in ipairs(groups.relevant) do
        if relevant.kind == "run" and relevant.runChosen == nil then
            run = relevant
        elseif relevant.kind == "run" then
            chosen = relevant
        end
    end
    test.assertTrue(run ~= nil, "a stand-in run")
    test.assertEqual("Run (no XP): All dungeons", addon.LfgListing.Label(run.kind, run.purpose))
    test.assertEqual(5, run.maxSize)
    -- And one whose runner chose the dungeon: the board names it.
    test.assertTrue(chosen ~= nil, "a stand-in run with its dungeon chosen")
    test.assertEqual(addon.DungeonCatalog.For("forever", nil):Get(chosen.runChosen).name, chosen.purpose)
    test.assertEqual(2, chosen.size)

    -- One stand-in group holds a slot for someone logging over.
    do
        local holding = false
        local _, large, line
        for _, large in ipairs(addon.lfgPage.largeCards) do
            for _, line in ipairs(large.members or {}) do
                if line.shown and string.find(tostring(line.name.text), "logging over", 1, true) then
                    holding = true
                end
            end
        end
        test.assertTrue(holding, "a held slot shows on the board")
    end
    -- Asking a stand-in, answering the request and the slot: nothing goes out.
    local card = addon.lfgPage.largeCards[1]
    click(card.ask)
    if addon.lfgPage.roleMenu:IsOpen() then
        click(addon.lfgPage.roleMenu.rows[1])
    end
    test.assertEqual("pending", addon.lfgBoard:Request(card.listing.id, world.time).state)
    click(button.toasts[1].invite)
    test.assertEqual(nil, invited)
    click(button.listButton)
    -- Then the stand-in Swap prompt: Swap, Kick and Invite remove and
    -- invite nobody.
    test.assertEqual("orange", button.view.glow)
    test.assertEqual("swap", button.view.top.kind)
    test.assertEqual("Tankard switched to Tankardalt. Swap them in?", button.drawer.question.text)
    click(button.swapButton)
    test.assertEqual("Kick Tankard", button.kickButton.label.text)
    click(button.kickButton)
    test.assertContains(table.concat(world.messages, "\n"), "Tankard is a stand-in; nobody was removed.")
    fixtures.runTimers(world, addon.LfgSwap.KICK_DELAY)
    click(button.swapInviteButton)
    test.assertEqual(nil, invited)
    -- Then a stand-in leader's AGF invite: answering tells nobody.
    test.assertEqual("invite", button.view.top.kind)
    test.assertContains(button.drawer.question.text, "Join ")
    test.assertContains(button.drawer.question.text, " as Tool")
    click(button.inviteAcceptButton)
    test.assertContains(table.concat(world.messages, "\n"), "Stand-in invite accepted; nothing was sent.")
    -- Then the stand-in run's "choose a dungeon?", with its passengers'
    -- picks; choosing changes nothing.
    test.assertEqual("orange", button.view.glow)
    test.assertEqual("runchoice", button.view.top.kind)
    test.assertContains(button.drawer.question.text, "Brightleaf joined your run. Choose a dungeon?")
    test.assertContains(button.drawer.question.text, "Emberly: any")
    test.assertTrue(button.runChooseButton.shown)
    test.assertTrue(button.runOpenButton.shown)
    test.assertEqual("Still open to any", button.runOpenButton.label.text)
    click(button.runChooseButton)
    test.assertTrue(button.menu:IsOpen())
    test.assertContains(button.menu.rows[1].label.text, "1 pick")
    click(button.menu.rows[1])
    test.assertContains(table.concat(world.messages, "\n"), "Stand-in run: you chose")
    test.assertFalse(addon.lfgListing:IsActive())
    test.assertEqual(nil, button.view.glow)
    -- Then, 5 seconds in, a stand-in alt is here for the slot held for it:
    -- Invite invites nobody.
    fixtures.runTimers(world, addon.LfgInvite.ARRIVAL_SECONDS)
    test.assertEqual("arrival", button.view.top.kind)
    test.assertEqual("Moonfur is here \226\128\148 Invite?", button.drawer.question.text)
    click(button.arrivalInviteButton)
    test.assertContains(table.concat(world.messages, "\n"), "Moonfur is a stand-in; no invite was sent.")
    test.assertEqual(nil, invited)
    test.assertFalse(button.view.top.kind == "arrival")
    -- Not even once the stand-ins' requests would expire. (Guild sync
    -- goes on as usual.)
    -- Find guildmates shows stand-in guildmates too, never invited.
    addon.lfgListing:Start({ kind = "raid" }, nil, world.time)
    addon.lfgPage:Refresh()
    test.assertTrue(addon.lfgPage:OpenFill())
    local candidates = addon.lfgPage.fillCandidates
    local first = #candidates - 3
    test.assertEqual("Oakheart", candidates[first].name)
    test.assertEqual("alt", candidates[first + 2].kind)
    test.assertTrue(candidates[#candidates].inGroup)
    click(addon.lfgPage.fill.rows[first].invite)
    click(addon.lfgPage.fill.rows[first + 2].whisper)
    test.assertEqual(nil, invited)
    local printed = table.concat(world.messages, "\n")
    test.assertContains(printed, "Oakheart is a stand-in; no invite was sent.")
    test.assertContains(printed, "Gloom is a stand-in; no whisper was opened.")
    addon.lfgListing:End()
    fixtures.runTimers(world, 180)
    local serializer = world.environment.LibStub:GetLibrary("AceSerializer-3.0")
    local index
    for index = 1, #world.sentMessages do
        local _, message = serializer:Deserialize(world.sentMessages[index].text)
        local kind = type(message) == "table" and tostring(message.t) or ""
        test.assertFalse(string.sub(kind, 1, 4) == "lfg-", "sent " .. kind)
    end
end)

test.test("Forever the release build has no lfgtest command", function()
    local world = login(fixtures.newChannel(), "Tool Box")

    fixtures.slash(world, "help")

    test.assertFalse(string.find(table.concat(world.messages, "\n"), "lfgtest", 1, true) ~= nil)
end)

test.test("Forever /agfdev lfgtest adds available guildmates, and asks \"still available?\" now", function()
    local world, addon = login(fixtures.newChannel(), "Tool Box", "AsgardsGuildFellowshipDev")
    local button = addon.lfgButton
    local posted = button.options.onPostAvailable({ anything = true })
    test.assertTrue(posted)

    fixtures.slash(world, "lfgtest")

    local heard = addon.lfgHeardAvailable:List(world.time)
    test.assertEqual(3, #heard)
    test.assertTrue(addon.LfgStandIns.IsStandIn(heard[1].key))
    local notes, shared = 0, 0
    local _, entry
    for _, entry in ipairs(heard) do
        notes = notes + (entry.note ~= nil and 1 or 0)
        shared = shared + (entry.shared and 1 or 0)
    end
    test.assertEqual(1, notes)
    test.assertEqual(1, shared)
    -- Once the stand-in slot question and Swap prompt and invite are answered, the
    -- check shows.
    click(button.listButton)
    click(button.swapNotNowButton)
    click(button.inviteDeclineButton)
    test.assertTrue(button.view.flash)
    test.assertEqual("availcheck", button.view.top.kind)
end)

-- The Swap prompt ----------------------------------------------------------------------

-- On `addon`, Zap Arcane becomes Hammer Smith's alt (one player).
local function zapIsHammersAlt(addon)
    local _, partition, normalizer = addon.rosterController:QuietContext()
    local hammer = partition:GetCharacter(normalizer:Key("Hammer Smith"))
    local service = addon.PlayerService.Create(partition, { normalizer = normalizer })
    test.assertTrue(service:SetMainPlayer(normalizer:Key("Zap Arcane"), hammer.player))
end

local function offline(world, name)
    fixtures.fire(world, "CHAT_MSG_SYSTEM", name .. " has gone offline.")
end

local function online(world, name)
    fixtures.fire(world, "CHAT_MSG_SYSTEM", "|Hplayer:" .. name .. "|h[" .. name .. "]|h has come online.")
end

test.test("Forever Swap: a member back on their alt asks the leader; Not now leaves the group be", function()
    local tool, addon = login(fixtures.newChannel(), "Tool Box")
    zapIsHammersAlt(addon)
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    local button = addon.lfgButton
    local kicked, invited = {}, {}
    tool.environment.UninviteUnit = function(name) table.insert(kicked, name) end
    tool.environment.C_PartyInfo = { InviteUnit = function(name) table.insert(invited, name) end }

    -- The same character back: nothing.
    offline(tool, "Hammer Smith")
    online(tool, "Hammer Smith")
    test.assertFalse(button.view.top.kind == "swap")

    offline(tool, "Hammer Smith")
    online(tool, "Zap Arcane")
    test.assertTrue(button:DrawerOpen())
    test.assertEqual("swap", button.view.top.kind)
    test.assertEqual("orange", button.view.glow)
    test.assertContains(button.drawer.question.text, "Hammer switched to Zap")
    test.assertTrue(button.swapButton.shown and button.swapNotNowButton.shown)

    click(button.swapNotNowButton)
    test.assertFalse(button.view.top.kind == "swap")
    test.assertEqual(0, #kicked + #invited)

    -- Again, and Swap: Kick while Hammer's still in the group, then Invite.
    offline(tool, "Hammer Smith")
    online(tool, "Zap Arcane")
    click(button.swapButton)
    test.assertTrue(button.kickButton.shown)
    test.assertEqual("Kick Hammer", button.kickButton.label.text)
    test.assertTrue(button.kickButton.active ~= false)
    test.assertEqual(false, button.swapInviteButton.active)
    click(button.kickButton)
    test.assertEqual("Hammer", kicked[1])
    test.assertEqual(false, button.kickButton.active)
    test.assertEqual(false, button.swapInviteButton.active)
    -- The kick empties the party of two.
    partyUp(tool, { "Tool Box" }, "Tool Box")
    fixtures.runTimers(tool, addon.LfgSwap.KICK_DELAY)
    test.assertTrue(button.swapInviteButton.active ~= false)
    click(button.swapInviteButton)
    test.assertEqual("Zap Arcane", invited[1])
    test.assertFalse(button.view.top.kind == "swap")
end)

test.test("Forever Swap: with the old character gone, Invite is lit; a refused kick stays usable", function()
    local tool, addon = login(fixtures.newChannel(), "Tool Box")
    zapIsHammersAlt(addon)
    local button = addon.lfgButton

    -- Hammer is already out of the group when Zap logs in.
    partyUp(tool, { "Tool Box", "Hammer Smith", "Stranger Danger" }, "Tool Box")
    offline(tool, "Hammer Smith")
    partyUp(tool, { "Tool Box", "Stranger Danger" }, "Tool Box")
    online(tool, "Zap Arcane")
    click(button.swapButton)
    test.assertFalse(button.kickButton.shown)
    test.assertTrue(button.swapInviteButton.shown)
    test.assertTrue(button.swapInviteButton.active ~= false)
    click(button.swapNotNowButton)

    -- The game refuses the kick: the add-on says so, and Kick stays usable.
    partyUp(tool, { "Tool Box", "Hammer Smith", "Stranger Danger" }, "Tool Box")
    tool.environment.UninviteUnit = function() error("blocked") end
    offline(tool, "Hammer Smith")
    online(tool, "Zap Arcane")
    click(button.swapButton)
    click(button.kickButton)
    test.assertContains(table.concat(tool.messages, "\n"), "didn't let the add-on remove Hammer")
    test.assertTrue(button.kickButton.active ~= false)

    -- The game quietly keeps Hammer: Invite never lights, and Kick is back.
    tool.environment.UninviteUnit = function() end
    click(button.kickButton)
    test.assertEqual(false, button.kickButton.active)
    fixtures.runTimers(tool, addon.LfgSwap.KICK_DELAY)
    test.assertContains(table.concat(tool.messages, "\n"), "Hammer is still in the group")
    test.assertTrue(button.kickButton.active ~= false)
    test.assertEqual(false, button.swapInviteButton.active)
end)

test.test("Forever Swap: a refused kick in a party of two still ends on Invite once the leader removes them", function()
    local tool, addon = login(fixtures.newChannel(), "Tool Box")
    zapIsHammersAlt(addon)
    local button = addon.lfgButton
    local invited = {}
    tool.environment.C_PartyInfo = { InviteUnit = function(name) table.insert(invited, name) end }
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    offline(tool, "Hammer Smith")
    online(tool, "Zap Arcane")
    click(button.swapButton)

    -- Quietly kept, then removed by hand: the party of two is gone, the
    -- prompt isn't, and Invite is lit.
    tool.environment.UninviteUnit = function() end
    click(button.kickButton)
    fixtures.runTimers(tool, addon.LfgSwap.KICK_DELAY)
    test.assertContains(table.concat(tool.messages, "\n"), "Hammer is still in the group")
    partyUp(tool, { "Tool Box" }, "Tool Box")
    test.assertEqual("swap", button.view.top.kind)
    test.assertFalse(button.kickButton.shown)
    test.assertTrue(button.swapInviteButton.active ~= false)
    click(button.swapInviteButton)
    test.assertEqual("Zap Arcane", invited[1])

    -- The same after a kick the game refused outright.
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    offline(tool, "Hammer Smith")
    online(tool, "Zap Arcane")
    click(button.swapButton)
    tool.environment.UninviteUnit = function() error("blocked") end
    click(button.kickButton)
    partyUp(tool, { "Tool Box" }, "Tool Box")
    test.assertEqual("swap", button.view.top.kind)
    test.assertTrue(button.swapInviteButton.active ~= false)
end)

test.test("Forever Swap: only the group's leader is asked, and the new one when the leader switched", function()
    local tool, addon = login(fixtures.newChannel(), "Tool Box")
    zapIsHammersAlt(addon)
    local button = addon.lfgButton

    -- Hammer leads; Tool's add-on sees the switch but doesn't ask.
    partyUp(tool, { "Tool Box", "Hammer Smith", "Stranger Danger" }, "Hammer Smith")
    offline(tool, "Hammer Smith")
    -- Hammer logged out: the game hands the lead to Tool.
    partyUp(tool, { "Tool Box", "Hammer Smith", "Stranger Danger" }, "Tool Box")
    online(tool, "Zap Arcane")
    test.assertEqual("swap", button.view.top.kind)

    -- Had Tool not been handed the lead, nothing would show.
    click(button.swapNotNowButton)
    partyUp(tool, { "Tool Box", "Hammer Smith", "Stranger Danger" }, "Stranger Danger")
    offline(tool, "Hammer Smith")
    online(tool, "Zap Arcane")
    test.assertFalse(button.view.top.kind == "swap")
end)

-- Playing parties --------------------------------------------------------------------

test.test("Forever an unlisted party with a guildmate shows as Playing on the guild's boards until it's opened", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local zap, zapAddon = login(channel, "Zap Arcane")

    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    fixtures.deliver(channel)

    local parties = zapAddon.lfgBoard:Parties(zap.time)
    test.assertEqual(1, #parties)
    test.assertEqual("Tool Box", parties[1].leader)
    test.assertEqual(2, parties[1].size)
    test.assertEqual(nil, zapAddon.lfgBoard:Listings(zap.time)[1], "nothing to join")
    -- On Zap's board: under Playing in Other Parties, with no Ask to join.
    test.assertTrue(zapAddon.agfWindow:Open("lfg"))
    local page = zapAddon.lfgPage
    page:ShowTab("other")
    test.assertEqual("Other Parties · 1", page.tabs.tabs[3].label.text)
    test.assertTrue(page.playingLabel.shown)
    local card = page.smallCards[1]
    test.assertTrue(card.shown)
    test.assertContains(card.details.text, "Playing · 2 players")
    test.assertEqual(parties[1], card.party)
    test.assertEqual(nil, rawget(card, "listing"))

    -- Opened to the guild, it's a listing instead.
    test.assertTrue(toolAddon.agfWindow:Open("lfg"))
    local toolPage = toolAddon.lfgPage
    test.assertEqual("Your party is Playing", toolPage.solo.text.text)
    test.assertEqual("Open to guild", toolPage.startButton.label.text)
    test.assertEqual("Guildmates see your party on the board and can ask to join.", toolPage.startButton.hint)
    toolPage:StartEditing()
    toolPage.draft.dungeon = toolAddon.DungeonCatalog.For("forever", nil):Get("strat")
    test.assertTrue(toolPage:Save())
    fixtures.deliver(channel)
    test.assertEqual(0, #zapAddon.lfgBoard:Parties(zap.time))
    test.assertEqual(1, #zapAddon.lfgBoard:Listings(zap.time))

    -- Stop looking: Playing again.
    test.assertEqual("Stop looking", toolPage.notLookingButton.label.text)
    test.assertEqual("Your party stays together but shows as Playing.", toolPage.notLookingButton.hint)
    toolPage.notLookingButton.scripts.OnClick(toolPage.notLookingButton, "LeftButton")
    fixtures.deliver(channel)
    test.assertEqual(0, #zapAddon.lfgBoard:Listings(zap.time))
    test.assertEqual(1, #zapAddon.lfgBoard:Parties(zap.time))

    -- It's re-announced while it lasts, so it doesn't go stale.
    tool.time = tool.time + 4 * 60
    zap.time = tool.time
    fixtures.runTimers(tool, 4 * 60)
    fixtures.deliver(channel)
    zap.time = zap.time + 2 * 60
    test.assertEqual(1, #zapAddon.lfgBoard:Parties(zap.time))

    -- Leaving the party takes it off.
    leaveParty(tool)
    fixtures.deliver(channel)
    test.assertEqual(0, #zapAddon.lfgBoard:Parties(zap.time))
end)

-- The LFG messages waiting on `channel`, by type, in order.
local function queuedTypes(channel)
    local types = {}
    local index
    for index = 1, #channel.queue do
        local queued = channel.queue[index]
        local serializer = queued.from.environment.LibStub.libs["AceSerializer-3.0"]
        local ok, message = serializer:Deserialize(queued.text)
        if string.sub(queued.prefix, 1, 6) == "AGFLfg" and ok and type(message) == "table" then
            table.insert(types, tostring(message.t))
        end
    end
    return table.concat(types, ",")
end

test.test("Forever Stop looking in combat sends the listing's end before the Playing party", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local zap, zapAddon = login(channel, "Zap Arcane")
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    test.assertTrue(toolAddon.agfWindow:Open("lfg"))
    local toolPage = toolAddon.lfgPage
    toolPage:StartEditing()
    toolPage.draft.dungeon = toolAddon.DungeonCatalog.For("forever", nil):Get("strat")
    test.assertTrue(toolPage:Save())
    fixtures.deliver(channel)
    test.assertEqual(1, #zapAddon.lfgBoard:Listings(zap.time))

    tool.inCombat = true
    toolPage.notLookingButton.scripts.OnClick(toolPage.notLookingButton, "LeftButton")
    test.assertEqual("", queuedTypes(channel))
    tool.inCombat = false
    fixtures.runTimers(tool, 2)
    fixtures.runTimers(tool, 2)
    -- An older client ignores the Playing party, but drops the listing.
    test.assertEqual("lfg-end,lfg-party", queuedTypes(channel))
    fixtures.deliver(channel)
    test.assertEqual(0, #zapAddon.lfgBoard:Listings(zap.time))
    test.assertEqual(1, #zapAddon.lfgBoard:Parties(zap.time))
end)

test.test("Forever Show my party on the guild's board off keeps an unlisted party off, and back on shows it", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local zap, zapAddon = login(channel, "Zap Arcane")
    test.assertTrue(toolAddon.settings:Get("lfgShareParty"))

    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    fixtures.deliver(channel)
    test.assertEqual(1, #zapAddon.lfgBoard:Parties(zap.time))

    test.assertTrue(toolAddon.settings:Set("lfgShareParty", false))
    fixtures.deliver(channel)
    test.assertEqual(0, #zapAddon.lfgBoard:Parties(zap.time), "turning it off takes the party off other boards")
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    fixtures.deliver(channel)
    test.assertEqual(0, #zapAddon.lfgBoard:Parties(zap.time))

    test.assertTrue(toolAddon.settings:Set("lfgShareParty", true))
    fixtures.deliver(channel)
    test.assertEqual(1, #zapAddon.lfgBoard:Parties(zap.time))
end)

test.test("Forever only a party with a guildmate in it, led by the player, shows as Playing", function()
    local channel = fixtures.newChannel()
    local tool = login(channel, "Tool Box")
    local hammer = login(channel, "Hammer Smith")
    local zap, zapAddon = login(channel, "Zap Arcane")

    -- With a stranger only: nothing.
    partyUp(tool, { "Tool Box", "Stranger Danger" }, "Tool Box")
    fixtures.deliver(channel)
    test.assertEqual(0, #zapAddon.lfgBoard:Parties(zap.time))

    -- Hammer is in Tool's party but doesn't lead it: only Tool announces.
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    partyUp(hammer, { "Tool Box", "Hammer Smith" }, "Tool Box")
    fixtures.deliver(channel)
    local parties = zapAddon.lfgBoard:Parties(zap.time)
    test.assertEqual(1, #parties)
    test.assertEqual("Tool Box", parties[1].leader)
end)

-- Run listings: picks, choosing the dungeon, dropping off ----------------------------

test.test("Forever a run's passenger names a dungeon; the runner chooses it; entering it drops the run", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local zap, zapAddon = login(channel, "Zap Arcane")
    zap.playerLevel = 30
    -- Tool, at 60, lists a run of all dungeons.
    test.assertTrue(toolAddon.agfWindow:Open("lfg"))
    toolAddon.lfgPage:StartEditing("run")
    test.assertTrue(toolAddon.lfgPage:Save())
    fixtures.deliver(channel)

    -- Zap asks for a dungeon from the run's list.
    test.assertTrue(zapAddon.agfWindow:Open("lfg"))
    zapAddon.lfgPage:ShowTab("relevant")
    local card = zapAddon.lfgPage.largeCards[1]
    test.assertEqual("run", card.listing.kind)
    click(card.ask)
    local menu = zapAddon.lfgPage.roleMenu
    test.assertTrue(menu:IsOpen())
    local pick = zapAddon.LfgRun.AskChoices(card.listing, zapAddon.DungeonCatalog.For("forever", nil), 30)[2]
    click(menu.rows[3])
    fixtures.deliver(channel)
    local request = toolAddon.lfgButton.view.requests[1]
    test.assertEqual(pick.id, request.dungeon)

    -- Tool invites; Zap joins: the runner is asked, with Zap's pick shown.
    tool.environment.C_PartyInfo = { InviteUnit = function() end }
    click(toolAddon.lfgButton.toasts[1].invite)
    partyUp(tool, { "Tool Box", "Zap Arcane" }, "Tool Box")
    local button = toolAddon.lfgButton
    test.assertEqual("runchoice", button.view.top.kind)
    test.assertEqual("orange", button.view.glow)
    test.assertEqual("Zap joined your run. Choose a dungeon?\nZap: " .. pick.name, button.drawer.question.text)
    click(button.runChooseButton)
    test.assertEqual(pick.name .. " \194\183 1 pick", button.menu.rows[1].label.text)
    click(button.menu.rows[1])
    test.assertEqual(pick.id, toolAddon.lfgListing:RunChosen().id)
    test.assertFalse(button.view.top.kind == "runchoice", "answered")
    fixtures.deliver(channel)

    -- The board names the chosen dungeon, and offers no more picks.
    local heard = zapAddon.lfgBoard:Listings(zap.time)[1]
    test.assertEqual(pick.id, heard.runChosen)
    test.assertEqual(pick.name, heard.purpose)
    test.assertEqual(0, #zapAddon.LfgRun.AskChoices(heard, zapAddon.DungeonCatalog.For("forever", nil), 30))

    -- Entering it ends the run, and the board drops it.
    tool.environment.GetInstanceInfo = function()
        return pick.name, "party"
    end
    fixtures.fire(tool, "ZONE_CHANGED_NEW_AREA")
    test.assertFalse(toolAddon.lfgListing:IsActive())
    test.assertContains(table.concat(tool.messages, "\n"), "Your run is off the Guild LFG Board: you entered " ..
        pick.name)
    fixtures.deliver(channel)
    test.assertEqual(nil, zapAddon.lfgBoard:Listings(zap.time)[1])

    -- Relisting starts from that run, open again.
    toolAddon.lfgPage:StartEditing()
    test.assertEqual("run", toolAddon.lfgPage.draft.kind)
    test.assertTrue(toolAddon.lfgPage:Save())
    test.assertTrue(toolAddon.lfgListing:IsActive())
    test.assertEqual("all", toolAddon.lfgListing:Purpose().range)
    test.assertFalse(toolAddon.lfgListing:RunAnswered())
end)

test.test("Forever a run still open to any ends in whichever of its dungeons the runner enters, found by zone", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local hammer, hammerAddon = login(channel, "Hammer Smith")
    test.assertTrue(toolAddon.agfWindow:Open("lfg"))
    toolAddon.lfgPage:StartEditing("run")
    test.assertTrue(toolAddon.lfgPage:Save())
    partyUp(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    click(toolAddon.lfgButton.runOpenButton)
    test.assertTrue(toolAddon.lfgListing:RunAnswered())
    test.assertEqual(nil, toolAddon.lfgListing:RunChosen())

    -- A city zone: nothing. Then a dungeon the client doesn't call a party
    -- instance: the zone's name is the fallback.
    fixtures.fire(tool, "ZONE_CHANGED_NEW_AREA")
    test.assertTrue(toolAddon.lfgListing:IsActive())
    tool.inInstance = "raid"
    tool.zone = { name = "Stratholme", mapID = tool.zone.mapID }
    fixtures.fire(tool, "ZONE_CHANGED_NEW_AREA")
    test.assertFalse(toolAddon.lfgListing:IsActive())
    fixtures.deliver(channel)
    test.assertEqual(nil, hammerAddon.lfgBoard:Listings(hammer.time)[1])

    -- The probe says where the dungeon came from.
    fixtures.slash(tool, "probe lfg")
    test.assertContains(table.concat(tool.messages, "\n"), "Dungeon here: Stratholme, from the zone's name")
end)

-- Accept on an alt ---------------------------------------------------------------

-- Tool lists Stratholme; Hammer (Zap is their alt), available for it, is
-- invited as a DPS, and accepts on Zap. Returns the worlds.
local function holdForZap()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local hammer, hammerAddon = login(channel, "Hammer Smith")
    local zap, zapAddon = login(channel, "Zap Arcane")
    fixtures.deliver(channel)
    zapIsHammersAlt(hammerAddon)
    hammerAddon.lfgButton.options.onPostAvailable({ dungeons = { "strat" } })
    fixtures.deliver(channel)
    test.assertTrue(toolAddon.agfWindow:Open("lfg"))
    toolAddon.lfgPage:StartEditing()
    toolAddon.lfgPage.draft.dungeon = toolAddon.DungeonCatalog.For("forever", nil):Get("strat")
    test.assertTrue(toolAddon.lfgPage:Save())
    fixtures.deliver(channel)
    local _, _, normalizer = toolAddon.rosterController:QuietContext()
    local key = normalizer:Key("Hammer Smith")
    local character = { key = key, name = "Hammer Smith", whisper = "Hammer Smith", class = "PALADIN", level = 60,
        roles = { { role = "dps", state = toolAddon.LfgUpFor.LIT } } }
    toolAddon.lfgButton.options.onUpForInvite(character, { key = key, characters = { character } })
    fixtures.deliver(channel)

    local button = hammerAddon.lfgButton
    test.assertEqual("invite", button.view.top.kind)
    test.assertEqual("On an alt", button.inviteAltButton.label.text)
    test.assertTrue(button.inviteAltButton.shown)
    test.assertTrue(button.inviteAltButton.active ~= false)
    click(button.inviteAltButton)
    test.assertEqual("Zap Arcane \194\183 60", button.menu.rows[1].label.text)
    test.assertEqual(nil, button.menu.rows[2] and button.menu.rows[2].shown and button.menu.rows[2].label.text)
    click(button.menu.rows[1])
    test.assertFalse(button.view.top.kind == "invite")
    test.assertContains(table.concat(hammer.messages, "\n"), "to hold your slot while you log over to Zap Arcane")
    fixtures.deliver(channel)
    return channel, tool, toolAddon, zap, zapAddon
end

test.test("Forever an invite to an available player on Do Not Disturb is declined, and the leader hears it", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local hammer, hammerAddon = login(channel, "Hammer Smith")
    fixtures.deliver(channel)
    hammerAddon.lfgButton.options.onPostAvailable({ dungeons = { "strat" } })
    test.assertTrue(hammerAddon.settings:Set("dnd", true))
    fixtures.deliver(channel)
    test.assertTrue(toolAddon.agfWindow:Open("lfg"))
    toolAddon.lfgPage:StartEditing()
    toolAddon.lfgPage.draft.dungeon = toolAddon.DungeonCatalog.For("forever", nil):Get("strat")
    test.assertTrue(toolAddon.lfgPage:Save())
    fixtures.deliver(channel)
    local _, _, normalizer = toolAddon.rosterController:QuietContext()
    local key = normalizer:Key("Hammer Smith")
    local character = { key = key, name = "Hammer Smith", whisper = "Hammer Smith", class = "PALADIN", level = 60,
        roles = { { role = "dps", state = toolAddon.LfgUpFor.LIT } } }
    toolAddon.lfgButton.options.onUpForInvite(character, { key = key, characters = { character } })
    fixtures.deliver(channel)
    fixtures.deliver(channel)
    test.assertFalse(hammerAddon.lfgButton.view.top ~= nil and hammerAddon.lfgButton.view.top.kind == "invite")
    test.assertContains(table.concat(tool.messages, "\n"), "Hammer Smith can't make Stratholme this time.")
    test.assertTrue(hammer ~= nil)
end)

-- The held tile on the leader's drawer, or nil.
local function heldTile(addon)
    local tiles = addon.lfgButton.view.top.tiles or {}
    local index
    for index = 1, #tiles do
        if tiles[index].holding then
            return tiles[index]
        end
    end
    return nil
end

test.test("Forever Accept on an alt holds the slot on every board; once the alt is here, the leader invites it",
    function()
    local channel, tool, toolAddon, zap, zapAddon = holdForZap()
    local invited = {}
    tool.environment.C_PartyInfo = { InviteUnit = function(name) table.insert(invited, name) end }
    test.assertContains(table.concat(tool.messages, "\n"),
        "is logging over to Zap Arcane; the DPS slot is held for 5 minutes.")
    test.assertEqual("Zap Arcane", heldTile(toolAddon).who)
    local listing = zapAddon.lfgBoard:Listings(zap.time)[1]
    test.assertEqual(2, listing.size)
    test.assertEqual(true, listing.members[2].holding)
    test.assertEqual("Zap Arcane", listing.members[2].name)

    -- Zap logs in: 5 seconds later Tool is asked, and their click invites.
    online(tool, "Zap Arcane")
    test.assertFalse(toolAddon.lfgButton.view.top.kind == "arrival")
    fixtures.runTimers(tool, toolAddon.LfgInvite.ARRIVAL_SECONDS)
    local button = toolAddon.lfgButton
    test.assertEqual("arrival", button.view.top.kind)
    test.assertEqual("orange", button.view.glow)
    test.assertEqual("Zap Arcane is here \226\128\148 Invite?", button.drawer.question.text)
    test.assertEqual(0, #invited)
    click(button.arrivalInviteButton)
    test.assertContains(tostring(invited[1]), "Zap Arcane")
    test.assertFalse(button.view.top.kind == "arrival")
    -- Still held until Zap joins.
    test.assertTrue(heldTile(toolAddon) ~= nil)
    fixtures.deliver(channel)
end)

test.test("Forever a held slot reopens after 5 minutes with a note to the leader", function()
    local channel, tool, toolAddon, zap, zapAddon = holdForZap()
    fixtures.runTimers(tool, toolAddon.LfgInvite.HOLD_SECONDS - 10)
    test.assertTrue(heldTile(toolAddon) ~= nil)
    fixtures.runTimers(tool, 11)
    test.assertContains(table.concat(tool.messages, "\n"),
        "Zap Arcane didn't log in within 5 minutes, so their slot is open again.")
    test.assertEqual(nil, heldTile(toolAddon))
    fixtures.deliver(channel)
    local listing = zapAddon.lfgBoard:Listings(zap.time)[1]
    test.assertEqual(1, listing.size)
end)

test.test("Forever the leader's right-click on a held slot reopens it", function()
    local channel, tool, toolAddon, zap, zapAddon = holdForZap()
    local button = toolAddon.lfgButton
    button:OpenDrawer()
    local slot
    local _, candidate
    for _, candidate in ipairs(button.drawer.slot.tileSlots) do
        if candidate.shown and candidate.data ~= nil and candidate.data.holding then
            slot = candidate
        end
    end
    test.assertTrue(slot ~= nil, "the held slot shows")
    local tile = slot.tiles[slot.data.role] or slot.tiles.any
    test.assertEqual(0.5, tile.alpha)
    local tooltip = {}
    function tooltip.SetOwner() end
    function tooltip.SetText(self, text) self.text = text end
    function tooltip.Show() end
    function tooltip.Hide() end
    button.environment.GameTooltip = tooltip
    tile.scripts.OnEnter(tile)
    test.assertContains(tostring(tooltip.text), "Zap Arcane \194\183 DPS \194\183 logging over")
    test.assertContains(tostring(tooltip.text), "Right-click to reopen the slot")
    tile.scripts.OnMouseUp(tile, "RightButton")
    test.assertContains(table.concat(tool.messages, "\n"), "Reopened the slot held for Zap Arcane.")
    test.assertEqual(nil, heldTile(toolAddon))
    fixtures.deliver(channel)
    test.assertEqual(1, zapAddon.lfgBoard:Listings(zap.time)[1].size)
end)

-- Passing the party's lead (PRD #550, issue #556) -------------------------------------------
-- Three clients: the old leader (Tool), the new leader (Hammer) and an
-- onlooker (Zap). Party members here carry their full names, so the lead
-- hand-off whisper finds its way.

local function partyUpNamed(world, names, leader, silent)
    local units = {}
    local others = 0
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
        units[unit] = { name = name, guid = "Player-1-" .. name, class = CHARACTERS[name].class,
            leader = name == leader, outsider = CHARACTERS[name].outsider == true }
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
    -- A client that misses the event still reads the new leader.
    if not silent then
        fixtures.fire(world, "GROUP_ROSTER_UPDATE")
    end
end

-- Tool and Hammer in a party led by Tool, listed for Stratholme by Tool,
-- Fellowship-only; Zap watching the board.
local function listedPair(channel, options)
    options = options or {}
    local tool, toolAddon = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    local zap, zapAddon = login(channel, "Zap Arcane")
    partyUpNamed(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    partyUpNamed(hammer, { "Tool Box", "Hammer Smith" }, options.hammerSees or "Tool Box")
    listOnBoard(toolAddon.lfgButton)
    toolAddon.lfgPage.draft.dungeon = toolAddon.DungeonCatalog.For("forever", nil):Get("strat")
    toolAddon.lfgPage.draft.note = "Live side"
    test.assertTrue(toolAddon.lfgPage:Save())
    toolAddon.lfgListing:SetShared(false)
    fixtures.deliver(channel)
    return tool, toolAddon, hammer, addon, zap, zapAddon
end

local function passLead(tool, hammer, options)
    options = options or {}
    partyUpNamed(hammer, { "Tool Box", "Hammer Smith" }, "Hammer Smith", options.hammerMisses)
    partyUpNamed(tool, { "Tool Box", "Hammer Smith" }, "Hammer Smith", options.toolMisses)
end

-- The LFG messages waiting on `channel`, as { type, from } in order.
local function queuedLfg(channel)
    local list = {}
    local index
    for index = 1, #channel.queue do
        local queued = channel.queue[index]
        local serializer = queued.from.environment.LibStub.libs["AceSerializer-3.0"]
        local ok, message = serializer:Deserialize(queued.text)
        if string.sub(queued.prefix, 1, 6) == "AGFLfg" and ok and type(message) == "table" then
            table.insert(list, { t = message.t, from = queued.from.playerName, to = queued.recipient })
        end
    end
    return list
end

local function oneCard(zap, zapAddon, leader)
    local listings = zapAddon.lfgBoard:Listings(zap.time)
    test.assertEqual(1, #listings, "one card on the board")
    test.assertEqual(leader, listings[1].leader)
    return listings[1]
end

test.test("Forever passing the lead keeps one listing: the new leader takes it over exactly, the old one withdraws",
    function()
        local channel = fixtures.newChannel()
        local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
        local before = oneCard(zap, zapAddon, "Tool Box")
        local partyId = toolAddon.lfgListing:PartyId()
        test.assertTrue(partyId ~= nil)
        test.assertEqual(partyId, before.partyId)
        local instance = toolAddon.lfgListing:Instance()
        local startedAt = toolAddon.lfgListing:StartedAt()
        toolAddon.lfgListing:HoldSlot({ name = "Zap Arcane", role = "healer", classToken = "MAGE", level = 59 }, 2)
        -- The new leader's own setting is the opposite: the listing's wins.
        test.assertTrue(addon.settings:Set("lfgSharePartners", true))
        fixtures.runTimers(tool, 60)
        fixtures.deliver(channel)

        passLead(tool, hammer)
        -- The hand-off is whispered to the new leader, nothing else about the party is.
        local lead = 0
        local entry
        for _, entry in ipairs(queuedLfg(channel)) do
            if entry.t == "lfg-lead" then
                lead = lead + 1
                test.assertEqual("Hammer Smith", entry.to)
            end
        end
        test.assertEqual(1, lead)
        fixtures.deliver(channel)

        -- Hammer took over exactly as it was listed.
        test.assertTrue(addon.lfgListing:IsActive())
        test.assertEqual(partyId, addon.lfgListing:PartyId())
        test.assertEqual(instance, addon.lfgListing:Instance())
        test.assertEqual(startedAt, addon.lfgListing:StartedAt())
        test.assertEqual("Live side", addon.lfgListing:Note())
        test.assertEqual(false, addon.lfgListing:Shared(), "Fellowship-only stays Fellowship-only")
        test.assertEqual("strat", addon.lfgListing:Purpose().dungeon.id)
        test.assertEqual("Zap Arcane", addon.lfgListing:HeldSlots()[1].name)
        -- Tool withdrew once it heard the party listed by its new leader.
        test.assertFalse(toolAddon.lfgListing:IsActive())
        fixtures.deliver(channel)

        local card = oneCard(zap, zapAddon, "Hammer Smith")
        test.assertEqual(partyId, card.partyId)
        test.assertEqual("strat", card.dungeonId)
        test.assertEqual(false, card.shared)
        test.assertEqual(startedAt, card.listedAt)
        test.assertEqual(instance, card.instance)
        -- The new leader's own board has no card of the old one either.
        test.assertEqual(0, #addon.lfgBoard:Listings(hammer.time))
        -- The old leader sees the party's one card, listed by its new leader.
        oneCard(tool, toolAddon, "Hammer Smith")
    end)

-- A message `world` hears as if from `sender`, by `distribution` (what an
-- older add-on sends, or what a guild we can't reach does).
local function hearAs(world, addon, message, sender, distribution)
    local serializer = world.environment.LibStub.libs["AceSerializer-3.0"]
    local prefix = addon.Identity.lfgCommPrefix
    world.commHandlers[prefix](prefix, serializer:Serialize(message), distribution or "GUILD", sender)
end

test.test("Forever the new leader misses the leader event: the old leader's hand-off still carries the listing over",
    function()
        local channel = fixtures.newChannel()
        local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
        local partyId = toolAddon.lfgListing:PartyId()
        local instance = toolAddon.lfgListing:Instance()
        local startedAt = toolAddon.lfgListing:StartedAt()
        toolAddon.lfgListing:HoldSlot({ name = "Zap Arcane", role = "healer", classToken = "MAGE", level = 59 }, 2)
        fixtures.runTimers(tool, 60)
        fixtures.deliver(channel)
        -- Hammer has nothing of Tool's on its board, and never hears the event.
        addon.lfgBoard.listings, addon.lfgBoard.lister = {}, {}
        passLead(tool, hammer, { hammerMisses = true })
        fixtures.deliver(channel)

        test.assertTrue(addon.lfgListing:IsActive())
        test.assertEqual(partyId, addon.lfgListing:PartyId())
        test.assertEqual(instance, addon.lfgListing:Instance())
        test.assertEqual(startedAt, addon.lfgListing:StartedAt())
        test.assertEqual("Live side", addon.lfgListing:Note())
        test.assertEqual(false, addon.lfgListing:Shared())
        test.assertEqual("strat", addon.lfgListing:Purpose().dungeon.id)
        test.assertEqual("Zap Arcane", addon.lfgListing:HeldSlots()[1].name)
        test.assertFalse(toolAddon.lfgListing:IsActive())
        fixtures.deliver(channel)
        local card = oneCard(zap, zapAddon, "Hammer Smith")
        test.assertEqual(partyId, card.partyId)
        test.assertEqual(startedAt, card.listedAt)

        -- Hammer's add-on sees the lead change later: nothing is taken over twice.
        fixtures.fire(hammer, "GROUP_ROSTER_UPDATE")
        fixtures.deliver(channel)
        test.assertEqual(instance, addon.lfgListing:Instance())
        oneCard(zap, zapAddon, "Hammer Smith")
    end)

test.test("Forever a hand-off that comes before the new leader sees the lead wait for it, only from the party",
    function()
        local channel = fixtures.newChannel()
        local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
        addon.lfgBoard.listings, addon.lfgBoard.lister = {}, {}
        -- Tool's add-on hands the listing on; Hammer's hasn't seen the lead yet.
        partyUpNamed(tool, { "Tool Box", "Hammer Smith" }, "Hammer Smith")
        fixtures.deliver(channel)
        test.assertFalse(addon.lfgListing:IsActive(), "Hammer doesn't lead yet")
        partyUpNamed(hammer, { "Tool Box", "Hammer Smith" }, "Hammer Smith")
        test.assertTrue(addon.lfgListing:IsActive())
        test.assertTrue(addon.lfgListing:PartyId() ~= nil)
        test.assertEqual("Live side", addon.lfgListing:Note())

        -- Someone outside the party can't hand a listing over.
        local fields = toolAddon.LfgLeadHandoff.Message({ partyId = "zap@1", purpose = { kind = "other", text = "Hi" },
            startedAt = 1 })
        hammer.messages = {}
        addon.lfgListing:End()
        hearAs(hammer, addon, toolAddon.LfgProtocol.Lead(fields), "Zap Arcane", "WHISPER")
        test.assertFalse(addon.lfgListing:IsActive())
    end)

test.test("Forever the old leader misses the leader event: the new leader lists the party, and the old one withdraws",
    function()
        local channel = fixtures.newChannel()
        local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
        local partyId = toolAddon.lfgListing:PartyId()
        passLead(tool, hammer, { toolMisses = true })
        fixtures.deliver(channel)
        test.assertTrue(addon.lfgListing:IsActive())
        test.assertEqual(partyId, addon.lfgListing:PartyId())
        -- Tool heard Hammer list its party: no longer its listing.
        test.assertFalse(toolAddon.lfgListing:IsActive())
        fixtures.deliver(channel)
        oneCard(zap, zapAddon, "Hammer Smith")
    end)

test.test("Forever an old leader that missed the event and hears nothing hands the listing on at its next tick, then stays contact",
    function()
        local channel = fixtures.newChannel()
        local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
        local partyId = toolAddon.lfgListing:PartyId()
        -- Hammer's add-on never answers (older, or not running): its whispers fail and it sees nothing.
        tool.whisperFails = true
        passLead(tool, hammer, { toolMisses = true, hammerMisses = true })
        fixtures.deliver(channel)

        -- Not the lister any more: the tick sends nothing, and starts the hand-off.
        channel.queue = {}
        fixtures.runTimers(tool, 60)
        test.assertEqual(0, #queuedLfg(channel), "nothing announced by a listing that isn't ours")
        test.assertTrue(toolAddon.lfgListing:IsActive())
        test.assertEqual(nil, toolAddon.lfgTrigger:Contact())
        -- Nothing heard in 10 seconds: it stays on as the listing's contact.
        fixtures.runTimers(tool, 10)
        test.assertTrue(toolAddon.lfgTrigger:Contact() ~= nil)
        test.assertTrue(toolAddon.lfgListing:IsActive())
        fixtures.deliver(channel)
        local card = oneCard(zap, zapAddon, "Tool Box")
        test.assertEqual(partyId, card.partyId)
        test.assertTrue(card.contact)
        test.assertEqual(false, card.shared, "still Fellowship-only")

        -- Much later the new leader's add-on sees it, takes the board's entry over, and the contact withdraws.
        fixtures.runTimers(tool, 300)
        fixtures.deliver(channel)
        oneCard(zap, zapAddon, "Tool Box")
        fixtures.fire(hammer, "GROUP_ROSTER_UPDATE")
        fixtures.deliver(channel)
        test.assertTrue(addon.lfgListing:IsActive())
        test.assertFalse(toolAddon.lfgListing:IsActive())
        test.assertEqual(nil, toolAddon.lfgTrigger:Contact())
        fixtures.deliver(channel)
        local after = oneCard(zap, zapAddon, "Hammer Smith")
        test.assertEqual(partyId, after.partyId)
        test.assertFalse(after.contact)
    end)

test.test("Forever with nothing heard back, the old leader stays contact so the party never drops off the board", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
    tool.whisperFails = true
    partyUpNamed(hammer, { "Tool Box", "Hammer Smith" }, "Hammer Smith", true)
    partyUpNamed(tool, { "Tool Box", "Hammer Smith" }, "Hammer Smith")
    fixtures.deliver(channel)
    -- Five seconds on, the party's still listed (it used to end here).
    fixtures.runTimers(tool, 5)
    fixtures.deliver(channel)
    test.assertTrue(toolAddon.lfgListing:IsActive())
    fixtures.runTimers(tool, 6)
    fixtures.deliver(channel)
    test.assertTrue(toolAddon.lfgListing:IsActive())
    test.assertTrue(oneCard(zap, zapAddon, "Tool Box").contact)
    fixtures.runTimers(tool, 600)
    fixtures.deliver(channel)
    oneCard(zap, zapAddon, "Tool Box")
end)

test.test("Forever the old leader kept on as contact still takes an Ask to join into its drawer", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
    tool.whisperFails = true
    partyUpNamed(hammer, { "Tool Box", "Hammer Smith" }, "Hammer Smith", true)
    partyUpNamed(tool, { "Tool Box", "Hammer Smith" }, "Hammer Smith")
    fixtures.deliver(channel)
    fixtures.runTimers(tool, 5)
    fixtures.deliver(channel)
    fixtures.runTimers(tool, 6)
    fixtures.deliver(channel)
    tool.whisperFails = false
    test.assertTrue(zapAddon.agfWindow:Open("lfg"))
    local card = oneCard(zap, zapAddon, "Tool Box")
    test.assertTrue(card.contact)
    zapAddon.lfgPage.options.onAsk(card, "dps")
    fixtures.deliver(channel)
    local toast = toolAddon.lfgButton.toasts[1]
    test.assertTrue(toast ~= nil and toast.shown, "the contact holds the request")
    test.assertContains(toast.name.text, "Zap")
end)

test.test("Forever a previous leader I never saw: the party's board entry is taken over", function()
    local channel = fixtures.newChannel()
    -- Hammer's first look at the party names no leader (the roster came before the units' info).
    local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel, { hammerSees = "Nobody" })
    local partyId = toolAddon.lfgListing:PartyId()
    -- No hand-off reaches Hammer: the board is all it has.
    tool.whisperFails = true
    passLead(tool, hammer)
    fixtures.deliver(channel)
    test.assertTrue(addon.lfgListing:IsActive())
    test.assertEqual(partyId, addon.lfgListing:PartyId())
    test.assertFalse(toolAddon.lfgListing:IsActive())
    fixtures.deliver(channel)
    oneCard(zap, zapAddon, "Hammer Smith")
end)

test.test("Forever the old leader's end arriving first still leaves one card, with the listing time kept", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
    local partyId = toolAddon.lfgListing:PartyId()
    local startedAt = toolAddon.lfgListing:StartedAt()
    fixtures.runTimers(zap, 120)
    passLead(tool, hammer)
    -- Zap hears Tool's end before Hammer's listing.
    hearAs(zap, zapAddon, toolAddon.LfgProtocol.End(false, partyId), "Tool Box")
    test.assertEqual(0, #zapAddon.lfgBoard:Listings(zap.time))
    fixtures.deliver(channel)
    fixtures.deliver(channel)
    local card = oneCard(zap, zapAddon, "Hammer Smith")
    test.assertEqual(partyId, card.partyId)
    test.assertEqual(startedAt, card.listedAt, "the card keeps when the party was first listed")
end)

test.test("Forever a leader from outside the guild: the old leader stays contact, then withdraws once that leader lists it",
    function()
        local channel = fixtures.newChannel()
        local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
        local partyId = toolAddon.lfgListing:PartyId()
        -- Tool hands the lead to Stranger Danger, who isn't in the guild.
        partyUpNamed(tool, { "Tool Box", "Hammer Smith", "Stranger Danger" }, "Stranger Danger")
        fixtures.deliver(channel)
        test.assertTrue(toolAddon.lfgListing:IsActive())
        test.assertTrue(toolAddon.lfgTrigger:Contact() ~= nil)
        local card = oneCard(zap, zapAddon, "Tool Box")
        test.assertTrue(card.contact)

        -- Stranger's add-on (a linked guild's) lists the party under its ID.
        local fields = toolAddon.LfgListing.Create()
        test.assertTrue(fields:TakeOver({ partyId = partyId, purpose = toolAddon.lfgListing:Purpose(), startedAt = 1 }, 1, "x"))
        local listing = toolAddon.LfgProtocol.Listing(fields:Announcement({ { name = "Stranger", role = "dps" },
            { name = "Tool", role = "tank" } }, true))
        hearAs(tool, toolAddon, listing, "Stranger Danger")
        test.assertFalse(toolAddon.lfgListing:IsActive(), "one card: the leader's")
        test.assertEqual(nil, toolAddon.lfgTrigger:Contact())
    end)

-- A forged takeover (PRD #550): a guildmate's modified add-on reuses a live
-- party's ID. Only a member of the party's listing takes it over, and a
-- client in the party also checks the claim against the game's party.

-- A listing of party `partyId` with `purpose`, naming `members` (names, the
-- claimed leader first); a contact's when `contact`.
local function claimOf(addon, partyId, purpose, members, contact)
    local fields = addon.LfgListing.Create()
    test.assertTrue(fields:TakeOver({ partyId = partyId, purpose = purpose, startedAt = 1 }, 1, "x"))
    local listed = {}
    local index
    for index = 1, #members do
        listed[index] = { name = members[index], role = "dps" }
    end
    local message = addon.LfgProtocol.Listing(fields:Announcement(listed, true))
    message.ct = contact or nil
    return message
end

test.test("Forever a guildmate outside the party reusing its party ID is dropped quietly; the party keeps its card",
    function()
        local channel = fixtures.newChannel()
        local tool, toolAddon = login(channel, "Tool Box")
        local hammer, addon = login(channel, "Hammer Smith")
        local zap, zapAddon = login(channel, "Zap Arcane")
        listOnBoard(toolAddon.lfgButton)
        toolAddon.lfgPage.draft.dungeon = toolAddon.DungeonCatalog.For("forever", nil):Get("strat")
        test.assertTrue(toolAddon.lfgPage:Save())
        fixtures.deliver(channel)
        local partyId = toolAddon.lfgListing:PartyId()
        test.assertTrue(partyId ~= nil)
        oneCard(zap, zapAddon, "Tool Box")
        local before = #zap.messages

        -- Hammer's add-on claims Tool's party, as its leader and as its contact.
        local purpose = toolAddon.lfgListing:Purpose()
        hearAs(zap, zapAddon, claimOf(addon, partyId, purpose, { "Hammer Smith", "Tool Box" }), "Hammer Smith")
        hearAs(zap, zapAddon, claimOf(addon, partyId, purpose, { "Tool Box", "Hammer Smith" }, true), "Hammer Smith")
        local card = oneCard(zap, zapAddon, "Tool Box")
        test.assertEqual(partyId, card.partyId)
        test.assertEqual(nil, zapAddon.lfgBoard:Get(addon.rosterController:SelfKey(), zap.time))
        -- Nor can the forger end it.
        hearAs(zap, zapAddon, addon.LfgProtocol.End(false, partyId), "Hammer Smith")
        oneCard(zap, zapAddon, "Tool Box")
        test.assertEqual(before, #zap.messages, "nothing is said about it")
        -- The probe counts it.
        fixtures.slash(zap, "probe lfg")
        test.assertContains(table.concat(zap.messages, "\n"), "2 not in the party it names")
    end)

test.test("Forever a member who left the party can't take its listing back by its party ID", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
    local partyId = toolAddon.lfgListing:PartyId()
    -- Stranger Danger joins, then Hammer leaves; Tool's listing goes on without him.
    partyUpNamed(tool, { "Tool Box", "Hammer Smith", "Stranger Danger" }, "Tool Box")
    fixtures.runTimers(tool, 5)
    fixtures.deliver(channel)
    test.assertEqual(3, #oneCard(zap, zapAddon, "Tool Box").members)
    leaveParty(hammer)
    partyUpNamed(tool, { "Tool Box", "Stranger Danger" }, "Tool Box")
    fixtures.runTimers(tool, 5)
    fixtures.deliver(channel)
    test.assertEqual(2, #oneCard(zap, zapAddon, "Tool Box").members)

    hearAs(zap, zapAddon, claimOf(addon, partyId, toolAddon.lfgListing:Purpose(), { "Hammer Smith", "Tool Box" }),
        "Hammer Smith")
    test.assertEqual(partyId, oneCard(zap, zapAddon, "Tool Box").partyId)
end)

test.test("Forever a guildmate who joined the party since it was listed takes the lead and its listing", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
    local partyId = toolAddon.lfgListing:PartyId()
    -- Zap joins; the listing names him once Tool announces it again.
    local three = { "Tool Box", "Hammer Smith", "Zap Arcane" }
    partyUpNamed(tool, three, "Tool Box")
    partyUpNamed(hammer, three, "Tool Box")
    fixtures.runTimers(tool, 5)
    fixtures.deliver(channel)
    test.assertEqual(3, #addon.lfgBoard:Party(partyId, hammer.time).members)
    -- Tool hands Zap the lead: Hammer, in the party, sees Zap lead it.
    partyUpNamed(hammer, three, "Zap Arcane")
    hearAs(hammer, addon, claimOf(zapAddon, partyId, toolAddon.lfgListing:Purpose(), three), "Zap Arcane")
    local card = addon.lfgBoard:Party(partyId, hammer.time)
    test.assertEqual("Zap Arcane", card.leader)
end)

test.test("Forever in the party, a claim the game's party contradicts is dropped and the contact keeps its listing",
    function()
        local channel = fixtures.newChannel()
        local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
        local partyId = toolAddon.lfgListing:PartyId()
        local purpose = toolAddon.lfgListing:Purpose()
        -- Tool hands the lead to Stranger Danger (no add-on): Tool is the contact.
        local party = { "Tool Box", "Hammer Smith", "Stranger Danger" }
        partyUpNamed(tool, party, "Stranger Danger")
        fixtures.deliver(channel)
        test.assertTrue(toolAddon.lfgListing:IsActive())
        test.assertTrue(toolAddon.lfgTrigger:Contact() ~= nil)
        local before = #tool.messages

        -- Zap isn't in the party: his claim, even naming himself among it, is dropped.
        hearAs(tool, toolAddon, claimOf(zapAddon, partyId, purpose, { "Zap Arcane", "Tool Box", "Hammer Smith",
            "Stranger Danger" }), "Zap Arcane")
        test.assertTrue(toolAddon.lfgListing:IsActive(), "Tool still lists it")
        -- Hammer is in it, but the game shows Stranger leading it, not him.
        hearAs(tool, toolAddon, claimOf(addon, partyId, purpose, { "Hammer Smith", "Tool Box", "Stranger Danger" }),
            "Hammer Smith")
        test.assertTrue(toolAddon.lfgListing:IsActive(), "Tool still lists it")
        test.assertTrue(toolAddon.lfgTrigger:Contact() ~= nil)
        test.assertEqual(before, #tool.messages, "nothing is said about it")
        fixtures.slash(tool, "probe lfg")
        local probe = table.concat(tool.messages, "\n")
        test.assertContains(probe, "1 not in the party it names")
        test.assertContains(probe, "1 not the party's leader")

        -- The party's real leader listing it still counts.
        hearAs(tool, toolAddon, claimOf(addon, partyId, purpose, { "Stranger", "Tool" }), "Stranger Danger")
        test.assertFalse(toolAddon.lfgListing:IsActive(), "one card: the leader's")
    end)

test.test("Forever a namesake from another realm can't pass as a party member, in the party or out of it", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
    local partyId = toolAddon.lfgListing:PartyId()
    local purpose = toolAddon.lfgListing:Purpose()
    local party = { "Tool Box", "Hammer Smith" }
    partyUpNamed(tool, party, "Hammer Smith")
    local forged = claimOf(addon, partyId, purpose, { "Hammer Smith", "Tool Box" })

    -- In the party (Tool, who lists it): the game's party has Hammer Smith, not Hammer Smith-Avalon.
    hearAs(tool, toolAddon, forged, "Hammer Smith-Avalon")
    test.assertEqual(nil, toolAddon.lfgBoard:Get("hammer smith-avalon", tool.time))
    fixtures.slash(tool, "probe lfg")
    test.assertContains(table.concat(tool.messages, "\n"), "1 not in the party it names")
    -- Out of it (Zap): the card's member list names Hammer Smith of Tool's realm only.
    oneCard(zap, zapAddon, "Tool Box")
    hearAs(zap, zapAddon, forged, "Hammer Smith-Avalon")
    test.assertEqual(partyId, oneCard(zap, zapAddon, "Tool Box").partyId)
    fixtures.slash(zap, "probe lfg")
    test.assertContains(table.concat(zap.messages, "\n"), "1 not in the party it names")
end)

test.test("Forever a hand-off kept for later is dropped when its party is left, not taken up by the next group led",
    function()
        local channel = fixtures.newChannel()
        local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
        addon.lfgBoard.listings, addon.lfgBoard.lister = {}, {}
        -- The hand-off arrives before Hammer sees the lead: it waits.
        partyUpNamed(tool, { "Tool Box", "Hammer Smith" }, "Hammer Smith")
        fixtures.deliver(channel)
        test.assertFalse(addon.lfgListing:IsActive(), "Hammer doesn't lead yet")
        -- Hammer leaves that party, then leads another: nothing is taken up.
        leaveParty(hammer)
        partyUpNamed(hammer, { "Hammer Smith", "Zap Arcane" }, "Hammer Smith")
        test.assertFalse(addon.lfgListing:IsActive(), "the old party's hand-off isn't this party's")
        test.assertEqual(nil, addon.lfgListing:PartyId())
    end)

test.test("Forever v1.4.0 messages (no party ID, no lead hand-off) take the fallback paths", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
    local partyId = toolAddon.lfgListing:PartyId()
    -- A new leader on v1.4.0 never answers the hand-off; its listing has no party ID.
    tool.whisperFails = true
    partyUpNamed(hammer, { "Tool Box", "Hammer Smith" }, "Hammer Smith", true)
    partyUpNamed(tool, { "Tool Box", "Hammer Smith" }, "Hammer Smith")
    fixtures.deliver(channel)
    test.assertTrue(toolAddon.lfgListing:IsActive())
    local listing = toolAddon.LfgProtocol.Listing({ k = "dungeon", p = "Stratholme", lo = 58, hi = 60, r = { "healer" },
        s = 2, x = 5, mb = { { n = "Hammer", c = "PALADIN", l = 60 }, { n = "Tool", c = "WARRIOR", l = 60 } },
        aj = true, no = "Live side" })
    hearAs(tool, toolAddon, listing, "Hammer Smith")
    test.assertFalse(toolAddon.lfgListing:IsActive(), "the old leader withdraws on hearing its leader list the party")
    fixtures.deliver(channel)
    -- Its end carries the party's ID; a v1.4.0 board drops the old card by sender.
    local ended
    local serializer = tool.environment.LibStub.libs["AceSerializer-3.0"]
    local entry
    for _, entry in ipairs(tool.sentMessages) do
        local ok, message = serializer:Deserialize(entry.text)
        if ok and type(message) == "table" and message.t == "lfg-end" then
            ended = message
        end
    end
    test.assertEqual(partyId, ended and ended.pi)

    -- A v1.4.0 old leader's listing (no party ID) is taken over by a v1.4.1 new leader, who starts the party's ID.
    local channel2 = fixtures.newChannel()
    local tool2, toolAddon2 = login(channel2, "Tool Box")
    local hammer2, addon2 = login(channel2, "Hammer Smith")
    partyUpNamed(tool2, { "Tool Box", "Hammer Smith" }, "Tool Box")
    partyUpNamed(hammer2, { "Tool Box", "Hammer Smith" }, "Tool Box")
    hearAs(hammer2, addon2, toolAddon2.LfgProtocol.Listing({ k = "dungeon", p = "Stratholme", lo = 58, hi = 60,
        r = { "healer" }, s = 2, x = 5, mb = { { n = "Tool", c = "WARRIOR", l = 60 }, { n = "Hammer", c = "PALADIN", l = 60 } },
        aj = true, no = "Live side" }), "Tool Box")
    passLead(tool2, hammer2)
    test.assertTrue(addon2.lfgListing:IsActive())
    test.assertTrue(addon2.lfgListing:PartyId() ~= nil)
    test.assertEqual("Live side", addon2.lfgListing:Note())
end)

test.test("Forever /agf probe lfg says whether the party-leader event is registered and which leader calls exist",
    function()
        local channel = fixtures.newChannel()
        local tool = login(channel, "Tool Box")
        tool.environment.UnitIsGroupLeader = function() return false end
        fixtures.slash(tool, "probe lfg")
        local text = table.concat(tool.messages, "\n")
        test.assertContains(text, "Party-leader event (PARTY_LEADER_CHANGED): registered.")
        test.assertContains(text, "Leader calls: UnitIsGroupLeader.")
        local registered = false
        local frame
        for _, frame in ipairs(tool.frames) do
            registered = registered or frame.registeredEvents.PARTY_LEADER_CHANGED == true
        end
        test.assertTrue(registered)

        -- A client with no leader call, and one the event isn't known to.
        local bare = fixtures.newEnvironment("Forever", { guild = guild(), playerName = "Tool Box" })
        bare.environment.UnitIsGroupLeader = nil
        bare.environment.UnitIsPartyLeader = function() return true end
        local client = test.newAddon("Adapters/ClientProfile.lua", "Adapters/WoW.lua").Compatibility.Create(bare.environment)
        test.assertEqual("UnitIsPartyLeader", table.concat(client:LeaderFacts().calls, ","))
        test.assertFalse(client:LeaderFacts().event)
        test.assertTrue(client:IsGroupLeader(), "UnitIsPartyLeader answers when UnitIsGroupLeader is missing")
        bare.environment.UnitIsPartyLeader = function() return false end
        test.assertFalse(client:IsGroupLeader())
        bare.environment.UnitIsPartyLeader = nil
        bare.environment.IsPartyLeader = function() return true end
        test.assertTrue(client:IsGroupLeader())
        test.assertEqual("IsPartyLeader", table.concat(client:LeaderFacts().calls, ","))
        bare.environment.IsPartyLeader = nil
        test.assertEqual(0, #client:LeaderFacts().calls)
        test.assertFalse(client:IsGroupLeader())
    end)

test.test("Forever a run's range and chosen dungeon go with the hand-off", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
    local catalog = toolAddon.DungeonCatalog.For("forever", nil)
    test.assertTrue(toolAddon.lfgListing:Update({ kind = "run", range = "all", text = "Gear runs", minLevel = 1,
        maxLevel = 60 }, "Bring bags"))
    test.assertTrue(toolAddon.lfgListing:ChooseRun(catalog:Get("strat")))
    fixtures.runTimers(tool, 60)
    fixtures.deliver(channel)
    addon.lfgBoard.listings, addon.lfgBoard.lister = {}, {}
    passLead(tool, hammer, { hammerMisses = true })
    fixtures.deliver(channel)

    test.assertTrue(addon.lfgListing:IsActive())
    local purpose = addon.lfgListing:Purpose()
    test.assertEqual("run", purpose.kind)
    test.assertEqual("all", purpose.range)
    test.assertEqual("Gear runs", purpose.text)
    test.assertEqual("strat", addon.lfgListing:RunChosen().id)
    test.assertTrue(addon.lfgListing:RunAnswered())
    test.assertEqual("Bring bags", addon.lfgListing:Note())
    fixtures.deliver(channel)
    local card = oneCard(zap, zapAddon, "Hammer Smith")
    test.assertEqual("strat", card.runChosen)
end)

test.test("Forever a lead hand-off is only heard whispered: under the guild's prefix it's ignored", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon = listedPair(channel)
    local fields = toolAddon.LfgLeadHandoff.Message(toolAddon.lfgListing:State())
    local message = toolAddon.LfgProtocol.Lead(fields)
    partyUpNamed(hammer, { "Tool Box", "Hammer Smith" }, "Hammer Smith")
    addon.lfgListing:End()
    addon.lfgBoard.listings, addon.lfgBoard.lister = {}, {}
    hearAs(hammer, addon, message, "Tool Box", "GUILD")
    test.assertFalse(addon.lfgListing:IsActive())
    hearAs(hammer, addon, message, "Tool Box", "WHISPER")
    test.assertTrue(addon.lfgListing:IsActive())
    test.assertEqual(message.pi, addon.lfgListing:PartyId())
end)

-- Stray asks, nudge replies and the contact claim (PRD #550, issue #557) -----------------------

-- `channel` delivers with `skipped` left out, then puts it back: a client
-- that hears nothing of what went out (the board it holds goes stale).
local function deliverWithout(channel, skipped)
    local kept = {}
    local index
    for index = 1, #channel.worlds do
        if channel.worlds[index] ~= skipped then
            table.insert(kept, channel.worlds[index])
        end
    end
    local all = channel.worlds
    channel.worlds = kept
    fixtures.deliver(channel)
    channel.worlds = all
end

test.test("Forever a stray ask to the old leader is answered moved, asked again of the new leader, and lands with them",
    function()
        local channel = fixtures.newChannel()
        local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
        test.assertTrue(zapAddon.agfWindow:Open("lfg"))
        local stale = zapAddon.lfgBoard:Listings(zap.time)[1]
        test.assertEqual("Tool Box", stale.leader)
        local invited
        hammer.environment.C_PartyInfo = { InviteUnit = function(name) invited = name end }

        passLead(tool, hammer)
        -- Zap hears none of it: its board still shows Tool leading.
        deliverWithout(channel, zap)
        deliverWithout(channel, zap)
        test.assertFalse(toolAddon.lfgListing:IsActive())
        test.assertEqual("Tool Box", zapAddon.lfgBoard:Listings(zap.time)[1].leader)

        -- Zap asks Tool, who no longer leads it.
        zapAddon.lfgPage.options.onAsk(stale, "dps")
        test.assertEqual("pending", zapAddon.lfgBoard:Request(stale.id, zap.time).state)
        local asked = {}
        local entry
        for _, entry in ipairs(queuedLfg(channel)) do
            table.insert(asked, entry.t .. ">" .. tostring(entry.to))
        end
        test.assertEqual("lfg-ask>Tool Box", table.concat(asked, ","))
        fixtures.deliver(channel)

        -- Tool answered "moved", naming Hammer, and Zap's ask went on to Hammer.
        local toast = addon.lfgButton.toasts[1]
        test.assertTrue(toast ~= nil and toast.shown, "the ask landed with the new leader")
        test.assertContains(toast.name.text, "Zap")
        local oldToast = toolAddon.lfgButton.toasts[1]
        test.assertTrue(oldToast == nil or not oldToast.shown, "the old leader holds no request")
        -- The Ask button stayed pending throughout, on the card Zap holds.
        test.assertEqual("pending", zapAddon.lfgBoard:Request(stale.id, zap.time).state)
        -- The new leader's answer reaches Zap's request.
        click(toast.invite)
        test.assertEqual("Zap Arcane", string.match(invited, "^[^%-]+"))
        fixtures.deliver(channel)
        test.assertEqual("accepted", zapAddon.lfgBoard:Request(stale.id, zap.time).state)
    end)

test.test("Forever a stray ask after the move window gets no answer, and the ask expires as today", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
    test.assertTrue(zapAddon.agfWindow:Open("lfg"))
    local stale = zapAddon.lfgBoard:Listings(zap.time)[1]
    passLead(tool, hammer)
    deliverWithout(channel, zap)
    deliverWithout(channel, zap)
    fixtures.runTimers(tool, toolAddon.LfgLeadHandoff.MOVED_SECONDS + 1)
    fixtures.deliver(channel)
    test.assertFalse(toolAddon.lfgListing:IsActive())
    zapAddon.lfgPage.options.onAsk(stale, "dps")
    fixtures.deliver(channel)
    local toast = addon.lfgButton.toasts[1]
    test.assertTrue(toast == nil or not toast.shown, "nothing was passed on")
    test.assertEqual("pending", zapAddon.lfgBoard:Request(stale.id, zap.time).state)
    fixtures.runTimers(zap, zapAddon.LfgBoard.REQUEST_SECONDS)
    test.assertEqual("expired", zapAddon.lfgBoard:Request(stale.id, zap.time + zapAddon.LfgBoard.REQUEST_SECONDS).state)
end)

test.test("Forever a v1.4.0 asker rejects the answer moved as bad fields, and its ask expires as today", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon, hammer, addon, zap, zapAddon = listedPair(channel)
    local protocol = toolAddon.LfgProtocol
    local moved = protocol.Answer(protocol.MOVED, "Hammer Smith")
    -- v1.4.1 understands it; v1.4.0's check was `ANSWERS[message.a] == true`, which this
    -- answer isn't one of, so it was bad fields there.
    test.assertTrue(protocol.IsValid(moved))
    test.assertEqual(nil, protocol.ANSWERS[moved.a], "moved isn't one of the answers v1.4.0 knows")
    test.assertEqual(true, protocol.ANSWERS.invited)
    test.assertFalse(protocol.IsValid(protocol.Answer(protocol.MOVED)), "moved names where the party went")
    test.assertFalse(protocol.IsValid(protocol.Answer("invited", "Hammer Smith")))
    -- Nothing answers its pending request, which expires after REQUEST_SECONDS.
    local board = toolAddon.LfgBoard.Create()
    board:Ask("tool", "dps", 100)
    test.assertFalse(board:OnAnswer("tool", moved.a))
    test.assertEqual("pending", board:Request("tool", 100 + toolAddon.LfgBoard.REQUEST_SECONDS - 1).state)
    test.assertEqual("expired", board:Request("tool", 100 + toolAddon.LfgBoard.REQUEST_SECONDS).state)
end)

test.test("Forever a nudge reply after the lead passed goes to the party's lister now, and still counts", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    local zap, zapAddon = login(channel, "Zap Arcane")
    partyUpNamed(tool, { "Tool Box", "Hammer Smith" }, "Tool Box")
    partyUpNamed(hammer, { "Tool Box", "Hammer Smith" }, "Tool Box")
    listOnBoard(toolAddon.lfgButton)
    toolAddon.lfgPage.draft.dungeon = toolAddon.DungeonCatalog.For("forever", nil):Get("strat")
    test.assertTrue(toolAddon.lfgPage:Save())
    fixtures.deliver(channel)
    local instance = toolAddon.lfgListing:Instance()
    local button = zapAddon.lfgButton
    test.assertTrue(button:DrawerOpen(), "Zap is nudged about Tool's group")

    -- The lead passes while the nudge is open: it stays, it's still the party.
    passLead(tool, hammer)
    fixtures.deliver(channel)
    fixtures.deliver(channel)
    test.assertEqual("Hammer Smith", zapAddon.lfgBoard:Listings(zap.time)[1].leader)
    test.assertTrue(button:DrawerOpen(), "the nudge stays through the handoff")
    test.assertEqual(instance, addon.lfgListing:Instance())
    channel.queue = {}
    button.nudgeIgnoreButton.scripts.OnClick(button.nudgeIgnoreButton)
    local reply
    local entry
    for _, entry in ipairs(queuedLfg(channel)) do
        if entry.t == "lfg-reply" then
            reply = entry
        end
    end
    test.assertEqual("Hammer Smith", reply and reply.to, "to the lister now, not the old leader")
    fixtures.deliver(channel)
    local hammerButton = addon.lfgButton
    hammerButton:OpenWhoMightJoin()
    test.assertContains(hammerButton.who.rows[1].name.text, "Zap")
    test.assertContains(hammerButton.who.rows[1].name.text, "Ignored")
    -- The same party isn't nudged about again under its new lister.
    fixtures.runTimers(zap, 60)
    fixtures.deliver(channel)
    test.assertFalse(button:DrawerOpen())
end)
