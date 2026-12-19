local _, addon = ...

-- The Guild LFG Board's demand summary: one line per dungeon with how many
-- players said they're available for it (LfgAvailability) and the roles
-- they cover. A player who named a dungeon counts for it; an "anything"
-- player counts for each dungeon one of their characters is in the range
-- for (alts only when they're willing to switch). Roles come from the
-- characters in range. When a tank, a healer and a DPS (three different
-- players) are covered, there are enough for a group: the board says so on
-- the line, and never pops anything up. Pure: the guild's facts are handed
-- in.
local LfgDemand = {
    ROLES = { "tank", "healer", "dps" },
}
addon.LfgDemand = LfgDemand

-- "Enough people are up for Shadowfang Keep — start it?"
function LfgDemand.EnoughText(name)
    return "Enough people are up for " .. tostring(name) .. " \226\128\148 start it?"
end

-- Whether three different players among `covers` (one set of roles per
-- player) can be a tank, a healer and a DPS.
function LfgDemand.Enough(covers)
    local count = #covers
    local tank, healer, dps
    for tank = 1, count do
        if covers[tank].tank then
            for healer = 1, count do
                if healer ~= tank and covers[healer].healer then
                    for dps = 1, count do
                        if dps ~= tank and dps ~= healer and covers[dps].dps then
                            return true
                        end
                    end
                end
            end
        end
    end
    return false
end

-- inputs: LfgUpFor.Section's heard, partition, members, rolesOf,
-- classRoles, catalog (a DungeonCatalog), selfKey, display and altsOf.
-- and runners (LfgUpFor.Runners, optional): a line counts the runners
-- whose run covers its dungeon apart (`runners`), never as players or
-- roles, and only on a line players are up for.
-- Returns the lines, each { id, name (the dungeon's), dungeon (its catalog
-- entry), count (players),
-- roles = { tank = bool, healer = bool, dps = bool }, enough }: enough
-- first, then the most players, then the catalog's order (lowest range
-- first). The player's own availability is left out; dungeons nobody's up
-- for have no line.
function LfgDemand.Lines(inputs)
    local catalog = inputs.catalog
    if catalog == nil then
        return {}
    end
    local partition = inputs.partition
    local selfCharacter = inputs.selfKey ~= nil and partition ~= nil and partition:GetCharacter(inputs.selfKey) or nil
    local selfPlayer = selfCharacter ~= nil and selfCharacter.player or inputs.selfKey
    -- Each player once, with the characters that count.
    local players = {}
    local seen = {}
    local heard = inputs.heard or {}
    local index
    for index = 1, #heard do
        local entry = heard[index]
        local player = addon.LfgUpFor.PlayerOf(entry, partition)
        if player ~= selfPlayer and not seen[player] then
            seen[player] = true
            local named = {}
            local position
            for position = 1, #(entry.dungeons or {}) do
                named[entry.dungeons[position]] = true
            end
            table.insert(players, { entry = entry, player = player, named = named,
                characters = addon.LfgUpFor.Characters(inputs, entry) })
        end
    end
    local lines = {}
    local order = 0
    for index = 1, #catalog.dungeons do
        local dungeon = catalog.dungeons[index]
        local covers = {}
        local here = {}
        local roles = { tank = false, healer = false, dps = false }
        local position
        for position = 1, #players do
            local player = players[position]
            local cover = {}
            local inRange = false
            local slot
            for slot = 1, #player.characters do
                local character = player.characters[slot]
                if catalog:Fits(dungeon.id, character.level) then
                    inRange = true
                    local role
                    for role = 1, #(character.roles or {}) do
                        cover[character.roles[role]] = true
                    end
                end
            end
            if player.named[dungeon.id] or (player.entry.anything and inRange) then
                table.insert(covers, cover)
                here[player.player] = true
                local _, name
                for _, name in ipairs(LfgDemand.ROLES) do
                    roles[name] = roles[name] or cover[name] == true
                end
            end
        end
        -- Runners whose run covers it, apart from the players up for it.
        local runners = 0
        for position = 1, #(inputs.runners or {}) do
            local runner = inputs.runners[position]
            if runner.covers[dungeon.id] and runner.player ~= selfPlayer and not here[runner.player] then
                runners = runners + 1
            end
        end
        if covers[1] ~= nil then
            order = order + 1
            table.insert(lines, { id = dungeon.id, name = dungeon.name, dungeon = dungeon, count = #covers,
                roles = roles, runners = runners,
                enough = LfgDemand.Enough(covers), order = order })
        end
    end
    table.sort(lines, function(a, b)
        if a.enough ~= b.enough then
            return a.enough
        end
        if a.count ~= b.count then
            return a.count > b.count
        end
        return a.order < b.order
    end)
    return lines
end
