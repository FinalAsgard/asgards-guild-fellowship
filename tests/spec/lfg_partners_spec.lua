local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")
local fakeFrames = require("tests.fake_frames")

-- Partner guilds on the Guild LFG Board: a shared group goes over the
-- Greater Fellowship's public channel, and partners' groups show under
-- Partners. The partner state and the channel are stood in for here; the
-- handshake itself is greater_fellowship_spec's.

local function guild()
    return {
        name = "Knights of Camelot",
        realm = "Camelot",
        members = {
            { name = "Tool Box", class = "WARRIOR", level = 60, rank = 1, rankName = "Officer",
                online = true, zone = "Ironforge" },
            { name = "Hammer Smith", class = "PALADIN", level = 60, rank = 3, rankName = "Member",
                online = true, zone = "Ironforge" },
        },
    }
end

-- Tool, joined to the Greater Fellowship with `state` (PartnerLinks') as
-- its partners. What goes to the public channel lands in `world.greater`.
local function login(state)
    local channel = fixtures.newChannel()
    local world = fixtures.newEnvironment("Forever", { guild = guild(), playerName = "Tool Box" })
    world.playerLevel = 60
    world.grouped = false
    world.environment.IsInGroup = function() return world.grouped end
    fixtures.joinChannel(channel, world)
    local addon = fixtures.loadAddon(world)
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world)
    fakeFrames.install(world.environment)
    world.state = state
    addon.fellowship.greaterNetwork.Channel = function()
        return addon.Identity.greaterChannel
    end
    addon.fellowship.partners = function()
        return world.state
    end
    world.greater = {}
    addon.comm.BroadcastGreater = function(_, message)
        table.insert(world.greater, message)
        return true
    end
    addon.lfgButton:Refresh()
    return world, addon
end

local function connected()
    return { on = true, connected = 1, listed = { "Bifrost Wardens" }, incoming = {}, ignored = {},
        partners = { { name = "Bifrost Wardens", status = "connected", guilds = { "Bifrost Wardens", "Iron Reserve" } } } }
end

-- A partner's listing heard on the public channel, from `sender`.
local function hearGreater(world, addon, message, sender)
    local serializer = world.environment.LibStub.libs["AceSerializer-3.0"]
    local prefix = addon.Identity.greaterCommPrefix
    world.commHandlers[prefix](prefix, serializer:Serialize(message), "CHANNEL", sender)
end

local function partnerListing(addon, changes)
    local message = addon.LfgProtocol.Listing({ k = "questing", p = "Dun Morogh", s = 3, x = 5, aj = true,
        g = "Iron Reserve", mb = { { n = "Valindra", c = "MAGE", l = 60 }, { n = "Gorlak", c = "ROGUE", l = 60 },
            { n = "Bree", c = "PRIEST", l = 60 } } })
    local name, value
    for name, value in pairs(changes or {}) do
        message[name] = value
    end
    return message
end

