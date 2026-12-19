local test = require("tests.test_helper")

local RULES = { twoPartNames = false, homeRealm = "Area52" }

-- A guild partition with Toolbox (alias "TheTool", alts Hammer and Nail),
-- Anvil, and Bolt. `live` sets roster facts by character name.
local function setup(live)
    local addon = test.newAddon("Core/NameNormalizer.lua", "Core/FellowshipStore.lua", "Core/RosterViewModel.lua",
        "Core/PlayerPanelViewModel.lua", "Core/LfgHistoryView.lua", "Core/RoleCatalog.lua", "Core/RequestEngine.lua",
        "Core/PlayerDetailViewModel.lua")
    local partition = addon.FellowshipStore.Create({ schemaVersion = 1, guilds = {} })
        :Partition({ name = "Knights", realm = "Area52" })
    local normalizer = addon.NameNormalizer.Create(RULES)
    local world = { addon = addon, partition = partition, keys = {}, members = {}, grouped = {} }
    local _, entry
    for _, entry in ipairs({
        { "Toolbox", "WARRIOR", 60 }, { "Hammer", "PALADIN", 40 }, { "Nail", "PRIEST", 20 }, { "Anvil", "MAGE", 52 },
        { "Bolt", "ROGUE", 60 },
    }) do
        local name = entry[1]
        local key = normalizer:Key(name .. "-Area52")
        partition:RecordCharacter(key, { name = name .. "-Area52", classToken = entry[2], level = entry[3] })
        local member = { name = name .. "-Area52", classToken = entry[2], level = entry[3], rankName = "Member" }
        local field, value
        for field, value in pairs((live or {})[name] or {}) do
            member[field] = value
        end
        world.members[key] = member
        world.keys[name] = key
    end
    partition:JoinPlayerOf(world.keys.Hammer, world.keys.Toolbox, "manual")
    partition:JoinPlayerOf(world.keys.Nail, world.keys.Toolbox, "manual")
    partition:SetAlias(partition:GetCharacter(world.keys.Toolbox).player, "TheTool", "manual")
    function world.playerOf(name)
        return partition:GetCharacter(world.keys[name]).player
    end
    function world.build(name, extra)
        local fields = {
            partition = partition,
            playerId = world.playerOf(name),
            members = world.members,
            normalizer = normalizer,
            formatDate = function(at)
                return "day " .. at
            end,
            classColor = function(classToken)
                return "ff" .. string.lower(string.sub(classToken, 1, 6))
            end,
            className = function(classToken)
                return string.upper(string.sub(classToken, 1, 1)) .. string.lower(string.sub(classToken, 2))
            end,
            friendKeys = partition:GetFriends(),
            grouped = function()
                return world.grouped[name] and world.grouped[name][1] or 0, world.grouped[name] and world.grouped[name][2]
            end,
        }
        local field, value
        for field, value in pairs(extra or {}) do
            fields[field] = value
        end
        return addon.PlayerDetailViewModel.Build(fields)
    end
    return world
end

test.test("player detail view model: the header shows the alias, the main in class color, and their facts", function()
    local world = setup({ Toolbox = { rankName = "Officer", online = true, zone = "Ironforge" } })
    local header = world.build("Hammer", {
        raceOf = function(key)
            return key == world.keys.Toolbox and "Dwarf" or nil
        end,
    }).header

    test.assertEqual("TheTool", header.name)
    test.assertEqual("TheTool", header.alias)
    test.assertEqual("Toolbox", header.mainName)
    test.assertEqual("ffwarrio", header.color)
    test.assertEqual("Level 60 Dwarf Warrior · Officer", header.facts)
    test.assertEqual("Online, Ironforge", header.status)
    test.assertTrue(header.online)
    test.assertEqual(world.keys.Toolbox, header.key)
end)

