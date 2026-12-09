local _, addon = ...

-- The capital cities, by client profile id, with names as the client
-- reports them as zones. WoW Forever's are the six vanilla capitals;
-- Retail's add the latest expansion's city, the one line to change each
-- expansion. Pure: zone names are handed in.
local MajorCities = {}
addon.MajorCities = MajorCities

local VANILLA = { "Darnassus", "Stormwind City", "Ironforge", "Orgrimmar", "Thunder Bluff", "Undercity" }
-- The latest expansion's city (Midnight's).
local LATEST = "Silvermoon City"

local function setOf(names, extra)
    local set = {}
    local index
    for index = 1, #names do
        set[names[index]] = true
    end
    if extra ~= nil then
        set[extra] = true
    end
    return set
end

MajorCities.LISTS = {
    forever = setOf(VANILLA),
    retail = setOf(VANILLA, LATEST),
}

-- Whether `zoneName` is a major city on client `clientId` ("forever" or
-- "retail").
function MajorCities.IsCity(zoneName, clientId)
    local list = MajorCities.LISTS[clientId]
    return list ~= nil and type(zoneName) == "string" and list[zoneName] == true
end
