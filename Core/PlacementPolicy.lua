local _, addon = ...

-- Linked guilds' placement rules: which players break a guild's rule for
-- their rank there. Each guild sets, per rank (RankRequirements' placement
-- records), how many alts a player may have in it, how long an alt may be
-- offline, and how long the main may; an empty rule is no limit. And the
-- Fellowship may say a main belongs in the home guild (FellowshipLinks).
--
-- A player is judged against each linked guild they have characters in, on
-- their highest rank there; the main-in-home rule once, in the guild the
-- main is in. Flags are worked out whenever asked and never stored, and
-- the add-on never moves, invites or kicks anyone: an officer decides.
--
-- Pure: the caller passes everything in.
--   partition     the Fellowship's partition (every linked guild's
--                 characters; GuildOf, ForGuild)
--   guilds        the linked guilds' names
--   rulesOf(guild) -> that guild's rules: rank -> { alts, altDays,
--                 mainDays } (each nil for no limit)
--   rankNamesIn(guild) -> that guild's rank names, the guild master's first
--   offlineDays(key) -> how many days the character has been offline (0
--                 while online), or nil when unknown
--   home          the home guild's name, or nil
--   mainInHome    whether a main must be in the home guild
--   nameOf(key)   optional: how a character shows
local PlacementPolicy = {
    RULE_ALTS = "alts",
    RULE_ALT_OFFLINE = "altOffline",
    RULE_MAIN_OFFLINE = "mainOffline",
    RULE_MAIN_IN_HOME = "mainInHome",
}
addon.PlacementPolicy = PlacementPolicy

local function plural(count, one, many)
    return count .. " " .. (count == 1 and one or many)
end

local function nameOf(inputs, key)
    if inputs.nameOf ~= nil then
        return inputs.nameOf(key)
    end
    local character = inputs.partition:GetCharacter(key)
    return character and character.name or key
end

local function rankNameOf(inputs, guild, rank)
    local names = inputs.rankNamesIn and inputs.rankNamesIn(guild) or {}
    return names[rank + 1] or ("Rank " .. rank)
end

-- The characters named, with how long each has been offline when given.
local function charactersText(inputs, keys, days)
    local parts = {}
    local index
    for index = 1, #keys do
        local text = nameOf(inputs, keys[index])
        if days ~= nil and days[keys[index]] ~= nil then
            text = text .. " (offline " .. plural(days[keys[index]], "day", "days") .. ")"
        end
        table.insert(parts, text)
    end
    return table.concat(parts, ", ")
end

local function flag(inputs, playerId, guild, rank, rule, reason, keys, days)
    return {
        playerId = playerId,
        guild = guild,
        rank = rank,
        rankName = rankNameOf(inputs, guild, rank),
        rule = rule,
        reason = reason,
        characters = keys,
        charactersText = charactersText(inputs, keys, days),
    }
end