test.test("player detail view model: with no alias the main's name is big; an unknown race is left out", function()
    local world = setup()
    local header = world.build("Bolt").header

    test.assertEqual("Bolt", header.name)
    test.assertEqual(nil, header.alias)
    test.assertEqual("Level 60 Rogue · Member", header.facts)
end)

test.test("player detail view model: offline shows when they were last online, from their latest character", function()
    local world = setup({
        Toolbox = { lastOnline = { years = 0, months = 0, days = 5, hours = 0 } },
        Nail = { lastOnline = { years = 0, months = 0, days = 2, hours = 3 } },
    })
    local header = world.build("Toolbox").header

    test.assertFalse(header.online)
    test.assertEqual("Last online 2 days ago", header.status)
    test.assertEqual(nil, header.target)
end)

test.test("player detail view model: Whisper and Invite reach the online main first, else an online alt", function()
    local world = setup({ Toolbox = { online = true }, Nail = { online = true, zone = "Duskwood" } })
    test.assertEqual("Toolbox-Area52", world.build("Toolbox").header.target)

    world.members[world.keys.Toolbox].online = false
    local header = world.build("Toolbox").header
    test.assertEqual("Nail-Area52", header.target)
    test.assertEqual("Online, Duskwood", header.status)

    -- An online alt who left the guild can't be reached through the guild.
    world.partition:MarkDeparted(world.keys.Nail, 1790000000)
    test.assertEqual(nil, world.build("Toolbox").header.target)
end)

test.test("player detail view model: the badge is Friend for a pinned player, else Most grouped with its place", function()
    local world = setup()
    local mostGrouped = { { player = world.playerOf("Anvil"), count = 9 }, { player = world.playerOf("Bolt"), count = 4 } }

    local bolt = world.build("Bolt", { mostGrouped = mostGrouped }).header
    test.assertEqual("top", bolt.badge.kind)
    test.assertEqual(2, bolt.badge.rank)
    test.assertFalse(bolt.isFriend)
    test.assertTrue(bolt.canToggle)
    test.assertEqual(nil, world.build("Toolbox", { mostGrouped = mostGrouped }).header.badge)

    world.partition:AddFriend(world.keys.Hammer)
    local tool = world.build("Toolbox", { mostGrouped = mostGrouped }).header
    test.assertEqual("friend", tool.badge.kind)
    test.assertTrue(tool.isFriend)
    test.assertFalse(tool.full)
end)

test.test("player detail view model: with every slot taken, the star can remove a Friend but not add anyone", function()
    local world = setup()
    local _, name
    for _, name in ipairs({ "Toolbox", "Anvil" }) do
        world.partition:AddFriend(world.keys[name])
    end
    -- Three more players, out of this world's roster, fill the slots.
    for _, name in ipairs({ "X1", "X2", "X3" }) do
        local key = name .. "-area52"
        world.partition:RecordCharacter(key, { name = name .. "-Area52", classToken = "MAGE", level = 10 })
        world.partition:AddFriend(key)
    end

    local bolt = world.build("Bolt").header
    test.assertTrue(bolt.full)
    test.assertFalse(bolt.canToggle)
    test.assertTrue(world.build("Anvil").header.canToggle)
end)