test.test("Forever Start a group's Share with partners tick shares the group; unticked keeps it to the Fellowship",
    function()
    local world, addon = login(connected())
    local button = addon.lfgButton
    button:OpenDrawer()

    button.startButton.scripts.OnClick(button.startButton)
    local quick = button.quick
    test.assertTrue(quick.share.shown)
    test.assertTrue(quick.share:IsChecked(), "Share new groups with partners is on by default")
    test.assertEqual("Share with partners", quick.shareLabel.text)
    test.assertEqual("2 guilds", quick.shareCount.text)
    quick.questing.scripts.OnClick(quick.questing)

    test.assertTrue(addon.lfgListing:Shared())
    test.assertEqual(1, #world.greater)
    test.assertEqual("lfg-listing", world.greater[1].t)
    test.assertEqual("Knights of Camelot", world.greater[1].g)

    -- The board's editor: unticked, partners drop it.
    addon.agfWindow:Open("lfg")
    local page = addon.lfgPage
    page:StartEditing()
    test.assertTrue(page.shareBox.shown)
    test.assertTrue(page.shareBox:IsChecked())
    page.shareBox.scripts.OnClick(page.shareBox)
    test.assertTrue(page:Save())
    test.assertFalse(addon.lfgListing:Shared())
    test.assertEqual(2, #world.greater)
    test.assertEqual("lfg-end", world.greater[2].t)
    test.assertEqual("Knights of Camelot", world.greater[2].g)

    -- Ticked again: it's back; ended, partners hear that too.
    page:StartEditing()
    page.shareBox.scripts.OnClick(page.shareBox)
    test.assertTrue(page:Save())
    test.assertEqual("lfg-listing", world.greater[3].t)
    button:OpenDrawer()
    button.endListingButton.scripts.OnClick(button.endListingButton)
    test.assertEqual("lfg-end", world.greater[4].t)
end)

test.test("Forever with no connected partner there's no tick, and nothing reaches the public channel", function()
    local state = connected()
    state.connected = 0
    state.partners[1].status = "waiting"
    local world, addon = login(state)
    local button = addon.lfgButton
    button:OpenDrawer()

    button.startButton.scripts.OnClick(button.startButton)
    test.assertFalse(button.quick.share.shown)
    button.quick.questing.scripts.OnClick(button.quick.questing)
    test.assertTrue(addon.lfgListing:IsActive())
    test.assertEqual(0, #world.greater)
    addon.agfWindow:Open("lfg")
    addon.lfgPage:StartEditing()
    test.assertFalse(addon.lfgPage.shareBox.shown)
end)

test.test("Forever a full party drops off partners' boards and comes back when a slot opens", function()
    local world, addon = login(connected())
    local button = addon.lfgButton
    button:OpenDrawer()
    button.startButton.scripts.OnClick(button.startButton)
    button.quick.questing.scripts.OnClick(button.quick.questing)
    test.assertEqual(1, #world.greater)

    -- Unchanged on the guild's heartbeat: partners wait for the keep-alive.
    fixtures.runTimers(world, addon.LfgProtocol.HEARTBEAT_SECONDS)
    test.assertEqual(1, #world.greater)
    fixtures.runTimers(world, addon.LfgReach.PARTNER_KEEPALIVE_SECONDS)
    test.assertEqual(2, #world.greater)
    test.assertEqual("lfg-listing", world.greater[2].t)

    -- Say the party filled up.
    local fields = addon.lfgListing.Announcement
    addon.lfgListing.Announcement = function(self, members, accepts)
        local announced = fields(self, members, accepts)
        announced.s = announced.x
        announced.mb = {}
        local index
        for index = 1, announced.x do
            announced.mb[index] = { n = "Member" .. index }
        end
        return announced
    end
    fixtures.runTimers(world, addon.LfgProtocol.HEARTBEAT_SECONDS)
    test.assertEqual("lfg-end", world.greater[#world.greater].t)
    local count = #world.greater
    fixtures.runTimers(world, addon.LfgProtocol.HEARTBEAT_SECONDS)
    test.assertEqual(count, #world.greater, "full: nothing more")

    -- A slot opens: it's back at once.
    addon.lfgListing.Announcement = fields
    fixtures.runTimers(world, addon.LfgProtocol.HEARTBEAT_SECONDS)
    test.assertEqual("lfg-listing", world.greater[#world.greater].t)
end)

test.test("Forever a connected partner's open group shows under Partners, quietly; others are dropped", function()
    local world, addon = login(connected())
    local button = addon.lfgButton

    hearGreater(world, addon, partnerListing(addon), "Valindra-Camelot")
    local listing = addon.lfgBoard:Get("valindra-camelot", world.time)
    test.assertEqual("partner", listing.scope)
    test.assertEqual("Iron Reserve", listing.guild)
    -- It counts, but never glows or nudges.
    test.assertEqual(1, button.count.count)
    test.assertFalse(button:DrawerOpen())
    button:OpenDrawer()
    test.assertEqual("PARTNERS", button.drawer.groupsLabel.text)
    test.assertEqual("\194\183 Iron Reserve", button.drawer.cards[1].guild.label.text)

    -- The board: under a Partners heading, naming the guild.
    addon.agfWindow:Open("lfg")
    local page = addon.lfgPage
    test.assertEqual("PARTNERS", page.sectionLabels[1].text)
    test.assertEqual("\194\183 Iron Reserve", page.largeCards[1].guild.label.text)

    -- Dropped: full, from a guild we're not connected to, or a Playing
    -- party.
    hearGreater(world, addon, partnerListing(addon, { s = 5, mb = {
        { n = "A" }, { n = "B" }, { n = "C" }, { n = "D" }, { n = "E" } } }), "Full-Camelot")
    hearGreater(world, addon, partnerListing(addon, { g = "Strangers" }), "Stranger-Camelot")
    hearGreater(world, addon, { v = 1, t = "lfg-party", s = 2, g = "Iron Reserve",
        mb = { { n = "Gorlak" }, { n = "Bree" } } }, "Gorlak-Camelot")
    test.assertEqual(nil, addon.lfgBoard:Get("full-camelot", world.time))
    test.assertEqual(nil, addon.lfgBoard:Get("stranger-camelot", world.time))
    test.assertEqual(nil, addon.lfgBoard:Get("gorlak-camelot", world.time))

    -- Its end drops it.
    hearGreater(world, addon, { v = 1, t = "lfg-end", g = "Iron Reserve" }, "Valindra-Camelot")
    test.assertEqual(nil, addon.lfgBoard:Get("valindra-camelot", world.time))
end)

test.test("Forever Share new groups with partners shows in the LFG popup once the guild has a partner", function()
    local state = connected()
    state.partners = {}
    local world, addon = login(state)
    local window = addon.agfWindow
    window:Open("lfg")

    local function row()
        local rows = window.popup.bodies.lfg.rows
        local index
        for index = 1, #rows do
            if rows[index].row.id == "lfgSharePartners" then
                return rows[index].holder
            end
        end
    end
    window:ToggleSettingsPopup()
    test.assertFalse(row().shown)
    window:CloseSettingsPopup()

    world.state = connected()
    window:ToggleSettingsPopup()
    test.assertTrue(row().shown)
    local switch = window:Switches("lfgSharePartners")[1]
    switch.scripts.OnClick(switch)
    test.assertFalse(addon.settings:Get("lfgSharePartners"))
    test.assertEqual(false, world.database.lfgSharePartners)
end)

-- Start a group from the drawer: Questing here, shared.
local function listQuesting(addon)
    local button = addon.lfgButton
    button:OpenDrawer()
    button.startButton.scripts.OnClick(button.startButton)
    button.quick.questing.scripts.OnClick(button.quick.questing)
    button:OpenDrawer()
end

-- `message` whispered to the world under the board's prefix, from `sender`.
local function hearWhisper(world, addon, message, sender)
    local serializer = world.environment.LibStub.libs["AceSerializer-3.0"]
    local prefix = addon.Identity.lfgCommPrefix
    world.commHandlers[prefix](prefix, serializer:Serialize(message), "WHISPER", sender)
end

test.test("Forever the shared icon names the partner guilds; a click keeps the group to the Fellowship and back",
    function()
    local world, addon = login(connected())
    listQuesting(addon)
    local button = addon.lfgButton
    local icon = button.shareButton

    test.assertTrue(icon.shown)
    test.assertTrue(icon.selected)
    test.assertEqual("Shared with partners: Bifrost Wardens, Iron Reserve.\nClick to keep it to the Fellowship.",
        icon.hint)
    addon.agfWindow:Open("lfg")
    test.assertTrue(addon.lfgPage.shareButton.shown)
    test.assertEqual(icon.hint, addon.lfgPage.shareButton.hint)
    local sent = #world.greater

    -- Fellowship only: partners drop it, and the icon dims.
    icon.scripts.OnClick(icon)
    test.assertFalse(addon.lfgListing:Shared())
    test.assertEqual(sent + 1, #world.greater)
    test.assertEqual("lfg-end", world.greater[#world.greater].t)
    test.assertTrue(icon.shown)
    test.assertFalse(icon.selected)
    test.assertContains(icon.hint, "Fellowship only")
    test.assertFalse(addon.lfgPage.shareButton.selected)

    -- Shared again from the board: it's back on partners' boards.
    addon.lfgPage.shareButton.scripts.OnClick(addon.lfgPage.shareButton)
    test.assertTrue(addon.lfgListing:Shared())
    test.assertEqual("lfg-listing", world.greater[#world.greater].t)
    test.assertTrue(icon.selected)

    -- No connected partner: no icon.
    world.state.connected = 0
    world.state.partners[1].status = "waiting"
    addon.lfgButton:Refresh()
    button:OpenDrawer()
    test.assertFalse(icon.shown)
end)

test.test("Forever a partner's Ask to join reaches the leader of a shared group, its toast naming their guild",
    function()
    local world, addon = login(connected())
    listQuesting(addon)
    local button = addon.lfgButton

    hearWhisper(world, addon, addon.LfgProtocol.Ask(nil, 58, "MAGE", "Iron Reserve"), "Valindra-Camelot")
    local requests = addon.lfgButton.view.requests
    test.assertEqual(1, #requests)
    test.assertEqual("Iron Reserve", requests[1].guild)
    button:OpenDrawer()
    test.assertTrue(button.toasts[1].shown)
    test.assertEqual("Level 58, wants to join \194\183 Iron Reserve", button.toasts[1].details.text)

    -- Refused: a stranger guild, and a partner once it's Fellowship only.
    hearWhisper(world, addon, addon.LfgProtocol.Ask(nil, 58, "MAGE", "Strangers"), "Stranger-Camelot")
    test.assertEqual(1, #addon.lfgButton.view.requests)
    button.shareButton.scripts.OnClick(button.shareButton)
    hearWhisper(world, addon, addon.LfgProtocol.Ask(nil, 50, "ROGUE", "Iron Reserve"), "Gorlak-Camelot")
    test.assertEqual(1, #addon.lfgButton.view.requests)
end)

test.test("Forever asking a partner's group whispers our guild, and its leader's answer comes back", function()
    local world, addon = login(connected())
    hearGreater(world, addon, partnerListing(addon), "Valindra-Camelot")
    local listing = addon.lfgBoard:Get("valindra-camelot", world.time)

    addon.lfgPage = nil
    addon.agfWindow:Open("lfg")
    addon.lfgPage.options.onAsk(listing, nil)
    local whisper = world.sentMessages[#world.sentMessages]
    test.assertEqual("WHISPER", whisper.distribution)
    test.assertEqual("Valindra-Camelot", whisper.recipient)
    local _, ask = world.environment.LibStub.libs["AceSerializer-3.0"]:Deserialize(whisper.text)
    test.assertEqual("lfg-ask", ask.t)
    test.assertEqual("Knights of Camelot", ask.g)
    test.assertEqual("pending", addon.lfgBoard:Request("valindra-camelot", world.time).state)

    hearWhisper(world, addon, addon.LfgProtocol.Answer("invited"), "Valindra-Camelot")
    test.assertEqual("accepted", addon.lfgBoard:Request("valindra-camelot", world.time).state)
end)

test.test("Forever right-click a partner group to hide its guild, on this account; Show again brings it back",
    function()
    local world, addon = login(connected())
    hearGreater(world, addon, partnerListing(addon), "Valindra-Camelot")
    hearGreater(world, addon, partnerListing(addon, { g = "Bifrost Wardens" }), "Brightmane-Camelot")
    test.assertEqual(2, addon.lfgButton.count.count)

    -- The drawer: Whisper, and Hide groups from its guild.
    local button = addon.lfgButton
    button:OpenDrawer()
    local card = button.drawer.cards[1]
    card.scripts.OnMouseUp(card, "RightButton")
    local items = button.nameMenu.items
    test.assertEqual("Whisper", items[1].label)
    test.assertContains(items[2].label, "Hide groups from ")

    -- The board: the same menu on a partner's card; Hide drops that guild.
    addon.agfWindow:Open("lfg")
    local page = addon.lfgPage
    local large
    local index
    for index = 1, #page.largeCards do
        if page.largeCards[index].shown and page.largeCards[index].listing.guild == "Iron Reserve" then
            large = page.largeCards[index]
        end
    end
    large.scripts.OnMouseUp(large, "RightButton")
    items = page.namesMenu.items
    test.assertEqual("Whisper", items[1].label)
    test.assertEqual("Hide groups from Iron Reserve", items[2].label)
    items[2].onClick()
    test.assertEqual(nil, addon.lfgBoard:Get("valindra-camelot", world.time))
    test.assertTrue(addon.lfgBoard:Get("brightmane-camelot", world.time) ~= nil)
    test.assertEqual(1, addon.lfgButton.count.count)
    test.assertTrue(type(world.database.lfgHiddenGuilds["Iron Reserve"]) == "number")
    -- Heard again: still hidden.
    hearGreater(world, addon, partnerListing(addon), "Valindra-Camelot")
    test.assertEqual(nil, addon.lfgBoard:Get("valindra-camelot", world.time))

    -- The Greater Fellowship page lists it, with Show again.
    test.assertTrue(addon.agfWindow:Open("greater"))
    local greater = addon.fellowship.greaterPage
    greater:Refresh()
    local rows = greater:HiddenRows()
    test.assertEqual(1, #rows)
    test.assertEqual("Iron Reserve", rows[1].name.text)
    test.assertTrue(greater.hiddenHeading.shown)
    rows[1].show.scripts.OnClick(rows[1].show)
    test.assertEqual(0, #greater:HiddenRows())
    test.assertEqual(nil, world.database.lfgHiddenGuilds["Iron Reserve"])
    hearGreater(world, addon, partnerListing(addon), "Valindra-Camelot")
    test.assertTrue(addon.lfgBoard:Get("valindra-camelot", world.time) ~= nil)
end)

test.test("Forever a left click on a drawer card still opens the board", function()
    local world, addon = login(connected())
    local button = addon.lfgButton
    hearGreater(world, addon, partnerListing(addon), "Valindra-Camelot")
    button:OpenDrawer()
    local card = button.drawer.cards[1]
    card.scripts.OnMouseUp(card, "LeftButton")
    test.assertTrue(addon.agfWindow:IsOpen())
end)


-- The login hand-off --------------------------------------------------------------

local function decode(world, entry)
    local serializer = world.environment.LibStub.libs["AceSerializer-3.0"]
    local _, message = serializer:Deserialize(entry.text)
    return message
end

-- The messages of type `kind` Tool sent under the board's prefix (guild
-- messages go again under the sync prefix, for older add-ons), each with
-- how it went.
local function sentOf(world, kind)
    local found = {}
    local index
    for index = 1, #world.sentMessages do
        local message = decode(world, world.sentMessages[index])
        if type(message) == "table" and message.t == kind and world.sentMessages[index].prefix == "AGFLfg" then
            table.insert(found, { message = message, distribution = world.sentMessages[index].distribution,
                recipient = world.sentMessages[index].recipient })
        end
    end
    return found
end

local function hearGuild(world, addon, message, sender, distribution)
    local serializer = world.environment.LibStub.libs["AceSerializer-3.0"]
    local prefix = addon.Identity.lfgCommPrefix
    world.commHandlers[prefix](prefix, serializer:Serialize(message), distribution or "GUILD", sender)
end

test.test("Forever logging in asks the guild once for partner groups, only joined with a partner listed", function()
    local world, addon = login(connected())
    fixtures.runTimers(world, addon.LfgBoard.REFRESH_SECONDS)
    local asks = sentOf(world, "lfg-partners-ask")
    test.assertEqual(1, #asks)
    test.assertEqual("GUILD", asks[1].distribution)
    fixtures.runTimers(world, addon.LfgBoard.REFRESH_SECONDS * 4)
    test.assertEqual(1, #sentOf(world, "lfg-partners-ask"), "once per session")

    local state = connected()
    state.on = false
    local quiet = login(state)
    fixtures.runTimers(quiet, addon.LfgBoard.REFRESH_SECONDS)
    test.assertEqual(0, #sentOf(quiet, "lfg-partners-ask"), "the Join switch is off")
    state = connected()
    state.listed = {}
    quiet = login(state)
    fixtures.runTimers(quiet, addon.LfgBoard.REFRESH_SECONDS)
    test.assertEqual(0, #sentOf(quiet, "lfg-partners-ask"), "no partner listed")
end)

test.test("Forever holding partner groups, a request is answered after a random wait, by whisper", function()
    local world, addon = login(connected())
    hearGreater(world, addon, partnerListing(addon), "Valindra")

    hearGuild(world, addon, addon.LfgProtocol.PartnersAsk("q1"), "Hammer Smith")
    test.assertEqual(0, #sentOf(world, "lfg-partners"), "not before the wait")
    fixtures.runTimers(world, addon.LfgHandoff.WAIT_HIGH)

    local claims = sentOf(world, "lfg-partners-taken")
    test.assertEqual(1, #claims)
    test.assertEqual("q1", claims[1].message.q)
    local answers = sentOf(world, "lfg-partners")
    test.assertEqual(1, #answers)
    test.assertEqual("WHISPER", answers[1].distribution)
    test.assertEqual("Hammer Smith", answers[1].recipient)
    test.assertEqual(1, #answers[1].message.ls)
    test.assertEqual("Iron Reserve", answers[1].message.ls[1].m.g)
    test.assertEqual("Valindra", answers[1].message.ls[1].sd)

    -- With no partner groups held, a request is left to others.
    local empty, emptyAddon = login(connected())
    hearGuild(empty, emptyAddon, emptyAddon.LfgProtocol.PartnersAsk("q2"), "Hammer Smith")
    fixtures.runTimers(empty, addon.LfgHandoff.WAIT_HIGH)
    test.assertEqual(0, #sentOf(empty, "lfg-partners-taken"))
    test.assertEqual(0, #sentOf(empty, "lfg-partners"))
end)

test.test("Forever another add-on's answer to the same request keeps ours quiet", function()
    local world, addon = login(connected())
    hearGreater(world, addon, partnerListing(addon), "Valindra")

    hearGuild(world, addon, addon.LfgProtocol.PartnersAsk("q1"), "Hammer Smith")
    hearGuild(world, addon, addon.LfgProtocol.PartnersTaken("q1"), "Hammer Smith")
    fixtures.runTimers(world, addon.LfgHandoff.WAIT_HIGH)
    test.assertEqual(0, #sentOf(world, "lfg-partners-taken"))
    test.assertEqual(0, #sentOf(world, "lfg-partners"))
end)

test.test("Forever the handed-over partner groups show at once and still expire normally", function()
    local world, addon = login(connected())
    fixtures.runTimers(world, addon.LfgBoard.REFRESH_SECONDS)
    local request = sentOf(world, "lfg-partners-ask")[1].message.q
    local entries = {
        { m = partnerListing(addon), sd = "Valindra", ag = 600 },
        { m = partnerListing(addon, { g = "Strangers" }), sd = "Stranger", ag = 10 },
    }

    -- An answer to some other request is ignored.
    hearGuild(world, addon, addon.LfgProtocol.Partners("other", entries), "Hammer Smith", "WHISPER")
    test.assertEqual(0, #addon.lfgBoard:Listings(world.time))

    hearGuild(world, addon, addon.LfgProtocol.Partners(request, entries), "Hammer Smith", "WHISPER")
    local listings = addon.lfgBoard:Listings(world.time)
    test.assertEqual(1, #listings, "a guild that isn't a connected partner is dropped")
    test.assertEqual(addon.LfgReach.PARTNER, listings[1].scope)
    test.assertEqual("Iron Reserve", listings[1].guild)

    fixtures.runTimers(world, addon.LfgReach.PARTNER_STALE_SECONDS - 600)
    test.assertEqual(0, #addon.lfgBoard:Listings(world.time), "its freshness ran out where it left off")
end)
