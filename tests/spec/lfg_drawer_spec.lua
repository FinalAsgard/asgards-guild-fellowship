local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")
local fakeFrames = require("tests.fake_frames")

-- LfgDrawerModel ---------------------------------------------------------------------

local function newModel()
    return test.newAddon("Core/LfgProtocol.lua", "Core/LfgListing.lua", "Core/LfgReach.lua", "Core/LfgDrawerModel.lua").LfgDrawerModel
end

local function listing(id, listedAt)
    return { id = id, listedAt = listedAt or 1, kind = "dungeon", purpose = id }
end

local function groups(...)
    return { relevant = { ... }, alts = {}, other = {} }
end

test.test("lfg drawer model: the still-available check glows and flashes, for a solo lister too", function()
    local Model = newModel()
    local model = Model.Create()
    local check = { text = "Still available?" }
    local view = model:Update({ groups = groups(), availableCheck = check })
    test.assertEqual("gold", view.glow)
    test.assertTrue(view.flash)
    test.assertEqual(Model.AVAILABLE_CHECK, view.top.kind)
    view = model:Update({ groups = groups(), availableCheck = check, party = { solo = true, size = 1 } })
    test.assertEqual("gold", view.glow)
    test.assertEqual(Model.AVAILABLE_CHECK, view.top.kind)
end)

test.test("lfg drawer model: the count is the relevant groups, in a party too", function()
    local model = newModel().Create()

    test.assertEqual(0, model:Update({ groups = groups() }).count)
    test.assertEqual(2, model:Update({ groups = groups(listing("a"), listing("b")) }).count)
    test.assertEqual(2, model:Update({ groups = groups(listing("a"), listing("b")), party = { size = 2 } }).count)
end)

test.test("lfg drawer model: in a full party the count stays, muted", function()
    local model = newModel().Create()
    local two = groups(listing("a"), listing("b"))

    test.assertEqual(nil, model:Update({ groups = two }).countMuted)
    test.assertEqual(nil, model:Update({ groups = two, party = { size = 3, maxSize = 5 } }).countMuted)
    test.assertEqual(nil, model:Update({ groups = two, party = { size = 1, maxSize = 1, solo = true } }).countMuted)
    local view = model:Update({ groups = two, party = { size = 5, maxSize = 5 } })
    test.assertEqual(2, view.count)
    test.assertTrue(view.countMuted)
end)