test.test("player detail view model: the Discord tile shows the alias, else the Discord ID, and both on hover",
    function()
    local world = setup()
    local now = 1790000000
    local tile = world.build("Bolt").tiles[1]
    test.assertEqual("Not set", tile.value)
    test.assertEqual("Discord", tile.hint.title)
    test.assertEqual(nil, tile.hint.titleColor)
    test.assertEqual("Alias", tile.hint.rows[1][1])
    test.assertEqual("Not set", tile.hint.rows[1][2])
    test.assertEqual("Discord ID", tile.hint.rows[2][1])
    test.assertEqual("Not set", tile.hint.rows[2][2])
    test.assertEqual(2, #tile.hint.rows, "nothing else before a sighting")
    test.assertContains(tile.hint.notes[1], "Not verified")

    world.partition:SetProfileText(world.keys.Bolt, "discord", "boltthor", now, world.keys.Bolt)
    tile = world.build("Bolt").tiles[1]
    test.assertEqual("boltthor", tile.value, "no alias: the Discord ID")
    test.assertFalse(tile.notSet)

    world.partition:SetProfileText(world.keys.Bolt, "discordAlias", "Bolt the Bold", now, world.keys.Bolt)
    tile = world.build("Bolt").tiles[1]
    test.assertEqual("Bolt the Bold", tile.value)
    test.assertEqual("Bolt the Bold", tile.hint.rows[1][2])
    test.assertEqual("boltthor", tile.hint.rows[2][2])

    world.partition:SetProfileText(world.keys.Bolt, "discord", "", now + 1, world.keys.Bolt)
    tile = world.build("Bolt").tiles[1]
    test.assertEqual("Bolt the Bold", tile.value, "an alias alone")
    test.assertEqual("Bolt the Bold", tile.hint.rows[1][2])
    test.assertEqual("Not set", tile.hint.rows[2][2])
end)

test.test("player detail view model: a verified player's Discord tile has the mark, and the hover the details",
    function()
    local world = setup()
    world.partition:SetProfileText(world.keys.Bolt, "discord", "Boltthor", 100, world.keys.Bolt)
    local verification = { verified = true, locked = true, memberId = "0x1",
        first = { at = 1000, by = world.keys.Bolt, linked = world.keys.Bolt },
        last = { at = 2000, by = world.keys.Bolt, linked = world.keys.Bolt } }
    local view = world.build("Bolt", { discord = function()
        return verification
    end })
    local tile = view.tiles[1]

    test.assertTrue(tile.verified)
    test.assertTrue(view.panel.discordLocked)
    local hint = tile.hint
    test.assertEqual("Verified on Discord", hint.title)
    test.assertEqual("green", hint.titleColor)
    local rows = {}
    local index
    for index = 1, #hint.rows do
        rows[index] = hint.rows[index][1] .. "=" .. hint.rows[index][2]
    end
    test.assertEqual("Alias=Not set|Discord ID=Boltthor|Verified=day 1000 · Bolt|Last seen=day 2000 · Bolt"
        .. "|Last online as=Bolt", table.concat(rows, "|"), "short rows, label then value")
    test.assertEqual(1, #hint.notes)
    test.assertEqual("The Discord bridge set this Discord ID.", hint.notes[1])

    -- Not verified: no mark, and only the alias and ID on hover.
    view = world.build("Bolt", { discord = function()
        return { verified = false, locked = false }
    end })
    test.assertFalse(view.tiles[1].verified)
    test.assertFalse(view.panel.discordLocked)
    test.assertEqual("Discord", view.tiles[1].hint.title)
    test.assertEqual(2, #view.tiles[1].hint.rows)
    test.assertEqual("Boltthor", view.tiles[1].hint.rows[2][2])
end)

test.test("player detail view model: the tiles, with Not set and Never when a fact is missing", function()
    local world = setup()
    local tiles = world.build("Bolt").tiles

    test.assertEqual("Discord", tiles[1].label)
    test.assertEqual("Not set", tiles[1].value)
    test.assertTrue(tiles[1].notSet)
    test.assertEqual("Never", tiles[2].value)
    test.assertTrue(tiles[2].notSet)
    test.assertEqual("Never", tiles[3].value)
    test.assertEqual("Last online", tiles[4].label)
    test.assertEqual("Unknown", tiles[4].value)
    test.assertTrue(tiles[4].notSet)
    test.assertEqual("Last online: Unknown\nJoined guild: Not set", tiles[4].hint)

    local day = 86400
    local now = 1790000000
    world.partition:SetProfileText(world.keys.Bolt, "discord", "bolt1", now, world.keys.Bolt)
    world.grouped.Bolt = { 1, now - 3 * day }
    world.members[world.keys.Bolt].lastOnline = { days = 2, hours = 5 }
    tiles = world.build("Bolt", {
        now = now,
        joined = function()
            return { time = now - 70 * day, source = "log" }
        end,
    }).tiles
    test.assertEqual("bolt1", tiles[1].value)
    test.assertFalse(tiles[1].notSet)
    test.assertEqual("1 time", tiles[2].value)
    -- Dates read as how long ago, the date itself on hover.
    test.assertEqual("3 days ago", tiles[3].value)
    test.assertEqual("day " .. (now - 3 * day), tiles[3].hint)
    test.assertFalse(tiles[3].notSet)
    -- Last online, with its date and the join date on hover.
    test.assertEqual("2 days ago", tiles[4].value)
    test.assertFalse(tiles[4].notSet)
    test.assertEqual("Last online: day " .. (now - (2 * 24 + 5) * 3600) .. "\nJoined guild: day " .. (now - 70 * day),
        tiles[4].hint)

    -- An approximate join says so.
    local approximate = world.build("Bolt", { now = now, joined = function()
        return { time = now - 10 * day, source = "first-seen" }
    end }).tiles[4]
    test.assertContains(approximate.hint, "Joined guild: day " .. (now - 10 * day) .. " (approx.)")
    test.assertContains(world.build("Bolt", { joined = function()
        return { time = now, source = "before-tracking" }
    end }).tiles[4].hint, "Joined guild: Before tracking")
end)

test.test("player detail view model: Last online is now while any character is, else the latest character's", function()
    local world = setup({
        Toolbox = { lastOnline = { days = 9 } },
        Hammer = { lastOnline = { hours = 3 } },
        Nail = { lastOnline = { months = 1 } },
    })
    test.assertEqual("3 hours ago", world.build("Toolbox").tiles[4].value, "any character, not just the main")

    world.members[world.keys.Nail].online = true
    local tile = world.build("Toolbox").tiles[4]
    test.assertEqual("Online now", tile.value)
    test.assertContains(tile.hint, "Last online: Online now")
end)

test.test("player detail view model: each character carries its live guild note", function()
    local world = setup({ Hammer = { note = "Bank alt, ask for mats" } })
    local characters = world.build("Toolbox").characters
    local notes = {}
    local _, character
    for _, character in ipairs(characters) do
        notes[character.key] = character.note
    end
    test.assertEqual("Bank alt, ask for mats", notes[world.keys.Hammer])
    test.assertEqual(nil, notes[world.keys.Toolbox])
end)

test.test("player detail view model: dates read as how long ago, in their largest unit", function()
    local relative = test.newAddon("Core/NameNormalizer.lua", "Core/NoteParser.lua", "Core/FellowshipStore.lua",
        "Core/RosterViewModel.lua", "Core/PlayerPanelViewModel.lua", "Core/PlayerDetailViewModel.lua")
        .PlayerDetailViewModel.RelativeDate
    local now, day = 1790000000, 86400
    test.assertEqual("today", relative(now - 3600, now))
    test.assertEqual("yesterday", relative(now - day, now))
    test.assertEqual("5 days ago", relative(now - 5 * day, now))
    test.assertEqual("3 weeks ago", relative(now - 21 * day, now))
    test.assertEqual("1 month ago", relative(now - 45 * day, now))
    test.assertEqual("11 months ago", relative(now - 364 * day, now))
    test.assertEqual("1 year ago", relative(now - 400 * day, now))
    test.assertEqual("today", relative(now + 30, now), "a clock that runs a little behind")
    test.assertEqual(nil, relative(now, nil))
end)

test.test("player detail view model: a player who no longer exists has no view", function()
    local world = setup()
    local fields = world.build("Bolt")
    test.assertTrue(fields ~= nil)
    test.assertEqual(nil, world.addon.PlayerDetailViewModel.Build({
        partition = world.partition,
        playerId = "nobody",
        members = {},
    }))
end)

test.test("player detail view model: Characters lists in-guild characters, main first, leaving out departed ones", function()
    local world = setup({ Nail = { online = true, zone = "Duskwood" } })
    world.partition:MarkDeparted(world.keys.Hammer, 1790000000)
    local characters = world.build("Nail", {
        rolesOf = function(key)
            return key == world.keys.Toolbox and "Tank, DPS" or nil
        end,
    }).characters

    test.assertEqual(2, #characters)
    test.assertEqual("Toolbox", characters[1].name)
    test.assertTrue(characters[1].isMain)
    test.assertEqual("Warrior", characters[1].className)
    -- The game's token, for its class icon.
    test.assertEqual("WARRIOR", characters[1].classToken)
    test.assertEqual(60, characters[1].level)
    test.assertEqual("Tank, DPS", characters[1].roles)
    test.assertEqual("ffwarrio", characters[1].color)
    test.assertEqual("Nail", characters[2].name)
    test.assertFalse(characters[2].isMain)
    test.assertEqual("Online, Duskwood", characters[2].status)
    -- Which one is online, for its card's glow.
    test.assertTrue(characters[2].online)
    test.assertFalse(characters[1].online)
end)

test.test("player detail view model: Grouped shows only parties with this player, newest first, their characters marked", function()
    local world = setup()
    local entries = {
        { at = 100, characters = { world.keys.Hammer, world.keys.Anvil } },
        { at = 200, characters = { world.keys.Bolt, world.keys.Anvil } },
        { at = 300, characters = { world.keys.Nail, world.keys.Bolt }, dungeon = "Deadmines" },
    }
    local grouped = world.build("Toolbox", {
        history = function()
            return entries
        end,
        historyMember = function(key)
            local character = world.partition:GetCharacter(key)
            return { name = string.match(character.name, "^[^%-]+"), whisper = character.name }
        end,
    }).grouped

    test.assertEqual(2, grouped.total)
    test.assertFalse(grouped.more)
    test.assertEqual(300, grouped.parties[1].at)
    test.assertEqual("Deadmines", grouped.parties[1].place)
    test.assertEqual("Nail", grouped.parties[1].members[1].name)
    test.assertTrue(grouped.parties[1].members[1].theirs)
    test.assertFalse(grouped.parties[1].members[2].theirs)
    test.assertEqual(100, grouped.parties[2].at)
    test.assertEqual(nil, grouped.parties[2].place)
end)

test.test("player detail view model: Grouped is paged as the LFG History is, and says so when there's nothing", function()
    local world = setup()
    local entries = {}
    local index
    for index = 1, 25 do
        entries[index] = { at = index, characters = { world.keys.Bolt } }
    end
    local function build(shown)
        return world.build("Bolt", {
            groupedShown = shown,
            history = function()
                return entries
            end,
            historyMember = function()
                return { name = "Bolt", whisper = "Bolt-Area52" }
            end,
        }).grouped
    end

    local first = build(nil)
    test.assertEqual(20, #first.parties)
    test.assertTrue(first.more)
    test.assertEqual(25, first.total)
    local all = build(40)
    test.assertEqual(25, #all.parties)
    test.assertFalse(all.more)

    local none = world.build("Toolbox").grouped
    test.assertEqual(0, none.total)
    test.assertEqual("You haven't grouped with TheTool yet", none.empty)
end)

test.test("player detail view model: your own player's Grouped tab lists every party you were in", function()
    local world = setup()
    local entries = {
        { at = 100, characters = { world.keys.Bolt } },
        { at = 300, characters = { world.keys.Nail }, dungeon = "Deadmines" },
    }
    local grouped = world.build("Toolbox", {
        selfKey = world.keys.Hammer,
        history = function()
            return entries
        end,
        historyMember = function(key)
            return { name = key, whisper = key }
        end,
    }).grouped
    test.assertEqual(2, grouped.total)
    test.assertEqual(300, grouped.parties[1].at)
    test.assertEqual(100, grouped.parties[2].at)

    local none = world.build("Toolbox", { selfKey = world.keys.Hammer }).grouped
    test.assertEqual(0, none.total)
    test.assertEqual("You haven't grouped with anyone yet", none.empty)
end)

test.test("player detail view model: Bio and Log are the old player panel's rows, unchanged", function()
    local world = setup()
    world.partition:SetProfileText(world.keys.Bolt, "bio", "Likes boats", 1790000000, world.keys.Bolt)
    local fields = {
        adStats = function()
            return "Posted 3 ads"
        end,
    }
    local view = world.build("Bolt", fields)
    local old = world.addon.PlayerPanelViewModel.Build({
        partition = world.partition,
        playerId = world.playerOf("Bolt"),
        members = world.members,
        normalizer = world.addon.NameNormalizer.Create(RULES),
        formatDate = function(at)
            return "day " .. at
        end,
        adStats = fields.adStats,
        grouped = function()
            return 0
        end,
    })

    test.assertEqual(#old.logRows, #view.logRows)
    local index
    for index = 1, #old.logRows do
        test.assertEqual(old.logRows[index].text, view.logRows[index].text)
        test.assertEqual(old.logRows[index].kind, view.logRows[index].kind)
    end
    test.assertEqual("Posted 3 ads", view.logRows[1].text)
    test.assertEqual(#old.bioRows, #view.bioRows)
    test.assertEqual("Likes boats", view.bioRows[6].text)
end)

test.test("player detail view model: the logged-in character and its account mates get toggles, for their class's roles",
    function()
    local world = setup()
    world.partition:SetRoles(world.keys.Hammer, { "tank" }, 100, world.keys.Hammer)
    local catalog = world.addon.RoleCatalog.For("retail")
    local function charactersOf(name, selfKey)
        local byName = {}
        local _, character
        for _, character in ipairs(world.build(name, { selfKey = selfKey, roleCatalog = catalog }).characters) do
            byName[character.name] = character
        end
        return byName
    end

    local own = charactersOf("Toolbox", world.keys.Hammer)
    local toggles = own.Hammer.roleToggles
    test.assertEqual(3, #toggles, "a paladin can fill every role")
    test.assertEqual("tank", toggles[1].role)
    test.assertEqual("Tank", toggles[1].label)
    test.assertTrue(toggles[1].on)
    test.assertFalse(toggles[2].on)
    test.assertEqual(nil, own.Toolbox.roleToggles, "an alt this account never logged in on is read-only")
    test.assertEqual(nil, own.Nail.roleToggles)

    -- Once this WoW account has logged in on Nail, her roles are set from
    -- Hammer too; Toolbox's stay read-only.
    world.partition:RecordOwnCharacter(world.keys.Nail, 10)
    own = charactersOf("Toolbox", world.keys.Hammer)
    test.assertEqual(2, #own.Nail.roleToggles)
    test.assertEqual("healer", own.Nail.roleToggles[1].role)
    test.assertEqual(3, #own.Hammer.roleToggles)
    test.assertEqual(nil, own.Toolbox.roleToggles)

    -- Logged in on the priest: only Healer and DPS; her class's roles are
    -- all she's willing to play until she says otherwise.
    toggles = charactersOf("Toolbox", world.keys.Nail).Nail.roleToggles
    test.assertEqual(2, #toggles)
    test.assertEqual("healer", toggles[1].role)
    test.assertEqual("dps", toggles[2].role)
    test.assertTrue(toggles[1].on and toggles[2].on)

    -- Someone else's player: no toggles anywhere.
    test.assertEqual(nil, charactersOf("Bolt", world.keys.Hammer).Bolt.roleToggles)
    -- Without a catalog, none either.
    local _, character
    for _, character in ipairs(world.build("Toolbox", { selfKey = world.keys.Hammer }).characters) do
        test.assertEqual(nil, character.roleToggles)
    end
end)

test.test("player detail view model: your own player suggests your other characters on this computer", function()
    local world = setup({ Anvil = { rankName = "Initiate" } })
    local partition = world.partition
    -- This install has logged in on Hammer (the user), Nail (already on the
    -- player), Anvil (on its own) and Bolt.
    partition:RecordOwnCharacter(world.keys.Hammer, 10)
    partition:RecordOwnCharacter(world.keys.Nail, 10)
    partition:RecordOwnCharacter(world.keys.Anvil, 10)
    partition:RecordOwnCharacter(world.keys.Bolt, 10)
    local function suggested(name, extra)
        local fields = { selfKey = world.keys.Hammer }
        local field, value
        for field, value in pairs(extra or {}) do
            fields[field] = value
        end
        return world.build(name, fields).suggested
    end

    local list = suggested("Toolbox")
    test.assertEqual(2, #list)
    test.assertEqual("Anvil", list[1].name)
    test.assertEqual(world.keys.Anvil, list[1].key)
    test.assertEqual("52 Mage · Initiate · on its own", list[1].facts)
    test.assertEqual("ffmage", list[1].color)
    test.assertEqual("Bolt", list[2].name)

    -- Dismissed for good: no longer suggested.
    partition:DismissOwnCharacter(world.keys.Bolt)
    list = suggested("Toolbox")
    test.assertEqual(1, #list)
    test.assertEqual("Anvil", list[1].name)

    -- One that left the guild isn't suggested either.
    partition:MarkDeparted(world.keys.Anvil, 20)
    test.assertEqual(0, #suggested("Toolbox"))

    -- Never on someone else's player.
    test.assertEqual(nil, suggested("Bolt"))
end)

test.test("player detail view model: your own player lists your requests still waiting for an officer", function()
    local world = setup()
    local engine = world.addon.RequestEngine
    local hammer, anvil = world.keys.Hammer, world.keys.Anvil
    local requests = {
        { s = engine.SubjectOf(hammer, engine.WHAT_ALIAS), v = engine.ValueOf(hammer, "Tooly"), t = 1000 },
        { s = engine.SubjectOf(hammer, engine.WHAT_LINK, anvil), v = engine.ValueOf(anvil, world.keys.Toolbox),
            t = 1000 + 3 * 3600 },
    }
    local function waiting(name, selfKey)
        return world.build(name, { selfKey = selfKey, waiting = requests, now = 1000 + 5 * 3600 }).waiting
    end

    local list = waiting("Toolbox", hammer)
    test.assertEqual(2, #list)
    test.assertEqual("Alias: Tooly", list[1].text)
    test.assertEqual("sent 5 hours ago", list[1].ago)
    test.assertEqual(hammer, list[1].character)
    test.assertEqual("alias", list[1].what)
    test.assertEqual(nil, list[1].target)
    test.assertEqual("Anvil as an alt of Toolbox", list[2].text)
    test.assertEqual("sent 2 hours ago", list[2].ago)
    test.assertEqual("link", list[2].what)
    test.assertEqual(anvil, list[2].target, "Undo names the character a link moves")

    -- Nothing waiting: an empty list. Someone else's player: none at all.
    requests = {}
    test.assertEqual(0, #waiting("Toolbox", hammer))
    test.assertEqual(nil, waiting("Bolt", hammer))
end)

-- Linked guilds ---------------------------------------------------------------------

test.test("player detail view model: with linked guilds, characters group by guild with the rank there", function()
    local world = setup({
        Toolbox = { rankIndex = 2, rankName = "Disciple" },
        Hammer = { rankIndex = 4, rankName = "Recruit" },
        Nail = { rankIndex = 1, rankName = "Member" },
    })
    world.partition:RecordCharacter(world.keys.Nail, { guild = "Hall" })
    local fellowship = { guilds = { "Knights", "Hall" }, tags = { Knights = "KN", Hall = "Hall" } }

    local view = world.build("Toolbox", { fellowship = fellowship })
    local groups = view.characterGroups
    test.assertEqual(2, #groups)
    test.assertEqual("Knights · Disciple", groups[1].label, "their highest rank there")
    test.assertEqual(2, #groups[1].characters)
    test.assertEqual("Hall · Member", groups[2].label)
    test.assertEqual(world.keys.Nail, groups[2].characters[1].key)
    test.assertEqual("Disciple in KN · Member in Hall", view.header.guildRanks)
    test.assertContains(view.header.facts, "Disciple in KN · Member in Hall")

    -- Hammer leaves: greyed, under Not in a linked guild, still on the player.
    world.partition:MarkDeparted(world.keys.Hammer, 700)
    view = world.build("Toolbox", { fellowship = fellowship })
    groups = view.characterGroups
    test.assertEqual("Not in a linked guild", groups[3].label)
    local hammer = groups[3].characters[1]
    test.assertEqual(world.keys.Hammer, hammer.key)
    test.assertTrue(hammer.greyed)
    test.assertEqual("Left Knights on day 700", hammer.status)
    test.assertEqual(3, #view.characters, "counted on the tab")

    -- Seen in a linked guild again: back in its group.
    world.partition:RecordCharacter(world.keys.Hammer, { guild = "Hall" })
    world.partition:MarkRejoined(world.keys.Hammer)
    groups = world.build("Toolbox", { fellowship = fellowship }).characterGroups
    test.assertEqual(2, #groups)
    test.assertEqual(2, #groups[2].characters)
end)

test.test("player detail view model: after an unlink, the other guild's characters stay under Not in a linked guild",
    function()
        local world = setup({
            Toolbox = { rankIndex = 2, rankName = "Disciple" },
            Hammer = { rankIndex = 4, rankName = "Recruit" },
        })
        world.partition:RecordCharacter(world.keys.Nail, { guild = "Hall" })
        world.partition:SetLinkedGuilds({ Knights = true })

        local view = world.build("Toolbox")
        local groups = view.characterGroups
        test.assertEqual(2, #groups)
        test.assertEqual("Knights · Disciple", groups[1].label)
        test.assertEqual(2, #groups[1].characters)
        test.assertEqual("Not in a linked guild", groups[2].label)
        local nail = groups[2].characters[1]
        test.assertEqual(world.keys.Nail, nail.key)
        test.assertTrue(nail.greyed)
        test.assertEqual("In Hall", nail.status)
        test.assertEqual(nil, view.header.guildRanks, "one guild: no ranks by guild")

        -- Bolt, with no character left here, still shows theirs.
        world.partition:RecordCharacter(world.keys.Bolt, { guild = "Hall" })
        local bolt = world.build("Bolt").characterGroups
        test.assertEqual("Not in a linked guild", bolt[#bolt].label)
        test.assertEqual(world.keys.Bolt, bolt[#bolt].characters[1].key)

        -- Linked again: Nail counts, and a lone guild has no groups.
        world.partition:SetLinkedGuilds({ Knights = true, Hall = true })
        test.assertEqual(nil, world.build("Toolbox").characterGroups)
        test.assertEqual(3, #world.build("Toolbox").characters)
    end)

test.test("player detail view model: a single guild has no guild groups and leaves departed characters out", function()
    local world = setup({ Toolbox = { rankName = "Officer" } })
    world.partition:MarkDeparted(world.keys.Hammer, 700)
    local view = world.build("Toolbox")
    test.assertEqual(nil, view.characterGroups)
    test.assertEqual(nil, view.header.guildRanks)
    test.assertEqual(2, #view.characters)
end)

test.test("player detail view model: an officer sees the placement rule the player breaks as a line", function()
    local world = setup({ Toolbox = { rankName = "Officer" } })
    local line = "3 alts in Knights; Disciple allows 1. An officer picks which one moves."
    local view = world.build("Toolbox", { placementLine = function()
        return line
    end })
    test.assertEqual(line, view.header.flag)
    test.assertEqual(nil, world.build("Toolbox").header.flag)
end)
