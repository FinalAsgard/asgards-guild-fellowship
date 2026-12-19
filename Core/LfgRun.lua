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
    TOO_MANY = "pick 20 dungeons or fewer, or use Up to a level",
    TOO_HIGH = "that level takes in dungeons you're not 10 levels above yet",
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
        -- The Dungeon Finder's ids are numbers, the static table's text.
        local id = list[index]
        if (type(id) ~= "string" or id == "") and type(id) ~= "number" then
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
        -- No more than a listing carries.
        if #choice.dungeons > addon.LfgProtocol.MOST_DUNGEONS then
            return nil, LfgRun.TOO_MANY
        end
        range = choice.dungeons
    else
        range = type(choice.maxLevel) == "number" and math.floor(choice.maxLevel) or LfgRun.DefaultMaxLevel(level)
    end
    local covered = LfgRun.Covers(range, catalog)
    if covered[1] == nil then
        return nil, LfgRun.NO_DUNGEONS
    end
    -- Below the top level, only dungeons the runner is far enough above.
    if range ~= LfgRun.ALL then
        local index
        for index = 1, #covered do
            if not LfgRun.Offers(level, covered[index]) then
                return nil, LfgRun.TOO_HIGH
            end
        end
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

-- The run's life once it's posted. A passenger asking to join an open run
-- may name one of its dungeons (their pick). When the first passenger
-- joins, the runner chooses a dungeon, seeing the picks, or keeps it
-- STILL_OPEN. Entering one of the run's dungeons ends the listing: while
-- it's open, that dungeon counts as chosen.
LfgRun.STILL_OPEN = "Still open to any"
LfgRun.ANY_PICK = "any"

-- The covered dungeon `id` from `range`, or nil when the run doesn't cover
-- it.
function LfgRun.Covered(range, catalog, id)
    if id == nil then
        return nil
    end
    local covered = LfgRun.Covers(range, catalog)
    local index
    for index = 1, #covered do
        if covered[index].id == id then
            return covered[index]
        end
    end
    return nil
end

-- The dungeons a passenger at `level` may name when asking to join
-- `listing` (a board listing): the ones the run covers that they're below,
-- lowest range first. None once the runner has chosen one, or for anything
-- but a run.
function LfgRun.AskChoices(listing, catalog, level)
    local choices = {}
    if type(listing) ~= "table" or listing.kind ~= "run" or listing.runChosen ~= nil then
        return choices
    end
    local covered = LfgRun.Covers(listing.runRange, catalog)
    local index
    for index = 1, #covered do
        if type(level) ~= "number" or level < covered[index].maxLevel then
            table.insert(choices, covered[index])
        end
    end
    return choices
end

-- The menu for asking to join an open run, given `dungeons` (AskChoices):
-- ANY_TEXT, then "Ask for <dungeon>" for each; `ask(id?)` asks.
LfgRun.ANY_TEXT = "Ask to join (any dungeon)"
function LfgRun.AskItems(dungeons, ask)
    local items = { { label = LfgRun.ANY_TEXT, onClick = function()
        ask(nil)
    end } }
    local index
    for index = 1, #dungeons do
        local id = dungeons[index].id
        table.insert(items, { label = "Ask for " .. dungeons[index].name, onClick = function()
            ask(id)
        end })
    end
    return items
end

-- Whether the runner is asked to choose: listed for a run (`purpose`) not
-- yet chosen or kept open (`answered`), with a passenger in the party
-- (`size` 2 or more).
function LfgRun.ShouldAsk(purpose, answered, size)
    return type(purpose) == "table" and purpose.kind == "run" and not answered
        and type(size) == "number" and size >= 2
end

-- What the runner is asked, for `passengers` ({ name, pick? = a dungeon id
-- }, in party order): "Bolt joined your run. Choose a dungeon?", then each
-- passenger's pick ("Bolt: The Deadmines · Zap: any").
function LfgRun.AskText(passengers, catalog)
    local first = passengers[1] and passengers[1].name or "A passenger"
    local text = first .. " joined your run. Choose a dungeon?"
    local picks = {}
    local index
    for index = 1, #passengers do
        local dungeon = catalog ~= nil and passengers[index].pick ~= nil and catalog:Get(passengers[index].pick) or nil
        picks[index] = tostring(passengers[index].name) .. ": " .. (dungeon and dungeon.name or LfgRun.ANY_PICK)
    end
    if picks[1] ~= nil then
        text = text .. "\n" .. table.concat(picks, " \194\183 ")
    end
    return text
end

-- The runner's choices for a run over `range`, with `passengers` ({ level?,
-- pick? }): the dungeons it covers that a passenger is below (every one it
-- covers when none is, or no level is known), the most-picked first, then
-- lowest range first. Each { dungeon, picks, label = "The Deadmines · 2
-- picks" }.
function LfgRun.Choices(range, catalog, passengers)
    local covered = LfgRun.Covers(range, catalog)
    local counts = {}
    local index
    for index = 1, #passengers do
        local pick = passengers[index].pick
        if pick ~= nil then
            counts[pick] = (counts[pick] or 0) + 1
        end
    end
    local function helps(dungeon)
        if counts[dungeon.id] then
            return true
        end
        for index = 1, #passengers do
            if type(passengers[index].level) == "number" and passengers[index].level < dungeon.maxLevel then
                return true
            end
        end
        return false
    end
    local choices = {}
    local position
    for position = 1, #covered do
        if helps(covered[position]) then
            table.insert(choices, { dungeon = covered[position], picks = counts[covered[position].id] or 0,
                order = position })
        end
    end
    if choices[1] == nil then
        for position = 1, #covered do
            table.insert(choices, { dungeon = covered[position], picks = counts[covered[position].id] or 0,
                order = position })
        end
    end
    table.sort(choices, function(a, b)
        if a.picks ~= b.picks then
            return a.picks > b.picks
        end
        return a.order < b.order
    end)
    for index = 1, #choices do
        local picks = choices[index].picks
        choices[index].label = choices[index].dungeon.name .. (picks > 0 and (" \194\183 " .. picks ..
            (picks == 1 and " pick" or " picks")) or "")
        choices[index].order = nil
    end
    return choices
end

-- The runner entered dungeon `id` (nil outside one): the covered dungeon,
-- which the run now counts as chosen and which ends its listing, or nil
-- when the run doesn't cover it.
function LfgRun.Entered(range, catalog, id)
    return LfgRun.Covered(range, catalog, id)
end
