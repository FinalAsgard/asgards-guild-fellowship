local _, addon = ...

-- A zone's level range, for questing listings. The game's own range where
-- the client has one; else the range in the client's table below; else the
-- party's lowest to highest level, MARGIN levels wider each way. The range
-- says where it came from, and `/agf probe lfg` reports it. Pure: the
-- game's range and the levels are handed in.
local ZoneLevels = {
    MARGIN = 5,
    GAME = "game",
    TABLE = "table",
    FALLBACK = "fallback",
}
addon.ZoneLevels = ZoneLevels

local function range(minLevel, maxLevel)
    return { minLevel = minLevel, maxLevel = maxLevel }
end

-- Per-client zone ranges, by client profile id and zone name as the client
-- shows it, filled by hand from the in-game world map (no scraping). WoW
-- Forever's vanilla zones; checked in game with `/agf probe lfg`. Retail's
-- client has its own data, so its table is only for gaps. Cities have no
-- range, so they aren't here.
ZoneLevels.TABLES = {
    forever = {
        ["Dun Morogh"] = range(1, 10),
        ["Durotar"] = range(1, 10),
        ["Elwynn Forest"] = range(1, 10),
        ["Mulgore"] = range(1, 10),
        ["Teldrassil"] = range(1, 10),
        ["Tirisfal Glades"] = range(1, 10),
        ["Darkshore"] = range(10, 20),
        ["Loch Modan"] = range(10, 20),
        ["Silverpine Forest"] = range(10, 20),
        ["Westfall"] = range(10, 20),
        ["The Barrens"] = range(10, 25),
        ["Redridge Mountains"] = range(15, 25),
        ["Stonetalon Mountains"] = range(15, 27),
        ["Ashenvale"] = range(18, 30),
        ["Duskwood"] = range(20, 30),
        ["Hillsbrad Foothills"] = range(20, 30),
        ["Wetlands"] = range(20, 30),
        ["Thousand Needles"] = range(25, 35),
        ["Alterac Mountains"] = range(30, 40),
        ["Arathi Highlands"] = range(30, 40),
        ["Desolace"] = range(30, 40),
        ["Stranglethorn Vale"] = range(30, 45),
        ["Badlands"] = range(35, 45),
        ["Dustwallow Marsh"] = range(35, 45),
        ["Swamp of Sorrows"] = range(35, 45),
        ["Feralas"] = range(40, 50),
        ["The Hinterlands"] = range(40, 50),
        ["Tanaris"] = range(40, 50),
        ["Searing Gorge"] = range(43, 50),
        ["Azshara"] = range(45, 55),
        ["Blasted Lands"] = range(45, 55),
        ["Felwood"] = range(48, 55),
        ["Un'Goro Crater"] = range(48, 55),
        ["Burning Steppes"] = range(50, 58),
        ["Western Plaguelands"] = range(51, 58),
        ["Eastern Plaguelands"] = range(53, 60),
        ["Deadwind Pass"] = range(55, 60),
        ["Silithus"] = range(55, 60),
        ["Winterspring"] = range(55, 60),
    },
    retail = {},
}

local function isLevel(value)
    return type(value) == "number" and value >= 1 and value == math.floor(value)
end

local function usable(levels)
    return type(levels) == "table" and isLevel(levels.minLevel) and isLevel(levels.maxLevel)
        and levels.minLevel <= levels.maxLevel
end

-- The table's range for zone `name` on client `clientId` ({ minLevel,
-- maxLevel }, a copy), or nil when the table has none.
function ZoneLevels.Table(clientId, name)
    local found = type(name) == "string" and (ZoneLevels.TABLES[clientId] or {})[name] or nil
    if found == nil then
        return nil
    end
    return range(found.minLevel, found.maxLevel)
end

-- `zones` ({ name, minLevel?, maxLevel? }, the editor's zone list) with
-- the table's range given to each zone the game gave none, changed in
-- place and returned.
function ZoneLevels.Fill(clientId, zones)
    local index
    for index = 1, #(type(zones) == "table" and zones or {}) do
        local zone = zones[index]
        if type(zone) == "table" and not usable(zone) then
            local found = ZoneLevels.Table(clientId, zone.name)
            if found ~= nil then
                zone.minLevel, zone.maxLevel = found.minLevel, found.maxLevel
            end
        end
    end
    return zones
end

-- The range for a zone: { minLevel, maxLevel, source }, from `game` ({
-- minLevel, maxLevel } as the client reports it, or nil) when it's usable,
-- else from `table` (the zone's ZoneLevels.Table range, or nil), else from
-- the party's `levels` (a list). Nil when none says anything.
function ZoneLevels.For(game, levels, table_)
    if usable(game) then
        return { minLevel = game.minLevel, maxLevel = game.maxLevel, source = ZoneLevels.GAME }
    end
    if usable(table_) then
        return { minLevel = table_.minLevel, maxLevel = table_.maxLevel, source = ZoneLevels.TABLE }
    end
    local lowest, highest
    local index
    for index = 1, #(type(levels) == "table" and levels or {}) do
        local level = levels[index]
        if isLevel(level) then
            lowest = math.min(lowest or level, level)
            highest = math.max(highest or level, level)
        end
    end
    if lowest == nil then
        return nil
    end
    return {
        minLevel = math.max(1, lowest - ZoneLevels.MARGIN),
        maxLevel = highest + ZoneLevels.MARGIN,
        source = ZoneLevels.FALLBACK,
    }
end
