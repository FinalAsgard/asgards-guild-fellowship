local _, addon = ...

-- The Guild LFG Board's Nearby line: guildmates online in the player's
-- zone, at any level and whatever their availability, one entry per
-- Fellowship player. Linked guilds' members count as guildmates; anyone
-- else (a partner guild's player) never does. Pure: the guild's facts are
-- handed in.
local LfgNearby = {}
addon.LfgNearby = LfgNearby

-- inputs:
--   partition  the Fellowship store partition
--   members    live roster facts by key ({ online, zone, level, name })
--   display    optional function(name) -> the name as shown
-- Returns the players with a character online in `zone` (a zone name),
-- sorted by label: { id, label, characters = { { key, name, level, class } } }
-- with their characters online there, by name. The player of `selfKey` is
-- left out.
function LfgNearby.List(inputs, zone, selfKey)
    local partition = inputs.partition
    local members = inputs.members or {}
    local display = inputs.display or function(name)
        return name
    end
    local function nameOf(key)
        local live = members[key]
        local character = partition:GetCharacter(key)
        local name = (live and live.name) or (character and character.name) or key
        return display(name) or name
    end
    local own = selfKey and partition:GetCharacter(selfKey)
    local byPlayer, entries = {}, {}
    local key, live
    for key, live in pairs(members) do
        local character = live.online and zone ~= nil and live.zone == zone and partition:IsInGuild(key)
            and partition:GetCharacter(key)
        if character and not (own and character.player == own.player) then
            local entry = byPlayer[character.player]
            if entry == nil then
                local player = partition:GetPlayer(character.player)
                entry = { id = character.player, label = player.alias or nameOf(player.main), characters = {} }
                byPlayer[character.player] = entry
                table.insert(entries, entry)
            end
            table.insert(entry.characters, { key = key, name = nameOf(key), level = live.level or character.level,
                class = character.class })
        end
    end
    table.sort(entries, function(a, b)
        if a.label ~= b.label then
            return a.label < b.label
        end
        return a.id < b.id
    end)
    local index
    for index = 1, #entries do
        table.sort(entries[index].characters, function(a, b)
            return a.name < b.name
        end)
    end
    return entries
end

-- The Fellowship's members, for Nearby and Who might join: our guild's
-- live roster `ours`, plus the other linked guilds' members `others` (as
-- their add-ons report them: key -> { online, level, name, ... }, with no
-- zone). Each online one of those gets the zone its shared location names:
-- `located` is key -> map id (LocationBoard), `zoneOf(mapId)` the zone's
-- name, as the roster names zones, or nil. Our roster wins over the
-- others' word. `ours` itself when there are no others; the tables given
-- are never changed.
function LfgNearby.Members(ours, others, located, zoneOf)
    ours = ours or {}
    if others == nil or next(others) == nil then
        return ours
    end
    local combined = {}
    local key, member
    for key, member in pairs(others) do
        local copy = {}
        local field, value
        for field, value in pairs(member) do
            copy[field] = value
        end
        local mapId = located and located[key]
        copy.zone = member.online and mapId ~= nil and zoneOf ~= nil and zoneOf(mapId) or nil
        combined[key] = copy
    end
    for key, member in pairs(ours) do
        combined[key] = member
    end
    return combined
end
