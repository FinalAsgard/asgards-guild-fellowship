local test = require("tests.test_helper")
local fixtures = require("tests.client_fixtures")

local function load()
    return test.newAddon("Core/LocationProtocol.lua", "Core/LocationScheduler.lua", "Core/LocationBoard.lua")
end

local SPOT = { mapId = 1429, x = 0.41234, y = 0.6, class = "MAGE", level = 42 }

-- LocationProtocol -----------------------------------------------------------

test.test("location messages carry the character, zone, rounded position, class and level", function()
    local protocol = load().LocationProtocol

    local message = protocol.Location("hammer-area52", SPOT)

    test.assertEqual("gm-loc", message.t)
    test.assertEqual(protocol.VERSION, message.v)
    test.assertEqual("hammer-area52", message.c)
    test.assertEqual(1429, message.m)
    test.assertEqual(0.412, message.x)
    test.assertEqual(0.6, message.y)
    test.assertEqual("MAGE", message.cl)
    test.assertEqual(42, message.l)
    test.assertTrue(protocol.IsValid(message))
    test.assertTrue(protocol.IsValid(protocol.Near("hammer-area52", SPOT)))
    test.assertTrue(protocol.IsValid(protocol.Hide("hammer-area52")))
    test.assertTrue(protocol.TYPES["gm-loc"] and protocol.TYPES["gm-near"] and protocol.TYPES["gm-hide"])
end)

test.test("where a guildmate is, and that they're off the map, also go to linked guilds; a whisper never does",
    function()
        local protocol = load().LocationProtocol

        test.assertTrue(protocol.FELLOWSHIP_TYPES[protocol.Location("hammer-area52", SPOT).t])
        test.assertTrue(protocol.FELLOWSHIP_TYPES[protocol.Hide("hammer-area52").t])
        test.assertEqual(nil, protocol.FELLOWSHIP_TYPES[protocol.Near("hammer-area52", SPOT).t])
    end)

test.test("malformed location messages and other versions are ignored", function()
    local protocol = load().LocationProtocol
    local function with(field, value)
        local message = protocol.Location("hammer-area52", SPOT)
        message[field] = value
        return message
    end

    test.assertFalse(protocol.IsValid(with("v", protocol.VERSION + 1)))
    test.assertFalse(protocol.IsValid(with("t", "gm-unknown")))
    test.assertFalse(protocol.IsValid(with("c", "")))
    test.assertFalse(protocol.IsValid(with("m", 1.5)))
    test.assertFalse(protocol.IsValid(with("m", "1429")))
    test.assertFalse(protocol.IsValid(with("x", 1.2)))
    test.assertFalse(protocol.IsValid(with("y", -0.1)))
    test.assertFalse(protocol.IsValid(with("cl", nil)))
    test.assertFalse(protocol.IsValid(with("l", 0)))
    test.assertFalse(protocol.IsValid({ v = protocol.VERSION, t = "gm-hide" }))
    test.assertFalse(protocol.IsValid("gm-loc"))
end)

-- LocationScheduler ----------------------------------------------------------

test.test("the location goes to the guild every 2 minutes", function()
    local addon = load()
    local scheduler = addon.LocationScheduler.Create()
    local function tick(now, spot)
        return scheduler:Tick({ now = now, character = "hammer-area52", spot = spot or SPOT })
    end

    test.assertEqual("gm-loc", tick(1000).t)
    test.assertEqual(nil, tick(1005))
    test.assertEqual(nil, tick(1119))
    test.assertEqual("gm-loc", tick(1120).t)
    -- Nowhere to place the player: nothing goes out.
    test.assertEqual(nil, scheduler:Tick({ now = 1300, character = "hammer-area52" }))
    test.assertEqual(nil, scheduler:Tick({ now = 1300, spot = SPOT }))
end)

test.test("a zone change goes out promptly, but at most once every 10 seconds", function()
    local addon = load()
    local scheduler = addon.LocationScheduler.Create()
    local elsewhere = { mapId = 1453, x = 0.5, y = 0.5, class = "MAGE", level = 42 }
    local function tick(now, spot)
        return scheduler:Tick({ now = now, character = "hammer-area52", spot = spot })
    end

    tick(1000, SPOT)
    -- Moving within the zone waits for the next broadcast.
    test.assertEqual(nil, tick(1030, { mapId = 1429, x = 0.1, y = 0.1, class = "MAGE", level = 42 }))
    test.assertEqual(1453, tick(1040, elsewhere).m)
    -- Straight back: held until 10 seconds have passed.
    test.assertEqual(nil, tick(1045, SPOT))
    test.assertEqual(1429, tick(1050, SPOT).m)
end)

-- LocationBoard --------------------------------------------------------------

-- Guildmates heard in Elwynn Forest (1429) at times 1..n, and one elsewhere.
local function guildmates(count)
    local found = { { key = "far-area52", name = "Far-Area52", mapId = 1453, heard = 999 } }
    local index
    for index = 1, count do
        table.insert(found, { key = "g" .. index .. "-area52", name = "G" .. index .. "-Area52", mapId = 1429,
            heard = index })
    end
    return found
end

