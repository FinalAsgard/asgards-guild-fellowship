local _, addon = ...

-- Run listings (WoW Forever only): an over-leveled player offers to run
-- guildmates through dungeons for gear. A runner at the client's top level
-- offers "All dungeons"; below it, every dungeon up to a highest level
-- (by default the runner's level − DEFAULT_GAP) or dungeons they pick. Each
-- dungeon carries what it costs a passenger: No XP when the runner is
-- XP_GAP or more levels above its highest level, Reduced XP when that far
-- above its lowest but not its highest (no XP once a character is 10+
-- levels above the creatures). A run has SEATS passenger seats beside the
-- runner, and no roles: anyone below a dungeon's level fits it. Pure: the
-- runner's level and the dungeons are handed in.
--
-- A run's range is ALL, a highest dungeon level (a number), or a list of
-- dungeon ids.
local LfgRun = {
    SEATS = 4,
    XP_GAP = 10,
    DEFAULT_GAP = 11,
    ALL = "all",
    NO_XP = "No XP",
    REDUCED_XP = "Reduced XP",
    -- The clients that offer runs, and their top level. Retail's dungeons
    -- scale, so a run there would be pointless.
    TOP_LEVELS = { forever = 60 },
    ALL_TEXT = "All dungeons",
    NO_DUNGEONS = "pick a dungeon you're far enough above",
}
addon.LfgRun = LfgRun

-- Whether client `clientId` offers runs.
function LfgRun.Offered(clientId)
    return LfgRun.TOP_LEVELS[clientId] ~= nil
end

-- Whether a runner at `level` is at the top level on `clientId`.
function LfgRun.AtTop(clientId, level)
    local top = LfgRun.TOP_LEVELS[clientId]
    return top ~= nil and type(level) == "number" and level >= top
end

-- The highest dungeon level a runner at `level` offers to start with.
function LfgRun.DefaultMaxLevel(level)
    return math.max(1, (type(level) == "number" and level or 1) - LfgRun.DEFAULT_GAP)
end

-- What a run gives a passenger in `dungeon` ({ minLevel, maxLevel }) with
-- the runner at `level`: NO_XP, REDUCED_XP, or nil when the runner isn't
-- far enough above it to make a difference.
function LfgRun.XpLabel(level, dungeon)
    if type(level) ~= "number" or type(dungeon) ~= "table" then
        return nil
    end
    if level - dungeon.maxLevel >= LfgRun.XP_GAP then
        return LfgRun.NO_XP
    end
    if level - dungeon.minLevel >= LfgRun.XP_GAP then
        return LfgRun.REDUCED_XP
    end
    return nil
end

-- Whether a runner at `level` can offer `dungeon` on its own: at least
-- Reduced XP.
function LfgRun.Offers(level, dungeon)
    return LfgRun.XpLabel(level, dungeon) ~= nil
end

local function isIds(list)
    if type(list) ~= "table" or list[1] == nil then
        return false
    end
    local index
    for index = 1, #list do
        if type(list[index]) ~= "string" or list[index] == "" then
            return false
        end
    end
    return true
end

-- Whether `range` is a run's range.
function LfgRun.IsRange(range)
    return range == LfgRun.ALL
        or (type(range) == "number" and range >= 1 and range == math.floor(range))
        or isIds(range)
end

-- The dungeons `range` covers, from `catalog` (a DungeonCatalog), lowest
-- range first: all of them, those up to a highest level, or those picked
-- (unknown ids are left out).
function LfgRun.Covers(range, catalog)
    local covered = {}
    if catalog == nil or not LfgRun.IsRange(range) then
        return covered
    end
    local _, all = catalog:Split(nil)
    local picked
    if type(range) == "table" then
        picked = {}
        local index
        for index = 1, #range do
            picked[range[index]] = true
        end
    end
    local index
    for index = 1, #all do
        local dungeon = all[index]
        if range == LfgRun.ALL or (type(range) == "number" and dungeon.maxLevel <= range)
            or (picked ~= nil and picked[dungeon.id])
        then
            table.insert(covered, dungeon)
        end
    end
    return covered
end

-- The dungeons a runner at `level` may pick: those they're at least
-- Reduced XP above, lowest range first.
function LfgRun.Pickable(level, catalog)
    local pickable = {}
    if catalog == nil then
        return pickable
    end
    local _, all = catalog:Split(nil)
    local index
    for index = 1, #all do
        if LfgRun.Offers(level, all[index]) then
            table.insert(pickable, all[index])
        end
    end
    return pickable
end

-- The highest level among `dungeons`, or nil for none.
function LfgRun.TopLevel(dungeons)
    local top
    local index
    for index = 1, #(dungeons or {}) do
        if top == nil or dungeons[index].maxLevel > top then
            top = dungeons[index].maxLevel
        end
    end
    return top
end

-- How `range` reads: ALL_TEXT, "Dungeons up to level 49", or the picked
-- dungeons' names.
function LfgRun.Describe(range, catalog)
    if range == LfgRun.ALL then
        return LfgRun.ALL_TEXT
    elseif type(range) == "number" then
        return "Dungeons up to level " .. range
    end
    local names = {}
    local covered = LfgRun.Covers(range, catalog)
    local index
    for index = 1, #covered do
        names[index] = covered[index].name
    end
    return table.concat(names, ", ")
end

-- A run's purpose for a runner at `level` on `clientId`, from the form's
-- `choice` ({ maxLevel?, dungeons? = ids }): ALL at the top level, else the
-- picked dungeons (with `dungeons` given, at least one), else the highest
-- level (its default when none is given). Returns { kind = "run", range, text, minLevel = 1, maxLevel =
-- the highest level covered }, or nil and why not.
function LfgRun.Purpose(clientId, level, choice, catalog)
    if not LfgRun.Offered(clientId) then
        return nil, "runs are for WoW Forever"
    end
    choice = choice or {}
    local range
    if LfgRun.AtTop(clientId, level) then
        range = LfgRun.ALL
    elseif choice.dungeons ~= nil then
        -- Picking: at least one.
        if not isIds(choice.dungeons) then
            return nil, LfgRun.NO_DUNGEONS
        end
        range = choice.dungeons
    else
        range = type(choice.maxLevel) == "number" and math.floor(choice.maxLevel) or LfgRun.DefaultMaxLevel(level)
    end
    local covered = LfgRun.Covers(range, catalog)
    if covered[1] == nil then
        return nil, LfgRun.NO_DUNGEONS
    end
    local text = addon.LfgListing.Truncate(LfgRun.Describe(range, catalog), addon.LfgProtocol.TEXT_LETTERS)
    return { kind = "run", range = range, text = text, minLevel = 1, maxLevel = LfgRun.TopLevel(covered) }
end

-- Who a run is for, as cards say it: "below 60", or nil without a level.
function LfgRun.RangeText(maxLevel)
    if type(maxLevel) ~= "number" then
        return nil
    end
    return "below " .. maxLevel
end

-- Whether `character` ({ level }) fits a run listing (a board listing with
-- `maxLevel`, the highest level it covers): below it, whatever its roles.
function LfgRun.Fits(listing, character)
    return type(character) == "table" and type(character.level) == "number"
        and type(listing.maxLevel) == "number" and character.level < listing.maxLevel
end