-- Player `playerId`'s flags in guild `guild`, appended to `flags`.
local function judgeGuild(inputs, flags, playerId, mainKey, guild)
    local view = inputs.partition:ForGuild(guild)
    local rank = addon.PromotionPolicy.HighestRank(view, playerId)
    if rank == nil then
        return
    end
    local rule = inputs.rulesOf and inputs.rulesOf(guild) or nil
    rule = rule and rule[rank] or nil
    if rule == nil then
        return
    end
    local rankName = rankNameOf(inputs, guild, rank)
    local alts = {}
    local keys = view:CharactersOf(playerId)
    local index
    for index = 1, #keys do
        if keys[index] ~= mainKey and view:IsInGuild(keys[index]) then
            table.insert(alts, keys[index])
        end
    end
    if rule.alts ~= nil and #alts > rule.alts then
        table.insert(flags, flag(inputs, playerId, guild, rank, PlacementPolicy.RULE_ALTS,
            plural(#alts, "alt", "alts") .. " in " .. guild .. "; " .. rankName .. " allows " .. rule.alts, alts))
    end
    if rule.altDays ~= nil then
        local late, days, most = {}, {}, 0
        for index = 1, #alts do
            local offline = inputs.offlineDays and inputs.offlineDays(alts[index]) or nil
            if offline ~= nil and offline > rule.altDays then
                table.insert(late, alts[index])
                days[alts[index]] = offline
                most = math.max(most, offline)
            end
        end
        if late[1] ~= nil then
            local who = #late == 1 and "An alt" or (#late .. " alts")
            table.insert(flags, flag(inputs, playerId, guild, rank, PlacementPolicy.RULE_ALT_OFFLINE,
                who .. " offline " .. (#late == 1 and "" or "up to ") .. plural(most, "day", "days") .. "; "
                    .. rankName .. " allows " .. rule.altDays, late, days))
        end
    end
    if rule.mainDays ~= nil and mainKey ~= nil and view:IsInGuild(mainKey) then
        local offline = inputs.offlineDays and inputs.offlineDays(mainKey) or nil
        if offline ~= nil and offline > rule.mainDays then
            table.insert(flags, flag(inputs, playerId, guild, rank, PlacementPolicy.RULE_MAIN_OFFLINE,
                "Main offline " .. plural(offline, "day", "days") .. "; " .. rankName .. " allows " .. rule.mainDays,
                { mainKey }, { [mainKey] = offline }))
        end
    end
end

-- Every rule broken, as a list of flags, by player then guild (in
-- `guilds`' order):
--   { playerId, guild, rank, rankName, rule (a RULE_*), reason (in plain
--     words), characters (the keys involved), charactersText }
function PlacementPolicy.Flags(inputs)
    local partition = inputs.partition
    local linked = {}
    local index
    for index = 1, #(inputs.guilds or {}) do
        linked[inputs.guilds[index]] = true
    end
    -- The players with a character in a linked guild.
    local players, order = {}, {}
    partition:EachCharacter(function(key, character)
        local guild = partition:GuildOf(key)
        if character.player ~= nil and partition:IsInGuild(key) and linked[guild] and not players[character.player]
        then
            players[character.player] = true
            table.insert(order, character.player)
        end
    end)
    table.sort(order)
    local flags = {}
    for index = 1, #order do
        local playerId = order[index]
        local player = partition:GetPlayer(playerId) or {}
        local mainKey = player.main
        local guildIndex
        for guildIndex = 1, #inputs.guilds do
            judgeGuild(inputs, flags, playerId, mainKey, inputs.guilds[guildIndex])
        end
        local mainGuild = mainKey and partition:IsInGuild(mainKey) and partition:GuildOf(mainKey) or nil
        if inputs.mainInHome and inputs.home ~= nil and linked[inputs.home] and mainGuild ~= nil
            and linked[mainGuild] and mainGuild ~= inputs.home
        then
            local rank = addon.PromotionPolicy.HighestRank(partition:ForGuild(mainGuild), playerId)
            table.insert(flags, flag(inputs, playerId, mainGuild, rank or 0, PlacementPolicy.RULE_MAIN_IN_HOME,
                "Main is in " .. mainGuild .. "; mains belong in the home guild", { mainKey }))
        end
    end
    return flags
end

-- The players `flags` name, as a set, and how many there are.
function PlacementPolicy.Players(flags)
    local players, count = {}, 0
    local index
    for index = 1, #flags do
        if not players[flags[index].playerId] then
            players[flags[index].playerId] = true
            count = count + 1
        end
    end
    return players, count
end

-- What an officer reads while browsing, from `byPlayer` (playerId -> the
-- player's flags, see Flags), or nil for a player with none:
-- FlagText, the Roster mark's tooltip: each reason on its own line.
function PlacementPolicy.FlagText(byPlayer, playerId)
    local flags = byPlayer and byPlayer[playerId] or nil
    if flags == nil or flags[1] == nil then
        return nil
    end
    local lines = {}
    local index
    for index = 1, #flags do
        table.insert(lines, flags[index].reason .. ".")
    end
    return table.concat(lines, "\n")
end

-- What follows a reason in the player panel: an officer decides.
PlacementPolicy.DECIDES = {
    [PlacementPolicy.RULE_ALTS] = "An officer picks which one moves.",
    [PlacementPolicy.RULE_ALT_OFFLINE] = "An officer decides what to do.",
    [PlacementPolicy.RULE_MAIN_OFFLINE] = "An officer decides what to do.",
    [PlacementPolicy.RULE_MAIN_IN_HOME] = "An officer decides where it goes.",
}

-- PanelLine, the player panel's line: "3 alts in Asgard's Guild; Disciple
-- allows 1. An officer picks which one moves.", each flag in turn.
function PlacementPolicy.PanelLine(byPlayer, playerId)
    local flags = byPlayer and byPlayer[playerId] or nil
    if flags == nil or flags[1] == nil then
        return nil
    end
    local parts = {}
    local index
    for index = 1, #flags do
        table.insert(parts, flags[index].reason .. ". " .. PlacementPolicy.DECIDES[flags[index].rule])
    end
    return table.concat(parts, " ")
end
