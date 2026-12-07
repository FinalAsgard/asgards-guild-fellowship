local _, addon = ...

-- The drawer's quick start: what Start a group (or List your party)
-- offers, so a group is listed without the full window. Questing lists the
-- current zone in its level range; Dungeon offers the dungeons that fit
-- the character's level (as LfgRelevance fits them); Other, raids
-- included, hands off to the full board. Its purposes are ready for the
-- listing to start. Pure: the zone, level and dungeons are handed in.
local LfgQuickStart = {
    QUESTING = "questing",
    DUNGEON = "dungeon",
    OTHER = "other",
    NO_ZONE = "your zone isn't known yet",
}
addon.LfgQuickStart = LfgQuickStart

-- The choices for a character. facts:
--   level     the character's level, or nil
--   zone      { name, minLevel?, maxLevel? }: where they are, with its
--             range (ZoneLevels: the game's or the table's), or nil
--   dungeons  a DungeonCatalog
-- Returns { questing = { zone, minLevel?, maxLevel? } or nil, reason = why
-- Questing can't list (no zone) or nil, level, dungeons = the fitting
-- ones, lowest range first }.
function LfgQuickStart.Choices(facts)
    facts = facts or {}
    local choices = { level = facts.level, dungeons = {} }
    local zone = facts.zone
    if type(zone) == "table" and type(zone.name) == "string" and zone.name ~= "" then
        choices.questing = { zone = zone.name, minLevel = zone.minLevel, maxLevel = zone.maxLevel }
    else
        choices.reason = LfgQuickStart.NO_ZONE
    end
    if facts.dungeons ~= nil and type(facts.level) == "number" then
        -- The level within the dungeon's range, as LfgRelevance fits a
        -- dungeon listing.
        choices.dungeons = (facts.dungeons:Split(facts.level))
    end
    return choices
end

-- The purpose Questing lists: the zone, with its range when it has one
-- (as `game`, the range the listing takes before the party's levels).
function LfgQuickStart.Questing(questing)
    if type(questing) ~= "table" then
        return nil, LfgQuickStart.NO_ZONE
    end
    local purpose = { kind = "questing", zone = questing.zone }
    if type(questing.minLevel) == "number" and type(questing.maxLevel) == "number" then
        purpose.game = { minLevel = questing.minLevel, maxLevel = questing.maxLevel }
    end
    return purpose
end

-- The purpose a picked dungeon lists.
function LfgQuickStart.Dungeon(dungeon)
    return { kind = "dungeon", dungeon = { id = dungeon.id, name = dungeon.name, minLevel = dungeon.minLevel,
        maxLevel = dungeon.maxLevel } }
end