test.test("one or two same-zone guildmates get a whispered update every 10 seconds", function()
    local addon = load()
    -- The fast same-zone updates are off by default; these tests cover them.
    addon.LocationScheduler.NEAR_ENABLED = true
    local scheduler = addon.LocationScheduler.Create()
    local state = { now = 1000, character = "toolbox-area52", spot = SPOT, guildmates = guildmates(2) }

    local message, targets = scheduler:Near(state)
    test.assertEqual("gm-near", message.t)
    test.assertEqual("toolbox-area52", message.c)
    test.assertEqual(1429, message.m)
    -- Only those in the same zone.
    test.assertEqual(2, #targets)
    test.assertEqual("G1-Area52", targets[1])
    test.assertEqual("G2-Area52", targets[2])

    state.now = 1009
    test.assertEqual(nil, scheduler:Near(state))
    state.now = 1010
    test.assertEqual(2, #select(2, scheduler:Near(state)))
    -- Nobody nearby, nothing to whisper.
    state.now = 1020
    state.guildmates = { guildmates(0)[1] }
    test.assertEqual(nil, scheduler:Near(state))
end)

test.test("with 3 or more guildmates in the zone, one gm-near goes to the guild instead of whispers", function()
    local addon = load()
    -- The fast same-zone updates are off by default; these tests cover them.
    addon.LocationScheduler.NEAR_ENABLED = true
    local scheduler = addon.LocationScheduler.Create()
    local state = { now = 1000, character = "toolbox-area52", spot = SPOT, guildmates = guildmates(12) }

    local message, targets, toGuild = scheduler:Near(state)
    test.assertEqual("gm-near", message.t)
    test.assertEqual(0, #targets)
    test.assertTrue(toGuild)
    -- Still only every 10 seconds.
    state.now = 1009
    test.assertEqual(nil, scheduler:Near(state))

    -- Two near are whispered.
    state.now = 1010
    state.guildmates = guildmates(2)
    message, targets, toGuild = scheduler:Near(state)
    test.assertEqual(2, #targets)
    test.assertFalse(toGuild)

    -- After a whisper fails, a crowd still hears the guild-wide one.
    scheduler:WhisperFailed()
    state.now = 1020
    test.assertEqual(nil, scheduler:Near(state))
    state.now = 1030
    state.guildmates = guildmates(3)
    test.assertTrue(select(3, scheduler:Near(state)))
end)

test.test("after a whisper fails, only the guild broadcast goes on", function()
    local addon = load()
    local scheduler = addon.LocationScheduler.Create()
    local state = { now = 1000, character = "toolbox-area52", spot = SPOT, guildmates = guildmates(1) }
    scheduler:Near(state)

    scheduler:WhisperFailed()

    state.now = 2000
    test.assertEqual(nil, scheduler:Near(state))
    test.assertEqual("gm-loc", scheduler:Tick(state).t)
end)

test.test("with sharing off, one gm-hide goes out and then nothing until it's back on", function()
    local addon = load()
    local scheduler = addon.LocationScheduler.Create()
    local state = { now = 1000, character = "toolbox-area52", spot = SPOT, guildmates = guildmates(1) }
    test.assertEqual("gm-loc", scheduler:Tick(state).t)

    state.now = 1001
    state.sharing = false
    local hide = scheduler:Tick(state)
    test.assertEqual("gm-hide", hide.t)
    test.assertEqual("toolbox-area52", hide.c)
    -- Sent even where the client can't place the player.
    state.spot = nil
    state.now = 2000
    test.assertEqual(nil, scheduler:Tick(state))
    state.spot = SPOT
    test.assertEqual(nil, scheduler:Tick(state))
    test.assertEqual(nil, scheduler:Near(state))

    -- Back on, the location goes out at once.
    state.sharing = true
    state.now = 2001
    test.assertEqual("gm-loc", scheduler:Tick(state).t)
end)

test.test("inside an instance, one gm-hide goes out and the location resumes on leaving", function()
    local addon = load()
    local scheduler = addon.LocationScheduler.Create()
    local state = { now = 1000, character = "toolbox-area52", spot = SPOT, guildmates = guildmates(1) }
    test.assertEqual("gm-loc", scheduler:Tick(state).t)

    state.now = 1001
    state.inInstance = true
    test.assertEqual("gm-hide", scheduler:Tick(state).t)
    state.now = 2000
    test.assertEqual(nil, scheduler:Tick(state))
    test.assertEqual(nil, scheduler:Near(state))

    state.inInstance = false
    state.now = 2001
    test.assertEqual("gm-loc", scheduler:Tick(state).t)
end)

test.test("a gm-hide says when it's from inside an instance, and goes again when the reason changes", function()
    local addon = load()
    local protocol = addon.LocationProtocol
    local scheduler = addon.LocationScheduler.Create()
    local state = { now = 1000, character = "toolbox-area52", spot = SPOT, sharing = false }

    local hide = scheduler:Tick(state)
    test.assertEqual("gm-hide", hide.t)
    test.assertEqual(nil, hide.i)
    state.now = 1001
    test.assertEqual(nil, scheduler:Tick(state))

    -- Sharing off, then into a dungeon: one more, marked inside.
    state.inInstance = true
    state.now = 1002
    hide = scheduler:Tick(state)
    test.assertEqual(true, hide.i)
    test.assertTrue(protocol.IsValid(hide))
    state.now = 1003
    test.assertEqual(nil, scheduler:Tick(state))

    -- Out again with sharing still off: one unmarked.
    state.inInstance = false
    state.now = 1004
    test.assertEqual(nil, scheduler:Tick(state).i)

    -- Older versions' gm-hide has no `i`; a wrong one is ignored.
    test.assertTrue(protocol.IsValid({ v = 1, t = "gm-hide", c = "toolbox-area52" }))
    test.assertFalse(protocol.IsValid({ v = 1, t = "gm-hide", c = "toolbox-area52", i = "yes" }))
end)

test.test("the board knows who's inside an instance until they send a location or go offline", function()
    local addon = load()
    local protocol = addon.LocationProtocol
    local board = addon.LocationBoard.Create()

    board:OnHide(protocol.Hide("hammer-area52", true), "hammer-area52")
    test.assertTrue(board:Inside("hammer-area52"))
    board:OnLocation(protocol.Location("hammer-area52", SPOT), "hammer-area52", 1000)
    test.assertFalse(board:Inside("hammer-area52"))

    board:OnHide(protocol.Hide("hammer-area52", true), "hammer-area52")
    board:OnHide(protocol.Hide("hammer-area52", false), "hammer-area52")
    test.assertFalse(board:Inside("hammer-area52"), "sharing turned off outside")

    board:OnHide(protocol.Hide("hammer-area52", true), "hammer-area52")
    board:Drop("hammer-area52")
    test.assertFalse(board:Inside("hammer-area52"))
    test.assertFalse(board:Inside(nil))
end)

test.test("board entries expire 5 minutes after their last update", function()
    local addon = load()
    local protocol = addon.LocationProtocol
    local board = addon.LocationBoard.Create()
    board:OnLocation(protocol.Location("hammer-area52", SPOT), "hammer-area52", 1000)
    board:OnLocation(protocol.Location("wrench-area52", SPOT), "wrench-area52", 1100)

    test.assertFalse(board:Expire(1299))
    test.assertTrue(board:Expire(1300))
    local all = board:All()
    test.assertEqual(1, #all)
    test.assertEqual("wrench-area52", all[1].key)
    test.assertFalse(board:Expire(nil))
end)

test.test("the board keeps only the guildmates the caller keeps", function()
    local addon = load()
    local protocol = addon.LocationProtocol
    local board = addon.LocationBoard.Create()
    board:OnLocation(protocol.Location("hammer-area52", SPOT), "hammer-area52", 1000)
    board:OnLocation(protocol.Location("wrench-area52", SPOT), "wrench-area52", 1000)

    test.assertTrue(board:Keep(function(key)
        return key == "wrench-area52"
    end))
    test.assertFalse(board:Keep(function()
        return true
    end))
    test.assertEqual(1, #board:All())
end)

test.test("the board drops one guildmate the game reports gone", function()
    local addon = load()
    local protocol = addon.LocationProtocol
    local board = addon.LocationBoard.Create()
    board:OnLocation(protocol.Location("hammer-area52", SPOT), "hammer-area52", 1000)
    board:OnLocation(protocol.Location("wrench-area52", SPOT), "wrench-area52", 1000)

    test.assertTrue(board:Drop("hammer-area52"))
    test.assertFalse(board:Drop("hammer-area52"))
    test.assertFalse(board:Drop(nil))
    test.assertEqual(1, #board:All())
    test.assertEqual("wrench-area52", board:All()[1].key)
end)

test.test("a gm-hide takes that guildmate off the board", function()
    local addon = load()
    local protocol = addon.LocationProtocol
    local board = addon.LocationBoard.Create()
    board:OnLocation(protocol.Location("hammer-area52", SPOT), "hammer-area52", 1000)
    board:OnLocation(protocol.Location("wrench-area52", SPOT), "wrench-area52", 1000)

    -- Only about the sender itself.
    test.assertFalse(board:OnHide(protocol.Hide("hammer-area52"), "wrench-area52"))
    test.assertTrue(board:OnHide(protocol.Hide("hammer-area52"), "hammer-area52"))
    test.assertFalse(board:OnHide(protocol.Hide("hammer-area52"), "hammer-area52"))

    local all = board:All()
    test.assertEqual(1, #all)
    test.assertEqual("wrench-area52", all[1].key)
end)

test.test("the board keeps each guildmate's latest position and never the player's own characters", function()
    local addon = load()
    local protocol = addon.LocationProtocol
    local board = addon.LocationBoard.Create({
        isOwn = function(key)
            return key == "toolbox-area52" or key == "wrench-area52"
        end,
    })

    test.assertTrue(board:OnLocation(protocol.Location("hammer-area52", SPOT), "hammer-area52", 1000))
    test.assertTrue(board:OnLocation(protocol.Near("hammer-area52", { mapId = 1429, x = 0.5, y = 0.25,
        class = "MAGE", level = 43 }), "hammer-area52", 1010, "Hammer-Area52"))
    test.assertFalse(board:OnLocation(protocol.Location("toolbox-area52", SPOT), "toolbox-area52", 1010))
    test.assertFalse(board:OnLocation(protocol.Location("wrench-area52", SPOT), "wrench-area52", 1010))
    -- A message about someone else than its sender.
    test.assertFalse(board:OnLocation(protocol.Location("visitor-area52", SPOT), "hammer-area52", 1010))

    local all = board:All()
    test.assertEqual(1, #all)
    test.assertEqual("hammer-area52", all[1].key)
    test.assertEqual("Hammer-Area52", all[1].name)
    test.assertEqual(0.5, all[1].x)
    test.assertEqual(0.25, all[1].y)
    test.assertEqual(43, all[1].level)
    test.assertEqual("MAGE", all[1].class)
    test.assertEqual(1010, all[1].heard)
end)

-- Two Eastern Kingdoms zones and one Kalimdor zone.
local ZONES = { elwynn = 1429, westfall = 1436, durotar = 1411 }
local CONTINENTS = { [1429] = 1415, [1436] = 1415, [1411] = 1414 }

test.test("the board groups guildmates per zone: one as a dot, 2 or more as a count", function()
    local addon = load()
    local protocol = addon.LocationProtocol
    local board = addon.LocationBoard.Create()
    local function at(key, mapId, now)
        board:OnLocation(protocol.Location(key, { mapId = mapId, x = 0.5, y = 0.5, class = "MAGE", level = 30 }),
            key, now or 1000)
    end
    at("a-area52", ZONES.elwynn)
    at("b-area52", ZONES.elwynn)
    at("c-area52", ZONES.elwynn)
    at("d-area52", ZONES.westfall)
    at("e-area52", ZONES.durotar)

    local zones = board:Markers(function(mapId)
        return mapId
    end)
    test.assertEqual(3, #zones)
    test.assertEqual(ZONES.durotar, zones[1].area)
    test.assertEqual(ZONES.elwynn, zones[2].area)
    test.assertEqual("count", zones[2].display)
    test.assertEqual(3, #zones[2].people)
    test.assertEqual("a-area52", zones[2].people[1].key)
    test.assertEqual("dots", zones[3].display)
    test.assertEqual(1, #zones[3].people)
end)

test.test("the board groups guildmates per continent for the world map", function()
    local addon = load()
    local protocol = addon.LocationProtocol
    local board = addon.LocationBoard.Create()
    local keys = { "a-area52", "b-area52", "c-area52", "d-area52", "e-area52" }
    local maps = { ZONES.elwynn, ZONES.elwynn, ZONES.westfall, ZONES.westfall, ZONES.durotar }
    local index
    for index = 1, #keys do
        board:OnLocation(protocol.Location(keys[index], { mapId = maps[index], x = 0.5, y = 0.5, class = "MAGE",
            level = 30 }), keys[index], 1000)
    end
    -- A zone whose continent isn't known is left out.
    board:OnLocation(protocol.Location("z-area52", { mapId = 9999, x = 0.5, y = 0.5, class = "MAGE", level = 30 }),
        "z-area52", 1000)

    local continents = board:Markers(function(mapId)
        return CONTINENTS[mapId]
    end)

    test.assertEqual(2, #continents)
    test.assertEqual(1414, continents[1].area)
    test.assertEqual("dots", continents[1].display)
    test.assertEqual(1, #continents[1].people)
    test.assertEqual(1415, continents[2].area)
    test.assertEqual("count", continents[2].display)
    test.assertEqual(4, #continents[2].people)
end)

test.test("online roster members without a position count on the world map, marked as from the roster", function()
    local addon = load()
    local protocol = addon.LocationProtocol
    local board = addon.LocationBoard.Create({
        isOwn = function(key)
            return key == "toolbox-area52"
        end,
    })
    board:OnLocation(protocol.Location("hammer-area52", { mapId = ZONES.elwynn, x = 0.5, y = 0.5, class = "PALADIN",
        level = 70 }), "hammer-area52", 1000)
    local roster = {
        -- A position from the add-on wins over the roster's zone.
        { key = "hammer-area52", mapId = ZONES.westfall, class = "PALADIN", level = 70 },
        { key = "wrench-area52", mapId = ZONES.elwynn, class = "ROGUE", level = 12 },
        { key = "visitor-area52", mapId = ZONES.durotar, class = "MAGE", level = 80 },
        -- Never the player's own characters.
        { key = "toolbox-area52", mapId = ZONES.durotar, class = "WARRIOR", level = 80 },
    }

    local zones = board:Markers(function(mapId)
        return mapId
    end, roster)

    test.assertEqual(2, #zones)
    test.assertEqual(ZONES.durotar, zones[1].area)
    test.assertEqual(1, #zones[1].people)
    test.assertEqual("visitor-area52", zones[1].people[1].key)
    test.assertTrue(zones[1].people[1].fromRoster)
    test.assertEqual(nil, zones[1].people[1].x)
    test.assertEqual(ZONES.elwynn, zones[2].area)
    test.assertEqual(2, #zones[2].people)
    test.assertEqual("hammer-area52", zones[2].people[1].key)
    test.assertEqual(nil, zones[2].people[1].fromRoster)
    test.assertEqual("wrench-area52", zones[2].people[2].key)
    test.assertTrue(zones[2].people[2].fromRoster)
    test.assertEqual("MAGE", board:Markers(function(mapId)
        return CONTINENTS[mapId]
    end, roster)[1].people[1].class)
    -- They never become dots.
    test.assertEqual(1, #board:All())
end)

-- WoW adapter ----------------------------------------------------------------

local function newClient(environment)
    local addon = test.newAddon("Adapters/ClientProfile.lua", "Adapters/WoW.lua")
    return addon.Compatibility.Create(environment)
end

local function mapsAt(x, y)
    return {
        GetBestMapForUnit = function()
            return 1429
        end,
        GetMapInfo = function(mapId)
            return { mapID = mapId, name = "Elwynn Forest", mapType = 3, parentMapID = 13 }
        end,
        GetPlayerMapPosition = function(mapId, unit)
            test.assertEqual(1429, mapId)
            test.assertEqual("player", unit)
            if x == nil then
                return nil
            end
            return { GetXY = function() return x, y end }
        end,
    }
end

test.test("the adapter reads the player's zone map, position and class", function()
    local client = newClient({
        C_Map = mapsAt(0.25, 0.75),
        UnitClass = function(unit)
            test.assertEqual("player", unit)
            return "Mage", "MAGE", 8
        end,
    })

    local position = client:GetPlayerPosition()
    test.assertEqual(1429, position.mapId)
    test.assertEqual(0.25, position.x)
    test.assertEqual(0.75, position.y)
    test.assertEqual("MAGE", client:GetPlayerClass())
end)

-- Elwynn Forest (zone) in the Eastern Kingdoms (continent) on Azeroth
-- (world), under the cosmic map.
local MAP_TREE = {
    [1429] = { mapType = 3, parentMapID = 1415 },
    [1415] = { mapType = 2, parentMapID = 947 },
    [947] = { mapType = 1, parentMapID = 946 },
    [946] = { mapType = 0, parentMapID = 0 },
}

local function treeMaps()
    return {
        GetMapInfo = function(mapId)
            local info = MAP_TREE[mapId]
            return info and { mapID = mapId, name = "Map " .. mapId, mapType = info.mapType,
                parentMapID = info.parentMapID }
        end,
    }
end

test.test("the adapter finds the continent and world map a zone sits in", function()
    local client = newClient({ C_Map = treeMaps() })

    local parents = client:GetMapParents(1429)
    test.assertEqual(1415, parents.continent)
    test.assertEqual(947, parents.world)
    test.assertEqual(947, client:GetMapParents(1415).world)
    test.assertEqual(nil, client:GetMapParents(1415).continent)
    test.assertEqual(nil, client:GetMapParents(12345).continent)
    test.assertEqual(nil, newClient({}):GetMapParents(1429).continent)
    test.assertEqual(nil, newClient({ C_Map = { GetMapInfo = function() error("no maps") end } })
        :GetMapParents(1429).world)
end)

-- The zone maps under the cosmic map, as GetMapChildrenInfo lists them:
-- an instance and a continent among them, and a name two zones share.
local function zoneChildren(root, mapType, all)
    test.assertEqual(946, root)
    test.assertEqual(3, mapType)
    test.assertTrue(all)
    return {
        { mapID = 1429, name = "Elwynn Forest", mapType = 3 },
        { mapID = 1455, name = "Ironforge", mapType = 3 },
        { mapID = 1415, name = "Eastern Kingdoms", mapType = 2 },
        { mapID = 1581, name = "The Deadmines", mapType = 4 },
        { mapID = 2000, name = "Dalaran", mapType = 3 },
        { mapID = 1500, name = "Dalaran", mapType = 3 },
    }
end

test.test("the adapter names the zones in the client's map tree", function()
    local maps = treeMaps()
    maps.GetBestMapForUnit = function()
        return 1429
    end
    maps.GetMapChildrenInfo = zoneChildren
    local zones = newClient({ C_Map = maps }):GetZoneMapIds()

    test.assertEqual(1429, zones["Elwynn Forest"])
    test.assertEqual(1455, zones["Ironforge"])
    test.assertEqual(1500, zones["Dalaran"])
    -- Instances and continents never match a roster zone.
    test.assertEqual(nil, zones["The Deadmines"])
    test.assertEqual(nil, zones["Eastern Kingdoms"])

    -- Not yet placed on a map, it starts from the fallback world map.
    maps.GetBestMapForUnit = function()
        return nil
    end
    maps.GetFallbackWorldMapID = function()
        return 947
    end
    test.assertEqual(1429, newClient({ C_Map = maps }):GetZoneMapIds()["Elwynn Forest"])

    test.assertEqual(nil, next(newClient({}):GetZoneMapIds()))
    maps.GetMapChildrenInfo = function()
        error("no maps")
    end
    test.assertEqual(nil, next(newClient({ C_Map = maps }):GetZoneMapIds()))
end)

test.test("the adapter lists the questing zones with the game's levels, or none", function()
    local maps = treeMaps()
    maps.GetBestMapForUnit = function()
        return 1429
    end
    maps.GetMapChildrenInfo = zoneChildren
    maps.GetMapLevels = function(mapId)
        if mapId == 1429 then
            return 1, 10
        elseif mapId == 1455 then
            error("no levels here")
        end
        return 0, 0
    end
    local byName = {}
    local list = newClient({ C_Map = maps }):GetZoneList()
    local index
    for index = 1, #list do
        byName[list[index].name] = list[index]
    end

    test.assertEqual(3, #list)
    test.assertEqual(1429, byName["Elwynn Forest"].mapId)
    test.assertEqual(1, byName["Elwynn Forest"].minLevel)
    test.assertEqual(10, byName["Elwynn Forest"].maxLevel)
    -- Where the game gives no usable levels, the zone has none.
    test.assertEqual(nil, byName["Ironforge"].minLevel)
    test.assertEqual(nil, byName["Dalaran"].minLevel)

    -- No map tree: an empty list, with no error.
    test.assertEqual(0, #newClient({}):GetZoneList())
    maps.GetMapLevels = nil
    test.assertEqual(nil, newClient({ C_Map = maps }):GetZoneList()[1].minLevel)
end)

test.test("without a position or class the adapter returns nil instead of raising", function()
    local function raises()
        error("client API failed")
    end
    test.assertEqual(nil, newClient({}):GetPlayerPosition())
    test.assertEqual(nil, newClient({}):GetPlayerClass())
    -- Inside an instance the client gives no position.
    test.assertEqual(nil, newClient({ C_Map = mapsAt(nil) }):GetPlayerPosition())
    test.assertEqual(nil, newClient({ C_Map = mapsAt(0, 0) }):GetPlayerPosition())
    local maps = mapsAt(0.5, 0.5)
    maps.GetPlayerMapPosition = raises
    test.assertEqual(nil, newClient({ C_Map = maps }):GetPlayerPosition())
    test.assertEqual(nil, newClient({ UnitClass = raises }):GetPlayerClass())
end)

-- MapPins --------------------------------------------------------------------

-- A widget that records what's done to it.
local function fakeWidget()
    local widget = { scripts = {} }
    function widget:SetSize(width, height) self.size = { width, height } end
    function widget:SetAllPoints(target) self.allPoints = target end
    function widget:SetTexture(texture) self.textureFile = texture end
    function widget:SetVertexColor(r, g, b) self.color = { r, g, b } end
    function widget:SetAlpha(alpha) self.alpha = alpha end
    function widget:EnableMouse(enabled) self.mouse = enabled end
    function widget:SetScript(name, handler) self.scripts[name] = handler end
    function widget:SetPoint(...) self.point = { ... } end
    function widget:SetText(text) self.text = text end
    function widget:SetJustifyH(justify) self.justify = justify end
    function widget:SetColorTexture(...) self.colorTexture = { ... } end
    function widget:ClearAllPoints() self.point = nil end
    function widget:Show() self.shown = true end
    function widget:Hide() self.shown = false end
    function widget:CreateTexture()
        return fakeWidget()
    end
    function widget:CreateFontString()
        return fakeWidget()
    end
    return widget
end

-- A stand-in for HereBeDragons-Pins-2.0: the icons on the world map and on
-- the minimap, by owner.
local function fakePins()
    local pins = { icons = {}, minimap = {} }
    function pins:AddMinimapIconMap(ref, icon, mapId, x, y, showInParent, floatOnEdge)
        table.insert(self.minimap, { ref = ref, icon = icon, mapId = mapId, x = x, y = y,
            showInParent = showInParent, floatOnEdge = floatOnEdge })
    end
    function pins:RemoveAllMinimapIcons(ref)
        local kept = {}
        local index
        for index = 1, #self.minimap do
            if self.minimap[index].ref ~= ref then
                table.insert(kept, self.minimap[index])
            end
        end
        self.minimap = kept
    end
    function pins:AddWorldMapIconMap(ref, icon, mapId, x, y, showFlag)
        table.insert(self.icons, { ref = ref, icon = icon, mapId = mapId, x = x, y = y, showFlag = showFlag })
    end
    function pins:RemoveAllWorldMapIcons(ref)
        local kept = {}
        local index
        for index = 1, #self.icons do
            if self.icons[index].ref ~= ref then
                table.insert(kept, self.icons[index])
            end
        end
        self.icons = kept
    end
    return pins
end

-- A tooltip that records its lines.
local function fakeTooltip()
    local tooltip = { lines = {}, shown = false }
    function tooltip:SetOwner(owner) self.owner = owner; self.lines = {} end
    function tooltip:AddLine(text) table.insert(self.lines, text) end
    function tooltip:Show() self.shown = true end
    function tooltip:Hide() self.shown = false end
    return tooltip
end

-- Gives `environment` the pins library and frames that draw, keeping the
-- fixtures' event frames working. Returns the pins library.
local function installMap(environment)
    local pins = fakePins()
    if environment.LibStub ~= nil then
        environment.LibStub.libs["HereBeDragons-Pins-2.0"] = pins
    end
    environment.GameTooltip = fakeTooltip()
    environment.RAID_CLASS_COLORS = {
        MAGE = { colorStr = "ff3fc7eb" },
        WARRIOR = { colorStr = "ffc69b6d" },
    }
    local createFrame = environment.CreateFrame
    environment.CreateFrame = function(...)
        local frame = createFrame(...)
        local widget = fakeWidget()
        local name, method
        for name, method in pairs(widget) do
            if frame[name] == nil then
                frame[name] = method
            end
        end
        -- Event frames keep their OnEvent handler; other scripts are kept
        -- by name.
        local setScript = frame.SetScript
        frame.SetScript = function(self, scriptName, handler)
            self.scripts[scriptName] = handler
            return setScript(self, scriptName, handler)
        end
        return frame
    end
    return pins
end

-- MapPins.DIM_ALPHA, the opacity of guildmates outside the player's group.
local DIM_ALPHA = 0.6

local DOTS = {
    { key = "hammer-area52", mapId = 1429, x = 0.4, y = 0.6, class = "MAGE", name = "Hammer", level = 42,
        label = "TheTool" },
    { key = "wrench-area52", mapId = 1453, x = 0.1, y = 0.2, class = "WARRIOR", name = "Wrench", level = 70 },
}

local function buildPins(world, dots, markers, zone, shown)
    local addon = test.newAddon("Adapters/ClientProfile.lua", "Adapters/WoW.lua", "Adapters/MapPins.lua",
        "Core/LocationBoard.lua")
    local client = addon.Compatibility.Create(world.environment)
    return addon.MapPins.Create({
        client = client,
        dots = function()
            return dots
        end,
        markers = function()
            return markers or {}
        end,
        zone = function()
            return zone and zone.mapId
        end,
        shown = function()
            return shown == nil or shown.value
        end,
    }), addon
end

-- A stand-in for HereBeDragons-2.0's translation: a point on map `area`
-- lands on map `mapId` at a spot both map ids and the point show in, so
-- specs can tell where a marker went.
local function translated(x, y, area, mapId)
    return area / 10000 + x / 100, mapId / 10000 + y / 100
end
local function installCoordinates(environment)
    environment.LibStub.libs["HereBeDragons-2.0"] = {
        TranslateZoneCoordinates = function(_, x, y, area, mapId)
            return translated(x, y, area, mapId)
        end,
    }
end

-- The icons drawn on map `mapId`.
-- The world map's markers: added on their continent, flagged to show on
-- the world map.
local function worldIcons(pins)
    local found = {}
    local index
    for index = 1, #pins.icons do
        if pins.icons[index].showFlag == 3 then
            table.insert(found, pins.icons[index])
        end
    end
    return found
end

-- Where the continent map `area` point that shows at `x`, `y` on world map
-- `mapId` is, under installCoordinates.
local function unprojected(x, y, area, mapId)
    local leftX, topY = translated(0, 0, area, mapId)
    local rightX, bottomY = translated(1, 1, area, mapId)
    return (x - leftX) / (rightX - leftX), (y - topY) / (bottomY - topY)
end

local function iconsOn(pins, mapId)
    local found = {}
    local index
    for index = 1, #pins.icons do
        if pins.icons[index].mapId == mapId then
            table.insert(found, pins.icons[index])
        end
    end
    return found
end

test.test("a marker's tooltip lists everyone there with their alias or main and level", function()
    local addon = test.newAddon("Adapters/MapPins.lua")

    local lines = addon.MapPins.MarkerLines({ people = DOTS })
    test.assertEqual(2, #lines)
    test.assertEqual("Hammer (TheTool) (42)", lines[1])
    test.assertEqual("Wrench (70)", lines[2])

    -- Those only the roster places read the same.
    lines = addon.MapPins.MarkerLines({ people = { { key = "anvil-area52", name = "Anvil", level = 12,
        label = "Smithy", fromRoster = true } } })
    test.assertEqual("Anvil (Smithy) (12)", lines[1])
end)

test.test("a dot's tooltip is one line: the character, its alias or main, and its level", function()
    local addon = test.newAddon("Adapters/MapPins.lua")

    test.assertEqual(1, #addon.MapPins.TooltipLines(DOTS[1]))
    test.assertEqual("Hammer (TheTool) (42)", addon.MapPins.TooltipLines(DOTS[1])[1])
    test.assertEqual("Wrench (70)", addon.MapPins.TooltipLines(DOTS[2])[1])
    test.assertEqual("Anvil", addon.MapPins.TooltipLines({ key = "anvil-area52", name = "Anvil" })[1])
    -- Only the roster's zone places them: the dot sits at the zone's center.
    test.assertEqual("Anvil (Smithy) (12) (exact location unknown)", addon.MapPins.TooltipLines({
        key = "anvil-area52", name = "Anvil", label = "Smithy", level = 12, fromRoster = true })[1])
end)

local function registerProfileTests(profile)
    test.test(profile .. ": guildmates are class-colored dots at their position on the zone map", function()
        local world = fixtures.newEnvironment(profile)
        local pins = installMap(world.environment)
        local dots = { DOTS[1], DOTS[2] }
        local mapPins = buildPins(world, dots)

        test.assertTrue(mapPins:Start())
        mapPins:Draw()

        test.assertEqual(2, #pins.icons)
        local icon = pins.icons[1]
        test.assertEqual(1429, icon.mapId)
        test.assertEqual(0.4, icon.x)
        test.assertEqual(0.6, icon.y)
        test.assertEqual(0, icon.showFlag)
        test.assertEqual(0x3f / 255, icon.icon.texture.color[1])
        test.assertEqual(0xc7 / 255, icon.icon.texture.color[2])
        test.assertEqual(0xeb / 255, icon.icon.texture.color[3])

        icon.icon.scripts.OnEnter(icon.icon)
        local tooltip = world.environment.GameTooltip
        test.assertTrue(tooltip.shown)
        test.assertEqual("Hammer (TheTool) (42)", tooltip.lines[1])
        test.assertEqual(1, #tooltip.lines)
        icon.icon.scripts.OnLeave(icon.icon)
        test.assertFalse(tooltip.shown)

        -- Redrawn as the board changes, reusing its frames.
        table.remove(dots, 1)
        mapPins:Draw()
        test.assertEqual(1, #pins.icons)
        test.assertEqual(icon.icon, pins.icons[1].icon)
        test.assertEqual(1453, pins.icons[1].mapId)
    end)

    test.test(profile .. ": guildmates in the player's zone are class-colored dots on the minimap", function()
        local world = fixtures.newEnvironment(profile)
        local pins = installMap(world.environment)
        local dots = { DOTS[1], DOTS[2] }
        local zone = { mapId = 1429 }
        local mapPins = buildPins(world, dots, nil, zone)
        mapPins:Start()
        mapPins:Draw()

        -- Only Hammer is in the player's zone.
        test.assertEqual(1, #pins.minimap)
        local pin = pins.minimap[1]
        test.assertEqual(1429, pin.mapId)
        test.assertEqual(0.4, pin.x)
        test.assertEqual(0.6, pin.y)
        test.assertFalse(pin.showInParent)
        test.assertFalse(pin.floatOnEdge)
        test.assertEqual(0x3f / 255, pin.icon.texture.color[1])
        -- Its own frame: one frame can't sit on both maps.
        test.assertTrue(pin.icon ~= pins.icons[1].icon)

        pin.icon.scripts.OnEnter(pin.icon)
        local tooltip = world.environment.GameTooltip
        test.assertEqual("Hammer (TheTool) (42)", tooltip.lines[1])
        test.assertEqual(1, #tooltip.lines)

        -- Moving, then leaving the board.
        dots[1] = { key = "hammer-area52", mapId = 1429, x = 0.7, y = 0.6, class = "MAGE", name = "Hammer", level = 42 }
        mapPins:Draw()
        test.assertEqual(1, #pins.minimap)
        test.assertEqual(0.7, pins.minimap[1].x)
        test.assertEqual(pin.icon, pins.minimap[1].icon)
        table.remove(dots, 1)
        mapPins:Draw()
        test.assertEqual(0, #pins.minimap)

        -- In another zone, the player sees that zone's guildmates.
        zone.mapId = 1453
        mapPins:Draw()
        test.assertEqual(1, #pins.minimap)
        -- And none where the client can't place the player.
        zone.mapId = nil
        mapPins:Draw()
        test.assertEqual(0, #pins.minimap)
    end)

    test.test(profile .. ": with showing turned off, no guildmates are drawn on any map", function()
        local world = fixtures.newEnvironment(profile)
        local pins = installMap(world.environment)
        installCoordinates(world.environment)
        local shown = { value = true }
        local markers = { { area = 1429, mapId = 1415, display = "dots", people = { DOTS[1] } } }
        local mapPins = buildPins(world, { DOTS[1], DOTS[2] }, markers, { mapId = 1429 }, shown)
        mapPins:Start()
        mapPins:Draw()
        test.assertEqual(3, #pins.icons)
        test.assertEqual(1, #pins.minimap)

        shown.value = false
        mapPins:Draw()
        test.assertEqual(0, #pins.icons)
        test.assertEqual(0, #pins.minimap)

        shown.value = true
        mapPins:Draw()
        test.assertEqual(3, #pins.icons)
        test.assertEqual(1, #pins.minimap)
    end)

    test.test(profile .. ": markers sit where their guildmates are, a class-colored dot for one or a count", function()
        local world = fixtures.newEnvironment(profile)
        local pins = installMap(world.environment)
        installCoordinates(world.environment)
        local four = { DOTS[1], DOTS[2], DOTS[1], DOTS[2] }
        local anvil = { key = "anvil-area52", name = "Anvil", mapId = 1429, class = "ROGUE", level = 12,
            fromRoster = true }
        local markers = {
            { area = 1429, mapId = 1415, display = "dots", people = { DOTS[1] } },
            -- Northrend has no fixed spot: the middle of everyone there.
            { area = 113, mapId = 947, display = "count", people = four },
            -- Only the roster places Anvil: its zone's center counts.
            { area = 1436, mapId = 1415, display = "dots", people = { anvil } },
            -- Nobody here can be placed: the area's center.
            { area = 1411, mapId = 1414, display = "dots", people = { { key = "nowhere-area52", class = "MAGE" } } },
        }
        local mapPins = buildPins(world, {}, markers)
        mapPins:Start()
        mapPins:Draw()

        local zone = iconsOn(pins, 1415)[1]
        local x, y = translated(0.4, 0.6, 1429, 1415)
        test.assertEqual(x, zone.x)
        test.assertEqual(y, zone.y)
        local frame = zone.icon
        test.assertEqual(1, #frame.dots)
        test.assertTrue(frame.dots[1].shown)
        test.assertFalse(frame.badge.shown)
        test.assertEqual(0x3f / 255, frame.dots[1].color[1])
        test.assertEqual(0xc7 / 255, frame.dots[1].color[2])

        -- A count sits at the middle of everyone in it.
        local continent = iconsOn(pins, 947)[1]
        test.assertEqual(4, #continent.icon.marker.people)
        local hammerX, hammerY = translated(0.4, 0.6, 1429, 947)
        local wrenchX, wrenchY = translated(0.1, 0.2, 1453, 947)
        test.assertEqual((0 + hammerX + wrenchX + hammerX + wrenchX) / 4, continent.x)
        test.assertEqual((0 + hammerY + wrenchY + hammerY + wrenchY) / 4, continent.y)
        test.assertTrue(continent.icon.badge.shown)
        test.assertEqual(0.1, continent.icon.badge.color[1])
        test.assertEqual("4", continent.icon.count.text)
        test.assertFalse(continent.icon.dots[1].shown)

        -- A count has no tooltip (its area lists everyone); a single dot does.
        local tooltip = world.environment.GameTooltip
        continent.icon.scripts.OnEnter(continent.icon)
        test.assertFalse(tooltip.shown)
        frame.scripts.OnEnter(frame)
        test.assertTrue(tooltip.shown)
        test.assertEqual(1, #tooltip.lines)
        test.assertEqual("Hammer (TheTool) (42)", tooltip.lines[1])

        local anvilX, anvilY = translated(0.5, 0.5, 1429, 1415)
        test.assertEqual(anvilX, iconsOn(pins, 1415)[2].x)
        test.assertEqual(anvilY, iconsOn(pins, 1415)[2].y)

        local unplaced = iconsOn(pins, 1414)[1]
        x, y = translated(0.5, 0.5, 1411, 1414)
        test.assertEqual(x, unplaced.x)
        test.assertEqual(y, unplaced.y)
    end)

    test.test(profile .. ": Kalimdor and the Eastern Kingdoms have fixed spots on the world map", function()
        local world = fixtures.newEnvironment(profile)
        local pins = installMap(world.environment)
        installCoordinates(world.environment)
        local continents = profile == "Retail" and { kalimdor = 12, kingdoms = 13 }
            or { kalimdor = 1414, kingdoms = 1415 }
        local markers = {
            { area = continents.kalimdor, mapId = 947, display = "dots", people = { DOTS[2] } },
            { area = continents.kingdoms, mapId = 947, display = "dots", people = { DOTS[1] } },
        }
        local mapPins = buildPins(world, {}, markers)
        mapPins:Start()
        mapPins:Draw()

        local drawn = iconsOn(pins, 947)
        test.assertEqual(0.25, drawn[1].x)
        test.assertEqual(0.50, drawn[1].y)
        test.assertEqual(0.80, drawn[2].x)
        test.assertEqual(0.44, drawn[2].y)
    end)

    test.test(profile .. ": a world map marker is added on its continent, flagged to show on the world map", function()
        local world = fixtures.newEnvironment(profile)
        local pins = installMap(world.environment)
        installCoordinates(world.environment)
        world.environment.C_Map.GetMapInfo = function(mapId)
            return { mapID = mapId, mapType = mapId == 947 and 1 or 2 }
        end
        local markers = {
            { area = 1415, mapId = 947, display = "dots", people = { DOTS[1] } },
            { area = 113, mapId = 947, display = "dots", people = { DOTS[2] } },
        }
        local mapPins = buildPins(world, {}, markers)
        mapPins:Start()
        mapPins:Draw()

        test.assertEqual(0, #iconsOn(pins, 947))
        local drawn = worldIcons(pins)
        test.assertEqual(2, #drawn)
        test.assertEqual(1415, drawn[1].mapId)
        local x, y = unprojected(0.80, 0.44, 1415, 947)
        test.assertEqual(x, drawn[1].x)
        test.assertEqual(y, drawn[1].y)
        -- A continent without a fixed spot, at the middle of its guildmates.
        test.assertEqual(113, drawn[2].mapId)
        local wrenchX, wrenchY = translated(0.1, 0.2, 1453, 947)
        x, y = unprojected(wrenchX, wrenchY, 113, 947)
        test.assertEqual(x, drawn[2].x)
        test.assertEqual(y, drawn[2].y)

        -- Without coordinates to work back from: on the world map directly.
        world.environment.LibStub.libs["HereBeDragons-2.0"] = nil
        local direct = buildPins(world, {}, { markers[1] })
        direct:Start()
        direct:Draw()
        local onWorld = iconsOn(pins, 947)
        test.assertEqual(1, #onWorld)
        test.assertEqual(0.80, onWorld[1].x)
        test.assertEqual(0.44, onWorld[1].y)
        test.assertEqual(0, onWorld[1].showFlag)
    end)

    test.test(profile .. ": guildmates at the same spot on a zone map are moved apart, not combined", function()
        local world = fixtures.newEnvironment(profile)
        local pins = installMap(world.environment)
        local first = fixtures.snapshot(DOTS[1])
        local second = fixtures.snapshot(DOTS[2])
        second.mapId, second.x, second.y = first.mapId, first.x, first.y
        local third = fixtures.snapshot(DOTS[2])
        third.mapId, third.x, third.y = first.mapId, first.x + 0.005, first.y
        local mapPins = buildPins(world, { first, second, third })
        mapPins:Start()
        mapPins:Draw()

        -- A dot's width is a hundredth of the map when the map can't say.
        local drawn = iconsOn(pins, 1429)
        test.assertEqual(3, #drawn)
        test.assertEqual(0.4, drawn[1].x)
        test.assertEqual(0.4 + 0.01, drawn[2].x)
        test.assertEqual(0.6, drawn[2].y)
        test.assertEqual(0.405 + 2 * 0.01, drawn[3].x)

        -- A crowd fills rows of 8, going down.
        local crowd = {}
        local index
        for index = 1, 10 do
            local dot = fixtures.snapshot(DOTS[1])
            dot.key = "crowd" .. index
            table.insert(crowd, dot)
        end
        local crowded = buildPins(world, crowd)
        crowded:Start()
        crowded:Draw()
        drawn = {}
        for index = 1, #pins.icons do
            if pins.icons[index].ref == crowded then
                table.insert(drawn, pins.icons[index])
            end
        end
        test.assertEqual(10, #drawn)
        test.assertEqual(0.4 + 7 * 0.01, drawn[8].x)
        test.assertEqual(0.6, drawn[8].y)
        test.assertEqual(0.4, drawn[9].x)
        test.assertEqual(0.6 + 0.01, drawn[9].y)
        test.assertEqual(0.4 + 0.01, drawn[10].x)
        test.assertEqual(0.6 + 0.01, drawn[10].y)

        -- With the map's width known, a dot moves by its own width.
        world.environment.WorldMapFrame = { GetCanvas = function()
            return { GetWidth = function() return 1000 end }
        end }
        mapPins:Draw()
        drawn = iconsOn(pins, 1429)
        test.assertEqual(0.4 + 10 / 1000, drawn[2].x)
    end)

    test.test(profile .. ": only the open map's dots and markers are drawn, and none while the map is closed", function()
        local world = fixtures.newEnvironment(profile)
        local pins = installMap(world.environment)
        installCoordinates(world.environment)
        local worldMap = { shown = false, mapId = 1429 }
        function worldMap:IsShown() return self.shown end
        function worldMap:GetMapID() return self.mapId end
        function worldMap:HookScript(scriptName, hook) self[scriptName] = hook end
        world.environment.WorldMapFrame = worldMap
        local markers = { { area = 1429, mapId = 1415, display = "dots", people = { DOTS[1] } } }
        local mapPins = buildPins(world, { DOTS[1], DOTS[2] }, markers, { mapId = 1429 })
        mapPins:Start()
        mapPins:Draw()

        -- Closed: nothing on the world map, the minimap still drawn.
        test.assertEqual(0, #pins.icons)
        test.assertEqual(1, #pins.minimap)

        -- Opened on Elwynn: Elwynn's dot only.
        worldMap.shown = true
        worldMap.OnShow()
        test.assertEqual(1, #pins.icons)
        test.assertEqual(1429, pins.icons[1].mapId)

        -- On the continent: its marker only.
        worldMap.mapId = 1415
        mapPins:Draw()
        test.assertEqual(1, #pins.icons)
        test.assertEqual(1415, pins.icons[1].mapId)
        test.assertTrue(pins.icons[1].icon.marker ~= nil)
    end)

    test.test(profile .. ": while the world map is closed, only the minimap's guildmates are worked out", function()
        local world = fixtures.newEnvironment(profile)
        local pins = installMap(world.environment)
        local worldMap = { shown = false, mapId = 1429 }
        function worldMap:IsShown() return self.shown end
        function worldMap:GetMapID() return self.mapId end
        function worldMap:HookScript(scriptName, hook) self[scriptName] = hook end
        world.environment.WorldMapFrame = worldMap
        local addon = test.newAddon("Adapters/ClientProfile.lua", "Adapters/WoW.lua", "Adapters/MapPins.lua",
            "Core/LocationBoard.lua")
        local asked = { dots = 0, nearby = 0, markers = 0 }
        local mapPins = addon.MapPins.Create({
            client = addon.Compatibility.Create(world.environment),
            dots = function()
                asked.dots = asked.dots + 1
                return { DOTS[1], DOTS[2] }
            end,
            nearby = function(zone)
                asked.nearby = asked.nearby + 1
                test.assertEqual(1429, zone)
                return { DOTS[1] }
            end,
            markers = function()
                asked.markers = asked.markers + 1
                return {}
            end,
            zone = function()
                return 1429
            end,
        })
        mapPins:Start()

        mapPins:Draw()
        test.assertEqual(0, asked.dots, "no world map dots, so no roster dots")
        test.assertEqual(0, asked.markers)
        test.assertEqual(1, asked.nearby)
        test.assertEqual(1, #pins.minimap)
        test.assertEqual(0, #pins.icons)

        -- Opening the map draws everything at once.
        worldMap.shown = true
        worldMap.OnShow()
        test.assertEqual(1, asked.dots)
        test.assertEqual(1, asked.markers)
        test.assertEqual(1, #pins.icons)
    end)

    test.test(profile .. ": redraws asked for close together are drawn once", function()
        local world = fixtures.newEnvironment(profile)
        installMap(world.environment)
        local drawn = 0
        local mapPins, addon = buildPins(world, { DOTS[1] })
        local dots = mapPins.dots
        mapPins.dots = function()
            drawn = drawn + 1
            return dots()
        end
        mapPins:Start()

        mapPins:Refresh()
        test.assertEqual(1, drawn, "the first at once")
        mapPins:Refresh()
        mapPins:Refresh()
        mapPins:Refresh()
        test.assertEqual(1, drawn)
        fixtures.runTimers(world, 1)
        test.assertEqual(2, drawn, "the rest once")
        fixtures.runTimers(world, 5)
        test.assertEqual(2, drawn)
        test.assertEqual(0.5, addon.MapPins.BATCH_SECONDS)
    end)

    test.test(profile .. ": pointing at a zone or continent lists its guildmates on the map", function()
        local world = fixtures.newEnvironment(profile)
        installMap(world.environment)
        installCoordinates(world.environment)
        local cursor = { over = true, mapId = 1415, area = 1429 }
        local container = { name = "ScrollContainer" }
        function container:IsMouseOver() return cursor.over end
        function container:GetNormalizedCursorPosition() return 0.3, 0.4 end
        world.environment.WorldMapFrame = {
            ScrollContainer = container,
            GetMapID = function() return cursor.mapId end,
        }
        world.environment.C_Map.GetMapInfoAtPosition = function(mapId, x, y)
            test.assertEqual(cursor.mapId, mapId)
            test.assertEqual(0.3, x)
            test.assertEqual(0.4, y)
            return { mapID = cursor.area }
        end
        world.environment.C_Map.GetMapInfo = function(mapId)
            return { mapID = mapId, mapType = mapId == 947 and 1 or 2 }
        end
        local markers = {
            { area = 1429, mapId = 1415, display = "count", people = { DOTS[1], DOTS[2] } },
            { area = 1415, mapId = 947, display = "count", people = { DOTS[1], DOTS[2] } },
            { area = 1436, mapId = 1415, display = "dots", people = { DOTS[2] } },
        }
        local mapPins = buildPins(world, {}, markers)
        mapPins:Start()
        mapPins:Draw()
        local list = mapPins.areaList
        local function tick()
            mapPins.areaWatcher.scripts.OnUpdate(mapPins.areaWatcher, 0.2)
        end

        -- A zone on a continent map with several guildmates: listed at the
        -- map's right.
        tick()
        test.assertTrue(list.shown)
        test.assertEqual("Hammer (TheTool) (42)\nWrench (70)", list.text.text)
        test.assertEqual("RIGHT", list.point[1])
        test.assertEqual(container, list.point[2])

        -- A zone with one guildmate (their dot has a tooltip), a zone
        -- without guildmates, or the cursor off the map: nothing.
        cursor.area = 1436
        tick()
        test.assertFalse(list.shown)
        cursor.area = 1453
        tick()
        test.assertFalse(list.shown)
        cursor.area = 1429
        cursor.over = false
        tick()
        test.assertFalse(list.shown)

        -- A continent on the world map: under its title.
        cursor.over, cursor.mapId, cursor.area = true, 947, 1415
        tick()
        test.assertTrue(list.shown)
        test.assertEqual("Hammer (TheTool) (42)\nWrench (70)", list.text.text)
        test.assertEqual("TOP", list.point[1])
        test.assertEqual("CENTER", list.text.justify)

        -- Nothing listed once nobody's left there.
        table.remove(markers, 2)
        mapPins:Draw()
        tick()
        test.assertFalse(list.shown)
    end)

    test.test(profile .. ": guildmates outside the player's party are dimmed on every map", function()
        local world = fixtures.newEnvironment(profile)
        local pins = installMap(world.environment)
        installCoordinates(world.environment)
        local hammer = fixtures.snapshot(DOTS[1])
        local wrench = fixtures.snapshot(DOTS[2])
        wrench.mapId = 1429
        wrench.dimmed = true
        local outside = fixtures.snapshot(DOTS[2])
        outside.dimmed = true
        local markers = {
            { area = 1429, mapId = 1415, display = "dots", people = { hammer } },
            { area = 1436, mapId = 1415, display = "dots", people = { wrench } },
            { area = 1415, mapId = 947, display = "count", people = { outside, outside, outside, outside } },
        }
        local mapPins = buildPins(world, { hammer, wrench }, markers, { mapId = 1429 })
        mapPins:Start()
        mapPins:Draw()

        local zoneDots = iconsOn(pins, 1429)
        test.assertEqual(1, zoneDots[1].icon.alpha)
        test.assertEqual(DIM_ALPHA, zoneDots[2].icon.alpha)
        test.assertEqual(1, pins.minimap[1].icon.alpha)
        test.assertEqual(DIM_ALPHA, pins.minimap[2].icon.alpha)
        local zone = iconsOn(pins, 1415)[1].icon
        test.assertEqual(1, zone.dots[1].alpha)
        test.assertEqual(1, zone.badge.alpha)
        test.assertEqual(DIM_ALPHA, iconsOn(pins, 1415)[2].icon.dots[1].alpha)
        -- Nobody from the party: the whole count is dimmed.
        local continent = iconsOn(pins, 947)[1].icon
        test.assertEqual(DIM_ALPHA, continent.badge.alpha)
        test.assertEqual(DIM_ALPHA, continent.count.alpha)
    end)

    test.test(profile .. ": markers are redrawn when the world map changes maps", function()
        local world = fixtures.newEnvironment(profile)
        local pins = installMap(world.environment)
        installCoordinates(world.environment)
        local markers = {}
        world.environment.WorldMapFrame = { OnMapChanged = function() end }
        world.environment.hooksecurefunc = function(target, method, hook)
            local original = target[method]
            target[method] = function(...)
                original(...)
                hook(...)
            end
        end
        local mapPins = buildPins(world, {}, markers)
        mapPins:Start()
        mapPins:Draw()
        test.assertEqual(0, #pins.icons)

        table.insert(markers, { area = 1429, mapId = 1415, display = "dots", people = { DOTS[1] } })
        world.environment.WorldMapFrame:OnMapChanged()

        test.assertEqual(1, #iconsOn(pins, 1415))
    end)

    test.test(profile .. ": without the pins library the map stays off without errors", function()
        local world = fixtures.newEnvironment(profile, { missingLibraries = { "HereBeDragons-Pins-2.0" } })
        local mapPins = buildPins(world, DOTS)

        test.assertFalse(mapPins:Start())
        mapPins:Draw()
    end)
end

-- Whole add-on ---------------------------------------------------------------

-- Logs in a world on the shared channel as `playerName`, standing at `spot`
-- ({ mapID, x, y }) when given.
-- Delivers the channel's messages, then lets each world draw the map
-- redraws they asked for (see login).
local function deliver(channel)
    fixtures.deliver(channel)
    local index
    for index = 1, #channel.worlds do
        fixtures.runTimers(channel.worlds[index])
    end
end

local function login(profile, channel, playerName, spot, class, guild, prepare)
    local world = fixtures.newEnvironment(profile, { playerName = playerName, guild = guild })
    local pins = installMap(world.environment)
    world.pins = pins
    if prepare ~= nil then
        prepare(world.environment)
    end
    if spot ~= nil then
        world.zone.mapID = spot.mapID
        world.environment.C_Map.GetPlayerMapPosition = function(mapId)
            if mapId ~= world.zone.mapID then
                return nil
            end
            return { GetXY = function() return spot.x, spot.y end }
        end
        world.environment.UnitClass = function()
            return "Class", class, 1
        end
    end
    fixtures.joinChannel(channel, world)
    world.addon = fixtures.loadAddon(world)
    -- Map redraws asked for together are drawn once at the end of a short
    -- batch (MapPins.BATCH_SECONDS); here they end with the next timers run,
    -- so the clock stays on whole seconds.
    world.addon.MapPins.BATCH_SECONDS = 0
    fixtures.fire(world, "ADDON_LOADED", world.addonName)
    world.loggedIn = true
    fixtures.fire(world, "PLAYER_LOGIN")
    fixtures.fire(world, "PLAYER_ENTERING_WORLD")
    fixtures.fire(world, "GUILD_ROSTER_UPDATE")
    fixtures.runTimers(world)
    return world
end

local function locationMessages(world)
    local count = 0
    local index
    for index = 1, #world.sentMessages do
        local sent = world.sentMessages[index]
        local ok, message = world.environment.LibStub.libs["AceSerializer-3.0"]:Deserialize(sent.text)
        if ok and type(message) == "table" and message.t == "gm-loc" then
            count = count + 1
        end
    end
    return count
end

-- A group member's name as the game gives it: Forever gives only the
-- first name.
local function unitName(profile, fullName)
    if profile == "Forever" then
        return (string.match(fullName, "^(%S+)"))
    end
    return fullName
end

local function registerWholeAddonTests(profile)
    test.test(profile .. ": in the whole add-on, a guildmate sharing their location appears on the zone map", function()
        local channel = fixtures.newChannel()
        local guild = fixtures.GUILDS[profile]
        local sharerName = guild.members[3].name
        local viewer = login(profile, channel, nil)
        local sharer = login(profile, channel, sharerName, { mapID = 1429, x = 0.25, y = 0.5 }, "MAGE")

        test.assertEqual(1, locationMessages(sharer))
        test.assertEqual("BULK", sharer.sentMessages[#sharer.sentMessages].priority)
        deliver(channel)

        local icons = viewer.pins.icons
        test.assertEqual(1, #icons)
        test.assertEqual(1429, icons[1].mapId)
        test.assertEqual(0.25, icons[1].x)
        test.assertEqual(0.5, icons[1].y)
        -- The sharer never sees themselves.
        test.assertEqual(0, #sharer.pins.icons)

        -- Two minutes on, it goes out again.
        fixtures.runTimers(sharer, 60)
        test.assertEqual(1, locationMessages(sharer))
        fixtures.runTimers(sharer, 60)
        test.assertEqual(2, locationMessages(sharer))
    end)

    test.test(profile .. ": in the whole add-on, a guildmate's zone and continent get world map markers", function()
        local channel = fixtures.newChannel()
        local guild = fixtures.GUILDS[profile]
        local viewer = login(profile, channel, nil, nil, nil, nil, function(environment)
            installCoordinates(environment)
            environment.C_Map.GetMapInfo = treeMaps().GetMapInfo
        end)
        login(profile, channel, guild.members[3].name, { mapID = 1429, x = 0.25, y = 0.5 }, "MAGE")

        deliver(channel)

        local pins = viewer.pins
        test.assertEqual(1, #iconsOn(pins, 1429))
        local zone = iconsOn(pins, 1415)[1]
        local x, y = translated(0.25, 0.5, 1429, 1415)
        test.assertEqual(x, zone.x)
        test.assertEqual(y, zone.y)
        test.assertEqual(1, #zone.icon.marker.people)
        test.assertEqual("MAGE", zone.icon.marker.people[1].class)
        -- On the world map, at the Eastern Kingdoms' spot: added on the
        -- continent, at the point that shows there.
        local continent = worldIcons(pins)[1]
        local spotX, spotY = unprojected(0.80, 0.44, 1415, 947)
        test.assertEqual(1415, continent.mapId)
        test.assertEqual(spotX, continent.x)
        test.assertEqual(spotY, continent.y)
        test.assertEqual(1415, continent.icon.marker.area)
    end)

    test.test(profile .. ": in the whole add-on, online guildmates count on the world map from the roster's zone", function()
        local channel = fixtures.newChannel()
        local guild = fixtures.GUILDS[profile]
        -- The officer is online in the fixture zone (Ironforge or Dornogal),
        -- which sits on the Eastern Kingdoms here.
        local zoneId = profile == "Retail" and 2339 or 1455
        -- The viewer stands in that zone too.
        local function prepare(environment)
            installCoordinates(environment)
            local maps = treeMaps()
            environment.C_Map.GetMapInfo = function(mapId)
                if mapId == zoneId then
                    return { mapID = mapId, name = guild.members[1].zone, mapType = 3, parentMapID = 1415 }
                end
                return maps.GetMapInfo(mapId)
            end
            environment.C_Map.GetMapChildrenInfo = function()
                return { { mapID = zoneId, name = guild.members[1].zone, mapType = 3 } }
            end
        end
        local viewer = login(profile, channel, guild.members[3].name, { mapID = zoneId, x = 0.5, y = 0.5 }, "MAGE",
            nil, prepare)

        local pins = viewer.pins
        -- On the zone map, their own dot at the zone's center; never on
        -- the minimap.
        local own = iconsOn(pins, zoneId)
        test.assertEqual(1, #own)
        test.assertEqual(0.5, own[1].x)
        test.assertEqual(0.5, own[1].y)
        test.assertTrue(own[1].icon.dot.fromRoster)
        test.assertEqual("WARRIOR", own[1].icon.dot.class)
        own[1].icon.scripts.OnEnter(own[1].icon)
        local tooltip = viewer.environment.GameTooltip.lines[1]
        test.assertEqual(" (exact location unknown)", string.sub(tooltip, -#" (exact location unknown)"))
        test.assertEqual(0, #pins.minimap)
        local zone = iconsOn(pins, 1415)[1]
        test.assertEqual(translated(0.5, 0.5, zoneId, 1415), zone.x)
        local people = zone.icon.marker.people
        test.assertEqual(1, #people)
        test.assertTrue(people[1].fromRoster)
        test.assertEqual("WARRIOR", people[1].class)
        test.assertEqual(guild.members[1].level, people[1].level)
        test.assertEqual(1, #worldIcons(pins))

        -- Once the officer shares a position, that replaces the roster's.
        local officer = login(profile, channel, guild.members[1].name, { mapID = 1429, x = 0.25, y = 0.5 }, "WARRIOR")
        test.assertEqual(1, locationMessages(officer))
        deliver(channel)
        test.assertEqual(1, #iconsOn(pins, 1429))
        test.assertEqual(0, #iconsOn(pins, zoneId))
        people = iconsOn(pins, 1415)[1].icon.marker.people
        test.assertEqual(1, #people)
        test.assertEqual(nil, people[1].fromRoster)
    end)

    -- Whispers the sharer sent.
    local function whispers(world)
        local found = {}
        local index
        for index = 1, #world.sentMessages do
            if world.sentMessages[index].distribution == "WHISPER" then
                table.insert(found, world.sentMessages[index])
            end
        end
        return found
    end

    test.test(profile .. ": by default, same-zone guildmates get no whispers, only the 2-minute broadcast",
        function()
            local channel = fixtures.newChannel()
            local guild = fixtures.GUILDS[profile]
            local viewer = login(profile, channel, nil, { mapID = 1429, x = 0.5, y = 0.5 }, "WARRIOR")
            local spot = { mapID = 1429, x = 0.25, y = 0.5 }
            local sharer = login(profile, channel, guild.members[3].name, spot, "MAGE")
            deliver(channel)
            local broadcasts = locationMessages(sharer)

            spot.x = 0.75
            fixtures.runTimers(sharer, 60)
            test.assertEqual(0, #whispers(sharer))
            test.assertEqual(0, #whispers(viewer))
            test.assertEqual(broadcasts, locationMessages(sharer), "nothing more within the 2 minutes")

            fixtures.runTimers(sharer, 60)
            test.assertEqual(broadcasts + 1, locationMessages(sharer), "the 2-minute broadcast")
            test.assertEqual(0, #whispers(sharer))
        end)

    test.test(profile .. ": in the whole add-on, a guildmate in the same zone hears updates every 10 seconds", function()
        local channel = fixtures.newChannel()
        local guild = fixtures.GUILDS[profile]
        local viewer = login(profile, channel, nil, { mapID = 1429, x = 0.5, y = 0.5 }, "WARRIOR")
        local spot = { mapID = 1429, x = 0.25, y = 0.5 }
        local sharer = login(profile, channel, guild.members[3].name, spot, "MAGE")
        sharer.addon.LocationScheduler.NEAR_ENABLED = true
        deliver(channel)
        test.assertEqual(0, #whispers(sharer))

        spot.x = 0.75
        -- The tick already set (every 30 seconds) asks next; from then on
        -- it asks every 5.
        fixtures.runTimers(sharer, sharer.addon.LocationScheduler.TICK_SECONDS)
        local sent = whispers(sharer)
        test.assertEqual(1, #sent)
        test.assertEqual(guild.members[1].name, sent[1].recipient)
        test.assertEqual("BULK", sent[1].priority)
        -- Not yet time for the guild broadcast.
        test.assertEqual(1, locationMessages(sharer))
        deliver(channel)
        test.assertEqual(0.75, viewer.pins.icons[1].x)
        -- In the same zone, so on the minimap too.
        test.assertEqual(1, #viewer.pins.minimap)
        test.assertEqual(0.75, viewer.pins.minimap[1].x)

        fixtures.runTimers(sharer, 5)
        test.assertEqual(1, #whispers(sharer))
        fixtures.runTimers(sharer, 5)
        test.assertEqual(2, #whispers(sharer))
    end)

    test.test(profile .. ": in the whole add-on, a crowded zone gets one gm-near over the guild, not whispers",
        function()
            local channel = fixtures.newChannel()
            local guild = fixtures.GUILDS[profile]
            local viewer = login(profile, channel, nil, { mapID = 1429, x = 0.5, y = 0.5 }, "WARRIOR")
            local spot = { mapID = 1429, x = 0.25, y = 0.5 }
            local sharer = login(profile, channel, guild.members[3].name, spot, "MAGE")
            deliver(channel)
            -- The test guild is small, so one guildmate nearby counts as a crowd.
            sharer.addon.LocationScheduler.NEAR_GUILD_MIN = 1
            sharer.addon.LocationScheduler.NEAR_ENABLED = true

            spot.x = 0.75
            fixtures.runTimers(sharer, sharer.addon.LocationScheduler.TICK_SECONDS)
            test.assertEqual(0, #whispers(sharer))
            local last = sharer.sentMessages[#sharer.sentMessages]
            test.assertEqual("GUILD", last.distribution)
            local _, message = sharer.environment.LibStub.libs["AceSerializer-3.0"]:Deserialize(last.text)
            test.assertEqual("gm-near", message.t)
            -- Heard over the guild like any location.
            deliver(channel)
            test.assertEqual(0.75, viewer.pins.icons[1].x)
        end)

    -- The location messages of type `kind` the world sent.
    local function sentOfType(world, kind)
        local count = 0
        local index
        for index = 1, #world.sentMessages do
            local ok, message = world.environment.LibStub.libs["AceSerializer-3.0"]
                :Deserialize(world.sentMessages[index].text)
            if ok and type(message) == "table" and message.t == kind then
                count = count + 1
            end
        end
        return count
    end

    test.test(profile .. ": in the whole add-on, turning sharing off hides the player's dot for everyone", function()
        local channel = fixtures.newChannel()
        local guild = fixtures.GUILDS[profile]
        local viewer = login(profile, channel, nil, { mapID = 1429, x = 0.5, y = 0.5 }, "WARRIOR")
        local sharer = login(profile, channel, guild.members[3].name, { mapID = 1429, x = 0.25, y = 0.5 }, "MAGE")
        deliver(channel)
        test.assertEqual(1, #viewer.pins.icons)

        test.assertTrue(sharer.addon.settings:Set("shareLocation", false))
        test.assertEqual(1, sentOfType(sharer, "gm-hide"))
        deliver(channel)
        test.assertEqual(0, #viewer.pins.icons)
        test.assertEqual(0, #viewer.pins.minimap)

        -- Nothing more while it's off: no broadcasts, no whispers.
        fixtures.runTimers(sharer, 300)
        test.assertEqual(1, sentOfType(sharer, "gm-hide"))
        test.assertEqual(1, sentOfType(sharer, "gm-loc"))
        test.assertEqual(0, sentOfType(sharer, "gm-near"))

        test.assertTrue(sharer.addon.settings:Set("shareLocation", true))
        fixtures.runTimers(sharer, 5)
        test.assertEqual(2, sentOfType(sharer, "gm-loc"))
        deliver(channel)
        test.assertEqual(1, #viewer.pins.icons)
    end)

    test.test(profile .. ": in the whole add-on, entering an instance hides the player until they leave", function()
        local channel = fixtures.newChannel()
        local guild = fixtures.GUILDS[profile]
        local viewer = login(profile, channel, nil, { mapID = 1429, x = 0.5, y = 0.5 }, "WARRIOR")
        local sharer = login(profile, channel, guild.members[3].name, { mapID = 1429, x = 0.25, y = 0.5 }, "MAGE")
        deliver(channel)
        test.assertEqual(1, #viewer.pins.icons)

        -- Entering or leaving an instance is a zone change.
        sharer.inInstance = "party"
        fixtures.fire(sharer, "ZONE_CHANGED_NEW_AREA")
        test.assertEqual(1, sentOfType(sharer, "gm-hide"))
        deliver(channel)
        test.assertEqual(0, #viewer.pins.icons)

        fixtures.runTimers(sharer, 300)
        test.assertEqual(1, sentOfType(sharer, "gm-hide"))
        test.assertEqual(1, sentOfType(sharer, "gm-loc"))
        test.assertEqual(0, sentOfType(sharer, "gm-near"))

        sharer.inInstance = nil
        fixtures.fire(sharer, "ZONE_CHANGED_NEW_AREA")
        test.assertEqual(2, sentOfType(sharer, "gm-loc"))
        deliver(channel)
        test.assertEqual(1, #viewer.pins.icons)
    end)

    test.test(profile .. ": in the whole add-on, nothing is sent while the player is busy", function()
        local channel = fixtures.newChannel()
        local guild = fixtures.GUILDS[profile]
        login(profile, channel, nil, { mapID = 1429, x = 0.5, y = 0.5 }, "WARRIOR")
        local sharer = login(profile, channel, guild.members[3].name, { mapID = 1429, x = 0.25, y = 0.5 }, "MAGE")
        deliver(channel)

        local inCombat = true
        sharer.environment.InCombatLockdown = function()
            return inCombat
        end
        fixtures.runTimers(sharer, 300)
        test.assertEqual(1, sentOfType(sharer, "gm-loc"))
        test.assertEqual(0, sentOfType(sharer, "gm-near"))
        -- Turning sharing off waits too.
        test.assertTrue(sharer.addon.settings:Set("shareLocation", false))
        test.assertEqual(0, sentOfType(sharer, "gm-hide"))

        inCombat = false
        fixtures.fire(sharer, "PLAYER_REGEN_ENABLED")
        fixtures.runTimers(sharer, 1)
        test.assertEqual(1, sentOfType(sharer, "gm-hide"))
    end)

    test.test(profile .. ": in the whole add-on, a scan's adoption and note handling wait out combat and instances",
        function()
            local channel = fixtures.newChannel()
            local guild = fixtures.GUILDS[profile]
            -- An officer, caught up, so adoption has work to queue.
            local sharer = login(profile, channel, guild.members[1].name, { mapID = 1429, x = 0.25, y = 0.5 },
                "WARRIOR")
            local tail = sharer.addon.scanTail
            local perf = sharer.addon.PerfCounters
            local before = perf.Get("tailsDeferred")
            local cardSync = sharer.addon.cardSync
            cardSync.caughtUp = true
            local queued = 0
            local realQueue = cardSync.Queue
            cardSync.Queue = function(self, job)
                queued = queued + 1
                return realQueue(self, job)
            end

            local inCombat = true
            sharer.environment.InCombatLockdown = function()
                return inCombat
            end
            tail.run()
            tail.run()
            test.assertEqual("combat", tail.held)
            test.assertEqual(before + 1, perf.Get("tailsDeferred"), "one pending run however many scans finish")
            test.assertEqual(0, queued, "no adoption work while held")

            -- Combat ends inside an instance: still held until it's left.
            sharer.inInstance = "party"
            inCombat = false
            fixtures.fire(sharer, "PLAYER_REGEN_ENABLED")
            test.assertEqual("instance", tail.held)
            test.assertEqual(0, queued)
            sharer.inInstance = nil
            fixtures.fire(sharer, "ZONE_CHANGED_NEW_AREA")
            test.assertEqual(nil, tail.held)
            test.assertEqual(before + 1, perf.Get("tailsDeferred"))
            test.assertEqual(1, queued, "the held adoption ran once on leaving")
            -- Another resume event doesn't run it again.
            fixtures.fire(sharer, "PLAYER_REGEN_ENABLED")
            fixtures.fire(sharer, "ZONE_CHANGED_NEW_AREA")
            fixtures.runTimers(sharer, 1)
            test.assertEqual(1, queued)

            -- GUILD_RANKS_UPDATE clears the rank memo.
            sharer.addon.officerAuthority.memo[7] = { view = true, listen = true }
            fixtures.fire(sharer, "GUILD_RANKS_UPDATE")
            test.assertEqual(nil, sharer.addon.officerAuthority.memo[7])
        end)

    test.test(profile .. ": in the whole add-on, the location timer asks every 30 seconds, not every 5", function()
        local channel = fixtures.newChannel()
        local guild = fixtures.GUILDS[profile]
        local sharer = login(profile, channel, guild.members[3].name, { mapID = 1429, x = 0.25, y = 0.5 }, "MAGE")
        -- Logging in is a zone change too, asked again 10 seconds later.
        fixtures.runTimers(sharer, 15)
        local asked = 0
        local position = sharer.environment.C_Map.GetPlayerMapPosition
        sharer.environment.C_Map.GetPlayerMapPosition = function(...)
            asked = asked + 1
            return position(...)
        end

        fixtures.runTimers(sharer, 14)
        test.assertEqual(0, asked, "nothing asked before the next 30-second tick")
        fixtures.runTimers(sharer, 1)
        test.assertTrue(asked > 0, "asked at 30 seconds")
        -- The 2-minute broadcast still goes out on time.
        local sent = locationMessages(sharer)
        fixtures.runTimers(sharer, 90)
        test.assertEqual(sent + 1, locationMessages(sharer))
    end)

    test.test(profile .. ": in the whole add-on, a zone change inside the 10-second gap goes out once it ends",
        function()
            local channel = fixtures.newChannel()
            local guild = fixtures.GUILDS[profile]
            local sharer = login(profile, channel, guild.members[3].name, { mapID = 1429, x = 0.25, y = 0.5 },
                "MAGE")
            test.assertEqual(1, locationMessages(sharer))

            fixtures.runTimers(sharer, 3)
            sharer.zone.mapID = 1453
            fixtures.fire(sharer, "ZONE_CHANGED_NEW_AREA")
            test.assertEqual(1, locationMessages(sharer), "held within the gap")
            fixtures.runTimers(sharer, sharer.addon.LocationScheduler.MIN_GAP_SECONDS)

            test.assertEqual(2, locationMessages(sharer), "sent once the gap ended")
        end)

    test.test(profile .. ": in the whole add-on, a guildmate's dot clears 5 minutes without an update, within a tick",
        function()
        local channel = fixtures.newChannel()
        local guild = fixtures.GUILDS[profile]
        local viewer = login(profile, channel, nil, { mapID = 1429, x = 0.5, y = 0.5 }, "WARRIOR")
        login(profile, channel, guild.members[3].name, { mapID = 1429, x = 0.25, y = 0.5 }, "MAGE")
        deliver(channel)
        test.assertEqual(1, #viewer.pins.icons)

        -- The sharer's updates stop arriving.
        fixtures.runTimers(viewer, 295)
        test.assertEqual(1, #viewer.pins.icons)
        fixtures.runTimers(viewer, viewer.addon.LocationScheduler.TICK_SECONDS + 5)
        test.assertEqual(0, #viewer.pins.icons)
        test.assertEqual(0, #viewer.pins.minimap)
    end)

    test.test(profile .. ": in the whole add-on, a guildmate the roster shows offline or gone leaves the map", function()
        local guild = fixtures.GUILDS[profile]
        local kinds = { "offline", "gone" }
        local index
        for index = 1, #kinds do
            local channel = fixtures.newChannel()
            local viewer = login(profile, channel, nil, { mapID = 1429, x = 0.5, y = 0.5 }, "WARRIOR")
            local sharer = login(profile, channel, guild.members[3].name, { mapID = 1429, x = 0.25, y = 0.5 },
                "MAGE")
            deliver(channel)
            test.assertEqual(1, #viewer.pins.icons, kinds[index])

            if kinds[index] == "offline" then
                viewer.guild.members[3].online = false
            else
                table.remove(viewer.guild.members, 3)
            end
            fixtures.fire(viewer, "GUILD_ROSTER_UPDATE")
            fixtures.runTimers(viewer, 1)
            test.assertEqual(0, #viewer.pins.icons, kinds[index])

            -- And it gets no more whispers from the viewer.
            fixtures.runTimers(viewer, 10)
            local whispered = 0
            local sent
            for _, sent in ipairs(viewer.sentMessages) do
                if sent.distribution == "WHISPER" and sent.recipient == sharer.playerName then
                    whispered = whispered + 1
                end
            end
            test.assertEqual(0, whispered, kinds[index])
        end
    end)

    test.test(profile .. ": in the whole add-on, a guildmate who logs off gets no more whispers, before the roster says so",
        function()
            local guild = fixtures.GUILDS[profile]
            local function whispersTo(world, name)
                local count = 0
                local sent
                for _, sent in ipairs(world.sentMessages) do
                    if sent.distribution == "WHISPER" and sent.recipient == name then
                        count = count + 1
                    end
                end
                return count
            end
            local kinds = { "notFound", "offline" }
            local index
            for index = 1, #kinds do
                local filters = {}
                local channel = fixtures.newChannel()
                local viewer = login(profile, channel, nil, { mapID = 1429, x = 0.5, y = 0.5 }, "WARRIOR", nil,
                    function(environment)
                        environment.ChatFrame_AddMessageEventFilter = function(event, filter)
                            filters[event] = filters[event] or {}
                            table.insert(filters[event], filter)
                        end
                    end)
                viewer.addon.LocationScheduler.NEAR_ENABLED = true
                -- The roster shows the sharer online (a whisper to someone it shows
                -- offline is held back).
                viewer.guild.members[3].online = true
                fixtures.fire(viewer, "GUILD_ROSTER_UPDATE")
                local sharer = login(profile, channel, guild.members[3].name, { mapID = 1429, x = 0.25, y = 0.5 },
                    "MAGE")
                deliver(channel)
                fixtures.runTimers(viewer, 10)
                local whispered = whispersTo(viewer, sharer.playerName)
                test.assertTrue(whispered > 0, kinds[index])
                local function hidden(message)
                    local filter
                    for _, filter in ipairs(filters.CHAT_MSG_SYSTEM or {}) do
                        if filter(nil, "CHAT_MSG_SYSTEM", message, "") == true then
                            return true
                        end
                    end
                    return false
                end

                -- The sharer logs off; the viewer's roster still shows them
                -- online.
                local message = kinds[index] == "notFound"
                    and "No player named '" .. sharer.playerName .. "' is currently playing."
                    or sharer.playerName .. " has gone offline."
                if kinds[index] == "notFound" then
                    -- The game's answer to the add-on's whisper stays out of chat.
                    test.assertTrue(hidden(message))
                end
                fixtures.fire(viewer, "CHAT_MSG_SYSTEM", message)
                test.assertEqual(0, #viewer.pins.icons, kinds[index])
                fixtures.runTimers(viewer, 60)
                test.assertEqual(whispered, whispersTo(viewer, sharer.playerName), kinds[index])

                -- The same line for someone the add-on didn't whisper still
                -- shows, as does the offline notice.
                test.assertFalse(hidden("No player named 'Stranger' is currently playing."))
                test.assertFalse(hidden(sharer.playerName .. " has gone offline."))
            end
        end)

    test.test(profile .. ": in the whole add-on, system lines aren't looked at unless the add-on whispered lately",
        function()
            local filters = {}
            local checked = 0
            local channel = fixtures.newChannel()
            local viewer = login(profile, channel, nil, { mapID = 1429, x = 0.5, y = 0.5 }, "WARRIOR", nil,
                function(environment)
                    environment.ChatFrame_AddMessageEventFilter = function(event, filter)
                        filters[event] = filters[event] or {}
                        table.insert(filters[event], filter)
                    end
                    environment.issecretvalue = function()
                        checked = checked + 1
                        return false
                    end
                end)
            local function hidden(message)
                local filter
                for _, filter in ipairs(filters.CHAT_MSG_SYSTEM or {}) do
                    if filter(nil, "CHAT_MSG_SYSTEM", message, "") == true then
                        return true
                    end
                end
                return false
            end

            checked = 0
            test.assertFalse(hidden("No player named 'Stranger' is currently playing."))
            test.assertEqual(0, checked, "nothing whispered: the line isn't even checked")

            test.assertTrue(viewer.addon.comm:Whisper({ t = "gm-near" }, "Stranger"))
            test.assertTrue(hidden("No player named 'Stranger' is currently playing."))
            fixtures.runTimers(viewer, viewer.addon.WhisperGate.WHISPER_ANSWER_SECONDS + 1)
            checked = 0
            test.assertFalse(hidden("No player named 'Stranger' is currently playing."))
            test.assertEqual(0, checked, "the whisper is long past")
        end)

    test.test(profile .. ": /agf probe whispers counts what was sent, held back and hidden, and shows a typed whisper's line",
        function()
            local channel = fixtures.newChannel()
            local viewer = login(profile, channel, nil, { mapID = 1429, x = 0.5, y = 0.5 }, "WARRIOR")
            local comm = viewer.addon.comm
            test.assertTrue(comm:WhisperLfg({ t = "lfg-ask" }, "Stranger"))
            fixtures.fire(viewer, "CHAT_MSG_SYSTEM", "No player named 'Stranger' is currently playing.")
            fixtures.fire(viewer, "CHAT_MSG_SYSTEM", "No player named 'Typed' is currently playing.")
            -- The game said Stranger isn't playing: they're held back now.
            test.assertFalse(comm:WhisperLfg({ t = "lfg-ask" }, "Stranger"))

            viewer.messages = {}
            fixtures.slash(viewer, "probe whispers")
            local printed = table.concat(viewer.messages, "\n")
            test.assertContains(printed, "1 sent, 1 held back as offline, 0 dropped after an error, 0 parts purged")
            test.assertContains(printed, "1 hidden, 1 shown")
            test.assertContains(printed, "Hidden Stranger: without a realm, 0 s after our last part, whispered by lfg-ask.")
            test.assertContains(printed, "Shown Typed: without a realm, not ours.")
        end)

    test.test(profile .. ": in the whole add-on, a party member gets no dot and others outside it are dimmed", function()
        local channel = fixtures.newChannel()
        local guild = fixtures.GUILDS[profile]
        local viewer = login(profile, channel, nil, { mapID = 1429, x = 0.5, y = 0.5 }, "WARRIOR", nil,
            function(environment)
                installCoordinates(environment)
                environment.C_Map.GetMapInfo = treeMaps().GetMapInfo
            end)
        login(profile, channel, guild.members[3].name, { mapID = 1429, x = 0.25, y = 0.5 }, "MAGE")
        deliver(channel)
        local pins = viewer.pins
        test.assertEqual(1, iconsOn(pins, 1429)[1].icon.alpha)

        -- In a party without the sharer: still drawn, dimmed.
        local environment = viewer.environment
        local units = { player = guild.members[1].name, party1 = "Stranger" }
        environment.IsInGroup = function() return true end
        environment.IsInRaid = function() return false end
        environment.UnitExists = function(unit) return units[unit] ~= nil end
        environment.UnitName = function(unit) return units[unit] end
        fixtures.fire(viewer, "GROUP_ROSTER_UPDATE")
        fixtures.runTimers(viewer)
        test.assertEqual(DIM_ALPHA, iconsOn(pins, 1429)[1].icon.alpha)
        test.assertEqual(DIM_ALPHA, pins.minimap[1].icon.alpha)

        -- The sharer joins the party: no dot on the zone map or minimap,
        -- but still counted, undimmed, in the continent and world markers.
        units.party1 = unitName(profile, guild.members[3].name)
        fixtures.fire(viewer, "GROUP_ROSTER_UPDATE")
        fixtures.runTimers(viewer)
        test.assertEqual(0, #iconsOn(pins, 1429))
        test.assertEqual(0, #pins.minimap)
        local zone = iconsOn(pins, 1415)[1].icon
        test.assertEqual(1, #zone.marker.people)
        test.assertEqual(1, zone.badge.alpha)
        test.assertEqual(1, #worldIcons(pins)[1].icon.marker.people)

        -- Leaving the party brings the dot back at once, undimmed.
        environment.IsInGroup = function() return false end
        units.party1 = nil
        fixtures.fire(viewer, "GROUP_ROSTER_UPDATE")
        fixtures.runTimers(viewer)
        test.assertEqual(1, #iconsOn(pins, 1429))
        test.assertEqual(1, iconsOn(pins, 1429)[1].icon.alpha)
        test.assertEqual(1, #pins.minimap)
    end)

    test.test(profile .. ": in the whole add-on, a raid member in any subgroup gets no dot", function()
        local channel = fixtures.newChannel()
        local guild = fixtures.GUILDS[profile]
        local viewer = login(profile, channel, nil, { mapID = 1429, x = 0.5, y = 0.5 }, "WARRIOR")
        login(profile, channel, guild.members[3].name, { mapID = 1429, x = 0.25, y = 0.5 }, "MAGE")
        deliver(channel)
        local pins = viewer.pins

        -- A party with the sharer...
        local environment = viewer.environment
        local raid = false
        local units = { player = guild.members[1].name, party1 = unitName(profile, guild.members[3].name) }
        environment.IsInGroup = function() return true end
        environment.IsInRaid = function() return raid end
        environment.UnitExists = function(unit) return units[unit] ~= nil end
        environment.UnitName = function(unit) return units[unit] end
        environment.UnitIsUnit = function(unit, other)
            return units[unit] ~= nil and units[unit] == units[other]
        end
        fixtures.fire(viewer, "GROUP_ROSTER_UPDATE")
        fixtures.runTimers(viewer)
        test.assertEqual(0, #iconsOn(pins, 1429))

        -- ...converted to a raid, the sharer in another subgroup: the game
        -- gives party units for the player's own subgroup only.
        raid = true
        units = { player = guild.members[1].name, raid1 = guild.members[1].name, raid2 = "Stranger",
            raid7 = unitName(profile, guild.members[3].name) }
        fixtures.fire(viewer, "GROUP_ROSTER_UPDATE")
        fixtures.runTimers(viewer)
        test.assertEqual(0, #iconsOn(pins, 1429))
        test.assertEqual(0, #pins.minimap)

        -- The sharer leaves the raid: drawn again, dimmed.
        units.raid7 = nil
        fixtures.fire(viewer, "GROUP_ROSTER_UPDATE")
        fixtures.runTimers(viewer)
        test.assertEqual(1, #iconsOn(pins, 1429))
        test.assertEqual(DIM_ALPHA, iconsOn(pins, 1429)[1].icon.alpha)
    end)

    test.test(profile .. ": in the whole add-on, turning showing off clears every guildmate pin", function()
        local channel = fixtures.newChannel()
        local guild = fixtures.GUILDS[profile]
        local viewer = login(profile, channel, nil, { mapID = 1429, x = 0.5, y = 0.5 }, "WARRIOR")
        login(profile, channel, guild.members[3].name, { mapID = 1429, x = 0.25, y = 0.5 }, "MAGE")
        deliver(channel)
        test.assertEqual(1, #viewer.pins.minimap)

        test.assertTrue(viewer.addon.settings:Set("showGuildMap", false))

        fixtures.runTimers(viewer)
        test.assertEqual(0, #viewer.pins.icons)
        test.assertEqual(0, #viewer.pins.minimap)
        test.assertFalse(viewer.database.guildMap.show)

        test.assertTrue(viewer.addon.settings:Set("showGuildMap", true))

        fixtures.runTimers(viewer)
        test.assertEqual(1, #viewer.pins.icons)
    end)

    test.test(profile .. ": in the whole add-on, when whispers fail the guild broadcast goes on", function()
        local channel = fixtures.newChannel()
        local guild = fixtures.GUILDS[profile]
        login(profile, channel, nil, { mapID = 1429, x = 0.5, y = 0.5 }, "WARRIOR")
        local sharer = login(profile, channel, guild.members[3].name, { mapID = 1429, x = 0.25, y = 0.5 }, "MAGE")
        deliver(channel)
        sharer.whisperFails = true

        fixtures.runTimers(sharer, 5)
        sharer.whisperFails = false
        fixtures.runTimers(sharer, 30)
        test.assertEqual(0, #whispers(sharer))
        fixtures.runTimers(sharer, 90)
        test.assertEqual(2, locationMessages(sharer))
    end)

    test.test(profile .. ": in the whole add-on, locations from outside the guild are ignored", function()
        local channel = fixtures.newChannel()
        local viewer = login(profile, channel, nil)
        -- In the stranger's own roster, but not in the viewer's.
        local stranger = profile == "Retail" and "Stranger-Area52" or "Strange Person"
        local theirGuild = fixtures.snapshot(fixtures.GUILDS[profile])
        table.insert(theirGuild.members, { name = stranger, class = "MAGE", level = 30, rank = 4,
            rankName = "Initiate", online = true, zone = "Elwynn Forest" })
        local outsider = login(profile, channel, stranger, { mapID = 1429, x = 0.25, y = 0.5 }, "MAGE", theirGuild)
        test.assertEqual(1, locationMessages(outsider))

        deliver(channel)

        test.assertEqual(0, #viewer.pins.icons)
    end)
end

local index
for index = 1, #fixtures.PROFILES do
    registerProfileTests(fixtures.PROFILES[index])
    registerWholeAddonTests(fixtures.PROFILES[index])
end