test.test("lfg drawer model: linked, the groups sit under a Fellowship heading with their guild tags", function()
    local model = newModel().Create()
    local ours = listing("a")
    ours.guild = "Asgard"
    local theirs = listing("b")
    theirs.guild = "Asgard Hall"
    local tags = { ["Asgard"] = "AG", ["Asgard Hall"] = "Hall" }
    local tagOf = function(guild) return tags[guild] end

    local view = model:Update({ groups = groups(ours, theirs), headings = true, tagOf = tagOf })
    test.assertEqual(2, view.count)
    test.assertEqual(1, #view.sections)
    test.assertEqual("Fellowship", view.sections[1].label)
    test.assertEqual(2, #view.sections[1].cards)
    test.assertEqual("AG", view.cards[1].guildTag)
    test.assertEqual("Hall", view.cards[2].guildTag)

    -- A single guild: the same cards, no heading and no tags.
    view = model:Update({ groups = groups(ours, theirs), tagOf = tagOf })
    test.assertEqual(nil, view.sections[1].label)
    test.assertEqual(nil, view.cards[1].guildTag)
    -- No groups, no section.
    test.assertEqual(0, #model:Update({ groups = groups(), headings = true }).sections)
end)

test.test("lfg drawer model: a new relevant group glows gold and pulses once, until the drawer opens", function()
    local model = newModel().Create()
    model:Update({ groups = groups() })

    local view = model:Update({ groups = groups(listing("a")) })
    test.assertEqual("gold", view.glow)
    test.assertEqual(1, #view.fresh)

    -- Heard again: still glowing, no new pulse.
    view = model:Update({ groups = groups(listing("a")) })
    test.assertEqual("gold", view.glow)
    test.assertEqual(0, #view.fresh)

    -- Two more: one pulse each.
    view = model:Update({ groups = groups(listing("c"), listing("b"), listing("a")) })
    test.assertEqual(2, #view.fresh)

    model:Seen()
    view = model:Update({ groups = groups(listing("c"), listing("b"), listing("a")) })
    test.assertEqual(nil, view.glow)

    -- A leader listing again later is new again.
    view = model:Update({ groups = groups(listing("a", 50)) })
    test.assertEqual("gold", view.glow)
end)

test.test("lfg drawer model: no glow in a party, in combat, in an instance or in Do Not Disturb", function()
    local Model = newModel()
    local cases = {
        { party = { size = 2 } }, { combat = true }, { instance = true }, { dnd = true },
    }
    local index
    for index = 1, #cases do
        local model = Model.Create()
        local facts = cases[index]
        facts.groups = groups(listing("a"))
        local view = model:Update(facts)
        test.assertEqual(nil, view.glow)
        test.assertEqual(0, #view.fresh)
        test.assertEqual(1, view.count)
    end
end)

test.test("lfg drawer model: a group that appears in combat glows after; one in a party or DND never does", function()
    local Model = newModel()

    local model = Model.Create()
    model:Update({ groups = groups(listing("a")), combat = true })
    test.assertEqual("gold", model:Update({ groups = groups(listing("a")) }).glow)

    model = Model.Create()
    model:Update({ groups = groups(listing("a")), instance = true })
    test.assertEqual("gold", model:Update({ groups = groups(listing("a")) }).glow)

    model = Model.Create()
    model:Update({ groups = groups(listing("a")), party = { size = 3 } })
    test.assertEqual(nil, model:Update({ groups = groups(listing("a")) }).glow)

    model = Model.Create()
    model:Update({ groups = groups(listing("a")), dnd = true })
    test.assertEqual(nil, model:Update({ groups = groups(listing("a")) }).glow)
end)

test.test("lfg drawer model: a group gone from the board stops glowing; orange wins over gold", function()
    local model = newModel().Create()
    model:Update({ groups = groups(listing("a")) })

    test.assertEqual(nil, model:Update({ groups = groups() }).glow)
    test.assertEqual("orange", model:Update({ groups = groups(listing("b")), slotOpen = true }).glow)
    test.assertEqual("gold", model:Update({ groups = groups(listing("b")) }).glow)
end)

test.test("lfg drawer model: the slot is Start a group, else the party; each fitting group is a card", function()
    local Model = newModel()
    local model = Model.Create()

    local view = model:Update({ groups = groups(), player = { level = 21, zone = "Duskwood" } })
    test.assertEqual(Model.START, view.top.kind)
    test.assertEqual(21, view.top.player.level)
    test.assertEqual(0, #view.cards)

    local friendly = listing("new")
    friendly.members = { { name = "Thorgrim", role = "tank" }, { name = "Bobmage", role = "dps" } }
    view = model:Update({ groups = groups(friendly, listing("old")),
        isFriend = function(name) return name == "Bobmage" end,
        requestOf = function(id) return id == "old" and { state = "pending" } or nil end })
    test.assertEqual(Model.START, view.top.kind)
    test.assertEqual(2, #view.cards)
    test.assertEqual("new", view.cards[1].listing.id)
    -- The star's friends, and the player's own request to each group.
    test.assertEqual("Bobmage", table.concat(view.cards[1].friends, ","))
    test.assertEqual(0, #view.cards[2].friends)
    test.assertEqual("pending", view.cards[2].request.state)

    view = model:Update({ groups = groups(listing("new")), party = { kind = "dungeon", size = 3, maxSize = 5,
        label = "Stratholme", members = { { name = "Harry", role = "tank", you = true } } } })
    test.assertEqual(Model.PARTY, view.top.kind)
    test.assertEqual("Stratholme", view.top.party.label)
    -- The party's tiles, the player's marked.
    test.assertTrue(view.top.tiles[1].you)
    test.assertEqual("Harry", view.top.tiles[1].who)
    -- Groups for you still show under a party.
    test.assertEqual(1, #view.cards)
end)

test.test("lfg drawer model: a dungeon's tiles are its members' roles, then the roles it asks for", function()
    local Model = newModel()
    local function tiles(group)
        local shown = {}
        local index
        for index, tile in ipairs(Model.Tiles(group)) do
            shown[index] = tile.role .. (tile.filled and "+" or "-")
        end
        return table.concat(shown, ",")
    end

    -- A tank and two DPS in: the healer and a DPS are open.
    local dungeon = { kind = "dungeon", size = 3, maxSize = 5, members = { { name = "Thorgrim", role = "tank" },
        { name = "Bobmage", role = "dps" }, { name = "Gimlison", role = "dps" } } }
    test.assertEqual("tank+,dps+,dps+,healer-,dps-", tiles(dungeon))
    test.assertEqual("Bobmage", Model.Tiles(dungeon)[2].who)
    -- A posted slot asks for one role only.
    dungeon.size, dungeon.openRoles = 4, { "healer" }
    table.insert(dungeon.members, { name = "Kettlebrew", role = "dps" })
    test.assertEqual("tank+,dps+,dps+,dps+,healer-", tiles(dungeon))
    -- A member whose role isn't known takes a person tile.
    test.assertEqual("any+,tank-,healer-,dps-,dps-", tiles({ kind = "dungeon", size = 1, maxSize = 5,
        members = { { name = "Tool" } } }))
    -- Questing (and Other): a person tile a slot, the members first; a
    -- raid: one, filled when full.
    test.assertEqual("any+,any+,any-,any-,any-", tiles({ kind = "questing", size = 2, maxSize = 5 }))
    test.assertEqual("any-", tiles({ kind = "raid", size = 12, maxSize = 40 }))
    test.assertEqual("any+", tiles({ kind = "raid", size = 40, maxSize = 40 }))
    -- An unlisted party whose members fit a dungeon's roles shows them.
    local playing = { kind = "other", tileKind = "dungeon", size = 2, maxSize = 5,
        members = { { role = "dps" }, { role = "healer" } } }
    test.assertEqual("dps+,healer+,tank-,dps-,dps-", tiles(playing))
    test.assertTrue(Model.FitsRoleRow(playing.members))
    test.assertFalse(Model.FitsRoleRow({ { role = "tank" }, { role = "tank" } }))
    test.assertFalse(Model.FitsRoleRow({ { role = "dps" }, {} }))
end)

test.test("lfg drawer model: a solo listing is the drawer's top, and still lets groups glow and pulse", function()
    local Model = newModel()
    local model = Model.Create()
    local solo = { solo = true, own = true, size = 1, maxSize = 5, kind = "dungeon", label = "Stratholme" }

    local view = model:Update({ groups = groups(), party = solo })
    test.assertEqual(Model.PARTY, view.top.kind)
    test.assertTrue(view.top.party.solo)
    test.assertEqual("Stratholme", view.top.party.label)

    view = model:Update({ groups = groups(listing("a")), party = solo })
    test.assertEqual("gold", view.glow)
    test.assertEqual(1, #view.fresh)
    -- The drawer still shows the listing, not the newest group.
    test.assertEqual(Model.PARTY, view.top.kind)
    -- Combat still holds a solo lister's pulses back.
    view = model:Update({ groups = groups(listing("b"), listing("a")), party = solo, combat = true })
    test.assertEqual(0, #view.fresh)
    view = model:Update({ groups = groups(listing("b"), listing("a")), party = solo })
    test.assertEqual(1, #view.fresh)
end)

-- The button and its drawer ----------------------------------------------------------

-- A tooltip that records what it shows.
local function recordingTooltip()
    local tooltip = { shown = false }
    function tooltip.SetOwner(self, owner) self.owner = owner end
    function tooltip.SetText(self, text) self.text = text end
    function tooltip.Show(self) self.shown = true end
    function tooltip.Hide(self) self.shown = false end
    return tooltip
end

local function newButton()
    local addon = test.newAddon("Adapters/Theme.lua", "Adapters/Widgets.lua", "Adapters/LfgButton.lua",
        "Core/LfgProtocol.lua", "Core/LfgListing.lua", "Core/LfgReach.lua", "Core/LfgDrawerModel.lua", "Core/LfgQuickStart.lua",
        "Core/LfgFillCandidates.lua", "Core/LfgUpFor.lua", "Core/LfgWhoMightJoin.lua",
        "Core/LfgBoard.lua")
    local environment = fakeFrames.install({})
    environment.GameTooltip = recordingTooltip()
    local state = { opened = 0, seen = 0, editors = {}, listed = {}, roles = {} }
    local button = addon.LfgButton.Create({ environment = environment }, {
        frameName = "AgfTestLfgButton",
        shown = function() return true end,
        onOpenBoard = function() state.opened = state.opened + 1 end,
        onHide = function() end,
        onDrawerOpened = function() state.seen = state.seen + 1 end,
        onOpenEditor = function(kind) table.insert(state.editors, tostring(kind)) end,
        onEndListing = function() state.ended = (state.ended or 0) + 1 end,
        whoMightJoin = function() return state.whoView end,
        onWhoWhisper = function(row)
            state.whispered = row.name
            row.asked = true
        end,
        onStillLooking = function() state.still = (state.still or 0) + 1 end,
        quickStart = function()
            return state.choices or { level = 21, questing = { zone = "Duskwood", minLevel = 20, maxLevel = 30 },
                dungeons = { { id = "dm", name = "The Deadmines", minLevel = 17, maxLevel = 26 },
                    { id = "wc", name = "Wailing Caverns", minLevel = 17, maxLevel = 24 } } }
        end,
        onQuickList = function(purpose)
            table.insert(state.listed, purpose)
            return state.listFails == nil, state.listFails
        end,
        canSetRole = function(member) return member.isPlayer == true end,
        roleChoices = function()
            return { { role = "tank", current = true }, { role = "healer", current = false },
                { role = "dps", current = false } }
        end,
        onSetRole = function(member, role) table.insert(state.roles, member.name .. "=" .. role) end,
        dungeonIcon = function() return nil end,
    })
    button:Refresh()
    return button, state, addon
end

local STRAT = {
    id = "tool", kind = "dungeon", purpose = "Stratholme", leader = "Tool", size = 1, maxSize = 5,
    openRoles = { "healer", "dps" }, minLevel = 58, maxLevel = 60,
    members = { { name = "Tool", role = "tank" } },
}

-- A view with the player alone and `cards` (each { listing, tiles?,
-- friends?, request? }).
local function startView(cards, count)
    return { count = count or #(cards or {}), fresh = {}, top = { kind = "start", player = { level = 21,
        zone = "Duskwood" } }, cards = cards or {} }
end

-- `party` (LfgDrawerModel's) on top, with its tiles.
local function partyView(addon, party)
    return { count = 0, fresh = {}, top = { kind = "party", party = party,
        tiles = addon.LfgDrawerModel.Tiles(party) }, cards = {} }
end

-- What tile slots show: "tank+" for a filled tank, "dps-" for an open DPS.
local function tileText(slots)
    local shown = {}
    local index
    for index = 1, #slots do
        if slots[index].shown and slots[index].data ~= nil then
            table.insert(shown, slots[index].data.role .. (slots[index].data.filled and "+" or "-"))
        end
    end
    return table.concat(shown, ",")
end

test.test("lfg button: shows the count and a strong glow, pulsing for each new group", function()
    local button = newButton()
    local pulses = 0
    button.glow.Pulse = function() pulses = pulses + 1 end

    local view = startView({}, 2)
    view.glow, view.fresh = "gold", { STRAT, STRAT }
    button:Update(view)

    test.assertEqual(2, button.count.count)
    test.assertTrue(button.count.shown)
    test.assertFalse(button.count.muted)
    test.assertEqual("gold", button.glow.color)
    test.assertEqual(2, pulses)
    -- In a full party, the count goes gray.
    view.countMuted = true
    button:Update(view)
    test.assertTrue(button.count.muted)
    test.assertEqual(2, button.count.count)
    -- About 3x today's glow: three layers.
    test.assertEqual(3, #button.glow.layers)
    test.assertTrue(button.glow.layers[3].texture.shown)
    button:Update(startView({}, 0))
    test.assertFalse(button.count.shown)
    test.assertEqual(nil, button.glow.color)
end)

test.test("lfg button: left-click slides the drawer out and back; its X closes only the drawer", function()
    local button, state = newButton()
    button:Update(startView())

    button.button.scripts.OnClick(button.button, "LeftButton")
    test.assertTrue(button:DrawerOpen())
    test.assertTrue(button.drawer.shown)
    test.assertEqual(1, state.seen)
    button.button.scripts.OnClick(button.button, "LeftButton")
    test.assertFalse(button.drawer.shown)

    button:OpenDrawer()
    button.drawerClose.scripts.OnClick(button.drawerClose)
    test.assertFalse(button.drawer.shown)
    test.assertTrue(button:IsShowing())
    test.assertEqual(0, state.opened)
end)

test.test("lfg button: a click in the drawer that isn't a button opens the board; Start a group doesn't", function()
    local button, state = newButton()
    button:Update(startView())
    button:OpenDrawer()

    button.drawer.scripts.OnMouseUp(button.drawer, "LeftButton")
    test.assertEqual(1, state.opened)

    -- Start a group opens the quick start, never the board.
    button.startButton.scripts.OnClick(button.startButton)
    test.assertTrue(button:QuickStartOpen())
    test.assertTrue(button.quick.shown)
    test.assertEqual(1, state.opened)
    test.assertEqual(0, #state.editors)
end)

test.test("lfg button: alone, the slot offers Start a group over the groups for you", function()
    local button = newButton()
    button:OpenDrawer()
    local drawer = button.drawer

    button:Update(startView())
    test.assertEqual("GUILD LFG", drawer.heading.text)
    test.assertEqual("You're not in a party", drawer.party.text)
    test.assertEqual("Level 21 \194\183 Duskwood", drawer.partyDetails.text)
    test.assertTrue(button.startButton.shown)
    test.assertFalse(button.editListingButton.shown)
    test.assertFalse(button.whoButton.shown)
    test.assertFalse(button.listPartyButton.shown)
    test.assertEqual("GROUPS FOR YOU", drawer.groupsLabel.text)
    test.assertTrue(drawer.empty.shown)
    test.assertEqual("No groups for you right now", drawer.empty.text)
    test.assertEqual("", drawer.forYou.text)
end)

test.test("lfg button: a group card shows what it is, its leader, size and range, its tiles and the friends' star",
    function()
        local button, _, addon = newButton()
        button:OpenDrawer()
        local drawer = button.drawer
        local tooltip = button.environment.GameTooltip

        local questing = { id = "elrondia", kind = "questing", purpose = "Duskwood", leader = "Elrondia", size = 2,
            maxSize = 5, minLevel = 20, maxLevel = 30, acceptsAsk = true }
        button:Update(startView({
            { listing = STRAT, tiles = addon.LfgDrawerModel.Tiles(STRAT), friends = { "Tool" } },
            { listing = questing, tiles = addon.LfgDrawerModel.Tiles(questing), friends = {} },
        }))
        test.assertEqual("2 for you", drawer.forYou.text)
        test.assertFalse(drawer.empty.shown)
        local card = drawer.cards[1]
        test.assertTrue(card.shown)
        test.assertEqual("Stratholme", card.name.text)
        test.assertEqual("Tool \194\183 1/5 \194\183 58\226\128\14760", card.sub.text)
        test.assertEqual(addon.Theme.TEXTURES.dungeon, card.iconTexture)
        test.assertEqual("tank+,healer-,dps-,dps-,dps-", tileText(card.tileSlots))
        -- This leader takes no asks: Whisper instead.
        test.assertEqual("Whisper", card.ask.label.text)
        -- The star: hovering it names the friends in the group.
        test.assertTrue(card.star.shown)
        card.star.scripts.OnEnter(card.star)
        test.assertEqual("Friends here: Tool", tooltip.text)
        -- Hovering a filled role names who's in it; an open one, nobody.
        local tank = card.tileSlots[1].tiles.tank
        tank.scripts.OnEnter(tank)
        test.assertEqual("Tool \194\183 Tank", tooltip.text)
        tooltip.text = nil
        local healer = card.tileSlots[2].tiles.healer
        healer.scripts.OnEnter(healer)
        test.assertEqual(nil, tooltip.text)

        local second = drawer.cards[2]
        test.assertEqual("Questing in Duskwood", second.name.text)
        test.assertEqual(addon.Theme.TEXTURES.tree, second.iconTexture)
        test.assertEqual("any+,any+,any-,any-,any-", tileText(second.tileSlots))
        test.assertFalse(second.star.shown)
        test.assertEqual("Ask to join", second.ask.label.text)
        -- Two cards: one and a peek of the next, faded at the bottom.
        test.assertTrue(drawer.fade.shown)
        test.assertEqual(addon.LfgButton.LIST_HEIGHT, drawer.groupsArea.height)

        -- One card: all of it, no fade.
        button:Update(startView({ { listing = questing, tiles = addon.LfgDrawerModel.Tiles(questing) } }))
        test.assertFalse(drawer.fade.shown)
        test.assertEqual(addon.LfgButton.CARD_HEIGHT, drawer.groupsArea.height)
        test.assertFalse(drawer.cards[2].shown)
    end)

test.test("lfg button: linked guilds' groups sit under Fellowship, each with its leader's guild tag", function()
    local button, _, addon = newButton()
    button:OpenDrawer()
    local drawer = button.drawer
    local card = { listing = STRAT, tiles = addon.LfgDrawerModel.Tiles(STRAT), guildTag = "Hall" }
    local view = startView({ card })
    view.sections = { { scope = "fellowship", label = "Fellowship", cards = { card } } }

    button:Update(view)
    test.assertEqual("FELLOWSHIP", drawer.groupsLabel.text)
    test.assertTrue(drawer.cards[1].guild.shown)
    test.assertEqual("Hall", drawer.cards[1].guild.label.text)

    -- A single guild: Groups for you, no tag.
    card.guildTag = nil
    view.sections[1].label = nil
    button:Update(view)
    test.assertEqual("GROUPS FOR YOU", drawer.groupsLabel.text)
    test.assertFalse(drawer.cards[1].guild.shown)
end)

test.test("lfg button: your listed party shows its tiles, yours glowing, and Edit, Who might join, Ask in guild and" ..
    " Stop looking", function()
    local button, state, addon = newButton()
    button.options.onAskInGuild = function(line) state.asked = line end
    button:OpenDrawer()
    local drawer = button.drawer
    local party = { kind = "dungeon", label = "The Deadmines", size = 3, maxSize = 5, minLevel = 17, maxLevel = 26,
        openRoles = { "healer", "dps" }, own = true, listed = true, guildLine = "LF healer and DPS",
        members = { { name = "Harrydor", role = "tank", you = true, isPlayer = true },
            { name = "Bobmage", role = "dps" }, { name = "Gimlison", role = "dps" } } }

    button:Update(partyView(addon, party))
    test.assertEqual("YOUR PARTY", drawer.heading.text)
    test.assertEqual("The Deadmines", drawer.party.text)
    test.assertEqual("17\226\128\14726 \194\183 3/5 \194\183 Open to guild", drawer.partyDetails.text)
    test.assertEqual("tank+,dps+,dps+,healer-,dps-", tileText(drawer.slot.tileSlots))
    test.assertEqual("white", drawer.slot.tileSlots[1].glow.color)
    test.assertEqual(nil, drawer.slot.tileSlots[2].glow.color)
    -- Yours has a white outline too; the others none.
    test.assertEqual("white", drawer.slot.tileSlots[1].tiles.tank.borderColor)
    test.assertEqual(nil, rawget(drawer.slot.tileSlots[2].tiles.dps, "borderColor"))
    test.assertFalse(button.startButton.shown)
    test.assertFalse(button.listPartyButton.shown)
    test.assertEqual("Edit on the LFG Board", button.editListingButton.hint)
    -- Who might join is an icon, named on hover.
    test.assertEqual("Who might join", button.whoButton.hint)
    -- It looks like a button to press: raised and edged, lighter on hover.
    test.assertEqual("raised", button.whoButton.fillColor)
    test.assertEqual("border", button.whoButton.borderColor)
    button.whoButton.scripts.OnEnter(button.whoButton)
    test.assertEqual("hover", button.whoButton.fillColor)
    button.whoButton.scripts.OnLeave(button.whoButton)
    test.assertEqual("raised", button.whoButton.fillColor)
    test.assertEqual("Ask in guild", button.askGuildButton.label.text)
    test.assertEqual("Stop looking", button.endListingButton.label.text)
    test.assertEqual("Your party stays together but shows as Playing.", button.endListingButton.hint)

    button.whoButton.scripts.OnClick(button.whoButton)
    test.assertTrue(button:WhoMightJoinOpen())
    test.assertTrue(button.who.shown)
    button.askGuildButton.scripts.OnClick(button.askGuildButton)
    test.assertEqual("LF healer and DPS", state.asked)
    button:OpenDrawer()
    button.editListingButton.scripts.OnClick(button.editListingButton)
    test.assertEqual("nil", table.concat(state.editors, ","))
    test.assertFalse(button:DrawerOpen())
    button:OpenDrawer()
    button.endListingButton.scripts.OnClick(button.endListingButton)
    test.assertEqual(1, state.ended)
end)

test.test("lfg button: a click on your role opens the roles you can take; others' roles aren't yours to change",
    function()
        local button, state, addon = newButton()
        button:OpenDrawer()
        local party = { kind = "dungeon", label = "The Deadmines", size = 2, maxSize = 5, own = true, listed = true,
            members = { { name = "Harrydor", role = "tank", you = true, isPlayer = true },
                { name = "Bobmage", role = "dps" } } }
        button:Update(partyView(addon, party))
        local slots = button.drawer.slot.tileSlots

        local tank = slots[1].tiles.tank
        tank.scripts.OnMouseUp(tank)
        local menu = button.roleMenu
        test.assertTrue(menu:IsOpen())
        test.assertEqual("Harrydor (you)", menu.titleText)
        test.assertEqual("Tank (current)", menu.items[1].label)
        test.assertTrue(menu.items[1].disabled)
        test.assertEqual("Healer", menu.items[2].label)
        menu.items[2].onClick()
        test.assertEqual("Harrydor=healer", table.concat(state.roles, ","))
        menu:Close()

        -- "Your role: Tank" over the tiles opens the same menu.
        test.assertTrue(button.myRoleButton.shown)
        test.assertEqual("Your role: |cffffffffTank|r", button.myRoleButton.label.text)
        test.assertEqual("Change your role", button.myRoleButton.hint)
        button.myRoleButton.scripts.OnClick(button.myRoleButton)
        test.assertTrue(menu:IsOpen())
        test.assertEqual("Harrydor (you)", menu.titleText)
        menu:Close()

        -- Bobmage's role isn't the player's to change here.
        local dps = slots[2].tiles.dps
        dps.scripts.OnMouseUp(dps)
        test.assertFalse(menu:IsOpen())
        -- Nor is an open slot anyone's.
        local open = slots[3].tiles.healer
        open.scripts.OnMouseUp(open)
        test.assertFalse(menu:IsOpen())

        -- Not in a party, or no role tile of the player's: no line.
        button:Update(startView())
        test.assertFalse(button.myRoleButton.shown)
        button:Update(partyView(addon, { kind = "questing", label = "Questing in Duskwood", size = 2, maxSize = 5,
            own = true, listed = true, members = { { name = "Harrydor", you = true, isPlayer = true },
                { name = "Bobmage" } } }))
        test.assertFalse(button.myRoleButton.shown)
    end)

test.test("lfg button: a party not on the board offers List your party, which opens the quick start", function()
    local button, _, addon = newButton()
    button:OpenDrawer()
    local drawer = button.drawer
    button:Update(partyView(addon, { kind = "other", tileKind = "dungeon", size = 2, maxSize = 5, canList = true,
        members = { { name = "Harrydor", role = "tank", you = true }, { name = "Bobmage", role = "dps" } } }))

    test.assertEqual("Playing", drawer.party.text)
    test.assertEqual("2/5 \194\183 not on the board", drawer.partyDetails.text)
    test.assertEqual("tank+,dps+,healer-,dps-,dps-", tileText(drawer.slot.tileSlots))
    test.assertTrue(button.listPartyButton.shown)
    test.assertEqual("List your party", button.listPartyButton.label.text)
    test.assertFalse(button.whoButton.shown)
    test.assertFalse(button.editListingButton.shown)
    button.listPartyButton.scripts.OnClick(button.listPartyButton)
    test.assertTrue(button:QuickStartOpen())

    -- Someone else's party, listed by them: nothing to do here.
    button:Update(partyView(addon, { kind = "questing", label = "Questing in Duskwood", size = 2, maxSize = 5,
        listed = true }))
    test.assertFalse(button.listPartyButton.shown)
    test.assertFalse(button.whoButton.shown)
    test.assertFalse(button.editListingButton.shown)
    test.assertEqual("any+,any+,any-,any-,any-", tileText(drawer.slot.tileSlots))
    -- A raid: one tile.
    button:Update(partyView(addon, { kind = "raid", label = "Raid", size = 12, maxSize = 40, listed = true }))
    test.assertEqual("any-", tileText(drawer.slot.tileSlots))
end)

test.test("lfg button: the quick start lists Questing here, or a dungeon that fits; Other opens the board", function()
    local button, state = newButton()
    button:Update(startView())
    button:OpenDrawer()
    button.startButton.scripts.OnClick(button.startButton)
    local quick = button.quick

    test.assertEqual("START A GROUP", quick.heading.text)
    test.assertEqual("What's it for?", quick.title.text)
    test.assertEqual("Lists now: Duskwood \194\183 20\226\128\14730", quick.questing.detail.text)
    test.assertEqual("One that fits level 21", quick.dungeon.detail.text)
    test.assertEqual("Raid or anything else: opens the LFG Board", quick.other.detail.text)

    -- Questing lists here at once, in the zone's range.
    quick.questing.scripts.OnClick(quick.questing)
    test.assertEqual("questing", state.listed[1].kind)
    test.assertEqual("Duskwood", state.listed[1].zone)
    test.assertEqual(20, state.listed[1].game.minLevel)
    test.assertFalse(button:QuickStartOpen())

    -- A listing that fails says why and stays open.
    state.listFails = "only your party's leader can list it"
    button.startButton.scripts.OnClick(button.startButton)
    quick.questing.scripts.OnClick(quick.questing)
    test.assertTrue(button:QuickStartOpen())
    test.assertEqual("Can't list: only your party's leader can list it.", quick.error.text)
    state.listFails = nil

    -- Dungeon: the ones that fit, and Other… for the board's search.
    quick.dungeon.scripts.OnClick(quick.dungeon)
    test.assertEqual("DUNGEON", quick.heading.text)
    test.assertEqual("Which dungeon?", quick.title.text)
    test.assertEqual("FITS LEVEL 21", quick.fits.text)
    test.assertTrue(quick.rows[1].shown)
    test.assertEqual("The Deadmines", quick.rows[1].name.text)
    test.assertEqual("17\226\128\14726", quick.rows[1].range.text)
    test.assertTrue(quick.rows[2].shown)
    test.assertFalse(quick.rows[3].shown)
    test.assertFalse(quick.questing.shown)
    -- Other… says what it does on hover, not on the button.
    test.assertEqual("Other\226\128\166", quick.otherDungeon.label.text)
    test.assertEqual("Search all dungeons on the LFG Board", quick.otherDungeon.hint)
    quick.rows[2].scripts.OnClick(quick.rows[2])
    test.assertEqual("Wailing Caverns", state.listed[3].dungeon.name)
    test.assertFalse(button:QuickStartOpen())

    button.startButton.scripts.OnClick(button.startButton)
    quick.dungeon.scripts.OnClick(quick.dungeon)
    quick.back.scripts.OnClick(quick.back)
    test.assertTrue(quick.questing.shown)
    quick.dungeon.scripts.OnClick(quick.dungeon)
    quick.otherDungeon.scripts.OnClick(quick.otherDungeon)
    test.assertEqual("dungeon", state.editors[1])
    test.assertFalse(button:QuickStartOpen())
    test.assertFalse(button:DrawerOpen())

    -- Other (and raids) open the board's editor.
    button:OpenDrawer()
    button.startButton.scripts.OnClick(button.startButton)
    quick.other.scripts.OnClick(quick.other)
    test.assertEqual("dungeon,other", table.concat(state.editors, ","))

    -- Where the zone isn't known, Questing says why.
    state.choices = { level = 21, reason = "your zone isn't known yet", dungeons = {} }
    button:OpenDrawer()
    button.startButton.scripts.OnClick(button.startButton)
    test.assertEqual("Can't list: your zone isn't known yet", quick.questing.detail.text)

    -- Moved while it's open: the next redraw shows the new zone; a click
    -- before then shows it first, and the next lists it.
    state.choices = nil
    button.startButton.scripts.OnClick(button.startButton)
    state.choices = { level = 21, questing = { zone = "Westfall", minLevel = 10, maxLevel = 20 }, dungeons = {} }
    button:Update(startView())
    test.assertEqual("Lists now: Westfall \194\183 10\226\128\14720", quick.questing.detail.text)
    state.choices = { level = 21, questing = { zone = "Redridge Mountains", minLevel = 15, maxLevel = 25 },
        dungeons = {} }
    local listed = #state.listed
    quick.questing.scripts.OnClick(quick.questing)
    test.assertEqual(listed, #state.listed)
    test.assertContains(quick.questing.detail.text, "Redridge Mountains")
    quick.questing.scripts.OnClick(quick.questing)
    test.assertEqual("Redridge Mountains", state.listed[listed + 1].zone)
end)

test.test("lfg button: an unlisted raid's List your party opens the board's raid editor", function()
    local button, state, addon = newButton()
    button:OpenDrawer()
    button:Update(partyView(addon, { kind = "raid", size = 8, maxSize = 40, canList = true }))
    test.assertTrue(button.listPartyButton.shown)
    button.listPartyButton.scripts.OnClick(button.listPartyButton)
    test.assertEqual("raid", state.editors[1])
    test.assertFalse(button:QuickStartOpen())
    test.assertFalse(button:DrawerOpen())
end)

test.test("lfg button: Who might join lists its sections, greys guildmates in a group, and marks the add-on," ..
    " friends, replies and who was asked", function()
    local button, state = newButton()
    button.options.classColor = function() return nil end
    state.whoView = { kind = "questing", title = "Questing in Duskwood", details = "20\226\128\14730 \194\183 1/5",
        sections = {
            { id = "zone", title = "In Duskwood", rows = {
                { key = "a", kind = "online", name = "Legolash", level = 22, className = "Hunter", hasAddon = true,
                    starred = true },
                { key = "b", kind = "online", name = "Arwenna", level = 24, className = "Druid", reply = "busy",
                    asked = true },
                { key = "c", kind = "online", name = "Merrybuck", level = 23, className = "Rogue", inGroup = true },
            } },
            { id = "city", title = "In a city, level 20\226\128\14730", rows = {
                { key = "d", kind = "online", name = "Elrondia", level = 26, className = "Priest",
                    zone = "Stormwind City", reply = "ignored" },
            } },
        } }
    button:Update(startView())
    button:OpenDrawer()
    button:OpenWhoMightJoin()
    local who = button.who

    test.assertEqual("WHO MIGHT JOIN", who.heading.text)
    test.assertEqual("Questing in Duskwood", who.title.text)
    test.assertEqual("IN DUSKWOOD (3)", who.labels[1].text)
    test.assertEqual("IN A CITY, LEVEL 20\226\128\14730 (1)", who.labels[2].text)
    -- The add-on's tree and a friend's star by the name.
    test.assertContains(who.rows[1].name.text, "Legolash")
    test.assertContains(who.rows[1].name.text, "Tree")
    test.assertContains(who.rows[1].name.text, "*")
    test.assertEqual("22 \194\183 Hunter", who.rows[1].sub.text)
    test.assertEqual("Whisper", who.rows[1].whisper.label.text)
    -- Busy (never "Snoozed") and asked already.
    test.assertContains(who.rows[2].name.text, "Busy")
    test.assertEqual("Asked", who.rows[2].whisper.label.text)
    test.assertFalse(who.rows[2].whisper.active)
    -- In a group: greyed.
    test.assertEqual(0.5, who.rows[3].alpha)
    test.assertContains(who.rows[3].sub.text, "In a group")
    test.assertEqual(1, who.rows[1].alpha)
    -- A city row says which, and an Ignored tag.
    test.assertContains(who.rows[4].sub.text, "Stormwind City")
    test.assertContains(who.rows[4].name.text, "Ignored")
    -- Each guildmate is a small card with a soft shadow.
    test.assertEqual("surface", who.rows[1].fillColor)
    test.assertEqual(2, #who.rows[1].shadowShapes)
    -- The city section's rows too.
    test.assertContains(who.rows[4].sub.text, "Stormwind City")
    test.assertEqual("surface", who.rows[4].fillColor)
    test.assertEqual(2, #who.rows[4].shadowShapes)
    -- A one-line legend.
    test.assertContains(who.legend.text, "add-on")
    test.assertContains(who.legend.text, "in a group")
    test.assertFalse(string.find(who.legend.text, "\n", 1, true) ~= nil)

    -- Whisper asks, and the row turns to Asked.
    who.rows[1].whisper.scripts.OnClick(who.rows[1].whisper)
    test.assertEqual("Legolash", state.whispered)
    test.assertEqual("Asked", who.rows[1].whisper.label.text)

    -- Other groups: no sections, and why.
    -- A dungeon's alt row: the player's alias on top in plain text, then
    -- the alt's level and name in class color; nothing about who they're
    -- on.
    button.options.classColor = function(class) return class == "MAGE" and "ff3fc7eb" or nil end
    state.whoView = { kind = "dungeon", title = "Stratholme", details = "58\226\128\14760 \194\183 2/5",
        sections = {
            { id = "online", title = "Online now", rows = {
                { key = "f", kind = "online", name = "Hammerhand", class = "MAGE", level = 59,
                    className = "Mage", label = "Hammer", roles = { "dps" } },
            } },
            { id = "alt", title = "Online on an alt", rows = {
                { key = "e", kind = "alt", name = "Zapsworthalt", class = "MAGE", level = 58,
                    className = "Mage", label = "Zap", onlineName = "Zapmain", hasAddon = true },
            } },
        } }
    button:Update(startView())
    -- Online now: the same, then what they play.
    test.assertEqual("Hammer", who.rows[1].name.text)
    test.assertEqual("59 \194\183 |cff3fc7ebHammerhand|r \194\183 DPS", who.rows[1].sub.text)
    test.assertEqual("Whisper", who.rows[1].whisper.label.text)
    test.assertContains(who.rows[2].name.text, "Zap")
    test.assertFalse(string.find(who.rows[2].name.text, "Zapsworthalt", 1, true) ~= nil)
    test.assertFalse(string.find(who.rows[2].name.text, "|c", 1, true) ~= nil)
    test.assertEqual("58 \194\183 |cff3fc7ebZapsworthalt|r", who.rows[2].sub.text)
    test.assertEqual("Ask", who.rows[2].whisper.label.text)

    state.whoView = { kind = "other", title = "Ony first", details = "1/5", sections = {} }
    button:Update(startView())
    test.assertFalse(who.labels[1].shown)
    test.assertFalse(who.rows[1].shown)
    test.assertEqual("Who might join is for questing and dungeon groups.", who.empty.text)
    test.assertTrue(who.empty.shown)
end)

test.test("lfg button: Up for shows one card per player, opening to its characters, each one invites", function()
    local button, state = newButton()
    local invited
    button.options.onUpForInvite = function(character)
        invited = character.name
    end
    button.options.classColor = function(class) return class == "PALADIN" and "fff58cba" or nil end
    local bolt = { key = "bolt", name = "Bolt", class = "SHAMAN", level = 22, online = true, state = "lit",
        roles = { { role = "healer", state = "lit" }, { role = "dps", state = "dimmed" } } }
    local hammer = { key = "hammer", name = "Hammer", class = "PALADIN", level = 24, online = false, state = "lit",
        roles = { { role = "tank", state = "lit" } } }
    local boltalt = { key = "boltalt", name = "Boltalt", class = "PRIEST", level = 30, online = false,
        state = "grayed", roles = { { role = "healer", state = "lit" } } }
    state.whoView = { kind = "dungeon", title = "Shadowfang Keep", details = "18\226\128\14726 \194\183 2/5",
        sections = {
            { id = "upfor", title = "Up for Shadowfang Keep \194\183 2 players", rows = {
                { player = "p1", label = "Thunderer", best = bolt, role = "healer", level = 22,
                    note = "need the boots", characters = { bolt, hammer, boltalt } },
                { player = "p2", label = "Zap", best = { class = "MAGE" }, level = 22, grayed = true,
                    characters = { { key = "zap", name = "Zap", class = "MAGE", level = 22, online = true,
                        state = "grayed", roles = { { role = "dps", state = "dimmed" } } } } },
            } },
            { id = "online", title = "Online now", rows = {
                { key = "c", kind = "online", name = "Cleric", level = 20, className = "Priest", label = "Cleric" },
            } },
        } }
    button:Update(startView())
    button:OpenDrawer()
    button:OpenWhoMightJoin()
    local who = button.who

    -- Its title counts the players itself.
    test.assertEqual("UP FOR SHADOWFANG KEEP \194\183 2 PLAYERS", who.labels[1].text)
    test.assertEqual("ONLINE NOW (1)", who.labels[2].text)
    -- Collapsed: the player, the best fit's role and level, the note.
    local card = button.upForCards[1]
    test.assertEqual("Thunderer", card.name.text)
    test.assertContains(card.sub.text, "Healer \194\183 22 \194\183 \"need the boots\"")
    test.assertEqual("3 characters", card.count.text)
    test.assertFalse(card.lines[1] ~= nil and card.lines[1].shown)
    -- Nobody fits: the whole card greyed.
    test.assertEqual(0.5, button.upForCards[2].alpha)
    test.assertEqual(1, card.alpha)
    test.assertEqual("", button.upForCards[2].count.text)
    test.assertTrue(who.rows[1].shown)

    -- Open: a line per character, its role icons (a filled one greyed),
    -- name in class color, level, and offline when it's not on.
    card.scripts.OnClick(card)
    test.assertTrue(card.lines[3].shown)
    test.assertContains(card.lines[1].text.text, "Bolt 22")
    test.assertContains(card.lines[1].text.text, ":110:110:110|t")
    test.assertContains(card.lines[2].text.text, "|cfff58cbaHammer|r 24 offline")
    -- Out of range: greyed.
    test.assertEqual(0.45, card.lines[3].alpha)
    test.assertEqual(1, card.lines[2].alpha)
    -- A click invites that character.
    card.lines[2].scripts.OnClick(card.lines[2])
    test.assertEqual("Hammer", invited)
    -- Click again: closed.
    card.scripts.OnClick(card)
    test.assertFalse(card.lines[1].shown)
end)

test.test("lfg button: open Up for cards taller than the panel scroll, keeping every character reachable", function()
    local button, state, addon = newButton()
    local LfgButton = addon.LfgButton
    local rows = {}
    local index
    for index = 1, 4 do
        local characters = {}
        local alt
        for alt = 1, 8 do
            table.insert(characters, { key = "c" .. index .. "-" .. alt, name = "Alt" .. alt, class = "MAGE",
                level = 22, online = true, state = "lit", roles = { { role = "dps", state = "lit" } } })
        end
        table.insert(rows, { player = "p" .. index, label = "Player" .. index, best = characters[1], role = "dps",
            level = 22, characters = characters })
    end
    state.whoView = { kind = "dungeon", title = "Shadowfang Keep", details = "", sections = {
        { id = "upfor", title = "Up for Shadowfang Keep", rows = rows } } }
    button:Update(startView())
    button:OpenDrawer()
    button:OpenWhoMightJoin()
    local who = button.who
    test.assertEqual(who.list, who.area.scrollChild)
    for index = 1, 4 do
        local card = button.upForCards[index]
        card.scripts.OnClick(card)
    end

    -- Every character line is drawn on the scrolling list, which is taller
    -- than the area showing it; the panel stops growing.
    test.assertTrue(button.upForCards[4].lines[8].shown)
    test.assertTrue(who.list.height > who.area.height)
    test.assertEqual(LfgButton.WHO_LIST_HEIGHT, who.area.height)
    test.assertTrue(who.height < LfgButton.WHO_LIST_HEIGHT + 200)

    -- Closed again: the list fits, and the area shrinks to it.
    for index = 1, 4 do
        local card = button.upForCards[index]
        card.scripts.OnClick(card)
    end
    test.assertEqual(who.list.height, who.area.height)
end)

test.test("lfg button: Questing or a dungeon from the quick start opens Who might join", function()
    local button, state = newButton()
    state.whoView = { kind = "questing", title = "Questing in Duskwood", details = "", sections = {} }
    button:Update(startView())
    button:OpenDrawer()
    button.startButton.scripts.OnClick(button.startButton)
    button.quick.questing.scripts.OnClick(button.quick.questing)
    test.assertTrue(button:WhoMightJoinOpen())
    -- The drawer closing takes it along.
    button:CloseDrawer()
    test.assertFalse(button:WhoMightJoinOpen())
end)

test.test("lfg button: the keep-alive check flashes the icon and asks Still looking", function()
    local button, state, addon = newButton()
    button.options.onAskInGuild = function(line) state.asked = line end
    button:OpenDrawer()
    local party = { kind = "questing", label = "Questing in Duskwood", size = 1, maxSize = 5, own = true, listed = true,
        solo = true, guildLine = "LF4M questing in Duskwood" }
    local view = partyView(addon, party)
    view.top = { kind = "check", party = party, check = { text = "You're in Westfall, listed for Duskwood." } }
    view.glow, view.flash = "gold", true
    button:Update(view)

    test.assertTrue(button.glow.flashing)
    local drawer = button.drawer
    test.assertEqual("STILL LOOKING?", drawer.heading.text)
    test.assertEqual("You're in Westfall, listed for Duskwood.", drawer.question.text)
    test.assertTrue(button.stillButton.shown)
    test.assertTrue(button.checkStopButton.shown)
    test.assertTrue(button.checkWhoButton.shown)
    test.assertTrue(button.checkAskButton.shown)
    test.assertFalse(button.listButton.shown)
    test.assertFalse(drawer.slot.shown)
    button.stillButton.scripts.OnClick(button.stillButton)
    test.assertEqual(1, state.still)
    -- Who might join and Ask in guild answer it too.
    button.checkWhoButton.scripts.OnClick(button.checkWhoButton)
    test.assertTrue(button:WhoMightJoinOpen())
    test.assertEqual(2, state.still)
    button.checkAskButton.scripts.OnClick(button.checkAskButton)
    test.assertEqual("LF4M questing in Duskwood", state.asked)
    test.assertEqual(3, state.still)
    -- Closing the drawer isn't an answer: until the view drops the
    -- check, it still flashes.
    button:CloseDrawer()
    test.assertTrue(button.glow.flashing)

    -- Show Nearby hides the check and its answers.
    button:OpenDrawer()
    button:ShowNearby()
    local _, name
    for _, name in ipairs({ "stillButton", "checkStopButton", "checkWhoButton", "checkAskButton" }) do
        test.assertFalse(button[name].shown)
    end
    test.assertFalse(drawer.question.shown)
    button:CloseDrawer()

    button:Update(partyView(addon, party))
    test.assertFalse(button.glow.flashing)
    test.assertFalse(button.stillButton.shown)
end)

test.test("lfg button: the slot's buttons draw their words again each time they show", function()
    local button, _, addon = newButton()
    button:OpenDrawer()
    -- What each label is told, in order.
    local said = {}
    local _, name
    for _, name in ipairs({ "endListingButton", "askGuildButton", "startButton" }) do
        local label = button[name].label
        said[name] = {}
        rawset(label, "SetText", function(self, text)
            rawset(self, "text", text)
            table.insert(said[name], text)
        end)
    end

    button:Update(startView())
    button:Update(partyView(addon, { kind = "questing", label = "Questing in Westfall", size = 1, maxSize = 5,
        own = true, listed = true, guildLine = "LF4M questing in Westfall" }))

    local expected = { endListingButton = "Stop looking",
        askGuildButton = "Ask in guild", startButton = "Start a group" }
    local field, words
    for field, words in pairs(expected) do
        local calls = said[field]
        test.assertTrue(calls[1] ~= nil, field .. " was labeled")
        -- Cleared first, so the game redraws the same words.
        test.assertEqual(words, button[field].label.text, field)
        test.assertEqual("", calls[#calls - 1], field)
    end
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
        },
    }
end

local function login(channel, playerName)
    local world = fixtures.newEnvironment("Forever", { guild = guild(), playerName = playerName })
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
    -- Only what follows counts (not the login's roster scan line).
    local index
    for index = #world.messages, 1, -1 do
        table.remove(world.messages, index)
    end
    -- Frames that draw, after login so the event frames keep working.
    fakeFrames.install(world.environment)
    addon.lfgButton:Refresh()
    return world, addon
end

-- Tool lists a Stratholme run from the board.
local function toolLists(tool)
    local addon = tool.addon
    test.assertTrue(addon.agfWindow:Open("lfg"))
    local page = addon.lfgPage
    page:StartEditing()
    page.draft.dungeon = addon.DungeonCatalog.For("forever", nil):Get("strat")
    test.assertTrue(page:Save())
end

test.test("Forever with nudges off, a guildmate's group lights the button: count, gold glow, and the drawer shows it",
    function()
    local channel = fixtures.newChannel()
    local tool = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    test.assertTrue(addon.settings:Set("lfgNudgeOpen", false))
    fixtures.deliver(channel)

    toolLists(tool)
    fixtures.deliver(channel)

    local button = addon.lfgButton
    test.assertEqual(1, button.count.count)
    test.assertEqual("gold", button.glow.color)
    button.button.scripts.OnClick(button.button, "LeftButton")
    test.assertEqual("Stratholme", button.drawer.cards[1].name.text)
    test.assertEqual("1 for you", button.drawer.forYou.text)
    test.assertEqual("tank+,healer-,dps-,dps-,dps-", tileText(button.drawer.cards[1].tileSlots))
    -- Opening the drawer clears the glow, not the count.
    test.assertEqual(nil, button.glow.color)
    test.assertEqual(1, button.count.count)
    -- No chat line unless asked for.
    test.assertEqual(nil, hammer.messages[1])
end)

test.test("Forever the chat line for new groups is off by default and can be turned on in the LFG popup", function()
    local channel = fixtures.newChannel()
    local tool = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    test.assertFalse(addon.settings:Get("lfgChatLine"))
    addon.agfWindow:Open("lfg")
    addon.agfWindow:ToggleSettingsPopup()
    local switch = addon.agfWindow:Switches("lfgChatLine")[1]
    switch.scripts.OnClick(switch)
    test.assertTrue(addon.settings:Get("lfgChatLine"))

    toolLists(tool)
    fixtures.deliver(channel)

    test.assertContains(hammer.messages[#hammer.messages], "New group for you on the Guild LFG Board: Stratholme")
end)

test.test("lfg auto-list setting: off by default, saved, and unusable saved data reads as off", function()
    local addon = test.newAddon("Core/FellowshipStore.lua")
    local database = { schemaVersion = 1, guilds = {} }
    local store = addon.FellowshipStore.Create(database)

    test.assertFalse(store:LfgAutoList())
    test.assertTrue(store:SetLfgAutoList(true))
    test.assertTrue(addon.FellowshipStore.Create(database):LfgAutoList())
    test.assertTrue(store:SetLfgAutoList(false))
    test.assertFalse(store:LfgAutoList())
    test.assertFalse(store:SetLfgAutoList("yes"))

    database.lfgAutoList = "corrupt"
    test.assertFalse(store:LfgAutoList())
    test.assertFalse(store:SetLfgAutoList(true))
    test.assertEqual("corrupt", database.lfgAutoList)
end)

test.test("Forever Auto-list my parties is off by default, in the LFG popup", function()
    local channel = fixtures.newChannel()
    local hammer, addon = login(channel, "Hammer Smith")
    test.assertFalse(addon.settings:Get("lfgAutoList"))
    addon.agfWindow:Open("lfg")
    addon.agfWindow:ToggleSettingsPopup()
    local switch = addon.agfWindow:Switches("lfgAutoList")[1]
    test.assertFalse(switch:IsOn())
    test.assertTrue(addon.agfWindow.infoIcons.lfgAutoList ~= nil)
    switch.scripts.OnClick(switch)
    test.assertTrue(addon.settings:Get("lfgAutoList"))
end)

-- `world`'s player stops looking, and lists again a minute later: a new
-- listing.
local function relist(channel, world)
    world.addon.lfgButton.options.onEndListing()
    fixtures.deliver(channel)
    fixtures.runTimers(world, 60)
    toolLists(world)
end

-- Records the sounds `world` plays.
local function listenForSounds(world)
    world.sounds = {}
    world.environment.PlaySound = function(kit, channel)
        table.insert(world.sounds, tostring(kit) .. "@" .. tostring(channel))
        return true
    end
end

test.test("Forever a new group that fits opens the drawer with a sound, once; Ignore tells the leader", function()
    local channel = fixtures.newChannel()
    local tool = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    listenForSounds(hammer)
    fixtures.deliver(channel)

    toolLists(tool)
    fixtures.deliver(channel)

    local button = addon.lfgButton
    test.assertTrue(button:DrawerOpen())
    test.assertEqual("NEW GROUP FOR YOU", button.drawer.heading.text)
    test.assertEqual("Stratholme", button.drawer.nudgeCard.name.text)
    -- The details, then "needs <roles>" on a line of its own.
    test.assertEqual("Tool Box \194\183 1/5 \194\183 58\226\128\14760", button.drawer.nudgeCard.sub.text)
    test.assertContains(button.drawer.nudgeCard.needs.text, "needs ")
    test.assertTrue(button.drawer.nudgeCard.needs.shown)
    test.assertContains(button.nudgeAskButton.label.text, "Ask to join as ")
    test.assertEqual("Snooze 30 min", button.nudgeSnoozeButton.label.text)
    -- The whisper chime, once.
    test.assertEqual("3081@Master", table.concat(hammer.sounds, ","))

    -- Closed, it doesn't come back for the same listing.
    button:CloseDrawer()
    fixtures.runTimers(hammer, 60)
    fixtures.deliver(channel)
    test.assertFalse(button:DrawerOpen())
    test.assertEqual(1, #hammer.sounds)

    -- Ignore: Tool's Who might join shows Hammer as Ignored.
    relist(channel, tool)
    fixtures.deliver(channel)
    test.assertTrue(button:DrawerOpen())
    button.nudgeIgnoreButton.scripts.OnClick(button.nudgeIgnoreButton)
    test.assertFalse(button:DrawerOpen())
    fixtures.deliver(channel)
    local toolButton = tool.addon.lfgButton
    toolButton:OpenWhoMightJoin()
    test.assertContains(toolButton.who.rows[1].name.text, "Hammer")
    test.assertContains(toolButton.who.rows[1].name.text, "Ignored")
end)

test.test("Forever a reply to a listing the leader has since ended doesn't mark their next one", function()
    local channel = fixtures.newChannel()
    local tool = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    fixtures.deliver(channel)
    toolLists(tool)
    fixtures.deliver(channel)
    local button = addon.lfgButton
    test.assertTrue(button:DrawerOpen())

    -- Hammer ignores it, but Tool has listed again before the reply lands.
    button.nudgeIgnoreButton.scripts.OnClick(button.nudgeIgnoreButton)
    tool.addon.lfgButton.options.onEndListing()
    fixtures.runTimers(tool, 60)
    toolLists(tool)
    fixtures.deliver(channel)
    local toolButton = tool.addon.lfgButton
    toolButton:OpenWhoMightJoin()
    test.assertContains(toolButton.who.rows[1].name.text, "Hammer")
    test.assertFalse(string.find(toolButton.who.rows[1].name.text, "Ignored", 1, true) ~= nil)
end)

test.test("Forever Show Nearby hides the nudge; a new nudge leaves Nearby for its card", function()
    local channel = fixtures.newChannel()
    local tool = login(channel, "Tool Box")
    local zap = login(channel, "Zap Arcane")
    local hammer, addon = login(channel, "Hammer Smith")
    listenForSounds(hammer)
    fixtures.deliver(channel)
    local button = addon.lfgButton

    toolLists(tool)
    fixtures.deliver(channel)
    test.assertTrue(button.nudgeAskButton.shown)
    button:ShowNearby()
    test.assertEqual("nearby", button.drawer.kind)
    local _, name
    for _, name in ipairs({ "nudgeAskButton", "nudgeIgnoreButton", "nudgeSnoozeButton" }) do
        test.assertFalse(button[name].shown)
    end
    test.assertFalse(button.drawer.nudgeCard.shown)
    test.assertFalse(button.drawer.nudgeNote.shown)

    -- Closed from Nearby, the nudge is still there when the drawer opens.
    button:CloseDrawer()
    button:OpenDrawer()
    test.assertEqual("nudge", button.drawer.kind)
    button:CloseDrawer()

    -- A new group while Nearby is open: the drawer turns to it, with its
    -- sound.
    button:ShowNearby()
    toolLists(zap)
    fixtures.deliver(channel)
    test.assertEqual("nudge", button.drawer.kind)
    test.assertTrue(button.nudgeAskButton.shown)
    test.assertEqual(2, #hammer.sounds)
end)

test.test("Forever Snooze holds every nudge for 30 minutes and tells the leader Busy; holds and settings count",
    function()
        local channel = fixtures.newChannel()
        local tool = login(channel, "Tool Box")
        local zap = login(channel, "Zap Arcane")
        local hammer, addon = login(channel, "Hammer Smith")
        listenForSounds(hammer)
        fixtures.deliver(channel)
        local button = addon.lfgButton

        toolLists(tool)
        fixtures.deliver(channel)
        test.assertTrue(button:DrawerOpen())
        button.nudgeSnoozeButton.scripts.OnClick(button.nudgeSnoozeButton)
        fixtures.deliver(channel)
        tool.addon.lfgButton:OpenWhoMightJoin()
        test.assertContains(tool.addon.lfgButton.who.rows[1].name.text, "Busy")
        test.assertFalse(string.find(tool.addon.lfgButton.who.rows[1].name.text, "Snoozed", 1, true) ~= nil)

        -- Zap's group, during the snooze: held.
        toolLists(zap)
        fixtures.deliver(channel)
        test.assertFalse(button:DrawerOpen())
        -- Once it's over, it shows, if the group is still there.
        local minute
        for minute = 1, 30 do
            fixtures.runTimers(zap, 60)
            fixtures.runTimers(hammer, 60)
            fixtures.deliver(channel)
        end
        test.assertTrue(button:DrawerOpen())
        test.assertEqual("NEW GROUP FOR YOU", button.drawer.heading.text)
        test.assertEqual(2, #hammer.sounds)

        -- Sound off: the drawer still opens, quietly; Open off: no nudge.
        button.nudgeIgnoreButton.scripts.OnClick(button.nudgeIgnoreButton)
        addon.settings:Set("lfgNudgeSound", false)
        relist(channel, tool)
        fixtures.deliver(channel)
        test.assertTrue(button:DrawerOpen())
        test.assertEqual(2, #hammer.sounds)
        button:CloseDrawer()
        addon.settings:Set("lfgNudgeOpen", false)
        relist(channel, zap)
        fixtures.deliver(channel)
        test.assertFalse(button:DrawerOpen())
        test.assertEqual("gold", button.glow.color)
    end)

test.test("Forever no nudge in a party or on Do Not Disturb", function()
    local channel = fixtures.newChannel()
    local tool = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    addon.settings:Set("dnd", true)
    toolLists(tool)
    fixtures.deliver(channel)
    test.assertFalse(addon.lfgButton:DrawerOpen())
    hammer.grouped = true
    addon.settings:Set("dnd", false)
    fixtures.fire(hammer, "GROUP_ROSTER_UPDATE")
    test.assertFalse(addon.lfgButton:DrawerOpen())
end)

test.test("lfg nudges: now for a fitting group, later while held or snoozed, never twice, ignored or off", function()
    local Policy = test.newAddon("Core/LfgNudgePolicy.lua").LfgNudgePolicy
    local policy = Policy.Create()
    local strat = { id = "tool", listedAt = 100 }
    local function decide(listing, changes)
        local facts = { fits = true, enabled = true, now = 1000 }
        local name, value
        for name, value in pairs(changes or {}) do
            facts[name] = value
        end
        return policy:Decide(listing, facts)
    end

    test.assertEqual(Policy.NEVER, decide(strat, { fits = false }))
    test.assertEqual(Policy.NEVER, decide(strat, { own = true }))
    test.assertEqual(Policy.NEVER, decide(strat, { enabled = false }))
    test.assertEqual(Policy.LATER, decide(strat, { combat = true }))
    test.assertEqual(Policy.LATER, decide(strat, { instance = true }))
    test.assertEqual(Policy.LATER, decide(strat, { party = true }))
    test.assertEqual(Policy.LATER, decide(strat, { dnd = true }))
    test.assertEqual(Policy.NOW, decide(strat))
    -- Once per listing, even when it's edited; listed again, it's new.
    policy:Nudged(strat)
    test.assertEqual(Policy.NEVER, decide(strat))
    test.assertEqual(Policy.NOW, decide({ id = "tool", listedAt = 900 }))

    -- Snooze: every group, for 30 minutes.
    local zap = { id = "zap", listedAt = 200 }
    policy:Snooze(1000)
    test.assertTrue(policy:Snoozed(1000 + 30 * 60 - 1))
    test.assertEqual(Policy.LATER, decide(zap, { now = 1000 + 30 * 60 - 1 }))
    test.assertEqual(Policy.NOW, decide(zap, { now = 1000 + 30 * 60 }))
    -- Ignore: that listing only.
    policy:Ignore(zap)
    test.assertEqual(Policy.NEVER, decide(zap, { now = 5000 }))
    test.assertEqual(Policy.NOW, decide({ id = "bolt", listedAt = 1 }, { now = 5000 }))
end)

test.test("lfg protocol: a nudge's reply is busy or ignored, and nothing else", function()
    local protocol = test.newAddon("Core/LfgProtocol.lua").LfgProtocol
    test.assertTrue(protocol.IsValid(protocol.Reply("busy")))
    test.assertTrue(protocol.IsValid(protocol.Reply("ignored")))
    test.assertFalse(protocol.IsValid(protocol.Reply("snoozed")))
    test.assertFalse(protocol.IsValid({ v = 1, t = protocol.TYPE_REPLY }))
    -- It names the listing by when it started.
    test.assertEqual("1234.2", protocol.Reply("busy", "1234.2").li)
    test.assertTrue(protocol.IsValid(protocol.Reply("busy", "1234.2")))
    test.assertFalse(protocol.IsValid({ v = 1, t = protocol.TYPE_REPLY, a = "busy", li = 1234 }))
end)

test.test("Forever the nudge switches are on by default, in the LFG gear popup, and saved", function()
    local channel = fixtures.newChannel()
    local hammer, addon = login(channel, "Hammer Smith")
    test.assertTrue(addon.settings:Get("lfgNudgeOpen"))
    test.assertTrue(addon.settings:Get("lfgNudgeSound"))
    addon.agfWindow:Open("lfg")
    addon.agfWindow:ToggleSettingsPopup()
    local open = addon.agfWindow:Switches("lfgNudgeOpen")[1]
    local sound = addon.agfWindow:Switches("lfgNudgeSound")[1]
    test.assertTrue(open:IsOn())
    test.assertTrue(sound:IsOn())
    open.scripts.OnClick(open)
    sound.scripts.OnClick(sound)
    test.assertFalse(addon.settings:Get("lfgNudgeOpen"))
    test.assertEqual(false, hammer.database.lfgNudgeOpen, "saved, so it survives a reload")
    test.assertEqual(false, hammer.database.lfgNudgeSound)
end)

test.test("Forever no glow in a party or in Do Not Disturb, and the drawer shows the party", function()
    local channel = fixtures.newChannel()
    local tool = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    addon.settings:Set("dnd", true)
    toolLists(tool)
    fixtures.deliver(channel)
    test.assertEqual(1, addon.lfgButton.count.count)
    test.assertEqual(nil, addon.lfgButton.glow.color)

    addon.settings:Set("dnd", false)
    hammer.grouped = true
    fixtures.fire(hammer, "GROUP_ROSTER_UPDATE")
    addon.lfgButton:OpenDrawer()
    test.assertEqual("YOUR PARTY", addon.lfgButton.drawer.heading.text)
    test.assertEqual("Playing", addon.lfgButton.drawer.party.text)
    test.assertEqual(nil, addon.lfgButton.glow.color)
end)

test.test("Forever after Start a group with no party, the drawer shows my listing; Stop looking ends it", function()
    local channel = fixtures.newChannel()
    local tool = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    local button = tool.addon.lfgButton

    toolLists(tool)
    button:OpenDrawer()
    test.assertEqual("OPEN TO THE GUILD", button.drawer.heading.text)
    test.assertEqual("Stratholme", button.drawer.party.text)
    test.assertContains(button.drawer.partyDetails.text, "1/5")
    test.assertTrue(button.editListingButton.shown)
    -- Tool's own tile glows.
    test.assertEqual("white", button.drawer.slot.tileSlots[1].glow.color)

    -- Who might join lists who could fill it: Hammer, online now on a
    -- character that fits. Whisper types a line to him, unsent, then
    -- reads Asked.
    tool.addon.agfWindow:Close()
    test.assertTrue(button.whoButton.shown)
    button.whoButton.scripts.OnClick(button.whoButton)
    test.assertFalse(tool.addon.agfWindow:IsOpen())
    local who = button.who
    test.assertTrue(who.shown)
    test.assertEqual("Stratholme", who.title.text)
    test.assertEqual("ONLINE NOW (1)", who.labels[1].text)
    test.assertContains(who.rows[1].name.text, "Hammer")
    test.assertContains(who.rows[1].sub.text, "Tank, Healer, DPS")
    local typed
    tool.environment.ChatFrameUtil = nil
    tool.environment.ChatFrame_OpenChat = function(line) typed = line end
    who.rows[1].whisper.scripts.OnClick(who.rows[1].whisper)
    test.assertContains(typed, "/w Hammer")
    test.assertContains(typed, "Stratholme")
    test.assertEqual("Asked", who.rows[1].whisper.label.text)
    test.assertFalse(who.rows[1].whisper.active)
    -- Nothing is sent: the whisper only opens.
    test.assertEqual(nil, hammer.whispers and hammer.whispers[1])
    button:CloseWhoMightJoin()
    button:OpenDrawer()

    -- Edit opens the board's editor on it.
    tool.addon.agfWindow:Close()
    button.editListingButton.scripts.OnClick(button.editListingButton)
    test.assertTrue(tool.addon.agfWindow:IsOpen())
    test.assertEqual("edit", tool.addon.lfgPage:Mode())
    tool.addon.lfgPage:Save()

    -- Stop looking takes it off the board.
    fixtures.deliver(channel)
    test.assertEqual(1, addon.lfgButton.count.count)
    button:OpenDrawer()
    button.endListingButton.scripts.OnClick(button.endListingButton)
    test.assertFalse(tool.addon.lfgListing:IsActive())
    fixtures.deliver(channel)
    test.assertEqual(0, addon.lfgButton.count.count)
    button:OpenDrawer()
    test.assertEqual("GUILD LFG", button.drawer.heading.text)
    test.assertTrue(button.startButton.shown)
end)

test.test("Forever the drawer's Start a group lists Questing here at once, without the window", function()
    local channel = fixtures.newChannel()
    local hammer, addon = login(channel, "Hammer Smith")
    local zap = login(channel, "Tool Box")
    local button = addon.lfgButton
    button:OpenDrawer()

    button.startButton.scripts.OnClick(button.startButton)
    local quick = button.quick
    test.assertTrue(button:QuickStartOpen())
    test.assertEqual("Lists now: Ironforge", quick.questing.detail.text)
    quick.questing.scripts.OnClick(quick.questing)
    fixtures.deliver(channel)

    test.assertFalse(addon.agfWindow:IsOpen())
    test.assertFalse(button:QuickStartOpen())
    test.assertTrue(addon.lfgListing:IsActive())
    test.assertEqual("Questing in Ironforge", button.drawer.party.text)
    test.assertContains(button.drawer.partyDetails.text, "Open to guild")
    local heard = zap.addon.lfgBoard:Listings(zap.time)[1]
    test.assertEqual("questing", heard.kind)
    test.assertEqual("Ironforge", heard.purpose)
    test.assertEqual(nil, hammer.messages[1])
end)

test.test("Forever the quick start's dungeons fit my level; picking one lists it, and Other… opens the board",
    function()
        local channel = fixtures.newChannel()
        local hammer, addon = login(channel, "Hammer Smith")
        local button = addon.lfgButton
        button:OpenDrawer()
        button.startButton.scripts.OnClick(button.startButton)
        local quick = button.quick
        quick.dungeon.scripts.OnClick(quick.dungeon)

        -- Level 60: only the dungeons a 60 fits.
        test.assertEqual("FITS LEVEL 60", quick.fits.text)
        local index
        for index = 1, #quick.rows do
            if quick.rows[index].shown then
                test.assertTrue(quick.rows[index].dungeon.maxLevel >= 60, quick.rows[index].name.text)
            end
        end
        quick.rows[1].scripts.OnClick(quick.rows[1])
        test.assertTrue(addon.lfgListing:IsActive())
        test.assertEqual("dungeon", addon.lfgListing:Purpose().kind)
        test.assertFalse(addon.agfWindow:IsOpen())

        -- Other… opens the board's editor on its dungeon search.
        addon.lfgListing:End()
        button:OpenDrawer()
        button.startButton.scripts.OnClick(button.startButton)
        quick.dungeon.scripts.OnClick(quick.dungeon)
        quick.otherDungeon.scripts.OnClick(quick.otherDungeon)
        test.assertTrue(addon.agfWindow:IsOpen())
        test.assertEqual("edit", addon.lfgPage:Mode())
        test.assertEqual("dungeon", addon.lfgPage.draft.kind)
        -- Other opens it on Other.
        addon.agfWindow:Close()
        button:OpenDrawer()
        button.startButton.scripts.OnClick(button.startButton)
        quick.other.scripts.OnClick(quick.other)
        test.assertEqual("other", addon.lfgPage.draft.kind)
        test.assertEqual(nil, hammer.messages[1])
    end)

test.test("lfg nudges: a linked guild's fitting group nudges like our own guild's", function()
    local addon = test.newAddon("Core/LfgReach.lua", "Core/LfgNudgePolicy.lua")
    local policy = addon.LfgNudgePolicy.Create()
    local theirs = { id = "bolt", listedAt = 100, scope = addon.LfgReach.FELLOWSHIP, guild = "Asgard Hall" }

    test.assertEqual(addon.LfgNudgePolicy.NOW, policy:Decide(theirs, { fits = true, enabled = true, now = 1000 }))
    test.assertEqual(addon.LfgNudgePolicy.LATER, policy:Decide(theirs, { fits = true, enabled = true, now = 1000,
        combat = true }))
    test.assertEqual(addon.LfgNudgePolicy.NEVER, policy:Decide(theirs, { fits = true, enabled = false, now = 1000 }))
    policy:Nudged(theirs)
    test.assertEqual(addon.LfgNudgePolicy.NEVER, policy:Decide(theirs, { fits = true, enabled = true, now = 1000 }))
end)

test.test("lfg drawer model: a linked guild's fitting group counts, glows and pulses like our own", function()
    local model = newModel().Create()
    model:Update({ groups = groups(), headings = true })
    local ours = listing("a")
    ours.guild = "Asgard"
    local theirs = listing("b", 2)
    theirs.guild = "Asgard Hall"

    local view = model:Update({ groups = groups(ours, theirs), headings = true })
    test.assertEqual(2, view.count)
    test.assertEqual("gold", view.glow)
    test.assertEqual(2, #view.fresh)
    test.assertEqual("b", view.fresh[2].id)
end)

test.test("lfg nudges: a partner guild's group never nudges", function()
    local addon = test.newAddon("Core/LfgReach.lua", "Core/LfgNudgePolicy.lua")
    local policy = addon.LfgNudgePolicy.Create()
    local partner = { id = "valindra", listedAt = 100, scope = addon.LfgReach.PARTNER, guild = "Bifrost Wardens" }

    test.assertEqual(addon.LfgNudgePolicy.NEVER, policy:Decide(partner, { fits = true, enabled = true, now = 1000 }))
end)

test.test("lfg drawer model: a partner's group counts, under Partners with its guild, but never glows or pulses",
    function()
    local model = newModel().Create()
    model:Update({ groups = groups() })
    local ours = listing("a")
    ours.guild = "Knights of Camelot"
    local partner = listing("p", 2)
    partner.scope = "partner"
    partner.guild = "Bifrost Wardens"

    local view = model:Update({ groups = groups(partner) })
    test.assertEqual(1, view.count)
    test.assertEqual(nil, view.glow)
    test.assertEqual(0, #view.fresh)
    test.assertEqual("Partners", view.sections[1].label)
    test.assertEqual("Bifrost Wardens", view.cards[1].guildTag)
    test.assertTrue(view.cards[1].plainTag)

    -- Our own group after it still glows; ours comes first, under Fellowship.
    view = model:Update({ groups = groups(partner, ours) })
    test.assertEqual(2, view.count)
    test.assertEqual("gold", view.glow)
    test.assertEqual(1, #view.fresh)
    test.assertEqual("a", view.fresh[1].id)
    test.assertEqual("Fellowship", view.sections[1].label)
    test.assertEqual(nil, view.sections[1].cards[1].guildTag, "a single guild: no tag")
    test.assertEqual("Partners", view.sections[2].label)
end)

test.test("lfg button: partners' groups sit under their own heading, each naming its guild", function()
    local button, _, addon = newButton()
    button:OpenDrawer()
    local drawer = button.drawer
    local ours = { listing = STRAT, tiles = addon.LfgDrawerModel.Tiles(STRAT) }
    local theirs = { listing = STRAT, tiles = addon.LfgDrawerModel.Tiles(STRAT), guildTag = "Bifrost Wardens",
        plainTag = true }
    local view = startView({ ours, theirs })
    view.sections = { { scope = "fellowship", label = "Fellowship", cards = { ours } },
        { scope = "partner", label = "Partners", cards = { theirs } } }

    button:Update(view)
    test.assertEqual("FELLOWSHIP", drawer.groupsLabel.text)
    test.assertFalse(drawer.cards[1].guild.shown)
    test.assertTrue(button.sectionLabels[1].shown)
    test.assertEqual("PARTNERS", button.sectionLabels[1].text)
    test.assertTrue(drawer.cards[2].guild.shown)
    test.assertEqual("\194\183 Bifrost Wardens", drawer.cards[2].guild.label.text)

    -- Only our own again: the Partners heading goes.
    view = startView({ ours })
    view.sections = { { scope = "fellowship", label = "Fellowship", cards = { ours } } }
    button:Update(view)
    test.assertFalse(button.sectionLabels[1].shown)
    test.assertFalse(drawer.cards[2].shown)
end)

test.test("lfg button: a request's line names a partner's guild; the shared icon's hint names who sees it",
    function()
    local _, _, addon = newButton()

    test.assertEqual("Healer, 60", addon.LfgButton.RequestDetails({ role = "healer", level = 60 }))
    test.assertEqual("Healer, 60 \194\183 Iron Reserve",
        addon.LfgButton.RequestDetails({ role = "healer", level = 60, guild = "Iron Reserve" }))
    test.assertEqual("Level 24, wants to join \194\183 Iron Reserve",
        addon.LfgButton.RequestDetails({ level = 24, guild = "Iron Reserve" }))

    local guilds = { "Bifrost Wardens", "Iron Reserve" }
    test.assertEqual("Shared with partners: Bifrost Wardens, Iron Reserve.\nClick to keep it to the Fellowship.",
        addon.Widgets.ShareHint({ shared = true, guilds = guilds }))
    test.assertEqual("Fellowship only.\nClick to share it with partners: Bifrost Wardens, Iron Reserve.",
        addon.Widgets.ShareHint({ shared = false, guilds = guilds }))
    test.assertEqual("1 guild", addon.Widgets.GuildCount(1))
    test.assertEqual("2 guilds", addon.Widgets.GuildCount(2))
end)


-- I'm available ---------------------------------------------------------------------

local function press(button)
    button.scripts.OnClick(button, "LeftButton")
end

-- `addon`'s player posts I'm available through the drawer's form: Stratholme
-- (or, with `anything`, anything in range).
local function postAvailable(addon, anything)
    local button = addon.lfgButton
    button:OpenDrawer()
    -- I'm available, or once posted, the strip's pencil.
    local opener = button.availableButton.shown and button.availableButton or button.editAvailableButton
    test.assertTrue(opener.shown and button.drawer.shown, "a visible way into the form")
    press(opener)
    test.assertTrue(button:AvailableOpen())
    local form = button.availableForm
    if anything then
        press(form.anything)
    else
        local row
        local _, candidate
        for _, candidate in ipairs(form.rows) do
            if candidate.shown and candidate.dungeon and candidate.dungeon.id == "strat" then
                row = candidate
            end
        end
        test.assertTrue(row ~= nil, "Stratholme is offered at level 60")
        press(row)
        test.assertTrue(row.box:IsChecked())
    end
    press(form.post)
end

test.test("Forever I'm available: the form posts it, the drawer shows it, and guildmates hear it", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    fixtures.deliver(channel)
    local button = addon.lfgButton
    button:OpenDrawer()
    test.assertTrue(button.availableButton.shown)
    test.assertEqual("I'm available", button.availableButton.label.text)
    test.assertFalse(button.drawer.availableStrip.shown)

    -- The form: Share with the Greater Fellowship starts unticked.
    press(button.availableButton)
    local form = button.availableForm
    test.assertFalse(form.share:IsChecked())
    test.assertFalse(form.anything:IsChecked())
    -- Nothing picked: it says why.
    press(form.post)
    test.assertTrue(button:AvailableOpen())
    test.assertContains(form.error.text, "pick a dungeon")
    button:CloseAvailable()

    postAvailable(addon)
    test.assertFalse(button:AvailableOpen())
    test.assertTrue(addon.lfgAvailable:IsActive())
    test.assertTrue(button.drawer.availableStrip.shown)
    test.assertEqual("You're available for Stratholme", button.drawer.availableText.text)
    test.assertFalse(button.availableButton.shown)

    fixtures.deliver(channel)
    local heard = toolAddon.lfgHeardAvailable:List(tool.time)
    test.assertEqual(1, #heard)
    test.assertEqual("Hammer Smith", heard[1].name)
    test.assertEqual("strat", heard[1].dungeons[1])
    test.assertFalse(heard[1].shared)

    -- Posting again replaces it: still one, now for anything in range.
    postAvailable(addon, true)
    test.assertEqual("You're available for " .. addon.LfgAvailability.ANYTHING_TEXT,
        button.drawer.availableText.text)
    fixtures.deliver(channel)
    heard = toolAddon.lfgHeardAvailable:List(tool.time)
    test.assertEqual(1, #heard)
    test.assertTrue(heard[1].anything)

    -- Stop ends it for everyone.
    press(button.stopAvailableButton)
    test.assertFalse(addon.lfgAvailable:IsActive())
    test.assertTrue(button.availableButton.shown)
    fixtures.deliver(channel)
    test.assertEqual(0, #toolAddon.lfgHeardAvailable:List(tool.time))
end)

test.test("Forever I'm available ends on joining a party or logging off, and can't start in a party", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    fixtures.deliver(channel)

    postAvailable(addon)
    fixtures.deliver(channel)
    test.assertEqual(1, #toolAddon.lfgHeardAvailable:List(tool.time))
    hammer.grouped = true
    fixtures.fire(hammer, "GROUP_ROSTER_UPDATE")
    test.assertFalse(addon.lfgAvailable:IsActive())
    fixtures.deliver(channel)
    test.assertEqual(0, #toolAddon.lfgHeardAvailable:List(tool.time))

    -- In a party, it can't be posted.
    local posted, why = addon.lfgButton.options.onPostAvailable({ anything = true })
    test.assertFalse(posted)
    test.assertEqual("you're in a party", why)

    hammer.grouped = false
    fixtures.fire(hammer, "GROUP_ROSTER_UPDATE")
    postAvailable(addon)
    fixtures.deliver(channel)
    test.assertEqual(1, #toolAddon.lfgHeardAvailable:List(tool.time))
    fixtures.fire(tool, "CHAT_MSG_SYSTEM", "Hammer Smith has gone offline.")
    test.assertEqual(0, #toolAddon.lfgHeardAvailable:List(tool.time))
end)

test.test("Forever I'm available is re-announced, and asks \"still available?\" on the dungeon cadence", function()
    local channel = fixtures.newChannel()
    local tool, toolAddon = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    fixtures.deliver(channel)
    postAvailable(addon)
    fixtures.deliver(channel)
    local button = addon.lfgButton

    -- Heard again each heartbeat, so it never goes stale on guildmates.
    local step
    for step = 1, 10 do
        fixtures.runTimers(hammer, addon.LfgProtocol.HEARTBEAT_SECONDS)
        fixtures.runTimers(tool, addon.LfgProtocol.HEARTBEAT_SECONDS)
        fixtures.deliver(channel)
    end
    test.assertEqual(1, #toolAddon.lfgHeardAvailable:List(tool.time))
    test.assertEqual(nil, button.view.flash)

    -- An hour in: the check waits, the icon flashing, and it never ends.
    fixtures.runTimers(hammer, addon.LfgKeepAlive.Interval(addon.LfgKeepAlive.AVAILABLE))
    test.assertTrue(button.view.flash)
    button:OpenDrawer()
    test.assertEqual("availcheck", button.drawer.kind)
    test.assertEqual("STILL AVAILABLE?", button.drawer.heading.text)
    test.assertEqual("You're available for Stratholme.", button.drawer.question.text)
    test.assertEqual("Still available", button.stillButton.label.text)
    test.assertFalse(button.checkWhoButton.shown)
    fixtures.runTimers(hammer, 4 * addon.LfgKeepAlive.Interval(addon.LfgKeepAlive.AVAILABLE))
    test.assertTrue(addon.lfgAvailable:IsActive())

    press(button.stillButton)
    test.assertEqual(nil, button.view.flash)
    test.assertTrue(addon.lfgAvailable:IsActive())

    -- Stop on the check ends it.
    fixtures.runTimers(hammer, addon.LfgKeepAlive.Interval(addon.LfgKeepAlive.AVAILABLE))
    button:OpenDrawer()
    press(button.checkStopButton)
    test.assertFalse(addon.lfgAvailable:IsActive())
end)

test.test("Forever a group you're available for pulses and prints once, even with nudges muted", function()
    local channel = fixtures.newChannel()
    local tool = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    test.assertTrue(addon.settings:Set("lfgNudgeOpen", false))
    test.assertTrue(addon.settings:Set("lfgChatLine", false))
    fixtures.deliver(channel)

    -- Not available: muted means quiet.
    toolLists(tool)
    fixtures.deliver(channel)
    test.assertEqual(0, #hammer.messages)
    test.assertEqual(nil, addon.lfgButton.pulses)
    relist(channel, tool)
    tool.addon.lfgButton.options.onEndListing()
    fixtures.deliver(channel)

    -- Available for Stratholme: Tool's new listing pulses and prints once.
    postAvailable(addon)
    addon.lfgButton:CloseDrawer()
    toolLists(tool)
    fixtures.deliver(channel)
    test.assertEqual(1, addon.lfgButton.pulses)
    test.assertEqual("gold", addon.lfgButton.glow.color, "it glows, so the pulse shows")
    test.assertTrue(addon.lfgButton.glow.texture.shown)
    local printed = table.concat(hammer.messages, "\n")
    test.assertContains(printed, "group for Stratholme is looking, and you're available for it.")
    local lines = #hammer.messages

    -- Its keep-alives don't nudge again.
    local step
    for step = 1, 3 do
        fixtures.runTimers(tool, addon.LfgProtocol.HEARTBEAT_SECONDS)
        fixtures.runTimers(hammer, addon.LfgProtocol.HEARTBEAT_SECONDS)
        fixtures.deliver(channel)
    end
    test.assertEqual(1, addon.lfgButton.pulses)
    test.assertEqual(lines, #hammer.messages)

    -- No longer available: the next one is quiet again.
    addon.lfgButton.options.onStopAvailable()
    relist(channel, tool)
    fixtures.deliver(channel)
    test.assertEqual(1, addon.lfgButton.pulses)
    test.assertEqual(lines, #hammer.messages)
end)

test.test("Forever a guildmate available for my dungeon is Up for in Who might join, once, and a click invites",
    function()
    local channel = fixtures.newChannel()
    local tool = login(channel, "Tool Box")
    local hammer, addon = login(channel, "Hammer Smith")
    fixtures.deliver(channel)
    postAvailable(addon, false)
    fixtures.deliver(channel)
    local invited
    tool.environment.C_PartyInfo = { InviteUnit = function(name) invited = name end }
    toolLists(tool)
    fixtures.deliver(channel)

    local toolButton = tool.addon.lfgButton
    toolButton:OpenWhoMightJoin()
    local who = toolButton.who
    test.assertEqual("UP FOR STRATHOLME \194\183 1 PLAYER", who.labels[1].text)
    local card = toolButton.upForCards[1]
    test.assertContains(card.name.text, "Hammer")
    -- Not repeated below.
    local _, row
    for _, row in ipairs(who.rows) do
        if row.shown then
            test.assertFalse(string.find(row.name.text, "Hammer", 1, true) ~= nil)
        end
    end
    card.scripts.OnClick(card)
    card.lines[1].scripts.OnClick(card.lines[1])
    -- The AGF invite, not the game's: Hammer is asked first.
    test.assertEqual(nil, invited)
    fixtures.deliver(channel)
    local hammerButton = addon.lfgButton
    test.assertEqual("invite", hammerButton.view.top.kind)
    test.assertTrue(hammerButton:DrawerOpen())
    test.assertContains(hammerButton.drawer.question.text, "Join Stratholme as Hammer")
    test.assertEqual("Accept", hammerButton.inviteAcceptButton.label.text)
    test.assertTrue(hammerButton.inviteDeclineButton.shown)

    -- Accept: Tool's own click on Invite sends the game's invite.
    hammerButton.inviteAcceptButton.scripts.OnClick(hammerButton.inviteAcceptButton)
    test.assertFalse(hammerButton.view.top.kind == "invite")
    fixtures.deliver(channel)
    test.assertEqual(nil, invited)
    test.assertTrue(toolButton:DrawerOpen())
    test.assertContains(toolButton.toasts[1].details.text, "Said yes")
    toolButton.toasts[1].invite.scripts.OnClick(toolButton.toasts[1].invite)
    test.assertContains(tostring(invited), "Hammer Smith")
    test.assertTrue(hammer.loggedIn)
end)

test.test("Forever a guildmate who declines an AGF invite leaves the leader a polite note", function()
    local channel = fixtures.newChannel()
    local tool = login(channel, "Tool Box")
    local _, addon = login(channel, "Hammer Smith")
    fixtures.deliver(channel)
    postAvailable(addon, false)
    fixtures.deliver(channel)
    toolLists(tool)
    fixtures.deliver(channel)
    local toolButton = tool.addon.lfgButton
    toolButton:OpenWhoMightJoin()
    local card = toolButton.upForCards[1]
    card.scripts.OnClick(card)
    card.lines[1].scripts.OnClick(card.lines[1])
    fixtures.deliver(channel)

    addon.lfgButton.inviteDeclineButton.scripts.OnClick(addon.lfgButton.inviteDeclineButton)
    fixtures.deliver(channel)
    test.assertContains(table.concat(tool.messages, "\n"), "can't make Stratholme this time. Thanks for asking!")
    test.assertEqual(0, #toolButton.view.requests)
end)
